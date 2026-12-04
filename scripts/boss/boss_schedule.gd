class_name BossSchedule
extends RefCounted

# ---------------------------------------------------------------------------
# BossSchedule: the pure MODEL that decides WHEN a boss event starts and
# whether the Survival boss requirement is met.
#
# WHY A SEPARATE MODEL
# Like SpawnBudget and RunState it holds no nodes, timers or audio. The
# BossDirector node asks it once per PLAYING frame and reports what happened
# (event started / finished). Pausing, the upgrade modal and result screens
# simply do not call it, so nothing can fire behind a menu, and every rule
# here can be exercised headlessly by calling the model with arbitrary times.
#
# LIFECYCLE OF ONE EVENT
#   is_due(t)          true when no event is active, the schedule is not
#                      finished and t >= next_event_time
#   start_event(t)     the director began the arrival warning; returns the
#                      stage number (1 for the first boss of the run, 2 ...)
#   finish_event(t, defeated)
#                      the boss died (defeated = true) or was lost without a
#                      kill (defeated = false; only a bug or a test can do
#                      that, every cleanup path exempts the boss)
# See BossEventRules for the slot / no-catch-up / Survival rules; the code
# below is the single implementation of them.
#
# INVARIANTS (checked by validation)
#   - at most one active event (event_active is a single flag, start_event
#     refuses while active);
#   - stage counts started events and never decreases;
#   - Endless: next_event_time is always a slot first + k x interval and is
#     at least min_gap after the previous event finished;
#   - Survival: exactly one event unless a boss was lost without a kill;
#     after the kill the schedule is finished for good.
#
# NO SCHEDULED EVENTS (RunModePolicy.scheduled_boss_events = false; no
# shipped mode since Timed Survival Patch 2, kept as a model contract).
# disable_scheduled_events() marks the schedule finished BEFORE the
# first frame: is_due() is never true, no slot exists, seconds_until_next()
# is -1 and a debug force is refused (BossDirector.debug_force_event checks
# `finished`). There is no finale to slay, so survival_requirement_met()
# becomes "the full survival time is reached"; finale_settled() is true from
# the start. This stays the ONE Survival victory rule the Arena asks.
#
# FINALE LEAD (RunModePolicy.finale_lead_seconds; Timed Survival passes 0)
# set_finale_lead(seconds) replaces BossEventRules.survival_lead_seconds for
# THIS run before any event started: the single Survival event becomes due at
# max(1, survival_duration - seconds). With 0 the finale warning starts exactly
# when the timer reaches 5:00; the timer alone never wins, because
# survival_requirement_met() still needs first_boss_defeated.
# ---------------------------------------------------------------------------

const HISTORY_LIMIT := 64
# Time comparisons tolerate this much float noise.
const TIME_EPSILON := 0.000001

var rules: BossEventRules
var survival := false
var survival_duration: float = 300.0

# Active time at which the next event becomes due.
var next_event_time: float = 0.0
# Number of events started so far (= the stage of the latest boss).
var stage: int = 0
var event_active := false
# Survival only: no further event will ever start.
var finished := false
var first_boss_defeated := false
# False: this run has no scheduled boss events at all (see NO SCHEDULED EVENTS).
var scheduled_events := true
var bosses_defeated: int = 0
var bosses_lost: int = 0
# See FINALE LEAD; < 0 = the rules' survival_lead_seconds.
var finale_lead_seconds: float = -1.0
# Start times of events (capped), for validation and the report.
var start_history: Array[float] = []


func _init(source_rules: BossEventRules = null, survival_mode: bool = false, duration: float = 300.0) -> void:
	rules = (source_rules if source_rules != null else BossEventRules.new()).sanitized()
	survival = survival_mode
	survival_duration = maxf(0.1, duration if is_finite(duration) else 300.0)
	next_event_time = first_event_time()


