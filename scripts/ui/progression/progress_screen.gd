extends Control

# ---------------------------------------------------------------------------
# Progress screen (scenes/ui/progression/progress_screen.tscn): a READ-ONLY
# view of GameProgress, opened from the Title screen and from the Pause menu.
#
#   Achievements tab   every catalog achievement: earned or progress
#                      "value / goal", missing prerequisites and the exact rule
#   Content tab        every unlock rule: character / starting world,
#                      available from the start, unlocked, or locked with the
#                      achievements it still needs
#   status line        profile state (saved, recovered, read-only, save
#                      failed, developer session). Never a path or an error.
#
# It never applies progression: it re-reads plain views from GameProgress
# whenever it is drawn, when the language changes or when the profile
# changes. Rows are rebuilt and focus is re-linked after every rebuild.
#
# CONTROLLER / KEYBOARD / MOUSE (MenuFocus rules)
# Up/Down move tab -> rows -> Back (wrapping); Left/Right switch between the
# two tab buttons; Confirm on a tab shows it; Back/Escape (ui_cancel) closes
# ONLY this screen. The owner (TitleScreen or PauseMenu) disables its own
# buttons while this screen is open and restores its focus on `closed`.
# Processes Always, so it works over a paused run and never unpauses it.
# ---------------------------------------------------------------------------

signal closed

enum Tab { ACHIEVEMENTS, CONTENT }

const EARNED_COLOR := Color(1.0, 0.83, 0.49)
const OPEN_COLOR := Color(0.93, 0.88, 0.78)
const DETAIL_COLOR := Color(0.78, 0.72, 0.62)
const LOCKED_COLOR := Color(1.0, 0.62, 0.42)
const WARNING_COLOR := Color(1.0, 0.62, 0.42)
const INFO_COLOR := Color(0.86, 0.79, 0.67)

@onready var status_label: Label = %Status
@onready var achievements_tab: Button = %AchievementsTab
@onready var content_tab: Button = %ContentTab
@onready var summary_label: Label = %Summary
@onready var scroll: ScrollContainer = %Scroll
@onready var rows_box: VBoxContainer = %Rows
@onready var back_button: Button = %BackButton

var tab: Tab = Tab.ACHIEVEMENTS
# Focusable rows of the current tab, in display order.
var rows: Array[Control] = []
var prompt_bar: PromptBar
# Diagnostics for tests: how often the list was rebuilt.
var render_count: int = 0
var _empty_label: Label
var _row_style: StyleBoxFlat
var _row_focus_style: StyleBoxFlat
var _earned_row_style: StyleBoxFlat


func _ready() -> void:
	var group := ButtonGroup.new()
	achievements_tab.button_group = group
	content_tab.button_group = group
	achievements_tab.pressed.connect(_select_tab.bind(Tab.ACHIEVEMENTS))
	content_tab.pressed.connect(_select_tab.bind(Tab.CONTENT))
	back_button.pressed.connect(close)
	_row_style = _make_row_style(Color(0.64, 0.47, 0.26, 0.6))
	_row_focus_style = _make_row_style(Color(1.0, 0.77, 0.38))
	_earned_row_style = _make_row_style(EARNED_COLOR)
	_earned_row_style.bg_color = Color(0.25, 0.18, 0.07, 0.98)
	_earned_row_style.border_width_left = 6
	prompt_bar = PromptBar.new()
	prompt_bar.set_entries([[GameInput.PROMPT_NAVIGATE, LocText.mark("Navigate")],
		[GameInput.PROMPT_CONFIRM, LocText.mark("Select")], [GameInput.PROMPT_BACK, LocText.mark("Back")]])
	back_button.add_sibling(prompt_bar)
	GameLocale.locale_changed.connect(_on_locale_changed)
	GameProgress.profile_changed.connect(_on_profile_changed)
	GameProgress.state_changed.connect(_on_state_changed)
	GameAudio.connect_ui_sounds(self)


func _exit_tree() -> void:
	if GameLocale.locale_changed.is_connected(_on_locale_changed):
		GameLocale.locale_changed.disconnect(_on_locale_changed)
	if GameProgress.profile_changed.is_connected(_on_profile_changed):
		GameProgress.profile_changed.disconnect(_on_profile_changed)
	if GameProgress.state_changed.is_connected(_on_state_changed):
		GameProgress.state_changed.disconnect(_on_state_changed)


func present(start_tab: Tab = Tab.ACHIEVEMENTS) -> void:
	tab = start_tab
	show()
	_render(true)
	_current_tab_button().grab_focus()


func close() -> void:
	if not visible:
		return
	GameAudio.play_sfx(&"ui_back")
	hide()
	closed.emit()


