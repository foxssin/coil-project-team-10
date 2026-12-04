class_name CisternChallenge
extends RunEncounter

# ---------------------------------------------------------------------------
# The optional cistern trial: one encounter PER RUN, authored as a child of
# the arena scene's Encounters node and bound to its area by `area_id`
# (&"cistern" in scenes/run/arena.tscn). It is owned by the live Arena, not by
# an area visual: area swaps can never reset progress or rewards. All run
# services come from the typed EncounterContext (no Arena field access).
#
# INTRO -> WAVE -> REST -> WAVE -> REST -> WAVE -> COMPLETE.
# Return is sealed during INTRO/WAVE/REST, including the arrival fade. Invalid
# authoring data takes the separate ABORTED exit: no trial reward, Return open.
# Only Arena's PLAYING frame advances us. Pause, upgrades, result screens and
# travel therefore freeze every countdown and spawn batch automatically.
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
# The reward is RESERVED once at the verified clear as one collectible reward
# chest (RewardChestController, EncounterContext.reward_chests) placed beside
# the player in this room: a second carried-Cure slot for this run only, a
# bonus level (the real three-card modal) and one Cure, all paid when the
# player opens the chest (slot first). A full pouch leaves that Cure as a
# normal ground pickup. Re-entering, replays or input spam never pay again.
# The pressure keeps running around the chest; the return portal names an
# unopened chest, and leaving without it is allowed (it stays here).
#
# Meta progression: the verified clear commits MILESTONE_ID once, right after
# the reward reservation. ABORTED (invalid data), an unfinished trial, a
# result or Restart never commits it.
# ---------------------------------------------------------------------------

enum Phase { IDLE, INTRO, WAVE, REST, COMPLETE, ABORTED }
const INTRO_SECONDS := 3.0
const REST_SECONDS := 3.0
# Defensive authoring limits prevent malformed data from allocating an
# unbounded queue. These do not change the shipped 3 waves / 83 enemies.
const MAX_WAVES := 12
const MAX_WAVE_ENEMIES := 120
const ENEMY_PATH := "res://data/enemies/%s.tres"
# The travel block reason reported while the return is sealed.
const BLOCK_REASON := &"challenge"
# Meta-progression milestone (ProgressMetrics.MILESTONE_CISTERN_TRIAL).
const MILESTONE_ID := &"cistern_trial_cleared"
const WAVES := [
	[{"id": "scarab", "count": 20}, {"id": "runner", "count": 12}],
	[{"id": "scarab", "count": 20}, {"id": "runner", "count": 6}],
	[{"id": "scarab", "count": 22}, {"id": "runner", "count": 2}, {"id": "runner", "count": 1, "elite": true}],
]

# POST-CLEAR PRESSURE (only after the VERIFIED clear, phase COMPLETE)
# Belongs to this run encounter, not to the area visual. Only active PLAYING
# time in the bound area advances it; pause, modals, results, travel and the
# surface freeze it, and an active boss event suspends it (boss priority).
# Exactly FOUR refill tiers, one per PRESSURE_INTERVAL active seconds:
#   tick 1 -> 30, tick 2 -> 60, tick 3 -> 120, tick 4 -> 240,
# then every later tick refills to 240 again. A tick REFILLS TO the tier: it
# queues only the gap (tier - live), replacing any stale pending work, so
# killed or removed actors are replaced and a full room queues nothing. There
# is no additive bank: every frame clamps pending to tier - live, so live +
# pending never exceeds the reached tier. At most PRESSURE_BATCH actors are
# created per frame. Runner/Scarab share the cap and alternate; no other
# ordinary type arrives (the map's rescue carrier is a Runner too). No
# countdown or cap appears in the HUD. Leaving restores the saved surface cap.
const PRESSURE_INTERVAL := 7.0
const PRESSURE_TIERS := [30, 60, 120, 240]
# The top tier (== DirectorRules.SHIPPED_MAX_LIVE_ENEMIES, the same cap as the
# Overworld): never the research 300 candidate or the technical 500 guard.
const PRESSURE_CAP := 240
const PRESSURE_BATCH := 8
var pressure_remaining := PRESSURE_INTERVAL
# Tiers reached so far (0 before the first tick, at most PRESSURE_TIERS.size()).
var pressure_stage := 0
# The tier the NEXT tick refills to.
var pressure_next_group: int = int(PRESSURE_TIERS[0])
# The director cap in effect: the reached tier (the first tier before the
# first tick, when nothing is pending yet).
var pressure_current_limit: int = int(PRESSURE_TIERS[0])
var pressure_pending := 0
var pressure_spawned := 0
var pressure_rounds := 0
var _pressure_alternate := false
var _pressure_active := false
var _pressure_saved_cap := DirectorRules.SHIPPED_MAX_LIVE_ENEMIES

