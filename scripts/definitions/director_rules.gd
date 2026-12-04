class_name DirectorRules
extends Resource

# ---------------------------------------------------------------------------
# DirectorRules: the tuning numbers of the spawn director.
#
# OWNERSHIP
# One shared, read-only file (data/run/standard_director_rules.tres) is
# assigned to the SpawnDirector node in arena.tscn. Like RunRules it is NEVER
# modified at runtime: SpawnBudget (scripts/director/spawn_budget.gd) works
# on a sanitized COPY, and all mutable values (points, elapsed time, the next
# planned enemy) live in that per-run model.
#
# HOW THE DIRECTOR THINKS (a "points budget")
# Every enemy costs points (EnemyDefinition.spawn_cost: Walker 1, Runner 2,
# Jackal 3, Tank 4, Bloated 5). The director earns points every second of
# ACTIVE play (pause, upgrade modal and result screens earn nothing):
#     points per second = base + linear * m + quadratic * m^2
# where m is the active run time in minutes. It plans the next enemy from the
# map's current spawn stage (MapDefinition.spawn_stages: staged unlocks and
# weights), waits until it can afford it, then spawns it at a random
# off-screen marker. Expensive enemies therefore arrive less often than cheap
# ones, and a growing income lets later minutes afford more and tougher ones.
#
# DIFFICULTY NEVER STOPS, NODE COUNTS DO
# The income, the health multiplier and the elite chance keep rising for as
# long as an Endless run lasts. Everything the player has to READ stays hard
# bounded instead:
#   max_live_enemies       live enemies (also the rescue carrier); <= 240
#                          (shipped in both areas; see LIVE CAPS below)
#   max_spawns_per_tick    arrivals per director tick (no "wall" of spawns)
#   max_reserve_points     points that can be banked while the cap is full,
#                          so leaving the cap never releases a giant burst
#   max_frame_delta        income credited for one long frame (a hitch or a
#                          debugger break cannot bank a burst either)
#   EnemyDefinition.max_alive   per-type limit (e.g. a few Jackals at once)
#   pursuit / charge speeds and hazard counts: clamped in enemy.gd,
#                          ChargeAttack and HazardDefinition/HazardField
# When the volume cap is reached, later minutes still get harder because the
# health curve, the elite chance and the cost-weighted mixture keep growing.
#
# PER-INSTANCE MODIFIERS (computed by SpawnBudget, applied by Enemy)
#   health   base health x health multiplier (x elite multiplier). The
#            multiplier is 1.0 until health_scale_start_seconds, then grows
#            by health_growth_per_minute (+ a small quadratic term).
#            It is rounded STOCHASTICALLY to steps of health_quantum (25% of
#            the base health): at x1.10 a Walker has 1.0 HP with 60% and
#            1.25 HP with 40% chance. Hits-to-kill therefore rise gradually
#            ("some Walkers now need a second pistol shot") instead of every
#            1-HP enemy needing two hits the moment the curve leaves 1.0, and
#            any damage upgrade above the step (Heavy Rounds 1.25) matters.
#   elite    chance grows after elite_start_seconds, bounded by
#            max_elite_chance. An elite has elite_health_multiplier more
#            health, a gold glow, costs elite_cost_multiplier points and
#            awards elite_xp_multiplier XP.
#
# XP / KILL / DROP POLICY (explicit and bounded)
#   kill count   +1 per real kill, never scaled
#   XP           round(base_xp x (1 + bonus) x elite factor), where
#                bonus = min(health_xp_bonus_cap, (health_mult - 1) x
#                health_xp_share). With the standard file an enemy is worth
#                at most 2 x 2 = 4x its base XP (a late elite Tank: 16 XP).
#   cure drops   the definition's cure_drop_chance, NEVER scaled by health
#                or elite status, so tougher enemies are not loot pinatas.
#   rescue carrier  base Tank XP (no scaling, no elite), health scaled by
#                min(health_mult, rescue_health_scale_cap) so the guaranteed
#                rescue stays killable; one per infection episode (RunState).
#   Distance cleanup and cap replacement are not kills: no XP, no drop, no
#   death puddle.
#
# NUMERIC SAFEGUARDS (not design caps)
# The curves are evaluated with the run time clamped to CURVE_TIME_LIMIT
# seconds (about 115 days of continuous play) and the health multiplier to
# SpawnBudget.MAX_HEALTH_MULTIPLIER (one million). Both are unreachable in
# practice and only keep float math finite. GDScript floats are 64-bit, so
# elapsed time stays precise to well below a millisecond for years.
# ---------------------------------------------------------------------------

