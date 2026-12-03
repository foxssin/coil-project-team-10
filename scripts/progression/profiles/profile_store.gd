class_name ProfileStore
extends RefCounted

# ---------------------------------------------------------------------------
# ProfileStore: crash-tolerant persistence of ONE owner's ProfileData.
#
# FILES (all inside root, by default user://profiles/<profile_id>/)
#   profile.json              primary copy
#   profile.json.tmp          the next copy while it is being written
#   profile.backup.json       last-known-good copy (the previous primary)
#   profile.unreadable.N.json up to MAX_QUARANTINE unreadable files kept aside
#                             (N = 1..3) instead of being overwritten
# Nothing is created while loading. The folder and the first file appear
# only with the first save, i.e. after the player earned something.
#
# SAVE PROTOCOL (save_profile)
#   0. Preserve a recovered/newer valid temp as primary before reusing its
#      filename. A subsequent failed write must not erase the only good copy.
#   1. Write the whole JSON to the temp file, flush, close.
#   2. Read the temp file back and decode it. A short or damaged write is
#      deleted and the save fails; primary and backup are untouched.
#   3. Rotate: a VALID primary is renamed to the backup (an unreadable old
#      backup is quarantined first). An UNREADABLE primary is quarantined so
#      the good backup is never replaced by damaged data.
#   4. Promote: rename the temp file to the primary.
# Godot's rename may delete the target before moving on some platforms, so
# every step is designed for an interruption at ANY point:
#   after 1-2   primary (old) valid, temp (new) valid
#   after 3     no primary, backup (old) valid, temp (new) valid
#   after 4     primary (new) valid, backup (old) valid
# A failed step returns an error; the caller keeps the profile in memory and
# may retry. A file written by a NEWER game version or for ANOTHER owner is
# never replaced (save refuses).
#
# LOAD / RECOVERY (load_profile)
# Primary, temp and backup are classified independently (missing, valid,
# unreadable, newer schema, foreign owner). The valid copy with the highest
# revision wins (ties: primary, temp, backup), so a completed temp write
# from an interrupted save is recovered. Results:
#   EMPTY          no file at all: a fresh profile, nothing written
#   LOADED         the primary was the newest valid copy
#   RECOVERED      temp or backup was used (primary missing or unreadable)
#   UNREADABLE     files exist but none is readable: fresh profile; the
#                  damaged files are quarantined by the next save
#   FUTURE_SCHEMA  a newer game wrote a file here: read-only (the newest
#                  older copy, if any, is shown; nothing is ever saved)
#   FOREIGN_OWNER  a file belongs to another owner: read-only, fresh view
#
# OVERRIDABLE I/O PRIMITIVES
# _file_exists, _read_text, _write_text, _rename, _remove and _ensure_root are
# the only methods that touch the file system. MemoryProfileStore overrides
# them for leases; test fixtures override them to inject failures.
# Pure model: no autoload identifiers.
# ---------------------------------------------------------------------------

enum LoadStatus { EMPTY, LOADED, RECOVERED, UNREADABLE, FUTURE_SCHEMA, FOREIGN_OWNER }
enum Copy { PRIMARY, TEMP, BACKUP }
enum FileState { MISSING, VALID, UNREADABLE, FUTURE, FOREIGN }

const PROFILES_ROOT := "user://profiles"
# Test suites may only use isolated fixture folders below tests/output/.
const TEST_ROOT := "res://tests/output"
const PRIMARY_FILE := "profile.json"
const TEMP_FILE := "profile.json.tmp"
const BACKUP_FILE := "profile.backup.json"
const QUARANTINE_FILE := "profile.unreadable.%d.json"
const MAX_QUARANTINE := 3
const MAX_BYTES := 262144

var owner: ProfileOwner
var root: String = ""
var root_valid := false
# English developer text describing the last failure (never shown to players).
var last_error := ""
# Diagnostics for tests and the debug inspector.
var saves: int = 0
var save_failures: int = 0
var quarantined: int = 0
var last_load: Dictionary = {}


func _init(profile_owner: ProfileOwner = null, root_dir: String = "") -> void:
	owner = profile_owner if profile_owner != null else ProfileOwner.local_owner()
	root = root_dir if not root_dir.is_empty() else default_root(owner)
	root_valid = is_safe_root(root)
	if not root_valid:
		last_error = "unsafe profile folder rejected"


static func default_root(profile_owner: ProfileOwner) -> String:
	return PROFILES_ROOT.path_join(profile_owner.profile_id)


