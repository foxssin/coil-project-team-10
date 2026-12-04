extends SceneTree

# ---------------------------------------------------------------------------
# TIMED SURVIVAL: the RunModePolicy (scripts/run/run_mode_policy.gd).
#
#   policy       RunModePolicy mirrors RunSession.Mode; Endless keeps every
#                event, Timed Survival switches the Endless OPTIONAL events and
#                Insight off and paces the director at 2x
#   no optional  a real Survival arena advanced through ~295 active seconds
#   events       (and with a forced Insight rank) never binds an encounter,
#                discovers a portal, places an oasis, builds an Insight site,
#                starts a boss event before 5:00 or shows their HUD
#                markers/prompts; travel, Insight interaction, the oasis
#                spawn and the optional summon are refused through their real
#                (debug) entries
#   Endless      the same producers still run in Endless (portal discovery
#                rolls, oasis eligibility, encounters, boss slot at 5:00)
#   victory      the survival clock is unchanged (real deltas); since Patch 2
#                the timer alone NEVER wins: 5:00 starts the finale boss
#                (full coverage: tests/regression/timed_survival_events.gd)
# PATCH 2 (authored Timed events and finale) intentionally superseded three
# expectations of the former normal-enemies-only policy; each changed check
# says so in a comment: the scheduled finale slot exists, the HUD objective
# names the boss, and 5:00 is no longer a time-only win.
#   Insight      Dune Sight is absent for every character: refused at apply(),
#                never in seeded offers, never in real queued level-up offers,
#                again after a real Restart; Endless still offers it
#   pacing       director stage/income/mixture at 60 s Survival == Endless
#                120 s; the initial income is unchanged; health, elite chance,
#                XP and the HUD difficulty keep real time; pause freezes the
#                pacing clock; live and per-call arrivals stay bounded by the
#                shipped cap and max_spawns_per_tick
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/timed_survival.gd
# Prints "TIMED SURVIVAL checks=N failures=M"; exits 1 on failure.
# GameInput, GameLocale, GameAudio and GameProgress leases are taken before
# the first scene, so no preference or profile is written; the real profile's
# existence and modification time are compared before and after.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const REAL_PROFILE := "user://profiles/local/profile.json"
const DUNES := "res://data/maps/desert_dunes.tres"
const WALKER := "res://data/enemies/walker.tres"
const RUNNER := "res://data/enemies/runner.tres"
const Characters := preload("res://scripts/characters/character_catalog.gd")
const MODE_ENDLESS := 0
const MODE_SURVIVAL := 1
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const INSIGHT_CARD := &"dune_sight"
const MODE_REASON := "Not available in this mode."

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var profile_before := _real_profile_stamp()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	_test_policy_data()
	_test_pacing_model()
	_test_real_time_scaling_model()
	await _test_survival_has_no_events()
	await _test_endless_keeps_events()
	await _test_victory_timing_and_clock()
	await _test_pause_freezes_pacing()
	await _test_arena_pacing_and_limits()
	await _test_insight_exclusion()
	await _test_restart_keeps_policy()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	check(_real_profile_stamp() == profile_before, "the real progress profile is untouched")
	await create_timer(0.3, true, false, true).timeout
	print("TIMED SURVIVAL checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)


# ------------------------------------------------------------- helpers --

func _real_profile_stamp() -> String:
	if not FileAccess.file_exists(REAL_PROFILE):
		return "missing"
	return "present:%d" % FileAccess.get_modified_time(REAL_PROFILE)


func new_arena(character: int, mode: int, spawning: bool = false) -> Node:
	paused = false
	session.selected_character = character
	session.selected_mode = mode
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, 4242)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = spawning
	return arena


func advance_active(arena: Node, seconds: float, step: float = 0.1) -> void:
	# Real Arena PLAYING frames (the same advance_frame the engine calls),
	# with the tree paused so enemies/physics stay frozen and deterministic.
	# Synchronous (no await): every frame runs in this same call.
	var count := roundi(seconds / step)
	for index in range(count):
		if int(arena.flow_state) != FLOW_PLAYING:
			return
		arena.advance_frame(step)


