extends SceneTree

# ---------------------------------------------------------------------------
# Meta-progression model and persistence regression (no gameplay scenes).
#
#   identity      ProfileOwner ids, safe profile folders
#   codec         round trip, deterministic output, unknown ids preserved,
#                 empty/truncated/wrong-type/out-of-range input, future
#                 schema, foreign owner
#   store (disk)  isolated fixture folders below res://tests/output/: load
#                 creates nothing, rotation to backup, recovery from backup
#                 and temp, quarantine of unreadable files, protected newer
#                 and foreign files, interrupted rotation/promotion,
#                 truncated and failed writes
#   rules         metrics from run facts and milestones, Survival only when
#                 the requirement is met, deterministic evaluation with
#                 prerequisite chains, idempotence across reloads
#   catalog       validation of every authoring mistake, the shipped catalog,
#                 default access, test-only FUTURE character and starting
#                 world locks, random selection of available content only
#   run record    ProgressRun lifecycle, duplicates, taint
#   service       GameProgress under a lease: batched save (one write per
#                 frame), platform mirror only when READY, tainted and stale
#                 runs ignored, save failure kept in memory and retried,
#                 read-only newer profile, lease restores the previous state
# The real player profile is never read for assertions and never written:
# its existence and modification time are compared before and after.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/progression_profiles.gd
# Prints "PROGRESSION PROFILES checks=N failures=M"; exits 1 on failure.
# ---------------------------------------------------------------------------

const Characters := preload("res://scripts/characters/character_catalog.gd")
const FAULTY_STORE := "res://tests/fixtures/faulty_profile_store.gd"
const FAULTY_MEMORY_STORE := "res://tests/fixtures/faulty_memory_profile_store.gd"
const FAKE_PROVIDER := "res://tests/fixtures/fake_platform_provider.gd"
const CATALOG_PATH := "res://data/progression/progression_catalog.tres"
const FIXTURE_ROOT := "res://tests/output/progression_profiles"
const REAL_PROFILE := "user://profiles/local/profile.json"

var checks := 0
var failures := 0
var local: ProfileOwner
var shipped: ProgressionCatalog


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	local = ProfileOwner.local_owner()
	shipped = load(CATALOG_PATH) as ProgressionCatalog
	var real_before := _real_profile_stamp()
	_test_identity()
	_test_codec_roundtrip()
	_test_codec_rejects_bad_input()
	_test_versioning()
	_test_store_roundtrip()
	_test_store_recovery()
	_test_interrupted_writes()
	_test_metrics()
	_test_evaluation()
	_test_idempotence_across_reloads()
	_test_catalog_validation()
	_test_shipped_catalog()
	_test_future_unlocks()
	_test_random_selection()
	_test_run_record()
	await _test_service()
	check(_real_profile_stamp() == real_before, "the real player profile was neither created nor changed")
	_remove_tree(ProjectSettings.globalize_path(FIXTURE_ROOT))
	print("PROGRESSION PROFILES checks=", checks, " failures=", failures)
	quit(1 if failures > 0 else 0)


func _real_profile_stamp() -> String:
	if not FileAccess.file_exists(REAL_PROFILE):
		return "missing"
	return "present:%d" % FileAccess.get_modified_time(REAL_PROFILE)


func _fixture_store(case_name: String):
	# Untyped on purpose: the fixture adds wipe/write_raw/failure switches.
	var store = load(FAULTY_STORE).new(local, FIXTURE_ROOT.path_join(case_name))
	store.wipe()
	return store


func _remove_tree(absolute: String) -> void:
	if not DirAccess.dir_exists_absolute(absolute):
		return
	for directory in DirAccess.get_directories_at(absolute):
		_remove_tree(absolute.path_join(directory))
	for file_name in DirAccess.get_files_at(absolute):
		DirAccess.remove_absolute(absolute.path_join(file_name))
	DirAccess.remove_absolute(absolute)


func _sample_profile() -> ProfileData:
	var profile := ProfileData.create(local)
	profile.add_counter(ProgressMetrics.RUNS_COMPLETED, 3)
	profile.add_counter(ProgressMetrics.ENEMIES_DEFEATED, 412)
	profile.raise_best(ProgressMetrics.ENDLESS_BEST_SECONDS, 377)
	profile.add_to_set(ProgressMetrics.SURVIVAL_VICTORY_CHARACTERS, &"gunslinger")
	profile.grant_achievement(&"first_run_completed")
	profile.grant_unlock(&"character.future_test")
	profile.revision = 3
	return profile


func _patched(text: String, key: String, value: Variant) -> String:
	var data: Dictionary = JSON.parse_string(text)
	if typeof(value) == TYPE_NIL:
		data.erase(key)
	else:
		data[key] = value
	return JSON.stringify(data)


# ------------------------------------------------------------- identity --

func _test_identity() -> void:
	check(local.is_local() and local.profile_id == "local" and local.account.is_empty(), "the offline profile is 'local'")
	var account := ProfileOwner.for_account("platform", "123456789")
	check(account != null and account.profile_id == "platform_123456789" and not account.is_local(),
		"a future platform account gets its own isolated profile id")
	for bad: Array in [["local", "1"], ["platform", "../x"], ["Platform", "1"], ["platform", "12a"], ["platform", ""],
			["platform", "-5"], ["pl/at", "1"]]:
		check(ProfileOwner.for_account(String(bad[0]), String(bad[1])) == null, "invalid owner refused: %s" % str(bad))
	for good in ["local", "platform_1", "a"]:
		check(ProfileOwner.is_valid_profile_id(good), "valid profile id: " + good)
	for bad_id in ["", "Local", "../evil", "a/b", "a.b", "1abc", "a b"]:
		check(not ProfileOwner.is_valid_profile_id(bad_id), "invalid profile id refused: " + bad_id)
	check(ProfileStore.default_root(local) == "user://profiles/local", "default profile folder")
	for root_ok in ["user://profiles/local", "res://tests/output/progression_profiles/case"]:
		check(ProfileStore.is_safe_root(root_ok), "safe root accepted: " + root_ok)
	for root_bad in ["user://profiles", "user://profiles/", "user://profiles/../x", "user://other/local",
			"res://tests/output", "res://data/progression", "C:/profiles/local", "user://profiles/Local",
			"user://profiles/local/", "user://profiles/a\\b"]:
		check(not ProfileStore.is_safe_root(root_bad), "unsafe root refused: " + root_bad)
	var unsafe := MemoryProfileStore.new(local, "user://profiles/../escape")
	check(not unsafe.root_valid and unsafe.save_profile(ProfileData.create(local)) != OK and unsafe.files.is_empty(),
		"an unsafe store root refuses every save")
	var store := MemoryProfileStore.new(local)
	check(store.save_profile(ProfileData.create(account)) == ERR_UNAUTHORIZED and store.files.is_empty(),
		"a store never writes another owner's profile")


