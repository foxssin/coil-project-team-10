extends RefCounted

# Relocatable output locations for test suites (screenshots, temporary
# fixtures). Nothing here names a machine-specific path: the default is the
# git-ignored tests/output/ folder inside the project, and every visual suite
# accepts `-- --out=<folder>` on the command line to write elsewhere.
# Preloaded by suites; never referenced by production code.

const DEFAULT_ROOT := "res://tests/output"


static func output_dir(subfolder: String) -> String:
	var folder := ""
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--out="):
			folder = argument.trim_prefix("--out=")
	if folder.is_empty():
		folder = ProjectSettings.globalize_path(DEFAULT_ROOT.path_join(subfolder))
	DirAccess.make_dir_recursive_absolute(folder)
	return folder


static func output_file(subfolder: String, file_name: String) -> String:
	return output_dir(subfolder).path_join(file_name)