func mode_constants() -> Dictionary:
	var constants: Dictionary = (session.get_script() as Script).get_script_constant_map()
	return constants.get("Mode", {})


func survival_events_absent(arena: Node) -> bool:
	# Every Endless OPTIONAL event producer and its presentation, read from the
	# live owners, and no boss event before the 5:00 finale.
	# Patch 2: the side-panel boss line is now EXPECTED (it counts down to the
	# Timed finale), so it is no longer part of "absent"; the authored Timed
	# timeline is covered by tests/regression/timed_survival_events.gd.
	var ok := true
	ok = ok and arena.encounters.is_empty() and arena.encounter_root.get_child_count() == 0
	ok = ok and arena.areas.model.portals.is_empty() and arena.areas.get_portal_point() == null
	ok = ok and int(arena.areas.model.discovery_attempts) == 0 and is_zero_approx(float(arena.areas.model.discovery_elapsed))
	ok = ok and not bool(arena.areas.get_hud_state(&"").visible) and not bool(arena.areas.portal.visible)
	ok = ok and int(arena.oases.sites_created) == 0 and arena.oases.get_site_position() == null
	ok = ok and int(arena.oases.model.rolls) == 0 and not bool(arena.oases.is_active())
	ok = ok and (arena.discovery.field.sites as Dictionary).is_empty() and (arena.discovery.field.placements as Dictionary).is_empty()
	ok = ok and not bool(arena.bosses.is_event_active()) and arena.bosses.get_boss() == null
	ok = ok and int(arena.bosses.warnings_started) == 0 and int(arena.bosses.bosses_spawned) == 0
	ok = ok and int(arena.bosses.optional_events_started) == 0 and arena.bosses.get_locator_point() == null
	ok = ok and not bool(arena.hud.boss_banner.visible)
	ok = ok and not bool(arena.hud.oasis_label.visible) and not bool(arena.hud.portal_progress.visible)
	ok = ok and arena.hud.find_child("CisternObjective", true, false) == null
	ok = ok and int(arena.run_state.pending_level_ups) == 0
	return ok


# -------------------------------------------------------------- policy --

func _test_policy_data() -> void:
	var modes := mode_constants()
	check(int(modes.get("ENDLESS", -1)) == RunModePolicy.MODE_ENDLESS
		and int(modes.get("SURVIVAL", -1)) == RunModePolicy.MODE_SURVIVAL,
		"RunModePolicy mirrors RunSession.Mode exactly")
	var endless := RunModePolicy.for_mode(MODE_ENDLESS)
	check(endless.scheduled_boss_events and endless.optional_events and endless.excluded_upgrade_stats.is_empty()
		and is_equal_approx(endless.director_pacing_scale, 1.0) and not endless.is_survival(),
		"Endless keeps every event, every upgrade and the real director clock")
	var survival := RunModePolicy.for_mode(MODE_SURVIVAL)
	# Patch 2 (intentional): Timed keeps the Endless optional events OFF but now
	# has its own timeline and ONE scheduled finale boss at the timer.
	check(survival.scheduled_boss_events and not survival.optional_events and survival.is_survival()
		and survival.timed_events and is_zero_approx(survival.finale_lead_seconds),
		"Timed Survival: optional events off, own timeline, finale boss at the timer")
	check(survival.excluded_upgrade_stats == PackedStringArray(["insight_rank"]),
		"Timed Survival excludes exactly the Insight stat")
	check(is_equal_approx(survival.director_pacing_scale, 2.0), "Timed Survival paces the director at 2x")
	# The schedule model without slots.
	var schedule := BossSchedule.new(null, true, 300.0)
	schedule.disable_scheduled_events()
	check(schedule.finished and not schedule.scheduled_events and not schedule.is_due(240.0) and not schedule.is_due(1.0e6)
		and is_equal_approx(schedule.seconds_until_next(10.0), -1.0), "a slot-less schedule is never due")
	check(schedule.start_event(240.0) == 0 and schedule.stage == 0, "a slot-less schedule cannot start an event")
	check(schedule.finale_settled() and not schedule.survival_requirement_met(299.9) and schedule.survival_requirement_met(300.0),
		"without a finale the Survival requirement is exactly the full time")
	var regular := BossSchedule.new(null, true, 300.0)
	check(regular.scheduled_events and not regular.finale_settled() and not regular.survival_requirement_met(400.0),
		"a schedule WITH a finale still needs the boss (unchanged rule)")


