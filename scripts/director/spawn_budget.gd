class_name SpawnBudget
extends RefCounted

# ---------------------------------------------------------------------------
# SpawnBudget: the pure MODEL behind the spawn director.
#
# WHY A SEPARATE MODEL
# Everything that decides WHAT arrives and WHEN lives here, as plain data and
# arithmetic: no nodes, no timers, no audio, no physics. SpawnDirector (the
# node in arena.tscn, scripts/director/spawn_director.gd) only turns the
# returned "picks" into enemies at off-screen markers. That split makes the
# director testable headlessly and deterministically: the same seed and the
# same sequence of advance() calls always produce the same enemies with the
# same health, elite status and XP.
#
# ONE ADVANCE STEP (called by SpawnDirector.advance(), only while PLAYING)
#   1. Make sure an enemy is PLANNED (next_pick): one weighted roll from the
#      map's current spawn stage (cost-biased late in a run, skipping types
#      that reached EnemyDefinition.max_alive) plus one elite roll.
#   2. Earn income: points_per_second(elapsed) x delta, where delta is
#      clamped to rules.max_frame_delta (a long frame cannot bank a burst).
#   3. Clamp the bank to the reserve cap: max(rules.max_reserve_points, cost
#      of the planned enemy). Saving up for a Bloated always works, but a full
#      arena cannot hoard points: the excess is discarded (points_discarded).
#   4. Every rules.tick_seconds of play, spend: while the planned enemy is
#      affordable, the arena has room (live cap) and this tick has spawns left
#      (max_spawns_per_tick), pay for it, roll its health, emit it as a pick
#      and plan the next one. A long frame performs at most ONE tick.
# Because the planned enemy is kept until it is affordable, cheap enemies do
# not "starve" expensive ones and the long-run mixture follows the weights.
#
# PAUSE AND RESULTS
# The model never reads a clock. If advance() is not called (pause menu,
# upgrade modal, result screen) nothing is earned and nothing is spent, so
# returning from a pause can never release a banked wave.
#
# RANDOMNESS (one RandomNumberGenerator, fixed draw order)
#   planning:  1 randf for the type (+1 per re-plan when a type is full)
#              1 randf for the elite roll (always drawn, even at 0% chance)
#   spawning:  1 randf for the stochastic health rounding (always drawn)
# Drawing a fixed number of values per decision keeps seeded sequences stable
# when chances change. Seed 0 randomizes (same convention as Arena seeds).
#
# PACING CLOCK (RunModePolicy.director_pacing_scale; 1.0 in Endless)
# advance() receives the REAL active run time. The pacing clock is
# pacing_time(elapsed) = elapsed x pacing_scale (Timed Survival: 2.0). Which
# calculation reads which clock:
#   pacing time   the map spawn STAGE (unlocks/weights), points_per_second
#                 (spawn-rate progression) and cost_bias (the cost-weighted
#                 mixture shift): "60 s of Survival spawns like 120 s Endless".
#   real time     health_multiplier / roll_health_multiplier, elite_chance,
#                 xp_for, rescue_health_multiplier, difficulty_level (HUD),
#                 last_elapsed. Survival therefore does NOT get doubled
#                 health, elite, XP or HUD-difficulty scaling.
# At t = 0 both clocks are 0, so the initial income is the same; the scale
# only accelerates the progression. Caps, max_spawns_per_tick, the reserve
# bank, max_frame_delta (the credited STEP) and pause behaviour are unchanged:
# the scale never multiplies delta, only the curve position.
#
# The numbers themselves (income, curves, caps, XP policy) are documented in
# scripts/definitions/director_rules.gd.
# ---------------------------------------------------------------------------

# Bounds of the pacing multiplier (see PACING CLOCK). 1.0 = real time.
const MIN_PACING_SCALE := 1.0
const MAX_PACING_SCALE := 4.0

# Numeric overflow guard for the health curve (see DirectorRules header):
# one million times the base health is unreachable in real play (it would take
# more than ten days of continuous Endless play) and keeps all math finite.
const MAX_HEALTH_MULTIPLIER := 1000000.0
# XP for one enemy is clamped to exactly what RunState accepts in one grant,
# so the reward an enemy reports is never more than the XP actually awarded.
const MAX_XP_PER_KILL := RunState.MAX_XP_PER_GRANT
# Small tolerance for "can I afford this?" so 4 x 0.25 points == 1 point.
const POINT_EPSILON := 0.000001
const SNAPSHOT_VERSION := 1

var rules: DirectorRules
var map: MapDefinition
var rng := RandomNumberGenerator.new()

