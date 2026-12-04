extends SceneTree

# ---------------------------------------------------------------------------
# Input-prompt regression (headless, real menus/arenas, all four persistence
# leases, real user files compared byte-for-byte before/after). Covers:
#
#   key labels   KeyLabelResolver policy with an INJECTED engine (the
#                DisplayServer queries are replaced through the resolver's
#                test seam): clean German layout, a pending "^" / "´" dead
#                key (composed "Â"/"Ê", bare "^" for D/Space/Escape - the
#                reported Controls screenshot pattern), lower-case
#                composition, AZERTY, Cyrillic, Turkish dotless i, empty or
#                unprintable answers, the per-layout trusted-label memory,
#                named keys never querying the engine
#   Controls     the real Controls menu under the erroneous engine: defaults
#                A/D/W/S/Space/E/Escape, repeated refresh, focus and
#                reopening, device and family switches, EN/DE/PL, genuine
#                accent/punctuation rebinds (^, ´, Ö), a real captured
#                rebind, reset to defaults, no spontaneous rebinding, and
#                unchanged movement/dash/interact behaviour
#   HUD dash     "Sand Step {input:dash}: READY" draws the LIVE dash glyph
#                (Space, PlayStation L2, Xbox LT, remapped pad/key) between
#                the localized texts; rendered geometry, cooldown text/bar,
#                no per-frame rebuild, locale, pause, result, Soul Harvest
#                row, window sizes, Gunslinger without a dash
#   Shelter      the Forgotten Shelter's actionable hint is a WorldPrompt
#                (PlayStation Cross symbol, Xbox A, the real key, remaps),
#                the label carries no textual button, range/blocker
#                visibility, label-above-prompt layout, no auto-open, one E
#                opens a neighbouring chest only, the next opens the card,
#                Leave and a claim hide the prompt
#
# NOT covered here (needs a native window/keyboard): the REAL Windows
# dead-key state. The erroneous engine output is reproduced deterministically
# through the seam instead; see tests/output/input-prompts-claude-report.md.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/input_prompts.gd
# Prints "INPUT PROMPTS checks=N failures=M"; exits 1 on failure.
# ---------------------------------------------------------------------------

const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const PAD := 4
const GUNSLINGER := 0
const REAPER := 1
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_RESULT := 3
const FLOW_ENCOUNTER := 9
# Real user files that must stay byte-identical.
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const DEFAULT_KEYS := {&"move_forward": "W", &"move_back": "S", &"move_left": "A", &"move_right": "D",
	&"dash": "Space", &"interact": "E"}
const LAYOUT_DE := "0:German (test)"
# Fake German layout: physical -> [label, layout code] (unlisted: identity).
const GERMAN := {
	KEY_Y: [KEY_Z, KEY_Z], KEY_Z: [KEY_Y, KEY_Y],
	KEY_SEMICOLON: [0xD6, KEY_QUOTELEFT],     # the Ö key (Windows layout code is a keysym)
	KEY_APOSTROPHE: [0xC4, KEY_APOSTROPHE],   # the Ä key
	KEY_QUOTELEFT: [0x5E, 0x5E],              # the ^ dead key itself
	KEY_EQUAL: [0xB4, 0xB4],                  # the ´ dead key itself
}
const CIRCUMFLEX := {KEY_A: 0xC2, KEY_E: 0xCA, KEY_I: 0xCE, KEY_O: 0xD4, KEY_U: 0xDB}
const ACUTE := {KEY_A: 0xC1, KEY_E: 0xC9, KEY_I: 0xCD, KEY_O: 0xD3, KEY_U: 0xDA, KEY_Z: 0x179}
const R := preload("res://scripts/input/key_label_resolver.gd")

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var original_accumulated_input := true
# Fake engine state (see _fake_engine).
var engine_mode := "clean"
var engine_layout := LAYOUT_DE
var engine_queries: Array[int] = []


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL: ", label)


func frames(count: int = 2) -> void:
	for index in range(count):
		await process_frame


func seconds(value: float) -> void:
	await create_timer(value, true, false, true).timeout


