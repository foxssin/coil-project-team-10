class_name KeyLabelResolver
extends RefCounted

# ---------------------------------------------------------------------------
# KeyLabelResolver: the text printed on a KEYBOARD glyph for one PHYSICAL key.
# Pure policy plus one small engine seam; PromptCatalog.key_label() is the
# only production caller. Physical InputMap bindings are never read or
# changed here: this decides how a key is NAMED, not which key acts.
#
# WHY THIS EXISTS
# DisplayServer.keyboard_get_label_from_physical() asks the OS what the key
# would TYPE. On Windows that is a character translation which can see the
# keyboard's dead-key state: with a pending "^" (German layout, key left of
# 1) "A" and "E" come back as composed "Â"/"Ê", and keys that do not compose
# (D, Space, Escape) come back as the accent itself, "^" = AsciiCircum. A
# Controls menu showing exactly that pattern was reported; the dead-key
# composition is the leading HYPOTHESIS (not reproduced natively), so the
# policy below rejects that whole CLASS of results without depending on it.
#
# SOURCES (queried per key; nothing is written to the OS)
#   label   keyboard_get_label_from_physical  layout-aware, may be composed
#   layout  keyboard_get_keycode_from_physical the layout's unshifted key code
#           (no character composition; ASCII-only on Windows)
#
# POLICY (resolve_code)
#   1. NAMED keys (Godot's KEY_SPECIAL range: Escape, Enter, Tab, arrows,
#      modifiers, F-keys, keypad ...) and Space never ask the OS: they keep
#      their stable engine name ("Escape", "Space", "Shift").
#   2. A printable label that agrees with the layout code, or that has no
#      layout code to disagree with, is used as is. This keeps AZERTY "Z",
#      German "Ö"/"Ä", Cyrillic letters and genuine punctuation/accent keys.
#   3. A COMPOSITION ARTIFACT is rejected:
#        a) the label is a spacing accent (^ ` ´ ¨ ~ ' " ...) while the layout
#           says the key is something else, or
#        b) the layout says the key is the ASCII letter X (A-Z) and the label
#           is an accented form of that same letter (Â for A, Ê for E).
#      The last trustworthy label of that key on the same keyboard layout is
#      used instead (remembered per layout, bounded), else the layout code.
#   4. A missing/unprintable label falls back to the layout code, then to
#      the physical (US QWERTY) name, so a glyph is never empty.
# Not done on purpose: no stripping of all diacritics, no WASD hardcoding,
# no remapping of every circumflex.
#
# TEST SEAM
# set_engine_override(callable) replaces the two DisplayServer queries with
# func(physical: int) -> {"label": int, "layout": int, "layout_id": String},
# so validation can feed exact erroneous engine output deterministically.
# clear_engine_override() restores the real engine (and forgets the cache).
# ---------------------------------------------------------------------------

const QUERY_SERVERS := ["Windows", "X11", "Wayland", "macOS"]
const CACHE_LIMIT := 256

# Spacing accent characters a dead key produces on its own, or as the first
# character of a failed composition.
const DEAD_ACCENTS := [
	0x5E, 0x60, 0x7E, 0x27, 0x22,  # ^ ` ~ ' "
	0xA8, 0xAF, 0xB4, 0xB8,        # ¨ ¯ ´ ¸
	0x2C6, 0x2C7, 0x2D8, 0x2D9, 0x2DA, 0x2DB, 0x2DC, 0x2DD,  # ˆ ˇ ˘ ˙ ˚ ˛ ˜ ˝
]

# Upper-case Latin letters with a diacritic, per base letter. Only forms a
# dead key can compose; distinct letters such as Đ, Ł, Ø, ß or Turkish
# dotless/dotted I are deliberately absent (they are real key caps).
const ACCENTED := {
	"A": "ÀÁÂÃÄÅĀĂĄǍ", "C": "ÇĆĈĊČ", "D": "Ď", "E": "ÈÉÊËĒĔĖĘĚ", "G": "ĜĞĠĢǦ",
	"H": "Ĥ", "I": "ÌÍÎÏĨĪĬĮǏ", "J": "Ĵ", "K": "ĶǨ", "L": "ĹĻĽ", "N": "ÑŃŅŇ",
	"O": "ÒÓÔÕÖŌŎŐǑ", "R": "ŔŖŘ", "S": "ŚŜŞŠ", "T": "ŢŤ", "U": "ÙÚÛÜŨŪŬŮŰŲǓ",
	"W": "Ŵ", "Y": "ÝŶŸ", "Z": "ŹŻŽ",
}

