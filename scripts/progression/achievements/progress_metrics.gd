class_name ProgressMetrics
extends RefCounted

# ---------------------------------------------------------------------------
# ProgressMetrics: the SUPPORTED, finite vocabulary of meta-progression
# statistics and how committed gameplay facts change them. Achievement
# definitions may only reference metrics listed in KINDS; anything else is a
# catalog validation error, never a loosely interpreted expression.
#
# METRICS (kind, when it changes)
#   runs_completed              COUNTER  run end: an eligible run reached its
#                                        result screen (victory or defeat)
#   enemies_defeated            COUNTER  runtime: genuine accepted kills
#   scheduled_bosses_defeated   COUNTER  runtime: verified scheduled boss kills
#   survival_victories          COUNTER  run end: a verified Survival win
#   survival_victory_characters SET      run end: character ids with a
#                                        verified Survival win
#   completed_run_characters    SET      run end: character ids that reached a
#                                        result screen
#   endless_best_seconds        BEST     runtime: longest active Endless run (whole
#                                        seconds)
#   cistern_trials_cleared      COUNTER  immediately: a verified cistern trial
#                                        completion (milestone)
#   optional_boss_victories     COUNTER  immediately: a verified optional boss
#                                        reward commit (milestone)
#   optional_bosses_defeated    SET      immediately: the boss ids of those
#                                        victories (for example
#                                        "thirsting_saint")
#   carrion_vultures_defeated   COUNTER  runtime: genuine Carrion Vulture kills
#   burrowing_scorpions_defeated COUNTER runtime: genuine Burrowing Scorpion kills
#   forgotten_shelter_completions COUNTER immediately: a verified Forgotten
#                                        Shelter reward commit (milestone)
#   forgotten_shelter_identities SET     immediately: the identity of those
#                                        visits ("human" or "mutated")
# A SET metric used WITH an achievement subject counts 1 when the subject is
# in the set, otherwise 0. Without a subject it counts distinct entries.
#
# PER-ENEMY KILL METRICS (ENEMY_KILL_METRICS)
# A live run reports cumulative "kills_by_enemy" facts. apply_runtime converts
# them to deltas using the active run's watermark. Only registered enemy ids
# feed individual counters; every genuine death feeds the total exactly once.
# To track another enemy: add a COUNTER constant to KINDS and one
# ENEMY_KILL_METRICS entry. No Arena or enemy code changes.
#
# MILESTONES are the verified, immediately committed facts. Their ids are the
# keys of MILESTONES; the value says whether a subject id is required.
# MILESTONE_SUBJECTS optionally restricts a milestone's subject to a closed
# list (the Forgotten Shelter accepts only "human" and "mutated").
# Survival victories count only when the run reports the actual Survival
# requirement (time AND scheduled boss) as met. Endless has no victory.
# Pure model: no autoload identifiers.
# ---------------------------------------------------------------------------

enum Kind { COUNTER, SET, BEST }

const RUNS_COMPLETED := &"runs_completed"
const ENEMIES_DEFEATED := &"enemies_defeated"
const SCHEDULED_BOSSES_DEFEATED := &"scheduled_bosses_defeated"
const SURVIVAL_VICTORIES := &"survival_victories"
const SURVIVAL_VICTORY_CHARACTERS := &"survival_victory_characters"
const COMPLETED_RUN_CHARACTERS := &"completed_run_characters"
const ENDLESS_BEST_SECONDS := &"endless_best_seconds"
const CISTERN_TRIALS_CLEARED := &"cistern_trials_cleared"
const OPTIONAL_BOSS_VICTORIES := &"optional_boss_victories"
const OPTIONAL_BOSSES_DEFEATED := &"optional_bosses_defeated"
const CARRION_VULTURES_DEFEATED := &"carrion_vultures_defeated"
const BURROWING_SCORPIONS_DEFEATED := &"burrowing_scorpions_defeated"
const FORGOTTEN_SHELTER_COMPLETIONS := &"forgotten_shelter_completions"
const FORGOTTEN_SHELTER_IDENTITIES := &"forgotten_shelter_identities"

const KINDS := {
	RUNS_COMPLETED: Kind.COUNTER,
	ENEMIES_DEFEATED: Kind.COUNTER,
	SCHEDULED_BOSSES_DEFEATED: Kind.COUNTER,
	SURVIVAL_VICTORIES: Kind.COUNTER,
	SURVIVAL_VICTORY_CHARACTERS: Kind.SET,
	COMPLETED_RUN_CHARACTERS: Kind.SET,
	ENDLESS_BEST_SECONDS: Kind.BEST,
	CISTERN_TRIALS_CLEARED: Kind.COUNTER,
	OPTIONAL_BOSS_VICTORIES: Kind.COUNTER,
	OPTIONAL_BOSSES_DEFEATED: Kind.SET,
	CARRION_VULTURES_DEFEATED: Kind.COUNTER,
	BURROWING_SCORPIONS_DEFEATED: Kind.COUNTER,
	FORGOTTEN_SHELTER_COMPLETIONS: Kind.COUNTER,
	FORGOTTEN_SHELTER_IDENTITIES: Kind.SET,
}

