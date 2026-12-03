class_name InsightDiscoveryModel
extends RefCounted

# Pure, synchronous reward transaction. Arena owns flow/audio; the field owns
# meshes and positions. This object freezes one offer, validates its token,
# proximity, area, rank and identity, and records the claim BEFORE awarding
# anything. No await/callback can split the claim into two transactions.
#
# REWARD KINDS (see InsightDiscoveryDefinition) are handled by EXPLICIT
# branches. create_offer() refuses any kind it does not know, and claim()
# re-checks the frozen kind BEFORE touching the ledger, so a new/typo kind can
# never fall through into the XP grant.
#
# SUMMON (package 10: the Thirsting Saint's mirrored oasis)
# Accepting a summon is NOT a reward. The model only:
#   1. revalidates token, proximity, area, rank, identity and the ledger
#      (room for the activation record PLUS one reserved completion slot);
#   2. refuses when the caller's `permission` string is non-empty. The Arena
#      computes it from the BossDirector (no active/due boss event, encounter
#      still dormant), the cistern trial and a due Survival win, immediately
#      before calling claim(), in the same synchronous call chain;
#   3. records the ACTIVATION id (the run's at-most-once boundary, also the
#      id that hides the mirror) and reserves the completion slot;
#   4. returns {"summon": true, ...}. The Arena then starts the encounter.
# A rejected/blocked summon changes nothing and the menu is redrawn with the
# SAME token; Leave is always enabled, so the paused player is never trapped.
# Reopening the site later creates a new token but can never reroll anything:
# a summon has no random content, and claimed sites are hidden.
const INTERACT_DISTANCE := 3.0
const ACCEPT := &"accept"
const LEAVE := &"leave"
const KNOWN_REWARDS := ["xp", "level", "summon"]
var token := 0
var pending: Dictionary = {}
var claims := 0
var rejections := 0
# Package 10 diagnostics: summons confirmed, summons refused by permission.
var summons := 0
var summon_refusals := 0


func create_offer(definition: InsightDiscoveryDefinition, area: StringName,
		point: Vector3, state: RunState, player_point: Vector3) -> bool:
	# Repeated opens cannot replace/reroll the current offer. In particular,
	# XP is frozen at the level where the player examined the memory cache.
	if not pending.is_empty() or definition == null or not definition.allows(area):
		return false
	if not KNOWN_REWARDS.has(definition.reward_kind) or state.expired or not point.is_finite() \
			or not player_point.is_finite() or player_point.distance_to(point) > INTERACT_DISTANCE:
		return false
	if not state.insight.can_access(definition.required_rank, state.mutations.is_human(), StringName(definition.identity)) \
			or state.insight.has_discovered(definition.claim_id(area)):
		return false
	token += 1
	pending = {"id": definition.claim_id(area), "area": area, "point": point,
		"rank": definition.required_rank, "identity": StringName(definition.identity),
		"title": definition.display_name, "text": definition.describe(state.mutations.is_human()),
		"reward": definition.reward_kind, "definition": definition.id,
		"xp": clampi(ceili(float(state.xp_to_next_level()) * definition.xp_fraction), 1, RunState.MAX_XP_PER_GRANT)}
	return true


func is_summon() -> bool:
	return not pending.is_empty() and String(pending.get("reward", "")) == "summon"


func can_claim(state: RunState, area: StringName, player_point: Vector3) -> bool:
	if pending.is_empty() or state.expired or area != pending.area or not player_point.is_finite():
		return false
	# A summon needs its activation record AND a held completion slot.
	var room := state.insight.has_capacity_for(2) if is_summon() else state.insight.has_capacity()
	return player_point.distance_to(pending.point) <= INTERACT_DISTANCE \
		and state.insight.can_access(int(pending.rank), state.mutations.is_human(), pending.identity) \
		and not state.insight.has_discovered(pending.id) and room


