class_name AchievementDefinition
extends Resource

# ---------------------------------------------------------------------------
# AchievementDefinition: one declarative achievement rule (shared, read-only
# data in data/progression/achievements/*.tres, registered in the
# ProgressionCatalog at data/progression/progression_catalog.tres).
#
# RULE
#   earned when  ProgressMetrics.value_of(profile, metric, subject) >= goal
#   and every id in `prerequisites` is already earned.
# There is no expression language and no script in the data: `metric` must be
# a key of ProgressMetrics.KINDS. Evaluation is deterministic (catalog order)
# and grants each id at most once per profile (ProfileData records it).
#
# FIELDS
#   id                 stable lowercase id ("survival_victory"). It is the
#                      profile key: never rename or reuse it after release.
#   display_name       English source message (translated at display)
#   description        English source message stating the EXACT rule
#   metric             supported metric id (see ProgressMetrics)
#   subject            optional entry of a SET metric ("thirsting_saint");
#                      with a subject the goal must be 1
#   goal               1..ProgressMetrics-safe bound (MAX_GOAL)
#   prerequisites      achievement ids that must be earned first (no cycles)
#   platform_api_name  OPTIONAL storefront schema name ("ACH_DUNE_SURVIVOR").
#                      Metadata for a future platform mirror only; no network
#                      call is made and local rewards never depend on it.
# Resources are never modified at runtime.
# ---------------------------------------------------------------------------

const MAX_GOAL := 1000000
const MAX_PREREQUISITES := 8

@export var id: StringName = &""
@export var display_name: String = ""
@export_multiline var description: String = ""
@export var metric: StringName = &""
@export var subject: StringName = &""
@export var goal: int = 1
@export var prerequisites: Array[StringName] = []
@export var platform_api_name: String = ""


func validate() -> PackedStringArray:
	# Field-level problems (English developer text). Cross-references such as
	# prerequisites and duplicates are checked by ProgressionCatalog.validate().
	var problems := PackedStringArray()
	var label := String(id) if id != &"" else "<no id>"
	if not ProfileData.is_valid_key(String(id)):
		problems.append("achievement %s: id must be a stable lowercase id" % label)
	if display_name.strip_edges().is_empty() or description.strip_edges().is_empty():
		problems.append("achievement %s: display_name and description are required" % label)
	if not ProgressMetrics.is_known(metric):
		problems.append("achievement %s: unsupported metric '%s'" % [label, metric])
	if goal < 1 or goal > MAX_GOAL:
		problems.append("achievement %s: goal must be 1..%d" % [label, MAX_GOAL])
	if subject != &"":
		if ProgressMetrics.kind_of(metric) != ProgressMetrics.Kind.SET:
			problems.append("achievement %s: a subject needs a SET metric" % label)
		elif not ProfileData.is_valid_key(String(subject)):
			problems.append("achievement %s: invalid subject id" % label)
		elif goal != 1:
			problems.append("achievement %s: a subject achievement must use goal 1" % label)
	if prerequisites.size() > MAX_PREREQUISITES:
		problems.append("achievement %s: at most %d prerequisites" % [label, MAX_PREREQUISITES])
	if not platform_api_name.is_empty() and not is_valid_api_name(platform_api_name):
		problems.append("achievement %s: platform_api_name must be UPPER_SNAKE_CASE" % label)
	return problems


static func is_valid_api_name(text: String) -> bool:
	if text.is_empty() or text.length() > 64:
		return false
	for index in range(text.length()):
		var code := text.unicode_at(index)
		var upper := code >= 65 and code <= 90
		var digit := code >= 48 and code <= 57
		if index == 0 and not upper:
			return false
		if not (upper or digit or code == 95):
			return false
	return true
