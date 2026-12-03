class_name BossAttackPattern
extends Resource

# ---------------------------------------------------------------------------
# BossAttackPattern: ONE telegraphed boss attack, described as data. The
# Dune Abomination ships two of them (a committed charge and
# a marked radial slam with a ring of pulses); a later boss can mix the same
# kinds with other numbers, or a new kind can be added here plus one branch
# in the boss script.
#
# OWNERSHIP
# Shared, read-only data referenced by BossDefinition.patterns. The boss
# script (scripts/enemies/dune_abomination.gd) reads a sanitized() COPY once
# when it is configured; nothing writes to the resource at runtime.
#
# LIFE OF ONE ATTACK (the boss state machine owns the timing)
#   WINDUP    telegraph_seconds of ACTIVE play. The boss stands still and the
#             aim / ground positions are SNAPSHOTTED at the first windup frame:
#             they never follow the player afterwards. The ground marker shown
#             during the windup is exactly the area that can hurt.
#   ATTACK    CHARGE: straight along the snapshot at charge_speed until
#                     charge_distance is covered (the final step is shortened),
#                     a body is hit or a safety time runs out. The hurt is the
#                     boss body itself, judged by the arena's normal contact
#                     poll (Arena._try_contact_hit -> RunState.register_hit).
#             SLAM:   the windup requested one centre hazard (slam_hazard) and
#                     pulse_count ring hazards (pulse_hazard) through the
#                     existing HazardField; their own WARNING phase IS the
#                     telegraph, their ACTIVE phase is the hurt, again judged
#                     by the arena's contact poll. The boss stays planted for
#                     attack_seconds.
#   RECOVERY  recovery_seconds standing still: the punish window.
#   Then at least cooldown_seconds of APPROACH before the next windup.
#
# OPTIONAL-BOSS ADDITIONS (added for the Thirsting Saint; appended, and the
# defaults leave the Dune Abomination's patterns unchanged)
#   VOLLEY kind  (enum value 2, appended after CHARGE/SLAM). On the strike
#                tell the boss requests pulse_count pulse_hazard discs at
#                points COMMITTED on windup entry around the player's snapshot
#                position (one on it, the rest pulse_ring_radius away). Each
#                disc's own WARNING is the strike telegraph; its ACTIVE phase is
#                the hurt, judged by the arena's normal contact poll. Windup =
#                reflection_seconds + the disc's warning.
#   reflection_seconds  an EARLY tell before the real telegraph: purely
#                visual reflections of the boss appear where the attack will
#                land (lane end / disc centres). They have no collision, group
#                or contact and can never hurt. 0 = no reflection stage.
#   reflection_sound    cue played when the reflection stage starts; the
#                ordinary telegraph_sound then plays when the strike tell
#                (lane / discs) begins.
# The boss script owns the timing (see scripts/enemies/thirsting_saint.gd).
#
# FAIRNESS (hard bounds applied by sanitized(), independent of the data)
#   - every telegraph lasts at least HARD_MIN_TELEGRAPH (0.65 s);
#   - a charge is at most HARD_MAX_CHARGE_SPEED m/s over at most
#     HARD_MAX_CHARGE_DISTANCE metres (never homing);
#   - at most HARD_MAX_PULSES ring hazards per slam;
#   - the slam/pulse hazards are clamped to the same warning minimum, so a
#     data file can never create an instant hurt area.
# Units: seconds of ACTIVE play (pause/upgrade/result freeze them), metres,
# metres per second.
# ---------------------------------------------------------------------------

enum Kind { CHARGE, SLAM, VOLLEY }

@export var id: StringName = &"boss_charge"
@export var display_name: String = "Charge"
@export var kind: Kind = Kind.CHARGE
# Relative weight when several patterns are possible at the current range.
@export var weight: float = 1.0
# The windup may only START while the horizontal boss -> player distance is
# inside [min_range, max_range] (metres).
@export var min_range: float = 4.0
@export var max_range: float = 13.0
# Reaction window (seconds). For SLAM the boss uses the SANITIZED centre
# hazard's warning_seconds instead, so the visible ring and the hurt can never
# drift apart; telegraph_seconds is then only a fallback without a hazard.
@export var telegraph_seconds: float = 1.0
@export var recovery_seconds: float = 1.2
@export var cooldown_seconds: float = 2.0

@export_group("Charge")
@export var charge_speed: float = 11.0
@export var charge_distance: float = 12.0

@export_group("Slam")
# Centre disc around the boss's position at the start of the windup.
@export var slam_hazard: HazardDefinition
# Ring of smaller discs around the same centre; their warning is usually a
# little longer, so they land as a second beat ("pulses").
@export var pulse_hazard: HazardDefinition
@export var pulse_count: int = 6
# Distance of the ring discs from the centre (metres).
@export var pulse_ring_radius: float = 5.5
# Seconds the boss stays planted in ATTACK after its windup (covers the
# later pulse beat so the boss does not walk through its own ring).
@export var attack_seconds: float = 1.1

