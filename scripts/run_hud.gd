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

# ---------------------------------------------------------------------------
# PACKAGE 3: BOSS AND OASIS WIDGETS
# Built in code in _ready() (no scene edits needed, every Control ignores
# the mouse like the rest of this HUD):
#   boss_panel     top-centre bar while a boss lives: name (+ stage), a red
#                  health bar and a one-line phase hint ("CHARGE INCOMING")
#   boss_banner    big blinking arrival warning with the countdown
#   boss_line      side-panel line: "Next boss in 03:12", "Boss arrives in
#                  00:45" (Survival), "OVERTIME: DEFEAT THE BOSS TO WIN"
#   oasis_label    side-panel oasis status (distance, drinking %, full pouch)
#   oasis_progress the drinking progress bar
#   toast          short centre message ("The oasis cleansed the infection!")
#   boss_locator / oasis_locator   extra instances of cure_locator.gd
# The arena sends plain data every PLAYING frame (update_boss/update_oasis);
# hide_event_widgets() clears everything under a result screen.
# ---------------------------------------------------------------------------
const CURE_LOCATOR_SCRIPT := preload("res://scripts/cure_locator.gd")
const BOSS_COLOR := Color(1.0, 0.42, 0.22)
const BOSS_BAR_COLOR := Color(0.85, 0.14, 0.08)
const OASIS_COLOR := Color(0.45, 0.95, 1.0)
const TOAST_COLOR := Color(1.0, 0.92, 0.7)
const SCHEDULE_COLOR := Color(1.0, 0.72, 0.45)
# BossDirector.Phase values (kept as plain ints: the HUD does not load it).
const BOSS_PHASE_WARNING := 1
const BOSS_PHASE_ACTIVE := 2
const TOAST_SECONDS := 2.4

var boss_panel: PanelContainer
var boss_name_label: Label
var boss_health_bar: ProgressBar
var boss_phase_label: Label
var boss_banner: Label
var boss_line: Label
var oasis_label: Label
var oasis_progress: ProgressBar
var toast_label: Label
var toast_tween: Tween
var boss_locator: Control
var oasis_locator: Control

# ---------------------------------------------------------------------------
# PACKAGE 4: ACTIVE BLESSING
# One side-panel line ("Swift Sands: +10% walk speed (23s)") and a thin gold
# bar for the remaining time, built in code below the cure/infection block
# with the same 220 px word-wrapped width as the oasis line. The arena sends
# the formatted line every PLAYING frame (update_blessing); an empty text
# hides both. hide_event_widgets() clears it under a result.
# ---------------------------------------------------------------------------
const BLESSING_COLOR := Color(1.0, 0.83, 0.42)
var blessing_label: Label
var blessing_progress: ProgressBar

# ---------------------------------------------------------------------------
# PACKAGE 5: QUICKSAND / AREA PORTAL AND TRAVEL FADE
# portal_label     side-panel line for the current area's portal: forming
#                  countdown, distance + "stand in it 1.5s", sinking %,
#                  "settling (24s)", "FINISH THE BOSS FIRST" ...
# portal_progress  the channel bar (only while standing inside)
# portal_locator   one more cure_locator.gd edge arrow ("QUICKSAND 11m",
#                  "RETURN 30m") while the portal is off-screen
# travel_fade      a full-screen black ColorRect the arena fades in and out
#                  during a travel (mouse ignored; alpha 0 = invisible)
# The arena sends plain data (AreaController.get_hud_state); hidden under a
# result by hide_event_widgets().
# ---------------------------------------------------------------------------
const PORTAL_COLOR := Color(1.0, 0.75, 0.32)
const PORTAL_STATE_FORMING := 1
var portal_label: Label
var portal_progress: ProgressBar
var portal_locator: Control
var travel_fade: ColorRect


func _ready() -> void:
	_build_event_widgets()
	_build_blessing_widgets()
	_build_portal_widgets()


