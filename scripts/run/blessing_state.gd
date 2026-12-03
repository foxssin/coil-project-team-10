class_name BlessingState
extends RefCounted

# ---------------------------------------------------------------------------
# BlessingState: the ONE temporary oasis blessing of a run (package 4).
#
# OWNERSHIP AND LIFETIME
# The Arena creates one BlessingState in _ready() next to its RunState and
# is its only writer. Restart/Title replace the arena, so a new run always
# starts without a blessing. Player never stores a blessing: the arena
# pushes the two plain multipliers below to Player.set_blessing_modifiers()
# whenever the blessing starts, changes or ends.
#
# RULES (approved package 4 design)
#   - at most ONE active blessing;
#   - the SAME blessing again refreshes its time to the full duration (it
#     never stacks: +10% stays +10%, 30 s stays at most 30 s);
#   - a DIFFERENT blessing replaces the old one completely (the reward card
#     says so before the player chooses);
#   - time only passes in advance(delta), which the arena calls from PLAYING
#     frames only, so pause, upgrade and oasis modals and result screens
#     freeze the remaining time.
#
# NO DRIFT BY CONSTRUCTION
# Multipliers are DERIVED from the active (sanitized) definition every time
# they are asked for; nothing multiplies a stored base value. Expiry or
# replacement simply makes them 1.0 or the new factor, so no base stat is
# ever divided back and nothing accumulates over frames or repeated grants.
# ---------------------------------------------------------------------------

const RESULT_GRANTED := &"granted"
const RESULT_REFRESHED := &"refreshed"
const RESULT_REPLACED := &"replaced"
const RESULT_REJECTED := &"rejected"
const EVENT_NONE := &""
const EVENT_EXPIRED := &"expired"

const SNAPSHOT_VERSION := 1

# The active blessing (a sanitized copy) or null.
var active: BlessingDefinition = null
var remaining: float = 0.0

# Statistics (telemetry/tests; never read by gameplay).
var grants: int = 0
var refreshes: int = 0
var replacements: int = 0
var expiries: int = 0


func is_active() -> bool:
	return active != null and remaining > 0.0


func get_active_id() -> StringName:
	return active.id if is_active() else &""


func get_ratio() -> float:
	if not is_active():
		return 0.0
	return clampf(remaining / maxf(active.duration_seconds, 0.001), 0.0, 1.0)


func get_move_multiplier() -> float:
	if is_active() and active.kind == BlessingDefinition.KIND_MOVE_SPEED:
		return active.get_multiplier()
	return 1.0


func get_attack_rate_multiplier() -> float:
	if is_active() and active.kind == BlessingDefinition.KIND_ATTACK_RATE:
		return active.get_multiplier()
	return 1.0


func apply(definition: BlessingDefinition) -> StringName:
	# Grants, refreshes or replaces (see RULES). Returns a RESULT_* code.
	if definition == null:
		return RESULT_REJECTED
	var clean := definition.sanitized()
	var result := RESULT_GRANTED
	if is_active():
		result = RESULT_REFRESHED if active.id == clean.id else RESULT_REPLACED
	match result:
		RESULT_GRANTED:
			grants += 1
		RESULT_REFRESHED:
			refreshes += 1
		RESULT_REPLACED:
			replacements += 1
	active = clean
	remaining = clean.duration_seconds
	return result


func advance(delta: float) -> StringName:
	# One PLAYING frame. Returns EVENT_EXPIRED once, when the time runs out.
	if not is_active() or not is_finite(delta) or delta <= 0.0:
		return EVENT_NONE
	remaining = maxf(0.0, remaining - delta)
	if remaining <= 0.0:
		active = null
		remaining = 0.0
		expiries += 1
		return EVENT_EXPIRED
	return EVENT_NONE


func clear() -> void:
	active = null
	remaining = 0.0


static func blessed_interval(interval: float, rate_multiplier: float, floor_value: float) -> float:
	# THE attack-rate formula (Player and the reward card preview share it):
	# the FINAL weapon interval divided by the rate multiplier, never below
	# the weapon's floor and never longer than the unblessed interval. It is
	# recomputed from live stats for every attack, so nothing drifts.
	if not is_finite(interval) or not is_finite(rate_multiplier) or rate_multiplier <= 1.0:
		return interval
	return minf(interval, maxf(floor_value, interval / rate_multiplier))


func describe_active() -> String:
	# HUD line: "Swift Sands: +10% walk speed (23s)". Empty when inactive.
	# Package 11: rendered in the current language each time the HUD asks.
	if not is_active():
		return ""
	return LocText.tr_format("{blessing}: {effect} ({seconds}s)", {"blessing": LocText.msg(active.display_name),
		"effect": active.describe_short(), "seconds": ceili(remaining)})


# ----------------------------------------------------------------- snapshot --
# Plain data for inspection/validation and possible future persistence.
# Area travel already preserves this same live blessing and its remaining time.

func to_snapshot() -> Dictionary:
	return {
		"version": SNAPSHOT_VERSION,
		"id": get_active_id(),
		"remaining": remaining if is_active() else 0.0,
	}


func restore_snapshot(data: Dictionary, pool: Array[BlessingDefinition]) -> bool:
	# Looks the ID up in the given pool (the run's OasisRewardRules) and
	# clamps the time to that definition. Unknown version -> false, no change.
	if int(data.get("version", -1)) != SNAPSHOT_VERSION:
		return false
	clear()
	var wanted := StringName(str(data.get("id", "")))
	if wanted == &"":
		return true
	for definition in pool:
		if definition != null and definition.id == wanted:
			active = definition.sanitized()
			var raw: Variant = data.get("remaining", 0.0)
			var value := float(raw) if (raw is float or raw is int) else 0.0
			remaining = clampf(value, 0.0, active.duration_seconds) if is_finite(value) else 0.0
			if remaining <= 0.0:
				clear()
			return true
	return true


func stats_snapshot() -> Dictionary:
	return {"grants": grants, "refreshes": refreshes, "replacements": replacements,
		"expiries": expiries, "active": get_active_id(), "remaining": remaining}
