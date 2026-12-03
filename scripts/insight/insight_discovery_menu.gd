extends "res://scripts/oasis_reward_menu.gd"

# Reuse the paused-card input safety: held fire/accept must be released,
# arming delay, one submission, keyboard/controller focus and UI sounds.
# This view never grants XP, marks discoveries or summons anything; the
# Arena and InsightDiscoveryModel validate every submission again.
# Package 10: `permission` is the Arena's live summon block reason (empty =
# allowed). It only disables the Summon card; Leave is always selectable.
# Package 11: the site name and flavour text are SOURCE messages from the
# InsightDiscoveryDefinition and are rendered in the current language (the
# heading is upper-cased AFTER translation). Back/Escape chooses Leave,
# which is always allowed, so this modal can never trap the player.


func present_discovery(model: InsightDiscoveryModel, state: RunState,
		area: StringName, point: Vector3, permission: String = "") -> void:
	heading_source = String(model.pending.get("title", "ECHO"))
	info_source = [model.pending.get("text", ""), LocText.mark("The run is paused.")]
	present(model.options(state, area, point, permission), model.token)


func _render_static() -> void:
	super._render_static()
	if heading != null:
		heading.text = heading.text.to_upper()


func _prompt_entries() -> Array:
	return [[GameInput.PROMPT_NAVIGATE, LocText.mark("Choose")],
		[GameInput.PROMPT_CONFIRM, LocText.mark("Confirm")],
		[GameInput.PROMPT_BACK, LocText.mark("Leave")]]


func _input(event: InputEvent) -> void:
	# Back/Escape = Leave (always enabled). Handled before the pause menu's
	# Escape (this menu is later in the tree), so Escape never just vanishes.
	if not visible or selection_submitted or event.is_echo() or not event.is_action_pressed(&"ui_cancel"):
		return
	get_viewport().set_input_as_handled()
	var slot := offer_kinds.find(InsightDiscoveryModel.LEAVE)
	if slot >= 0:
		_choose(slot)
