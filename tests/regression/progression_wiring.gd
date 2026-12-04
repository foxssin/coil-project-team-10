extends SceneTree

# ---------------------------------------------------------------------------
# Meta-progression wiring regression with the REAL scenes: title, character
# select, arena, pause menu, result screen and the debug fixture. Every test
# holds a GameProgress lease with a temporary in-memory store BEFORE any
# gameplay scene exists; the real player profile is compared before/after.
#
#   title         Progress button focus order; the Progress screen with
#                 controller, keyboard and mouse; Back closes only it
#   result        a finished run commits once; duplicate outcomes, stale
#                 commits, Restart and Title add nothing; reload repeats
#                 nothing; one batched save
#   survival      a genuine Survival win (the real Timed finale boss kill in
#                 overtime, secured once) counts; a forged victory flag and
#                 the timer alone do not
#   cistern       a real trial clear commits its milestone immediately and
#                 survives leaving the run; replays do not count; an aborted
#                 trial commits nothing
#   optional boss a real Thirsting Saint victory commits once and stays
#                 separate from the scheduled boss; replays, a late status
#                 and a lost Saint commit nothing
#   taint         ordinary play in a debug engine counts; the explicit debug
#                 fixture is tainted and its owner nests its own lease
#   locks         test catalog with a locked shipped character: disabled
#                 card, safe fallback, refused Play, run-start gate, locked
#                 starting world fallback, debug bypass taint, real unlock
#   pause         Progress over a paused run, Start ignored, Back/Escape
#                 close only Progress, live DE/PL switch re-renders only
#   notice        non-focus, deduplicated banner; off under a default lease
#   layout        Progress fits 1280x720 in pseudo, German and Polish
#
# The cistern test reaches the trial through TravelController's shortcut
# (debug_travel_now with debug_enabled set by the test) instead of walking
# into the quicksand; the run itself stays an ordinary, eligible run.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/progression_wiring.gd
# Prints "PROGRESSION WIRING checks=N failures=M"; exits 1 on failure.
# ---------------------------------------------------------------------------

const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const CHARACTER_SELECT_SCENE := "res://scenes/ui/menus/character_select.tscn"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const DEBUG_ARENA_SCENE := "res://scenes/debug/debug_arena.tscn"
const CATALOG_PATH := "res://data/progression/progression_catalog.tres"
const REAL_PROFILE := "user://profiles/local/profile.json"
const PAD := 4
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_RESULT := 3
const TRIAL_WAVE := 2
const TRIAL_COMPLETE := 4
const TRIAL_ABORTED := 5
const RUN_FINISHED := 1
const RUN_ABANDONED := 2

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var shipped: ProgressionCatalog


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func _initialize() -> void:
	run.call_deferred()


# ------------------------------------------------------------- helpers --

