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
#   enemies_defeated            COUNTER  run end: the run's kill count
#   scheduled_bosses_defeated   COUNTER  run end: scheduled boss kills of the run
#   survival_victories          COUNTER  run end: a verified Survival win
#   survival_victory_characters SET      run end: character ids with a
#                                        verified Survival win
#   completed_run_characters    SET      run end: character ids that reached a
#                                        result screen
#   endless_best_seconds        BEST     run end: longest Endless run (whole
#                                        seconds)
#   cistern_trials_cleared      COUNTER  immediately: a verified cistern trial
#                                        completion (milestone)
#   optional_boss_victories     COUNTER  immediately: a verified optional boss
#                                        reward commit (milestone)
#   optional_bosses_defeated    SET      immediately: the boss ids of those
#                                        victories (for example
#                                        "thirsting_saint")
# A SET metric used WITH an achievement subject counts 1 when the subject is
# in the set, otherwise 0. Without a subject it counts distinct entries.
#
# MILESTONES are the verified, immediately committed facts. Their ids are the
# keys of MILESTONES; the value says whether a subject id is required.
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
}

# Milestone id -> a subject id is required.
const MILESTONE_CISTERN_TRIAL := &"cistern_trial_cleared"
const MILESTONE_OPTIONAL_BOSS := &"optional_boss_defeated"
const MILESTONES := {
	MILESTONE_CISTERN_TRIAL: false,
	MILESTONE_OPTIONAL_BOSS: true,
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


static func apply_run_result(profile: ProfileData, facts: Dictionary) -> bool:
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
	changed = profile.add_counter(ENEMIES_DEFEATED, kills) or changed
	changed = profile.add_counter(SCHEDULED_BOSSES_DEFEATED, bosses) or changed
	if character_id != &"":
		changed = profile.add_to_set(COMPLETED_RUN_CHARACTERS, character_id) or changed
	if mode == MODE_ENDLESS:
		changed = profile.raise_best(ENDLESS_BEST_SECONDS, seconds) or changed
	elif mode == MODE_SURVIVAL and bool(facts.get("victory", false)) \
			and bool(facts.get("survival_requirement_met", false)):
		changed = profile.add_counter(SURVIVAL_VICTORIES, 1) or changed
		if character_id != &"":
			changed = profile.add_to_set(SURVIVAL_VICTORY_CHARACTERS, character_id) or changed
	return changed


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
	return false


static func is_valid_milestone(milestone_id: StringName, subject: StringName = &"") -> bool:
	if not MILESTONES.has(milestone_id):
		return false
	if bool(MILESTONES[milestone_id]):
		return ProfileData.is_valid_key(String(subject))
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
