extends Control

# ---------------------------------------------------------------------------
# Controls menu: input preferences and rebinding, opened from Options (Title
# and Pause). Built in code, processes Always (works while the run is paused
# and never changes the pause state itself).
#
# CONTENTS
#   Button prompts     Auto / Xbox / PlayStation / Nintendo / Steam / Generic
#   Menu confirm       bottom face button (default) or right face button
#   Rumble             Enabled / Disabled
#   Rumble intensity   Low / Medium / High / Maximum; this row exists only
#                      while Rumble is Enabled (see RUMBLE ROWS)
#   Bindings           keyboard/mouse and controller slot per gameplay action,
#                      plus read-only rows for the fixed inputs (sticks, pause)
#   Reset to defaults, Back
# All values are applied LIVE through GameInput; the file is written once
# when the menu closes (GameInput.save_settings, blocked by debug leases).
# Stick deadzones and aim smoothing are internal tuning values with safe
# defaults and have no rows here (see InputSettings).
#
# RUMBLE ROWS
# The switch and the intensity are independent settings: disabling keeps the
# remembered intensity and enabling restores it. Whenever the settings change
# (this menu, Reset, a debug lease ending, any other caller) the intensity
# row is shown or hidden from GameInput.settings.rumble_enabled. A hidden row
# is also made unfocusable, and the focus chain is relinked, so neither
# keyboard nor controller navigation can reach it. If the hidden selector
# owned the focus, the focus moves to the Rumble selector above it. Labels
# show level NAMES only, never numeric strengths.
#
# CAPTURE STATE MACHINE (rebinding)
#   IDLE      -> LISTENING  a binding button was pressed
#   LISTENING -> IDLE       an acceptable press was bound (GameInput swaps
#                           with any action that used it), OR the player
#                           cancelled (Escape; the controller's pause button
#                           - Menu, Options, +, Start - also cancels),
#                           OR CAPTURE_TIMEOUT_MSEC passed without input
# While LISTENING every input event is swallowed here, so the press cannot
# also move focus, pause the game or reach gameplay. Presses during the first
# CAPTURE_GRACE_MSEC are ignored (the press that opened the capture). Reserved
# or wrong-device inputs leave it LISTENING with an explanation. The timeout
# guarantees there is no focus trap even if no valid input exists. While
# LISTENING, the navigation prompt bar is replaced by cancel hints whose
# glyphs show the real cancel buttons of the current prompt family.
# ---------------------------------------------------------------------------

signal closed

enum CaptureState { IDLE, LISTENING }

const CAPTURE_GRACE_MSEC := 200
const CAPTURE_TIMEOUT_MSEC := 6000
const PANEL_COLOR := Color(0.09, 0.055, 0.04, 1.0)
const PANEL_BORDER := Color(0.85, 0.6, 0.25, 1.0)
const HEADING_COLOR := Color(1.0, 0.83, 0.49)
const TEXT_COLOR := Color(1.0, 0.94, 0.82)
const MUTED_COLOR := Color(0.72, 0.65, 0.55)

# Display names of rebindable actions (source messages).
const ACTION_NAMES := {
	&"move_forward": "Move up", &"move_back": "Move down", &"move_left": "Move left",
	&"move_right": "Move right", &"shoot": "Attack", &"dash": "Sand Step (dash)",
	&"interact": "Interact / examine / open",
}
const FAMILY_NAMES := {
	&"auto": "Automatic", &"xbox": "Xbox", &"playstation": "PlayStation",
	&"nintendo": "Nintendo", &"steam": "Steam", &"generic": "Generic",
}
# Rumble item names: source messages in the "rumble" context, in item order.
const RUMBLE_CONTEXT := "rumble"
const RUMBLE_ENABLED_ITEM := 0
const RUMBLE_DISABLED_ITEM := 1
const RUMBLE_STATE_NAMES: Array[String] = ["Enabled", "Disabled"]
# Indexed by InputSettings.RumbleLevel.
const RUMBLE_LEVEL_NAMES: Array[String] = ["Low", "Medium", "High", "Maximum"]

