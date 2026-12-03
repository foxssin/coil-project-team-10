class_name DiveAttack
extends SpecialistAttack

# ---------------------------------------------------------------------------
# DiveAttack: tuning of the Carrion Vulture (scripts/enemies/carrion_vulture.gd).
#
#   APPROACH/CIRCLE  airborne (air_height), untargetable and harmless; orbits
#                    the player at orbit_radius for a seeded circle time.
#   WARNING          hovers; the landing point (the player's position at this
#                    moment, at most max_dive_distance from the vulture's ground
#                    point) is FIXED. A lane and a strike_radius circle fill for
#                    warning_seconds; trigger_distance limits when it may start.
#   DIVE             committed straight descent along the lane at dive_speed;
#                    still untargetable and harmless (the shadow and the
#                    altitude drop show where it goes).
#   STRIKE           lands: the circle infects for strike_seconds.
#   RECOVER          grounded, hittable, harmless for recovery_seconds.
#   ASCEND           lifts off for ascend_seconds (untargetable), then circles.
# Speeds and distances are hard bounded (see HARD_* below).
# ---------------------------------------------------------------------------

@export var orbit_radius: float = 7.0
@export var orbit_speed: float = 4.4
@export var circle_time_min: float = 1.4
@export var circle_time_max: float = 2.6
@export var trigger_distance: float = 11.0
# Visual flight height of the body (the collision root stays on the ground,
# inside the shared Y = 0.9 weapon plane).
@export var air_height: float = 3.0
@export var dive_speed: float = 12.0
@export var max_dive_distance: float = 9.0
@export var ascend_seconds: float = 0.5

const HARD_MAX_DIVE_SPEED := 15.0
const HARD_MAX_DIVE_DISTANCE := 12.0
const HARD_MAX_AIR_HEIGHT := 5.0


func _new_copy() -> SpecialistAttack:
	return DiveAttack.new()


func _sanitize_into(copy: SpecialistAttack) -> void:
	super(copy)
	var dive := copy as DiveAttack
	if dive == null:
		return
	dive.orbit_radius = finite_clamp(orbit_radius, 3.0, 14.0, 7.0)
	dive.orbit_speed = finite_clamp(orbit_speed, 0.5, 6.0, 4.4)
	dive.circle_time_min = finite_clamp(circle_time_min, 0.2, 10.0, 1.4)
	dive.circle_time_max = finite_clamp(circle_time_max, dive.circle_time_min, 10.0, 2.6)
	dive.trigger_distance = finite_clamp(trigger_distance, 2.0, 16.0, 11.0)
	dive.air_height = finite_clamp(air_height, 1.2, HARD_MAX_AIR_HEIGHT, 3.0)
	dive.dive_speed = finite_clamp(dive_speed, 2.0, HARD_MAX_DIVE_SPEED, 12.0)
	dive.max_dive_distance = finite_clamp(max_dive_distance, 1.0, HARD_MAX_DIVE_DISTANCE, 9.0)
	dive.ascend_seconds = finite_clamp(ascend_seconds, 0.2, 2.0, 0.5)


func get_dive_seconds(distance: float) -> float:
	# Nominal descent time for a lane of `distance` metres (never instant).
	return maxf(0.2, maxf(0.0, distance) / maxf(dive_speed, 0.001))