# Banked points (always 0 <= points <= current reserve cap).
var points: float = 0.0
# Active seconds since the last spending tick.
var tick_accumulator: float = 0.0
# The planned enemy: {"definition": EnemyDefinition or null, "cost": float,
# "elite": bool}. Empty when nothing could be planned (no stage yet).
var next_pick: Dictionary = {}
# The elapsed time passed to the most recent advance() call.
var last_elapsed: float = 0.0
# Pacing multiplier (see PACING CLOCK). Set once per run by the director.
var pacing_scale: float = 1.0:
	set(value):
		pacing_scale = clampf(value, MIN_PACING_SCALE, MAX_PACING_SCALE) if is_finite(value) else 1.0

# Statistics for validation and the report (never read by gameplay).
var spawned_total: int = 0
var spawned_by_id: Dictionary = {}   # StringName -> int
var elites_spawned: int = 0
var points_earned: float = 0.0
var points_spent: float = 0.0
var points_discarded: float = 0.0
var ticks: int = 0
var cap_blocked_ticks: int = 0
var type_blocked_picks: int = 0


func _init(source_rules: DirectorRules = null, source_map: MapDefinition = null, seed_value: int = 0) -> void:
	# Always a sanitized COPY of the rules (the .tres stays read-only).
	rules = (source_rules if source_rules != null else DirectorRules.new()).sanitized()
	map = source_map
	if seed_value != 0:
		rng.seed = seed_value
	else:
		rng.randomize()


# ------------------------------------------------------------------ curves --
# Pure functions of the active run time. Nothing here changes state.

static func _minutes(elapsed: float, limit: float) -> float:
	if not is_finite(elapsed):
		return 0.0
	return clampf(elapsed, 0.0, limit) / 60.0


func pacing_time(elapsed: float) -> float:
	# The director pacing clock for a REAL active time (see PACING CLOCK).
	if not is_finite(elapsed):
		return 0.0
	return clampf(elapsed, 0.0, DirectorRules.CURVE_TIME_LIMIT) * pacing_scale


func points_per_second(elapsed: float) -> float:
	# base + linear x m + quadratic x m^2 (m = minutes of active play).
	var m := _minutes(elapsed, DirectorRules.CURVE_TIME_LIMIT)
	return rules.base_points_per_second + rules.points_linear_per_minute * m \
		+ rules.points_quadratic_per_minute * m * m


func health_multiplier(elapsed: float) -> float:
	# 1.0 until health_scale_start_seconds, then 1 + a x + b x^2 with x the
	# minutes after the start. Clamped only by the numeric overflow guard.
	var x := _minutes(elapsed - rules.health_scale_start_seconds, DirectorRules.CURVE_TIME_LIMIT)
	var value := 1.0 + rules.health_growth_per_minute * x + rules.health_growth_quadratic * x * x
	return clampf(value, 1.0, MAX_HEALTH_MULTIPLIER)


func elite_chance(elapsed: float) -> float:
	var x := _minutes(elapsed - rules.elite_start_seconds, DirectorRules.CURVE_TIME_LIMIT)
	if elapsed < rules.elite_start_seconds:
		return 0.0
	return clampf(rules.elite_chance_per_minute * x, 0.0, rules.max_elite_chance)


func cost_bias(elapsed: float) -> float:
	if elapsed < rules.cost_bias_start_seconds:
		return 0.0
	var x := _minutes(elapsed - rules.cost_bias_start_seconds, DirectorRules.CURVE_TIME_LIMIT)
	return clampf(rules.cost_bias_per_minute * x, 0.0, rules.max_cost_bias)


func difficulty_level(elapsed: float) -> int:
	# 1, 2, 3 ... one step per difficulty_level_seconds, forever. Clamped
	# input keeps the integer conversion finite (see NUMERIC SAFEGUARDS).
	var seconds := clampf(elapsed if is_finite(elapsed) else 0.0, 0.0, DirectorRules.CURVE_TIME_LIMIT)
	return 1 + floori(seconds / rules.difficulty_level_seconds)


func rescue_health_multiplier(elapsed: float) -> float:
	# The rescue carrier follows the curve only up to rescue_health_scale_cap.
	return minf(health_multiplier(elapsed), rules.rescue_health_scale_cap)


func xp_for(base_xp: int, elapsed: float, elite: bool) -> int:
	# XP policy (DirectorRules "XP / KILL / DROP POLICY"): a bounded bonus from
	# the health CURVE (not from the per-instance random rounding, so two
	# Walkers of the same minute are always worth the same), times the elite
	# factor. Never below 1 for an enemy that has any base XP.
	if base_xp <= 0:
		return 0
	var bonus := minf(rules.health_xp_bonus_cap, (health_multiplier(elapsed) - 1.0) * rules.health_xp_share)
	var factor := (1.0 + maxf(0.0, bonus)) * (rules.elite_xp_multiplier if elite else 1.0)
	return clampi(roundi(float(base_xp) * factor), 1, MAX_XP_PER_KILL)