# ---------------------------------------------------------------- codec --

func _test_codec_roundtrip() -> void:
	var profile := _sample_profile()
	profile.grant_achievement(&"future_unknown_achievement")
	var text := ProfileCodec.encode(profile)
	check(text == ProfileCodec.encode(profile), "encoding is deterministic")
	var parsed: Variant = JSON.parse_string(text)
	check(parsed is Dictionary and String(parsed.get("format", "")) == ProfileCodec.FORMAT \
		and int(parsed.get("schema_version", 0)) == 1, "plain JSON with format marker and schema version")
	var decoded := ProfileCodec.decode(text, local)
	check(int(decoded.status) == ProfileCodec.Status.OK and int(decoded.rejected) == 0, "round trip decodes cleanly")
	var copy: ProfileData = decoded.profile
	check(copy != null and copy.equals(profile), "round trip preserves every value")
	check(copy.has_achievement(&"future_unknown_achievement") and copy.has_unlock(&"character.future_test"),
		"unknown (future or removed) ids are preserved")
	check(copy.set_has(ProgressMetrics.SURVIVAL_VICTORY_CHARACTERS, &"gunslinger"), "sets survive the round trip")


func _test_codec_rejects_bad_input() -> void:
	var good := ProfileCodec.encode(_sample_profile())
	var invalid_texts := {
		"empty": "",
		"whitespace": "   \n",
		"truncated": good.substr(0, int(good.length() * 0.6)),
		"array root": "[1, 2, 3]",
		"string root": "\"profile\"",
		"wrong format": "{\"format\": \"other\", \"schema_version\": 1}",
		"numeric format": "{\"format\": 7, \"schema_version\": 1}",
		"string version": _patched(good, "schema_version", "1"),
		"zero version": _patched(good, "schema_version", 0),
		"fraction version": _patched(good, "schema_version", 1.5),
		"negative revision": _patched(good, "revision", -1),
		"missing owner": _patched(good, "owner", null),
		"bad profile id": _patched(good, "profile_id", "../evil"),
	}
	for label: String in invalid_texts:
		var result := ProfileCodec.decode(String(invalid_texts[label]), local)
		check(int(result.status) == ProfileCodec.Status.INVALID and result.profile == null, "invalid input rejected: " + label)
	var data: Dictionary = JSON.parse_string(good)
	data["counters"] = {"runs_completed": "5", "enemies_defeated": 1.5, "BAD KEY": 3, "survival_victories": 2,
		"negative": -1, "huge": 1e12}
	data["sets"] = {"survival_victory_characters": ["gunslinger", 5, "gunslinger", "Bad Id"], "not_a_list": "x"}
	data["achievements"] = {"zero_order": 0, "first_run_completed": 7, "Bad": 1}
	data["grant_sequence"] = 2
	var result := ProfileCodec.decode(JSON.stringify(data), local)
	var profile: ProfileData = result.profile
	check(int(result.status) == ProfileCodec.Status.OK and profile != null, "a damaged entry does not invalidate the file")
	if profile == null:
		return
	check(profile.counters == {"survival_victories": 2}, "only finite integral in-range counters are kept (%s)" % str(profile.counters))
	check(profile.get_set(ProgressMetrics.SURVIVAL_VICTORY_CHARACTERS) == PackedStringArray(["gunslinger"]),
		"set entries are type-checked and deduplicated")
	check(profile.achievements == {"first_run_completed": 7}, "grant records need a positive order and a valid id")
	check(profile.grant_sequence == 7, "the grant counter is repaired to stay ahead of every grant")
	check(int(result.rejected) >= 10, "rejected entries are counted (%d)" % int(result.rejected))
	var infinite := "{\"format\":\"undead_dunes.profile\",\"schema_version\":1,\"profile_id\":\"local\"," \
		+ "\"owner\":{\"kind\":\"local\",\"account\":\"\"},\"revision\":1," \
		+ "\"counters\":{\"runs_completed\":1e400,\"enemies_defeated\":5}}"
	var bounded := ProfileCodec.decode(infinite, local)
	check(int(bounded.status) == ProfileCodec.Status.OK and (bounded.profile as ProfileData).counters == {"enemies_defeated": 5},
		"an infinite number is rejected, the rest is kept")
	var many := {}
	for index in range(ProfileData.MAX_COUNTERS + 40):
		many["counter_%03d" % index] = 1
	data = JSON.parse_string(good)
	data["counters"] = many
	var crowded: ProfileData = ProfileCodec.decode(JSON.stringify(data), local).profile
	check(crowded != null and crowded.counters.size() == ProfileData.MAX_COUNTERS, "collections are bounded")


func _test_versioning() -> void:
	var good := ProfileCodec.encode(_sample_profile())
	var future := ProfileCodec.decode(_patched(good, "schema_version", ProfileCodec.SCHEMA_VERSION + 1), local)
	check(int(future.status) == ProfileCodec.Status.FUTURE_SCHEMA and future.profile == null,
		"a newer schema is never interpreted")
	var other := ProfileOwner.for_account("platform", "42")
	var foreign := ProfileCodec.decode(good, other)
	check(int(foreign.status) == ProfileCodec.Status.FOREIGN_OWNER and foreign.profile == null,
		"another owner's profile is refused")
	check(int(ProfileCodec.decode(_patched(good, "profile_id", "platform_42"), local).status) == ProfileCodec.Status.FOREIGN_OWNER,
		"a copied profile id cannot claim the local profile")


# ------------------------------------------------------------- store/disk --

