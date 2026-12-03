extends SceneTree

# ---------------------------------------------------------------------------
# Platform seam regression (no SDK, no network). Verifies the prepared
# PlatformProvider contract with the shipped NullPlatformProvider and a
# test-only fake, and that the project ships no storefront autoload or hard
# Steam reference. Passing this suite says NOTHING about Steam itself; it is
# not Steamworks certification.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/platform_seam.gd
# Prints "PLATFORM SEAM checks=N failures=M"; exits 1 on failure.
# ---------------------------------------------------------------------------

const FAKE_SCRIPT := "res://tests/fixtures/fake_platform_provider.gd"
const UNAVAILABLE := 0
const STARTING := 1
const READY := 2
const FAILED := 3
const SHUT_DOWN := 4

var checks := 0
var failures := 0


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	_test_null_provider()
	_test_fake_provider()
	_test_no_storefront_wiring()
	print("PLATFORM SEAM checks=", checks, " failures=", failures)
	quit(1 if failures > 0 else 0)


func _test_null_provider() -> void:
	var provider := NullPlatformProvider.new()
	check(provider.get_provider_id() == &"offline" and provider.state == UNAVAILABLE, "null provider starts UNAVAILABLE")
	check(not provider.start() and provider.state == UNAVAILABLE and not provider.last_error.is_empty(),
		"null provider refuses to start and explains why")
	check(not provider.queue_achievement("ACH_TEST") and not provider.is_achievement_confirmed("ACH_TEST") \
		and not provider.flush() and not provider.is_ready(), "null provider accepts and confirms nothing")
	provider.poll(0.016)
	provider.shutdown()
	check(provider.state == SHUT_DOWN, "shutdown is terminal")
	check(not provider._set_state(READY) and provider.rejected_transitions == 1, "a shut-down provider cannot be revived")


func _test_fake_provider() -> void:
	var provider = load(FAKE_SCRIPT).new()
	check(not provider.queue_achievement("ACH_A"), "requests before start are refused (caller keeps its local record)")
	check(provider.start() and provider.state == STARTING and not provider.is_ready(), "start moves to STARTING without blocking")
	check(not provider.queue_achievement("ACH_A"), "requests while STARTING are refused")
	provider.poll(0.016)
	check(provider.state == READY and provider.is_ready(), "the callback pump completes initialization")
	check(provider.queue_achievement("ACH_A") and provider.queue_achievement("ACH_A") and provider.queued.size() == 1,
		"duplicate requests are collapsed")
	check(not provider.is_achievement_confirmed("ACH_A"), "nothing is confirmed before a flush")
	check(provider.flush() and provider.is_achievement_confirmed("ACH_A") and provider.flushes == 1, "flush confirms queued requests")
	check(provider.queue_achievement("ACH_A") and provider.queued.is_empty(), "an already confirmed request is not queued again")
	var rejected: int = provider.rejected_transitions
	check(not provider._set_state(STARTING) and provider.rejected_transitions == rejected + 1, "READY cannot restart")
	provider.shutdown()
	provider.poll(0.016)
	check(provider.state == SHUT_DOWN and not provider.queue_achievement("ACH_B") and not provider.flush(), "shut down stays shut down")
	var failing = load(FAKE_SCRIPT).new()
	failing.fail_start = true
	check(not failing.start() and failing.state == FAILED and not failing.last_error.is_empty(), "a failed start reports FAILED")
	failing.fail_start = false
	check(failing.start() and failing.state == STARTING, "FAILED may retry")


func _test_no_storefront_wiring() -> void:
	for entry in ProjectSettings.get_property_list():
		var key := String(entry.name)
		if key.begins_with("autoload/"):
			var value := String(ProjectSettings.get_setting(key)).to_lower()
			check(not value.contains("steam") and not value.contains("platform"), "no storefront autoload (%s)" % key)
	var offenders := PackedStringArray()
	for path in _files("res://scripts", ".gd"):
		var source := FileAccess.get_file_as_string(path)
		if source.contains("Steam.") or source.contains("steamInit") or source.contains("steam_appid") \
				or source.contains("Engine.get_singleton(\"Steam\")"):
			offenders.append(path)
	check(offenders.is_empty(), "no production script references a Steam SDK symbol %s" % str(offenders))
	check(not FileAccess.file_exists("res://steam_appid.txt"), "no steam_appid.txt in the project")


func _files(root_path: String, suffix: String) -> PackedStringArray:
	var result := PackedStringArray()
	for directory in DirAccess.get_directories_at(root_path):
		result.append_array(_files(root_path.path_join(directory), suffix))
	for file_name in DirAccess.get_files_at(root_path):
		if file_name.ends_with(suffix):
			result.append(root_path.path_join(file_name))
	return result
