extends Node

# ---------------------------------------------------------------------------
# One optional cistern encounter PER RUN. This controller is owned by the live
# Arena, not by an area visual: area swaps can never reset progress or rewards.
#
# INTRO -> WAVE -> REST -> WAVE -> REST -> WAVE -> COMPLETE.
# Return is sealed during INTRO/WAVE/REST, including the arrival fade. Invalid
# authoring data takes the separate ABORTED exit: no trial reward, Return open.
# Only Arena's PLAYING callback advances us. Pause, upgrades, result screens
# and travel therefore freeze every countdown and spawn batch automatically.
#
# Each wave uses the real SpawnDirector/EnemyDefinition/kill/XP/hazard pipeline.
# Ordinary scheduling is suspended while the encounter owns the space; rescue
# carriers still work. We spawn at most TWO actors per frame, retain the hard
# live cap and off-screen bounded placement, and retry failed placements.
# Only genuine defeated signals clear enemies. Distance cleanup/deletion puts
# the lost recipe back in the queue, so running away cannot complete a wave.
#
# Boss coexistence: finish a live wave before starting a newly due event. In
# INTRO/REST the normal boss scheduler gets priority; its warning/fight pauses
# the next wave. Existing boss events are never frozen, despawned or rewarded
# as challenge kills. Global run time and boss slots keep their normal values.
#
# Reward is committed ONCE before opening UI: XP to exactly the next level
# (the real three-card modal) plus one guaranteed, source-tagged ground Cure.
# Hard pickup cap/replacement rules are retained and a full carried slot leaves
# the pickup available on the ground. Re-entering never grants it again.
# ---------------------------------------------------------------------------

enum Phase { IDLE, INTRO, WAVE, REST, COMPLETE, ABORTED }
const INTRO_SECONDS := 3.0
const REST_SECONDS := 3.0
# Defensive authoring limits prevent malformed data from allocating an
# unbounded queue. These do not change the shipped 3 waves / 34 enemies.
const MAX_WAVES := 12
const MAX_WAVE_ENEMIES := 120
const WAVES := [
	[{"id": "walker", "count": 10}, {"id": "runner", "count": 4}],
	[{"id": "runner", "count": 6}, {"id": "jackal", "count": 3}, {"id": "tank", "count": 2}],
	[{"id": "runner", "count": 4}, {"id": "jackal", "count": 2}, {"id": "bloated", "count": 2}, {"id": "tank", "count": 1, "elite": true}],
]

var phase: Phase = Phase.IDLE
var wave := 0
var remaining := 0.0
var defeated := 0
var replacements := 0
var reward_claims := 0
var reward_xp := 0
var reward_pickup: WeakRef
# Private per-run recipe copy: validation and live rechecks never modify the
# shared default table. It also lets a fixture exercise invalid authoring data.
var wave_plan: Array = WAVES.duplicate(true)
var configuration_error := ""
var _arena: Node3D
var _pending: Array[Dictionary] = []
var _live: Dictionary = {}
var _saved_spawning := false
var _banner: Label
var _complete_seconds := 6.0


func configure(arena: Node3D) -> void:
	_arena = arena
	# A small objective at the top centre, never under Cures. It hides while
	# boss UI is active and after the completion announcement has elapsed.
	_banner = Label.new()
	_banner.name = "CisternObjective"
	_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_banner.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_banner.offset_left = -300
	_banner.offset_right = 300
	_banner.offset_top = 42
	_banner.offset_bottom = 90
	_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# Package 11: the banner text is rendered (translated) by _refresh_banner
	# every PLAYING frame, so a language change appears on the next frame.
	_banner.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_banner.add_theme_font_size_override("font_size", 18)
	_banner.add_theme_color_override("font_color", Color(1.0, 0.8, 0.35))
	_banner.add_theme_color_override("font_outline_color", Color.BLACK)
	_banner.add_theme_constant_override("outline_size", 5)
	_banner.hide()
	arena.get("hud").add_child(_banner)
	var fade: Control = arena.get("hud").get("travel_fade")
	arena.get("hud").move_child(_banner, fade.get_index())