func _test_store_roundtrip() -> void:
	var store = _fixture_store("roundtrip")
	var loaded: Dictionary = store.load_profile()
	check(int(loaded.status) == ProfileStore.LoadStatus.EMPTY and (loaded.profile as ProfileData).is_empty_progress(),
		"a missing profile starts clean")
	check(not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(store.root)), "loading never creates a folder or file")
	var profile := _sample_profile()
	profile.revision = 1
	check(store.save_profile(profile) == OK, "first save")
	check(FileAccess.file_exists(store.path_of(ProfileStore.Copy.PRIMARY)) and not FileAccess.file_exists(store.path_of(ProfileStore.Copy.TEMP)) \
		and not FileAccess.file_exists(store.path_of(ProfileStore.Copy.BACKUP)), "first save leaves only the primary copy")
	profile.add_counter(ProgressMetrics.RUNS_COMPLETED, 1)
	profile.revision = 2
	check(store.save_profile(profile) == OK, "second save")
	var backup: Dictionary = store.classify(store.path_of(ProfileStore.Copy.BACKUP))
	check(int(backup.state) == ProfileStore.FileState.VALID and int(backup.revision) == 1, "the previous copy became the backup")
	loaded = store.load_profile()
	check(int(loaded.status) == ProfileStore.LoadStatus.LOADED and (loaded.profile as ProfileData).equals(profile),
		"reload returns exactly what was saved")
	store.wipe()


func _test_store_recovery() -> void:
	var store = _fixture_store("recovery")
	var good := _sample_profile()
	good.revision = 4
	var corrupt := "{\"format\": \"undead_dunes.profile\", \"schema_vers"
	store.write_raw(ProfileStore.PRIMARY_FILE, corrupt)
	store.write_raw(ProfileStore.BACKUP_FILE, ProfileCodec.encode(good))
	var loaded: Dictionary = store.load_profile()
	check(int(loaded.status) == ProfileStore.LoadStatus.RECOVERED and int(loaded.source) == ProfileStore.Copy.BACKUP \
		and (loaded.profile as ProfileData).equals(good), "a truncated primary recovers the last-known-good backup")
	var next: ProfileData = (loaded.profile as ProfileData).duplicate_profile()
	next.revision = 5
	check(store.save_profile(next) == OK, "saving after recovery works")
	check(store.read_raw("profile.unreadable.1.json") == corrupt, "the unreadable primary is kept aside, byte for byte")
	var kept: Dictionary = store.classify(store.path_of(ProfileStore.Copy.BACKUP))
	check(int(kept.state) == ProfileStore.FileState.VALID and int(kept.revision) == 4, "the good backup was not replaced by damaged data")
	check(int(store.classify(store.path_of(ProfileStore.Copy.PRIMARY)).revision) == 5, "the new primary is current")
	store.wipe()
	# Oversized and wrong-type files without a backup: fresh profile, untouched.
	for case_text: String in ["x".repeat(ProfileStore.MAX_BYTES + 10), "[1, 2]", "{\"format\": \"undead_dunes.profile\"}"]:
		store.write_raw(ProfileStore.PRIMARY_FILE, case_text)
		loaded = store.load_profile()
		check(int(loaded.status) == ProfileStore.LoadStatus.UNREADABLE and (loaded.profile as ProfileData).is_empty_progress(),
			"an unreadable file without backup starts a fresh profile (%d bytes)" % case_text.length())
		check(store.read_raw(ProfileStore.PRIMARY_FILE) == case_text, "loading never modifies the unreadable file")
		store.wipe()
	# A newer schema and a foreign owner are protected from overwriting.
	var newer := _patched(ProfileCodec.encode(good), "schema_version", ProfileCodec.SCHEMA_VERSION + 1)
	store.write_raw(ProfileStore.PRIMARY_FILE, newer)
	check(int(store.load_profile().status) == ProfileStore.LoadStatus.FUTURE_SCHEMA, "a newer file loads as FUTURE_SCHEMA")
	check(store.save_profile(_sample_profile()) == ERR_UNAUTHORIZED and store.read_raw(ProfileStore.PRIMARY_FILE) == newer,
		"a newer file is never overwritten")
	store.wipe()
	var foreign_text := ProfileCodec.encode(ProfileData.create(ProfileOwner.for_account("platform", "77")))
	store.write_raw(ProfileStore.PRIMARY_FILE, foreign_text)
	check(int(store.load_profile().status) == ProfileStore.LoadStatus.FOREIGN_OWNER, "a foreign file loads as FOREIGN_OWNER")
	check(store.save_profile(_sample_profile()) == ERR_UNAUTHORIZED and store.read_raw(ProfileStore.PRIMARY_FILE) == foreign_text,
		"a foreign file is never overwritten")
	store.wipe()
	# Quarantine is bounded: the first three unreadable copies are kept.
	for attempt in range(ProfileStore.MAX_QUARANTINE + 1):
		store.write_raw(ProfileStore.PRIMARY_FILE, "broken %d" % attempt)
		var fresh := ProfileData.create(local)
		fresh.revision = attempt + 1
		check(store.save_profile(fresh) == OK, "save over unreadable file %d" % attempt)
	check(store.read_raw("profile.unreadable.1.json") == "broken 0" and store.read_raw("profile.unreadable.3.json") == "broken 2" \
		and not FileAccess.file_exists(store.root.path_join("profile.unreadable.4.json")), "quarantine keeps at most three files")
	store.wipe()


