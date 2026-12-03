extends SceneTree

# Load every authored production resource/scene and verify moved script UIDs.
# Run after editor import, including after applying the installer to an old
# project with an existing class/UID cache. Nothing writes player preferences.
var checks := 0
var failures := 0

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

func run() -> void:
	walk("res://data")
	walk("res://scenes")
	var file := FileAccess.open("res://tools/migration/file_moves.json", FileAccess.READ)
	check(file != null, "move manifest available in source checkout")
	if file != null:
		var parsed: Variant = JSON.parse_string(file.get_as_text())
		check(parsed is Array, "move manifest is an array")
		if parsed is Array:
			for entry: Dictionary in parsed:
				var old_path := "res://" + String(entry["from"])
				var new_path := "res://" + String(entry["to"])
				check(not FileAccess.file_exists(old_path), "old path absent: " + old_path)
				check(FileAccess.file_exists(new_path), "new path exists: " + new_path)
				if new_path.ends_with(".gd.uid"):
					var uid_text := FileAccess.get_file_as_string(new_path).strip_edges()
					var id := ResourceUID.text_to_id(uid_text)
					check(id != ResourceUID.INVALID_ID and ResourceUID.has_id(id), "UID registered: " + new_path)
					if id != ResourceUID.INVALID_ID and ResourceUID.has_id(id):
						check(ResourceUID.get_id_path(id) == new_path.trim_suffix(".uid"), "UID resolves to moved script: " + new_path)
	print("RESOURCE PATHS checks=", checks, " failures=", failures)
	quit(1 if failures else 0)
