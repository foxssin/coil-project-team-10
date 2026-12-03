class_name InputSettings
extends RefCounted

# ---------------------------------------------------------------------------
# InputSettings: plain, validated player input preferences (prompt family,
# menu confirm button, rumble, advanced stick tuning and custom bindings).
#
# OWNERSHIP
# GameInput (scripts/input/input_service.gd) owns ONE live instance and is
# the only writer of user://input_settings.cfg. Menus edit values through
# GameInput so bindings are re-applied in one place. Nothing here touches the
# InputMap, a node or the disk except load_from()/save_to().
#
# FILE FORMAT (ConfigFile, separate from audio, language and run data)
#   [meta]     version = 2
#   [input]    prompt_family, confirm_button,
#              rumble_enabled (bool), rumble_intensity ("low" | "medium" |
#              "high" | "maximum"),
#              move_deadzone, aim_deadzone, aim_response   (advanced values;
#              validated and kept, but not shown in the Controls menu)
#   [bindings] <action>_key = {"type": "key"|"mouse", ...}
#              <action>_pad = {"type": "button"|"axis", ...}
# Every value is type- and range-checked on load. A missing, malformed or
# newer-version file keeps the defaults; a single bad entry only resets that
# entry. A binding that duplicates another action's binding in the same slot
# is dropped (that action keeps its default) so no file can leave two
# gameplay actions on one key or an action unreachable.
#
# RUMBLE
# Two independent values: an on/off switch and a remembered intensity level.
# Turning rumble off never forgets the level, so turning it on again restores
# the previous choice. The effective strength sent to the controller is
# RUMBLE_FACTORS[level] while enabled and 0 while disabled. Players only ever
# see the level NAMES, never the numeric factors.
#
# MIGRATION FROM VERSION 1
# Version 1 stored one float `rumble` in 0..1 (0 = off), edited by a slider.
#   - a finite value <= 0           -> disabled, level HIGH remembered
#   - a finite value > 0 (clamped)  -> enabled, nearest level
#   - a missing value               -> defaults (enabled, HIGH)
#   - a non-numeric/non-finite value-> defaults, counted as rejected
# Nearest level uses the midpoints between the factors as thresholds:
#   < 0.375 LOW, < 0.625 MEDIUM, < 0.875 HIGH, otherwise MAXIMUM.
# An exact midpoint therefore resolves to the STRONGER level (deterministic
# tie rule). The old default 0.7 becomes HIGH. All other v1 keys (prompts,
# confirm button, advanced values, bindings) keep their meaning. A migrated
# file is rewritten as version 2 the next time the Controls menu closes.
#
# BINDING DESCRIPTORS (device-agnostic; GameInput adds the active device)
#   key    {"type": "key", "physical": <Key>}        physical position (layout
#                                                     independent, like WASD)
#   mouse  {"type": "mouse", "button": <MouseButton>}
#   button {"type": "button", "button": <JoyButton>}
#   axis   {"type": "axis", "axis": <JoyAxis>, "sign": 1 | -1}   (triggers)
# An empty Dictionary means "no custom binding: use the project default".
# ---------------------------------------------------------------------------

const VERSION := 2
const LEGACY_VERSION := 1

# Prompt families. AUTO derives the family from the active controller.
const FAMILY_AUTO := &"auto"
const FAMILY_XBOX := &"xbox"
const FAMILY_PLAYSTATION := &"playstation"
const FAMILY_NINTENDO := &"nintendo"
const FAMILY_STEAM := &"steam"
const FAMILY_GENERIC := &"generic"
const FAMILIES: Array[StringName] = [FAMILY_AUTO, FAMILY_XBOX, FAMILY_PLAYSTATION,
	FAMILY_NINTENDO, FAMILY_STEAM, FAMILY_GENERIC]

# Which PHYSICAL face button confirms in menus. SOUTH is Godot's default
# (Xbox A, PlayStation Cross, Nintendo B). EAST swaps confirm/back (Nintendo
# A, PlayStation Circle) for players used to that convention.
const CONFIRM_SOUTH := &"south"
const CONFIRM_EAST := &"east"

# Rumble intensity levels (see RUMBLE). The numeric enum values are the
# indices into RUMBLE_LEVEL_IDS / RUMBLE_FACTORS; the file stores the IDs.
enum RumbleLevel { LOW, MEDIUM, HIGH, MAXIMUM }
const RUMBLE_LEVEL_IDS: Array[StringName] = [&"low", &"medium", &"high", &"maximum"]
const RUMBLE_FACTORS: Array[float] = [0.25, 0.5, 0.75, 1.0]
const DEFAULT_RUMBLE_ENABLED := true
const DEFAULT_RUMBLE_LEVEL := RumbleLevel.HIGH

