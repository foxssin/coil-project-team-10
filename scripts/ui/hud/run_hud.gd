extends Control

# Cache labels once their child nodes exist, just before _ready().
# These paths start at the RunHUD scene root. Every Control in this HUD
# ignores mouse input so the panel cannot block aiming or shooting.
@onready var mode_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/ModeLabel
@onready var time_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/TimeLabel
@onready var kills_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/KillsLabel
@onready var difficulty_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/DifficultyLabel

# Character level and XP use separate labels so the existing
# timer/mode UI remains independent. They replaced the old "Weapon level" and
# "Next upgrade: x / y kills" lines in the same place of the panel. The
# progress bar ignores mouse input like this HUD.
@onready var level_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/LevelLabel
@onready var xp_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/XpLabel
@onready var xp_progress: ProgressBar = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/XpProgress
@onready var character_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/CharacterLabel

# Infection and cures. The cure count is always shown (it is the
# player's safety margin); the infection line and its bar appear only while
# infected or briefly immune after a hit, keeping the panel calm otherwise.
@onready var cure_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/CureLabel
@onready var infection_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/InfectionLabel
@onready var infection_progress: ProgressBar = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/InfectionProgress
# Full-screen tint for hit/cure feedback, drawn below the panel, and the
# screen-edge arrow towards a cure while infected (scripts/ui/hud/cure_locator.gd).
@onready var hit_flash: ColorRect = $HitFlash
@onready var cure_locator: Control = $CureLocator
const INFECTED_COLOR := Color(0.55, 1.0, 0.35)
const URGENT_COLOR := Color(1.0, 0.42, 0.3)
const IMMUNE_COLOR := Color(0.8, 0.9, 1.0)
const HIT_FLASH_COLOR := Color(0.35, 0.85, 0.2)
const CURE_FLASH_COLOR := Color(0.75, 1.0, 0.85)
var flash_tween: Tween

# Ability feedback: Sand Step readiness/cooldown (from the start for a base
# dash), the Whirlwind countdown, the Hot Barrel shot counter / READY and the
# Soul Harvest kill counter / active burst. Each line stays hidden until the
# ability exists.
@onready var ability_label: Label = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/AbilityLabel
@onready var dash_progress: ProgressBar = $MarginContainer/PanelContainer/MarginContainer/VBoxContainer/DashProgress
const DASH_READY_COLOR := Color(1.0, 0.86, 0.6)
const DASH_COOLDOWN_COLOR := Color(0.62, 0.55, 0.45)
# DASH LINE: the Sand Step line is a PromptLine directly above AbilityLabel,
# so "Sand Step {input:dash}: READY" DRAWS the live dash glyph (Space, L2,
# LT, a remapped key/trigger) in the translator's word order instead of
# printing "[L2]". The other ability lines stay in AbilityLabel; the dash
# cooldown bar (DashProgress) is unchanged.
const DASH_GLYPH_HEIGHT := 20.0
var dash_line: PromptLine

# Five-skill build line (update_build), built in code below the XP bar.
const BUILD_COLOR := Color(0.85, 0.82, 0.72)
const BUILD_MAX_COLOR := Color(1.0, 0.83, 0.35)
var build_label: Label

# ---------------------------------------------------------------------------
# BOSS AND OASIS WIDGETS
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
# The run sends plain data every PLAYING frame (update_boss/update_oasis);
# hide_event_widgets() clears everything under a result screen.
# ---------------------------------------------------------------------------
const CURE_LOCATOR_SCRIPT := preload("res://scripts/ui/hud/cure_locator.gd")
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
# ACTIVE BLESSING
# One side-panel line ("Swift Sands: +10% walk speed (23s)") and a thin gold
# bar for the remaining time, built in code below the cure/infection block
# with the same 220 px word-wrapped width as the oasis line. The run sends
# the formatted line every PLAYING frame (update_blessing); an empty text
# hides both. hide_event_widgets() clears it under a result.
# ---------------------------------------------------------------------------
const BLESSING_COLOR := Color(1.0, 0.83, 0.42)
var blessing_label: Label
var blessing_progress: ProgressBar

# ---------------------------------------------------------------------------
# QUICKSAND / AREA PORTAL AND TRAVEL FADE
# portal_label     legacy side-panel widget, intentionally always hidden;
#                  portal state is communicated by the world marker
# portal_progress  the channel bar (only while standing inside)
# portal_locator   one more cure_locator.gd edge arrow ("QUICKSAND 11m",
#                  "RETURN 30m") while the portal is off-screen
# travel_fade      a full-screen black ColorRect the travel sequence fades in
#                  and out (mouse ignored; alpha 0 = invisible)
# The run sends plain data (AreaController.get_hud_state); hidden under a
# result by hide_event_widgets().
# ---------------------------------------------------------------------------
const PORTAL_COLOR := Color(1.0, 0.75, 0.32)
const PORTAL_STATE_FORMING := 1
var portal_label: Label
var portal_progress: ProgressBar
var portal_locator: Control
var travel_fade: ColorRect

