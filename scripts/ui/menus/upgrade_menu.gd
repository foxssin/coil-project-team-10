extends Control

# The run owns pause and rank changes (LevelUpController). This modal only
# displays choices and emits one ID, avoiding separate gameplay state inside
# the UI.
#
# RANDOM CARDS WITH STABLE IDS
# The controller passes up to three upgrade IDs it drew and STORED for this
# level-up (one choice per character level gained; several queued
# level-ups are presented one after another while the run stays paused).
# This menu never draws cards itself, so a redraw (present()
# again after a rejected click, a window resize, focus moving between
# cards) shows exactly the same offer. A click emits the card's stable
# upgrade ID, never its position; the controller validates that ID again
# against the stored offer, the rank cap and the prerequisites.
# With fewer than three eligible upgrades the unused card slots are hidden.
#
# LANGUAGE, HELD INPUT AND FOCUS
#   - Card text is rendered from the stored IDs and the live UpgradeState in
#     the CURRENT language; a language change re-renders the same offer
#     (_render) without touching the arming state or rerolling anything.
#   - A confirm/attack button still HELD when the modal opens must be
#     released once before any card can be chosen (same rule as the oasis,
#     mutation and Insight modals), in addition to the arming delay.
#   - Disabled cards cannot take focus; Up/Down wrap between enabled cards.
signal upgrade_chosen(upgrade_id: StringName)

# Input arriving within this many milliseconds of the menu appearing is
# ignored. Space is both the dash key and the UI accept key, and the mouse
# button may still be held from shooting, so a choice must be deliberate.
const ARMING_DELAY_MSEC := 250
# At most this many generated "before -> after" lines per card.
const MAX_PREVIEW_LINES := 3

@onready var milestone_label: Label = $CenterContainer/PanelContainer/MarginContainer/VBoxContainer/MilestoneLabel
@onready var choices: Array[Button] = [
	$CenterContainer/PanelContainer/MarginContainer/VBoxContainer/ChoiceButton1,
	$CenterContainer/PanelContainer/MarginContainer/VBoxContainer/ChoiceButton2,
	$CenterContainer/PanelContainer/MarginContainer/VBoxContainer/ChoiceButton3
]
var selection_submitted := false
# The IDs currently shown, in card order. Index i belongs to choices[i].
var offer_ids: Array[StringName] = []
# How often present() ran (validation checks that redraws do not reroll).
var present_count: int = 0
# Diagnostics: choices refused because the menu was not armed yet.
var rejected_unarmed: int = 0
var _armed_after_msec: int = 0
var _waiting_for_release := false
# The arguments of the last present(), kept for language re-rendering.
var _player: Node = null
var _reached_level: int = 1
var _choices_waiting: int = 0
var prompt_bar: PromptBar


func _ready() -> void:
	# bind() supplies the card SLOT when a button's argument-free pressed
	# fires; _choose() translates the slot into the stored upgrade ID.
	for index in range(choices.size()):
		choices[index].pressed.connect(_choose.bind(index))
		choices[index].autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		# Card text is rendered (already translated) by this script.
		choices[index].auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	milestone_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	# The owned-build line can be long; wrap it inside the card column.
	milestone_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	prompt_bar = PromptBar.new()
	prompt_bar.set_entries([[GameInput.PROMPT_NAVIGATE, LocText.mark("Choose")],
		[GameInput.PROMPT_CONFIRM, LocText.mark("Confirm")]])
	choices[choices.size() - 1].add_sibling(prompt_bar)
	GameLocale.locale_changed.connect(_on_locale_changed)
	# Hover/arrow-key blips only. present() redraws the cards and calls
	# grab_focus() programmatically, which GameAudio deliberately ignores,
	# so re-presenting after a burst of level-ups makes no extra noise.
	# The unlock jingle and the accepted-choice sound are played by
	# LevelUpController, which owns pausing and validates the choice.
	GameAudio.connect_ui_sounds(self)


func _exit_tree() -> void:
	if GameLocale.locale_changed.is_connected(_on_locale_changed):
		GameLocale.locale_changed.disconnect(_on_locale_changed)


func _process(_delta: float) -> void:
	# Always-processing (scene setting): release detection while paused.
	if _waiting_for_release and not GameInput.is_confirm_or_attack_held():
		_waiting_for_release = false


