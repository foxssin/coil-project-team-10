extends SceneTree

# Runtime awards, durable local state, deduplication and real Arena producers.
# All persistence is leased; no real user profile/settings are written.
var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL: ", label)
func frames(count: int = 4) -> void:
	for index in range(count):
		await process_frame
func _initialize() -> void:
	run.call_deferred()
func facts() -> Dictionary:
	return {"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes"}
func count(metric: StringName) -> int:
	return gp.get_profile().get_counter(metric)
func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	await test_live_awards()
	await test_checkpoints_and_taint()
	await test_save_failure()
	await test_real_arena()
	await test_world_cap()
	paused = false
	change_scene_to_file("res://scenes/ui/menus/title_screen.tscn")
	await frames(6)
	gi.end_debug_lease()
	gl.end_debug_lease()
	ga.debug_persistence_leases -= 1
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	print("RUNTIME ACHIEVEMENTS checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)

func test_live_awards() -> void:
	var store := MemoryProfileStore.new(ProfileOwner.local_owner())
	gp.begin_debug_lease({"store": store, "notifications": true})
	var profile: ProfileData = gp.get_profile()
	profile.add_counter(ProgressMetrics.ENEMIES_DEFEATED, 999)
	profile.add_counter(ProgressMetrics.CARRION_VULTURES_DEFEATED, 24)
	profile.add_counter(ProgressMetrics.BURROWING_SCORPIONS_DEFEATED, 24)
	var notices: Array = []
	var observe := func(id: StringName) -> void: notices.append(id)
	gp.achievement_earned.connect(observe)
	var record: ProgressRun = gp.begin_run(facts())
	check(record.record_kill(&"carrion_vulture", 1), "first genuine enemy accepted")
	check(gp.is_achievement_earned(&"enemies_defeated_1000") and gp.is_achievement_earned(&"carrion_vultures_defeated_25"), "both thresholds grant immediately before RESULT")
	check(not record.record_kill(&"carrion_vulture", 1) and count(ProgressMetrics.ENEMIES_DEFEATED) == 1000, "duplicate identity cannot count twice")
	record._publish_runtime()
	check(count(ProgressMetrics.CARRION_VULTURES_DEFEATED) == 25, "replayed cumulative snapshot adds no delta")
	record.record_kill(&"burrowing_scorpion", 2)
	check(gp.is_achievement_earned(&"burrowing_scorpions_defeated_25"), "Scorpion achievement is live")
	check(not record.record_scheduled_boss(99), "boss without an accepted kill is rejected")
	record.record_kill(&"dune_abomination", 3)
	check(record.record_scheduled_boss(3) and not record.record_scheduled_boss(3), "scheduled boss fact accepts once")
	check(gp.is_achievement_earned(&"abomination_slain"), "scheduled boss achievement is live")
	check(not record.record_elapsed(-1.0) and not record.record_elapsed(NAN), "invalid time rejected")
	record.record_elapsed(599.9)
	check(not gp.is_achievement_earned(&"endless_ten_minutes"), "599 seconds is below the actual threshold")
	record.record_elapsed(600.1)
	check(gp.is_achievement_earned(&"endless_ten_minutes") and record.is_active(), "ten minutes grants during active run")
	check(not record.record_elapsed(599.0) and profile.get_best(ProgressMetrics.ENDLESS_BEST_SECONDS) == 600, "time cannot roll backwards")
	check(count(ProgressMetrics.RUNS_COMPLETED) == 0 and not gp.is_achievement_earned(&"first_run_completed"), "completion-dependent achievement waits")
	check(not gp.is_achievement_earned(&"survival_victory"), "live time/kills never fabricate a Survival victory")
	check(notices.size() == 5 and gp.banner.is_showing(), "five distinct live notices, non-modal banner visible")
	for view in gp.get_achievement_views():
		if view.id in notices:
			check(view.earned and view.value == view.goal, "Progress view immediately shows earned state")
	check(store.writes == 0, "burst does not synchronously write per kill")
	await frames()
	check(store.writes == 1, "all immediate awards share one deferred save")
	var kills: int = count(ProgressMetrics.ENEMIES_DEFEATED)
	record.finish({"victory": false, "kills": 3, "elapsed": 600.2, "bosses_defeated": 1})
	check(count(ProgressMetrics.ENEMIES_DEFEATED) == kills and count(ProgressMetrics.SCHEDULED_BOSSES_DEFEATED) == 1, "RESULT reconciles without replaying live kills/bosses")
	check(count(ProgressMetrics.RUNS_COMPLETED) == 1 and gp.is_achievement_earned(&"first_run_completed"), "real completion grants at RESULT")
	check(not record.finish({}) and not record.record_kill(&"walker", 4), "finished record rejects late callbacks")
	await frames()
	gp.achievement_earned.disconnect(observe)
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": store, "notifications": true})
	check(gp.is_achievement_earned(&"endless_ten_minutes") and not gp.banner.is_showing(), "reload retains grants without replaying notices")
	check(count(ProgressMetrics.ENEMIES_DEFEATED) == kills, "reload retains exact counters")
	gp.end_debug_lease()

func test_checkpoints_and_taint() -> void:
	var store := MemoryProfileStore.new(ProfileOwner.local_owner())
	gp.begin_debug_lease({"store": store})
	var record: ProgressRun = gp.begin_run(facts())
	for index in range(250):
		record.record_kill(&"walker", index + 1)
	check(count(ProgressMetrics.ENEMIES_DEFEATED) == 250 and store.writes == 0, "250 runtime kills are visible without 250 disk writes")
	gp._process(2.1)
	await frames()
	check(store.writes == 1, "ordinary stats checkpoint after bounded delay")
	record.record_kill(&"runner", 251)
	record.abandon()
	await frames()
	check(count(ProgressMetrics.ENEMIES_DEFEATED) == 251 and count(ProgressMetrics.RUNS_COMPLETED) == 0 and store.writes == 2, "abandon saves accepted live facts without completion")
	var stale: ProgressRun = gp.begin_run(facts())
	gp.begin_run(facts())
	check(not stale.record_kill(&"walker", 252), "replaced run cannot send a late kill")
	var debug_facts := facts()
	debug_facts.eligible = false
	var debug_run: ProgressRun = gp.begin_run(debug_facts)
	debug_run.record_kill(&"walker", 1)
	debug_run.record_elapsed(9999.0)
	debug_run.finish({"kills": 1000, "elapsed": 9999.0})
	check(count(ProgressMetrics.ENEMIES_DEFEATED) == 251 and not gp.is_achievement_earned(&"endless_ten_minutes"), "debug run cannot change metrics or grants")
	var mixed: ProgressRun = gp.begin_run(facts())
	mixed.record_kill(&"walker", 1)
	mixed.taint(&"debug_bypass")
	mixed.record_kill(&"walker", 2)
	mixed.finish({"kills": 999})
	check(count(ProgressMetrics.ENEMIES_DEFEATED) == 252 and count(ProgressMetrics.RUNS_COMPLETED) == 0, "later taint preserves earlier earned fact, rejects everything after")
	await frames()
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": store})
	check(count(ProgressMetrics.ENEMIES_DEFEATED) == 252, "abandoned live stats survive reload")
	gp.end_debug_lease()

func test_save_failure() -> void:
	var store: MemoryProfileStore = load("res://tests/fixtures/faulty_memory_profile_store.gd").new(ProfileOwner.local_owner())
	gp.begin_debug_lease({"store": store, "notifications": true})
	gp.get_profile().add_counter(ProgressMetrics.CARRION_VULTURES_DEFEATED, 24)
	store.fail_writes = true
	var record: ProgressRun = gp.begin_run(facts())
	record.record_kill(&"carrion_vulture", 1)
	await frames()
	check(gp.state == gp.State.SAVE_FAILED and gp.dirty and gp.is_achievement_earned(&"carrion_vultures_defeated_25"), "failed disk write retains earned grant in memory")
	store.fail_writes = false
	check(gp.flush_now(), "save retry succeeds")
	record.abandon()
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": store})
	check(gp.is_achievement_earned(&"carrion_vultures_defeated_25"), "retried grant persists after reload")
	gp.end_debug_lease()

func test_real_arena() -> void:
	var store := MemoryProfileStore.new(ProfileOwner.local_owner())
	gp.begin_debug_lease({"store": store, "notifications": true})
	gp.get_profile().add_counter(ProgressMetrics.BURROWING_SCORPIONS_DEFEATED, 24)
	var session: Node = root.get_node("RunSession")
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	session.selected_character = 0
	session.selected_mode = 0
	var arena: Node = load("res://scenes/run/arena.tscn").instantiate()
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	var enemy: Node = arena.director.spawn_definition(load("res://data/enemies/burrowing_scorpion.tres"), {}, arena.player.global_position + Vector3(0, 0, -8))
	enemy.set_physics_process(false)
	enemy.take_hit(enemy.health + 1.0)
	check(gp.is_achievement_earned(&"burrowing_scorpions_defeated_25") and arena.progress_run.is_active(), "real enemy death awards during live Arena")
	var xp: int = arena.run_state.total_xp
	# Mutation Shards patch: kill XP is a dropped shard, so the replay check
	# also covers the shard ledger (XP is no longer granted at the kill).
	var dropped: int = arena.shards.model.dropped_total
	check(dropped == int(enemy.get_xp_reward()) and arena.shards.model.drops == 1, "the real death dropped exactly one shard with its XP")
	arena.on_enemy_defeated(enemy)
	check(arena.kill_count == 1 and arena.run_state.total_xp == xp and arena.shards.model.dropped_total == dropped
		and count(ProgressMetrics.BURROWING_SCORPIONS_DEFEATED) == 25, "duplicate callback cannot replay XP, shards, counters or rewards")
	var gone: Node = arena.director.spawn_definition(load("res://data/enemies/walker.tres"), {}, arena.player.global_position + Vector3(4, 0, -8))
	gone.get_parent().remove_child(gone)
	gone.queue_free()
	check(arena.kill_count == 1, "despawn gives no kill")
	paused = true
	arena.toggle_pause()
	var before: int = arena.progress_run.runtime_seconds
	arena.advance_frame(10.0)
	check(arena.progress_run.runtime_seconds == before, "paused Arena does not track time")
	arena.toggle_pause()
	paused = true
	arena.elapsed_time = 599.8
	arena.advance_frame(0.3)
	check(gp.is_achievement_earned(&"endless_ten_minutes"), "real active Arena time triggers ten-minute grant")
	paused = false
	change_scene_to_file("res://scenes/ui/menus/title_screen.tscn")
	await frames(6)
	check(count(ProgressMetrics.RUNS_COMPLETED) == 0 and gp.is_achievement_earned(&"endless_ten_minutes"), "Title retains live awards without RESULT")
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": store})
	check(gp.is_achievement_earned(&"endless_ten_minutes") and gp.is_achievement_earned(&"burrowing_scorpions_defeated_25"), "real-scene awards survive stored-profile reload")
	gp.end_debug_lease()
	session.selected_character = saved_character
	session.selected_mode = saved_mode


func test_world_cap() -> void:
	gp.begin_debug_lease()
	var arena: Node = load("res://scenes/run/arena.tscn").instantiate()
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.combat.clear_transient_actors(null)
	paused = true
	# The 300 candidate failed native profiling; 240 ships (DirectorRules LIVE CAPS).
	var cap: int = DirectorRules.SHIPPED_MAX_LIVE_ENEMIES
	check(cap == 240 and arena.director.max_enemies == cap, "Overworld config uses the shipped 240 live cap")
	var spawned := 0
	var definition: EnemyDefinition = load("res://data/enemies/walker.tres")
	for index in range(cap):
		var enemy: Node = arena.director.spawn_definition(definition, {}, Vector3(float(index % 25) * 2.0, 0, float(index / 25) * 2.0))
		if enemy != null:
			spawned += 1
	check(spawned == cap and arena.director.live_enemy_count() == cap, "Overworld can instantiate all 240 real actors")
	check(arena.director.spawn_definition(definition, {}, Vector3.ZERO) == null, "Overworld rejects the 241st actor")
	paused = false
	change_scene_to_file("res://scenes/ui/menus/title_screen.tscn")
	await frames(6)
	check(count(ProgressMetrics.ENEMIES_DEFEATED) == 0, "crowd teardown creates no fake kills")
	gp.end_debug_lease()
