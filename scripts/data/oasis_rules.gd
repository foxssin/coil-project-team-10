class_name OasisRules
extends Resource

# ---------------------------------------------------------------------------
# OasisRules: tuning of the rare oasis (package 3). Read-only, like RunRules;
# OasisModel (scripts/oasis/oasis_model.gd) works on a sanitized COPY.
#
# WHAT AN OASIS IS
# A marked destination that appears rarely, at most one at a time, a bounded
# distance from the player. Standing inside its visible ring for
# channel_seconds (leaving the ring or taking an accepted hit resets the
# progress) "drinks" from it once:
#   infected               -> cleansed through RunState.collect_cure(): the
#                             SAME authoritative healing as a cure pickup,
#                             including the normal 2 s post-hit immunity
#                             (never more), and infection_episode is NOT
#                             reset, so the shrinking countdown keeps going;
#   healthy, pouch not full -> one carried cure (RunState.collect_cure());
#   healthy, pouch full     -> nothing happens and the oasis stays (the HUD
#                             says why); progress does not even start.
# After one use it dries up and fades. It is NOT a safe zone: enemies keep
# chasing and biting inside it.
#
# HOW OFTEN (spawn opportunities, all ACTIVE play seconds)
#   - no opportunity before first_check_seconds of the run;
#   - afterwards, while no oasis exists and no cooldown runs, "eligible time"
#     accumulates and one roll happens every check_interval_seconds;
#   - chance per roll = clamp(base_chance + chance_per_eligible_second x
#     eligible time, 0, max_chance): it rises the longer the player went
#     without one, and eligible time resets to 0 when an oasis APPEARS;
#   - after an oasis is used or expires, a cooldown runs before eligibility
#     resumes (cooldown_after_use / cooldown_after_expiry).
# With the shipped numbers the chance of NO oasis after k rolls is
# prod(1 - 0.012 j, j = 1..k): about 50% after 10 rolls (100 s of eligible
# time) and 24% after 15 rolls. The first oasis therefore typically shows up
# around 2.5-3 minutes into a run, and later ones about every three to four
# minutes (lifetime + cooldown + wait): rare, and never a replacement for
# cure drops or the rescue carrier.
# ---------------------------------------------------------------------------

@export_group("Opportunities")
@export var first_check_seconds: float = 60.0
@export var check_interval_seconds: float = 10.0
@export var base_chance: float = 0.0
@export var chance_per_eligible_second: float = 0.0012
@export var max_chance: float = 0.5
@export var cooldown_after_use: float = 60.0
@export var cooldown_after_expiry: float = 45.0

@export_group("Oasis")
# Seconds an untouched oasis stays before drying up on its own.
@export var lifetime_seconds: float = 45.0
# The last blink_seconds of the lifetime blink as a warning.
@export var blink_seconds: float = 8.0
# Seconds the player must stay inside the ring.
@export var channel_seconds: float = 1.5
# Radius of the visible ring (metres); the player's CENTRE must be inside.
@export var ring_radius: float = 1.6
# Fade-out after use/expiry (visual only; the oasis is inert while drying).
@export var dry_seconds: float = 2.0

@export_group("Placement")
# Distance from the player when it appears (metres): bounded, never on top.
@export var min_distance: float = 10.0
@export var max_distance: float = 15.0

const HARD_MIN_DISTANCE := 5.0
const HARD_MAX_DISTANCE := 30.0
const HARD_MAX_CHANNEL := 5.0


func sanitized() -> OasisRules:
	var copy := OasisRules.new()
	copy.first_check_seconds = _finite_clamp(first_check_seconds, 0.0, 100000.0, 60.0)
	copy.check_interval_seconds = _finite_clamp(check_interval_seconds, 1.0, 600.0, 10.0)
	copy.base_chance = _finite_clamp(base_chance, 0.0, 1.0, 0.0)
	copy.chance_per_eligible_second = _finite_clamp(chance_per_eligible_second, 0.0, 1.0, 0.0012)
	copy.max_chance = _finite_clamp(max_chance, 0.0, 1.0, 0.5)
	copy.cooldown_after_use = _finite_clamp(cooldown_after_use, 0.0, 3600.0, 60.0)
	copy.cooldown_after_expiry = _finite_clamp(cooldown_after_expiry, 0.0, 3600.0, 45.0)
	copy.lifetime_seconds = _finite_clamp(lifetime_seconds, 5.0, 600.0, 45.0)
	copy.blink_seconds = _finite_clamp(blink_seconds, 0.0, copy.lifetime_seconds, 8.0)
	copy.channel_seconds = _finite_clamp(channel_seconds, 0.2, HARD_MAX_CHANNEL, 1.5)
	copy.ring_radius = _finite_clamp(ring_radius, 0.8, 4.0, 1.6)
	copy.dry_seconds = _finite_clamp(dry_seconds, 0.2, 10.0, 2.0)
	copy.min_distance = _finite_clamp(min_distance, HARD_MIN_DISTANCE, HARD_MAX_DISTANCE, 10.0)
	copy.max_distance = _finite_clamp(max_distance, copy.min_distance, HARD_MAX_DISTANCE, 15.0)
	return copy


static func _finite_clamp(value: float, low: float, high: float, fallback: float) -> float:
	if not is_finite(value):
		return clampf(fallback, low, high)
	return clampf(value, low, high)
