extends SceneTree

# Independent core regression. Production code is loaded only after autoload
# registration; this file is a versioned test suite and never part of an
# export.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/core_regression.gd
# Prints "COORDINATOR REGRESSION PASS checks=N"; exits 1 on the first failure.
# The GameProgress lease is taken before any scene is created, so the real
# runs below report to a temporary in-memory profile only.
const Characters := preload("res://scripts/characters/character_catalog.gd")
const Catalog := preload("res://scripts/upgrades/upgrade_catalog.gd")
var checks := 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		push_error("COORD FAIL: " + label)
		quit(1)
		assert(value, label)

func frames(count: int):
	for index in range(count):
		await process_frame

func _initialize():
	call_deferred("run")

func run():
	var progress: Node = root.get_node("GameProgress")
	progress.begin_debug_lease()
	var state := RunState.new()
	check(state.get_capacity() == 1, "Cure capacity")
	state.collect_cure()
	check(state.register_hit() == RunState.HIT_CURED, "carried Cure prevention")
	check(state.infection_episode == 0 and not state.mutations.has_pending_choice(), "prevention no episode/mutation")
	for episode in range(1, 16):
		state.immunity_remaining = 0.0
		check(state.register_hit() == RunState.HIT_INFECTED, "episode starts")
		check(is_equal_approx(state.infection_duration, maxf(5.0, 30.0 - 3.0 * float(episode - 1))), "shrinking timer unchanged")
		check(state.register_hit() == RunState.HIT_IMMUNE, "global immunity")
		state.collect_cure()
	check(state.mutations.choose(&"infected_arm", 0.2, 0.05), "Arm selection")
	state.insight.set_rank(3)
	state.insight.try_discover(&"coordinator.persist", 3)
	var restored := RunState.new()
	check(restored.restore_snapshot(state.to_snapshot()), "current snapshot")
	check(restored.mutations.get_id() == &"infected_arm", "mutation restored")
	check(restored.insight.has_discovered(&"coordinator.persist"), "ledger restored")
	for version in [1, 2, 3, 4]:
		var legacy := state.to_snapshot()
		legacy.version = version
		check(restored.restore_snapshot(legacy), "legacy supported")
		check(restored.insight.get_rank() == (3 if version >= 4 else 0), "legacy Insight compatibility")
	check(Catalog.validate().is_empty(), "upgrade catalog")
	for character in Characters.DEFINITIONS:
		# Dune Sight stays a normal (Endless) pool card for every character.
		check(UpgradeState.new(character).is_eligible(&"dune_sight"), "Dune Sight normal pool")
		var upgrades := UpgradeState.new(character)
		for step in range(120):
			var finite: Array[StringName] = []
			for id in upgrades.get_eligible_ids():
				if not upgrades.get_definition(id).is_uncapped():
					finite.append(id)
			if finite.is_empty():
				break
			check(upgrades.apply(finite[0]), "finite rank")
		# Five-skill build: the finite pool is exhausted by the selected build.
		check(upgrades.get_selected_count() == UpgradeState.MAX_SELECTED_SKILLS and upgrades.is_build_complete(),
			"five selected skills complete the build")
		check(upgrades.is_eligible(&"dune_mastery"), "Mastery availability")
		var damage := upgrades.stats.damage
		check(upgrades.apply(&"dune_mastery") and upgrades.stats.damage > damage, "Mastery growth")
		check(upgrades.stats.interval >= maxf(0.05, character.weapon.minimum_interval), "cadence cap")
	var cache: InsightDiscoveryDefinition = load("res://data/insight/memory_cache.tres")
	var shrine: InsightDiscoveryDefinition = load("res://data/insight/echo_shrine.tres")
	check(cache.reward_kind == "xp" and shrine.reward_kind == "level", "existing rewards unchanged")
	check(shrine.global_claim, "Echo Shrine global claim")
	state = RunState.new()
	state.insight.set_rank(3)
	var model := InsightDiscoveryModel.new()
	check(model.create_offer(cache, &"surface", Vector3.ZERO, state, Vector3.ZERO), "cache opens")
	var cache_token := model.token
	check(model.claim(cache_token, &"accept", state, &"surface", Vector3.ZERO).ok, "cache awards")
	check(state.total_xp == 5, "cache exact XP")
	check(not model.claim(cache_token, &"accept", state, &"surface", Vector3.ZERO).ok, "cache duplicate rejected")
	check(model.create_offer(shrine, &"surface", Vector3.ZERO, state, Vector3.ZERO), "Echo Shrine opens")
	check(model.claim(model.token, &"accept", state, &"surface", Vector3.ZERO).ok, "Echo Shrine awards")
	check(state.level == 2 and state.pending_level_ups == 1, "Echo Shrine normal choice")
	check(not model.create_offer(shrine, &"cistern", Vector3.ZERO, state, Vector3.ZERO), "Echo Shrine no cross-area farming")
	check(change_scene_to_file("res://scenes/ui/menus/title_screen.tscn") == OK, "title")
	await frames(3)
	check(current_scene.mode_selector.get_item_text(0) == "Endless", "Endless label")
	check(current_scene.mode_selector.get_item_text(1) == "Survive 5 Min", "Survival label")
	current_scene._start_game()
	await frames(3)
	current_scene._play()
	await frames(5)
	check(current_scene.debug_hooks == null, "normal no cheats")
	current_scene.toggle_pause()
	check(paused, "pause")
	current_scene.leave_paused_run(true)
	await frames(8)
	check(not paused and current_scene.run_state.insight.get_rank() == 0, "real restart")
	current_scene.toggle_pause()
	current_scene.leave_paused_run(false)
	await frames(5)
	check(not paused and current_scene.scene_file_path.ends_with("title_screen.tscn"), "Back to Title")
	check(change_scene_to_file("res://scenes/debug/debug_arena.tscn") == OK, "debug fixture")
	await frames(8)
	var fixture = current_scene
	var arena = fixture.arena
	arena.debug_hooks.execute(&"insight", 3)
	arena.debug_hooks.execute(&"insight_probes")
	check(arena.get_node("InsightProbes").get_child_count() == 5, "original probes")
	arena.debug_hooks.execute(&"insight_visit", &"echo_shrine")
	await frames(4)
	check(arena.flow_state == 8 and paused, "original Echo Shrine menu")
	check(arena.discovery.menu.size.is_equal_approx(root.get_visible_rect().size), "full-screen overlay")
	fixture.reset_fixture()
	await frames(8)
	check(not paused and fixture.arena.run_state.insight.get_rank() == 0, "fixture reset")
	check(fixture.arena.discovery.model.pending.is_empty(), "reset clears pending offer")
	fixture.exit_fixture()
	await frames(5)
	check(not paused, "fixture exit")
	check(int(progress.results_committed) == 0 and progress.has_debug_lease(), "left runs commit no result; lease still held")
	progress.end_debug_lease()
	root.get_node("GameAudio").stop_all_sfx()
	root.get_node("GameAudio").stop_music(0.0)
	await frames(8)
	print("COORDINATOR REGRESSION PASS checks=", checks)
	quit()
