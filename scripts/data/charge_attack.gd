class_name ChargeAttack
extends Resource

# ---------------------------------------------------------------------------
# ChargeAttack: tuning for a telegraphed, COMMITTED directional sprint
# (package 2; used by the Infected Jackal, reusable by a future boss).
#
# OWNERSHIP
# Shared, read-only data referenced by EnemyDefinition.charge_attack. The
# enemy script that performs the attack (scripts/enemies/jackal_enemy.gd)
# reads these values once in _ready() through sanitized(); nothing writes to
# the resource at runtime, so every Jackal shares one file safely.
#
# THE ATTACK, STEP BY STEP (see jackal_enemy.gd for the state machine)
#   1. APPROACH / CIRCLE  get within circle_radius and orbit the player.
#   2. TELEGRAPH  only when the attacker is ON SCREEN (for at least
#                 min_visible_seconds) and within trigger_distance. The aim is
#                 SNAPSHOTTED at the start and a ground lane of lane_width x
#                 charge_distance shows exactly where the sprint will go. The
#                 attacker stands still for telegraph_seconds: this is the
#                 player's reaction window (8 m/s x 0.7 s = 5.6 m of movement,
#                 far more than the lane is wide).
#   3. CHARGE     straight along the snapshot (NOT homing) at charge_speed
#                 until charge_distance is covered, a wall stops it or a
#                 knockback of at least stagger_knockback staggers it.
#   4. RECOVER    nearly still for recover_seconds: the punish window.
#   Then the next charge waits at least cooldown_seconds.
# Contact during any state uses the normal infection pipeline (one hit, then
# the global hit immunity); a charge never deals extra damage or kills.
#
# HARD BOUNDS (independent of the data, applied by sanitized())
# Speeds and distances are clamped so that no data file can make a charge
# unreadable: at most HARD_MAX_CHARGE_SPEED m/s over HARD_MAX_CHARGE_DISTANCE,
# and a telegraph of at least HARD_MIN_TELEGRAPH seconds.
# ---------------------------------------------------------------------------

# Distance at which the attacker stops approaching and starts circling.
@export var circle_radius: float = 5.5
# Orbit speed while circling (m/s). The approach uses the enemy's movement_speed.
@export var circle_speed: float = 3.4
# Random circling time before a charge may be considered (seconds, min..max).
@export var circle_time_min: float = 0.9
@export var circle_time_max: float = 1.8
# The telegraph only starts within this distance of the player.
@export var trigger_distance: float = 8.0
# ... and only after the attacker has been on screen this long (seconds).
@export var min_visible_seconds: float = 0.35
# Pixels the attacker must be inside the viewport edge to count as visible.
@export var screen_margin: float = 40.0
# Reaction window: standing still while the lane is shown (seconds).
@export var telegraph_seconds: float = 0.7
@export var charge_speed: float = 12.0
@export var charge_distance: float = 8.0
@export var lane_width: float = 1.0
@export var recover_seconds: float = 0.9
# Minimum time from the end of one charge to the next telegraph (seconds).
@export var cooldown_seconds: float = 2.6
# A knockback impulse at least this strong (after resistance) interrupts a
# charge and sends the attacker straight to RECOVER (Saber, Stopping Power).
@export var stagger_knockback: float = 2.5
# At most this many attackers (of ANY type using a ChargeAttack) may be in
# TELEGRAPH or CHARGE at the same time; the others keep circling.
@export var max_concurrent_attackers: int = 3

const HARD_MAX_CHARGE_SPEED := 14.0
const HARD_MAX_CHARGE_DISTANCE := 10.0
const HARD_MIN_TELEGRAPH := 0.45
const HARD_MAX_CONCURRENT := 6


func sanitized() -> ChargeAttack:
	# A clamped COPY; the shared resource is left untouched.
	var copy := ChargeAttack.new()
	copy.circle_radius = _finite_clamp(circle_radius, 2.0, 12.0, 5.5)
	copy.circle_speed = _finite_clamp(circle_speed, 0.5, 6.0, 3.4)
	copy.circle_time_min = _finite_clamp(circle_time_min, 0.1, 10.0, 0.9)
	copy.circle_time_max = _finite_clamp(circle_time_max, copy.circle_time_min, 10.0, 1.8)
	copy.trigger_distance = _finite_clamp(trigger_distance, 2.0, 12.0, 8.0)
	copy.min_visible_seconds = _finite_clamp(min_visible_seconds, 0.0, 5.0, 0.35)
	copy.screen_margin = _finite_clamp(screen_margin, 0.0, 300.0, 40.0)
	copy.telegraph_seconds = _finite_clamp(telegraph_seconds, HARD_MIN_TELEGRAPH, 3.0, 0.7)
	copy.charge_speed = _finite_clamp(charge_speed, 1.0, HARD_MAX_CHARGE_SPEED, 12.0)
	copy.charge_distance = _finite_clamp(charge_distance, 1.0, HARD_MAX_CHARGE_DISTANCE, 8.0)
	copy.lane_width = _finite_clamp(lane_width, 0.3, 3.0, 1.0)
	copy.recover_seconds = _finite_clamp(recover_seconds, 0.1, 5.0, 0.9)
	copy.cooldown_seconds = _finite_clamp(cooldown_seconds, 0.5, 20.0, 2.6)
	copy.stagger_knockback = _finite_clamp(stagger_knockback, 0.1, 12.0, 2.5)
	copy.max_concurrent_attackers = clampi(max_concurrent_attackers, 1, HARD_MAX_CONCURRENT)
	return copy


func get_charge_seconds() -> float:
	# Nominal sprint duration; the state machine adds a small safety margin.
	return charge_distance / maxf(charge_speed, 0.001)


static func _finite_clamp(value: float, low: float, high: float, fallback: float) -> float:
	if not is_finite(value):
		return clampf(fallback, low, high)
	return clampf(value, low, high)
