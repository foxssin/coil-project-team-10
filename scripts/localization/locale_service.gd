extends Node

# ---------------------------------------------------------------------------
# GameLocale (autoload, see project.godot): the narrowly scoped owner of the
# PLAYER'S LANGUAGE CHOICE. It does not translate text itself;
# Godot's TranslationServer does that with the catalogs registered under
# Project Settings > Localization > Translations (localization/*.po).
#
# WHY AN AUTOLOAD
# The language must be applied before the first menu draws and must survive
# scene changes, exactly like GameAudio's volumes. It owns nothing else: no
# run state, no audio, no input. Run progression never stores a language.
#
# RESPONSIBILITIES
#   - load/save user://locale_settings.cfg (versioned, validated, separate
#     from audio, input and any run data); failures fall back to defaults;
#   - expose the SUPPORTED locales = locales of the registered real catalogs.
#     Adding a language therefore needs NO script edit (see README);
#   - apply a choice live: TranslationServer.set_locale() makes Godot refresh
#     static Control text automatically; locale_changed lets scripts re-render
#     dynamic text from their stored state (never by rerolling offers);
#   - an optional developer PSEUDO LOCALE (en_XA), built in memory from the
#     English catalog. It is never listed for players and never saved.
#
# SETTINGS FORMAT (ConfigFile)
#   [meta]   version = 1
#   [locale] choice  = "auto" | "<locale code>"
# "auto" follows the operating-system language when a catalog for it exists,
# otherwise English. Unknown codes in the file are ignored (default "en").
#
# DEBUG FIXTURE POLICY
# begin_debug_lease()/end_debug_lease() mirror GameAudio's lease: while a
# developer fixture runs nothing is written, and the live choice that existed
# before the first lease is restored when the last lease ends.
# ---------------------------------------------------------------------------

signal locale_changed(locale: String)

const SETTINGS_PATH := "user://locale_settings.cfg"
const SETTINGS_VERSION := 1
const SOURCE_LOCALE := "en"
const AUTO := "auto"
const LANGUAGE_REGISTRY_PATH := "res://localization/languages.json"
# Android/Chromium convention for an accented, expanded English pseudo locale.
const PSEUDO_LOCALE := "en_XA"
const PSEUDO_ARG := "--pseudo-locale"
# Context of the catalog entry whose msgstr is the language's own name.
const LANGUAGE_NAME_CONTEXT := "language name"
const LANGUAGE_NAME_MSGID := "English"
# Pseudo transformation: fake accents and about 35 % extra length, so layout
# problems from longer languages show up while the text stays readable.
const PSEUDO_EXPANSION := 0.35
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "c": "ç", "n": "ñ", "y": "ý",
	"s": "š", "z": "ž", "A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "C": "Ç",
	"N": "Ñ", "Y": "Ý", "S": "Š", "Z": "Ž",
}

# The saved preference ("auto" or a locale code) and the applied locale.
# English is the default for a fresh installation. An existing explicit
# preference (including Automatic) is preserved by _load_settings().
var choice: String = SOURCE_LOCALE
var current_locale: String = SOURCE_LOCALE
var pseudo_enabled := false
var save_count: int = 0
var _pseudo: Translation = null
var _debug_leases: int = 0
var _lease_snapshot: Dictionary = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_load_settings()
	# Developer convenience only: `godot --path . -- --pseudo-locale`.
	if OS.is_debug_build() and OS.get_cmdline_user_args().has(PSEUDO_ARG):
		if enable_pseudo_locale():
			_apply(PSEUDO_LOCALE)
			return
	_apply(resolve_choice(choice))


# ------------------------------------------------------------------ queries --

func get_supported_locales() -> PackedStringArray:
	# Real languages only: every locale with a registered catalog, English
	# first, never the developer pseudo locale. Duplicates (two catalogs for
	# one language) collapse to one entry.
	var result := PackedStringArray([SOURCE_LOCALE])
	for locale in TranslationServer.get_loaded_locales():
		var code := String(locale)
		if code == PSEUDO_LOCALE or code.is_empty() or result.has(code):
			continue
		result.append(code)
	return result


