extends SceneTree

# A recovered temp can be the sole/newest durable copy. A second failed
# save must not overwrite and delete it before preserving that recovery.
var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL: ", label)

func run() -> void:
	var owner := ProfileOwner.local_owner()
	for older_primary in [false, true]:
		for fail_kind in ["truncated", "unwritable", "promotion", "wrong_data"]:
			var store = load("res://tests/fixtures/faulty_memory_profile_store.gd").new(owner)
			var recovered := ProfileData.create(owner)
			recovered.revision = 7
			recovered.add_counter(ProgressMetrics.RUNS_COMPLETED, 7)
			store.files[store.path_of(ProfileStore.Copy.TEMP)] = ProfileCodec.encode(recovered)
			if older_primary:
				var old := ProfileData.create(owner)
				old.revision = 2
				old.add_counter(ProgressMetrics.RUNS_COMPLETED, 2)
				store.files[store.path_of(ProfileStore.Copy.PRIMARY)] = ProfileCodec.encode(old)
			var next := recovered.duplicate_profile()
			next.revision = 8
			next.add_counter(ProgressMetrics.RUNS_COMPLETED, 1)
			if fail_kind == "truncated":
				store.truncate_next_write = true
			elif fail_kind == "unwritable":
				store.fail_writes = true
			elif fail_kind == "wrong_data":
				store.alter_next_write = true
			else:
				store.fail_rename_call = 1
			check(store.save_profile(next) != OK, "injected save failed: %s/%s" % [older_primary, fail_kind])
			var loaded: Dictionary = store.load_profile()
			var durable: ProfileData = loaded.profile
			check(durable.revision >= recovered.revision and durable.get_counter(ProgressMetrics.RUNS_COMPLETED) >= 7,
				"latest recovered progress survives: %s/%s" % [older_primary, fail_kind])
	print("PROGRESSION RECOVERY EDGES checks=", checks, " failures=", failures)
	quit(1 if failures else 0)
