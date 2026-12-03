extends Control

# ---------------------------------------------------------------------------
# Screen-edge arrow pointing at the cure the infected player should reach
# (package 1): the rescue carrier, or a cure lying on the ground.
#
# The arena decides WHAT to point at and projects it to screen coordinates
# (Camera3D.unproject_position); RunHUD forwards that here. This Control only
# draws. While the target is inside the visible area the arrow hides,
# because the target itself is marked in the world (the carrier's floating
# cross, the pickup's glowing cross). Off-screen, a triangle and a small
# "CURE" tag sit on the screen edge in the target's direction.
#
# Drawing uses _draw() primitives and the engine fallback font, so no
# texture or font file is needed. mouse_filter is IGNORE (set in the HUD
# scene): the arrow can never block aiming clicks.
#
# REUSE (package 3)
# RunHUD creates two more instances of this script for the boss (red
# "BOSS") and the oasis (cyan "OASIS 14m"). Only the colour and tag text
# differ; both default to the original cure arrow, so the scene's CureLocator
# looks and behaves exactly as before.
# ---------------------------------------------------------------------------

const EDGE_MARGIN := 46.0
const ARROW_SIZE := 18.0
const COLOR_RESCUE := Color(0.45, 1.0, 0.4)
const COLOR_OUTLINE := Color(0.05, 0.1, 0.03, 0.9)

# Arrow colour and tag text (package 3; defaults = the cure arrow).
var arrow_color: Color = COLOR_RESCUE
var label_text: String = LocText.mark("+ CURE")


func _notification(what: int) -> void:
	# Package 11: redraw the tag in the new language.
	if what == NOTIFICATION_TRANSLATION_CHANGED and target_active:
		queue_redraw()

var target_active := false
var target_screen := Vector2.ZERO
var _arrow_position := Vector2.ZERO
var _arrow_angle: float = 0.0


func set_target(active: bool, screen_position: Vector2) -> void:
	# Called by RunHUD every frame while playing; redraws only on change.
	var rect := Rect2(Vector2.ZERO, size).grow(-EDGE_MARGIN)
	var show_arrow := active and rect.has_area() and not rect.has_point(screen_position)
	if not show_arrow:
		if visible:
			hide()
		target_active = false
		return
	target_active = true
	target_screen = screen_position
	# Walk from the screen center towards the target and stop at the margin.
	var center := size * 0.5
	var direction := screen_position - center
	if direction.length_squared() < 0.0001:
		direction = Vector2.UP
	var scale_x := (rect.size.x * 0.5) / maxf(absf(direction.x), 0.0001)
	var scale_y := (rect.size.y * 0.5) / maxf(absf(direction.y), 0.0001)
	_arrow_position = center + direction * minf(scale_x, scale_y)
	_arrow_angle = direction.angle()
	if not visible:
		show()
	queue_redraw()


func _draw() -> void:
	if not target_active:
		return
	var forward := Vector2.from_angle(_arrow_angle)
	var side := forward.orthogonal()
	var tip := _arrow_position + forward * ARROW_SIZE
	var points := PackedVector2Array([
		tip,
		_arrow_position - forward * ARROW_SIZE * 0.6 + side * ARROW_SIZE * 0.8,
		_arrow_position - forward * ARROW_SIZE * 0.6 - side * ARROW_SIZE * 0.8,
	])
	draw_colored_polygon(points, arrow_color)
	var outline := points.duplicate()
	outline.append(points[0])
	draw_polyline(outline, COLOR_OUTLINE, 2.0)
	# A small "+ CURE" tag on the inner side of the arrow.
	var font := ThemeDB.fallback_font
	# Package 11: tags are source messages ("+ CURE", "BOSS") or text the HUD
	# already translated ("OASIS 14m"); tr() leaves translated text unchanged.
	var text := tr(label_text)
	var font_size := 14
	var text_size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	# Longer tags ("OASIS 14m") sit a little farther inside the screen; the
	# short "+ CURE" tag keeps its original 16 px offset.
	var label_center := _arrow_position - forward * (ARROW_SIZE + 16.0 + maxf(0.0, text_size.x - 50.0) * 0.5)
	var baseline := label_center + Vector2(-text_size.x * 0.5, text_size.y * 0.3)
	draw_string_outline(font, baseline, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, 4, COLOR_OUTLINE)
	draw_string(font, baseline, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, arrow_color)
