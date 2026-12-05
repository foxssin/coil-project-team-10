extends SceneTree

# ---------------------------------------------------------------------------
# Reward-chest regression (headless, real arenas, all four persistence leases,
# real profile stamp compared before/after). Covers the collectible REWARD
# chests of scripts/rewards/ and the migration of the existing boss and
# Cistern rewards into them:
#
#   model        reservation keys, per-chest snapshots, once-only payouts,
#                pruning, the bounded key history, refused invalid requests
#   overflow     24 one-Cure boss completions keep all 24 Cures in 12 chests;
#                merged levels and source tags kept; bounded drain (one level
#                and one Cure per opening) in the model and in a real arena,
#                through an upgrade choice, repeated calls, travel and a result
#   lifecycle    PENDING -> READY -> OPENED -> pruned; HUD count; label with
#                contents; no walking-over pickup; explicit opening pays once
#   range/area   out of range, other-area chests hidden and never targeted,
#                deterministic nearest / lowest-id target, ONE press opens
#                ONE chest and never also the Forgotten Shelter card
#   input        real E key, pad A (Xbox A / PlayStation Cross glyph), live
#                family and locale of the world glyph, remapped interact
#   duplicates   repeated keys, input spam, deferred/stale opening calls,
#                result after which nothing is reserved or opened
#   levels       bonus level -> deferred upgrade modal; with five skills at
#                MAX the queued bonus levels resolve into Dune Mastery
#   Cure policy  stored, full-and-healthy (explicit "full", one ground Cure),
#                infected (healed, mutation choice first, then the level)
#   placement    every READY chest is safe: obstacle avoided; exhausted
#                preferred search + a box on the former fallback spot; a
#                full cage keeps rewards reserved with bounded, waiting,
#                round-robin retries until removed; portal-adjacent player
#                and missing floor wait for movement / ground; one per frame
#   freeze       pause, upgrade modal and result freeze placement, opening
#                and the open animation
#   Insight      Memory Cache unchanged (same placeholder geometry, still
#                its own card and XP), chests share immutable resources
#   bosses       scheduled boss: kill XP/achievement/kill facts at defeat,
#                Cure moved into one chest, replayed callbacks and deletion
#                reserve nothing
#   Cistern      clear facts immediate, chest placed inside the room while
#                the 30/60/120/240 pressure keeps running, return caption and
#                one approach hint, slot-before-Cure on a full pouch, travel
#                keeps/hides chests, leaving without opening pays nothing,
#                Restart resets the run-only slot and every chest
#   Survival     Timed Survival reserves no chest before its events (the
#                Patch 2 finale and obelisk chests are covered by
#                tests/regression/timed_survival_events.gd)
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/reward_chests.gd
# Prints "REWARD CHESTS checks=N failures=M"; exits 1 on failure.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PROFILE_PATH := "user://profiles/local/profile.json"
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const FLOW_MUTATION := 7
const FLOW_DISCOVERY := 8
const FLOW_ENCOUNTER := 9
const TRIAL_WAVE := 2
const TRIAL_COMPLETE := 4
const PAD := 4
const CURE_ONLY := {"cures": 1, "cure_source": &"boss"}

var checks := 0
var failures := 0
# The controller and Insight field scripts reference autoloads, so they are
# loaded at runtime (a --script entry is parsed before autoloads exist).
var CHEST = null
var FIELD = null
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var original_accumulated_input := true


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL: ", label)


func frames(count: int = 2) -> void:
	for index in range(count):
		await process_frame


