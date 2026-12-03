class_name OasisRewardModel
extends RefCounted

# ---------------------------------------------------------------------------
# OasisRewardModel: the pure MODEL behind the oasis reward choice (package 4).
#
# WHO DOES WHAT
#   OasisModel        (pure)  opportunities, lifetime, cooldown, channel.
#   OasisField        (node)  site placement, visuals, drying, sounds.
#   OasisRewardModel  (this)  the FROZEN offer of three gifts and the rules
#                             that apply one of them to the run's RunState /
#                             BlessingState. No nodes, no audio, no UI.
#   Arena                     flow (Flow.OASIS), pausing, feedback, telling
#                             the field to dry up after a VALID claim.
#   OasisRewardMenu   (UI)    shows the offer, emits (token, kind).
#
# FROZEN OFFERS (same idea as the upgrade cards' current_offer)
# create_offer() builds the three options ONCE per completed channel and
# stamps them with a new token. Until a valid claim (or cancel()) every later
# call returns the SAME token and options, so redraws, focus moves and
# rejected clicks can never reroll the blessing or recompute the XP amount.
# claim() checks the token first: a click from an older offer (stale), an
# unknown kind, a disabled option or a second click after a successful claim
# (the offer is gone, so its token is stale) changes NOTHING.
#
# THE THREE GIFTS (see OasisRewardRules for the tuning)
#   KIND_DRINK     infected -> RunState.collect_cure() heals (normal 2 s
#                  immunity, infection_episode kept); healthy with room ->
#                  +1 cure; healthy with a full pouch -> disabled. The state
#                  is re-checked at claim time; a mismatch is rejected.
#   KIND_SUPPLIES  RunState.add_xp(frozen xp). Levels gained are queued in
#                  RunState.pending_level_ups for the normal upgrade modal.
#   KIND_BLESSING  BlessingState.apply(frozen definition): grant, refresh
#                  (same blessing) or replace (different blessing). Only
#                  EFFECTIVE blessings are drawn (_effective_blessings():
#                  no zero bonus, no attack-rate blessing once the unblessed
#                  final interval sits at the weapon floor; movement
#                  fallback), so the third card is never a dud.
# ONE gift per oasis: a successful claim clears the offer.
#
# RANDOMNESS: one randi_range() per created offer (the blessing draw) from
# the arena's seeded reward RNG; nothing else is random.
# ---------------------------------------------------------------------------

const KIND_DRINK := &"drink"
const KIND_SUPPLIES := &"supplies"
const KIND_BLESSING := &"blessing"
const KINDS: Array[StringName] = [KIND_DRINK, KIND_SUPPLIES, KIND_BLESSING]

# claim() outcomes.
const OUTCOME_HEALED := &"healed"
const OUTCOME_STORED := &"stored"
const OUTCOME_SUPPLIES := &"supplies"
const OUTCOME_BLESSING := &"blessing"
const REJECT_NO_OFFER := &"no_offer"
const REJECT_STALE := &"stale"
const REJECT_UNKNOWN := &"unknown"
const REJECT_DISABLED := &"disabled"
const REJECT_INVALID := &"invalid"

var rules: OasisRewardRules
var rng := RandomNumberGenerator.new()
# Token of the CURRENT offer; 0 = no offer pending. Tokens never repeat.
var token: int = 0
var _last_token: int = 0
# The frozen options, in card order (always exactly three while pending).
var options: Array[Dictionary] = []

# Statistics (telemetry/tests; never read by gameplay).
var offers_created: int = 0
var claimed: int = 0
var drink_healed: int = 0
var drink_stored: int = 0
var supplies_claimed: int = 0
var supplies_xp_total: int = 0
var blessings_claimed: int = 0
var rejected: int = 0
var cancelled: int = 0


func _init(source_rules: OasisRewardRules = null, seed_value: int = 0) -> void:
	rules = (source_rules if source_rules != null else OasisRewardRules.new()).sanitized()
	if seed_value != 0:
		rng.seed = seed_value
	else:
		rng.randomize()


func has_offer() -> bool:
	return token != 0 and not options.is_empty()


static func supplies_xp_for(state: RunState, offer_rules: OasisRewardRules) -> int:
	# max(min, floor(fraction x FULL requirement of the CURRENT level)).
	var required := state.xp_required(state.level)
	return maxi(offer_rules.supplies_min_xp, floori(offer_rules.supplies_xp_fraction * float(required)))


func create_offer(state: RunState, blessing_state: BlessingState, context: Dictionary = {}) -> int:
	# Returns the token of the pending offer, creating it only if none is
	# pending (see FROZEN OFFERS). context (optional, for the previews):
	#   "interval"        the player's final weapon interval (seconds)
	#   "interval_floor"  the weapon's interval floor
	#   "walk_speed"      the player's base walk speed
	if has_offer():
		return token
	_last_token += 1
	token = _last_token
	offers_created += 1
	options.clear()
	options.append(_drink_option(state))
	options.append(_supplies_option(state))
	options.append(_blessing_option(blessing_state, context))
	return token


