extends SceneTree
# Turns every GDScript warning that is set to "warn" into an error and saves
# project.godot. ONLY run this on a disposable copy of the project (CI or a
# coordinator workcopy), never on a working checkout: it rewrites project
# settings. Follow it with an editor import and tests/tools/scan_scripts.gd.
#   <godot_console.exe> --headless --path <copy> --script res://tests/tools/setup_strict.gd
func _initialize():
	for entry in ProjectSettings.get_property_list():
		var key: String = entry.name
		if key.begins_with("debug/gdscript/warnings/") and typeof(ProjectSettings.get_setting(key)) == TYPE_INT and ProjectSettings.get_setting(key) == 1:
			ProjectSettings.set_setting(key, 2)
	ProjectSettings.set_setting("rendering/shader_compiler/shader_cache/enabled", false)
	ProjectSettings.save()
	quit()