func options(state: RunState, area: StringName, player_point: Vector3, permission: String = "") -> Array:
	# `permission` is only consulted for a summon (see SUMMON): a non-empty
	# reason disables Accept and is shown on the card. Leave stays enabled.
	# Package 11: texts are LocText descriptors / source messages, rendered
	# by the menu in the current language. `permission` is itself a complete
	# source sentence (Arena/BossDirector), shown on its own line after
	# "Unavailable right now." instead of being glued into a sentence.
	if pending.is_empty():
		return []
	var enabled := can_claim(state, area, player_point)
	if is_summon():
		var lines: Array = [LocText.msg("An optional boss fight. A marked warning shows where it rises."),
			LocText.msg("Victory: +1 level with a normal upgrade choice and a Cure on the ground.")]
		if not enabled:
			lines = [LocText.msg("Unavailable: already answered, out of reach, or the discovery ledger is full.")]
		elif not permission.is_empty():
			enabled = false
			lines = [LocText.msg("Unavailable right now."), LocText.msg(permission)]
		return [
			{"kind": ACCEPT, "title": LocText.msg("Summon the Thirsting Saint"), "lines": lines, "enabled": enabled},
			{"kind": LEAVE, "title": LocText.msg("Leave the water still"),
				"lines": [LocText.msg("Nothing happens. You may return later.")], "enabled": true},
		]
	var reward_text := LocText.msg("+1 level with a normal upgrade choice (once per run)")
	if pending.reward == "xp":
		reward_text = LocText.msg("+{xp} XP (once in this area)", {"xp": int(pending.xp)})
	if not enabled:
		reward_text = LocText.msg("Unavailable: claimed, unreachable, or discovery ledger full.")
	return [
		{"kind": ACCEPT, "title": LocText.msg("Accept the memory"), "lines": [reward_text], "enabled": enabled},
		{"kind": LEAVE, "title": LocText.msg("Leave undisturbed"),
			"lines": [LocText.msg("No reward. You may examine it again later.")], "enabled": true},
	]


func claim(offer_token: int, kind: StringName, state: RunState,
		area: StringName, player_point: Vector3, permission: String = "") -> Dictionary:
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
	var reward := String(offer.get("reward", ""))
	# Explicit kind check BEFORE the ledger: nothing unknown is ever recorded.
	if not KNOWN_REWARDS.has(reward):
		rejections += 1
		return {"ok": false}
	if reward == "summon":
		return _claim_summon(offer, state, permission)
	# try_discover() is the global at-most-once boundary, including the
	# shared shrine ID across surface/cistern. Never reward a false result.
	if not state.insight.try_discover(offer.id, int(offer.rank)):
		rejections += 1
		return {"ok": false}
	cancel()
	claims += 1
	if reward == "level":
		state.grant_bonus_level()
		return {"ok": true, "left": false, "level": true}
	# reward == "xp" (the only remaining known kind).
	state.add_xp(int(offer.xp))
	return {"ok": true, "left": false, "level": false, "xp": int(offer.xp)}


func _claim_summon(offer: Dictionary, state: RunState, permission: String) -> Dictionary:
	# Reserve BEFORE recording: try_discover emits changed synchronously.
	# Its listeners must already see the completion hold, otherwise a listener
	# could fill the last slot between activation and reservation. A failed
	# record rolls the hold back; success publishes both together.
	if not permission.is_empty():
		summon_refusals += 1
		rejections += 1
		return {"ok": false, "reason": permission}
	if not state.insight.reserve_slot():
		rejections += 1
		return {"ok": false}
	if not state.insight.try_discover(offer.id, int(offer.rank)):
		state.insight.release_slot()
		rejections += 1
		return {"ok": false}
	cancel()
	claims += 1
	summons += 1
	return {"ok": true, "left": false, "summon": true, "point": offer.point,
		"id": offer.id, "definition": offer.get("definition", &"")}


func cancel() -> void:
	pending.clear()