# Stable EnemyDefinition.id -> COUNTER metric fed at run end (see PER-ENEMY
# KILL METRICS). Every value must be a COUNTER listed in KINDS.
const ENEMY_KILL_METRICS := {
	&"carrion_vulture": CARRION_VULTURES_DEFEATED,
	&"burrowing_scorpion": BURROWING_SCORPIONS_DEFEATED,
}

# Milestone id -> a subject id is required.
const MILESTONE_CISTERN_TRIAL := &"cistern_trial_cleared"
const MILESTONE_OPTIONAL_BOSS := &"optional_boss_defeated"
const MILESTONE_FORGOTTEN_SHELTER := &"forgotten_shelter_completed"
const MILESTONES := {
	MILESTONE_CISTERN_TRIAL: false,
	MILESTONE_OPTIONAL_BOSS: true,
	MILESTONE_FORGOTTEN_SHELTER: true,
}
# Milestone id -> the only subjects it accepts (milestones not listed accept
# any valid stable id).
const IDENTITY_HUMAN := &"human"
const IDENTITY_MUTATED := &"mutated"
const MILESTONE_SUBJECTS := {
	MILESTONE_FORGOTTEN_SHELTER: [IDENTITY_HUMAN, IDENTITY_MUTATED],
}
# Milestones a run accepts ONCE whatever the subject (ProgressRun dedupes
# them by id alone): the Forgotten Shelter has one reward per run shared by
# both identities, so a second identity in the same run is never counted.
const MILESTONE_ONCE_PER_RUN := {
	MILESTONE_FORGOTTEN_SHELTER: true,
}

const MODE_ENDLESS := &"endless"
const MODE_SURVIVAL := &"survival"

# Per-run sanity bounds of reported facts (a broken caller cannot add more).
const MAX_RUN_KILLS := 1000000
const MAX_RUN_BOSSES := 10000
const MAX_RUN_SECONDS := 604800


static func is_known(metric: StringName) -> bool:
	return KINDS.has(metric)


static func kind_of(metric: StringName) -> int:
	return int(KINDS.get(metric, -1))


static func value_of(profile: ProfileData, metric: StringName, subject: StringName = &"") -> int:
	if profile == null or not KINDS.has(metric):
		return 0
	match int(KINDS[metric]):
		Kind.COUNTER:
			return profile.get_counter(metric)
		Kind.BEST:
			return profile.get_best(metric)
		Kind.SET:
			if subject != &"":
				return 1 if profile.set_has(metric, subject) else 0
			return profile.set_size(metric)
	return 0


static func apply_run_result(profile: ProfileData, facts: Dictionary, include_runtime: bool = true) -> bool:
	# facts: "character_id" StringName, "mode" StringName, "victory" bool,
	# "survival_requirement_met" bool, "elapsed" float seconds, "kills" int,
	# "bosses_defeated" int. Values are re-validated and bounded here.
	if profile == null:
		return false
	var character_id := as_id(facts.get("character_id", &""))
	var mode := as_id(facts.get("mode", &""))
	var kills := _bounded(facts.get("kills", 0), MAX_RUN_KILLS)
	var bosses := _bounded(facts.get("bosses_defeated", 0), MAX_RUN_BOSSES)
	var seconds := _bounded_seconds(facts.get("elapsed", 0.0))
	var changed := profile.add_counter(RUNS_COMPLETED, 1)
	if include_runtime:
		changed = profile.add_counter(ENEMIES_DEFEATED, kills) or changed
		changed = profile.add_counter(SCHEDULED_BOSSES_DEFEATED, bosses) or changed
	if character_id != &"":
		changed = profile.add_to_set(COMPLETED_RUN_CHARACTERS, character_id) or changed
	if mode == MODE_ENDLESS and include_runtime:
		changed = profile.raise_best(ENDLESS_BEST_SECONDS, seconds) or changed
	elif mode == MODE_SURVIVAL and bool(facts.get("victory", false)) \
			and bool(facts.get("survival_requirement_met", false)):
		changed = profile.add_counter(SURVIVAL_VICTORIES, 1) or changed
		if character_id != &"":
			changed = profile.add_to_set(SURVIVAL_VICTORY_CHARACTERS, character_id) or changed
	var by_enemy := enemy_kills(facts.get("kills_by_enemy", {}), kills) if include_runtime else {}
	for enemy_id: StringName in ENEMY_KILL_METRICS:
		var count := int(by_enemy.get(String(enemy_id), 0))
		if count > 0:
			changed = profile.add_counter(ENEMY_KILL_METRICS[enemy_id], count) or changed
	return changed