func physics(count: int = 2) -> void:
	for index in range(count):
		await physics_frame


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


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	original_accumulated_input = Input.use_accumulated_input
	Input.use_accumulated_input = false
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	CHEST = load("res://scripts/rewards/reward_chest_controller.gd")
	FIELD = load("res://scripts/insight/insight_discovery_field.gd")
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	var stamp := _profile_stamp()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	gl.set_locale_now("en")
	_test_model()
	await _test_lifecycle_and_no_auto_pickup()
	await _test_range_area_and_arbitration()
	await _test_real_input_and_glyphs()
	await _test_label_layout()
	await _test_duplicates_and_deferred()
	await _test_levels_and_mastery()
	await _test_cure_policy()
	await _test_placement()
	await _test_overflow_drain()
	await _test_freeze()
	await _test_insight_preserved()
	await _test_scheduled_boss_migration()
	await _test_cistern_open_and_return()
	await _test_cistern_leave_unopened()
	await _test_timed_survival()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	gi.reset_settings()
	gl.set_locale_now("en")
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	check(_profile_stamp() == stamp, "the real progress profile was never touched")
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	Input.use_accumulated_input = original_accumulated_input
	await create_timer(0.3, true, false, true).timeout
	print("REWARD CHESTS checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)


func _profile_stamp() -> String:
	if not FileAccess.file_exists(PROFILE_PATH):
		return "absent"
	return str(FileAccess.get_modified_time(PROFILE_PATH))


# ----------------------------------------------------------------- helpers --

func new_arena(mode: int = 0, character: int = 0) -> Node:
	paused = false
	session.selected_mode = mode
	session.selected_character = character
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("area_seed", 31)
	arena.set("boss_seed", 7)
	arena.set("upgrade_seed", 11)
	arena.set("loot_seed", 5)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	root.gui_release_focus()
	return arena


func force_chest(arena: Node, point: Vector3, reward: Dictionary, key: String) -> int:
	# Test shortcut for range/arbitration/input cases: a READY chest exactly at
	# `point` through the real ledger and node builder. The real placement
	# search is exercised by _test_placement and the boss/Cistern tests.
	var chests = arena.reward_chests
	var id: int = chests.model.reserve(key, &"test", arena.get_area_id(), point, reward)
	if id > 0 and chests.model.mark_placed(id, point):
		chests._build_node(id, point)
	return id


func state_of(arena: Node, id: int) -> int:
	var record: Dictionary = arena.reward_chests.model.get_record(id)
	return int(record.state) if not record.is_empty() else -1


func place_pending(arena: Node, steps: int = 12) -> void:
	# Real placement on PLAYING frames (the controller's own advance).
	var chests = arena.reward_chests
	for step in range(steps):
		var pending := false
		for record in chests.model.records():
			if int(record.state) == RewardChestModel.State.PENDING and StringName(record.area) == arena.get_area_id():
				pending = true
		if not pending:
			return
		chests.advance(0.016)


func resolve_modals(arena: Node) -> void:
	for attempt in range(60):
		if int(arena.flow_state) == FLOW_PLAYING:
			return
		await frames(2)
		if int(arena.flow_state) == FLOW_UPGRADE and not arena.level_ups.current_offer.is_empty():
			arena.level_ups.choose(arena.level_ups.current_offer[0])
		elif int(arena.flow_state) == FLOW_MUTATION:
			arena.mutation.choose(arena.mutation.OFFER_TOKEN, MutationState.HUMAN)
	await frames(2)


func spawn_scheduled_boss(arena: Node) -> Node3D:
	# The real schedule/warning/spawn path; the boss is frozen at once (no
	# frame in between) and stepped manually through its harmless emergence.
	arena.bosses.debug_force_event(arena.elapsed_time)
	arena.bosses.advance(0.0, arena.elapsed_time)
	arena.bosses.advance(10.0, arena.elapsed_time)
	var boss: Node3D = arena.bosses.get_boss()
	if boss == null:
		return null
	boss.set_physics_process(false)
	for step in range(8):
		if boss.can_take_damage():
			break
		boss._physics_process(1.0)
	await frames(1)
	return boss


# ------------------------------------------------------------------- model --

func _test_model() -> void:
	var model := RewardChestModel.new()
	check(model.reserve("", &"t", &"surface", Vector3.ZERO, CURE_ONLY) == 0, "an empty reservation key is refused")
	check(model.reserve("a", &"t", &"surface", Vector3.ZERO, {}) == 0, "a reward without benefit is refused (no empty chests)")
	check(model.reserve("a", &"t", &"surface", Vector3(INF, 0.0, 0.0), CURE_ONLY) == 0, "a non-finite completion point is refused")
	var raw := {"levels": 1, "cures": 0}
	var first := model.reserve("a", &"t", &"surface", Vector3.ZERO, raw)
	raw.levels = 5
	raw.cures = 3
	var second := model.reserve("b", &"t", &"surface", Vector3.ZERO, raw)
	check(first > 0 and second > first and model.live_count() == 2, "two genuine completions reserve two chests")
	check(model.reserve("a", &"t", &"surface", Vector3.ZERO, CURE_ONLY) == 0, "a repeated completion key is refused")
	check(int(model.reward_of(first).levels) == 1 and int(model.reward_of(first).cures) == 0,
		"each chest snapshots its reward (later edits of the producer data change nothing)")
	var copy := model.reward_of(first)
	copy.levels = 99
	check(int(model.reward_of(first).levels) == 1, "reads hand out copies, never the stored snapshot")
	check(model.begin_open(first).is_empty(), "a PENDING (unplaced) chest cannot open")
	check(model.mark_placed(first, Vector3(1.0, 0.0, 1.0)) and not model.mark_placed(first, Vector3.ZERO), "placed exactly once")
	var paid := model.begin_open(first)
	check(int(paid.get("levels", 0)) == 1 and model.begin_open(first).is_empty(), "opening hands out the snapshot exactly once")
	check(int(model.reward_of(second).levels) == 5 and int(model.reward_of(second).cures) == 3, "opening one chest leaves another untouched")
	check(model.prune(first) and not model.prune(second) and model.has_key("a"), "only opened records are pruned; their keys stay known")
	check(model.reserve("a", &"t", &"surface", Vector3.ZERO, CURE_ONLY) == 0, "a pruned chest's key can never reserve again")
	var capped := RewardChestModel.new()
	var ids: Array[int] = []
	for index in range(RewardChestModel.MAX_LIVE_PER_AREA):
		ids.append(capped.reserve("k%d" % index, &"t", &"surface", Vector3.ZERO, CURE_ONLY))
	var merged := capped.reserve("overflow", &"t", &"surface", Vector3.ZERO, {"levels": 1, "cures": 1})
	check(merged == ids[0] and capped.live_count(&"surface") == RewardChestModel.MAX_LIVE_PER_AREA,
		"at the per-area bound a reward merges into the oldest unopened chest (bounded, nothing dropped)")
	check(int(capped.reward_of(ids[0]).cures) == 2 and int(capped.reward_of(ids[0]).levels) == 1
		and int(capped.reward_of(ids[1]).cures) == 1 and int(capped.reward_of(ids[1]).levels) == 0,
		"a merge changes only its target chest")
	check(capped.reserve("elsewhere", &"t", &"cistern", Vector3.ZERO, CURE_ONLY) > 0, "another area keeps its own bound")
	var ring := RewardChestModel.new()
	for index in range(RewardChestModel.KEY_HISTORY + 20):
		var id := ring.reserve("r%d" % index, &"t", &"surface", Vector3.ZERO, CURE_ONLY)
		if id > 0 and ring.mark_placed(id, Vector3.ZERO):
			ring.begin_open(id)
			ring.prune(id)
	check(int(ring.snapshot().key_history) == RewardChestModel.KEY_HISTORY and ring.records().is_empty(),
		"opened chests leave no growing record or key set")
	# Invalid requests are REFUSED, never clamped after acceptance (the old
	# clamp-on-sanitize assertion was replaced by the truthful policy).
	check(RewardChestModel.sanitize_reward({"levels": 1000}).is_empty()
		and RewardChestModel.sanitize_reward({"cures": -4}).is_empty()
		and RewardChestModel.sanitize_reward({"levels": 1, "cure_slot": "yes"}).is_empty()
		and RewardChestModel.sanitize_reward({"cures": 1.0}).is_empty(), "invalid reward data is refused, not clamped")
	check(RewardChestModel.new().reserve("too-big", &"t", &"surface", Vector3.ZERO,
		{"levels": RewardChestModel.MAX_RESERVATION_LEVELS + 1}) == 0, "an oversized request is not accepted")
	_test_overflow_conservation()


func _test_overflow_conservation() -> void:
	# Coordinator reproducer: 24 one-Cure boss completions in one area.
	var ledger := RewardChestModel.new()
	var accepted := 0
	for index in range(24):
		if ledger.reserve("boss:%d" % index, &"scheduled_boss", &"surface", Vector3.ZERO,
				{"cures": 1, "cure_source": CureEconomyModel.SOURCE_BOSS}) > 0:
			accepted += 1
	var owed := ledger.owed_totals(&"surface")
	check(accepted == 24 and ledger.live_count(&"surface") == RewardChestModel.MAX_LIVE_PER_AREA and int(owed.cures) == 24,
		"24 one-Cure boss completions: all accepted and all 24 Cures still owed by 12 chests (%d)" % int(owed.cures))
	var oldest := int(ledger.records()[0].id)
	check(int(ledger.reward_of(oldest).cures) == 13 and int(ledger.reward_of(int(ledger.records()[1].id)).cures) == 1,
		"overflow adds exactly to the oldest chest; the others keep their own Cure")
	# Level overflow beyond the former clamp of 8, with a second source tag.
	for index in range(20):
		ledger.reserve("saint-like:%d" % index, &"test", &"surface", Vector3.ZERO,
			{"levels": 1, "cures": 1, "cure_source": CureEconomyModel.SOURCE_INSIGHT})
	owed = ledger.owed_totals(&"surface")
	var sources: Dictionary = ledger.reward_of(oldest).cure_sources
	check(int(owed.levels) == 20 and int(owed.cures) == 44 and int(ledger.reward_of(oldest).levels) == 20,
		"20 merged bonus levels are all owed (no clamp at 8)")
	check(int(sources.get(CureEconomyModel.SOURCE_BOSS, 0)) == 13 and int(sources.get(CureEconomyModel.SOURCE_INSIGHT, 0)) == 20,
		"merged Cures keep their source tags")
	var copy := ledger.reward_of(oldest)
	(copy.cure_sources as Dictionary)[CureEconomyModel.SOURCE_BOSS] = 999
	check(int(ledger.reward_of(oldest).cure_sources[CureEconomyModel.SOURCE_BOSS]) == 13, "snapshot isolation holds for merged data")
	for record in ledger.records():
		ledger.mark_placed(int(record.id), Vector3.ZERO)
	var paid := {"levels": 0, "cures": 0, "slots": 0}
	var by_source := {}
	var bounded := true
	var passes := 0
	while ledger.live_count() > 0 and passes < 100:
		passes += 1
		for record in ledger.records():
			if int(record.state) != RewardChestModel.State.READY:
				continue
			var payout := ledger.begin_open(int(record.id))
			bounded = bounded and int(payout.levels) <= RewardChestModel.PAYOUT_LEVELS \
				and int(payout.cures) <= RewardChestModel.PAYOUT_CURES and not payout.is_empty()
			paid.levels = int(paid.levels) + int(payout.levels)
			paid.cures = int(paid.cures) + int(payout.cures)
			for source: StringName in payout.cure_sources:
				by_source[source] = int(by_source.get(source, 0)) + int(payout.cure_sources[source])
	check(bounded, "every opening pays at most one level and one Cure")
	check(int(paid.levels) == 20 and int(paid.cures) == 44 and int(by_source.get(CureEconomyModel.SOURCE_BOSS, 0)) == 24
		and int(by_source.get(CureEconomyModel.SOURCE_INSIGHT, 0)) == 20, "draining pays every accepted unit exactly once, per source")
	check(passes == 33 and ledger.opened_count == 12 and ledger.payout_count == 44,
		"the drain is finite: the 33-unit chest needs 33 separate openings (%d passes)" % passes)
	check(ledger.begin_open(oldest).is_empty() and int(ledger.owed_totals().cures) == 0, "nothing is paid twice after the drain")
	# The Cistern bundle keeps its order in ONE payout, even when merged.
	var bundle := RewardChestModel.new()
	var cistern := bundle.reserve("encounter:cistern", &"cistern_trial", &"cistern", Vector3.ZERO,
		{"levels": 1, "cures": 1, "cure_slot": true, "cure_source": CureEconomyModel.SOURCE_CHALLENGE})
	bundle.mark_placed(cistern, Vector3.ZERO)
	var single := bundle.begin_open(cistern)
	check(bool(single.cure_slot) and int(single.levels) == 1 and int(single.cures) == 1 and not bool(single.remaining)
		and int(single.cure_sources[CureEconomyModel.SOURCE_CHALLENGE]) == 1, "a shipped bundle is paid by one opening")


# --------------------------------------------------------------- lifecycle --

func _test_lifecycle_and_no_auto_pickup() -> void:
	var arena: Node = await new_arena()
	var chests = arena.reward_chests
	var base: Vector3 = arena.player.global_position
	var id: int = chests.request_chest({"key": "test:lifecycle", "source": &"test", "origin": base + Vector3(4.0, 0.0, 0.0),
		"reward": CURE_ONLY.duplicate()})
	check(id > 0 and state_of(arena, id) == RewardChestModel.State.PENDING and chests.get_chest_node(id) == null,
		"a reservation is PENDING and has no world node yet")
	arena.refresh_hud()
	check(arena.hud.reward_label.visible and String(arena.hud.reward_label.text).contains("1"), "the HUD counts the unopened chest")
	await physics(2)
	place_pending(arena)
	var point: Variant = chests.get_chest_point(id)
	check(point is Vector3 and state_of(arena, id) == RewardChestModel.State.READY and chests.get_chest_node(id) != null,
		"the chest is placed READY with its node")
	if not (point is Vector3):
		return
	check(flat(point, base) >= CHEST.PLAYER_CLEARANCE, "never placed on the player")
	# Standing on top of it for many real frames never opens it.
	arena.player.global_position = point
	await physics(30)
	await frames(4)
	check(state_of(arena, id) == RewardChestModel.State.READY and arena.run_state.cures == 0 and chests.opens == 0,
		"walking over or standing on a chest never collects it")
	check(chests.get_target_id() == id and chests.get_prompt().visible, "the chest in reach is the target and shows the world glyph")
	var label := chests.get_chest_node(id).get_node("Hint") as Label3D
	check(label.visible and label.text.contains("Reward Chest") and label.text.contains("Cure")
		and not label.text.contains("[E]") and not label.text.contains("[Cross]"), "the label names the chest and its content, no textual button")
	check(chests.try_open(), "an explicit interaction opens it")
	check(state_of(arena, id) == RewardChestModel.State.OPENED and arena.run_state.cures == 1, "OPENED and paid")
	check(arena.hud.get_toast_text().contains("Cure stored (1/1)"), "the toast reports the actual outcome")
	check(not chests.try_open() and arena.run_state.cures == 1, "an opened chest cannot be opened again")
	chests.advance(CHEST.OPEN_SECONDS + 0.1)
	check(chests.get_chest_node(id) == null and chests.model.get_record(id).is_empty() and chests.unopened_in_current_area() == 0,
		"after the short open animation the node and record are released")
	arena.refresh_hud()
	check(not arena.hud.reward_label.visible, "the HUD line hides without unopened chests")


# ---------------------------------------------------- range, area, arbitration --

func _test_range_area_and_arbitration() -> void:
	var arena: Node = await new_arena()
	var chests = arena.reward_chests
	var base: Vector3 = arena.player.global_position
	var near := force_chest(arena, base + Vector3(2.0, 0.0, 0.0), CURE_ONLY, "arb:near")
	var far := force_chest(arena, base + Vector3(-2.4, 0.0, 0.0), CURE_ONLY, "arb:far")
	var outside := force_chest(arena, base + Vector3(0.0, 0.0, 7.0), CURE_ONLY, "arb:outside")
	check(chests.select_target() == near, "the nearest chest in reach is the single target")
	check(chests.try_open() and state_of(arena, near) == RewardChestModel.State.OPENED
		and state_of(arena, far) == RewardChestModel.State.READY, "one interaction opens exactly one chest")
	var tie_a := force_chest(arena, base + Vector3(0.0, 0.0, -2.2), CURE_ONLY, "arb:tie-a")
	var tie_b := force_chest(arena, base + Vector3(0.0, 0.0, 2.2), CURE_ONLY, "arb:tie-b")
	check(tie_a < tie_b and chests.select_target() == tie_a, "equal distance: the lowest id wins (deterministic)")
	check(chests.select_target() != outside, "a chest beyond the interaction range is never the target")
	arena.player.global_position = base + Vector3(0.0, 0.0, 7.0 + CHEST.INTERACT_RANGE + 0.4)
	check(chests.select_target() == 0 and not chests.try_open(), "out of range nothing opens")
	arena.player.global_position = base + Vector3(0.0, 0.0, 7.0 + 1.0)
	check(chests.select_target() == outside, "walking up to it makes it the target")
	# A chest of another area is hidden and can never be targeted here.
	var other_point: Vector3 = base + Vector3(1.0, 0.0, 9.0)
	var other: int = chests.model.reserve("arb:other-area", &"test", &"cistern", other_point, CURE_ONLY)
	chests.model.mark_placed(other, other_point)
	chests._build_node(other, other_point)
	arena.player.global_position = other_point
	check(not chests.get_chest_node(other).visible and chests.select_target() != other,
		"another area's chest is invisible and not interactable")
	check(chests.unopened_in_current_area() == 4, "only this area's chests are counted (%d)" % chests.unopened_in_current_area())
	# Arbitration with the Forgotten Shelter: one press, one interactable.
	var shelter: Node = arena.get_node("Encounters/ForgottenShelter")
	shelter.phase = (load("res://scripts/challenges/identity_encounter.gd") as GDScript).Phase.DORMANT
	shelter.appear_at = arena.elapsed_time
	paused = true
	arena.advance_frame(0.05)
	paused = false
	check(bool(shelter.is_site_visible()), "the real Forgotten Shelter was revealed")
	var site: Vector3 = shelter.site_point
	var beside := force_chest(arena, site + Vector3(1.5, 0.0, 0.0), CURE_ONLY, "arb:shelter")
	arena.run_state.cures = 0
	arena.player.global_position = site + Vector3(0.75, 0.0, 1.0)
	root.gui_release_focus()
	await frames(2)
	check(bool(shelter.is_player_in_reach()) and chests.select_target() == beside, "both the chest and the shelter are in reach")
	await tap_key(KEY_E)
	check(state_of(arena, beside) == RewardChestModel.State.OPENED and int(shelter.offers_opened) == 0
		and int(arena.flow_state) == FLOW_PLAYING, "one E press opens only the chest (no shelter card in the same press)")
	await tap_key(KEY_E)
	check(int(arena.flow_state) == FLOW_ENCOUNTER and int(shelter.offers_opened) == 1,
		"the next press reaches the shelter: other interactables keep working")


# --------------------------------------------------------- real input, glyphs --

func _test_real_input_and_glyphs() -> void:
	var arena: Node = await new_arena()
	var chests = arena.reward_chests
	var base: Vector3 = arena.player.global_position
	var by_key := force_chest(arena, base + Vector3(1.5, 0.0, 0.0), CURE_ONLY, "input:key")
	await frames(2)
	var prompt: Sprite3D = chests.get_prompt()
	check(prompt.visible, "the world prompt shows on the target")
	var bar: Node = prompt.get_node("PromptViewport/PromptBar")
	check(bar.get_verb_labels().size() == 1 and bar.get_verb_labels()[0] == "Open", "the world verb is Open")
	var glyph: Control = bar.get_glyphs()[0]
	check(glyph.action == &"interact", "the glyph is bound to the real interact action")
	glyph.configure(&"interact", 1)
	gi.set_prompt_family(&"playstation")
	await frames(2)
	check(glyph.get_symbol() == "cross", "PlayStation shows the actual Cross glyph")
	gi.set_prompt_family(&"xbox")
	await frames(2)
	check(glyph.get_label_text() == "A", "Xbox shows A")
	gl.set_locale_now("de")
	await frames(2)
	check(bar.get_verb_labels()[0] == "Öffnen", "the verb follows the live locale")
	gl.set_locale_now("en")
	await frames(2)
	glyph = bar.get_glyphs()[0]
	glyph.configure(&"interact")
	gi._on_keyboard_mouse_activity()
	await frames(2)
	check(glyph.prompt.device == "keyboard", "keyboard activity shows the live key glyph")
	await tap_key(KEY_E)
	check(state_of(arena, by_key) == RewardChestModel.State.OPENED, "the E key (interact) opens the chest")
	arena.run_state.cures = 0
	var by_pad := force_chest(arena, base + Vector3(-1.5, 0.0, 0.0), CURE_ONLY, "input:pad")
	await frames(2)
	await tap_pad(JOY_BUTTON_A)
	check(state_of(arena, by_pad) == RewardChestModel.State.OPENED, "controller A / Cross (interact) opens the chest")
	check(bool(gi.set_binding(&"key", &"interact", {"type": "key", "physical": KEY_F})), "interact rebinds to F")
	arena.run_state.cures = 0
	var remapped := force_chest(arena, base + Vector3(0.0, 0.0, 1.5), CURE_ONLY, "input:remap")
	await frames(2)
	await tap_key(KEY_E)
	check(state_of(arena, remapped) == RewardChestModel.State.READY, "the old key no longer opens after remapping")
	await tap_key(KEY_F)
	check(state_of(arena, remapped) == RewardChestModel.State.OPENED, "the remapped key opens it")
	gi.reset_settings()
	await frames(2)


# ------------------------------------------------------- label / prompt layout --

func face_bounds(mesh: TriangleMesh) -> AABB:
	# Bounds of the actually generated quads (glyphs or sprite) in local space.
	if mesh == null:
		return AABB()
	var faces: PackedVector3Array = mesh.get_faces()
	if faces.is_empty():
		return AABB()
	var bounds := AABB(faces[0], Vector3.ZERO)
	for vertex in faces:
		bounds = bounds.expand(vertex)
	return bounds

func _test_label_layout() -> void:
	# Measures the actual shaped Label3D and the prompt billboard: both share
	# one anchor and face the camera, so their local AABBs live in the same
	# plane; the label must lie entirely above the prompt and stay on screen.
	var arena: Node = await new_arena()
	var chests = arena.reward_chests
	var base: Vector3 = arena.player.global_position
	var single := force_chest(arena, base + Vector3(1.5, 0.0, 0.0), CURE_ONLY, "layout:boss")
	var bundle := force_chest(arena, base + Vector3(-12.0, 0.0, 0.0),
		{"levels": 1, "cures": 1, "cure_slot": true, "cure_source": CureEconomyModel.SOURCE_CHALLENGE}, "layout:cistern")
	var prompt: Sprite3D = chests.get_prompt()
	var viewport: SubViewport = prompt.get_node("PromptViewport")
	var camera: Camera3D = arena.camera
	var screen: Rect2 = root.get_visible_rect()
	var cases := [[single, 2], [bundle, 4]]
	var heights := {}
	for entry: Array in cases:
		var id: int = entry[0]
		var lines: int = entry[1]
		arena.player.global_position = chests.get_chest_point(id) + Vector3(0.0, 0.0, 1.2)
		for locale in ["en", "de", "pl"]:
			gl.set_locale_now(locale)
			for family in [&"keyboard", &"playstation", &"xbox"]:
				await frames(2)
				var bar: Control = prompt.get_node("PromptViewport/PromptBar")
				var glyph: Control = bar.get_glyphs()[0]
				if family == &"keyboard":
					glyph.configure(&"interact")
					gi._on_keyboard_mouse_activity()
				else:
					glyph.configure(&"interact", 1)
					gi.set_prompt_family(family)
				await frames(3)
				var tag := "%s/%s/%d lines" % [locale, family, lines]
				var label := chests.get_chest_node(id).get_node("Hint") as Label3D
				check(chests.get_target_id() == id and prompt.visible and label.visible, "%s: label and prompt shown" % tag)
				check(label.text.split("\n").size() == lines, "%s: title + every content line rendered" % tag)
				check(label.global_position.is_equal_approx(prompt.global_position),
					"%s: label and prompt share one anchor" % tag)
				# Billboard AABBs are padded for every orientation, so measure
				# the generated quads in the shared (camera-facing) plane.
				var label_box: AABB = face_bounds(label.generate_triangle_mesh())
				var prompt_box: AABB = face_bounds(prompt.generate_triangle_mesh())
				check(label_box.size.y > 0.1 * float(lines) and prompt_box.size.y > 0.5, "%s: both were really shaped" % tag)
				if family == &"playstation":
					print("LAYOUT %s label_bottom=%.3f label_top=%.3f prompt_top=%.3f prompt_content=%s" % [tag,
						label_box.position.y, label_box.end.y, prompt_box.end.y, str(bar.get_combined_minimum_size())])
				check(label_box.position.y >= prompt_box.end.y,
					"%s: the label lies entirely above the prompt (%.3f >= %.3f)" % [tag, label_box.position.y, prompt_box.end.y])
				var content: Vector2 = bar.get_combined_minimum_size()
				check(content.x <= float(viewport.size.x) and content.y <= float(viewport.size.y),
					"%s: glyph and verb fit the prompt without clipping (%s)" % [tag, str(content)])
				var up: Vector3 = camera.global_basis.y
				var right: Vector3 = camera.global_basis.x
				var top := camera.unproject_position(label.global_position + up * label_box.end.y)
				var left := camera.unproject_position(label.global_position + up * label_box.end.y + right * label_box.position.x)
				var far_right := camera.unproject_position(label.global_position + up * label_box.end.y + right * label_box.end.x)
				check(screen.has_point(top) and screen.has_point(left) and screen.has_point(far_right),
					"%s: the whole label stays on screen" % tag)
				heights[lines] = label_box.size.y
	check(float(heights.get(4, 0.0)) > float(heights.get(2, 0.0)), "more content lines grow the label (upwards, away from the prompt)")
	gl.set_locale_now("en")
	gi.reset_settings()
	await frames(2)


# --------------------------------------------------- duplicates and deferral --

func _test_duplicates_and_deferred() -> void:
	var arena: Node = await new_arena()
	var chests = arena.reward_chests
	var base: Vector3 = arena.player.global_position
	var spec := {"key": "dup:one", "source": &"test", "origin": base + Vector3(3.0, 0.0, 0.0), "reward": CURE_ONLY.duplicate()}
	var id: int = chests.request_chest(spec)
	check(id > 0 and chests.request_chest(spec) == 0 and chests.request_chest(spec.duplicate(true)) == 0
		and chests.model.live_count() == 1, "a repeated completion never reserves a second chest")
	await physics(2)
	place_pending(arena)
	var point: Variant = chests.get_chest_point(id)
	if point is Vector3:
		arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 1.0)
	root.gui_release_focus()
	await frames(2)
	# Input spam: several presses within one frame.
	key_event(KEY_E, true)
	key_event(KEY_E, false)
	key_event(KEY_E, true)
	key_event(KEY_E, false)
	key_event(KEY_E, true)
	await frames(2)
	key_event(KEY_E, false)
	await frames(2)
	check(chests.opens == 1 and chests.model.opened_count == 1 and arena.run_state.cures == 1, "input spam opens and pays once")
	chests.try_open.call_deferred()
	chests._open.call_deferred(id)
	chests.try_open.call_deferred()
	await frames(3)
	check(chests.opens == 1 and arena.run_state.cures == 1 and chests.model.payout_count == 1
		and chests.open_refusals + chests.model.open_refusals >= 1, "deferred and stale opening calls pay nothing")
	var late := force_chest(arena, base + Vector3(-1.2, 0.0, 1.2), CURE_ONLY, "dup:late")
	arena.player.global_position = base
	arena.finish_run(false)
	await frames(3)
	check(int(arena.flow_state) == FLOW_RESULT and not chests.try_open() and state_of(arena, late) == RewardChestModel.State.READY,
		"a result freezes opening")
	check(chests.request_chest({"key": "dup:after-result", "origin": base, "reward": CURE_ONLY.duplicate()}) == 0,
		"a result accepts no reservation")
	check(not chests.get_prompt().visible, "no prompt under a result")


