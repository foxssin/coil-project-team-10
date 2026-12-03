class_name IdentityEncounterModel
extends RefCounted

# ---------------------------------------------------------------------------
# IdentityEncounterModel: the pure, synchronous offer and ONE-reservation
# transaction of an identity encounter (the Forgotten Shelter). No nodes, no
# audio, no flow: IdentityEncounter owns those and grants the reward.
#
# FROZEN OFFER
# create_offer() freezes {token, identity, area, point, hint} for the run's
# ACTUAL identity at that moment ("human" until a mutation is really chosen).
# Repeated opens never replace a pending offer.
#
# CLAIM (claim(), one call, no await)
#   - a wrong token or an unknown kind changes nothing;
#   - LEAVE always works and consumes nothing (a later retry is allowed);
#   - ACCEPT re-checks: not completed, not expired, same area, in reach, the
#     caller's live `permission` ("" = allowed) and the SAME identity as the
#     frozen offer. A changed identity returns {"stale": true}: the caller
#     refreshes the offer (new token, the other presentation) and the old
#     token can never claim;
#   - success sets `completed` FIRST (the single reservation shared by both
#     identity variants), then returns the identity to reward. Nothing can
#     reserve twice: later offers, replays and stale callbacks are refused.
# ---------------------------------------------------------------------------

const ACCEPT := &"accept"
const LEAVE := &"leave"
const HUMAN := ProgressMetrics.IDENTITY_HUMAN
const MUTATED := ProgressMetrics.IDENTITY_MUTATED

var token: int = 0
var pending: Dictionary = {}
# THE once-per-run reservation (see CLAIM).
var completed := false
var completed_identity: StringName = &""
# Diagnostics.
var offers: int = 0
var claims: int = 0
var leaves: int = 0
var rejections: int = 0
var stale_claims: int = 0
var refreshes: int = 0


static func identity_of(state: RunState) -> StringName:
	return HUMAN if state == null or state.mutations.is_human() else MUTATED


func has_offer() -> bool:
	return not pending.is_empty()


func create_offer(rules: IdentityEncounterDefinition, state: RunState, area: StringName,
		point: Vector3, player_point: Vector3) -> bool:
	if completed or has_offer() or rules == null or not rules.is_valid() or state == null or state.expired:
		return false
	if not point.is_finite() or not player_point.is_finite() or _distance(point, player_point) > rules.interact_radius:
		return false
	_freeze(rules, state, area, point)
	return true


func refresh_identity(rules: IdentityEncounterDefinition, state: RunState) -> bool:
	# The identity changed under an open offer: freeze a NEW offer (new token)
	# with the current presentation. The old token can no longer claim.
	if not has_offer() or completed or state == null:
		return false
	if StringName(pending.get("identity", &"")) == identity_of(state):
		return false
	var area := StringName(pending.get("area", &""))
	var point: Vector3 = pending.get("point", Vector3.ZERO)
	pending.clear()
	_freeze(rules, state, area, point)
	refreshes += 1
	return true


func can_claim(rules: IdentityEncounterDefinition, state: RunState, area: StringName, player_point: Vector3) -> bool:
	if not has_offer() or completed or rules == null or not rules.is_valid() or state == null or state.expired:
		return false
	if area != StringName(pending.get("area", &"")) or not player_point.is_finite():
		return false
	return _distance(pending.get("point", Vector3.ZERO), player_point) <= rules.interact_radius


func claim(offer_token: int, kind: StringName, rules: IdentityEncounterDefinition, state: RunState,
		area: StringName, player_point: Vector3, permission: String = "") -> Dictionary:
	if not has_offer() or offer_token != token or kind not in [ACCEPT, LEAVE]:
		rejections += 1
		return {"ok": false}
	if kind == LEAVE:
		pending.clear()
		leaves += 1
		return {"ok": true, "left": true}
	if StringName(pending.get("identity", &"")) != identity_of(state):
		stale_claims += 1
		rejections += 1
		return {"ok": false, "stale": true}
	if not can_claim(rules, state, area, player_point):
		rejections += 1
		return {"ok": false}
	if not permission.is_empty():
		rejections += 1
		return {"ok": false, "reason": permission}
	# Reserve BEFORE anything is granted (see CLAIM).
	completed = true
	var identity := StringName(pending.get("identity", HUMAN))
	completed_identity = identity
	pending.clear()
	claims += 1
	return {"ok": true, "left": false, "identity": identity}


func cancel() -> void:
	pending.clear()


func snapshot() -> Dictionary:
	return {"token": token, "pending": pending.duplicate(), "completed": completed,
		"completed_identity": completed_identity, "offers": offers, "claims": claims, "leaves": leaves,
		"rejections": rejections, "stale_claims": stale_claims, "refreshes": refreshes}


func _freeze(rules: IdentityEncounterDefinition, state: RunState, area: StringName, point: Vector3) -> void:
	token += 1
	offers += 1
	pending = {"identity": identity_of(state), "area": area, "point": point,
		"hint": rules.hint_rank > 0 and state.insight.get_rank() >= rules.hint_rank}


static func _distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()
