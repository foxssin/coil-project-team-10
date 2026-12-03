extends EncounterModal

# ---------------------------------------------------------------------------
# IdentityEncounterModal: the ENCOUNTER-state modal of one IdentityEncounter.
# It owns only the card view (added to GameUI, freed with this node) and the
# presentation entry effects; the encounter owns the frozen offer, every
# rule and the reward, and hands this modal four narrow callables (no
# back-reference, no reflective calls):
#   view_provider  func() -> Dictionary  the CURRENT frozen offer view
#   chooser        func(token: int, kind: StringName)  validate and resolve
#   canceller      func()  drop the frozen offer (result preemption)
#   interrupter    func()  interrupt partial portal/oasis channels
# Registered by the Arena like every other modal (see EncounterModal), so
# pause, cursor, music duck, held-input safety, the single resume policy and
# result cancellation are the shared behaviour.
# ---------------------------------------------------------------------------

const MENU_SCRIPT := preload("res://scripts/ui/menus/identity_encounter_menu.gd")

var menu: Control
var _view_provider: Callable
var _chooser: Callable
var _canceller: Callable
var _interrupter: Callable


func setup(run_flow: RunFlow, ui_parent: Node, view_provider: Callable, chooser: Callable,
		canceller: Callable, interrupter: Callable) -> void:
	flow = run_flow
	_view_provider = view_provider
	_chooser = chooser
	_canceller = canceller
	_interrupter = interrupter
	menu = MENU_SCRIPT.new()
	menu.name = "IdentityEncounterMenu"
	ui_parent.add_child(menu)
	menu.reward_chosen.connect(_on_reward_chosen)


func enter_modal(previous: int) -> void:
	# Partial portal/oasis channels never complete under a closed card.
	if _interrupter.is_valid():
		_interrupter.call()
	super.enter_modal(previous)


func open_modal() -> void:
	GameAudio.stop_gameplay_sfx()
	GameAudio.play_sfx(&"shelter_open")
	present()


func present() -> void:
	# Draw the CURRENT frozen offer (a redraw never rerolls; a refreshed
	# identity offer arrives with a new token).
	if menu == null or not _view_provider.is_valid():
		return
	var view: Variant = _view_provider.call()
	if not (view is Dictionary) or (view as Dictionary).is_empty():
		menu.hide()
		return
	menu.present_offer(view)


func is_menu_visible() -> bool:
	return menu != null and menu.visible


func hide_modal() -> void:
	if menu != null:
		menu.hide()


func cancel_for_result() -> void:
	# A result preempts the card: hide it and drop the frozen offer, so a late
	# click can never claim anything.
	hide_modal()
	if _canceller.is_valid():
		_canceller.call()


func _on_reward_chosen(offer_token: int, kind: StringName) -> void:
	if _chooser.is_valid():
		_chooser.call(offer_token, kind)


func _exit_tree() -> void:
	# The card lives in GameUI, outside this node: free it with us.
	if is_instance_valid(menu):
		menu.queue_free()
