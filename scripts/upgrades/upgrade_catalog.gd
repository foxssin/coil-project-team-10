extends RefCounted

# ---------------------------------------------------------------------------
# UpgradeCatalog: the shared, read-only list of every UpgradeDefinition.
#
# Like scripts/character_catalog.gd this is a preloaded script, not an
# autoload or manager node: it only lists data. Never modify a returned
# definition; owned ranks live in each Player's UpgradeState.
#
# ADDING AN UPGRADE
# 1. Duplicate a similar file in data/upgrades/ (FileSystem dock).
# 2. Give it a NEW unique `id`, a display_name, character_tags, max_rank and
#    rank_values whose arrays have exactly max_rank entries.
# 3. Append its preload() line below. Order does not change gameplay IDs,
#    but it is the deterministic order offers are drawn from, so appending
#    keeps old seeded test expectations stable.
# validate() reports mistakes (duplicate IDs, unknown stats, wrong table
# lengths, missing prerequisites). Call it explicitly when checking new data;
# the repository does not currently include an automatic validation runner.
#
# SHARED UPGRADES
# A definition tagged "*" is offered to every character. The only shared
# entry in package 0 was Dune Mastery. Package 8 prepares Dune Sight, but
# enabled_in_runs=false keeps the foundation-only card out of regular
# offers until discoverable content ships. Explicit debug fixtures opt in.
# Infection and cures exist since package 1,
# but cure-capacity and infection-resistance cards were not part of that
# package's approved scope, so they are still absent too.
# ---------------------------------------------------------------------------

const WeaponStatsScript := preload("res://scripts/upgrades/weapon_stats.gd")

const DEFINITIONS := [
	# Gunslinger (pistol)
	preload("res://data/upgrades/quickdraw.tres"),
	preload("res://data/upgrades/heavy_rounds.tres"),
	preload("res://data/upgrades/split_shot.tres"),
	preload("res://data/upgrades/deadeye.tres"),
	preload("res://data/upgrades/piercing_rounds.tres"),
	preload("res://data/upgrades/ricochet.tres"),
	preload("res://data/upgrades/long_barrel.tres"),
	preload("res://data/upgrades/execution.tres"),
	# Scattergunner (shotgun)
	preload("res://data/upgrades/fast_pump.tres"),
	preload("res://data/upgrades/buckshot.tres"),
	preload("res://data/upgrades/extra_pellets.tres"),
	preload("res://data/upgrades/tight_choke.tres"),
	preload("res://data/upgrades/long_shells.tres"),
	preload("res://data/upgrades/stopping_power.tres"),
	preload("res://data/upgrades/breach_shot.tres"),
	preload("res://data/upgrades/double_blast.tres"),
	# Desert Reaper (saber)
	preload("res://data/upgrades/swift_cuts.tres"),
	preload("res://data/upgrades/sharpened_edge.tres"),
	preload("res://data/upgrades/long_reach.tres"),
	preload("res://data/upgrades/wide_sweep.tres"),
	preload("res://data/upgrades/heavy_slash.tres"),
	preload("res://data/upgrades/bleeding_edge.tres"),
	preload("res://data/upgrades/whirlwind.tres"),
	preload("res://data/upgrades/sand_step.tres"),
	# Shared endless fallback
	preload("res://data/upgrades/dune_mastery.tres"),
	# Foundation prepared for all characters; disabled for normal runs until
	# discoverable content ships. The debug fixture can opt in per instance.
	preload("res://data/upgrades/dune_sight.tres"),
]


static func all() -> Array:
	return DEFINITIONS


static func get_definition(id: StringName) -> UpgradeDefinition:
	# Linear search over ~25 entries is cheap and keeps this script stateless.
	# Returns null for unknown IDs; callers treat that as "invalid choice".
	for definition in DEFINITIONS:
		if (definition as UpgradeDefinition).id == id:
			return definition
	return null


static func for_character(character_id: StringName) -> Array[UpgradeDefinition]:
	# The character's own cards plus every shared ("*") card, in catalog order.
	var result: Array[UpgradeDefinition] = []
	for definition in DEFINITIONS:
		var upgrade := definition as UpgradeDefinition
		if upgrade.applies_to(character_id):
			result.append(upgrade)
	return result


static func validate() -> PackedStringArray:
	# Data integrity check for tests and for designers adding new files.
	# Returns human-readable problems; an empty array means the data is sane.
	var problems := PackedStringArray()
	var seen := {}
	for definition in DEFINITIONS:
		var upgrade := definition as UpgradeDefinition
		if upgrade == null:
			problems.append("A catalog entry is not an UpgradeDefinition.")
			continue
		var label := String(upgrade.id)
		if upgrade.id == &"":
			problems.append("An upgrade has an empty id.")
		if seen.has(upgrade.id):
			problems.append("Duplicate upgrade id %s." % label)
		seen[upgrade.id] = true
		if upgrade.character_tags.is_empty():
			problems.append("%s has no character_tags." % label)
		if upgrade.weight <= 0.0:
			problems.append("%s has a non-positive weight." % label)
		for stat in upgrade.get_stat_names():
			if not WeaponStatsScript.STAT_RULES.has(stat):
				problems.append("%s uses unknown stat %s." % [label, stat])
		if upgrade.is_uncapped():
			if upgrade.uncapped_stats.is_empty() or upgrade.uncapped_step <= 0.0:
				problems.append("%s is uncapped but has no growing stat." % label)
		else:
			if upgrade.rank_values.is_empty():
				problems.append("%s has no rank_values." % label)
			for key in upgrade.rank_values.keys():
				var table := PackedFloat32Array(upgrade.rank_values[key])
				if table.size() != upgrade.max_rank:
					problems.append("%s: %s has %d values for max_rank %d." % [label, key, table.size(), upgrade.max_rank])
		# Approved rank policy: 5 standard, 3 strong mechanical, 1 binary, 0 Mastery.
		if not [0, 1, 3, 5].has(upgrade.max_rank):
			problems.append("%s has max_rank %d outside the approved policy." % [label, upgrade.max_rank])
	# Prerequisites must name existing upgrades with a reachable rank.
	for definition in DEFINITIONS:
		var upgrade := definition as UpgradeDefinition
		for key in upgrade.prerequisites.keys():
			var required := get_definition(StringName(key))
			if required == null:
				problems.append("%s requires unknown upgrade %s." % [upgrade.id, key])
				continue
			var needed := int(upgrade.prerequisites[key])
			if not required.is_uncapped() and needed > required.max_rank:
				problems.append("%s requires %s rank %d above its cap." % [upgrade.id, key, needed])
			if StringName(key) == upgrade.id:
				problems.append("%s requires itself." % upgrade.id)
	return problems
