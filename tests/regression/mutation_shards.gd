extends SceneTree

# ---------------------------------------------------------------------------
# MUTATION SHARDS: enemy-kill XP is dropped as a collectible shard at the
# death position and paid only on collection. Headless; real arenas under all
# four persistence leases; the real input/locale/audio/progress files are
# compared by SHA-256 before and after.
#
#   model        merge radius, zero XP, non-finite points, tiers and the
#                procedural pixel art (shape/size per tier, crisp pixels, not
#                Cure green), proximity radius boundary, other-area frames,
#                bounded attraction, no double collection, multi-level drain,
#                MAX_XP_PER_GRANT chunking (250k and 1e12 XP), the defensive
#                drop bound, an expired run, per-area cap saturation with
#                exact aggregation, interrupted attraction, carry + sweep
#                bounded wherever the player is, the finale sweep with late
#                drops, the closed ledger
#   composition  controller under Controllers right after the cures, chests
#                stay last, wired once, one MultiMesh per tier + shadows,
#                nearest/alpha-scissor/unshaded, no lights, nothing under
#                Pickups
#   kills        death position (not the player), director-scaled and elite
#                XP, replayed/deferred callbacks, zero-XP kills, same-frame
#                kills, adjacent merges; distance cleanup, plain removal and
#                travel clean-up never drop or pay
#   pickup       radius, bounded attraction, exact XP, one coalesced sound,
#                multi-level queue into UPGRADE, chunked large values, a
#                reentrant changed handler, one drain budget per OUTER frame
#                with a listener re-entering advance() (total delta measured
#                after the frame), pause and upgrade freeze, locale/
#                prompt-family/resize switches, no collection after RESULT,
#                Restart clears everything, the chest's direct bonus level
#   travel       rejected travel and a failed load change nothing; a real
#                Cistern trial (genuine wave kills) and the one-way return:
#                the departed area's shards are carried during the fade
#                without any payment, then swept and paid; surface shards are
#                hidden underground and never relocated
#   finale       the genuine Timed finale kill secures at once without XP; the
#                boss reward and same-frame drops sweep, a late death drops
#                nothing, pause freezes the sweep, choices resolve before the
#                automatic finish, the chest still opens, the auto-finish
#                never drops in-flight XP, the finish hold skips only the
#                visual sweep (in-flight XP and queued choices preserved, no
#                second hold, no chest re-payment, one recorded win)
# Waits are fixed step counts; no wall-clock promise is made.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/mutation_shards.gd
# Prints "MUTATION SHARDS checks=N failures=M"; exits 1 on failure.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const WALKER := "res://data/enemies/walker.tres"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const MODE_ENDLESS := 0
const MODE_SURVIVAL := 1
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_UPGRADE := 2
const FLOW_RESULT := 3
const FLOW_AREA_TRAVEL := 6
const FLOW_MUTATION := 7
const FLOW_SECURED := 10
const TRIAL_WAVE := 2
const TRIAL_COMPLETE := 4
const STEP := 0.05
const HIGH_LEVEL := 5000

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var original_accumulated_input := true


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
	original_accumulated_input = Input.use_accumulated_input
	Input.use_accumulated_input = false
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var stamps := _file_stamps()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	gl.set_locale_now("en")
	_test_model_drops_and_art()
	_test_model_pickup()
	_test_model_drain_and_overflow()
	_test_model_saturation()
	_test_model_areas_and_sweeps()
	await _test_composition()
	await _test_kills_drop_at_death_position()
	await _test_retirement_never_rewards()
	await _test_pickup_and_freeze()
	await _test_large_values_and_reentrancy()
	await _test_reentrant_outer_frame_budget()
	await _test_result_restart_and_chest()
	await _test_travel_rejected_and_failed()
	await _test_cistern_one_way_return()
	await _test_finale_sweep_and_auto_finish()
	await _test_finale_auto_finish_waits_for_flight()
	await _test_finale_skip_keeps_xp()
	await _test_finale_skip_with_choices()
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
	var after := _file_stamps()
	for path: String in PERSISTED:
		check(String(after[path]) == String(stamps[path]), "real user file unchanged byte-for-byte: %s" % path)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	Input.use_accumulated_input = original_accumulated_input
	await create_timer(0.3, true, false, true).timeout
	print("MUTATION SHARDS checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)


# ------------------------------------------------------------------ helpers --

func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		if not FileAccess.file_exists(path):
			result[path] = "absent"
			continue
		var context := HashingContext.new()
		context.start(HashingContext.HASH_SHA256)
		context.update(FileAccess.get_file_as_bytes(path))
		result[path] = context.finish().hex_encode()
	return result


func new_arena(character: int = 0, mode: int = MODE_ENDLESS) -> Node:
	paused = false
	session.selected_character = character
	session.selected_mode = mode
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, 4242)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.run_state.immunity_remaining = 9999.0
	root.gui_release_focus()
	return arena


func to_title() -> void:
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func walker_at(arena: Node, point: Vector3, modifiers: Dictionary = {}) -> Node3D:
	var enemy: Node3D = arena.director.spawn_definition(load(WALKER) as EnemyDefinition, modifiers, point)
	if enemy != null:
		enemy.set_physics_process(false)
	return enemy


func emerge(enemy: Node) -> void:
	enemy.set_physics_process(false)
	for step in range(16):
		if bool(enemy.call("can_take_damage")):
			return
		enemy.call("_physics_process", 0.5)


func kill(enemy: Node) -> void:
	if not is_instance_valid(enemy) or bool(enemy.get("is_dead")):
		return
	emerge(enemy)
	enemy.call("take_hit", float(enemy.get("health")) + 1.0)


func steps(arena: Node, seconds: float, step: float = STEP) -> void:
	for index in range(roundi(seconds / step)):
		if int(arena.flow_state) != FLOW_PLAYING:
			return
		arena.advance_frame(step)


func pump(model: MutationShardModel, area: StringName, player: Vector3, seconds: float) -> int:
	var total := 0
	for index in range(roundi(seconds / STEP)):
		total += int(model.advance(STEP, player, area).xp)
	return total


func resolve_modals(arena: Node) -> void:
	for attempt in range(80):
		var state := int(arena.flow_state)
		if state == FLOW_PLAYING or state == FLOW_SECURED or state == FLOW_RESULT:
			return
		await frames(2)
		state = int(arena.flow_state)
		if state == FLOW_UPGRADE and not arena.level_ups.current_offer.is_empty():
			arena.level_ups.choose(arena.level_ups.current_offer[0])
		elif state == FLOW_MUTATION:
			arena.mutation.choose(arena.mutation.OFFER_TOKEN, MutationState.HUMAN)
	await frames(1)


func nearby_ground(arena: Node) -> int:
	# Current-area GROUND shards the NEXT collecting frame will activate (the
	# model's own horizontal PICKUP_RADIUS test around the player's feet).
	# Freshly dropped shards are GROUND until a PLAYING frame runs proximity
	# activation, so "nothing flies, nothing owed" alone is not settled yet.
	var model: MutationShardModel = arena.shards.model
	var feet: Vector3 = arena.player.global_position
	var radius_sq := MutationShardModel.PICKUP_RADIUS * MutationShardModel.PICKUP_RADIUS
	var count := 0
	for id: int in model.area_ids(arena.shards.area):
		var record := model.get_record(id)
		if record.is_empty() or int(record.state) != MutationShardModel.State.GROUND:
			continue
		var point: Vector3 = record.pos
		if Vector2(point.x - feet.x, point.z - feet.z).length_squared() <= radius_sq:
			count += 1
	return count


