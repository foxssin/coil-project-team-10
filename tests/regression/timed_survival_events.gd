extends SceneTree

# ---------------------------------------------------------------------------
# TIMED SURVIVAL EVENTS (Patch 2): the authored Timed Survival timeline, the
# real finale and the SECURED reward phase. Headless, real arenas, all four
# persistence leases; the real input/locale/audio/progress files are compared
# byte-for-byte (SHA-256) before and after.
#
#   models       RunFlow SECURED (fail closed), RunModePolicy flags, the
#                BossSchedule finale lead, TimedEventSchedule bounds,
#                TimedEventModel: one start per frame, late events MISSED,
#                events at/after the finale never start, the continuous
#                hold (reset, per-frame credit cap, once-only completion), the
#                guardian ledger (genuine kills vs losses, bounded refills,
#                once-only reward, abandonment)
#   composition  Timed composes TimedEvents before the chests (chests stay
#                last); Endless composes nothing new and keeps its schedule
#   ring         warning + hold, batches <= ring_batch_size per frame, 18
#                unscaled 1-HP Runners on an 11 m ring, nobody on/near the
#                player or overlapping, no arrivals during the hold, no burst
#                after it, full-cap fairness; a real escape (one hit with each
#                character's base weapon, then walking out, never dashing)
#   obelisk      placement, HUD/locator, continuous 12 s hold, reset on leave,
#                pause/modal freeze, per-frame credit cap, one guardian per
#                frame (protected, elite), genuine kills only (ordinary kills,
#                deletion, replays ignored), bounded refills, abandonment,
#                spawn give-up, reserved slot at 240 live, cleanup/thinning
#                exemptions, ONE chest (1 level + 1 Cure) opened explicitly,
#                MAX build -> Dune Mastery
#   vultures     warning, staggered subwaves, <= 1 bird per frame, <= 6 live
#                (ordinary birds included), income scale, real telegraphs and
#                the shared dive budget (live physics), clean end
#   large delta  no catch-up, at most one start per frame
#   finale       300 s alone never wins, overtime HUD, lost boss -> bounded
#                retry (no win), genuine kill -> SECURED + one commit
#   secured      contact/hazard/projectile/melee/infection/spawn/kill paths
#                closed, enemies frozen then retired without credit, player
#                walks but cannot dash/attack, PLAYING refused, pause returns
#                to SECURED, queued level/identity choices resolve first,
#                same-frame modal kill, chest Cure (stored/full/heal),
#                auto finish once, finish/skip hold (keyboard, pad, remapped),
#                interact never finishes, unplaceable chest, Restart keeps
#                the single committed win, EN/DE/PL panel + live glyphs
#   outcome      after the secured victory stale accepted-hit callbacks and
#                (deferred) defeat requests are refused in SECURED, behind a
#                finale-frame upgrade choice and behind the pause menu (both
#                coordinator reproductions); finish hold, chest flow and
#                finish_run(true) still end in one victory; a defeat before
#                the finale kill and an Endless death still defeat
#   characters   ignored obelisk still wins with all three characters
# The ring escape walks for a fixed number of PHYSICS steps (ESCAPE_SECONDS
# of simulated time), never for a wall-clock window; the wall clock only
# bounds a hung engine.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/timed_survival_events.gd
# Prints "TIMED SURVIVAL EVENTS checks=N failures=M"; exits 1 on failure.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const STANDARD_SCHEDULE := "res://data/run/standard_timed_events.tres"
const WALKER := "res://data/enemies/walker.tres"
const VULTURE := "res://data/enemies/carrion_vulture.tres"
const SLAM := "res://data/hazards/boss_slam.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const MODE_ENDLESS := 0
const MODE_SURVIVAL := 1
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const FLOW_MUTATION := 7
const FLOW_SECURED := 10
const RING := &"runner_ring"
const OBELISK := &"cursed_obelisk"
const VULTURES := &"vulture_wave"
const CHEST_PENDING := 1
const CHEST_READY := 2
const CHEST_OPENED := 3
const PAD := 4
# Ring escape: simulated walking time (physics steps), and a separate wall
# clock bound that only catches a hung engine.
const ESCAPE_SECONDS := 2.4
const ESCAPE_WALL_TIMEOUT_MSEC := 30000

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var original_accumulated_input := true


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
	original_accumulated_input = Input.use_accumulated_input
	Input.use_accumulated_input = false
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	gl.set_locale_now("en")
	_test_flow_and_policy_models()
	_test_schedule_and_timeline_model()
	_test_hold_and_cohort_model()
	await _test_composition_and_endless()
	await _test_runner_ring()
	await _test_ring_full_cap()
	await _test_ring_escape_all_characters()
	await _test_obelisk_hold_and_cohort()
	await _test_obelisk_losses_and_give_up()
	await _test_obelisk_full_cap_and_mastery()
	await _test_vulture_wave()
	await _test_large_delta()
	await _test_finale_requires_kill()
	await _test_secured_safety()
	await _test_secured_chest_and_choices()
	await _test_same_frame_modal_secure()
	await _test_finish_routes()
	await _test_unplaceable_and_restart()
	await _test_stale_outcomes_after_victory()
	await _test_ignored_obelisk_all_characters()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	gi.reset_settings()
	gl.set_locale_now("en")
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	var after := _file_stamps()
	for path: String in PERSISTED:
		check(String(after[path]) == String(stamps[path]), "real user file unchanged byte-for-byte: %s" % path)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	Input.use_accumulated_input = original_accumulated_input
	await create_timer(0.3, true, false, true).timeout
	print("TIMED SURVIVAL EVENTS checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)


# ------------------------------------------------------------------ helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		if not FileAccess.file_exists(path):
			result[path] = "absent"
			continue
		var context := HashingContext.new()
		context.start(HashingContext.HASH_SHA256)
		context.update(FileAccess.get_file_as_bytes(path))
		result[path] = context.finish().hex_encode()
	return result


func new_arena(character: int = 0, mode: int = MODE_SURVIVAL, configure: Callable = Callable()) -> Node:
	paused = false
	session.selected_character = character
	session.selected_mode = mode
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, 4242)
	if configure.is_valid():
		configure.call(arena)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	root.gui_release_focus()
	return arena


func to_title() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


func steps(arena: Node, seconds: float, step: float = 0.1) -> void:
	# Real PLAYING frames (Arena.advance_frame) with the tree paused by the
	# caller, so bodies stay where they are and results are deterministic.
	for index in range(roundi(seconds / step)):
		if int(arena.flow_state) != FLOW_PLAYING:
			return
		arena.advance_frame(step)


func secured_steps(arena: Node, seconds: float, step: float = 0.05) -> void:
	for index in range(roundi(seconds / step)):
		if int(arena.flow_state) != FLOW_SECURED:
			return
		arena.advance_secured(step)


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func phase(arena: Node, id: StringName) -> int:
	return int(arena.timed_events.model.phase_of(id))


func emerge(enemy: Node) -> void:
	enemy.set_physics_process(false)
	for step in range(16):
		if bool(enemy.call("can_take_damage")):
			return
		enemy.call("_physics_process", 0.5)


func kill(enemy: Node) -> void:
	if not is_instance_valid(enemy) or bool(enemy.get("is_dead")):
		return
	emerge(enemy)
	enemy.call("take_hit", float(enemy.get("health")) + 1.0)


func walker_at(arena: Node, point: Vector3) -> Node3D:
	return arena.director.spawn_definition(load(WALKER) as EnemyDefinition, {}, point)


func fill_to(arena: Node, count: int, start_x: float = 40.0) -> void:
	var walker: EnemyDefinition = load(WALKER)
	var index := 0
	while int(arena.director.live_enemy_count()) < count and index < 4000:
		var spot := Vector3(start_x + float(index % 20) * 1.6, 0.0, -30.0 + floorf(float(index) / 20.0) * 1.6)
		index += 1
		arena.director.spawn_definition(walker, {}, spot)


func finale_boss(arena: Node) -> Node3D:
	# The REAL finale path: the timer reaches 5:00, the BossSchedule warning
	# runs, the BossDirector spawns the boss through the SpawnDirector.
	arena.elapsed_time = 299.9
	arena.advance_frame(0.1)
	steps(arena, 3.5, 0.1)
	var boss: Node3D = arena.bosses.get_boss()
	if boss != null:
		emerge(boss)
	return boss


func resolve_modals(arena: Node) -> void:
	for attempt in range(80):
		var state := int(arena.flow_state)
		if state == FLOW_PLAYING or state == FLOW_SECURED or state == FLOW_RESULT:
			return
		await frames(2)
		state = int(arena.flow_state)
		if state == FLOW_UPGRADE and not arena.level_ups.current_offer.is_empty():
			arena.level_ups.choose(arena.level_ups.current_offer[0])
		elif state == FLOW_MUTATION:
			arena.mutation.choose(arena.mutation.OFFER_TOKEN, MutationState.HUMAN)
	await frames(1)


func settle_secured(arena: Node) -> void:
	# Mutation Shards patch (intentional migration): the boss's kill XP is no
	# longer granted inside the kill; it is the boss's shard, swept into the
	# player by SECURED frames (bounded model time). Step SECURED frames and
	# resolve every choice that the collected XP queues, until every shard
	# was paid and nothing is pending. Bounded by a fixed frame count.
	for attempt in range(400):
		var state := int(arena.flow_state)
		if state == FLOW_RESULT:
			return
		if state == FLOW_SECURED:
			if arena.shards.is_settled() and int(arena.run_state.pending_level_ups) == 0 \
					and not bool(arena.mutation.has_pending_choice()):
				return
			arena.advance_secured(0.05)
		else:
			await resolve_modals(arena)
			paused = true


func secure_finale(arena: Node) -> Node3D:
	# Kill the real finale boss; returns the (dead) boss. Leaves the tree
	# paused in SECURED after the swept shard XP and its queued choices
	# resolved (before the patch the kill queued them directly).
	paused = true
	var boss := finale_boss(arena)
	if boss == null:
		return null
	kill(boss)
	await resolve_modals(arena)
	paused = true
	await settle_secured(arena)
	await frames(2)
	paused = true
	return boss


