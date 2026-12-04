class_name PromptCatalog
extends RefCounted

# ---------------------------------------------------------------------------
# PromptCatalog: how one physical input is NAMED and DRAWN.
# Pure static tables; GameInput decides WHICH input an action uses (from the
# live InputMap) and asks this catalog how to present it.
#
# A prompt is a small Dictionary:
#   "device"  "keyboard" | "mouse" | "pad"
#   "family"  InputSettings.FAMILY_* (pads), &"keyboard" otherwise
#   "shape"   "face" | "shoulder" | "trigger" | "stick" | "dpad" | "system"
#             | "key" | "mouse" | "unbound"
#   "label"   short text printed on the glyph ("A", "RT", "L2", "Space");
#             empty when the glyph draws a symbol instead
#   "name"    spoken/written name for sentences ("A", "Cross", "Left Mouse")
#   "symbol"  semantic vector symbol drawn by PromptGlyph instead of text,
#             or "":
#               face buttons   "cross" | "circle" | "square" | "triangle"
#                              (PlayStation)
#               system buttons "xbox_menu" (Xbox Menu: round button with
#                              three horizontal lines), "playstation_options"
#                              (DualSense Options: slim slanted capsule with
#                              three horizontal lines)
#   "position" "south" | "east" | "west" | "north" for face buttons, else ""
#   "description" longer accessible name for tooltips ("Menu button"), or ""
#             when "name" already describes the input
# Brand letters printed on hardware (A, LB, L2, ZR) are NOT translated; words
# (Cross, Left Mouse, Space, Bottom face) are translated with msgctxt "input".
#
# SYSTEM BUTTON ICONS
# Only buttons whose hardware shows an ICON rather than printed text get a
# system symbol. Today: the pause button (SDL Start) on Xbox (Menu) and
# PlayStation (Options). Xbox View/Guide/Share, PlayStation Create/PS and the
# Nintendo (+/-), Steam and Generic system buttons keep their text labels.
# To add one: map the button in SYSTEM_SYMBOLS, give it a description in
# SYSTEM_DESCRIPTIONS (plus catalog entries with msgctxt "input"), and add a
# drawing branch to PromptGlyph._draw_system_symbol().
#
# FAMILY DETECTION LIMITS (also in the README)
# Godot only reports a device NAME, a GUID and, on some platforms, vendor and
# product IDs. Detection is therefore a best-effort guess:
#   - Steam Input usually presents a virtual XBOX controller, so AUTO shows
#     Xbox labels under Steam even for a PlayStation pad. Players can pick the
#     family manually (Options > Controls > Button prompts).
#   - "Steam" prompts are only chosen automatically when the device NAME
#     explicitly says "Steam Deck" or "Steam Controller"; they are an explicit
#     art choice (L1/R1/L2/R2 style labels), not a reading of Steam action
#     origins. No Steam SDK is used.
#   - Unknown devices use the GENERIC family (positional labels).
# ---------------------------------------------------------------------------

const SONY_VENDOR := 0x054C
const NINTENDO_VENDOR := 0x057E
const MICROSOFT_VENDOR := 0x045E
const VALVE_VENDOR := 0x28DE

# Face buttons by SDL position: JoyButton A = south, B = east, X = west,
# Y = north on every family (Godot normalizes through SDL mappings).
const FACE_POSITIONS := {
	JOY_BUTTON_A: "south", JOY_BUTTON_B: "east", JOY_BUTTON_X: "west", JOY_BUTTON_Y: "north",
}