func _test_interrupted_writes() -> void:
	var store = _fixture_store("interrupted")
	var first := _sample_profile()
	first.revision = 1
	check(store.save_profile(first) == OK, "baseline save")
	# Crash while rotating the old primary into the backup slot.
	var second := first.duplicate_profile()
	second.add_counter(ProgressMetrics.RUNS_COMPLETED, 1)
	second.revision = 2
	store.fail_rename_call = store.rename_calls + 1
	check(store.save_profile(second) != OK, "an interrupted rotation reports failure")
	check(int(store.classify(store.path_of(ProfileStore.Copy.PRIMARY)).revision) == 1 \
		and int(store.classify(store.path_of(ProfileStore.Copy.TEMP)).revision) == 2, "old primary and complete new temp both remain")
	var reopened = load(FAULTY_STORE).new(local, store.root)
	var loaded: Dictionary = reopened.load_profile()
	check(int(loaded.status) == ProfileStore.LoadStatus.RECOVERED and int(loaded.source) == ProfileStore.Copy.TEMP \
		and (loaded.profile as ProfileData).equals(second), "the next start recovers the newer verified temp copy")
	var third: ProfileData = (loaded.profile as ProfileData).duplicate_profile()
	third.revision = 3
	check(reopened.save_profile(third) == OK and not FileAccess.file_exists(reopened.path_of(ProfileStore.Copy.TEMP)),
		"the next save completes and clears the stale temp")
	# Crash while promoting the temp copy (no primary left on disk).
	var fourth := third.duplicate_profile()
	fourth.revision = 4
	reopened.fail_rename_call = reopened.rename_calls + 2
	check(reopened.save_profile(fourth) != OK, "an interrupted promotion reports failure")
	check(not FileAccess.file_exists(reopened.path_of(ProfileStore.Copy.PRIMARY)), "the promotion crash leaves no primary")
	var after_crash = load(FAULTY_STORE).new(local, store.root)
	loaded = after_crash.load_profile()
	check(int(loaded.status) == ProfileStore.LoadStatus.RECOVERED and (loaded.profile as ProfileData).revision == 4,
		"without a primary the verified temp copy (revision 4) wins over the backup")
	# A short or failed write never replaces anything.
	check(after_crash.save_profile(fourth) == OK, "the recovered copy saves normally")
	var fifth := fourth.duplicate_profile()
	fifth.revision = 5
	after_crash.truncate_next_write = true
	check(after_crash.save_profile(fifth) == ERR_FILE_CORRUPT, "a truncated temp write fails verification")
	check(not FileAccess.file_exists(after_crash.path_of(ProfileStore.Copy.TEMP)) \
		and int(after_crash.classify(after_crash.path_of(ProfileStore.Copy.PRIMARY)).revision) == 4,
		"the damaged temp is removed; the primary is untouched")
	after_crash.fail_writes = true
	check(after_crash.save_profile(fifth) != OK and int(after_crash.classify(after_crash.path_of(ProfileStore.Copy.PRIMARY)).revision) == 4,
		"a failed write changes nothing on disk")
	check(not String(after_crash.last_error).is_empty() and not String(after_crash.last_error).contains("://"),
		"the developer error names the step, never a path")
	store.wipe()


# ---------------------------------------------------------------- rules --

func _result(mode: StringName, character: StringName, victory: bool, requirement: bool, seconds: float = 120.0,
		kills: int = 50, bosses: int = 0) -> Dictionary:
	return {"character_id": character, "mode": mode, "victory": victory, "survival_requirement_met": requirement,
		"elapsed": seconds, "kills": kills, "bosses_defeated": bosses}


func _test_metrics() -> void:
	var profile := ProfileData.create(local)
	check(ProgressMetrics.apply_run_result(profile, _result(&"endless", &"gunslinger", true, true, 421.7, 90, 1)),
		"an Endless result changes statistics")
	check(profile.get_counter(ProgressMetrics.RUNS_COMPLETED) == 1 and profile.get_counter(ProgressMetrics.ENEMIES_DEFEATED) == 90 \
		and profile.get_counter(ProgressMetrics.SCHEDULED_BOSSES_DEFEATED) == 1 and profile.get_best(ProgressMetrics.ENDLESS_BEST_SECONDS) == 421,
		"runs, kills, scheduled bosses and the Endless best are counted")
	check(profile.get_counter(ProgressMetrics.SURVIVAL_VICTORIES) == 0, "Endless has no victory, even if a caller says so")
	ProgressMetrics.apply_run_result(profile, _result(&"survival", &"gunslinger", true, false))
	check(profile.get_counter(ProgressMetrics.SURVIVAL_VICTORIES) == 0, "a Survival 'victory' without the real requirement does not count")
	ProgressMetrics.apply_run_result(profile, _result(&"survival", &"desert_reaper", true, true, 300.0))
	check(profile.get_counter(ProgressMetrics.SURVIVAL_VICTORIES) == 1 \
		and profile.set_has(ProgressMetrics.SURVIVAL_VICTORY_CHARACTERS, &"desert_reaper"), "a verified Survival win counts once")
	ProgressMetrics.apply_run_result(profile, _result(&"endless", &"gunslinger", false, false, 100.0))
	check(profile.get_best(ProgressMetrics.ENDLESS_BEST_SECONDS) == 421, "a shorter run never lowers the best")
	var hostile := ProfileData.create(local)
	ProgressMetrics.apply_run_result(hostile, {"character_id": "Bad Id", "mode": 7, "elapsed": NAN, "kills": -5,
		"bosses_defeated": 1e30})
	check(hostile.get_counter(ProgressMetrics.ENEMIES_DEFEATED) == 0 \
		and hostile.get_counter(ProgressMetrics.SCHEDULED_BOSSES_DEFEATED) == ProgressMetrics.MAX_RUN_BOSSES \
		and hostile.set_size(ProgressMetrics.COMPLETED_RUN_CHARACTERS) == 0, "hostile run facts are bounded and invalid ids ignored")
	check(ProgressMetrics.apply_milestone(profile, ProgressMetrics.MILESTONE_CISTERN_TRIAL), "the trial milestone counts")
	check(not ProgressMetrics.apply_milestone(profile, ProgressMetrics.MILESTONE_CISTERN_TRIAL, &"extra"), "the trial milestone takes no subject")
	check(not ProgressMetrics.apply_milestone(profile, ProgressMetrics.MILESTONE_OPTIONAL_BOSS), "the optional boss milestone needs a boss id")
	check(ProgressMetrics.apply_milestone(profile, ProgressMetrics.MILESTONE_OPTIONAL_BOSS, &"thirsting_saint") \
		and profile.set_has(ProgressMetrics.OPTIONAL_BOSSES_DEFEATED, &"thirsting_saint"), "the optional boss milestone records the boss id")
	check(not ProgressMetrics.apply_milestone(profile, &"debug_kill"), "unknown milestones are refused")
	check(profile.get_counter(ProgressMetrics.SCHEDULED_BOSSES_DEFEATED) == 1, "optional and scheduled boss records stay separate")
	check(not profile.add_counter(&"Bad Key", 1) and not profile.add_counter(ProgressMetrics.RUNS_COMPLETED, 0) \
		and not profile.add_to_set(&"some_set", &"Bad Entry"), "the profile refuses invalid keys and amounts")
	profile.counters[String(ProgressMetrics.ENEMIES_DEFEATED)] = ProfileData.MAX_VALUE - 1
	profile.add_counter(ProgressMetrics.ENEMIES_DEFEATED, 50)
	check(profile.get_counter(ProgressMetrics.ENEMIES_DEFEATED) == ProfileData.MAX_VALUE, "counters saturate at the bound")