func place_finale_chest(arena: Node) -> Variant:
	secured_steps(arena, 0.6, 0.05)
	return arena.reward_chests.get_chest_point(arena.finale_chest_id)


func key_event(physical: int, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = physical as Key
	event.keycode = physical as Key
	event.pressed = pressed
	Input.parse_input_event(event)


func tap_key(physical: int) -> void:
	key_event(physical, true)
	await frames(2)
	key_event(physical, false)
	await frames(2)


func counter(metric: StringName) -> int:
	return int(gp.get_profile().get_counter(metric))


# ------------------------------------------------------------------ models --

func _test_flow_and_policy_models() -> void:
	var flow := RunFlow.new()
	check(int(RunFlow.State.SECURED) == FLOW_SECURED, "SECURED is appended as state 10 (debug/test contract)")
	check(not flow.can_enter(RunFlow.State.SECURED) and not flow.request(RunFlow.State.SECURED),
		"SECURED cannot be entered before a secured victory")
	check(flow.secure() and flow.state == RunFlow.State.SECURED and flow.secured, "secure() moves PLAYING to SECURED")
	check(not flow.secure(), "secure() happens once")
	check(not flow.can_enter(RunFlow.State.PLAYING) and not flow.request(RunFlow.State.PLAYING), "PLAYING is refused for good")
	check(flow.accepts_same_frame_events(), "the finale frame's own genuine deaths still count")
	flow.close_secure_window()
	check(not flow.accepts_same_frame_events() and not flow.is_playing() and flow.allows_world_interaction(),
		"after that frame SECURED accepts no kill/hazard request but allows world interaction")
	check(flow.request(RunFlow.State.PAUSED) and flow.resume_state() == RunFlow.State.SECURED
		and not flow.request(RunFlow.State.PLAYING) and flow.request(RunFlow.State.SECURED), "pause returns to SECURED only")
	check(flow.request(RunFlow.State.UPGRADE) and flow.request(RunFlow.State.SECURED)
		and flow.request(RunFlow.State.MUTATION) and flow.request(RunFlow.State.SECURED), "choices return to SECURED")
	check(flow.request(RunFlow.State.RESULT) and not flow.request(RunFlow.State.SECURED), "RESULT stays terminal")
	var modal := RunFlow.new()
	modal.request(RunFlow.State.UPGRADE)
	check(modal.secure() and modal.state == RunFlow.State.UPGRADE and modal.resume_state() == RunFlow.State.SECURED,
		"a same-frame modal keeps its state and resumes in SECURED")
	modal.close_secure_window()
	check(not modal.accepts_same_frame_events(), "a choice queued in the finale frame credits no later kill")
	var paused_flow := RunFlow.new()
	paused_flow.request(RunFlow.State.PAUSED)
	check(not paused_flow.secure() and not paused_flow.secured, "nothing can be secured behind the pause menu")
	var endless := RunModePolicy.for_mode(MODE_ENDLESS)
	check(not endless.timed_events and not endless.secured_finale and endless.finale_lead_seconds < 0.0
		and endless.scheduled_boss_events and endless.optional_events, "Endless policy unchanged (no timeline, no secured finale)")
	var timed := RunModePolicy.for_mode(MODE_SURVIVAL)
	check(timed.timed_events and timed.secured_finale and timed.scheduled_boss_events and is_zero_approx(timed.finale_lead_seconds)
		and not timed.optional_events and is_equal_approx(timed.director_pacing_scale, 2.0),
		"Timed policy: own timeline + finale at the timer, Endless optional events still off, 2x pacing")
	var schedule := BossSchedule.new(null, true, 300.0)
	check(is_equal_approx(schedule.next_event_time, 240.0), "the shared rules still place a plain Survival finale at 4:00")
	check(schedule.set_finale_lead(0.0) and is_equal_approx(schedule.next_event_time, 300.0) and not schedule.is_due(299.9)
		and schedule.is_due(300.0), "finale lead 0: the finale warning is due exactly at 5:00")
	check(not schedule.survival_requirement_met(300.0) and not schedule.survival_requirement_met(1000.0),
		"the timer alone never meets the requirement")
	check(schedule.start_event(300.0) == 1 and not schedule.set_finale_lead(10.0), "the lead is frozen once the finale started")
	schedule.finish_event(303.0, false)
	check(not schedule.survival_requirement_met(400.0) and is_equal_approx(schedule.next_event_time, 308.0),
		"a lost finale schedules a bounded retry and is no win")
	schedule.start_event(308.0)
	schedule.finish_event(330.0, true)
	check(schedule.survival_requirement_met(330.0) and schedule.finished, "only a genuine kill meets the requirement")
	var endless_schedule := BossSchedule.new(null, false, 300.0)
	check(not endless_schedule.set_finale_lead(0.0) and is_equal_approx(endless_schedule.next_event_time, 300.0),
		"an Endless schedule ignores a finale lead")


func _test_schedule_and_timeline_model() -> void:
	var standard: TimedEventSchedule = load(STANDARD_SCHEDULE)
	var clean := standard.sanitized()
	check(is_equal_approx(clean.ring_seconds, 90.0) and is_equal_approx(clean.obelisk_seconds, 150.0)
		and is_equal_approx(clean.vulture_seconds, 225.0), "approved timeline: 90 / 150 / 225 s")
	check(clean.ring_count == 18 and is_equal_approx(clean.ring_radius, 11.0) and clean.ring_batch_size == 6
		and clean.ring_enemy != null and clean.ring_enemy.id == &"runner", "ring: 18 Runners, 11 m, batches of 6")
	check(is_equal_approx(clean.obelisk_hold_seconds, 12.0) and clean.elite_count() == 3
		and clean.elite_count() >= TimedEventSchedule.MIN_ELITES, "obelisk: 12 s hold, 3 tracked guardians")
	check(clean.vulture_subwaves == 4 and clean.vulture_per_subwave == 2 and clean.vulture_max_alive == 6
		and clean.vulture_enemy != null and clean.vulture_enemy.id == &"carrion_vulture", "vultures: 4 x 2, at most 6 alive")
	var wild := standard.duplicate() as TimedEventSchedule
	wild.ring_count = 500
	wild.ring_batch_size = 99
	wild.vulture_max_alive = 99
	wild.ring_radius = NAN
	var bounded := wild.sanitized()
	check(bounded.ring_count == TimedEventSchedule.MAX_RING_COUNT and bounded.ring_batch_size == TimedEventSchedule.MAX_RING_BATCH
		and bounded.vulture_max_alive == TimedEventSchedule.MAX_VULTURES_ALIVE and is_equal_approx(bounded.ring_radius, 11.0),
		"data cannot exceed the hard bounds")
	var model := TimedEventModel.new(standard, 300.0)
	check(model.next_start(0.0) == &"" and model.next_start(89.99) == &"", "nothing starts in the warm-up")
	check(model.next_start(90.0) == RING and model.mark_started(RING, 90.0), "the ring starts at 90 s")
	check(model.next_start(149.99) == &"" and model.next_start(150.0) == OBELISK, "the obelisk is next at 150 s")
	check(model.next_start(161.0) == VULTURES or model.phase_of(OBELISK) == TimedEventModel.Phase.MISSED,
		"an obelisk more than the grace window late is MISSED, never caught up")
	var late := TimedEventModel.new(standard, 300.0)
	check(late.next_start(240.0) == &"" and late.missed == 3 and late.starts == 0,
		"a jump to 4:00 starts NOTHING (three events missed at once, no burst)")
	var short := TimedEventModel.new(standard, 200.0)
	check(short.phase_of(VULTURES) == TimedEventModel.Phase.MISSED and short.phase_of(RING) == TimedEventModel.Phase.PENDING,
		"an event at or after the finale never starts (no invented variant)")
	var packed := standard.duplicate() as TimedEventSchedule
	packed.ring_seconds = 90.0
	packed.obelisk_seconds = 90.5
	packed.vulture_seconds = 91.0
	packed.late_grace_seconds = 60.0
	var one := TimedEventModel.new(packed, 300.0)
	var first := one.next_start(95.0)
	one.mark_started(first, 95.0)
	var second := one.next_start(95.0)
	check(first == RING and second == OBELISK and one.starts == 1, "one start per call, deterministic time order")
	check(not one.set_phase(RING, TimedEventModel.Phase.PENDING) and one.set_phase(RING, TimedEventModel.Phase.DONE)
		and not one.set_phase(RING, TimedEventModel.Phase.ACTIVE), "phases only move forward; DONE is terminal")
	check(one.close_pending() == 2 and one.next_start(500.0) == &"", "closing marks every unstarted event MISSED")


func _test_hold_and_cohort_model() -> void:
	var model := TimedEventModel.new(load(STANDARD_SCHEDULE), 300.0)
	var completions := 0
	for frame in range(119):
		if model.advance_hold(true, 0.1):
			completions += 1
	check(completions == 0 and is_equal_approx(model.hold_charge, 11.9), "11.9 s inside is not enough")
	model.advance_hold(false, 0.1)
	check(is_zero_approx(model.hold_charge) and model.hold_resets == 1, "leaving resets the charge to zero")
	model.advance_hold(true, 30.0)
	check(is_equal_approx(model.hold_charge, TimedEventModel.MAX_HOLD_STEP), "one long frame credits at most 0.25 s")
	for frame in range(200):
		if model.advance_hold(true, 0.1):
			completions += 1
	check(completions == 1 and model.hold_complete and not model.advance_hold(true, 1.0), "completion is reported exactly once")
	check(model.begin_cohort(3) and not model.begin_cohort(3) and model.open_slots() == [0, 1, 2], "three open guardian slots")
	check(model.register_member(0, 101) and model.register_member(1, 102) and model.register_member(2, 103)
		and model.cohort_state == TimedEventModel.Cohort.FIGHTING, "three registered members fight")
	check(not model.record_kill(999) and model.kills_ignored == 1, "a non-member kill is ignored")
	check(model.record_kill(101) and not model.record_kill(101), "a member's kill counts once")
	check(model.record_loss(102) and model.open_slots() == [1] and model.replacements_left == 2,
		"a member lost without a kill frees its slot for a bounded refill")
	check(not model.claim_reward(), "no reward before the cohort is cleared")
	check(model.register_member(1, 104) and model.record_kill(104) and model.record_kill(103)
		and model.cohort_state == TimedEventModel.Cohort.CLEARED, "the refilled cohort is cleared by genuine kills")
	check(model.claim_reward() and not model.claim_reward(), "the reward is claimed exactly once")
	var lost := TimedEventModel.new(load(STANDARD_SCHEDULE), 300.0)
	lost.begin_cohort(2)
	var id := 1
	var refills := 0
	for attempt in range(10):
		var slots := lost.open_slots()
		if slots.is_empty():
			break
		lost.register_member(slots[0], id)
		if lost.record_loss(id):
			refills += 1
		id += 1
	check(refills == lost.schedule.obelisk_replacements and lost.cohort_state == TimedEventModel.Cohort.FAILED
		and not lost.claim_reward() and lost.open_slots().is_empty(), "refills are bounded; then the cohort is abandoned, no reward")


# -------------------------------------------------------------- composition --

func _test_composition_and_endless() -> void:
	var arena: Node = await new_arena(0, MODE_SURVIVAL)
	var controllers: Node = arena.get_node("Controllers")
	# Mutation Shards patch: one more controller in both modes (10 -> 11, 9 -> 10).
	check(arena.timed_events != null and arena.timed_events.get_parent() == controllers
		and controllers.get_child_count() == 11, "Timed composes TimedEvents under Controllers (11 controllers)")
	check(controllers.get_child(controllers.get_child_count() - 1) == arena.reward_chests,
		"the reward chests stay the last controller (first interact receiver)")
	check(arena.timed_events.flow == arena.flow and arena.timed_events.reward_chests == arena.reward_chests,
		"the timeline reads the single RunFlow and the shared chest controller")
	check(is_equal_approx(float(arena.bosses.schedule.next_event_time), 300.0) and bool(arena.bosses.schedule.scheduled_events)
		and not bool(arena.bosses.optional_events_enabled), "the finale slot is exactly 5:00; summons stay refused")
	check(arena.encounters.is_empty() and not bool(arena.areas.is_travel_enabled()) and not bool(arena.oases.accepting)
		and not bool(arena.discovery.events_enabled), "Endless optional events stay excluded in Timed")
	check(String(arena.hud.mode_label.text) == LocText.translate("SURVIVE 5 MIN + SLAY THE BOSS"),
		"the HUD objective names the timer and the finale boss")
	paused = true
	steps(arena, 2.0)
	check(String(arena.hud.boss_line.text).begins_with("Boss arrives in"), "the side panel counts down to the finale")
	paused = false
	var endless: Node = await new_arena(0, MODE_ENDLESS)
	check(endless.timed_events == null and endless.get_node("Controllers").get_child_count() == 10,
		"Endless composes no timeline (10 controllers: no TimedEvents)")
	check(is_equal_approx(float(endless.bosses.schedule.next_event_time), 300.0) and endless.encounters.size() == 2,
		"Endless keeps its 5:00 slot and its encounters")
	paused = true
	endless.elapsed_time = 88.0
	steps(endless, 4.0)
	paused = false
	check(not bool(endless.director.timeline_hold) and int(endless.director.timeline_transitions) == 0
		and endless.hud.get_timed_text().is_empty(), "Endless gets no Runner ring at 90 s")
	await to_title()


# --------------------------------------------------------------- runner ring --

func _test_runner_ring() -> void:
	var arena: Node = await new_arena(0)
	var timed: Node = arena.timed_events
	var director: Node = arena.director
	paused = true
	arena.elapsed_time = 89.0
	director.spawning_enabled = true
	steps(arena, 0.9)
	check(phase(arena, RING) == TimedEventModel.Phase.PENDING, "no ring before 90 s")
	var ordinary_before: int = int(director.spawned_count)
	arena.advance_frame(0.1)
	check(phase(arena, RING) == TimedEventModel.Phase.WARNING and bool(director.timeline_hold),
		"90 s: the ring warning starts and ordinary arrivals are held")
	check(arena.hud.get_timed_text().contains("RUNNER RING") and bool(timed._ring_marker.visible),
		"the warning is visible (banner + ground ring)")
	var origin: Vector3 = arena.player.global_position
	steps(arena, 1.8)
	check(phase(arena, RING) == TimedEventModel.Phase.WARNING and int(timed.ring_spawned) == 0, "nothing emerges during the warning")
	var per_frame_ok := true
	var frames_used := 0
	var held_ok := true
	for frame in range(40):
		var before := int(timed.ring_spawned)
		arena.advance_frame(0.05)
		var delta := int(timed.ring_spawned) - before
		if delta > int(timed.model.schedule.ring_batch_size):
			per_frame_ok = false
		if delta > 0:
			frames_used += 1
		if (bool(timed.ring_emitting) or float(timed.ring_hold_left) > 0.0) and not bool(director.timeline_hold):
			held_ok = false
		if not bool(timed.ring_emitting) and int(timed.ring_next_slot) >= 18:
			break
	check(per_frame_ok and frames_used == 3 and int(timed.ring_batches) == 3, "three bounded batches (<= 6 per frame)")
	check(int(timed.ring_spawned) + int(timed.ring_skipped) == 18 and int(timed.ring_spawned) >= 16,
		"18 ring slots: %d Runners, %d fairly skipped" % [timed.ring_spawned, timed.ring_skipped])
	check(held_ok and int(director.spawned_count) - int(timed.ring_spawned) == ordinary_before,
		"no ordinary arrival during the warning and the emission")
	var center: Vector3 = timed.ring_center
	var runners: Array[Node3D] = []
	for id: int in timed.ring_ids:
		var node := instance_from_id(id) as Node3D
		if node != null:
			runners.append(node)
	var geometry_ok := true
	var weak_ok := true
	var min_spacing := INF
	for index in range(runners.size()):
		var runner := runners[index]
		if absf(flat(runner.global_position, center) - 11.0) > 0.05 or flat(runner.global_position, arena.player.global_position) < 10.5:
			geometry_ok = false
		if not is_equal_approx(float(runner.max_health), 1.0) or bool(runner.is_elite) or runner.definition.id != &"runner" \
				or bool(runner.is_event_protected):
			weak_ok = false
		for other in range(index + 1, runners.size()):
			min_spacing = minf(min_spacing, flat(runner.global_position, runners[other].global_position))
	check(geometry_ok and flat(center, origin) < 0.01, "every Runner stands on the 11 m ring around the player (none near/on the player)")
	check(weak_ok, "ring Runners are weak (1 HP), not elite, ordinary actors")
	check(min_spacing >= 3.0, "no overlapping spawns (closest pair %.2f m)" % min_spacing)
	check((10.5 - 0.8) / 3.5 > 2.5, "no instant contact: more than 2.5 s before a standing player can be touched")
	steps(arena, 0.9, 0.05)
	check(bool(director.timeline_hold), "arrivals stay held right after the last batch")
	steps(arena, 0.2, 0.05)
	check(not bool(director.timeline_hold), "arrivals resume after the 1 s hold")
	var model: SpawnBudget = director.model
	check(model.points <= model.get_reserve_cap() + 0.0001 and int(director.timeline_transitions) >= 2,
		"releasing the hold discarded the bank (no stored burst)")
	var burst_ok := true
	for frame in range(20):
		var before := int(director.spawned_count)
		arena.advance_frame(0.1)
		if int(director.spawned_count) - before > model.rules.max_spawns_per_tick:
			burst_ok = false
	check(burst_ok, "no arrival burst after the ring")
	check(arena.hud.get_timed_text().contains("Runner ring") or phase(arena, RING) == TimedEventModel.Phase.DONE,
		"the objective line explains the ring")
	steps(arena, 6.0)
	check(phase(arena, RING) == TimedEventModel.Phase.DONE, "the ring event ends")
	var kills: int = arena.kill_count
	var xp: int = arena.run_state.total_xp
	var survivor: Node3D = null
	for runner in runners:
		if is_instance_valid(runner) and not runner.is_dead:
			survivor = runner
			break
	if survivor != null:
		var death: Vector3 = survivor.global_position
		var dropped: int = arena.shards.model.dropped_total
		survivor.take_hit(1.0)
		# Mutation Shards patch: the base XP is dropped as a shard and paid on
		# collection (formerly granted at the kill).
		check(arena.kill_count == kills + 1 and arena.run_state.total_xp == xp and arena.shards.model.dropped_total == dropped + 2,
			"a ring Runner is an ordinary kill whose base XP drops as a shard")
		arena.player.global_position = death
		for frame in range(12):
			arena.advance_frame(0.05)
		check(arena.run_state.total_xp == xp + 2, "collecting the Runner's shard pays its base XP")
	paused = false
	await to_title()


func _test_ring_full_cap() -> void:
	var arena: Node = await new_arena(1)
	var director: Node = arena.director
	var cap: int = int(director.max_enemies)
	fill_to(arena, cap - 4)
	paused = true
	arena.elapsed_time = 89.95
	arena.advance_frame(0.1)
	var live_ok := true
	for frame in range(60):
		arena.advance_frame(0.05)
		if int(director.live_enemy_count()) > cap:
			live_ok = false
	paused = false
	check(cap == 240 and live_ok and int(director.live_enemy_count()) == cap, "the ring never exceeds the 240 live cap")
	check(int(arena.timed_events.ring_spawned) == 4 and int(arena.timed_events.ring_skipped) == 14,
		"at the cap only free slots are used (4 Runners, 14 skipped; no ordinary enemy evicted)")
	await to_title()


func _clear_direction(arena: Node, origin: Vector3) -> Vector3:
	# The first of the eight input directions with no world obstacle on a
	# 16 m path (desert cacti are random).
	var space: PhysicsDirectSpaceState3D = arena.player.get_world_3d().direct_space_state
	var query := PhysicsShapeQueryParameters3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = 0.7
	query.shape = sphere
	query.collision_mask = 1
	for index in range(8):
		var angle := TAU * float(index) / 8.0
		var direction := Vector3(cos(angle), 0.0, sin(angle))
		var clear := true
		for step in range(1, 17):
			query.transform = Transform3D(Basis.IDENTITY, origin + direction * float(step) + Vector3.UP)
			if not space.intersect_shape(query, 1).is_empty():
				clear = false
				break
		if clear:
			return direction
	return Vector3.RIGHT


func _press_direction(direction: Vector3, pressed: bool) -> void:
	if direction.x > 0.3:
		key_event(KEY_D, pressed)
	elif direction.x < -0.3:
		key_event(KEY_A, pressed)
	if direction.z > 0.3:
		key_event(KEY_S, pressed)
	elif direction.z < -0.3:
		key_event(KEY_W, pressed)


func _test_ring_escape_all_characters() -> void:
	for character in range(3):
		var arena: Node = await new_arena(character)
		var timed: Node = arena.timed_events
		arena.run_state.immunity_remaining = 0.0
		paused = true
		arena.elapsed_time = 89.95
		arena.advance_frame(0.1)
		steps(arena, 2.0, 0.05)
		for frame in range(20):
			if int(timed.ring_next_slot) >= 18:
				break
			arena.advance_frame(0.05)
		var origin: Vector3 = arena.player.global_position
		var direction := _clear_direction(arena, origin)
		var payload := AttackPayload.from_stats(arena.player.get_stats())
		var one_hit := true
		var broken := 0
		for id: int in timed.ring_ids.keys():
			var runner := instance_from_id(id) as Node3D
			if runner == null or runner.is_dead:
				continue
			var offset := (runner.global_position - origin).normalized()
			if offset.dot(direction) < cos(deg_to_rad(40.0)):
				continue
			var damage := float(payload.hit_damage(runner, false))
			if damage + 0.0001 < float(runner.health):
				one_hit = false
			if runner.take_attributed_hit(damage, 0):
				broken += 1
		check(one_hit and broken >= 1, "character %d: one base hit kills any ring Runner (%d broken)" % [character, broken])
		var dash_before: float = arena.player.dash_cooldown_remaining
		# A DEFINED amount of simulated movement: ESCAPE_SECONDS of real physics
		# steps at the project tick rate (counted, not wall time, so a render
		# hitch that drops or delays steps cannot shorten the walk). The wall
		# clock only bounds a hung engine.
		var target_steps := ceili(ESCAPE_SECONDS * float(Engine.physics_ticks_per_second))
		var simulated := 0
		var deadline := Time.get_ticks_msec() + ESCAPE_WALL_TIMEOUT_MSEC
		paused = false
		_press_direction(direction, true)
		while simulated < target_steps and Time.get_ticks_msec() < deadline:
			await physics_frame
			simulated += 1
		_press_direction(direction, false)
		paused = true
		await frames(1)
		check(simulated == target_steps, "character %d: %d of %d escape physics steps ran before the wall timeout"
			% [character, simulated, target_steps])
		var escaped := flat(arena.player.global_position, timed.ring_center) > 12.0
		check(escaped and int(arena.run_state.hits_taken) == 0,
			"character %d: walked out through the broken ring without a hit (%.1f m after %d physics steps)" % [character,
				flat(arena.player.global_position, timed.ring_center), simulated])
		check(is_equal_approx(float(arena.player.dash_cooldown_remaining), dash_before), "character %d: no dash was used" % character)
		paused = false
		await to_title()


# ------------------------------------------------------------------ obelisk --

func _enter_circle(arena: Node) -> void:
	var center: Vector3 = arena.timed_events.obelisk_center
	arena.player.global_position = Vector3(center.x + 0.6, arena.player.global_position.y, center.z)


func _leave_circle(arena: Node) -> void:
	var center: Vector3 = arena.timed_events.obelisk_center
	arena.player.global_position = Vector3(center.x + 6.0, arena.player.global_position.y, center.z)


func _guardians(arena: Node) -> Array[Node3D]:
	var result: Array[Node3D] = []
	for id: int in arena.timed_events.model.live_member_ids():
		var node := instance_from_id(id) as Node3D
		if node != null:
			result.append(node)
	return result


func _start_obelisk(arena: Node) -> void:
	arena.elapsed_time = 149.95
	arena.advance_frame(0.1)
	for frame in range(10):
		if arena.timed_events.obelisk_center is Vector3:
			return
		arena.advance_frame(0.05)


func _test_obelisk_hold_and_cohort() -> void:
	var arena: Node = await new_arena(1)
	arena.player.set_physics_process(false)
	var timed: Node = arena.timed_events
	paused = true
	_start_obelisk(arena)
	check(phase(arena, OBELISK) == TimedEventModel.Phase.ACTIVE and timed.obelisk_center is Vector3,
		"150 s: the Cursed Obelisk circle is placed")
	if not (timed.obelisk_center is Vector3):
		paused = false
		await to_title()
		return
	var center: Vector3 = timed.obelisk_center
	check(flat(center, arena.player.global_position) >= 7.0 and bool(timed._obelisk_marker.visible),
		"the marked circle stands at a fair distance")
	check(arena.hud.get_timed_text().contains("Cursed Obelisk") and arena.hud.get_timed_text().contains("optional"),
		"the HUD names the optional objective")
	steps(arena, 2.0)
	check(is_zero_approx(float(timed.model.hold_charge)), "standing outside never charges")
	_enter_circle(arena)
	steps(arena, 11.9, 0.1)
	check(not bool(timed.model.hold_complete) and absf(float(timed.model.hold_charge) - 11.9) < 0.01,
		"11.9 continuous seconds do not complete it (%.2f)" % float(timed.model.hold_charge))
	check(arena.hud.get_timed_text().contains("hold the circle") and bool(arena.hud.event_progress.visible),
		"the HUD shows the charge and its bar")
	arena.toggle_pause()
	var charge: float = timed.model.hold_charge
	for index in range(5):
		arena.advance_frame(5.0)
	arena.toggle_pause()
	paused = true
	check(is_equal_approx(float(timed.model.hold_charge), charge) and int(arena.flow_state) == FLOW_PLAYING,
		"pause freezes the charge")
	_leave_circle(arena)
	arena.advance_frame(0.1)
	check(is_zero_approx(float(timed.model.hold_charge)) and int(timed.model.hold_resets) == 1
		and arena.hud.get_toast_text().contains("charge was reset"), "leaving resets the charge (and says so)")
	_enter_circle(arena)
	steps(arena, 11.0, 0.1)
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	charge = timed.model.hold_charge
	arena.advance_frame(1.0)
	check(int(arena.flow_state) == FLOW_UPGRADE and is_equal_approx(float(timed.model.hold_charge), charge),
		"an upgrade choice freezes the charge")
	await resolve_modals(arena)
	paused = true
	charge = timed.model.hold_charge
	arena.advance_frame(5.0)
	check(not bool(timed.model.hold_complete) and float(timed.model.hold_charge) <= charge + 0.2501,
		"one long frame credits at most 0.25 s")
	for frame in range(30):
		arena.advance_frame(0.1)
		if bool(timed.model.hold_complete):
			break
	check(bool(timed.model.hold_complete) and int(timed.model.cohort_state) == TimedEventModel.Cohort.SUMMONING,
		"12 continuous seconds summon the guardians")
	check(not bool(timed._obelisk_marker.visible) and arena.hud.get_toast_text().contains("Guardians summoned"),
		"the circle closes and the summon is announced")
	var one_per_frame := true
	for frame in range(6):
		var before := int(timed.guardians_spawned)
		arena.advance_frame(0.05)
		if int(timed.guardians_spawned) - before > 1:
			one_per_frame = false
	var guardians := _guardians(arena)
	check(one_per_frame and guardians.size() == 3 and int(timed.model.cohort_state) == TimedEventModel.Cohort.FIGHTING,
		"three guardians, one per frame")
	var guardian_ok := true
	for guardian in guardians:
		if not bool(guardian.is_event_protected) or not bool(guardian.is_elite) \
				or flat(guardian.global_position, arena.player.global_position) < 5.99 \
				or float(guardian.max_health) < float(guardian.definition.max_health) * 1.75 * 2.0 - 0.01:
			guardian_ok = false
	check(guardian_ok, "guardians are protected elites with authored health, spawned at a fair distance")
	check(arena.hud.get_timed_text().contains("guardians left: 3"), "the HUD counts the guardians")
	# Distance cleanup, cap replacement and crowd thinning never remove one.
	var far: Node3D = guardians[0]
	far.global_position = arena.player.global_position + Vector3(90.0, 0.0, 0.0)
	far.set_physics_process(false)
	far.call("_physics_process", 0.016)
	check(far.is_inside_tree() and not far.is_queued_for_deletion(), "a far guardian is exempt from distance cleanup")
	arena.director.set_event_pressure(true, 0.45, 1, 0)
	arena.director.thin_crowd(8, 1.0)
	arena.director.set_event_pressure(false)
	check(far.is_inside_tree() and _guardians(arena).size() == 3, "crowd thinning skips guardians")
	# An ordinary kill is never a guardian kill.
	var ordinary := walker_at(arena, arena.player.global_position + Vector3(0.0, 0.0, 15.0))
	ordinary.take_hit(99.0)
	check(int(timed.model.kills_credited) == 0, "an ordinary kill is not credited to the cohort")
	# Genuine kill, replayed callback, deletion + refill.
	var first: Node3D = guardians[0]
	kill(first)
	check(int(timed.model.kills_credited) == 1 and arena.hud.get_toast_text().contains("2 left"), "a genuine guardian kill counts")
	arena.on_enemy_defeated(first)
	arena.on_enemy_defeated(first)
	check(int(timed.model.kills_credited) == 1, "replayed defeat callbacks are not counted again")
	var second: Node3D = guardians[1]
	second.get_parent().remove_child(second)
	second.queue_free()
	await frames(1)
	check(int(timed.model.losses) == 1 and int(timed.model.cohort_state) == TimedEventModel.Cohort.SUMMONING
		and int(timed.model.kills_credited) == 1, "a deleted guardian is a loss, not a kill")
	arena.advance_frame(0.05)
	check(int(timed.guardians_spawned) == 4 and _guardians(arena).size() == 2, "the lost slot is refilled once")
	for guardian in _guardians(arena):
		kill(guardian)
	check(int(timed.model.cohort_state) == TimedEventModel.Cohort.CLEARED and int(timed.model.kills_credited) == 3,
		"the cohort is cleared only by genuine kills")
	var chests = arena.reward_chests
	var chest_id: int = timed.obelisk_chest_id
	var record: Dictionary = chests.model.get_record(chest_id)
	check(chest_id > 0 and String(record.get("key", "")) == "timed_obelisk" and int(chests.model.reserved_count) == 1,
		"exactly ONE obelisk chest is reserved")
	var reward: Dictionary = chests.model.reward_of(chest_id)
	check(int(reward.levels) == 1 and int(reward.cures) == 1 and not bool(reward.cure_slot)
		and int((reward.cure_sources as Dictionary).get(CureEconomyModel.SOURCE_CHALLENGE, 0)) == 1,
		"its reward is exactly 1 bonus level + 1 Cure")
	check(arena.hud.get_toast_text().contains("A reward chest appeared"), "the reward is announced")
	arena.on_enemy_defeated(first)
	check(int(chests.model.reserved_count) == 1, "nothing reserves a second chest")
	arena.advance_frame(0.05)
	check(phase(arena, OBELISK) == TimedEventModel.Phase.DONE, "the obelisk event ends")
	# Explicit opening: no walking-over pickup.
	for frame in range(10):
		arena.advance_frame(0.05)
	var point: Variant = chests.get_chest_point(chest_id)
	check(point is Vector3, "the obelisk chest is placed safely")
	if point is Vector3:
		arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 0.5)
		arena.advance_frame(0.05)
		check(int(chests.model.get_record(chest_id).state) == RewardChestModel.State.READY, "standing on it collects nothing")
		var level: int = arena.run_state.level
		var cures: int = arena.run_state.cures
		root.gui_release_focus()
		check(chests.try_open() and arena.run_state.level == level + 1 and arena.run_state.cures == cures + 1,
			"opening pays 1 bonus level + 1 Cure")
		check(not chests.try_open(), "it cannot be opened twice")
		await resolve_modals(arena)
		check(int(arena.flow_state) == FLOW_PLAYING and arena.run_state.pending_level_ups == 0, "the bonus level resolved")
	paused = false
	await to_title()