func collect_playing(arena: Node, max_frames: int = 200) -> int:
	# PLAYING frames (tree paused by the caller) until no shard flies, nothing
	# is owed AND no ground shard inside the pickup radius still awaits its
	# activation frame; queued choices are resolved through the real modal.
	# Distant shards never count, and max_frames bounds every case.
	var used := 0
	for attempt in range(max_frames):
		var state := int(arena.flow_state)
		if state == FLOW_PLAYING:
			if arena.shards.model.moving_count() == 0 and arena.shards.model.owed == 0 and nearby_ground(arena) == 0:
				return used
			arena.advance_frame(STEP)
			used += 1
		elif state == FLOW_UPGRADE or state == FLOW_MUTATION:
			await resolve_modals(arena)
			paused = true
		else:
			return used
	return used


func settle_secured(arena: Node, max_frames: int = 400) -> int:
	# SECURED frames until every shard was paid and every choice resolved.
	var used := 0
	for attempt in range(max_frames):
		var state := int(arena.flow_state)
		if state == FLOW_RESULT:
			return used
		if state == FLOW_SECURED:
			if arena.shards.is_settled() and int(arena.run_state.pending_level_ups) == 0 \
					and not bool(arena.mutation.has_pending_choice()):
				return used
			arena.advance_secured(STEP)
			used += 1
		else:
			await resolve_modals(arena)
			paused = true
	return used


func finale_boss(arena: Node) -> Node3D:
	# The REAL finale path (timer -> warning -> BossDirector spawn).
	arena.elapsed_time = 299.9
	arena.advance_frame(0.1)
	steps(arena, 3.5, 0.1)
	var boss: Node3D = arena.bosses.get_boss()
	if boss != null:
		emerge(boss)
	return boss


