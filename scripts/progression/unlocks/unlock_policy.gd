class_name UnlockPolicy
extends RefCounted

# ---------------------------------------------------------------------------
# UnlockPolicy: availability questions for selectable content.
#
#   is_available()      no rule -> available; default rule -> available;
#                       locked rule -> available once recorded in the profile
#                       or once all its required achievements are earned
#   missing_requirements()  the achievements still needed (for UI text)
#   first_available()   the first available id of an ORDERED candidate list
#                       (menu order); used to replace a saved locked choice
#   pick_random_available()  a random choice that can only return available
#                       content (or &"" when nothing is available)
# The caller enforces the answer at its boundary: CharacterSelect refuses a
# locked card and Play, the Arena start gate replaces a locked character or
# starting world before the run begins (a debug fixture may bypass it, which
# taints that run). Pure model: no autoload identifiers.
# ---------------------------------------------------------------------------


static func is_available(catalog: ProgressionCatalog, profile: ProfileData,
		kind: UnlockDefinition.TargetKind, target: StringName) -> bool:
	if catalog == null:
		return true
	var rule := catalog.find_unlock(kind, target)
	if rule == null or rule.default_available:
		return true
	if profile != null and profile.has_unlock(rule.id):
		return true
	return ProgressionRules.requirements_met(profile, rule)


static func missing_requirements(catalog: ProgressionCatalog, profile: ProfileData,
		kind: UnlockDefinition.TargetKind, target: StringName) -> Array[AchievementDefinition]:
	var missing: Array[AchievementDefinition] = []
	if is_available(catalog, profile, kind, target):
		return missing
	var rule := catalog.find_unlock(kind, target)
	for required in rule.required_achievements:
		if profile != null and profile.has_achievement(required):
			continue
		var definition := catalog.get_achievement(required)
		if definition != null:
			missing.append(definition)
	return missing


static func first_available(catalog: ProgressionCatalog, profile: ProfileData,
		kind: UnlockDefinition.TargetKind, ordered: Array[StringName]) -> int:
	# Index into `ordered`, or -1 when nothing is available.
	for index in range(ordered.size()):
		if is_available(catalog, profile, kind, ordered[index]):
			return index
	return -1


static func pick_random_available(catalog: ProgressionCatalog, profile: ProfileData,
		kind: UnlockDefinition.TargetKind, candidates: Array[StringName], rng: RandomNumberGenerator) -> StringName:
	var eligible: Array[StringName] = []
	for target in candidates:
		if is_available(catalog, profile, kind, target):
			eligible.append(target)
	if eligible.is_empty() or rng == null:
		return &""
	return eligible[rng.randi_range(0, eligible.size() - 1)]