func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func key_event(physical: int, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = physical as Key
	event.keycode = physical as Key
	event.pressed = pressed
	Input.parse_input_event(event)


func tap_key(physical: int) -> void:
	key_event(physical, true)
	await frames(2)
	key_event(physical, false)
	await frames(2)


func tap_pad(button: int) -> void:
	var event := InputEventJoypadButton.new()
	event.device = PAD
	event.button_index = button as JoyButton
	event.pressed = true
	Input.parse_input_event(event)
	await frames(2)
	event = event.duplicate()
	event.pressed = false
	Input.parse_input_event(event)
	await frames(2)


func lease(options: Dictionary = {}) -> MemoryProfileStore:
	var store := MemoryProfileStore.new(ProfileOwner.local_owner())
	var settings := options.duplicate()
	if not settings.has("store"):
		settings["store"] = store
	else:
		store = settings["store"]
	gp.begin_debug_lease(settings)
	return store


func new_arena(character: int = 0, mode: int = 0, configure: Callable = Callable()) -> Node:
	paused = false
	session.selected_character = character
	session.selected_mode = mode
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	if configure.is_valid():
		configure.call(arena)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	return arena


func to_title() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(5)


func profile() -> ProfileData:
	return gp.get_profile()


func counter(metric: StringName) -> int:
	return profile().get_counter(metric)


func kill(enemy: Node) -> void:
	if not is_instance_valid(enemy) or bool(enemy.get("is_dead")):
		return
	enemy.set_physics_process(false)
	for step in range(12):
		if not enemy.has_method("can_take_damage") or bool(enemy.call("can_take_damage")):
			break
		enemy.call("_physics_process", 0.5)
	enemy.call("take_hit", float(enemy.get("health")) + 1.0)


func _real_profile_stamp() -> String:
	if not FileAccess.file_exists(REAL_PROFILE):
		return "missing"
	return "present:%d" % FileAccess.get_modified_time(REAL_PROFILE)


# ----------------------------------------------------------------- run --

func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	shipped = load(CATALOG_PATH) as ProgressionCatalog
	var real_before := _real_profile_stamp()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gi.reset_settings()
	gl.set_locale_now("en")
	var outer_leases: int = int(gp.snapshot().leases)
	await _test_title_progress_screen()
	await _test_earned_presentation()
	await _test_result_commit()
	await _test_survival_victory()
	await _test_cistern_trial()
	await _test_aborted_trial()
	await _test_optional_boss()
	await _test_debug_taint()
	await _test_locked_selection()
	await _test_pause_progress()
	await _test_notifications()
	await _test_layouts()
	await to_title()
	check(int(gp.snapshot().leases) == outer_leases, "every test released its progression lease")
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gl.disable_pseudo_locale()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	check(_real_profile_stamp() == real_before, "the real player profile was neither created nor changed")
	print("PROGRESSION WIRING checks=", checks, " failures=", failures)
	quit(1 if failures > 0 else 0)


# --------------------------------------------------------------- title --

func _test_title_progress_screen() -> void:
	var store := lease()
	session.selected_mode = 0
	session.selected_character = 0
	await to_title()
	var title: Node = current_scene
	check(title.start_button.get_node(title.start_button.focus_neighbor_bottom) == title.progress_button \
		and title.progress_button.get_node(title.progress_button.focus_neighbor_bottom) == title.options_button \
		and title.quit_button.get_node(title.quit_button.focus_neighbor_bottom) == title.mode_selector,
		"title focus order: mode, start, progress, options, quit (wrapping)")
	await tap_pad(JOY_BUTTON_X)
	title.progress_button.grab_focus()
	await tap_pad(JOY_BUTTON_A)
	var screen: Control = title.progress_screen
	check(screen.visible and screen.achievements_tab.has_focus(), "controller Confirm opens Progress on its first tab")
	check(title.start_button.focus_mode == Control.FOCUS_NONE and title.progress_button.disabled, "the title behind cannot take focus")
	var shipped_count := shipped.achievements.size()
	check(screen.get_row_ids().size() == shipped_count and screen.get_row_ids()[0] == &"first_run_completed",
		"every achievement is listed in catalog order")
	check(screen.summary_label.text == "Achievements earned: 0 / %d" % shipped_count, "summary of a fresh profile")
	check(screen.get_row_text(0).contains("Progress: 0 / 1") and screen.get_row_text(0).contains("Reach the result screen of any run"),
		"an unearned row shows its progress and the exact rule")
	var roster: int = screen.get_row_ids().find(&"survival_all_characters")
	check(roster >= 0 and screen.get_row_text(roster).contains("Requires: Seasoned Survivors"), "a missing prerequisite is named")
	check(screen.status_label.text == "Developer session: progress is not saved to your profile.", "the lease is visible in the status line")
	await tap_pad(JOY_BUTTON_DPAD_DOWN)
	check(screen.rows[0].has_focus(), "D-pad down moves from the tab to the first row")
	await tap_pad(JOY_BUTTON_DPAD_UP)
	check(screen.achievements_tab.has_focus(), "D-pad up returns to the tab")
	await tap_pad(JOY_BUTTON_DPAD_UP)
	check(screen.back_button.has_focus(), "up from the tab wraps to Back")
	await tap_pad(JOY_BUTTON_DPAD_DOWN)
	check(screen.achievements_tab.has_focus(), "down from Back wraps to the tab")
	await tap_pad(JOY_BUTTON_DPAD_RIGHT)
	check(screen.content_tab.has_focus(), "right moves to the Content tab")
	await tap_pad(JOY_BUTTON_A)
	check(int(screen.tab) == 1 and screen.content_tab.has_focus(), "Confirm shows Content and keeps focus on its tab")
	check(screen.get_row_ids() == [&"character.gunslinger", &"character.scattergunner", &"character.desert_reaper", &"starting_map.desert_dunes"],
		"Content lists every unlock rule")
	for index in range(4):
		check(screen.get_row_text(index).contains("Available from the start"), "default access is stated (row %d)" % index)
	check(screen.get_row_text(3).contains("Starting world: Desert Dunes"), "the starting world is named")
	check(screen.summary_label.text == "Available content: 4 / 4", "content summary")
	await tap_pad(JOY_BUTTON_DPAD_DOWN)
	check(screen.rows[0].has_focus(), "focus is re-linked after switching tabs")
	for step in range(4):
		await tap_pad(JOY_BUTTON_DPAD_DOWN)
	check(screen.back_button.has_focus(), "the last row leads to Back")
	await tap_pad(JOY_BUTTON_B)
	check(not screen.visible and title.progress_button.has_focus() and not title.progress_button.disabled \
		and title.start_button.focus_mode == Control.FOCUS_ALL, "controller Back closes only Progress and restores the title")
	await tap_pad(JOY_BUTTON_A)
	check(screen.visible and gi.is_controller_mode(), "Progress reopens in controller mode")
	await tap_key(KEY_ESCAPE)
	check(not screen.visible and not gi.is_controller_mode(), "consumed Escape also restores keyboard prompts immediately")
	await tap_key(KEY_F9)
	title.progress_button.grab_focus()
	await tap_key(KEY_ENTER)
	check(screen.visible, "keyboard Enter opens Progress")
	await tap_key(KEY_ESCAPE)
	check(not screen.visible and current_scene == title, "Escape closes Progress without leaving the title")
	title.progress_button.pressed.emit()
	await frames(2)
	check(screen.visible, "a mouse click opens Progress")
	screen.back_button.pressed.emit()
	await frames(2)
	check(not screen.visible and title.progress_button.has_focus(), "the mouse Back button closes Progress")
	check(store.writes == 0 and int(gp.state) == 1, "viewing progress writes nothing")
	gp.end_debug_lease()


# -------------------------------------------------------------- result --

func _test_result_commit() -> void:
	var store := lease()
	session.selected_mode = 0
	session.selected_character = 0
	await to_title()
	current_scene._start_game()
	await frames(5)
	var select: Node = current_scene
	check(select.scene_file_path.ends_with("character_select.tscn") and select.lock_labels.is_empty(), "every shipped card is unlocked")
	var enabled := 0
	for card: Button in select.cards:
		if not card.disabled:
			enabled += 1
	check(enabled == 3, "all three shipped characters are selectable on a fresh profile")
	select._play()
	await frames(5)
	var arena: Node = current_scene
	arena.director.spawning_enabled = false
	var record: ProgressRun = arena.progress_run
	check(record != null and record.is_active() and not record.is_tainted(),
		"ordinary play in a debug engine is an eligible run (no OS.is_debug_build exclusion)")
	arena.kill_count = 37
	arena.finish_run(false, &"hit")
	arena.finish_run(true)
	await frames(4)
	check(arena.results_shown == 1 and record.state == RUN_FINISHED, "one result, one commit")
	check(counter(ProgressMetrics.RUNS_COMPLETED) == 1 and counter(ProgressMetrics.ENEMIES_DEFEATED) == 37 \
		and gp.is_achievement_earned(&"first_run_completed"), "the finished run is counted and earns First Steps")
	check(counter(ProgressMetrics.SURVIVAL_VICTORIES) == 0, "an Endless result is never a victory")
	check(store.writes == 1, "the result is saved once (batched)")
	arena._commit_progress_result()
	check(counter(ProgressMetrics.RUNS_COMPLETED) == 1, "a stale second commit is rejected")
	arena.game_over._restart()
	await frames(8)
	var second: Node = current_scene
	var second_record: ProgressRun = second.progress_run
	check(second != arena and second_record != record and second_record.is_active(), "Restart starts a new record")
	second.toggle_pause()
	second.leave_paused_run(false)
	await frames(6)
	check(second_record.state == RUN_ABANDONED and counter(ProgressMetrics.RUNS_COMPLETED) == 1 and store.writes == 1,
		"Title abandons the run: no result, no save")
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": store})
	check(counter(ProgressMetrics.RUNS_COMPLETED) == 1 and gp.is_achievement_earned(&"first_run_completed") and store.writes == 1,
		"reloading the saved profile repeats nothing")
	gp.end_debug_lease()


# ------------------------------------------------------------ survival --

func _test_survival_victory() -> void:
	lease()
	var forged: Node = await new_arena(0, 1)
	forged.finish_run(true)
	await frames(3)
	check(counter(ProgressMetrics.RUNS_COMPLETED) == 1 and counter(ProgressMetrics.SURVIVAL_VICTORIES) == 0,
		"a victory flag without the real Survival requirement is not a win")
	var arena: Node = await new_arena(1, 1)
	check(arena.is_survival and arena.progress_run.mode == &"survival" and arena.progress_run.character_id == &"desert_reaper",
		"the Survival run freezes mode and character")
	# Timed Survival Patch 2 (intentional change of this test): the finale
	# Dune Abomination rises at 5:00 and only its genuine kill wins; the
	# former "time alone wins, no scheduled boss" expectations are superseded.
	paused = true
	arena.elapsed_time = 239.95
	arena.advance_frame(0.1)
	check(not bool(arena.bosses.is_event_active()) and arena.bosses.get_boss() == null,
		"Timed Survival starts no scheduled boss event at 4:00")
	arena.elapsed_time = 299.5
	arena.advance_frame(0.1)
	check(arena.flow_state != FLOW_RESULT and counter(ProgressMetrics.SURVIVAL_VICTORIES) == 0,
		"nothing counts before the full time")
	arena.advance_frame(0.5)
	check(arena.flow_state != FLOW_RESULT and bool(arena.bosses.is_event_active()) and counter(ProgressMetrics.SURVIVAL_VICTORIES) == 0,
		"the full time alone does not win: the finale boss is coming")
	for step in range(40):
		if arena.bosses.get_boss() != null:
			break
		arena.advance_frame(0.1)
	var boss: Node = arena.bosses.get_boss()
	check(boss != null, "the real finale boss emerged")
	kill(boss)
	paused = false
	await frames(2)
	check(bool(arena.victory_secured) and counter(ProgressMetrics.SURVIVAL_VICTORIES) == 1 \
		and profile().set_has(ProgressMetrics.SURVIVAL_VICTORY_CHARACTERS, &"desert_reaper") \
		and counter(ProgressMetrics.SCHEDULED_BOSSES_DEFEATED) == 1, "the genuine finale kill records the verified win once")
	arena.finish_run(true)
	await frames(4)
	check(arena.flow_state == FLOW_RESULT and arena.results_shown == 1 and counter(ProgressMetrics.SURVIVAL_VICTORIES) == 1 \
		and counter(ProgressMetrics.RUNS_COMPLETED) == 2, "the result follows without recording the win twice")
	check(gp.is_achievement_earned(&"survival_victory") and gp.is_achievement_earned(&"abomination_slain"),
		"Dune Survivor and Abomination Slayer are earned by the real finale kill")
	check(counter(ProgressMetrics.OPTIONAL_BOSS_VICTORIES) == 0, "no optional boss is recorded")
	await to_title()
	gp.end_debug_lease()


# ------------------------------------------------------------- cistern --

func _travel_to_trial(arena: Node) -> void:
	arena.travel.debug_enabled = true
	check(bool(arena.travel.debug_travel_now(true)), "travel to the cistern starts")
	await frames(8)
	check(arena.get_area_id() == &"cistern" and arena.flow_state == FLOW_PLAYING, "the run arrived in the cistern")


func _test_cistern_trial() -> void:
	var store := lease()
	var arena: Node = await new_arena(0, 0)
	var trial: Node = arena.encounters[0]
	trial.wave_plan = [[{"id": "walker", "count": 1}]]
	await _travel_to_trial(arena)
	check(not arena.progress_run.is_tainted(), "the trial run is eligible")
	paused = true
	for step in range(120):
		if arena.flow_state != FLOW_PLAYING or int(trial.phase) == TRIAL_COMPLETE:
			break
		arena.advance_frame(0.25)
		if int(trial.phase) == TRIAL_WAVE:
			for enemy in arena.enemies.get_children():
				kill(enemy)
	paused = false
	check(int(trial.phase) == TRIAL_COMPLETE and int(trial.reward_claims) == 1, "the real trial completes once")
	check(counter(ProgressMetrics.CISTERN_TRIALS_CLEARED) == 1 and gp.is_achievement_earned(&"cistern_trial_cleared"),
		"the clear commits immediately, before the run ends")
	check(arena.progress_run.is_active() and counter(ProgressMetrics.RUNS_COMPLETED) == 0, "the run itself continues")
	trial._complete()
	trial.commit_milestone(&"cistern_trial_cleared")
	check(counter(ProgressMetrics.CISTERN_TRIALS_CLEARED) == 1, "replayed completions and signals do not count twice")
	await frames(3)
	check(store.writes == 1, "the milestone is saved once")
	await to_title()
	check(counter(ProgressMetrics.CISTERN_TRIALS_CLEARED) == 1 and counter(ProgressMetrics.RUNS_COMPLETED) == 0,
		"leaving the run keeps the milestone and adds no result")
	gp.end_debug_lease()


func _test_aborted_trial() -> void:
	lease()
	var arena: Node = await new_arena(0, 0)
	var trial: Node = arena.encounters[0]
	trial.wave_plan = [[{"id": "no_such_enemy_file", "count": 1}]]
	await _travel_to_trial(arena)
	paused = true
	arena.advance_frame(0.1)
	paused = false
	check(int(trial.phase) == TRIAL_ABORTED and int(trial.reward_claims) == 0, "invalid trial data aborts without reward")
	check(counter(ProgressMetrics.CISTERN_TRIALS_CLEARED) == 0 and not gp.is_achievement_earned(&"cistern_trial_cleared"),
		"an aborted trial commits nothing")
	await to_title()
	gp.end_debug_lease()


# -------------------------------------------------------- optional boss --

func _summon_saint(arena: Node) -> Node:
	for rank in range(3):
		arena.player.apply_upgrade(&"dune_sight")
	arena.discovery.on_upgrade_applied(&"dune_sight")
	arena.discovery.field.ensure_sites()
	var point: Variant = arena.discovery.field.get_point(&"thirsting_saint")
	check(point is Vector3, "the mirrored oasis is placed at Insight 3")
	if not point is Vector3:
		return null
	arena.player.global_position = (point as Vector3) + Vector3(0, 0, 1.4)
	root.gui_release_focus()
	check(bool(arena.discovery.try_interaction(&"thirsting_saint")), "the real mirror interaction opens")
	await frames(3)
	arena.discovery.choose(arena.discovery.model.token, InsightDiscoveryModel.ACCEPT)
	await frames(3)
	check(bool(arena.bosses.is_optional_event_active()) and arena.flow_state == FLOW_PLAYING, "the real summon begins")
	arena.bosses.advance(10.0, arena.elapsed_time)
	var saint: Node = arena.bosses.get_boss()
	check(is_instance_valid(saint), "the Saint rises")
	return saint


func _test_optional_boss() -> void:
	var store := lease()
	var arena: Node = await new_arena(0, 0)
	var saint: Node = await _summon_saint(arena)
	if is_instance_valid(saint):
		check(counter(ProgressMetrics.OPTIONAL_BOSS_VICTORIES) == 0, "a summon alone commits nothing")
		kill(saint)
		check(int(arena.optional_boss.rewards_granted) == 1, "the real reward commit happened")
		check(counter(ProgressMetrics.OPTIONAL_BOSS_VICTORIES) == 1 \
			and profile().set_has(ProgressMetrics.OPTIONAL_BOSSES_DEFEATED, &"thirsting_saint") \
			and gp.is_achievement_earned(&"thirsting_saint_defeated"), "the Saint victory commits immediately")
		check(arena.boss_kills == 0 and counter(ProgressMetrics.SCHEDULED_BOSSES_DEFEATED) == 0, "optional and scheduled records stay separate")
		# Replays in the same frame, while the dead actor still exists.
		arena.on_enemy_defeated(saint)
		arena.optional_boss.reward_committed.emit(&"thirsting_saint")
		arena.bosses.optional_status_changed.emit(3)
		check(counter(ProgressMetrics.OPTIONAL_BOSS_VICTORIES) == 1 and int(arena.optional_boss.rewards_granted) == 1,
			"replays and late status changes do not count")
		await frames(3)
		check(store.writes == 1, "one save for the milestone")
	await to_title()
	var milestones_before: int = gp.milestones_committed
	arena = await new_arena(0, 0)
	saint = await _summon_saint(arena)
	if is_instance_valid(saint):
		saint.get_parent().remove_child(saint)
		saint.queue_free()
		await frames(2)
		arena.bosses.advance(0.01, arena.elapsed_time)
		check(String(arena.bosses.get_optional_snapshot().status) == "LOST" and int(arena.optional_boss.rewards_granted) == 0,
			"a Saint lost without a kill pays nothing")
	arena.finish_run(false)
	await frames(3)
	check(int(gp.milestones_committed) == milestones_before and counter(ProgressMetrics.OPTIONAL_BOSS_VICTORIES) == 1,
		"a lost Saint and the following result commit no optional victory")
	await to_title()
	gp.end_debug_lease()


# ---------------------------------------------------------------- taint --

func _test_debug_taint() -> void:
	var store := lease()
	var fixture_arena: Node = await new_arena(0, 1, func(a: Node) -> void: a.set("debug_fixture", true))
	check(fixture_arena.debug_hooks != null and fixture_arena.progress_run.is_tainted(), "an explicit debug fixture run is tainted")
	fixture_arena.optional_boss.reward_committed.emit(&"thirsting_saint")
	fixture_arena.finish_run(true)
	await frames(3)
	check(counter(ProgressMetrics.RUNS_COMPLETED) == 0 and counter(ProgressMetrics.OPTIONAL_BOSS_VICTORIES) == 0 and store.writes == 0,
		"a tainted run changes no statistic, achievement or file")
	paused = false
	change_scene_to_file(DEBUG_ARENA_SCENE)
	await frames(8)
	check(int(gp.snapshot().leases) >= 2 and gp.store != store, "the F6 debug fixture nests its own progression lease")
	var fixture_owner: Node = current_scene
	fixture_owner.arena.finish_run(false)
	await frames(3)
	fixture_owner.exit_fixture()
	await frames(6)
	check(gp.store == store and counter(ProgressMetrics.RUNS_COMPLETED) == 0 and store.writes == 0,
		"leaving the fixture restores the outer lease untouched")
	gp.end_debug_lease()


# ---------------------------------------------------------------- locks --

func _locked_catalog() -> ProgressionCatalog:
	# Test-only: the shipped catalog with the Desert Reaper LOCKED behind
	# Dune Survivor and a test-only starting world locked behind the trial.
	var catalog := ProgressionCatalog.new()
	catalog.achievements = shipped.achievements.duplicate()
	var rules: Array[UnlockDefinition] = []
	for rule in shipped.unlocks:
		if rule.target_id != &"desert_reaper":
			rules.append(rule)
	var reaper := UnlockDefinition.new()
	reaper.id = &"character.desert_reaper"
	reaper.target_kind = UnlockDefinition.TargetKind.CHARACTER
	reaper.target_id = &"desert_reaper"
	reaper.default_available = false
	reaper.required_achievements.append(&"survival_victory")
	rules.append(reaper)
	var world := UnlockDefinition.new()
	world.id = &"starting_map.test_badlands"
	world.target_kind = UnlockDefinition.TargetKind.STARTING_MAP
	world.target_id = &"test_badlands"
	world.default_available = false
	world.required_achievements.append(&"cistern_trial_cleared")
	rules.append(world)
	catalog.unlocks = rules
	var maps: Array[MapDefinition] = []
	maps.append_array(shipped.starting_maps)
	maps.append(_badlands())
	catalog.starting_maps = maps
	return catalog


func _badlands() -> MapDefinition:
	var map := (load("res://data/maps/desert_dunes.tres") as MapDefinition).duplicate() as MapDefinition
	map.id = &"test_badlands"
	map.display_name = "Test Badlands"
	return map


func _test_locked_selection() -> void:
	var catalog := _locked_catalog()
	check(catalog.validate([&"gunslinger", &"scattergunner", &"desert_reaper"]).is_empty(), "the test lock catalog is valid")
	lease({"catalog": catalog})
	session.selected_mode = 0
	session.selected_character = 1
	paused = false
	change_scene_to_file(CHARACTER_SELECT_SCENE)
	await frames(5)
	var select: Node = current_scene
	var reaper: Button = select.card_by_id[1]
	check(reaper.disabled and reaper.focus_mode == Control.FOCUS_NONE and select.lock_labels.has(1), "a locked card is disabled, not only dimmed")
	check(String(select.lock_labels[1].text) == "Locked. Requires: Dune Survivor", "the card names what unlocks it")
	check(select.selected_id == 0 and session.selected_character == 0 and select.card_by_id[0].has_focus(),
		"a remembered locked choice falls back to the first available character")
	for card: Button in select.cards:
		if card == reaper:
			continue
		for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
			check(card.get_node_or_null(card.get_focus_neighbor(side)) != reaper, "no focus link leads to the locked card")
	gl.set_locale_now("de")
	await frames(2)
	check(String(select.lock_labels[1].text) == "Gesperrt. Benötigt: Dünenüberlebender", "the lock text follows the language")
	gl.set_locale_now("en")
	select._on_card_pressed(1)
	check(select.selected_id == 0, "selecting a locked card is refused")
	select.selected_id = 1
	select._play()
	await frames(3)
	check(current_scene == select and int(select.refused_plays) == 1, "Play refuses a locked character")
	select.selected_id = 0
	var arena: Node = await new_arena(1, 0)
	check(arena.player.character.id == &"gunslinger" and session.selected_character == 0 and not arena.progress_run.is_tainted(),
		"the run-start gate replaces a locked character before the Player spawns")
	var world_arena: Node = await new_arena(0, 0, func(a: Node) -> void: a.set("map", _badlands()))
	check(world_arena.map.id == &"desert_dunes" and world_arena.progress_run.starting_map_id == &"desert_dunes",
		"a locked starting world falls back to the first available one")
	var bypass: Node = await new_arena(1, 0, func(a: Node) -> void: a.set("debug_fixture", true))
	check(bypass.player.character.id == &"desert_reaper" and bypass.progress_run.is_tainted() and session.selected_character == 1,
		"an explicit debug bypass keeps the locked choice and taints the run")
	await to_title()
	var winner: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"survival", "starting_map_id": &"desert_dunes",
		"eligible": true})
	winner.finish({"victory": true, "survival_requirement_met": true, "elapsed": 300.0, "kills": 80, "bosses_defeated": 1})
	check(profile().has_unlock(&"character.desert_reaper"), "the real rule records the unlock")
	session.selected_character = 1
	change_scene_to_file(CHARACTER_SELECT_SCENE)
	await frames(5)
	check(not current_scene.card_by_id[1].disabled and current_scene.lock_labels.is_empty() and current_scene.selected_id == 1,
		"after the unlock the card and the remembered choice are available")
	await to_title()
	gp.end_debug_lease()