# ------------------------------------------------------- levels and Mastery --

func _test_levels_and_mastery() -> void:
	var arena: Node = await new_arena()
	var chests = arena.reward_chests
	var base: Vector3 = arena.player.global_position
	var level_before: int = arena.run_state.level
	force_chest(arena, base + Vector3(1.5, 0.0, 0.0), {"levels": 1}, "level:basic")
	check(chests.try_open(), "a level chest opens")
	check(arena.run_state.level == level_before + 1 and arena.run_state.pending_level_ups == 1,
		"exactly one bonus level and one queued choice")
	await frames(3)
	check(int(arena.flow_state) == FLOW_UPGRADE and arena.level_ups.current_offer.size() > 0,
		"the deferred upgrade modal opens after the effects")
	await resolve_modals(arena)
	var upgrades: UpgradeState = arena.player.upgrades
	for step in range(200):
		var finite: Array[StringName] = []
		for upgrade_id in upgrades.get_eligible_ids():
			if not upgrades.get_definition(upgrade_id).is_uncapped():
				finite.append(upgrade_id)
		if finite.is_empty():
			break
		arena.player.apply_upgrade(finite[0])
	check(upgrades.is_build_complete(), "five selected skills at MAX")
	var mastery_before := int(upgrades.ranks.get(&"dune_mastery", 0))
	# A chest owing two levels (as after a merge) next to a level already
	# queued by a kill in the same frame.
	var two := force_chest(arena, base + Vector3(-1.5, 0.0, 0.0), {"levels": 2}, "level:mastery")
	arena.run_state.grant_bonus_level()
	check(chests.try_open() and arena.run_state.pending_level_ups == 2, "the chest's level queues behind the pending one")
	check(state_of(arena, two) == RewardChestModel.State.READY and int(chests.model.reward_of(two).levels) == 1
		and arena.hud.get_toast_text().contains("Open it again"), "one bounded payout; the chest truthfully keeps the rest")
	for choice in range(2):
		await frames(3)
		check(int(arena.flow_state) == FLOW_UPGRADE and arena.level_ups.current_offer.has(&"dune_mastery"),
			"Dune Mastery is offered for queued bonus level %d" % (choice + 1))
		arena.level_ups.choose(&"dune_mastery")
	await frames(3)
	check(int(arena.flow_state) == FLOW_PLAYING and int(upgrades.ranks.get(&"dune_mastery", 0)) == mastery_before + 2
		and arena.run_state.pending_level_ups == 0, "both queued levels resolve into Mastery")
	chests.advance(CHEST.OPEN_SECONDS + 0.05)
	root.gui_release_focus()
	check(chests.try_open() and state_of(arena, two) == RewardChestModel.State.OPENED, "a second interaction pays the remaining level")
	await frames(3)
	check(int(arena.flow_state) == FLOW_UPGRADE and arena.level_ups.current_offer.has(&"dune_mastery"), "it is Mastery again")
	arena.level_ups.choose(&"dune_mastery")
	await frames(3)
	check(int(upgrades.ranks.get(&"dune_mastery", 0)) == mastery_before + 3, "all three levels became Mastery")


