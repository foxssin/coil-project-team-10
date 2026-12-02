class_name InsightDiscoveryModel
extends RefCounted

# Pure, synchronous reward transaction. Arena owns flow/audio; the field owns
# meshes and positions. This object freezes one offer, validates its token,
# proximity, area, rank and identity, and records the claim BEFORE awarding
# anything. No await/callback can split the claim into two transactions.
const INTERACT_DISTANCE := 3.0
const ACCEPT := &"accept"
const LEAVE := &"leave"
var token := 0
var pending: Dictionary = {}
var claims := 0
var rejections := 0


func create_offer(definition: InsightDiscoveryDefinition, area: StringName,
		point: Vector3, state: RunState, player_point: Vector3) -> bool:
	# Repeated opens cannot replace/reroll the current offer. In particular,
	# XP is frozen at the level where the player examined the memory cache.
	if not pending.is_empty() or definition == null or not definition.allows(area):
		return false
	if definition.reward_kind == "none" or state.expired or not point.is_finite() \
			or not player_point.is_finite() or player_point.distance_to(point) > INTERACT_DISTANCE:
		return false
	if not state.insight.can_access(definition.required_rank, state.mutations.is_human(), StringName(definition.identity)) \
			or state.insight.has_discovered(definition.claim_id(area)):
		return false
	token += 1
	pending = {"id": definition.claim_id(area), "area": area, "point": point,
		"rank": definition.required_rank, "identity": StringName(definition.identity),
		"title": definition.display_name, "text": definition.describe(state.mutations.is_human()),
		"reward": definition.reward_kind,
		"xp": clampi(ceili(float(state.xp_to_next_level()) * definition.xp_fraction), 1, RunState.MAX_XP_PER_GRANT)}
	return true


func can_claim(state: RunState, area: StringName, player_point: Vector3) -> bool:
	if pending.is_empty() or state.expired or area != pending.area or not player_point.is_finite():
		return false
	return player_point.distance_to(pending.point) <= INTERACT_DISTANCE \
		and state.insight.can_access(int(pending.rank), state.mutations.is_human(), pending.identity) \
		and not state.insight.has_discovered(pending.id) and state.insight.has_capacity()


func options(state: RunState, area: StringName, player_point: Vector3) -> Array:
	if pending.is_empty():
		return []
	var enabled := can_claim(state, area, player_point)
	var reward_text := "+1 level with a normal upgrade choice (once per run)"
	if pending.reward == "xp":
		reward_text = "+%d XP (once in this area)" % int(pending.xp)
	if not enabled:
		reward_text = "Unavailable: claimed, unreachable, or discovery ledger full."
	return [
		{"kind": ACCEPT, "title": "Accept the memory", "lines": [reward_text], "enabled": enabled},
		{"kind": LEAVE, "title": "Leave undisturbed", "lines": ["No reward. You may examine it again later."], "enabled": true},
	]


func claim(offer_token: int, kind: StringName, state: RunState,
		area: StringName, player_point: Vector3) -> Dictionary:
	# Leaving does not consume the site. Even a now-invalid offer can always
	# be left, preventing a disabled card from trapping the paused player.
	if pending.is_empty() or offer_token != token or kind not in [ACCEPT, LEAVE]:
		rejections += 1
		return {"ok": false}
	if kind == LEAVE:
		cancel()
		return {"ok": true, "left": true}
	if not can_claim(state, area, player_point):
		rejections += 1
		return {"ok": false}
	var offer := pending.duplicate()
	# try_discover() is the global at-most-once boundary, including the
	# shared shrine ID across surface/cistern. Never reward a false result.
	if not state.insight.try_discover(offer.id, int(offer.rank)):
		rejections += 1
		return {"ok": false}
	cancel()
	claims += 1
	if offer.reward == "level":
		state.grant_bonus_level()
		return {"ok": true, "left": false, "level": true}
	state.add_xp(int(offer.xp))
	return {"ok": true, "left": false, "level": false, "xp": int(offer.xp)}


func cancel() -> void:
	pending.clear()