# ---------------------------------------------------------------- pause --

func _test_pause_progress() -> void:
	var store := lease()
	var arena: Node = await new_arena(0, 0)
	await tap_pad(JOY_BUTTON_X)
	await tap_pad(JOY_BUTTON_START)
	check(arena.flow_state == FLOW_PAUSED and paused, "controller pauses the run")
	var menu: Control = arena.pause_menu
	check(menu.continue_button.get_node(menu.continue_button.focus_neighbor_bottom) == menu.options_button \
		and menu.options_button.get_node(menu.options_button.focus_neighbor_bottom) == menu.progress_button, "pause focus order includes Progress")
	menu.progress_button.grab_focus()
	await tap_pad(JOY_BUTTON_A)
	var screen: Control = menu.progress_screen
	check(screen.visible and screen.achievements_tab.has_focus() and paused and arena.flow_state == FLOW_PAUSED,
		"Progress opens over the paused run")
	check(menu.continue_button.focus_mode == Control.FOCUS_NONE, "the pause menu behind cannot take focus")
	await tap_pad(JOY_BUTTON_START)
	check(screen.visible and paused and arena.flow_state == FLOW_PAUSED, "the pause button cannot resume behind Progress")
	await tap_pad(JOY_BUTTON_B)
	check(not screen.visible and menu.visible and menu.progress_button.has_focus() and paused and arena.flow_state == FLOW_PAUSED,
		"Back closes only Progress; the run stays paused")
	await tap_pad(JOY_BUTTON_A)
	check(screen.visible, "Progress reopens")
	var renders: int = screen.render_count
	var counters_before: Dictionary = profile().counters.duplicate()
	var earned_before: Dictionary = profile().achievements.duplicate()
	gl.set_locale_now("de")
	await frames(2)
	check(int(screen.render_count) == renders + 1 and screen.get_row_text(0).contains("Erste Schritte") \
		and screen.achievements_tab.has_focus(), "German re-renders the list and keeps focus")
	gl.set_locale_now("pl")
	await frames(2)
	check(screen.get_row_text(0).contains("Pierwsze kroki") and screen.summary_label.text.begins_with("Zdobyte osiągnięcia"), "Polish re-renders too")
	gl.set_locale_now("en")
	await frames(2)
	check(profile().counters == counters_before and profile().achievements == earned_before and store.writes == 0,
		"a language switch awards and saves nothing")
	await tap_key(KEY_F9)
	await tap_key(KEY_ESCAPE)
	check(not screen.visible and paused and arena.flow_state == FLOW_PAUSED, "Escape closes only Progress")
	await tap_key(KEY_ESCAPE)
	check(not paused and arena.flow_state == FLOW_PLAYING, "a second Escape continues the same run")
	await to_title()
	gp.end_debug_lease()