# Advanced stick tuning (no menu). Deadzones are RADIAL (whole stick).
const DEFAULT_MOVE_DEADZONE := 0.2
const DEFAULT_AIM_DEADZONE := 0.25
# 0 = instant aim, 1 = heavily smoothed turning (see Player stick aim).
const DEFAULT_AIM_RESPONSE := 0.0
const MIN_DEADZONE := 0.05
const MAX_DEADZONE := 0.9

# Gameplay actions whose bindings the Controls menu may change. Movement keys
# are rebindable on the keyboard; the sticks stay fixed (left = move,
# right = aim). Pause (Esc/Start) and all ui_* menu actions are NEVER
# rebindable, so a broken binding can never lock the player out of menus.
const KEY_REBINDABLE: Array[StringName] = [&"move_forward", &"move_back", &"move_left",
	&"move_right", &"shoot", &"dash", &"interact"]
const PAD_REBINDABLE: Array[StringName] = [&"shoot", &"dash", &"interact"]
const SLOT_KEY := &"key"
const SLOT_PAD := &"pad"

var prompt_family: StringName = FAMILY_AUTO
var move_deadzone: float = DEFAULT_MOVE_DEADZONE
var aim_deadzone: float = DEFAULT_AIM_DEADZONE
var aim_response: float = DEFAULT_AIM_RESPONSE
var rumble_enabled: bool = DEFAULT_RUMBLE_ENABLED
var rumble_level: int = DEFAULT_RUMBLE_LEVEL
var confirm_button: StringName = CONFIRM_SOUTH
# action -> descriptor (see BINDING DESCRIPTORS); absent = project default.
var key_bindings: Dictionary = {}
var pad_bindings: Dictionary = {}
# Entries rejected while loading (diagnostics for tests and logs).
var rejected_entries: int = 0
# Version of the file read by the last successful load_from() (0 = none).
var loaded_version: int = 0

# Legacy single-value view of rumble (version 1 API): reading returns the
# effective strength; writing maps a 0..1 strength onto the switch and the
# nearest level (see MIGRATION FROM VERSION 1).
var rumble: float:
	get:
		return rumble_strength()
	set(value):
		apply_legacy_strength(value)


func duplicate_settings() -> InputSettings:
	var copy := InputSettings.new()
	copy.prompt_family = prompt_family
	copy.move_deadzone = move_deadzone
	copy.aim_deadzone = aim_deadzone
	copy.aim_response = aim_response
	copy.rumble_enabled = rumble_enabled
	copy.rumble_level = rumble_level
	copy.confirm_button = confirm_button
	copy.key_bindings = key_bindings.duplicate(true)
	copy.pad_bindings = pad_bindings.duplicate(true)
	return copy


func reset_to_defaults() -> void:
	prompt_family = FAMILY_AUTO
	move_deadzone = DEFAULT_MOVE_DEADZONE
	aim_deadzone = DEFAULT_AIM_DEADZONE
	aim_response = DEFAULT_AIM_RESPONSE
	rumble_enabled = DEFAULT_RUMBLE_ENABLED
	rumble_level = DEFAULT_RUMBLE_LEVEL
	confirm_button = CONFIRM_SOUTH
	key_bindings.clear()
	pad_bindings.clear()


# ----------------------------------------------------------------- rumble --

func rumble_strength() -> float:
	# The factor applied to every vibration request (0 when disabled).
	return rumble_factor(rumble_level) if rumble_enabled else 0.0


func get_rumble_level_id() -> StringName:
	return RUMBLE_LEVEL_IDS[clampi(rumble_level, 0, RUMBLE_LEVEL_IDS.size() - 1)]


func apply_legacy_strength(value: float) -> bool:
	# Maps a version 1 strength. Returns false (and changes nothing) for a
	# non-finite value. Disabling keeps the remembered level.
	if not is_finite(value):
		return false
	var clamped := clampf(value, 0.0, 1.0)
	if clamped <= 0.0:
		rumble_enabled = false
	else:
		rumble_enabled = true
		rumble_level = level_for_strength(clamped)
	return true


static func is_valid_rumble_level(level: int) -> bool:
	return level >= 0 and level < RUMBLE_FACTORS.size()


