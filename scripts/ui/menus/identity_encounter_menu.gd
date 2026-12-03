extends "res://scripts/ui/menus/oasis_reward_menu.gd"

# ---------------------------------------------------------------------------
# IdentityEncounterMenu: the paused card of an identity encounter (the
# Forgotten Shelter). It reuses the oasis card's input safety (held buttons
# must be released, arming delay, one submission, keyboard/mouse/controller
# focus, UI sounds, live language re-render without reroll) and layout,
# which already fits 640x480.
#
# This view never grants or reserves anything: IdentityEncounter validates
# every submission again. The heading, identity text, optional Insight hint
# and options are SOURCE messages / LocText descriptors rendered in the
# current language. Back/Escape chooses Leave, which is always enabled, so
# the paused player can never be trapped.
# ---------------------------------------------------------------------------

# Diagnostics: offers presented with a new token (tests).
var tokens_seen: Array[int] = []


func present_offer(view: Dictionary) -> void:
	heading_source = view.get("heading", "")
	info_source = view.get("info", [])
	var token := int(view.get("token", 0))
	if not tokens_seen.has(token):
		tokens_seen.append(token)
	present(view.get("options", []), token)


func _render_static() -> void:
	super._render_static()
	if heading != null:
		heading.text = heading.text.to_upper()


func _prompt_entries() -> Array:
	return [[GameInput.PROMPT_NAVIGATE, LocText.mark("Choose")],
		[GameInput.PROMPT_CONFIRM, LocText.mark("Confirm")],
		[GameInput.PROMPT_BACK, LocText.mark("Leave")]]


func _input(event: InputEvent) -> void:
	# Back/Escape = Leave (always enabled), handled before the pause menu's
	# Escape (this menu is later in the tree).
	if not visible or selection_submitted or event.is_echo() or not event.is_action_pressed(&"ui_cancel"):
		return
	get_viewport().set_input_as_handled()
	var slot := offer_kinds.find(IdentityEncounterModel.LEAVE)
	if slot >= 0:
		_choose(slot)