func is_supported(locale: String) -> bool:
	return get_supported_locales().has(locale) or (pseudo_enabled and locale == PSEUDO_LOCALE)


func get_language_choices() -> Array[Dictionary]:
	# Planning metadata is separate from loaded Translation resources. A row
	# only becomes selectable when its real catalog is registered in Godot;
	# naming a future language never enables a fake English translation.
	# Adding/registering its PO automatically activates that registry row.
	var result: Array[Dictionary] = [{"locale": AUTO,
		"label": get_locale_display_name(AUTO), "enabled": true, "tooltip": ""}]
	var supported := get_supported_locales()
	var seen := PackedStringArray([AUTO])
	var rows: Array = []
	var file := FileAccess.open(LANGUAGE_REGISTRY_PATH, FileAccess.READ)
	if file != null:
		var parsed: Variant = JSON.parse_string(file.get_as_text())
		if parsed is Dictionary and parsed.get("version", 0) == 1 and parsed.get("languages", []) is Array:
			rows = parsed.get("languages", [])
	for row: Variant in rows:
		if not row is Dictionary:
			continue
		var code := String(row.get("locale", ""))
		if code.is_empty() or code == PSEUDO_LOCALE or seen.has(code):
			continue
		seen.append(code)
		var available := supported.has(code)
		var label := get_locale_display_name(code) if available else LocText.tr_format(
			"{language} — TODO", {"language": LocText.translate(String(row.get("name", code)))})
		result.append({"locale": code, "label": label, "enabled": available,
			"tooltip": "" if available else tr("Translation planned; not available yet.")})
	# Registered translations not yet listed in the planning registry still
	# work. No script change is required to add another real language.
	for code in supported:
		if not seen.has(code):
			result.append({"locale": code, "label": get_locale_display_name(code),
				"enabled": true, "tooltip": ""})
	return result


func resolve_choice(value: String) -> String:
	# "auto" -> the best supported match for the OS language, else English.
	if value != AUTO:
		return value if is_supported(value) else SOURCE_LOCALE
	var system := OS.get_locale()
	var best := SOURCE_LOCALE
	var best_score := 0
	for locale in get_supported_locales():
		var score := TranslationServer.compare_locales(system, locale)
		if score > best_score:
			best_score = score
			best = locale
	return best


func get_locale_display_name(locale: String) -> String:
	# A language's own name, supplied by its catalog as the translation of
	# msgctxt "language name" / msgid "English". Falls back to Godot's English
	# locale name, so a catalog without that entry still gets a usable label.
	if locale == AUTO:
		return tr("Automatic (system language)")
	if locale == PSEUDO_LOCALE:
		return "Pseudo (en_XA, developer)"
	var translation := TranslationServer.get_translation_object(locale)
	if translation != null and TranslationServer.compare_locales(translation.locale, locale) >= 10:
		var native := String(translation.get_message(LANGUAGE_NAME_MSGID, LANGUAGE_NAME_CONTEXT))
		if not native.is_empty():
			return native
	var english := TranslationServer.get_locale_name(locale)
	return english if not english.is_empty() else locale


# ------------------------------------------------------------------ changes --

func set_choice(value: String) -> bool:
	# Player-facing selection from Options. Applies at once; saving happens
	# when Options closes (save_settings), like the audio sliders.
	if value != AUTO and not is_supported(value):
		return false
	choice = value
	_apply(resolve_choice(choice))
	return true


func set_locale_now(locale: String) -> bool:
	# Developer/test helper: switch the applied locale without changing the
	# saved preference (used for the pseudo locale and validation fixtures).
	if not is_supported(locale):
		return false
	_apply(locale)
	return true


func refresh() -> void:
	# Re-announce the current locale (e.g. after a test registered a catalog).
	locale_changed.emit(current_locale)


func _apply(locale: String) -> void:
	current_locale = locale
	TranslationServer.set_locale(locale)
	locale_changed.emit(current_locale)


# ----------------------------------------------------------------- pseudo --