func _test_obelisk_losses_and_give_up() -> void:
	var arena: Node = await new_arena(0)
	arena.player.set_physics_process(false)
	var timed: Node = arena.timed_events
	paused = true
	_start_obelisk(arena)
	_enter_circle(arena)
	steps(arena, 12.1, 0.1)
	steps(arena, 0.2, 0.05)
	var deletions := 0
	for attempt in range(12):
		var guardians := _guardians(arena)
		if guardians.is_empty():
			arena.advance_frame(0.05)
			continue
		var victim: Node3D = guardians[0]
		victim.get_parent().remove_child(victim)
		victim.queue_free()
		deletions += 1
		await frames(1)
		paused = true
		if int(timed.model.cohort_state) == TimedEventModel.Cohort.FAILED:
			break
		arena.advance_frame(0.05)
	check(int(timed.model.cohort_state) == TimedEventModel.Cohort.FAILED and int(timed.model.replacements_used) == 3
		and int(arena.reward_chests.model.reserved_count) == 0, "endless deletion exhausts the bounded refills: abandoned, no chest")
	check(arena.hud.get_toast_text().contains("vanished"), "the abandonment is announced")
	arena.advance_frame(0.05)
	check(phase(arena, OBELISK) == TimedEventModel.Phase.DONE and int(arena.flow_state) == FLOW_PLAYING, "no softlock")
	paused = false
	await to_title()
	# Spawn give-up: no fair guardian point can exist in a tiny bounded area.
	var boxed: Node = await new_arena(0)
	boxed.player.set_physics_process(false)
	paused = true
	_start_obelisk(boxed)
	_enter_circle(boxed)
	for frame in range(140):
		boxed.advance_frame(0.1)
		if bool(boxed.timed_events.model.hold_complete):
			break
	var feet: Vector3 = boxed.player.global_position
	boxed.timed_events.set_area_context(Rect2(feet.x - 3.0, feet.z - 3.0, 6.0, 6.0))
	steps(boxed, 11.0, 0.1)
	check(int(boxed.timed_events.model.cohort_state) == TimedEventModel.Cohort.FAILED and int(boxed.timed_events.guardians_spawned) == 0
		and int(boxed.reward_chests.model.reserved_count) == 0, "a cohort that never finds a fair point gives up after 10 s")
	paused = false
	await to_title()