# ---------------------------------------------------------------------------
# REWARD CHESTS
# reward_label  one side-panel line below the portal bar while unopened
#               reward chests exist in the CURRENT area (count only; the
#               chest itself shows the live interact glyph). Hidden at 0 and
#               under a result (hide_event_widgets).
# ---------------------------------------------------------------------------
const REWARD_COLOR := Color(1.0, 0.8, 0.42)
var reward_label: Label

# ---------------------------------------------------------------------------
# TIMED SURVIVAL EVENTS (scripts/timed/timed_event_controller.gd)
# event_banner     centred warning ("RUNNER RING 1.4s ..."), same place and
#                  style as the boss banner (the timeline closes before the
#                  finale, so both never show at once)
# event_line       side-panel objective lines (ring, obelisk charge/distance,
#                  guardians left, flock wave) below the boss/schedule line
# event_progress   the obelisk charge bar (hidden when the ratio is < 0)
# timed_locator    edge arrow "OBELISK 23m" while the circle is off-screen
# secured_panel    bottom-centre SECURED finale panel: title, status, the
#                  chest prompt and the finish prompt drawn as PromptLines
#                  ({input:interact} / {input:dash} are LIVE glyphs, never
#                  bracketed text) and the finish-hold bar
# The controller sends LocText descriptors every PLAYING/SECURED frame; labels
# are only rewritten when the rendered text changed, and the stored
# descriptors are re-rendered on a language change. hide_event_widgets()
# clears all of it under a result.
# ---------------------------------------------------------------------------
const EVENT_COLOR := Color(1.0, 0.62, 0.3)
const OBELISK_COLOR := Color(0.78, 0.6, 1.0)
const SECURED_COLOR := Color(1.0, 0.86, 0.45)
const SECURED_PROMPT_HEIGHT := 24.0
# Chest states of update_secured (TimedEventController.CHEST_*).
const SECURED_CHEST_PENDING := 1
const SECURED_CHEST_READY := 2
const SECURED_CHEST_OPENED := 3
var event_banner: Label
var event_line: Label
var event_progress: ProgressBar
var timed_locator: Control
var secured_panel: PanelContainer
var secured_title: Label
var secured_status: Label
var secured_chest_line: PromptLine
var secured_finish_line: PromptLine
var secured_progress: ProgressBar
var _event_banner_message: Variant = null
var _event_lines: Array = []
var _secured_status_message: Variant = null


# ---------------------------------------------------------------------------
# LANGUAGE AND CONTROLLER PROMPTS
# Every line is rendered in the CURRENT language with named placeholders
# (LocText). Most lines are refreshed by the run every PLAYING frame, so a
# language change appears on the next frame. The one-shot toast is stored as
# a descriptor (_toast_message) and re-rendered when the language or the
# button prompts change, so "Approach and press [E]" becomes "[A]" at once.
# All script-filled labels opt out of Godot's automatic translation (they
# already hold translated text).
# controls_hint: a small device-aware row ("RT Attack  Menu Pause") shown
# during the first HINT_SECONDS of a run and briefly after the input device
# changes. It ignores the mouse like the rest of the HUD.
# ---------------------------------------------------------------------------
const HINT_SECONDS := 14.0
const HINT_AFTER_SWITCH_SECONDS := 6.0
var controls_hint: PromptBar
var _hint_until := HINT_SECONDS
var _hints_disabled := false
var _hint_has_dash := false
var _last_elapsed := 0.0
var _toast_message: Variant = null


func _ready() -> void:
	_build_event_widgets()
	_build_blessing_widgets()
	_build_portal_widgets()
	_build_build_widget()
	_build_reward_widget()
	_build_timed_widgets()
	for label: Label in [mode_label, time_label, kills_label, difficulty_label, level_label, xp_label,
			character_label, cure_label, infection_label, ability_label, boss_name_label, boss_phase_label,
			boss_banner, boss_line, oasis_label, toast_label, blessing_label, portal_label, build_label,
			reward_label, event_banner, event_line, secured_title, secured_status]:
		label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	ability_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ability_label.custom_minimum_size.x = 220.0
	_build_dash_line()
	_build_controls_hint()
	GameLocale.locale_changed.connect(_on_locale_changed)
	GameInput.prompts_changed.connect(_on_prompts_changed)
	GameInput.device_mode_changed.connect(_on_device_mode_changed)


