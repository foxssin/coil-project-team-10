class_name SpecialistAttack
extends Resource

# ---------------------------------------------------------------------------
# SpecialistAttack: shared tuning of a telegraphed specialist enemy attack
# (Combat and Identity). Concrete modules extend it: DiveAttack (Carrion
# Vulture) and BurrowAttack (Burrowing Scorpion). EnemyDefinition.special_attack
# references one; the matching script under scripts/enemies/ reads it ONCE in
# _ready() through sanitized() and never writes the shared resource.
#
# SHARED LIFECYCLE CONTRACT (see scripts/enemies/specialist_enemy.gd)
#   - an attack may only START while the attacker has been on screen for
#     min_visible_seconds (screen_margin pixels inside the edge), its own
#     cooldown has elapsed and the run-owned SpecialistAttackBudget grants a
#     slot (at most max_concurrent of this kind, and a small global total);
#   - the aim (strike_center) is FIXED when the warning starts and a ground
#     marker of strike_radius shows it for at least warning_seconds of ACTIVE
#     play (pause, menus and travel freeze every timer);
#   - only the strike window (strike_seconds) can infect, through the run's
#     ordinary contact judge (immunity, Sand Step protection, cures first);
#   - recovery_seconds follow on the ground: hittable and harmless. Recovery
#     is long enough for the Pistol, Shotgun and Scythe to connect;
#   - the next attack waits cooldown_seconds after the recovery.
#
# HARD BOUNDS (sanitized(), independent of data)
# Warnings never drop below HARD_MIN_WARNING, recovery never below
# HARD_MIN_RECOVERY, and the strike zone/window stay small and short.
# ---------------------------------------------------------------------------

@export var min_visible_seconds: float = 0.4
@export var screen_margin: float = 48.0
# Reaction window: the fixed ground marker fills during this time.
@export var warning_seconds: float = 1.1
# The ONLY harmful area: a circle around the fixed strike centre.
@export var strike_radius: float = 1.6
@export var strike_seconds: float = 0.2
# Grounded, vulnerable and harmless punish window after the strike.
@export var recovery_seconds: float = 1.9
@export var cooldown_seconds: float = 3.0
# Concurrent committed attacks of THIS kind (enemy id) across the run.
@export_range(1, 4) var max_concurrent: int = 1
# One cue when the strike lands (empty = silent).
@export var strike_sound: StringName = &""

const HARD_MIN_WARNING := 0.8
const HARD_MAX_WARNING := 3.0
const HARD_MIN_RECOVERY := 1.4
const HARD_MAX_RECOVERY := 5.0
const HARD_MAX_STRIKE_RADIUS := 2.5
const HARD_MAX_STRIKE_SECONDS := 0.4
const HARD_MAX_CONCURRENT := 4


func sanitized() -> SpecialistAttack:
	# A clamped COPY of the concrete type; the shared resource stays untouched.
	var copy := _new_copy()
	_sanitize_into(copy)
	return copy


func _new_copy() -> SpecialistAttack:
	# Overridden by subclasses so sanitized() keeps the concrete type.
	return SpecialistAttack.new()


func _sanitize_into(copy: SpecialistAttack) -> void:
	# Subclasses call super() first, then clamp their own fields.
	copy.min_visible_seconds = finite_clamp(min_visible_seconds, 0.0, 5.0, 0.4)
	copy.screen_margin = finite_clamp(screen_margin, 0.0, 300.0, 48.0)
	copy.warning_seconds = finite_clamp(warning_seconds, HARD_MIN_WARNING, HARD_MAX_WARNING, 1.1)
	copy.strike_radius = finite_clamp(strike_radius, 0.5, HARD_MAX_STRIKE_RADIUS, 1.6)
	copy.strike_seconds = finite_clamp(strike_seconds, 0.05, HARD_MAX_STRIKE_SECONDS, 0.2)
	copy.recovery_seconds = finite_clamp(recovery_seconds, HARD_MIN_RECOVERY, HARD_MAX_RECOVERY, 1.9)
	copy.cooldown_seconds = finite_clamp(cooldown_seconds, 0.5, 30.0, 3.0)
	copy.max_concurrent = clampi(max_concurrent, 1, HARD_MAX_CONCURRENT)
	copy.strike_sound = strike_sound


static func finite_clamp(value: float, low: float, high: float, fallback: float) -> float:
	if not is_finite(value):
		return clampf(fallback, low, high)
	return clampf(value, low, high)
