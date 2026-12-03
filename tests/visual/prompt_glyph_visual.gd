extends SceneTree

# ---------------------------------------------------------------------------
# Prompt glyph visual fixture (versioned test tool - never shipped, excluded
# from the export preset). Renders every prompt family at several sizes and
# saves PNG screenshots for manual inspection, plus the real menus that show
# the controller's pause button.
#
# Needs a rendering driver (NOT --headless). From the project root:
#   <godot.exe> --path . --audio-driver Dummy \
#       --script res://tests/visual/prompt_glyph_visual.gd [-- --out=<folder>]
# Without --out the PNGs go to tests/output/prompt_glyphs/ (git-ignored).
# Prints "PROMPT GLYPH VISUAL captures=N" when done.
#
# Pages
#   glyphs-<height>px.png         families x buttons at one glyph height
#   glyphs-<height>px-guides.png  the same with cyan centre lines through
#                                 every frame and the measured text ink box
#                                 in magenta (centred ink = boxes straddle
#                                 both cyan lines symmetrically)
#   controls-<family>.png, controls-capture-<family>.png,
#   controls-rumble-disabled.png, controls-de.png, pause-<family>.png
# Settings and language are protected by the debug leases; nothing is saved.
# ---------------------------------------------------------------------------

const TestPaths := preload("res://tests/support/test_paths.gd")
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const HEIGHTS := [16.0, 20.0, 26.0, 32.0, 48.0]
const FAMILIES := [&"xbox", &"playstation", &"nintendo", &"steam", &"generic"]
const PAD := 5
const BACKGROUND := Color(0.09, 0.055, 0.04, 1.0)
const GUIDE := Color(0.0, 1.0, 1.0, 0.6)
const INK_BOX := Color(1.0, 0.0, 1.0, 0.7)

var out_dir := ""
var captures := 0
var gi: Node
var gl: Node
var ga: Node
var session: Node


func _initialize() -> void:
	_run.call_deferred()


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func settle() -> void:
	await frames(8)
	await RenderingServer.frame_post_draw


func capture(page_name: String) -> void:
	await settle()
	var path := out_dir.path_join(page_name + ".png")
	var error := root.get_texture().get_image().save_png(path)
	if error == OK:
		captures += 1
	else:
		print("CAPTURE FAILED ", path, " error=", error)


func tap_pad(button: JoyButton) -> void:
	var event := InputEventJoypadButton.new()
	event.device = PAD
	event.button_index = button
	event.pressed = true
	Input.parse_input_event(event)
	await frames(2)
	event = event.duplicate()
	event.pressed = false
	Input.parse_input_event(event)
	await frames(3)


func _run() -> void:
	out_dir = TestPaths.output_dir("prompt_glyphs")
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	session = root.get_node("RunSession")
	gi.call("begin_debug_lease")
	gl.call("begin_debug_lease")
	ga.debug_persistence_leases += 1
	var gp := root.get_node("GameProgress")
	gp.call("begin_debug_lease")
	gi.call("reset_settings")
	gl.call("set_choice", "en")
	DisplayServer.window_set_size(Vector2i(1280, 720))

	for height: float in HEIGHTS:
		for guides in [false, true]:
			var page := _build_page(height, guides)
			root.add_child(page)
			await capture("glyphs-%02dpx%s" % [int(height), "-guides" if guides else ""])
			page.queue_free()
			await frames(2)

	await _capture_menus()

	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	gi.call("reset_settings")
	gl.call("set_choice", "en")
	gp.call("end_debug_lease")
	gl.call("end_debug_lease")
	gi.call("end_debug_lease")
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.call("stop_music", 0.0)
	ga.call("stop_all_sfx")
	await create_timer(0.3, true, false, true).timeout
	print("PROMPT GLYPH VISUAL captures=%d folder=%s" % [captures, out_dir])
	quit()


# ------------------------------------------------------------ glyph pages --

func _descriptors(family: StringName) -> Array:
	var list: Array = []
	for button in [JOY_BUTTON_A, JOY_BUTTON_B, JOY_BUTTON_X, JOY_BUTTON_Y,
			JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER]:
		list.append(PromptCatalog.pad_button_prompt(family, button))
	list.append(PromptCatalog.pad_axis_prompt(family, JOY_AXIS_TRIGGER_LEFT, 1))
	list.append(PromptCatalog.pad_axis_prompt(family, JOY_AXIS_TRIGGER_RIGHT, 1))
	list.append(PromptCatalog.pad_button_prompt(family, JOY_BUTTON_LEFT_STICK))
	list.append(PromptCatalog.stick_prompt(family, true))
	list.append(PromptCatalog.pad_button_prompt(family, JOY_BUTTON_DPAD_UP))
	list.append(PromptCatalog.pad_button_prompt(family, JOY_BUTTON_START))
	list.append(PromptCatalog.pad_button_prompt(family, JOY_BUTTON_BACK))
	list.append(PromptCatalog.pad_button_prompt(family, JOY_BUTTON_GUIDE))
	return list


