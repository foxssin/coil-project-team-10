class_name UpgradeState
extends RefCounted

# ---------------------------------------------------------------------------
# UpgradeState: the upgrade ranks ONE run has bought, plus every rule about
# which card may be offered or accepted next.
#
# OWNERSHIP AND LIFETIME
# Player creates one UpgradeState in _ready() and owns it. Restart reloads
# the arena, which creates a new Player and therefore a new, empty state, so
# ranks can never leak into the next run. Nothing here touches nodes, audio
# or the SceneTree, which keeps it easy to test headlessly.
#
# THE RULES (approved upgrade design)
# A card is ELIGIBLE when all of these hold (check_rank_up() returns &""):
#   - the ID exists in this character's pool ("unknown" / "not_in_pool");
#   - the run mode does not exclude it ("mode_excluded": every card whose
#     stats contain one of excluded_stats, e.g. insight_rank = Dune Sight in
#     Timed Survival; set by the Arena from RunModePolicy);
#   - its rank is below max_rank, unless it is uncapped Mastery ("maxed");
#   - FIVE-SKILL BUILD (below): a NEW skill needs a free slot ("build_full");
#   - every prerequisite rank is owned ("prerequisite");
#   - Mastery only: no finite card is eligible any more ("pool_not_exhausted");
#   - buying the next rank changes at least one final stat after all caps
#     ("no_effect"). This is what stops, for example, a sixth projectile
#     rank being offered after max_projectiles was reached through data.
#
# FIVE-SKILL BUILD (every mode and character)
#   A run may SELECT at most MAX_SELECTED_SKILLS (5) distinct BUILD SKILLS:
#   every finite card (max_rank > 0, not requires_exhausted_pool), including
#   Sand Step and Dune Sight. The selected skills are the build skills with
#   rank > 0 (get_selected_skills(), in first-selection order). Further ranks
#   of a selected skill never take another slot. Uncapped DUNE MASTERY is the
#   separate endless reward: never a build skill, never in the slot counter.
#   Run rewards (a bonus level, a Cure slot, challenge XP) and character base
#   stats are not upgrade ranks, so they never take a slot either. The same
#   holds for BASE ABILITIES of a weapon (the Desert Reaper's Sand Step dash,
#   WeaponDefinition.base_dash_*): owned at rank 0, no slot, no fake rank;
#   picking the Sand Step card later IS a selected skill and takes a slot.
#   With 5 selected, a new skill is refused ("build_full") HERE, in
#   check_rank_up(), so offers, stale cards and crafted IDs at the apply()
#   boundary all obey it; only ranks of the selected skills stay eligible.
#   BUILD COMPLETE (is_build_complete(), shown as "MAX LEVEL"): at least one
#   skill is selected and no finite card is eligible any more, i.e. every
#   selected skill is maxed or EFFECTIVELY maxed (its next rank would change
#   no final stat: "no_effect") and no slot/new skill is left. Mastery's
#   pool_not_exhausted rule asks exactly this question, so Dune Mastery is
#   offered from the next level-up after the build completes, even while
#   other catalog cards stay unowned (no global catalog scan). The question
#   is re-asked live: should a later stat change (e.g. Mastery damage lifting
#   a weapon above 1 damage) give an effectively maxed rank an effect again,
#   that rank becomes eligible again and Mastery waits behind it, exactly as
#   before; no state is latched, so nothing can wait forever on an
#   unreachable rank. Character levels and XP never stop.
#   Restart creates a new Player and therefore a new, empty build; area travel
#   keeps the same Player and UpgradeState (same build).
#
# OFFERS (generate_offers)
#   1. Collect the eligible IDs in catalog order (deterministic).
#   2. Draw up to `count` DISTINCT IDs without replacement, weighted by
#      UpgradeDefinition.weight, using the caller's RandomNumberGenerator.
#      The same seed and ranks always give the same offer (seed-testable).
#   3. Offense guarantee: if no drawn card is OFFENSE (or Mastery) but an
#      eligible offensive card exists, one randomly chosen slot is replaced
#      by a weighted draw from the remaining offensive cards.
#   4. Fewer than `count` eligible cards give a shorter offer; the menu then
#      shows fewer cards. Mastery keeps every level-up meaningful once the
#      finite pool is exhausted.
# The ARENA stores the returned offer until a valid choice is accepted; this
# script never caches offers, so redrawing the menu cannot reroll anything.
#
# VALIDATION AT THE GAMEPLAY BOUNDARY
# apply() re-checks eligibility itself, so a UI bug, a stale button or a
# crafted ID cannot exceed a cap or skip a prerequisite. Whether the ID was
# part of the stored offer is checked by the arena (it owns the offer).
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/upgrades/upgrade_catalog.gd")

