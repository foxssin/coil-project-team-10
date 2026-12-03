extends Node

# ---------------------------------------------------------------------------
# GameProgress (autoload, see project.godot): the single owner of LOCAL,
# offline-first meta progression: the player profile, run facts, achievement
# and unlock policy, save batching and the optional platform mirror.
#
# WHY AN AUTOLOAD
# Progress must outlive scene changes (a result screen, Restart, Title) and
# be queried by menus before any run exists, like GameAudio and GameLocale.
# It owns no run state: each Arena holds its own ProgressRun and reports
# committed FACTS; this service alone turns facts into statistics,
# achievements and unlocks. Gameplay never talks to a platform provider.
#
# COLLABORATORS (pure models, no autoload identifiers)
#   ProfileOwner / ProfileData / ProfileCodec / ProfileStore   persistence
#   ProgressMetrics       supported metrics and how facts change them
#   ProgressionRules      deterministic achievement and unlock evaluation
#   UnlockPolicy          availability and safe fallbacks
#   ProgressionCatalog    registered data (data/progression/)
#   ProgressRun           one run's lifecycle and frozen facts
#   AchievementBanner     non-interactive notification (child node)
#
# STATE MACHINE (state_changed)
#   UNLOADED     nothing read yet. Loading is LAZY: the first query or run
#                reads the profile; startup never creates or rewrites a file
#   READY        profile in memory, saving allowed
#   SAVE_FAILED  the last save failed; progress stays in memory and the next
#                save request (or application exit) retries
#   READ_ONLY    the file belongs to a newer game version or another owner:
#                it is never overwritten; this session's progress stays in
#                memory only
#
# FACTS AND COMMITS
#   begin_run(facts)          Arena start; frozen character/mode/map and
#                             eligibility. Abandons any older active run.
#   run.record_milestone()    verified facts committed IMMEDIATELY (cistern
#                             trial clear, optional boss reward commit)
#   run.record_*()           eligible live kills, bosses and active time
#   run.finish(result)        completion statistics, committed ONCE at RESULT
#   run.abandon()             retain live facts, never fabricate a completion
# Every accepted change evaluates the catalog, emits achievement_earned /
# unlock_granted, announces new achievements once and requests ONE batched
# save at the end of the frame for grants/results. Ordinary runtime stats
# checkpoint every two real seconds or on abandonment/exit. Tainted runs
# (debug fixture, debug bypass) commit nothing at all.
#
# DEBUG / TEST LEASES
# begin_debug_lease(options) swaps in a temporary store (a MemoryProfileStore
# unless options.store is given), an optional catalog and provider, and
# disables notifications unless options.notifications is true. The previous
# profile, store and state are restored untouched by end_debug_lease().
# Leases nest. While any lease is held the real profile is never written.
# ---------------------------------------------------------------------------

signal state_changed(state: int)
signal profile_changed
signal achievement_earned(achievement_id: StringName)
signal unlock_granted(unlock_id: StringName)

enum State { UNLOADED, READY, SAVE_FAILED, READ_ONLY }

const CATALOG_PATH := "res://data/progression/progression_catalog.tres"
const CHARACTERS := preload("res://scripts/characters/character_catalog.gd")
const BANNER_SCRIPT := preload("res://scripts/ui/progression/achievement_banner.gd")

var state: State = State.UNLOADED
var load_status: int = -1
var profile_owner: ProfileOwner
var store: ProfileStore
var catalog: ProgressionCatalog
var profile: ProfileData
var provider: PlatformProvider
var dirty := false
var notifications_enabled := true
var catalog_problems := PackedStringArray()
var banner: CanvasLayer

# Diagnostics (tests and the debug inspector).
var save_requests: int = 0
var saves_completed: int = 0
var save_failures: int = 0
var runs_started: int = 0
var tainted_runs: int = 0
var results_committed: int = 0
var milestones_committed: int = 0
var rejected_facts: int = 0
var platform_requests: int = 0
var platform_skipped: int = 0