# -------------------------------------------------------------- Cure policy --

func _test_cure_policy() -> void:
	var arena: Node = await new_arena()
	var chests = arena.reward_chests
	var base: Vector3 = arena.player.global_position
	force_chest(arena, base + Vector3(1.5, 0.0, 0.0), CURE_ONLY, "cure:stored")
	check(chests.try_open() and arena.run_state.cures == 1, "healthy with room: the Cure is stored")
	chests.advance(1.0)
	var pickups_before: int = arena.cures.live_pickups().size()
	force_chest(arena, base + Vector3(-1.5, 0.0, 0.0), CURE_ONLY, "cure:full")
	check(arena.run_state.cures == arena.run_state.get_capacity(), "the pouch is full and the player is healthy")
	check(chests.try_open(), "a chest still opens with a full pouch")
	var toast: String = arena.hud.get_toast_text()
	check(arena.run_state.cures == 1 and arena.run_state.get_capacity() == 1, "no permanent capacity and no extra carried Cure")
	check(arena.cures.live_pickups().size() == pickups_before + 1, "exactly one Cure is left on the ground (existing full-pouch policy)")
	check(toast.contains("Cure pouch full (1/1)") and not toast.contains("stored"), "the toast says full explicitly")
	check(not chests.try_open() and arena.cures.live_pickups().size() == pickups_before + 1, "nothing is paid twice")
	chests.advance(1.0)
	for pickup in arena.cures.live_pickups():
		pickup.consume()
	await frames(2)
	arena.run_state.cures = 0
	arena.run_state.immunity_remaining = 0.0
	check(arena.run_state.register_hit() == RunState.HIT_INFECTED, "the player is infected")
	var healed_before := int(arena.cures.economy.picked_up[CureEconomyModel.SOURCE_INSIGHT].healed)
	force_chest(arena, base + Vector3(0.0, 0.0, 1.5), {"levels": 1, "cures": 1, "cure_source": CureEconomyModel.SOURCE_INSIGHT}, "cure:infected")
	check(chests.try_open(), "an infected player opens a chest")
	check(not arena.run_state.is_infected() and arena.run_state.cures == 0, "infected: the Cure heals at once instead of being stored")
	check(int(arena.cures.economy.picked_up[CureEconomyModel.SOURCE_INSIGHT].healed) == healed_before + 1, "telemetry records one healed reward Cure")
	check(arena.hud.get_toast_text().contains("cleansed") and arena.hud.get_toast_text().contains("Bonus level gained"),
		"the toast names the heal and the level")
	await frames(3)
	check(int(arena.flow_state) == FLOW_MUTATION, "the existing identity choice opens first after a heal")
	arena.mutation.choose(arena.mutation.OFFER_TOKEN, MutationState.HUMAN)
	await frames(3)
	check(int(arena.flow_state) == FLOW_UPGRADE and arena.run_state.pending_level_ups == 1, "the queued bonus level follows")
	await resolve_modals(arena)
	check(int(arena.flow_state) == FLOW_PLAYING and arena.run_state.pending_level_ups == 0, "every queued choice resolved")


