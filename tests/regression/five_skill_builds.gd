extends SceneTree

# ---------------------------------------------------------------------------
# FIVE SKILL BUILDS: UpgradeState FIVE-SKILL BUILD and the earlier endless
# Dune Mastery reward (scripts/upgrades/upgrade_state.gd).
#
#   model      for every character in both mode exclusions: deterministic
#              seeded offers; selected-skill counting by exact IDs; rank-ups
#              of a selected skill take no slot; the sixth skill is refused
#              at the apply() boundary ("build_full") and never offered;
#              after five, offers hold only selected-skill ranks; exhausting
#              them completes the build and makes Dune Mastery the offer
#              while other catalog skills stay unowned; Mastery is never a
#              build skill, stays uncapped and keeps its exact curve
#   probe      a hand-made pool: an effectively maxed rank (no_effect at
#              2/3) counts as exhausted ("[MAX]"), prerequisites never orphan
#              a card, and the finished build offers Mastery (no empty modal)
#   arena      real arenas for every character and both modes: 40 queued
#              real level-ups through the real modal (one fresh offer per
#              accepted choice, stale cards refused, no sixth skill, Timed
#              Survival never shows Dune Sight), "MAX LEVEL" in the level-up
#              card and the HUD, levels/XP continue, Mastery grows, a crafted
#              sixth pick is refused; Endless area travel keeps the build;
#              Restart resets ranks, slots and MAX status
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/five_skill_builds.gd
# Prints "FIVE SKILL BUILDS checks=N failures=M"; exits 1 on failure.
# GameInput, GameLocale, GameAudio and GameProgress leases are taken before
# the first scene, so no preference or profile is written; the real profile's
# existence and modification time are compared before and after.
# ---------------------------------------------------------------------------

