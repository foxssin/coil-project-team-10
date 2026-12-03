class_name MemoryProfileStore
extends ProfileStore

# ---------------------------------------------------------------------------
# MemoryProfileStore: the same save/load protocol as ProfileStore, but the
# "files" live in a Dictionary that is discarded with this object. Used by
# the progression leases (debug fixture, test suites) so that a developer or
# test session can never create or change a real player profile, and by
# tests that inject failures without touching any disk.
# Pure model: no autoload identifiers, no file access.
# ---------------------------------------------------------------------------

# path -> file text. Tests may read or seed this directly.
var files: Dictionary = {}
var writes: int = 0


func _init(profile_owner: ProfileOwner = null, root_dir: String = "") -> void:
	super(profile_owner, root_dir)


func _file_exists(path: String) -> bool:
	return files.has(path)


func _read_text(path: String) -> Dictionary:
	if not files.has(path):
		return {"ok": false, "reason": "missing"}
	var text := String(files[path])
	if text.to_utf8_buffer().size() > MAX_BYTES:
		return {"ok": false, "reason": "oversized"}
	return {"ok": true, "text": text}


func _write_text(path: String, text: String) -> Error:
	files[path] = text
	writes += 1
	return OK


func _rename(from_path: String, to_path: String) -> Error:
	if not files.has(from_path):
		return ERR_FILE_NOT_FOUND
	files[to_path] = files[from_path]
	files.erase(from_path)
	return OK


func _remove(path: String) -> Error:
	files.erase(path)
	return OK


func _ensure_root() -> Error:
	return OK
