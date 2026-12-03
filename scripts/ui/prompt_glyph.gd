class_name PromptGlyph
extends Control

# ---------------------------------------------------------------------------
# PromptGlyph: one button prompt drawn in code. No image files: simple
# original shapes keep every family readable at small sizes and make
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
#   system    small pill with text ("+", "Start", "View"), or a vector icon
#             of the real button when the prompt carries a system symbol:
#               xbox_menu            round button, three horizontal lines
#               playstation_options  slim capsule tilted like the DualSense
#                                    Options button, three horizontal lines
# Meaning never depends on colour alone: every glyph has a text label or a
# distinct symbol/shape. Colours are neutral sand tones for all families.
#
# TEXT CENTERING
# Labels are centred on the frame from MEASURED text, identically for every
# family and shape (no per-family offsets):
#   horizontal  centre of the ink box of the shaped glyph outlines
#   vertical    centre of the band from the highest ink point down to the
#               baseline; descenders (the "p" in "Space") hang below it, and
#               text that sits entirely above the baseline ("+", "-") is
#               centred on its own ink
# The ink box comes from the TextServer glyph contours of the actual font
# and size. When contours are unavailable (bitmap fonts) or implausible, the
# font's own ascent/descent/advance centre the line box instead. Results are
# cached per font, size and text. The frame size never depends on this.
#
# The glyph follows an ACTION, not a fixed button: it asks GameInput for the
# action's current prompt and redraws when the device mode, prompt family,
# bindings or language change. Set `slot`/`force_pad` to show one specific
# binding slot (Controls menu) instead of the live device, or call
# show_prompt() to draw one fixed descriptor (visual fixtures).
# ---------------------------------------------------------------------------

const FILL := Color(0.16, 0.11, 0.07, 0.95)
const BORDER := Color(1.0, 0.85, 0.55)
const INK := Color(1.0, 0.95, 0.84)
const ACTIVE := Color(1.0, 0.78, 0.36)
const MUTED := Color(0.55, 0.47, 0.38)
const METRICS_GLYPH_BOUNDS := "glyph_bounds"
const METRICS_FONT := "font_metrics"
const TEXT_CACHE_LIMIT := 512
# Tilt of the DualSense Options capsule (top leans outward to the right).
const OPTIONS_TILT_DEGREES := 12.0

@export var action: StringName = &"menu_confirm"
# -1 follows the live device, 0 keyboard/mouse, 1 controller.
@export var force_pad: int = -1
# Non-empty: show this rebindable slot (&"key" / &"pad") of `action`.
@export var slot: StringName = &""
@export var glyph_height: float = 26.0

var prompt: Dictionary = {}
var _font_size: int = 14
var _fixed_prompt: Dictionary = {}

static var _text_cache: Dictionary = {}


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
	_fixed_prompt = {}
	refresh()


func show_prompt(descriptor: Dictionary) -> void:
	# Draw one fixed PromptCatalog descriptor instead of following an action
	# (visual fixtures and documentation captures). An empty Dictionary
	# returns to following `action`.
	_fixed_prompt = descriptor.duplicate(true)
	refresh()


func refresh() -> void:
	# Before entering the tree there is no autoload to ask; _ready() refreshes.
	if not is_inside_tree():
		return
	var service := _service()
	if not _fixed_prompt.is_empty():
		prompt = _fixed_prompt
	elif service == null:
		prompt = PromptCatalog.unbound_prompt()
	elif slot != &"":
		prompt = service.call(&"get_binding_prompt", slot, action)
	else:
		prompt = service.call(&"get_action_prompt", action, force_pad)
	_font_size = maxi(9, roundi(glyph_height * 0.5))
	custom_minimum_size = Vector2(_width(), glyph_height)
	var spoken := PromptCatalog.accessible_name(prompt)
	tooltip_text = spoken
	if "accessibility_name" in self:
		set(&"accessibility_name", spoken)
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


func get_symbol() -> String:
	return String(prompt.get("symbol", ""))


func _service() -> Node:
	return get_node_or_null(^"/root/GameInput")