static func enemy_kills(value: Variant, total_kills: int) -> Dictionary:
	# Validated "kills_by_enemy": String id -> bounded count. Keys may arrive
	# as String or StringName; invalid ids, non-integral counts and anything
	# beyond the run's total kills are dropped or clamped (never doubled).
	var result := {}
	if not value is Dictionary:
		return result
	var source: Dictionary = value
	for key: Variant in source:
		var id := as_id(key)
		if id == &"":
			continue
		var count := mini(_bounded(source[key], MAX_RUN_KILLS), maxi(0, total_kills))
		if count > 0:
			result[String(id)] = count
	return result


static func apply_milestone(profile: ProfileData, milestone_id: StringName, subject: StringName = &"") -> bool:
	if profile == null or not is_valid_milestone(milestone_id, subject):
		return false
	match milestone_id:
		MILESTONE_CISTERN_TRIAL:
			return profile.add_counter(CISTERN_TRIALS_CLEARED, 1)
		MILESTONE_OPTIONAL_BOSS:
			var counted := profile.add_counter(OPTIONAL_BOSS_VICTORIES, 1)
			var listed := profile.add_to_set(OPTIONAL_BOSSES_DEFEATED, subject)
			return counted or listed
		MILESTONE_FORGOTTEN_SHELTER:
			var visited := profile.add_counter(FORGOTTEN_SHELTER_COMPLETIONS, 1)
			var identity := profile.add_to_set(FORGOTTEN_SHELTER_IDENTITIES, subject)
			return visited or identity
	return false


static func is_valid_milestone(milestone_id: StringName, subject: StringName = &"") -> bool:
	if not MILESTONES.has(milestone_id):
		return false
	if bool(MILESTONES[milestone_id]):
		if not ProfileData.is_valid_key(String(subject)):
			return false
		if MILESTONE_SUBJECTS.has(milestone_id):
			return (MILESTONE_SUBJECTS[milestone_id] as Array).has(subject)
		return true
	return subject == &""


static func as_id(value: Variant) -> StringName:
	# Stable ids arrive as String or StringName; anything else is "no id".
	if value is StringName or value is String:
		var text := String(value)
		return StringName(text) if ProfileData.is_valid_key(text) else &""
	return &""


static func _bounded(value: Variant, maximum: int) -> int:
	if value is int:
		return clampi(int(value), 0, maximum)
	if value is float and is_finite(float(value)):
		return int(clampf(float(value), 0.0, float(maximum)))
	return 0


static func _bounded_seconds(value: Variant) -> int:
	if (value is float or value is int) and is_finite(float(value)):
		return int(floorf(clampf(float(value), 0.0, float(MAX_RUN_SECONDS))))
	return 0


static func apply_runtime(profile: ProfileData, facts: Dictionary, watermark: Dictionary) -> bool:
	# Cumulative run facts become positive deltas exactly once. The service
	# owns the watermark for its active run; persisted totals never get replayed
	# at RESULT. No completion or victory metric can be earned from this path.
	if profile == null:
		return false
	var kills := maxi(int(watermark.get("kills", 0)), _bounded(facts.get("kills", 0), MAX_RUN_KILLS))
	var bosses := maxi(int(watermark.get("bosses_defeated", 0)), _bounded(facts.get("bosses_defeated", 0), MAX_RUN_BOSSES))
	var changed := profile.add_counter(ENEMIES_DEFEATED, kills - int(watermark.get("kills", 0)))
	changed = profile.add_counter(SCHEDULED_BOSSES_DEFEATED, bosses - int(watermark.get("bosses_defeated", 0))) or changed
	var before: Dictionary = watermark.get("kills_by_enemy", {})
	var by_enemy := enemy_kills(facts.get("kills_by_enemy", {}), kills)
	for enemy_id: StringName in ENEMY_KILL_METRICS:
		var key := String(enemy_id)
		var current := maxi(int(before.get(key, 0)), int(by_enemy.get(key, 0)))
		changed = profile.add_counter(ENEMY_KILL_METRICS[enemy_id], current - int(before.get(key, 0))) or changed
		before[key] = current
	watermark["kills"] = kills
	watermark["bosses_defeated"] = bosses
	watermark["kills_by_enemy"] = before
	if as_id(facts.get("mode", &"")) == MODE_ENDLESS:
		changed = profile.raise_best(ENDLESS_BEST_SECONDS, _bounded_seconds(facts.get("elapsed", 0.0))) or changed
	return changed