func _test_evaluation() -> void:
	var profile := ProfileData.create(local)
	var grants := ProgressionRules.evaluate(profile, shipped)
	check((grants.achievements as Array).is_empty() and (grants.unlocks as Array).is_empty(), "a fresh profile earns nothing")
	ProgressMetrics.apply_run_result(profile, _result(&"endless", &"gunslinger", false, false))
	grants = ProgressionRules.evaluate(profile, shipped)
	check(Array(grants.achievements) == [&"first_run_completed"], "the first finished run earns First Steps only")
	for character in [&"gunslinger", &"scattergunner", &"desert_reaper"]:
		ProgressMetrics.apply_run_result(profile, _result(&"survival", character, true, true, 300.0, 120, 1))
	grants = ProgressionRules.evaluate(profile, shipped)
	check(Array(grants.achievements) == [&"survival_victory", &"abomination_slain", &"survival_two_characters", &"survival_all_characters"],
		"a prerequisite chain resolves in one deterministic call (%s)" % str(grants.achievements))
	check((ProgressionRules.evaluate(profile, shipped).achievements as Array).is_empty(), "evaluation is idempotent")
	var order_before := int(profile.achievements["survival_all_characters"])
	ProgressionRules.evaluate(profile, shipped)
	check(int(profile.achievements["survival_all_characters"]) == order_before, "a grant is never re-ordered")
	var only_three := ProfileData.create(local)
	for character in [&"gunslinger", &"scattergunner", &"desert_reaper"]:
		only_three.add_to_set(ProgressMetrics.SURVIVAL_VICTORY_CHARACTERS, character)
	var chain := ProgressionCatalog.new()
	var chain_list: Array[AchievementDefinition] = [shipped.get_achievement(&"survival_all_characters")]
	chain.achievements = chain_list
	check((ProgressionRules.evaluate(only_three, chain).achievements as Array).is_empty(),
		"an unmet prerequisite blocks an achievement whose metric is reached")


func _test_idempotence_across_reloads() -> void:
	var store := MemoryProfileStore.new(local)
	var profile := ProfileData.create(local)
	ProgressMetrics.apply_run_result(profile, _result(&"survival", &"gunslinger", true, true, 300.0))
	ProgressMetrics.apply_milestone(profile, ProgressMetrics.MILESTONE_CISTERN_TRIAL)
	ProgressionRules.evaluate(profile, shipped)
	profile.grant_achievement(&"retired_achievement_from_old_data")
	profile.revision = 1
	check(store.save_profile(profile) == OK, "memory save")
	for reload in range(3):
		var loaded: ProfileData = store.load_profile().profile
		var grants := ProgressionRules.evaluate(loaded, shipped)
		check((grants.achievements as Array).is_empty() and loaded.achievements == profile.achievements \
			and loaded.grant_sequence == profile.grant_sequence, "reload %d grants nothing twice" % reload)
		check(loaded.has_achievement(&"retired_achievement_from_old_data"), "unknown historical ids survive reload %d" % reload)
		loaded.revision += 1
		store.save_profile(loaded)


# -------------------------------------------------------------- catalog --

func _achievement(achievement_id: StringName, metric: StringName, goal: int, prerequisites: Array = [],
		api_name: String = "") -> AchievementDefinition:
	var definition := AchievementDefinition.new()
	definition.id = achievement_id
	definition.display_name = "Name"
	definition.description = "Rule"
	definition.metric = metric
	definition.goal = goal
	for required: Variant in prerequisites:
		definition.prerequisites.append(StringName(required))
	definition.platform_api_name = api_name
	return definition


func _rule(rule_id: StringName, kind: UnlockDefinition.TargetKind, target: StringName, default_available: bool,
		required: Array = []) -> UnlockDefinition:
	var rule := UnlockDefinition.new()
	rule.id = rule_id
	rule.target_kind = kind
	rule.target_id = target
	rule.default_available = default_available
	for achievement_id: Variant in required:
		rule.required_achievements.append(StringName(achievement_id))
	return rule


func _expect_problem(problems: PackedStringArray, fragment: String) -> void:
	for problem in problems:
		if problem.contains(fragment):
			check(true, "catalog validation reports: " + fragment)
			return
	check(false, "catalog validation reports: %s (got %s)" % [fragment, str(problems)])


func _test_catalog_validation() -> void:
	var subject_on_counter := _achievement(&"subject_counter", ProgressMetrics.RUNS_COMPLETED, 1)
	subject_on_counter.subject = &"gunslinger"
	var subject_goal := _achievement(&"subject_goal", ProgressMetrics.OPTIONAL_BOSSES_DEFEATED, 2)
	subject_goal.subject = &"thirsting_saint"
	var achievements: Array[AchievementDefinition] = [
		_achievement(&"alpha", ProgressMetrics.RUNS_COMPLETED, 1, [&"beta"], "ACH_ALPHA"),
		_achievement(&"beta", ProgressMetrics.RUNS_COMPLETED, 1, [&"alpha"], "ACH_ALPHA"),
		_achievement(&"dup", ProgressMetrics.RUNS_COMPLETED, 1),
		_achievement(&"dup", ProgressMetrics.RUNS_COMPLETED, 2),
		_achievement(&"self_ref", ProgressMetrics.RUNS_COMPLETED, 1, [&"self_ref"]),
		_achievement(&"ghost_prereq", ProgressMetrics.RUNS_COMPLETED, 1, [&"does_not_exist"]),
		_achievement(&"bad_metric", &"loosely_interpreted.expression", 1),
		_achievement(&"zero_goal", ProgressMetrics.RUNS_COMPLETED, 0),
		_achievement(&"huge_goal", ProgressMetrics.RUNS_COMPLETED, AchievementDefinition.MAX_GOAL + 1),
		_achievement(&"Bad Id", ProgressMetrics.RUNS_COMPLETED, 1),
		_achievement(&"bad_api", ProgressMetrics.RUNS_COMPLETED, 1, [], "lowercase-api"),
		subject_on_counter,
		subject_goal,
	]
	var maps: Array[MapDefinition] = [load("res://data/maps/desert_dunes.tres") as MapDefinition]
	var rules: Array[UnlockDefinition] = [
		_rule(&"character.gunslinger", UnlockDefinition.TargetKind.CHARACTER, &"gunslinger", false, [&"alpha"]),
		_rule(&"character.default_with_req", UnlockDefinition.TargetKind.CHARACTER, &"scattergunner", true, [&"alpha"]),
		_rule(&"character.impossible", UnlockDefinition.TargetKind.CHARACTER, &"desert_reaper", false),
		_rule(&"character.ghost_req", UnlockDefinition.TargetKind.CHARACTER, &"dust_ranger", false, [&"nope"]),
		_rule(&"character.duplicate_target", UnlockDefinition.TargetKind.CHARACTER, &"dust_ranger", false, [&"alpha"]),
		_rule(&"starting_map.cistern", UnlockDefinition.TargetKind.STARTING_MAP, &"sunken_cistern", false, [&"alpha"]),
		_rule(&"starting_map.desert_dunes", UnlockDefinition.TargetKind.STARTING_MAP, &"desert_dunes", false, [&"alpha"]),
	]
	var catalog := ProgressionCatalog.new()
	catalog.achievements = achievements
	catalog.starting_maps = maps
	catalog.unlocks = rules
	var problems := catalog.validate([&"gunslinger", &"scattergunner", &"desert_reaper"])
	for fragment in ["dup: duplicate id", "duplicate platform_api_name", "prerequisite cycle", "lists itself",
			"unknown prerequisite does_not_exist", "unsupported metric", "goal must be", "id must be a stable",
			"UPPER_SNAKE_CASE", "a subject needs a SET metric", "subject achievement must use goal 1",
			"default content cannot also list requirements", "locked content needs at least one required achievement",
			"unknown required achievement nope", "another rule already targets dust_ranger",
			"sunken_cistern is not a listed starting map", "unknown character dust_ranger",
			"at least one starting map must be available by default"]:
		_expect_problem(problems, fragment)
	var gate_list: Array[AchievementDefinition] = [_achievement(&"gate", ProgressMetrics.RUNS_COMPLETED, 1)]
	var only_rule: Array[UnlockDefinition] = [_rule(&"character.only", UnlockDefinition.TargetKind.CHARACTER, &"only", false, [&"gate"])]
	var all_locked := ProgressionCatalog.new()
	all_locked.achievements = gate_list
	all_locked.unlocks = only_rule
	_expect_problem(all_locked.validate([&"only"]), "at least one character must be available by default")