# -------------------------------------------------------------- pacing --

func _two_stage_map() -> MapDefinition:
	# Walkers from 0 s, Runners only from 100 s (pacing-clock seconds).
	var map := MapDefinition.new()
	map.id = &"pacing_probe"
	var early := EnemySpawnStage.new()
	early.start_time = 0.0
	early.enemies = [load(WALKER) as EnemyDefinition]
	early.weights = PackedFloat32Array([1.0])
	var late := EnemySpawnStage.new()
	late.start_time = 100.0
	late.enemies = [load(RUNNER) as EnemyDefinition]
	late.weights = PackedFloat32Array([1.0])
	map.spawn_stages = [early, late]
	return map


func _test_pacing_model() -> void:
	var rules: DirectorRules = load("res://data/run/standard_director_rules.tres")
	var dunes: MapDefinition = load(DUNES)
	var endless := SpawnBudget.new(rules, dunes, 7)
	var survival := SpawnBudget.new(rules, dunes, 7)
	survival.pacing_scale = 2.0
	check(is_equal_approx(endless.pacing_scale, 1.0) and is_equal_approx(endless.pacing_time(120.0), 120.0),
		"the Endless pacing clock is the real clock")
	check(is_equal_approx(survival.pacing_time(60.0), 120.0) and is_zero_approx(survival.pacing_time(0.0)),
		"the Survival pacing clock runs at 2x and starts at 0")
	survival.pacing_scale = 1000.0
	check(survival.pacing_scale <= SpawnBudget.MAX_PACING_SCALE, "the pacing scale is bounded")
	survival.pacing_scale = NAN
	check(is_equal_approx(survival.pacing_scale, 1.0), "a non-finite pacing scale falls back to real time")
	survival.pacing_scale = 2.0
	for seconds in [0.0, 30.0, 45.0, 60.0, 82.5, 120.0, 150.0]:
		check(dunes.get_stage(survival.pacing_time(seconds)) == dunes.get_stage(seconds * 2.0),
			"spawn stage at %.1f s Survival == Endless %.1f s" % [seconds, seconds * 2.0])
	check(dunes.get_stage(survival.pacing_time(60.0)) != dunes.get_stage(60.0),
		"the 60 s Survival stage is already the 120 s Endless stage")
	# Income through the real advance(): same step, same live count.
	var e0 := SpawnBudget.new(rules, dunes, 11)
	var s0 := SpawnBudget.new(rules, dunes, 11)
	s0.pacing_scale = 2.0
	e0.advance(0.05, 0.0, 0)
	s0.advance(0.05, 0.0, 0)
	check(is_equal_approx(s0.points_earned, e0.points_earned) and is_equal_approx(s0.points_earned, rules.base_points_per_second * 0.05),
		"the initial spawn income is unchanged (no permanent 2x burst)")
	var e120 := SpawnBudget.new(rules, dunes, 11)
	var s60 := SpawnBudget.new(rules, dunes, 11)
	s60.pacing_scale = 2.0
	e120.advance(0.05, 120.0, 0)
	s60.advance(0.05, 60.0, 0)
	check(is_equal_approx(s60.points_earned, e120.points_earned),
		"Survival income at 60 s equals Endless income at 120 s (%.4f / %.4f)" % [s60.points_earned, e120.points_earned])
	var e60 := SpawnBudget.new(rules, dunes, 11)
	e60.advance(0.05, 60.0, 0)
	check(s60.points_earned > e60.points_earned, "Survival income at 60 s is above Endless income at 60 s")
	var e_long := SpawnBudget.new(rules, dunes, 11)
	e_long.advance(0.5, 60.0, 0)
	check(is_equal_approx(e_long.points_earned, e_long.points_per_second(60.0) * rules.max_frame_delta),
		"the credited step stays max_frame_delta (the scale never multiplies delta)")
	# Stage composition through the real planning path (a two-stage probe map).
	var probe := _two_stage_map()
	var walker_id := (load(WALKER) as EnemyDefinition).id
	var runner_id := (load(RUNNER) as EnemyDefinition).id
	var paced := SpawnBudget.new(rules, probe, 21)
	paced.pacing_scale = 2.0
	var plain := SpawnBudget.new(rules, probe, 21)
	var paced_ids := {}
	var plain_ids := {}
	var elapsed := 50.0
	while elapsed < 90.0:
		elapsed += 0.1
		for pick in paced.advance(0.1, elapsed, 0):
			paced_ids[(pick.definition as EnemyDefinition).id] = true
		for pick in plain.advance(0.1, elapsed, 0):
			plain_ids[(pick.definition as EnemyDefinition).id] = true
	check(paced_ids.has(runner_id) and not plain_ids.has(runner_id),
		"between 50 and 90 real seconds only the paced director reaches the 100 s stage")
	check(plain_ids.has(walker_id) and plain_ids.size() == 1, "the real-clock director stays in the early stage")