# --------------------------------------------------------------- notice --

func _test_notifications() -> void:
	lease({"notifications": true})
	var banner: Node = gp.banner
	var shown: int = banner.shown_count
	var arena: Node = await new_arena(0, 0)
	arena.finish_run(false)
	await frames(4)
	check(banner.is_showing() and banner.get_text() == "Achievement earned: First Steps" and int(banner.shown_count) == shown + 1,
		"a new achievement shows one notice")
	check(arena.game_over.restart_button.has_focus() and arena.results_shown == 1 and arena.flow_state == FLOW_RESULT,
		"the notice never takes focus or opens another modal")
	check(int((banner.get_node("BannerRoot") as Control).mouse_filter) == Control.MOUSE_FILTER_IGNORE, "the notice ignores the mouse")
	check(not banner.announce(&"first_run_completed", "First Steps"), "the same achievement is never announced twice")
	gl.set_locale_now("de")
	await frames(1)
	check(banner.get_text() == "Erfolg erreicht: Erste Schritte" and int(banner.shown_count) == shown + 1, "a language switch re-renders, never replays")
	gl.set_locale_now("en")
	await to_title()
	gp.end_debug_lease()
	check(not banner.is_showing(), "ending the lease clears the notice")
	lease()
	shown = banner.shown_count
	arena = await new_arena(0, 0)
	arena.finish_run(false)
	await frames(4)
	check(int(banner.shown_count) == shown and gp.is_achievement_earned(&"first_run_completed"),
		"a default test lease earns silently (no notice from test runs)")
	await to_title()
	gp.end_debug_lease()


