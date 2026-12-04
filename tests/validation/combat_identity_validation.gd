extends SceneTree

# ---------------------------------------------------------------------------
# Presentation validation of Combat and Identity with real input events:
#
#   keyboard   E (interact) opens the Forgotten Shelter card from gameplay;
#              a held E cannot Leave or Accept until released; Escape = Leave;
#              E reopens; Enter on the focused Accept card claims once; play
#              resumes with held input suppressed
#   mouse      a click on Leave closes the card and returns to play
#   controller A opens, D-pad moves focus, A confirms Leave, B = Leave; the
#              card never resumes into a paused or focused state
#   language   live German/Polish switches re-render the SAME frozen card
#              (same token, no new present, no reward)
#   layout     the longest card (mutated text + Insight hint) fits the
#              1280x720 canvas in the pseudo locale, German and Polish
#   hints      the world label shows the live interact prompt
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/validation/combat_identity_validation.gd
# Prints "COMBAT IDENTITY VALIDATION checks=N failures=M"; exits 1 on failure.
# GameInput, GameLocale, GameAudio and GameProgress leases are held for the
# whole suite (before any scene), so no preference or profile is written.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PAD := 4
const FLOW_PLAYING := 0
const FLOW_ENCOUNTER := 9

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var original_accumulated_input := true


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func frames(count: int = 3) -> void:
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


func pad_button(button: int, pressed: bool) -> void:
	var event := InputEventJoypadButton.new()
	event.device = PAD
	event.button_index = button as JoyButton
	event.pressed = pressed
	Input.parse_input_event(event)


func tap_pad(button: int) -> void:
	pad_button(button, true)
	await frames(2)
	pad_button(button, false)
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
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	gl.set_locale_now("en")
	var input_saves: int = gi.save_count
	var locale_saves: int = gl.save_count
	await _test_keyboard()
	await _test_mouse()
	await _test_controller()
	await _test_language_and_layout()
	check(gi.save_count == input_saves and gl.save_count == locale_saves, "no preference file was written")
	gl.disable_pseudo_locale()
	gl.set_locale_now("en")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	Input.use_accumulated_input = original_accumulated_input
	await seconds(0.3)
	print("COMBAT IDENTITY VALIDATION checks=", checks, " failures=", failures)
	quit(1 if failures > 0 else 0)


func new_arena() -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = 0
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("area_seed", 31)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	return arena


func revealed(arena: Node) -> Node:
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


# ------------------------------------------------------------ keyboard --

func _test_keyboard() -> void:
	await tap_key(KEY_F9)
	var arena: Node = await new_arena()
	var shelter := await revealed(arena)
	var prompt: Sprite3D = shelter.get_prompt()
	var prompt_bar: Node = prompt.get_node("PromptViewport/PromptBar") if prompt != null else null
	check(prompt != null and prompt.visible and shelter._hint_label.visible and prompt_bar != null
		and prompt_bar.get_verb_labels()[0] == "Examine" and prompt_bar.get_glyphs()[0].action == &"interact",
		"the world prompt shows the live interact glyph + Examine in reach")
	check(not String(shelter._hint_label.text).contains("["), "the world label prints no textual button")
	key_event(KEY_E, true)
	await frames(3)
	check(int(arena.flow_state) == FLOW_ENCOUNTER and paused, "E (interact) opens the paused shelter card")
	var menu: Control = shelter.modal.menu
	check(menu.visible and menu.choices[0].has_focus(), "the first enabled card (Accept) has keyboard focus")
	await seconds(0.45)
	await tap_key(KEY_ESCAPE)
	check(int(arena.flow_state) == FLOW_ENCOUNTER, "a held interact key blocks Back until released")
	key_event(KEY_E, false)
	await frames(2)
	await tap_key(KEY_ESCAPE)
	await frames(2)
	check(int(arena.flow_state) == FLOW_PLAYING and not paused and not shelter.model.completed,
		"Escape = Leave: back to play, nothing consumed")
	check(root.gui_get_focus_owner() == null, "no hidden card keeps focus in gameplay")
	await tap_key(KEY_E)
	await frames(2)
	check(int(arena.flow_state) == FLOW_ENCOUNTER, "E reopens the card (Leave consumed nothing)")
	await seconds(0.45)
	menu.choices[0].grab_focus()
	await tap_key(KEY_ENTER)
	await frames(3)
	check(int(arena.flow_state) == FLOW_PLAYING and shelter.model.completed and int(shelter.rewards_granted) == 1,
		"Enter on Accept claims the blessing once and resumes play")
	check(bool(gi.is_suppressed(&"interact")) or not Input.is_action_pressed(&"interact"),
		"the button that closed the card cannot act in gameplay until released")
	await tap_key(KEY_E)
	check(int(arena.flow_state) == FLOW_PLAYING, "a claimed shelter does not reopen")


