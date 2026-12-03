class_name BlessingDefinition
extends Resource

# ---------------------------------------------------------------------------
# BlessingDefinition: one TEMPORARY oasis blessing (package 4).
#
# WHAT IT IS
# The "Desert Blessing" oasis reward grants one of these for a short time of
# ACTIVE play. It is deliberately separate from CharacterDefinition,
# WeaponDefinition and UpgradeState: a blessing never changes a rank, a base
# value or a shared resource. The per-run BlessingState (scripts/run/
# blessing_state.gd) holds the one active blessing and its remaining time,
# and Player reads plain multipliers from it (see player.gd BLESSINGS).
#
# KINDS
#   MOVE_SPEED   walk speed x (1 + bonus). Applies to WALKING only, never to
#                the Sand Step dash distance/speed or its protection window.
#   ATTACK_RATE  attack rate x (1 + bonus), i.e. the FINAL weapon interval
#                (after upgrades and caps) divided by (1 + bonus), and never
#                below the weapon's existing interval floor.
# All three characters benefit from both kinds (they all walk and attack
# through the same Player code).
#
# OWNERSHIP
# Shipped definitions live in data/blessings/*.tres and are listed by
# OasisRewardRules.blessings. They are read-only; sanitized() returns a
# clamped COPY that the run works with, so a mistyped file can never create
# an unbounded speed or attack rate.
# ---------------------------------------------------------------------------

# Kind values (plain ints, stored as `kind` in the .tres files).
const KIND_MOVE_SPEED := 0
const KIND_ATTACK_RATE := 1
const KIND_COUNT := 2

# Stable ID (snapshots, tests, "same blessing refreshes" rule).
@export var id: StringName = &""
@export var display_name: String = ""
@export_enum("Move speed", "Attack rate") var kind: int = KIND_MOVE_SPEED
# Fractional bonus: 0.10 = +10%.
@export_range(0.0, 0.5, 0.01) var bonus: float = 0.1
# Seconds of ACTIVE play (frozen by pause and every modal).
@export_range(1.0, 120.0, 0.5) var duration_seconds: float = 30.0
# Optional flavour line shown under the numbers on the reward card.
@export var flavor: String = ""

# Absolute limits, independent of data.
const HARD_MAX_BONUS := 0.5
const HARD_MIN_DURATION := 1.0
const HARD_MAX_DURATION := 120.0


func sanitized() -> BlessingDefinition:
	var copy := BlessingDefinition.new()
	copy.id = id if id != &"" else StringName("blessing_%d" % kind)
	copy.display_name = display_name if display_name != "" else String(copy.id).capitalize()
	copy.kind = clampi(kind, 0, KIND_COUNT - 1)
	copy.bonus = clampf(bonus, 0.0, HARD_MAX_BONUS) if is_finite(bonus) else 0.1
	copy.duration_seconds = clampf(duration_seconds, HARD_MIN_DURATION, HARD_MAX_DURATION) if is_finite(duration_seconds) else 30.0
	copy.flavor = flavor
	return copy


func get_multiplier() -> float:
	# The factor this blessing applies to its stat (1.10 for +10%).
	return 1.0 + clampf(bonus, 0.0, HARD_MAX_BONUS)


func describe_effect() -> String:
	# "+10% walk speed for 30s" (numbers come from the data), rendered in the
	# current language. Stored offers use describe_effect_msg() instead.
	return LocText.render(describe_effect_msg())


func describe_effect_msg() -> Dictionary:
	# Package 11: one complete sentence per kind (no "+%d%% %s" glue), so a
	# translator can reorder the number, the stat and the duration.
	var percent := roundi(bonus * 100.0)
	var seconds := roundi(duration_seconds)
	if kind == KIND_MOVE_SPEED:
		return LocText.msg("+{percent}% walk speed for {seconds}s", {"percent": percent, "seconds": seconds})
	return LocText.msg("+{percent}% attack rate for {seconds}s", {"percent": percent, "seconds": seconds})


func describe_short() -> String:
	# "+10% walk speed" (HUD line, without the duration), current language.
	var percent := roundi(bonus * 100.0)
	if kind == KIND_MOVE_SPEED:
		return LocText.tr_format("+{percent}% walk speed", {"percent": percent})
	return LocText.tr_format("+{percent}% attack rate", {"percent": percent})