func max_xp_factor() -> float:
	# The largest XP multiplier the policy can ever produce (for tests/docs).
	return (1.0 + rules.health_xp_bonus_cap) * rules.elite_xp_multiplier


# ---------------------------------------------------------------- spending --

func advance(delta: float, elapsed: float, live_total: int, live_by_id: Dictionary = {},
		max_live: int = -1, income_scale: float = 1.0) -> Array[Dictionary]:
	# One director step (see ONE ADVANCE STEP in the header). Returns the
	# picks to spawn NOW, each {"definition", "cost", "elite",
	# "health_multiplier", "xp_reward"}. The caller (SpawnDirector) must
	# spawn every returned pick or tell the model with refund().
	# income_scale (default 1) multiplies ONLY the income of this
	# step: a boss event passes 0.45 so fewer adds arrive. The curves keep
	# using the real elapsed time and the reserve cap is unchanged, so the
	# end of the event can never release a stored burst.
	var picks: Array[Dictionary] = []
	if not is_finite(delta) or delta <= 0.0:
		return picks
	if not is_finite(elapsed):
		elapsed = last_elapsed
	last_elapsed = elapsed
	var cap := rules.max_live_enemies if max_live < 0 else clampi(max_live, 1, DirectorRules.HARD_MAX_LIVE_ENEMIES)
	var step := minf(delta, rules.max_frame_delta)
	var scale := clampf(income_scale, 0.0, 1.0) if is_finite(income_scale) else 1.0

	# 1. Plan before earning, so the reserve cap knows what we are saving for.
	if next_pick.is_empty():
		_plan_next(elapsed, live_by_id)

	# 2. + 3. Income (on the PACING clock), clamped to the reserve cap.
	var income := points_per_second(pacing_time(elapsed)) * step * scale
	points += income
	points_earned += income
	var reserve := get_reserve_cap()
	if points > reserve:
		points_discarded += points - reserve
		points = reserve

	# 4. Spend once per tick. A long frame performs at most one tick (the
	# remainder is dropped), matching the "no burst" rule.
	tick_accumulator += step
	if tick_accumulator + POINT_EPSILON < rules.tick_seconds:
		return picks
	tick_accumulator = minf(tick_accumulator - rules.tick_seconds, rules.tick_seconds)
	tick_accumulator = maxf(0.0, tick_accumulator)
	ticks += 1
	var room := cap - maxi(0, live_total)
	if room <= 0:
		cap_blocked_ticks += 1
		return picks
	# Local copy of the per-type counts so several spawns in one tick respect
	# EnemyDefinition.max_alive as well.
	var counts := live_by_id.duplicate()
	var guard := 0
	while picks.size() < rules.max_spawns_per_tick and room > 0 and guard < 16:
		guard += 1
		if next_pick.is_empty():
			_plan_next(elapsed, counts)
			if next_pick.is_empty():
				break
		var definition: EnemyDefinition = next_pick.get("definition", null)
		if _is_type_full(definition, counts):
			# The planned type filled up while we saved for it: plan again
			# among the types that still have room (one extra roll).
			type_blocked_picks += 1
			next_pick = {}
			_plan_next(elapsed, counts)
			continue
		var cost: float = next_pick["cost"]
		if points + POINT_EPSILON < cost:
			break
		points = maxf(0.0, points - cost)
		points_spent += cost
		var pick := next_pick.duplicate()
		var elite: bool = pick["elite"]
		pick["health_multiplier"] = roll_health_multiplier(elapsed, elite)
		var base_xp := definition.xp_reward if definition != null else 1
		pick["xp_reward"] = xp_for(base_xp, elapsed, elite)
		picks.append(pick)
		next_pick = {}
		room -= 1
		var id: StringName = definition.id if definition != null else &"walker"
		counts[id] = int(counts.get(id, 0)) + 1
		spawned_total += 1
		spawned_by_id[id] = int(spawned_by_id.get(id, 0)) + 1
		if elite:
			elites_spawned += 1
	return picks


func refund(pick: Dictionary) -> void:
	# The director could not place a returned pick (for example no spawn
	# marker exists). Give the points back (within the reserve cap) and keep
	# the statistics honest. The enemy is simply re-planned later.
	var cost := float(pick.get("cost", 0.0))
	points = minf(points + cost, get_reserve_cap())
	points_spent -= cost
	spawned_total = maxi(0, spawned_total - 1)
	var definition: EnemyDefinition = pick.get("definition", null)
	var id: StringName = definition.id if definition != null else &"walker"
	spawned_by_id[id] = maxi(0, int(spawned_by_id.get(id, 0)) - 1)
	if bool(pick.get("elite", false)):
		elites_spawned = maxi(0, elites_spawned - 1)