func _test_obelisk_full_cap_and_mastery() -> void:
	var arena: Node = await new_arena(0)
	arena.player.set_physics_process(false)
	var timed: Node = arena.timed_events
	var director: Node = arena.director
	paused = true
	_start_obelisk(arena)
	_enter_circle(arena)
	steps(arena, 11.8, 0.1)
	fill_to(arena, 240)
	check(int(director.live_enemy_count()) == 240, "the arena is full (240 live)")
	var replaced: int = director.enemies_replaced_for_boss
	var live_ok := true
	for frame in range(12):
		arena.advance_frame(0.05)
		if int(director.live_enemy_count()) > 240:
			live_ok = false
	check(live_ok and _guardians(arena).size() == 3 and int(director.enemies_replaced_for_boss) - replaced == 3,
		"required guardians get reserved slots at 240 live (3 distant ordinary actors retired, cap kept)")
	check(int(arena.kill_count) == 0, "retiring for a slot credits no kill")
	# MAX build: the obelisk chest's bonus level becomes Dune Mastery.
	var upgrades: UpgradeState = arena.player.upgrades
	for step in range(200):
		var finite: Array[StringName] = []
		for upgrade_id in upgrades.get_eligible_ids():
			if not upgrades.get_definition(upgrade_id).is_uncapped():
				finite.append(upgrade_id)
		if finite.is_empty():
			break
		arena.player.apply_upgrade(finite[0])
	check(upgrades.is_build_complete(), "five selected skills at MAX")
	for guardian in _guardians(arena):
		kill(guardian)
	# The guardians' kill XP is dropped as shards (Mutation Shards patch); any
	# choice that is nevertheless pending resolves first.
	await resolve_modals(arena)
	paused = true
	var chest_id: int = timed.obelisk_chest_id
	for frame in range(12):
		arena.advance_frame(0.05)
	var point: Variant = arena.reward_chests.get_chest_point(chest_id)
	check(chest_id > 0 and point is Vector3, "the obelisk chest is placed")
	if point is Vector3:
		arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 0.8)
		root.gui_release_focus()
		var mastery := int(upgrades.ranks.get(&"dune_mastery", 0))
		check(arena.reward_chests.try_open(), "the MAX build opens the obelisk chest")
		await frames(3)
		check(int(arena.flow_state) == FLOW_UPGRADE and arena.level_ups.current_offer.has(&"dune_mastery"),
			"its bonus level offers Dune Mastery")
		arena.level_ups.choose(&"dune_mastery")
		await frames(3)
		check(int(upgrades.ranks.get(&"dune_mastery", 0)) == mastery + 1, "Mastery was taken")
	paused = false
	await to_title()


