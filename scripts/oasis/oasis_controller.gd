class_name OasisController
extends RunModal

# ---------------------------------------------------------------------------
# OasisController: owner of the OASIS modal (RunFlow.State.OASIS), the frozen
# three-gift offer and the temporary desert blessing of one run.
#
# OWNS
#   rewards    OasisRewardModel: the FROZEN offer (Drink / Supplies /
#              Desert Blessing) and the rules that apply ONE gift
#   blessings  BlessingState: the one temporary blessing; its multipliers are
#              pushed to the Player (walk speed, attack interval floor kept)
#   the oasis HUD rows, the oasis edge arrow and the gift counters
# USES the OasisField node (placement, channel, visuals; authored in the arena
# scene) and the reward menu node (authored in GameUI).
#
# SEQUENCE
# The channel completes in the PHYSICS step, after cure pickups and before
# the contact poll (the cure/oasis-before-hit priority) -> the offer is
# created and frozen -> PLAYING -> OASIS disarms at once -> the modal opens
# deferred (RunModal) -> a valid claim applies the gift, dries the oasis and
# emits `resolved`; the Arena continues to MUTATION/UPGRADE/PLAYING. Invalid,
# stale or duplicate clicks re-present the SAME offer and change nothing. A
# result preempts the modal and cancels the offer (cancel_for_result).
#
# Area policy is data: AreaDefinition.oasis_allowed (set_area_presence).
# ---------------------------------------------------------------------------

signal infection_cleared
signal resolved
signal changed

var run_state: RunState
var player: Node3D
var field: Node3D
var menu: Control
var hud: Control
var rewards: OasisRewardModel
var blessings: BlessingState

# Gifts claimed by kind (heals/stored are the Drink gift) and rejected/stale
# reward choices.
var heals: int = 0
var cures_stored: int = 0
var supplies: int = 0
var blessings_claimed: int = 0
var rejections: int = 0
# See set_events_enabled().
var events_enabled := true


func setup(run_flow: RunFlow, state: RunState, actor: Node3D, oasis_field: Node3D, reward_menu: Control,
		run_hud: Control, reward_rules: OasisRewardRules, seed_value: int) -> void:
	flow = run_flow
	modal_state = RunFlow.State.OASIS
	run_state = state
	player = actor
	field = oasis_field
	menu = reward_menu
	hud = run_hud
	# The reward draw gets its own seed derived from the oasis seed, so the
	# oasis appearance sequence is independent of the gift rolls.
	rewards = OasisRewardModel.new(reward_rules, seed_value * 7919 + 13 if seed_value != 0 else 0)
	blessings = BlessingState.new()
	field.configure(player, seed_value)
	menu.reward_chosen.connect(choose)
	# A new Player starts neutral anyway; this makes the contract explicit.
	player.set_blessing_modifiers(1.0, 1.0)


func can_reward() -> bool:
	# A full pouch does not block the channel (Supplies and the Desert Blessing
	# are still useful), so any live run may drink.
	return not run_state.expired


# --------------------------------------------------------------- per frame --

func advance_channel(delta: float) -> void:
	# Physics step, PLAYING only. A completed channel FREEZES the offer and
	# enters OASIS; the Arena re-checks the flow before the contact poll, so a
	# bite in this same step is postponed (never lost). Delta 0.0 (end of Sand
	# Step protection) can never complete a channel, so no time counts twice.
	var event: StringName = field.advance_channel(delta, can_reward())
	if event != OasisModel.EVENT_CHANNEL_COMPLETE:
		return
	if not flow.can_enter(RunFlow.State.OASIS):
		# Defensive: only PLAYING reaches this point. Leave the oasis intact.
		field.resolve_reward(false)
		return
	rewards.create_offer(run_state, blessings, _preview_context())
	flow.request(RunFlow.State.OASIS)


func advance_blessing(delta: float) -> void:
	# PLAYING frames only: menus freeze the blessing time.
	if blessings.advance(delta) == BlessingState.EVENT_EXPIRED:
		_apply_blessing_modifiers()
		hud.show_toast(LocText.msg("The desert blessing fades"))


func advance_field(delta: float, elapsed: float) -> void:
	field.advance(delta, elapsed)


func interrupt_channel() -> void:
	field.interrupt()


func set_area_presence(allowed: bool) -> void:
	field.set_area_presence(allowed and events_enabled)


func set_events_enabled(enabled: bool) -> void:
	# RunModePolicy.optional_events, once by Arena._ready(). Disabled (Timed
	# Survival): the field is never present (no opportunity rolls, no site,
	# no debug spawn: OasisField.debug_spawn_now needs presence) and it stops
	# accepting (no channel can complete), so the OASIS modal can never open.
	# The blessing owner stays (no producer can grant one in that mode).
	events_enabled = enabled
	if not enabled:
		field.set_area_presence(false)
		field.shutdown()


# ----------------------------------------------------------------- modal --

func open_modal() -> void:
	GameAudio.play_sfx(&"oasis_reward_open")
	_present()


func hide_modal() -> void:
	menu.hide()


