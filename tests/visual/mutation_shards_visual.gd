extends SceneTree

# ---------------------------------------------------------------------------
# MUTATION SHARDS VISUAL: a deterministic rendered fixture over REAL arenas
# (all four persistence leases, fixed seeds, tree paused, fixed steps):
#   tiers.png      the four value tiers side by side (sliver, shard, cluster,
#                  mass) next to a Cure pickup for contrast
#   merged.png     twelve nearby genuine kills merged into one high-value mass
#   attract.png    proximity pickup mid-flight (brightened, shrinking)
#   surface.png    surface shards before travel
#   cistern.png    the Cistern after travel: no surface shard is drawn there,
#                  only the Cistern's own shard
#   finale.png     the secured Timed finale sweep in flight
# Every scene also runs its checks headless (counts, tiers, ownership,
# flights); captures are only written with a rendering device. Captures go to
# res://tests/output/mutation_shards_visual/ unless -- --out=<folder> is given.
#
#   <godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/mutation_shards_visual.gd
# Prints "MUTATION SHARDS VISUAL captures=N checks=N failures=M".
# ---------------------------------------------------------------------------

const Paths := preload("res://tests/support/test_paths.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const OUTPUT := "mutation_shards_visual"

var checks := 0
var failures := 0
var captures := 0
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
	var gi: Node = root.get_node("GameInput")
	var gl: Node = root.get_node("GameLocale")
	var ga: Node = root.get_node("GameAudio")
	var gp: Node = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	await _surface_scenes()
	await _finale_scene()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	print("MUTATION SHARDS VISUAL captures=%d checks=%d failures=%d" % [captures, checks, failures])
	quit(0 if failures == 0 else 1)


func new_arena(mode: int) -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = mode
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, 4242)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 9999.0
	arena.run_state.level = 5000
	arena.hud.hide()
	return arena


func capture(file_name: String) -> void:
	await frames(3)
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(Paths.output_file(OUTPUT, file_name))
	captures += 1


func kill_walker(arena: Node, point: Vector3, xp: int) -> void:
	var enemy: Node3D = arena.director.spawn_definition(load(WALKER) as EnemyDefinition, {"xp_reward": xp}, point)
	if enemy == null:
		return
	enemy.set_physics_process(false)
	enemy.take_hit(float(enemy.health) + 1.0)
	# Remove the corpse so the capture shows the shard, not the death squash.
	if is_instance_valid(enemy) and enemy.get_parent() != null:
		enemy.get_parent().remove_child(enemy)
		enemy.queue_free()


func _surface_scenes() -> void:
	var arena: Node = await new_arena(0)
	paused = true
	var start: Vector3 = arena.player.global_position
	var values := [1, 6, 20, 120]
	for index in range(values.size()):
		kill_walker(arena, start + Vector3(-3.6 + 2.4 * float(index), 0.0, -2.4), int(values[index]))
	arena.cures.spawn_cure(start + Vector3(0.0, 0.0, 2.4), false, true)
	await capture("tiers.png")
	var drawn_tiers := true
	for tier in range(MutationShardArt.tier_count()):
		if int(arena.shards.tier_instance_count(tier)) != 1:
			drawn_tiers = false
	check(drawn_tiers and int(arena.shards.visible_count()) == 4, "one instance per value tier is drawn")
	# Merged / high-value: twelve genuine kills within a metre.
	for index in range(12):
		kill_walker(arena, start + Vector3(6.0 + 0.08 * float(index), 0.0, 1.0 + 0.05 * float(index)), 5)
	var mass := {}
	for record: Dictionary in arena.shards.model.records():
		if int(record.drops) == 12:
			mass = record
	check(not mass.is_empty() and int(mass.xp) == 60 and MutationShardModel.tier_of(60) == 3,
		"twelve neighbouring kills merged into one 60 XP mass")
	await capture("merged.png")
	# Proximity pickup mid-flight.
	arena.player.global_position = start + Vector3(-3.6, 0.0, -1.0)
	arena.advance_frame(0.05)
	arena.advance_frame(0.05)
	check(arena.shards.model.moving_count() >= 1, "a shard flies into the player")
	await capture("attract.png")
	for index in range(10):
		arena.advance_frame(0.05)
	arena.player.global_position = start
	arena.advance_frame(0.0)
	await capture("surface.png")
	var surface_records: int = arena.shards.model.area_count(&"surface")
	# Area ownership: travel underground.
	arena.travel.debug_enabled = true
	paused = false
	check(arena.travel.debug_travel_now(true), "travel to the Cistern")
	await frames(8)
	paused = true
	arena.shards.drop(arena.player.global_position + Vector3(2.5, 0.0, -1.5), 20)
	arena.advance_frame(0.0)
	check(arena.get_area_id() == &"cistern" and arena.shards.model.area_count(&"surface") == surface_records
		and int(arena.shards.visible_count()) == 1, "underground only the Cistern's own shard is drawn")
	await capture("cistern.png")
	paused = false


func _finale_scene() -> void:
	var arena: Node = await new_arena(1)
	paused = true
	var start: Vector3 = arena.player.global_position
	for index in range(16):
		kill_walker(arena, start + Vector3(-7.0 + float(index % 8) * 2.0, 0.0, -5.0 - floorf(float(index) / 8.0) * 2.0), 3 + index)
	arena.elapsed_time = 299.9
	arena.advance_frame(0.1)
	for step in range(35):
		arena.advance_frame(0.1)
	var boss: Node3D = arena.bosses.get_boss()
	check(boss != null, "the finale boss emerges")
	if boss == null:
		return
	boss.set_physics_process(false)
	for step in range(16):
		if bool(boss.call("can_take_damage")):
			break
		boss.call("_physics_process", 0.5)
	boss.take_hit(float(boss.health) + 1.0)
	paused = true
	for step in range(8):
		arena.advance_secured(0.05)
	check(arena.shards.model.sweep_all and arena.shards.model.moving_count() > 0, "the finale sweep is in flight")
	await capture("finale.png")
	paused = false
