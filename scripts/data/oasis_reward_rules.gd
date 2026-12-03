class_name OasisRewardRules
extends Resource

# ---------------------------------------------------------------------------
# OasisRewardRules: tuning of the OASIS REWARD CHOICE.
#
# HOW IT DIFFERS FROM THE ORIGINAL OASIS (a plain cure)
# A finished drinking channel no longer applies a cure directly. It opens a
# paused modal with exactly three clearly different gifts; the player takes
# ONE, and only then the oasis dries up:
#   DRINK      infected -> cleansed through RunState.collect_cure() (the
#                          same heal + normal 2 s immunity as a cure pickup,
#                          infection_episode kept); healthy -> +1 carried
#                          cure. Disabled (visible, greyed) while healthy
#                          with a full pouch, and re-checked when accepted.
#   SUPPLIES   XP = max(supplies_min_xp, floor(supplies_xp_fraction x the
#              FULL requirement of the CURRENT level)), frozen when the
#              offer is created (not the XP still missing). Granted through
#              RunState.add_xp(), so gained levels queue the normal upgrade
#              choices. No free weapon rank.
#   BLESSING   one temporary blessing drawn ONCE per offer from `blessings`
#              (e.g. +10% walk speed or +15% attack rate for 30 s); its name
#              and numbers are visible before choosing. See
#              BlessingDefinition / BlessingState.
# Because the other gifts are useful too, a healthy player with a FULL pouch
# may now channel (the original cure-only oasis refused to start the
# channel in that case).
#
# OWNERSHIP
# Read-only shared file (data/run/standard_oasis_reward_rules.tres) assigned
# to the Arena's `oasis_reward_rules` export; OasisRewardModel works on a
# sanitized copy. An empty or broken blessing list falls back to the two
# built-in default blessings, so the modal can never show an empty card.
# ---------------------------------------------------------------------------

# SUPPLIES: fraction of the current level's full XP requirement.
@export_range(0.0, 1.0, 0.01) var supplies_xp_fraction: float = 0.25
@export_range(1, 1000) var supplies_min_xp: int = 1
# The blessing pool (one is drawn per offer, uniformly).
@export var blessings: Array[BlessingDefinition] = []

const HARD_MAX_BLESSINGS := 16


func sanitized() -> OasisRewardRules:
	var copy := OasisRewardRules.new()
	copy.supplies_xp_fraction = clampf(supplies_xp_fraction, 0.0, 1.0) if is_finite(supplies_xp_fraction) else 0.25
	copy.supplies_min_xp = clampi(supplies_min_xp, 1, 1000)
	var pool: Array[BlessingDefinition] = []
	for definition in blessings:
		if definition != null and pool.size() < HARD_MAX_BLESSINGS:
			pool.append(definition.sanitized())
	if pool.is_empty():
		pool = default_blessings()
	copy.blessings = pool
	return copy


static func default_blessings() -> Array[BlessingDefinition]:
	# Built-in fallback that matches the shipped data/blessings files.
	var swift := BlessingDefinition.new()
	swift.id = &"swift_sands"
	swift.display_name = "Swift Sands"
	swift.kind = BlessingDefinition.KIND_MOVE_SPEED
	swift.bonus = 0.10
	swift.duration_seconds = 30.0
	var fury := BlessingDefinition.new()
	fury.id = &"suns_fury"
	fury.display_name = "Sun's Fury"
	fury.kind = BlessingDefinition.KIND_ATTACK_RATE
	fury.bonus = 0.15
	fury.duration_seconds = 30.0
	var pool: Array[BlessingDefinition] = [swift.sanitized(), fury.sanitized()]
	return pool