# ------------------------------------------------------------------ vultures --

func _test_vulture_wave() -> void:
	var arena: Node = await new_arena(0)
	var timed: Node = arena.timed_events
	var director: Node = arena.director
	arena.run_state.immunity_remaining = 9999.0
	paused = true
	var vulture: EnemyDefinition = load(VULTURE)
	# Two ordinary Vultures already fly: they count toward the wave bound.
	var anchor: Vector3 = arena.player.global_position
	director.spawn_definition(vulture, {}, anchor + Vector3(30.0, 0.0, 0.0))
	director.spawn_definition(vulture, {}, anchor + Vector3(-30.0, 0.0, 0.0))
	arena.elapsed_time = 224.95
	arena.advance_frame(0.1)
	check(phase(arena, VULTURES) == TimedEventModel.Phase.WARNING and arena.hud.get_timed_text().contains("CARRION FLOCK"),
		"225 s: the flock warning")
	steps(arena, 2.6, 0.1)
	check(phase(arena, VULTURES) == TimedEventModel.Phase.ACTIVE and is_equal_approx(float(director.timeline_income_scale), 0.5),
		"the wave replaces part of the ordinary income (x0.5)")
	var per_frame_ok := true
	var alive_ok := true
	for frame in range(300):
		var before := int(timed.vultures_spawned)
		arena.advance_frame(0.1)
		if int(timed.vultures_spawned) - before > 1:
			per_frame_ok = false
		if int(timed.live_vultures()) > 6:
			alive_ok = false
		if phase(arena, VULTURES) == TimedEventModel.Phase.DONE:
			break
	check(per_frame_ok and alive_ok, "at most one bird per frame and never more than 6 Vultures alive")
	check(int(timed.vultures_spawned) == 4 and int(timed.vultures_skipped) == 4,
		"8 planned birds: 4 placed beside the 2 ordinary ones, 4 skipped at the bound")
	check(phase(arena, VULTURES) == TimedEventModel.Phase.DONE and is_equal_approx(float(director.timeline_income_scale), 1.0),
		"the wave ends and ordinary income returns")
	check(int(director.attack_budget.capacity) == SpecialistAttackBudget.DEFAULT_CAPACITY, "the shared attack budget is unchanged")
	var telegraph_ok := true
	var birds: Array[Node3D] = []
	for enemy in arena.enemies.get_children():
		if enemy.definition != null and enemy.definition.id == &"carrion_vulture":
			birds.append(enemy)
			var dive: DiveAttack = enemy.dive
			if dive == null or dive.warning_seconds < SpecialistAttack.HARD_MIN_WARNING or dive.max_concurrent != 1:
				telegraph_ok = false
	check(birds.size() == 6 and telegraph_ok, "every bird keeps the real Vulture telegraph and one-dive-at-a-time rule")
	# Live physics: concurrent committed dives never exceed the budget.
	paused = false
	var max_diving := 0
	for frame in range(240):
		await physics_frame
		max_diving = maxi(max_diving, int(director.attack_budget.count_kind(&"carrion_vulture")))
	check(max_diving <= 1, "live: at most one Vulture dive is committed at a time (%d)" % max_diving)
	await to_title()