func _keyboard_descriptors() -> Array:
	return [PromptCatalog.key_prompt(KEY_W), PromptCatalog.key_prompt(KEY_E), PromptCatalog.key_prompt(KEY_SPACE),
		PromptCatalog.key_prompt(KEY_ESCAPE), PromptCatalog.key_prompt(KEY_ENTER), PromptCatalog.mouse_prompt(MOUSE_BUTTON_LEFT),
		PromptCatalog.composite_prompt("WASD", "WASD", "keyboard", "key"), PromptCatalog.unbound_prompt()]


func _build_page(height: float, guides: bool) -> Control:
	var page := Control.new()
	page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var background := ColorRect.new()
	background.color = BACKGROUND
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	page.add_child(background)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 24)
	page.add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 14)
	margin.add_child(column)
	column.add_child(_label("Prompt glyphs - height %d px%s" % [int(height), " - guides: cyan centre, magenta ink" if guides else ""], 18))
	for family: StringName in FAMILIES:
		column.add_child(_row(String(family), _descriptors(family), height, guides))
	column.add_child(_row("keyboard", _keyboard_descriptors(), height, guides))
	return page


func _row(caption: String, descriptors: Array, height: float, guides: bool) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var label := _label(caption, 15)
	label.custom_minimum_size = Vector2(110, 0)
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(label)
	for descriptor: Dictionary in descriptors:
		var glyph := PromptGlyph.new()
		glyph.glyph_height = height
		glyph.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		glyph.show_prompt(descriptor)
		row.add_child(glyph)
		if guides:
			var overlay := Control.new()
			overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
			overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			overlay.draw.connect(_draw_guides.bind(overlay, glyph))
			glyph.add_child(overlay)
	return row


func _draw_guides(overlay: Control, glyph: PromptGlyph) -> void:
	var frame := glyph.get_frame_rect()
	var center := frame.get_center()
	overlay.draw_line(Vector2(frame.position.x, center.y), Vector2(frame.end.x, center.y), GUIDE, 1.0)
	overlay.draw_line(Vector2(center.x, frame.position.y), Vector2(center.x, frame.end.y), GUIDE, 1.0)
	var text := glyph.get_label_text()
	if text.is_empty() or not glyph.get_symbol().is_empty():
		return
	var metrics := glyph.measure_text(text)
	var ink: Rect2 = metrics["ink"]
	var origin := glyph.text_origin(text, center)
	overlay.draw_rect(Rect2(origin + ink.position, ink.size), INK_BOX, false, 1.0)


func _label(text: String, font_size: int) -> Label:
	# Fixture captions are developer text: never translated.
	var label := Label.new()
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", Color(1.0, 0.94, 0.82))
	return label


# ----------------------------------------------------------- menu captures --

func _open_controls() -> Control:
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	current_scene._open_options()
	await frames(2)
	current_scene.audio_options._open_controls()
	await frames(2)
	return current_scene.audio_options.controls_menu


func _capture_menus() -> void:
	gi.call("_on_pad_activity", PAD)
	for family: StringName in [&"xbox", &"playstation", &"nintendo"]:
		gi.call("set_prompt_family", family)
		var controls: Control = await _open_controls()
		# Scroll to the bottom so the fixed Pause / back row is visible.
		controls.scroll.scroll_vertical = 100000
		await capture("controls-" + String(family))
		controls._begin_capture(&"dash", &"pad", controls.pad_buttons[&"dash"])
		await capture("controls-capture-" + String(family))
		controls._cancel_capture("Binding unchanged.")
		controls.close()
	gi.call("set_prompt_family", &"xbox")
	var menu: Control = await _open_controls()
	gi.call("set_rumble_enabled", false)
	await capture("controls-rumble-disabled")
	gi.call("set_rumble_enabled", true)
	gl.call("set_choice", "de")
	await capture("controls-de")
	gl.call("set_choice", "en")
	menu.close()
	session.selected_character = 0
	session.selected_mode = 0
	for family: StringName in [&"xbox", &"playstation", &"nintendo", &"steam", &"generic"]:
		gi.call("set_prompt_family", family)
		paused = false
		change_scene_to_file(ARENA_SCENE)
		await frames(6)
		var arena := current_scene
		arena.director.spawning_enabled = false
		await tap_pad(JOY_BUTTON_START)
		await capture("pause-" + String(family))
	paused = false
	gi.call("set_prompt_family", &"auto")
