extends Node

# ---------------------------------------------------------------------------
# GameInput (autoload, see project.godot): the narrowly scoped owner of
# PLAYER INPUT PRESENTATION AND PREFERENCES. It owns:
#   1. the DEVICE-MODE state machine (keyboard/mouse vs controller) that
#      decides which button prompts are shown and which pad is "active";
#   2. the runtime InputMap: project-defined events + the player's custom
#      bindings, with every joypad event scoped to the ACTIVE controller;
#   3. held-input SUPPRESSION after menus close (no accidental shot/dash);
#   4. input settings persistence (user://input_settings.cfg, InputSettings);
#   5. prompt data for glyphs/sentences, and optional rumble.
# It owns NO gameplay flow: Arena keeps its Flow FSM and decides what a lost
# controller means for a run (see Arena "CONTROLLER DISCONNECT").
#
# DEVICE-MODE STATE MACHINE (MODE_TRANSITIONS, changed only by _set_mode)
#   KEYBOARD_MOUSE  -> CONTROLLER        meaningful pad input (button press,
#                                        stick/trigger beyond PAD_ACTIVATION)
#   CONTROLLER      -> KEYBOARD_MOUSE    key press, mouse click, or a long
#                                        mouse movement with no pad input in
#                                        the last PAD_GRACE_MSEC
#   CONTROLLER      -> CONTROLLER_LOST   the ACTIVE pad disconnected
#   CONTROLLER_LOST -> CONTROLLER        any pad input or a pad (re)connects
#   CONTROLLER_LOST -> KEYBOARD_MOUSE    key press / mouse click / movement
# Switching between two pads while in CONTROLLER is not a mode change: the
# new pad simply becomes active (see ONE ACTIVE CONTROLLER). Analog noise
# below PAD_ACTIVATION never changes anything, so drift cannot flicker.
#
# ONE ACTIVE CONTROLLER
# In CONTROLLER mode every joypad event in the InputMap (gameplay AND the
# built-in ui_* menu actions) carries the active pad's device ID, so a second
# connected controller cannot move, fire or double-press a menu button. Its
# first meaningful press makes IT the active pad; that single press is
# consumed (Godot's polled action state never saw it), so the switch can
# never half-trigger a button. In KEYBOARD_MOUSE / CONTROLLER_LOST the pad
# events listen to all devices, so whichever pad is picked up works at once.
# Keyboard and mouse bindings are never removed: they always work.
#
# AIM SOURCE (separate from prompts)
# The last meaningful AIMING input decides how the Player aims: mouse motion
# beyond MOUSE_AIM_PIXELS -> MOUSE (camera ray, unchanged); right stick
# beyond the aim deadzone -> STICK. Attack buttons never change it, so a
# Steam trackpad acting as a mouse plus a trigger to fire keeps mouse aim.
# Entering KEYBOARD_MOUSE resets the latch to the mouse; entering CONTROLLER
# resets it to the stick unless the mouse aimed in the last
# MIXED_AIM_GRACE_MSEC, so a pad-only player aims with the stick without ever
# touching the mouse. See Player "CONTROLLER AIM".
#
# HELD-INPUT SUPPRESSION ("arming")
# suppress_held_gameplay_actions() marks shoot/dash/interact that are still
# HELD; gameplay queries (gameplay_pressed/just_pressed) ignore them until
# each is released once. Arena calls it whenever the run returns to PLAYING
# from any menu, so the button that closed a modal cannot fire, dash or
# reopen a site. Menus keep their own arming delay for the opposite case.
#
# RESERVED INPUTS (never rebindable; guarantee an exit from every screen)
#   Escape and pad Start (pause/back), ui_* menu navigation (arrows, Enter,
#   Space, D-pad, left stick, face buttons), both sticks, the Guide button.
# ---------------------------------------------------------------------------

signal device_mode_changed(mode: int)
signal prompts_changed
signal active_controller_lost(device: int)
signal active_controller_restored(device: int)
signal settings_changed
signal aim_source_changed(source: int)

enum DeviceMode { KEYBOARD_MOUSE, CONTROLLER, CONTROLLER_LOST }
const MODE_TRANSITIONS := {
	DeviceMode.KEYBOARD_MOUSE: [DeviceMode.CONTROLLER],
	DeviceMode.CONTROLLER: [DeviceMode.KEYBOARD_MOUSE, DeviceMode.CONTROLLER_LOST],
	DeviceMode.CONTROLLER_LOST: [DeviceMode.CONTROLLER, DeviceMode.KEYBOARD_MOUSE],
}
enum AimSource { MOUSE, STICK }