func update_run(survival: bool, elapsed: float, kills: int, difficulty: int, time_limit: float) -> void:
	# The arena owns the run state and sends a snapshot here. The HUD only
	# formats it: hiding this scene cannot stop time or change the score.
	# Package 3: Survival now means "survive the time AND slay the boss".
	mode_label.text = "SURVIVE 5 MIN + SLAY THE BOSS" if survival else "ENDLESS"
	if survival and elapsed > time_limit:
		# OVERTIME: the time is up but the boss still lives (the arena only
		# lets the clock pass the limit in that case).
		time_label.text = "OVERTIME +" + RunSession.format_time(floori(elapsed - time_limit))
	elif survival:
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


# ---------------------------------------------------------- package 3 --

func update_boss(state: Dictionary, survival: bool, elapsed: float, time_limit: float) -> void:
	# state comes from BossDirector.get_hud_state(); see PACKAGE 3 above.
	var phase := int(state.get("phase", 0))
	var boss_name := String(state.get("name", "BOSS"))
	var stage := int(state.get("stage", 0))
	# Top bar while the boss lives (also during a relocation warning).
	var bar_visible := phase == BOSS_PHASE_ACTIVE or (phase == BOSS_PHASE_WARNING and bool(state.get("relocation", false)))
	boss_panel.visible = bar_visible
	if bar_visible:
		boss_name_label.text = boss_name if stage <= 1 else "%s  -  STAGE %d" % [boss_name, stage]
		boss_health_bar.value = clampf(float(state.get("health_fraction", 0.0)), 0.0, 1.0)
		var hint := String(state.get("phase_text", ""))
		boss_phase_label.text = hint
		boss_phase_label.visible = hint != ""
	# Arrival banner with countdown, blinking faster as it runs out.
	if phase == BOSS_PHASE_WARNING:
		var remaining := maxf(0.0, float(state.get("warning_remaining", 0.0)))
		if bool(state.get("relocation", false)):
			boss_banner.text = "%s BURROWS TOWARDS YOU  %.1fs" % [boss_name, remaining]
		else:
			boss_banner.text = "%s AWAKENS  %.1fs\nIt rises at the marked sand" % [boss_name, remaining]
		var blink := fmod(remaining * 4.0, 1.0) < 0.5
		boss_banner.add_theme_color_override("font_color", BOSS_COLOR if blink else TOAST_COLOR)
		boss_banner.visible = true
	else:
		boss_banner.visible = false
	# Side-panel objective/schedule line.
	var line := ""
	var urgent := false
	var next_in := float(state.get("next_in", -1.0))
	if survival:
		if phase != 0 and elapsed >= time_limit:
			line = "OVERTIME: DEFEAT THE BOSS TO WIN"
			urgent = true
		elif phase != 0:
			line = "Defeat the boss AND survive to win"
		elif bool(state.get("defeated", false)):
			line = "Boss slain - hold out until the end!"
		elif next_in >= 0.0:
			line = "Boss arrives in " + RunSession.format_time(ceili(next_in))
	else:
		if phase == BOSS_PHASE_ACTIVE:
			line = "BOSS FIGHT" if stage <= 1 else "BOSS FIGHT - stage %d" % stage
		elif phase == BOSS_PHASE_WARNING:
			line = "A boss is coming!"
			urgent = true
		elif next_in >= 0.0:
			line = "Next boss in " + RunSession.format_time(ceili(next_in))
	boss_line.text = line
	boss_line.visible = line != ""
	boss_line.add_theme_color_override("font_color", URGENT_COLOR if urgent else SCHEDULE_COLOR)