func key_event(physical: int, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = physical as Key
	event.keycode = physical as Key
	event.pressed = pressed
	Input.parse_input_event(event)


func counter(metric: StringName) -> int:
	return int(gp.get_profile().get_counter(metric))


func record_at(model: MutationShardModel, point: Vector3) -> Dictionary:
	for record: Dictionary in model.records():
		if flat(record.pos, point) < 0.01:
			return record
	return {}


func far_shards(arena: Node, count: int, xp: int) -> int:
	# Real genuine kills far from the player (never picked up by proximity).
	var start: Vector3 = arena.player.global_position
	var total := 0
	for index in range(count):
		var walker := walker_at(arena, start + Vector3(-30.0 + float(index % 10) * 3.0, 0.0, 18.0 + floorf(float(index) / 10.0) * 3.0),
			{"xp_reward": xp})
		if walker != null:
			kill(walker)
			total += xp
	return total


# -------------------------------------------------------------------- model --

func _test_model_drops_and_art() -> void:
	var model := MutationShardModel.new()
	check(model.drop(&"surface", Vector3.ZERO, 0) == 0 and model.drop(&"surface", Vector3.ZERO, -3) == 0
		and model.live_count() == 0 and model.dropped_total == 0, "zero or negative XP creates no shard")
	var first := model.drop(&"surface", Vector3.ZERO, 3)
	var merged := model.drop(&"surface", Vector3(1.1, 0.0, 0.0), 2)
	check(first > 0 and merged == first and model.live_count() == 1 and int(model.get_record(first).xp) == 5
		and model.merges == 1, "a drop within the merge radius adds its exact XP to the shard lying there")
	check(model.get_record(first).pos == Vector3.ZERO, "merging never moves the existing shard")
	var apart := model.drop(&"surface", Vector3(1.3, 0.0, 0.0), 4)
	check(apart > 0 and apart != first and model.live_count() == 2, "a drop beyond the merge radius is its own shard")
	var nearest := model.drop(&"surface", Vector3(1.0, 0.0, 0.0), 1)
	check(nearest == apart, "a drop between two shards merges into the nearest one")
	var underground := model.drop(&"cistern", Vector3(0.1, 0.0, 0.0), 7)
	check(underground > 0 and underground != first and model.area_count(&"cistern") == 1,
		"shards of different areas never merge")
	check(model.drop(&"surface", Vector3(INF, 0.0, 0.0), 5) == 0 and model.refused_drops == 1, "a non-finite point is refused")
	check(model.pending_xp() == 17 and model.dropped_total == 17 and model.is_conserved(), "the ledger holds exactly the dropped XP")
	# Tiers: value reads from shape and size.
	check(MutationShardModel.tier_of(1) == 0 and MutationShardModel.tier_of(3) == 0 and MutationShardModel.tier_of(4) == 1
		and MutationShardModel.tier_of(14) == 1 and MutationShardModel.tier_of(15) == 2 and MutationShardModel.tier_of(59) == 2
		and MutationShardModel.tier_of(60) == 3 and MutationShardModel.tier_of(1 << 40) == 3, "value tiers 1-3 / 4-14 / 15-59 / 60+")
	check(MutationShardArt.tier_count() == MutationShardModel.TIER_COUNT, "one silhouette per tier")
	var grows := true
	for tier in range(1, MutationShardArt.tier_count()):
		var smaller := MutationShardArt.world_size(tier - 1)
		var larger := MutationShardArt.world_size(tier)
		if larger.x <= smaller.x or larger.y <= smaller.y \
				or MutationShardArt.opaque_pixels(tier) <= MutationShardArt.opaque_pixels(tier - 1):
			grows = false
	check(grows, "higher tiers are larger silhouettes with more drawn pixels (shape and size, not colour alone)")
	var crisp := true
	var mostly_violet := true
	for tier in range(MutationShardArt.tier_count()):
		var texture := MutationShardArt.texture_for(tier)
		check(texture == MutationShardArt.texture_for(tier), "tier %d texture is built once and shared" % tier)
		var image := texture.get_image()
		var size := MutationShardArt.pixel_dimensions(tier)
		check(image.get_width() == size.x and image.get_height() == size.y, "tier %d texture is %dx%d art pixels" % [tier, size.x, size.y])
		var tier_green := 0
		for y in range(image.get_height()):
			for x in range(image.get_width()):
				var pixel := image.get_pixel(x, y)
				if pixel.a > 0.001 and pixel.a < 0.999:
					crisp = false
				if pixel.a > 0.5 and pixel.g > pixel.r and pixel.g > pixel.b:
					tier_green += 1
		if tier_green * 12 > MutationShardArt.opaque_pixels(tier):
			mostly_violet = false
	check(crisp, "art pixels are fully opaque or fully clear (crisp, nearest-filtered pixel art)")
	check(mostly_violet, "only a few vein pixels lean green: shards never read as Cure pickups")


func _test_model_pickup() -> void:
	var model := MutationShardModel.new()
	var id := model.drop(&"surface", Vector3(10.0, 0.0, 0.0), 6)
	model.advance(0.1, Vector3(10.0 + 1.8, 0.0, 0.0), &"surface")
	check(model.moving_count() == 0 and int(model.get_record(id).state) == MutationShardModel.State.GROUND,
		"1.8 m away: outside the 1.75 m pickup radius")
	var player := Vector3(10.0 + 1.7, 0.0, 0.0)
	model.advance(0.0, player, &"surface")
	check(model.moving_count() == 1 and int(model.get_record(id).state) == MutationShardModel.State.ATTRACT and model.owed == 0,
		"1.7 m away: the attraction starts, no XP yet")
	var t_before := float(model.get_record(id).t)
	var foreign := model.advance(0.1, player, &"cistern")
	check(int(foreign.count) == 0 and is_equal_approx(float(model.get_record(id).t), t_before),
		"a frame in another area neither moves nor collects it")
	var total := 0
	var used := 0
	for step in range(20):
		total += int(model.advance(STEP, player, &"surface").xp)
		used += 1
		if total > 0:
			break
	check(total == 6 and model.owed == 6 and model.live_count() == 0
		and used <= ceili(MutationShardModel.ATTRACT_SECONDS / STEP) + 1, "collected within the attraction time (%d steps)" % used)
	check(int(model.advance(STEP, player, &"surface").count) == 0 and model.collect_all() == 0 and model.owed == 6,
		"a collected shard can never be collected again")
	# A hitch never teleports: each huge step is capped at MAX_STEP, and the
	# bounded attraction still ends exactly once.
	var hitch := MutationShardModel.new()
	var hid := hitch.drop(&"surface", Vector3.ZERO, 2)
	hitch.advance(0.0, Vector3(1.0, 0.0, 0.0), &"surface")
	hitch.advance(10.0, Vector3(30.0, 0.0, 0.0), &"surface")
	var capped := not hitch.get_record(hid).is_empty() and is_equal_approx(float(hitch.get_record(hid).t), MutationShardModel.MAX_STEP)
	hitch.advance(10.0, Vector3(30.0, 0.0, 0.0), &"surface")
	hitch.advance(10.0, Vector3(30.0, 0.0, 0.0), &"surface")
	check(capped and hitch.get_record(hid).is_empty() and hitch.owed == 2 and hitch.collections == 1,
		"long frames are capped per step and finish the attraction exactly once")


func _test_model_drain_and_overflow() -> void:
	var state := RunState.new()
	var reference := RunState.new()
	var model := MutationShardModel.new()
	model.drop(&"surface", Vector3.ZERO, 97)
	model.collect_all()
	var paid := model.drain(state, 16)
	reference.add_xp(97)
	check(int(paid.granted) == 97 and state.level == reference.level and state.xp == reference.xp
		and state.pending_level_ups == reference.pending_level_ups and int(paid.levels) == reference.pending_level_ups
		and state.pending_level_ups >= 3, "one collection crossing several levels queues every level exactly once")
	var big_state := RunState.new()
	big_state.level = HIGH_LEVEL
	var big := MutationShardModel.new()
	big.drop(&"surface", Vector3.ZERO, 250000)
	big.collect_all()
	var first := big.drain(big_state, 16)
	check(int(first.granted) == 16 * RunState.MAX_XP_PER_GRANT and big.owed == 90000 and big_state.total_xp == 160000,
		"one drain step grants at most 16 chunks of MAX_XP_PER_GRANT")
	var second := big.drain(big_state, 16)
	check(int(second.granted) == 90000 and big.owed == 0 and big_state.total_xp == 250000 and big.is_conserved(),
		"the remainder follows next step: nothing above the per-grant cap is lost")
	check(int(big.drain(big_state, 16).granted) == 0 and big_state.total_xp == 250000, "an empty drain pays nothing")
	var huge_state := RunState.new()
	huge_state.level = 9000
	var huge := MutationShardModel.new()
	var amount := 1000000000000
	huge.drop(&"surface", Vector3.ZERO, amount)
	huge.collect_all()
	var exact_steps := true
	for step in range(5):
		var before := huge.owed
		var result := huge.drain(huge_state, 16)
		if int(result.granted) != 160000 or huge.owed != before - 160000:
			exact_steps = false
	check(exact_steps and huge.owed == amount - 800000 and huge_state.total_xp == 800000 and huge.is_conserved(),
		"a 1e12 XP record drains in bounded, exact steps (no overflow, nothing dropped)")
	var bounded := MutationShardModel.new()
	bounded.drop(&"surface", Vector3.ZERO, 1 << 50)
	check(bounded.pending_xp() == MutationShardModel.MAX_DROP_XP and bounded.is_conserved(),
		"one absurd drop is bounded by MAX_DROP_XP (documented defensive input bound)")
	var lost := RunState.new()
	lost.expired = true
	var lost_model := MutationShardModel.new()
	lost_model.drop(&"surface", Vector3.ZERO, 30)
	lost_model.collect_all()
	check(int(lost_model.drain(lost, 16).granted) == 0 and lost_model.owed == 30 and lost.total_xp == 0,
		"a lost run accepts nothing; the XP is never faked as paid")


func _test_model_saturation() -> void:
	var model := MutationShardModel.new()
	var cap := MutationShardModel.MAX_RECORDS_PER_AREA
	var expected := 0
	for index in range(400):
		var point := Vector3(float(index % 20) * 3.0, 0.0, floorf(float(index) / 20.0) * 3.0)
		model.drop(&"surface", point, 1 + index % 7)
		expected += 1 + index % 7
	check(model.area_count(&"surface") == cap and model.live_count() == cap and model.max_records_seen == cap,
		"records never exceed the per-area cap (%d)" % cap)
	check(model.aggregations == 400 - cap and model.pending_xp() == expected and model.area_xp(&"surface") == expected
		and model.is_conserved(), "every drop beyond the cap is aggregated exactly (nothing lost, nothing granted)")
	var oldest: int = model.area_ids(&"surface")[0]
	var before := int(model.get_record(oldest).xp)
	model.drop(&"surface", Vector3(500.0, 0.0, 500.0), 9)
	check(int(model.get_record(oldest).xp) == before + 9 and model.live_count() == cap,
		"a far drop at the cap joins the oldest shard of its area")
	check(model.drop(&"cistern", Vector3.ZERO, 2) > 0 and model.area_count(&"cistern") == 1, "the cap is per area")
	var moved := model.collect_all()
	check(moved == expected + 11 and model.live_count() == 0 and model.owed == expected + 11 and model.is_conserved(),
		"collecting everything moves the exact total once")


func _test_model_areas_and_sweeps() -> void:
	var model := MutationShardModel.new()
	var surface := model.drop(&"surface", Vector3.ZERO, 5)
	model.drop(&"cistern", Vector3(0.2, 0.0, 0.2), 8)
	var far := model.drop(&"cistern", Vector3(-6.0, 0.0, 3.0), 30)
	check(pump(model, &"cistern", Vector3.ZERO, 1.0) == 8 and not model.get_record(surface).is_empty()
		and not model.get_record(far).is_empty(), "a Cistern frame collects only the nearby Cistern shard")
	var flying := model.drop(&"cistern", Vector3(3.0, 0.0, 0.0), 4)
	model.advance(STEP, Vector3(3.5, 0.0, 0.0), &"cistern")
	check(int(model.get_record(flying).state) == MutationShardModel.State.ATTRACT, "an attraction is under way")
	check(model.settle_area_change(&"surface") == 1 and int(model.get_record(flying).state) == MutationShardModel.State.GROUND
		and model.get_record(flying).pos == Vector3(3.0, 0.0, 0.0), "travel interrupting an attraction leaves it on its ground point")
	var bounds := Rect2(-10.0, -10.0, 20.0, 20.0)
	var anchor := Vector3(9.0, 0.0, 9.0)
	var carried := model.carry_area(&"cistern", &"surface", anchor, bounds)
	check(carried == 2 and model.area_count(&"cistern") == 0 and model.area_count(&"surface") == 3,
		"carrying re-tags every shard of the departed area")
	var placed := true
	for id in [far, flying]:
		var record := model.get_record(id)
		var limit := MutationShardModel.CARRY_RING_MIN + MutationShardModel.CARRY_RING_STEP * float(MutationShardModel.CARRY_RINGS - 1)
		if int(record.state) != MutationShardModel.State.SWEEP or flat(record.pos, anchor) > limit + 0.01 \
				or not AreaBounds.contains(bounds, record.pos, MutationShardModel.CARRY_MARGIN - 0.01):
			placed = false
	check(placed, "carried shards wait on rings next to the arrival, inside the bounds, already sweeping")
	check(model.pending_xp() == 39 and model.is_conserved(), "carrying moves no XP")
	var player := Vector3(-40.0, 0.0, -40.0)
	var got := 0
	var used := 0
	while model.moving_count() > 0 and used < 100:
		got += int(model.advance(STEP, player, &"surface").xp)
		used += 1
	check(got == 34 and used <= ceili((MutationShardModel.SWEEP_SECONDS + MutationShardModel.MAX_SWEEP_STAGGER) / STEP) + 1,
		"the sweep completes in bounded model time wherever the player stands (%d steps)" % used)
	check(model.area_count(&"surface") == 1 and int(model.get_record(surface).state) == MutationShardModel.State.GROUND
		and model.get_record(surface).pos == Vector3.ZERO, "the destination's own shard is neither relocated nor swept")
	var finale := MutationShardModel.new()
	finale.drop(&"surface", Vector3(30.0, 0.0, 0.0), 40)
	finale.drop(&"cistern", Vector3(0.0, 0.0, 30.0), 3)
	check(finale.begin_sweep_all(&"surface", Vector3.ZERO) == 2 and finale.moving_count() == 2 and finale.area_count(&"cistern") == 0,
		"the finale sweeps every shard of every area")
	var late := finale.drop(&"surface", Vector3(-25.0, 0.0, 0.0), 6)
	check(int(finale.get_record(late).state) == MutationShardModel.State.SWEEP, "a same-frame drop after the finale sweeps at once")
	check(pump(finale, &"surface", Vector3(100.0, 0.0, 100.0), 2.0) == 49 and finale.live_count() == 0 and finale.owed == 49,
		"every finale shard is collected in bounded time")
	finale.close()
	check(finale.drop(&"surface", Vector3.ZERO, 5) == 0 and finale.refused_drops == 1
		and int(finale.advance(STEP, Vector3.ZERO, &"surface").count) == 0, "a closed ledger refuses drops and collects nothing")


# ------------------------------------------------------------ composition --

func _test_composition() -> void:
	var arena: Node = await new_arena()
	var controllers: Node = arena.get_node("Controllers")
	var shards: Node = arena.shards
	check(shards != null and shards.get_parent() == controllers and shards.get_index() == arena.cures.get_index() + 1,
		"the shard controller is composed under Controllers right after the cures")
	check(controllers.get_child(controllers.get_child_count() - 1) == arena.reward_chests,
		"the reward chests stay the last controller")
	check(shards.flow == arena.flow and shards.run_state == arena.run_state and shards.changed.get_connections().size() == 1,
		"wired once to the single RunFlow and RunState")
	var visual: Node3D = shards.get_visual_root()
	check(visual.get_child_count() == MutationShardArt.tier_count() + 1, "one MultiMesh per tier plus one shadow MultiMesh")
	var materials_ok := true
	for tier in range(MutationShardArt.tier_count()):
		var instance: MultiMeshInstance3D = visual.get_child(tier)
		var quad := instance.multimesh.mesh as QuadMesh
		var material: StandardMaterial3D = null
		if quad != null:
			material = quad.material as StandardMaterial3D
		if material == null or material.texture_filter != BaseMaterial3D.TEXTURE_FILTER_NEAREST \
				or material.transparency != BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR \
				or material.shading_mode != BaseMaterial3D.SHADING_MODE_UNSHADED \
				or instance.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF \
				or instance.multimesh.instance_count != MutationShardModel.MAX_RECORDS_PER_AREA:
			materials_ok = false
	check(materials_ok, "nearest-filtered, alpha-scissored, unshaded, shadowless, bounded instance pools")
	check(visual.find_children("*", "Light3D", true, false).is_empty() and visual.find_children("*", "Area3D", true, false).is_empty()
		and visual.find_children("*", "PhysicsBody3D", true, false).is_empty(), "no light, Area3D or physics body for shards")
	paused = true
	far_shards(arena, 4, 2)
	await frames(1)
	paused = true
	var cure_only := true
	for child in arena.pickups.get_children():
		if not child.has_method("is_touching"):
			cure_only = false
	check(cure_only and visual.get_child_count() == MutationShardArt.tier_count() + 1,
		"drops add no node: nothing under Pickups (the cures' container), no node per shard")
	check(int(shards.visible_count()) == shards.live_count() and int(shards.tier_instance_count(0)) == shards.live_count(),
		"every shard of the current area is drawn as one instance of its tier")
	await to_title()


# -------------------------------------------------------------------- kills --

func _test_kills_drop_at_death_position() -> void:
	var arena: Node = await new_arena()
	paused = true
	var model: MutationShardModel = arena.shards.model
	var start: Vector3 = arena.player.global_position
	var walker := walker_at(arena, start + Vector3(7.0, 0.0, -4.0), {"xp_reward": 3})
	var death: Vector3 = walker.global_position
	var xp: int = arena.run_state.total_xp
	var kills: int = arena.kill_count
	kill(walker)
	check(arena.kill_count == kills + 1 and arena.run_state.total_xp == xp and arena.progress_run.get_kills(&"walker") == 1,
		"the genuine kill and its tally count at once, but no XP is granted")
	check(model.live_count() == 1, "the kill dropped one shard")
	var record: Dictionary = model.records()[0] if model.live_count() == 1 else {}
	check(not record.is_empty() and int(record.xp) == 3 and flat(record.pos, death) < 0.01 and flat(record.pos, start) > 7.0
		and StringName(record.area) == &"surface", "it holds the director-scaled XP at the death position (not the player's), in this area")
	arena.on_enemy_defeated(walker)
	arena.on_enemy_defeated.call_deferred(walker)
	await frames(1)
	paused = true
	check(model.dropped_total == 3 and model.live_count() == 1 and arena.kill_count == kills + 1,
		"replayed and deferred defeat callbacks drop nothing more")
	var elite := walker_at(arena, start + Vector3(-9.0, 0.0, 6.0), {"elite": true, "xp_reward": 11})
	kill(elite)
	check(model.dropped_total == 14 and model.live_count() == 2, "an elite's scaled reward drops exactly")
	var free := walker_at(arena, start + Vector3(-9.0, 0.0, -9.0), {"xp_reward": 0})
	kill(free)
	check(arena.kill_count == kills + 3 and model.live_count() == 2 and model.dropped_total == 14,
		"a zero-XP kill counts but creates no shard")
	var group: Array[Node3D] = []
	for index in range(5):
		group.append(walker_at(arena, start + Vector3(12.0 + float(index) * 3.0, 0.0, 12.0), {"xp_reward": 2}))
	for member in group:
		kill(member)
	check(arena.kill_count == kills + 8 and model.dropped_total == 24 and model.live_count() == 7,
		"five deaths in one frame drop five exact shards")
	var left := walker_at(arena, start + Vector3(-15.0, 0.0, 15.0), {"xp_reward": 4})
	var right := walker_at(arena, start + Vector3(-14.4, 0.0, 15.0), {"xp_reward": 5})
	kill(left)
	kill(right)
	var pile := record_at(model, start + Vector3(-15.0, 0.0, 15.0))
	check(model.live_count() == 8 and not pile.is_empty() and int(pile.xp) == 9 and int(pile.drops) == 2
		and MutationShardModel.tier_of(int(pile.xp)) == 1, "neighbouring deaths merge into one larger shard with the exact sum")
	check(arena.run_state.total_xp == xp and model.is_conserved(), "nothing was paid by dropping")
	await to_title()


func _test_retirement_never_rewards() -> void:
	var arena: Node = await new_arena()
	paused = true
	var model: MutationShardModel = arena.shards.model
	var start: Vector3 = arena.player.global_position
	var kills: int = arena.kill_count
	var distant := walker_at(arena, start + Vector3(5.0, 0.0, 0.0))
	arena.player.global_position = start + Vector3(150.0, 0.0, 0.0)
	distant.call("_physics_process", 0.016)
	arena.player.global_position = start
	await frames(1)
	paused = true
	check(not is_instance_valid(distant) and model.dropped_total == 0 and arena.kill_count == kills,
		"distance cleanup drops no shard and grants nothing")
	var removed := walker_at(arena, start + Vector3(6.0, 0.0, 2.0))
	removed.get_parent().remove_child(removed)
	removed.queue_free()
	for index in range(4):
		walker_at(arena, start + Vector3(-6.0 - float(index) * 2.0, 0.0, 4.0))
	var cleared: Vector2i = arena.combat.clear_transient_actors(null)
	await frames(1)
	paused = true
	check(cleared.x >= 4 and model.dropped_total == 0 and model.live_count() == 0 and arena.kill_count == kills
		and arena.run_state.total_xp == 0, "cap-style removal and travel clean-up drop no shard and grant nothing")
	await to_title()


# ------------------------------------------------------------------- pickup --

func _test_pickup_and_freeze() -> void:
	var arena: Node = await new_arena()
	paused = true
	var model: MutationShardModel = arena.shards.model
	var player: Node3D = arena.player
	var start := player.global_position
	var walker := walker_at(arena, start + Vector3(5.0, 0.0, 0.0), {"xp_reward": 6})
	kill(walker)
	var shard_point: Vector3 = (model.records()[0] as Dictionary).pos
	steps(arena, 1.0)
	check(model.live_count() == 1 and arena.run_state.total_xp == 0, "5 m away nothing is pulled in")
	player.global_position = shard_point + Vector3(1.5, 0.0, 0.0)
	var sounds: int = arena.shards.sound_requests
	arena.advance_frame(STEP)
	check(model.moving_count() == 1 and arena.run_state.total_xp == 0, "inside the radius the shard flies, nothing paid yet")
	# Pause freezes the flight.
	arena.toggle_pause()
	paused = true
	var flight := float((model.records()[0] as Dictionary).t)
	arena.advance_frame(1.0)
	arena.shards.advance(1.0)
	check(int(arena.flow_state) == FLOW_PAUSED and is_equal_approx(float((model.records()[0] as Dictionary).t), flight)
		and arena.run_state.total_xp == 0, "pause freezes the attraction and the collection")
	arena.toggle_pause()
	paused = true
	var used := await collect_playing(arena)
	check(arena.run_state.total_xp == 6 and model.live_count() == 0 and model.owed == 0
		and used <= ceili(MutationShardModel.ATTRACT_SECONDS / STEP) + 1, "collected once with its exact XP (%d frames)" % used)
	check(int(arena.shards.sound_requests) == sounds + 1, "one pickup sound")
	# Five shards collected together: one coalesced sound request.
	var here := player.global_position
	for index in range(5):
		arena.shards.drop(here + Vector3(cos(float(index)) * 1.4, 0.0, sin(float(index)) * 1.4), 1)
	sounds = arena.shards.sound_requests
	await collect_playing(arena)
	check(arena.run_state.total_xp == 11 and int(arena.shards.sound_requests) == sounds + 1,
		"a crowd of pickups in one frame requests one sound")
	# An upgrade choice freezes everything.
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	check(int(arena.flow_state) == FLOW_UPGRADE, "an upgrade choice is open")
	arena.shards.drop(player.global_position + Vector3(0.5, 0.0, 0.0), 3)
	var xp: int = arena.run_state.total_xp
	arena.advance_frame(1.0)
	arena.shards.advance(1.0)
	check(arena.run_state.total_xp == xp and model.live_count() == 1 and model.moving_count() == 0,
		"no attraction and no XP accrual behind the modal")
	await resolve_modals(arena)
	paused = true
	await collect_playing(arena)
	check(arena.run_state.total_xp == xp + 3, "after the choice the shard is collected normally")
	# Multi-level collection queues every level and opens the real modal.
	var reference := RunState.new(arena.run_rules)
	reference.restore_snapshot(arena.run_state.to_snapshot())
	reference.add_xp(97)
	arena.shards.drop(player.global_position + Vector3(0.4, 0.0, 0.4), 97)
	for index in range(12):
		if int(arena.flow_state) != FLOW_PLAYING:
			break
		arena.advance_frame(STEP)
	check(int(arena.flow_state) == FLOW_UPGRADE and arena.run_state.level == reference.level
		and arena.run_state.pending_level_ups == reference.pending_level_ups and arena.run_state.xp == reference.xp,
		"one shard crossing several levels queues every level and opens the real modal")
	await resolve_modals(arena)
	paused = true
	check(int(arena.flow_state) == FLOW_PLAYING and arena.run_state.pending_level_ups == 0 and model.is_settled(),
		"the queued choices resolved through the automatic upgrade flow")
	# Locale, prompt family and window size never touch ownership or counts.
	far_shards(arena, 6, 3)
	var before: Dictionary = arena.shards.snapshot()
	gl.set_locale_now("de")
	gi.set_prompt_family(&"playstation")
	root.size = Vector2i(800, 600)
	await frames(2)
	paused = true
	var after: Dictionary = arena.shards.snapshot()
	check(int(after.records) == int(before.records) and int(after.pending_xp) == int(before.pending_xp)
		and int(after.dropped) == int(before.dropped) and String(after.area) == String(before.area),
		"language, prompt family and resize switches leave shards untouched")
	gl.set_locale_now("en")
	gi.reset_settings()
	root.size = Vector2i(1280, 720)
	await to_title()


func _test_large_values_and_reentrancy() -> void:
	var arena: Node = await new_arena()
	paused = true
	var model: MutationShardModel = arena.shards.model
	arena.run_state.level = HIGH_LEVEL
	var player: Node3D = arena.player
	arena.shards.drop(player.global_position + Vector3(0.5, 0.0, 0.0), 250000)
	var grants: Array[int] = []
	var reentrant := func() -> void:
		grants.append(arena.run_state.total_xp)
		# A listener reacting to the refresh re-enters the controller.
		arena.shards.advance(STEP)
		model.collect_all()
	arena.shards.changed.connect(reentrant)
	for index in range(12):
		arena.advance_frame(STEP)
		if model.is_settled():
			break
	arena.shards.changed.disconnect(reentrant)
	check(arena.run_state.total_xp == 250000 and model.is_settled() and model.granted_total == 250000 and model.is_conserved(),
		"250,000 XP is paid exactly once in MAX_XP_PER_GRANT chunks, also with a reentrant listener")
	check(grants.size() >= 2 and grants[0] <= 16 * RunState.MAX_XP_PER_GRANT,
		"the drain is bounded per frame (first frame paid %d)" % (grants[0] if not grants.is_empty() else -1))
	check(arena.run_state.pending_level_ups == 0 and int(arena.flow_state) == FLOW_PLAYING, "no level was invented")
	await to_title()


func _test_reentrant_outer_frame_budget() -> void:
	# Review finding: a `changed` listener calling shards.advance() must not
	# drain a second budget inside the SAME outer frame. Measured on the TOTAL
	# total_xp delta after one outer advance_frame, not the first notification.
	var arena: Node = await new_arena()
	paused = true
	var model: MutationShardModel = arena.shards.model
	# Runtime lookup on the live controller: naming the production class here would
	# compile its GameAudio autoload reference before the SceneTree entry creates autoloads.
	var budget := int(arena.shards.MAX_GRANTS_PER_STEP) * RunState.MAX_XP_PER_GRANT
	arena.run_state.level = HIGH_LEVEL
	arena.shards.drop(arena.player.global_position, 250000)
	model.collect_all()
	var callbacks := [0]
	var listener := func() -> void:
		callbacks[0] += 1
		arena.shards.advance(STEP)
	arena.shards.changed.connect(listener)
	var before: int = arena.run_state.total_xp
	var refused: int = arena.shards.reentry_refused
	arena.advance_frame(STEP)
	var first: int = arena.run_state.total_xp - before
	check(first <= budget and first == 160000 and model.owed == 90000 and model.is_conserved() and callbacks[0] == 1
		and int(arena.shards.reentry_refused) == refused + 1,
		"one outer frame pays at most one budget even with a re-entering listener (paid %d, %d callbacks)" % [first, callbacks[0]])
	check(int(arena.flow_state) == FLOW_PLAYING and arena.run_state.pending_level_ups == 0,
		"the refused re-entry opened no modal and invented no level")
	arena.advance_frame(STEP)
	check(arena.run_state.total_xp - before == 250000 and model.owed == 0 and model.granted_total == 250000
		and model.is_settled() and model.is_conserved() and callbacks[0] == 2,
		"the next outer frame pays the 90,000 remainder exactly once")
	arena.advance_frame(STEP)
	check(callbacks[0] == 2 and arena.run_state.total_xp - before == 250000,
		"nothing owed: no further notification, no further XP (the callbacks terminate)")
	arena.shards.changed.disconnect(listener)
	await to_title()


func _test_result_restart_and_chest() -> void:
	# The reward chest's direct bonus level is NOT enemy XP: no shard involved.
	var arena: Node = await new_arena()
	paused = true
	var model: MutationShardModel = arena.shards.model
	var chests = arena.reward_chests
	var id: int = chests.request_chest({"key": "test:shard-chest", "source": &"test",
		"origin": arena.player.global_position, "reward": {"levels": 1}})
	var point: Variant = null
	for frame in range(60):
		arena.advance_frame(STEP)
		point = chests.get_chest_point(id)
		if point is Vector3:
			break
	check(id > 0 and point is Vector3, "a test chest with one bonus level is placed")
	if point is Vector3:
		arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 1.0)
		var level: int = arena.run_state.level
		root.gui_release_focus()
		check(chests.try_open() and arena.run_state.level == level + 1 and arena.run_state.pending_level_ups == 1
			and model.dropped_total == 0 and model.live_count() == 0, "the chest pays its level directly (no shard)")
		await resolve_modals(arena)
		paused = true
	# No collection after RESULT.
	var start: Vector3 = arena.player.global_position
	kill(walker_at(arena, start + Vector3(0.6, 0.0, 0.0), {"xp_reward": 4}))
	var xp: int = arena.run_state.total_xp
	arena.finish_run(false, &"hit")
	check(int(arena.flow_state) == FLOW_RESULT, "the run is lost")
	arena.advance_frame(1.0)
	arena.shards.advance(1.0)
	check(arena.run_state.total_xp == xp and model.live_count() == 1 and model.closed,
		"a lost run leaves its ground XP uncollected (no collection after RESULT)")
	check(arena.shards.drop(start, 5) == 0 and model.dropped_total == 4, "no drop is recorded after the result")
	await to_title()
	# Restart frees every shard with the old run.
	var first: Node = await new_arena()
	paused = true
	far_shards(first, 5, 2)
	var old_shards: Node = first.shards
	check(old_shards.live_count() == 5, "the first run holds five shards")
	paused = false
	first.toggle_pause()
	first.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != first and fresh.has_method("advance_frame") and fresh.shards != null and fresh.shards.live_count() == 0
		and int(fresh.shards.model.dropped_total) == 0, "Restart starts with an empty ledger")
	check(not is_instance_valid(old_shards), "the old controller, its model and its visuals were freed with the scene")
	await to_title()