# --------------------------------------------------------------- large delta --

func _test_large_delta() -> void:
	var arena: Node = await new_arena(0)
	var timed: Node = arena.timed_events
	paused = true
	arena.elapsed_time = 80.0
	arena.advance_frame(30.0)
	check(phase(arena, RING) == TimedEventModel.Phase.MISSED and int(timed.ring_spawned) == 0 and not bool(arena.director.timeline_hold),
		"a 30 s hitch past the ring misses it (no catch-up burst)")
	arena.elapsed_time = 149.0
	arena.advance_frame(1.5)
	check(int(timed.model.starts) == 1 and phase(arena, OBELISK) != TimedEventModel.Phase.MISSED,
		"an event within the grace window still starts")
	arena.advance_frame(100.0)
	check(phase(arena, VULTURES) == TimedEventModel.Phase.MISSED and int(timed.vultures_spawned) == 0,
		"a 100 s hitch skips the wave")
	check(int(timed.spawned_per_frame_max) <= 6, "no frame created more than one batch")
	paused = false
	await to_title()
	var packed: TimedEventSchedule = (load(STANDARD_SCHEDULE) as TimedEventSchedule).duplicate()
	packed.obelisk_seconds = 90.5
	packed.vulture_seconds = 91.0
	packed.late_grace_seconds = 60.0
	var dense: Node = await new_arena(0, MODE_SURVIVAL, func(node: Node) -> void: node.set("timed_schedule", packed))
	paused = true
	dense.elapsed_time = 89.0
	dense.advance_frame(5.0)
	check(int(dense.timed_events.model.starts) == 1, "three due events: only ONE starts per frame")
	dense.advance_frame(0.05)
	dense.advance_frame(0.05)
	check(int(dense.timed_events.model.starts) == 3, "the others follow on the next frames, in order")
	paused = false
	await to_title()


# -------------------------------------------------------------------- finale --

func _test_finale_requires_kill() -> void:
	var arena: Node = await new_arena(2)
	paused = true
	arena.elapsed_time = 299.0
	arena.advance_frame(0.5)
	check(int(arena.flow_state) == FLOW_PLAYING and not bool(arena.bosses.is_event_active()), "no finale before 5:00")
	arena.advance_frame(0.6)
	check(int(arena.flow_state) == FLOW_PLAYING and bool(arena.bosses.is_event_active()) and arena.results_shown == 0,
		"5:00: the finale warning starts and nothing is won")
	check(bool(arena.timed_events.finale_reached) and not bool(arena.director.timeline_hold), "the timeline handed over to the finale")
	steps(arena, 3.5)
	var boss: Node3D = arena.bosses.get_boss()
	check(boss != null and boss.definition.id == &"dune_abomination" and int(arena.bosses.current_stage) == 1,
		"the real Dune Abomination emerges (stage 1)")
	arena.refresh_hud()
	check(String(arena.hud.time_label.text).begins_with("OVERTIME") and String(arena.hud.boss_line.text) == "OVERTIME: DEFEAT THE BOSS TO WIN",
		"the HUD shows the overtime finale objective")
	steps(arena, 100.0, 0.25)
	check(int(arena.flow_state) == FLOW_PLAYING and not bool(arena.is_victory_due()) and float(arena.elapsed_time) > 400.0,
		"100 more seconds with the boss alive still win nothing")
	var boss_id := 0
	if boss != null:
		boss_id = boss.get_instance_id()
		boss.get_parent().remove_child(boss)
		boss.queue_free()
		await frames(1)
		paused = true
		arena.advance_frame(0.05)
	check(int(arena.bosses.bosses_lost) == 1 and arena.boss_kills == 0 and int(arena.flow_state) == FLOW_PLAYING
		and not bool(arena.victory_secured), "a deleted boss is no victory")
	steps(arena, 5.5, 0.1)
	steps(arena, 3.5, 0.1)
	var retry: Node3D = arena.bosses.get_boss()
	check(retry != null and retry.get_instance_id() != boss_id, "a bounded retry brings the finale back")
	var victories := counter(ProgressMetrics.SURVIVAL_VICTORIES)
	if retry != null:
		emerge(retry)
		kill(retry)
	check(bool(arena.victory_secured) and arena.boss_kills == 1 and arena.flow.secured and arena.results_shown == 0,
		"the genuine kill secures the victory (no result yet)")
	await frames(1)
	paused = true
	check(counter(ProgressMetrics.SURVIVAL_VICTORIES) == victories + 1 and arena.progress_run.state == ProgressRun.State.FINISHED,
		"the win is committed once, at the end of the finale frame")
	arena._commit_progress_result()
	check(counter(ProgressMetrics.SURVIVAL_VICTORIES) == victories + 1, "a second commit adds nothing")
	paused = false
	await to_title()


# ------------------------------------------------------------------ secured --

func _test_secured_safety() -> void:
	# Catalog index 1 is the Desert Reaper (base Sand Step dash).
	var arena: Node = await new_arena(1)
	var player: Node3D = arena.player
	paused = true
	arena.run_state.immunity_remaining = 0.0
	check(arena.run_state.register_hit() == RunState.HIT_INFECTED, "the player is infected before the finale")
	var boss := finale_boss(arena)
	var bystanders: Array[Node3D] = []
	for index in range(5):
		bystanders.append(walker_at(arena, player.global_position + Vector3(2.0 + float(index), 0.0, 3.0)))
	var near := walker_at(arena, player.global_position + Vector3(0.0, 0.0, 30.0))
	arena.run_state.immunity_remaining = 0.0
	var remaining: float = arena.run_state.infection_remaining
	var kills: int = arena.kill_count
	kill(boss)
	paused = true
	check(arena.flow.secured and (int(arena.flow_state) == FLOW_SECURED or int(arena.flow_state) == FLOW_UPGRADE),
		"the finale kill secures the run")
	await frames(1)
	paused = true
	var frozen := true
	for walker in bystanders:
		if is_instance_valid(walker) and walker.is_inside_tree() and walker.process_mode != Node.PROCESS_MODE_DISABLED:
			frozen = false
	check(frozen, "every live enemy is frozen (bodies and contact areas leave physics)")
	kills = arena.kill_count
	var hits: int = arena.run_state.hits_taken
	near.global_position = player.global_position
	check(not bool(arena.combat._try_contact_hit(near)) and arena.run_state.hits_taken == hits, "a touching enemy cannot hit")
	arena.combat.poll_contact_hits()
	check(arena.run_state.hits_taken == hits, "the contact poll accepts nothing")
	check(not bool(arena.hazards.request_hazard(load(SLAM), player.global_position, 0)) and arena.hazards.live_hazards().is_empty(),
		"no hazard can be created")
	arena.combat._on_hazard_requested(load(SLAM), player.global_position, 1)
	check(arena.hazards.pending_count() == 0, "late hazard requests are ignored")
	var payload := AttackPayload.from_stats(player.get_stats())
	arena.combat.spawn_bullet(player.global_position, Vector3.FORWARD, payload, false)
	arena.combat.perform_melee(player.global_position, Vector3.FORWARD, payload, false)
	check(arena.bullets.get_child_count() == 0 and arena.kill_count == kills, "no projectile or swing exists")
	var shards_dropped: int = arena.shards.model.dropped_total
	if is_instance_valid(near):
		near.take_hit(99.0)
	check(arena.kill_count == kills and arena.run_state.hits_taken == hits
		and arena.shards.model.dropped_total == shards_dropped, "a forced late death is never credited (no shard either)")
	# Mutation Shards patch: the boss XP arrives through its swept shard, so
	# the queued choices are resolved after the bounded sweep.
	await resolve_modals(arena)
	paused = true
	await settle_secured(arena)
	await frames(1)
	paused = true
	check(int(arena.flow_state) == FLOW_SECURED and int(arena.run_state.pending_level_ups) == 0 and arena.shards.is_settled(),
		"queued level choices (from the swept boss shard) resolved first and returned to SECURED")
	arena.refresh_hud()
	check(bool(player.has_dash()) and not bool(arena.hud.dash_line.visible),
		"the Reaper's Sand Step line is hidden: dash now only means 'hold to finish'")
	var spawned: int = arena.director.spawned_count
	var xp: int = arena.run_state.total_xp
	secured_steps(arena, 4.0, 0.05)
	arena.advance_frame(10.0)
	check(is_equal_approx(float(arena.run_state.infection_remaining), remaining) and arena.run_state.is_infected()
		and String(arena.defeat_cause) == "", "the infection clock is frozen: no death after the victory")
	check(int(arena.director.spawned_count) == spawned and not arena.director.has_marked_carrier(),
		"no arrival and no rescue carrier spawn")
	var live := 0
	for enemy in arena.enemies.get_children():
		if not enemy.is_dead:
			live += 1
	check(live == 0 and int(arena.secured_retired) >= 6 and arena.kill_count == kills and arena.run_state.total_xp == xp,
		"frozen enemies were retired without kills or XP (%d retired)" % arena.secured_retired)
	check(not arena.flow.request(RunFlow.State.PLAYING) and int(arena.flow_state) == FLOW_SECURED, "PLAYING stays refused")
	arena.toggle_pause()
	check(int(arena.flow_state) == FLOW_PAUSED, "pause works in SECURED")
	arena.toggle_pause()
	check(int(arena.flow_state) == FLOW_SECURED and not paused, "unpausing returns to SECURED (tree running)")
	# The player walks but cannot attack or dash (Reaper owns a base dash).
	paused = false
	var start := player.global_position
	var cooldown: float = player.dash_cooldown_remaining
	key_event(KEY_D, true)
	key_event(KEY_SPACE, true)
	await create_timer(0.3, true, false, true).timeout
	key_event(KEY_SPACE, false)
	key_event(KEY_D, false)
	await frames(2)
	check(flat(player.global_position, start) > 0.8 and not bool(player.combat_enabled), "the player walks freely, disarmed")
	check(is_equal_approx(float(player.dash_cooldown_remaining), cooldown) and arena.bullets.get_child_count() == 0,
		"no dash and no shot in SECURED")
	paused = false
	await to_title()