func _exit_tree() -> void:
	if GameLocale.locale_changed.is_connected(_on_locale_changed):
		GameLocale.locale_changed.disconnect(_on_locale_changed)
	if GameInput.prompts_changed.is_connected(_on_prompts_changed):
		GameInput.prompts_changed.disconnect(_on_prompts_changed)
	if GameInput.device_mode_changed.is_connected(_on_device_mode_changed):
		GameInput.device_mode_changed.disconnect(_on_device_mode_changed)


func _on_locale_changed(_locale: String) -> void:
	_rerender_toast()
	_rerender_timed()


func _on_prompts_changed() -> void:
	_rerender_toast()


func _on_device_mode_changed(_mode: int) -> void:
	# Show the controls hint again briefly after switching devices.
	_hint_until = maxf(_hint_until, _last_elapsed + HINT_AFTER_SWITCH_SECONDS)


func _build_controls_hint() -> void:
	controls_hint = PromptBar.new()
	controls_hint.name = "ControlsHint"
	controls_hint.glyph_height = 22.0
	controls_hint.font_size = 14
	controls_hint.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	controls_hint.grow_vertical = Control.GROW_DIRECTION_BEGIN
	controls_hint.offset_left = 16.0
	controls_hint.offset_bottom = -12.0
	controls_hint.offset_top = -40.0
	controls_hint.offset_right = 520.0
	controls_hint.set_entries(_hint_entries(false))
	add_child(controls_hint)


func _hint_entries(with_dash: bool) -> Array:
	var entries := [[GameInput.PROMPT_MOVE, LocText.mark("Move")], [GameInput.PROMPT_AIM, LocText.mark("Aim")],
		[&"shoot", LocText.mark("Attack")]]
	if with_dash:
		entries.append([&"dash", LocText.mark("Sand Step (dash)")])
	entries.append([GameInput.PAUSE_ACTION, LocText.mark("Pause")])
	return entries


func set_dash_prompt(enabled: bool) -> void:
	# The run reports whether the player owns a dash (a base ability such as
	# the Desert Reaper's, or a Sand Step rank). Rebuilt only on a change.
	if controls_hint == null or enabled == _hint_has_dash:
		return
	_hint_has_dash = enabled
	controls_hint.set_entries(_hint_entries(enabled))


func update_run(survival: bool, elapsed: float, kills: int, difficulty: int, time_limit: float,
		survival_boss: bool = true) -> void:
	# The arena owns the run state and sends a snapshot here. The HUD only
	# formats it: hiding this scene cannot stop time or change the score.
	# survival_boss: the run has a scheduled finale (RunModePolicy). Timed
	# Survival has one (the Dune Abomination at 5:00), so its objective names
	# both the timer and the boss; false is kept for a slot-less schedule.
	_last_elapsed = elapsed
	if controls_hint != null:
		controls_hint.visible = not _hints_disabled and elapsed < _hint_until
	if not survival:
		mode_label.text = LocText.translate("ENDLESS")
	elif survival_boss:
		mode_label.text = LocText.translate("SURVIVE 5 MIN + SLAY THE BOSS")
	else:
		mode_label.text = LocText.translate("SURVIVE 5 MIN")
	if survival and elapsed > time_limit:
		# OVERTIME: the time is up but the boss still lives (the arena only
		# lets the clock pass the limit in that case).
		time_label.text = LocText.tr_format("OVERTIME +{time}", {"time": RunSession.format_time(floori(elapsed - time_limit))})
	elif survival:
		# Round REMAINING time upward: 299.9 left shows 05:00; 0.1 left
		# shows 00:01. Do not confuse remaining time with elapsed time.
		# Victory uses the exact elapsed time in the Arena, not rounded text.
		var remaining := ceili(maxf(0.0, time_limit - elapsed))
		time_label.text = LocText.tr_format("Remaining: {time}", {"time": RunSession.format_time(remaining)})
	else:
		# Show a full elapsed second only after that second has passed.
		time_label.text = LocText.tr_format("Time: {time}", {"time": RunSession.format_time(floori(elapsed))})
	# Values come from actual defeated signals and the current difficulty.
	# Enemies removed because they are far away do not count as kills.
	kills_label.text = LocText.tr_format("Zombies defeated: {count}", {"count": kills})
	difficulty_label.text = LocText.tr_format("Difficulty: {level}", {"level": difficulty})


func update_level(level: int, xp: int, xp_required: int) -> void:
	# Endless character level. xp counts towards the NEXT level
	# only, so the bar always shows the progress of the current level. There
	# is no final level and therefore no "all claimed" state any more.
	level_label.text = LocText.tr_format("Level {level}", {"level": level})
	var required := maxi(1, xp_required)
	xp_label.text = LocText.tr_format("XP: {xp} / {required}", {"xp": xp, "required": required})
	xp_progress.max_value = required
	xp_progress.value = clampi(xp, 0, required)