func _test_mouse() -> void:
	var arena: Node = await new_arena()
	var shelter := await revealed(arena)
	check(shelter.try_interaction(), "the card opens")
	await frames(3)
	await seconds(0.45)
	var menu: Control = shelter.modal.menu
	menu.choices[1].pressed.emit()
	await frames(3)
	check(int(arena.flow_state) == FLOW_PLAYING and not shelter.model.completed and not paused,
		"a mouse click on Leave returns to the same run")


# ---------------------------------------------------------- controller --

func _test_controller() -> void:
	var arena: Node = await new_arena()
	var shelter := await revealed(arena)
	await tap_pad(JOY_BUTTON_X)
	check(bool(gi.is_controller_mode()), "the synthetic pad is the active controller")
	await tap_pad(JOY_BUTTON_A)
	await frames(2)
	check(int(arena.flow_state) == FLOW_ENCOUNTER, "controller A (interact) opens the card")
	var menu: Control = shelter.modal.menu
	await seconds(0.45)
	check(menu.choices[0].has_focus(), "Accept has controller focus first")
	await tap_pad(JOY_BUTTON_DPAD_DOWN)
	check(menu.choices[1].has_focus(), "D-pad down moves to Leave")
	await tap_pad(JOY_BUTTON_A)
	await frames(2)
	check(int(arena.flow_state) == FLOW_PLAYING and not shelter.model.completed, "A on Leave closes the card")
	await frames(4)
	await tap_pad(JOY_BUTTON_A)
	await frames(2)
	check(int(arena.flow_state) == FLOW_ENCOUNTER, "A reopens the card")
	await seconds(0.45)
	await tap_pad(JOY_BUTTON_B)
	await frames(2)
	check(int(arena.flow_state) == FLOW_PLAYING and not paused and root.gui_get_focus_owner() == null,
		"B = Leave; play resumes without a focused menu")
	await tap_key(KEY_F9)


# ------------------------------------------------- language and layout --

func _test_language_and_layout() -> void:
	var arena: Node = await new_arena()
	var shelter := await revealed(arena)
	check(shelter.try_interaction(), "the card opens")
	await frames(3)
	var menu: Control = shelter.modal.menu
	var token: int = shelter.model.token
	var presents: int = menu.present_count
	gl.set_locale_now("de")
	await frames(2)
	check(menu.heading.text == "DER VERGESSENE UNTERSCHLUPF", "German re-renders the heading live (%s)" % menu.heading.text)
	gl.set_locale_now("pl")
	await frames(2)
	check(menu.heading.text == "ZAPOMNIANE SCHRONIENIE", "Polish re-renders the heading live (%s)" % menu.heading.text)
	check(shelter.model.token == token and int(menu.present_count) == presents and not shelter.model.completed,
		"a language switch never rerolls, re-presents or rewards")
	gl.set_locale_now("en")
	shelter.choose(shelter.model.token, &"leave")
	await frames(2)
	# The longest card: mutated identity text plus the Insight hint.
	arena.run_state.mutations.note_recovery()
	arena.run_state.mutations.choose(&"infected_arm", 1.0, 0.1)
	arena.run_state.insight.set_rank(1)
	root.gui_release_focus()
	check(shelter.try_interaction(), "the mutated card opens")
	await frames(3)
	var panel: Control = menu.choices[0].get_parent().get_parent().get_parent()
	gl.enable_pseudo_locale()
	for locale in ["en_XA", "de", "pl"]:
		gl.set_locale_now(locale)
		await frames(2)
		var minimum := panel.get_combined_minimum_size()
		check(minimum.x <= 1280.0 and minimum.y <= 720.0, "the shelter card fits 1280x720 (%s, %s)" % [locale, minimum])
	gl.disable_pseudo_locale()
	gl.set_locale_now("en")
	shelter.choose(shelter.model.token, &"leave")
	await frames(2)