# Per family: JoyButton -> [glyph label, sentence name, shape]. Sentence names
# that are words are looked up with msgctxt "input" (see translate_name()).
const PAD_BUTTONS := {
	&"xbox": {
		JOY_BUTTON_A: ["A", "A", "face"], JOY_BUTTON_B: ["B", "B", "face"],
		JOY_BUTTON_X: ["X", "X", "face"], JOY_BUTTON_Y: ["Y", "Y", "face"],
		JOY_BUTTON_BACK: ["View", "View", "system"], JOY_BUTTON_GUIDE: ["Xbox", "Xbox", "system"],
		# Drawn as the Menu icon (see SYSTEM_SYMBOLS).
		JOY_BUTTON_START: ["", "Menu", "system"],
		JOY_BUTTON_LEFT_STICK: ["LS", "LS", "stick"], JOY_BUTTON_RIGHT_STICK: ["RS", "RS", "stick"],
		JOY_BUTTON_LEFT_SHOULDER: ["LB", "LB", "shoulder"], JOY_BUTTON_RIGHT_SHOULDER: ["RB", "RB", "shoulder"],
		JOY_BUTTON_MISC1: ["Share", "Share", "system"],
	},
	&"playstation": {
		JOY_BUTTON_A: ["", "Cross", "face"], JOY_BUTTON_B: ["", "Circle", "face"],
		JOY_BUTTON_X: ["", "Square", "face"], JOY_BUTTON_Y: ["", "Triangle", "face"],
		JOY_BUTTON_BACK: ["Share", "Share", "system"], JOY_BUTTON_GUIDE: ["PS", "PS", "system"],
		# Drawn as the Options icon (see SYSTEM_SYMBOLS).
		JOY_BUTTON_START: ["", "Options", "system"],
		JOY_BUTTON_LEFT_STICK: ["L3", "L3", "stick"], JOY_BUTTON_RIGHT_STICK: ["R3", "R3", "stick"],
		JOY_BUTTON_LEFT_SHOULDER: ["L1", "L1", "shoulder"], JOY_BUTTON_RIGHT_SHOULDER: ["R1", "R1", "shoulder"],
		JOY_BUTTON_MISC1: ["Mic", "Mic", "system"], JOY_BUTTON_TOUCHPAD: ["Pad", "Touchpad", "system"],
	},
	&"nintendo": {
		# Nintendo prints B at the bottom (south) and A on the right (east).
		JOY_BUTTON_A: ["B", "B", "face"], JOY_BUTTON_B: ["A", "A", "face"],
		JOY_BUTTON_X: ["Y", "Y", "face"], JOY_BUTTON_Y: ["X", "X", "face"],
		JOY_BUTTON_BACK: ["-", "Minus", "system"], JOY_BUTTON_GUIDE: ["Home", "Home", "system"],
		JOY_BUTTON_START: ["+", "Plus", "system"],
		JOY_BUTTON_LEFT_STICK: ["LS", "LS", "stick"], JOY_BUTTON_RIGHT_STICK: ["RS", "RS", "stick"],
		JOY_BUTTON_LEFT_SHOULDER: ["L", "L", "shoulder"], JOY_BUTTON_RIGHT_SHOULDER: ["R", "R", "shoulder"],
		JOY_BUTTON_MISC1: ["Capture", "Capture", "system"],
	},
	&"steam": {
		JOY_BUTTON_A: ["A", "A", "face"], JOY_BUTTON_B: ["B", "B", "face"],
		JOY_BUTTON_X: ["X", "X", "face"], JOY_BUTTON_Y: ["Y", "Y", "face"],
		JOY_BUTTON_BACK: ["View", "View", "system"], JOY_BUTTON_GUIDE: ["Steam", "Steam", "system"],
		JOY_BUTTON_START: ["Menu", "Menu", "system"],
		JOY_BUTTON_LEFT_STICK: ["L3", "L3", "stick"], JOY_BUTTON_RIGHT_STICK: ["R3", "R3", "stick"],
		JOY_BUTTON_LEFT_SHOULDER: ["L1", "L1", "shoulder"], JOY_BUTTON_RIGHT_SHOULDER: ["R1", "R1", "shoulder"],
		JOY_BUTTON_PADDLE1: ["R4", "R4", "shoulder"], JOY_BUTTON_PADDLE2: ["L4", "L4", "shoulder"],
		JOY_BUTTON_PADDLE3: ["R5", "R5", "shoulder"], JOY_BUTTON_PADDLE4: ["L5", "L5", "shoulder"],
		JOY_BUTTON_MISC1: ["...", "Quick Access", "system"],
	},
	&"generic": {
		JOY_BUTTON_A: ["", "Bottom button", "face"], JOY_BUTTON_B: ["", "Right button", "face"],
		JOY_BUTTON_X: ["", "Left button", "face"], JOY_BUTTON_Y: ["", "Top button", "face"],
		JOY_BUTTON_BACK: ["Select", "Select", "system"], JOY_BUTTON_GUIDE: ["Home", "Home", "system"],
		JOY_BUTTON_START: ["Start", "Start", "system"],
		JOY_BUTTON_LEFT_STICK: ["L3", "Left stick press", "stick"], JOY_BUTTON_RIGHT_STICK: ["R3", "Right stick press", "stick"],
		JOY_BUTTON_LEFT_SHOULDER: ["L1", "Left bumper", "shoulder"], JOY_BUTTON_RIGHT_SHOULDER: ["R1", "Right bumper", "shoulder"],
	},
}

