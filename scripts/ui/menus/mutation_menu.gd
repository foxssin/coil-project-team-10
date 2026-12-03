extends "res://scripts/ui/menus/oasis_reward_menu.gd"

# Reuse the proven paused-card input contract (release held fire/accept,
# arming delay, one submission, keyboard/controller focus and UI sounds).
# Only the layout differs: four choices instead of three, with no Escape
# shortcut. MutationController validates the stable ID and owns every
# gameplay effect.
# Heading/info are source messages rendered by the base class,
# and the option texts from MutationState are rendered in the current
# language (a language change re-renders the same four choices).
func _build() -> void:
	heading_source = LocText.mark("ADAPT OR REMAIN HUMAN")
	info_source = LocText.mark("You survived the infection. Choose once for this run.\nCures heal infection, but do not remove a mutation.")
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.72)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _style(PANEL_COLOR, PANEL_BORDER, 2, 12))
	center.add_child(panel)
	var margin := MarginContainer.new()
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 12)
	panel.add_child(margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	margin.add_child(column)
	heading = Label.new()
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size.x = 560
	heading.add_theme_font_size_override("font_size", 24)
	heading.add_theme_color_override("font_color", INFO_COLOR)
	column.add_child(heading)
	info_label = Label.new()
	info_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	info_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info_label.custom_minimum_size.x = 560
	info_label.add_theme_font_size_override("font_size", 15)
	column.add_child(info_label)
	# 560 px plus margins fits the 640 px minimum window; four short cards
	# and the heading fit 480 px. Text wraps instead of widening the panel.
	for index in range(4):
		var button := Button.new()
		button.custom_minimum_size = Vector2(560, 72)
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		button.add_theme_font_size_override("font_size", 15)
		button.add_theme_color_override("font_color", TEXT_COLOR)
		button.add_theme_color_override("font_disabled_color", DISABLED_TEXT_COLOR)
		button.add_theme_stylebox_override("normal", _style(CARD_COLOR, CARD_BORDER, 1, 6))
		button.add_theme_stylebox_override("focus", _style(FOCUS_COLOR, FOCUS_BORDER, 2, 6))
		button.add_theme_stylebox_override("disabled", _style(DISABLED_COLOR, CARD_BORDER, 1, 6))
		button.pressed.connect(_choose.bind(index))
		column.add_child(button)
		choices.append(button)