func get_reserve_cap() -> float:
	return maxf(rules.max_reserve_points, float(next_pick.get("cost", 0.0)))


func roll_health_multiplier(elapsed: float, elite: bool) -> float:
	# Stochastic rounding to steps of health_quantum (see DirectorRules
	# "PER-INSTANCE MODIFIERS"). The expected value equals the curve, but
	# individual enemies only take whole steps, so hits-to-kill grow gradually.
	# Exactly one randf() per call, whatever the curve value is.
	var curve := health_multiplier(elapsed)
	var quantum := rules.health_quantum
	var steps := curve / quantum
	var low := floorf(steps)
	var roll := rng.randf()
	if roll < steps - low:
		low += 1.0
	var result := maxf(1.0, low * quantum)
	if elite:
		result *= rules.elite_health_multiplier
	return clampf(result, 1.0, MAX_HEALTH_MULTIPLIER)


func _plan_next(elapsed: float, counts: Dictionary) -> void:
	# Roll the next enemy type (and its elite flag) from the current stage.
	# Two randf() draws, always; re-plans after a full type add one more.
	# Stage and mixture use the PACING clock, the elite roll the REAL time.
	next_pick = {}
	var type_roll := rng.randf()
	var elite_roll := rng.randf()
	var definition: EnemyDefinition = null
	if map != null:
		var paced := pacing_time(elapsed)
		var stage := map.get_stage(paced)
		if stage == null:
			return
		definition = stage.choose_filtered(type_roll, cost_bias(paced), _full_types(stage, counts))
		if definition == null:
			return
	var elite := elite_roll < elite_chance(elapsed)
	var cost := (definition.spawn_cost if definition != null else 1.0)
	if elite:
		cost *= rules.elite_cost_multiplier
	next_pick = {"definition": definition, "cost": maxf(0.1, cost), "elite": elite}


func _full_types(stage: EnemySpawnStage, counts: Dictionary) -> Dictionary:
	var full := {}
	for definition in stage.enemies:
		if _is_type_full(definition, counts):
			full[definition.id] = true
	return full


static func _is_type_full(definition: EnemyDefinition, counts: Dictionary) -> bool:
	if definition == null or definition.max_alive <= 0:
		return false
	return int(counts.get(definition.id, 0)) >= definition.max_alive


# ----------------------------------------------------------------- snapshot --

func to_snapshot() -> Dictionary:
	# Plain data for validation and inspection: bank, tick phase, planned
	# enemy (by ID) and RNG position. Area travel retains this live model and
	# retargets its map; it does not recreate it from this snapshot.
	var planned: EnemyDefinition = next_pick.get("definition", null)
	return {
		"version": SNAPSHOT_VERSION,
		"points": points,
		"tick_accumulator": tick_accumulator,
		"next_id": planned.id if planned != null else &"",
		"next_cost": float(next_pick.get("cost", 0.0)),
		"next_elite": bool(next_pick.get("elite", false)),
		"has_next": not next_pick.is_empty(),
		"rng_seed": rng.seed,
		"rng_state": rng.state,
		"spawned_total": spawned_total,
		"pacing_scale": pacing_scale,
	}


func restore_snapshot(data: Dictionary) -> bool:
	# Restores to_snapshot() output into THIS model (same rules and map).
	# Values are clamped; an unknown planned ID simply re-plans next step.
	if int(data.get("version", -1)) != SNAPSHOT_VERSION:
		return false
	points = clampf(float(data.get("points", 0.0)), 0.0, rules.max_reserve_points * 10.0)
	if not is_finite(points):
		points = 0.0
	tick_accumulator = clampf(float(data.get("tick_accumulator", 0.0)), 0.0, rules.tick_seconds)
	rng.seed = int(data.get("rng_seed", rng.seed))
	rng.state = int(data.get("rng_state", rng.state))
	spawned_total = maxi(0, int(data.get("spawned_total", 0)))
	next_pick = {}
	if bool(data.get("has_next", false)):
		var definition := _find_definition(StringName(data.get("next_id", &"")))
		if definition != null or map == null:
			next_pick = {
				"definition": definition,
				"cost": maxf(0.1, float(data.get("next_cost", 1.0))),
				"elite": bool(data.get("next_elite", false)),
			}
	return true


func _find_definition(id: StringName) -> EnemyDefinition:
	if map == null or id == &"":
		return null
	for stage in map.spawn_stages:
		if stage == null:
			continue
		for definition in stage.enemies:
			if definition != null and definition.id == id:
				return definition
	return null