func update_oasis(active: bool, distance: float, ratio: float, inside: bool, can_benefit: bool,
		lifetime_left: float, cures: int, capacity: int) -> void:
	# Oasis status line + drinking bar (see PACKAGE 3).
	oasis_label.visible = active
	oasis_progress.visible = active and inside and can_benefit
	if not active:
		return
	# Package 4: a finished drink offers a choice of ONE gift, and the arena
	# reports can_benefit = true for every live run (a full pouch no longer
	# blocks drinking); the "pouch full" line stays for package 3 callers.
	if inside and can_benefit:
		oasis_label.text = "Drinking from the oasis... %d%%" % roundi(clampf(ratio, 0.0, 1.0) * 100.0)
		oasis_progress.value = clampf(ratio, 0.0, 1.0)
	elif inside:
		oasis_label.text = "Oasis: cure pouch full (%d/%d)" % [cures, capacity]
	else:
		oasis_label.text = "OASIS %dm - stand in its ring for a gift (dries in %ds)" % [roundi(maxf(0.0, distance)), ceili(maxf(0.0, lifetime_left))]


func update_blessing(text: String, ratio: float) -> void:
	# Package 4 (see ACTIVE BLESSING). text "" = no blessing.
	if blessing_label == null:
		return
	var active := text != ""
	blessing_label.visible = active
	blessing_progress.visible = active
	if not active:
		return
	if blessing_label.text != text:
		blessing_label.text = text
	blessing_progress.value = clampf(ratio, 0.0, 1.0)


func update_portal(state: Dictionary) -> void:
	# Package 5 (see QUICKSAND / AREA PORTAL). state from
	# AreaController.get_hud_state(); block reasons are the
	# AreaTravelModel.BLOCK_* names (plain StringNames, no class load).
	if portal_label == null:
		return
	var shown := bool(state.get("visible", false))
	portal_label.visible = shown
	var inside := bool(state.get("inside", false))
	var block := StringName(state.get("block", &""))
	var channelling := shown and inside and block == &""
	portal_progress.visible = channelling
	if not shown:
		return
	var label := String(state.get("label", "PORTAL"))
	var target := String(state.get("target_name", ""))
	var distance := roundi(maxf(0.0, float(state.get("distance", 0.0))))
	var text := ""
	var urgent := false
	if int(state.get("state", 0)) == PORTAL_STATE_FORMING:
		text = "%s FORMING %.1fs - not safe to enter yet (%dm)" % [label, maxf(0.0, float(state.get("forming_remaining", 0.0))), distance]
		urgent = true
	elif block == &"boss":
		text = "%s %dm: FINISH THE BOSS FIRST" % [label, distance]
		urgent = true
	elif block == &"victory":
		text = "%s %dm: victory is at hand" % [label, distance]
	elif block == &"failed":
		text = "%s %dm: the way is collapsed" % [label, distance]
	elif block == &"cooldown":
		text = "%s %dm: settling (%ds)" % [label, distance, ceili(float(state.get("cooldown", 0.0)))]
	elif channelling:
		var ratio := clampf(float(state.get("progress", 0.0)), 0.0, 1.0)
		text = "Sinking towards %s... %d%%" % [target, roundi(ratio * 100.0)] if label == "QUICKSAND" \
			else "Climbing towards %s... %d%%" % [target, roundi(ratio * 100.0)]
		portal_progress.value = ratio
	else:
		text = "%s %dm - stand in it 1.5s to travel to %s" % [label, distance, target]
	if portal_label.text != text:
		portal_label.text = text
	portal_label.add_theme_color_override("font_color", URGENT_COLOR if urgent else PORTAL_COLOR)


func update_portal_locator(active: bool, screen_position: Vector2, distance: float, label: String) -> void:
	if portal_locator == null:
		return
	# Quicksand is a nearby discovery: show its edge pointer only within
	# 50 metres, including exactly 50. The cistern RETURN route keeps its
	# existing range. On-screen targets still hide through set_target().
	active = active and is_finite(distance) and distance >= 0.0
	if label == "QUICKSAND":
		active = active and distance <= 50.0
	if active:
		var text := "%s %dm" % [label, roundi(maxf(0.0, distance))]
		if portal_locator.label_text != text:
			portal_locator.label_text = text
	portal_locator.set_target(active, screen_position)


