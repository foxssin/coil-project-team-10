class_name InsightState
extends RefCounted

# Per-run perception, independent of infection, mutation and the XP level.
# This model supplies rules and discovery bookkeeping, NOT rewards itself.
# Discovery content explicitly calls try_discover() at its claim boundary;
# acquiring a rank never silently grants loot or spawns an enemy.
signal changed

const MAX_RANK := 3
const MAX_DISCOVERIES := 256
const CAPABILITIES := {&"traces": 1, &"memories": 2, &"veiled_encounters": 3}
const IDENTITIES := [&"any", &"human", &"mutated"]
var _rank := 0
# Stable content IDs, not node instance IDs or positions. One ledger lives
# across area travel; a new RunState creates a fresh, empty ledger.
var _discoveries: Dictionary = {}


func get_rank() -> int:
	return _rank


func set_rank(value: int) -> bool:
	# Clamping protects fixture tools and snapshot input. Returning false on
	# no change prevents repeated HUD refreshes from broadcasting every frame.
	var next := clampi(value, 0, MAX_RANK)
	if next == _rank:
		return false
	_rank = next
	changed.emit()
	return true


func meets_requirement(required_rank: int) -> bool:
	# Rank 0 means public content. Invalid requirements fail CLOSED instead
	# of accidentally exposing content after a typo in a scene's Inspector.
	return required_rank >= 0 and required_rank <= MAX_RANK and _rank >= required_rank


func can_perceive(capability: StringName) -> bool:
	return CAPABILITIES.has(capability) and meets_requirement(int(CAPABILITIES[capability]))


func can_access(required_rank: int, human: bool, identity: StringName = &"any") -> bool:
	# Future Human/mutated variants can reuse this query without confusing
	# temporary infection with permanent identity. No such content ships yet.
	if not IDENTITIES.has(identity) or not meets_requirement(required_rank):
		return false
	return identity == &"any" or (identity == &"human" and human) or (identity == &"mutated" and not human)


func has_discovered(id: StringName) -> bool:
	return _discoveries.has(id)


func has_capacity() -> bool:
	# Menus can disable a reward before reaching the atomic try_discover gate.
	return _discoveries.size() < MAX_DISCOVERIES


func try_discover(id: StringName, required_rank: int) -> bool:
	# True exactly once per valid ID. A caller must treat false as "do not
	# award anything", including when the bounded ledger is full. This is
	# bookkeeping only: it does not implement a reward transaction or loot.
	if not _valid_id(id) or not meets_requirement(required_rank) or has_discovered(id):
		return false
	if _discoveries.size() >= MAX_DISCOVERIES:
		return false
	_discoveries[id] = true
	changed.emit()
	return true


func to_snapshot() -> Dictionary:
	# Deterministic ordering is useful for comparisons and the debug inspector.
	var ids: Array = _discoveries.keys()
	ids.sort()
	return {"version": 1, "rank": _rank, "discoveries": ids}


func restore_snapshot(data: Dictionary) -> bool:
	# Reject unsupported formats before changing anything. Malformed fields
	# fall back to safe values; no unbounded list is processed or retained.
	if data.get("version", 1) != 1:
		return false
	var raw: Variant = data.get("rank", 0)
	var restored_rank := 0
	if (raw is int or raw is float) and is_finite(float(raw)):
		restored_rank = int(clampf(float(raw), 0.0, float(MAX_RANK)))
	var restored: Dictionary = {}
	var ids: Variant = data.get("discoveries", [])
	if ids is Array or ids is PackedStringArray:
		for index in range(mini(ids.size(), MAX_DISCOVERIES)):
			var value: Variant = ids[index]
			if value is String or value is StringName:
				var id := StringName(value)
				if _valid_id(id):
					restored[id] = true
	_rank = restored_rank
	_discoveries = restored
	changed.emit()
	return true


static func _valid_id(id: StringName) -> bool:
	var text := String(id)
	return not text.strip_edges().is_empty() and text.length() <= 96 and text == text.strip_edges()