# Reason codes returned by check_rank_up(). &"" means "allowed".
const OK_REASON := &""
const REASON_UNKNOWN := &"unknown"
const REASON_NOT_IN_POOL := &"not_in_pool"
const REASON_MAXED := &"maxed"
const REASON_PREREQUISITE := &"prerequisite"
const REASON_POOL_NOT_EXHAUSTED := &"pool_not_exhausted"
const REASON_NO_EFFECT := &"no_effect"
const REASON_DISABLED := &"disabled"
const REASON_BUILD_FULL := &"build_full"
const REASON_MODE_EXCLUDED := &"mode_excluded"
# See FIVE-SKILL BUILD.
const MAX_SELECTED_SKILLS := 5

var character_id: StringName = &""
# Arena enables this ONLY for an explicitly gated debug fixture. It never
# changes UpgradeDefinition.enabled_in_runs for other runs or players.
var allow_disabled_upgrades := false
var weapon: WeaponDefinition
# This character's cards plus shared cards, in catalog order.
var pool: Array[UpgradeDefinition] = []
# Upgrade ID (StringName) -> owned rank (int). Missing means rank 0.
var ranks: Dictionary = {}
# Cached final numbers for the current ranks. Rebuilt by apply().
var stats: WeaponStats
# Optional run-owned identity. It affects BOTH live stats and hypothetical
# next-rank stats, keeping previews and no-effect eligibility truthful.
var mutations: MutationState
# Accepted ranks in order, e.g. [&"quickdraw", &"deadeye"]; useful for tests
# and for a future run summary screen.
var history: Array[StringName] = []
# Stat keys whose cards this run's mode excludes (RunModePolicy
# excluded_upgrade_stats; see "mode_excluded"). Empty = nothing excluded.
var excluded_stats := PackedStringArray()
# get_build_status() cache (presentation only; never read by eligibility).
var _build_status_key: Array = []
var _build_status: Dictionary = {}


func _init(character: CharacterDefinition = null, pool_override: Array = []) -> void:
	# pool_override lets tests build a state around hand-made definitions
	# without touching the shipped catalog. Normal play passes nothing.
	if character == null:
		return
	character_id = character.id
	weapon = character.weapon
	if pool_override.is_empty():
		pool = Catalog.for_character(character_id)
	else:
		for definition in pool_override:
			if definition is UpgradeDefinition:
				pool.append(definition)
	stats = _build_stats(ranks)


func get_rank(id: StringName) -> int:
	return int(ranks.get(id, 0))


func get_total_ranks() -> int:
	var total := 0
	for value in ranks.values():
		total += int(value)
	return total


func get_definition(id: StringName) -> UpgradeDefinition:
	# Only definitions in THIS pool count; a Scattergunner card ID submitted
	# for the Gunslinger is "not in pool", not a valid choice.
	for definition in pool:
		if definition.id == id:
			return definition
	return null


func get_stats() -> WeaponStats:
	return stats


func refresh_stats() -> void:
	# Used after a validated debug rank edit. Rebuild, never compound effects.
	stats = _build_stats(ranks)


func bind_mutations(state: MutationState) -> void:
	# Arena calls this at startup and after the once-per-run decision.
	mutations = state
	stats = _build_stats(ranks)


func _build_stats(source_ranks: Dictionary) -> WeaponStats:
	var result := WeaponStats.build(weapon, source_ranks, pool)
	if mutations != null:
		mutations.apply_weapon_stats(result, weapon)
		# Damage-derived values (Heavy Impact reference) follow the mutation.
		result.refresh_derived(weapon)
	return result


func set_excluded_stats(stat_names: PackedStringArray) -> void:
	# Arena, once at run start (RunModePolicy). Cards using one of these stats
	# are "mode_excluded" everywhere: offers, apply() and build completion.
	excluded_stats = stat_names.duplicate()


func is_mode_excluded(definition: UpgradeDefinition) -> bool:
	if definition == null:
		return false
	for stat in excluded_stats:
		if definition.has_stat(stat):
			return true
	return false


static func is_build_skill(definition: UpgradeDefinition) -> bool:
	# A normal, finite, self-selected skill (see FIVE-SKILL BUILD). Uncapped
	# Mastery (requires_exhausted_pool) is the separate endless reward.
	return definition != null and not definition.is_uncapped() and not definition.requires_exhausted_pool