func present(player: Node, offers: Array[StringName], reached_level: int, choices_waiting: int = 0) -> void:
	# Rebuild the card texts every time: the previous choice may have raised
	# a rank. This root uses Process Mode Always, so buttons and keyboard
	# navigation work while gameplay below the modal is paused.
	# reached_level: the character level this choice belongs to.
	# choices_waiting: further level-ups queued after this one.
	selection_submitted = false
	offer_ids = offers.duplicate()
	present_count += 1
	_player = player
	_reached_level = reached_level
	_choices_waiting = choices_waiting
	var first_available := _render()
	show()
	# Focus links need visible controls (hidden ones are skipped).
	MenuFocus.link_vertical(choices)
	_armed_after_msec = Time.get_ticks_msec() + ARMING_DELAY_MSEC
	_waiting_for_release = GameInput.is_confirm_or_attack_held()
	if first_available != null:
		first_available.grab_focus()


func is_armed() -> bool:
	return Time.get_ticks_msec() >= _armed_after_msec and not _waiting_for_release


func _render() -> Button:
	# Draws the stored offer in the current language. Returns the first
	# enabled card (focus target) or null.
	if _player == null or not is_instance_valid(_player):
		return null
	var upgrades: UpgradeState = _player.upgrades
	var lines := PackedStringArray()
	lines.append(LocText.tr_format("Level {level} reached!", {"level": _reached_level}))
	lines.append(LocText.translate("Choose one upgrade. The run is paused."))
	if _choices_waiting > 0:
		lines.append(LocText.tr_format("Level-up choices still waiting: {count}", {"count": _choices_waiting}))
	if offer_ids.size() < choices.size():
		lines.append(LocText.tr_format("Upgrades left to offer: {count}", {"count": offer_ids.size()}))
	# FIVE-SKILL BUILD status (UpgradeState): the owned build, then either the
	# slot count, the "build full" rule or the exact MAX LEVEL status (the
	# offer then holds the endless Dune Mastery reward).
	var build := upgrades.get_build_status()
	if int(build.get("selected", 0)) > 0:
		lines.append(LocText.tr_format("Your skills: {skills}", {"skills": upgrades.describe_selected_skills()}))
		if bool(build.get("complete", false)):
			lines.append(LocText.translate("MAX LEVEL"))
		elif bool(build.get("full", false)):
			lines.append(LocText.tr_format("Build full: only ranks of your {max} skills can appear.",
				{"max": int(build.get("max", UpgradeState.MAX_SELECTED_SKILLS))}))
		else:
			lines.append(LocText.tr_format("Skills: {count} / {max}",
				{"count": int(build.get("selected", 0)), "max": int(build.get("max", UpgradeState.MAX_SELECTED_SKILLS))}))
	milestone_label.text = "\n".join(lines)
	# No focus target exists until the first enabled offer has been found.
	var first_available: Button = null
	for index in range(choices.size()):
		var button := choices[index]
		if index >= offer_ids.size():
			# Fewer eligible upgrades than card slots: hide the spare cards.
			button.disabled = true
			button.hide()
			continue
		var id := offer_ids[index]
		button.show()
		# A card that somehow became ineligible stays visible but disabled,
		# so the player can see why it cannot be taken.
		button.disabled = selection_submitted or not upgrades.is_eligible(id)
		button.text = _card_text(upgrades, id)
		if first_available == null and not button.disabled:
			first_available = button
	MenuFocus.sync_disabled(choices)
	MenuFocus.link_vertical(choices)
	return first_available


func _on_locale_changed(_locale: String) -> void:
	if not visible:
		return
	var had_focus: Control = get_viewport().gui_get_focus_owner()
	var first_available := _render()
	if (had_focus == null or not had_focus.is_visible_in_tree()) and first_available != null:
		first_available.grab_focus()


func _card_text(upgrades: UpgradeState, id: StringName) -> String:
	# Heading with rank badge, the short description, then generated previews
	# such as "Attack interval: 0.20s -> 0.18s" from the real stat formulas.
	var definition := upgrades.get_definition(id)
	if definition == null:
		return String(id)
	var lines := PackedStringArray()
	lines.append(LocText.tr_format("{name}  {rank}", {"name": LocText.msg(definition.display_name),
		"rank": upgrades.describe_rank(id)}))
	if definition.description != "":
		lines.append(LocText.render(definition.description))
	var previews := upgrades.preview_lines(id)
	for index in range(mini(previews.size(), MAX_PREVIEW_LINES)):
		lines.append(previews[index])
	return "\n".join(lines)


func _choose(slot: int) -> void:
	# Guard double clicks before emitting: listeners execute immediately
	# and may unpause or present the next queued level-up in this call.
	if selection_submitted or slot < 0 or slot >= offer_ids.size() or choices[slot].disabled:
		return
	if not is_armed():
		rejected_unarmed += 1
		return
	selection_submitted = true
	for button in choices:
		button.disabled = true
	upgrade_chosen.emit(offer_ids[slot])