# ------------------------------------------------------------------- travel --

func _test_travel_rejected_and_failed() -> void:
	var arena: Node = await new_arena()
	arena.travel.debug_enabled = true
	paused = true
	var model: MutationShardModel = arena.shards.model
	far_shards(arena, 3, 4)
	var before: Dictionary = model.snapshot()
	var positions: Array = []
	for record: Dictionary in model.records():
		positions.append(record.pos)
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	check(not arena.travel.begin_travel() and int(arena.flow_state) == FLOW_UPGRADE, "travel is rejected behind a choice")
	await resolve_modals(arena)
	paused = false
	arena.areas.debug_fail_next_load = true
	check(arena.travel.debug_travel_now(true), "a travel commits")
	await frames(8)
	paused = true
	var after: Dictionary = model.snapshot()
	var same := true
	var index := 0
	for record: Dictionary in model.records():
		if index >= positions.size() or record.pos != positions[index] or StringName(record.area) != &"surface" \
				or int(record.state) != MutationShardModel.State.GROUND:
			same = false
		index += 1
	check(arena.get_area_id() == &"surface" and int(arena.travel.travel_failures) == 1 and int(arena.flow_state) == FLOW_PLAYING,
		"a failed load rolls back to the surface")
	check(same and int(after.records) == int(before.records) and int(after.pending_xp) == int(before.pending_xp)
		and int(after.carried) == 0 and int(after.collected) == 0, "rejected travel and a failed load neither move, carry nor pay shards")
	await to_title()