func on_area_entered() -> void:
	if _arena.call("get_area_id") != &"cistern":
		_banner.hide()
		return
	if phase == Phase.IDLE:
		_saved_spawning = bool(_arena.get("director").get("spawning_enabled"))
		# Validate BEFORE sealing or starting a wave. A missing/renamed asset
		# must not leave the player permanently trapped below the desert.
		var problem := _validate_plan()
		if not problem.is_empty():
			_abort(problem)
			return
		phase = Phase.INTRO
		remaining = INTRO_SECONDS
		_arena.get("director").set("spawning_enabled", false)
	_refresh_banner()


func blocks_return() -> bool:
	return _arena.call("get_area_id") == &"cistern" and phase not in [Phase.COMPLETE, Phase.ABORTED]


func allows_boss_advance() -> bool:
	return phase != Phase.WAVE or _arena.get("bosses").call("is_event_active") or _arena.call("get_area_id") != &"cistern"


func advance(delta: float) -> void:
	if not is_finite(delta) or delta <= 0.0 or int(_arena.get("flow_state")) != 0:
		return
	if _arena.call("get_area_id") != &"cistern":
		_banner.hide()
		return
	if phase == Phase.IDLE:
		on_area_entered()
	if phase in [Phase.COMPLETE, Phase.ABORTED]:
		_complete_seconds = maxf(0.0, _complete_seconds - delta)
		_refresh_banner()
		return
	_arena.get("director").set("spawning_enabled", false)
	if _arena.get("bosses").call("is_event_active"):
		_banner.hide()
		return
	if phase == Phase.INTRO or phase == Phase.REST:
		remaining = maxf(0.0, remaining - delta)
		if remaining <= 0.0:
			_start_wave()
	elif phase == Phase.WAVE:
		_requeue_missing()
		_spawn_batch()
		# _spawn_batch can abort after a resource disappears mid-run. An
		# emptied queue in that state is NOT a cleared wave or a paid reward.
		if phase != Phase.WAVE:
			return
		if _pending.is_empty() and _live.is_empty():
			if wave >= wave_plan.size():
				_complete()
			else:
				phase = Phase.REST
				remaining = REST_SECONDS
	_refresh_banner()


func _start_wave() -> void:
	# Recheck in case live authoring changed the next wave after arrival.
	if wave >= wave_plan.size():
		_abort("Wave plan changed during the encounter.")
		return
	var problem := _validate_wave(wave_plan[wave])
	if not problem.is_empty():
		_abort(problem)
		return
	wave += 1
	phase = Phase.WAVE
	for recipe in wave_plan[wave - 1]:
		for index in range(int(recipe.count)):
			_pending.append({"id": recipe.id, "elite": bool(recipe.get("elite", false))})


func _spawn_batch() -> void:
	var director: Node = _arena.get("director")
	var budget: SpawnBudget = director.get("model")
	var elapsed: float = _arena.get("elapsed_time")
	for attempt in range(2):
		if _pending.is_empty():
			break
		var recipe: Dictionary = _pending[0]
		# A cached Resource can outlive a file rename. Check the path before
		# every load and before reading xp_reward, even after initial validation.
		var problem := _enemy_problem(recipe.id)
		if not problem.is_empty():
			_abort(problem)
			return
		var definition: EnemyDefinition = load("res://data/enemies/%s.tres" % recipe.id)
		var elite: bool = recipe.elite
		var health := budget.health_multiplier(elapsed) * (budget.rules.elite_health_multiplier if elite else 1.0)
		var modifiers := {"health_multiplier": health, "elite": elite, "xp_reward": budget.xp_for(definition.xp_reward, elapsed, elite)}
		var enemy: Node3D = director.call("spawn_definition", definition, modifiers)
		if enemy == null:
			break
		_pending.pop_front()
		_live[enemy.get_instance_id()] = {"node": weakref(enemy), "recipe": recipe}
		enemy.connect("defeated", _on_defeated)