@export_group("Reflection")
# See OPTIONAL-BOSS ADDITIONS. 0 keeps the plain telegraph without a
# reflection stage (the Dune Abomination's behaviour).
@export var reflection_seconds: float = 0.0
@export var reflection_sound: StringName = &""

@export_group("Audio")
# One cue when the windup starts and one when the attack lands (empty =
# silent). Throttled per group in scripts/audio/sound_bank.gd.
@export var telegraph_sound: StringName = &""
@export var attack_sound: StringName = &""

const HARD_MIN_TELEGRAPH := 0.65
const HARD_MAX_CHARGE_SPEED := 13.0
const HARD_MAX_CHARGE_DISTANCE := 14.0
const HARD_MAX_PULSES := 8
# The early reflection tell is bounded so it can never stall a
# fight (it ADDS to the full telegraph, it never replaces it).
const HARD_MAX_REFLECTION := 2.0


func sanitized() -> BossAttackPattern:
	# A clamped COPY (NaN/INF/negative safe). The hazard sub-resources are
	# sanitized copies too, with their warning raised to the telegraph floor.
	var copy := BossAttackPattern.new()
	copy.id = id if id != &"" else &"boss_attack"
	copy.display_name = display_name
	copy.kind = kind
	copy.weight = _finite_clamp(weight, 0.01, 100.0, 1.0)
	copy.min_range = _finite_clamp(min_range, 0.0, 30.0, 4.0)
	copy.max_range = _finite_clamp(max_range, copy.min_range + 0.5, 40.0, 13.0)
	copy.telegraph_seconds = _finite_clamp(telegraph_seconds, HARD_MIN_TELEGRAPH, 4.0, 1.0)
	copy.recovery_seconds = _finite_clamp(recovery_seconds, 0.3, 6.0, 1.2)
	copy.cooldown_seconds = _finite_clamp(cooldown_seconds, 0.5, 30.0, 2.0)
	copy.charge_speed = _finite_clamp(charge_speed, 1.0, HARD_MAX_CHARGE_SPEED, 11.0)
	copy.charge_distance = _finite_clamp(charge_distance, 1.0, HARD_MAX_CHARGE_DISTANCE, 12.0)
	copy.pulse_count = clampi(pulse_count, 0, HARD_MAX_PULSES)
	copy.pulse_ring_radius = _finite_clamp(pulse_ring_radius, 1.0, 12.0, 5.5)
	copy.attack_seconds = _finite_clamp(attack_seconds, 0.2, 4.0, 1.1)
	copy.telegraph_sound = telegraph_sound
	copy.attack_sound = attack_sound
	copy.reflection_seconds = _finite_clamp(reflection_seconds, 0.0, HARD_MAX_REFLECTION, 0.0)
	copy.reflection_sound = reflection_sound
	copy.slam_hazard = _safe_hazard(slam_hazard)
	copy.pulse_hazard = _safe_hazard(pulse_hazard)
	# A VOLLEY without discs could never hurt and would only stall; give it
	# at least one disc when a hazard exists (the cap above still applies).
	if copy.kind == Kind.VOLLEY and copy.pulse_hazard != null:
		copy.pulse_count = clampi(copy.pulse_count, 1, HARD_MAX_PULSES)
	return copy


func get_windup_seconds() -> float:
	# The real windup length used by the boss AFTER any reflection stage: for
	# a SLAM the centre hazard's warning, for a VOLLEY the disc warning
	# (marker == hurt timing), else telegraph_seconds. Call it on a
	# sanitized copy.
	if kind == Kind.SLAM and slam_hazard != null:
		return maxf(HARD_MIN_TELEGRAPH, slam_hazard.warning_seconds)
	if kind == Kind.VOLLEY and pulse_hazard != null:
		return maxf(HARD_MIN_TELEGRAPH, pulse_hazard.warning_seconds)
	return maxf(HARD_MIN_TELEGRAPH, telegraph_seconds)


func get_total_tell_seconds() -> float:
	# Everything the player sees before the hurt (reflection +
	# real telegraph). Equals get_windup_seconds() without a reflection.
	return reflection_seconds + get_windup_seconds()


func get_charge_seconds() -> float:
	# Nominal sprint duration; the boss adds a small safety margin.
	return charge_distance / maxf(charge_speed, 0.001)


static func _safe_hazard(source: HazardDefinition) -> HazardDefinition:
	if source == null:
		return null
	var copy := source.sanitized()
	# HazardDefinition allows warnings down to 0.3 s for ordinary puddles;
	# a boss attack marker must give the full boss telegraph floor.
	copy.warning_seconds = maxf(copy.warning_seconds, HARD_MIN_TELEGRAPH)
	return copy


static func _finite_clamp(value: float, low: float, high: float, fallback: float) -> float:
	# NaN/INF from a hand-edited file falls back to the documented default.
	if not is_finite(value):
		return clampf(fallback, low, high)
	return clampf(value, low, high)
