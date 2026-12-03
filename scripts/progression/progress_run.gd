class_name ProgressRun
extends RefCounted

# ---------------------------------------------------------------------------
# ProgressRun: the meta-progression view of ONE run, created by the
# ProgressionService (GameProgress.begin_run) when an Arena starts and held
# by that Arena. It freezes the run's identifying facts and accepts each
# committed gameplay fact at most once.
#
# STATE MACHINE (one owner: this object; the service checks identity)
#   ACTIVE -> FINISHED   finish(): the run reached its result screen. The
#                        frozen result commits run-end statistics ONCE.
#   ACTIVE -> ABANDONED  abandon(): Restart, Title, debug Reset, a newer run
#                        or the application closing. Run-end statistics of an
#                        abandoned run are never committed.
#   FINISHED and ABANDONED are terminal: later results, milestones, deferred
#   callbacks or replays are rejected and counted.
#
# FROZEN FACTS (set at creation, never changed by gameplay)
#   generation       process-unique run number from the service
#   character_id     CharacterDefinition.id of the Player actually spawned
#   mode             &"endless" or &"survival"
#   starting_map_id  MapDefinition.id of the starting world
#   eligible         false = TAINTED (debug fixture, debug bypass). A tainted
#                    run commits nothing: no statistics, achievements,
#                    unlocks or platform requests.
#
# MILESTONES (verified facts that commit IMMEDIATELY while ACTIVE)
#   record_milestone(id, subject) with an id from ProgressMetrics.MILESTONES.
#   Each (id, subject) pair is accepted once per run, so a re-entered area
#   or a replayed signal cannot count twice. A milestone stays committed if
#   the player later restarts or quits: it was earned and saved already.
# Pure model: no autoload identifiers. The sink is the service callback
#   func(run: ProgressRun, kind: StringName, payload: Dictionary) -> bool.
# ---------------------------------------------------------------------------

enum State { ACTIVE, FINISHED, ABANDONED }

const KIND_MILESTONE := &"milestone"
const KIND_RESULT := &"result"
const KIND_ABANDON := &"abandon"
const MAX_MILESTONES := 16
const MAX_TAINT_REASONS := 8

var generation: int = 0
var state: State = State.ACTIVE
var character_id: StringName = &""
var mode: StringName = &""
var starting_map_id: StringName = &""
var eligible := true
var taint_reasons := PackedStringArray()
# Accepted milestone keys ("id|subject") of this run (bounded).
var milestones: Dictionary = {}
# Diagnostics.
var committed_facts: int = 0
var rejected_calls: int = 0
var _sink: Callable


func _init(run_generation: int = 0, facts: Dictionary = {}, sink: Callable = Callable()) -> void:
	generation = run_generation
	character_id = ProgressMetrics.as_id(facts.get("character_id", &""))
	mode = ProgressMetrics.as_id(facts.get("mode", &""))
	starting_map_id = ProgressMetrics.as_id(facts.get("starting_map_id", &""))
	_sink = sink
	if not bool(facts.get("eligible", true)):
		taint(StringName(String(facts.get("taint_reason", "ineligible"))))


func is_active() -> bool:
	return state == State.ACTIVE


func is_tainted() -> bool:
	return not eligible


func taint(reason: StringName) -> void:
	# Irreversible for this run. Facts already committed earlier in the run
	# stay committed; everything after the taint is ignored.
	eligible = false
	if taint_reasons.size() < MAX_TAINT_REASONS and not taint_reasons.has(String(reason)):
		taint_reasons.append(String(reason))


func record_milestone(milestone_id: StringName, subject: StringName = &"") -> bool:
	if state != State.ACTIVE or not ProgressMetrics.is_valid_milestone(milestone_id, subject):
		rejected_calls += 1
		return false
	var key := "%s|%s" % [milestone_id, subject]
	if milestones.has(key) or milestones.size() >= MAX_MILESTONES:
		rejected_calls += 1
		return false
	milestones[key] = true
	if not eligible:
		return false
	return _deliver(KIND_MILESTONE, {"id": milestone_id, "subject": subject})


func finish(result: Dictionary) -> bool:
	# result: "victory", "survival_requirement_met", "elapsed", "kills",
	# "bosses_defeated" (see ProgressMetrics.apply_run_result). The frozen
	# run facts are added here, so a caller cannot change them at the end.
	if state != State.ACTIVE:
		rejected_calls += 1
		return false
	state = State.FINISHED
	if not eligible:
		_deliver(KIND_ABANDON, {})
		return false
	var payload := result.duplicate()
	payload["character_id"] = character_id
	payload["mode"] = mode
	payload["starting_map_id"] = starting_map_id
	return _deliver(KIND_RESULT, payload)


func abandon() -> bool:
	if state != State.ACTIVE:
		return false
	state = State.ABANDONED
	_deliver(KIND_ABANDON, {})
	return true


func snapshot() -> Dictionary:
	return {"generation": generation, "state": State.keys()[state], "character_id": character_id,
		"mode": mode, "starting_map_id": starting_map_id, "eligible": eligible,
		"taint_reasons": taint_reasons, "milestones": milestones.keys(),
		"committed_facts": committed_facts, "rejected_calls": rejected_calls}


func _deliver(kind: StringName, payload: Dictionary) -> bool:
	if not _sink.is_valid():
		return false
	var accepted := bool(_sink.call(self, kind, payload))
	if accepted and kind != KIND_ABANDON:
		committed_facts += 1
	return accepted
