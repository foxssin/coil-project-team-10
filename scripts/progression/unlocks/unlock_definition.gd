class_name UnlockDefinition
extends Resource

# ---------------------------------------------------------------------------
# UnlockDefinition: the availability rule of ONE piece of selectable content
# (shared, read-only data in data/progression/unlocks/*.tres, registered in
# the ProgressionCatalog).
#
# TARGETS
#   CHARACTER     target_id = CharacterDefinition.id (stable id, never the
#                 catalog index or the display name)
#   STARTING_MAP  target_id = MapDefinition.id of a STARTING WORLD listed in
#                 ProgressionCatalog.starting_maps. Area maps used inside a
#                 run (the Sunken Cistern spawn rules) are not starting worlds
#                 and can never be locked by this rule.
#
# AVAILABILITY
#   default_available = true   available on every profile (all shipped
#                              content); required_achievements must be empty
#   default_available = false  available once EVERY id in
#                              required_achievements is earned; the grant is
#                              then recorded in the profile under `id` and is
#                              never revoked. A locked rule without
#                              requirements is a validation error.
# Content without any rule is available (adding a character never locks it
# by accident). Locks are enforced at the selection and run-start boundaries
# (CharacterSelect, Arena start gate), not only by dimming a card.
# ---------------------------------------------------------------------------

enum TargetKind { CHARACTER, STARTING_MAP }

const MAX_REQUIREMENTS := 8

@export var id: StringName = &""
@export var target_kind: TargetKind = TargetKind.CHARACTER
@export var target_id: StringName = &""
@export var default_available: bool = true
@export var required_achievements: Array[StringName] = []


func validate() -> PackedStringArray:
	var problems := PackedStringArray()
	var label := String(id) if id != &"" else "<no id>"
	if not ProfileData.is_valid_key(String(id)):
		problems.append("unlock %s: id must be a stable lowercase id" % label)
	if not ProfileData.is_valid_key(String(target_id)):
		problems.append("unlock %s: target_id must be a stable id" % label)
	if int(target_kind) < 0 or int(target_kind) >= TargetKind.size():
		problems.append("unlock %s: unknown target kind" % label)
	if default_available and not required_achievements.is_empty():
		problems.append("unlock %s: default content cannot also list requirements" % label)
	if not default_available and required_achievements.is_empty():
		problems.append("unlock %s: locked content needs at least one required achievement" % label)
	if required_achievements.size() > MAX_REQUIREMENTS:
		problems.append("unlock %s: at most %d requirements" % [label, MAX_REQUIREMENTS])
	return problems


func target_key() -> String:
	return "%d:%s" % [int(target_kind), target_id]