func _test_cistern_one_way_return() -> void:
	var arena: Node = await new_arena()
	arena.travel.debug_enabled = true
	paused = true
	var model: MutationShardModel = arena.shards.model
	var start: Vector3 = arena.player.global_position
	var surface_points: Array[Vector3] = [start + Vector3(40.0, 0.0, 40.0), start + Vector3(44.0, 0.0, 40.0)]
	for point in surface_points:
		kill(walker_at(arena, point, {"xp_reward": 5}))
	check(model.area_count(&"surface") == 2, "two surface shards lie on the ground")
	paused = false
	check(arena.travel.debug_travel_now(true), "travel to the Cistern")
	await frames(8)
	paused = true
	check(arena.get_area_id() == &"cistern" and model.area_count(&"surface") == 2 and int(model.carried) == 0,
		"entering the Cistern neither pays, destroys nor carries surface shards")
	check(int(arena.shards.visible_count()) == 0, "surface shards are not drawn underground")
	var paid: int = arena.run_state.total_xp
	var arrival: Vector3 = arena.player.global_position
	arena.player.global_position = Vector3(surface_points[0].x, arrival.y, surface_points[0].z)
	for index in range(10):
		arena.advance_frame(STEP)
	check(arena.run_state.total_xp == paid and model.area_count(&"surface") == 2,
		"standing on a surface shard's spot underground collects nothing")
	arena.player.global_position = arrival
	# The real trial: genuine wave kills drop Cistern shards.
	var trial: Node = arena.encounters[0]
	for step in range(600):
		if int(trial.phase) == TRIAL_COMPLETE:
			break
		if int(arena.flow_state) == FLOW_UPGRADE or int(arena.flow_state) == FLOW_MUTATION:
			await resolve_modals(arena)
			paused = true
			continue
		arena.advance_frame(0.25)
		if int(trial.phase) == TRIAL_WAVE:
			for enemy in arena.enemies.get_children():
				if not bool(enemy.is_dead) and not bool(enemy.is_cure_carrier):
					enemy.take_hit(float(enemy.health) + 1.0)
	check(int(trial.phase) == TRIAL_COMPLETE, "the Cistern trial was cleared by genuine kills")
	await resolve_modals(arena)
	paused = true
	var cistern_xp: int = model.area_xp(&"cistern")
	var cistern_records: int = model.area_count(&"cistern")
	check(cistern_records > 0 and cistern_xp > 0, "the wave kills left Cistern shards (%d XP)" % cistern_xp)
	var surface_xp: int = model.area_xp(&"surface")
	var xp_before: int = arena.run_state.total_xp
	var entered_state := {}
	var on_entered := func(_area: StringName) -> void:
		entered_state["flow"] = int(arena.flow_state)
		entered_state["xp"] = int(arena.run_state.total_xp)
		entered_state["cistern"] = model.area_count(&"cistern")
		entered_state["moving"] = model.moving_count()
		entered_state["owed"] = model.owed
	arena.travel.entered.connect(on_entered)
	paused = false
	check(arena.travel.debug_travel_now(true), "the cleared Cistern returns to the surface")
	await frames(8)
	paused = true
	arena.travel.entered.disconnect(on_entered)
	check(arena.get_area_id() == &"surface" and bool(arena.areas.model.home_portal_retired), "back on the surface; the Cistern is one-way now")
	check(int(entered_state.get("flow", -1)) == FLOW_AREA_TRAVEL and int(entered_state.get("xp", -1)) == xp_before
		and int(entered_state.get("cistern", -1)) == 0 and int(entered_state.get("moving", -1)) >= cistern_records
		and int(entered_state.get("owed", -1)) == 0, "during the fade the departed Cistern's shards are carried and sweeping, nothing is paid")
	await collect_playing(arena, 400)
	paused = true
	check(model.area_count(&"cistern") == 0 and int(model.carried) == cistern_records and model.owed == 0,
		"every carried Cistern shard was swept in")
	check(arena.run_state.total_xp - xp_before == cistern_xp and model.is_conserved(),
		"the return paid exactly the Cistern's remaining XP (%d)" % cistern_xp)
	var untouched := true
	for point in surface_points:
		var record := record_at(model, Vector3(point.x, 0.0, point.z))
		if record.is_empty() or int(record.state) != MutationShardModel.State.GROUND:
			untouched = false
	check(untouched and model.area_xp(&"surface") == surface_xp, "the surface shards stayed where they fell (not relocated or swept)")
	await to_title()