const SETTINGS_PATH := "user://input_settings.cfg"
const GAMEPLAY_ACTIONS: Array[StringName] = [&"shoot", &"dash", &"interact"]
const MOVE_ACTIONS: Array[StringName] = [&"move_left", &"move_right", &"move_forward", &"move_back"]
const AIM_ACTIONS: Array[StringName] = [&"aim_left", &"aim_right", &"aim_up", &"aim_down"]
const PAUSE_ACTION := &"pause"
# Pseudo actions understood by get_action_prompt().
const PROMPT_MOVE := &"move"
const PROMPT_AIM := &"aim"
const PROMPT_NAVIGATE := &"navigate"
const PROMPT_CONFIRM := &"menu_confirm"
const PROMPT_BACK := &"menu_back"
# Thresholds (see the header).
const PAD_ACTIVATION := 0.5
const AIM_ACTIVATION_MIN := 0.35
const MOUSE_AIM_PIXELS := 24.0
const MOUSE_MODE_PIXELS := 48.0
const MOUSE_WINDOW_MSEC := 250
const PAD_GRACE_MSEC := 600
# Mouse aim within this window survives a switch to controller prompts.
const MIXED_AIM_GRACE_MSEC := 1500
const HISTORY_LIMIT := 64

# Fallback events for actions a hand-edited project.godot might lack. The
# shipped project defines all of them; this only prevents a hard failure.
const FALLBACK_ACTIONS := {
	&"aim_left": [{"type": "axis", "axis": JOY_AXIS_RIGHT_X, "sign": -1}],
	&"aim_right": [{"type": "axis", "axis": JOY_AXIS_RIGHT_X, "sign": 1}],
	&"aim_up": [{"type": "axis", "axis": JOY_AXIS_RIGHT_Y, "sign": -1}],
	&"aim_down": [{"type": "axis", "axis": JOY_AXIS_RIGHT_Y, "sign": 1}],
	&"interact": [{"type": "key", "physical": KEY_E}, {"type": "button", "button": JOY_BUTTON_A}],
	&"pause": [{"type": "key", "physical": KEY_ESCAPE}, {"type": "button", "button": JOY_BUTTON_START}],
}

var settings := InputSettings.new()
var device_mode: DeviceMode = DeviceMode.KEYBOARD_MOUSE
var active_device: int = -1
var mode_history: Array[int] = [DeviceMode.KEYBOARD_MOUSE]
var rejected_mode_transitions: int = 0
# Diagnostics for validation harnesses (never read by gameplay).
var input_map_rebuilds: int = 0
var device_switches: int = 0
var consumed_switch_events: int = 0
var suppressions: int = 0
var rumble_requests: int = 0
var rumble_stops: int = 0
var last_rumble_strength: float = 0.0
var save_count: int = 0
# Every save_settings() call, including calls refused by a debug lease.
var save_requests: int = 0
var settings_loaded := false

var _project_events: Dictionary = {}    # action -> Array of InputEvent copies
var _suppressed: Dictionary = {}        # action -> true while held since suppress
var _family_cache: Dictionary = {}      # device -> family StringName
var _aim_explicit := false
var _aim_source: AimSource = AimSource.MOUSE
var _last_emitted_aim: int = -1
var _mouse_accum: float = 0.0
var _mouse_window_start: int = 0
var _last_pad_msec: int = -100000
var _last_mouse_aim_msec: int = -100000
var _debug_leases: int = 0
var _lease_snapshot: InputSettings = null


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_ensure_actions()
	_capture_project_events()
	settings_loaded = settings.load_from(SETTINGS_PATH)
	_resolve_binding_conflicts()
	_rebuild_input_map()
	Input.joy_connection_changed.connect(notify_joy_connection)


func _exit_tree() -> void:
	if Input.joy_connection_changed.is_connected(notify_joy_connection):
		Input.joy_connection_changed.disconnect(notify_joy_connection)
	stop_rumble()


# =================================================== device-mode machine ==

func _set_mode(next: DeviceMode) -> bool:
	# THE single transition boundary (see DEVICE-MODE STATE MACHINE).
	if next == device_mode:
		return true
	if not (MODE_TRANSITIONS[device_mode] as Array).has(next):
		rejected_mode_transitions += 1
		return false
	var previous := device_mode
	device_mode = next
	mode_history.append(next)
	if mode_history.size() > HISTORY_LIMIT:
		mode_history.remove_at(0)
	_enter_mode(next, previous)
	return true