# ---------------------------------------------------------------- placement --

func _test_placement() -> void:
	var arena: Node = await new_arena()
	var chests = arena.reward_chests
	var feet: Vector3 = arena.player.global_position
	# A solid world block (layer 1, like a cactus) around the player.
	var block := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(8.0, 2.0, 8.0)
	shape.shape = box
	block.add_child(shape)
	arena.add_child(block)
	block.global_position = Vector3(feet.x, 1.2, feet.z)
	await physics(3)
	var id: int = chests.request_chest({"key": "place:obstacle", "origin": feet, "reward": CURE_ONLY.duplicate()})
	place_pending(arena)
	var point: Variant = chests.get_chest_point(id)
	check(point is Vector3, "a chest is placed around an obstacle")
	if point is Vector3:
		var ex := maxf(absf((point as Vector3).x - feet.x) - 4.0, 0.0)
		var ez := maxf(absf((point as Vector3).z - feet.z) - 4.0, 0.0)
		check(Vector2(ex, ez).length() >= CHEST.PROBE_RADIUS - 0.05,
			"never inside or touching a world obstacle (%.2f m clear)" % Vector2(ex, ez).length())
		check(absf((point as Vector3).y - feet.y) <= CHEST.MAX_FLOOR_STEP, "grounded at the player's floor height")
		check(not bool(chests.model.get_record(id).relaxed), "found by the preferred search")
		check(chests.is_safe_point(point), "the placed chest passes every hard safety rule")
	block.queue_free()
	await physics(2)
	# Coordinator reproducer: the cosmetic reservations exhaust every
	# preferred candidate AND a solid box stands exactly on the spot the old
	# unsafe fallback used. The chest must still end up safe.
	var crowd: Array = []
	for x in range(-9, 10):
		for z in range(-9, 10):
			crowd.append(feet + Vector3(float(x) * 1.5, 0.0, float(z) * 1.5))
	chests.reserved_points_provider = func() -> Array: return crowd
	var old_spot: Vector3 = arena.areas.find_safe_point_near(feet, 2.0, 2.0)
	var post := solid_box(arena, old_spot + Vector3(0.0, 1.5, 0.0), Vector3(1.8, 3.0, 1.8))
	await physics(3)
	var blocked: int = chests.request_chest({"key": "place:fallback", "origin": feet + Vector3(3.0, 0.0, 0.0),
		"reward": CURE_ONLY.duplicate()})
	var samples_before: int = chests.placement_samples
	var per_frame_ok := true
	for frame in range(CHEST.MAX_PLACEMENT_FRAMES + CHEST.RELAXED_FRAMES):
		var frame_samples: int = chests.placement_samples
		chests.advance(0.016)
		per_frame_ok = per_frame_ok and chests.placement_samples - frame_samples <= CHEST.SAMPLES_PER_FRAME
		if state_of(arena, blocked) == RewardChestModel.State.READY:
			break
	var record: Dictionary = chests.model.get_record(blocked)
	check(per_frame_ok, "never more than SAMPLES_PER_FRAME candidates in one frame")
	check(int(record.state) == RewardChestModel.State.READY and bool(record.relaxed),
		"cosmetic spacing is relaxed only after the preferred search failed")
	check(chests.is_safe_point(record.point) and flat(record.point, old_spot) > 0.9 + CHEST.PROBE_RADIUS - 0.05,
		"the relaxed chest is grounded, obstacle-free and not inside the box (%s)" % str(record.point))
	check(flat(record.point, feet) >= CHEST.PLAYER_CLEARANCE, "and never on the player")
	post.queue_free()
	# Fully obstructed: three rewards stay RESERVED (bounded retries with a
	# wait), nothing is placed unsafely; removing the obstacle places all.
	var cage := solid_box(arena, feet + Vector3(0.0, 1.7, 0.0), Vector3(22.0, 3.0, 22.0))
	await physics(3)
	paused = true
	var caged: Array[int] = []
	for index in range(3):
		caged.append(chests.request_chest({"key": "place:caged%d" % index, "origin": feet + Vector3(-3.0, 0.0, 0.0),
			"reward": CURE_ONLY.duplicate()}))
	samples_before = chests.placement_samples
	var deferrals_before: int = chests.placement_deferrals
	per_frame_ok = true
	var max_frame := 0
	for frame in range(90):
		var frame_samples: int = chests.placement_samples
		chests.advance(0.016)
		max_frame = maxi(max_frame, chests.placement_samples - frame_samples)
	var all_pending := true
	var all_tried := true
	for caged_id in caged:
		all_pending = all_pending and state_of(arena, caged_id) == RewardChestModel.State.PENDING
		all_tried = all_tried and int(chests.model.get_record(caged_id).cycles) >= 1
	check(all_pending and chests.unopened_in_current_area() >= 3, "no safe spot: every reward stays reserved and counted")
	check(all_tried, "pending chests take turns (no head-of-line starvation)")
	check(max_frame <= CHEST.SAMPLES_PER_FRAME and chests.placement_deferrals > deferrals_before,
		"retries are bounded per frame and wait between cycles")
	var cycle_samples: int = CHEST.PLACEMENT_RADII.size() * CHEST.PLACEMENT_ANGLES + CHEST.RELAXED_RADII.size() * CHEST.PLACEMENT_ANGLES
	check(chests.placement_samples - samples_before <= caged.size() * 2 * cycle_samples,
		"1.44 s blocked costs at most two cycles per chest, no hot scanning (%d samples)" % (chests.placement_samples - samples_before))
	paused = false
	cage.queue_free()
	await physics(3)
	paused = true
	chests.reserved_points_provider = func() -> Array: return []
	var placed_before: int = chests.placements
	chests.advance(CHEST.RETRY_SECONDS + 0.1)
	check(chests.placements <= placed_before + 1, "at most one chest is placed per frame")
	for frame in range(30):
		chests.advance(0.016)
	var spots: Array = []
	var safe := true
	for caged_id in caged:
		safe = safe and state_of(arena, caged_id) == RewardChestModel.State.READY and chests.is_safe_point(chests.get_chest_point(caged_id))
		spots.append(chests.get_chest_point(caged_id))
	var separated := spots.size() == 3
	for a in range(spots.size()):
		for b in range(a + 1, spots.size()):
			separated = separated and spots[a] is Vector3 and spots[b] is Vector3 \
				and flat(spots[a], spots[b]) >= CHEST.CHEST_SEPARATION - 0.01
	check(safe and separated, "after the obstacle is removed every reward is placed safely and apart")
	paused = false
	# Portal-adjacent player: no spot within reach of the portal ring; moving
	# away places it.
	arena.areas.debug_discover_now()
	arena.areas.advance(0.0001)
	var portal: Variant = arena.areas.get_portal_point()
	check(portal is Vector3, "a real surface portal exists")
	if portal is Vector3:
		paused = true
		chests.reserved_points_provider = func() -> Array: return crowd
		arena.player.global_position = (portal as Vector3) + Vector3(0.0, feet.y - (portal as Vector3).y, 0.0)
		var at_portal: int = chests.request_chest({"key": "place:portal", "origin": arena.player.global_position,
			"reward": CURE_ONLY.duplicate()})
		for frame in range(CHEST.MAX_PLACEMENT_FRAMES + CHEST.RELAXED_FRAMES + 2):
			chests.advance(0.016)
		check(state_of(arena, at_portal) == RewardChestModel.State.PENDING,
			"standing in the portal: no spot outside its reach nearby, the reward waits")
		arena.player.global_position += Vector3(9.0, 0.0, 0.0)
		chests.advance(CHEST.RETRY_SECONDS + 0.1)
		for frame in range(CHEST.MAX_PLACEMENT_FRAMES + CHEST.RELAXED_FRAMES + 2):
			chests.advance(0.016)
		var placed: Variant = chests.get_chest_point(at_portal)
		check(placed is Vector3 and chests.is_safe_point(placed)
			and flat(placed, portal) >= arena.areas.model.rules.portal_radius + CHEST.INTERACT_RANGE,
			"after moving away it is placed outside the portal's reach")
		paused = false
	# Missing floor: far from the laid-out desert tiles nothing is grounded;
	# once the ground follows the player the reward is placed.
	paused = true
	var far := feet + Vector3(4000.0, 0.0, 0.0)
	arena.player.global_position = far
	var floating: int = chests.request_chest({"key": "place:no-floor", "origin": far, "reward": CURE_ONLY.duplicate()})
	for frame in range(CHEST.MAX_PLACEMENT_FRAMES + CHEST.RELAXED_FRAMES + 2):
		chests.advance(0.016)
	check(state_of(arena, floating) == RewardChestModel.State.PENDING and chests._grounded(far + Vector3(3.0, 0.0, 0.0)) == null,
		"without floor nothing is placed (the reward waits)")
	paused = false
	await physics(4)
	paused = true
	chests.advance(CHEST.RETRY_SECONDS + 0.1)
	for frame in range(CHEST.MAX_PLACEMENT_FRAMES + CHEST.RELAXED_FRAMES + 2):
		chests.advance(0.016)
	var grounded: Variant = chests.get_chest_point(floating)
	check(grounded is Vector3 and chests.is_safe_point(grounded), "once the floor exists it is placed on it")
	paused = false
	arena.player.global_position = feet
	chests.reserved_points_provider = arena._reserved_points