# --------------------------------------------------------------- layout --

func _test_layouts() -> void:
	lease({"catalog": _locked_catalog()})
	await to_title()
	var title: Node = current_scene
	title._open_progress()
	await frames(2)
	var screen: Control = title.progress_screen
	var panel := screen.get_node("Center/Panel") as Control
	gl.enable_pseudo_locale()
	for locale in ["en_XA", "de", "pl"]:
		gl.set_locale_now(locale)
		await frames(2)
		for tab in [0, 1]:
			screen._select_tab(tab)
			await frames(2)
			var minimum := panel.get_combined_minimum_size()
			check(minimum.x <= 1280.0 and minimum.y <= 720.0, "Progress fits 1280x720 (%s, tab %d, %s)" % [locale, tab, minimum])
		var menu := title.get_node("MarginContainer") as Control
		check(menu.get_combined_minimum_size().y <= 720.0, "the title menu with Progress fits 720 px (%s)" % locale)
	screen._select_tab(1)
	await frames(2)
	var locked_row: int = screen.get_row_ids().find(&"character.desert_reaper")
	check(locked_row >= 0 and screen.get_row_text(locked_row).contains("Zablokowane. Wymaga: Ocalały z wydm"),
		"a locked content row renders in Polish")
	gl.set_locale_now("en")
	await frames(2)
	check(screen.get_row_text(locked_row).contains("Locked. Requires: Dune Survivor"), "a locked rule names its requirement")
	gl.disable_pseudo_locale()
	screen.close()
	await to_title()
	gp.end_debug_lease()


