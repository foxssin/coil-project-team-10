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
# Package 10: at most this many ledger slots can be held back at once (see
# RESERVED SLOTS below). One optional encounter needs exactly one.
const MAX_RESERVED := 4
var _rank := 0
# Stable content IDs, not node instance IDs or positions. One ledger lives
# across area travel; a new RunState creates a fresh, empty ledger.
var _discoveries: Dictionary = {}
# RESERVED SLOTS (package 10). An optional encounter records its ACTIVATION
# when the player confirms the summon, but its COMPLETION only when the boss
# genuinely dies, possibly minutes later. In between, ordinary discoveries
# (rank-1 tracks auto-record on proximity) could fill the bounded ledger and
# make the earned completion impossible to record. The summon therefore
# reserves one slot up front: has_capacity()/try_discover() treat reserved
# slots as used, and only try_discover_reserved() may spend one. A lost or
# aborted encounter calls release_slot(). Reservations are transient run
# bookkeeping, deliberately NOT part of the snapshot: no fight survives a
# snapshot restore, so a restored ledger never carries a dangling hold.
var _reserved := 0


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
	# Reserved slots count as used (see RESERVED SLOTS).
	return _discoveries.size() + _reserved < MAX_DISCOVERIES


func has_capacity_for(count: int) -> bool:
	# Package 10: room for `count` NEW records beyond every existing record
	# and reservation (a summon needs its activation plus one reservation).
	return count >= 0 and _discoveries.size() + _reserved + count <= MAX_DISCOVERIES


func get_reserved_count() -> int:
	return _reserved


func reserve_slot() -> bool:
	# Hold one free ledger slot for a later try_discover_reserved(). Returns
	# false (nothing held) when the ledger is full or MAX_RESERVED is reached.
	if _reserved >= MAX_RESERVED or not has_capacity():
		return false
	_reserved += 1
	return true


func release_slot() -> void:
	# Give back one unspent reservation (lost/aborted encounter). Idempotent
	# at zero, so a repeated cleanup callback can never go negative.
	_reserved = maxi(0, _reserved - 1)


func try_discover_reserved(id: StringName, required_rank: int) -> bool:
	# Spend ONE reservation to record `id`. Same at-most-once and validity
	# rules as try_discover(); without a reservation this is exactly
	# try_discover(). A false result spends nothing and must award nothing.
	if _reserved <= 0:
		return try_discover(id, required_rank)
	if not _valid_id(id) or not meets_requirement(required_rank) or has_discovered(id):
		return false
	# The reserved slot itself is guaranteed: other reservations still count.
	if _discoveries.size() + _reserved - 1 >= MAX_DISCOVERIES:
		return false
	_reserved -= 1
	_discoveries[id] = true
	changed.emit()
	return true


func try_discover(id: StringName, required_rank: int) -> bool:
	# True exactly once per valid ID. A caller must treat false as "do not
	# award anything", including when the bounded ledger is full. This is
	# bookkeeping only: it does not implement a reward transaction or loot.
	if not _valid_id(id) or not meets_requirement(required_rank) or has_discovered(id):
		return false
	if _discoveries.size() + _reserved >= MAX_DISCOVERIES:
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
	# Transient holds never survive a restore (see RESERVED SLOTS).
	_reserved = 0
	changed.emit()
	return true


static func _valid_id(id: StringName) -> bool:
	var text := String(id)
	return not text.strip_edges().is_empty() and text.length() <= 96 and text == text.strip_edges()