func _test_shipped_catalog() -> void:
	check(shipped != null, "the shipped catalog loads")
	var ids: Array = []
	for definition: CharacterDefinition in Characters.DEFINITIONS:
		ids.append(definition.id)
	var problems := shipped.validate(ids)
	check(problems.is_empty(), "the shipped catalog validates cleanly %s" % str(problems))
	# The ten original achievements stay registered first, in their original
	# order; Combat and Identity appends four (never inserted or renamed).
	var original_ids: Array[StringName] = [&"first_run_completed", &"survival_victory", &"abomination_slain",
		&"cistern_trial_cleared", &"thirsting_saint_defeated", &"survival_two_characters", &"survival_all_characters",
		&"enemies_defeated_1000", &"runs_completed_10", &"endless_ten_minutes"]
	var appended_ids: Array[StringName] = [&"carrion_vultures_defeated_25", &"burrowing_scorpions_defeated_25",
		&"forgotten_shelter_found", &"forgotten_shelter_both_identities"]
	var shipped_ids: Array[StringName] = []
	for definition in shipped.achievements:
		shipped_ids.append(definition.id)
	check(shipped_ids.slice(0, original_ids.size()) == original_ids, "the ten original shipped achievements keep their ids and order")
	check(shipped_ids.slice(original_ids.size()) == appended_ids, "the Combat and Identity achievements are appended")
	var api_names := {}
	for definition in shipped.achievements:
		check(not definition.description.is_empty() and definition.goal <= 1000, "%s states a finite rule" % definition.id)
		check(AchievementDefinition.is_valid_api_name(definition.platform_api_name), "%s has an optional platform API name" % definition.id)
		api_names[definition.platform_api_name] = true
	check(api_names.size() == shipped.achievements.size(), "platform API names are unique")
	var fresh := ProfileData.create(local)
	for character_id: StringName in ids:
		var rule := shipped.find_unlock(UnlockDefinition.TargetKind.CHARACTER, character_id)
		check(rule != null and rule.default_available, "%s has an explicit default-access rule" % character_id)
		check(UnlockPolicy.is_available(shipped, fresh, UnlockDefinition.TargetKind.CHARACTER, character_id),
			"%s is available on a fresh profile" % character_id)
	check(shipped.starting_maps.size() == 1 and shipped.starting_maps[0].id == &"desert_dunes", "the Desert Dunes is the only starting world")
	check(shipped.get_starting_map(&"sunken_cistern") == null \
		and shipped.find_unlock(UnlockDefinition.TargetKind.STARTING_MAP, &"sunken_cistern") == null,
		"the Sunken Cistern map is not a starting world and has no lock")
	check(UnlockPolicy.is_available(shipped, fresh, UnlockDefinition.TargetKind.STARTING_MAP, &"desert_dunes"), "the starting world is available")
	var cistern_map: MapDefinition = load("res://data/maps/sunken_cistern.tres")
	var cistern_area: AreaDefinition = load("res://data/areas/cistern.tres")
	check(cistern_map.id == &"sunken_cistern" and cistern_area.id == &"cistern", "map ids and area ids are distinct namespaces")


func _future_catalog() -> ProgressionCatalog:
	# Test-only future content: a character and a starting world that do not
	# exist in the game. They are never listed by the real menus.
	var catalog := ProgressionCatalog.new()
	catalog.achievements = shipped.achievements.duplicate()
	var rules: Array[UnlockDefinition] = []
	rules.append_array(shipped.unlocks)
	rules.append(_rule(&"character.dust_ranger", UnlockDefinition.TargetKind.CHARACTER, &"dust_ranger", false, [&"survival_victory"]))
	rules.append(_rule(&"starting_map.test_badlands", UnlockDefinition.TargetKind.STARTING_MAP, &"test_badlands", false,
		[&"cistern_trial_cleared", &"first_run_completed"]))
	catalog.unlocks = rules
	var badlands := (load("res://data/maps/desert_dunes.tres") as MapDefinition).duplicate() as MapDefinition
	badlands.id = &"test_badlands"
	badlands.display_name = "Test Badlands"
	var maps: Array[MapDefinition] = []
	maps.append_array(shipped.starting_maps)
	maps.append(badlands)
	catalog.starting_maps = maps
	return catalog