func disable_scheduled_events() -> void:
	# See NO SCHEDULED EVENTS. Refused once an event has started (the policy
	# is applied at configure time, before the first PLAYING frame).
	if event_active or stage > 0:
		return
	scheduled_events = false
	finished = true
	next_event_time = INF


func set_finale_lead(seconds: float) -> bool:
	# See FINALE LEAD. Survival schedules only, refused once an event started.
	if not survival or not scheduled_events or event_active or stage > 0 or not is_finite(seconds):
		return false
	finale_lead_seconds = clampf(seconds, 0.0, 3600.0)
	next_event_time = first_event_time()
	return true


func finale_settled() -> bool:
	# True when no scheduled finale can still be required: it was slain, or
	# this run has none.
	return first_boss_defeated or not scheduled_events


func first_event_time() -> float:
	# Survival: the finale arrives survival_lead_seconds before the clock ends
	# (240 s of a 300 s run), never before 1 s. Endless: the first slot.
	if survival:
		var lead := finale_lead_seconds if finale_lead_seconds >= 0.0 else rules.survival_lead_seconds
		return maxf(1.0, survival_duration - lead)
	return rules.first_event_seconds


func is_due(elapsed: float) -> bool:
	if event_active or finished or not is_finite(elapsed):
		return false
	return elapsed + TIME_EPSILON >= next_event_time


func start_event(elapsed: float) -> int:
	# Returns the stage of the new event, or 0 when it may not start (an
	# event is already active, or the schedule is finished/not due yet).
	if not is_due(elapsed):
		return 0
	event_active = true
	stage += 1
	start_history.append(elapsed)
	if start_history.size() > HISTORY_LIMIT:
		start_history.remove_at(0)
	return stage


func finish_event(elapsed: float, defeated: bool) -> void:
	# The current event is over. Safe to call when nothing is active.
	if not event_active:
		return
	event_active = false
	if not is_finite(elapsed):
		elapsed = next_event_time
	if defeated:
		bosses_defeated += 1
		first_boss_defeated = true
	else:
		bosses_lost += 1
	if survival:
		if first_boss_defeated:
			# The Survival finale happened: no second boss, ever.
			finished = true
		else:
			# Lost without a kill: the run cannot be won without one.
			next_event_time = elapsed + rules.survival_retry_seconds
		return
	next_event_time = slot_at_or_after(elapsed + rules.min_gap_seconds)


func slot_at_or_after(time_value: float) -> float:
	# The first Endless slot (first + k x interval, k >= 0) at or after the
	# given time. Skipped slots are simply never returned (no catch-up).
	var first := rules.first_event_seconds
	if not is_finite(time_value) or time_value <= first:
		return first
	var k := ceilf((time_value - first) / rules.interval_seconds - TIME_EPSILON)
	return first + maxf(0.0, k) * rules.interval_seconds


func seconds_until_next(elapsed: float) -> float:
	# For the HUD ("Next boss in 01:23"); -1 when no event is pending.
	if event_active or finished:
		return -1.0
	return maxf(0.0, next_event_time - elapsed)


func survival_requirement_met(elapsed: float) -> bool:
	# Survival victory needs BOTH the full time and the boss defeated. The
	# Arena makes the decision; this is the single rule it asks.
	if not survival or not is_finite(elapsed):
		return false
	return finale_settled() and elapsed + TIME_EPSILON >= survival_duration


func to_snapshot() -> Dictionary:
	# Plain data for inspection and validation. Area travel preserves this
	# SAME live schedule; it does not serialize/restore it or restart its slots.
	return {
		"version": 1,
		"survival": survival,
		"survival_duration": survival_duration,
		"next_event_time": next_event_time,
		"stage": stage,
		"event_active": event_active,
		"finished": finished,
		"first_boss_defeated": first_boss_defeated,
		"scheduled_events": scheduled_events,
		"finale_lead_seconds": finale_lead_seconds,
		"bosses_defeated": bosses_defeated,
		"bosses_lost": bosses_lost,
	}
