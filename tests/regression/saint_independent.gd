extends SceneTree

# Independent integration checks of the optional Thirsting Saint encounter
# through the real debug fixture, BossDirector and Arena kill pipeline.
# Versioned test suite; never deployed with the game.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/saint_independent.gd
# Prints "INDEPENDENT SAINT checks=N failures=M"; exits 1 on failure.
# A GameProgress lease is held for the whole suite (before any scene); the
# fixture runs are tainted, so a fixture victory must change no profile.
const DEBUG_ARENA_SCENE := "res://scenes/debug/debug_arena.tscn"
var checks := 0
var failures := 0
var progress: Node

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		push_error("INDEPENDENT FAIL: " + label)

func frames(count: int):
	for index in range(count):
		await process_frame

func _initialize():
	call_deferred("run")

func fresh():
	paused = false
	change_scene_to_file(DEBUG_ARENA_SCENE)
	await frames(8)
	current_scene.arena.debug_hooks.execute(&"no_damage", true)
	return current_scene.arena

func summon(a):
	a.debug_hooks.execute(&"insight", 3)
	a.debug_hooks.execute(&"saint_summon")
	await frames(3)
	check(a.bosses.is_optional_event_active(), "real menu summon begins")
	a.bosses.advance(5.0, a.elapsed_time)
	await frames(3)
	var actor = a.bosses.get_boss()
	check(is_instance_valid(actor), "real spawn")
	if is_instance_valid(actor):
		actor.set_physics_process(false)
		actor._physics_process(3.0)
	return actor

func open_only_chest(a) -> int:
	# Place the reserved chest on real PLAYING frames, stand next to it and
	# open it through the controller's single opening path (as interact does).
	for step in range(12):
		if a.reward_chests.model.live_count() == 0 or a.reward_chests.reserved_points().size() > 0:
			break
		a.reward_chests.advance(0.016)
	var points: Array = a.reward_chests.reserved_points()
	if points.is_empty():
		return 0
	a.player.global_position = (points[0] as Vector3) + Vector3(0.0, 0.0, 1.2)
	root.gui_release_focus()
	var target: int = a.reward_chests.select_target()
	if not a.reward_chests.try_open():
		return 0
	await frames(1)
	return target