var capture_state: CaptureState = CaptureState.IDLE
var capture_action: StringName = &""
var capture_slot: StringName = &""
var captures_completed: int = 0
var captures_cancelled: int = 0
# Diagnostics: focus moved off the intensity selector because it was hidden.
var focus_repairs: int = 0
var _capture_started_msec: int = 0
var _capture_button: Button = null

var heading: Label
var device_label: Label
var status_label: Label
var scroll: ScrollContainer
var family_selector: OptionButton
var confirm_selector: OptionButton
var rumble_selector: OptionButton
var intensity_selector: OptionButton
# Caption, selector and spacer cell of the dependent intensity row.
var intensity_row: Array[Control] = []
var reset_button: Button
var back_button: Button
var prompt_bar: PromptBar
var capture_prompt_bar: PromptBar
# action -> Button for each rebindable slot.
var key_buttons: Dictionary = {}
var pad_buttons: Dictionary = {}
var caption_labels: Array[Label] = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_STOP
	# Options may itself be a CanvasLayer overlay whose Control root has no
	# inherited size. Fit the viewport explicitly, as the reward modals do,
	# so the dim/input shield covers the screen and the panel stays centered.
	_fit_viewport()
	get_viewport().size_changed.connect(_fit_viewport)
	_build()
	hide()
	GameInput.prompts_changed.connect(_on_prompts_changed)
	GameInput.settings_changed.connect(_sync_from_settings)
	GameLocale.locale_changed.connect(_on_locale_changed)
	GameAudio.connect_ui_sounds(self)
	_sync_from_settings()


func _fit_viewport() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	position = Vector2.ZERO
	size = get_viewport_rect().size


func _exit_tree() -> void:
	if GameInput.prompts_changed.is_connected(_on_prompts_changed):
		GameInput.prompts_changed.disconnect(_on_prompts_changed)
	if GameInput.settings_changed.is_connected(_sync_from_settings):
		GameInput.settings_changed.disconnect(_sync_from_settings)
	if GameLocale.locale_changed.is_connected(_on_locale_changed):
		GameLocale.locale_changed.disconnect(_on_locale_changed)


func present() -> void:
	_set_capture_idle()
	_sync_from_settings()
	_refresh_texts()
	show()
	_link_focus()
	family_selector.grab_focus()
	scroll.scroll_vertical = 0


func close() -> void:
	if not visible:
		return
	_set_capture_idle()
	GameInput.save_settings()
	GameAudio.play_sfx(&"ui_back")
	hide()
	closed.emit()


func is_intensity_row_visible() -> bool:
	return intensity_selector != null and intensity_selector.visible


# ------------------------------------------------------------------ input --

func _input(event: InputEvent) -> void:
	if not visible:
		return
	if capture_state == CaptureState.LISTENING:
		get_viewport().set_input_as_handled()
		_handle_capture(event)
		return
	if event.is_action_pressed(&"ui_cancel") and not event.is_echo():
		get_viewport().set_input_as_handled()
		close()


func _process(_delta: float) -> void:
	if capture_state == CaptureState.LISTENING \
			and Time.get_ticks_msec() - _capture_started_msec > CAPTURE_TIMEOUT_MSEC:
		_cancel_capture(LocText.mark("No input received. Binding unchanged."))


func _begin_capture(action: StringName, slot: StringName, button: Button) -> void:
	if capture_state != CaptureState.IDLE:
		return
	capture_state = CaptureState.LISTENING
	capture_action = action
	capture_slot = slot
	_capture_button = button
	_capture_started_msec = Time.get_ticks_msec()
	GameAudio.play_sfx(&"ui_select")
	_show_capture_prompt()
	_update_prompt_bars()


