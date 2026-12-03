extends SceneTree

# ---------------------------------------------------------------------------
# Controls menu, rumble settings and system-button prompt validation
# (versioned test suite - never shipped, excluded from the export preset).
#
# Run (native console build, from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/validation/controls_rumble_validation.gd
# Prints "CONTROLS RUMBLE VALIDATION passed=N failed=M" and exits 1 on
# failure.
#
# Covers: the four exact intensity factors, version 1 -> 2 migration (tie
# rule, disabled, malformed, non-finite, missing, future version), version 2
# save/load including a disabled state surviving reload, remembered level
# while disabled, Reset defaults, GameInput rumble gating/stop, no saves
# during live edits, the dependent intensity row (hide/show, focus chain,
# focus repair, Reset, external changes), real synthetic keyboard and
# controller events, live locale switching (en/de/pl), pause safety, the
# Xbox Menu / PlayStation Options system-button descriptors on every surface
# that shows the pause button, and measured prompt text centering.
#
# ISOLATION: holds the GameInput/GameLocale/GameAudio debug leases for the
# whole run; persistence uses a temporary fixture file under tests/output/
# that is deleted again. Autoloads are fetched from /root (SceneTree scripts
# are parsed before autoload names exist). All input is synthetic
# InputEvents; this is NOT a physical controller or vibration-motor test.
# ---------------------------------------------------------------------------

const OUTPUT_DIR := "res://tests/output"
const TEMP_FILE := "res://tests/output/controls_rumble_validation_input.cfg"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const PAD := 5
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const LOW := 0
const MEDIUM := 1
const HIGH := 2
const MAXIMUM := 3

var passed := 0
var failed := 0
var gi: Node
var gl: Node
var ga: Node
var session: Node


func _initialize() -> void:
	_run.call_deferred()


func check(ok: bool, label: String) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
		print("FAIL: ", label)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func seconds(value: float) -> void:
	await create_timer(value, true, false, true).timeout


func tap_pad(button: JoyButton, device: int = PAD) -> void:
	var event := InputEventJoypadButton.new()
	event.device = device
	event.button_index = button
	event.pressed = true
	Input.parse_input_event(event)
	await frames(2)
	event = event.duplicate()
	event.pressed = false
	Input.parse_input_event(event)
	await frames(3)


func tap_key(physical: Key) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = physical
	event.keycode = physical
	event.pressed = true
	Input.parse_input_event(event)
	await frames(2)
	event = event.duplicate()
	event.pressed = false
	Input.parse_input_event(event)
	await frames(3)


func _run() -> void:
	gi = root.get_node_or_null("/root/GameInput")
	gl = root.get_node_or_null("/root/GameLocale")
	ga = root.get_node_or_null("/root/GameAudio")
	session = root.get_node_or_null("/root/RunSession")
	check(gi != null and gl != null and ga != null and session != null, "autoloads present")
	if gi == null or gl == null or ga == null or session == null:
		_quit()
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT_DIR))
	gi.call("begin_debug_lease")
	gl.call("begin_debug_lease")
	ga.debug_persistence_leases += 1
	# Real arenas below report to a temporary progression profile only.
	var gp := root.get_node("/root/GameProgress")
	gp.call("begin_debug_lease")
	var real_saves: int = gi.save_count
	gi.call("reset_settings")
	gl.call("set_choice", "en")

	_test_levels()
	_test_migration()
	_test_version_two_files()
	await _test_service()
	_test_prompt_descriptors()
	_test_glyph_centering()
	await _test_controls_menu()
	await _test_locale_switch()
	await _test_pause_surfaces()

	check(gi.save_count == real_saves, "no input settings file was written")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TEMP_FILE))
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	gi.call("reset_settings")
	gl.call("set_choice", "en")
	gp.call("end_debug_lease")
	gl.call("end_debug_lease")
	gi.call("end_debug_lease")
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.call("stop_all_sfx")
	ga.call("stop_music", 0.0)
	await create_timer(0.3, true, false, true).timeout
	_quit()


func _quit() -> void:
	print("CONTROLS RUMBLE VALIDATION passed=%d failed=%d" % [passed, failed])
	quit(1 if failed > 0 else 0)


# ================================================================ model ==