func _test_real_time_scaling_model() -> void:
	# Health, elite chance and XP must use the REAL time (no doubled scaling).
	var rules := DirectorRules.new()
	rules.health_scale_start_seconds = 0.0
	rules.health_growth_per_minute = 1.0
	rules.health_growth_quadratic = 0.0
	rules.health_quantum = 0.01
	rules.elite_start_seconds = 30.0
	rules.elite_chance_per_minute = 30.0
	rules.max_elite_chance = 0.5
	rules.base_points_per_second = 20.0
	var probe := _two_stage_map()
	var survival := SpawnBudget.new(rules, probe, 5)
	survival.pacing_scale = 2.0
	var picks := 0
	var health_real := true
	var xp_real := true
	var elapsed := 0.0
	while elapsed < 29.5:
		elapsed += 0.1
		for pick in survival.advance(0.1, elapsed, 0):
			picks += 1
			var curve := 1.0 + elapsed / 60.0
			if absf(float(pick.health_multiplier) - curve) > 0.011:
				health_real = false
			var definition: EnemyDefinition = pick.definition
			if int(pick.xp_reward) != survival.xp_for(definition.xp_reward, elapsed, bool(pick.elite)):
				xp_real = false
	check(picks > 20, "the probe produced arrivals (%d)" % picks)
	check(survival.elites_spawned == 0, "no elite before 30 REAL seconds although the pacing clock passed 30 s")
	check(health_real, "every arrival's health follows the real-time curve, not the pacing clock")
	check(xp_real, "every arrival's XP is computed from the real time")
	var control := SpawnBudget.new(rules, probe, 5)
	elapsed = 31.0
	while elapsed < 60.0:
		elapsed += 0.1
		control.advance(0.1, elapsed, 0)
	check(control.elites_spawned > 0, "the elite rule itself is active after 30 real seconds (control)")
	check(survival.difficulty_level(65.0) == 3, "the HUD difficulty uses real time (65 s -> 3)")


# ------------------------------------------------------- survival events --