func get_option(kind: StringName) -> Dictionary:
	for option in options:
		if option.get("kind", &"") == kind:
			return option
	return {}


func is_kind_enabled(kind: StringName) -> bool:
	return bool(get_option(kind).get("enabled", false))


func claim(claim_token: int, kind: StringName, state: RunState, blessing_state: BlessingState) -> Dictionary:
	# Applies ONE gift. Returns {"ok", "outcome", "xp", "levels", "blessing",
	# "blessing_result"}. On any rejection nothing changes and the SAME offer
	# stays pending (the arena re-presents it).
	if not has_offer():
		return _reject(REJECT_NO_OFFER)
	if claim_token != token:
		return _reject(REJECT_STALE)
	var option := get_option(kind)
	if option.is_empty():
		return _reject(REJECT_UNKNOWN)
	if not bool(option.get("enabled", false)):
		return _reject(REJECT_DISABLED)
	var result := {"ok": true, "outcome": &"", "xp": 0, "levels": 0, "blessing": null, "blessing_result": &""}
	match kind:
		KIND_DRINK:
			# Re-validate: the state may differ from when the card was drawn.
			# A drink that can no longer help is greyed out for the redraw
			# (the other two gifts and the token stay exactly the same).
			if state == null or not state.can_collect_cure():
				option["enabled"] = false
				return _reject(REJECT_INVALID)
			var code := state.collect_cure()
			if code == RunState.PICKUP_HEALED:
				result["outcome"] = OUTCOME_HEALED
				drink_healed += 1
			elif code == RunState.PICKUP_STORED:
				result["outcome"] = OUTCOME_STORED
				drink_stored += 1
			else:
				return _reject(REJECT_INVALID)
		KIND_SUPPLIES:
			if state == null or state.expired:
				return _reject(REJECT_INVALID)
			var amount := int(option.get("xp", 0))
			result["levels"] = state.add_xp(amount)
			result["xp"] = amount
			result["outcome"] = OUTCOME_SUPPLIES
			supplies_claimed += 1
			supplies_xp_total += amount
		KIND_BLESSING:
			var definition: BlessingDefinition = option.get("blessing", null)
			if blessing_state == null or definition == null:
				return _reject(REJECT_INVALID)
			result["blessing_result"] = blessing_state.apply(definition)
			result["blessing"] = blessing_state.active
			result["outcome"] = OUTCOME_BLESSING
			blessings_claimed += 1
	claimed += 1
	_clear()
	return result


func cancel() -> void:
	# The run ended (or the scene is leaving) with an offer still open.
	if has_offer():
		cancelled += 1
	_clear()


func snapshot() -> Dictionary:
	return {
		"offers_created": offers_created,
		"claimed": claimed,
		"drink_healed": drink_healed,
		"drink_stored": drink_stored,
		"supplies": supplies_claimed,
		"supplies_xp": supplies_xp_total,
		"blessing": blessings_claimed,
		"rejected": rejected,
		"cancelled": cancelled,
		"pending": has_offer(),
	}


# ---------------------------------------------------------------- internals --

func _clear() -> void:
	token = 0
	options.clear()


func _reject(reason: StringName) -> Dictionary:
	rejected += 1
	return {"ok": false, "outcome": reason, "xp": 0, "levels": 0, "blessing": null, "blessing_result": &""}


func _drink_option(state: RunState) -> Dictionary:
	# Package 11: titles/lines are LocText descriptors (frozen numbers,
	# translated when the menu draws), never pre-translated strings.
	var lines: Array = []
	var enabled := state != null and state.can_collect_cure()
	var mode := &""
	if state != null and state.is_infected():
		mode = OUTCOME_HEALED
		lines.append(LocText.msg("Cleanse the infection now"))
		lines.append(LocText.msg("+{seconds}s hit immunity, like a cure",
			{"seconds": _seconds(state.rules.hit_immunity_seconds)}))
	elif enabled:
		mode = OUTCOME_STORED
		lines.append(LocText.msg("+1 cure flask (pouch {before} -> {after} of {capacity})",
			{"before": state.cures, "after": state.cures + 1, "capacity": state.get_capacity()}))
	else:
		var cures := state.cures if state != null else 0
		var capacity := state.get_capacity() if state != null else 0
		lines.append(LocText.msg("Your cure pouch is full ({cures}/{capacity})", {"cures": cures, "capacity": capacity}))
		lines.append(LocText.msg("Choose another gift"))
	return {"kind": KIND_DRINK, "title": LocText.msg("DRINK DEEPLY"), "lines": lines, "enabled": enabled, "mode": mode}


