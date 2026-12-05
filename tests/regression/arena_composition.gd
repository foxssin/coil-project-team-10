extends SceneTree

# ---------------------------------------------------------------------------
# Arena composition regression: proves the WIRING and TEARDOWN of the split
# run architecture with the real arena scene (not isolated models).
#
#   composition   nine controllers under one node (the reward-chest
#                 controller, added by the reward-chest patch, LAST so it
#                 receives the interact press first), one shared RunFlow,
#                 every signal connected exactly once, default authored
#                 encounter bound, no debug wiring in a normal run, menu
#                 order preserved
#   two runs      Restart frees the old arena, every controller, its menus
#                 and per-run models; the new run starts clean; Title
#                 releases every GameInput subscription and the pause flag
#   exclusivity   one paused choice at a time; Escape and travel cannot skip
#                 it; redraws never reroll; a result replaces it exactly once
#                 and late clicks are ignored
#   stale calls   a queued modal opening becomes harmless after a same-frame
#                 result; the resume policy puts a pending mutation before a
#                 queued level-up without an unpaused frame
#   configurations  alternative arena with a test encounter (probe) bound to
#                 the surface; debug fixture skipping authored encounters;
#                 the base Arena source names no concrete area or encounter
#   travel        a result during the travel fade kills the tween, performs
#                 no swap and shows the result once
#   progression   one ProgressRun per arena, milestone signals wired once,
#                 Restart/Title abandon without committing, the debug
#                 fixture run is tainted
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/arena_composition.gd
# Prints "ARENA COMPOSITION checks=N failures=M"; exits 1 on failure.
# Preference writes are blocked by the GameInput/GameLocale/GameAudio leases;
# the GameProgress lease (taken before any scene) keeps every run fact in a
# temporary in-memory profile.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const DEBUG_ARENA_SCENE := "res://scenes/debug/debug_arena.tscn"
const PROBE_SCRIPT := "res://tests/fixtures/probe_encounter.gd"
const ARENA_SCRIPT := "res://scripts/run/arena.gd"
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const FLOW_OASIS := 5
const FLOW_AREA_TRAVEL := 6
const FLOW_MUTATION := 7
const FLOW_DISCOVERY := 8

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var baseline_lost := 0
var baseline_aim := 0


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
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	session.selected_mode = 0
	session.selected_character = 0
	baseline_lost = gi.active_controller_lost.get_connections().size()
	baseline_aim = gi.aim_source_changed.get_connections().size()
	await _test_composition()
	await _test_two_runs()
	await _test_exclusivity()
	await _test_stale_opening()
	await _test_resume_order()
	await _test_alternative_configuration()
	await _test_debug_skip_configuration()
	await _test_travel_cancelled_by_result()
	_test_base_names_no_content()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	print("ARENA COMPOSITION checks=", checks, " failures=", failures)
	quit(1 if failures > 0 else 0)


func _new_arena() -> Node:
	paused = false
	change_scene_to_file(ARENA_SCENE)
	await frames(4)
	var arena = current_scene
	arena.director.spawning_enabled = false
	return arena


# ------------------------------------------------------------ composition --