func _test_survival_has_no_events() -> void:
	var arena: Node = await new_arena(0, MODE_SURVIVAL)
	var policy: RunModePolicy = arena.mode_policy
	# Patch 2 (intentional): the finale slot exists (scheduled_boss_events).
	check(policy.is_survival() and not policy.optional_events and policy.scheduled_boss_events and policy.timed_events,
		"the Survival arena built the Timed Survival policy")
	check(not bool(arena.areas.is_travel_enabled()) and not bool(arena.oases.accepting)
		and not bool(arena.oasis.events_enabled) and not bool(arena.discovery.events_enabled),
		"travel, oasis and Insight owners received the policy")
	# Patch 2 (intentional): exactly ONE Survival finale slot at 5:00, never
	# the Endless slot table; summons stay refused.
	check(bool(arena.bosses.schedule.scheduled_events) and bool(arena.bosses.schedule.survival)
		and is_equal_approx(float(arena.bosses.schedule.next_event_time), 300.0)
		and not bool(arena.bosses.optional_events_enabled), "the boss director holds only the 5:00 finale and refuses summons")
	check(is_equal_approx(float(arena.director.model.pacing_scale), 2.0), "the director paces at 2x")
	# Patch 2 (intentional): the objective names the finale boss.
	check(String(arena.hud.mode_label.text) == LocText.translate("SURVIVE 5 MIN + SLAY THE BOSS"),
		"the HUD objective names the timer and the finale boss")
	check(survival_events_absent(arena), "no event producer or marker exists at the start")
	# Even a forced Insight rank builds no site in this mode.
	arena.run_state.insight.set_rank(3)
	paused = true
	var clean := true
	for block in range(59):
		advance_active(arena, 5.0)
		if not survival_events_absent(arena) or int(arena.flow_state) != FLOW_PLAYING:
			clean = false
			break
	paused = false
	check(clean and arena.elapsed_time > 294.0 and arena.elapsed_time < 300.0,
		"295 active seconds pass without any optional event, early boss, marker or prompt (%.1f s)" % arena.elapsed_time)
	# The real (debug-gated) entry points are refused as well.
	arena.travel.debug_enabled = true
	check(not bool(arena.travel.debug_travel_now(true)) and arena.get_area_id() == &"surface",
		"travel to the Cistern is impossible (no portal exists)")
	arena.areas.debug_discover_now()
	paused = true
	arena.advance_frame(0.05)
	paused = false
	check(arena.areas.model.portals.is_empty(), "a forced discovery places no portal")
	check(not bool(arena.oases.debug_spawn_now()) and int(arena.oases.sites_created) == 0, "the oasis cannot be spawned")
	arena.discovery.debug_enabled = true
	check(not bool(arena.discovery.debug_visit(&"memory_cache")) and not bool(arena.discovery.try_interaction()),
		"Insight sites cannot be visited or examined")
	check(String(arena.interaction_block_reason()) == MODE_REASON, "the interaction blocker names the mode")
	check(String(arena.optional_boss.summon_block_reason()) == MODE_REASON
		and String(arena.bosses.optional_block_reason(arena.elapsed_time)) == MODE_REASON,
		"the optional summon is refused with the mode reason")
	check(not bool(arena.bosses.begin_optional_event(arena.elapsed_time, Vector3.ZERO, &"insight.thirsting_saint",
		arena.run_state.insight)) and int(arena.bosses.optional_events_started) == 0, "the optional event cannot begin")
	# Patch 2 (intentional): the former "a forced scheduled boss is refused"
	# check is superseded; the only scheduled boss is the 5:00 finale (its
	# start, retry and kill are covered by timed_survival_events.gd).
	paused = true
	arena.advance_frame(0.05)
	paused = false
	check(not bool(arena.bosses.is_event_active()) and int(arena.bosses.warnings_started) == 0
		and is_equal_approx(float(arena.bosses.schedule.next_event_time), 300.0),
		"no boss event before the 5:00 finale")
	check(survival_events_absent(arena) and int(arena.flow_state) == FLOW_PLAYING, "still nothing after the refused entries")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