func _enter_mode(mode: DeviceMode, previous: DeviceMode) -> void:
	match mode:
		DeviceMode.KEYBOARD_MOUSE:
			if previous == DeviceMode.CONTROLLER:
				stop_rumble()
			active_device = -1
			# Keyboard/mouse always aims with the mouse.
			_aim_explicit = false
		DeviceMode.CONTROLLER_LOST:
			active_device = -1
			_aim_explicit = false
		DeviceMode.CONTROLLER:
			# A controller starts with stick aim, UNLESS the mouse aimed very
			# recently (mixed use, e.g. a Steam trackpad acting as a mouse while
			# a trigger fires): then mouse aim stays until the right stick moves.
			if Time.get_ticks_msec() - _last_mouse_aim_msec > MIXED_AIM_GRACE_MSEC:
				_aim_explicit = false
	_rebuild_input_map()
	device_mode_changed.emit(mode)
	prompts_changed.emit()


func is_controller_mode() -> bool:
	return device_mode == DeviceMode.CONTROLLER


func is_controller_lost() -> bool:
	return device_mode == DeviceMode.CONTROLLER_LOST


func get_mode_name() -> String:
	return String(DeviceMode.keys()[device_mode])


# ------------------------------------------------------------- raw input --

func _input(event: InputEvent) -> void:
	observe_input(event)


func observe_input(event: InputEvent) -> void:
	# _input runs BEFORE GUI handling and _unhandled_input, so the mode and
	# InputMap are already correct when menus and gameplay see this event.
	# An overlay that consumes raw input earlier in tree dispatch must call
	# this boundary first: consumed events never reach this autoload's _input.
	if event is InputEventJoypadButton:
		var button := event as InputEventJoypadButton
		if button.pressed:
			_on_pad_activity(button.device)
	elif event is InputEventJoypadMotion:
		var motion := event as InputEventJoypadMotion
		if absf(motion.axis_value) >= PAD_ACTIVATION:
			_on_pad_activity(motion.device)
	elif event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and not key.echo:
			_on_keyboard_mouse_activity()
	elif event is InputEventMouseButton:
		var click := event as InputEventMouseButton
		if click.pressed:
			_on_keyboard_mouse_activity()
			_set_aim_explicit(AimSource.MOUSE)
	elif event is InputEventMouseMotion:
		_on_mouse_motion((event as InputEventMouseMotion).screen_relative.length())


func _on_pad_activity(device: int) -> void:
	_last_pad_msec = Time.get_ticks_msec()
	match device_mode:
		DeviceMode.KEYBOARD_MOUSE, DeviceMode.CONTROLLER_LOST:
			var was_lost := device_mode == DeviceMode.CONTROLLER_LOST
			# All-device bindings already accepted this event; keep it.
			active_device = device
			_set_mode(DeviceMode.CONTROLLER)
			if was_lost:
				active_controller_restored.emit(device)
		DeviceMode.CONTROLLER:
			if device != active_device:
				active_device = device
				device_switches += 1
				_rebuild_input_map()
				prompts_changed.emit()
				# See ONE ACTIVE CONTROLLER: never let this press half-act.
				consumed_switch_events += 1
				var viewport := get_viewport()
				if viewport != null:
					viewport.set_input_as_handled()


func _on_keyboard_mouse_activity() -> void:
	if device_mode != DeviceMode.KEYBOARD_MOUSE:
		_set_mode(DeviceMode.KEYBOARD_MOUSE)


func _on_mouse_motion(distance: float) -> void:
	if not is_finite(distance) or distance <= 0.0:
		return
	var now := Time.get_ticks_msec()
	if now - _mouse_window_start > MOUSE_WINDOW_MSEC:
		_mouse_window_start = now
		_mouse_accum = 0.0
	_mouse_accum += distance
	if _mouse_accum >= MOUSE_AIM_PIXELS:
		_set_aim_explicit(AimSource.MOUSE)
	if _mouse_accum >= MOUSE_MODE_PIXELS and device_mode != DeviceMode.KEYBOARD_MOUSE \
			and now - _last_pad_msec > PAD_GRACE_MSEC:
		_set_mode(DeviceMode.KEYBOARD_MOUSE)


func notify_joy_connection(device: int, connected: bool) -> void:
	# Connected to Input.joy_connection_changed; validation may call it too.
	_family_cache.erase(device)
	if connected:
		if device_mode == DeviceMode.CONTROLLER_LOST:
			active_device = device
			_set_mode(DeviceMode.CONTROLLER)
			active_controller_restored.emit(device)
		prompts_changed.emit()
		return
	if device == active_device and device_mode == DeviceMode.CONTROLLER:
		_set_mode(DeviceMode.CONTROLLER_LOST)
		active_controller_lost.emit(device)
	prompts_changed.emit()


