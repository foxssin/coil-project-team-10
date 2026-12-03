class_name PromptGlyph
extends Control

# ---------------------------------------------------------------------------
# PromptGlyph: one button prompt drawn in code (Package 11). No image files:
# simple original shapes keep every family readable at small sizes and make
# replacement art optional rather than required.
#
#   face      round button: a letter (Xbox/Nintendo/Steam) or a drawn symbol
#             (PlayStation cross/circle/square/triangle); the generic family
#             draws a 4-dot diamond with the used position filled
#   shoulder  wide rounded tab ("LB", "R1", "R")
#   trigger   tab with a slanted top ("RT", "L2", "ZR")
#   stick     ring with "L"/"R" (and a direction notch when relevant)
#   dpad      plus sign with the used arm filled
#   key/mouse key cap with its label ("W", "Space", "LMB")
#   system    small pill ("Menu", "Options", "+")
# Meaning never depends on colour alone: every glyph has a text label or a
# distinct symbol/shape. Colours are neutral sand tones for all families.
#
# The glyph follows an ACTION, not a fixed button: it asks GameInput for the
# action's current prompt and redraws when the device mode, prompt family,
# bindings or language change. Set `slot`/`force_pad` to show one specific
# binding slot (Controls menu) instead of the live device.
# ---------------------------------------------------------------------------

const FILL := Color(0.16, 0.11, 0.07, 0.95)
const BORDER := Color(1.0, 0.85, 0.55)
const INK := Color(1.0, 0.95, 0.84)
const ACTIVE := Color(1.0, 0.78, 0.36)
const MUTED := Color(0.55, 0.47, 0.38)

@export var action: StringName = &"menu_confirm"
# -1 follows the live device, 0 keyboard/mouse, 1 controller.
@export var force_pad: int = -1
# Non-empty: show this rebindable slot (&"key" / &"pad") of `action`.
@export var slot: StringName = &""
@export var glyph_height: float = 26.0

var prompt: Dictionary = {}
var _font_size: int = 14


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var service := _service()
	if service != null:
		service.connect(&"prompts_changed", refresh)
	var locale := get_node_or_null(^"/root/GameLocale")
	if locale != null:
		locale.connect(&"locale_changed", _on_locale_changed)
	refresh()


func _exit_tree() -> void:
	var service := _service()
	if service != null and service.is_connected(&"prompts_changed", refresh):
		service.disconnect(&"prompts_changed", refresh)
	var locale := get_node_or_null(^"/root/GameLocale")
	if locale != null and locale.is_connected(&"locale_changed", _on_locale_changed):
		locale.disconnect(&"locale_changed", _on_locale_changed)


func configure(new_action: StringName, new_force_pad: int = -1, new_slot: StringName = &"") -> void:
	action = new_action
	force_pad = new_force_pad
	slot = new_slot
	refresh()


func refresh() -> void:
	# Before entering the tree there is no autoload to ask; _ready() refreshes.
	if not is_inside_tree():
		return
	var service := _service()
	if service == null:
		prompt = PromptCatalog.unbound_prompt()
	elif slot != &"":
		prompt = service.call(&"get_binding_prompt", slot, action)
	else:
		prompt = service.call(&"get_action_prompt", action, force_pad)
	_font_size = maxi(9, roundi(glyph_height * 0.5))
	custom_minimum_size = Vector2(_width(), glyph_height)
	tooltip_text = PromptCatalog.translate_name(prompt)
	queue_redraw()


func _on_locale_changed(_locale: String) -> void:
	refresh()


func get_label_text() -> String:
	# Text shown on the glyph (tests and accessibility helpers read this).
	var label := String(prompt.get("label", ""))
	var shape := String(prompt.get("shape", ""))
	if shape in ["key", "mouse", "unbound"]:
		return LocText.translate(label, LocText.INPUT_CONTEXT)
	return label


func _service() -> Node:
	return get_node_or_null(^"/root/GameInput")


func _width() -> float:
	var shape := String(prompt.get("shape", ""))
	if shape == "face" or shape == "stick" or shape == "dpad":
		return glyph_height
	var font := get_theme_default_font()
	var text_width := font.get_string_size(get_label_text(), HORIZONTAL_ALIGNMENT_LEFT, -1, _font_size).x
	return maxf(glyph_height, text_width + glyph_height * 0.6)


