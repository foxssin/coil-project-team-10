extends CanvasLayer

# ---------------------------------------------------------------------------
# AchievementBanner: a small, NON-INTERACTIVE notice in the top-right corner
# ("Achievement earned: Dune Survivor"). Owned by the GameProgress autoload,
# so it survives scene changes and can appear over a result screen.
#
#   - never takes focus, never blocks the mouse, never pauses anything and
#     never opens a modal: gameplay and menus keep working underneath
#   - deduplicated: each achievement id is announced at most once per
#     session; at most MAX_QUEUE notices wait, the rest are dropped (the
#     Progress screen always lists every earned achievement)
#   - stores the English source name and re-renders it on a language change,
#     so switching language never replays or re-awards anything
#   - reports the screen area it occupies (get_occupied_rect, area_changed),
#     so the run HUD can keep its centre notifications clear of it
# The service decides WHETHER to announce (never for tainted runs, never
# under a debug/test lease unless the lease explicitly enables it).
# ---------------------------------------------------------------------------

# Emitted when the notice appears, disappears or changes size.
signal area_changed

const SHOW_SECONDS := 3.5
const FADE_SECONDS := 0.4
const MAX_QUEUE := 8

# Pending notices: {"id": StringName, "name": String (source message)}.
var queue: Array[Dictionary] = []
# Achievement id -> true for every id announced this session.
var announced: Dictionary = {}
var shown_count: int = 0
var dropped_count: int = 0
var _current: Dictionary = {}
var _root: Control
var _panel: PanelContainer
var _label: Label
var _tween: Tween


func _ready() -> void:
	layer = 90
	process_mode = Node.PROCESS_MODE_ALWAYS
	_root = Control.new()
	_root.name = "BannerRoot"
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.focus_mode = Control.FOCUS_NONE
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_root)
	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.focus_mode = Control.FOCUS_NONE
	_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_panel.offset_top = 16.0
	_panel.offset_right = -16.0
	_panel.custom_minimum_size = Vector2(320, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.09, 0.055, 0.04, 0.92)
	style.border_color = Color(1.0, 0.77, 0.38)
	style.set_border_width_all(2)
	style.set_corner_radius_all(8)
	style.content_margin_left = 14.0
	style.content_margin_right = 14.0
	style.content_margin_top = 8.0
	style.content_margin_bottom = 8.0
	_panel.add_theme_stylebox_override("panel", style)
	_root.add_child(_panel)
	_label = Label.new()
	_label.name = "Text"
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_label.custom_minimum_size = Vector2(292, 0)
	_label.add_theme_font_size_override("font_size", 18)
	_label.add_theme_color_override("font_color", Color(1.0, 0.86, 0.55))
	_panel.add_child(_label)
	_panel.hide()
	_panel.resized.connect(_on_area_changed)
	_panel.visibility_changed.connect(_on_area_changed)
	var locale := get_node_or_null(^"/root/GameLocale")
	if locale != null:
		locale.connect(&"locale_changed", _on_locale_changed)


func _exit_tree() -> void:
	var locale := get_node_or_null(^"/root/GameLocale")
	if locale != null and locale.is_connected(&"locale_changed", _on_locale_changed):
		locale.disconnect(&"locale_changed", _on_locale_changed)


func announce(achievement_id: StringName, source_name: String) -> bool:
	if announced.has(achievement_id):
		return false
	if queue.size() >= MAX_QUEUE:
		dropped_count += 1
		return false
	announced[achievement_id] = true
	queue.append({"id": achievement_id, "name": source_name})
	if _current.is_empty():
		_show_next()
	return true


func clear() -> void:
	# Lease boundaries: nothing from a developer/test session lingers.
	_kill_tween()
	queue.clear()
	announced.clear()
	_current = {}
	if _panel != null:
		_panel.hide()


func is_showing() -> bool:
	return _panel != null and _panel.visible


func get_text() -> String:
	return _label.text if _label != null else ""


func get_occupied_rect() -> Rect2:
	# The shown notice in viewport (canvas) coordinates; empty while hidden.
	# Read-only: it never changes the notice, its queue or its timing.
	if _panel == null or not _panel.is_visible_in_tree():
		return Rect2()
	return _panel.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, _panel.size)


func _on_area_changed() -> void:
	area_changed.emit()


func _show_next() -> void:
	_kill_tween()
	if queue.is_empty():
		_current = {}
		_panel.hide()
		return
	_current = queue.pop_front()
	shown_count += 1
	_render()
	_panel.modulate.a = 1.0
	_panel.show()
	if not is_inside_tree():
		return
	_tween = create_tween()
	_tween.tween_interval(SHOW_SECONDS)
	_tween.tween_property(_panel, "modulate:a", 0.0, FADE_SECONDS)
	_tween.tween_callback(_show_next)


func _render() -> void:
	if _current.is_empty():
		return
	_label.text = LocText.tr_format("Achievement earned: {name}", {"name": LocText.msg(String(_current.get("name", "")))})


func _on_locale_changed(_locale: String) -> void:
	_render()


func _kill_tween() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = null
