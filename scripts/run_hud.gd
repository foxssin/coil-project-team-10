extends Control

# Cache labels once their child nodes exist, just before _ready().
# These paths start at the RunHUD scene root. Every Control in this HUD
# ignores mouse input so the panel cannot block aiming or shooting.
@onready var mode_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/ModeLabel
@onready var time_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/TimeLabel
@onready var kills_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/KillsLabel
@onready var difficulty_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/DifficultyLabel

# Character level and XP (package 1) use separate labels so the existing
# timer/mode UI remains independent. They replaced the old "Weapon level" and
# "Next upgrade: x / y kills" lines in the same place of the panel. The
# progress bar ignores mouse input like this HUD.
@onready var level_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/LevelLabel
@onready var xp_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/XpLabel
@onready var xp_progress: ProgressBar = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/XpProgress
@onready var character_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/CharacterLabel

# Infection and cures (package 1). The cure count is always shown (it is the
# player's safety margin); the infection line and its bar appear only while
# infected or briefly immune after a hit, keeping the panel calm otherwise.
@onready var cure_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/CureLabel
@onready var infection_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/InfectionLabel
@onready var infection_progress: ProgressBar = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/InfectionProgress
# Full-screen tint for hit/cure feedback, drawn below the panel, and the
# screen-edge arrow towards a cure while infected (scripts/cure_locator.gd).
@onready var hit_flash: ColorRect = $HitFlash
@onready var cure_locator: Control = $CureLocator
const INFECTED_COLOR := Color(0.55, 1.0, 0.35)
const URGENT_COLOR := Color(1.0, 0.42, 0.3)
const IMMUNE_COLOR := Color(0.8, 0.9, 1.0)
const HIT_FLASH_COLOR := Color(0.35, 0.85, 0.2)
const CURE_FLASH_COLOR := Color(0.75, 1.0, 0.85)
var flash_tween: Tween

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


func update_level(level: int, xp: int, xp_required: int) -> void:
	# Endless character level (package 1). xp counts towards the NEXT level
	# only, so the bar always shows the progress of the current level. There
	# is no final level and therefore no "all claimed" state any more.
	level_label.text = "Level %d" % level
	var required := maxi(1, xp_required)
	xp_label.text = "XP: %d / %d" % [xp, required]
	xp_progress.max_value = required
	xp_progress.value = clampi(xp, 0, required)


func update_condition(infected: bool, remaining: float, total: float, immune_remaining: float,
		warning: int, cures: int, capacity: int, clock: float) -> void:
	# Infection, immunity and cures in one call, formatted from the arena's
	# RunState values. `clock` (active run time) drives the urgent blink, so
	# it freezes with the pause menu like everything else.
	# `total` is the CURRENT infection's start duration (package 2: 30 s for
	# the first infection of a run, then 27, 24 ... down to 5 s). It is shown
	# as "INFECTED: 21.3s / 27s", so the player sees both the time left and
	# how harsh this infection is, and the bar always starts full.
	cure_label.text = "Cures: %d / %d" % [cures, capacity]
	var immune := immune_remaining > 0.0
	if infected:
		var text := "INFECTED: %.1fs / %ds" % [maxf(0.0, remaining), roundi(total)]
		if immune:
			text += "  (immune %.1fs)" % immune_remaining
		infection_label.text = text
		# Calm sickly green, then a red/green blink when time is short.
		var blink := warning > 0 and fmod(clock * (2.0 * float(warning)), 1.0) < 0.5
		infection_label.add_theme_color_override("font_color", URGENT_COLOR if blink else INFECTED_COLOR)
		infection_progress.value = clampf(remaining / maxf(total, 0.001), 0.0, 1.0)
	elif immune:
		# Healthy but briefly immune: after a hit stopped by a carried cure.
		infection_label.text = "Immune: %.1fs" % immune_remaining
		infection_label.add_theme_color_override("font_color", IMMUNE_COLOR)
	infection_label.visible = infected or immune
	infection_progress.visible = infected


func flash(kind: StringName) -> void:
	# Short full-screen tint: green for a zombie hit (infection), pale for a
	# cure. The tween keeps running while the tree is paused (a fatal hit is
	# followed at once by the paused result screen, and a tint frozen under
	# a menu would look like a bug); it is purely cosmetic and is destroyed
	# with the arena on Restart/Title.
	if flash_tween != null and flash_tween.is_valid():
		flash_tween.kill()
	var color := CURE_FLASH_COLOR if kind == &"cure" else HIT_FLASH_COLOR
	hit_flash.color = Color(color.r, color.g, color.b, 0.35)
	flash_tween = create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	flash_tween.tween_property(hit_flash, "color:a", 0.0, 0.35)


func update_locator(active: bool, screen_position: Vector2) -> void:
	# Forward the arena's target to the edge arrow (hidden when inactive or
	# when the target is already on screen).
	cure_locator.set_target(active, screen_position)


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
