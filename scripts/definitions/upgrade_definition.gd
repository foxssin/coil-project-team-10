class_name UpgradeDefinition
extends Resource

# ---------------------------------------------------------------------------
# UpgradeDefinition: read-only data for ONE upgrade card ("Quickdraw",
# "Bleeding Edge", "Sand Step" ...).
#
# OWNERSHIP
# Every upgrade is a .tres file in res://data/upgrades/ listed by
# scripts/upgrades/upgrade_catalog.gd. Like WeaponDefinition, a definition is
# shared by every Player and menu that loads it, so it is NEVER modified at
# runtime. The mutable part (how many ranks this run has bought) lives in
# UpgradeState, which belongs to the live Player and dies with the scene.
#
# STABLE ID
# `id` is the identity used everywhere in gameplay: offers store IDs, the
# upgrade menu emits the chosen ID, and UpgradeState validates that ID
# against the stored offer, the rank cap and the prerequisites. Card POSITION
# never means anything. Renaming display_name is harmless; changing `id`
# breaks tests and any future saved build, so treat it like a database key.
#
# HOW AN UPGRADE CHANGES THE GAME (no per-upgrade code)
# rank_values maps a stat name to the stat's TOTAL contribution at every
# rank. Index 0 is rank 1, index 1 is rank 2 and so on, so the array length
# must equal max_rank. Example (Quickdraw):
#   rank_values = { "interval_mult": PackedFloat32Array(0.9, 0.81, ...) }
# means "rank 1 multiplies the attack interval by 0.9, rank 2 by 0.81".
# WeaponStats (scripts/upgrades/weapon_stats.gd) owns the list of valid stat
# names, how several contributions combine (multiply, add, max, ...) and the
# weapon caps. Because previews are built by running the same WeaponStats
# code with "rank + 1", a card's preview can never disagree with gameplay.
#
# RANK POLICY (approved 30 November 2026)
# - Standard numerical upgrades: max_rank 5.
# - Strong mechanical upgrades: max_rank 3 (1 would be a binary unlock).
# - Mastery: max_rank 0 means "uncapped". It uses the uncapped curve below
#   instead of rank_values and is only offered once the finite pool is empty.
# Every offered rank must change at least one final stat; UpgradeState
# rejects a rank whose stats would be identical after weapon caps.
#
# ELIGIBILITY
# character_tags lists CharacterDefinition.id values ("gunslinger",
# "scattergunner", "desert_reaper"). The single tag "*" marks a shared
# upgrade offered to every character. prerequisites maps another upgrade ID
# to the minimum rank it needs before this card can be offered.
#
# OFFERS
# weight is a relative draw chance (2.0 is twice as likely as 1.0). The
# category tells the offer generator which cards are OFFENSE: whenever an
# eligible offensive card exists, at least one of the three cards is one.
# ---------------------------------------------------------------------------

# OFFENSE raises damage output directly (damage, cadence, extra hits, procs).
# UTILITY changes range, control or mobility. MASTERY is the endless fallback.
enum Category { OFFENSE, UTILITY, MASTERY }

# Stable gameplay identifier, e.g. &"quickdraw". Unique across the catalog.
@export var id: StringName = &""
# Upper-case card heading, matching the old menu style ("QUICKDRAW").
@export var display_name: String = "UPGRADE"
# One short line under the heading. The numeric preview is generated.
@export var description: String = ""
@export var category: Category = Category.OFFENSE
# CharacterDefinition.id values that may receive this card; "*" = everyone.
@export var character_tags: PackedStringArray = PackedStringArray()
# 5 for standard, 3 for strong mechanical, 1 for a binary unlock, 0 = uncapped.
@export_range(0, 10) var max_rank: int = 5
# Relative draw weight among the eligible cards of one offer.
@export_range(0.0, 10.0) var weight: float = 1.0
# Upgrade ID (String) -> minimum rank (int) that must be owned first.
@export var prerequisites: Dictionary = {}
# Content may be prepared before its encounters ship. Disabled definitions
# stay out of normal offers AND Mastery exhaustion; explicit debug fixtures
# can opt in locally without changing this shared resource.
@export var enabled_in_runs: bool = true
# Stat name (String) -> PackedFloat32Array of total values for ranks 1..max.
@export var rank_values: Dictionary = {}

@export_group("Mastery (uncapped)")
# Only used when max_rank is 0. Every listed stat receives
#   uncapped_base + uncapped_step * sqrt(rank)
# which keeps growing forever but by less each time (diminishing returns).
@export var uncapped_stats: PackedStringArray = PackedStringArray()
@export var uncapped_base: float = 1.0
@export var uncapped_step: float = 0.1
# True: offered only after every finite card of the character is exhausted.
@export var requires_exhausted_pool: bool = false


func is_uncapped() -> bool:
	return max_rank <= 0


func is_offense() -> bool:
	return category == Category.OFFENSE


func is_mastery() -> bool:
	return category == Category.MASTERY


func applies_to(character_id: StringName) -> bool:
	# A shared card uses "*"; otherwise the character's stable ID must match.
	return character_tags.has("*") or character_tags.has(String(character_id))


func get_stat_names() -> PackedStringArray:
	# Every stat this definition can influence, used for validation and for
	# deciding which preview lines are relevant to this card.
	if is_uncapped():
		return uncapped_stats
	var names := PackedStringArray()
	for key in rank_values.keys():
		names.append(String(key))
	return names


func has_stat(stat: String) -> bool:
	return get_stat_names().has(stat)


func get_value(stat: String, rank: int) -> float:
	# Total contribution of THIS upgrade to `stat` at `rank`. Callers only ask
	# for ranks >= 1 (rank 0 contributes nothing and is skipped by WeaponStats).
	# Ranks above the table are clamped to the last entry, so a corrupted rank
	# can never index outside the array.
	if is_uncapped():
		return uncapped_base + uncapped_step * sqrt(float(maxi(rank, 0)))
	var values: Variant = rank_values.get(stat, null)
	if values == null:
		values = rank_values.get(StringName(stat), null)
	if values == null:
		return 0.0
	var table := PackedFloat32Array(values)
	if table.is_empty():
		return 0.0
	return table[clampi(rank, 1, table.size()) - 1]
