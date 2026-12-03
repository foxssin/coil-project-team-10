extends ProfileStore

# ---------------------------------------------------------------------------
# Test-only, DISK-backed ProfileStore with failure injection. It uses the
# real FileAccess/DirAccess primitives inside an isolated fixture folder
# below res://tests/output/ (ProfileStore refuses any other test root) and
# lets a suite simulate a crash or I/O error at a precise protocol step:
#
#   fail_writes          every temp write fails (disk full, permissions)
#   truncate_next_write  the next temp write stores only half of the text
#   fail_rename_call     the Nth rename from now on fails (1-based); with the
#                        save protocol, call 1 = primary -> backup rotation,
#                        call 2 = temp -> primary promotion
# Never referenced by production code. Not a model of any platform.
# ---------------------------------------------------------------------------

var fail_writes := false
var truncate_next_write := false
var fail_rename_call := -1
var rename_calls := 0


func _init(profile_owner: ProfileOwner = null, root_dir: String = "") -> void:
	super(profile_owner, root_dir)


func _write_text(path: String, text: String) -> Error:
	if fail_writes:
		return ERR_FILE_CANT_WRITE
	if truncate_next_write:
		truncate_next_write = false
		return super(path, text.substr(0, int(text.length() * 0.5)))
	return super(path, text)


func _rename(from_path: String, to_path: String) -> Error:
	rename_calls += 1
	if rename_calls == fail_rename_call:
		return ERR_FILE_CANT_WRITE
	return super(from_path, to_path)


func write_raw(file_name: String, text: String) -> void:
	# Seed a fixture file directly (bypassing the protocol).
	super._ensure_root()
	super._write_text(root.path_join(file_name), text)


func read_raw(file_name: String) -> String:
	var path := root.path_join(file_name)
	return FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""


func wipe() -> void:
	# Delete every file in the fixture folder, then the folder itself.
	var absolute := ProjectSettings.globalize_path(root)
	if not DirAccess.dir_exists_absolute(absolute):
		return
	for file_name in DirAccess.get_files_at(absolute):
		DirAccess.remove_absolute(absolute.path_join(file_name))
	DirAccess.remove_absolute(absolute)