const RUNTIME_SAVE_SECONDS := 2.0
var _runtime_save_remaining := -1.0
var _runtime_watermark: Dictionary = {}
var _active_run: ProgressRun
var _run_generation: int = 0
var _save_queued := false
var _store_token: int = 0
var _leases: Array[Dictionary] = []
var _exited := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	profile_owner = ProfileOwner.local_owner()
	store = ProfileStore.new(profile_owner)
	catalog = _load_default_catalog()
	provider = NullPlatformProvider.new()
	catalog_problems = catalog.validate(_character_ids())
	if OS.is_debug_build():
		for problem in catalog_problems:
			push_warning("GameProgress catalog: " + problem)
	banner = BANNER_SCRIPT.new()
	banner.name = "AchievementBanner"
	add_child(banner)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_flush_for_exit()


func _exit_tree() -> void:
	if _exited:
		return
	_exited = true
	if _active_run != null and _active_run.is_active():
		_active_run.abandon()
	_flush_for_exit()
	if provider != null:
		provider.shutdown()


# ------------------------------------------------------------------ loading --

func ensure_loaded() -> void:
	if state == State.UNLOADED:
		_load_from_store()


func _load_from_store() -> void:
	var loaded := store.load_profile()
	load_status = int(loaded.status)
	profile = loaded.profile
	dirty = false
	if load_status == ProfileStore.LoadStatus.FUTURE_SCHEMA or load_status == ProfileStore.LoadStatus.FOREIGN_OWNER:
		_set_state(State.READ_ONLY)
	else:
		_set_state(State.READY)
	if _leases.is_empty() and load_status not in [ProfileStore.LoadStatus.EMPTY, ProfileStore.LoadStatus.LOADED]:
		push_warning("GameProgress: profile load %s: %s" % [ProfileStore.LoadStatus.keys()[load_status],
			"; ".join(PackedStringArray(loaded.notes))])
	# Grants that newer catalog data makes due are re-derived quietly on
	# every load: no notification, no platform request and no save until the
	# player commits new progress.
	ProgressionRules.evaluate(profile, catalog)
	profile_changed.emit()


func _load_default_catalog() -> ProgressionCatalog:
	var loaded: Resource = load(CATALOG_PATH) if ResourceLoader.exists(CATALOG_PATH) else null
	var result := loaded as ProgressionCatalog
	if result == null:
		push_warning("GameProgress: %s is missing; no achievements or unlock rules are active." % CATALOG_PATH)
		result = ProgressionCatalog.new()
	return result


func _set_state(next: State) -> void:
	if state == next:
		return
	state = next
	state_changed.emit(int(next))


# ------------------------------------------------------------------ queries --

func get_profile() -> ProfileData:
	# Read-only view for menus and tests. Never modify the returned object.
	ensure_loaded()
	return profile


func is_read_only() -> bool:
	ensure_loaded()
	return state == State.READ_ONLY


func is_achievement_earned(achievement_id: StringName) -> bool:
	ensure_loaded()
	return profile.has_achievement(achievement_id)


func get_earned_count() -> int:
	ensure_loaded()
	var earned := 0
	for definition in catalog.achievements:
		if definition != null and profile.has_achievement(definition.id):
			earned += 1
	return earned


func get_achievement_views() -> Array[Dictionary]:
	# Plain data for the Progress screen. Names are English source messages.
	ensure_loaded()
	var views: Array[Dictionary] = []
	for definition in catalog.achievements:
		if definition == null:
			continue
		var earned := profile.has_achievement(definition.id)
		var value := definition.goal if earned else mini(ProgressionRules.metric_value(profile, definition), definition.goal)
		var missing := PackedStringArray()
		if not earned:
			for required in definition.prerequisites:
				if not profile.has_achievement(required):
					var other := catalog.get_achievement(required)
					missing.append(other.display_name if other != null else String(required))
		views.append({"id": definition.id, "name": definition.display_name, "description": definition.description,
			"value": value, "goal": definition.goal, "earned": earned, "missing": missing})
	return views