func _process(_delta: float) -> void:
	# Always-processing: release detection works while the tree is paused.
	for action: StringName in _suppressed.keys():
		if not Input.is_action_pressed(action):
			_suppressed.erase(action)
	if device_mode == DeviceMode.CONTROLLER:
		# get_aim_vector() is already rescaled past the aim deadzone (0..1), so
		# this needs a deliberate push, never resting drift.
		var stick := get_aim_vector()
		if stick.length() >= AIM_ACTIVATION_MIN:
			_set_aim_explicit(AimSource.STICK)
	var source := get_aim_source()
	if source != _last_emitted_aim:
		_last_emitted_aim = source
		aim_source_changed.emit(source)


# ================================================================== aim ==

func _set_aim_explicit(source: AimSource) -> void:
	_aim_explicit = true
	_aim_source = source
	if source == AimSource.MOUSE:
		_last_mouse_aim_msec = Time.get_ticks_msec()


func get_aim_source() -> AimSource:
	if _aim_explicit:
		return _aim_source
	return AimSource.STICK if device_mode == DeviceMode.CONTROLLER else AimSource.MOUSE


func is_stick_aim() -> bool:
	return get_aim_source() == AimSource.STICK


func get_move_vector() -> Vector2:
	# Radial deadzone from the settings; keyboard keys report full strength,
	# so WASD/arrow movement is unaffected by the stick deadzone.
	return Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_back",
		settings.move_deadzone)


func get_aim_vector() -> Vector2:
	# Screen-space right-stick direction (y down), radial aim deadzone.
	if not InputMap.has_action(&"aim_left"):
		return Vector2.ZERO
	return Input.get_vector(&"aim_left", &"aim_right", &"aim_up", &"aim_down", settings.aim_deadzone)


# ================================================== gameplay input gates ==

func gameplay_pressed(action: StringName) -> bool:
	return InputMap.has_action(action) and not _suppressed.has(action) and Input.is_action_pressed(action)


func gameplay_just_pressed(action: StringName) -> bool:
	return InputMap.has_action(action) and not _suppressed.has(action) and Input.is_action_just_pressed(action)


func suppress_held_gameplay_actions() -> void:
	# See HELD-INPUT SUPPRESSION. Safe to call repeatedly.
	for action in GAMEPLAY_ACTIONS:
		if InputMap.has_action(action) and Input.is_action_pressed(action):
			_suppressed[action] = true
			suppressions += 1


func is_suppressed(action: StringName) -> bool:
	return _suppressed.has(action)


func is_confirm_or_attack_held() -> bool:
	# Menus use this on opening: nothing is accepted until it was released.
	if Input.is_action_pressed(&"ui_accept") or Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		return true
	for action in GAMEPLAY_ACTIONS:
		if InputMap.has_action(action) and Input.is_action_pressed(action):
			return true
	return false


# =============================================================== rumble ==

func rumble(weak: float, strong: float, duration: float) -> void:
	# Optional feedback, scaled by the player's intensity level; nothing is
	# sent while rumble is disabled. Only the active pad rumbles;
	# keyboard/mouse play never sends vibration.
	var strength := get_rumble_strength()
	if device_mode != DeviceMode.CONTROLLER or active_device < 0 or strength <= 0.0:
		return
	if not is_finite(weak) or not is_finite(strong) or not is_finite(duration):
		return
	rumble_requests += 1
	last_rumble_strength = strength
	Input.start_joy_vibration(active_device, clampf(weak * strength, 0.0, 1.0),
		clampf(strong * strength, 0.0, 1.0), clampf(duration, 0.0, 2.0))


func stop_rumble() -> void:
	rumble_stops += 1
	for device in Input.get_connected_joypads():
		Input.stop_joy_vibration(device)


func get_rumble_strength() -> float:
	# 0 while disabled, otherwise the factor of the remembered level.
	return settings.rumble_strength()


# ============================================================== prompts ==

func get_prompt_family() -> StringName:
	if settings.prompt_family != InputSettings.FAMILY_AUTO:
		return settings.prompt_family
	var device := active_device
	if device < 0:
		var connected := Input.get_connected_joypads()
		if not connected.is_empty():
			device = connected[0]
	if device < 0:
		return InputSettings.FAMILY_GENERIC
	if not _family_cache.has(device):
		_family_cache[device] = PromptCatalog.detect_family(Input.get_joy_name(device), Input.get_joy_info(device))
	return StringName(_family_cache[device])


