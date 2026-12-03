extends SceneTree

# ---------------------------------------------------------------------------
# Combat and Identity meta progression: per-enemy kill metrics, the Forgotten
# Shelter milestone, the four new achievements and profile compatibility.
#
#   vocabulary   new metrics are supported COUNTER/SET kinds; every
#                ENEMY_KILL_METRICS id is a real enemy definition id
#   run result   kills_by_enemy feeds only the listed counters, bounded by the
#                run's total kills (never double-counted); tampered values,
#                bad ids and legacy facts without the tally are safe
#   milestones   the shelter milestone needs a "human"/"mutated" subject
#   ProgressRun  bounded kill tally, frozen into the result once; rejected
#                after finish/abandon; tainted runs deliver nothing
#   profiles     an old schema-1 profile without the new keys loads; unknown
#                ids and grants survive; new counters/sets round-trip; save
#                and reload repeat nothing
#   catalog      the shipped catalog validates; the new rules evaluate
#                exactly (goals, prerequisites), idempotently
#   service      GameProgress under a lease: eligible finished runs commit,
#                stale/tainted/abandoned runs do not
#   real kills   an ordinary arena run: genuine specialist deaths are counted
#                at its (lost) result; a despawn is not; a Restart commits
#                nothing
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/combat_identity_progression.gd
# Prints "COMBAT IDENTITY PROGRESSION checks=N failures=M"; exits 1 on failure.
# Leases are taken before any scene; the real profile is compared before/after.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const CATALOG_PATH := "res://data/progression/progression_catalog.tres"
const REAL_PROFILE := "user://profiles/local/profile.json"
const STEP := 1.0 / 60.0

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var shipped: ProgressionCatalog
var local := ProfileOwner.local_owner()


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
	shipped = load(CATALOG_PATH) as ProgressionCatalog
	var real_before := _real_profile_stamp()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	_test_vocabulary()
	_test_run_result_metrics()
	_test_milestones()
	_test_progress_run()
	_test_profile_compatibility()
	_test_catalog_rules()
	await _test_service_commits()
	await _test_real_kills()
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
	await create_timer(0.3, true, false, true).timeout
	check(_real_profile_stamp() == real_before, "the real player profile was neither created nor changed")
	print("COMBAT IDENTITY PROGRESSION checks=", checks, " failures=", failures)
	quit(1 if failures > 0 else 0)


func _real_profile_stamp() -> String:
	if not FileAccess.file_exists(REAL_PROFILE):
		return "missing"
	return "present:%d" % FileAccess.get_modified_time(REAL_PROFILE)


func _facts(kills: int, by_enemy: Variant = null) -> Dictionary:
	var facts := {"character_id": &"gunslinger", "mode": &"endless", "victory": false,
		"survival_requirement_met": false, "elapsed": 120.0, "kills": kills, "bosses_defeated": 0}
	if by_enemy != null:
		facts["kills_by_enemy"] = by_enemy
	return facts


# ---------------------------------------------------------- vocabulary --

func _test_vocabulary() -> void:
	for metric: StringName in [ProgressMetrics.CARRION_VULTURES_DEFEATED, ProgressMetrics.BURROWING_SCORPIONS_DEFEATED,
			ProgressMetrics.FORGOTTEN_SHELTER_COMPLETIONS]:
		check(ProgressMetrics.kind_of(metric) == ProgressMetrics.Kind.COUNTER, "%s is a supported counter" % metric)
	check(ProgressMetrics.kind_of(ProgressMetrics.FORGOTTEN_SHELTER_IDENTITIES) == ProgressMetrics.Kind.SET,
		"forgotten_shelter_identities is a supported set")
	var enemy_ids := {}
	for file in DirAccess.get_files_at("res://data/enemies"):
		if file.ends_with(".tres"):
			var definition := load("res://data/enemies/" + file) as EnemyDefinition
			if definition != null:
				enemy_ids[definition.id] = true
	for enemy_id: StringName in ProgressMetrics.ENEMY_KILL_METRICS:
		var metric: StringName = ProgressMetrics.ENEMY_KILL_METRICS[enemy_id]
		check(enemy_ids.has(enemy_id), "kill metric source %s is a real enemy id" % enemy_id)
		check(ProgressMetrics.kind_of(metric) == ProgressMetrics.Kind.COUNTER, "kill metric %s is a counter" % metric)
		check(metric != ProgressMetrics.ENEMIES_DEFEATED, "a per-enemy metric never reuses the total kill counter")