func _draw() -> void:
	var area := Rect2(Vector2.ZERO, Vector2(custom_minimum_size.x, glyph_height))
	var shape := String(prompt.get("shape", ""))
	var center := area.get_center()
	var radius := glyph_height * 0.46
	match shape:
		"face":
			draw_circle(center, radius, FILL)
			draw_arc(center, radius, 0.0, TAU, 32, BORDER, 2.0, true)
			var symbol := String(prompt.get("symbol", ""))
			if not symbol.is_empty():
				_draw_symbol(symbol, center, radius * 0.5)
			elif String(prompt.get("label", "")).is_empty():
				_draw_position_diamond(String(prompt.get("position", "")), center, radius * 0.55)
			else:
				_draw_centered_text(get_label_text(), center)
		"stick":
			draw_circle(center, radius, FILL)
			draw_arc(center, radius, 0.0, TAU, 32, BORDER, 2.0, true)
			draw_arc(center, radius * 0.62, 0.0, TAU, 24, MUTED, 1.5, true)
			_draw_centered_text(get_label_text(), center)
		"dpad":
			_draw_dpad(String(prompt.get("position", "")), center, radius)
		"trigger":
			var points := PackedVector2Array([area.position + Vector2(area.size.x * 0.2, 1.0),
				area.position + Vector2(area.size.x - 1.0, 1.0), area.end - Vector2(1.0, 1.0),
				area.position + Vector2(1.0, area.size.y - 1.0), area.position + Vector2(1.0, area.size.y * 0.35)])
			draw_colored_polygon(points, FILL)
			var outline := points.duplicate()
			outline.append(points[0])
			draw_polyline(outline, BORDER, 2.0, true)
			_draw_centered_text(get_label_text(), center)
		"unbound":
			_draw_box(area.grow(-1.0), FILL, MUTED, 4.0)
			_draw_centered_text(get_label_text(), center, MUTED)
		_:
			var corner := 9.0 if shape in ["shoulder", "system"] else 4.0
			_draw_box(area.grow(-1.0), FILL, BORDER, corner)
			_draw_centered_text(get_label_text(), center)


func _draw_box(rect: Rect2, fill: Color, border: Color, corner: float) -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.set_border_width_all(2)
	style.set_corner_radius_all(roundi(corner))
	draw_style_box(style, rect)


func _draw_centered_text(value: String, center: Vector2, color: Color = INK) -> void:
	var font := get_theme_default_font()
	var text_size := font.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, _font_size)
	var baseline := center + Vector2(-text_size.x * 0.5, font.get_ascent(_font_size) * 0.5 - 1.0)
	draw_string(font, baseline, value, HORIZONTAL_ALIGNMENT_LEFT, -1, _font_size, color)


func _draw_symbol(symbol: String, center: Vector2, half: float) -> void:
	# Original simple shapes for the PlayStation-style face symbols.
	match symbol:
		"cross":
			draw_line(center + Vector2(-half, -half), center + Vector2(half, half), INK, 2.5, true)
			draw_line(center + Vector2(-half, half), center + Vector2(half, -half), INK, 2.5, true)
		"circle":
			draw_arc(center, half, 0.0, TAU, 24, INK, 2.5, true)
		"square":
			draw_rect(Rect2(center - Vector2(half, half), Vector2(half, half) * 2.0), INK, false, 2.5)
		"triangle":
			var points := PackedVector2Array([center + Vector2(0.0, -half * 1.1),
				center + Vector2(half * 1.05, half * 0.8), center + Vector2(-half * 1.05, half * 0.8),
				center + Vector2(0.0, -half * 1.1)])
			draw_polyline(points, INK, 2.5, true)


func _draw_position_diamond(position_name: String, center: Vector2, spread: float) -> void:
	# Generic family: four dots, the used physical position filled.
	var offsets := {"north": Vector2(0, -1), "south": Vector2(0, 1), "west": Vector2(-1, 0), "east": Vector2(1, 0)}
	for key: String in offsets:
		var point: Vector2 = center + (offsets[key] as Vector2) * spread
		if key == position_name:
			draw_circle(point, spread * 0.45, ACTIVE)
		else:
			draw_arc(point, spread * 0.38, 0.0, TAU, 12, INK, 1.5, true)


func _draw_dpad(direction: String, center: Vector2, radius: float) -> void:
	var arm := radius * 0.38
	var arms := {"north": Rect2(center + Vector2(-arm, -radius), Vector2(arm * 2.0, radius - arm)),
		"south": Rect2(center + Vector2(-arm, arm), Vector2(arm * 2.0, radius - arm)),
		"west": Rect2(center + Vector2(-radius, -arm), Vector2(radius - arm, arm * 2.0)),
		"east": Rect2(center + Vector2(arm, -arm), Vector2(radius - arm, arm * 2.0))}
	draw_rect(Rect2(center - Vector2(arm, arm), Vector2(arm, arm) * 2.0), FILL)
	for key: String in arms:
		var rect: Rect2 = arms[key]
		draw_rect(rect, ACTIVE if key == direction else FILL)
		draw_rect(rect, BORDER, false, 1.5)