func get_content_views() -> Array[Dictionary]:
	ensure_loaded()
	var views: Array[Dictionary] = []
	for rule in catalog.unlocks:
		if rule == null:
			continue
		var available := UnlockPolicy.is_available(catalog, profile, rule.target_kind, rule.target_id)
		var missing := PackedStringArray()
		for definition in UnlockPolicy.missing_requirements(catalog, profile, rule.target_kind, rule.target_id):
			missing.append(definition.display_name)
		views.append({"id": rule.id, "kind": int(rule.target_kind), "target_id": rule.target_id,
			"name": _target_name(rule), "default": rule.default_available, "available": available,
			"missing": missing})
	return views


func is_character_available(character_id: StringName) -> bool:
	ensure_loaded()
	return UnlockPolicy.is_available(catalog, profile, UnlockDefinition.TargetKind.CHARACTER, character_id)


func is_starting_map_available(map_id: StringName) -> bool:
	ensure_loaded()
	return UnlockPolicy.is_available(catalog, profile, UnlockDefinition.TargetKind.STARTING_MAP, map_id)


func get_missing_requirement_names(kind: UnlockDefinition.TargetKind, target: StringName) -> PackedStringArray:
	ensure_loaded()
	var names := PackedStringArray()
	for definition in UnlockPolicy.missing_requirements(catalog, profile, kind, target):
		names.append(definition.display_name)
	return names


func first_available_character_index() -> int:
	# Catalog index (RunSession.selected_character) of the first available
	# character in MENU order, or -1 when nothing is available.
	ensure_loaded()
	var order: Array[int] = CHARACTERS.get_menu_order()
	var ids: Array[StringName] = []
	for index in order:
		ids.append(CHARACTERS.get_definition(index).id)
	var position := UnlockPolicy.first_available(catalog, profile, UnlockDefinition.TargetKind.CHARACTER, ids)
	return order[position] if position >= 0 else -1


func first_available_starting_map() -> MapDefinition:
	ensure_loaded()
	for map in catalog.starting_maps:
		if map != null and is_starting_map_available(map.id):
			return map
	return null


func resolve_run_start(requested_index: int, map_id: StringName, bypass_allowed: bool) -> Dictionary:
	# THE run-start gate (called by the Arena before its Player is ready).
	# A locked character or starting world is replaced by the first
	# available one; only an explicit debug fixture may keep it, which
	# taints that run ("bypass").
	ensure_loaded()
	var index := clampi(requested_index, 0, CHARACTERS.count() - 1)
	var result := {"character_index": index, "map_available": true, "fallback_map": null, "bypass": false}
	var character: CharacterDefinition = CHARACTERS.get_definition(index)
	if not is_character_available(character.id):
		if bypass_allowed:
			result.bypass = true
		else:
			var fallback := first_available_character_index()
			if fallback >= 0:
				result.character_index = fallback
	if map_id != &"" and not is_starting_map_available(map_id):
		if bypass_allowed:
			result.bypass = true
		else:
			result.map_available = false
			result.fallback_map = first_available_starting_map()
	return result


func get_status() -> Dictionary:
	# {"message": source message, "warning": bool} for the Progress screen.
	# Never a file path or developer error text.
	ensure_loaded()
	if state == State.READ_ONLY:
		if load_status == ProfileStore.LoadStatus.FOREIGN_OWNER:
			return {"message": LocText.mark("This progress file belongs to a different profile. It will not be changed."), "warning": true}
		return {"message": LocText.mark("This progress file is from a newer version of the game. It is shown read-only and will not be changed."), "warning": true}
	if state == State.SAVE_FAILED:
		return {"message": LocText.mark("Progress could not be saved. The game will try again later."), "warning": true}
	if load_status == ProfileStore.LoadStatus.RECOVERED:
		return {"message": LocText.mark("Progress was restored from a backup copy."), "warning": false}
	if load_status == ProfileStore.LoadStatus.UNREADABLE:
		return {"message": LocText.mark("The progress file could not be read. A new profile was started and the old file was kept."), "warning": true}
	if not _leases.is_empty():
		return {"message": LocText.mark("Developer session: progress is not saved to your profile."), "warning": false}
	return {"message": LocText.mark("Progress is saved on this computer."), "warning": false}


func get_catalog() -> ProgressionCatalog:
	return catalog


