class_name CureEconomyRules
extends Resource

# ---------------------------------------------------------------------------
# CureEconomyRules: the cure-economy limits on ORDINARY random cure drops.
#
# OWNERSHIP
# One shared, read-only file (data/run/standard_cure_economy_rules.tres) is
# assigned to the Arena's `cure_economy_rules` export. Like RunRules it is
# never modified at runtime: CureEconomyModel (scripts/economy/
# cure_economy_model.gd) works on a sanitized COPY and owns the mutable
# per-run cooldown and statistics.
#
# WHAT THE NUMBERS MEAN (approved cure-economy design)
# The per-enemy chance stays on EnemyDefinition.cure_drop_chance (Walker
# 0.15%, Runner 0.3%, Jackal 0.4%, Bloated 0.75%, Tank 1%, boss 100%). Before
# an ORDINARY kill may even roll that chance, four gates must be open, in
# this order (the first closed gate is the one counted in the statistics):
#   1. cooldown      at most ONE successful ordinary drop per
#                    normal_drop_cooldown_seconds of ACTIVE play. The run
#                    starts with the cooldown READY, and the cooldown starts
#                    only when an ordinary cure was actually SPAWNED (a missed
#                    roll or a suppressed kill never starts or extends it);
#   2. full pouch    no ordinary drop while the player is healthy and already
#                    carries cure_capacity cures (RunRules), if
#                    suppress_when_pouch_full is on;
#   3. normal cap    at most max_normal_ground_cures ORDINARY cures lie on
#                    the ground at once;
#   4. ground cap    the global RunRules.max_cure_pickups (4) for every cure
#                    kind together is never exceeded by an ordinary drop.
# Boss rewards and rescue cures are EXEMPT from all four gates: they never
# read, start or extend the cooldown, and at the global cap they replace an
# older ordinary pickup (arena.gd _spawn_cure), never the current rescue.
# Distance cleanup and director cap-thinning are not kills, so they never
# reach these gates at all.
#
# All values are clamped by sanitized(); a broken file can never create a
# negative cooldown or an unlimited number of ordinary cures.
# ---------------------------------------------------------------------------

# Seconds of ACTIVE play (PLAYING only) after a successful ordinary drop
# before the next ordinary drop may happen.
@export var normal_drop_cooldown_seconds: float = 30.0
# Ordinary (random kill) cures that may lie on the ground at the same time.
# The global RunRules.max_cure_pickups still bounds every kind together.
@export var max_normal_ground_cures: int = 2
# True: no ordinary drop while the healthy player's pouch is full.
@export var suppress_when_pouch_full: bool = true

const HARD_MAX_COOLDOWN := 600.0
const HARD_MAX_NORMAL_GROUND := 16


func sanitized() -> CureEconomyRules:
	# Returns a clamped COPY; the shared resource stays read-only.
	var copy := CureEconomyRules.new()
	copy.normal_drop_cooldown_seconds = _finite_clamp(normal_drop_cooldown_seconds, 0.0, HARD_MAX_COOLDOWN, 30.0)
	copy.max_normal_ground_cures = clampi(max_normal_ground_cures, 0, HARD_MAX_NORMAL_GROUND)
	copy.suppress_when_pouch_full = suppress_when_pouch_full
	return copy


static func _finite_clamp(value: float, low: float, high: float, fallback: float) -> float:
	# NaN/INF from a hand-edited file falls back to the documented default.
	if not is_finite(value):
		return clampf(fallback, low, high)
	return clampf(value, low, high)
