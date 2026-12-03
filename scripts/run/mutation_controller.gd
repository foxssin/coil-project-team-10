class_name MutationController
extends RunModal

# ---------------------------------------------------------------------------
# MutationController: owner of the once-per-run identity choice
# (RunFlow.State.MUTATION). RunState.mutations owns the stable decision; this
# controller owns its menu and validates every submission at commit time.
#
# WHEN the modal opens is decided by the Arena's single resume policy
# (Arena._try_open_mutation): a pending choice wins over queued level-ups,
# and a same-frame Survival victory still wins over the choice.
#
# SIGNALS
#   resolved  a valid choice was applied; the Arena resumes (level-up/PLAYING)
#   changed   identity shown in the HUD changed
# ---------------------------------------------------------------------------

signal resolved
signal changed

const MENU_SCRIPT := preload("res://scripts/ui/menus/mutation_menu.gd")
# One offer per run, so its token is always 1.
const OFFER_TOKEN := 1

var player: Node3D
var run_state: RunState
var menu: Control
var rejections: int = 0


func setup(run_flow: RunFlow, actor: Node3D, state: RunState, ui_parent: Node) -> void:
	flow = run_flow
	modal_state = RunFlow.State.MUTATION
	player = actor
	run_state = state
	menu = MENU_SCRIPT.new()
	menu.name = "MutationMenu"
	ui_parent.add_child(menu)
	menu.reward_chosen.connect(choose)


func has_pending_choice() -> bool:
	return not run_state.expired and run_state.mutations.has_pending_choice()


func open_modal() -> void:
	GameAudio.stop_gameplay_sfx()
	GameAudio.play_sfx(&"upgrade_unlock")
	_present()


func hide_modal() -> void:
	menu.hide()


func choose(token: int, id: StringName) -> void:
	# Revalidate all effects at commit time; neither stale UI events nor
	# duplicate clicks can apply a second choice.
	if not is_modal_active():
		return
	if token != OFFER_TOKEN or not run_state.mutations.choose(id, player.get_stats().interval,
			player.get_attack_interval_floor()):
		rejections += 1
		_present()
		return
	player.upgrades.bind_mutations(run_state.mutations)
	GameAudio.play_sfx(&"upgrade_choose")
	changed.emit()
	resolved.emit()


func _present() -> void:
	menu.present(run_state.mutations.options(player.get_stats().interval,
		player.get_attack_interval_floor()), OFFER_TOKEN)