func _test_composition() -> void:
	var arena = await _new_arena()
	var controllers: Node = arena.get_node_or_null("Controllers")
	# Reward-chest patch: one more controller (intentional count change 8 -> 9).
	# Mutation Shards patch: the shard controller (intentional change 9 -> 10).
	check(controllers != null and controllers.get_child_count() == 10, "ten controllers composed under one Controllers node")
	var modules: Array = [arena.combat, arena.cures, arena.shards, arena.level_ups, arena.mutation, arena.optional_boss,
		arena.discovery, arena.oasis, arena.travel, arena.reward_chests]
	for module in modules:
		check(is_instance_valid(module) and module.get_parent() == controllers, "controller %s is owned by Controllers" % module.name)
		check(module.flow == arena.flow, "%s reads the single RunFlow" % module.name)
	check(controllers.get_child(controllers.get_child_count() - 1) == arena.reward_chests,
		"the reward-chest controller is composed last (first to receive interact)")
	check(arena.reward_chests.changed.get_connections().size() == 1 and arena.optional_boss.reward_chests == arena.reward_chests \
		and arena.encounter_context.reward_chests == arena.reward_chests, "reward chests wired once and shared")
	check(arena.flow_state == FLOW_PLAYING and arena.flow.history.size() == 1 and arena.flow.history[0] == FLOW_PLAYING,
		"a fresh run starts in PLAYING")
	for modal in [arena.level_ups, arena.oasis, arena.mutation, arena.discovery]:
		check(modal is RunModal, "%s implements the RunModal contract" % modal.name)
	# Every signal is connected exactly once (no duplicate wiring).
	check(arena.director.enemy_spawned.get_connections().size() == 1, "enemy_spawned wired once")
	check(arena.combat.hit_accepted.get_connections().size() == 1, "hit_accepted wired once")
	for holder in [arena.level_ups, arena.mutation, arena.oasis, arena.discovery, arena.travel]:
		check(holder.resolved.get_connections().size() == 1, "%s.resolved wired once" % holder.name)
	check(arena.cures.infection_cleared.get_connections().size() == 1 and arena.oasis.infection_cleared.get_connections().size() == 1,
		"infection_cleared wired once per source")
	check(arena.travel.arrived.get_connections().size() == 1 and arena.travel.entered.get_connections().size() == 1,
		"travel lifecycle signals wired once")
	check(arena.level_ups.upgrade_applied.get_connections().size() == 1, "upgrade_applied wired once (Insight rank sync)")
	check(arena.upgrade_menu.upgrade_chosen.get_connections().size() == 1, "upgrade menu wired once")
	check(arena.oasis_menu.reward_chosen.get_connections().size() == 1, "oasis menu wired once")
	check(arena.mutation.menu.reward_chosen.get_connections().size() == 1, "mutation menu wired once")
	check(arena.discovery.menu.reward_chosen.get_connections().size() == 1, "discovery menu wired once")
	check(arena.pause_menu.toggle_requested.get_connections().size() == 1 and arena.pause_menu.restart_requested.get_connections().size() == 1 \
		and arena.pause_menu.title_requested.get_connections().size() == 1, "pause menu wired once")
	check(arena.player.shot_requested.get_connections().size() == 1 and arena.player.melee_requested.get_connections().size() == 1 \
		and arena.player.contact_protection_ended.get_connections().size() == 1, "player requests wired once")
	check(arena.bosses.optional_status_changed.get_connections().size() == 1, "optional boss status wired once")
	check(gi.active_controller_lost.get_connections().size() == baseline_lost + 1 \
		and gi.aim_source_changed.get_connections().size() == baseline_aim + 1, "one GameInput subscription per live arena")
	# Default configuration: the authored trial encounter first (bound by area
	# id), then every other authored encounter of the scene (the Forgotten
	# Shelter). Counted from the scene, not hard-coded.
	var authored := 0
	for child in arena.get_node("Encounters").get_children():
		if is_instance_of(child, load("res://scripts/run/run_encounter.gd")):
			authored += 1
	check(arena.encounters.size() == authored and arena.encounters[0].area_id == &"cistern",
		"default arena binds its authored trial encounter (first) and every other authored encounter")
	for encounter in arena.encounters:
		check(encounter.context == arena.encounter_context, "%s received the shared EncounterContext" % encounter.name)
	var shelter: Node = arena.get_node_or_null("Encounters/ForgottenShelter")
	check(is_instance_of(shelter, load("res://scripts/challenges/identity_encounter.gd")) and shelter.area_id == &"surface" and arena.encounters.has(shelter),
		"the authored Forgotten Shelter is bound to the surface")
	check(shelter != null and is_instance_of(shelter.get_modal(), load("res://scripts/run/encounter_modal.gd")) and arena._modals.has(shelter.get_modal())
		and shelter.get_modal().resolved.get_connections().size() == 1,
		"the encounter's modal is registered once with the shared modal machinery")
	check(arena.get_area_id() == &"surface" and arena.travel_block_reason() == &"" and arena.interaction_block_reason() == "" \
		and arena.sealed_portal_caption() == "", "on the surface the trial encounter blocks nothing")
	check(arena.debug_hooks == null and arena.combat.debug_guard == null and not arena.discovery.debug_enabled \
		and not arena.travel.debug_enabled and not arena.encounter_context.debug_enabled, "a normal run has no debug wiring")
	var ui_children: Array = arena.game_ui.get_children()
	check(ui_children.find(arena.mutation.menu) > ui_children.find(arena.pause_menu) \
		and ui_children.find(arena.discovery.menu) > ui_children.find(arena.mutation.menu), "menu order preserved (later menus get Escape first)")
	# Meta progression: one eligible run record, generic milestone wiring.
	check(arena.progress_run != null and arena.progress_run.is_active() and not arena.progress_run.is_tainted() \
		and gp.get_active_run() == arena.progress_run, "a normal run owns the one active, eligible progression record")
	check(arena.progress_run.character_id == &"gunslinger" and arena.progress_run.mode == &"endless" \
		and arena.progress_run.starting_map_id == &"desert_dunes", "the run freezes character, mode and starting map ids")
	check(arena.encounters[0].milestone_committed.get_connections().size() == 1 \
		and arena.optional_boss.reward_committed.get_connections().size() == 1, "milestone signals wired once")