# ---------------------------------------------------------- run result --

func _test_run_result_metrics() -> void:
	var profile := ProfileData.create(local)
	ProgressMetrics.apply_run_result(profile, _facts(10, {&"carrion_vulture": 2, "burrowing_scorpion": 3, &"walker": 5}))
	check(profile.get_counter(ProgressMetrics.CARRION_VULTURES_DEFEATED) == 2
		and profile.get_counter(ProgressMetrics.BURROWING_SCORPIONS_DEFEATED) == 3,
		"listed enemy ids feed their counters (String or StringName keys)")
	check(profile.get_counter(ProgressMetrics.ENEMIES_DEFEATED) == 10, "the total kill counter is not double-counted")
	check(not profile.counters.has("walker") and profile.counters.size() == 4,
		"unlisted ids create no counter (runs, kills, bosses-or-vultures/scorpions only)")
	var tampered := ProfileData.create(local)
	ProgressMetrics.apply_run_result(tampered, _facts(4, {"carrion_vulture": 9999, "burrowing_scorpion": -3,
		"Bad Id": 2, 7: 1}))
	check(tampered.get_counter(ProgressMetrics.CARRION_VULTURES_DEFEATED) == 4, "a per-enemy count is bounded by the run's kills")
	check(tampered.get_counter(ProgressMetrics.BURROWING_SCORPIONS_DEFEATED) == 0, "negative counts are ignored")
	var fractional := ProfileData.create(local)
	ProgressMetrics.apply_run_result(fractional, _facts(10, {"carrion_vulture": 2.7}))
	check(fractional.get_counter(ProgressMetrics.CARRION_VULTURES_DEFEATED) == 2, "fractional counts are truncated")
	var broken := ProfileData.create(local)
	ProgressMetrics.apply_run_result(broken, _facts(10, "not a dictionary"))
	check(broken.get_counter(ProgressMetrics.CARRION_VULTURES_DEFEATED) == 0 and broken.get_counter(ProgressMetrics.ENEMIES_DEFEATED) == 10,
		"a malformed tally is ignored; the run still counts")
	var legacy := ProfileData.create(local)
	ProgressMetrics.apply_run_result(legacy, _facts(6))
	check(legacy.get_counter(ProgressMetrics.ENEMIES_DEFEATED) == 6 and legacy.get_counter(ProgressMetrics.RUNS_COMPLETED) == 1
		and legacy.get_counter(ProgressMetrics.CARRION_VULTURES_DEFEATED) == 0, "legacy facts without a tally behave as before")


func _test_milestones() -> void:
	var id := ProgressMetrics.MILESTONE_FORGOTTEN_SHELTER
	check(ProgressMetrics.is_valid_milestone(id, &"human") and ProgressMetrics.is_valid_milestone(id, &"mutated"),
		"the shelter milestone accepts the two identities")
	check(not ProgressMetrics.is_valid_milestone(id, &"") and not ProgressMetrics.is_valid_milestone(id, &"infected_arm")
		and not ProgressMetrics.is_valid_milestone(id, &"Human"), "it refuses a missing, specific or malformed identity")
	check(ProgressMetrics.is_valid_milestone(ProgressMetrics.MILESTONE_OPTIONAL_BOSS, &"thirsting_saint")
		and ProgressMetrics.is_valid_milestone(ProgressMetrics.MILESTONE_CISTERN_TRIAL), "existing milestones are unchanged")
	var profile := ProfileData.create(local)
	check(ProgressMetrics.apply_milestone(profile, id, &"human"), "a shelter milestone changes the profile")
	check(profile.get_counter(ProgressMetrics.FORGOTTEN_SHELTER_COMPLETIONS) == 1
		and profile.set_has(ProgressMetrics.FORGOTTEN_SHELTER_IDENTITIES, &"human"), "it counts the visit and its identity")
	check(not ProgressMetrics.apply_milestone(profile, id, &"orc"), "an unknown identity is rejected without change")