func _supplies_option(state: RunState) -> Dictionary:
	var amount := supplies_xp_for(state, rules) if state != null else rules.supplies_min_xp
	var lines: Array = []
	lines.append(LocText.msg("+{xp} XP ({percent}% of level {level}'s requirement)", {"xp": amount,
		"percent": roundi(rules.supplies_xp_fraction * 100.0), "level": state.level if state != null else 1}))
	if state != null and state.xp + amount >= state.xp_to_next_level():
		lines.append(LocText.msg("Enough for a level-up!"))
	return {"kind": KIND_SUPPLIES, "title": LocText.msg("SCAVENGE SUPPLIES"), "lines": lines,
		"enabled": state != null and not state.expired, "xp": amount}


func _blessing_option(blessing_state: BlessingState, context: Dictionary) -> Dictionary:
	# The frozen blessing draw: exactly one random number per offer.
	# Filter BEFORE the single draw. A capped weapon cannot benefit from
	# another attack-rate multiplier; offering it would waste this oasis.
	# Use unblessed upgraded stats, so refreshing a blessing never pretends
	# to multiply its current effect a second time.
	var pool := _effective_blessings(context)
	var definition: BlessingDefinition = pool[rng.randi_range(0, pool.size() - 1)]
	var lines: Array = []
	lines.append(definition.describe_effect_msg())
	var preview := preview_msg(definition, context)
	if not preview.is_empty():
		lines.append(preview)
	if blessing_state != null and blessing_state.is_active():
		if blessing_state.get_active_id() == definition.id:
			lines.append(LocText.msg("Refreshes your blessing to {seconds}s (no stacking)",
				{"seconds": roundi(definition.duration_seconds)}))
		else:
			lines.append(LocText.msg("Replaces {blessing} ({seconds}s left)", {
				"blessing": LocText.msg(blessing_state.active.display_name),
				"seconds": ceili(blessing_state.remaining)}))
	# Letter case belongs to the translator, so the upper-case title uses its
	# own catalog entry per blessing name ("SWIFT SANDS", "SUN'S FURY")
	# instead of upper-casing a translated name in code.
	return {"kind": KIND_BLESSING, "title": LocText.msg("DESERT BLESSING: {blessing}",
		{"blessing": LocText.msg(definition.display_name.to_upper())}),
		"lines": lines, "enabled": true, "blessing": definition}


func _effective_blessings(context: Dictionary) -> Array[BlessingDefinition]:
	var pool: Array[BlessingDefinition] = []
	for definition in rules.blessings:
		if definition.bonus <= 0.0:
			continue
		if definition.kind == BlessingDefinition.KIND_ATTACK_RATE and context.has("interval"):
			var interval := float(context["interval"])
			var floor_value := float(context.get("interval_floor", 0.0))
			var after := BlessingState.blessed_interval(interval, definition.get_multiplier(), floor_value)
			if after >= interval or is_equal_approx(after, interval):
				continue
		pool.append(definition)
	# Even an attack-only custom pool needs a useful third gift once fire
	# rate is capped. The shipped movement blessing works for all three
	# characters and does not alter Sand Step or any permanent resource.
	if pool.is_empty():
		pool.append(OasisRewardRules.default_blessings()[0])
	return pool


static func preview_line(definition: BlessingDefinition, context: Dictionary) -> String:
	# Rendered (current language) form of preview_msg(); "" when unknown.
	var descriptor := preview_msg(definition, context)
	return "" if descriptor.is_empty() else LocText.render(descriptor)


static func preview_msg(definition: BlessingDefinition, context: Dictionary) -> Dictionary:
	# Real before/after numbers for the current character, if known, as a
	# frozen LocText descriptor ({} when there is nothing to preview).
	if definition.kind == BlessingDefinition.KIND_MOVE_SPEED and context.has("walk_speed"):
		var speed := float(context["walk_speed"])
		return LocText.msg("Walk speed {before} -> {after} (Sand Step unchanged)",
			{"before": "%.1f" % speed, "after": "%.1f" % (speed * definition.get_multiplier())})
	if definition.kind == BlessingDefinition.KIND_ATTACK_RATE and context.has("interval"):
		var interval := float(context["interval"])
		var floor_value := float(context.get("interval_floor", 0.0))
		var after := BlessingState.blessed_interval(interval, definition.get_multiplier(), floor_value)
		if is_equal_approx(after, interval):
			return LocText.msg("Attack interval {interval}s (already at the weapon's limit)", {"interval": "%.2f" % interval})
		return LocText.msg("Attack interval {before}s -> {after}s", {"before": "%.2f" % interval, "after": "%.2f" % after})
	return {}


static func _seconds(value: float) -> String:
	return "%d" % roundi(value) if is_equal_approx(value, roundf(value)) else "%.1f" % value
