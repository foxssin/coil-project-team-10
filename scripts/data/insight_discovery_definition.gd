class_name InsightDiscoveryDefinition
extends Resource

# Read-only data for one discoverable TYPE. Live positions belong to the
# field; stable claimed IDs belong to RunState.insight. Never put mutable
# "claimed" flags on a shared .tres resource.
#
# REWARD KINDS (reward_kind)
#   none    a visual trace; proximity records it, nothing is offered
#   xp      a cache: one frozen XP grant per area (xp_fraction of the bar)
#   level   a shrine: one bonus level with the normal upgrade choice
#   summon  (package 10) an OPTIONAL ENCOUNTER: accepting does not award
#           anything by itself. It records the activation, reserves one ledger
#           slot for the completion, and asks the BossDirector to start the
#           encounter. Only a genuine kill of that boss can pay its reward
#           (see InsightDiscoveryModel.claim and BossDirector OPTIONAL EVENTS).
# Every consumer must branch on the kind EXPLICITLY. An unknown kind is
# rejected at offer creation; it never falls through to the XP branch.
@export var id: StringName = &""
@export var display_name: String = ""
@export_range(1, 3) var required_rank: int = 1
@export_enum("any", "human", "mutated") var identity: String = "any"
@export var allowed_areas := PackedStringArray(["surface", "cistern"])
@export_enum("traces", "cache", "shrine", "mirror") var visual_kind: String = "traces"
@export_enum("none", "xp", "level", "summon") var reward_kind: String = "none"
# False: one instance per area. True: all areas share ONE claim per run.
@export var global_claim: bool = false
@export_range(0.01, 1.0) var xp_fraction: float = 0.25
@export_multiline var human_text: String = ""
@export_multiline var mutated_text: String = ""
# Optional artist-authored visual replacement. It must instantiate Node3D
# and must be cosmetic (no collision, hazard, AI or reward script).
@export var visual_scene: PackedScene

const VISUAL_KINDS := ["traces", "cache", "shrine", "mirror"]
const REWARD_KINDS := ["none", "xp", "level", "summon"]


func is_valid() -> bool:
	# A summon must be a single global claim: its activation ID is the run's
	# at-most-once boundary, so a per-area copy would allow a second fight.
	var key := String(id)
	return not key.is_empty() and key == key.strip_edges() and key.length() <= 32 \
		and required_rank >= 1 and required_rank <= InsightState.MAX_RANK \
		and InsightState.IDENTITIES.has(StringName(identity)) \
		and VISUAL_KINDS.has(visual_kind) \
		and REWARD_KINDS.has(reward_kind) \
		and (reward_kind != "summon" or global_claim) \
		and is_finite(xp_fraction) and xp_fraction > 0.0 and xp_fraction <= 1.0


func claim_id(area: StringName) -> StringName:
	# Global shrine identity makes cross-area reward farming impossible.
	if global_claim:
		return StringName("insight.%s" % id)
	return StringName("insight.%s.%s" % [area, id])


func allows(area: StringName) -> bool:
	var key := String(area)
	return is_valid() and not key.is_empty() and key == key.strip_edges() \
		and allowed_areas.has(key) and key.length() <= 32


func describe(human: bool) -> String:
	return human_text if human else mutated_text