static func rumble_factor(level: int) -> float:
	return RUMBLE_FACTORS[clampi(level, 0, RUMBLE_FACTORS.size() - 1)]


static func level_for_strength(value: float) -> int:
	# Nearest level for a positive strength; exact midpoints go UP.
	if value < 0.375:
		return RumbleLevel.LOW
	if value < 0.625:
		return RumbleLevel.MEDIUM
	if value < 0.875:
		return RumbleLevel.HIGH
	return RumbleLevel.MAXIMUM


static func level_from_id(id: Variant) -> int:
	# -1 for anything that is not exactly one of RUMBLE_LEVEL_IDS.
	if not (id is String or id is StringName):
		return -1
	return RUMBLE_LEVEL_IDS.find(StringName(id))


# ------------------------------------------------------------- validation --

static func clamp_deadzone(value: float) -> float:
	return clampf(value, MIN_DEADZONE, MAX_DEADZONE) if is_finite(value) else DEFAULT_MOVE_DEADZONE


static func is_valid_binding(slot: StringName, descriptor: Variant) -> bool:
	# Structural check plus the reserved-input policy (see input_service.gd
	# RESERVED INPUTS). Used for loading AND for live rebinding.
	if not (descriptor is Dictionary):
		return false
	var data: Dictionary = descriptor
	var kind := String(data.get("type", ""))
	if slot == SLOT_KEY:
		if kind == "key":
			var physical: Variant = data.get("physical", 0)
			return physical is int and int(physical) > 0 and int(physical) != KEY_ESCAPE \
				and int(physical) < 0x7FFFFFFF
		if kind == "mouse":
			var mouse: Variant = data.get("button", 0)
			return mouse is int and int(mouse) >= MOUSE_BUTTON_LEFT and int(mouse) <= MOUSE_BUTTON_XBUTTON2 \
				and int(mouse) != MOUSE_BUTTON_WHEEL_UP and int(mouse) != MOUSE_BUTTON_WHEEL_DOWN \
				and int(mouse) != MOUSE_BUTTON_WHEEL_LEFT and int(mouse) != MOUSE_BUTTON_WHEEL_RIGHT
		return false
	if slot == SLOT_PAD:
		if kind == "button":
			var button: Variant = data.get("button", -1)
			return button is int and is_bindable_pad_button(int(button))
		if kind == "axis":
			var axis: Variant = data.get("axis", -1)
			var sign_value: Variant = data.get("sign", 0)
			return axis is int and (int(axis) == JOY_AXIS_TRIGGER_LEFT or int(axis) == JOY_AXIS_TRIGGER_RIGHT) \
				and sign_value is int and int(sign_value) == 1
		return false
	return false


static func is_bindable_pad_button(button: int) -> bool:
	# Start (pause), Guide (owned by the OS/Steam overlay), the D-pad (menu
	# navigation and movement fallback) stay reserved.
	if button < 0 or button >= JOY_BUTTON_SDL_MAX:
		return false
	return button not in [JOY_BUTTON_START, JOY_BUTTON_GUIDE, JOY_BUTTON_DPAD_UP,
		JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT]


static func same_binding(a: Dictionary, b: Dictionary) -> bool:
	if a.is_empty() or b.is_empty():
		return false
	var kind := String(a.get("type", ""))
	if kind != String(b.get("type", "")):
		return false
	match kind:
		"key":
			return int(a.get("physical", 0)) == int(b.get("physical", 0))
		"mouse", "button":
			return int(a.get("button", -1)) == int(b.get("button", -1))
		"axis":
			return int(a.get("axis", -1)) == int(b.get("axis", -1)) and int(a.get("sign", 0)) == int(b.get("sign", 0))
	return false


static func sanitize_binding(descriptor: Dictionary) -> Dictionary:
	# Keep only the known fields with integer values (drops extra keys).
	var kind := String(descriptor.get("type", ""))
	match kind:
		"key":
			return {"type": "key", "physical": int(descriptor.get("physical", 0))}
		"mouse":
			return {"type": "mouse", "button": int(descriptor.get("button", 0))}
		"button":
			return {"type": "button", "button": int(descriptor.get("button", -1))}
		"axis":
			return {"type": "axis", "axis": int(descriptor.get("axis", -1)), "sign": 1}
	return {}


# ------------------------------------------------------------ persistence --