var phase: Phase = Phase.IDLE
var wave := 0
var remaining := 0.0
var defeated := 0
var replacements := 0
var reward_claims := 0
# The chest reserved by the verified clear (0 = none).
var reward_chest_id := 0
# Private per-run recipe copy: validation and live rechecks never modify the
# shared default table. It also lets a fixture exercise invalid authoring data.
var wave_plan: Array = WAVES.duplicate(true)
var configuration_error := ""
var _pending: Array[Dictionary] = []
var _live: Dictionary = {}
var _saved_spawning := false
var _banner: Label
var _complete_seconds := 6.0


func _init() -> void:
	# The trial seals a return portal, so it must never default to "every
	# area". The authored scene value (assigned after _init) still wins.
	area_id = &"cistern"


func _on_bound() -> void:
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
	# The banner text is rendered (translated) by _refresh_banner every
	# PLAYING frame, so a language change appears on the next frame.
	_banner.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_banner.add_theme_font_size_override("font_size", 18)
	_banner.add_theme_color_override("font_color", Color(1.0, 0.8, 0.35))
	_banner.add_theme_color_override("font_outline_color", Color.BLACK)
	_banner.add_theme_constant_override("outline_size", 5)
	_banner.hide()
	var hud := context.hud
	hud.add_child(_banner)
	var fade: Control = hud.get("travel_fade")
	if fade != null:
		hud.move_child(_banner, fade.get_index())


func _exit_tree() -> void:
	# The banner lives in the HUD, outside this node: free it with us so a
	# freed encounter never leaves an orphan objective behind.
	if is_instance_valid(_banner):
		_banner.queue_free()


func on_area_entered(_area: StringName) -> void:
	if not is_in_bound_area():
		_release_pressure()
		if phase == Phase.COMPLETE and context.current_area() == context.areas.model.home_area:
			context.areas.model.retire_home_portal()
			context.refresh_portal.call()
		_banner.hide()
		return
	if phase == Phase.IDLE:
		_saved_spawning = context.director.spawning_enabled
		# Validate BEFORE sealing or starting a wave. A missing/renamed asset
		# must not leave the player permanently trapped below the desert.
		var problem := _validate_plan()
		if not problem.is_empty():
			_abort(problem)
			return
		phase = Phase.INTRO
		remaining = INTRO_SECONDS
		context.director.spawning_enabled = false
	_refresh_banner()


func blocks_return() -> bool:
	return is_in_bound_area() and phase not in [Phase.COMPLETE, Phase.ABORTED]


func travel_block_reason() -> StringName:
	return BLOCK_REASON if blocks_return() else &""


func sealed_portal_caption() -> String:
	return LocText.mark("RETURN - SEALED")


func interaction_block_reason() -> String:
	return LocText.mark("Finish the cistern trial first") if blocks_return() else ""


func summon_block_reason() -> String:
	return LocText.mark("Finish the cistern trial first.") if blocks_return() else ""


func owns_spawning() -> bool:
	return blocks_return() or (is_in_bound_area() and phase == Phase.COMPLETE)