# --------------------------------------------------------------- two runs --

func _test_two_runs() -> void:
	var first = await _new_arena()
	first.kill_count = 7
	var refs: Array = [weakref(first), weakref(first.combat), weakref(first.cures), weakref(first.level_ups),
		weakref(first.mutation), weakref(first.oasis), weakref(first.optional_boss), weakref(first.discovery),
		weakref(first.travel), weakref(first.discovery.field), weakref(first.mutation.menu), weakref(first.discovery.menu),
		weakref(first.reward_chests), weakref(first.reward_chests.model)]
	for encounter in first.encounters:
		refs.append(weakref(encounter))
	var state_ref: WeakRef = weakref(first.run_state)
	var flow_ref: WeakRef = weakref(first.flow)
	var context_ref: WeakRef = weakref(first.encounter_context)
	var first_record: RefCounted = first.progress_run
	var committed_before: int = gp.results_committed
	first.toggle_pause()
	check(paused and first.flow_state == FLOW_PAUSED, "first run paused")
	first.leave_paused_run(true)
	await frames(8)
	var second = current_scene
	check(is_instance_valid(second) and second != first, "Restart created a new arena")
	var leaked := 0
	for ref: WeakRef in refs:
		if ref.get_ref() != null:
			leaked += 1
	check(leaked == 0, "Restart frees the old arena, every controller, encounter and menu (%d leaked)" % leaked)
	check(state_ref.get_ref() == null and flow_ref.get_ref() == null and context_ref.get_ref() == null,
		"per-run RunState, RunFlow and EncounterContext are released")
	check(not paused, "Restart leaves the tree unpaused")
	check(second.kill_count == 0 and second.flow_state == FLOW_PLAYING and second.flow.history.size() == 1 \
		and second.results_shown == 0 and second.controller_pauses == 0, "the second run starts clean")
	check(not second.travel.is_fade_running() and second.hud.get_travel_fade() == 0.0, "no travel fade carried over")
	check(first_record.state == ProgressRun.State.ABANDONED and gp.results_committed == committed_before,
		"Restart abandons the old progression record without committing a result")
	check(second.progress_run != first_record and second.progress_run.generation > first_record.generation \
		and gp.get_active_run() == second.progress_run, "the new run gets a fresh, newer progression record")
	check(not first_record.finish({"victory": true}) and gp.results_committed == committed_before,
		"a stale result from the replaced arena is rejected")
	check(gi.active_controller_lost.get_connections().size() == baseline_lost + 1 \
		and gi.aim_source_changed.get_connections().size() == baseline_aim + 1, "exactly one live subscription after Restart")
	second.toggle_pause()
	second.leave_paused_run(false)
	await frames(6)
	check(current_scene.scene_file_path.ends_with("title_screen.tscn") and not paused, "Title replaces the run unpaused")
	check(gi.active_controller_lost.get_connections().size() == baseline_lost \
		and gi.aim_source_changed.get_connections().size() == baseline_aim, "Title releases every GameInput subscription")