func _test_endless_keeps_events() -> void:
	var arena: Node = await new_arena(0, MODE_ENDLESS)
	var policy: RunModePolicy = arena.mode_policy
	check(not policy.is_survival() and policy.optional_events and policy.scheduled_boss_events,
		"the Endless arena keeps the Endless policy")
	check(arena.encounters.size() == 2 and bool(arena.areas.is_travel_enabled()) and bool(arena.oases.accepting)
		and bool(arena.discovery.events_enabled) and bool(arena.bosses.optional_events_enabled),
		"Endless binds its encounters and keeps travel, oasis, Insight and summons")
	check(bool(arena.bosses.schedule.scheduled_events) and is_equal_approx(float(arena.bosses.schedule.next_event_time), 300.0),
		"Endless keeps its first boss slot at 5:00")
	check(is_equal_approx(float(arena.director.model.pacing_scale), 1.0), "Endless uses the real director clock")
	check(String(arena.hud.mode_label.text) == LocText.translate("ENDLESS"), "the Endless HUD label is unchanged")
	check(arena.player.upgrades.is_eligible(INSIGHT_CARD), "Endless still offers Dune Sight")
	check(String(arena.interaction_block_reason()) == "" and String(arena.optional_boss.summon_block_reason()) != MODE_REASON,
		"Endless interactions carry no mode refusal")
	paused = true
	advance_active(arena, 125.0)
	paused = false
	check(int(arena.areas.model.discovery_attempts) > 0 or not (arena.areas.model.portals as Dictionary).is_empty(),
		"Endless quicksand discovery still rolls after 90 s")
	check(float(arena.oases.model.eligible_seconds) > 0.0 or int(arena.oases.model.rolls) > 0 or int(arena.oases.sites_created) > 0,
		"the Endless oasis model still advances")
	check(is_equal_approx(float(arena.director.get_pacing_time()), float(arena.elapsed_time)),
		"the Endless pacing clock equals the run clock")
	paused = true
	arena.elapsed_time = 299.95
	arena.advance_frame(0.1)
	paused = false
	check(int(arena.flow_state) == FLOW_PLAYING and bool(arena.bosses.is_event_active()),
		"Endless never wins at 5:00 and still starts its scheduled boss")
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


# ------------------------------------------------------------ victory --

func _test_victory_timing_and_clock() -> void:
	var arena: Node = await new_arena(1, MODE_SURVIVAL)
	paused = true
	var start: float = arena.elapsed_time
	advance_active(arena, 10.0)
	check(is_equal_approx(float(arena.elapsed_time) - start, 10.0), "the run clock advances by real deltas (+10.0 s)")
	check(is_equal_approx(float(arena.director.get_pacing_time()), 2.0 * float(arena.elapsed_time)),
		"the director pacing clock reads twice the run clock")
	arena.elapsed_time = 299.0
	arena.advance_frame(0.5)
	check(int(arena.flow_state) == FLOW_PLAYING and is_equal_approx(float(arena.elapsed_time), 299.5),
		"no win before the full survival time")
	arena.advance_frame(0.6)
	# Patch 2 (intentional): 5:00 starts the finale instead of winning; the
	# clock is not clamped (overtime) and nothing is recorded.
	check(int(arena.flow_state) == FLOW_PLAYING and is_equal_approx(float(arena.elapsed_time), 300.1)
		and bool(arena.bosses.is_event_active()), "Timed Survival is NOT won at 5:00 by time alone: the finale starts")
	paused = false
	await frames(4)
	check(int(arena.flow_state) == FLOW_PLAYING, "still no result a few frames later")
	var details: Dictionary = arena.get_result_details()
	check(int(details.get("bosses_defeated", -1)) == 0 and bool(details.get("survival", false)) and int(arena.boss_kills) == 0
		and not bool(arena.victory_secured), "no boss kill, no victory")
	check(int(arena.results_shown) == 0, "no result is shown")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