func _input(event: InputEvent) -> void:
	# Back/Escape closes ONLY this layer (the owner keeps its own state, a
	# paused run stays paused).
	if visible and event.is_action_pressed(&"ui_cancel") and not event.is_echo():
		# Consumed raw events would otherwise never reach the input autoload.
		GameInput.observe_input(event)
		if get_viewport().is_input_handled():
			return
		get_viewport().set_input_as_handled()
		close()


func _select_tab(next: Tab) -> void:
	if not visible:
		return
	if next != tab:
		GameAudio.play_sfx(&"ui_select")
	tab = next
	_render(true)
	_current_tab_button().grab_focus()


func _current_tab_button() -> Button:
	return achievements_tab if tab == Tab.ACHIEVEMENTS else content_tab


# ------------------------------------------------------------------ render --

func _render(reset_scroll: bool) -> void:
	render_count += 1
	var focused_row := _focused_row_index()
	var focused_id: StringName = rows[focused_row].get_meta(&"row_id", &"") if focused_row >= 0 else &""
	_render_status()
	achievements_tab.set_pressed_no_signal(tab == Tab.ACHIEVEMENTS)
	content_tab.set_pressed_no_signal(tab == Tab.CONTENT)
	for child in rows_box.get_children():
		rows_box.remove_child(child)
		child.queue_free()
	rows.clear()
	_empty_label = null
	if tab == Tab.ACHIEVEMENTS:
		var views: Array[Dictionary] = GameProgress.get_achievement_views()
		# Stable partition: earned cards first, catalog order within each group.
		var ordered: Array[Dictionary] = []
		for is_earned in [true, false]:
			for view in views:
				if bool(view.earned) == is_earned:
					ordered.append(view)
		var earned := 0
		for view in ordered:
			if bool(view.earned):
				earned += 1
			rows.append(_achievement_row(view))
		summary_label.text = LocText.tr_format("Achievements earned: {earned} / {total}",
			{"earned": earned, "total": views.size()})
	else:
		var views: Array[Dictionary] = GameProgress.get_content_views()
		var available := 0
		for view in views:
			if bool(view.available):
				available += 1
			rows.append(_content_row(view))
		summary_label.text = LocText.tr_format("Available content: {available} / {total}",
			{"available": available, "total": views.size()})
	for row in rows:
		rows_box.add_child(row)
	if rows.is_empty():
		_empty_label = _make_label(LocText.translate("Nothing to show yet."), 16, DETAIL_COLOR)
		rows_box.add_child(_empty_label)
	_link_focus()
	if focused_row >= 0 and not rows.is_empty():
		var retained := get_row_ids().find(focused_id)
		rows[retained if retained >= 0 else mini(focused_row, rows.size() - 1)].grab_focus()
	if reset_scroll:
		scroll.scroll_vertical = 0


func _render_status() -> void:
	var status: Dictionary = GameProgress.get_status()
	var message := String(status.get("message", ""))
	status_label.text = LocText.translate(message)
	status_label.visible = not message.is_empty()
	status_label.add_theme_color_override("font_color",
		WARNING_COLOR if bool(status.get("warning", false)) else INFO_COLOR)


func _achievement_row(view: Dictionary) -> Control:
	var earned := bool(view.earned)
	var row := _make_row(StringName(view.id))
	row.set_meta(&"earned", earned)
	if earned:
		row.add_theme_stylebox_override("panel", _earned_row_style)
	var box := row.get_child(0) as VBoxContainer
	box.add_child(_make_label(LocText.translate(String(view.name)), 19, EARNED_COLOR if earned else OPEN_COLOR))
	var state := "✓ " + LocText.translate("Earned") if earned else LocText.tr_format("Progress: {value} / {goal}",
		{"value": int(view.value), "goal": int(view.goal)})
	box.add_child(_make_label(state, 15, EARNED_COLOR if earned else DETAIL_COLOR))
	var progress := ProgressBar.new()
	progress.name = "AchievementProgress"
	progress.custom_minimum_size.y = 8.0
	progress.mouse_filter = Control.MOUSE_FILTER_IGNORE
	progress.show_percentage = false
	progress.max_value = maxf(1.0, float(view.goal))
	progress.value = progress.max_value if earned else clampf(float(view.value), 0.0, progress.max_value)
	var fill := StyleBoxFlat.new()
	fill.bg_color = EARNED_COLOR if earned else Color(0.45, 0.58, 0.65)
	fill.set_corner_radius_all(3)
	progress.add_theme_stylebox_override("fill", fill)
	box.add_child(progress)
	var missing: PackedStringArray = view.missing
	if not missing.is_empty():
		box.add_child(_make_label(LocText.tr_format("Requires: {requirements}",
			{"requirements": _join_names(missing)}), 15, LOCKED_COLOR))
	box.add_child(_make_label(LocText.translate(String(view.description)), 15, DETAIL_COLOR))
	return row


