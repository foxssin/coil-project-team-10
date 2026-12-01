class_name RunRules
extends Resource

# ---------------------------------------------------------------------------
# RunRules: the tuning numbers for infection, cures and character levels.
#
# OWNERSHIP
# One shared, read-only file (data/run/standard_run_rules.tres) is assigned to
# the Arena node's `run_rules` property. Like every other *Definition resource
# in this project it is NEVER modified at runtime: the mutable per-run values
# (time left, cures carried, XP) live in RunState (scripts/run/run_state.gd),
# which the Arena creates fresh for every run. A harder "nightmare" variant
# would simply be a second .tres with different numbers.
#
# WHAT THE NUMBERS MEAN (approved package 1 design, 30 November 2026)
# Infection
#   The first accepted zombie hit no longer ends the run. It starts an
#   infection countdown of infection_seconds; since package 2 every LATER
#   infection of the same run starts shorter (infection_reduction_per_episode,
#   down to minimum_infection_seconds; see SHRINKING COUNTDOWN below).
#   Every further accepted hit while
#   infected removes extra_hit_penalty_seconds from the countdown. When the
#   countdown reaches zero the run is lost. After EVERY accepted hit the
#   player is immune to further hits for hit_immunity_seconds, so a crowd (or
#   several zombies touching in the same physics step) cannot drain the
#   countdown instantly.
# Cures
#   Cures are physical drops (cure_pickup.gd). The player starts with none and
#   carries at most cure_capacity. A carried cure is used automatically by the
#   hit that would start an infection. Picking a cure up while infected heals
#   at once instead of being stored, and grants the same hit_immunity_seconds
#   (never stacked), so the crowd around the cure cannot re-infect at once.
# Rescue carrier
#   An infected player without a cure gets ONE marked Tank per infection that
#   is guaranteed to drop a cure (see arena.gd, RESCUE CARRIER). Its health is
#   the Tank's health times rescue_health_multiplier: finite, never immortal.
# Character level (endless)
#   XP needed to go from level L to L + 1:
#     xp_first_level + xp_linear_step * (L - 1) + floor(xp_quadratic * (L - 1)^2)
#   With the standard values: 20, 30, 42, 54, 68, 82, 98, 114, 132, 150 ...
#   The cumulative totals 20 / 50 / 92 closely match the old fixed kill
#   milestones 20 / 50 / 90 while only Walkers (1 XP) are around, and the
#   level keeps increasing without a level cap; RunState bounds the curve's
#   arithmetic at a high safety ceiling rather than letting it overflow.
#
# All values are clamped by sanitized() before use, so a mistyped resource can
# never create a zero-length infection, negative capacity or an XP loop that
# never ends.
# ---------------------------------------------------------------------------

@export_group("Infection")
# Countdown started by the FIRST infection of a run (seconds of active play).
@export var infection_seconds: float = 30.0
# SHRINKING COUNTDOWN (package 2, user request): every infection that
# actually STARTS makes the next one shorter by this many seconds, down to
# minimum_infection_seconds. Latest user balance: 30, 27, 24, 21, 18, 15,
# 12, 9, 6, then 5 s for the 10th and every later infection. Only starts count
# (RunState.infection_episode): a hit stopped by a carried cure never starts
# a countdown and never shortens the next one, and further hits during one
# infection only remove extra_hit_penalty_seconds. Healing does not reset
# the count; a new run (Restart, Title) does.
@export var infection_reduction_per_episode: float = 3.0
@export var minimum_infection_seconds: float = 5.0
# Time removed from the countdown by each further accepted hit while infected.
@export var extra_hit_penalty_seconds: float = 5.0
# Global immunity after every accepted hit (seconds of active play).
@export var hit_immunity_seconds: float = 2.0
# Below this many seconds left the HUD blinks and a warning cue repeats.
@export var urgent_warning_seconds: float = 10.0
# Below this many seconds the warning repeats twice as fast.
@export var critical_warning_seconds: float = 5.0
# Warning cue spacing in the urgent and critical phases (seconds of play).
@export var urgent_warning_interval: float = 1.0
@export var critical_warning_interval: float = 0.5