static func is_safe_root(path: String) -> bool:
	# Only user://profiles/<id>[/<id>...] or an isolated test fixture folder
	# below res://tests/output/. Every segment must be a plain lowercase id,
	# so "..", drive letters, separators and dots can never escape the root.
	if path.contains("\\") or path.contains("..") or path.ends_with("/"):
		return false
	for prefix: String in [PROFILES_ROOT + "/", TEST_ROOT + "/"]:
		if not path.begins_with(prefix):
			continue
		var rest := path.trim_prefix(prefix)
		if rest.is_empty():
			return false
		for part in rest.split("/"):
			if not ProfileOwner.is_valid_profile_id(part):
				return false
		return true
	return false


func path_of(copy: Copy) -> String:
	match copy:
		Copy.TEMP:
			return root.path_join(TEMP_FILE)
		Copy.BACKUP:
			return root.path_join(BACKUP_FILE)
	return root.path_join(PRIMARY_FILE)


func quarantine_path(slot: int) -> String:
	return root.path_join(QUARANTINE_FILE % slot)


# --------------------------------------------------------------------- load --

func load_profile() -> Dictionary:
	# Returns {"status": LoadStatus, "profile": ProfileData (never null),
	#          "source": Copy or -1, "rejected": int, "notes": PackedStringArray}.
	# Reading never creates, renames or deletes anything.
	var notes := PackedStringArray()
	var result := {"status": LoadStatus.EMPTY, "profile": ProfileData.create(owner), "source": -1,
		"rejected": 0, "notes": notes}
	if not root_valid:
		notes.append(last_error)
		result.notes = notes
		last_load = result
		return result
	var best: Dictionary = {}
	var best_copy := -1
	var any_file := false
	var future := false
	var foreign := false
	for copy: Copy in [Copy.PRIMARY, Copy.TEMP, Copy.BACKUP]:
		var info := classify(path_of(copy))
		var state := int(info.state)
		if state != FileState.MISSING:
			any_file = true
		if not String(info.reason).is_empty():
			notes.append("%s: %s" % [Copy.keys()[copy], info.reason])
		match state:
			FileState.FUTURE:
				future = true
			FileState.FOREIGN:
				foreign = true
			FileState.VALID:
				if best.is_empty() or int(info.revision) > int(best.revision):
					best = info
					best_copy = copy
	if future:
		result.status = LoadStatus.FUTURE_SCHEMA
		if not best.is_empty():
			result.profile = best.profile
			result.source = best_copy
			result.rejected = best.rejected
	elif foreign:
		result.status = LoadStatus.FOREIGN_OWNER
	elif best.is_empty():
		result.status = LoadStatus.UNREADABLE if any_file else LoadStatus.EMPTY
	else:
		result.status = LoadStatus.LOADED if best_copy == Copy.PRIMARY else LoadStatus.RECOVERED
		result.profile = best.profile
		result.source = best_copy
		result.rejected = best.rejected
	result.notes = notes
	last_load = result
	return result


func classify(path: String) -> Dictionary:
	# {"state": FileState, "profile": ProfileData or null, "revision": int,
	#  "rejected": int, "reason": String}
	var info := {"state": FileState.MISSING, "profile": null, "revision": -1, "rejected": 0, "reason": ""}
	if not _file_exists(path):
		return info
	var read := _read_text(path)
	if not bool(read.get("ok", false)):
		info.state = FileState.UNREADABLE
		info.reason = String(read.get("reason", "unreadable"))
		return info
	var decoded := ProfileCodec.decode(String(read.get("text", "")), owner)
	info.revision = int(decoded.revision)
	info.reason = String(decoded.reason)
	match int(decoded.status):
		ProfileCodec.Status.OK:
			info.state = FileState.VALID
			info.profile = decoded.profile
			info.rejected = int(decoded.rejected)
		ProfileCodec.Status.FUTURE_SCHEMA:
			info.state = FileState.FUTURE
		ProfileCodec.Status.FOREIGN_OWNER:
			info.state = FileState.FOREIGN
		_:
			info.state = FileState.UNREADABLE
	return info


# --------------------------------------------------------------------- save --