# ------------------------------------------------------------------- finale --

func _test_finale_sweep_and_auto_finish() -> void:
	var arena: Node = await new_arena(0, MODE_SURVIVAL)
	paused = true
	var model: MutationShardModel = arena.shards.model
	var start: Vector3 = arena.player.global_position
	var xp0: int = arena.run_state.total_xp
	far_shards(arena, 6, 3)
	var boss := finale_boss(arena)
	check(boss != null, "the real finale boss emerges")
	if boss == null:
		await to_title()
		return
	var boss_xp: int = boss.get_xp_reward()
	var dropped: int = model.dropped_total
	var victories := counter(ProgressMetrics.SURVIVAL_VICTORIES)
	kill(boss)
	check(bool(arena.victory_secured) and int(arena.flow_state) == FLOW_SECURED and arena.run_state.total_xp == xp0,
		"the genuine finale kill secures the victory at once and grants no XP")
	check(boss_xp > 0 and model.dropped_total == dropped + boss_xp and model.sweep_all
		and model.moving_count() == model.live_count() and model.live_count() >= 2,
		"the boss's reward is a shard and every remaining shard sweeps")
	var same := walker_at(arena, start + Vector3(-25.0, 0.0, 0.0), {"xp_reward": 5})
	var kills: int = arena.kill_count
	kill(same)
	check(arena.kill_count == kills + 1 and model.dropped_total == dropped + boss_xp + 5
		and model.moving_count() == model.live_count(), "a same-frame genuine kill drops a sweeping shard")
	await frames(1)
	paused = true
	var late := walker_at(arena, start + Vector3(-28.0, 0.0, 3.0), {"xp_reward": 5})
	if late != null:
		late.take_hit(99.0)
	arena.on_enemy_defeated(boss)
	check(arena.kill_count == kills + 1 and model.dropped_total == dropped + boss_xp + 5,
		"after the finale frame a death or a replayed callback drops nothing")
	arena.toggle_pause()
	var frozen := model.snapshot()
	arena.advance_secured(1.0)
	check(int(arena.flow_state) == FLOW_PAUSED and int(model.snapshot().collected) == int(frozen.collected)
		and arena.run_state.total_xp == xp0, "pause freezes the finale sweep")
	arena.toggle_pause()
	paused = true
	var used := await settle_secured(arena)
	var expected: int = xp0 + model.dropped_total
	var reference := RunState.new(arena.run_rules)
	reference.add_xp(expected - xp0)
	check(arena.shards.is_settled() and arena.run_state.total_xp == expected and arena.run_state.level == reference.level
		and used <= 80, "the sweep pays every shard exactly once in bounded SECURED frames (%d)" % used)
	check(int(arena.flow_state) == FLOW_SECURED and arena.results_shown == 0 and arena.run_state.pending_level_ups == 0,
		"every queued choice resolved before any result")
	check(counter(ProgressMetrics.SURVIVAL_VICTORIES) == victories + 1, "the win was committed once at the finale frame")
	for frame in range(12):
		arena.advance_secured(STEP)
	var point: Variant = arena.reward_chests.get_chest_point(arena.finale_chest_id)
	check(point is Vector3, "the finale chest is placed")
	if point is Vector3:
		arena.player.global_position = (point as Vector3) + Vector3(0.0, 0.0, 1.0)
		arena.advance_secured(STEP)
		root.gui_release_focus()
		check(arena.reward_chests.try_open(), "the finale chest still opens")
		await resolve_modals(arena)
		paused = true
		for frame in range(60):
			if int(arena.flow_state) != FLOW_SECURED:
				break
			arena.advance_secured(STEP)
		paused = false
		await frames(4)
		check(int(arena.flow_state) == FLOW_RESULT and arena.results_shown == 1 and bool(arena._result_victory)
			and arena.run_state.total_xp == expected, "the automatic finish follows; nothing was paid twice")
		check(counter(ProgressMetrics.SURVIVAL_VICTORIES) == victories + 1, "no second recorded win")
	await to_title()