func _show_capture_prompt() -> void:
	var action_name := LocText.translate(String(ACTION_NAMES.get(capture_action, String(capture_action))))
	if capture_slot == InputSettings.SLOT_KEY:
		status_label.text = LocText.tr_format("Press a key or mouse button for {action}. Escape cancels.", {"action": action_name})
	else:
		status_label.text = LocText.tr_format("Press a controller button or trigger for {action}. {cancel} or Escape cancels.",
			{"action": action_name, "cancel": _pad_cancel_text()})


func _pad_cancel_text() -> String:
	# The controller's pause button in the current family: [Menu], [Options],
	# [+], [Start]. It cancels a capture in every family.
	return PromptCatalog.bracket_text(GameInput.get_action_prompt(GameInput.PAUSE_ACTION, 1))


func _handle_capture(event: InputEvent) -> void:
	if Time.get_ticks_msec() - _capture_started_msec < CAPTURE_GRACE_MSEC:
		return
	if event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and not key.echo and key.physical_keycode == KEY_ESCAPE:
			_cancel_capture(LocText.mark("Binding unchanged."))
			return
	if event is InputEventJoypadButton:
		var pad_button := event as InputEventJoypadButton
		if pad_button.pressed and pad_button.button_index == JOY_BUTTON_START:
			_cancel_capture(LocText.mark("Binding unchanged."))
			return
	var descriptor: Dictionary = GameInput.capture_descriptor(capture_slot, event)
	if descriptor.is_empty():
		if event.is_pressed() and not event.is_echo() and not (event is InputEventMouseMotion):
			status_label.text = LocText.tr_format("That input is reserved or belongs to the other column. {hint}",
				{"hint": _capture_hint()})
		return
	if GameInput.set_binding(capture_slot, capture_action, descriptor):
		captures_completed += 1
		GameAudio.play_sfx(&"ui_confirm")
		var focus_target := _capture_button
		var bound_action := capture_action
		var bound_slot := capture_slot
		_set_capture_idle()
		status_label.text = LocText.tr_format("{action} is now bound to {input}.", {
			"action": LocText.msg(String(ACTION_NAMES.get(bound_action, String(bound_action)))),
			"input": PromptCatalog.bracket_text(GameInput.get_binding_prompt(bound_slot, bound_action))})
		_restore_focus.call_deferred(focus_target)
	else:
		status_label.text = LocText.tr_format("That input cannot be bound. {hint}", {"hint": _capture_hint()})


func _capture_hint() -> String:
	if capture_slot == InputSettings.SLOT_KEY:
		return LocText.translate("Escape cancels.")
	return LocText.tr_format("{cancel} or Escape cancels.", {"cancel": _pad_cancel_text()})


func _cancel_capture(reason: String) -> void:
	if capture_state != CaptureState.LISTENING:
		return
	captures_cancelled += 1
	var focus_target := _capture_button
	_set_capture_idle()
	status_label.text = LocText.translate(reason)
	GameAudio.play_sfx(&"ui_back")
	_restore_focus.call_deferred(focus_target)


func _set_capture_idle() -> void:
	capture_state = CaptureState.IDLE
	_capture_button = null
	if status_label != null:
		status_label.text = LocText.translate("Select a binding to change it.")
	_update_prompt_bars()


func _update_prompt_bars() -> void:
	# Navigation hints while IDLE; the real cancel buttons while LISTENING.
	if prompt_bar == null or capture_prompt_bar == null:
		return
	var listening := capture_state == CaptureState.LISTENING
	if listening:
		var entries: Array = []
		if capture_slot == InputSettings.SLOT_PAD:
			entries.append([GameInput.PAUSE_ACTION, LocText.mark("Cancel"), 1])
		entries.append([GameInput.PAUSE_ACTION, LocText.mark("Cancel"), 0])
		capture_prompt_bar.set_entries(entries)
	prompt_bar.visible = not listening
	capture_prompt_bar.visible = listening


