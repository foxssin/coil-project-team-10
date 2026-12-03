extends SceneTree

# Screenshot captures of the title, Controls menu (every prompt family,
# 640x480, pseudo locale), the Scythe and the pause menu. Not a pass/fail
# suite: a human reviews the images. Versioned test tool, never exported.
# The detailed glyph pages live in tests/visual/prompt_glyph_visual.gd.
#
# Run with a rendering device (not --headless), from the project root:
#   <godot_console.exe> --path . --audio-driver Dummy \
#       --script res://tests/visual/presentation_visual.gd [-- --out=<folder>]
# Default output: tests/output/presentation/ (git-ignored).

const TestPaths := preload("res://tests/support/test_paths.gd")
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const ARENA_SCENE := "res://scenes/run/arena.tscn"

func _initialize() -> void:
	run.call_deferred()

func settle() -> void:
	for index in range(8):
		await process_frame
	await RenderingServer.frame_post_draw

func capture(label: String) -> void:
	await settle()
	root.get_texture().get_image().save_png(TestPaths.output_file("presentation", "presentation-" + label + ".png"))

func run() -> void:
	var gi := root.get_node("GameInput")
	var gl := root.get_node("GameLocale")
	var ga := root.get_node("GameAudio")
	var session := root.get_node("RunSession")
	var gp := root.get_node("GameProgress")
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	gi._on_pad_activity(5)
	gi.set_prompt_family(&"xbox")
	change_scene_to_file(TITLE_SCENE)
	await capture("title-controller")
	current_scene._open_options()
	current_scene.audio_options._open_controls()
	gi.set_prompt_family(&"playstation")
	await capture("controls-playstation")
	DisplayServer.window_set_size(Vector2i(640, 480))
	await capture("controls-640")
	gi.set_rumble_enabled(false)
	await capture("controls-640-rumble-disabled")
	gi.set_rumble_enabled(true)
	current_scene.audio_options.controls_menu.close()
	gl.enable_pseudo_locale()
	gl.set_locale_now("en_XA")
	await capture("options-pseudo-640")
	DisplayServer.window_set_size(Vector2i(1280, 720))
	gl.set_locale_now("en")
	for family: StringName in [&"xbox", &"nintendo", &"steam", &"generic"]:
		current_scene.audio_options._open_controls()
		gi.set_prompt_family(family)
		await capture("controls-" + String(family))
		current_scene.audio_options.controls_menu.close()
	current_scene.audio_options.close()
	session.selected_character = 1
	change_scene_to_file(ARENA_SCENE)
	await settle()
	var arena := current_scene
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.player.weapon_pivot.rotation.y = -PI * 0.25
	await capture("scythe")
	gl.set_locale_now("en_XA")
	arena.toggle_pause()
	await capture("pause-pseudo")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await settle()
	gl.disable_pseudo_locale()
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases -= 1
	ga.stop_music(0.0)
	ga.stop_all_sfx()
	await create_timer(0.3).timeout
	print("PRESENTATION VISUAL CAPTURES COMPLETE")
	quit()