func _test_levels() -> void:
	check(InputSettings.RUMBLE_FACTORS == [0.25, 0.5, 0.75, 1.0], "exactly four intensity factors 0.25/0.50/0.75/1.00")
	check(InputSettings.RUMBLE_LEVEL_IDS == [&"low", &"medium", &"high", &"maximum"], "stable level IDs")
	var settings := InputSettings.new()
	check(settings.rumble_enabled and settings.rumble_level == HIGH and settings.rumble_strength() == 0.75,
		"default is Enabled + High (0.75)")
	for level in range(4):
		settings.rumble_level = level
		check(settings.rumble_strength() == [0.25, 0.5, 0.75, 1.0][level], "level %d maps to its exact factor" % level)
	settings.rumble_enabled = false
	check(settings.rumble_strength() == 0.0 and settings.rumble_level == MAXIMUM, "disabled sends 0 and keeps the level")
	var cases := [[0.01, LOW], [0.25, LOW], [0.3749, LOW], [0.375, MEDIUM], [0.5, MEDIUM], [0.6249, MEDIUM],
		[0.625, HIGH], [0.7, HIGH], [0.75, HIGH], [0.875, MAXIMUM], [1.0, MAXIMUM]]
	for entry in cases:
		check(InputSettings.level_for_strength(float(entry[0])) == int(entry[1]),
			"strength %s -> level %d (midpoints round up)" % [entry[0], entry[1]])
	check(InputSettings.level_from_id("high") == HIGH and InputSettings.level_from_id("HIGH") == -1 \
		and InputSettings.level_from_id(2) == -1 and InputSettings.level_from_id("extreme") == -1, "level IDs are strict")


func _write_v1(values: Dictionary) -> void:
	var config := ConfigFile.new()
	config.set_value("meta", "version", 1)
	config.set_value("input", "prompt_family", "nintendo")
	config.set_value("input", "confirm_button", "east")
	config.set_value("input", "move_deadzone", 0.3)
	config.set_value("input", "aim_deadzone", 0.35)
	config.set_value("input", "aim_response", 0.2)
	config.set_value("bindings", "dash_key", {"type": "key", "physical": KEY_F})
	for key: String in values:
		config.set_value("input", key, values[key])
	config.save(TEMP_FILE)


func _load_temp() -> InputSettings:
	var loaded := InputSettings.new()
	loaded.load_from(TEMP_FILE)
	return loaded


func _test_migration() -> void:
	var expectations := [[0.0, false, HIGH], [-3.0, false, HIGH], [0.05, true, LOW], [0.25, true, LOW],
		[0.375, true, MEDIUM], [0.5, true, MEDIUM], [0.625, true, HIGH], [0.7, true, HIGH],
		[0.875, true, MAXIMUM], [1.0, true, MAXIMUM], [9.0, true, MAXIMUM], [1, true, MAXIMUM], [0, false, HIGH]]
	for entry in expectations:
		_write_v1({"rumble": entry[0]})
		var loaded := _load_temp()
		check(loaded.loaded_version == 1 and loaded.rumble_enabled == bool(entry[1]) and loaded.rumble_level == int(entry[2]),
			"v1 rumble %s migrates to enabled=%s level=%d" % [entry[0], entry[1], entry[2]])
		check(loaded.prompt_family == &"nintendo" and loaded.confirm_button == InputSettings.CONFIRM_EAST \
			and is_equal_approx(loaded.move_deadzone, 0.3) and is_equal_approx(loaded.aim_deadzone, 0.35) \
			and is_equal_approx(loaded.aim_response, 0.2) and int(loaded.key_bindings[&"dash"].physical) == KEY_F,
			"v1 migration (rumble %s) preserves other preferences and bindings" % [entry[0]])
	for bad: Variant in [NAN, INF, -INF, "loud", true, [0.5]]:
		_write_v1({"rumble": bad})
		var loaded := _load_temp()
		check(loaded.rumble_enabled and loaded.rumble_level == HIGH and loaded.rejected_entries >= 1,
			"malformed v1 rumble %s falls back to Enabled + High" % str(bad))
	_write_v1({})
	var missing := _load_temp()
	check(missing.rumble_enabled and missing.rumble_level == HIGH and missing.rejected_entries == 0,
		"v1 without rumble keeps the defaults without a rejection")
	# Migrated data is written as version 2 (on the next Controls close).
	_write_v1({"rumble": 0.0})
	var migrated := _load_temp()
	check(migrated.save_to(TEMP_FILE) == OK, "migrated settings saved")
	var config := ConfigFile.new()
	config.load(TEMP_FILE)
	check(int(config.get_value("meta", "version", 0)) == 2 and not config.has_section_key("input", "rumble") \
		and config.get_value("input", "rumble_enabled") == false \
		and String(config.get_value("input", "rumble_intensity")) == "high", "rewritten file is version 2 without the legacy key")
	var reloaded := _load_temp()
	check(not reloaded.rumble_enabled and reloaded.rumble_level == HIGH, "a migrated Disabled stays Disabled after reload")