static var _override: Callable = Callable()
# "layout_id|physical" -> last label code accepted by rule 2.
static var _trusted: Dictionary = {}
# Diagnostics (validation reads these; never used for decisions).
static var artifacts_rejected: int = 0
static var last_rejected: Dictionary = {}


static func label_for(physical: int) -> String:
	# The glyph text for one physical key (see POLICY).
	var code := resolve_physical(physical)
	var text := OS.get_keycode_string(code as Key)
	if text.is_empty() and code != physical:
		text = OS.get_keycode_string(physical as Key)
	return text if not text.is_empty() else "Key %d" % physical


static func resolve_physical(physical: int) -> int:
	if is_named_key(physical):
		return physical
	var answer := _query(physical)
	return resolve_code(physical, int(answer.get("label", 0)), int(answer.get("layout", 0)),
		String(answer.get("layout_id", "")))


static func resolve_code(physical: int, label: int, layout: int, layout_id: String = "") -> int:
	# Pure decision (see POLICY); returns the key code whose name is shown.
	if is_named_key(physical):
		return physical
	var layout_ok := is_printable(layout)
	if is_printable(label):
		if not layout_ok or label == layout or not is_composition_artifact(label, layout):
			_remember(layout_id, physical, label)
			return label
		artifacts_rejected += 1
		last_rejected = {"physical": physical, "label": label, "layout": layout, "layout_id": layout_id}
		var trusted := int(_trusted.get(_cache_key(layout_id, physical), 0))
		if is_printable(trusted) and not is_composition_artifact(trusted, layout):
			return trusted
		return layout
	if layout_ok:
		return layout
	return physical


static func is_named_key(code: int) -> bool:
	# Space and everything in Godot's special-key range have stable names.
	return code == KEY_SPACE or (code & KEY_SPECIAL) != 0


static func is_printable(code: int) -> bool:
	# One visible character: no modifier bits, no control/C1/surrogate range,
	# not a named key.
	if code <= 0x20 or code >= KEY_SPECIAL or (code & KEY_MODIFIER_MASK) != 0:
		return false
	if code >= 0x7F and code <= 0x9F:
		return false
	return not (code >= 0xD800 and code <= 0xDFFF)


static func is_composition_artifact(label: int, layout: int) -> bool:
	if label == layout or not is_printable(layout):
		return false
	if DEAD_ACCENTS.has(label):
		return true
	if layout >= KEY_A and layout <= KEY_Z:
		var letter := String.chr(layout)
		var shown := String.chr(label).to_upper()
		return shown != letter and String(ACCENTED.get(letter, "")).contains(shown)
	return false


# ------------------------------------------------------------ engine seam --

static func set_engine_override(callable: Callable) -> void:
	_override = callable
	_trusted.clear()


static func clear_engine_override() -> void:
	_override = Callable()
	_trusted.clear()
	artifacts_rejected = 0
	last_rejected = {}


static func has_engine_override() -> bool:
	return _override.is_valid()


static func _query(physical: int) -> Dictionary:
	if _override.is_valid():
		var answer: Variant = _override.call(physical)
		return answer if answer is Dictionary else {}
	# Headless/unsupported display servers: the US-QWERTY physical name,
	# without printing an engine error.
	if not (DisplayServer.get_name() in QUERY_SERVERS):
		return {}
	var index := DisplayServer.keyboard_get_current_layout()
	return {
		"label": int(DisplayServer.keyboard_get_label_from_physical(physical as Key)),
		"layout": int(DisplayServer.keyboard_get_keycode_from_physical(physical as Key)),
		"layout_id": "%d:%s" % [index, DisplayServer.keyboard_get_layout_name(index)],
	}


static func _cache_key(layout_id: String, physical: int) -> String:
	return "%s|%d" % [layout_id, physical]


static func _remember(layout_id: String, physical: int, label: int) -> void:
	if _trusted.size() >= CACHE_LIMIT:
		_trusted.clear()
	_trusted[_cache_key(layout_id, physical)] = label