func _restore_focus(target: Button) -> void:
	if visible and is_instance_valid(target) and target.is_visible_in_tree():
		target.grab_focus()


# --------------------------------------------------------------- settings --

func _sync_from_settings() -> void:
	# Mirror the live settings without emitting change signals.
	if family_selector == null:
		return
	var settings: InputSettings = GameInput.settings
	family_selector.select(maxi(0, InputSettings.FAMILIES.find(settings.prompt_family)))
	confirm_selector.select(1 if settings.confirm_button == InputSettings.CONFIRM_EAST else 0)
	rumble_selector.select(RUMBLE_ENABLED_ITEM if settings.rumble_enabled else RUMBLE_DISABLED_ITEM)
	intensity_selector.select(clampi(settings.rumble_level, 0, RUMBLE_LEVEL_NAMES.size() - 1))
	_apply_intensity_visibility(settings.rumble_enabled)
	_refresh_device_label()


func _apply_intensity_visibility(show_row: bool) -> void:
	# See RUMBLE ROWS. Focus ownership is read BEFORE hiding, because Godot
	# drops the focus of a control that becomes invisible.
	var owned_focus := intensity_selector.has_focus()
	if not show_row and intensity_selector.get_popup().visible:
		intensity_selector.get_popup().hide()
	for cell in intensity_row:
		cell.visible = show_row
	intensity_selector.focus_mode = Control.FOCUS_ALL if show_row else Control.FOCUS_NONE
	if not visible:
		return
	_link_focus()
	if owned_focus and not show_row:
		focus_repairs += 1
		rumble_selector.grab_focus()


func _refresh_device_label() -> void:
	if device_label == null:
		return
	var family_id: StringName = GameInput.get_prompt_family()
	var family := LocText.translate(String(FAMILY_NAMES.get(family_id, "Generic")))
	if GameInput.is_controller_mode():
		var device: int = GameInput.active_device
		var pad_name := Input.get_joy_name(device)
		device_label.text = LocText.tr_format("Active input: controller {name} (prompts: {family})",
			{"name": pad_name if not pad_name.is_empty() else "#%d" % device, "family": family})
	elif GameInput.is_controller_lost():
		device_label.text = LocText.translate("Controller disconnected. Reconnect it, or keep using keyboard and mouse.")
	else:
		device_label.text = LocText.translate("Active input: keyboard and mouse")


func _on_prompts_changed() -> void:
	_refresh_device_label()
	# The cancel sentence names the family's pause button; keep it current.
	if capture_state == CaptureState.LISTENING:
		_show_capture_prompt()


func _on_locale_changed(_locale: String) -> void:
	_refresh_texts()


func _refresh_texts() -> void:
	# Static captions are translated automatically by Godot; only the option
	# items, values and status are re-rendered here.
	if family_selector == null:
		return
	for index in range(InputSettings.FAMILIES.size()):
		family_selector.set_item_text(index, LocText.translate(String(FAMILY_NAMES[InputSettings.FAMILIES[index]])))
	confirm_selector.set_item_text(0, LocText.translate("Bottom face button"))
	confirm_selector.set_item_text(1, LocText.translate("Right face button"))
	for index in range(RUMBLE_STATE_NAMES.size()):
		rumble_selector.set_item_text(index, LocText.translate(RUMBLE_STATE_NAMES[index], RUMBLE_CONTEXT))
	for index in range(RUMBLE_LEVEL_NAMES.size()):
		intensity_selector.set_item_text(index, LocText.translate(RUMBLE_LEVEL_NAMES[index], RUMBLE_CONTEXT))
	_refresh_device_label()
	if capture_state == CaptureState.LISTENING:
		_show_capture_prompt()
	else:
		status_label.text = LocText.translate("Select a binding to change it.")


func _on_family_selected(index: int) -> void:
	GameInput.set_prompt_family(InputSettings.FAMILIES[clampi(index, 0, InputSettings.FAMILIES.size() - 1)])
	GameAudio.play_sfx(&"ui_select")