func _test_version_two_files() -> void:
	var settings := InputSettings.new()
	settings.rumble_enabled = false
	settings.rumble_level = LOW
	settings.prompt_family = InputSettings.FAMILY_XBOX
	settings.save_to(TEMP_FILE)
	var loaded := _load_temp()
	check(loaded.loaded_version == 2 and not loaded.rumble_enabled and loaded.rumble_level == LOW \
		and loaded.prompt_family == InputSettings.FAMILY_XBOX, "Disabled + Low survives save and reload")
	loaded.rumble_enabled = true
	loaded.save_to(TEMP_FILE)
	loaded = _load_temp()
	check(loaded.rumble_enabled and loaded.rumble_level == LOW, "re-enabled keeps the remembered Low")
	var config := ConfigFile.new()
	config.set_value("meta", "version", 2)
	config.set_value("input", "prompt_family", "steam")
	config.set_value("input", "rumble_enabled", "yes")
	config.set_value("input", "rumble_intensity", "extreme")
	config.set_value("input", "rumble", 0.0)
	config.save(TEMP_FILE)
	loaded = _load_temp()
	check(loaded.rumble_enabled and loaded.rumble_level == HIGH and loaded.rejected_entries == 2 \
		and loaded.prompt_family == InputSettings.FAMILY_STEAM, "invalid v2 rumble entries reset individually; legacy key ignored")
	config.set_value("input", "rumble_enabled", 0)
	config.set_value("input", "rumble_intensity", 3)
	config.save(TEMP_FILE)
	loaded = _load_temp()
	check(loaded.rumble_enabled and loaded.rumble_level == HIGH and loaded.rejected_entries == 2, "numbers are not accepted as v2 rumble values")
	config = ConfigFile.new()
	config.set_value("meta", "version", 3)
	config.set_value("input", "rumble_enabled", false)
	config.set_value("input", "prompt_family", "xbox")
	config.save(TEMP_FILE)
	loaded = InputSettings.new()
	check(not loaded.load_from(TEMP_FILE) and loaded.rumble_enabled and loaded.prompt_family == InputSettings.FAMILY_AUTO,
		"future version is ignored and keeps every default")
	config = ConfigFile.new()
	config.set_value("meta", "version", "2")
	config.save(TEMP_FILE)
	loaded = InputSettings.new()
	check(not loaded.load_from(TEMP_FILE), "non-integer version is rejected")
	settings = InputSettings.new()
	settings.rumble_enabled = false
	settings.rumble_level = MEDIUM
	settings.reset_to_defaults()
	check(settings.rumble_enabled and settings.rumble_level == HIGH, "reset_to_defaults -> Enabled + High")
	settings.rumble_enabled = false
	var copy := settings.duplicate_settings()
	check(not copy.rumble_enabled and copy.rumble_level == HIGH, "duplicate keeps switch and level separately")


# ============================================================== service ==

