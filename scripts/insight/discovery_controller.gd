class_name DiscoveryController
extends RunModal

# ---------------------------------------------------------------------------
# DiscoveryController: owner of the DISCOVERY modal (RunFlow.State.DISCOVERY)
# and of the live Insight sites of one run.
#
# OWNS
#   field  InsightDiscoveryField (child node): current visuals, remembered
#          placements; never reward claims
#   model  InsightDiscoveryModel: the ONE pending offer token; validates
#          token, proximity, area, rank, identity, terminal state and ledger
#          capacity before granting anything (RunState.insight is the ledger)
#   menu   the discovery card view (created here, added to GameUI)
#   the deliberate `interact` input and the Insight rank sync
# DELEGATES the optional boss summon to OptionalBossController and every
# run-level blocker to the Arena-provided callables, so this module names no
# boss, trial or area.
#
# FLOW
#   interact (PLAYING, not blocked, not typing) -> model.create_offer() ->
#   DISCOVERY (disarm, interrupt the oasis/portal channels) -> deferred open
#   (RunModal) -> choose(): Leave consumes nothing; Accept pays XP or a level
#   once; Summon starts the optional event. Then `resolved`; the Arena's
#   single resume policy continues with MUTATION/UPGRADE/PLAYING.
#   A same-frame result cancels the pending offer (cancel_for_result).
# ---------------------------------------------------------------------------

signal resolved
signal changed

const MENU_SCRIPT := preload("res://scripts/ui/menus/insight_discovery_menu.gd")

var run_state: RunState
var player: Node3D
var areas: AreaController
var hud: Control
var optional_boss: OptionalBossController
var field: InsightDiscoveryField
var model := InsightDiscoveryModel.new()
var menu: Control
# func() -> String: why interactions are blocked right now ("" = allowed).
var interaction_blocker: Callable
# func() -> bool: decides a due Survival victory (it may END the run).
var victory_check: Callable
# Channels interrupted on entry, so closing the menu never activates an oasis
# or portal under the player by accident.
var channel_interrupts: Array[Callable] = []
# Only an authorized debug fixture enables debug_visit().
var debug_enabled := false
# RunModePolicy.optional_events (set once by the Arena). False (Timed
# Survival): no Insight site is ever built, hinted or interacted with, even if
# a debug edit raised the Insight rank; the optional summon therefore cannot
# be reached either.
var events_enabled := true


func setup(run_flow: RunFlow, state: RunState, actor: Node3D, area_controller: AreaController,
		run_hud: Control, boss_controller: OptionalBossController, ui_parent: Node, seed_value: int,
		blocker: Callable, survival_check: Callable) -> void:
	flow = run_flow
	modal_state = RunFlow.State.DISCOVERY
	run_state = state
	player = actor
	areas = area_controller
	hud = run_hud
	optional_boss = boss_controller
	interaction_blocker = blocker
	victory_check = survival_check
	field = InsightDiscoveryField.new()
	field.name = "InsightDiscoveries"
	add_child(field)
	field.configure(run_state, player, seed_value)
	field.notice.connect(_on_notice)
	menu = MENU_SCRIPT.new()
	menu.name = "InsightDiscoveryMenu"
	ui_parent.add_child(menu)
	menu.reward_chosen.connect(choose)


func add_channel_interrupt(interrupt: Callable) -> void:
	channel_interrupts.append(interrupt)


func set_area_context(area_id: StringName, bounds: Rect2) -> void:
	field.set_area_context(area_id, bounds)


func advance() -> void:
	# Every PLAYING frame, after the HUD refresh (site hints follow blockers).
	if not events_enabled:
		return
	field.block_hint = _block_reason()
	field.advance()


func on_upgrade_applied(upgrade_id: StringName) -> void:
	# The Insight rank follows the Dune Sight rank of the player's weapon stats.
	if upgrade_id == &"dune_sight":
		sync_rank()


func sync_rank() -> void:
	run_state.insight.set_rank(player.get_stats().insight_rank)


# ------------------------------------------------------------ interaction --

func _unhandled_input(event: InputEvent) -> void:
	# The `interact` action (E, pad A by default; rebindable) is deliberate,
	# never automatic on contact. GUI controls receive the event first;
	# echoes and a button still held from closing a modal cannot reopen one.
	if event.is_echo() or not event.is_action_pressed(&"interact"):
		return
	if GameInput.is_suppressed(&"interact"):
		return
	if try_interaction():
		get_viewport().set_input_as_handled()


