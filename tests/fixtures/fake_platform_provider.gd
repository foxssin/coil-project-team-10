extends PlatformProvider

# Test-only provider: an in-memory stand-in used to exercise the
# PlatformProvider contract (readiness state machine, refusal before READY,
# duplicate suppression, confirmation only after flush). It is NOT a Steam
# mock and proves nothing about Steam behaviour. Never shipped.

var fail_start := false
var queued: Array[String] = []
var confirmed: Dictionary = {}
var flushes := 0


func get_provider_id() -> StringName:
	return &"fake"


func start() -> bool:
	if not _set_state(State.STARTING):
		return false
	if fail_start:
		last_error = "Fake backend refused to start."
		_set_state(State.FAILED)
		return false
	return true


func poll(_delta: float) -> void:
	if state == State.STARTING:
		_set_state(State.READY)


func queue_achievement(api_name: String) -> bool:
	if not is_ready():
		return false
	if not queued.has(api_name) and not confirmed.has(api_name):
		queued.append(api_name)
	return true


func is_achievement_confirmed(api_name: String) -> bool:
	return confirmed.has(api_name)


func flush() -> bool:
	if not is_ready():
		return false
	flushes += 1
	for api_name in queued:
		confirmed[api_name] = true
	queued.clear()
	return true
