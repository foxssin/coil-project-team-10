class_name TimedEventModel
extends RefCounted

# ---------------------------------------------------------------------------
# TimedEventModel: the pure, run-owned STATE of the Timed Survival timeline.
# No nodes, physics, audio or HUD: TimedEventController (the node) asks it and
# reports facts back, so every rule here is testable headlessly.
#
# EVENT STATES (one explicit phase per authored event, never re-entered)
#   PENDING  -> WARNING -> ACTIVE -> DONE        normal life
#   PENDING  -> MISSED                           > late_grace overdue, or the
#                                                finale/victory closed it
#   WARNING/ACTIVE -> DONE                       finished or closed
# next_start(elapsed) returns at most ONE event per call (deterministic time
# order); the controller calls it once per PLAYING frame, so a long hitch or
# a closed modal never starts several events in one frame, and an event that
# is grossly late is MISSED instead of caught up.
#
# OBELISK HOLD (advance_hold)
# Charge grows only while the controller reports "inside" on a PLAYING frame
# (pause and every modal simply do not call it). Leaving the circle resets it
# to zero. Each call credits at most MAX_HOLD_STEP seconds, so one long frame
# can never complete the 12 s hold. Completion is reported ONCE.
#
# GUARDIAN COHORT LEDGER
#   slots      cohort_size required guardians, slot 0..n-1
#   members    instance id -> slot of the node currently filling that slot
#   kill       record_kill(id): ONLY the Arena's accepted kill pipeline calls
#              the controller for a genuine death; a slot is DEFEATED once
#   loss       record_loss(id): the node left WITHOUT that accepted kill
#              (deletion, cleanup, a refused kill): the slot is free again and
#              needs a replacement, bounded by replacements_left
#   cleared    every slot DEFEATED -> claim_reward() returns true ONCE
#   failed     a loss without replacement budget (or a spawn that never finds
#              a fair point) abandons the cohort: no reward, nothing blocks
# ---------------------------------------------------------------------------

enum Phase { PENDING, WARNING, ACTIVE, DONE, MISSED }
enum Cohort { NONE, SUMMONING, FIGHTING, CLEARED, FAILED }

const EVENT_RING := &"runner_ring"
const EVENT_OBELISK := &"cursed_obelisk"
const EVENT_VULTURES := &"vulture_wave"
const TIME_EPSILON := 0.000001
# Largest credit one frame may add to the hold charge (seconds).
const MAX_HOLD_STEP := 0.25

var schedule: TimedEventSchedule
var finale_time: float = 300.0
# [{"id", "time", "phase", "started_at"}] sorted by time (fixed size 3).
var events: Array[Dictionary] = []

var hold_charge: float = 0.0
var hold_complete := false
var hold_resets: int = 0

var cohort_state: Cohort = Cohort.NONE
var cohort_size: int = 0
var replacements_left: int = 0
var reward_claimed := false
# slot -> true once that slot's guardian was genuinely defeated.
var _defeated_slots: Dictionary = {}
# instance id -> slot of the live node filling it.
var _members: Dictionary = {}

# Diagnostics (validation; never read by gameplay).
var starts: int = 0
var missed: int = 0
var kills_credited: int = 0
var kills_ignored: int = 0
var losses: int = 0
var replacements_used: int = 0


func _init(source: TimedEventSchedule = null, finale_seconds: float = 300.0) -> void:
	schedule = (source if source != null else TimedEventSchedule.new()).sanitized()
	finale_time = maxf(1.0, finale_seconds if is_finite(finale_seconds) else 300.0)
	var rows := [[EVENT_RING, schedule.ring_seconds], [EVENT_OBELISK, schedule.obelisk_seconds],
		[EVENT_VULTURES, schedule.vulture_seconds]]
	rows.sort_custom(func(a: Array, b: Array) -> bool: return float(a[1]) < float(b[1]))
	for row: Array in rows:
		var phase := Phase.PENDING
		# An event at or after the finale never starts (no invented variant).
		if float(row[1]) + TIME_EPSILON >= finale_time:
			phase = Phase.MISSED
			missed += 1
		events.append({"id": row[0], "time": float(row[1]), "phase": phase, "started_at": -1.0})


# ----------------------------------------------------------------- timeline --

func next_start(elapsed: float) -> StringName:
	# The ONE event that may start now, or &"". Overdue events beyond the
	# grace window become MISSED (never caught up).
	if not is_finite(elapsed):
		return &""
	for event in events:
		if int(event.phase) != Phase.PENDING:
			continue
		if elapsed + TIME_EPSILON < float(event.time):
			return &""
		if elapsed > float(event.time) + schedule.late_grace_seconds:
			event.phase = Phase.MISSED
			missed += 1
			continue
		return StringName(event.id)
	return &""


func mark_started(id: StringName, elapsed: float) -> bool:
	var event := _event(id)
	if event.is_empty() or int(event.phase) != Phase.PENDING:
		return false
	event.phase = Phase.WARNING
	event.started_at = elapsed
	starts += 1
	return true


func set_phase(id: StringName, phase: Phase) -> bool:
	# Forward-only (DONE/MISSED are terminal).
	var event := _event(id)
	if event.is_empty():
		return false
	var current := int(event.phase)
	if current == Phase.DONE or current == Phase.MISSED or phase <= current:
		return false
	event.phase = phase
	return true