func get_selected_skills() -> Array[StringName]:
	# The selected build skills (rank > 0), in first-selection order. Ranks
	# set outside apply() (a validated debug edit) follow in pool order.
	var result: Array[StringName] = []
	for id in history:
		if not result.has(id) and get_rank(id) > 0 and is_build_skill(get_definition(id)):
			result.append(id)
	for definition in pool:
		if not result.has(definition.id) and get_rank(definition.id) > 0 and is_build_skill(definition):
			result.append(definition.id)
	return result


func get_selected_count() -> int:
	var count := 0
	for definition in pool:
		if get_rank(definition.id) > 0 and is_build_skill(definition):
			count += 1
	return count


func is_build_full() -> bool:
	# Five skills selected: only their ranks can still be offered.
	return get_selected_count() >= MAX_SELECTED_SKILLS


func is_build_complete() -> bool:
	# "MAX LEVEL" (see FIVE-SKILL BUILD): a selected build that cannot grow.
	return get_selected_count() > 0 and not _has_eligible_finite_card()


func get_build_status() -> Dictionary:
	# {"selected": int, "max": 5, "full": bool, "complete": bool} for the HUD,
	# which asks every PLAYING frame. Cached by a cheap key (ranks, the live
	# stats object, which every rebuild replaces, and the exclusions), so the
	# hypothetical-stat scan behind "complete" runs only after a real change.
	var key := [hash(ranks), stats.get_instance_id() if stats != null else 0, hash(excluded_stats)]
	if key != _build_status_key:
		_build_status_key = key
		var selected := get_selected_count()
		_build_status = {"selected": selected, "max": MAX_SELECTED_SKILLS,
			"full": selected >= MAX_SELECTED_SKILLS, "complete": is_build_complete()}
	return _build_status


func is_skill_exhausted(id: StringName) -> bool:
	# A selected skill that is maxed or effectively maxed (no eligible rank).
	return get_rank(id) > 0 and is_build_skill(get_definition(id)) and not is_eligible(id)


func check_rank_up(id: StringName) -> StringName:
	# Full eligibility check with a reason code (see header). Pure: no state
	# changes, so menus and tests may call it as often as they like.
	var definition := get_definition(id)
	if definition == null:
		return REASON_UNKNOWN if Catalog.get_definition(id) == null else REASON_NOT_IN_POOL
	var reason := _static_reason(definition)
	if reason != OK_REASON:
		return reason
	if definition.requires_exhausted_pool and _has_eligible_finite_card():
		return REASON_POOL_NOT_EXHAUSTED
	if not _rank_has_effect(id):
		return REASON_NO_EFFECT
	return OK_REASON


func _static_reason(definition: UpgradeDefinition) -> StringName:
	# Every rule except the Mastery exhaustion and the stat-effect tests, in
	# the documented order. Shared by check_rank_up() and the exhaustion scan,
	# so both always agree (and Mastery never asks about itself: no recursion).
	if not definition.enabled_in_runs and not allow_disabled_upgrades:
		return REASON_DISABLED
	if is_mode_excluded(definition):
		return REASON_MODE_EXCLUDED
	var rank := get_rank(definition.id)
	if not definition.is_uncapped() and rank >= definition.max_rank:
		return REASON_MAXED
	if rank <= 0 and is_build_skill(definition) and get_selected_count() >= MAX_SELECTED_SKILLS:
		return REASON_BUILD_FULL
	for key in definition.prerequisites.keys():
		if get_rank(StringName(key)) < int(definition.prerequisites[key]):
			return REASON_PREREQUISITE
	return OK_REASON


func is_eligible(id: StringName) -> bool:
	return check_rank_up(id) == OK_REASON


func get_eligible_ids() -> Array[StringName]:
	var result: Array[StringName] = []
	for definition in pool:
		if is_eligible(definition.id):
			result.append(definition.id)
	return result


func is_finite_pool_exhausted() -> bool:
	return not _has_eligible_finite_card()


func _has_eligible_finite_card() -> bool:
	# Same checks as check_rank_up() but skipping Mastery cards, which avoids
	# infinite recursion (Mastery asks "is anything else still available?").
	# The build-slot and mode rules are part of _static_reason(), so with five
	# selected skills only THEIR ranks are asked about: Mastery unlocks from
	# the selected build, never from a scan of every catalog card.
	for definition in pool:
		if definition.requires_exhausted_pool:
			continue
		if _static_reason(definition) != OK_REASON:
			continue
		if _rank_has_effect(definition.id):
			return true
	return false