func _on_confirm_selected(index: int) -> void:
	GameInput.set_confirm_button(InputSettings.CONFIRM_EAST if index == 1 else InputSettings.CONFIRM_SOUTH)
	GameAudio.play_sfx(&"ui_select")


func _on_rumble_selected(index: int) -> void:
	var enable := index != RUMBLE_DISABLED_ITEM
	var changed: bool = enable != GameInput.settings.rumble_enabled
	GameInput.set_rumble_enabled(enable)
	GameAudio.play_sfx(&"ui_select")
	if changed and enable:
		_preview_rumble()


func _on_intensity_selected(index: int) -> void:
	var changed: bool = index != GameInput.settings.rumble_level
	GameInput.set_rumble_level(clampi(index, 0, RUMBLE_LEVEL_NAMES.size() - 1))
	GameAudio.play_sfx(&"ui_select")
	if changed:
		_preview_rumble()


func _preview_rumble() -> void:
	# A short pulse at the new strength so it can be felt. GameInput sends it
	# only in controller mode and only while rumble is enabled.
	GameInput.rumble(0.4, 0.6, 0.2)


func _on_reset() -> void:
	GameInput.reset_settings()
	GameAudio.play_sfx(&"ui_confirm")
	status_label.text = LocText.translate("All controls were reset to their defaults.")


func _cycle_option(event: InputEvent, option: OptionButton) -> void:
	# Left/Right cycles an OptionButton without opening its popup.
	if not option.has_focus() or option.item_count == 0:
		return
	var step := 0
	if event.is_action_pressed(&"ui_left", true):
		step = -1
	elif event.is_action_pressed(&"ui_right", true):
		step = 1
	if step == 0:
		return
	option.accept_event()
	var next := wrapi(option.selected + step, 0, option.item_count)
	option.select(next)
	option.item_selected.emit(next)


# ------------------------------------------------------------------ build --