func uses_pad_prompts() -> bool:
	return device_mode == DeviceMode.CONTROLLER


func get_action_prompt(action: StringName, force_pad: int = -1) -> Dictionary:
	# Prompt data for an action from its CURRENT InputMap events (custom
	# bindings included). force_pad: -1 follows the device mode, 0 forces
	# keyboard/mouse, 1 forces controller (used by the Controls menu).
	var pad := uses_pad_prompts() if force_pad < 0 else force_pad == 1
	var family := get_prompt_family()
	match action:
		PROMPT_MOVE:
			if pad:
				return PromptCatalog.stick_prompt(family, false)
			return _keyboard_move_prompt()
		PROMPT_AIM:
			if pad:
				return PromptCatalog.stick_prompt(family, true)
			return PromptCatalog.composite_prompt("Mouse", "Mouse", "mouse", "mouse")
		PROMPT_NAVIGATE:
			if pad:
				return PromptCatalog.dpad_prompt(family)
			return PromptCatalog.composite_prompt("Arrows", "Arrow keys", "keyboard", "key")
		PROMPT_CONFIRM:
			return get_action_prompt(&"ui_accept", 1 if pad else 0)
		PROMPT_BACK:
			return get_action_prompt(&"ui_cancel", 1 if pad else 0)
	if not InputMap.has_action(action):
		return PromptCatalog.unbound_prompt()
	var fallback := {}
	for event in InputMap.action_get_events(action):
		var prompt := _event_prompt(event, family)
		if prompt.is_empty():
			continue
		var is_pad_prompt := String(prompt.get("device", "")) == "pad"
		if is_pad_prompt == pad:
			return prompt
		if fallback.is_empty():
			fallback = prompt
	return fallback if not fallback.is_empty() else PromptCatalog.unbound_prompt()


func prompt_text(action: StringName) -> String:
	# Bracketed sentence form, e.g. "[RT]", "[Cross]", "[Space]".
	return PromptCatalog.bracket_text(get_action_prompt(action))


func get_binding_prompt(slot: StringName, action: StringName) -> Dictionary:
	# The effective binding of one rebindable slot (Controls menu).
	var descriptor := effective_binding(slot, action)
	if descriptor.is_empty():
		return PromptCatalog.unbound_prompt()
	return _event_prompt(event_from_descriptor(descriptor), get_prompt_family())


func _event_prompt(event: InputEvent, family: StringName) -> Dictionary:
	if event is InputEventKey:
		var key := event as InputEventKey
		if key.physical_keycode != KEY_NONE:
			return PromptCatalog.key_prompt(int(key.physical_keycode))
		var logical := PromptCatalog.key_prompt(int(key.keycode))
		# Logical keycodes (built-in ui_* actions) are not layout-remapped.
		logical["label"] = OS.get_keycode_string(key.keycode)
		logical["name"] = logical["label"]
		return logical
	if event is InputEventMouseButton:
		return PromptCatalog.mouse_prompt(int((event as InputEventMouseButton).button_index))
	if event is InputEventJoypadButton:
		return PromptCatalog.pad_button_prompt(family, int((event as InputEventJoypadButton).button_index))
	if event is InputEventJoypadMotion:
		var motion := event as InputEventJoypadMotion
		return PromptCatalog.pad_axis_prompt(family, int(motion.axis), 1 if motion.axis_value > 0.0 else -1)
	return {}


func _keyboard_move_prompt() -> Dictionary:
	# "WASD" from the four CURRENT keyboard movement bindings (forward, left,
	# back, right), so a rebinding or an AZERTY layout shows real keys.
	var labels := PackedStringArray()
	for action: StringName in [&"move_forward", &"move_left", &"move_back", &"move_right"]:
		var prompt := get_binding_prompt(InputSettings.SLOT_KEY, action)
		labels.append(String(prompt.get("label", "?")))
	var compact := true
	for label in labels:
		if label.length() != 1:
			compact = false
	var text := "".join(labels) if compact else "/".join(labels)
	return PromptCatalog.composite_prompt(text, "/".join(labels), "keyboard", "key")


# ============================================================= bindings ==