func update_build(selected: int, max_skills: int, complete: bool) -> void:
	# FIVE-SKILL BUILD line under the XP bar (UpgradeState.get_build_status):
	# hidden before the first skill, "Skills: 3 / 5" while building and the
	# exact "MAX LEVEL" once the selected build is maxed. Levels and XP above
	# keep counting; Dune Mastery continues as the endless reward.
	if build_label == null:
		return
	build_label.visible = selected > 0
	if selected <= 0:
		return
	var text := LocText.translate("MAX LEVEL") if complete \
		else LocText.tr_format("Skills: {count} / {max}", {"count": selected, "max": max_skills})
	if build_label.text != text:
		build_label.text = text
	build_label.add_theme_color_override("font_color", BUILD_MAX_COLOR if complete else BUILD_COLOR)


func update_condition(infected: bool, remaining: float, total: float, immune_remaining: float,
		warning: int, cures: int, capacity: int, clock: float) -> void:
	# Infection, immunity and cures in one call, formatted from the run's
	# RunState values. `clock` (active run time) drives the urgent blink, so
	# it freezes with the pause menu like everything else.
	# `total` is the CURRENT infection's start duration (30 s for
	# the first infection of a run, then 27, 24 ... down to 5 s). It is shown
	# as "INFECTED: 21.3s / 27s", so the player sees both the time left and
	# how harsh this infection is, and the bar always starts full.
	cure_label.text = LocText.tr_format("Cures: {cures} / {capacity}", {"cures": cures, "capacity": capacity})
	var immune := immune_remaining > 0.0
	if infected:
		var params := {"remaining": "%.1f" % maxf(0.0, remaining), "total": roundi(total),
			"immune": "%.1f" % immune_remaining}
		if immune:
			infection_label.text = LocText.tr_format("INFECTED: {remaining}s / {total}s  (immune {immune}s)", params)
		else:
			infection_label.text = LocText.tr_format("INFECTED: {remaining}s / {total}s", params)
		# Calm sickly green, then a red/green blink when time is short.
		var blink := warning > 0 and fmod(clock * (2.0 * float(warning)), 1.0) < 0.5
		infection_label.add_theme_color_override("font_color", URGENT_COLOR if blink else INFECTED_COLOR)
		infection_progress.value = clampf(remaining / maxf(total, 0.001), 0.0, 1.0)
	elif immune:
		# Healthy but briefly immune: after a hit stopped by a carried cure.
		infection_label.text = LocText.tr_format("Immune: {seconds}s", {"seconds": "%.1f" % immune_remaining})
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
	# Forward the run's target to the edge arrow (hidden when inactive or
	# when the target is already on screen).
	cure_locator.set_target(active, screen_position)


func update_abilities(text: String, dash_ratio: float, dash_message: Dictionary = {}) -> void:
	# text: one line per unlocked ability except Sand Step ("" hides the label).
	# dash_ratio: 0..1 cooldown progress, 1 = ready; negative hides the bar.
	# dash_message: LocText.msg() descriptor of the Sand Step line, e.g.
	# "Sand Step {input:dash}: READY" (the glyph is drawn, see DASH LINE);
	# {} hides the line (no dash owned).
	# The lines turn bright when Sand Step is ready and dim while cooling.
	ability_label.visible = text != ""
	if ability_label.text != text:
		ability_label.text = text
	if dash_line != null:
		dash_line.visible = not dash_message.is_empty()
		if dash_line.visible:
			dash_line.set_message(String(dash_message.get(LocText.KEY_MSG, "")),
				dash_message.get(LocText.KEY_PARAMS, {}), String(dash_message.get(LocText.KEY_CONTEXT, "")))
	dash_progress.visible = dash_ratio >= 0.0
	if dash_ratio >= 0.0:
		dash_progress.value = dash_ratio
		var dash_ready := dash_ratio >= 1.0
		var color := DASH_READY_COLOR if dash_ready else DASH_COOLDOWN_COLOR
		ability_label.add_theme_color_override("font_color", color)
		if dash_line != null:
			dash_line.set_text_color(color)


func get_ability_text() -> String:
	# Every visible ability line as plain text (the dash glyph in its
	# bracketed accessible form); validation and accessibility helper.
	var lines := PackedStringArray()
	if dash_line != null and dash_line.visible:
		lines.append(dash_line.get_plain_text())
	if ability_label.visible and not ability_label.text.is_empty():
		lines.append(ability_label.text)
	return "\n".join(lines)


func _build_dash_line() -> void:
	dash_line = PromptLine.new()
	dash_line.name = "DashLine"
	dash_line.font_size = 14
	dash_line.glyph_height = DASH_GLYPH_HEIGHT
	dash_line.text_color = DASH_READY_COLOR
	dash_line.visible = false
	var box := ability_label.get_parent()
	box.add_child(dash_line)
	box.move_child(dash_line, ability_label.get_index())


