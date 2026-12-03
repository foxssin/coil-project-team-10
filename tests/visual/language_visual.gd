extends SceneTree

# Screenshot captures of German and Polish menus, Controls, character select
# and the upgrade modal at 1280x720 and 640x480. Not a pass/fail suite: a
# human reviews the images. Versioned test tool, never exported.
#
# Run with a rendering device (not --headless), from the project root:
#   <godot_console.exe> --path . --audio-driver Dummy \
#       --script res://tests/visual/language_visual.gd [-- --out=<folder>]
# Default output: tests/output/language/ (git-ignored).

const TestPaths := preload("res://tests/support/test_paths.gd")
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const CHARACTER_SELECT_SCENE := "res://scenes/ui/menus/character_select.tscn"
const ARENA_SCENE := "res://scenes/run/arena.tscn"

func _initialize() -> void:
	run.call_deferred()

func settle() -> void:
	for index in range(7):
		await process_frame
	await RenderingServer.frame_post_draw

func capture(label: String) -> void:
	await settle()
	root.get_texture().get_image().save_png(TestPaths.output_file("language", "language-" + label + ".png"))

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
	gi._on_pad_activity(4)
	gi.set_prompt_family(&"xbox")
	for locale in ["de", "pl"]:
		paused = false
		gl.set_choice(locale)
		change_scene_to_file(TITLE_SCENE)
		await capture(locale + "-title")
		current_scene._open_options()
		current_scene.audio_options.language_selector.grab_focus()
		await capture(locale + "-options")
		current_scene.audio_options.language_selector.show_popup()
		await capture(locale + "-language-popup")
		current_scene.audio_options.language_selector.get_popup().hide()
		DisplayServer.window_set_size(Vector2i(640, 480))
		await settle()
		current_scene.audio_options.language_selector.show_popup()
		await capture(locale + "-language-popup-640")
		current_scene.audio_options.language_selector.get_popup().hide()
		DisplayServer.window_set_size(Vector2i(1280, 720))
		current_scene.audio_options._open_controls()
		await capture(locale + "-controls")
		DisplayServer.window_set_size(Vector2i(640, 480))
		await capture(locale + "-controls-640")
		DisplayServer.window_set_size(Vector2i(1280, 720))
		change_scene_to_file(CHARACTER_SELECT_SCENE)
		await capture(locale + "-characters")
		session.selected_character = 1
		change_scene_to_file(ARENA_SCENE)
		await settle()
		var arena := current_scene
		arena.director.spawning_enabled = false
		arena.run_state.grant_bonus_level()
		arena.check_level_up()
		await capture(locale + "-upgrades")
		DisplayServer.window_set_size(Vector2i(640, 480))
		await capture(locale + "-upgrades-640")
		DisplayServer.window_set_size(Vector2i(1280, 720))
		paused = false
	change_scene_to_file(TITLE_SCENE)
	await settle()
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases -= 1
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3).timeout
	print("LANGUAGE VISUAL CAPTURES COMPLETE")
	quit()