func _test_pause_freezes_pacing() -> void:
	var arena: Node = await new_arena(0, MODE_SURVIVAL, true)
	paused = true
	advance_active(arena, 3.0)
	paused = false
	check(arena.flow.request(RunFlow.State.PAUSED) and int(arena.flow_state) == FLOW_PAUSED, "the run pauses")
	var model: SpawnBudget = arena.director.model
	var earned := model.points_earned
	var ticks := model.ticks
	var clock: float = arena.elapsed_time
	var pacing: float = arena.director.get_pacing_time()
	var spawned: int = arena.director.spawned_count
	for index in range(20):
		arena.advance_frame(1.0)
	await frames(3)
	check(is_equal_approx(model.points_earned, earned) and model.ticks == ticks and int(arena.director.spawned_count) == spawned,
		"pause freezes director income, ticks and arrivals")
	check(is_equal_approx(float(arena.elapsed_time), clock) and is_equal_approx(float(arena.director.get_pacing_time()), pacing),
		"pause freezes the run clock and the pacing clock")
	check(arena.flow.request(RunFlow.State.PLAYING), "the run resumes")
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


func _test_arena_pacing_and_limits() -> void:
	var arena: Node = await new_arena(0, MODE_SURVIVAL, true)
	var director: Node = arena.director
	var cap: int = int(director.max_enemies)
	check(cap == DirectorRules.SHIPPED_MAX_LIVE_ENEMIES, "Timed Survival runs the shipped 240 cap")
	paused = true
	arena.elapsed_time = 60.0
	arena.advance_frame(0.05)
	check(is_equal_approx(float(director.get_pacing_time()), 120.1), "the arena hands the real time; the director paces it to 2x")
	var dunes: MapDefinition = load(DUNES)
	var planned: Variant = (director.model as SpawnBudget).next_pick.get("definition", null)
	if planned is EnemyDefinition:
		check(dunes.get_stage(120.1).enemies.has(planned), "planned arrivals come from the paced 120 s stage")
	check(int(arena.difficulty_level) == 3, "the HUD difficulty keeps real time at 60 s")
	# Pre-fill close to the cap, then let the paced director run at 200 s.
	var walker: EnemyDefinition = load(WALKER)
	var placed := 0
	var index := 0
	while int(director.live_enemy_count()) < cap - 10 and index < 2000:
		var spot := Vector3(30.0 + float(index % 20) * 2.0, 0.0, -20.0 + floorf(float(index) / 20.0) * 2.0)
		index += 1
		if director.spawn_definition(walker, {}, spot) != null:
			placed += 1
	check(placed > 0 and int(director.live_enemy_count()) == cap - 10,
		"the arena holds %d actors before the paced run" % (cap - 10))
	arena.elapsed_time = 200.0
	var per_call_ok := true
	var live_ok := true
	var max_ticks: int = (director.model as SpawnBudget).rules.max_spawns_per_tick
	for frame in range(100):
		var before: int = int(director.spawned_count)
		arena.advance_frame(0.1)
		if int(director.spawned_count) - before > max_ticks:
			per_call_ok = false
		if int(director.live_enemy_count()) > cap:
			live_ok = false
	paused = false
	check(per_call_ok, "no frame creates more than max_spawns_per_tick (%d) arrivals" % max_ticks)
	check(live_ok and int(director.live_enemy_count()) <= cap, "live enemies never exceed the shipped cap")
	check(int((director.model as SpawnBudget).cap_blocked_ticks) > 0, "the paced director meets the cap and waits (no overflow)")
	check((director.model as SpawnBudget).points <= (director.model as SpawnBudget).get_reserve_cap() + 0.0001,
		"the bank stays within the reserve cap")
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


# ------------------------------------------------------------ Insight --