func default_binding(slot: StringName, action: StringName) -> Dictionary:
	# The FIRST keyboard/mouse (slot key) or joypad (slot pad) event of the
	# action in project.godot is its default, rebindable slot. Any further
	# events (arrow keys, D-pad) are fixed fallbacks that always remain.
	for event: InputEvent in _project_events.get(action, []):
		if slot == InputSettings.SLOT_KEY and (event is InputEventKey or event is InputEventMouseButton):
			return descriptor_from_event(event)
		if slot == InputSettings.SLOT_PAD and (event is InputEventJoypadButton or event is InputEventJoypadMotion):
			return descriptor_from_event(event)
	return {}


func effective_binding(slot: StringName, action: StringName) -> Dictionary:
	var table := settings.key_bindings if slot == InputSettings.SLOT_KEY else settings.pad_bindings
	if table.has(action):
		return table[action]
	return default_binding(slot, action)


func rebindable_actions(slot: StringName) -> Array[StringName]:
	return InputSettings.KEY_REBINDABLE if slot == InputSettings.SLOT_KEY else InputSettings.PAD_REBINDABLE


func set_binding(slot: StringName, action: StringName, descriptor: Dictionary) -> bool:
	# Assigns a new binding. If another rebindable action in the same slot
	# already uses it, the two SWAP, so no action is ever left unbound and no
	# input ever drives two gameplay actions. Reserved inputs are refused.
	if not rebindable_actions(slot).has(action) or not InputSettings.is_valid_binding(slot, descriptor):
		return false
	var clean := InputSettings.sanitize_binding(descriptor)
	var previous := effective_binding(slot, action)
	var table := settings.key_bindings if slot == InputSettings.SLOT_KEY else settings.pad_bindings
	for other in rebindable_actions(slot):
		if other == action:
			continue
		if InputSettings.same_binding(effective_binding(slot, other), clean):
			_store_binding(table, slot, other, previous)
	_store_binding(table, slot, action, clean)
	_apply_settings_change()
	return true


func _store_binding(table: Dictionary, slot: StringName, action: StringName, descriptor: Dictionary) -> void:
	# Storing the default explicitly is unnecessary: erase instead, so the
	# file only lists real customizations.
	if InputSettings.same_binding(descriptor, default_binding(slot, action)) or descriptor.is_empty():
		table.erase(action)
	else:
		table[action] = descriptor


func reset_bindings() -> void:
	settings.key_bindings.clear()
	settings.pad_bindings.clear()
	_apply_settings_change()


func _resolve_binding_conflicts() -> void:
	# After loading: drop custom bindings that collide with another action's
	# effective binding (e.g. a file binding Dash to E while Interact keeps E).
	for slot: StringName in [InputSettings.SLOT_KEY, InputSettings.SLOT_PAD]:
		var table := settings.key_bindings if slot == InputSettings.SLOT_KEY else settings.pad_bindings
		var actions := rebindable_actions(slot)
		for action in actions:
			if not table.has(action):
				continue
			for other in actions:
				if other != action and InputSettings.same_binding(effective_binding(slot, other), table[action]):
					table.erase(action)
					settings.rejected_entries += 1
					break


func descriptor_from_event(event: InputEvent) -> Dictionary:
	if event is InputEventKey:
		var key := event as InputEventKey
		var code := int(key.physical_keycode) if key.physical_keycode != KEY_NONE else int(key.keycode)
		return {"type": "key", "physical": code}
	if event is InputEventMouseButton:
		return {"type": "mouse", "button": int((event as InputEventMouseButton).button_index)}
	if event is InputEventJoypadButton:
		return {"type": "button", "button": int((event as InputEventJoypadButton).button_index)}
	if event is InputEventJoypadMotion:
		var motion := event as InputEventJoypadMotion
		return {"type": "axis", "axis": int(motion.axis), "sign": 1 if motion.axis_value >= 0.0 else -1}
	return {}


func capture_descriptor(slot: StringName, event: InputEvent) -> Dictionary:
	# Controls menu capture: the descriptor for a PRESS event if it may be
	# bound in this slot, otherwise {} (reserved inputs, releases, sticks).
	if slot == InputSettings.SLOT_KEY:
		if event is InputEventKey:
			var key := event as InputEventKey
			if not key.pressed or key.echo:
				return {}
		elif event is InputEventMouseButton:
			if not (event as InputEventMouseButton).pressed:
				return {}
		else:
			return {}
	elif slot == InputSettings.SLOT_PAD:
		if event is InputEventJoypadButton:
			if not (event as InputEventJoypadButton).pressed:
				return {}
		elif event is InputEventJoypadMotion:
			if (event as InputEventJoypadMotion).axis_value < 0.6:
				return {}
		else:
			return {}
	var descriptor := descriptor_from_event(event)
	return descriptor if InputSettings.is_valid_binding(slot, descriptor) else {}


