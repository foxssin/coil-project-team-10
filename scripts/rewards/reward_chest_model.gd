class_name RewardChestModel
extends RefCounted

# ---------------------------------------------------------------------------
# RewardChestModel: the pure, run-owned LEDGER of collectible reward chests.
#
# One instance per RewardChestController, i.e. per Arena/run. Restart and
# Title free it with the arena; area travel keeps it (same object). It holds
# no nodes, timers, physics or audio, so every rule is testable headlessly.
#
# THREE DISTINCT STEPS
#   completion   the PRODUCER's own fact (a genuine boss defeat, a verified
#                trial clear). Achievements, kills, milestones and unlocks are
#                recorded there and never here.
#   reservation  reserve(): the reward is validated, deep-copied and OWED by
#                one chest record, keyed by the producer's unique completion
#                key. A repeated key (duplicate defeat callback, replayed
#                completion, deferred signal) is refused.
#   opening      begin_open(): takes ONE bounded payout out of the chest's
#                owed reward BEFORE any effect is applied (see PAYOUT). A unit
#                that was handed out can never be handed out again; a unit
#                still owed can never be lost.
#
# STATES
#   PENDING  reserved, waiting for an accessible grounded placement
#   READY    placed in its area, closed or partly paid, waiting for interact
#   OPENED   everything paid; the controller prunes it after its animation
#
# REWARD SNAPSHOT (plain data, never shared between chests; reads are copies)
#   levels        bonus levels owed (RunState.grant_bonus_level)
#   cures         Cures owed in total (CureController.grant_reward_cure)
#   cure_sources  {CureEconomyModel source: count}; sums to `cures`; only the
#                 five known sources (unknown tags count as "normal", as in
#                 CureEconomyModel.normalize_source), so it stays bounded
#   cure_slot     the run-only second carried-Cure slot is owed
# One reservation may ask for at most MAX_RESERVATION_LEVELS levels and
# MAX_RESERVATION_CURES Cures (the shipped producers ask for 1 each). A
# request outside 0..max, a non-boolean slot flag or a request without any
# benefit is REFUSED (reserve() returns 0, nothing is accepted); nothing is
# ever clamped after acceptance.
#
# OVERFLOW (bounded chests, exact counts)
#   At most MAX_LIVE_PER_AREA unopened chests exist per area and at most
#   MAX_AREAS areas hold records. A reservation in a full area is MERGED into
#   the oldest unopened chest of that area: levels, Cures per source and the
#   slot flag are ADDED exactly (integers, no clamp, no loss), so the number
#   of chests/nodes stays bounded while every accepted benefit stays owed.
#   Source tags survive a merge per Cure (a Saint's "insight" Cure merged into
#   a boss chest is still paid and counted as "insight").
#
# PAYOUT (bounded work per opening, no modal burst)
#   One opening pays at most PAYOUT_LEVELS bonus level(s), PAYOUT_CURES
#   Cure(s) (taken in CureEconomyModel.SOURCES order) and the slot if owed.
#   Every bundle a shipped producer reserves (boss: 1 Cure; Saint: 1 level +
#   1 Cure; Cistern: slot + 1 level + 1 Cure) is paid by ONE opening. Only a
#   merged chest owes more: it stays READY with exactly the remainder and is
#   opened again by a later, separate interaction.
#
# KEYS: opened records are pruned; their keys stay in a ring of KEY_HISTORY
# entries for duplicate detection (producers dedupe first; defence in depth).
# ---------------------------------------------------------------------------

enum State { PENDING, READY, OPENED }

const MAX_LIVE_PER_AREA := 12
const MAX_AREAS := 8
const KEY_HISTORY := 64
const MAX_RESERVATION_LEVELS := 8
const MAX_RESERVATION_CURES := 8
const PAYOUT_LEVELS := 1
const PAYOUT_CURES := 1

var _records: Array[Dictionary] = []
var _key_ring: Array[String] = []
var _next_id: int = 1

# Diagnostics (validation and the debug inspector; never read by gameplay).
var reserved_count: int = 0
var refused_count: int = 0
var merged_count: int = 0
# Chests whose whole owed reward was paid.
var opened_count: int = 0
# Single openings (each pays one bounded payout).
var payout_count: int = 0
var open_refusals: int = 0