@export_group("Income")
# Points earned per second at the start of a run (1 = one Walker per second,
# which reproduces the old 1.0 s spawn interval of the first minute).
@export var base_points_per_second: float = 1.0
# Extra points per second for every minute of active play.
# With the standard values the income is 1.0 / 1.47 / 2.08 / 2.83 / 3.72 /
# 4.75 points per second at minutes 0 / 1 / 2 / 3 / 4 / 5, 12 at 10 minutes
# and 37 at 20 minutes. The first two minutes stay close to the old timer
# (about 73 Walkers in minute one versus about 65 before).
@export var points_linear_per_minute: float = 0.4
# Extra points per second for every minute SQUARED (late-run acceleration).
@export var points_quadratic_per_minute: float = 0.07
# Seconds of active play between two spending decisions (director ticks).
@export var tick_seconds: float = 0.25
# Most arrivals one tick may produce. 3 per 0.25 s = at most 12 per second.
@export var max_spawns_per_tick: int = 3
# Points that may be banked. Saving up for an expensive enemy always works
# (the bank is never smaller than the most expensive planned enemy), but a
# full arena or a long frame can never accumulate a huge burst.
@export var max_reserve_points: float = 12.0
# Longest delta credited by one advance() call (seconds).
@export var max_frame_delta: float = 0.1

@export_group("Limits")
# Live enemy cap (the rescue carrier and bosses count too). Clamped to
# 1..SHIPPED_MAX_LIVE_ENEMIES (240, both areas). See LIVE CAPS.
@export var max_live_enemies: int = 240

@export_group("Difficulty level")
# The HUD "Difficulty" number: 1 + floor(active seconds / this). It keeps
# rising forever and is unrelated to the character LEVEL earned from XP.
@export var difficulty_level_seconds: float = 30.0

@export_group("Health curve")
# Active seconds before enemy health starts to grow (4 minutes, so most of a
# 5-minute Survival run uses the original health values).
@export var health_scale_start_seconds: float = 240.0
@export var health_growth_per_minute: float = 0.10
@export var health_growth_quadratic: float = 0.004
# Stochastic rounding step, as a fraction of the base health (see header).
@export var health_quantum: float = 0.25

@export_group("Elites")
@export var elite_start_seconds: float = 240.0
@export var elite_chance_per_minute: float = 0.03
@export var max_elite_chance: float = 0.25
@export var elite_health_multiplier: float = 1.75
@export var elite_xp_multiplier: float = 2.0
@export var elite_cost_multiplier: float = 2.0

@export_group("Mixture shift")
# After this time the stage weights lean towards expensive enemies:
# weight x cost^bias, where bias grows per minute up to max_cost_bias. With
# the cap at 1.0 a 5-point Bloated is five times as likely as its stage
# weight alone says; Walkers stay in the mix.
@export var cost_bias_start_seconds: float = 300.0
@export var cost_bias_per_minute: float = 0.05
@export var max_cost_bias: float = 1.0

@export_group("Rewards")
# Share of the extra health that turns into extra XP, and its cap.
@export var health_xp_share: float = 0.5
@export var health_xp_bonus_cap: float = 1.0
# The rescue carrier's health follows the curve only up to this factor.
@export var rescue_health_scale_cap: float = 3.0

# LIVE CAPS: the shipped gameplay cap versus research values.
#   SHIPPED_MAX_LIVE_ENEMIES   240  the ONE shipped cap for BOTH areas: the
#                                   Overworld default (standard_director_rules
#                                   .tres, the SpawnDirector default) and the
#                                   Cistern pressure top tier
#                                   (CisternChallenge.PRESSURE_CAP). No data file
#                                   can exceed it: sanitized() clamps
#                                   max_live_enemies to it. This is the
#                                   user-authorized fallback: the 300 Overworld
#                                   candidate failed native rendered profiling.
#   CANDIDATE_MAX_LIVE_ENEMIES 300  RESEARCH ONLY: the rejected Overworld
#                                   candidate, kept so a benchmark harness can
#                                   re-measure it by an explicit assignment. No
#                                   gameplay mode, default or data file uses it.
#   HARD_MAX_LIVE_ENEMIES      500  TECHNICAL GUARD ONLY. The SpawnDirector's
#                                   max_enemies setter clamps to it, so an
#                                   isolated research harness may assign up to
#                                   500 explicitly. No gameplay mode, default or
#                                   data file reaches it.
const SHIPPED_MAX_LIVE_ENEMIES := 240
const CANDIDATE_MAX_LIVE_ENEMIES := 300
const HARD_MAX_LIVE_ENEMIES := 500
# Absolute bound on spawns per tick.
const HARD_MAX_SPAWNS_PER_TICK := 6
# Curve inputs are clamped to this many seconds (see NUMERIC SAFEGUARDS).
const CURVE_TIME_LIMIT := 10000000.0