func _test_future_unlocks() -> void:
	var catalog := _future_catalog()
	check((load("res://data/maps/desert_dunes.tres") as MapDefinition).id == &"desert_dunes", "duplicating a map never edits the shared resource")
	check(catalog.validate([&"gunslinger", &"scattergunner", &"desert_reaper", &"dust_ranger"]).is_empty(),
		"a future lock validates against its future character")
	var profile := ProfileData.create(local)
	var character := UnlockDefinition.TargetKind.CHARACTER
	var world := UnlockDefinition.TargetKind.STARTING_MAP
	check(not UnlockPolicy.is_available(catalog, profile, character, &"dust_ranger"), "the future character starts locked")
	var missing := UnlockPolicy.missing_requirements(catalog, profile, character, &"dust_ranger")
	check(missing.size() == 1 and missing[0].id == &"survival_victory", "its requirement is named")
	check(not UnlockPolicy.is_available(catalog, profile, world, &"test_badlands"), "the future starting world starts locked")
	var ordered: Array[StringName] = [&"dust_ranger", &"gunslinger"]
	check(UnlockPolicy.first_available(catalog, profile, character, ordered) == 1, "a locked first choice falls back to the next available one")
	ProgressMetrics.apply_run_result(profile, _result(&"survival", &"gunslinger", true, true, 300.0))
	var grants := ProgressionRules.evaluate(profile, catalog)
	check(Array(grants.unlocks) == [&"character.dust_ranger"] and profile.has_unlock(&"character.dust_ranger"),
		"the real rule records the unlock once")
	check(UnlockPolicy.is_available(catalog, profile, character, &"dust_ranger"), "the future character is available afterwards")
	check(not UnlockPolicy.is_available(catalog, profile, world, &"test_badlands"), "a partly met rule stays locked")
	ProgressMetrics.apply_milestone(profile, ProgressMetrics.MILESTONE_CISTERN_TRIAL)
	grants = ProgressionRules.evaluate(profile, catalog)
	check(Array(grants.unlocks) == [&"starting_map.test_badlands"], "the starting world unlocks once every requirement is earned")
	# Later data changes never revoke a recorded unlock.
	var stricter := _future_catalog()
	stricter.unlocks[stricter.unlocks.size() - 2] = _rule(&"character.dust_ranger", character, &"dust_ranger", false, [&"runs_completed_10"])
	check(UnlockPolicy.is_available(stricter, profile, character, &"dust_ranger"), "a recorded unlock is never revoked")


func _test_random_selection() -> void:
	var catalog := _future_catalog()
	var profile := ProfileData.create(local)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	var candidates: Array[StringName] = [&"gunslinger", &"dust_ranger", &"scattergunner"]
	var seen := {}
	for draw in range(200):
		seen[UnlockPolicy.pick_random_available(catalog, profile, UnlockDefinition.TargetKind.CHARACTER, candidates, rng)] = true
	check(not seen.has(&"dust_ranger") and seen.has(&"gunslinger") and seen.has(&"scattergunner") and seen.size() == 2,
		"random selection only returns available content")
	var locked_only: Array[StringName] = [&"dust_ranger"]
	check(UnlockPolicy.pick_random_available(catalog, profile, UnlockDefinition.TargetKind.CHARACTER, locked_only, rng) == &"",
		"random selection returns nothing when nothing is available")


# ----------------------------------------------------------- run record --

func _test_run_record() -> void:
	var calls: Array = []
	var sink := func(_run: ProgressRun, kind: StringName, payload: Dictionary) -> bool:
		calls.append([kind, payload])
		return true
	var record := ProgressRun.new(7, {"character_id": &"gunslinger", "mode": &"survival", "starting_map_id": &"desert_dunes",
		"eligible": true}, sink)
	check(record.is_active() and record.generation == 7 and record.character_id == &"gunslinger", "a run freezes its facts")
	check(record.record_milestone(ProgressMetrics.MILESTONE_CISTERN_TRIAL), "a milestone is delivered")
	check(not record.record_milestone(ProgressMetrics.MILESTONE_CISTERN_TRIAL), "the same milestone is refused within the run")
	check(not record.record_milestone(&"made_up"), "an unknown milestone is refused")
	check(record.finish({"victory": true, "character_id": &"desert_reaper"}), "the first result is delivered")
	var payload: Dictionary = calls[calls.size() - 1][1]
	check(payload.character_id == &"gunslinger", "the frozen character wins over a late caller value")
	check(not record.finish({"victory": true}) and not record.abandon() \
		and not record.record_milestone(ProgressMetrics.MILESTONE_OPTIONAL_BOSS, &"late_boss"), "FINISHED is terminal")
	check(calls.size() == 2 and record.rejected_calls == 4, "exactly two facts reached the sink")
	calls.clear()
	var tainted := ProgressRun.new(8, {"eligible": false, "taint_reason": "debug_fixture"}, sink)
	check(tainted.is_tainted() and tainted.taint_reasons.has("debug_fixture"), "an ineligible run is tainted")
	check(not tainted.record_milestone(ProgressMetrics.MILESTONE_CISTERN_TRIAL) and not tainted.finish({"victory": true}),
		"a tainted run reports nothing as committed")
	check(calls.size() == 1 and calls[0][0] == ProgressRun.KIND_ABANDON, "a tainted run only releases its slot")
	var abandoned := ProgressRun.new(9, {}, sink)
	check(abandoned.abandon() and not abandoned.finish({"victory": true}) and abandoned.state == ProgressRun.State.ABANDONED,
		"an abandoned run never commits a result")


# -------------------------------------------------------------- service --