func key_event(physical: int, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = physical as Key
	event.keycode = physical as Key
	event.pressed = pressed
	Input.parse_input_event(event)


func tap_key(physical: int) -> void:
	key_event(physical, true)
	await frames(2)
	key_event(physical, false)
	await frames(2)


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	original_accumulated_input = Input.use_accumulated_input
	Input.use_accumulated_input = false
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	var stamps := _file_stamps()
	var saves_before: int = gi.save_count
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	gl.set_locale_now("en")

	_test_resolver_policy()
	_test_resolver_engine_seam()
	await _test_controls_menu()
	await _test_gameplay_bindings_unchanged()
	await _test_hud_dash_line()
	await _test_hud_without_dash()
	await _test_shelter_prompt()

	KeyLabelResolver.clear_engine_override()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	gi.reset_settings()
	gl.set_locale_now("en")
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	check(int(gi.save_count) == saves_before, "no input settings file was written (save_count unchanged)")
	var after := _file_stamps()
	for path: String in PERSISTED:
		check(String(after[path]) == String(stamps[path]), "real user file unchanged byte-for-byte: %s" % path)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	Input.use_accumulated_input = original_accumulated_input
	await create_timer(0.3, true, false, true).timeout
	print("INPUT PROMPTS checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)


func _file_stamps() -> Dictionary:
	# SHA-256 of each real file ("absent" when missing); compared at the end.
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


# ------------------------------------------------------------ fake engine --

func _fake_engine(physical: int) -> Dictionary:
	# Stand-in for DisplayServer.keyboard_get_label_from_physical (label) and
	# keyboard_get_keycode_from_physical (layout) on a German keyboard. The
	# dead modes reproduce what a pending dead key does to the LABEL query:
	# composable letters come back composed, everything else as the accent.
	engine_queries.append(physical)
	var clean: Array = GERMAN.get(physical, [physical, physical])
	var label := int(clean[0])
	var layout := int(clean[1])
	match engine_mode:
		"dead_circumflex":
			label = int(CIRCUMFLEX.get(label, 0x5E))
		"dead_circumflex_lower":
			label = int(CIRCUMFLEX[label]) + 0x20 if CIRCUMFLEX.has(label) else 0x5E
		"dead_acute":
			label = int(ACUTE.get(label, 0xB4))
		"cyrillic":
			label = {KEY_A: 0x424, KEY_D: 0x412, KEY_E: 0x423, KEY_W: 0x426, KEY_S: 0x42B}.get(physical, label)
		"empty":
			label = 0
	return {"label": label, "layout": layout, "layout_id": engine_layout}


func use_engine(mode: String, layout_id: String = LAYOUT_DE) -> void:
	# Switch the fake engine; the next prompt refresh asks it again.
	if not KeyLabelResolver.has_engine_override():
		KeyLabelResolver.set_engine_override(_fake_engine)
	engine_mode = mode
	engine_layout = layout_id


# ---------------------------------------------------------- resolver policy --

func _test_resolver_policy() -> void:
	# The reported failure class: composed letters and bare accents.
	check(R.resolve_code(KEY_A, 0xC2, KEY_A) == KEY_A, "dead ^ + A ('Â') resolves to A")
	check(R.resolve_code(KEY_E, 0xEA, KEY_E) == KEY_E, "lower-case composition ('ê') resolves to E")
	check(R.resolve_code(KEY_A, 0xC1, KEY_A) == KEY_A and R.resolve_code(KEY_Z, 0xDD, KEY_Y) == KEY_Y,
		"dead ´ compositions resolve to the layout letter (German Z key -> Y)")
	check(R.resolve_code(KEY_D, 0x5E, KEY_D) == KEY_D, "a bare '^' label on D resolves to D (not AsciiCircum)")
	check(R.resolve_code(KEY_W, 0xB4, KEY_W) == KEY_W and R.resolve_code(KEY_S, 0x60, KEY_S) == KEY_S,
		"bare ´ / ` labels on letter keys resolve to the letter")
	check(R.resolve_code(KEY_SLASH, 0x5E, KEY_MINUS) == KEY_MINUS, "a bare accent on a punctuation key uses the layout code")
	check(R.resolve_code(KEY_A, 0x104, KEY_A) == KEY_A, "Polish ogonek composition ('Ą') on the A key resolves to A")
	# Special keys never depend on the OS answer.
	check(R.resolve_code(KEY_SPACE, 0x5E, 0x5E) == KEY_SPACE and R.resolve_code(KEY_ESCAPE, 0x5E, 0x5E) == KEY_ESCAPE,
		"Space and Escape keep their own codes whatever the OS says")
	for key: int in [KEY_SPACE, KEY_ESCAPE, KEY_ENTER, KEY_TAB, KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_LEFT, KEY_UP, KEY_F1, KEY_KP_5]:
		check(R.is_named_key(key), "%s is a named key" % OS.get_keycode_string(key as Key))
	for key: int in [KEY_A, KEY_Z, KEY_1, KEY_SEMICOLON, KEY_QUOTELEFT, 0xD6]:
		check(not R.is_named_key(key), "%s is a printable key" % OS.get_keycode_string(key as Key))
	# Legitimate layout-aware names are preserved.
	check(R.resolve_code(KEY_W, KEY_Z, KEY_Z) == KEY_Z, "AZERTY: the physical W position shows Z")
	check(R.resolve_code(KEY_Y, KEY_Z, KEY_Z) == KEY_Z, "German: the physical Y position shows Z")
	check(R.resolve_code(KEY_SEMICOLON, 0xD6, KEY_QUOTELEFT) == 0xD6, "German Ö key keeps Ö (layout code is only a keysym)")
	check(R.resolve_code(KEY_APOSTROPHE, 0xC4, KEY_APOSTROPHE) == 0xC4, "German Ä key keeps Ä")
	check(R.resolve_code(KEY_A, 0x424, KEY_A) == 0x424, "Cyrillic label (Ф) on the A key is kept (not an accented A)")
	check(R.resolve_code(KEY_I, 0x131, KEY_I) == 0x131, "Turkish dotless ı is a real key cap and is kept")
	check(R.resolve_code(KEY_QUOTELEFT, 0x5E, 0x5E) == 0x5E, "a genuine ^ key keeps ^")
	check(R.resolve_code(KEY_EQUAL, 0xB4, 0xB4) == 0xB4, "a genuine ´ key keeps ´")
	check(R.resolve_code(KEY_A, 0xC4, 0) == 0xC4, "without a layout code to disagree, the label is used")
	# Missing / unprintable answers.
	check(R.resolve_code(KEY_A, 0, KEY_A) == KEY_A and R.resolve_code(KEY_A, 0, 0) == KEY_A,
		"empty labels fall back to the layout code, then the physical key")
	check(R.resolve_code(KEY_A, KEY_ESCAPE, KEY_A) == KEY_A and R.resolve_code(KEY_A, 0x1B, KEY_A) == KEY_A
		and R.resolve_code(KEY_A, KEY_A | KEY_MASK_SHIFT, KEY_A) == KEY_A, "unprintable/modified labels are never shown")
	check(R.is_composition_artifact(0xC2, KEY_A) and not R.is_composition_artifact(0xC2, 0xC2)
		and not R.is_composition_artifact(0x424, KEY_A) and not R.is_composition_artifact(0x5E, 0),
		"artifact detection needs a disagreeing printable layout code")
	# Without an override, the headless test server uses the physical names.
	KeyLabelResolver.clear_engine_override()
	check(PromptCatalog.key_label(KEY_A) == "A" and PromptCatalog.key_label(KEY_SPACE) == "Space"
		and PromptCatalog.key_label(KEY_ESCAPE) == "Escape" and PromptCatalog.key_label(KEY_ENTER) == "Enter",
		"headless names: A / Space / Escape / Enter")
	var logical := PromptCatalog.logical_key_prompt(KEY_ENTER)
	check(String(logical.label) == "Enter" and String(logical.shape) == "key", "logical ui_* keys keep their engine names")


func _test_resolver_engine_seam() -> void:
	use_engine("clean")
	engine_queries.clear()
	check(KeyLabelResolver.label_for(KEY_A) == "A" and KeyLabelResolver.label_for(KEY_Y) == "Z"
		and KeyLabelResolver.label_for(KEY_SEMICOLON) == "Ö", "clean German engine: A, Z (for Y), Ö")
	use_engine("dead_circumflex")
	var rejected_before := KeyLabelResolver.artifacts_rejected
	var labels := PackedStringArray()
	for key: int in [KEY_A, KEY_D, KEY_SPACE, KEY_E, KEY_ESCAPE]:
		labels.append(KeyLabelResolver.label_for(key))
	check(labels == PackedStringArray(["A", "D", "Space", "E", "Escape"]),
		"pending ^: the screenshot keys read A / D / Space / E / Escape (%s)" % str(labels))
	check(KeyLabelResolver.artifacts_rejected - rejected_before == 3, "exactly the three printable artifacts were rejected")
	check(not engine_queries.has(KEY_SPACE) and not engine_queries.has(KEY_ESCAPE), "named keys never query the OS label")
	# The trusted-label memory keeps genuine non-ASCII caps under the artifact.
	check(KeyLabelResolver.label_for(KEY_SEMICOLON) == "Ö", "pending ^: the Ö key still reads Ö (last trusted label)")
	check(KeyLabelResolver.label_for(KEY_QUOTELEFT) == OS.get_keycode_string(0x5E as Key),
		"pending ^: the genuine ^ key keeps its own name")
	check(KeyLabelResolver.label_for(KEY_EQUAL) == "´", "pending ^: the genuine ´ key keeps ´")
	use_engine("dead_circumflex", "1:Other layout")
	check(KeyLabelResolver.label_for(KEY_SEMICOLON) == OS.get_keycode_string(KEY_QUOTELEFT)
		and KeyLabelResolver.label_for(KEY_A) == "A", "another layout never reuses the memory; the layout code is used")
	use_engine("dead_circumflex_lower")
	check(KeyLabelResolver.label_for(KEY_A) == "A" and KeyLabelResolver.label_for(KEY_E) == "E", "lower-case compositions resolve")
	use_engine("dead_acute")
	check(KeyLabelResolver.label_for(KEY_A) == "A" and KeyLabelResolver.label_for(KEY_D) == "D"
		and KeyLabelResolver.label_for(KEY_Y) == "Z", "pending ´: A / D / Z (for Y)")
	use_engine("cyrillic")
	check(KeyLabelResolver.label_for(KEY_A) == "Ф", "a Cyrillic layout label is preserved")
	use_engine("empty")
	check(KeyLabelResolver.label_for(KEY_A) == "A" and KeyLabelResolver.label_for(KEY_Y) == "Z", "empty labels use the layout code")
	use_engine("clean")


# ------------------------------------------------------------- Controls --

func _open_title_controls() -> Control:
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	var title := current_scene
	title._open_options()
	await frames(2)
	title.audio_options._open_controls()
	await frames(2)
	return title.audio_options.controls_menu


func _key_glyph(controls: Control, action: StringName) -> PromptGlyph:
	var button: Button = controls.key_buttons[action]
	for child in button.get_children():
		if child is PromptGlyph:
			return child
	return null


func _find_glyph(node: Node, action: StringName, force_pad: int) -> PromptGlyph:
	for child in node.get_children():
		if child is PromptGlyph and (child as PromptGlyph).action == action \
				and (child as PromptGlyph).force_pad == force_pad and (child as PromptGlyph).slot == &"":
			return child
		var found := _find_glyph(child, action, force_pad)
		if found != null:
			return found
	return null


func _key_labels(controls: Control) -> Dictionary:
	var result := {}
	for action: StringName in DEFAULT_KEYS:
		var glyph := _key_glyph(controls, action)
		result[action] = glyph.get_label_text() if glyph != null else "<none>"
	var pause := _find_glyph(controls, &"pause", 0)
	result[&"pause"] = pause.get_label_text() if pause != null else "<none>"
	return result


func _expected_defaults() -> Dictionary:
	var result := {}
	for action: StringName in DEFAULT_KEYS:
		result[action] = LocText.translate(String(DEFAULT_KEYS[action]), LocText.INPUT_CONTEXT)
	result[&"pause"] = LocText.translate("Escape", LocText.INPUT_CONTEXT)
	return result


func _input_map_physical() -> Dictionary:
	# Physical key codes of every managed action's events (binding identity).
	var result := {}
	for action: StringName in [&"move_forward", &"move_back", &"move_left", &"move_right", &"dash", &"interact", &"pause"]:
		var codes: Array = []
		for event in InputMap.action_get_events(action):
			if event is InputEventKey:
				codes.append(int((event as InputEventKey).physical_keycode))
		result[action] = codes
	return result


func _test_controls_menu() -> void:
	gi.reset_settings()
	use_engine("clean")
	var map_before := _input_map_physical()
	var controls: Control = await _open_title_controls()
	check(controls != null and controls.visible, "the real Controls menu opens")
	check(_key_labels(controls) == _expected_defaults(), "clean engine: defaults W/S/A/D/Space/E + Escape (%s)" % str(_key_labels(controls)))
	# The reported state: a pending dead key while the menu refreshes.
	use_engine("dead_circumflex")
	gi.prompts_changed.emit()
	await frames(2)
	var labels := _key_labels(controls)
	check(labels == _expected_defaults(), "pending ^: still A/D/Space/E/Escape, never Â/Ê/AsciiCircum (%s)" % str(labels))
	var clean_text := true
	for value: String in labels.values():
		if value.contains("AsciiCircum") or value.unicode_at(0) > 0x7F:
			clean_text = false
	check(clean_text, "no AsciiCircum and no accented letter on any default key glyph")
	check(String(gi.get_action_prompt(&"move", 0).label) == "WASD", "the movement composite reads WASD under the artifact")
	# Repeated refresh, focus changes and reopening.
	for round_index in range(3):
		for action: StringName in DEFAULT_KEYS:
			(controls.key_buttons[action] as Button).grab_focus()
			await frames(1)
		gi.prompts_changed.emit()
		controls.close()
		await frames(2)
		controls.present()
		await frames(2)
		check(_key_labels(controls) == _expected_defaults(), "refresh/focus/reopen round %d keeps the defaults" % round_index)
	check((gi.settings.key_bindings as Dictionary).is_empty() and (gi.settings.pad_bindings as Dictionary).is_empty(),
		"refreshing never created a custom binding")
	check(_input_map_physical() == map_before, "the physical InputMap bindings are unchanged by label queries")
	# Device / family switches do not touch the keyboard column.
	gi._on_pad_activity(PAD)
	gi.set_prompt_family(&"playstation")
	await frames(2)
	check(_key_labels(controls) == _expected_defaults(), "controller mode + PlayStation family keep the keyboard column")
	var pad_dash: PromptGlyph = null
	for child in (controls.pad_buttons[&"dash"] as Button).get_children():
		if child is PromptGlyph:
			pad_dash = child
	check(pad_dash != null and pad_dash.get_label_text() == "L2", "the controller column shows L2 for Sand Step")
	gi._on_keyboard_mouse_activity()
	gi.set_prompt_family(&"auto")
	await frames(2)
	# Locales: "Space"/"Escape" are translated words, letters stay letters.
	for locale in ["de", "pl", "en"]:
		gl.set_locale_now(locale)
		await frames(2)
		check(_key_labels(controls) == _expected_defaults(), "%s: localized key names under the artifact (%s)" % [locale, str(_key_labels(controls))])
	check(LocText.translate("Space", LocText.INPUT_CONTEXT) == "Space", "back to English")
	# Genuine accent/punctuation bindings are preserved (clean, then pending ^).
	check(bool(gi.set_binding(&"key", &"dash", {"type": "key", "physical": KEY_QUOTELEFT})), "Sand Step rebinds to the ^ key")
	check(bool(gi.set_binding(&"key", &"interact", {"type": "key", "physical": KEY_SEMICOLON})), "Interact rebinds to the Ö key")
	check(bool(gi.set_binding(&"key", &"move_left", {"type": "key", "physical": KEY_EQUAL})), "Move left rebinds to the ´ key")
	for mode in ["clean", "dead_circumflex"]:
		use_engine(mode)
		gi.prompts_changed.emit()
		await frames(2)
		check(_key_glyph(controls, &"dash").get_label_text() == OS.get_keycode_string(0x5E as Key)
			and _key_glyph(controls, &"interact").get_label_text() == "Ö"
			and _key_glyph(controls, &"move_left").get_label_text() == "´",
			"%s: genuine ^ / Ö / ´ bindings keep their names (%s)" % [mode, str(_key_labels(controls))])
	# A real captured rebind while the dead key is pending.
	gi.reset_bindings()
	await frames(2)
	controls._begin_capture(&"dash", &"key", controls.key_buttons[&"dash"])
	await seconds(0.3)
	key_event(KEY_G, true)
	await frames(2)
	key_event(KEY_G, false)
	await frames(2)
	check(int(gi.effective_binding(&"key", &"dash").get("physical", 0)) == KEY_G, "the captured key G is bound to Sand Step")
	check(String(controls.status_label.text).contains("[G]") and not String(controls.status_label.text).contains("AsciiCircum"),
		"the confirmation names [G] (%s)" % controls.status_label.text)
	check(_key_glyph(controls, &"dash").get_label_text() == "G", "the dash key glyph shows G")
	# Reset to defaults restores every default label and binding.
	controls._on_reset()
	await frames(2)
	check((gi.settings.key_bindings as Dictionary).is_empty() and _key_labels(controls) == _expected_defaults(),
		"Reset to defaults: no custom binding, default labels")
	check(_input_map_physical() == map_before, "after reset the physical bindings equal the project defaults")
	controls.close()
	await frames(2)
	use_engine("clean")


func _test_gameplay_bindings_unchanged() -> void:
	# Labels never change what the keys do (pending dead key still active).
	use_engine("dead_circumflex")
	for entry in [[KEY_A, &"move_left"], [KEY_D, &"move_right"], [KEY_SPACE, &"dash"], [KEY_E, &"interact"]]:
		key_event(int(entry[0]), true)
		await frames(2)
		var pressed := Input.is_action_pressed(StringName(entry[1]))
		key_event(int(entry[0]), false)
		await frames(2)
		check(pressed and not Input.is_action_pressed(StringName(entry[1])),
			"physical %s still drives %s" % [OS.get_keycode_string(int(entry[0]) as Key), entry[1]])
	use_engine("clean")


# --------------------------------------------------------------- HUD dash --

func new_arena(character: int, mode: int = 0) -> Node:
	paused = false
	session.selected_mode = mode
	session.selected_character = character
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("area_seed", 31)
	arena.set("boss_seed", 7)
	arena.set("upgrade_seed", 11)
	arena.set("loot_seed", 5)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	root.gui_release_focus()
	return arena


func _dash_layout_ok(hud: Control, label: String) -> void:
	# Rendered geometry: text, glyph, text left to right on one centre line,
	# inside the HUD panel, above the other ability lines and the bar.
	var line: PromptLine = hud.dash_line
	var texts: Array[Label] = line.get_text_labels()
	var glyphs: Array[PromptGlyph] = line.get_glyphs()
	if texts.size() != 2 or glyphs.size() != 1:
		check(false, "%s: dash line has two texts and one glyph (%d/%d)" % [label, texts.size(), glyphs.size()])
		return
	var before := texts[0].get_global_rect()
	var glyph := glyphs[0].get_global_rect()
	var after := texts[1].get_global_rect()
	check(before.end.x <= glyph.position.x + 0.5 and glyph.end.x <= after.position.x + 0.5,
		"%s: text | glyph | text never overlap (%s %s %s)" % [label, before, glyph, after])
	check(absf(glyph.get_center().y - before.get_center().y) <= 3.0 and absf(glyph.get_center().y - after.get_center().y) <= 3.0,
		"%s: glyph vertically centred on the text" % label)
	check(is_equal_approx(glyph.size.y, hud.DASH_GLYPH_HEIGHT) and glyph.size.x >= hud.DASH_GLYPH_HEIGHT - 0.01,
		"%s: glyph frame %s" % [label, glyph.size])
	var panel := hud.get_node("MarginContainer/PanelContainer") as Control
	check(panel.get_global_rect().grow(0.5).encloses(line.get_global_rect()), "%s: the line stays inside the HUD panel" % label)
	var bar: ProgressBar = hud.dash_progress
	check(not bar.visible or bar.get_global_rect().position.y >= line.get_global_rect().end.y - 0.5,
		"%s: the cooldown bar stays below the line" % label)
	var ability: Label = hud.ability_label
	if ability.visible:
		check(ability.get_global_rect().position.y >= line.get_global_rect().end.y - 0.5,
			"%s: other ability lines start below the dash line" % label)


func _test_hud_dash_line() -> void:
	gi.reset_settings()
	use_engine("dead_circumflex")
	var arena: Node = await new_arena(REAPER)
	var hud: Control = arena.hud
	gi._on_keyboard_mouse_activity()
	arena.refresh_hud()
	await frames(3)
	var line: PromptLine = hud.dash_line
	check(line != null and line.visible and line.get_index() == hud.ability_label.get_index() - 1,
		"the Reaper's dash line is visible directly above the ability label")
	var glyphs: Array[PromptGlyph] = line.get_glyphs()
	check(glyphs.size() == 1 and glyphs[0].action == &"dash" and glyphs[0].force_pad == -1, "one live glyph bound to dash")
	if glyphs.size() != 1:
		return
	var glyph := glyphs[0]
	var texts: Array[Label] = line.get_text_labels()
	check(texts.size() == 2 and texts[0].text == "Sand Step" and texts[1].text == ": READY", "localized texts around the glyph")
	var bracketed := false
	for text in texts:
		bracketed = bracketed or text.text.contains("[") or text.text.contains("]")
	check(not bracketed, "no drawn text contains a bracketed button")
	check(String(glyph.prompt.shape) == "key" and glyph.get_label_text() == "Space", "keyboard: the Space key cap (pending ^ ignored)")
	check(hud.get_ability_text().begins_with("Sand Step [Space]: READY"), "accessible plain text names [Space]")
	check(hud.dash_progress.visible and is_equal_approx(hud.dash_progress.value, 1.0), "the ready bar is full")
	_dash_layout_ok(hud, "keyboard")
	# Controller families and remaps.
	gi._on_pad_activity(PAD)
	var cases := [[&"playstation", "L2"], [&"xbox", "LT"], [&"nintendo", "ZL"], [&"steam", "L2"]]
	for entry in cases:
		gi.set_prompt_family(entry[0])
		await frames(2)
		check(String(glyph.prompt.shape) == "trigger" and glyph.get_label_text() == String(entry[1]),
			"%s: the dash glyph is the %s trigger" % entry)
		_dash_layout_ok(hud, String(entry[0]))
	check(StringName(gi.default_binding(&"pad", &"dash").get("type", "")) == &"axis"
		and int(gi.default_binding(&"pad", &"dash").get("axis", -1)) == JOY_AXIS_TRIGGER_LEFT, "the default pad dash is the left trigger")
	check(bool(gi.set_binding(&"pad", &"dash", {"type": "button", "button": JOY_BUTTON_RIGHT_SHOULDER})), "pad dash remaps to R1/RB")
	gi.set_prompt_family(&"xbox")
	await frames(2)
	check(String(glyph.prompt.shape) == "shoulder" and glyph.get_label_text() == "RB", "Xbox: the remapped dash shows RB")
	gi.set_prompt_family(&"playstation")
	await frames(2)
	check(glyph.get_label_text() == "R1" and hud.get_ability_text().begins_with("Sand Step [R1]: READY"),
		"PlayStation: the remapped dash shows R1")
	_dash_layout_ok(hud, "remapped pad")
	check(bool(gi.set_binding(&"key", &"dash", {"type": "key", "physical": KEY_F})), "key dash remaps to F")
	gi._on_keyboard_mouse_activity()
	await frames(2)
	check(glyph.get_label_text() == "F", "keyboard: the remapped dash shows F")
	gi.reset_bindings()
	await frames(2)
	check(glyph.get_label_text() == "Space", "reset bindings: Space again")
	# Cooldown: text only, bar, colours; per-frame updates never rebuild.
	arena.player.dash_cooldown_remaining = 1.5
	arena.refresh_hud()
	await frames(2)
	check(line.get_glyphs().is_empty() and line.get_text_labels().size() == 1
		and line.get_text_labels()[0].text == "Sand Step: 1.5s", "cooling down: 'Sand Step: 1.5s' without a glyph")
	check(hud.dash_progress.visible and hud.dash_progress.value < 1.0, "the cooldown bar shows progress")
	check(line.get_text_labels()[0].get_theme_color("font_color") == hud.DASH_COOLDOWN_COLOR, "cooling text is dimmed")
	var rebuilds: int = line.rebuilds
	for step in range(1, 25):
		arena.player.dash_cooldown_remaining = 1.5 - float(step) * 0.05
		arena.refresh_hud()
	check(line.rebuilds == rebuilds and line.get_text_labels()[0].text == "Sand Step: 0.3s",
		"countdown updates in place (no node rebuilds): %s" % line.get_text_labels()[0].text)
	arena.player.dash_cooldown_remaining = 0.0
	arena.refresh_hud()
	await frames(2)
	glyph = line.get_glyphs()[0] if line.get_glyphs().size() == 1 else null
	check(glyph != null and glyph.get_label_text() == "Space" and line.rebuilds == rebuilds + 1,
		"READY again: the glyph returns (one rebuild)")
	check(line.get_text_labels()[0].get_theme_color("font_color") == hud.DASH_READY_COLOR, "ready text is bright")
	_dash_layout_ok(hud, "ready again")
	# Locales keep the translator's order with the glyph between the texts.
	var localized := {"de": ["Sandschritt", ": BEREIT", "Leertaste"], "pl": ["Piaskowy krok", ": GOTOWY", ""]}
	for locale: String in localized:
		gl.set_locale_now(locale)
		arena.refresh_hud()
		await frames(3)
		var expected: Array = localized[locale]
		texts = line.get_text_labels()
		check(texts.size() == 2 and texts[0].text == String(expected[0]) and texts[1].text == String(expected[1]),
			"%s: localized dash texts (%s)" % [locale, str(texts.map(func(l: Label) -> String: return l.text))])
		var space := String(expected[2]) if not String(expected[2]).is_empty() else LocText.translate("Space", LocText.INPUT_CONTEXT)
		check(line.get_glyphs().size() == 1 and line.get_glyphs()[0].get_label_text() == space, "%s: Space key cap reads %s" % [locale, space])
		_dash_layout_ok(hud, locale)
	gl.set_locale_now("en")
	arena.refresh_hud()
	await frames(2)
	# Soul Harvest row stays readable below the dash line.
	check(bool(arena.player.apply_upgrade(&"heavy_slash")), "Soul Harvest is chosen")
	arena.refresh_hud()
	await frames(3)
	check(hud.ability_label.visible and String(hud.ability_label.text).contains("Soul Harvest")
		and not String(hud.ability_label.text).contains("Sand Step"), "Soul Harvest stays in the ability label, Sand Step does not")
	check(hud.get_ability_text().begins_with("Sand Step [Space]: READY\n") and hud.get_ability_text().contains("Soul Harvest"),
		"plain text keeps the line order (dash first)")
	_dash_layout_ok(hud, "with Soul Harvest")
	# Window sizes (canvas_items stretch, expand aspect).
	var original_size: Vector2i = root.size
	for window_size in [Vector2i(640, 480), Vector2i(1920, 1080)]:
		root.size = window_size
		await frames(3)
		# Diagnostic: headless may or may not apply the size; report it.
		print("HUD WINDOW requested=%s applied=%s visible=%s" % [window_size, root.size, root.get_visible_rect().size])
		_dash_layout_ok(hud, "window %s" % window_size)
	root.size = original_size
	await frames(2)
	# Pause: the HUD row stays and still follows a live family change.
	arena.toggle_pause()
	await frames(2)
	check(int(arena.flow_state) == FLOW_PAUSED and line.visible, "paused: the dash line stays visible")
	gi._on_pad_activity(PAD)
	gi.set_prompt_family(&"playstation")
	await frames(2)
	check(line.get_glyphs()[0].get_label_text() == "L2", "paused: the glyph follows a family/device change (L2)")
	gi.set_prompt_family(&"auto")
	gi._on_keyboard_mouse_activity()
	arena.toggle_pause()
	await frames(2)
	check(int(arena.flow_state) == FLOW_PLAYING, "resumed")
	# Result: terminal, the row stays consistent and nothing errors.
	arena.finish_run(false)
	await frames(4)
	check(int(arena.flow_state) == FLOW_RESULT, "the run shows its result")
	check(not line.visible or (line.get_glyphs().size() <= 1 and line.get_text_labels().size() >= 1), "the dash row stays consistent under the result")
	paused = false
	use_engine("clean")


func _test_hud_without_dash() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	arena.refresh_hud()
	await frames(2)
	check(not arena.player.has_dash() and not arena.hud.dash_line.visible
		and not String(arena.hud.get_ability_text()).contains("Sand Step"), "the Gunslinger has no dash line")


# ---------------------------------------------------------------- shelter --

func _reveal_shelter(arena: Node) -> Node:
	var shelter := arena.get_node("Encounters/ForgottenShelter") as Node
	shelter.phase = (load("res://scripts/challenges/identity_encounter.gd") as GDScript).Phase.DORMANT
	shelter.appear_at = arena.elapsed_time
	paused = true
	arena.advance_frame(0.05)
	paused = false
	arena.player.global_position = shelter.site_point + Vector3(0.0, 0.0, 1.4)
	root.gui_release_focus()
	await frames(3)
	return shelter


func _test_shelter_prompt() -> void:
	gi.reset_settings()
	use_engine("dead_circumflex")
	var arena: Node = await new_arena(GUNSLINGER)
	var shelter: Node = await _reveal_shelter(arena)
	check(bool(shelter.is_site_visible()), "the real Forgotten Shelter is revealed")
	var prompt: WorldPrompt = shelter.get_prompt()
	var label: Label3D = shelter._hint_label
	check(prompt != null and prompt.visible and label.visible, "in reach: the world prompt and the name label show")
	if prompt == null:
		return
	var bar: PromptBar = prompt.get_node("PromptViewport/PromptBar")
	var glyph: PromptGlyph = bar.get_glyphs()[0]
	check(glyph.action == &"interact" and glyph.force_pad == -1 and bar.get_verb_labels() == PackedStringArray(["Examine"]),
		"the prompt is the live interact glyph + Examine")
	check(label.text == LocText.translate(shelter.rules.display_name) and not label.text.contains("["),
		"the label names the place, no textual button (%s)" % label.text)
	gi._on_keyboard_mouse_activity()
	await frames(2)
	check(String(glyph.prompt.device) == "keyboard" and glyph.get_label_text() == "E", "keyboard: E (pending ^ ignored)")
	gi._on_pad_activity(PAD)
	gi.set_prompt_family(&"playstation")
	await frames(2)
	check(glyph.get_symbol() == "cross" and glyph.get_label_text().is_empty()
		and PromptCatalog.accessible_name(glyph.prompt) == "Cross", "PlayStation: the drawn Cross symbol, not [Cross] text")
	gi.set_prompt_family(&"xbox")
	await frames(2)
	check(glyph.get_symbol().is_empty() and glyph.get_label_text() == "A", "Xbox: A")
	check(bool(gi.set_binding(&"pad", &"interact", {"type": "button", "button": JOY_BUTTON_Y})), "pad interact remaps to Y")
	await frames(2)
	check(glyph.get_label_text() == "Y", "Xbox remapped: Y")
	gi.set_prompt_family(&"playstation")
	await frames(2)
	check(glyph.get_symbol() == "triangle", "PlayStation remapped: Triangle symbol")
	gi.reset_bindings()
	gi.set_prompt_family(&"auto")
	check(bool(gi.set_binding(&"key", &"interact", {"type": "key", "physical": KEY_F})), "key interact remaps to F")
	gi._on_keyboard_mouse_activity()
	await frames(2)
	check(glyph.get_label_text() == "F", "keyboard remapped: F")
	gi.reset_bindings()
	await frames(2)
	check(glyph.get_label_text() == "E", "reset: E")
	# Locale.
	gl.set_locale_now("de")
	await frames(3)
	check(bar.get_verb_labels()[0] == "Untersuchen" and label.text == LocText.translate(shelter.rules.display_name),
		"German verb and name follow the live locale")
	gl.set_locale_now("en")
	await frames(3)
	# Layout: one anchor, the label's lowest line above the prompt.
	check(is_equal_approx(label.position.y, prompt.position.y) and label.vertical_alignment == VERTICAL_ALIGNMENT_BOTTOM
		and absf(label.offset.y * label.pixel_size - (WorldPrompt.half_height() + shelter.LABEL_GAP)) < 0.001,
		"the label sits LABEL_GAP above the prompt's top edge")
	glyph = bar.get_glyphs()[0]
	var verb := bar.get_child(0).get_node("Verb") as Label
	var viewport_rect := Rect2(Vector2.ZERO, Vector2(WorldPrompt.VIEWPORT_SIZE))
	check(viewport_rect.encloses(glyph.get_global_rect()) and viewport_rect.encloses(verb.get_global_rect())
		and verb.get_global_rect().position.x >= glyph.get_global_rect().end.x, "glyph then verb, inside the billboard")
	# Range and blockers.
	var site: Vector3 = shelter.site_point
	arena.player.global_position = site + Vector3(0.0, 0.0, float(shelter.rules.interact_radius) + 1.0)
	await frames(3)
	check(not prompt.visible and label.visible and not label.text.contains("\n"), "out of reach: name only, no glyph")
	arena.player.global_position = site + Vector3(0.0, 0.0, 30.0)
	await frames(3)
	check(not prompt.visible and not label.visible, "far away: nothing shows")
	arena.player.global_position = site + Vector3(0.0, 0.0, 1.4)
	await frames(3)
	check(prompt.visible, "back in reach: the glyph returns")
	var schedule: Variant = arena.bosses.schedule
	var saved_time: float = schedule.next_event_time
	schedule.next_event_time = arena.elapsed_time
	shelter._update_site()
	check(not prompt.visible and label.text.contains("\n" + LocText.translate("A scheduled boss is arriving first.")),
		"blocked: the reason replaces the glyph")
	schedule.next_event_time = saved_time
	shelter._update_site()
	check(prompt.visible, "unblocked again: the glyph returns")
	# No auto-open while standing in reach.
	await frames(20)
	check(int(shelter.offers_opened) == 0 and int(arena.flow_state) == FLOW_PLAYING, "standing in reach never opens the card")
	# One E with a chest beside: only the chest opens.
	var chests: Node = arena.reward_chests
	var point: Vector3 = site + Vector3(1.5, 0.0, 0.0)
	var chest_id: int = chests.model.reserve("prompts:shelter", &"test", arena.get_area_id(), point,
		{"cures": 1, "cure_source": &"boss"})
	if chest_id > 0 and chests.model.mark_placed(chest_id, point):
		chests._build_node(chest_id, point)
	arena.run_state.cures = 0
	arena.player.global_position = site + Vector3(0.75, 0.0, 1.0)
	await frames(3)
	check(bool(shelter.is_player_in_reach()) and chests.select_target() == chest_id and prompt.visible,
		"chest and shelter both in reach; the shelter glyph shows")
	await tap_key(KEY_E)
	check(int(chests.model.get_record(chest_id).get("state", -1)) == RewardChestModel.State.OPENED
		and int(shelter.offers_opened) == 0 and int(arena.flow_state) == FLOW_PLAYING,
		"one E opens only the chest (single-press arbitration kept)")
	await frames(3)
	# The next E opens the card once; Leave changes nothing.
	key_event(KEY_E, true)
	await frames(3)
	check(int(arena.flow_state) == FLOW_ENCOUNTER and int(shelter.offers_opened) == 1, "the next E opens the shelter card once")
	key_event(KEY_E, false)
	await seconds(0.45)
	await tap_key(KEY_ESCAPE)
	await frames(3)
	check(int(arena.flow_state) == FLOW_PLAYING and not shelter.model.completed and int(shelter.offers_opened) == 1,
		"Leave: back to play, nothing consumed, no second card")
	check(prompt.visible, "after Leave the glyph is offered again")
	# Claim hides the prompt for the rest of the run.
	await tap_key(KEY_E)
	check(int(arena.flow_state) == FLOW_ENCOUNTER, "the card reopens")
	await seconds(0.45)
	shelter.choose(shelter.model.token, &"accept")
	await frames(4)
	check(shelter.model.completed and int(shelter.rewards_granted) == 1 and int(arena.flow_state) == FLOW_PLAYING,
		"Accept claims once")
	check(not prompt.visible and not label.text.contains("["), "a claimed shelter shows no interaction glyph")
	await tap_key(KEY_E)
	check(int(arena.flow_state) == FLOW_PLAYING and int(shelter.rewards_granted) == 1, "no further card or reward")
	use_engine("clean")