static func sanitize_reward(raw: Dictionary) -> Dictionary:
	# A fresh snapshot, or {} (refused) for invalid or empty requests.
	var levels_value: Variant = raw.get("levels", 0)
	var cures_value: Variant = raw.get("cures", 0)
	var slot_value: Variant = raw.get("cure_slot", false)
	if not (levels_value is int) or not (cures_value is int) or not (slot_value is bool):
		return {}
	var levels: int = levels_value
	var cures: int = cures_value
	var slot: bool = slot_value
	if levels < 0 or levels > MAX_RESERVATION_LEVELS or cures < 0 or cures > MAX_RESERVATION_CURES:
		return {}
	if levels == 0 and cures == 0 and not slot:
		return {}
	var sources := {}
	if cures > 0:
		var source := CureEconomyModel.normalize_source(StringName(raw.get("cure_source", CureEconomyModel.SOURCE_BOSS)))
		sources[source] = cures
	return {"levels": levels, "cures": cures, "cure_slot": slot, "cure_sources": sources}


static func is_empty_reward(reward: Dictionary) -> bool:
	return int(reward.get("levels", 0)) <= 0 and int(reward.get("cures", 0)) <= 0 \
		and not bool(reward.get("cure_slot", false))


# ------------------------------------------------------------- reservation --

func reserve(key: String, source: StringName, area: StringName, origin: Vector3, raw_reward: Dictionary) -> int:
	# Returns the id of the chest that now OWES this reward (a new one, or the
	# merge target at the per-area bound), or 0 when refused.
	var reward := sanitize_reward(raw_reward)
	if key.is_empty() or area == &"" or reward.is_empty() or not origin.is_finite() or has_key(key):
		refused_count += 1
		return 0
	var area_live := live_count(area)
	if area_live >= MAX_LIVE_PER_AREA:
		var target := _oldest_live(area)
		if target.is_empty():
			refused_count += 1
			return 0
		_merge(target, reward)
		_remember(key)
		merged_count += 1
		return int(target.id)
	if area_live == 0 and not _area_known(area) and _area_count() >= MAX_AREAS:
		refused_count += 1
		return 0
	var id := _next_id
	_next_id += 1
	_records.append({"id": id, "key": key, "source": source, "area": area, "origin": origin,
		"point": null, "state": State.PENDING, "reward": reward, "attempts": 0, "cycles": 0,
		"wait": 0.0, "relaxed": false})
	_remember(key)
	reserved_count += 1
	return id


func has_key(key: String) -> bool:
	if _key_ring.has(key):
		return true
	for record in _records:
		if String(record.key) == key:
			return true
	return false


# ----------------------------------------------------------------- queries --

func get_record(id: int) -> Dictionary:
	# The live record (controller-internal). External readers use snapshot().
	for record in _records:
		if int(record.id) == id:
			return record
	return {}


func records() -> Array[Dictionary]:
	# Live records in id (creation) order. Callers must not keep or edit them.
	return _records


func live_count(area: StringName = &"") -> int:
	var count := 0
	for record in _records:
		if int(record.state) != State.OPENED and (area == &"" or StringName(record.area) == area):
			count += 1
	return count


func reward_of(id: int) -> Dictionary:
	# A deep copy of what a chest still OWES (labels, previews, tests).
	var record := get_record(id)
	return (record.reward as Dictionary).duplicate(true) if not record.is_empty() else {}


func owed_totals(area: StringName = &"") -> Dictionary:
	# Sum of everything still owed by unopened chests (bounded: <= live records).
	var totals := {"levels": 0, "cures": 0, "slots": 0}
	for record in _records:
		if int(record.state) == State.OPENED or (area != &"" and StringName(record.area) != area):
			continue
		var reward: Dictionary = record.reward
		totals.levels = int(totals.levels) + int(reward.levels)
		totals.cures = int(totals.cures) + int(reward.cures)
		totals.slots = int(totals.slots) + (1 if bool(reward.cure_slot) else 0)
	return totals


# --------------------------------------------------------------- lifecycle --

func mark_placed(id: int, point: Vector3, relaxed: bool = false) -> bool:
	var record := get_record(id)
	if record.is_empty() or int(record.state) != State.PENDING or not point.is_finite():
		return false
	record.point = point
	record.state = State.READY
	record.relaxed = relaxed
	return true


