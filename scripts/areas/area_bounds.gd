class_name AreaBounds
extends RefCounted

# ---------------------------------------------------------------------------
# AreaBounds: small, pure geometry helpers for BOUNDED areas (package 5).
#
# CONVENTION
# A bounded area is a Rect2 on the world X/Z plane: rect.position.x is the
# minimum X, rect.position.y the minimum Z, rect.size the width (X) and depth
# (Z). Heights are never part of the rect; callers pass the floor height.
# An EMPTY rect (no area) means "unbounded" (the endless desert): every
# helper then returns its input unchanged / true.
#
# WHY STATIC HELPERS
# The SpawnDirector, the BossDirector, the AreaController and the arena all
# need the same three questions ("is this point inside, with a margin?",
# "pull it inside", "find a point on a ring around X that is inside"). One
# implementation keeps them consistent and testable without nodes.
#
# BOUNDED LOOPS
# Every search below has a fixed number of samples (no "retry until valid"
# loop), so a degenerate rect or an extreme viewport can never hang a frame.
# ---------------------------------------------------------------------------

# Default distance kept from the walls for points that must be walkable.
const DEFAULT_MARGIN := 1.5
const RING_SAMPLES := 16


static func is_bounded(rect: Rect2) -> bool:
	return rect.has_area()


static func inner_rect(rect: Rect2, margin: float) -> Rect2:
	# The rect shrunk by margin on every side, never inverted: a margin larger
	# than half the size collapses to the centre line instead.
	var safe_margin := maxf(0.0, margin)
	var shrink_x := minf(safe_margin, rect.size.x * 0.5)
	var shrink_z := minf(safe_margin, rect.size.y * 0.5)
	return Rect2(rect.position + Vector2(shrink_x, shrink_z), rect.size - Vector2(shrink_x, shrink_z) * 2.0)


static func contains(rect: Rect2, point: Vector3, margin: float = 0.0) -> bool:
	# Inclusive test on X/Z. Unbounded areas contain every finite point.
	if not point.is_finite():
		return false
	if not is_bounded(rect):
		return true
	var inner := inner_rect(rect, margin)
	return point.x >= inner.position.x and point.x <= inner.end.x \
		and point.z >= inner.position.y and point.z <= inner.end.y


static func clamp_point(rect: Rect2, point: Vector3, margin: float = 0.0) -> Vector3:
	# The nearest point inside the shrunk rect (height unchanged).
	if not is_bounded(rect):
		return point
	var inner := inner_rect(rect, margin)
	var x := clampf(point.x if is_finite(point.x) else inner.get_center().x, inner.position.x, inner.end.x)
	var z := clampf(point.z if is_finite(point.z) else inner.get_center().y, inner.position.y, inner.end.y)
	return Vector3(x, point.y if is_finite(point.y) else 0.0, z)


static func ring_point(rect: Rect2, center: Vector3, radius: float, margin: float, start_angle: float) -> Variant:
	# The first of RING_SAMPLES evenly spaced points on a circle of `radius`
	# around `center` (starting at start_angle, radians) that lies inside the
	# shrunk rect. Returns a Vector3 at center's height, or null if none.
	# Deterministic and bounded: exactly RING_SAMPLES checks.
	for index in range(RING_SAMPLES):
		var angle := start_angle + TAU * float(index) / float(RING_SAMPLES)
		var candidate := Vector3(center.x + cos(angle) * radius, center.y, center.z + sin(angle) * radius)
		if contains(rect, candidate, margin):
			return candidate
	return null


static func best_ring_point(rect: Rect2, center: Vector3, radius: float, margin: float, start_angle: float) -> Vector3:
	# Like ring_point() but never fails: it tries the full radius, then 75%
	# and 50% of it, and finally falls back to the inside point FARTHEST from
	# `center` among the four shrunk corners and the centre (always inside).
	# Used for boss warnings/emergence and the arrival safety fallback.
	for scale in [1.0, 0.75, 0.5]:
		var found: Variant = ring_point(rect, center, radius * float(scale), margin, start_angle)
		if found is Vector3:
			return found
	return farthest_inside_point(rect, center, margin)


static func farthest_inside_point(rect: Rect2, from: Vector3, margin: float) -> Vector3:
	if not is_bounded(rect):
		return from
	var inner := inner_rect(rect, margin)
	var candidates := [
		inner.position, Vector2(inner.end.x, inner.position.y),
		Vector2(inner.position.x, inner.end.y), inner.end, inner.get_center(),
	]
	var best := Vector3(inner.get_center().x, from.y, inner.get_center().y)
	var best_distance := -1.0
	for corner in candidates:
		var point := Vector3((corner as Vector2).x, from.y, (corner as Vector2).y)
		var distance := Vector2(point.x - from.x, point.z - from.z).length_squared()
		if distance > best_distance:
			best_distance = distance
			best = point
	return best


static func distance_to_wall(rect: Rect2, origin: Vector3, direction: Vector3) -> float:
	# How far a ray from `origin` along the horizontal `direction` travels
	# before leaving the rect (INF when unbounded or no direction). An origin
	# outside the rect returns 0. Used to end the boss charge lane at a wall.
	if not is_bounded(rect):
		return INF
	var dir := Vector2(direction.x, direction.z)
	if dir.length_squared() < 0.000001:
		return INF
	dir = dir.normalized()
	# Inclusive bounds still check both axes. Sharing one far edge does not
	# make an origin outside the other axis a valid room position.
	if not contains(rect, origin):
		return 0.0
	var best := INF
	if dir.x > 0.000001:
		best = minf(best, (rect.end.x - origin.x) / dir.x)
	elif dir.x < -0.000001:
		best = minf(best, (rect.position.x - origin.x) / dir.x)
	if dir.y > 0.000001:
		best = minf(best, (rect.end.y - origin.z) / dir.y)
	elif dir.y < -0.000001:
		best = minf(best, (rect.position.y - origin.z) / dir.y)
	return maxf(0.0, best)