func _width() -> float:
	var shape := String(prompt.get("shape", ""))
	if shape == "face" or shape == "stick" or shape == "dpad":
		return glyph_height
	if shape == "system" and not get_symbol().is_empty():
		return glyph_height
	var font := get_theme_default_font()
	var text_width := font.get_string_size(get_label_text(), HORIZONTAL_ALIGNMENT_LEFT, -1, _font_size).x
	return maxf(glyph_height, text_width + glyph_height * 0.6)


func get_frame_rect() -> Rect2:
	return Rect2(Vector2.ZERO, Vector2(custom_minimum_size.x, glyph_height))


func _draw() -> void:
	var area := get_frame_rect()
	var shape := String(prompt.get("shape", ""))
	var center := area.get_center()
	var radius := glyph_height * 0.46
	match shape:
		"face":
			draw_circle(center, radius, FILL)
			draw_arc(center, radius, 0.0, TAU, 32, BORDER, 2.0, true)
			var symbol := get_symbol()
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
		"system":
			if not get_symbol().is_empty():
				_draw_system_symbol(get_symbol(), center, radius)
			else:
				_draw_box(area.grow(-1.0), FILL, BORDER, 9.0)
				_draw_centered_text(get_label_text(), center)
		_:
			var corner := 9.0 if shape == "shoulder" else 4.0
			_draw_box(area.grow(-1.0), FILL, BORDER, corner)
			_draw_centered_text(get_label_text(), center)


func _draw_box(rect: Rect2, fill: Color, border: Color, corner: float) -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.set_border_width_all(2)
	style.set_corner_radius_all(roundi(corner))
	draw_style_box(style, rect)


# ------------------------------------------------------------- text --

func _draw_centered_text(value: String, center: Vector2, color: Color = INK) -> void:
	if value.is_empty():
		return
	var font := get_theme_default_font()
	draw_string(font, text_origin(value, center), value, HORIZONTAL_ALIGNMENT_LEFT, -1, _font_size, color)


func text_origin(value: String, center: Vector2) -> Vector2:
	# Baseline-left position that centres `value` on `center` (see TEXT
	# CENTERING). The baseline is snapped to whole pixels for crisp text.
	var metrics := measure_text(value)
	var ink: Rect2 = metrics["ink"]
	var band: Vector2 = metrics["band"]
	return Vector2(center.x - (ink.position.x + ink.size.x * 0.5), roundf(center.y - (band.x + band.y) * 0.5))


func measure_text(value: String) -> Dictionary:
	return measure_text_with(get_theme_default_font(), value, _font_size)


static func measure_text_with(font: Font, value: String, font_size: int) -> Dictionary:
	# {"ink": Rect2 relative to (pen start, baseline) in screen orientation,
	#  "band": Vector2(top, bottom) used for vertical centring,
	#  "advance": total advance width, "source": METRICS_*}
	var key := "%d|%d|%s" % [font.get_instance_id(), font_size, value]
	if _text_cache.has(key):
		return _text_cache[key]
	var ascent := font.get_ascent(font_size)
	var descent := font.get_descent(font_size)
	var advance := font.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var result := {"ink": Rect2(0.0, -ascent, advance, ascent + descent), "band": Vector2(-ascent, descent),
		"advance": advance, "source": METRICS_FONT}
	var ink := _glyph_ink_bounds(font, value, font_size)
	var plausible := ink.size.x > 0.0 and ink.size.y > 0.0 \
		and ink.size.x <= advance + font_size * 0.5 and ink.size.y <= (ascent + descent) * 1.25
	if plausible:
		var top := ink.position.y
		var bottom := ink.end.y
		if top < 0.0 and bottom > 0.0:
			# Descenders hang below the centred band.
			bottom = 0.0
		result["ink"] = ink
		result["band"] = Vector2(top, bottom)
		result["source"] = METRICS_GLYPH_BOUNDS
	if _text_cache.size() >= TEXT_CACHE_LIMIT:
		_text_cache.clear()
	_text_cache[key] = result
	return result