# ------------------------------------------------------------ exclusivity --

func _test_exclusivity() -> void:
	var arena = await _new_arena()
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	check(arena.flow_state == FLOW_UPGRADE, "level-up enters UPGRADE")
	check(not arena.flow.can_enter(FLOW_OASIS) and not arena.flow.can_enter(FLOW_AREA_TRAVEL) \
		and not arena.flow.can_enter(FLOW_DISCOVERY) and not arena.flow.can_enter(FLOW_PAUSED), "a paused choice excludes oasis, travel, discovery and pause")
	arena.toggle_pause()
	check(arena.flow_state == FLOW_UPGRADE, "Escape cannot skip a required choice")
	check(not arena.travel.begin_travel() and arena.flow_state == FLOW_UPGRADE, "a portal commit cannot interrupt the choice")
	await frames(3)
	check(paused and arena.upgrade_menu.visible and not arena.oasis_menu.visible and not arena.mutation.menu.visible \
		and not arena.discovery.menu.visible, "exactly one modal is visible")
	check(arena.level_ups.openings == 1 and arena.level_ups.current_offer.size() > 0, "the deferred opening ran once with an offer")
	var offer: Array[StringName] = arena.level_ups.current_offer.duplicate()
	var generated: int = arena.level_ups.offers_generated
	arena.level_ups.present_next()
	check(arena.level_ups.current_offer == offer and arena.level_ups.offers_generated == generated, "a redraw never rerolls the frozen offer")
	arena.finish_run(false)
	check(arena.flow_state == FLOW_RESULT and not arena.player.combat_enabled, "a result preempts the open choice")
	arena.finish_run(true)
	await frames(4)
	check(not arena.upgrade_menu.visible and arena.game_over.visible and arena.results_shown == 1, "the result is shown exactly once")
	arena.level_ups.choose(offer[0])
	check(arena.level_ups.upgrades_claimed == 0 and arena.run_state.pending_level_ups == 1, "a late click after the result changes nothing")
	check(arena.flow.history[arena.flow.history.size() - 1] == FLOW_RESULT, "RESULT stays terminal")


func _test_stale_opening() -> void:
	var arena = await _new_arena()
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	arena.finish_run(false)
	await frames(4)
	check(arena.flow_state == FLOW_RESULT and arena.level_ups.openings == 0 and arena.level_ups.stale_openings == 1,
		"a queued modal opening is neutralized by a same-frame result")
	check(not arena.upgrade_menu.visible and arena.results_shown == 1, "no modal over the result; result shown once")


func _test_resume_order() -> void:
	var arena = await _new_arena()
	var state = arena.run_state
	check(state.register_hit() == RunState.HIT_INFECTED, "a real hit starts an infection")
	state.collect_cure()
	state.grant_bonus_level()
	check(arena.mutation.has_pending_choice() and state.pending_level_ups == 1, "a mutation choice and a level-up are both pending")
	arena.notify_infection_cleared()
	check(arena.flow_state == FLOW_MUTATION, "the pending identity choice opens first")
	await frames(3)
	check(paused and arena.mutation.menu.visible and not arena.upgrade_menu.visible, "only the mutation menu is shown")
	arena.mutation.choose(1, &"infected_arm")
	check(arena.flow_state == FLOW_UPGRADE and paused, "the queued level-up follows without an unpaused frame")
	await frames(3)
	check(arena.upgrade_menu.visible and not arena.mutation.menu.visible, "the upgrade modal replaced the mutation menu")
	arena.mutation.choose(1, &"mutated_legs")
	check(arena.flow_state == FLOW_UPGRADE and state.mutations.get_id() == &"infected_arm", "a second identity choice is ignored")


# ---------------------------------------------------------- configurations --

