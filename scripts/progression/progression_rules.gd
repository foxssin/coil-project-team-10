class_name ProgressionRules
extends RefCounted

# ---------------------------------------------------------------------------
# ProgressionRules: deterministic evaluation of achievements and unlock
# grants against one ProfileData and one ProgressionCatalog.
#
#   evaluate()  walks the catalog in order until nothing changes (bounded by
#               the catalog size, so prerequisite chains resolve in one call
#               and a malformed cycle cannot loop). It grants every achievement
#               whose prerequisites are earned and whose metric reached its
#               goal, then records every locked unlock whose required
#               achievements are all earned. Grants are idempotent (the
#               profile stores each id once) and never revoked. Unknown ids
#               already in the profile are kept and ignored.
# The ProgressionService is the only production caller; it decides when to
# notify, mirror and save. Pure model: no autoload identifiers.
# ---------------------------------------------------------------------------


static func metric_value(profile: ProfileData, definition: AchievementDefinition) -> int:
	if definition == null:
		return 0
	return ProgressMetrics.value_of(profile, definition.metric, definition.subject)


static func prerequisites_met(profile: ProfileData, definition: AchievementDefinition) -> bool:
	for required in definition.prerequisites:
		if profile == null or not profile.has_achievement(required):
			return false
	return true


static func is_achievement_ready(profile: ProfileData, definition: AchievementDefinition) -> bool:
	return definition != null and prerequisites_met(profile, definition) \
		and metric_value(profile, definition) >= definition.goal


static func evaluate(profile: ProfileData, catalog: ProgressionCatalog) -> Dictionary:
	# Returns {"achievements": Array[StringName], "unlocks": Array[StringName]}
	# with the ids granted by THIS call, in grant order.
	var granted_achievements: Array[StringName] = []
	var granted_unlocks: Array[StringName] = []
	if profile == null or catalog == null:
		return {"achievements": granted_achievements, "unlocks": granted_unlocks}
	for pass_index in range(catalog.achievements.size() + 1):
		var changed := false
		for definition in catalog.achievements:
			if definition == null or profile.has_achievement(definition.id):
				continue
			if is_achievement_ready(profile, definition) and profile.grant_achievement(definition.id):
				granted_achievements.append(definition.id)
				changed = true
		if not changed:
			break
	for rule in catalog.unlocks:
		if rule == null or rule.default_available or profile.has_unlock(rule.id):
			continue
		if requirements_met(profile, rule) and profile.grant_unlock(rule.id):
			granted_unlocks.append(rule.id)
	return {"achievements": granted_achievements, "unlocks": granted_unlocks}


static func requirements_met(profile: ProfileData, rule: UnlockDefinition) -> bool:
	if rule == null or rule.required_achievements.is_empty():
		return false
	for required in rule.required_achievements:
		if profile == null or not profile.has_achievement(required):
			return false
	return true
