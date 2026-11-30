extends Control

# The arena owns pause and rank changes. This modal only displays choices
# and emits one ID, avoiding separate gameplay state inside the UI.
signal upgrade_chosen(upgrade: int)

@onready var milestone_label: Label = $CenterContainer/PanelContainer/MarginContainer/VBoxContainer/MilestoneLabel
@onready var choices: Array[Button] = [
	$CenterContainer/PanelContainer/MarginContainer/VBoxContainer/FireRateButton,
	$CenterContainer/PanelContainer/MarginContainer/VBoxContainer/MultishotButton,
	$CenterContainer/PanelContainer/MarginContainer/VBoxContainer/DamageButton
]
var selection_submitted := false


func _ready() -> void:
	# Button order matches Player.Upgrade IDs: fire rate, multishot, damage.
	# bind() supplies the ID when a button's argument-free pressed fires.
	for index in range(choices.size()):
		choices[index].pressed.connect(_choose.bind(index))
	# Hover/arrow-key blips only. present() redraws the cards and calls
	# grab_focus() programmatically, which GameAudio deliberately ignores,
	# so re-presenting after a burst of milestones makes no extra noise.
	# The unlock jingle and the accepted-choice sound are played by
	# arena.gd, which owns pausing and validates the choice.
	GameAudio.connect_ui_sounds(self)


func present(player: Node, milestone: int) -> void:
	# Rebuild every time: the previous choice may have raised a rank or
	# reached its cap. This root uses Process Mode Always, so buttons and
	# keyboard navigation work while gameplay below the modal is paused.
	selection_submitted = false
	milestone_label.text = "%d kills reached!\nChoose one upgrade. The run is paused." % milestone
	# Player supplies weapon-specific names and previews from its actual
	# formulas. The middle card is Long Reach for the saber, never Multishot.
	var first_available: Button
	for index in range(choices.size()):
		var rank: int = player.get_upgrade_rank(index)
		choices[index].disabled = rank >= player.MAX_UPGRADE_RANK
		var description: String = "MAXED OUT" if choices[index].disabled else player.get_upgrade_description(index)
		choices[index].text = "%s  [%d/%d]\n%s" % [player.get_upgrade_name(index), rank, player.MAX_UPGRADE_RANK, description]
		if first_available == null and not choices[index].disabled:
			first_available = choices[index]
	show()
	if first_available != null:
		first_available.grab_focus()


func _choose(upgrade: int) -> void:
	# Guard double clicks before emitting: listeners execute immediately
	# and may unpause or present the next queued milestone in this call.
	if selection_submitted or choices[upgrade].disabled:
		return
	selection_submitted = true
	for button in choices:
		button.disabled = true
	upgrade_chosen.emit(upgrade)