func note_attempt(id: int) -> int:
	# One bounded placement attempt (frame) of the current cycle; returns the
	# number of attempts made in this cycle so far.
	var record := get_record(id)
	if record.is_empty():
		return 0
	record.attempts = int(record.attempts) + 1
	return int(record.attempts)


func defer_placement(id: int, seconds: float) -> void:
	# A whole placement cycle found no safe spot: start a new cycle after a
	# short active-time wait (no hot retry loop).
	var record := get_record(id)
	if record.is_empty() or int(record.state) != State.PENDING:
		return
	record.attempts = 0
	record.cycles = int(record.cycles) + 1
	record.wait = maxf(0.0, seconds)


func begin_open(id: int) -> Dictionary:
	# THE opening boundary (see PAYOUT). The payout is REMOVED from the
	# owed reward before it is returned, so no effect, signal or callback can
	# run between the decision and the bookkeeping. {} = nothing to pay.
	var record := get_record(id)
	if record.is_empty() or int(record.state) != State.READY:
		open_refusals += 1
		return {}
	var reward: Dictionary = record.reward
	var owed_sources: Dictionary = reward.cure_sources
	var payout := {"levels": mini(int(reward.levels), PAYOUT_LEVELS), "cure_slot": bool(reward.cure_slot),
		"cures": 0, "cure_sources": {}}
	reward.levels = int(reward.levels) - int(payout.levels)
	reward.cure_slot = false
	var budget := PAYOUT_CURES
	for source: StringName in CureEconomyModel.SOURCES:
		if budget <= 0:
			break
		var owed := int(owed_sources.get(source, 0))
		var take := mini(owed, budget)
		if take <= 0:
			continue
		(payout.cure_sources as Dictionary)[source] = take
		payout.cures = int(payout.cures) + take
		budget -= take
		if owed - take > 0:
			owed_sources[source] = owed - take
		else:
			owed_sources.erase(source)
	reward.cures = int(reward.cures) - int(payout.cures)
	payout_count += 1
	var finished := is_empty_reward(reward)
	if finished:
		record.state = State.OPENED
		opened_count += 1
	payout["remaining"] = not finished
	return payout


func prune(id: int) -> bool:
	# Removes an OPENED record (its key stays in the ring).
	for index in range(_records.size()):
		if int(_records[index].id) == id:
			if int(_records[index].state) != State.OPENED:
				return false
			_records.remove_at(index)
			return true
	return false


func snapshot() -> Dictionary:
	var rows: Array = []
	for record in _records:
		rows.append({"id": record.id, "key": record.key, "source": record.source, "area": record.area,
			"state": State.keys()[int(record.state)], "point": record.point, "attempts": record.attempts,
			"cycles": record.cycles, "relaxed": record.relaxed,
			"reward": (record.reward as Dictionary).duplicate(true)})
	return {"records": rows, "reserved": reserved_count, "refused": refused_count, "merged": merged_count,
		"opened": opened_count, "payouts": payout_count, "open_refusals": open_refusals,
		"key_history": _key_ring.size(), "owed": owed_totals()}


# --------------------------------------------------------------- internals --

func _merge(target: Dictionary, reward: Dictionary) -> void:
	# Exact addition into the target's own dictionary (see OVERFLOW).
	var merged: Dictionary = target.reward
	merged.levels = int(merged.levels) + int(reward.levels)
	merged.cures = int(merged.cures) + int(reward.cures)
	merged.cure_slot = bool(merged.cure_slot) or bool(reward.cure_slot)
	var sources: Dictionary = merged.cure_sources
	var added: Dictionary = reward.cure_sources
	for source: StringName in added:
		sources[source] = int(sources.get(source, 0)) + int(added[source])


func _oldest_live(area: StringName) -> Dictionary:
	for record in _records:
		if int(record.state) != State.OPENED and StringName(record.area) == area:
			return record
	return {}


func _area_known(area: StringName) -> bool:
	for record in _records:
		if StringName(record.area) == area:
			return true
	return false


func _area_count() -> int:
	var seen: Array[StringName] = []
	for record in _records:
		var id := StringName(record.area)
		if not seen.has(id):
			seen.append(id)
	return seen.size()


func _remember(key: String) -> void:
	_key_ring.append(key)
	if _key_ring.size() > KEY_HISTORY:
		_key_ring.remove_at(0)