func _on_defeated(enemy: Node3D) -> void:
	# Arena's production kill callback is connected first and owns XP/drops.
	# We only remove the tracked wave ID; duplicate/foreign signals do nothing.
	var id := enemy.get_instance_id()
	if phase == Phase.WAVE and _live.has(id):
		_live.erase(id)
		defeated += 1


func _requeue_missing() -> void:
	for id in _live.keys():
		var entry: Dictionary = _live[id]
		var enemy: Node3D = (entry.node as WeakRef).get_ref()
		if not is_instance_valid(enemy) or not enemy.is_inside_tree() or enemy.is_queued_for_deletion():
			_pending.append(entry.recipe)
			_live.erase(id)
			replacements += 1


func _complete() -> void:
	if phase != Phase.WAVE:
		return
	# Set terminal state BEFORE opening the paused upgrade modal, so a late
	# callback, return trip or additional kill cannot duplicate the reward.
	phase = Phase.COMPLETE
	_arena.get("director").set("spawning_enabled", _saved_spawning)
	if reward_claims != 0:
		return
	reward_claims = 1
	# Clearing the encounter is the meaningful first-exit gate. Do not make
	# a fast clear wait out an obsolete arrival cooldown after its reward.
	# This happens once only; later ordinary trips retain their reuse timer.
	_arena.get("areas").get("model").set("cooldown_remaining", 0.0)
	_arena.get("areas").call("update_portal_visual", _arena.call("_portal_block_reason"))
	var state: RunState = _arena.get("run_state")
	reward_xp = state.grant_bonus_level()
	var player: Node3D = _arena.get("player")
	var point: Vector3 = _arena.get("areas").call("find_safe_point_near", player.global_position, 2.0)
	var pickup: Node3D = _arena.call("_spawn_cure", point, false, true, CureEconomyModel.SOURCE_CHALLENGE)
	if pickup != null:
		reward_pickup = weakref(pickup)
	_arena.get("hud").call("show_toast", LocText.msg("Cistern cleared! Bonus level + Cure."))
	_arena.call("_check_level_up")


func _refresh_banner() -> void:
	_banner.visible = _arena.call("get_area_id") == &"cistern" and not _arena.get("run_state").get("expired") and not _arena.get("bosses").call("is_event_active") and phase != Phase.IDLE and (phase not in [Phase.COMPLETE, Phase.ABORTED] or _complete_seconds > 0.0)
	match phase:
		Phase.INTRO:
			_banner.text = LocText.tr_format("CISTERN TRIAL - {waves} waves - Return sealed\nBegins in {seconds}s",
				{"waves": wave_plan.size(), "seconds": ceili(remaining)})
		Phase.REST:
			_banner.text = LocText.tr_format("CISTERN TRIAL - Wave {wave}/{waves} cleared\nNext wave in {seconds}s",
				{"wave": wave, "waves": wave_plan.size(), "seconds": ceili(remaining)})
		Phase.WAVE:
			_banner.text = LocText.tr_format("CISTERN TRIAL - Wave {wave}/{waves} - {count} remaining",
				{"wave": wave, "waves": wave_plan.size(), "count": _pending.size() + _live.size()})
		Phase.COMPLETE:
			_banner.text = LocText.translate("CISTERN CLEARED - Return unlocked")
		Phase.ABORTED:
			_banner.text = LocText.translate("CISTERN TRIAL UNAVAILABLE - Return unlocked")


func snapshot() -> Dictionary:
	return {"phase": phase, "wave": wave, "remaining": remaining,
		"pending": _pending.size(), "alive": _live.size(), "defeated": defeated,
		"replacements": replacements, "reward_claims": reward_claims, "reward_xp": reward_xp,
		"configuration_error": configuration_error}