func solid_box(arena: Node, center: Vector3, size: Vector3) -> StaticBody3D:
	# A world-layer-1 obstacle (like a cactus or a wall).
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	arena.add_child(body)
	body.global_position = center
	return body


# ---------------------------------------------------------- overflow drain --

func owed_cures(arena: Node) -> int:
	return int(arena.reward_chests.model.owed_totals().cures)


func paid_cures(arena: Node) -> int:
	var spawned: Dictionary = arena.cures.economy.spawned
	return int(spawned[CureEconomyModel.SOURCE_BOSS]) + int(spawned[CureEconomyModel.SOURCE_INSIGHT])


func _test_overflow_drain() -> void:
	var arena: Node = await new_arena()
	var chests = arena.reward_chests
	arena.run_state.immunity_remaining = 9999.0
	var base: Vector3 = arena.player.global_position
	var ids: Array[int] = []
	for index in range(24):
		ids.append(chests.request_chest({"key": "boss:drain%d" % index, "source": &"scheduled_boss",
			"origin": base + Vector3(3.0, 0.0, 0.0), "reward": {"cures": 1, "cure_source": CureEconomyModel.SOURCE_BOSS}}))
	var saint: int = chests.request_chest({"key": "insight.drain.victory", "source": &"optional_boss",
		"origin": base + Vector3(3.0, 0.0, 0.0), "reward": {"levels": 1, "cures": 1, "cure_source": CureEconomyModel.SOURCE_INSIGHT}})
	var accepted := saint > 0
	for id in ids:
		accepted = accepted and id > 0
	check(accepted and owed_cures(arena) == 25 and int(chests.model.owed_totals().levels) == 1
		and chests.model.live_count() == RewardChestModel.MAX_LIVE_PER_AREA, "24 boss Cures + a Saint bundle: all accepted and owed by 12 chests")
	await physics(2)
	for frame in range(80):
		if chests.reserved_points().size() >= RewardChestModel.MAX_LIVE_PER_AREA:
			break
		chests.advance(0.016)
	check(int(chests.snapshot().nodes) == RewardChestModel.MAX_LIVE_PER_AREA, "the overflow adds no node (12 chests)")
	var oldest := ids[0]
	var point: Variant = chests.get_chest_point(oldest)
	check(point is Vector3, "the merged chest is placed")
	if not (point is Vector3):
		return
	var conserved := true
	var bounded := true
	var spam_refused := true
	var opens := 0
	var checked_modal := false
	for step in range(40):
		if int(chests.model.reward_of(oldest).get("cures", 0)) <= 2:
			break
		await resolve_modals(arena)
		chests.advance(CHEST.OPEN_SECONDS + 0.05)
		arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 0.3)
		root.gui_release_focus()
		var paid_before := paid_cures(arena)
		var level_before: int = arena.run_state.level
		if not chests.try_open():
			break
		opens += 1
		bounded = bounded and paid_cures(arena) - paid_before <= 1 and arena.run_state.level - level_before <= 1
		# The same chest cannot pay twice in a row: it is not the target while
		# it pulses and a direct duplicate call is refused. (Another press
		# would legitimately open a DIFFERENT chest in reach.)
		var owed_here := int(chests.model.reward_of(oldest).cures)
		spam_refused = spam_refused and chests.select_target() != oldest and not chests._open(oldest) \
			and int(chests.model.reward_of(oldest).cures) == owed_here
		conserved = conserved and paid_cures(arena) + owed_cures(arena) == 25
		if not checked_modal and int(arena.flow_state) == FLOW_UPGRADE:
			checked_modal = true
			var owed_now := owed_cures(arena)
			check(not chests.try_open() and owed_cures(arena) == owed_now, "an open upgrade choice neither pays nor drops owed Cures")
	check(opens == 12 and checked_modal, "the merged chest is drained by separate interactions (%d)" % opens)
	check(bounded, "each interaction pays at most one Cure and one level")
	check(spam_refused, "a repeated or same-frame opening never drains a second payout")
	check(conserved, "paid + still owed always equals the 25 accepted Cures")
	var spawned: Dictionary = arena.cures.economy.spawned
	var remaining: Dictionary = chests.model.reward_of(oldest).cure_sources
	check(int(spawned[CureEconomyModel.SOURCE_BOSS]) == 12 and int(spawned[CureEconomyModel.SOURCE_INSIGHT]) == 0
		and int(remaining.get(CureEconomyModel.SOURCE_BOSS, 0)) == 1 and int(remaining.get(CureEconomyModel.SOURCE_INSIGHT, 0)) == 1
		and arena.run_state.level == 2, "per-source telemetry: boss Cures first, the Saint's Cure is still owed under its tag")
	var others := true
	for index in range(1, ids.size()):
		if ids[index] != oldest and chests.model.get_record(ids[index]).has("reward"):
			others = others and int(chests.model.reward_of(ids[index]).cures) == 1
	check(others, "the other chests still owe exactly their own Cure")
	await resolve_modals(arena)
	var owed_before := owed_cures(arena)
	arena.finish_run(false)
	await frames(3)
	check(not chests.try_open() and owed_cures(arena) == owed_before and paid_cures(arena) + owed_before == 25,
		"a result neither pays nor discards the owed remainder")