# Trigger axes per family: [left label, right label].
const TRIGGERS := {
	&"xbox": ["LT", "RT"], &"playstation": ["L2", "R2"], &"nintendo": ["ZL", "ZR"],
	&"steam": ["L2", "R2"], &"generic": ["L2", "R2"],
}
const PS_SYMBOLS := {JOY_BUTTON_A: "cross", JOY_BUTTON_B: "circle", JOY_BUTTON_X: "square", JOY_BUTTON_Y: "triangle"}
# Per family: JoyButton -> system icon symbol (see SYSTEM BUTTON ICONS).
const SYSTEM_SYMBOLS := {
	&"xbox": {JOY_BUTTON_START: "xbox_menu"},
	&"playstation": {JOY_BUTTON_START: "playstation_options"},
}
# Symbol -> descriptive accessible name (source message, msgctxt "input").
const SYSTEM_DESCRIPTIONS := {
	"xbox_menu": "Menu button",
	"playstation_options": "Options button",
}
const DPAD := {
	JOY_BUTTON_DPAD_UP: "D-pad Up", JOY_BUTTON_DPAD_DOWN: "D-pad Down",
	JOY_BUTTON_DPAD_LEFT: "D-pad Left", JOY_BUTTON_DPAD_RIGHT: "D-pad Right",
}
const MOUSE_NAMES := {
	MOUSE_BUTTON_LEFT: ["LMB", "Left Mouse"], MOUSE_BUTTON_RIGHT: ["RMB", "Right Mouse"],
	MOUSE_BUTTON_MIDDLE: ["MMB", "Middle Mouse"], MOUSE_BUTTON_XBUTTON1: ["M4", "Mouse Button 4"],
	MOUSE_BUTTON_XBUTTON2: ["M5", "Mouse Button 5"],
}


static func detect_family(device_name: String, info: Dictionary) -> StringName:
	# Best-effort family guess for AUTO prompts (see FAMILY DETECTION LIMITS).
	var lower := device_name.to_lower()
	var vendor := _int_field(info, "vendor_id")
	if lower.contains("steam deck") or lower.contains("steam controller"):
		return InputSettings.FAMILY_STEAM
	# Steam Input's virtual pad is an Xbox-style device.
	if lower.contains("steam virtual") or info.has("steam_input_index"):
		return InputSettings.FAMILY_XBOX
	if vendor == SONY_VENDOR or lower.contains("playstation") or lower.contains("dualshock") \
			or lower.contains("dualsense") or lower.contains("ps3") or lower.contains("ps4") \
			or lower.contains("ps5") or lower.contains("sony"):
		return InputSettings.FAMILY_PLAYSTATION
	if vendor == NINTENDO_VENDOR or lower.contains("nintendo") or lower.contains("switch") \
			or lower.contains("joy-con") or lower.contains("joycon"):
		return InputSettings.FAMILY_NINTENDO
	if vendor == MICROSOFT_VENDOR or lower.contains("xbox") or lower.contains("xinput") \
			or lower.contains("x-box"):
		return InputSettings.FAMILY_XBOX
	if vendor == VALVE_VENDOR:
		return InputSettings.FAMILY_XBOX
	return InputSettings.FAMILY_GENERIC


static func pad_button_prompt(family: StringName, button: int) -> Dictionary:
	var table: Dictionary = PAD_BUTTONS.get(family, PAD_BUTTONS[InputSettings.FAMILY_GENERIC])
	if DPAD.has(button):
		return _prompt("pad", family, "dpad", "", String(DPAD[button]), "", _dpad_direction(button))
	if table.has(button):
		var entry: Array = table[button]
		var symbol := ""
		if family == InputSettings.FAMILY_PLAYSTATION and PS_SYMBOLS.has(button):
			symbol = String(PS_SYMBOLS[button])
		var system_symbols: Dictionary = SYSTEM_SYMBOLS.get(family, {})
		if system_symbols.has(button):
			symbol = String(system_symbols[button])
		var prompt := _prompt("pad", family, String(entry[2]), String(entry[0]), String(entry[1]), symbol,
			String(FACE_POSITIONS.get(button, "")))
		prompt["description"] = String(SYSTEM_DESCRIPTIONS.get(symbol, ""))
		return prompt
	# Paddles/misc buttons without a family name.
	var fallback := "Button %d" % button
	return _prompt("pad", family, "system", "B%d" % button, fallback, "", "")


static func pad_axis_prompt(family: StringName, axis: int, axis_sign: int) -> Dictionary:
	var triggers: Array = TRIGGERS.get(family, TRIGGERS[InputSettings.FAMILY_GENERIC])
	match axis:
		JOY_AXIS_TRIGGER_LEFT:
			return _prompt("pad", family, "trigger", String(triggers[0]), String(triggers[0]), "", "")
		JOY_AXIS_TRIGGER_RIGHT:
			return _prompt("pad", family, "trigger", String(triggers[1]), String(triggers[1]), "", "")
		JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y:
			return _prompt("pad", family, "stick", "L", "Left Stick", "", _axis_direction(axis, axis_sign))
		JOY_AXIS_RIGHT_X, JOY_AXIS_RIGHT_Y:
			return _prompt("pad", family, "stick", "R", "Right Stick", "", _axis_direction(axis, axis_sign))
	return _prompt("pad", family, "system", "Axis %d" % axis, "Axis %d" % axis, "", "")