func _test_progress_run() -> void:
	var delivered: Array = []
	var sink := func(_run: ProgressRun, kind: StringName, payload: Dictionary) -> bool:
		delivered.append({"kind": kind, "payload": payload})
		return true
	var record := ProgressRun.new(1, {"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes",
		"eligible": true}, sink)
	for index in range(3):
		check(record.record_kill(&"carrion_vulture"), "a genuine kill is tallied (%d)" % index)
	check(not record.record_kill(&"") and not record.record_kill(&"Bad Id"), "invalid ids are not tallied")
	for index in range(ProgressRun.MAX_KILL_IDS + 6):
		record.record_kill(StringName("enemy_%d" % index))
	check(record.kills_by_enemy.size() == ProgressRun.MAX_KILL_IDS, "the tally holds at most %d ids" % ProgressRun.MAX_KILL_IDS)
	check(record.get_kills(&"carrion_vulture") == 3, "the specialist tally survives the bound")
	check(record.finish({"victory": false, "elapsed": 30.0, "kills": 3, "bosses_defeated": 0}), "the finished run delivers its result")
	var payload: Dictionary = delivered[delivered.size() - 1].payload
	check(int((payload.kills_by_enemy as Dictionary).get("carrion_vulture", 0)) == 3, "the tally is frozen into the result")
	check(not record.record_kill(&"carrion_vulture") and record.get_kills(&"carrion_vulture") == 3, "no kill counts after the result")
	var abandoned := ProgressRun.new(2, {"eligible": true}, sink)
	abandoned.record_kill(&"burrowing_scorpion")
	var before := delivered.size()
	abandoned.abandon()
	check(delivered.size() == before + 1 and delivered[delivered.size() - 1].kind == ProgressRun.KIND_ABANDON,
		"an abandoned run delivers no result")
	var tainted := ProgressRun.new(3, {"eligible": false, "taint_reason": "debug_fixture"}, sink)
	tainted.record_kill(&"burrowing_scorpion")
	tainted.record_milestone(ProgressMetrics.MILESTONE_FORGOTTEN_SHELTER, &"human")
	before = delivered.size()
	check(not tainted.finish({"kills": 1}), "a tainted run commits nothing")
	check(delivered.size() == before + 1 and delivered[delivered.size() - 1].kind == ProgressRun.KIND_ABANDON,
		"a tainted result is delivered as an abandon only")
	var replay := ProgressRun.new(4, {"eligible": true}, sink)
	check(replay.record_milestone(ProgressMetrics.MILESTONE_FORGOTTEN_SHELTER, &"human"), "the first shelter milestone is delivered")
	check(not replay.record_milestone(ProgressMetrics.MILESTONE_FORGOTTEN_SHELTER, &"human"), "a replayed milestone is rejected")
	check(not replay.record_milestone(ProgressMetrics.MILESTONE_FORGOTTEN_SHELTER, &"mutated"),
		"a second identity in the same run is rejected (one shared reward per run)")
	var bosses := ProgressRun.new(5, {"eligible": true}, sink)
	check(bosses.record_milestone(ProgressMetrics.MILESTONE_OPTIONAL_BOSS, &"thirsting_saint")
		and bosses.record_milestone(ProgressMetrics.MILESTONE_OPTIONAL_BOSS, &"future_boss"),
		"other milestones still dedupe per (id, subject)")


# ------------------------------------------------------------ profiles --

func _test_profile_compatibility() -> void:
	# A schema-1 file written before Combat and Identity (no new keys), with an
	# unknown counter, set and achievement from some other game version.
	var old_text := JSON.stringify({
		"format": ProfileCodec.FORMAT, "schema_version": 1, "profile_id": "local",
		"owner": {"kind": "local", "account": ""}, "revision": 5, "grant_sequence": 2,
		"counters": {"runs_completed": 4, "enemies_defeated": 300, "retired_metric": 9},
		"bests": {"endless_best_seconds": 200}, "sets": {"retired_set": ["alpha"]},
		"achievements": {"first_run_completed": 1, "retired_achievement": 2}, "unlocks": {},
	})
	var decoded := ProfileCodec.decode(old_text, local)
	check(int(decoded.status) == ProfileCodec.Status.OK and int(decoded.rejected) == 0, "an old profile without the new keys loads cleanly")
	var profile: ProfileData = decoded.profile
	ProgressMetrics.apply_run_result(profile, _facts(5, {"carrion_vulture": 2}))
	ProgressMetrics.apply_milestone(profile, ProgressMetrics.MILESTONE_FORGOTTEN_SHELTER, &"mutated")
	ProgressionRules.evaluate(profile, shipped)
	var again := ProfileCodec.decode(ProfileCodec.encode(profile), local)
	var reloaded: ProfileData = again.profile
	check(int(again.status) == ProfileCodec.Status.OK and reloaded.equals(profile), "the upgraded profile round-trips exactly")
	check(reloaded.get_counter(&"retired_metric") == 9 and reloaded.set_has(&"retired_set", &"alpha")
		and reloaded.has_achievement(&"retired_achievement"), "unknown ids and grants survive")
	check(reloaded.get_counter(ProgressMetrics.CARRION_VULTURES_DEFEATED) == 2
		and reloaded.set_has(ProgressMetrics.FORGOTTEN_SHELTER_IDENTITIES, &"mutated")
		and reloaded.has_achievement(&"forgotten_shelter_found"), "the new additive fields are stored and earned")
	check(ProfileCodec.SCHEMA_VERSION == 1, "no schema migration was needed for additive fields")
	var store := MemoryProfileStore.new(local)
	profile.revision += 1
	check(store.save_profile(profile) == OK, "memory save")
	for reload in range(2):
		var loaded: ProfileData = store.load_profile().profile
		var grants := ProgressionRules.evaluate(loaded, shipped)
		check((grants.achievements as Array).is_empty() and loaded.equals(profile), "reload %d grants nothing twice" % reload)