func allows_boss_advance() -> bool:
	return phase != Phase.WAVE or bool(context.bosses.is_event_active()) or not is_in_bound_area()


func advance(delta: float) -> void:
	if not is_finite(delta) or delta <= 0.0 or not context.flow.is_playing():
		return
	if not is_in_bound_area():
		_release_pressure()
		if phase == Phase.COMPLETE and context.current_area() == context.areas.model.home_area:
			context.areas.model.retire_home_portal()
			context.refresh_portal.call()
		_banner.hide()
		return
	if phase == Phase.IDLE:
		on_area_entered(context.current_area())
	if phase in [Phase.COMPLETE, Phase.ABORTED]:
		if phase == Phase.COMPLETE:
			_advance_pressure(delta)
		_complete_seconds = maxf(0.0, _complete_seconds - delta)
		_refresh_banner()
		return
	context.director.spawning_enabled = false
	if context.bosses.is_event_active():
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
	var director := context.director
	var budget: SpawnBudget = director.model
	var elapsed := context.elapsed()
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
		var definition: EnemyDefinition = load(ENEMY_PATH % recipe.id)
		var elite: bool = recipe.elite
		var health := budget.health_multiplier(elapsed) * (budget.rules.elite_health_multiplier if elite else 1.0)
		var modifiers := {"health_multiplier": health, "elite": elite, "xp_reward": budget.xp_for(definition.xp_reward, elapsed, elite)}
		var enemy: Node3D = director.spawn_definition(definition, modifiers)
		if enemy == null:
			break
		_pending.pop_front()
		_live[enemy.get_instance_id()] = {"node": weakref(enemy), "recipe": recipe}
		enemy.connect("defeated", _on_defeated)


func _on_defeated(enemy: Node3D) -> void:
	# Arena's kill pipeline is connected first and owns XP/drops. We only
	# remove the tracked wave ID; duplicate/foreign signals do nothing.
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
	context.director.spawning_enabled = _saved_spawning
	if reward_claims != 0:
		return
	reward_claims = 1
	# The reward is reserved: report the verified clear exactly once.
	commit_milestone(MILESTONE_ID)
	# Clearing the encounter is the meaningful first-exit gate. Do not make
	# a fast clear wait out an obsolete arrival cooldown after its reward.
	# This happens once only; later ordinary trips retain their reuse timer.
	context.areas.model.cooldown_remaining = 0.0
	context.refresh_portal.call()
	# REWARD CHEST: the transferable benefits (second Cure slot for THIS run,
	# bonus level, Cure) are reserved in ONE chest beside the player and paid
	# only when it is opened (slot first, so a full 1/1 pouch has room). The
	# clear itself, the milestone, the unlocked return and the pressure stay
	# immediate facts of the verified clear.
	if context.reward_chests != null:
		reward_chest_id = context.reward_chests.request_chest({"key": "encounter:" + String(MILESTONE_ID),
			"source": &"cistern_trial", "origin": context.player.global_position, "area": area_id,
			"reward": {"levels": 1, "cures": 1, "cure_slot": true,
				"cure_source": CureEconomyModel.SOURCE_CHALLENGE}})
	context.hud.show_toast(LocText.msg(
		"Cistern cleared! A reward chest holds a bonus level, a Cure and a second Cure slot for this run."))


