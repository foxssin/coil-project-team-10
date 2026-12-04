class_name PromptLine
extends HBoxContainer

# ---------------------------------------------------------------------------
# PromptLine: ONE short localized sentence whose {input:action} placeholders
# are drawn as live PromptGlyphs instead of bracketed text, e.g. the HUD's
#   Sand Step (L2-glyph) : READY
# The sentence is a source message translated at display (LocText); the
# translator's word order decides where the glyph sits (split_inputs). Each
# glyph follows its action's CURRENT binding, device and family by itself
# (PromptGlyph listens to GameInput.prompts_changed); this line re-renders
# its text on a language change.
#
# set_message() may be called every frame: when only the text VALUES change
# (a cooldown counting down) the existing Labels are updated in place; nodes
# are rebuilt only when the segment structure (text/glyph order or actions)
# changes. get_plain_text() is the bracketed sentence ("Sand Step [L2]:
# READY") for tooltips, accessibility and validation, never for drawing.
# Every child ignores the mouse (HUD use).
# ---------------------------------------------------------------------------

@export var font_size: int = 14
@export var glyph_height: float = 20.0

var text_color: Color = Color(1.0, 0.94, 0.82)
var _source: String = ""
var _params: Dictionary = {}
var _context: String = ""
var _layout: Array = []
# Diagnostics: node rebuilds (validation checks per-frame updates stay cheap).
var rebuilds: int = 0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 5)
	var locale := get_node_or_null(^"/root/GameLocale")
	if locale != null:
		locale.connect(&"locale_changed", _on_locale_changed)
	_render()


func _exit_tree() -> void:
	var locale := get_node_or_null(^"/root/GameLocale")
	if locale != null and locale.is_connected(&"locale_changed", _on_locale_changed):
		locale.disconnect(&"locale_changed", _on_locale_changed)


func set_message(source: String, params: Dictionary = {}, context: String = "") -> void:
	if source == _source and params == _params and context == _context and not _layout.is_empty():
		return
	_source = source
	_params = params.duplicate(true)
	_context = context
	if is_inside_tree():
		_render()


func set_text_color(color: Color) -> void:
	if color == text_color:
		return
	text_color = color
	for label in get_text_labels():
		label.add_theme_color_override("font_color", color)


func get_source() -> String:
	return _source


func get_plain_text() -> String:
	# Bracketed accessible form (LocText.format resolves {input:x} to "[x]").
	return LocText.tr_format(_source, _params, _context)


func get_glyphs() -> Array[PromptGlyph]:
	var result: Array[PromptGlyph] = []
	for child in get_children():
		if child is PromptGlyph:
			result.append(child)
	return result


func get_text_labels() -> Array[Label]:
	var result: Array[Label] = []
	for child in get_children():
		if child is Label:
			result.append(child)
	return result


func get_segment_nodes() -> Array[Control]:
	# Children in drawing order (labels and glyphs), for layout validation.
	var result: Array[Control] = []
	for child in get_children():
		if child is Control and not (child as Control).is_queued_for_deletion():
			result.append(child)
	return result


func _on_locale_changed(_locale: String) -> void:
	_render()


func _render() -> void:
	if _source.is_empty():
		_clear()
		return
	var segments: Array = []
	for segment: Dictionary in LocText.split_inputs(_source, _params, _context):
		if segment.has("action") or not String(segment.get("text", "")).strip_edges().is_empty():
			segments.append(segment)
	var layout: Array = []
	for segment: Dictionary in segments:
		layout.append(StringName(segment.get("action", &"")))
	if layout != _layout or get_child_count() != segments.size():
		_rebuild(segments)
		_layout = layout
		return
	var children := get_children()
	for index in range(segments.size()):
		var segment: Dictionary = segments[index]
		if segment.has("text"):
			var label := children[index] as Label
			var text := String(segment.text).strip_edges()
			if label.text != text:
				label.text = text


func _clear() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	_layout = []


func _rebuild(segments: Array) -> void:
	_clear()
	rebuilds += 1
	for segment: Dictionary in segments:
		if segment.has("action"):
			var glyph := PromptGlyph.new()
			glyph.name = "Glyph%d" % get_child_count()
			glyph.glyph_height = glyph_height
			glyph.action = StringName(segment.action)
			glyph.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			add_child(glyph)
		else:
			var label := Label.new()
			label.name = "Text%d" % get_child_count()
			label.mouse_filter = Control.MOUSE_FILTER_IGNORE
			# Already translated here; no automatic re-translation.
			label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			label.text = String(segment.text).strip_edges()
			label.add_theme_font_size_override("font_size", font_size)
			label.add_theme_color_override("font_color", text_color)
			label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			add_child(label)