func _validate_plan() -> String:
	if wave_plan.is_empty() or wave_plan.size() > MAX_WAVES:
		return "Expected 1..%d waves." % MAX_WAVES
	for entries in wave_plan:
		var problem := _validate_wave(entries)
		if not problem.is_empty():
			return problem
	return ""


func _validate_wave(entries: Variant) -> String:
	# Bound iteration and expansion before range(count) allocates the queue.
	if not entries is Array or entries.is_empty() or entries.size() > MAX_WAVE_ENEMIES:
		return "A wave must contain a bounded, nonempty recipe array."
	var total := 0
	for entry in entries:
		if not entry is Dictionary:
			return "A wave recipe must be a dictionary."
		var count: Variant = entry.get("count", null)
		if not count is int or count < 1 or count > MAX_WAVE_ENEMIES:
			return "Enemy count must be an integer in 1..%d." % MAX_WAVE_ENEMIES
		total += int(count)
		if total > MAX_WAVE_ENEMIES:
			return "Wave exceeds %d enemies." % MAX_WAVE_ENEMIES
		var problem := _enemy_problem(entry.get("id", null))
		if not problem.is_empty():
			return problem
	return ""


func _enemy_problem(id: Variant) -> String:
	if not (id is String or id is StringName):
		return "Enemy recipe needs a filename ID."
	var file := String(id)
	if file.is_empty() or not file.is_valid_filename() or file.contains("."):
		return "Invalid enemy filename ID: %s" % file
	var path := "res://data/enemies/%s.tres" % file
	if not ResourceLoader.exists(path):
		return "Missing enemy definition: %s" % path
	var resource: Resource = load(path)
	if not resource is EnemyDefinition:
		return "Not an EnemyDefinition: %s" % path
	var boss: BossDefinition = _arena.get("bosses").get("boss_definition")
	if (resource as EnemyDefinition).is_boss_definition(boss.enemy if boss != null else null):
		return "Boss definition cannot be used as a trial enemy: %s" % path
	return ""


func _abort(reason: String) -> void:
	# Configuration failure is distinct from victory. Stop retrying, remove
	# only our wave actors WITHOUT death/XP/drops, restore ordinary scheduling
	# and allow a safe return. A stale completion call cannot pay a reward.
	# The player sees a short action-oriented message; exact authoring details
	# are retained in the debug snapshot rather than exposed in the game UI.
	if phase in [Phase.COMPLETE, Phase.ABORTED]:
		return
	phase = Phase.ABORTED
	configuration_error = reason
	_pending.clear()
	for entry in _live.values():
		var enemy: Node3D = (entry.node as WeakRef).get_ref()
		if is_instance_valid(enemy) and enemy.is_inside_tree() and not bool(enemy.get("is_cure_carrier")):
			enemy.get_parent().remove_child(enemy)
			enemy.queue_free()
	_live.clear()
	_arena.get("director").set("spawning_enabled", _saved_spawning)
	_arena.get("areas").get("model").set("cooldown_remaining", 0.0)
	_arena.get("areas").call("update_portal_visual", _arena.call("_portal_block_reason"))
	# configuration_error above stays English: it is developer data shown only
	# in the debug inspector. The player-facing toast is translated.
	_arena.get("hud").call("show_toast", LocText.msg("Cistern trial unavailable. Return unlocked."))
	_refresh_banner()


func hide_objective() -> void:
	_banner.hide()


func debug_defeat_wave() -> bool:
	# Developer-only convenience, with real deaths, XP, puddles and offers.
	# It cannot mark the encounter complete or skip unopened/pending waves.
	if _arena.get("debug_hooks") == null or phase != Phase.WAVE:
		return false
	for id in _live.keys():
		var enemy: Node3D = (_live[id].node as WeakRef).get_ref()
		if is_instance_valid(enemy) and not bool(enemy.get("is_dead")):
			enemy.call("take_hit", float(enemy.get("health")) + 1.0)
	return true