func _test_service() -> void:
	gi.call("reset_settings")
	gi.call("_on_pad_activity", PAD)
	check(bool(gi.call("is_controller_mode")), "synthetic controller is active")
	var requests: int = gi.rumble_requests
	for level in range(4):
		check(bool(gi.call("set_rumble_level", level)), "set level %d" % level)
		gi.call("rumble", 1.0, 1.0, 0.05)
		check(is_equal_approx(float(gi.last_rumble_strength), [0.25, 0.5, 0.75, 1.0][level]),
			"vibration request uses factor %s" % [0.25, 0.5, 0.75, 1.0][level])
	check(int(gi.rumble_requests) == requests + 4, "one vibration request per call while enabled")
	var stops: int = gi.rumble_stops
	var changes := [0]
	var on_change := func() -> void: changes[0] += 1
	gi.connect("settings_changed", on_change)
	gi.call("set_rumble_enabled", false)
	check(int(gi.rumble_stops) == stops + 1, "disabling stops active vibration immediately")
	check(changes[0] == 1, "disabling emits one settings change")
	gi.call("set_rumble_enabled", false)
	check(changes[0] == 1 and int(gi.rumble_stops) == stops + 1, "repeating the same state is a no-op")
	requests = gi.rumble_requests
	gi.call("rumble", 1.0, 1.0, 0.05)
	check(int(gi.rumble_requests) == requests, "no vibration is sent while disabled")
	check(float(gi.call("get_rumble_strength")) == 0.0 and int(gi.settings.rumble_level) == MAXIMUM, "disabled remembers Maximum")
	check(bool(gi.call("set_rumble_level", LOW)) and int(gi.settings.rumble_level) == LOW and not gi.settings.rumble_enabled,
		"changing the level while disabled only updates the remembered choice")
	check(not gi.call("set_rumble_level", -1) and not gi.call("set_rumble_level", 4) and int(gi.settings.rumble_level) == LOW,
		"invalid levels are refused")
	gi.call("set_rumble_enabled", true)
	check(float(gi.call("get_rumble_strength")) == 0.25, "re-enabling restores the remembered level")
	gi.call("set_rumble", 0.0)
	check(not gi.settings.rumble_enabled and int(gi.settings.rumble_level) == LOW, "legacy set_rumble(0) disables and keeps the level")
	gi.call("set_rumble", NAN)
	check(not gi.settings.rumble_enabled, "legacy set_rumble ignores non-finite values")
	gi.call("set_rumble", 0.5)
	check(gi.settings.rumble_enabled and int(gi.settings.rumble_level) == MEDIUM, "legacy set_rumble(0.5) -> Enabled + Medium")
	var snapshot: Dictionary = gi.call("snapshot")
	check(bool(snapshot.rumble_enabled) and StringName(snapshot.rumble_intensity) == &"medium" and float(snapshot.rumble) == 0.5,
		"debug snapshot shows switch, level ID and strength")
	gi.call("set_rumble_enabled", false)
	gi.call("reset_settings")
	check(gi.settings.rumble_enabled and int(gi.settings.rumble_level) == HIGH, "Reset -> Enabled + High")
	gi.disconnect("settings_changed", on_change)
	# Keyboard/mouse play never vibrates.
	await tap_key(KEY_F9)
	requests = gi.rumble_requests
	gi.call("rumble", 1.0, 1.0, 0.05)
	check(int(gi.rumble_requests) == requests, "no vibration in keyboard/mouse mode")


# ============================================================== prompts ==

func _test_prompt_descriptors() -> void:
	var cases := {
		&"xbox": ["xbox_menu", "Menu", "Menu button"],
		&"playstation": ["playstation_options", "Options", "Options button"],
	}
	for family: StringName in cases:
		var prompt := PromptCatalog.pad_button_prompt(family, JOY_BUTTON_START)
		var expected: Array = cases[family]
		check(String(prompt.shape) == "system" and String(prompt.symbol) == String(expected[0]) \
			and String(prompt.label).is_empty() and String(prompt.name) == String(expected[1]) \
			and String(prompt.description) == String(expected[2]), "%s pause button is the %s icon" % [family, expected[0]])
		check(PromptCatalog.bracket_text(prompt) == "[%s]" % expected[1], "%s pause button reads [%s] in sentences" % [family, expected[1]])
		check(PromptCatalog.accessible_name(prompt) == String(expected[2]), "%s pause button tooltip" % family)
	# Neighbouring system buttons are never confused with the pause icon.
	for entry in [[&"xbox", JOY_BUTTON_BACK, "View"], [&"xbox", JOY_BUTTON_GUIDE, "Xbox"], [&"xbox", JOY_BUTTON_MISC1, "Share"],
			[&"playstation", JOY_BUTTON_BACK, "Share"], [&"playstation", JOY_BUTTON_GUIDE, "PS"],
			[&"nintendo", JOY_BUTTON_START, "+"], [&"steam", JOY_BUTTON_START, "Menu"], [&"generic", JOY_BUTTON_START, "Start"]]:
		var other := PromptCatalog.pad_button_prompt(entry[0], entry[1])
		check(String(other.symbol).is_empty() and String(other.label) == String(entry[2]),
			"%s button %d keeps its text label %s" % [entry[0], entry[1], entry[2]])
	var faces := PromptCatalog.pad_button_prompt(&"playstation", JOY_BUTTON_A)
	check(String(faces.symbol) == "cross" and String(faces.description).is_empty(), "PlayStation face symbols unchanged")
	check(String(PromptCatalog.pad_button_prompt(&"generic", JOY_BUTTON_A).position) == "south", "generic face positions unchanged")
	for family in [&"xbox", &"playstation", &"nintendo", &"steam", &"generic"]:
		gi.call("set_prompt_family", family)
		var pad_pause: Dictionary = gi.call("get_action_prompt", &"pause", 1)
		var expected_symbol := String(PromptCatalog.SYSTEM_SYMBOLS.get(family, {}).get(JOY_BUTTON_START, ""))
		check(String(pad_pause.symbol) == expected_symbol, "%s live pause prompt uses the right descriptor" % family)
		var key_pause: Dictionary = gi.call("get_action_prompt", &"pause", 0)
		check(String(key_pause.shape) == "key" and String(key_pause.symbol).is_empty(), "%s keyboard pause stays the Escape key cap" % family)
	gi.call("set_prompt_family", &"auto")