func save_profile(profile: ProfileData) -> Error:
	if not root_valid:
		return _fail(ERR_FILE_BAD_PATH, last_error)
	if profile == null or not profile.belongs_to(owner):
		return _fail(ERR_UNAUTHORIZED, "profile owner does not match this store")
	var text := ProfileCodec.encode(profile)
	if text.to_utf8_buffer().size() > MAX_BYTES:
		return _fail(ERR_OUT_OF_MEMORY, "profile exceeds %d bytes" % MAX_BYTES)
	var error := _ensure_root()
	if error != OK:
		return _fail(error, "cannot create the profile folder")
	var primary_path := path_of(Copy.PRIMARY)
	var temp_path := path_of(Copy.TEMP)
	var backup_path := path_of(Copy.BACKUP)
	# Never replace data this version cannot interpret.
	var primary := classify(primary_path)
	var backup := classify(backup_path)
	var temp_before := classify(temp_path)
	for info: Dictionary in [primary, backup, temp_before]:
		var state := int(info.state)
		if state == FileState.FUTURE or state == FileState.FOREIGN:
			return _fail(ERR_UNAUTHORIZED, "a newer or foreign profile file is protected")
	# Recovery may have loaded the ONLY/latest valid copy from temp. Preserve
	# it durably before a new write can truncate that filename or remove it
	# after an I/O failure. A failed promotion leaves temp available to recover.
	if int(temp_before.state) == FileState.VALID and (int(primary.state) != FileState.VALID \
			or int(temp_before.revision) > int(primary.revision)):
		if int(primary.state) == FileState.UNREADABLE:
			error = _quarantine(primary_path)
			if error != OK:
				return _fail(error, "cannot preserve the unreadable primary before recovery")
		error = _rename(temp_path, primary_path)
		if error != OK:
			return _fail(error, "cannot preserve the recovered temporary copy")
		primary = temp_before
	# 1-2. Write and verify the next copy.
	error = _write_text(temp_path, text)
	if error != OK:
		_remove(temp_path)
		return _fail(error, "writing the temporary copy failed")
	var written := classify(temp_path)
	if int(written.state) != FileState.VALID or int(written.rejected) != 0 \
			or not (written.profile as ProfileData).equals(profile):
		_remove(temp_path)
		return _fail(ERR_FILE_CORRUPT, "the temporary copy did not verify")
	# 3. Rotate the previous copy into the backup slot.
	if int(primary.state) == FileState.VALID:
		if int(backup.state) == FileState.UNREADABLE:
			error = _quarantine(backup_path)
			if error != OK:
				return _fail(error, "the unreadable backup could not be kept aside")
		error = _rename(primary_path, backup_path)
		if error != OK:
			return _fail(error, "moving the previous copy to the backup failed")
	elif int(primary.state) == FileState.UNREADABLE:
		error = _quarantine(primary_path)
		if error != OK:
			return _fail(error, "the unreadable primary could not be kept aside")
	# 4. Promote the verified copy.
	error = _rename(temp_path, primary_path)
	if error != OK:
		return _fail(error, "promoting the new copy failed")
	saves += 1
	last_error = ""
	return OK


func has_any_file() -> bool:
	for copy: Copy in [Copy.PRIMARY, Copy.TEMP, Copy.BACKUP]:
		if _file_exists(path_of(copy)):
			return true
	return false


func _quarantine(path: String) -> Error:
	# Keep the first MAX_QUARANTINE unreadable files for manual recovery.
	# When every slot is taken the newest unreadable file is removed.
	for slot in range(1, MAX_QUARANTINE + 1):
		var target := quarantine_path(slot)
		if not _file_exists(target):
			var error := _rename(path, target)
			if error == OK:
				quarantined += 1
			return error
	return _remove(path)


func _fail(error: Error, reason: String) -> Error:
	save_failures += 1
	last_error = "%s (%s)" % [reason, error_string(error)]
	return error


# ------------------------------------------------------- I/O primitives --

func _file_exists(path: String) -> bool:
	return FileAccess.file_exists(path)


func _read_text(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"ok": false, "reason": "cannot open (%s)" % error_string(FileAccess.get_open_error())}
	var length := file.get_length()
	if length > MAX_BYTES:
		file.close()
		return {"ok": false, "reason": "oversized (%d bytes)" % length}
	var bytes := file.get_buffer(length)
	file.close()
	if bytes.size() != length:
		return {"ok": false, "reason": "short read"}
	return {"ok": true, "text": bytes.get_string_from_utf8()}


func _write_text(path: String, text: String) -> Error:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(text)
	file.flush()
	var error := file.get_error()
	file.close()
	return OK if error == OK or error == ERR_FILE_EOF else error


func _rename(from_path: String, to_path: String) -> Error:
	return DirAccess.rename_absolute(ProjectSettings.globalize_path(from_path), ProjectSettings.globalize_path(to_path))


func _remove(path: String) -> Error:
	if not _file_exists(path):
		return OK
	return DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _ensure_root() -> Error:
	var absolute := ProjectSettings.globalize_path(root)
	if DirAccess.dir_exists_absolute(absolute):
		return OK
	return DirAccess.make_dir_recursive_absolute(absolute)