func _refresh_banner() -> void:
	_banner.visible = is_in_bound_area() and not context.run_state.expired \
		and not context.bosses.is_event_active() and phase != Phase.IDLE \
		and (phase not in [Phase.COMPLETE, Phase.ABORTED] or _complete_seconds > 0.0)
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
		"replacements": replacements, "reward_claims": reward_claims, "reward_chest_id": reward_chest_id,
		"configuration_error": configuration_error, "area_id": area_id,
		"pressure_remaining": pressure_remaining, "pressure_next_group": pressure_next_group,
		"pressure_current_limit": pressure_current_limit, "pressure_stage": pressure_stage,
		"pressure_pending": pressure_pending, "pressure_rounds": pressure_rounds,
		"pressure_spawned": pressure_spawned}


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
	var path := ENEMY_PATH % file
	if not ResourceLoader.exists(path):
		return "Missing enemy definition: %s" % path
	var resource: Resource = load(path)
	if not resource is EnemyDefinition:
		return "Not an EnemyDefinition: %s" % path
	var boss: BossDefinition = context.bosses.boss_definition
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
	context.director.spawning_enabled = _saved_spawning
	context.areas.model.cooldown_remaining = 0.0
	context.refresh_portal.call()
	# configuration_error above stays English: it is developer data shown only
	# in the debug inspector. The player-facing toast is translated.
	context.hud.show_toast(LocText.msg("Cistern trial unavailable. Return unlocked."))
	_refresh_banner()


func on_run_result() -> void:
	if is_instance_valid(_banner):
		_banner.hide()


func hide_objective() -> void:
	on_run_result()


func debug_defeat_wave() -> bool:
	# Developer-only convenience, with real deaths, XP, puddles and offers.
	# It cannot mark the encounter complete or skip unopened/pending waves.
	if not context.debug_enabled or phase != Phase.WAVE:
		return false
	for id in _live.keys():
		var enemy: Node3D = (_live[id].node as WeakRef).get_ref()
		if is_instance_valid(enemy) and not bool(enemy.get("is_dead")):
			enemy.call("take_hit", float(enemy.get("health")) + 1.0)
	return true


func _release_pressure() -> void:
	if not _pressure_active:
		return
	context.director.max_enemies = _pressure_saved_cap
	context.director.spawning_enabled = _saved_spawning
	pressure_pending = 0
	_pressure_active = false


func _advance_pressure(delta: float) -> void:
	var director := context.director
	if not _pressure_active:
		# Leaving restores the surface cap, but a gameplay path never restores
		# more than the shipped cap (an earlier research assignment included).
		_pressure_saved_cap = clampi(director.max_enemies, 1, DirectorRules.SHIPPED_MAX_LIVE_ENEMIES)
		_pressure_active = true
	director.max_enemies = pressure_current_limit
	director.spawning_enabled = false
	# Existing boss warnings/fights retain priority. No pressure timer or
	# spawns compete with a reserved boss event.
	if context.bosses.is_event_active():
		return
	pressure_remaining -= delta
	# At most one tick per advance; a long/debug frame never allocates a
	# catch-up burst.
	if pressure_remaining <= 0.0:
		pressure_remaining = PRESSURE_INTERVAL
		pressure_current_limit = pressure_next_group
		pressure_stage = mini(pressure_stage + 1, PRESSURE_TIERS.size())
		pressure_next_group = int(PRESSURE_TIERS[mini(pressure_stage, PRESSURE_TIERS.size() - 1)])
		director.max_enemies = pressure_current_limit
		# Refill TO the reached tier: only the gap, replacing stale pending work.
		pressure_pending = maxi(0, pressure_current_limit - director.live_enemy_count())
		pressure_rounds += 1
	# No bank, ever: live + pending stays within the reached tier even if
	# something else (a rescue carrier, a boss) took a slot meanwhile.
	pressure_pending = mini(pressure_pending, maxi(0, pressure_current_limit - director.live_enemy_count()))
	for attempt in range(PRESSURE_BATCH):
		if pressure_pending <= 0 or director.live_enemy_count() >= pressure_current_limit:
			break
		var id := "scarab" if _pressure_alternate else "runner"
		var definition: EnemyDefinition = load(ENEMY_PATH % id)
		var budget: SpawnBudget = director.model
		var elapsed := context.elapsed()
		var modifiers := {"health_multiplier": budget.health_multiplier(elapsed),
			"xp_reward": budget.xp_for(definition.xp_reward, elapsed, false)}
		var enemy := director.spawn_definition(definition, modifiers)
		if enemy == null:
			break
		_pressure_alternate = not _pressure_alternate
		pressure_pending -= 1
		pressure_spawned += 1