func _test_earned_presentation() -> void:
	lease()
	var record: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "eligible": true})
	record.record_milestone(ProgressMetrics.MILESTONE_FORGOTTEN_SHELTER, &"human")
	await to_title()
	current_scene._open_progress()
	await frames(3)
	var screen: Control = current_scene.progress_screen
	check(screen.get_row_ids()[0] == &"forgotten_shelter_found", "earned achievements appear before unfinished ones")
	var earned_row: PanelContainer = screen.rows[0]
	check(bool(earned_row.get_meta(&"earned", false)) and screen.get_row_text(0).contains("Earned"), "earned row carries a visible completion label")
	var bar := earned_row.get_child(0).get_node("AchievementProgress") as ProgressBar
	check(bar.value == bar.max_value, "earned achievement shows a full progress bar")
	var original_style := earned_row.get_theme_stylebox("panel") as StyleBoxFlat
	screen._on_row_focus(earned_row, true)
	screen._on_row_focus(earned_row, false)
	check(earned_row.get_theme_stylebox("panel") == original_style and original_style.border_width_left == 6, "gold completion styling survives losing focus")
	var unfinished: int = screen.get_row_ids().find(&"first_run_completed")
	screen.rows[unfinished].grab_focus()
	record.record_milestone(ProgressMetrics.MILESTONE_CISTERN_TRIAL)
	await frames(3)
	var focused: Control = root.gui_get_focus_owner()
	check(focused != null and focused.get_meta(&"row_id", &"") == &"first_run_completed", "live awards preserve focused achievement when rows reorder")
	var seen_unfinished := false
	var ordered := true
	for row: Control in screen.rows:
		if not bool(row.get_meta(&"earned", false)):
			seen_unfinished = true
		elif seen_unfinished:
			ordered = false
	check(ordered, "all earned cards form the first group after live refresh")
	await to_title()
	gp.end_debug_lease()