func set_travel_fade(alpha: float) -> void:
	# 0 = invisible, 1 = black. Called by the arena's travel tween.
	if travel_fade == null:
		return
	travel_fade.color.a = clampf(alpha, 0.0, 1.0)
	travel_fade.visible = travel_fade.color.a > 0.001


func get_travel_fade() -> float:
	return travel_fade.color.a if travel_fade != null else 0.0


func update_boss_locator(active: bool, screen_position: Vector2) -> void:
	boss_locator.set_target(active, screen_position)


func update_oasis_locator(active: bool, screen_position: Vector2, distance: float) -> void:
	if active:
		var text := "OASIS %dm" % roundi(maxf(0.0, distance))
		if oasis_locator.label_text != text:
			oasis_locator.label_text = text
	oasis_locator.set_target(active, screen_position)


func show_toast(text: String) -> void:
	# Short centre message. The tween is node-bound (pauses with the run and
	# dies with the arena); hide_event_widgets() clears it under a result.
	if toast_tween != null and toast_tween.is_valid():
		toast_tween.kill()
	toast_label.text = text
	toast_label.modulate.a = 1.0
	toast_label.visible = true
	toast_tween = create_tween()
	toast_tween.tween_interval(TOAST_SECONDS)
	toast_tween.tween_property(toast_label, "modulate:a", 0.0, 0.5)
	toast_tween.tween_callback(toast_label.hide)


func hide_event_widgets() -> void:
	if boss_panel == null:
		return
	boss_panel.visible = false
	boss_banner.visible = false
	boss_line.visible = false
	oasis_label.visible = false
	oasis_progress.visible = false
	if blessing_label != null:
		blessing_label.visible = false
		blessing_progress.visible = false
	if toast_tween != null and toast_tween.is_valid():
		toast_tween.kill()
	toast_label.visible = false
	boss_locator.set_target(false, Vector2.ZERO)
	oasis_locator.set_target(false, Vector2.ZERO)
	# Package 5: the portal line/arrow and any travel fade.
	if portal_label != null:
		portal_label.visible = false
		portal_progress.visible = false
		portal_locator.set_target(false, Vector2.ZERO)
		set_travel_fade(0.0)


func _build_event_widgets() -> void:
	var box := kills_label.get_parent()
	# Side-panel lines, placed below the kill counter / infection bar.
	boss_line = _make_label(16, SCHEDULE_COLOR)
	# Bound the side-panel copy so long objectives do not widen the panel
	# into the centred boss bar. The existing VBox determines final height.
	boss_line.custom_minimum_size.x = 220.0
	boss_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(boss_line)
	box.move_child(boss_line, kills_label.get_index() + 1)
	oasis_label = _make_label(16, OASIS_COLOR)
	oasis_label.custom_minimum_size.x = 220.0
	oasis_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(oasis_label)
	box.move_child(oasis_label, infection_progress.get_index() + 1)
	oasis_progress = _make_bar(Color(0.45, 0.95, 1.0), 8.0)
	box.add_child(oasis_progress)
	box.move_child(oasis_progress, oasis_label.get_index() + 1)
	# Top-centre boss bar.
	boss_panel = PanelContainer.new()
	boss_panel.name = "BossPanel"
	boss_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	boss_panel.set_anchors_preset(Control.PRESET_CENTER_TOP)
	boss_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	boss_panel.custom_minimum_size = Vector2(560, 0)
	boss_panel.offset_left = -280.0
	boss_panel.offset_right = 280.0
	boss_panel.offset_top = 14.0
	boss_panel.offset_bottom = 84.0
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.03, 0.02, 0.85)
	style.border_color = BOSS_COLOR
	style.set_border_width_all(2)
	style.set_corner_radius_all(6)
	style.content_margin_left = 14.0
	style.content_margin_right = 14.0
	style.content_margin_top = 8.0
	style.content_margin_bottom = 8.0
	boss_panel.add_theme_stylebox_override("panel", style)
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	boss_panel.add_child(column)
	boss_name_label = _make_label(20, BOSS_COLOR)
	# _make_label starts hidden for conditional side-panel lines. This label
	# always belongs to the boss panel; its parent owns the visibility.
	boss_name_label.visible = true
	boss_name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(boss_name_label)
	boss_health_bar = _make_bar(BOSS_BAR_COLOR, 16.0)
	boss_health_bar.visible = true
	column.add_child(boss_health_bar)
	boss_phase_label = _make_label(14, TOAST_COLOR)
	boss_phase_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(boss_phase_label)
	boss_panel.visible = false
	add_child(boss_panel)
	# Arrival banner and toast, centred in the upper part of the screen.
	boss_banner = _make_centered_label(30, 96.0)
	add_child(boss_banner)
	toast_label = _make_centered_label(22, 190.0)
	toast_label.add_theme_color_override("font_color", TOAST_COLOR)
	add_child(toast_label)
	# Extra edge arrows (same script as the cure arrow).
	boss_locator = _make_locator(BOSS_COLOR, "BOSS")
	oasis_locator = _make_locator(OASIS_COLOR, "OASIS")