func _offer_loop(arena: Node, levels: int) -> Dictionary:
	# Queue `levels` real level-ups and resolve them through the real modal
	# with the first card. Returns {"offers": n, "insight": bool}.
	var offers := 0
	var saw_insight := false
	for index in range(levels):
		arena.run_state.grant_bonus_level()
	arena.check_level_up()
	await frames(3)
	for step in range(levels + 2):
		if int(arena.flow_state) != FLOW_UPGRADE or arena.level_ups.current_offer.is_empty():
			break
		var offer: Array[StringName] = arena.level_ups.current_offer.duplicate()
		offers += 1
		if offer.has(INSIGHT_CARD):
			saw_insight = true
		arena.level_ups.choose(offer[0])
	await frames(2)
	return {"offers": offers, "insight": saw_insight}


func _test_insight_exclusion() -> void:
	check(Characters.DEFINITIONS.size() >= 3, "every shipped character is covered (%d)" % Characters.DEFINITIONS.size())
	for character in range(Characters.DEFINITIONS.size()):
		var arena: Node = await new_arena(character, MODE_SURVIVAL)
		var upgrades: UpgradeState = arena.player.upgrades
		check(upgrades.get_definition(INSIGHT_CARD) != null, "character %d: Dune Sight is in the pool (data unchanged)" % character)
		check(upgrades.check_rank_up(INSIGHT_CARD) == UpgradeState.REASON_MODE_EXCLUDED,
			"character %d: Dune Sight is mode-excluded" % character)
		check(not bool(arena.player.apply_upgrade(INSIGHT_CARD)) and upgrades.get_rank(INSIGHT_CARD) == 0,
			"character %d: a crafted Dune Sight submission is refused at the boundary" % character)
		# Many seeded offers on a model with the same exclusion, played forward.
		var model := UpgradeState.new(arena.player.character)
		model.set_excluded_stats(arena.mode_policy.excluded_upgrade_stats)
		var rng := RandomNumberGenerator.new()
		rng.seed = 9000 + character
		var drawn := 0
		var clean := true
		for draw in range(60):
			var offer: Array[StringName] = model.generate_offers(rng, 3)
			if offer.is_empty():
				break
			drawn += 1
			if offer.has(INSIGHT_CARD):
				clean = false
			model.apply(offer[0])
		check(drawn == 60 and clean, "character %d: 60 seeded offers never contain Dune Sight" % character)
		check(not model.get_eligible_ids().is_empty(), "character %d: the offer pool never runs dry (Mastery remains)" % character)
		# Real queued level-ups through the real modal.
		var result: Dictionary = await _offer_loop(arena, 12)
		check(int(result.offers) == 12 and not bool(result.insight),
			"character %d: 12 queued real level-ups resolve without a Dune Sight card" % character)
		check(int(arena.run_state.pending_level_ups) == 0 and int(arena.flow_state) == FLOW_PLAYING,
			"character %d: no empty or stuck modal" % character)
		change_scene_to_file(TITLE_SCENE)
		await frames(6)


func _test_restart_keeps_policy() -> void:
	var arena: Node = await new_arena(2, MODE_SURVIVAL)
	arena.toggle_pause()
	check(int(arena.flow_state) == FLOW_PAUSED, "the Survival run pauses for Restart")
	arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != arena and fresh.has_method("advance_frame"), "Restart created a fresh arena")
	if fresh.has_method("advance_frame"):
		var policy: RunModePolicy = fresh.mode_policy
		check(policy.is_survival() and int(session.selected_mode) == MODE_SURVIVAL, "Restart keeps Timed Survival")
		check(fresh.player.upgrades.check_rank_up(INSIGHT_CARD) == UpgradeState.REASON_MODE_EXCLUDED,
			"Dune Sight stays excluded after Restart")
		check(fresh.encounters.is_empty() and not bool(fresh.areas.is_travel_enabled()) and not bool(fresh.oases.accepting),
			"Restart rebuilds the event-free policy")
		fresh.director.spawning_enabled = false
		var result: Dictionary = await _offer_loop(fresh, 6)
		check(int(result.offers) == 6 and not bool(result.insight), "level-ups after Restart contain no Dune Sight")
	paused = false
	session.selected_mode = MODE_ENDLESS
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
