extends SceneTree
# Parse/instantiability scan of every production script under res://scripts.
#   <godot_console.exe> --headless --path . --script res://tests/tools/scan_scripts.gd
# Prints "COORDINATOR PARSER checked=N failed=M"; exits 1 on failure. Combine
# with setup_strict.gd on a disposable copy to treat warnings as errors.
var checked := 0
var failed := 0
func _initialize():
	call_deferred("scan")
func scan():
	walk("res://scripts")
	print("COORDINATOR PARSER checked=", checked, " failed=", failed)
	quit(1 if failed else 0)
func walk(path: String):
	for directory in DirAccess.get_directories_at(path):
		walk(path.path_join(directory))
	for filename in DirAccess.get_files_at(path):
		if filename.ends_with(".gd"):
			checked += 1
			var script = load(path.path_join(filename))
			if script == null or not script.can_instantiate():
				failed += 1
				print("FAILED: ", path.path_join(filename))