func load_from(path: String) -> bool:
	# Returns true when a compatible file was read (even with some entries
	# rejected). Defaults stay in place for anything missing or invalid.
	reset_to_defaults()
	rejected_entries = 0
	loaded_version = 0
	var config := ConfigFile.new()
	if config.load(path) != OK:
		return false
	var version: Variant = config.get_value("meta", "version", 0)
	if not (version is int) or int(version) < LEGACY_VERSION or int(version) > VERSION:
		# Unknown (for example a newer build's) format: keep every default.
		rejected_entries += 1
		return false
	loaded_version = int(version)
	var family: Variant = config.get_value("input", "prompt_family", String(FAMILY_AUTO))
	if family is String and FAMILIES.has(StringName(family)):
		prompt_family = StringName(family)
	else:
		rejected_entries += 1
	move_deadzone = _read_float(config, "move_deadzone", DEFAULT_MOVE_DEADZONE, MIN_DEADZONE, MAX_DEADZONE)
	aim_deadzone = _read_float(config, "aim_deadzone", DEFAULT_AIM_DEADZONE, MIN_DEADZONE, MAX_DEADZONE)
	aim_response = _read_float(config, "aim_response", DEFAULT_AIM_RESPONSE, 0.0, 1.0)
	if loaded_version == LEGACY_VERSION:
		_load_legacy_rumble(config)
	else:
		_load_rumble(config)
	var confirm: Variant = config.get_value("input", "confirm_button", String(CONFIRM_SOUTH))
	if confirm is String and (StringName(confirm) == CONFIRM_SOUTH or StringName(confirm) == CONFIRM_EAST):
		confirm_button = StringName(confirm)
	else:
		rejected_entries += 1
	_load_slot(config, SLOT_KEY, KEY_REBINDABLE, key_bindings)
	_load_slot(config, SLOT_PAD, PAD_REBINDABLE, pad_bindings)
	return true


func save_to(path: String) -> Error:
	# Always writes the current VERSION; the legacy `rumble` key is not kept.
	var config := ConfigFile.new()
	config.set_value("meta", "version", VERSION)
	config.set_value("input", "prompt_family", String(prompt_family))
	config.set_value("input", "confirm_button", String(confirm_button))
	config.set_value("input", "rumble_enabled", rumble_enabled)
	config.set_value("input", "rumble_intensity", String(get_rumble_level_id()))
	config.set_value("input", "move_deadzone", move_deadzone)
	config.set_value("input", "aim_deadzone", aim_deadzone)
	config.set_value("input", "aim_response", aim_response)
	for action: StringName in key_bindings:
		config.set_value("bindings", "%s_key" % action, key_bindings[action])
	for action: StringName in pad_bindings:
		config.set_value("bindings", "%s_pad" % action, pad_bindings[action])
	return config.save(path)


func _load_rumble(config: ConfigFile) -> void:
	# Version 2: the switch and the level are validated independently.
	if config.has_section_key("input", "rumble_enabled"):
		var enabled: Variant = config.get_value("input", "rumble_enabled")
		if enabled is bool:
			rumble_enabled = bool(enabled)
		else:
			rejected_entries += 1
	if config.has_section_key("input", "rumble_intensity"):
		var level := level_from_id(config.get_value("input", "rumble_intensity"))
		if level >= 0:
			rumble_level = level
		else:
			rejected_entries += 1


func _load_legacy_rumble(config: ConfigFile) -> void:
	# Version 1 (see MIGRATION FROM VERSION 1).
	if not config.has_section_key("input", "rumble"):
		return
	var raw: Variant = config.get_value("input", "rumble")
	if not ((raw is float or raw is int) and apply_legacy_strength(float(raw))):
		rejected_entries += 1


func _read_float(config: ConfigFile, key: String, fallback: float, low: float, high: float) -> float:
	var raw: Variant = config.get_value("input", key, fallback)
	if (raw is float or raw is int) and is_finite(float(raw)):
		return clampf(float(raw), low, high)
	rejected_entries += 1
	return fallback


func _load_slot(config: ConfigFile, slot: StringName, actions: Array[StringName], target: Dictionary) -> void:
	for action in actions:
		var key := "%s_%s" % [action, slot]
		if not config.has_section_key("bindings", key):
			continue
		var raw: Variant = config.get_value("bindings", key, {})
		if not is_valid_binding(slot, raw):
			rejected_entries += 1
			continue
		var clean := sanitize_binding(raw)
		var duplicate_found := false
		for other: StringName in target:
			if same_binding(target[other], clean):
				duplicate_found = true
				break
		if duplicate_found:
			rejected_entries += 1
			continue
		target[action] = clean