func _test_glyph_centering() -> void:
	# The drawn ink box centre must match the frame centre for text glyphs of
	# every family at several sizes (Xbox/Nintendo/Steam faces included).
	var holder := Control.new()
	root.add_child(holder)
	var descriptors: Array = []
	for family in [&"xbox", &"nintendo", &"steam"]:
		for button in [JOY_BUTTON_A, JOY_BUTTON_B, JOY_BUTTON_X, JOY_BUTTON_Y, JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_LEFT_STICK]:
			descriptors.append(PromptCatalog.pad_button_prompt(family, button))
		descriptors.append(PromptCatalog.pad_axis_prompt(family, JOY_AXIS_TRIGGER_RIGHT, 1))
	descriptors.append(PromptCatalog.pad_button_prompt(&"nintendo", JOY_BUTTON_BACK))
	descriptors.append(PromptCatalog.pad_button_prompt(&"steam", JOY_BUTTON_MISC1))
	descriptors.append(PromptCatalog.pad_axis_prompt(&"playstation", JOY_AXIS_TRIGGER_LEFT, 1))
	descriptors.append(PromptCatalog.key_prompt(KEY_W))
	descriptors.append(PromptCatalog.key_prompt(KEY_SPACE))
	var worst := 0.0
	var glyph_bounds := 0
	var measured := 0
	for height in [16.0, 20.0, 24.0, 26.0, 32.0, 40.0, 56.0]:
		for descriptor: Dictionary in descriptors:
			var glyph := PromptGlyph.new()
			glyph.glyph_height = height
			holder.add_child(glyph)
			glyph.show_prompt(descriptor)
			var text: String = glyph.get_label_text()
			if text.is_empty():
				glyph.queue_free()
				continue
			var frame: Rect2 = glyph.get_frame_rect()
			var metrics: Dictionary = glyph.measure_text(text)
			var origin: Vector2 = glyph.text_origin(text, frame.get_center())
			var ink: Rect2 = metrics.ink
			var band: Vector2 = metrics.band
			var dx := absf(origin.x + ink.get_center().x - frame.get_center().x)
			var dy := absf(origin.y + (band.x + band.y) * 0.5 - frame.get_center().y)
			worst = maxf(worst, maxf(dx, dy))
			measured += 1
			if String(metrics.source) == PromptGlyph.METRICS_GLYPH_BOUNDS:
				glyph_bounds += 1
			if String(descriptor.shape) == "face":
				check(is_equal_approx(frame.size.x, height), "face frame stays square (%s %s)" % [descriptor.family, text])
			glyph.queue_free()
	holder.queue_free()
	print("GLYPH CENTERING measured=%d glyph_bounds=%d worst_offset_px=%.3f" % [measured, glyph_bounds, worst])
	check(measured > 100, "centering measured across families and sizes")
	check(worst <= 0.75, "text ink centred on every frame within 0.75 px (worst %.3f)" % worst)
	check(glyph_bounds == measured, "real glyph outline bounds were available for every label")


# ================================================================ menus ==

func _open_title_controls() -> Control:
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	var title := current_scene
	title._open_options()
	await frames(2)
	title.audio_options._open_controls()
	await frames(2)
	return title.audio_options.controls_menu


func _focused() -> Control:
	return root.get_viewport().gui_get_focus_owner()


func _neighbor(control: Control, side: Side) -> Node:
	var path := control.get_focus_neighbor(side)
	return control.get_node_or_null(path) if not path.is_empty() else null