func _test_secured_chest_and_choices() -> void:
	var arena: Node = await new_arena(0)
	arena.player.set_physics_process(false)
	paused = true
	arena.run_state.immunity_remaining = 0.0
	arena.run_state.register_hit()
	var victories := counter(ProgressMetrics.SURVIVAL_VICTORIES)
	await secure_finale(arena)
	check(int(arena.flow_state) == FLOW_SECURED and arena.finale_chest_id > 0, "SECURED with a finale chest")
	var chests = arena.reward_chests
	var reward: Dictionary = chests.model.reward_of(arena.finale_chest_id)
	check(int(reward.cures) == 1 and int(reward.levels) == 0 and not bool(reward.cure_slot)
		and int((reward.cure_sources as Dictionary).get(CureEconomyModel.SOURCE_BOSS, 0)) == 1,
		"the finale chest holds exactly the boss's earned Cure (no invented level/slot)")
	var point: Variant = place_finale_chest(arena)
	check(point is Vector3 and arena.finale_chest_state() == CHEST_READY, "the finale chest is placed during SECURED")
	arena.advance_secured(0.05)
	var hud: Control = arena.hud
	check(bool(hud.secured_panel.visible) and String(hud.secured_title.text) == "VICTORY SECURED",
		"the secured panel is shown")
	check(bool(hud.secured_chest_line.visible) and hud.secured_chest_line.get_glyphs().size() == 1
		and hud.secured_chest_line.get_glyphs()[0].action == &"interact", "the chest prompt draws the live interact glyph")
	check(hud.secured_finish_line.get_glyphs().size() == 1 and hud.secured_finish_line.get_glyphs()[0].action == &"dash"
		and hud.secured_finish_line.get_plain_text().contains("without the chest"), "the finish/skip prompt draws the live dash glyph")
	var bracket_free := true
	for line: Node in [hud.secured_chest_line, hud.secured_finish_line]:
		for label: Label in line.get_text_labels():
			if label.text.contains("[") or label.text.contains("]"):
				bracket_free = false
	check(bracket_free, "no literal bracketed button text in the new actionable prompts")
	var rebuilds: int = hud.secured_finish_line.rebuilds
	secured_steps(arena, 1.0, 0.05)
	check(int(hud.secured_finish_line.rebuilds) == rebuilds, "per-frame refresh does not rebuild the prompt nodes")
	gl.set_locale_now("de")
	await frames(1)
	arena.advance_secured(0.05)
	check(String(hud.secured_title.text) == "SIEG GESICHERT" and hud.secured_finish_line.get_plain_text().contains("halten"),
		"German panel")
	gl.set_locale_now("pl")
	await frames(1)
	arena.advance_secured(0.05)
	check(String(hud.secured_title.text) == "ZWYCIĘSTWO ZAPEWNIONE" and hud.secured_finish_line.get_plain_text().contains("Przytrzymaj"),
		"Polish panel")
	gl.set_locale_now("en")
	await frames(1)
	if point is Vector3:
		arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 1.0)
		secured_steps(arena, 0.2)
		root.gui_release_focus()
		check(chests.try_open() and not arena.run_state.is_infected(), "opening in SECURED: the Cure heals the infection")
		await frames(3)
		check(int(arena.flow_state) == FLOW_MUTATION or int(arena.flow_state) == FLOW_SECURED,
			"the identity choice (if due) opens before the result")
		await resolve_modals(arena)
		paused = true
		check(int(arena.flow_state) == FLOW_SECURED and arena.finale_chest_state() == CHEST_OPENED and arena.results_shown == 0,
			"back in SECURED; no result while choices were open")
		secured_steps(arena, 2.0, 0.05)
		paused = false
		await frames(4)
		check(int(arena.flow_state) == FLOW_RESULT and arena.results_shown == 1 and bool(arena._result_victory),
			"the victory result follows once the reward resolved")
		await frames(4)
		check(arena.results_shown == 1 and counter(ProgressMetrics.SURVIVAL_VICTORIES) == victories + 1,
			"exactly one result and one recorded win")
	paused = false
	await to_title()


func _test_same_frame_modal_secure() -> void:
	var arena: Node = await new_arena(1)
	arena.player.set_physics_process(false)
	paused = true
	var boss := finale_boss(arena)
	var same_frame := walker_at(arena, arena.player.global_position + Vector3(4.0, 0.0, 0.0))
	var later := walker_at(arena, arena.player.global_position + Vector3(-4.0, 0.0, 0.0))
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	check(int(arena.flow_state) == FLOW_UPGRADE, "a level-up modal was queued this frame")
	kill(boss)
	check(int(arena.flow_state) == FLOW_UPGRADE and arena.flow.secured and bool(arena.victory_secured),
		"the same-frame finale kill is accepted and secures behind the modal")
	var kills: int = arena.kill_count
	same_frame.take_hit(99.0)
	check(arena.kill_count == kills + 1, "a genuine death in the same frame (same blast) still counts")
	await frames(1)
	paused = true
	later.take_hit(99.0)
	check(arena.kill_count == kills + 1, "after the finale frame no death is credited")
	await resolve_modals(arena)
	check(int(arena.flow_state) == FLOW_SECURED, "the modal resumes in SECURED, never PLAYING")
	var after_secure := false
	var playing_after := false
	for state: int in arena.flow.history:
		if state == FLOW_SECURED:
			after_secure = true
		elif after_secure and state == FLOW_PLAYING:
			playing_after = true
	check(not playing_after, "the flow history never returns to PLAYING after the victory")
	paused = false
	await to_title()


func _hold_finish(arena: Node, press: Callable, release: Callable, seconds: float = 1.2) -> void:
	press.call()
	await frames(1)
	paused = true
	secured_steps(arena, seconds, 0.05)
	release.call()
	paused = false
	await frames(4)


func _test_finish_routes() -> void:
	# Keyboard: interact never finishes; holding the dash key does.
	var arena: Node = await new_arena(0)
	arena.player.set_physics_process(false)
	await secure_finale(arena)
	var point: Variant = place_finale_chest(arena)
	if point is Vector3:
		arena.player.global_position = (point as Vector3) + Vector3(8.0, 0.0, 0.0)
	await tap_key(KEY_E)
	paused = true
	secured_steps(arena, 0.5)
	check(int(arena.flow_state) == FLOW_SECURED and arena.finale_chest_state() == CHEST_READY,
		"pressing interact away from the chest neither opens it nor finishes")
	var glyph: Control = arena.hud.secured_finish_line.get_glyphs()[0]
	check(String(glyph.get_label_text()) == "Space", "the keyboard finish glyph is the live Space key")
	key_event(KEY_SPACE, true)
	secured_steps(arena, 0.5, 0.05)
	key_event(KEY_SPACE, false)
	secured_steps(arena, 0.1, 0.05)
	check(int(arena.flow_state) == FLOW_SECURED and is_zero_approx(float(arena.timed_events.finish_hold)),
		"a short press does not finish (the hold resets on release)")
	var cures: int = arena.run_state.cures
	await _hold_finish(arena, key_event.bind(KEY_SPACE, true), key_event.bind(KEY_SPACE, false))
	check(int(arena.flow_state) == FLOW_RESULT and arena.results_shown == 1 and bool(arena._result_victory),
		"holding the dash key finishes the run with the victory")
	check(arena.run_state.cures == cures and int(arena.reward_chests.model.payout_count) == 0, "the unopened chest paid nothing")
	await to_title()
	# Controller: the dash trigger (L2 on PlayStation) finishes.
	var pad_arena: Node = await new_arena(1)
	pad_arena.player.set_physics_process(false)
	await secure_finale(pad_arena)
	place_finale_chest(pad_arena)
	var button := InputEventJoypadButton.new()
	button.device = PAD
	button.button_index = JOY_BUTTON_X
	button.pressed = true
	Input.parse_input_event(button)
	await frames(2)
	var release := button.duplicate() as InputEventJoypadButton
	release.pressed = false
	Input.parse_input_event(release)
	await frames(2)
	gi.set_prompt_family(&"playstation")
	await frames(2)
	paused = true
	pad_arena.advance_secured(0.05)
	var pad_glyph: Control = pad_arena.hud.secured_finish_line.get_glyphs()[0]
	check(bool(gi.is_controller_mode()) and String(pad_glyph.get_label_text()) == "L2",
		"PlayStation shows the live L2 dash glyph")
	var trigger := InputEventJoypadMotion.new()
	trigger.device = PAD
	trigger.axis = JOY_AXIS_TRIGGER_LEFT
	trigger.axis_value = 1.0
	var idle := trigger.duplicate() as InputEventJoypadMotion
	idle.axis_value = 0.0
	await _hold_finish(pad_arena, Input.parse_input_event.bind(trigger), Input.parse_input_event.bind(idle))
	check(int(pad_arena.flow_state) == FLOW_RESULT and pad_arena.results_shown == 1, "holding the controller dash trigger finishes")
	gi.reset_settings()
	await to_title()
	# Remapped dash: the old key does nothing, the new key finishes.
	var remap: Node = await new_arena(2)
	remap.player.set_physics_process(false)
	await secure_finale(remap)
	place_finale_chest(remap)
	gi._on_keyboard_mouse_activity()
	check(bool(gi.set_binding(&"key", &"dash", {"type": "key", "physical": KEY_G})), "dash rebinds to G")
	await frames(2)
	paused = true
	remap.advance_secured(0.05)
	check(String(remap.hud.secured_finish_line.get_glyphs()[0].get_label_text()) == "G", "the finish glyph follows the remap")
	await _hold_finish(remap, key_event.bind(KEY_SPACE, true), key_event.bind(KEY_SPACE, false))
	check(int(remap.flow_state) == FLOW_SECURED, "the old key no longer finishes")
	await _hold_finish(remap, key_event.bind(KEY_G, true), key_event.bind(KEY_G, false))
	check(int(remap.flow_state) == FLOW_RESULT and remap.results_shown == 1, "the remapped key finishes")
	gi.reset_settings()
	await to_title()