func enable_pseudo_locale() -> bool:
	# Builds the developer pseudo catalog from the English catalog in memory.
	# Debug builds only; the language list never shows it to players.
	if not OS.is_debug_build():
		return false
	if pseudo_enabled:
		return true
	var english := TranslationServer.get_translation_object(SOURCE_LOCALE)
	if english == null:
		push_warning("GameLocale: no English catalog is loaded; pseudo locale unavailable.")
		return false
	_pseudo = Translation.new()
	_pseudo.locale = PSEUDO_LOCALE
	for source in english.get_message_list():
		# PO context entries are enumerated as context + EOT + msgid. The
		# Translation API expects context in its separate argument, otherwise
		# contextual keys silently fail and Godot emits EOT warnings.
		var message := String(source)
		var context := ""
		var separator := message.find("\u0004")
		if separator >= 0:
			context = message.substr(0, separator)
			message = message.substr(separator + 1)
		var text := String(english.get_message(message, context))
		_pseudo.add_message(message, pseudo_transform(text if not text.is_empty() else message), context)
	TranslationServer.add_translation(_pseudo)
	pseudo_enabled = true
	return true


func disable_pseudo_locale() -> void:
	if not pseudo_enabled:
		return
	TranslationServer.remove_translation(_pseudo)
	_pseudo = null
	pseudo_enabled = false
	if current_locale == PSEUDO_LOCALE:
		_apply(resolve_choice(choice))


static func pseudo_transform(text: String) -> String:
	# Accents letters OUTSIDE placeholders, keeps "{name}", "{input:x}",
	# escaped braces and line breaks intact, then pads each line by about 35 %
	# inside visible brackets: "Start" -> "[Štáŕt ~~]" style output.
	var lines := text.split("\n")
	var output := PackedStringArray()
	for line in lines:
		var converted := ""
		var index := 0
		var letters := 0
		while index < line.length():
			var character := line[index]
			if character == "{":
				var close := line.find("}", index + 1)
				if close > index:
					converted += line.substr(index, close - index + 1)
					index = close + 1
					continue
			converted += String(PSEUDO_ACCENTS.get(character, character))
			if character != " ":
				letters += 1
			index += 1
		if line.is_empty():
			output.append(line)
			continue
		var padding := ceili(float(letters) * PSEUDO_EXPANSION)
		output.append("[" + converted + " " + "~".repeat(maxi(1, padding)) + "]")
	return "\n".join(output)


# --------------------------------------------------------------- settings --

func _load_settings(path: String = SETTINGS_PATH) -> void:
	# Missing/malformed files keep the default "auto"; types are checked before
	# use so an edited file cannot break startup.
	choice = SOURCE_LOCALE
	var config := ConfigFile.new()
	if config.load(path) != OK:
		return
	var version: Variant = config.get_value("meta", "version", 0)
	if not (version is int) or int(version) < 1 or int(version) > SETTINGS_VERSION:
		return
	var saved: Variant = config.get_value("locale", "choice", AUTO)
	if saved is String:
		var value := String(saved).strip_edges()
		if value == AUTO or (value.length() <= 16 and get_supported_locales().has(value)):
			choice = value


func save_settings() -> bool:
	# Never writes while a developer fixture holds a lease (see header).
	if _debug_leases > 0:
		return false
	var config := ConfigFile.new()
	config.set_value("meta", "version", SETTINGS_VERSION)
	config.set_value("locale", "choice", choice)
	var error := config.save(SETTINGS_PATH)
	if error != OK:
		push_warning("Could not save language settings. Error: %s" % error)
		return false
	save_count += 1
	return true


func begin_debug_lease() -> void:
	if _debug_leases == 0:
		_lease_snapshot = {"choice": choice, "locale": current_locale}
	_debug_leases += 1


func end_debug_lease() -> void:
	if _debug_leases <= 0:
		return
	_debug_leases -= 1
	if _debug_leases == 0 and not _lease_snapshot.is_empty():
		choice = String(_lease_snapshot.get("choice", SOURCE_LOCALE))
		var locale := String(_lease_snapshot.get("locale", SOURCE_LOCALE))
		_lease_snapshot = {}
		if locale != current_locale:
			_apply(locale if is_supported(locale) else resolve_choice(choice))


func has_debug_lease() -> bool:
	return _debug_leases > 0