func _rank_has_effect(id: StringName) -> bool:
	# The projectile chain preserves the first point of base damage. Thus a
	# retention-only rank cannot help a weapon still dealing <= 1 damage:
	# both 50% and 70% retention leave that same protected point unchanged.
	# Exclude that rank until a damage upgrade makes retention meaningful.
	# Apply the same rule to offers AND Mastery exhaustion to avoid offering
	# a dead rank or leaving the pool permanently blocked behind it.
	var after := stats_after(id)
	var changed := stats.changed_fields(after)
	if stats.damage <= 1.0 and after.damage <= 1.0:
		var retention_index := changed.find("pierce_damage_keep")
		if retention_index >= 0:
			changed.remove_at(retention_index)
	return not changed.is_empty()


func stats_after(id: StringName) -> WeaponStats:
	# The final stats if `id` gained one more rank. Used by previews and by
	# the no-effect rule. Works on a copy, so it never grants anything.
	var next_ranks := ranks.duplicate()
	next_ranks[id] = get_rank(id) + 1
	return _build_stats(next_ranks)


func preview_lines(id: StringName) -> PackedStringArray:
	# "Attack interval: 0.20s -> 0.18s" lines for a card. Built from the same
	# WeaponStats code that attacks use, so the text is always truthful.
	if get_definition(id) == null:
		return PackedStringArray()
	return stats.describe_changes(stats_after(id))


func generate_offers(rng: RandomNumberGenerator, count: int = 3) -> Array[StringName]:
	# See OFFERS in the header. The returned array never contains duplicates
	# and only contains IDs that were eligible at the time of drawing.
	var offers: Array[StringName] = []
	var candidates := get_eligible_ids()
	while offers.size() < count and not candidates.is_empty():
		var pick := _weighted_pick(candidates, rng)
		offers.append(pick)
		candidates.erase(pick)
	if offers.is_empty() or _contains_offense(offers):
		return offers
	var offensive_left: Array[StringName] = []
	for id in candidates:
		if _is_offensive(id):
			offensive_left.append(id)
	if offensive_left.is_empty():
		return offers
	# Replace one random slot. The replacement comes from the cards NOT yet
	# drawn, so the offer stays distinct.
	var replacement := _weighted_pick(offensive_left, rng)
	offers[rng.randi_range(0, offers.size() - 1)] = replacement
	return offers


func _is_offensive(id: StringName) -> bool:
	# Mastery is pure damage, so it satisfies the offense guarantee too.
	var definition := get_definition(id)
	return definition != null and (definition.is_offense() or definition.is_mastery())


func _contains_offense(ids: Array[StringName]) -> bool:
	for id in ids:
		if _is_offensive(id):
			return true
	return false


func _weighted_pick(ids: Array[StringName], rng: RandomNumberGenerator) -> StringName:
	# Roulette-wheel selection: a card with weight 2 occupies twice the span
	# of a weight-1 card. One rng.randf() per pick keeps sequences seedable.
	var total := 0.0
	for id in ids:
		total += _weight_of(id)
	var roll := rng.randf() * total
	for id in ids:
		roll -= _weight_of(id)
		if roll < 0.0:
			return id
	# Floating-point leftovers land on the last entry.
	return ids[ids.size() - 1]


func _weight_of(id: StringName) -> float:
	var definition := get_definition(id)
	return maxf(0.001, definition.weight) if definition != null else 0.001


func apply(id: StringName) -> bool:
	# The ONLY method that raises a rank. Re-validates everything; an invalid,
	# capped, unmet-prerequisite or no-effect ID changes nothing and returns
	# false so the caller keeps the milestone and the stored offer.
	if check_rank_up(id) != OK_REASON:
		return false
	ranks[id] = get_rank(id) + 1
	history.append(id)
	stats = _build_stats(ranks)
	return true


func describe_selected_skills() -> String:
	# The owned build in the current language: "QUICKDRAW  [2/5], DEADEYE
	# [MAX]". [MAX] marks a selected skill that is maxed or EFFECTIVELY maxed
	# (its next rank would change nothing), so a "3/5" skill that can never
	# grow further reads as finished instead of as a missing offer.
	var parts := PackedStringArray()
	for id in get_selected_skills():
		var definition := get_definition(id)
		var badge := LocText.translate("[MAX]") if is_skill_exhausted(id) else describe_rank(id)
		parts.append(LocText.tr_format("{name}  {rank}", {"name": LocText.msg(definition.display_name), "rank": badge}))
	return ", ".join(parts)


func describe_rank(id: StringName) -> String:
	# Card badge: "[2/5]" for finite cards, "[rank 3]" style for uncapped.
	# Rendered in the current language at display time.
	var definition := get_definition(id)
	if definition == null:
		return ""
	if definition.is_uncapped():
		return LocText.tr_format("[rank {rank}]", {"rank": get_rank(id)})
	return LocText.tr_format("[{rank}/{max}]", {"rank": get_rank(id), "max": definition.max_rank})