func _test_controls_menu() -> void:
	gi.call("reset_settings")
	var controls: Control = await _open_title_controls()
	var rumble: OptionButton = controls.rumble_selector
	var intensity: OptionButton = controls.intensity_selector
	var first_key: Control = controls.key_buttons[&"move_forward"]
	var first_pad: Control = controls.pad_buttons[&"shoot"]
	check(controls.visible and controls.family_selector.has_focus(), "Controls opens on Button prompts")
	check(rumble.item_count == 2 and intensity.item_count == 4, "two rumble states and four intensity levels")
	check(rumble.get_item_text(0) == "Enabled" and rumble.get_item_text(1) == "Disabled", "English rumble states")
	check(intensity.get_item_text(0) == "Low" and intensity.get_item_text(3) == "Maximum", "English intensity names")
	var numeric := RegEx.create_from_string("[0-9%]")
	var numbers_shown := false
	for option: OptionButton in [rumble, intensity]:
		for index in range(option.item_count):
			if numeric.search(option.get_item_text(index)) != null or numeric.search(option.get_item_tooltip(index)) != null:
				numbers_shown = true
	check(not numbers_shown and numeric.search(rumble.tooltip_text + intensity.tooltip_text) == null,
		"no percentages or numeric strengths in rumble labels/tooltips")
	check(rumble.selected == 0 and intensity.selected == HIGH and controls.is_intensity_row_visible(), "defaults shown: Enabled + High")
	check(controls.intensity_row.size() == 3 and controls.intensity_row[0].text == "Rumble intensity", "intensity row sits below Rumble")
	check(controls.get_focus_chain().find(intensity) == controls.get_focus_chain().find(rumble) + 1, "intensity follows Rumble in the chain")
	check(_neighbor(first_pad, SIDE_TOP) == intensity, "controller column climbs to the intensity row")
	var save_requests: int = gi.save_requests
	# Real controller navigation: D-pad down twice reaches Rumble.
	gi.call("_on_pad_activity", PAD)
	await tap_pad(JOY_BUTTON_DPAD_DOWN)
	await tap_pad(JOY_BUTTON_DPAD_DOWN)
	check(rumble.has_focus(), "D-pad down reaches Rumble")
	var selects := int(ga.sfx_counts.get(&"ui_select", 0))
	await tap_pad(JOY_BUTTON_DPAD_RIGHT)
	check(not gi.settings.rumble_enabled and rumble.selected == 1, "D-pad right disables rumble")
	check(int(ga.sfx_counts.get(&"ui_select", 0)) - selects <= 1, "one selection sound at most (no duplicate callback)")
	check(not controls.is_intensity_row_visible() and intensity.focus_mode == Control.FOCUS_NONE, "intensity row hidden and unfocusable")
	check(rumble.has_focus() and int(gi.settings.rumble_level) == HIGH, "focus stays on Rumble; High remembered")
	check(not controls.get_focus_chain().has(intensity), "hidden row left the focus chain")
	check(_neighbor(rumble, SIDE_BOTTOM) == first_key and _neighbor(first_key, SIDE_TOP) == rumble, "chain relinked around the hidden row")
	check(_neighbor(first_pad, SIDE_TOP) == rumble, "controller column relinked to Rumble")
	await tap_pad(JOY_BUTTON_DPAD_DOWN)
	check(first_key.has_focus(), "D-pad down skips the hidden row")
	await tap_pad(JOY_BUTTON_DPAD_UP)
	check(rumble.has_focus(), "D-pad up returns to Rumble")
	await tap_pad(JOY_BUTTON_DPAD_LEFT)
	check(gi.settings.rumble_enabled and controls.is_intensity_row_visible() and intensity.selected == HIGH,
		"re-enabling shows the row with the remembered High")
	await tap_pad(JOY_BUTTON_DPAD_DOWN)
	check(intensity.has_focus(), "D-pad down reaches Rumble intensity")
	await tap_pad(JOY_BUTTON_DPAD_RIGHT)
	check(int(gi.settings.rumble_level) == MAXIMUM and float(gi.call("get_rumble_strength")) == 1.0, "D-pad right -> Maximum")
	await tap_pad(JOY_BUTTON_DPAD_RIGHT)
	check(int(gi.settings.rumble_level) == LOW, "cycling wraps like the other dropdowns")
	# Controller Confirm opens the popup; popup navigation selects.
	await tap_pad(JOY_BUTTON_A)
	check(intensity.get_popup().visible, "controller Confirm opens the intensity list")
	await tap_pad(JOY_BUTTON_DPAD_DOWN)
	await tap_pad(JOY_BUTTON_A)
	check(int(gi.settings.rumble_level) == MEDIUM and not intensity.get_popup().visible and intensity.has_focus(),
		"popup navigation picks Medium and keeps focus")
	# External change while the hidden selector owns the focus: repaired.
	var repairs: int = controls.focus_repairs
	gi.call("set_rumble_enabled", false)
	await frames(2)
	check(int(controls.focus_repairs) == repairs + 1 and rumble.has_focus(), "focus moves to Rumble when its row disappears")
	check(not intensity.has_focus() and _focused() != intensity, "a hidden control never keeps focus")
	print("NOTE: the next engine warning (control can't grab focus) is expected.")
	intensity.grab_focus()
	check(not intensity.has_focus(), "hidden intensity cannot be focused programmatically either")
	# Reset re-shows the row (default Enabled + High) and relinks.
	controls.reset_button.grab_focus()
	await tap_pad(JOY_BUTTON_A)
	check(gi.settings.rumble_enabled and int(gi.settings.rumble_level) == HIGH and controls.is_intensity_row_visible() \
		and intensity.focus_mode == Control.FOCUS_ALL and controls.reset_button.has_focus(), "Reset restores Enabled + High with the row")
	check(controls.get_focus_chain().has(intensity), "Reset relinks the intensity row")
	# Keyboard path: arrows + Enter.
	await tap_key(KEY_F9)
	rumble.grab_focus()
	await tap_key(KEY_RIGHT)
	check(not gi.settings.rumble_enabled and not controls.is_intensity_row_visible(), "keyboard Right disables rumble")
	await tap_key(KEY_RIGHT)
	check(gi.settings.rumble_enabled and controls.is_intensity_row_visible(), "keyboard Right enables rumble again")
	await tap_key(KEY_DOWN)
	await tap_key(KEY_ENTER)
	check(intensity.get_popup().visible, "Enter opens the intensity list")
	await tap_key(KEY_ESCAPE)
	check(not intensity.get_popup().visible and controls.visible, "Escape closes the list but not the menu")
	# Mouse-equivalent path: the popup's own selection signal.
	intensity.get_popup().index_pressed.emit(LOW)
	await frames(2)
	check(int(gi.settings.rumble_level) == LOW, "popup selection (mouse path) applies Low")
	check(int(gi.save_requests) == save_requests, "live edits never request a save")
	# Capture-cancel hints show the real pause button of the family.
	gi.call("set_prompt_family", &"xbox")
	controls._begin_capture(&"dash", &"pad", controls.pad_buttons[&"dash"])
	await frames(2)
	var hints: Array = controls.capture_prompt_bar.get_glyphs()
	check(controls.capture_prompt_bar.visible and not controls.prompt_bar.visible and hints.size() == 2,
		"controller capture swaps in two cancel hints")
	if hints.size() == 2:
		check(hints[0].get_symbol() == "xbox_menu" and String(hints[1].prompt.shape) == "key", "cancel hints: Xbox Menu icon + Escape key")
	check(String(controls.status_label.text).contains("[Menu]") and not String(controls.status_label.text).contains("Start"),
		"capture sentence names the Menu button")
	gi.call("set_prompt_family", &"playstation")
	await frames(2)
	check(String(controls.status_label.text).contains("[Options]"), "capture sentence follows a live family change")
	controls._cancel_capture("Binding unchanged.")
	await frames(2)
	check(controls.prompt_bar.visible and not controls.capture_prompt_bar.visible, "navigation hints return after the capture")
	var pause_cell: PromptGlyph = null
	for node in controls.find_children("*", "Control", true, false):
		var glyph := node as PromptGlyph
		if glyph != null and glyph.action == &"pause" and glyph.force_pad == 1 \
				and not controls.capture_prompt_bar.is_ancestor_of(glyph):
			pause_cell = glyph
	check(pause_cell != null and pause_cell.get_symbol() == "playstation_options" \
		and pause_cell.tooltip_text == "Options button", "fixed Pause / back row shows the Options icon")
	gi.call("set_prompt_family", &"auto")
	controls.close()
	await frames(2)
	check(int(gi.save_requests) == save_requests + 1, "closing Controls requests exactly one save (blocked by the lease)")