func _test_catalog_rules() -> void:
	var ids: Array = [&"gunslinger", &"scattergunner", &"desert_reaper"]
	check(shipped.validate(ids).is_empty(), "the shipped catalog validates with the new achievements")
	var expected := {
		&"carrion_vultures_defeated_25": [ProgressMetrics.CARRION_VULTURES_DEFEATED, 25],
		&"burrowing_scorpions_defeated_25": [ProgressMetrics.BURROWING_SCORPIONS_DEFEATED, 25],
		&"forgotten_shelter_found": [ProgressMetrics.FORGOTTEN_SHELTER_COMPLETIONS, 1],
		&"forgotten_shelter_both_identities": [ProgressMetrics.FORGOTTEN_SHELTER_IDENTITIES, 2],
	}
	for achievement_id: StringName in expected:
		var definition := shipped.get_achievement(achievement_id)
		check(definition != null and definition.metric == StringName(expected[achievement_id][0])
			and definition.goal == int(expected[achievement_id][1]), "%s uses its metric and goal" % achievement_id)
		check(definition != null and AchievementDefinition.is_valid_api_name(definition.platform_api_name),
			"%s has an optional platform API name" % achievement_id)
	var profile := ProfileData.create(local)
	profile.add_counter(ProgressMetrics.CARRION_VULTURES_DEFEATED, 24)
	ProgressionRules.evaluate(profile, shipped)
	check(not profile.has_achievement(&"carrion_vultures_defeated_25"), "24 vultures are not enough")
	profile.add_counter(ProgressMetrics.CARRION_VULTURES_DEFEATED, 1)
	ProgressionRules.evaluate(profile, shipped)
	check(profile.has_achievement(&"carrion_vultures_defeated_25"), "25 genuine vulture kills earn Grounded")
	profile.add_to_set(ProgressMetrics.FORGOTTEN_SHELTER_IDENTITIES, &"mutated")
	profile.add_to_set(ProgressMetrics.FORGOTTEN_SHELTER_IDENTITIES, &"human")
	ProgressionRules.evaluate(profile, shipped)
	check(not profile.has_achievement(&"forgotten_shelter_both_identities"), "Two Ways Home still requires its prerequisite")
	profile.add_counter(ProgressMetrics.FORGOTTEN_SHELTER_COMPLETIONS, 2)
	var grants := ProgressionRules.evaluate(profile, shipped)
	check(profile.has_achievement(&"forgotten_shelter_found") and profile.has_achievement(&"forgotten_shelter_both_identities")
		and (grants.achievements as Array).size() == 2, "the prerequisite chain resolves in one evaluation")
	check((ProgressionRules.evaluate(profile, shipped).achievements as Array).is_empty(), "evaluation is idempotent")


# ------------------------------------------------------------- service --

