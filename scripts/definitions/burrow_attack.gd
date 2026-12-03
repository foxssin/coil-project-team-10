class_name BurrowAttack
extends SpecialistAttack

# ---------------------------------------------------------------------------
# BurrowAttack: tuning of the Burrowing Scorpion
# (scripts/enemies/burrowing_scorpion.gd).
#
#   SURFACE  walks at the enemy's movement_speed; hittable; its body infects
#            on contact like any zombie.
#   BURROW   only between burrow_min_distance and burrow_max_distance, after
#            min_visible_seconds on screen, off cooldown and with a budget
#            slot. The emerge point (the player's position NOW, at most
#            max_tunnel_distance away) is FIXED and marked at once. It sinks
#            for burrow_seconds: untargetable, harmless.
#   TUNNEL   travels underground to the emerge point at tunnel_speed. A
#            moving sand mound and a dust trail show it. Untargetable,
#            harmless.
#   WARNING  waits under the fixed point for warning_seconds; the marker
#            fills. Untargetable, harmless.
#   EMERGE   rises for emerge_seconds: hittable, harmless.
#   WINDUP   raises its tail for windup_seconds: hittable, harmless.
#   STRIKE   the marked circle infects for strike_seconds.
#   RECOVER  hittable and harmless for recovery_seconds, then SURFACE.
# The whole buried part is bounded by max_hidden_seconds; if it were ever
# exceeded the scorpion surfaces at once and SKIPS its strike (never a lock,
# never an unwarned hit).
# ---------------------------------------------------------------------------

@export var burrow_min_distance: float = 3.5
@export var burrow_max_distance: float = 11.0
@export var burrow_seconds: float = 0.5
@export var tunnel_speed: float = 7.0
@export var max_tunnel_distance: float = 10.0
@export var emerge_seconds: float = 0.4
@export var windup_seconds: float = 0.45
@export var max_hidden_seconds: float = 4.5
@export var burrow_sound: StringName = &""
@export var emerge_sound: StringName = &""

const HARD_MAX_TUNNEL_SPEED := 10.0
const HARD_MAX_TUNNEL_DISTANCE := 12.0
const HARD_MAX_HIDDEN_SECONDS := 8.0


func _new_copy() -> SpecialistAttack:
	return BurrowAttack.new()


func _sanitize_into(copy: SpecialistAttack) -> void:
	super(copy)
	var burrow := copy as BurrowAttack
	if burrow == null:
		return
	burrow.burrow_min_distance = finite_clamp(burrow_min_distance, 1.0, 10.0, 3.5)
	burrow.burrow_max_distance = finite_clamp(burrow_max_distance, burrow.burrow_min_distance, 16.0, 11.0)
	burrow.burrow_seconds = finite_clamp(burrow_seconds, 0.2, 2.0, 0.5)
	burrow.tunnel_speed = finite_clamp(tunnel_speed, 2.0, HARD_MAX_TUNNEL_SPEED, 7.0)
	burrow.max_tunnel_distance = finite_clamp(max_tunnel_distance, 1.0, HARD_MAX_TUNNEL_DISTANCE, 10.0)
	burrow.emerge_seconds = finite_clamp(emerge_seconds, 0.2, 2.0, 0.4)
	burrow.windup_seconds = finite_clamp(windup_seconds, 0.2, 2.0, 0.45)
	burrow.burrow_sound = burrow_sound
	burrow.emerge_sound = emerge_sound
	# The bound always leaves room for a full burrow, tunnel and warning, so
	# the safety exit can never cut a legitimate attack short.
	var needed := burrow.burrow_seconds + burrow.max_tunnel_distance / burrow.tunnel_speed \
		+ burrow.warning_seconds + 0.25
	burrow.max_hidden_seconds = finite_clamp(max_hidden_seconds, needed, maxf(needed, HARD_MAX_HIDDEN_SECONDS), needed)


func get_tunnel_seconds(distance: float) -> float:
	# Underground travel time for `distance` metres (never instant).
	return maxf(0.2, maxf(0.0, distance) / maxf(tunnel_speed, 0.001))
