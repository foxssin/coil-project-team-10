extends SceneTree

# ---------------------------------------------------------------------------
# MUTATION SHARDS LOAD: deterministic, bounded-load diagnostics. Correctness
# assertions are separate from the timing lines, which are INFORMATIONAL only
# (no frame-rate or wall-clock promise; headless timing says nothing about a
# rendered frame).
#
#   model long run  3,000 seeded frames with 40 drops each (120,000 drops) over
#                   a wandering player: records never exceed the per-area cap,
#                   saturation aggregates exactly, flights stay bounded, the
#                   drain stays within 16 grants per frame, and the final
#                   sweep plus drain end in bounded steps with every XP point
#                   accounted for
#   arena churn     the real Endless arena at the shipped 240 live enemies:
#                   150 frames, 30 genuine kills per frame, refilled to 240
#                   each frame, the player walking through the field; live
#                   enemies stay <= 240, shard records stay <= the cap, the
#                   visual node count never grows, drawn instances stay
#                   bounded and the ledger is conserved
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/mutation_shards_load.gd
# Prints "MUTATION SHARDS LOAD checks=N failures=M" (plus "info:" lines).
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const LIVE_CAP := 240
const STEP := 0.05
const HIGH_LEVEL := 9000

var checks := 0
var failures := 0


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
	var gi: Node = root.get_node("GameInput")
	var gl: Node = root.get_node("GameLocale")
	var ga: Node = root.get_node("GameAudio")
	var gp: Node = root.get_node("GameProgress")
	var session: Node = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	_test_model_long_run()
	session.selected_character = 0
	session.selected_mode = 0
	await _test_arena_churn()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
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
	await create_timer(0.3, true, false, true).timeout
	print("MUTATION SHARDS LOAD checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)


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


# --------------------------------------------------------------- model run --

func _test_model_long_run() -> void:
	var model := MutationShardModel.new()
	var state := RunState.new()
	state.level = HIGH_LEVEL
	var rng := RandomNumberGenerator.new()
	rng.seed = 7071
	var cap := MutationShardModel.MAX_RECORDS_PER_AREA
	var player := Vector3.ZERO
	var max_records := 0
	var max_moving := 0
	var max_grant := 0
	var total_usec := 0
	var worst_usec := 0
	var frame_count := 3000
	for frame in range(frame_count):
		for index in range(40):
			var point := player + Vector3(rng.randf_range(-60.0, 60.0), 0.0, rng.randf_range(-60.0, 60.0))
			model.drop(&"surface", point, 1 + rng.randi_range(0, 6))
		player += Vector3(cos(float(frame) * 0.01) * 0.3, 0.0, sin(float(frame) * 0.013) * 0.3)
		var started := Time.get_ticks_usec()
		model.advance(STEP, player, &"surface")
		var paid := model.drain(state, 16)
		var spent := Time.get_ticks_usec() - started
		total_usec += spent
		worst_usec = maxi(worst_usec, spent)
		max_records = maxi(max_records, model.live_count())
		max_moving = maxi(max_moving, model.moving_count())
		max_grant = maxi(max_grant, int(paid.granted))
	check(max_records <= cap and model.max_records_seen <= cap, "120,000 drops never exceed %d records (max %d)" % [cap, max_records])
	check(model.aggregations > 0 and model.merges > 0, "the long run saturated: drops merged and aggregated exactly")
	check(max_moving <= cap, "flights stay bounded by the record cap (max %d)" % max_moving)
	check(max_grant <= 16 * RunState.MAX_XP_PER_GRANT, "a frame never pays more than 16 bounded grants")
	check(model.is_conserved() and state.total_xp == model.granted_total, "every dropped XP point is on the ground, owed or paid")
	var sweep_steps := 0
	model.begin_sweep_all(&"surface", player)
	while model.moving_count() > 0 and sweep_steps < 200:
		model.advance(STEP, player, &"surface")
		sweep_steps += 1
	check(model.live_count() == 0 and sweep_steps <= ceili((MutationShardModel.SWEEP_SECONDS + MutationShardModel.MAX_SWEEP_STAGGER) / STEP) + 1,
		"the final sweep of a saturated field ends in bounded steps (%d)" % sweep_steps)
	var bound := ceili(float(model.owed) / float(16 * RunState.MAX_XP_PER_GRANT)) + 1
	var drain_steps := 0
	while model.owed > 0 and drain_steps < bound + 5:
		model.drain(state, 16)
		drain_steps += 1
	check(model.owed == 0 and drain_steps <= bound and state.total_xp == model.dropped_total and model.is_conserved(),
		"the owed remainder drains in bounded steps; paid == dropped (%d XP)" % model.dropped_total)
	print("info: model long run %d frames, avg %.1f us, worst %d us per advance+drain (informational)"
		% [frame_count, float(total_usec) / float(frame_count), worst_usec])


# -------------------------------------------------------------- arena churn --

func _test_arena_churn() -> void:
	paused = false
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, 5151)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 1.0e9
	arena.run_state.level = HIGH_LEVEL
	paused = true
	var walker: EnemyDefinition = load(WALKER)
	var rng := RandomNumberGenerator.new()
	rng.seed = 9090
	var visual: Node3D = arena.shards.get_visual_root()
	var visual_nodes: int = visual.get_child_count()
	var controller_nodes: int = arena.shards.get_child_count()
	var cap := MutationShardModel.MAX_RECORDS_PER_AREA
	var live_ok := true
	var records_ok := true
	var drawn_ok := true
	var nodes_ok := true
	var kills := 0
	var total_usec := 0
	var worst_usec := 0
	var frame_count := 150
	_fill(arena, walker, rng)
	check(int(arena.director.live_enemy_count()) == LIVE_CAP, "the field holds the shipped 240 live enemies")
	for frame in range(frame_count):
		var center: Vector3 = arena.player.global_position
		var live: Array[Node] = []
		for enemy in arena.enemies.get_children():
			if not bool(enemy.is_dead):
				live.append(enemy)
		for index in range(30):
			if live.is_empty():
				break
			var victim: Node = live.pop_at(rng.randi_range(0, live.size() - 1))
			victim.take_hit(float(victim.health) + 1.0)
			kills += 1
		# Corpses finish their death squash only in unpaused frames; dispose
		# of already-defeated bodies (never a kill path) before refilling.
		for corpse in arena.enemies.get_children():
			if bool(corpse.is_dead):
				arena.enemies.remove_child(corpse)
				corpse.queue_free()
		_fill(arena, walker, rng)
		if int(arena.director.live_enemy_count()) > LIVE_CAP:
			live_ok = false
		arena.player.global_position = center + Vector3(cos(float(frame) * 0.08), 0.0, sin(float(frame) * 0.08)) * 0.6
		var started := Time.get_ticks_usec()
		arena.advance_frame(STEP)
		var spent := Time.get_ticks_usec() - started
		total_usec += spent
		worst_usec = maxi(worst_usec, spent)
		if int(arena.flow_state) != 0:
			break
		if arena.shards.live_count() > cap * 2 or arena.shards.model.area_count(&"surface") > cap:
			records_ok = false
		if int(arena.shards.visible_count()) > cap * MutationShardArt.tier_count():
			drawn_ok = false
		if visual.get_child_count() != visual_nodes or arena.shards.get_child_count() != controller_nodes:
			nodes_ok = false
	await frames(1)
	paused = true
	var model: MutationShardModel = arena.shards.model
	check(int(arena.flow_state) == 0 and kills >= frame_count * 30 - 30, "the churn ran its genuine kills (%d)" % kills)
	check(live_ok, "live enemies never exceed the shipped cap of 240")
	check(records_ok and model.max_records_seen <= cap, "shard records stay within the per-area cap (max %d)" % model.max_records_seen)
	check(drawn_ok and nodes_ok, "drawn instances are bounded and no visual node was created per shard")
	check(int(model.drops) == kills and model.dropped_total == kills and model.is_conserved(),
		"every genuine kill dropped exactly its XP; the ledger is conserved")
	check(model.collected_total > 0 and arena.run_state.total_xp == model.granted_total,
		"the walking player collected shards through the real pipeline")
	print("info: arena churn %d frames at %d live, avg %.2f ms, worst %.2f ms per advance_frame (informational, headless)"
		% [frame_count, LIVE_CAP, float(total_usec) / float(frame_count) / 1000.0, float(worst_usec) / 1000.0])
	print("info: shards records max %d, merges %d, aggregations %d, collected %d of %d XP"
		% [model.max_records_seen, model.merges, model.aggregations, model.collected_total, model.dropped_total])


func _fill(arena: Node, walker: EnemyDefinition, rng: RandomNumberGenerator) -> void:
	var center: Vector3 = arena.player.global_position
	var attempts := 0
	while int(arena.director.live_enemy_count()) < LIVE_CAP and attempts < 600:
		attempts += 1
		var angle := rng.randf() * TAU
		var distance := rng.randf_range(1.0, 26.0)
		var point := center + Vector3(cos(angle) * distance, 0.0, sin(angle) * distance)
		var enemy: Node3D = arena.director.spawn_definition(walker, {}, point)
		if enemy != null:
			enemy.set_physics_process(false)