static func event_from_descriptor(descriptor: Dictionary) -> InputEvent:
	match String(descriptor.get("type", "")):
		"key":
			var key := InputEventKey.new()
			key.physical_keycode = int(descriptor.get("physical", 0)) as Key
			key.device = -1
			return key
		"mouse":
			var click := InputEventMouseButton.new()
			click.button_index = int(descriptor.get("button", 1)) as MouseButton
			click.device = -1
			return click
		"button":
			var button := InputEventJoypadButton.new()
			button.button_index = int(descriptor.get("button", 0)) as JoyButton
			button.device = -1
			return button
		"axis":
			var motion := InputEventJoypadMotion.new()
			motion.axis = int(descriptor.get("axis", 0)) as JoyAxis
			motion.axis_value = float(descriptor.get("value", 1.0 if int(descriptor.get("sign", 1)) >= 0 else -1.0))
			motion.device = -1
			return motion
	return null


# ========================================================== InputMap ==

func _ensure_actions() -> void:
	for action: StringName in FALLBACK_ACTIONS:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action, 0.2)
		for descriptor: Dictionary in FALLBACK_ACTIONS[action]:
			var event := event_from_descriptor(descriptor)
			if event != null:
				InputMap.action_add_event(action, event)
	# Godot's built-in ui_accept/ui_cancel do not necessarily include a
	# joypad binding (4.7.2 supplies keyboard defaults here). Establish the
	# semantic face buttons before capturing the immutable project map. Keep
	# every keyboard default and avoid duplicate events in projects that
	# already explicitly configured these menu actions.
	for action: StringName in [&"ui_accept", &"ui_cancel"]:
		var button := JOY_BUTTON_A if action == &"ui_accept" else JOY_BUTTON_B
		var has_button := false
		for existing in InputMap.action_get_events(action):
			if existing is InputEventJoypadButton:
				has_button = true
				break
		if not has_button:
			var face := InputEventJoypadButton.new()
			face.button_index = button
			face.device = -1
			InputMap.action_add_event(action, face)


func _capture_project_events() -> void:
	# Snapshot (as copies) every action that has a joypad event or belongs to
	# the managed gameplay set. _rebuild_input_map() always starts from this
	# snapshot, so repeated rebuilds can never accumulate or lose events.
	_project_events.clear()
	for action in InputMap.get_actions():
		var events := InputMap.action_get_events(action)
		var managed := GAMEPLAY_ACTIONS.has(action) or MOVE_ACTIONS.has(action) \
			or AIM_ACTIONS.has(action) or action == PAUSE_ACTION
		var has_pad := false
		for event in events:
			if event is InputEventJoypadButton or event is InputEventJoypadMotion:
				has_pad = true
		if not managed and not has_pad:
			continue
		var copies: Array[InputEvent] = []
		for event in events:
			copies.append(event.duplicate() as InputEvent)
		_project_events[action] = copies


func _rebuild_input_map() -> void:
	# Project events + custom bindings, pad events scoped to the active pad,
	# menu confirm/back optionally swapped (InputSettings.confirm_button).
	input_map_rebuilds += 1
	var device := active_device if device_mode == DeviceMode.CONTROLLER and active_device >= 0 else -1
	var swap := settings.confirm_button == InputSettings.CONFIRM_EAST
	for action: StringName in _project_events:
		InputMap.action_erase_events(action)
		var key_slot_used := false
		var pad_slot_used := false
		for original: InputEvent in _project_events[action]:
			var event := original.duplicate() as InputEvent
			var is_kbm := event is InputEventKey or event is InputEventMouseButton
			var is_pad := event is InputEventJoypadButton or event is InputEventJoypadMotion
			if is_kbm and not key_slot_used and InputSettings.KEY_REBINDABLE.has(action):
				key_slot_used = true
				event = event_from_descriptor(effective_binding(InputSettings.SLOT_KEY, action))
			elif is_pad and not pad_slot_used and InputSettings.PAD_REBINDABLE.has(action):
				pad_slot_used = true
				event = event_from_descriptor(effective_binding(InputSettings.SLOT_PAD, action))
			if event == null:
				continue
			if swap and event is InputEventJoypadButton and (action == &"ui_accept" or action == &"ui_cancel"):
				var face := event as InputEventJoypadButton
				if face.button_index == JOY_BUTTON_A:
					face.button_index = JOY_BUTTON_B
				elif face.button_index == JOY_BUTTON_B:
					face.button_index = JOY_BUTTON_A
			if event is InputEventJoypadButton or event is InputEventJoypadMotion:
				event.device = device
			InputMap.action_add_event(action, event)