func _target_name(rule: UnlockDefinition) -> String:
	match rule.target_kind:
		UnlockDefinition.TargetKind.CHARACTER:
			for definition: CharacterDefinition in CHARACTERS.DEFINITIONS:
				if definition.id == rule.target_id:
					return definition.display_name
		UnlockDefinition.TargetKind.STARTING_MAP:
			var map := catalog.get_starting_map(rule.target_id)
			if map != null:
				return map.display_name
	return String(rule.target_id)


func _character_ids() -> Array:
	var ids: Array = []
	for definition: CharacterDefinition in CHARACTERS.DEFINITIONS:
		ids.append(definition.id)
	return ids


# --------------------------------------------------------------------- runs --

func begin_run(facts: Dictionary) -> ProgressRun:
	# facts: "character_id", "mode", "starting_map_id", "eligible",
	# "taint_reason". Returns the run object the caller reports to.
	ensure_loaded()
	if _active_run != null and _active_run.is_active():
		_active_run.abandon()
	_run_generation += 1
	var run := ProgressRun.new(_run_generation, facts, _on_run_fact)
	_active_run = run
	_runtime_watermark = {}
	runs_started += 1
	if run.is_tainted():
		tainted_runs += 1
	return run


func get_active_run() -> ProgressRun:
	return _active_run


func _on_run_fact(run: ProgressRun, kind: StringName, payload: Dictionary) -> bool:
	# Only the CURRENT run may report. A replaced Arena, a run from before a
	# lease boundary or a duplicate result is rejected here.
	if run == null or run != _active_run:
		rejected_facts += 1
		return false
	match kind:
		ProgressRun.KIND_ABANDON:
			_active_run = null
			# Accepted live facts survive Title/Restart even without an award.
			_request_save()
			return true
		ProgressRun.KIND_RUNTIME:
			if run.is_tainted() or not run.is_active():
				rejected_facts += 1
				return false
			if ProgressMetrics.apply_runtime(profile, payload, _runtime_watermark):
				_after_change(true)
			return true
		ProgressRun.KIND_MILESTONE:
			if run.is_tainted():
				rejected_facts += 1
				return false
			var changed := ProgressMetrics.apply_milestone(profile, StringName(payload.get("id", &"")),
				StringName(payload.get("subject", &"")))
			if not changed:
				rejected_facts += 1
				return false
			milestones_committed += 1
			_after_change()
			return true
		ProgressRun.KIND_RESULT:
			_active_run = null
			if run.is_tainted():
				rejected_facts += 1
				return false
			results_committed += 1
			var changed := ProgressMetrics.apply_runtime(profile, payload, _runtime_watermark)
			changed = ProgressMetrics.apply_run_result(profile, payload, false) or changed
			if changed:
				_after_change()
			return true
	rejected_facts += 1
	return false


func _after_change(runtime_only: bool = false) -> void:
	dirty = true
	var grants := ProgressionRules.evaluate(profile, catalog)
	for achievement_id: StringName in grants.achievements:
		_on_achievement_granted(achievement_id)
	for unlock_id: StringName in grants.unlocks:
		unlock_granted.emit(unlock_id)
	profile_changed.emit()
	if not runtime_only or not grants.achievements.is_empty() or not grants.unlocks.is_empty():
		_request_save()
	elif _runtime_save_remaining < 0.0:
		_runtime_save_remaining = RUNTIME_SAVE_SECONDS


func _process(delta: float) -> void:
	# Real-time checkpoint batching only; gameplay timers stay owned by Arena.
	if _runtime_save_remaining < 0.0:
		return
	_runtime_save_remaining -= delta
	if _runtime_save_remaining <= 0.0:
		_runtime_save_remaining = -1.0
		_request_save()


func _on_achievement_granted(achievement_id: StringName) -> void:
	achievement_earned.emit(achievement_id)
	var definition := catalog.get_achievement(achievement_id)
	if definition == null:
		return
	if notifications_enabled and banner != null:
		banner.announce(achievement_id, definition.display_name)
	_mirror(definition)