func _build_blessing_widgets() -> void:
	# Directly below the oasis bar (itself below the infection bar).
	var box := kills_label.get_parent()
	blessing_label = _make_label(16, BLESSING_COLOR)
	blessing_label.custom_minimum_size.x = 220.0
	blessing_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(blessing_label)
	box.move_child(blessing_label, oasis_progress.get_index() + 1)
	blessing_progress = _make_bar(BLESSING_COLOR, 6.0)
	box.add_child(blessing_progress)
	box.move_child(blessing_progress, blessing_label.get_index() + 1)


func _build_portal_widgets() -> void:
	# Below the blessing bar (package 5), same 220 px wrapped width.
	var box := kills_label.get_parent()
	portal_label = _make_label(16, PORTAL_COLOR)
	portal_label.custom_minimum_size.x = 220.0
	portal_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(portal_label)
	box.move_child(portal_label, blessing_progress.get_index() + 1)
	portal_progress = _make_bar(PORTAL_COLOR, 8.0)
	box.add_child(portal_progress)
	box.move_child(portal_progress, portal_label.get_index() + 1)
	portal_locator = _make_locator(PORTAL_COLOR, "QUICKSAND")
	# The fade overlay sits above every HUD widget (added last).
	travel_fade = ColorRect.new()
	travel_fade.name = "TravelFade"
	travel_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	travel_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	travel_fade.color = Color(0.0, 0.0, 0.0, 0.0)
	travel_fade.visible = false
	add_child(travel_fade)


func _make_label(font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.visible = false
	return label


func _make_centered_label(font_size: int, top: float) -> Label:
	var label := _make_label(font_size, BOSS_COLOR)
	label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	label.offset_left = -520.0
	label.offset_right = 520.0
	label.offset_top = top
	label.offset_bottom = top + 80.0
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_constant_override("outline_size", 6)
	label.add_theme_color_override("font_outline_color", Color(0.05, 0.02, 0.0, 0.95))
	return label


func _make_bar(color: Color, height: float) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.custom_minimum_size = Vector2(0, height)
	bar.max_value = 1.0
	bar.step = 0.0
	bar.value = 1.0
	bar.show_percentage = false
	var fill := StyleBoxFlat.new()
	fill.bg_color = color
	bar.add_theme_stylebox_override("fill", fill)
	bar.visible = false
	return bar


func _make_locator(color: Color, text: String) -> Control:
	var locator: Control = CURE_LOCATOR_SCRIPT.new()
	locator.arrow_color = color
	locator.label_text = text
	locator.mouse_filter = Control.MOUSE_FILTER_IGNORE
	locator.set_anchors_preset(Control.PRESET_FULL_RECT)
	locator.visible = false
	add_child(locator)
	return locator