# ------------------------------------------------------------------- freeze --

func _test_freeze() -> void:
	var arena: Node = await new_arena()
	var chests = arena.reward_chests
	var base: Vector3 = arena.player.global_position
	var id: int = chests.request_chest({"key": "freeze:one", "origin": base + Vector3(3.0, 0.0, 0.0), "reward": CURE_ONLY.duplicate()})
	arena.toggle_pause()
	check(int(arena.flow_state) == FLOW_PAUSED, "the run is paused")
	arena.advance_frame(1.0)
	chests.advance(1.0)
	check(state_of(arena, id) == RewardChestModel.State.PENDING, "pause freezes placement")
	arena.toggle_pause()
	await frames(2)
	place_pending(arena)
	var point: Variant = chests.get_chest_point(id)
	if point is Vector3:
		arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 1.0)
	arena.toggle_pause()
	check(not chests.try_open() and state_of(arena, id) == RewardChestModel.State.READY, "a paused run cannot open a chest")
	arena.toggle_pause()
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	check(int(arena.flow_state) == FLOW_UPGRADE and not chests.try_open(), "an open upgrade choice blocks opening")
	await resolve_modals(arena)
	root.gui_release_focus()
	check(chests.try_open(), "opens again once playing")
	var node: Node3D = chests.get_chest_node(id)
	var body := node.get_node("Model") as Node3D
	chests.advance(0.2)
	var mid_scale: Vector3 = body.scale
	arena.toggle_pause()
	chests.advance(1.0)
	arena.advance_frame(1.0)
	check(is_instance_valid(node) and body.scale == mid_scale and chests.get_chest_node(id) == node, "pause freezes the open animation")
	arena.toggle_pause()
	chests.advance(1.0)
	check(chests.get_chest_node(id) == null and chests.model.get_record(id).is_empty(), "the animation finishes once playing")


# ------------------------------------------------------- Insight preserved --

func _test_insight_preserved() -> void:
	var arena: Node = await new_arena()
	var chests = arena.reward_chests
	var base: Vector3 = arena.player.global_position
	arena.run_state.insight.set_rank(2)
	var field = arena.discovery.field
	field.ensure_sites()
	await frames(2)
	check(field.sites.has(&"memory_cache"), "the Memory Cache is still built at Insight 2")
	if not field.sites.has(&"memory_cache"):
		return
	var cache: Node3D = field.sites[&"memory_cache"]
	var cache_sizes: Array = []
	for child in cache.get_children():
		if child is MeshInstance3D and (child as MeshInstance3D).mesh is BoxMesh:
			cache_sizes.append(((child as MeshInstance3D).mesh as BoxMesh).size)
	var model_sizes: Array = []
	for part: Array in FIELD.CACHE_MODEL:
		model_sizes.append(part[0])
	check(cache_sizes == model_sizes and model_sizes == [Vector3(0.85, 0.55, 0.55), Vector3(0.9, 0.08, 0.08)],
		"the Memory Cache keeps its exact placeholder geometry")
	var first := force_chest(arena, base + Vector3(1.5, 0.0, 0.0), CURE_ONLY, "insight:model-a")
	var second := force_chest(arena, base + Vector3(-1.5, 0.0, 0.0), CURE_ONLY, "insight:model-b")
	var parts_a: Array = chests.get_chest_node(first).get_node("Model").get_children()
	var parts_b: Array = chests.get_chest_node(second).get_node("Model").get_children()
	var chest_sizes: Array = []
	for part in parts_a:
		chest_sizes.append(((part as MeshInstance3D).mesh as BoxMesh).size)
	check(chest_sizes == model_sizes, "reward chests reuse the same placeholder model")
	var shared := parts_a.size() == parts_b.size()
	for index in range(mini(parts_a.size(), parts_b.size())):
		shared = shared and (parts_a[index] as MeshInstance3D).mesh == (parts_b[index] as MeshInstance3D).mesh \
			and (parts_a[index] as MeshInstance3D).material_override == (parts_b[index] as MeshInstance3D).material_override
	check(shared, "chests share immutable meshes and materials")
	var point: Variant = field.get_point(&"memory_cache")
	arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 1.2)
	root.gui_release_focus()
	await frames(2)
	check(chests.select_target() == 0, "no chest near the cache")
	await tap_key(KEY_E)
	check(int(arena.flow_state) == FLOW_DISCOVERY, "E near the Memory Cache still opens its own card")
	var xp_before: int = arena.run_state.total_xp
	arena.discovery.choose(arena.discovery.model.token, InsightDiscoveryModel.ACCEPT)
	await frames(2)
	check(arena.run_state.total_xp > xp_before and chests.opens == 0, "the Memory Cache still pays its XP; no chest was opened")
	await resolve_modals(arena)


# -------------------------------------------------- scheduled boss migration --

func _test_scheduled_boss_migration() -> void:
	var arena: Node = await new_arena()
	var chests = arena.reward_chests
	# Keep the player healthy so the Cure outcome is deterministic (stored).
	arena.run_state.immunity_remaining = 9999.0
	var boss := await spawn_scheduled_boss(arena)
	check(boss != null and boss.can_take_damage(), "a real scheduled boss is fighting")
	if boss == null:
		return
	var kill_xp: int = boss.get_xp_reward()
	var xp_before: int = arena.run_state.total_xp
	var dropped_before: int = arena.shards.model.dropped_total
	var death: Vector3 = boss.global_position
	var pickups_before: int = arena.cures.live_pickups().size()
	boss.take_hit(float(boss.health) + 1.0)
	check(boss.is_dead and arena.boss_kills == 1 and arena.bosses.bosses_defeated == 1, "the genuine defeat is counted at once")
	# Mutation Shards patch (intentional): the kill XP is decided at the defeat
	# but dropped as the boss's shard at its death position; it is paid when
	# the player collects it, not inside the kill.
	var boss_shard: Dictionary = {}
	for record: Dictionary in arena.shards.model.records():
		if Vector2(record.pos.x - death.x, record.pos.z - death.z).length() < 0.01:
			boss_shard = record
	check(kill_xp > 0 and arena.run_state.total_xp == xp_before and arena.shards.model.dropped_total - dropped_before == kill_xp
		and not boss_shard.is_empty() and int(boss_shard.xp) >= kill_xp, "the kill XP is dropped at the defeat as the boss's shard (not paid yet)")
	check(gp.is_achievement_earned(&"abomination_slain"), "the scheduled-boss achievement fact is immediate")
	check(arena.cures.live_pickups().size() == pickups_before and int(arena.cures.economy.spawned[CureEconomyModel.SOURCE_BOSS]) == 0,
		"the boss Cure is no longer dropped on the ground")
	check(chests.model.live_count() == 1 and String(chests.model.records()[0].key) == "boss:%d" % boss.get_instance_id(),
		"exactly one reward chest is reserved for the defeat")
	check(arena.hud.get_toast_text().contains("A reward chest appeared"), "the defeat toast names the chest")
	arena.on_enemy_defeated(boss)
	arena.on_enemy_defeated.call_deferred(boss)
	await frames(1)
	check(arena.boss_kills == 1 and chests.model.live_count() == 1, "replayed and deferred defeat callbacks reserve nothing more")
	check(arena.shards.model.dropped_total - dropped_before == kill_xp, "replayed and deferred defeat callbacks drop no second shard")
	check(chests.request_chest({"key": "boss:%d" % boss.get_instance_id(), "origin": boss.global_position,
		"reward": CURE_ONLY.duplicate()}) == 0, "the defeat's reservation key is spent")
	await resolve_modals(arena)
	await physics(2)
	place_pending(arena)
	var points: Array = chests.reserved_points()
	check(points.size() == 1, "the boss chest is placed")
	if points.size() == 1:
		arena.player.global_position = points[0] + Vector3(0.0, 0.0, 1.2)
	root.gui_release_focus()
	var cures_before: int = arena.run_state.cures
	check(chests.try_open() and arena.run_state.cures == cures_before + 1
		and int(arena.cures.economy.spawned[CureEconomyModel.SOURCE_BOSS]) == 1, "opening pays exactly the migrated boss Cure")
	chests.advance(1.0)
	await resolve_modals(arena)
	var second := await spawn_scheduled_boss(arena)
	check(second != null, "a second scheduled boss appears")
	if second != null:
		second.get_parent().remove_child(second)
		second.queue_free()
		await frames(2)
		arena.bosses.advance(0.01, arena.elapsed_time)
		check(arena.bosses.bosses_lost == 1 and arena.boss_kills == 1 and chests.model.reserved_count == 1
			and chests.model.live_count() == 0, "deleting/despawning a boss is not a defeat and reserves no chest")


