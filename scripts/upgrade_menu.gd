extends Control

# The arena owns pause and rank changes. This modal only displays choices
# and emits one ID, avoiding separate gameplay state inside the UI.
#
# PACKAGE 0: RANDOM CARDS WITH STABLE IDS
# The arena passes up to three upgrade IDs it drew and STORED for this
# level-up (package 1: one choice per character level gained; several queued
# level-ups are presented one after another while the run stays paused).
# This menu never draws cards itself, so a redraw (present()
# again after a rejected click, a window resize, focus moving between
# cards) shows exactly the same offer. A click emits the card's stable
# upgrade ID, never its position; the arena validates that ID again
# against the stored offer, the rank cap and the prerequisites.
# With fewer than three eligible upgrades the unused card slots are hidden.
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
var _armed_after_msec: int = 0


func _ready() -> void:
	# bind() supplies the card SLOT when a button's argument-free pressed
	# fires; _choose() translates the slot into the stored upgrade ID.
	for index in range(choices.size()):
		choices[index].pressed.connect(_choose.bind(index))
	# Hover/arrow-key blips only. present() redraws the cards and calls
	# grab_focus() programmatically, which GameAudio deliberately ignores,
	# so re-presenting after a burst of level-ups makes no extra noise.
	# The unlock jingle and the accepted-choice sound are played by
	# arena.gd, which owns pausing and validates the choice.
	GameAudio.connect_ui_sounds(self)


func present(player: Node, offers: Array[StringName], reached_level: int, choices_waiting: int = 0) -> void:
	# Rebuild the card texts every time: the previous choice may have raised
	# a rank. This root uses Process Mode Always, so buttons and keyboard
	# navigation work while gameplay below the modal is paused.
	# reached_level: the character level this choice belongs to.
	# choices_waiting: further level-ups queued after this one.
	selection_submitted = false
	offer_ids = offers.duplicate()
	present_count += 1
	var upgrades: UpgradeState = player.upgrades
	milestone_label.text = "Level %d reached!\nChoose one upgrade. The run is paused." % reached_level
	if choices_waiting > 0:
		milestone_label.text += "\n%d more level-up choice%s waiting." % [choices_waiting, "" if choices_waiting == 1 else "s"]
	if offer_ids.size() < choices.size():
		milestone_label.text += "\nOnly %d upgrade(s) left to offer." % offer_ids.size()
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
		button.disabled = not upgrades.is_eligible(id)
		button.text = _card_text(upgrades, id)
		if first_available == null and not button.disabled:
			first_available = button
	show()
	_armed_after_msec = Time.get_ticks_msec() + ARMING_DELAY_MSEC
	if first_available != null:
		first_available.grab_focus()


func _card_text(upgrades: UpgradeState, id: StringName) -> String:
	# Heading with rank badge, the short description, then generated previews
	# such as "Attack interval: 0.20s -> 0.18s" from the real stat formulas.
	var definition := upgrades.get_definition(id)
	if definition == null:
		return String(id)
	var lines := PackedStringArray()
	lines.append("%s  %s" % [definition.display_name, upgrades.describe_rank(id)])
	if definition.description != "":
		lines.append(definition.description)
	var previews := upgrades.preview_lines(id)
	for index in range(mini(previews.size(), MAX_PREVIEW_LINES)):
		lines.append(previews[index])
	return "\n".join(lines)


func _choose(slot: int) -> void:
	# Guard double clicks before emitting: listeners execute immediately
	# and may unpause or present the next queued level-up in this call.
	if selection_submitted or slot < 0 or slot >= offer_ids.size() or choices[slot].disabled:
		return
	if Time.get_ticks_msec() < _armed_after_msec:
		return
	selection_submitted = true
	for button in choices:
		button.disabled = true
	upgrade_chosen.emit(offer_ids[slot])
