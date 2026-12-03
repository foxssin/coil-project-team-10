extends SceneTree

# Character presentation integration check: the real Player scene for all
# catalog IDs (sprite art only where supplied, fallback body/weapon
# otherwise, status tints). Versioned test suite; never part of an export.
#
# Run from the project root (headless for checks only; with a rendering
# device it also saves a comparison image):
#   <godot_console.exe> --path . --audio-driver Dummy \
#       --script res://tests/visual/merge_sprite_check.gd [-- --out=<folder>]
# Prints "MERGE SPRITES checks=N failures=M"; exits 1 on failure.
const TestPaths := preload("res://tests/support/test_paths.gd")
var checks := 0
var failures := 0

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		print("FAIL: ", label)

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var session = root.get_node("RunSession")
	# Gameplay scenes are created below: hold the progression lease first.
	var progress: Node = root.get_node("GameProgress")
	progress.begin_debug_lease()
	var original_character: int = session.selected_character
	var stage := Node3D.new()
	root.add_child(stage)
	var camera := Camera3D.new()
	stage.add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 12.0
	camera.position = Vector3(0, 7, 11)
	camera.look_at(Vector3(0, 1, 0))
	camera.current = true
	var light := DirectionalLight3D.new()
	stage.add_child(light)
	light.rotation_degrees = Vector3(-55, -25, 0)
	light.light_energy = 1.8
	var scene: PackedScene = load("res://scenes/player/player.tscn")
	var catalog = load("res://scripts/characters/character_catalog.gd")
	for index in range(catalog.count()):
		session.selected_character = index
		var player = scene.instantiate()
		stage.add_child(player)
		player.set_physics_process(false)
		player.position = Vector3(float(index - 1) * 3.6, 0, 0)
		var id: StringName = player.character.id
		var sprite := player.get_node("AnimatedSprite3D") as AnimatedSprite3D
		var gun: bool = id == &"gunslinger"
		check(sprite.visible == gun, "%s uses only its own artwork" % id)
		check(player.body_mesh.visible == not gun, "%s keeps fallback body when no sprite supplied" % id)
		check(player.weapon_mesh.visible == not gun, "%s weapon is not silently hidden" % id)
		var label := Label3D.new()
		label.text = String(id)
		label.position = Vector3(float(index - 1) * 3.6, 2.65, 0)
		label.font_size = 30
		stage.add_child(label)
		if gun:
			# The editor may retain an unused default animation alongside the
			# four named directions; validate the real cycles below, not that stub.
			check(sprite.sprite_frames.get_animation_names().size() >= 4, "directional animation collection")
			for animation in [&"walk_up", &"walk_down", &"walk_left", &"walk_right"]:
				check(sprite.sprite_frames.has_animation(animation), "animation exists: %s" % animation)
				check(sprite.sprite_frames.get_frame_count(animation) == 4, "correct four-frame cycle: %s" % animation)
				for frame in range(4):
					var texture := sprite.sprite_frames.get_frame_texture(animation, frame) as AtlasTexture
					check(texture != null and texture.atlas != null, "valid atlas frame")
					if texture != null and texture.atlas != null:
						check(Rect2(Vector2.ZERO, texture.atlas.get_size()).encloses(texture.region), "frame inside imported sheet")
			player.velocity = Vector3.RIGHT
			player._update_sprite_animation(Vector3.RIGHT, Vector3.ZERO)
			check(sprite.animation == &"walk_right" and sprite.is_playing(), "movement drives facing and walk")
			player.velocity = Vector3.ZERO
			player._update_sprite_animation(Vector3.ZERO, Vector3.ZERO)
			check(not sprite.is_playing() and sprite.frame == 0, "idle rests on first frame")
		player.set_status_visuals(true, 2, false, 0.125)
		check(player.status_infected, "%s infection feedback accepts status" % id)
		if gun:
			check(sprite.modulate.g > sprite.modulate.r, "sprite infection tint")
		else:
			check(player.body_material.emission_enabled, "fallback infection emission")
		player.set_status_visuals(false, 0, false, 0)
		if gun:
			check(sprite.modulate == Color.WHITE, "sprite clean tint restored")
		else:
			check(not player.body_material.emission_enabled, "fallback clean tint restored")
	for frame in range(6):
		await process_frame
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		var output := TestPaths.output_file("characters", "merged-characters.png")
		check(root.get_texture().get_image().save_png(output) == OK, "rendered comparison saved")
	session.selected_character = original_character
	root.remove_child(stage)
	stage.queue_free()
	progress.end_debug_lease()
	root.get_node("GameAudio").stop_all_sfx()
	root.get_node("GameAudio").stop_music(0.0)
	await create_timer(0.25).timeout
	print("MERGE SPRITES checks=", checks, " failures=", failures)
	quit(0 if failures == 0 else 1)