func _test_locale_switch() -> void:
	gi.call("reset_settings")
	var controls: Control = await _open_title_controls()
	var rumble: OptionButton = controls.rumble_selector
	var intensity: OptionButton = controls.intensity_selector
	rumble.grab_focus()
	var expected := {
		"de": ["Aktiviert", "Deaktiviert", "Niedrig", "Mittel", "Hoch", "Maximum", "Vibrationsstärke", "Menütaste"],
		"pl": ["Włączone", "Wyłączone", "Niska", "Średnia", "Wysoka", "Maksymalna", "Siła wibracji", "Przycisk Menu"],
		"en": ["Enabled", "Disabled", "Low", "Medium", "High", "Maximum", "Rumble intensity", "Menu button"],
	}
	for locale: String in ["de", "pl", "en"]:
		check(bool(gl.call("set_choice", locale)), "switch to %s" % locale)
		await frames(2)
		var words: Array = expected[locale]
		check(rumble.get_item_text(0) == words[0] and rumble.get_item_text(1) == words[1], "%s rumble states" % locale)
		check(intensity.get_item_text(0) == words[2] and intensity.get_item_text(1) == words[3] \
			and intensity.get_item_text(2) == words[4] and intensity.get_item_text(3) == words[5], "%s intensity names" % locale)
		check(LocText.translate(String(controls.intensity_row[0].text)) == words[6], "%s intensity caption" % locale)
		check(PromptCatalog.accessible_name(PromptCatalog.pad_button_prompt(&"xbox", JOY_BUTTON_START)) == words[7], "%s Menu tooltip" % locale)
		check(rumble.has_focus() and rumble.selected == 0 and intensity.selected == HIGH, "%s switch keeps focus and values" % locale)
		var hint := LocText.tr_format("{cancel} or Escape cancels.", {"cancel": "[Menu]"})
		check(hint.contains("[Menu]") and not hint.contains("{"), "%s cancel hint keeps its placeholder" % locale)
	controls.close()
	await frames(2)