func try_interaction(id: StringName = &"", from_debug: bool = false) -> bool:
	if not events_enabled or not flow.is_playing() or run_state.expired:
		return false
	if from_debug and not debug_enabled:
		return false
	if not from_debug and (player.debug_pointer_blocked or player.debug_typing \
			or get_viewport().gui_get_focus_owner() != null):
		return false
	if victory_check.is_valid() and bool(victory_check.call()):
		return false
	field.ensure_sites()
	var selected := id if id != &"" else field.nearest()
	if selected == &"":
		return false
	var reason := _block_reason()
	if not reason.is_empty():
		hud.show_toast(LocText.msg(reason))
		return false
	var point: Variant = field.get_point(selected)
	if not (point is Vector3):
		return false
	if not model.create_offer(InsightDiscoveryField.get_definition(selected),
			areas.get_current_id(), point, run_state, player.global_position):
		return false
	return flow.request(RunFlow.State.DISCOVERY)


func debug_visit(id: StringName) -> bool:
	# Explicit fixture-only convenience: move to an EXISTING unlocked site,
	# then use the real proximity/offer/reward pipeline. Never fake a claim.
	if not events_enabled or not debug_enabled or not flow.is_playing() or not _block_reason().is_empty():
		return false
	field.ensure_sites()
	var point: Variant = field.get_point(id)
	if not (point is Vector3):
		return false
	player.cancel_transient_actions()
	player.global_position = point + Vector3(0, 0, 1.4)
	return try_interaction(id, true)


func _block_reason() -> String:
	return String(interaction_blocker.call()) if interaction_blocker.is_valid() else ""


func _on_notice(message: Dictionary) -> void:
	if flow.is_playing():
		hud.show_toast(message)


# ----------------------------------------------------------------- modal --

func enter_modal(previous: int) -> void:
	for interrupt in channel_interrupts:
		interrupt.call()
	super.enter_modal(previous)


func open_modal() -> void:
	GameAudio.stop_gameplay_sfx()
	GameAudio.play_sfx(&"insight_open")
	_present()


func hide_modal() -> void:
	menu.hide()


func cancel_for_result() -> void:
	menu.hide()
	model.cancel()


func _present() -> void:
	# A summon offer also shows the live block reason (if any) on its
	# disabled Summon card. Other discoveries pass an empty permission.
	var permission := optional_boss.summon_block_reason() if model.is_summon() else ""
	menu.present_discovery(model, run_state, areas.get_current_id(), player.global_position, permission)


func choose(token: int, kind: StringName) -> void:
	if not is_modal_active():
		return
	# The summon permission is computed in this SAME call, right before the
	# model's ledger write, and handed to the director without a frame between.
	var permission := optional_boss.summon_block_reason() if model.is_summon() else ""
	var result := model.claim(token, kind, run_state, areas.get_current_id(),
		player.global_position, permission)
	if not bool(result.get("ok", false)):
		if model.is_summon() and kind == InsightDiscoveryModel.ACCEPT:
			optional_boss.record_refused_summon()
		if bool(result.get("consumed", false)):
			# Defensive (unreachable with can_claim's capacity check): the
			# activation was recorded but no completion slot could be held, so
			# no fight starts. Close the modal instead of showing a dead offer.
			hud.show_toast(LocText.msg("The reflection shattered."))
			_resolve()
			return
		# Redraw the same frozen token/reward; Leave always remains available.
		_present()
		return
	if bool(result.get("left", false)):
		GameAudio.play_sfx(&"ui_back")
	elif bool(result.get("summon", false)):
		optional_boss.begin(result.get("point", player.global_position), StringName(result.get("id", &"")))
	else:
		GameAudio.play_sfx(&"insight_claim")
		if bool(result.get("level", false)):
			hud.show_toast(LocText.msg("The echo grants a level"))
		else:
			hud.show_toast(LocText.msg("Memory recovered: +{xp} XP", {"xp": int(result.get("xp", 0))}))
	_resolve()


func _resolve() -> void:
	changed.emit()
	resolved.emit()


func snapshot() -> Dictionary:
	return {"sites": field.snapshot(), "offer": model.pending.duplicate()}