const Characters := preload("res://scripts/characters/character_catalog.gd")
const Catalog := preload("res://scripts/upgrades/upgrade_catalog.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const REAL_PROFILE := "user://profiles/local/profile.json"
const MASTERY := &"dune_mastery"
const INSIGHT_CARD := &"dune_sight"
const MODE_ENDLESS := 0
const MODE_SURVIVAL := 1
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_UPGRADE := 2
const QUEUED_LEVELS := 40

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var profile_before := _real_profile_stamp()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	_test_mastery_data()
	for character in range(Characters.DEFINITIONS.size()):
		for mode in [MODE_ENDLESS, MODE_SURVIVAL]:
			_test_model(character, mode)
	_test_probe_pool()
	await _test_deterministic_arena_offers()
	for character in range(Characters.DEFINITIONS.size()):
		for mode in [MODE_ENDLESS, MODE_SURVIVAL]:
			await _test_arena_build(character, mode)
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	check(_real_profile_stamp() == profile_before, "the real progress profile is untouched")
	await create_timer(0.3, true, false, true).timeout
	print("FIVE SKILL BUILDS checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)


# ------------------------------------------------------------- helpers --

func _real_profile_stamp() -> String:
	if not FileAccess.file_exists(REAL_PROFILE):
		return "missing"
	return "present:%d" % FileAccess.get_modified_time(REAL_PROFILE)


func only_mastery(ids: Array[StringName]) -> bool:
	return ids.size() == 1 and ids[0] == MASTERY


func excluded_for(mode: int) -> PackedStringArray:
	return RunModePolicy.for_mode(mode).excluded_upgrade_stats


func model_for(character: int, mode: int) -> UpgradeState:
	var state := UpgradeState.new(Characters.DEFINITIONS[character])
	state.set_excluded_stats(excluded_for(mode))
	return state


func unowned_build_skills(state: UpgradeState) -> Array[StringName]:
	var result: Array[StringName] = []
	for definition in state.pool:
		if UpgradeState.is_build_skill(definition) and state.get_rank(definition.id) == 0 \
				and not state.is_mode_excluded(definition):
			result.append(definition.id)
	return result


func label(character: int, mode: int) -> String:
	return "%s/%s" % [String((Characters.DEFINITIONS[character] as CharacterDefinition).id),
		"survival" if mode == MODE_SURVIVAL else "endless"]


func new_arena(character: int, mode: int, upgrade_seed: int = 5151) -> Node:
	paused = false
	session.selected_character = character
	session.selected_mode = mode
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("upgrade_seed", upgrade_seed)
	arena.set("area_seed", 77)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	return arena


# --------------------------------------------------------------- model --

func _test_mastery_data() -> void:
	var mastery: UpgradeDefinition = Catalog.get_definition(MASTERY)
	check(mastery != null and mastery.is_uncapped() and mastery.max_rank == 0 and mastery.is_mastery()
		and mastery.requires_exhausted_pool, "Dune Mastery stays the uncapped endless reward")
	check(not UpgradeState.is_build_skill(mastery), "Dune Mastery is never a build skill")
	check(mastery.uncapped_stats == PackedStringArray(["damage_mult"]) and is_equal_approx(mastery.uncapped_base, 1.0)
		and is_equal_approx(mastery.uncapped_step, 0.1), "the Mastery damage curve data is unchanged")
	var curve_ok := true
	for rank in range(1, 61):
		if not is_equal_approx(mastery.get_value("damage_mult", rank), 1.0 + 0.1 * sqrt(float(rank))):
			curve_ok = false
	check(curve_ok, "Mastery rank r multiplies damage by exactly 1 + 0.1 * sqrt(r)")
	check(UpgradeState.MAX_SELECTED_SKILLS == 5, "the build limit is five selected skills")
	check(UpgradeState.is_build_skill(Catalog.get_definition(&"sand_step"))
		and UpgradeState.is_build_skill(Catalog.get_definition(INSIGHT_CARD)),
		"Sand Step and Dune Sight count as normal selected skills")


func _test_model(character: int, mode: int) -> void:
	var name := label(character, mode)
	var state := model_for(character, mode)
	check(state.get_selected_count() == 0 and not state.is_build_full() and not state.is_build_complete(),
		"%s: a fresh build is empty" % name)
	check(state.check_rank_up(MASTERY) == UpgradeState.REASON_POOL_NOT_EXHAUSTED, "%s: no Mastery before a build" % name)
	# Deterministic offers: the same seed and ranks give the same cards.
	var twin := model_for(character, mode)
	var rng_a := RandomNumberGenerator.new()
	var rng_b := RandomNumberGenerator.new()
	rng_a.seed = 77 + character
	rng_b.seed = 77 + character
	check(state.generate_offers(rng_a, 3) == twin.generate_offers(rng_b, 3), "%s: seeded offers are deterministic" % name)
	# Select five skills by exact ID: the first eligible new skills in pool order.
	var chosen: Array[StringName] = []
	for definition in state.pool:
		if chosen.size() >= UpgradeState.MAX_SELECTED_SKILLS:
			break
		if UpgradeState.is_build_skill(definition) and state.is_eligible(definition.id):
			check(state.apply(definition.id), "%s: selecting %s succeeds" % [name, definition.id])
			chosen.append(definition.id)
			check(state.get_selected_count() == chosen.size(), "%s: %d skill(s) selected" % [name, chosen.size()])
	check(chosen.size() == UpgradeState.MAX_SELECTED_SKILLS and state.is_build_full(), "%s: five skills selected" % name)
	check(state.get_selected_skills() == chosen, "%s: selected skills keep their first-selection order" % name)
	if mode == MODE_SURVIVAL:
		check(not chosen.has(INSIGHT_CARD) and state.get_rank(INSIGHT_CARD) == 0, "%s: Dune Sight never selected" % name)
	# A further rank of a selected skill takes no slot.
	var extra := &""
	for id in chosen:
		if state.is_eligible(id):
			extra = id
			break
	if extra != &"":
		var rank_before := state.get_rank(extra)
		check(state.apply(extra) and state.get_rank(extra) == rank_before + 1 and state.get_selected_count() == 5,
			"%s: a second %s rank takes no slot" % [name, extra])
	# The sixth skill is refused at the boundary, whatever the caller.
	var unowned := unowned_build_skills(state)
	check(not unowned.is_empty(), "%s: catalog skills remain unowned" % name)
	var refused := true
	var history_size := state.history.size()
	for id in unowned:
		if state.check_rank_up(id) != UpgradeState.REASON_BUILD_FULL or state.apply(id) or state.get_rank(id) != 0:
			refused = false
	check(refused and state.history.size() == history_size and state.get_selected_count() == 5,
		"%s: every sixth skill is refused with build_full" % name)
	if mode == MODE_SURVIVAL:
		check(state.check_rank_up(INSIGHT_CARD) == UpgradeState.REASON_MODE_EXCLUDED, "%s: Dune Sight is mode-excluded" % name)
	# After five: offers hold only selected-skill ranks (or Mastery).
	var rng := RandomNumberGenerator.new()
	rng.seed = 4000 + character * 10 + mode
	var offers_ok := true
	var mastery_seen := false
	var mastery_before_complete := false
	var finite_picks := 0
	for draw in range(80):
		var offer: Array[StringName] = state.generate_offers(rng, 3)
		if offer.is_empty():
			offers_ok = false
			break
		for id in offer:
			if id == MASTERY:
				mastery_seen = true
				if not state.is_build_complete():
					mastery_before_complete = true
			elif not chosen.has(id):
				offers_ok = false
		if offer.has(MASTERY):
			break
		check(state.apply(offer[0]), "%s: an offered rank applies" % name)
		finite_picks += 1
	check(offers_ok, "%s: a full build is only offered ranks of its five skills" % name)
	check(not mastery_before_complete, "%s: Mastery is never offered before the build is exhausted" % name)
	check(mastery_seen and state.is_build_complete(), "%s: exhausting the five skills offers Mastery" % name)
	check(finite_picks <= 25, "%s: the five-skill build exhausts within 25 ranks (%d)" % [name, finite_picks])
	var exhausted := true
	for id in chosen:
		if not state.is_skill_exhausted(id):
			exhausted = false
	check(exhausted and only_mastery(state.get_eligible_ids()),
		"%s: every selected skill is (effectively) maxed and Mastery is the only card" % name)
	check(not unowned_build_skills(state).is_empty(), "%s: Mastery opened while other catalog skills stay unowned" % name)
	check(state.get_build_status().get("complete", false) == true, "%s: the cached build status reports MAX" % name)
	# Mastery: uncapped, not a slot, exact damage growth.
	var damage_ok := true
	for rank in range(1, 31):
		var damage_before := state.stats.damage
		if not state.apply(MASTERY):
			damage_ok = false
			break
		if state.get_rank(MASTERY) != rank or state.stats.damage <= damage_before:
			damage_ok = false
	check(damage_ok and state.get_rank(MASTERY) == 30 and state.is_eligible(MASTERY),
		"%s: Mastery keeps growing past 30 ranks (no finite cap)" % name)
	check(state.get_selected_count() == 5 and not state.get_selected_skills().has(MASTERY),
		"%s: Mastery never takes a build slot" % name)
	var rebuilt := WeaponStats.build(state.weapon, state.ranks, state.pool)
	check(is_equal_approx(rebuilt.damage, state.stats.damage), "%s: Mastery damage is the unchanged stat formula" % name)


func _probe_definition(id: StringName, stat: String, values: Array, prerequisites: Dictionary = {}) -> UpgradeDefinition:
	var definition := UpgradeDefinition.new()
	definition.id = id
	definition.display_name = String(id).to_upper()
	definition.character_tags = PackedStringArray(["*"])
	definition.category = UpgradeDefinition.Category.OFFENSE
	definition.max_rank = values.size()
	definition.rank_values = {stat: PackedFloat32Array(values)}
	definition.prerequisites = prerequisites
	return definition


func _test_probe_pool() -> void:
	# An effectively maxed rank and a prerequisite chain in a hand-made pool.
	var weapon := WeaponDefinition.new()
	weapon.base_interval = 0.5
	weapon.minimum_interval = 0.25
	weapon.damage = 2.0
	var character := CharacterDefinition.new()
	character.id = &"probe"
	character.weapon = weapon
	var capped := _probe_definition(&"t_interval", "interval_mult", [0.5, 0.25, 0.125])
	var pool: Array = [
		capped,
		_probe_definition(&"t_damage", "damage_mult", [1.5]),
		_probe_definition(&"t_speed", "speed_mult", [1.2]),
		_probe_definition(&"t_knock", "knockback_add", [1.0]),
		_probe_definition(&"t_pierce", "pierce", [1.0]),
		_probe_definition(&"t_sixth", "ricochet", [1.0]),
		_probe_definition(&"t_prereq", "damage_mult", [1.1], {"t_sixth": 1}),
		Catalog.get_definition(MASTERY),
	]
	var state := UpgradeState.new(character, pool)
	check(state.check_rank_up(&"t_prereq") == UpgradeState.REASON_PREREQUISITE, "probe: a prerequisite card waits for its parent")
	for id in [&"t_interval", &"t_damage", &"t_speed", &"t_knock", &"t_pierce"]:
		check(state.apply(id), "probe: %s applies" % id)
	check(state.get_rank(&"t_interval") == 1 and state.check_rank_up(&"t_interval") == UpgradeState.REASON_NO_EFFECT,
		"probe: the capped skill's rank 2 has no effect (1/3)")
	check(state.is_skill_exhausted(&"t_interval"), "probe: a no-effect rank counts as effectively maxed")
	check(state.check_rank_up(&"t_sixth") == UpgradeState.REASON_BUILD_FULL, "probe: the sixth skill is refused")
	check(not state.is_eligible(&"t_prereq") and not state.apply(&"t_prereq"),
		"probe: a card behind an unselectable parent is never offered (no orphan)")
	check(state.is_build_complete(), "probe: a build of maxed and effectively maxed skills is complete")
	check(only_mastery(state.get_eligible_ids()), "probe: Mastery is the only offer")
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	check(only_mastery(state.generate_offers(rng, 3)), "probe: the level-up is never empty")
	var text := state.describe_selected_skills()
	check(text.contains(LocText.translate("[MAX]")) and text.contains("T_INTERVAL"),
		"probe: the owned-build line marks effectively maxed skills [MAX] (%s)" % text)
	# Fewer than five skills with nothing left also completes (no endless wait).
	var small := UpgradeState.new(character, [capped, Catalog.get_definition(MASTERY)])
	check(small.apply(&"t_interval") and small.is_build_complete() and small.is_eligible(MASTERY),
		"probe: a pool that cannot fill five slots still reaches Mastery")


# --------------------------------------------------------------- arena --

func _first_offer(character: int, mode: int) -> Array[StringName]:
	var arena: Node = await new_arena(character, mode, 8080)
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	await frames(3)
	var offer: Array[StringName] = arena.level_ups.current_offer.duplicate()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	return offer


func _test_deterministic_arena_offers() -> void:
	for mode in [MODE_ENDLESS, MODE_SURVIVAL]:
		var first: Array[StringName] = await _first_offer(0, mode)
		var second: Array[StringName] = await _first_offer(0, mode)
		check(not first.is_empty() and first == second, "the seeded arena offer is deterministic (mode %d)" % mode)


func _test_arena_build(character: int, mode: int) -> void:
	var name := label(character, mode)
	var arena: Node = await new_arena(character, mode)
	var upgrades: UpgradeState = arena.player.upgrades
	arena.refresh_hud()
	check(upgrades.get_selected_count() == 0 and not bool(arena.hud.build_label.visible), "%s: no build line before a skill" % name)
	for index in range(QUEUED_LEVELS):
		arena.run_state.grant_bonus_level()
	var level_after_grants: int = arena.run_state.level
	arena.check_level_up()
	await frames(3)
	check(int(arena.flow_state) == FLOW_UPGRADE, "%s: queued level-ups open the real modal" % name)
	var accepted := 0
	var never_six := true
	var offers_valid := true
	var full_offers_ok := true
	var stale_refused := true
	var one_offer_per_choice := true
	var insight_seen := false
	var max_label_seen := false
	var mastery_unowned_seen := false
	var mastery_growth_ok := true
	for step in range(QUEUED_LEVELS + 2):
		if int(arena.flow_state) != FLOW_UPGRADE or arena.level_ups.current_offer.is_empty():
			break
		var offer: Array[StringName] = arena.level_ups.current_offer.duplicate()
		var status: Dictionary = upgrades.get_build_status()
		var selected := upgrades.get_selected_skills()
		for id in offer:
			if not upgrades.is_eligible(id):
				offers_valid = false
			if id == INSIGHT_CARD:
				insight_seen = true
			if bool(status.full) and id != MASTERY and not selected.has(id):
				full_offers_ok = false
		if bool(status.complete):
			if not only_mastery(offer):
				full_offers_ok = false
			if String(arena.upgrade_menu.milestone_label.text).contains(LocText.translate("MAX LEVEL")):
				max_label_seen = true
			if not unowned_build_skills(upgrades).is_empty():
				mastery_unowned_seen = true
		var pending_before: int = arena.run_state.pending_level_ups
		var generated_before: int = arena.level_ups.offers_generated
		var damage_before := upgrades.stats.damage
		arena.level_ups.choose(offer[0])
		accepted += 1
		if offer[0] == MASTERY and upgrades.stats.damage <= damage_before:
			mastery_growth_ok = false
		if int(arena.run_state.pending_level_ups) != pending_before - 1:
			one_offer_per_choice = false
		if int(arena.run_state.pending_level_ups) > 0 and int(arena.level_ups.offers_generated) != generated_before + 1:
			one_offer_per_choice = false
		if upgrades.get_selected_count() > UpgradeState.MAX_SELECTED_SKILLS:
			never_six = false
		# Stale cards of the previous offer (a late click/signal) change nothing.
		for id in offer:
			if arena.level_ups.current_offer.has(id):
				continue
			var ranks_before: Dictionary = upgrades.ranks.duplicate()
			var pending_now: int = arena.run_state.pending_level_ups
			arena.level_ups.choose(id)
			arena.upgrade_menu.upgrade_chosen.emit(id)
			if upgrades.ranks != ranks_before or int(arena.run_state.pending_level_ups) != pending_now:
				stale_refused = false
	await frames(2)
	check(accepted == QUEUED_LEVELS and int(arena.run_state.pending_level_ups) == 0 and int(arena.flow_state) == FLOW_PLAYING,
		"%s: all %d queued level-ups resolve, one choice each (%d)" % [name, QUEUED_LEVELS, accepted])
	check(one_offer_per_choice, "%s: every accepted choice draws exactly one fresh offer" % name)
	check(offers_valid, "%s: every offered card is eligible" % name)
	check(never_six and upgrades.get_selected_count() == UpgradeState.MAX_SELECTED_SKILLS, "%s: exactly five skills, never six" % name)
	check(full_offers_ok, "%s: a full build only offers its own ranks (then Mastery)" % name)
	check(stale_refused, "%s: stale cards never add a skill or replay a reward" % name)
	if mode == MODE_SURVIVAL:
		check(not insight_seen and upgrades.get_rank(INSIGHT_CARD) == 0, "%s: no Insight card in Timed Survival" % name)
	check(upgrades.get_rank(MASTERY) > 0, "%s: the build completed and Mastery was taken" % name)
	check(max_label_seen, "%s: the level-up card shows MAX LEVEL once the build is maxed" % name)
	check(mastery_unowned_seen, "%s: Mastery was offered while other catalog skills stayed unowned" % name)
	check(mastery_growth_ok, "%s: every Mastery rank raised damage" % name)
	arena.refresh_hud()
	# A rank that was only EFFECTIVELY maxed may regain an effect from Mastery
	# damage (documented live rule); the HUD then shows the full build again.
	var expected_line := LocText.translate("MAX LEVEL") if upgrades.is_build_complete() \
		else LocText.tr_format("Skills: {count} / {max}", {"count": 5, "max": 5})
	check(bool(arena.hud.build_label.visible) and String(arena.hud.build_label.text) == expected_line,
		"%s: the HUD shows the build status (%s)" % [name, String(arena.hud.build_label.text)])
	check(upgrades.is_build_complete() or not upgrades.get_eligible_ids().has(MASTERY),
		"%s: Mastery is offered exactly when the build is complete" % name)
	# Character levels and XP keep going.
	check(int(arena.run_state.level) == level_after_grants, "%s: the character level kept every queued level" % name)
	var xp_before: int = arena.run_state.total_xp
	arena.run_state.add_xp(1)
	check(int(arena.run_state.total_xp) == xp_before + 1, "%s: XP still accrues after MAX LEVEL" % name)
	# A crafted sixth pick outside the modal is refused at the boundary.
	var unowned := unowned_build_skills(upgrades)
	if not unowned.is_empty():
		var sixth: StringName = unowned[0]
		check(upgrades.check_rank_up(sixth) == UpgradeState.REASON_BUILD_FULL and not bool(arena.player.apply_upgrade(sixth)),
			"%s: a crafted sixth skill is refused" % name)
		arena.upgrade_menu.upgrade_chosen.emit(sixth)
		check(upgrades.get_rank(sixth) == 0, "%s: a late menu signal cannot add a sixth skill" % name)
	var ranks_snapshot: Dictionary = upgrades.ranks.duplicate()
	var complete_before := upgrades.is_build_complete()
	if mode == MODE_ENDLESS:
		# Area travel keeps the same Player, UpgradeState and build.
		arena.travel.debug_enabled = true
		check(bool(arena.travel.debug_travel_now(true)), "%s: travel to the Cistern starts" % name)
		await frames(8)
		check(arena.get_area_id() == &"cistern", "%s: the run arrived in the Cistern" % name)
		check(arena.player.upgrades == upgrades and upgrades.ranks == ranks_snapshot
			and upgrades.is_build_complete() == complete_before and upgrades.get_selected_count() == 5,
			"%s: travel keeps the same build and MAX status" % name)
		arena.refresh_hud()
		check(String(arena.hud.build_label.text) == expected_line, "%s: the build line survives travel" % name)
	else:
		arena.travel.debug_enabled = true
		check(not bool(arena.travel.debug_travel_now(true)) and upgrades.ranks == ranks_snapshot,
			"%s: Timed Survival has no travel; the build is unchanged" % name)
	# Restart resets selection, ranks and MAX status.
	arena.toggle_pause()
	check(int(arena.flow_state) == FLOW_PAUSED, "%s: the run pauses for Restart" % name)
	arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != arena and fresh.has_method("advance_frame"), "%s: Restart created a fresh arena" % name)
	if fresh.has_method("advance_frame"):
		var reset: UpgradeState = fresh.player.upgrades
		fresh.refresh_hud()
		check(reset != upgrades and reset.ranks.is_empty() and reset.get_selected_count() == 0
			and not reset.is_build_complete() and reset.get_rank(MASTERY) == 0,
			"%s: Restart resets ranks, slots and Mastery" % name)
		check(not bool(fresh.hud.build_label.visible) and int(fresh.run_state.level) == 1, "%s: Restart clears MAX LEVEL" % name)
		check(int(session.selected_mode) == mode and fresh.mode_policy.is_survival() == (mode == MODE_SURVIVAL),
			"%s: Restart keeps the mode" % name)
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