func update_character(character: String, weapon: String, identity: String = "Human", insight_rank: int = 0) -> void:
	# The label reflects the live Player, not just the remembered menu ID.
	# Permanent run identity is independent of the temporary infection line.
	# The three names are SOURCE messages (resource display
	# names), translated here; the layout pattern itself is translatable.
	var lines := PackedStringArray()
	lines.append(LocText.tr_format("{character} / {weapon}", {"character": LocText.msg(character),
		"weapon": LocText.msg(weapon)}))
	lines.append(LocText.translate(identity))
	# Hidden at zero: the dormant foundation adds no normal-run HUD clutter.
	if insight_rank > 0:
		lines.append(LocText.tr_format("Dune Sight: {rank} / {max}", {"rank": insight_rank, "max": InsightState.MAX_RANK}))
	character_label.text = "\n".join(lines)


# ------------------------------------------------------- boss and oasis --

func update_boss(state: Dictionary, survival: bool, elapsed: float, time_limit: float) -> void:
	# state comes from BossDirector.get_hud_state(); see BOSS AND OASIS
	# WIDGETS above.
	var phase := int(state.get("phase", 0))
	# The boss name (a resource display name) and the phase hint
	# are source messages translated here; all lines use named placeholders.
	var boss_name := LocText.translate(String(state.get("name", "BOSS")))
	var stage := int(state.get("stage", 0))
	# An OPTIONAL (summoned) event uses its own banner and side
	# line, so Survival players never read it as the required finale.
	var optional := bool(state.get("optional", false))
	# Top bar while the boss lives (also during a relocation warning).
	var bar_visible := phase == BOSS_PHASE_ACTIVE or (phase == BOSS_PHASE_WARNING and bool(state.get("relocation", false)))
	boss_panel.visible = bar_visible
	if bar_visible:
		boss_name_label.text = boss_name if stage <= 1 else LocText.tr_format("{boss}  -  STAGE {stage}",
			{"boss": boss_name, "stage": stage})
		boss_health_bar.value = clampf(float(state.get("health_fraction", 0.0)), 0.0, 1.0)
		var hint := LocText.translate(String(state.get("phase_text", "")))
		boss_phase_label.text = hint
		boss_phase_label.visible = hint != ""
	# Arrival banner with countdown, blinking faster as it runs out.
	if phase == BOSS_PHASE_WARNING:
		var remaining := maxf(0.0, float(state.get("warning_remaining", 0.0)))
		var params := {"boss": boss_name, "seconds": "%.1f" % remaining}
		if bool(state.get("relocation", false)):
			boss_banner.text = LocText.tr_format("{boss} BURROWS TOWARDS YOU  {seconds}s", params)
		elif optional:
			boss_banner.text = LocText.tr_format("{boss} ANSWERS THE MIRROR  {seconds}s\nIt rises at the marked sand", params)
		else:
			boss_banner.text = LocText.tr_format("{boss} AWAKENS  {seconds}s\nIt rises at the marked sand", params)
		var blink := fmod(remaining * 4.0, 1.0) < 0.5
		boss_banner.add_theme_color_override("font_color", BOSS_COLOR if blink else TOAST_COLOR)
		boss_banner.visible = true
	else:
		boss_banner.visible = false
	# Side-panel objective/schedule line.
	var line := ""
	var urgent := false
	var next_in := float(state.get("next_in", -1.0))
	if optional and phase != 0:
		# The regular schedule simply waits behind an optional fight.
		line = LocText.translate("OPTIONAL FIGHT - scheduled bosses wait for it")
	elif survival:
		if bool(state.get("secured", false)):
			# The finale fell: the victory is secured (RunFlow SECURED).
			line = LocText.translate("VICTORY SECURED")
		elif phase != 0 and elapsed >= time_limit:
			line = LocText.translate("OVERTIME: DEFEAT THE BOSS TO WIN")
			urgent = true
		elif phase != 0:
			line = LocText.translate("Defeat the boss AND survive to win")
		elif bool(state.get("defeated", false)):
			line = LocText.translate("Boss slain - hold out until the end!")
		elif next_in >= 0.0:
			line = LocText.tr_format("Boss arrives in {time}", {"time": RunSession.format_time(ceili(next_in))})
	else:
		if phase == BOSS_PHASE_ACTIVE:
			line = LocText.translate("BOSS FIGHT") if stage <= 1 \
				else LocText.tr_format("BOSS FIGHT - stage {stage}", {"stage": stage})
		elif phase == BOSS_PHASE_WARNING:
			line = LocText.translate("A boss is coming!")
			urgent = true
		elif next_in >= 0.0:
			line = LocText.tr_format("Next boss in {time}", {"time": RunSession.format_time(ceili(next_in))})
	boss_line.text = line
	boss_line.visible = line != ""
	boss_line.add_theme_color_override("font_color", URGENT_COLOR if urgent else SCHEDULE_COLOR)


