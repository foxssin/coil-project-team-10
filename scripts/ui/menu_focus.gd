class_name MenuFocus
extends RefCounted

# ---------------------------------------------------------------------------
# MenuFocus: explicit controller/keyboard focus wiring for menus (Package 11).
#
# Godot's automatic neighbour search picks the geometrically closest control,
# which can jump UNDER a modal into the menu behind it, or land on a disabled
# card. Menus therefore call these helpers whenever their content changes:
#   link_vertical(list)    up/down (and Tab order) through the list, wrapping,
#                          skipping hidden/disabled/unfocusable controls;
#                          left/right stay on the control unless a row helper
#                          links them (so a stray D-pad press cannot leave)
#   link_row(list)         left/right among controls in one row
#   set_branch_focus(root, enabled)
#                          temporarily makes a whole menu unfocusable while a
#                          modal covers it, restoring the original modes after
#   first_focusable(list)  the first control that can take focus
# Disabled BaseButtons are also given FOCUS_NONE by sync_disabled(), so the
# focus can never rest on a button that ignores Confirm.
# ---------------------------------------------------------------------------

const SAVED_MODE_META := &"menu_focus_saved_mode"


static func can_focus(control: Control) -> bool:
	if control == null or not is_instance_valid(control) or not control.is_visible_in_tree():
		return false
	if control.focus_mode == Control.FOCUS_NONE:
		return false
	if control is BaseButton and (control as BaseButton).disabled:
		return false
	return true


static func sync_disabled(controls: Array) -> void:
	# Disabled buttons: no focus. Enabled ones get keyboard+mouse focus back.
	for item: Variant in controls:
		var button := item as BaseButton
		if button == null or not is_instance_valid(button):
			continue
		button.focus_mode = Control.FOCUS_NONE if button.disabled else Control.FOCUS_ALL


static func first_focusable(controls: Array) -> Control:
	for item: Variant in controls:
		var control := item as Control
		if can_focus(control):
			return control
	return null


static func link_vertical(controls: Array, wrap_navigation: bool = true, lock_sides: bool = true) -> void:
	var usable: Array[Control] = []
	for item: Variant in controls:
		var control := item as Control
		if can_focus(control):
			usable.append(control)
	var count := usable.size()
	for index in range(count):
		var control := usable[index]
		var above: Control = null
		var below: Control = null
		if index > 0:
			above = usable[index - 1]
		elif wrap_navigation:
			above = usable[count - 1]
		if index < count - 1:
			below = usable[index + 1]
		elif wrap_navigation:
			below = usable[0]
		_set_neighbor(control, SIDE_TOP, above if above != null else control)
		_set_neighbor(control, SIDE_BOTTOM, below if below != null else control)
		control.focus_previous = control.get_path_to(above if above != null else control)
		control.focus_next = control.get_path_to(below if below != null else control)
		if lock_sides:
			_set_neighbor(control, SIDE_LEFT, control)
			_set_neighbor(control, SIDE_RIGHT, control)


static func link_row(controls: Array, wrap_navigation: bool = false) -> void:
	var usable: Array[Control] = []
	for item: Variant in controls:
		var control := item as Control
		if can_focus(control):
			usable.append(control)
	var count := usable.size()
	for index in range(count):
		var control := usable[index]
		var left: Control = usable[index - 1] if index > 0 else (usable[count - 1] if wrap_navigation else control)
		var right: Control = usable[index + 1] if index < count - 1 else (usable[0] if wrap_navigation else control)
		_set_neighbor(control, SIDE_LEFT, left)
		_set_neighbor(control, SIDE_RIGHT, right)


static func link_pair(from: Control, side: Side, to: Control) -> void:
	if from != null and to != null and is_instance_valid(from) and is_instance_valid(to):
		_set_neighbor(from, side, to)


static func set_branch_focus(root: Node, enabled: bool) -> void:
	# Disabling stores each control's mode in metadata; enabling restores it.
	if root is Control:
		var control := root as Control
		if enabled:
			if control.has_meta(SAVED_MODE_META):
				control.focus_mode = int(control.get_meta(SAVED_MODE_META)) as Control.FocusMode
				control.remove_meta(SAVED_MODE_META)
		elif control.focus_mode != Control.FOCUS_NONE:
			control.set_meta(SAVED_MODE_META, int(control.focus_mode))
			control.focus_mode = Control.FOCUS_NONE
	for child in root.get_children():
		set_branch_focus(child, enabled)


static func _set_neighbor(control: Control, side: Side, target: Control) -> void:
	control.set_focus_neighbor(side, control.get_path_to(target))