@export_group("Cures")
# How many cures the player can carry. A full inventory leaves pickups lying.
@export var cure_capacity: int = 1
# Seconds an ordinary dropped cure stays on the ground before vanishing.
@export var cure_pickup_lifetime: float = 20.0
# Seconds the rescue carrier's guaranteed cure stays on the ground. It is
# longer than a whole infection, so it cannot vanish before the player dies.
@export var rescue_cure_lifetime: float = 35.0
# Hard bound on cure pickups lying in the arena at the same time.
@export var max_cure_pickups: int = 4
# A cure dropped farther than this from the player (a long pistol kill far
# off-screen) is pulled towards the player to this distance, so every drop
# lands inside the visible play area.
@export var cure_drop_max_distance: float = 9.0
# Rescue carrier health = Tank base health x this (finite). With the package 6
# Tank balance (6 HP), the default 2.0 multiplier gives 12 HP before the
# director's separately capped late-run health scaling.
@export var rescue_health_multiplier: float = 2.0

@export_group("Experience")
@export var xp_first_level: int = 20
@export var xp_linear_step: int = 10
@export var xp_quadratic: float = 0.5


func sanitized() -> RunRules:
	# Returns a clamped COPY. The shared resource itself is left untouched,
	# which keeps it read-only like every other definition resource.
	var copy := RunRules.new()
	copy.infection_seconds = _finite_clamp(infection_seconds, 1.0, 600.0, 30.0)
	# The floor can never exceed the first countdown, and the reduction can
	# never be negative (a later infection is never LONGER than the first).
	copy.minimum_infection_seconds = _finite_clamp(minimum_infection_seconds, 1.0, copy.infection_seconds, 5.0)
	copy.infection_reduction_per_episode = _finite_clamp(infection_reduction_per_episode, 0.0, copy.infection_seconds, 3.0)
	copy.extra_hit_penalty_seconds = _finite_clamp(extra_hit_penalty_seconds, 0.0, copy.infection_seconds, 5.0)
	copy.hit_immunity_seconds = _finite_clamp(hit_immunity_seconds, 0.1, 10.0, 2.0)
	copy.urgent_warning_seconds = _finite_clamp(urgent_warning_seconds, 0.0, copy.infection_seconds, 10.0)
	copy.critical_warning_seconds = _finite_clamp(critical_warning_seconds, 0.0, copy.urgent_warning_seconds, 5.0)
	# The warning cue may never repeat faster than 4 times per second.
	copy.urgent_warning_interval = _finite_clamp(urgent_warning_interval, 0.25, 5.0, 1.0)
	copy.critical_warning_interval = _finite_clamp(critical_warning_interval, 0.25, 5.0, 0.5)
	copy.cure_capacity = clampi(cure_capacity, 0, 9)
	copy.cure_pickup_lifetime = _finite_clamp(cure_pickup_lifetime, 1.0, 300.0, 20.0)
	copy.rescue_cure_lifetime = _finite_clamp(rescue_cure_lifetime, 1.0, 300.0, 35.0)
	copy.max_cure_pickups = clampi(max_cure_pickups, 1, 16)
	copy.cure_drop_max_distance = _finite_clamp(cure_drop_max_distance, 1.0, 30.0, 9.0)
	copy.rescue_health_multiplier = _finite_clamp(rescue_health_multiplier, 1.0, 10.0, 2.0)
	# A requirement of at least 5 XP per level bounds the level-up loop in
	# RunState.add_xp() (see NUMERICAL BOUNDS there).
	copy.xp_first_level = clampi(xp_first_level, 5, 100000)
	copy.xp_linear_step = clampi(xp_linear_step, 0, 100000)
	copy.xp_quadratic = _finite_clamp(xp_quadratic, 0.0, 100.0, 0.5)
	return copy


static func _finite_clamp(value: float, low: float, high: float, fallback: float) -> float:
	# NaN/INF from a hand-edited file falls back to the documented default.
	if not is_finite(value):
		return clampf(fallback, low, high)
	return clampf(value, low, high)