static func stick_prompt(family: StringName, right: bool) -> Dictionary:
	return _prompt("pad", family, "stick", "R" if right else "L", "Right Stick" if right else "Left Stick", "", "")


static func dpad_prompt(family: StringName) -> Dictionary:
	return _prompt("pad", family, "dpad", "", "D-pad", "", "")


static func key_prompt(physical: int) -> Dictionary:
	var label := key_label(physical)
	return _prompt("keyboard", &"keyboard", "key", label, label, "", "")


static func mouse_prompt(button: int) -> Dictionary:
	var entry: Array = MOUSE_NAMES.get(button, ["M%d" % button, "Mouse Button %d" % button])
	return _prompt("mouse", &"keyboard", "mouse", String(entry[0]), String(entry[1]), "", "")


static func composite_prompt(label: String, spoken: String, device: String, shape: String,
		family: StringName = &"keyboard") -> Dictionary:
	# Several inputs shown as one glyph, e.g. "WASD" or "Arrows".
	return _prompt(device, family, shape, label, spoken, "", "")


static func unbound_prompt() -> Dictionary:
	return _prompt("keyboard", &"keyboard", "unbound", "?", "Unbound", "", "")


static func logical_key_prompt(keycode: int) -> Dictionary:
	# A LOGICAL keycode (built-in ui_* actions): its engine name, never
	# layout-remapped (it already is the layout's key).
	var text := OS.get_keycode_string(keycode as Key)
	if text.is_empty():
		text = "Key %d" % keycode
	return _prompt("keyboard", &"keyboard", "key", text, text, "", "")


static func key_label(physical: int) -> String:
	# The key cap printed on the PLAYER'S layout (AZERTY shows "Z" for the
	# physical W position). Special keys (Space, Escape, Enter, arrows,
	# modifiers) keep stable engine names, and composed OS results such as a
	# pending dead key turning A into "Â" or D into "AsciiCircum" are
	# rejected (see KeyLabelResolver POLICY). Headless/unsupported display
	# servers use the US-QWERTY name of the physical key.
	return KeyLabelResolver.label_for(physical)


static func translate_name(prompt: Dictionary) -> String:
	# Sentence name in the current language (msgctxt "input"). Brand letters
	# simply have no catalog entry and therefore stay unchanged.
	return LocText.translate(String(prompt.get("name", "")), LocText.INPUT_CONTEXT)


static func accessible_name(prompt: Dictionary) -> String:
	# Tooltip / accessibility text: the descriptive name when the prompt has
	# one ("Menu button"), otherwise the sentence name ("Cross", "RT").
	var description := String(prompt.get("description", ""))
	if not description.is_empty():
		return LocText.translate(description, LocText.INPUT_CONTEXT)
	return translate_name(prompt)


static func bracket_text(prompt: Dictionary) -> String:
	# "[A]", "[Cross]", "[LMB]" for plain-text sentences such as toasts.
	# Symbol-only glyphs (PlayStation faces, generic faces, D-pad arrows) use
	# their translated NAME; keyboard/mouse words ("Space") are translated too.
	# Hardware letters such as "A", "RT" or "L2" stay exactly as printed.
	var label := String(prompt.get("label", ""))
	var shape := String(prompt.get("shape", ""))
	if label.is_empty() or not String(prompt.get("symbol", "")).is_empty():
		label = translate_name(prompt)
	elif shape in ["key", "mouse", "unbound"]:
		label = LocText.translate(label, LocText.INPUT_CONTEXT)
	return "[" + label + "]"


static func _prompt(device: String, family: StringName, shape: String, label: String,
		spoken: String, symbol: String, position: String) -> Dictionary:
	return {"device": device, "family": family, "shape": shape, "label": label,
		"name": spoken, "symbol": symbol, "position": position, "description": ""}


static func _int_field(info: Dictionary, key: String) -> int:
	var raw: Variant = info.get(key, 0)
	if raw is int:
		return int(raw)
	if raw is String and String(raw).is_valid_int():
		return String(raw).to_int()
	if raw is String and String(raw).is_valid_hex_number(false):
		return String(raw).hex_to_int()
	return 0


static func _dpad_direction(button: int) -> String:
	match button:
		JOY_BUTTON_DPAD_UP:
			return "north"
		JOY_BUTTON_DPAD_DOWN:
			return "south"
		JOY_BUTTON_DPAD_LEFT:
			return "west"
		JOY_BUTTON_DPAD_RIGHT:
			return "east"
	return ""


static func _axis_direction(axis: int, axis_sign: int) -> String:
	if axis == JOY_AXIS_LEFT_X or axis == JOY_AXIS_RIGHT_X:
		return "east" if axis_sign > 0 else "west"
	return "south" if axis_sign > 0 else "north"