func _test_finale_auto_finish_waits_for_flight() -> void:
	var arena: Node = await new_arena(0, MODE_SURVIVAL)
	paused = true
	var model: MutationShardModel = arena.shards.model
	arena.run_state.level = HIGH_LEVEL
	far_shards(arena, 40, 2)
	var boss := finale_boss(arena)
	if boss == null:
		check(false, "the finale boss emerges")
		await to_title()
		return
	kill(boss)
	var expected: int = arena.run_state.total_xp + model.dropped_total
	var chest_point: Variant = null
	for frame in range(10):
		arena.advance_secured(STEP)
		chest_point = arena.reward_chests.get_chest_point(arena.finale_chest_id)
		if chest_point is Vector3:
			break
	check(chest_point is Vector3 and not model.is_settled(), "the chest is ready while shards are still flying")
	if not (chest_point is Vector3):
		await to_title()
		return
	arena.player.global_position = (chest_point as Vector3) + Vector3(0.0, 0.0, 1.0)
	arena.advance_secured(STEP)
	root.gui_release_focus()
	check(arena.reward_chests.try_open() and arena.finale_chest_state() == 3 and not model.is_settled(),
		"the chest is opened before the sweep finished")
	await resolve_modals(arena)
	paused = true
	var early := false
	for frame in range(120):
		if int(arena.flow_state) == FLOW_RESULT:
			break
		if int(arena.flow_state) != FLOW_SECURED:
			await resolve_modals(arena)
			paused = true
			continue
		arena.advance_secured(STEP)
		if int(arena.flow_state) == FLOW_RESULT and not model.is_settled():
			early = true
	check(not early and int(arena.flow_state) == FLOW_RESULT and arena.run_state.total_xp == expected,
		"the 1.5 s auto-finish starts only after the last in-flight shard was paid")
	await to_title()