func _test_pause_surfaces() -> void:
	gi.call("reset_settings")
	gi.call("_on_keyboard_mouse_activity")
	gi.call("set_prompt_family", &"xbox")
	session.selected_character = 0
	session.selected_mode = 0
	change_scene_to_file(ARENA_SCENE)
	await frames(6)
	var arena := current_scene
	arena.director.spawning_enabled = false
	await tap_pad(JOY_BUTTON_START)
	check(int(arena.flow_state) == FLOW_PAUSED and paused, "controller Menu pauses the run")
	var bar_glyphs: Array = arena.pause_menu.prompt_bar.get_glyphs()
	check(not bar_glyphs.is_empty() and bar_glyphs[0].get_symbol() == "xbox_menu", "pause prompt bar shows the Xbox Menu icon")
	gi.call("set_prompt_family", &"playstation")
	await frames(2)
	check(bar_glyphs[0].get_symbol() == "playstation_options", "pause prompt bar follows the family (Options icon)")
	gi.call("set_prompt_family", &"nintendo")
	await frames(2)
	check(bar_glyphs[0].get_symbol().is_empty() and bar_glyphs[0].get_label_text() == "+", "Nintendo keeps its + label")
	gi.call("set_prompt_family", &"xbox")
	await tap_pad(JOY_BUTTON_START, PAD + 1)
	check(paused and int(arena.flow_state) == FLOW_PAUSED and gi.active_device == PAD + 1,
		"another pad's first Menu press takes ownership without resuming")
	await tap_pad(JOY_BUTTON_START)
	check(paused and int(arena.flow_state) == FLOW_PAUSED and gi.active_device == PAD,
		"original pad's first Menu press only takes ownership back")
	arena.pause_menu.options_button.grab_focus()
	await tap_pad(JOY_BUTTON_A)
	var options: Control = arena.pause_menu.options
	check(options.visible and paused, "Options open over the paused run")
	options.controls_button.grab_focus()
	await tap_pad(JOY_BUTTON_A)
	var controls: Control = options.controls_menu
	check(controls.visible and paused, "Controls open over the paused run")
	controls.rumble_selector.grab_focus()
	await tap_pad(JOY_BUTTON_DPAD_RIGHT)
	check(not gi.settings.rumble_enabled and not controls.is_intensity_row_visible(), "rumble disabled from the pause menu")
	check(paused and int(arena.flow_state) == FLOW_PAUSED, "hiding the row while paused keeps the run paused")
	await tap_pad(JOY_BUTTON_DPAD_LEFT)
	check(paused and int(arena.flow_state) == FLOW_PAUSED and controls.is_intensity_row_visible(), "showing it again keeps the run paused")
	await tap_pad(JOY_BUTTON_B)
	check(not controls.visible and options.visible and paused, "Back closes only Controls")
	await tap_pad(JOY_BUTTON_B)
	check(not options.visible and paused and int(arena.flow_state) == FLOW_PAUSED, "Back closes only Options")
	await tap_pad(JOY_BUTTON_B)
	check(not paused and int(arena.flow_state) == FLOW_PLAYING, "Back continues the same run")
	gi.call("set_prompt_family", &"auto")
