class_name MeleeArc
extends RefCounted

# ---------------------------------------------------------------------------
# MeleeArc: the ONE definition of "is this target inside a melee swing?"
# (Package 11, extracted unchanged from arena.gd _perform_melee).
#
# A swing is a horizontal circular SECTOR around the attacker's centre:
#   - distance is measured on the XZ plane from the attacker's centre to the
#     target's centre and must be <= reach + radius_bonus, where radius_bonus
#     is the target's get_hit_radius_bonus() (wide bosses: the reach then
#     ends at their SURFACE, e.g. Dune Abomination +0.65 m);
#   - the angle between the aim and the target must be <= arc/2; an arc of
#     360 degrees or more (Whirlwind) skips the angle test;
#   - a target at (almost) the exact centre always counts.
# Arena uses it for the real hit test; melee_slash.gd draws the same reach
# and arc on the ground; validation measures against it independently.
# It never applies damage and never reads Player/Arena state.
# ---------------------------------------------------------------------------

const CENTRE_EPSILON_SQ := 0.001


static func contains(center: Vector3, direction: Vector3, target: Vector3, reach: float,
		arc_degrees: float, radius_bonus: float = 0.0) -> bool:
	var offset := target - center
	offset.y = 0.0
	var limit := maxf(0.0, reach + radius_bonus)
	if offset.length_squared() > limit * limit:
		return false
	if arc_degrees >= 360.0 or offset.length_squared() <= CENTRE_EPSILON_SQ:
		return true
	var aim := Vector3(direction.x, 0.0, direction.z)
	if aim.length_squared() <= 0.000001:
		return false
	return aim.normalized().dot(offset.normalized()) >= minimum_dot(arc_degrees)


static func minimum_dot(arc_degrees: float) -> float:
	# cos(half arc): the smallest dot product still inside the sector.
	return cos(deg_to_rad(clampf(arc_degrees, 0.0, 360.0) * 0.5))


static func edge_point(center: Vector3, direction: Vector3, reach: float, angle_degrees: float) -> Vector3:
	# A point at `reach` rotated by angle_degrees from the aim (validation and
	# visuals): +arc/2 and -arc/2 give the two edges of the sector.
	var aim := Vector3(direction.x, 0.0, direction.z).normalized()
	return center + aim.rotated(Vector3.UP, deg_to_rad(angle_degrees)) * reach