func _hold_until_finish(arena: Node, max_frames: int = 200) -> Dictionary:
	# Holds the dash action through SECURED frames (choices resolved on the
	# way) until RESULT. Reports whether the skip met unsettled shards.
	var seen := {"skip_unsettled": false, "frames": 0}
	key_event(KEY_SPACE, true)
	await frames(1)
	paused = true
	for attempt in range(max_frames):
		var state := int(arena.flow_state)
		if state == FLOW_RESULT:
			break
		if state == FLOW_SECURED:
			var requested_before := bool(arena.secured_finish_requested)
			var settled_before: bool = arena.shards.is_settled()
			arena.advance_secured(STEP)
			seen.frames = int(seen.frames) + 1
			if not requested_before and bool(arena.secured_finish_requested) and not settled_before:
				seen.skip_unsettled = true
		else:
			# Returning to SECURED suppresses held actions until released (the
			# existing held-input guard): the player lets go and holds again.
			key_event(KEY_SPACE, false)
			await resolve_modals(arena)
			key_event(KEY_SPACE, true)
			await frames(1)
			paused = true
	key_event(KEY_SPACE, false)
	await frames(1)
	return seen


func _test_finale_skip_keeps_xp() -> void:
	var arena: Node = await new_arena(0, MODE_SURVIVAL)
	paused = true
	var model: MutationShardModel = arena.shards.model
	arena.run_state.level = HIGH_LEVEL
	far_shards(arena, 40, 2)
	var boss := finale_boss(arena)
	if boss == null:
		check(false, "the finale boss emerges")
		await to_title()
		return
	var victories := counter(ProgressMetrics.SURVIVAL_VICTORIES)
	kill(boss)
	var expected: int = arena.run_state.total_xp + model.dropped_total
	var seen := await _hold_until_finish(arena)
	paused = false
	await frames(4)
	check(bool(seen.skip_unsettled) and bool(arena.secured_finish_requested), "the finish hold completed while shards were still flying")
	check(int(arena.flow_state) == FLOW_RESULT and arena.results_shown == 1 and bool(arena._result_victory),
		"the skip ends in the one victory result without a second hold")
	check(arena.run_state.total_xp == expected and model.is_settled() and model.is_conserved(),
		"the skip shortened only the visual sweep: every owed XP point was paid")
	check(int(arena.reward_chests.model.payout_count) == 0 and counter(ProgressMetrics.SURVIVAL_VICTORIES) == victories + 1,
		"the unopened chest paid nothing and the win was recorded once")
	await to_title()


func _test_finale_skip_with_choices() -> void:
	var arena: Node = await new_arena(1, MODE_SURVIVAL)
	paused = true
	var model: MutationShardModel = arena.shards.model
	far_shards(arena, 40, 3)
	var boss := finale_boss(arena)
	if boss == null:
		check(false, "the finale boss emerges")
		await to_title()
		return
	kill(boss)
	var expected: int = arena.run_state.total_xp + model.dropped_total
	await _hold_until_finish(arena, 400)
	paused = false
	await frames(4)
	var reference := RunState.new(arena.run_rules)
	reference.add_xp(expected)
	check(int(arena.flow_state) == FLOW_RESULT and arena.results_shown == 1 and arena.run_state.total_xp == expected
		and arena.run_state.level == reference.level and arena.run_state.pending_level_ups == 0,
		"with queued choices the hold still pays every point and resolves every choice before the one result")
	await to_title()