func _content_row(view: Dictionary) -> Control:
	var available := bool(view.available)
	var row := _make_row(StringName(view.id))
	var box := row.get_child(0) as VBoxContainer
	var name_params := {"name": LocText.msg(String(view.name))}
	var title := LocText.tr_format("Character: {name}", name_params)
	if int(view.kind) == UnlockDefinition.TargetKind.STARTING_MAP:
		title = LocText.tr_format("Starting world: {name}", name_params)
	box.add_child(_make_label(title, 19, OPEN_COLOR if available else LOCKED_COLOR))
	var state := ""
	if available and bool(view.default):
		state = LocText.translate("Available from the start")
	elif available:
		state = LocText.translate("Unlocked")
	else:
		state = LocText.tr_format("Locked. Requires: {requirements}",
			{"requirements": _join_names(view.missing)})
	box.add_child(_make_label(state, 15, DETAIL_COLOR if available else LOCKED_COLOR))
	return row


static func _join_names(source_names: PackedStringArray) -> String:
	# Each name is translated on its own; a plain comma list keeps every
	# sentence whole in the catalog ("Requires: {requirements}").
	var names := PackedStringArray()
	for source in source_names:
		names.append(LocText.translate(source))
	return ", ".join(names)


func _make_row(row_id: StringName) -> PanelContainer:
	# A focusable, read-only card. Rows are never disabled or hidden, so
	# controller focus can never be trapped on one.
	var row := PanelContainer.new()
	row.name = String(row_id).replace(".", "_")
	row.focus_mode = Control.FOCUS_ALL
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	row.set_meta(&"row_id", row_id)
	row.add_theme_stylebox_override("panel", _row_style)
	row.focus_entered.connect(_on_row_focus.bind(row, true))
	row.focus_exited.connect(_on_row_focus.bind(row, false))
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 2)
	row.add_child(box)
	return row


func _make_label(text: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	return label


func _make_row_style(border: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.13, 0.09, 0.07, 0.95)
	style.border_color = border
	style.set_border_width_all(2)
	style.set_corner_radius_all(6)
	style.content_margin_left = 12.0
	style.content_margin_right = 12.0
	style.content_margin_top = 6.0
	style.content_margin_bottom = 6.0
	return style


func _on_row_focus(row: PanelContainer, focused: bool) -> void:
	if is_instance_valid(row):
		var base_style := _earned_row_style if bool(row.get_meta(&"earned", false)) else _row_style
		row.add_theme_stylebox_override("panel", _row_focus_style if focused else base_style)


# ------------------------------------------------------------------- focus --

func _link_focus() -> void:
	# One vertical column: current tab -> rows -> Back (wrapping). Both tab
	# buttons share the column links and are joined left/right.
	var current := _current_tab_button()
	var other := content_tab if tab == Tab.ACHIEVEMENTS else achievements_tab
	var column: Array = [current]
	column.append_array(rows)
	column.append(back_button)
	MenuFocus.link_vertical(column)
	MenuFocus.link_row([achievements_tab, content_tab])
	MenuFocus.link_pair(other, SIDE_TOP, current.get_node_or_null(current.focus_neighbor_top) as Control)
	MenuFocus.link_pair(other, SIDE_BOTTOM, current.get_node_or_null(current.focus_neighbor_bottom) as Control)


func _focused_row_index() -> int:
	var focused: Control = null
	if is_inside_tree():
		focused = get_viewport().gui_get_focus_owner()
	for index in range(rows.size()):
		if rows[index] == focused:
			return index
	return -1


func get_row_ids() -> Array[StringName]:
	# Displayed row ids in order (validation helper).
	var ids: Array[StringName] = []
	for row in rows:
		ids.append(StringName(row.get_meta(&"row_id", &"")))
	return ids


func get_row_text(index: int) -> String:
	# All rendered lines of one row (validation helper).
	if index < 0 or index >= rows.size():
		return ""
	var lines := PackedStringArray()
	for child in rows[index].get_child(0).get_children():
		var label := child as Label
		if label != null:
			lines.append(label.text)
	return "\n".join(lines)


# ----------------------------------------------------------------- refresh --

func _on_locale_changed(_locale: String) -> void:
	if visible:
		var tab_focused := achievements_tab.has_focus() or content_tab.has_focus()
		_render(false)
		if tab_focused:
			_current_tab_button().grab_focus()


func _on_profile_changed() -> void:
	if visible:
		_render(false)


func _on_state_changed(_state: int) -> void:
	if visible:
		_render_status()
