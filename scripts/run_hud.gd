extends Control

# Cache labels once their child nodes exist, just before _ready().
# These paths start at the RunHUD scene root. Every Control in this HUD
# ignores mouse input so the panel cannot block aiming or shooting.
@onready var mode_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/ModeLabel
@onready var time_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/TimeLabel
@onready var kills_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/KillsLabel
@onready var difficulty_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/DifficultyLabel

# Weapon progression uses separate labels so the existing timer/mode UI
# remains independent. The progress bar ignores mouse input like this HUD.
@onready var weapon_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/WeaponLabel
@onready var upgrade_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/UpgradeLabel
@onready var upgrade_progress: ProgressBar = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/UpgradeProgress
@onready var character_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/CharacterLabel

# Ability feedback (package 0): Sand Step readiness/cooldown and the
# Whirlwind countdown. Both stay hidden until an upgrade unlocks them.
@onready var ability_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/AbilityLabel
@onready var dash_progress: ProgressBar = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/DashProgress
const DASH_READY_COLOR := Color(1.0, 0.86, 0.6)
const DASH_COOLDOWN_COLOR := Color(0.62, 0.55, 0.45)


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


func update_weapon(level: int, next_threshold: int, kills: int) -> void:
	# Thresholds are cumulative total kills (20/50/90), not extra kills
	# since the previous choice. Display the same total in text and bar.
	weapon_label.text = "Weapon level: %d" % level
	if next_threshold > 0:
		upgrade_label.text = "Next upgrade: %d / %d kills" % [kills, next_threshold]
		upgrade_progress.max_value = next_threshold
		upgrade_progress.value = mini(kills, next_threshold)
	else:
		upgrade_label.text = "All upgrades claimed"
		upgrade_progress.max_value = 1.0
		upgrade_progress.value = 1.0


func update_abilities(text: String, dash_ratio: float) -> void:
	# text: one line per unlocked ability ("" hides the label).
	# dash_ratio: 0..1 cooldown progress, 1 = ready; negative hides the bar.
	# The label turns bright when Sand Step is ready and dim while cooling.
	ability_label.visible = text != ""
	if ability_label.text != text:
		ability_label.text = text
	dash_progress.visible = dash_ratio >= 0.0
	if dash_ratio >= 0.0:
		dash_progress.value = dash_ratio
		var dash_ready := dash_ratio >= 1.0
		ability_label.add_theme_color_override("font_color", DASH_READY_COLOR if dash_ready else DASH_COOLDOWN_COLOR)


func update_character(character: String, weapon: String) -> void:
	# The label reflects the live Player, not just the remembered menu ID.
	character_label.text = "%s / %s" % [character, weapon]