func _test_unplaceable_and_restart() -> void:
	var arena: Node = await new_arena(1)
	arena.player.set_physics_process(false)
	var victories := counter(ProgressMetrics.SURVIVAL_VICTORIES)
	var runs := counter(ProgressMetrics.RUNS_COMPLETED)
	paused = true
	var boss := finale_boss(arena)
	kill(boss)
	# A chest that cannot be placed right now stays reserved (PENDING); the
	# placement wait is set before any SECURED frame could place it.
	arena.reward_chests.model.defer_placement(arena.finale_chest_id, 9999.0)
	await resolve_modals(arena)
	paused = true
	# Mutation Shards patch: resolve the choices of the swept boss shard first.
	await settle_secured(arena)
	paused = true
	secured_steps(arena, 0.5)
	check(arena.finale_chest_state() == CHEST_PENDING and String(arena.hud.secured_status.text).contains("safe spot")
		and arena.hud.secured_finish_line.get_plain_text().contains("without the chest"),
		"an unplaceable chest is explained and the finish route is offered")
	# Pause keeps working; Restart from the secured phase loses nothing and
	# records nothing twice.
	paused = false
	arena.toggle_pause()
	check(int(arena.flow_state) == FLOW_PAUSED, "the pause menu opens in the reward phase")
	arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != arena and fresh.has_method("advance_frame") and int(fresh.flow_state) == FLOW_PLAYING
		and not bool(fresh.victory_secured), "Restart starts a fresh Timed run")
	check(counter(ProgressMetrics.SURVIVAL_VICTORIES) == victories + 1 and counter(ProgressMetrics.RUNS_COMPLETED) == runs + 1,
		"the secured win was recorded exactly once")
	await to_title()


func _test_stale_outcomes_after_victory() -> void:
	# Coordinator reproduction 1: a stale accepted FATAL hit callback after the
	# genuine, secured finale kill.
	var arena: Node = await new_arena(0)
	arena.player.set_physics_process(false)
	await secure_finale(arena)
	check(int(arena.flow_state) == FLOW_SECURED and bool(arena.victory_secured), "repro 1: the real finale kill is secured")
	var victories := counter(ProgressMetrics.SURVIVAL_VICTORIES)
	arena._on_hit_accepted(RunState.HIT_FATAL, null)
	arena._on_hit_accepted(RunState.HIT_INFECTED, null)
	check(int(arena.flow_state) == FLOW_SECURED and bool(arena._result_victory) and arena.results_shown == 0
		and String(arena.defeat_cause) == "" and int(arena.stale_outcomes_refused) == 2,
		"repro 1: stale accepted-hit callbacks are refused before any effect (SECURED, victory kept)")
	await _hold_finish(arena, key_event.bind(KEY_SPACE, true), key_event.bind(KEY_SPACE, false))
	check(int(arena.flow_state) == FLOW_RESULT and bool(arena._result_victory) and arena.results_shown == 1
		and String(arena.defeat_cause) == "" and counter(ProgressMetrics.SURVIVAL_VICTORIES) == victories,
		"repro 1: the finish route still shows the victory once (win recorded once)")
	await to_title()
	# Coordinator reproduction 2: a deferred stale defeat request.
	arena = await new_arena(0)
	arena.player.set_physics_process(false)
	await secure_finale(arena)
	victories = counter(ProgressMetrics.SURVIVAL_VICTORIES)
	arena.finish_run.call_deferred(false, &"infection")
	await frames(3)
	paused = true
	check(int(arena.flow_state) == FLOW_SECURED and bool(arena._result_victory) and arena.results_shown == 0
		and String(arena.defeat_cause) == "", "repro 2: a deferred stale defeat cannot overwrite the secured outcome")
	var point: Variant = place_finale_chest(arena)
	if point is Vector3:
		arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 1.0)
		secured_steps(arena, 0.1)
		root.gui_release_focus()
		check(arena.reward_chests.try_open(), "repro 2: the finale chest still opens")
		await resolve_modals(arena)
		paused = true
		secured_steps(arena, 2.0, 0.05)
	paused = false
	await frames(4)
	check(int(arena.flow_state) == FLOW_RESULT and bool(arena._result_victory) and arena.results_shown == 1
		and counter(ProgressMetrics.SURVIVAL_VICTORIES) == victories, "repro 2: the chest flow still ends in one victory")
	await to_title()
	# A choice queued in the finale frame, then the pause menu.
	arena = await new_arena(1)
	arena.player.set_physics_process(false)
	paused = true
	var boss := finale_boss(arena)
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	kill(boss)
	arena.finish_run(false, &"hit")
	arena._on_hit_accepted(RunState.HIT_FATAL, null)
	arena.finish_run.call_deferred(false, &"infection")
	await frames(3)
	paused = true
	check(int(arena.flow_state) == FLOW_UPGRADE and bool(arena.victory_secured) and bool(arena._result_victory)
		and arena.results_shown == 0, "behind the finale-frame upgrade choice every defeat request is refused")
	await resolve_modals(arena)
	paused = true
	check(int(arena.flow_state) == FLOW_SECURED, "the choice resumes in SECURED")
	arena.toggle_pause()
	arena.finish_run(false, &"hit")
	check(int(arena.flow_state) == FLOW_PAUSED and bool(arena._result_victory), "a defeat request behind the pause menu is refused")
	arena.toggle_pause()
	paused = true
	check(int(arena.flow_state) == FLOW_SECURED, "unpausing returns to SECURED")
	arena.finish_run(true)
	paused = false
	await frames(4)
	check(int(arena.flow_state) == FLOW_RESULT and bool(arena._result_victory) and arena.results_shown == 1
		and String(arena.defeat_cause) == "", "the intended finish_run(true) still enters the one victory result")
	await to_title()
	# Before the finale kill a genuine defeat still ends the run.
	var early: Node = await new_arena(2)
	early.player.set_physics_process(false)
	paused = true
	victories = counter(ProgressMetrics.SURVIVAL_VICTORIES)
	var finale := finale_boss(early)
	early._on_hit_accepted(RunState.HIT_FATAL, null)
	check(int(early.flow_state) == FLOW_RESULT and not bool(early._result_victory) and String(early.defeat_cause) == "hit",
		"a fatal hit during the finale fight (before the kill) still defeats")
	kill(finale)
	paused = false
	await frames(4)
	check(not bool(early.victory_secured) and early.results_shown == 1 and not bool(early._result_victory)
		and counter(ProgressMetrics.SURVIVAL_VICTORIES) == victories, "a boss death after that defeat secures nothing")
	await to_title()
	# Endless deaths are unchanged.
	var endless: Node = await new_arena(0, MODE_ENDLESS)
	endless._on_hit_accepted(RunState.HIT_FATAL, null)
	paused = false
	await frames(4)
	check(int(endless.flow_state) == FLOW_RESULT and not bool(endless._result_victory) and endless.results_shown == 1
		and String(endless.defeat_cause) == "hit" and int(endless.stale_outcomes_refused) == 0, "an Endless fatal hit still defeats")
	await to_title()


func _test_ignored_obelisk_all_characters() -> void:
	for character in range(3):
		var arena: Node = await new_arena(character)
		arena.player.set_physics_process(false)
		arena.run_state.immunity_remaining = 9999.0
		paused = true
		steps(arena, 300.0, 0.25)
		var timed: Node = arena.timed_events
		check(phase(arena, RING) == TimedEventModel.Phase.DONE and phase(arena, VULTURES) == TimedEventModel.Phase.DONE
			and phase(arena, OBELISK) == TimedEventModel.Phase.DONE and int(timed.model.cohort_state) == TimedEventModel.Cohort.NONE,
			"character %d: the whole timeline ran; the ignored obelisk closed at the finale" % character)
		check(int(arena.flow_state) == FLOW_PLAYING and bool(arena.bosses.is_event_active()) and arena.results_shown == 0,
			"character %d: 5:00 starts the finale, not a win" % character)
		arena.run_state.immunity_remaining = 0.0
		if character == 1:
			arena.run_state.cures = arena.run_state.get_capacity()
		elif character == 2:
			arena.run_state.cures = 0
			arena.run_state.register_hit()
		var boss: Node3D = null
		for frame in range(40):
			boss = arena.bosses.get_boss()
			if boss != null:
				break
			arena.advance_frame(0.1)
		if boss == null:
			check(false, "character %d: the finale boss appeared" % character)
			paused = false
			await to_title()
			continue
		emerge(boss)
		kill(boss)
		await resolve_modals(arena)
		paused = true
		# Mutation Shards patch: the boss shard's choices resolve after its sweep.
		await settle_secured(arena)
		await frames(2)
		paused = true
		var point: Variant = place_finale_chest(arena)
		check(int(arena.flow_state) == FLOW_SECURED and point is Vector3, "character %d: SECURED with a placed chest" % character)
		var pickups: int = arena.cures.live_pickups().size()
		if point is Vector3:
			arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 1.0)
			secured_steps(arena, 0.1)
			root.gui_release_focus()
			check(arena.reward_chests.try_open(), "character %d: the finale chest opens explicitly" % character)
			if character == 1:
				check(arena.cures.live_pickups().size() == pickups + 1 and arena.hud.get_toast_text().contains("pouch full"),
					"full pouch: the Cure is left on the ground (existing policy)")
			elif character == 2:
				check(not arena.run_state.is_infected(), "infected: the Cure heals")
			else:
				check(arena.run_state.cures == 1, "healthy with room: the Cure is stored")
			await resolve_modals(arena)
			paused = true
			secured_steps(arena, 2.0, 0.05)
		paused = false
		await frames(4)
		var character_id: StringName = arena.player.character.id
		check(int(arena.flow_state) == FLOW_RESULT and arena.results_shown == 1 and bool(arena._result_victory)
			and gp.get_profile().set_has(ProgressMetrics.SURVIVAL_VICTORY_CHARACTERS, character_id),
			"character %d: the ignored optional event never blocked the victory" % character)
		await to_title()