func cancel_for_result() -> void:
	# A result preempts an open (or queued) gift modal; the stale offer is
	# cancelled, so no late click can claim it, and the field stops.
	menu.hide()
	rewards.cancel()
	field.shutdown()


func shutdown() -> void:
	field.shutdown()


func choose(offer_token: int, kind: StringName) -> void:
	# OasisRewardModel validates token/kind/availability and applies the gift;
	# a rejection changes nothing and re-presents the SAME offer.
	if not is_modal_active():
		rejections += 1
		return
	var result: Dictionary = rewards.claim(offer_token, kind, run_state, blessings)
	if not bool(result.get("ok", false)):
		rejections += 1
		if rewards.has_offer():
			menu.present(rewards.options, rewards.token)
		return
	# ONE gift per oasis: it dries up only now, after a valid claim.
	field.resolve_reward(true)
	var outcome := StringName(result.get("outcome", &""))
	if outcome == OasisRewardModel.OUTCOME_HEALED:
		# RunState.collect_cure() healed: normal 2 s immunity, episode kept.
		heals += 1
		GameAudio.play_sfx(&"oasis_heal")
		hud.flash(&"cure")
		hud.show_toast(LocText.msg("The oasis cleansed the infection!"))
		infection_cleared.emit()
	elif outcome == OasisRewardModel.OUTCOME_STORED:
		cures_stored += 1
		GameAudio.play_sfx(&"oasis_heal")
		hud.show_toast(LocText.msg("The oasis filled a cure flask (+1 cure)"))
	elif outcome == OasisRewardModel.OUTCOME_SUPPLIES:
		supplies += 1
		# ui_confirm (UI group), not upgrade_choose: an upgrade modal may follow
		# at once and its jingle shares the upgrade group's throttle.
		GameAudio.play_sfx(&"ui_confirm")
		hud.show_toast(LocText.msg("Supplies found: +{xp} XP", {"xp": int(result.get("xp", 0))}))
	elif outcome == OasisRewardModel.OUTCOME_BLESSING:
		blessings_claimed += 1
		_apply_blessing_modifiers()
		GameAudio.play_sfx(&"blessing_gain")
		var blessing: BlessingDefinition = result.get("blessing", null)
		if blessing != null:
			hud.show_toast(LocText.msg("{blessing}: {effect}", {"blessing": LocText.msg(blessing.display_name),
				"effect": blessing.describe_effect_msg()}))
	changed.emit()
	resolved.emit()


func apply_blessing(definition: BlessingDefinition) -> void:
	# Developer fixture entry: the real BlessingState rules, then the player.
	blessings.apply(definition)
	_apply_blessing_modifiers()


func grant_blessing(definition: BlessingDefinition) -> StringName:
	# Production entry for authored encounters (EncounterContext.grant_blessing):
	# the SAME BlessingState rules as an oasis gift (one active blessing; the
	# same id refreshes, a different one replaces; time frozen by menus) and
	# the same player push. No new inventory, stacking or permanent effect.
	var result := blessings.apply(definition)
	if result != BlessingState.RESULT_REJECTED:
		_apply_blessing_modifiers()
		changed.emit()
	return result


func _present() -> void:
	# create_offer() returns the pending offer if it exists, so a redraw can
	# never reroll it.
	rewards.create_offer(run_state, blessings, _preview_context())
	menu.present(rewards.options, rewards.token)


func _preview_context() -> Dictionary:
	# Live numbers for the blessing card ("Attack interval 0.20s -> 0.17s").
	return {
		"interval": player.get_stats().interval,
		"interval_floor": player.get_attack_interval_floor(),
		"walk_speed": player.movement_speed * run_state.mutations.multiplier(&"move_multiplier"),
	}


func _apply_blessing_modifiers() -> void:
	# Push the CURRENT multipliers (1.0 when no blessing is active).
	player.set_blessing_modifiers(blessings.get_move_multiplier(), blessings.get_attack_rate_multiplier())


# ---------------------------------------------------------- presentation --

func refresh_hud() -> void:
	if field.model != null:
		hud.update_oasis(field.is_active(), field.get_distance_to_player(), field.get_channel_ratio(),
			field.is_player_inside(), can_reward(), field.get_lifetime_remaining(),
			run_state.cures, run_state.get_capacity())
	hud.update_blessing(blessings.describe_active(), blessings.get_ratio())


func update_locator(camera: Camera3D) -> void:
	var point: Variant = field.get_site_position() if camera.is_inside_tree() else null
	if point is Vector3:
		hud.update_oasis_locator(true, camera.unproject_position(point + Vector3.UP),
			field.get_distance_to_player())
	else:
		hud.update_oasis_locator(false, Vector2.ZERO, -1.0)


func get_use_count() -> int:
	# Every claimed oasis gift (drink, supplies or blessing).
	return heals + cures_stored + supplies + blessings_claimed


func snapshot() -> Dictionary:
	return {"heals": heals, "stored": cures_stored, "supplies": supplies,
		"blessings": blessings_claimed, "rejections": rejections,
		"state": field.model.state if field.model != null else -1,
		"blessing_remaining": blessings.remaining}
