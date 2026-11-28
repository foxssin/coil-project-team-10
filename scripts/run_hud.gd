extends Control

# Cache labels once their child nodes exist, just before _ready().
# These paths start at the RunHUD scene root. Every Control in this HUD
# ignores mouse input so the panel cannot block aiming or shooting.
@onready var mode_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/ModeLabel
@onready var time_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/TimeLabel
@onready var kills_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/KillsLabel
@onready var difficulty_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/DifficultyLabel


func update_run(survival: bool, elapsed: float, kills: int, difficulty: int, time_limit: float) -> void:
	# The arena owns the run state and sends a snapshot here. The HUD only
	# formats it: hiding this scene cannot stop time or change the score.
	mode_label.text = "SURVIVE 5 MINUTES" if survival else "ENDLESS"
	if survival:
		# Round remaining time upward: 299.9 seconds should still show 05:00.
		# Victory uses the exact elapsed time in arena.gd, not rounded text.
		var remaining := ceili(maxf(0.0, time_limit - elapsed))
		time_label.text = "Remaining: " + RunSession.format_time(remaining)
	else:
		# Show a full elapsed second only after that second has passed.
		time_label.text = "Time: " + RunSession.format_time(floori(elapsed))
	# Values come from actual defeated signals and the current difficulty.
	# Enemies removed because they are far away do not count as kills.
	kills_label.text = "Zombies defeated: %d" % kills
	difficulty_label.text = "Difficulty: %d" % difficulty