func sanitized() -> DirectorRules:
	# Returns a clamped COPY (NaN/INF/negative safe); the shared resource is
	# never modified, exactly like RunRules.sanitized().
	var copy := DirectorRules.new()
	copy.base_points_per_second = _finite_clamp(base_points_per_second, 0.05, 1000.0, 1.0)
	copy.points_linear_per_minute = _finite_clamp(points_linear_per_minute, 0.0, 1000.0, 0.4)
	copy.points_quadratic_per_minute = _finite_clamp(points_quadratic_per_minute, 0.0, 100.0, 0.07)
	copy.tick_seconds = _finite_clamp(tick_seconds, 0.05, 2.0, 0.25)
	copy.max_spawns_per_tick = clampi(max_spawns_per_tick, 1, HARD_MAX_SPAWNS_PER_TICK)
	copy.max_reserve_points = _finite_clamp(max_reserve_points, 1.0, 1000.0, 12.0)
	copy.max_frame_delta = _finite_clamp(max_frame_delta, 0.01, 0.5, 0.1)
	# Shipped data never reaches the technical guard (see LIVE CAPS).
	copy.max_live_enemies = clampi(max_live_enemies, 1, SHIPPED_MAX_LIVE_ENEMIES)
	copy.difficulty_level_seconds = _finite_clamp(difficulty_level_seconds, 1.0, 3600.0, 30.0)
	copy.health_scale_start_seconds = _finite_clamp(health_scale_start_seconds, 0.0, CURVE_TIME_LIMIT, 240.0)
	copy.health_growth_per_minute = _finite_clamp(health_growth_per_minute, 0.0, 10.0, 0.10)
	copy.health_growth_quadratic = _finite_clamp(health_growth_quadratic, 0.0, 1.0, 0.004)
	copy.health_quantum = _finite_clamp(health_quantum, 0.01, 1.0, 0.25)
	copy.elite_start_seconds = _finite_clamp(elite_start_seconds, 0.0, CURVE_TIME_LIMIT, 240.0)
	copy.elite_chance_per_minute = _finite_clamp(elite_chance_per_minute, 0.0, 1.0, 0.03)
	copy.max_elite_chance = _finite_clamp(max_elite_chance, 0.0, 0.5, 0.25)
	copy.elite_health_multiplier = _finite_clamp(elite_health_multiplier, 1.0, 10.0, 1.75)
	copy.elite_xp_multiplier = _finite_clamp(elite_xp_multiplier, 1.0, 5.0, 2.0)
	copy.elite_cost_multiplier = _finite_clamp(elite_cost_multiplier, 1.0, 10.0, 2.0)
	copy.cost_bias_start_seconds = _finite_clamp(cost_bias_start_seconds, 0.0, CURVE_TIME_LIMIT, 300.0)
	copy.cost_bias_per_minute = _finite_clamp(cost_bias_per_minute, 0.0, 10.0, 0.05)
	copy.max_cost_bias = _finite_clamp(max_cost_bias, 0.0, 2.0, 1.0)
	copy.health_xp_share = _finite_clamp(health_xp_share, 0.0, 1.0, 0.5)
	copy.health_xp_bonus_cap = _finite_clamp(health_xp_bonus_cap, 0.0, 4.0, 1.0)
	copy.rescue_health_scale_cap = _finite_clamp(rescue_health_scale_cap, 1.0, 10.0, 3.0)
	return copy


static func _finite_clamp(value: float, low: float, high: float, fallback: float) -> float:
	# NaN/INF from a hand-edited file falls back to the documented default.
	if not is_finite(value):
		return clampf(fallback, low, high)
	return clampf(value, low, high)