func _test_alternative_configuration() -> void:
	paused = false
	var arena = (load(ARENA_SCENE) as PackedScene).instantiate()
	var holder: Node = arena.get_node("Encounters")
	for child in holder.get_children():
		holder.remove_child(child)
		child.free()
	var probe = load(PROBE_SCRIPT).new()
	probe.name = "Probe"
	probe.area_id = &"surface"
	holder.add_child(probe)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	check(arena.encounters.size() == 1 and arena.encounters[0] == probe and probe.bound_count == 1,
		"an alternative arena binds its own authored encounter once")
	check(arena.travel_block_reason() == &"probe" and arena.sealed_portal_caption() == "PROBE SEALED",
		"the encounter seals the portal without the Arena naming it")
	check(arena.interaction_block_reason() == "Probe blocks interaction", "the encounter blocks Insight interaction")
	check(arena.optional_boss.summon_block_reason() == "Probe blocks summon", "the encounter blocks optional summons")
	paused = true
	var before: int = probe.advances
	for index in range(3):
		arena.advance_frame(0.05)
	check(probe.advances == before + 3, "each run frame advances every encounter exactly once")
	paused = false
	probe.sealed = false
	check(arena.travel_block_reason() == &"" and arena.sealed_portal_caption() == "" and arena.interaction_block_reason() == "",
		"lifting the encounter block reopens everything")
	arena.finish_run(false)
	arena.finish_run(false)
	await frames(4)
	check(probe.results == 1 and arena.results_shown == 1, "the result notifies encounters once")


func _test_debug_skip_configuration() -> void:
	paused = false
	var arena = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.debug_fixture = true
	arena.debug_skip_encounters = true
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	check(arena.debug_hooks != null and arena.encounters.is_empty() and arena.get_node("Encounters").get_child_count() == 0,
		"an explicit debug fixture may skip every authored encounter")
	check(arena.combat.debug_guard == arena.debug_hooks and arena.discovery.debug_enabled and arena.travel.debug_enabled \
		and arena.encounter_context.debug_enabled, "debug wiring exists only in the explicit fixture")
	check(arena.progress_run != null and arena.progress_run.is_tainted() \
		and arena.progress_run.taint_reasons.has("debug_fixture"), "an explicit debug fixture run is tainted")
	check(arena.travel_block_reason() == &"" and arena.interaction_block_reason() == "", "the base arena works without encounters")
	paused = true
	var clock: float = arena.elapsed_time
	arena.advance_frame(0.1)
	check(is_equal_approx(arena.elapsed_time, clock + 0.1), "the run loop advances without any encounter")
	paused = false


func _test_travel_cancelled_by_result() -> void:
	paused = false
	change_scene_to_file(DEBUG_ARENA_SCENE)
	await frames(8)
	var fixture = current_scene
	var arena = fixture.arena
	var response: String = arena.debug_hooks.execute(&"travel")
	check(response.begins_with("OK") and arena.flow_state == FLOW_AREA_TRAVEL, "the real travel sequence starts")
	await frames(3)
	check(arena.travel.is_fade_running() and paused, "the travel fade runs over a paused tree")
	arena.finish_run(false)
	check(not arena.travel.is_fade_running(), "a result kills the travel fade at once")
	await frames(30)
	check(arena.flow_state == FLOW_RESULT and arena.get_area_id() == &"surface" and arena.travel.travels_completed == 0,
		"no area swap happens after a preempting result")
	check(arena.results_shown == 1 and arena.hud.get_travel_fade() == 0.0, "result shown once with the fade cleared")
	fixture.reset_fixture()
	await frames(8)
	check(not paused and fixture.arena != arena and fixture.arena.flow_state == FLOW_PLAYING, "fixture Reset builds a fresh, unpaused run")
	fixture.exit_fixture()
	await frames(5)


func _test_base_names_no_content() -> void:
	# The generic Arena must not name a concrete area, encounter or boss.
	var source := FileAccess.get_file_as_string(ARENA_SCRIPT).to_lower()
	for word in ["cistern", "saint", "thirsting", "quicksand", "surface", "mirror", "abomination",
			"shelter", "vulture", "scorpion"]:
		check(not source.contains(word), "scripts/run/arena.gd does not mention '%s'" % word)
