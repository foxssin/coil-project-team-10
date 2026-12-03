extends SceneTree

# Shared pixel-shadow policy and optional rendered comparisons. All real
# game scenes run under persistence leases; no profile/settings are written.
const Paths := preload("res://tests/support/test_paths.gd")
var checks := 0
var failures := 0
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL: ", message)
func frames(count: int = 4) -> void:
	for index in range(count):
		await process_frame
func _initialize() -> void:
	run.call_deferred()
func run() -> void:
	var input: Node = root.get_node("GameInput")
	var locale: Node = root.get_node("GameLocale")
	var audio: Node = root.get_node("GameAudio")
	var progress: Node = root.get_node("GameProgress")
	input.begin_debug_lease()
	locale.begin_debug_lease()
	audio.debug_persistence_leases += 1
	progress.begin_debug_lease()
	var source := PixelShadows.texture_for(Vector2i(12, 8))
	check(source == PixelShadows.texture_for(Vector2i(12, 8)), "equal footprints share a texture")
	var pixels := source.get_image()
	var bands := {}
	for y in range(pixels.get_height()):
		for x in range(pixels.get_width()):
			bands[roundi(pixels.get_pixel(x, y).a * 255.0)] = true
	check(bands.size() == 3 and bands.has(0), "texture contains only two solid opacity bands and transparent corners")
	for character in range(3):
		root.get_node("RunSession").selected_character = character
		var arena: Node = load("res://scenes/run/arena.tscn").instantiate()
		change_scene_to_node(arena)
		await frames(6)
		arena.director.spawning_enabled = false
		arena.player.set_physics_process(false)
		arena.hud.hide()
		var shadow: Sprite3D = arena.player.get_node("Shadow")
		check(shadow.texture == source and shadow.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST,
			"character %d uses the shared nearest-filtered pixel shadow" % character)
		check(shadow.render_priority < 0 and not shadow.no_depth_test, "player shadow is a depth-tested ground layer")
		# Find through the actual authored scene, independent of controller nesting.
		var lights := arena.find_children("Sun", "DirectionalLight3D", true, false)
		check(not lights.is_empty(), "surface has its authored sun")
		for light: DirectionalLight3D in lights:
			check(not light.shadow_enabled, "soft realtime surface shadows are disabled")
		var ids := ["walker", "runner", "tank", "bloated", "jackal", "carrion_vulture", "burrowing_scorpion", "dune_abomination", "thirsting_saint"]
		for index in range(ids.size()):
			var point: Vector3 = arena.player.global_position + Vector3(float(index % 3 - 1) * 4.0, 0, float(index / 3) * -3.0 - 2.0)
			var enemy: Node = arena.director.spawn_definition(load("res://data/enemies/%s.tres" % ids[index]), {}, point)
			check(enemy != null, "%s spawned" % ids[index])
			if enemy == null:
				continue
			enemy.set_physics_process(false)
			var ground: MeshInstance3D = enemy.get_node("GroundShadow")
			var material := ground.material_override as StandardMaterial3D
			check(ground.mesh is PlaneMesh and material.albedo_texture != null
				and material.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST,
				"%s uses a pixel-textured ground plane" % ids[index])
			check(not material.no_depth_test and ground.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
				"%s shadow cannot cast or ignore world depth" % ids[index])
			if ids[index] == "burrowing_scorpion":
				enemy.state = enemy.ScorpionState.TUNNEL
				check(not enemy._ground_shadow_visible(), "buried scorpion has no body shadow")
				enemy.state = enemy.ScorpionState.SURFACE
			if ids[index] in ["dune_abomination", "thirsting_saint"]:
				enemy.state = enemy.BossState.HIDDEN
				check(not enemy._ground_shadow_visible(), "hidden boss has no body shadow")
				enemy.state = enemy.BossState.APPROACH
			if ids[index] == "carrion_vulture":
				enemy.state = enemy.VultureState.CIRCLE
				enemy._update_visuals()
				var high_spread: float = ground.scale.x
				var high_alpha: float = material.albedo_color.a
				enemy.state = enemy.VultureState.RECOVER
				enemy._update_visuals()
				check(high_spread > ground.scale.x and high_alpha < material.albedo_color.a,
					"vulture retains its height-dependent shadow cue")
		var cactus: Node3D = load("res://scenes/environment/cactus.tscn").instantiate()
		arena.add_child(cactus)
		cactus.global_position = arena.player.global_position + Vector3(3.0, 0, 1.0)
		if DisplayServer.get_name() != "headless":
			await frames(6)
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png(Paths.output_file("pixel_shadows", "character-%d.png" % character))
	change_scene_to_file("res://scenes/ui/menus/title_screen.tscn")
	await frames(8)
	progress.end_debug_lease()
	locale.end_debug_lease()
	input.end_debug_lease()
	audio.debug_persistence_leases -= 1
	audio.stop_all_sfx()
	audio.stop_music(0.0)
	print("PIXEL SHADOWS checks=", checks, " failures=", failures)
	quit(1 if failures else 0)