func _build() -> void:
	var dim := ColorRect.new()
	dim.color = Color(0.0, 0.0, 0.0, 0.78)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(620, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = PANEL_COLOR
	style.border_color = PANEL_BORDER
	style.set_border_width_all(2)
	style.set_corner_radius_all(12)
	panel.add_theme_stylebox_override("panel", style)
	center.add_child(panel)
	var margin := MarginContainer.new()
	for side in ["margin_left", "margin_right"]:
		margin.add_theme_constant_override(side, 22)
	for side in ["margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 16)
	panel.add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	margin.add_child(column)

	# Captions are source messages (LocText.mark) translated by the Labels.
	heading = _caption(LocText.mark("CONTROLS"), 30, HEADING_COLOR)
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(heading)
	device_label = _dynamic_label(15, MUTED_COLOR)
	device_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(device_label)

	scroll = ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 330)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(scroll)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 8)
	scroll.add_child(grid)

	family_selector = _option_selector("FamilySelector")
	for family in InputSettings.FAMILIES:
		family_selector.add_item(String(FAMILY_NAMES[family]))
	family_selector.item_selected.connect(_on_family_selected)
	_add_setting_row(grid, LocText.mark("Button prompts"), family_selector)

	confirm_selector = _option_selector("ConfirmSelector")
	confirm_selector.add_item(LocText.mark("Bottom face button"))
	confirm_selector.add_item(LocText.mark("Right face button"))
	confirm_selector.item_selected.connect(_on_confirm_selected)
	_add_setting_row(grid, LocText.mark("Menu confirm button"), confirm_selector)

	rumble_selector = _option_selector("RumbleSelector")
	for item_name in RUMBLE_STATE_NAMES:
		rumble_selector.add_item(item_name)
	rumble_selector.item_selected.connect(_on_rumble_selected)
	_add_setting_row(grid, LocText.mark("Rumble"), rumble_selector)

	intensity_selector = _option_selector("RumbleIntensitySelector")
	for item_name in RUMBLE_LEVEL_NAMES:
		intensity_selector.add_item(item_name)
	intensity_selector.item_selected.connect(_on_intensity_selected)
	intensity_row = _add_setting_row(grid, LocText.mark("Rumble intensity"), intensity_selector)

	grid.add_child(_caption(LocText.mark("Action"), 15, HEADING_COLOR))
	grid.add_child(_caption(LocText.mark("Keyboard / mouse"), 15, HEADING_COLOR))
	grid.add_child(_caption(LocText.mark("Controller"), 15, HEADING_COLOR))
	for action: StringName in InputSettings.KEY_REBINDABLE:
		grid.add_child(_caption(String(ACTION_NAMES[action]), 16, TEXT_COLOR))
		var key_button := _binding_button(action, InputSettings.SLOT_KEY)
		key_buttons[action] = key_button
		grid.add_child(key_button)
		if InputSettings.PAD_REBINDABLE.has(action):
			var pad_button := _binding_button(action, InputSettings.SLOT_PAD)
			pad_buttons[action] = pad_button
			grid.add_child(pad_button)
		else:
			# Movement on the controller is the left stick (and D-pad): fixed.
			grid.add_child(_fixed_cell(GameInput.PROMPT_MOVE, 1))
	grid.add_child(_caption(LocText.mark("Aim"), 16, TEXT_COLOR))
	grid.add_child(_fixed_cell(GameInput.PROMPT_AIM, 0))
	grid.add_child(_fixed_cell(GameInput.PROMPT_AIM, 1))
	grid.add_child(_caption(LocText.mark("Pause / back"), 16, TEXT_COLOR))
	grid.add_child(_fixed_cell(GameInput.PAUSE_ACTION, 0))
	grid.add_child(_fixed_cell(GameInput.PAUSE_ACTION, 1))

	status_label = _dynamic_label(15, MUTED_COLOR)
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.custom_minimum_size = Vector2(560, 40)
	column.add_child(status_label)

	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	actions.add_theme_constant_override("separation", 16)
	column.add_child(actions)
	reset_button = Button.new()
	reset_button.text = LocText.mark("Reset to defaults")
	reset_button.custom_minimum_size = Vector2(220, 46)
	reset_button.pressed.connect(_on_reset)
	actions.add_child(reset_button)
	back_button = Button.new()
	back_button.text = LocText.mark("Back")
	back_button.custom_minimum_size = Vector2(160, 46)
	back_button.pressed.connect(close)
	actions.add_child(back_button)

	prompt_bar = PromptBar.new()
	prompt_bar.set_entries([[GameInput.PROMPT_NAVIGATE, LocText.mark("Navigate")],
		[GameInput.PROMPT_CONFIRM, LocText.mark("Select")], [GameInput.PROMPT_BACK, LocText.mark("Back")]])
	column.add_child(prompt_bar)
	capture_prompt_bar = PromptBar.new()
	capture_prompt_bar.name = "CapturePromptBar"
	capture_prompt_bar.visible = false
	column.add_child(capture_prompt_bar)


func _option_selector(node_name: String) -> OptionButton:
	# Item texts are rendered by _refresh_texts(); no automatic translation.
	var option := OptionButton.new()
	option.name = node_name
	option.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	option.gui_input.connect(_cycle_option.bind(option))
	return option


func _add_setting_row(grid: GridContainer, caption: String, control: Control) -> Array[Control]:
	# Returns the row's three grid cells (caption, control, spacer).
	var label := _caption(caption, 16, TEXT_COLOR)
	grid.add_child(label)
	control.custom_minimum_size = Vector2(240, 38)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(control)
	var spacer := Control.new()
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	grid.add_child(spacer)
	var cells: Array[Control] = [label, control, spacer]
	return cells