func update_oasis(active: bool, distance: float, ratio: float, inside: bool, can_benefit: bool,
		lifetime_left: float, cures: int, capacity: int) -> void:
	# Oasis status line + drinking bar (see BOSS AND OASIS WIDGETS).
	oasis_label.visible = active
	oasis_progress.visible = active and inside and can_benefit
	if not active:
		return
	# A finished drink offers a choice of ONE gift, and the run reports
	# can_benefit = true for every live run (a full pouch no longer blocks
	# drinking); the "pouch full" line stays for callers of the older
	# cure-only oasis.
	if inside and can_benefit:
		oasis_label.text = LocText.tr_format("Drinking from the oasis... {percent}%",
			{"percent": roundi(clampf(ratio, 0.0, 1.0) * 100.0)})
		oasis_progress.value = clampf(ratio, 0.0, 1.0)
	elif inside:
		oasis_label.text = LocText.tr_format("Oasis: cure pouch full ({cures}/{capacity})", {"cures": cures, "capacity": capacity})
	else:
		oasis_label.text = LocText.tr_format("OASIS {distance}m - stand in its ring for a gift (dries in {seconds}s)",
			{"distance": roundi(maxf(0.0, distance)), "seconds": ceili(maxf(0.0, lifetime_left))})


func update_blessing(text: String, ratio: float) -> void:
	# See ACTIVE BLESSING. text "" = no blessing.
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
	# Portal travel is explained by its world marker and channel bar. The
	# former text under Cures is intentionally hidden in EVERY portal phase.
	if portal_label == null:
		return
	portal_label.hide()
	var shown := bool(state.get("visible", false))
	var inside := bool(state.get("inside", false))
	portal_progress.visible = shown and inside and StringName(state.get("block", &"")) == &""
	portal_progress.value = clampf(float(state.get("progress", 0.0)), 0.0, 1.0)

func update_portal_locator(active: bool, screen_position: Vector2, distance: float, label: String) -> void:
	if portal_locator == null:
		return
	# Quicksand is a nearby discovery: show its edge pointer only within
	# 50 metres, including exactly 50. RETURN is limited to 25 metres.
	# On-screen targets still hide through set_target().
	active = active and is_finite(distance) and distance >= 0.0
	if label == "QUICKSAND":
		active = active and distance <= 50.0
	elif label == "RETURN":
		active = active and distance <= 25.0
	if active:
		# `label` stays the stable English source ("QUICKSAND"/"RETURN") for
		# the distance rules above; only the displayed tag is translated.
		var text := LocText.tr_format("{label} {distance}m", {"label": LocText.msg(label),
			"distance": roundi(maxf(0.0, distance))})
		if portal_locator.label_text != text:
			portal_locator.label_text = text
	portal_locator.set_target(active, screen_position)


func update_reward_chests(count: int) -> void:
	# See REWARD CHESTS.
	if reward_label == null:
		return
	reward_label.visible = count > 0
	if count > 0:
		var text := LocText.tr_format("Unopened reward chests here: {count}", {"count": count})
		if reward_label.text != text:
			reward_label.text = text


func update_timed_event(banner: Variant, lines: Array, ratio: float) -> void:
	# See TIMED SURVIVAL EVENTS. banner: descriptor or null; lines: descriptors.
	if event_banner == null:
		return
	if not _same_message(banner, _event_banner_message) or lines != _event_lines:
		_event_banner_message = banner
		_event_lines = lines.duplicate(true)
		_rerender_timed()
	if typeof(banner) != TYPE_NIL:
		var blink := fmod(_last_elapsed * 4.0, 1.0) < 0.5
		event_banner.add_theme_color_override("font_color", EVENT_COLOR if blink else TOAST_COLOR)
	event_progress.visible = ratio >= 0.0
	if ratio >= 0.0:
		event_progress.value = clampf(ratio, 0.0, 1.0)


func update_timed_locator(active: bool, screen_position: Vector2, distance: float) -> void:
	if timed_locator == null:
		return
	if active:
		var text := LocText.tr_format("{label} {distance}m", {"label": LocText.msg("OBELISK"),
			"distance": roundi(maxf(0.0, distance))})
		if timed_locator.label_text != text:
			timed_locator.label_text = text
	timed_locator.set_target(active, screen_position)