func phase_of(id: StringName) -> Phase:
	var event := _event(id)
	return int(event.phase) as Phase if not event.is_empty() else Phase.MISSED


func close_pending() -> int:
	# The finale (or the victory) closes every event that has not started.
	var closed := 0
	for event in events:
		if int(event.phase) == Phase.PENDING:
			event.phase = Phase.MISSED
			missed += 1
			closed += 1
	return closed


func time_of(id: StringName) -> float:
	var event := _event(id)
	return float(event.time) if not event.is_empty() else INF


# ------------------------------------------------------------- obelisk hold --

func advance_hold(inside: bool, step: float) -> bool:
	# See OBELISK HOLD. Returns true exactly once, on completion.
	if hold_complete or not is_finite(step) or step <= 0.0:
		return false
	if not inside:
		if hold_charge > 0.0:
			hold_resets += 1
		hold_charge = 0.0
		return false
	hold_charge = minf(schedule.obelisk_hold_seconds, hold_charge + minf(step, MAX_HOLD_STEP))
	if hold_charge + TIME_EPSILON >= schedule.obelisk_hold_seconds:
		hold_charge = schedule.obelisk_hold_seconds
		hold_complete = true
		return true
	return false


func hold_ratio() -> float:
	return clampf(hold_charge / maxf(schedule.obelisk_hold_seconds, 0.001), 0.0, 1.0)


# ------------------------------------------------------------------- cohort --

func begin_cohort(size: int) -> bool:
	if cohort_state != Cohort.NONE or size <= 0:
		return false
	cohort_size = size
	replacements_left = schedule.obelisk_replacements
	cohort_state = Cohort.SUMMONING
	return true


func open_slots() -> Array[int]:
	# Slots that are neither defeated nor filled by a live member (ascending).
	var result: Array[int] = []
	if cohort_state != Cohort.SUMMONING and cohort_state != Cohort.FIGHTING:
		return result
	var filled := {}
	for id: int in _members:
		filled[int(_members[id])] = true
	for slot in range(cohort_size):
		if not _defeated_slots.has(slot) and not filled.has(slot):
			result.append(slot)
	return result


func register_member(slot: int, instance_id: int) -> bool:
	if not open_slots().has(slot) or instance_id == 0 or _members.has(instance_id):
		return false
	_members[instance_id] = slot
	if open_slots().is_empty():
		cohort_state = Cohort.FIGHTING
	return true


func is_member(instance_id: int) -> bool:
	return _members.has(instance_id)


func record_kill(instance_id: int) -> bool:
	# A GENUINE accepted death of a live member. Anything else is ignored.
	if not _members.has(instance_id) or (cohort_state != Cohort.FIGHTING and cohort_state != Cohort.SUMMONING):
		kills_ignored += 1
		return false
	var slot := int(_members[instance_id])
	_members.erase(instance_id)
	_defeated_slots[slot] = true
	kills_credited += 1
	if _defeated_slots.size() >= cohort_size:
		cohort_state = Cohort.CLEARED
	return true


func record_loss(instance_id: int) -> bool:
	# The member left without an accepted kill. Returns true when its slot
	# may be refilled (replacement budget left); false abandons the cohort.
	if not _members.has(instance_id):
		return false
	_members.erase(instance_id)
	losses += 1
	if cohort_state != Cohort.SUMMONING and cohort_state != Cohort.FIGHTING:
		return false
	if replacements_left <= 0:
		fail_cohort()
		return false
	replacements_left -= 1
	replacements_used += 1
	cohort_state = Cohort.SUMMONING
	return true


func fail_cohort() -> void:
	if cohort_state == Cohort.CLEARED or cohort_state == Cohort.NONE:
		return
	cohort_state = Cohort.FAILED
	_members.clear()


func cancel_cohort() -> void:
	# The victory/result closes a cohort that is still fighting: no reward.
	if cohort_state == Cohort.SUMMONING or cohort_state == Cohort.FIGHTING:
		cohort_state = Cohort.FAILED
		_members.clear()


func claim_reward() -> bool:
	# THE once-only reward boundary of the obelisk.
	if cohort_state != Cohort.CLEARED or reward_claimed:
		return false
	reward_claimed = true
	return true


func defeated_count() -> int:
	return _defeated_slots.size()


func live_member_ids() -> Array[int]:
	var result: Array[int] = []
	for id: int in _members:
		result.append(id)
	return result


func snapshot() -> Dictionary:
	var rows: Array = []
	for event in events:
		rows.append({"id": event.id, "time": event.time, "phase": Phase.keys()[int(event.phase)],
			"started_at": event.started_at})
	return {"events": rows, "finale_time": finale_time, "hold_charge": hold_charge,
		"hold_complete": hold_complete, "hold_resets": hold_resets,
		"cohort": Cohort.keys()[cohort_state], "cohort_size": cohort_size, "defeated": _defeated_slots.size(),
		"members": _members.size(), "replacements_left": replacements_left, "reward_claimed": reward_claimed,
		"starts": starts, "missed": missed, "kills_credited": kills_credited, "kills_ignored": kills_ignored,
		"losses": losses, "replacements_used": replacements_used}


func _event(id: StringName) -> Dictionary:
	for event in events:
		if StringName(event.id) == id:
			return event
	return {}