func _binding_button(action: StringName, slot: StringName) -> Button:
	var button := Button.new()
	button.custom_minimum_size = Vector2(150, 38)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.name = "%s_%s" % [action, slot]
	var glyph := PromptGlyph.new()
	glyph.action = action
	glyph.slot = slot
	glyph.glyph_height = 26.0
	glyph.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	glyph.grow_horizontal = Control.GROW_DIRECTION_BOTH
	glyph.grow_vertical = Control.GROW_DIRECTION_BOTH
	button.add_child(glyph)
	button.pressed.connect(_begin_capture.bind(action, slot, button))
	return button


func _fixed_cell(action: StringName, force_pad: int) -> Control:
	var holder := CenterContainer.new()
	holder.custom_minimum_size = Vector2(150, 38)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var glyph := PromptGlyph.new()
	glyph.action = action
	glyph.force_pad = force_pad
	glyph.glyph_height = 26.0
	holder.add_child(glyph)
	return holder


func _caption(source: String, font_size: int, color: Color) -> Label:
	# Static caption: its text is a source message auto-translated by Godot.
	var label := Label.new()
	label.text = source
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(150, 0)
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	caption_labels.append(label)
	return label


func _dynamic_label(font_size: int, color: Color) -> Label:
	# Script-rendered text: already translated, so no automatic translation.
	var label := Label.new()
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return label


func get_focus_chain() -> Array[Control]:
	# The main column in navigation order; hidden/unfocusable rows skipped.
	var chain: Array[Control] = []
	var candidates: Array = [family_selector, confirm_selector, rumble_selector, intensity_selector]
	for action: StringName in InputSettings.KEY_REBINDABLE:
		candidates.append(key_buttons[action])
	candidates.append(reset_button)
	candidates.append(back_button)
	for item: Variant in candidates:
		if MenuFocus.can_focus(item as Control):
			chain.append(item as Control)
	return chain


func _link_focus() -> void:
	# Main column: settings, keyboard binding buttons, Reset, Back. The
	# controller column has its own up/down chain; Left/Right moves between
	# the two columns of the same row. Every chain wraps; nothing can focus
	# the menu behind this overlay. Called again whenever a row appears or
	# disappears (see RUMBLE ROWS).
	MenuFocus.link_vertical(get_focus_chain(), true, false)
	for selector: Control in [family_selector, confirm_selector, rumble_selector, intensity_selector]:
		MenuFocus.link_pair(selector, SIDE_LEFT, selector)
		MenuFocus.link_pair(selector, SIDE_RIGHT, selector)
	MenuFocus.link_row([reset_button, back_button])
	var last_setting: Control = intensity_selector if MenuFocus.can_focus(intensity_selector) else rumble_selector
	var pad_column: Array = []
	for action: StringName in InputSettings.PAD_REBINDABLE:
		pad_column.append(pad_buttons[action])
	for index in range(pad_column.size()):
		var pad_button: Button = pad_column[index]
		var action: StringName = InputSettings.PAD_REBINDABLE[index]
		var key_button: Button = key_buttons[action]
		MenuFocus.link_pair(key_button, SIDE_RIGHT, pad_button)
		MenuFocus.link_pair(pad_button, SIDE_LEFT, key_button)
		MenuFocus.link_pair(pad_button, SIDE_RIGHT, pad_button)
		var above: Control = last_setting
		if index > 0:
			above = pad_column[index - 1]
		var below: Control = reset_button
		if index < pad_column.size() - 1:
			below = pad_column[index + 1]
		MenuFocus.link_pair(pad_button, SIDE_TOP, above)
		MenuFocus.link_pair(pad_button, SIDE_BOTTOM, below)
	for action: StringName in InputSettings.KEY_REBINDABLE:
		if not pad_buttons.has(action):
			MenuFocus.link_pair(key_buttons[action], SIDE_RIGHT, key_buttons[action])
		MenuFocus.link_pair(key_buttons[action], SIDE_LEFT, key_buttons[action])
