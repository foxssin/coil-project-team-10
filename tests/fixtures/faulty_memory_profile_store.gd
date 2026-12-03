extends MemoryProfileStore

# ---------------------------------------------------------------------------
# Test-only, IN-MEMORY ProfileStore with failure injection, for service and
# scene tests that must never touch a disk. Same switches as
# tests/fixtures/faulty_profile_store.gd:
#   fail_writes, truncate_next_write, fail_rename_call (1-based)
# Never referenced by production code.
# ---------------------------------------------------------------------------

var fail_writes := false
var truncate_next_write := false
var alter_next_write := false
var fail_rename_call := -1
var rename_calls := 0


func _init(profile_owner: ProfileOwner = null, root_dir: String = "") -> void:
	super(profile_owner, root_dir)


func _write_text(path: String, text: String) -> Error:
	if fail_writes:
		return ERR_FILE_CANT_WRITE
	if alter_next_write:
		alter_next_write = false
		var data: Dictionary = JSON.parse_string(text)
		data["counters"]["runs_completed"] = 0
		return super(path, JSON.stringify(data))
	if truncate_next_write:
		truncate_next_write = false
		return super(path, text.substr(0, int(text.length() * 0.5)))
	return super(path, text)


func _rename(from_path: String, to_path: String) -> Error:
	rename_calls += 1
	if rename_calls == fail_rename_call:
		return ERR_FILE_CANT_WRITE
	return super(from_path, to_path)