func _mirror(definition: AchievementDefinition) -> void:
	# Optional platform mirror of a LOCAL grant. The local record is already
	# final; an unavailable backend (the offline default) is simply skipped.
	# No retry queue or upload policy exists yet (future platform adapter).
	if definition.platform_api_name.is_empty():
		return
	if provider == null or not provider.is_ready():
		platform_skipped += 1
		return
	if provider.queue_achievement(definition.platform_api_name):
		platform_requests += 1
	else:
		platform_skipped += 1


# ------------------------------------------------------------------- saving --

func _request_save() -> void:
	if state == State.READ_ONLY or state == State.UNLOADED or not dirty:
		return
	save_requests += 1
	if _save_queued:
		return
	_save_queued = true
	_runtime_save_remaining = -1.0
	_flush_queued.call_deferred(_store_token)


func _flush_queued(token: int) -> void:
	if token != _store_token:
		return
	_save_queued = false
	flush_now()


func flush_now() -> bool:
	# Writes the dirty profile once. Returns true when nothing is pending.
	if state == State.UNLOADED or state == State.READ_ONLY:
		return false
	if not dirty:
		return true
	profile.revision = mini(ProfileData.MAX_VALUE, profile.revision + 1)
	var error := store.save_profile(profile)
	if error != OK:
		save_failures += 1
		_set_state(State.SAVE_FAILED)
		if _leases.is_empty():
			push_warning("GameProgress: progress could not be saved: " + store.last_error)
		return false
	saves_completed += 1
	dirty = false
	_runtime_save_remaining = -1.0
	_set_state(State.READY)
	return true


func _flush_for_exit() -> void:
	if _leases.is_empty() and dirty:
		flush_now()


# ------------------------------------------------------------------- leases --

func begin_debug_lease(options: Dictionary = {}) -> void:
	# options: "store" ProfileStore, "catalog" ProgressionCatalog,
	# "provider" PlatformProvider, "notifications" bool (default false).
	_leases.append(_capture())
	_active_run = null
	var lease_store: Variant = options.get("store", null)
	store = lease_store if lease_store is ProfileStore else MemoryProfileStore.new(profile_owner)
	var lease_catalog: Variant = options.get("catalog", null)
	catalog = lease_catalog if lease_catalog is ProgressionCatalog else _load_default_catalog()
	var lease_provider: Variant = options.get("provider", null)
	provider = lease_provider if lease_provider is PlatformProvider else NullPlatformProvider.new()
	notifications_enabled = bool(options.get("notifications", false))
	_store_token += 1
	_save_queued = false
	_runtime_save_remaining = -1.0
	_runtime_watermark = {}
	if banner != null:
		banner.clear()
	state = State.UNLOADED
	_load_from_store()


func end_debug_lease() -> void:
	if _leases.is_empty():
		return
	var saved: Dictionary = _leases.pop_back()
	_active_run = null
	if banner != null:
		banner.clear()
	store = saved.store
	catalog = saved.catalog
	provider = saved.provider
	profile = saved.profile
	load_status = int(saved.load_status)
	dirty = bool(saved.dirty)
	notifications_enabled = bool(saved.notifications)
	_store_token += 1
	_save_queued = false
	_runtime_save_remaining = -1.0
	_runtime_watermark = {}
	_set_state(int(saved.state) as State)
	profile_changed.emit()
	if dirty:
		_request_save()


func has_debug_lease() -> bool:
	return not _leases.is_empty()


func _capture() -> Dictionary:
	return {"store": store, "catalog": catalog, "provider": provider, "profile": profile,
		"state": int(state), "load_status": load_status, "dirty": dirty,
		"notifications": notifications_enabled}


func snapshot() -> Dictionary:
	# Plain data for tests and the debug inspector (no file paths).
	return {"state": State.keys()[state], "load_status": load_status, "dirty": dirty,
		"leases": _leases.size(), "save_requests": save_requests, "saves": saves_completed,
		"save_failures": save_failures, "runs_started": runs_started, "tainted_runs": tainted_runs,
		"results_committed": results_committed, "milestones_committed": milestones_committed,
		"rejected_facts": rejected_facts, "platform_requests": platform_requests,
		"platform_skipped": platform_skipped,
		"active_run": _active_run.snapshot() if _active_run != null else {}}