func update_secured(state: Dictionary) -> void:
	# The SECURED finale panel (see TIMED SURVIVAL EVENTS). {} hides it.
	if secured_panel == null:
		return
	var shown := bool(state.get("visible", false))
	secured_panel.visible = shown
	if not shown:
		return
	var chest := int(state.get("chest", 0))
	var status: Variant = null
	if chest == SECURED_CHEST_PENDING:
		status = LocText.msg("Finding a safe spot for the reward chest...")
	elif chest == SECURED_CHEST_OPENED:
		status = LocText.msg("Reward claimed. The run is ending...")
	if not _same_message(status, _secured_status_message):
		_secured_status_message = status
		secured_status.text = LocText.render(status)
	secured_status.visible = typeof(status) != TYPE_NIL
	secured_chest_line.visible = chest == SECURED_CHEST_READY
	if secured_chest_line.visible:
		secured_chest_line.set_message(LocText.mark("Open the reward chest: {input:interact}"))
	if chest == SECURED_CHEST_READY or chest == SECURED_CHEST_PENDING:
		secured_finish_line.set_message(LocText.mark("Hold {input:dash} to finish without the chest"))
	else:
		secured_finish_line.set_message(LocText.mark("Hold {input:dash} to finish the run"))
	var hold := clampf(float(state.get("hold", 0.0)), 0.0, 1.0)
	secured_progress.value = hold


func get_timed_text() -> String:
	# Rendered banner + objective lines (validation helper).
	var parts := PackedStringArray()
	if event_banner != null and event_banner.visible:
		parts.append(event_banner.text)
	if event_line != null and event_line.visible:
		parts.append(event_line.text)
	return "\n".join(parts)


static func _same_message(a: Variant, b: Variant) -> bool:
	# Descriptor equality without comparing a Dictionary with Nil.
	if typeof(a) != typeof(b):
		return false
	return typeof(a) == TYPE_NIL or a == b


func _rerender_timed() -> void:
	if event_banner == null:
		return
	var banner_text := LocText.render(_event_banner_message)
	if event_banner.text != banner_text:
		event_banner.text = banner_text
	event_banner.visible = not banner_text.is_empty()
	var line_text := LocText.render(_event_lines) if not _event_lines.is_empty() else ""
	if event_line.text != line_text:
		event_line.text = line_text
	event_line.visible = not line_text.is_empty()
	if secured_status != null and typeof(_secured_status_message) != TYPE_NIL:
		secured_status.text = LocText.render(_secured_status_message)
	if secured_title != null:
		secured_title.text = LocText.translate("VICTORY SECURED")


func set_travel_fade(alpha: float) -> void:
	# 0 = invisible, 1 = black. Called by the travel sequence's tween.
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
		var text := LocText.tr_format("OASIS {distance}m", {"distance": roundi(maxf(0.0, distance))})
		if oasis_locator.label_text != text:
			oasis_locator.label_text = text
	oasis_locator.set_target(active, screen_position)


func show_toast(message: Variant) -> void:
	# Short centre message. The tween is node-bound (pauses with the run and
	# dies with the arena); hide_event_widgets() clears it under a result.
	# `message` is a LocText descriptor or an English source
	# message. It is kept so a language/prompt change re-renders the visible
	# toast (_rerender_toast) without restarting its timer.
	if toast_tween != null and toast_tween.is_valid():
		toast_tween.kill()
	_toast_message = message
	toast_label.text = LocText.render(message)
	toast_label.modulate.a = 1.0
	toast_label.visible = true
	toast_tween = create_tween()
	toast_tween.tween_interval(TOAST_SECONDS)
	toast_tween.tween_property(toast_label, "modulate:a", 0.0, 0.5)
	toast_tween.tween_callback(toast_label.hide)


func _rerender_toast() -> void:
	if toast_label != null and toast_label.visible and _toast_message != null:
		toast_label.text = LocText.render(_toast_message)


func get_toast_text() -> String:
	# Rendered toast (validation helper).
	return toast_label.text if toast_label != null else ""


func hide_event_widgets() -> void:
	if boss_panel == null:
		return
	# A result is terminal for this HUD; never show the hint again.
	_hints_disabled = true
	if controls_hint != null:
		controls_hint.visible = false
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
	# The portal line/arrow and any travel fade.
	if portal_label != null:
		portal_label.visible = false
		portal_progress.visible = false
		portal_locator.set_target(false, Vector2.ZERO)
		set_travel_fade(0.0)
	if reward_label != null:
		reward_label.visible = false
	if event_banner != null:
		_event_banner_message = null
		_event_lines = []
		event_banner.visible = false
		event_line.visible = false
		event_progress.visible = false
		timed_locator.set_target(false, Vector2.ZERO)
		secured_panel.visible = false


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
	boss_locator = _make_locator(BOSS_COLOR, LocText.mark("BOSS"))
	oasis_locator = _make_locator(OASIS_COLOR, LocText.mark("OASIS"))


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
	# Below the blessing bar, same 220 px wrapped width.
	var box := kills_label.get_parent()
	portal_label = _make_label(16, PORTAL_COLOR)
	portal_label.custom_minimum_size.x = 220.0
	portal_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(portal_label)
	box.move_child(portal_label, blessing_progress.get_index() + 1)
	portal_progress = _make_bar(PORTAL_COLOR, 8.0)
	box.add_child(portal_progress)
	box.move_child(portal_progress, portal_label.get_index() + 1)
	portal_locator = _make_locator(PORTAL_COLOR, LocText.mark("QUICKSAND"))
	# The fade overlay sits above every HUD widget (added last).
	travel_fade = ColorRect.new()
	travel_fade.name = "TravelFade"
	travel_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	travel_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	travel_fade.color = Color(0.0, 0.0, 0.0, 0.0)
	travel_fade.visible = false
	add_child(travel_fade)