# ============================================================= settings ==

func set_prompt_family(family: StringName) -> void:
	if InputSettings.FAMILIES.has(family) and family != settings.prompt_family:
		settings.prompt_family = family
		_apply_settings_change()


# Advanced stick tuning. The Controls menu no longer shows these values;
# the setters remain for validation, debugging and future tooling, and the
# values persist through InputSettings with the same safe ranges.
func set_move_deadzone(value: float) -> void:
	settings.move_deadzone = InputSettings.clamp_deadzone(value)
	settings_changed.emit()


func set_aim_deadzone(value: float) -> void:
	settings.aim_deadzone = InputSettings.clamp_deadzone(value)
	settings_changed.emit()


func set_aim_response(value: float) -> void:
	settings.aim_response = clampf(value, 0.0, 1.0) if is_finite(value) else InputSettings.DEFAULT_AIM_RESPONSE
	settings_changed.emit()


func set_rumble_enabled(enabled: bool) -> void:
	# The remembered level is never touched. Disabling stops any vibration
	# that is still running at once.
	if enabled == settings.rumble_enabled:
		return
	settings.rumble_enabled = enabled
	if not enabled:
		stop_rumble()
	settings_changed.emit()


func set_rumble_level(level: int) -> bool:
	# InputSettings.RumbleLevel; invalid levels are refused. Changing the
	# level while rumble is disabled only updates the remembered choice.
	if not InputSettings.is_valid_rumble_level(level):
		return false
	if level != settings.rumble_level:
		settings.rumble_level = level
		settings_changed.emit()
	return true


func set_rumble(value: float) -> void:
	# Legacy single-strength API (version 1 slider semantics): 0 disables and
	# keeps the remembered level, a positive value enables the nearest level.
	# Non-finite values are ignored.
	var was_enabled := settings.rumble_enabled
	var previous_level := settings.rumble_level
	if not settings.apply_legacy_strength(value):
		return
	if was_enabled and not settings.rumble_enabled:
		stop_rumble()
	if was_enabled != settings.rumble_enabled or previous_level != settings.rumble_level:
		settings_changed.emit()


func set_confirm_button(value: StringName) -> void:
	if (value == InputSettings.CONFIRM_SOUTH or value == InputSettings.CONFIRM_EAST) and value != settings.confirm_button:
		settings.confirm_button = value
		_apply_settings_change()


func reset_settings() -> void:
	var was_enabled := settings.rumble_enabled
	settings.reset_to_defaults()
	if was_enabled and not settings.rumble_enabled:
		stop_rumble()
	_apply_settings_change()


func _apply_settings_change() -> void:
	_rebuild_input_map()
	settings_changed.emit()
	prompts_changed.emit()


func save_settings() -> bool:
	# Called when the Controls menu closes. Blocked by a developer lease.
	save_requests += 1
	if _debug_leases > 0:
		return false
	var error := settings.save_to(SETTINGS_PATH)
	if error != OK:
		push_warning("Could not save input settings. Error: %s" % error)
		return false
	save_count += 1
	return true


func begin_debug_lease() -> void:
	# Same policy as GameAudio/GameLocale: no writes during a fixture; the
	# live settings before the first lease are restored after the last one.
	if _debug_leases == 0:
		_lease_snapshot = settings.duplicate_settings()
	_debug_leases += 1


func end_debug_lease() -> void:
	if _debug_leases <= 0:
		return
	_debug_leases -= 1
	if _debug_leases == 0 and _lease_snapshot != null:
		settings = _lease_snapshot
		_lease_snapshot = null
		if not settings.rumble_enabled:
			stop_rumble()
		_apply_settings_change()


func has_debug_lease() -> bool:
	return _debug_leases > 0


func snapshot() -> Dictionary:
	# Plain data for the debug inspector and validation.
	return {
		"mode": get_mode_name(), "active_device": active_device, "aim_source": get_aim_source(),
		"family": get_prompt_family(), "family_setting": settings.prompt_family,
		"move_deadzone": settings.move_deadzone, "aim_deadzone": settings.aim_deadzone,
		"aim_response": settings.aim_response, "rumble_enabled": settings.rumble_enabled,
		"rumble_intensity": settings.get_rumble_level_id(), "rumble": settings.rumble_strength(),
		"confirm_button": settings.confirm_button, "suppressed": _suppressed.keys(),
		"rebuilds": input_map_rebuilds, "switches": device_switches,
		"rejected_transitions": rejected_mode_transitions,
	}
