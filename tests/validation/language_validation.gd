extends SceneTree

# Real catalog, UI and controller checks for the German/Polish language work.
# Versioned test suite, never installed or exported with the game.
#
# Run (native console build, from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/validation/language_validation.gd
# Prints "LANGUAGE VALIDATION checks=N failures=M" and exits 1 on failure.
# The locale preference fixture is written under tests/output/ and deleted;
# the real user preference file is never replaced (debug leases).
const OUTPUT_DIR := "res://tests/output"
const SETTINGS_FIXTURE := "res://tests/output/language-test-settings.cfg"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)

func frames(count: int = 4) -> void:
	for index in range(count):
		await process_frame

func tap(code: JoyButton) -> void:
	var event := InputEventJoypadButton.new()
	event.device = 4
	event.button_index = code
	event.pressed = true
	Input.parse_input_event(event)
	await frames(2)
	event = event.duplicate()
	event.pressed = false
	Input.parse_input_event(event)
	await frames(3)

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	var instance: Node = load("res://scripts/localization/locale_service.gd").new()
	check(instance.choice == "en", "new settings default to English")
	instance.free()
	var english: Translation = TranslationServer.get_translation_object("en")
	check(english != null, "English catalog registered")
	for locale in ["de", "pl"]:
		var translation: Translation = TranslationServer.get_translation_object(locale)
		check(translation != null and translation.locale == locale, "real catalog registered: " + locale)
		check(translation.get_message_list().size() == english.get_message_list().size(), "complete catalog size: " + locale)
		for encoded in english.get_message_list():
			var message := String(encoded)
			var context := ""
			var separator := message.find("\u0004")
			if separator >= 0:
				context = message.substr(0, separator)
				message = message.substr(separator + 1)
			var target := String(translation.get_message(message, context))
			check(not target.is_empty(), locale + " has message: " + message)
			check(LocText.placeholders(target) == LocText.placeholders(message), locale + " preserves placeholders: " + message)
		check(gl.set_choice(locale), "available locale can be selected")
		var expected := "Optionen" if locale == "de" else "Opcje"
		check(LocText.translate("Options") == expected, "Godot uses the real translated message")
		check(LocText.tr_format("Level {level} reached!", {"level": 7}).contains("7"), "values survive formatting")
		var name := "Deutsch" if locale == "de" else "Polski"
		check(gl.get_locale_display_name(locale) == name, "native language name")
		var saved_choice: String = gl.choice
		check(not gl.set_choice("ja") and gl.choice == saved_choice, "TODO locale cannot be selected through the service")
	var font: Font = ThemeDB.fallback_font
	for character in "äöüßÄÖÜąćęłńóśźżĄĆĘŁŃÓŚŹŻ":
		check(font.has_char(character.unicode_at(0)), "default font covers proofreading character: " + character)
	var choices: Array = gl.get_language_choices()
	var available := 0
	var todo := 0
	var codes := PackedStringArray()
	for row: Dictionary in choices:
		codes.append(String(row.locale))
		if row.enabled:
			available += 1
		else:
			todo += 1
			check(String(row.label).contains("TODO"), "planned row is visibly TODO")
	check(available == 4 and todo == 16, "English/German/Polish/Automatic plus 16 TODO rows")
	check(codes.has("zh_CN") and codes.has("zh_TW") and codes.has("ja") and codes.has("ko"), "requested Asian languages are planned")
	check(not codes.has("en_XA"), "developer pseudo locale is not a player choice")
	# Read the actual settings parser with an isolated compatible file. The
	# real user preference file is never replaced by these tests.
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT_DIR))
	var settings_path := SETTINGS_FIXTURE
	var config := ConfigFile.new()
	config.set_value("meta", "version", 1)
	config.set_value("locale", "choice", "pl")
	check(config.save(settings_path) == OK, "isolated locale preferences fixture saved")
	gl._load_settings(settings_path)
	check(gl.choice == "pl", "existing Polish preference is restored")
	config.set_value("locale", "choice", "auto")
	config.save(settings_path)
	gl._load_settings(settings_path)
	check(gl.choice == "auto", "existing explicit Automatic preference is preserved")
	config.set_value("locale", "choice", "ja")
	config.save(settings_path)
	gl._load_settings(settings_path)
	check(gl.choice == "en", "unavailable saved locale safely defaults to English")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(settings_path))
	gl.set_choice("en")
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	var title := current_scene
	title._open_options()
	await frames()
	var options: Control = title.audio_options
	var selector: OptionButton = options.language_selector
	check(options.language_codes.size() == choices.size(), "Options uses the shared registry")
	for index in range(selector.item_count):
		check(selector.is_item_disabled(index) == not bool(choices[index].enabled), "popup availability matches registered catalogs")
	gi._on_pad_activity(4)
	selector.grab_focus()
	await tap(JOY_BUTTON_DPAD_RIGHT)
	check(gl.choice == "de" and gl.current_locale == "de", "controller right selects German live")
	check(selector.has_focus(), "locale refresh preserves controller focus")
	await tap(JOY_BUTTON_DPAD_RIGHT)
	check(gl.choice == "pl", "controller right selects Polish")
	await tap(JOY_BUTTON_DPAD_RIGHT)
	check(gl.choice == "auto", "controller skips all TODO entries and wraps to Automatic")
	await tap(JOY_BUTTON_DPAD_LEFT)
	check(gl.choice == "pl", "controller skips TODO entries in reverse")
	var unavailable_index: int = options.language_codes.find("ja")
	options._on_language_selected(unavailable_index)
	check(gl.choice == "pl", "programmatic selection of disabled TODO is ignored")
	await tap(JOY_BUTTON_A)
	check(selector.get_popup().visible, "controller Confirm opens the language popup")
	await tap(JOY_BUTTON_DPAD_UP)
	await tap(JOY_BUTTON_A)
	check(gl.choice == "de" and not selector.get_popup().visible, "controller popup navigation applies German")
	check(options.visible and selector.has_focus(), "popup selection preserves Options and language focus")
	await tap(JOY_BUTTON_A)
	await tap(JOY_BUTTON_B)
	check(not selector.get_popup().visible and options.visible, "Cancel closes the popup without leaving Options")
	await tap(JOY_BUTTON_B)
	check(not options.visible and title.options_button.has_focus(), "second Cancel returns to title with focus")
	gl.set_choice("en")
	change_scene_to_file(ARENA_SCENE)
	await frames(6)
	var arena := current_scene
	arena.director.spawning_enabled = false
	await tap(JOY_BUTTON_START)
	check(arena.flow_state == 1 and paused, "controller pauses a real run")
	arena.pause_menu.options_button.grab_focus()
	await tap(JOY_BUTTON_A)
	var pause_options: Control = arena.pause_menu.options
	check(pause_options.visible, "controller opens Options from Pause")
	pause_options.language_selector.grab_focus()
	await tap(JOY_BUTTON_DPAD_RIGHT)
	check(gl.choice == "de" and paused, "language changes live without unpausing combat")
	await tap(JOY_BUTTON_B)
	check(not pause_options.visible and paused, "Back closes only pause Options")
	await tap(JOY_BUTTON_B)
	check(not paused and arena.flow_state == 0, "controller returns to the same run")
	check(arena.hud.time_label.text.begins_with("Zeit:"), "HUD uses German after resume")
	# Freeze an actual model offer, change locale and verify the reward state.
	var state := RunState.new()
	state.insight.set_rank(3)
	var model := InsightDiscoveryModel.new()
	var definition: InsightDiscoveryDefinition = load("res://data/insight/memory_cache.tres")
	check(model.create_offer(definition, &"surface", Vector3.ZERO, state, Vector3.ZERO), "actual discovery offer opens")
	var before := model.pending.duplicate(true)
	var token := model.token
	for locale in ["en", "de", "pl"]:
		gl.set_choice(locale)
		check(model.pending == before and model.token == token, "language switch never rerolls the frozen offer")
	check(model.claim(token, &"accept", state, &"surface", Vector3.ZERO).ok, "same offer still claims once after language switches")
	check(not model.claim(token, &"accept", state, &"surface", Vector3.ZERO).ok, "language switch grants no duplicate reward")
	check(not gl.save_settings(), "test lease prevents preference writes")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases -= 1
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3).timeout
	print("LANGUAGE VALIDATION checks=",checks," failures=",failures)
	quit(0 if failures == 0 else 1)