static func _glyph_ink_bounds(font: Font, value: String, font_size: int) -> Rect2:
	# Union of the outline points of every shaped glyph, relative to the pen
	# start and baseline (y down). On-curve points sit on the outline
	# extrema of well-formed fonts, so this is the ink box. Returns an empty
	# Rect2 when no outline data exists.
	var server := TextServerManager.get_primary_interface()
	if server == null or value.is_empty():
		return Rect2()
	var line := TextLine.new()
	if not line.add_string(value, font, font_size):
		return Rect2()
	var glyphs: Array = server.shaped_text_get_glyphs(line.get_rid())
	var pen := 0.0
	var low := Vector2(INF, INF)
	var high := Vector2(-INF, -INF)
	var raw_y_low := INF
	var raw_y_high := -INF
	var xs := PackedFloat32Array()
	var ys := PackedFloat32Array()
	for item: Variant in glyphs:
		if not (item is Dictionary):
			continue
		var glyph: Dictionary = item
		var font_rid: RID = glyph.get("font_rid", RID())
		var offset: Vector2 = glyph.get("offset", Vector2.ZERO)
		var glyph_size := int(glyph.get("font_size", font_size))
		var glyph_advance := float(glyph.get("advance", 0.0))
		for _repeat in range(maxi(1, int(glyph.get("repeat", 1)))):
			if font_rid.is_valid():
				var contours: Dictionary = server.font_get_glyph_contours(font_rid, glyph_size, int(glyph.get("index", 0)))
				var points: PackedVector3Array = contours.get("points", PackedVector3Array())
				for point in points:
					xs.append(pen + offset.x + point.x)
					ys.append(offset.y + point.y)
					raw_y_low = minf(raw_y_low, point.y)
					raw_y_high = maxf(raw_y_high, point.y)
			pen += glyph_advance
	if xs.is_empty():
		return Rect2()
	# Outline coordinates are expected y-down (above the baseline negative).
	# Our labels always have most ink above the baseline; if the extremes say
	# otherwise the outline is y-up, so flip it.
	var flip := raw_y_low + raw_y_high > 0.0
	for index in range(xs.size()):
		var y := -ys[index] if flip else ys[index]
		low = Vector2(minf(low.x, xs[index]), minf(low.y, y))
		high = Vector2(maxf(high.x, xs[index]), maxf(high.y, y))
	return Rect2(low, high - low)


# ---------------------------------------------------------- symbols --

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


func _draw_system_symbol(symbol: String, center: Vector2, radius: float) -> void:
	# Simple vector recreations of real system-button icons (see the header
	# and PromptCatalog SYSTEM BUTTON ICONS). Every icon is drawn
	# symmetrically around `center`.
	var stroke := maxf(1.5, glyph_height * 0.075)
	match symbol:
		"xbox_menu":
			# Xbox Menu: a small round button printed with three equal
			# horizontal lines.
			draw_circle(center, radius, FILL)
			draw_arc(center, radius, 0.0, TAU, 32, BORDER, 2.0, true)
			_draw_three_lines(center, radius * 0.46, radius * 0.3, stroke)
		"playstation_options":
			# DualSense Options: a slim capsule beside the touch pad, slanted
			# with the pad's edge, printed with three horizontal lines.
			var capsule := Vector2(glyph_height * 0.56, glyph_height * 0.9)
			draw_set_transform(center, deg_to_rad(OPTIONS_TILT_DEGREES), Vector2.ONE)
			var style := StyleBoxFlat.new()
			style.bg_color = FILL
			style.border_color = BORDER
			style.set_border_width_all(2)
			style.set_corner_radius_all(roundi(capsule.x * 0.5))
			style.anti_aliasing = true
			draw_style_box(style, Rect2(-capsule * 0.5, capsule))
			_draw_three_lines(Vector2.ZERO, capsule.x * 0.26, capsule.y * 0.17, stroke)
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		_:
			draw_circle(center, radius, FILL)
			draw_arc(center, radius, 0.0, TAU, 32, BORDER, 2.0, true)


func _draw_three_lines(center: Vector2, half_length: float, spacing: float, stroke: float) -> void:
	for row in [-1.0, 0.0, 1.0]:
		var y: float = center.y + spacing * float(row)
		draw_line(Vector2(center.x - half_length, y), Vector2(center.x + half_length, y), INK, stroke, true)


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