# ------------------------------------------------------------------ Cistern --

func clear_cistern(arena: Node) -> Node:
	var trial: Node = arena.encounters[0]
	trial.wave_plan = [[{"id": "walker", "count": 1}]]
	arena.travel.debug_enabled = true
	check(bool(arena.travel.debug_travel_now(true)), "travel to the cistern starts")
	await frames(8)
	check(arena.get_area_id() == &"cistern", "the run arrived in the cistern")
	paused = true
	for step in range(240):
		if int(trial.phase) == TRIAL_COMPLETE:
			break
		if int(arena.flow_state) != FLOW_PLAYING:
			paused = false
			await resolve_modals(arena)
			paused = true
			continue
		arena.advance_frame(0.25)
		if int(trial.phase) == TRIAL_WAVE:
			for enemy in arena.enemies.get_children():
				if not enemy.is_dead:
					enemy.take_hit(float(enemy.health) + 1.0)
	paused = false
	return trial


func _test_cistern_open_and_return() -> void:
	var arena: Node = await new_arena()
	var chests = arena.reward_chests
	# A surface chest and the surface Insight sites before going down.
	arena.run_state.insight.set_rank(2)
	arena.discovery.field.ensure_sites()
	var base: Vector3 = arena.player.global_position
	# A surface chest owing two Cures (as after a merge), partly paid before
	# the trip: travel must neither pay nor drop its remainder.
	var surface_chest := force_chest(arena, base + Vector3(1.5, 0.0, 0.0), {"cures": 2, "cure_source": &"boss"},
		"cistern:surface-chest")
	arena.player.global_position = base
	root.gui_release_focus()
	check(chests.try_open() and int(chests.model.reward_of(surface_chest).cures) == 1
		and state_of(arena, surface_chest) == RewardChestModel.State.READY, "a partly paid chest keeps its remainder")
	chests.advance(CHEST.OPEN_SECONDS + 0.05)
	var surface_cures: int = arena.run_state.cures
	arena.run_state.immunity_remaining = 9999.0
	var trial := await clear_cistern(arena)
	check(not chests.get_chest_node(surface_chest).visible, "no surface chest ghost inside the cistern")
	check(not arena.discovery.field.sites.has(&"memory_cache") and not arena.discovery.field.sites.has(&"traces"),
		"no Memory Cache or footprint ghost inside the cistern")
	check(int(trial.phase) == TRIAL_COMPLETE and int(trial.reward_claims) == 1 and int(trial.reward_chest_id) > 0,
		"the verified clear reserved its chest once")
	check(arena.run_state.get_capacity() == 1, "nothing of the chest is paid at the clear")
	check(gp.is_achievement_earned(&"cistern_trial_cleared"), "the clear achievement fact is immediate")
	check(not trial.blocks_return() and arena.travel_block_reason() == &"", "the return unlocks immediately")
	check(arena.sealed_portal_caption() == "RETURN - REWARD CHEST UNOPENED", "the open return portal names the unopened chest")
	check(chests.unopened_in_current_area() == 1, "only the cistern chest counts here")
	await resolve_modals(arena)
	place_pending(arena)
	var point: Variant = chests.get_chest_point(int(trial.reward_chest_id))
	var portal: Variant = arena.areas.get_portal_point()
	check(point is Vector3 and AreaBounds.contains(arena.areas.get_bounds(), point, CHEST.WALL_MARGIN - 0.01),
		"the chest stands inside the cistern walls")
	if not (point is Vector3) or not (portal is Vector3):
		return
	check(flat(point, portal) >= arena.areas.model.rules.portal_radius + CHEST.INTERACT_RANGE,
		"no spot from which the chest opens lies inside the return portal ring")
	# The pressure keeps running with the chest unopened.
	paused = true
	for step in range(32):
		arena.advance_frame(0.25)
	check(int(trial.pressure_rounds) >= 1 and int(arena.director.max_enemies) == 30
		and int(arena.director.live_enemy_count()) <= 30, "the post-clear pressure refills to 30 as before")
	check(state_of(arena, int(trial.reward_chest_id)) == RewardChestModel.State.READY, "the chest stays available during the pressure")
	arena.player.global_position = (portal as Vector3) + Vector3(0.0, 0.0, 5.0)
	arena.advance_frame(0.016)
	check(chests.portal_hints == 1 and arena.hud.get_toast_text().contains("unopened reward chest"),
		"approaching the return shows one concise hint")
	arena.advance_frame(0.016)
	check(chests.portal_hints == 1, "one hint per approach")
	arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 1.2)
	arena.run_state.cures = 1
	paused = false
	root.gui_release_focus()
	var level_before: int = arena.run_state.level
	check(chests.try_open(), "the chest opens amid the pressure")
	check(arena.run_state.get_capacity() == 2 and arena.run_state.cures == 2,
		"the slot opens BEFORE the Cure, so a full 1/1 pouch stores it (2/2)")
	check(arena.run_state.level == level_before + 1, "one bonus level")
	check(arena.sealed_portal_caption() == "", "the caption clears once the chest is open")
	for enemy in arena.enemies.get_children():
		enemy.get_parent().remove_child(enemy)
		enemy.queue_free()
	await resolve_modals(arena)
	var cures_now: int = arena.run_state.cures
	check(bool(arena.travel.debug_travel_now(true)), "return to the surface")
	await frames(8)
	check(arena.get_area_id() == &"surface" and arena.run_state.get_capacity() == 2 and arena.run_state.cures == cures_now
		and chests.model.reserved_count == 2, "travel keeps the slot and pays nothing again")
	check(arena.areas.model.home_portal_retired, "the portal retires on the actual return")
	check(chests.get_chest_node(surface_chest).visible and chests.unopened_in_current_area() == 1
		and int(chests.model.reward_of(surface_chest).cures) == 1, "the surface chest is back with exactly its remainder")
	check(surface_cures == 1, "the first payout was stored before the trip")
	arena.player.global_position = chests.get_chest_point(surface_chest) + Vector3(0.0, 0.0, 0.3)
	root.gui_release_focus()
	check(chests.try_open() and state_of(arena, surface_chest) == RewardChestModel.State.OPENED,
		"the remainder is paid once after the round trip")
	check(int(arena.director.max_enemies) == DirectorRules.SHIPPED_MAX_LIVE_ENEMIES, "the shipped 240 cap is restored")
	arena.toggle_pause()
	arena.leave_paused_run(true)
	await frames(8)
	var restarted: Node = current_scene
	check(restarted != arena and restarted.run_state.get_capacity() == 1 and restarted.reward_chests.model.live_count() == 0
		and restarted.reward_chests.model.reserved_count == 0, "Restart resets the run-only slot and every chest")


func _test_cistern_leave_unopened() -> void:
	var arena: Node = await new_arena()
	var chests = arena.reward_chests
	var trial := await clear_cistern(arena)
	await resolve_modals(arena)
	place_pending(arena)
	var id := int(trial.reward_chest_id)
	check(state_of(arena, id) == RewardChestModel.State.READY, "the cistern chest is placed")
	var level: int = arena.run_state.level
	check(bool(arena.travel.debug_travel_now(true)), "the player may leave without opening it")
	await frames(8)
	check(arena.get_area_id() == &"surface" and arena.areas.model.home_portal_retired, "the actual return retires the portal")
	check(not chests.get_chest_node(id).visible and chests.select_target() == 0 and chests.unopened_in_current_area() == 0,
		"the cistern chest is hidden and not interactable on the surface")
	arena.player.global_position = chests.get_chest_point(id)
	check(chests.select_target() == 0 and not chests.try_open(), "even its coordinates open nothing from the surface")
	check(arena.run_state.get_capacity() == 1 and arena.run_state.level == level and state_of(arena, id) == RewardChestModel.State.READY,
		"leaving without opening pays nothing")
	arena.refresh_hud()
	check(not arena.hud.reward_label.visible and arena.sealed_portal_caption() == "", "no surface hint for a chest left below")


# ------------------------------------------------------------ Timed Survival --

func _test_timed_survival() -> void:
	var arena: Node = await new_arena(1, 0)
	paused = true
	for step in range(20):
		arena.advance_frame(1.0)
	paused = false
	check(arena.reward_chests.model.reserved_count == 0 and arena.reward_chests.unopened_in_current_area() == 0
		and not arena.hud.reward_label.visible,
		"Timed Survival reserves no chest in its first 20 s (its finale/obelisk chests: timed_survival_events.gd)")