func run():
	progress = root.get_node("GameProgress")
	progress.begin_debug_lease()
	var definition: InsightDiscoveryDefinition = load("res://data/insight/thirsting_saint.tres")
	check(definition.required_rank == 3 and definition.global_claim, "rank 3 global encounter")
	check(definition.allows(&"surface") and not definition.allows(&"cistern"), "surface only")
	for rank in range(3):
		var low := RunState.new()
		low.insight.set_rank(rank)
		check(not InsightDiscoveryModel.new().create_offer(definition, &"surface", Vector3.ZERO, low, Vector3.ZERO), "low rank refused")
	var state := RunState.new()
	state.insight.set_rank(3)
	var model := InsightDiscoveryModel.new()
	check(model.create_offer(definition, &"surface", Vector3.ZERO, state, Vector3.ZERO), "offer")
	var token := model.token
	check(not model.claim(token + 1, &"accept", state, &"surface", Vector3.ZERO).ok, "stale token")
	check(not model.claim(token, &"accept", state, &"surface", Vector3.ZERO, "boss due").ok, "blocked permission")
	check(state.insight.get_reserved_count() == 0 and state.insight.to_snapshot().discoveries.size() == 0, "refusal no mutation")
	check(model.claim(token, &"leave", state, &"surface", Vector3.ZERO).ok, "Leave")
	check(state.insight.to_snapshot().discoveries.size() == 0, "Leave no consumption")
	for index in range(InsightState.MAX_DISCOVERIES - 1):
		state.insight.try_discover(StringName("fill.%d" % index), 0)
	check(model.create_offer(definition, &"surface", Vector3.ZERO, state, Vector3.ZERO), "near-full offer")
	check(not model.claim(model.token, &"accept", state, &"surface", Vector3.ZERO).ok, "two slots required")
	check(model.claim(model.token, &"leave", state, &"surface", Vector3.ZERO).ok, "full ledger Leave")
	state = RunState.new()
	state.insight.set_rank(3)
	for index in range(InsightState.MAX_DISCOVERIES - 2):
		state.insight.try_discover(StringName("fill.%d" % index), 0)
	check(model.create_offer(definition, &"surface", Vector3.ZERO, state, Vector3.ZERO), "last two slots offer")
	var callback_seen := {"reserved": false, "stolen": false}
	state.insight.changed.connect(func():
		callback_seen.reserved = state.insight.get_reserved_count() == 1
		callback_seen.stolen = state.insight.try_discover(&"listener.steals.last.slot", 0), CONNECT_ONE_SHOT)
	check(model.claim(model.token, &"accept", state, &"surface", Vector3.ZERO).ok, "reentrant signal still commits summon")
	check(callback_seen.reserved and not callback_seen.stolen, "listener sees reservation atomically")
	check(state.insight.try_discover_reserved(&"insight.thirsting_saint.victory", 0), "reserved last slot can complete")
	var a = await fresh()
	var schedule_before: Dictionary = a.bosses.schedule.to_snapshot().duplicate(true)
	var actor = await summon(a)
	check(a.bosses.schedule.to_snapshot() == schedule_before, "summon preserves schedule")
	check(a.run_state.level == 1 and a.optional_boss.rewards_granted == 0, "summon no reward")
	check(a.run_state.insight.get_reserved_count() == 1, "completion reserved")
	if is_instance_valid(actor):
		check(not a.bosses.on_boss_defeated(actor, a.elapsed_time), "live actor cannot finish encounter")
		a.on_enemy_defeated(actor)
		check(a.kill_count == 0 and a.optional_boss.rewards_granted == 0, "live callback has no score/reward")
		check(actor.is_in_group(&"bosses") and actor.get_xp_reward() == 0, "boss group and no ordinary XP")
		check(actor.get_reflection_count() == 0, "no idle reflections")
		var before_debug: Dictionary = a.bosses.schedule.to_snapshot().duplicate(true)
		var response: String = a.debug_hooks.execute(&"boss", 8)
		check(response.begins_with("Refused"), "regular debug spawn blocked during optional event")
		check(a.bosses.schedule.to_snapshot() == before_debug, "debug refusal preserves regular schedule")
		# Cross the Survival threshold with an OPTIONAL kill: must not win.
		a.is_survival = true
		a.bosses.schedule.survival = true
		a.elapsed_time = 301.0
		a.bosses.schedule.next_event_time = 240.0
		actor.take_hit(float(actor.health) + 1.0)
		check(a.optional_boss.rewards_granted == 1 and a.optional_boss.kills == 1, "one genuine victory reward")
		check(a.boss_kills == 0 and not a.bosses.schedule.first_boss_defeated, "optional never required boss")
		check(a.flow_state != 3 and not a.bosses.survival_requirement_met(301.0), "optional never Survival win")
		# Reward-chest patch (intentional timing change): the victory RESERVES
		# one chest; the bonus level and Cure are paid when it is opened.
		check(a.run_state.level == 1 and a.run_state.pending_level_ups == 0 and a.run_state.cures == 0,
			"the defeat itself pays no level or Cure")
		check(a.reward_chests.model.live_count() == 1, "exactly one reward chest reserved")
		var chest_id: int = await open_only_chest(a)
		check(chest_id > 0, "the Saint's reward chest opens through the real interaction path")
		check(a.run_state.level == 2 and a.run_state.pending_level_ups == 1, "exactly one bonus level")
		check(a.run_state.total_xp == a.run_state.xp_required(1) and a.run_state.get_capacity() == 1, "no extra XP or capacity")
		check(a.run_state.cures == 1 and a.cures.economy.spawned[CureEconomyModel.SOURCE_INSIGHT] == 1, "exactly one insight Cure")
		check(not a.reward_chests.try_open() and a.run_state.level == 2, "the opened chest never pays again")
		check(a.run_state.insight.has_discovered(&"insight.thirsting_saint.victory"), "completion committed")
		check(a.run_state.insight.get_reserved_count() == 0, "reservation spent")
		check(not a.bosses.commit_optional_reward(), "duplicate reward refused")
		var kills: int = a.kill_count
		a.on_enemy_defeated(actor)
		check(a.kill_count == kills and a.optional_boss.rewards_granted == 1, "replayed defeat no score/reward")
		check(a.optional_boss.rewards_granted == 1, "duplicate no payout")
		check(a.bosses.schedule.is_due(301.0), "due regular event still due")
		check(a.progress_run.is_tainted() and int(progress.milestones_committed) == 0 \
			and not progress.is_achievement_earned(&"thirsting_saint_defeated"),
			"a debug-fixture victory is tainted and never reaches the profile")
	await frames(3)
	a = await fresh()
	actor = await summon(a)
	if is_instance_valid(actor):
		a.debug_hooks.execute(&"saint_despawn")
		await frames(4)
		a.bosses.advance(0.01, a.elapsed_time)
		check(a.bosses.get_optional_snapshot().status == "LOST", "lost actor status")
		check(a.optional_boss.rewards_granted == 0 and a.run_state.level == 1, "lost actor no reward")
		check(a.reward_chests.model.reserved_count == 0, "a despawned Saint is no genuine defeat and reserves no chest")
		check(a.run_state.insight.get_reserved_count() == 0, "lost actor releases reservation")
		check(not a.bosses.is_event_active(), "lost actor frees director")
	# Freeze the real arrival through the real pause flow.
	a = await fresh()
	a.debug_hooks.execute(&"insight", 3)
	a.debug_hooks.execute(&"saint_summon")
	await frames(2)
	var remaining: float = a.bosses.warning_remaining
	a.toggle_pause()
	await frames(12)
	check(paused and is_equal_approx(remaining, a.bosses.warning_remaining), "pause freezes arrival")
	a.bosses.shutdown()
	check(a.run_state.insight.get_reserved_count() == 0, "shutdown releases transient hold")
	check(not a.bosses.commit_optional_reward() and a.optional_boss.rewards_granted == 0, "shutdown never rewards")
	current_scene.reset_fixture()
	await frames(8)
	check(not paused and current_scene.arena.bosses.get_optional_snapshot().status == "DORMANT", "reset clears encounter")
	current_scene.exit_fixture()
	await frames(5)
	progress.end_debug_lease()
	root.get_node("GameAudio").stop_all_sfx()
	root.get_node("GameAudio").stop_music(0.0)
	await frames(8)
	print("INDEPENDENT SAINT checks=", checks, " failures=", failures)
	quit(1 if failures > 0 else 0)