func _test_service() -> void:
	var gp: Node = root.get_node("GameProgress")
	var outer_state: int = gp.state
	var outer_profile: Variant = gp.profile
	var outer_store: Variant = gp.store
	var store = load(FAULTY_MEMORY_STORE).new(local)
	var provider = load(FAKE_PROVIDER).new()
	provider.start()
	provider.poll(0.016)
	gp.begin_debug_lease({"store": store, "provider": provider})
	check(gp.has_debug_lease() and gp.store == store and int(gp.state) == 1, "a lease swaps in the temporary store (READY)")
	check(not gp.notifications_enabled, "notifications are off under a lease unless requested")
	var saves_before: int = gp.saves_completed
	var run: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"survival", "starting_map_id": &"desert_dunes",
		"eligible": true})
	check(gp.get_active_run() == run and run.is_active(), "begin_run creates the active record")
	check(run.record_milestone(ProgressMetrics.MILESTONE_CISTERN_TRIAL), "a milestone commits immediately")
	check(gp.is_achievement_earned(&"cistern_trial_cleared"), "the milestone achievement is earned before the run ends")
	check(run.finish({"victory": true, "survival_requirement_met": true, "elapsed": 300.0, "kills": 120, "bosses_defeated": 1}),
		"the result commits once")
	check(int(store.writes) == 0 and gp.dirty, "nothing is written inside the same frame")
	await process_frame
	await process_frame
	check(int(store.writes) == 1 and int(gp.saves_completed) == saves_before + 1 and not gp.dirty,
		"milestone and result share ONE batched save")
	for achievement_id in [&"first_run_completed", &"survival_victory", &"abomination_slain", &"cistern_trial_cleared"]:
		check(gp.is_achievement_earned(achievement_id), "earned: %s" % achievement_id)
	check(provider.queued.has("ACH_FIRST_STEPS") and provider.queued.has("ACH_INTO_THE_DEPTHS") and int(gp.platform_requests) >= 4,
		"earned achievements are mirrored only to a READY provider")
	check(not provider.is_achievement_confirmed("ACH_FIRST_STEPS") and gp.is_achievement_earned(&"first_run_completed"),
		"the local grant never waits for a platform confirmation")
	var runs_now: int = gp.get_profile().get_counter(ProgressMetrics.RUNS_COMPLETED)
	var rejected_before: int = gp.rejected_facts
	check(not run.finish({"victory": true}), "a duplicate result is refused by the record")
	var stale := ProgressRun.new(run.generation, {"character_id": &"gunslinger", "mode": &"endless", "eligible": true},
		Callable(gp, "_on_run_fact"))
	check(not stale.finish({"victory": false}) and int(gp.rejected_facts) == rejected_before + 1,
		"a record that is not the active run is rejected")
	check(gp.get_profile().get_counter(ProgressMetrics.RUNS_COMPLETED) == runs_now, "duplicates never count twice")
	# A tainted run changes nothing and asks no platform.
	var queued_before: int = provider.queued.size()
	var tainted: ProgressRun = gp.begin_run({"character_id": &"desert_reaper", "mode": &"survival", "eligible": false,
		"taint_reason": "debug_fixture"})
	tainted.record_milestone(ProgressMetrics.MILESTONE_OPTIONAL_BOSS, &"thirsting_saint")
	tainted.finish({"victory": true, "survival_requirement_met": true, "elapsed": 300.0, "kills": 999})
	await process_frame
	check(gp.get_profile().get_counter(ProgressMetrics.RUNS_COMPLETED) == runs_now and not gp.is_achievement_earned(&"thirsting_saint_defeated") \
		and provider.queued.size() == queued_before and int(store.writes) == 1, "a tainted run commits nothing and requests nothing")
	# Abandoned runs keep milestones but add no run-end statistics.
	var left: ProgressRun = gp.begin_run({"character_id": &"scattergunner", "mode": &"endless", "eligible": true})
	left.record_milestone(ProgressMetrics.MILESTONE_OPTIONAL_BOSS, &"thirsting_saint")
	left.abandon()
	await process_frame
	check(gp.is_achievement_earned(&"thirsting_saint_defeated") and gp.get_profile().get_counter(ProgressMetrics.RUNS_COMPLETED) == runs_now,
		"leaving a run keeps its verified milestone and adds no result")
	# Save failure: progress stays in memory, the state says so, a retry works.
	store.fail_writes = true
	var failing: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "eligible": true})
	failing.finish({"victory": false, "elapsed": 650.0, "kills": 10})
	await process_frame
	check(int(gp.state) == 2 and gp.dirty and gp.get_profile().get_best(ProgressMetrics.ENDLESS_BEST_SECONDS) == 650,
		"a failed save keeps progress in memory (SAVE_FAILED)")
	check(gp.is_achievement_earned(&"endless_ten_minutes"), "achievements earned during a failed save are kept")
	var status: Dictionary = gp.get_status()
	check(String(status.message).begins_with("Progress could not be saved") and bool(status.warning),
		"the status line explains the failure without a path")
	store.fail_writes = false
	check(gp.flush_now() and int(gp.state) == 1 and not gp.dirty, "the retry saves and returns to READY")
	var reread: ProfileData = store.load_profile().profile
	check(reread.get_best(ProgressMetrics.ENDLESS_BEST_SECONDS) == 650 and reread.has_achievement(&"endless_ten_minutes"),
		"the retried save contains everything earned meanwhile")
	gp.end_debug_lease()
	check(int(gp.state) == outer_state and gp.profile == outer_profile and gp.store == outer_store and not gp.has_debug_lease(),
		"ending the lease restores the previous state and profile untouched")
	# A newer profile file is read-only: never written, progress kept in memory.
	var future_store := MemoryProfileStore.new(local)
	var newer := _patched(ProfileCodec.encode(_sample_profile()), "schema_version", ProfileCodec.SCHEMA_VERSION + 1)
	future_store.files[future_store.path_of(ProfileStore.Copy.PRIMARY)] = newer
	gp.begin_debug_lease({"store": future_store})
	check(int(gp.state) == 3 and gp.is_read_only(), "a newer profile puts the service into READ_ONLY")
	var reader: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "eligible": true})
	reader.finish({"victory": false, "elapsed": 30.0, "kills": 3})
	await process_frame
	check(future_store.writes == 0 and String(future_store.files[future_store.path_of(ProfileStore.Copy.PRIMARY)]) == newer \
		and not gp.flush_now(), "READ_ONLY never writes or replaces the newer file")
	check(gp.get_profile().get_counter(ProgressMetrics.RUNS_COMPLETED) == 1 and bool(gp.get_status().warning),
		"this session's progress stays in memory and the status warns")
	gp.end_debug_lease()
	# An unreadable file starts fresh and says so; nothing is written on load.
	var broken_store := MemoryProfileStore.new(local)
	broken_store.files[broken_store.path_of(ProfileStore.Copy.PRIMARY)] = "{not json"
	gp.begin_debug_lease({"store": broken_store})
	check(int(gp.state) == 1 and gp.get_profile().is_empty_progress() and broken_store.writes == 0 \
		and String(gp.get_status().message).begins_with("The progress file could not be read"),
		"an unreadable profile starts fresh and nothing is written")
	gp.end_debug_lease()
	check(int(gp.state) == outer_state and gp.profile == outer_profile, "leases leave no fake progress behind")