func _build_build_widget() -> void:
	# Directly below the XP bar; hidden until the first skill is selected.
	var box := kills_label.get_parent()
	build_label = _make_label(16, BUILD_COLOR)
	build_label.name = "BuildLabel"
	box.add_child(build_label)
	box.move_child(build_label, xp_progress.get_index() + 1)


func _build_reward_widget() -> void:
	# Below the portal channel bar, same 220 px wrapped width.
	var box := kills_label.get_parent()
	reward_label = _make_label(16, REWARD_COLOR)
	reward_label.name = "RewardChestLabel"
	reward_label.custom_minimum_size.x = 220.0
	reward_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(reward_label)
	box.move_child(reward_label, portal_progress.get_index() + 1)


func _build_timed_widgets() -> void:
	# See TIMED SURVIVAL EVENTS. Side lines below the boss/schedule line.
	var box := kills_label.get_parent()
	event_line = _make_label(16, OBELISK_COLOR)
	event_line.name = "TimedEventLine"
	event_line.custom_minimum_size.x = 220.0
	event_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(event_line)
	box.move_child(event_line, boss_line.get_index() + 1)
	event_progress = _make_bar(OBELISK_COLOR, 8.0)
	event_progress.name = "TimedEventProgress"
	box.add_child(event_progress)
	box.move_child(event_progress, event_line.get_index() + 1)
	event_banner = _make_centered_label(30, 96.0)
	event_banner.name = "TimedEventBanner"
	add_child(event_banner)
	timed_locator = _make_locator(OBELISK_COLOR, LocText.mark("OBELISK"))
	# Bottom-centre SECURED panel (above the controls hint row).
	secured_panel = PanelContainer.new()
	secured_panel.name = "SecuredPanel"
	secured_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	secured_panel.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	secured_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	secured_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	secured_panel.custom_minimum_size = Vector2(520, 0)
	secured_panel.offset_left = -260.0
	secured_panel.offset_right = 260.0
	secured_panel.offset_bottom = -64.0
	secured_panel.offset_top = -200.0
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.05, 0.02, 0.88)
	style.border_color = SECURED_COLOR
	style.set_border_width_all(2)
	style.set_corner_radius_all(6)
	style.content_margin_left = 16.0
	style.content_margin_right = 16.0
	style.content_margin_top = 10.0
	style.content_margin_bottom = 10.0
	secured_panel.add_theme_stylebox_override("panel", style)
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override("separation", 6)
	secured_panel.add_child(column)
	secured_title = _make_label(26, SECURED_COLOR)
	secured_title.name = "SecuredTitle"
	secured_title.visible = true
	secured_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	secured_title.text = LocText.translate("VICTORY SECURED")
	column.add_child(secured_title)
	secured_status = _make_label(16, TOAST_COLOR)
	secured_status.name = "SecuredStatus"
	secured_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(secured_status)
	secured_chest_line = _make_prompt_line("SecuredChestLine")
	column.add_child(secured_chest_line)
	secured_finish_line = _make_prompt_line("SecuredFinishLine")
	column.add_child(secured_finish_line)
	secured_progress = _make_bar(SECURED_COLOR, 8.0)
	secured_progress.name = "SecuredFinishProgress"
	secured_progress.visible = true
	secured_progress.value = 0.0
	column.add_child(secured_progress)
	secured_panel.visible = false
	add_child(secured_panel)
	# The travel fade stays the topmost HUD widget.
	if travel_fade != null:
		move_child(travel_fade, get_child_count() - 1)


func _make_prompt_line(node_name: String) -> PromptLine:
	var line := PromptLine.new()
	line.name = node_name
	line.font_size = 18
	line.glyph_height = SECURED_PROMPT_HEIGHT
	line.text_color = TOAST_COLOR
	line.alignment = BoxContainer.ALIGNMENT_CENTER
	return line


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
