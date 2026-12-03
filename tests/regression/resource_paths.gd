extends SceneTree

# Load authored production resources/scenes and validate current first-party
# scripts and their unique UID sidecars. This permanent regression has no
# dependency on a historical move list. Run after editor import.
# Nothing writes player preferences or changes the UID registry.
var checks := 0
var failures := 0
var script_count := 0
var seen_uids: Dictionary = {}

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL: ", label)

func walk(folder: String) -> void:
	for directory in DirAccess.get_directories_at(folder):
		walk(folder.path_join(directory))
	for filename in DirAccess.get_files_at(folder):
		if filename.ends_with(".tres") or filename.ends_with(".tscn"):
			var path := folder.path_join(filename)
			check(ResourceLoader.load(path) != null, "resource loads: " + path)

func walk_scripts(folder: String) -> void:
	for directory in DirAccess.get_directories_at(folder):
		if directory != "output" and not directory.begins_with("."):
			walk_scripts(folder.path_join(directory))
	for filename in DirAccess.get_files_at(folder):
		if not filename.ends_with(".gd"):
			continue
		script_count += 1
		var path := folder.path_join(filename)
		var script := ResourceLoader.load(path) as Script
		check(script != null and script.can_instantiate(), "script loads: " + path)
		var sidecar := path + ".uid"
		var exists := FileAccess.file_exists(sidecar)
		check(exists, "UID sidecar exists: " + path)
		if not exists:
			continue
		var id := ResourceUID.text_to_id(FileAccess.get_file_as_string(sidecar).strip_edges())
		check(id != ResourceUID.INVALID_ID, "UID is valid: " + path)
		if id == ResourceUID.INVALID_ID:
			continue
		check(not seen_uids.has(id), "UID is unique: " + path)
		seen_uids[id] = path
		var registered := ResourceUID.has_id(id)
		check(registered, "UID is registered: " + path)
		if registered:
			check(ResourceUID.get_id_path(id) == path, "UID resolves to current script: " + path)

func run() -> void:
	walk("res://data")
	walk("res://scenes")
	walk_scripts("res://scripts")
	walk_scripts("res://tests")
	check(script_count > 0, "first-party scripts were discovered")
	print("RESOURCE PATHS checks=", checks, " failures=", failures)
	quit(1 if failures else 0)