func _test_service_commits() -> void:
	var store := MemoryProfileStore.new(local)
	gp.begin_debug_lease({"store": store})
	var facts := {"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes", "eligible": true}
	var finished: ProgressRun = gp.begin_run(facts)
	for index in range(25):
		finished.record_kill(&"carrion_vulture")
	finished.finish({"victory": false, "elapsed": 200.0, "kills": 25, "bosses_defeated": 0})
	await frames(2)
	var profile: ProfileData = gp.get_profile()
	check(profile.get_counter(ProgressMetrics.CARRION_VULTURES_DEFEATED) == 25 and gp.is_achievement_earned(&"carrion_vultures_defeated_25"),
		"an eligible finished run commits its specialist kills and earns Grounded")
	check(store.writes == 1, "one batched save")
	var stale: ProgressRun = gp.begin_run(facts)
	var newer: ProgressRun = gp.begin_run(facts)
	stale.record_kill(&"burrowing_scorpion")
	check(not stale.finish({"kills": 1}), "a replaced (stale) run commits nothing")
	newer.record_kill(&"burrowing_scorpion")
	newer.abandon()
	var tainted: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "eligible": false,
		"taint_reason": "debug_fixture"})
	tainted.record_kill(&"burrowing_scorpion")
	tainted.record_milestone(ProgressMetrics.MILESTONE_FORGOTTEN_SHELTER, &"human")
	tainted.finish({"kills": 1})
	await frames(2)
	profile = gp.get_profile()
	check(profile.get_counter(ProgressMetrics.BURROWING_SCORPIONS_DEFEATED) == 1
		and profile.get_counter(ProgressMetrics.FORGOTTEN_SHELTER_COMPLETIONS) == 0,
		"abandoned run retains its accepted kill; stale and tainted facts add nothing")
	gp.end_debug_lease()
	gp.begin_debug_lease({"store": store})
	check(gp.get_profile().get_counter(ProgressMetrics.CARRION_VULTURES_DEFEATED) == 25 and store.writes == 2,
		"reloading the saved profile repeats nothing")
	gp.end_debug_lease()


# ---------------------------------------------------------- real kills --

func _new_arena() -> Node:
	paused = false
	session.selected_character = 0
	session.selected_mode = 0
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	return arena


func _spawn(arena: Node, path: String, offset: Vector3) -> Node:
	var enemy: Node = arena.director.spawn_definition(load(path), {}, arena.player.global_position + offset)
	if enemy != null:
		enemy.set_physics_process(false)
		enemy.screen_check_override = 1
	return enemy


func _step_until(enemy: Node, state_name: String, limit: float) -> void:
	var elapsed := 0.0
	while elapsed < limit and is_instance_valid(enemy) and String(enemy.get_specialist_state_name()) != state_name:
		enemy._physics_process(STEP)
		elapsed += STEP


func _test_real_kills() -> void:
	var store := MemoryProfileStore.new(local)
	gp.begin_debug_lease({"store": store})
	var arena: Node = await _new_arena()
	check(not arena.progress_run.is_tainted(), "an ordinary run is eligible")
	var vulture: Node = _spawn(arena, "res://data/enemies/carrion_vulture.tres", Vector3(0, 0, -9))
	vulture.debug_ready_attack()
	_step_until(vulture, "WARNING", 6.0)
	arena.player.global_position += Vector3(6, 0, 0)
	_step_until(vulture, "RECOVER", 6.0)
	vulture.take_hit(float(vulture.health) + 1.0)
	var scorpion: Node = _spawn(arena, "res://data/enemies/burrowing_scorpion.tres", Vector3(0, 0, -5))
	scorpion.take_hit(float(scorpion.health) + 1.0)
	var lost: Node = _spawn(arena, "res://data/enemies/burrowing_scorpion.tres", Vector3(4, 0, -5))
	lost.get_parent().remove_child(lost)
	lost.queue_free()
	check(arena.kill_count == 2, "two genuine deaths, one despawn")
	arena.finish_run(false, &"hit")
	await frames(4)
	var profile: ProfileData = gp.get_profile()
	check(profile.get_counter(ProgressMetrics.CARRION_VULTURES_DEFEATED) == 1
		and profile.get_counter(ProgressMetrics.BURROWING_SCORPIONS_DEFEATED) == 1,
		"genuine specialist deaths count at the (lost) result; the despawn does not")
	check(profile.get_counter(ProgressMetrics.ENEMIES_DEFEATED) == 2, "the total kills equal the run's kill count")
	var second: Node = await _new_arena()
	var record: ProgressRun = second.progress_run
	var extra: Node = _spawn(second, "res://data/enemies/burrowing_scorpion.tres", Vector3(0, 0, -5))
	extra.take_hit(float(extra.health) + 1.0)
	check(record.get_kills(&"burrowing_scorpion") == 1, "the second run tallied its kill")
	# Leaving without a result (Title/Restart replace the scene) abandons it.
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	check(record.state == ProgressRun.State.ABANDONED
		and gp.get_profile().get_counter(ProgressMetrics.BURROWING_SCORPIONS_DEFEATED) == 2,
		"an abandoned run keeps its genuine runtime kill")
	gp.end_debug_lease()
