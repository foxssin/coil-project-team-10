class_name PromptBar
extends HFlowContainer

# ---------------------------------------------------------------------------
# PromptBar: a row of "glyph + verb" hints such as  (A) Select   (B) Back.
# It replaces hard-coded hint strings like "Esc to continue": every glyph
# follows the action's CURRENT binding and device, and every verb is a
# source message translated at display. An HFlowContainer wraps to a second
# line instead of overflowing narrow (640 px) windows or long translations.
#
# Usage:
#   var bar := PromptBar.new()
#   bar.set_entries([[&"menu_confirm", "Select"], [&"menu_back", "Back"]])
# An optional third element forces the device of that glyph (PromptGlyph
# force_pad: 0 keyboard/mouse, 1 controller), e.g. [&"pause", "Cancel", 1]
# always shows the controller's pause button.
# The verb strings must be in the catalog (they are LocText.mark()ed where
# they are declared so the coverage scan finds them).
# ---------------------------------------------------------------------------

@export var glyph_height: float = 24.0
@export var font_size: int = 15
@export var text_color: Color = Color(0.86, 0.79, 0.67)

var entries: Array = []


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	alignment = FlowContainer.ALIGNMENT_CENTER
	add_theme_constant_override("h_separation", 14)
	add_theme_constant_override("v_separation", 4)
	var locale := get_node_or_null(^"/root/GameLocale")
	if locale != null:
		locale.connect(&"locale_changed", _on_locale_changed)
	_rebuild()


func _exit_tree() -> void:
	var locale := get_node_or_null(^"/root/GameLocale")
	if locale != null and locale.is_connected(&"locale_changed", _on_locale_changed):
		locale.disconnect(&"locale_changed", _on_locale_changed)


func set_entries(new_entries: Array) -> void:
	# new_entries: [[action StringName, verb source message], ...]
	entries = new_entries.duplicate(true)
	if is_inside_tree():
		_rebuild()


func _on_locale_changed(_locale: String) -> void:
	_rebuild()


func get_verb_labels() -> PackedStringArray:
	# Rendered verbs (validation reads these to check live language refresh).
	var result := PackedStringArray()
	for child in get_children():
		var label := child.get_node_or_null(^"Verb") as Label
		if label != null:
			result.append(label.text)
	return result


func get_glyphs() -> Array[PromptGlyph]:
	# The glyph of every entry, in order (validation reads their prompts).
	var result: Array[PromptGlyph] = []
	for child in get_children():
		var glyph := child.get_node_or_null(^"Glyph") as PromptGlyph
		if glyph != null:
			result.append(glyph)
	return result


func _rebuild() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	for entry: Variant in entries:
		if not (entry is Array) or (entry as Array).size() < 2:
			continue
		var pair: Array = entry
		var item := HBoxContainer.new()
		item.mouse_filter = Control.MOUSE_FILTER_IGNORE
		item.add_theme_constant_override("separation", 6)
		var glyph := PromptGlyph.new()
		glyph.glyph_height = glyph_height
		glyph.action = StringName(pair[0])
		if pair.size() > 2 and (pair[2] is int):
			glyph.force_pad = int(pair[2])
		glyph.name = "Glyph"
		glyph.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		item.add_child(glyph)
		var verb := Label.new()
		verb.name = "Verb"
		verb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		# The verb is translated here; disable the automatic re-translation of
		# the already translated text.
		verb.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		verb.text = LocText.translate(String(pair[1]))
		verb.add_theme_font_size_override("font_size", font_size)
		verb.add_theme_color_override("font_color", text_color)
		verb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		item.add_child(verb)
		add_child(item)
