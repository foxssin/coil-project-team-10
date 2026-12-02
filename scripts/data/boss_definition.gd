class_name BossDefinition
extends Resource

# ---------------------------------------------------------------------------
# BossDefinition: everything that makes one boss a BOSS, as data (package 3).
#
# HOW IT RELATES TO EnemyDefinition
# The boss body is an ordinary enemy as far as the rest of the game is
# concerned: `enemy` points at an EnemyDefinition (health, size, colour, XP,
# cure drop chance, knockback resistance, hit/death sounds) whose `scene`
# script EXTENDS scripts/enemy.gd. That is why bullets, crits, Execution,
# bleed, the saber test, kill XP, the single `defeated` signal and the
# contact/infection pipeline all work on the boss without boss branches.
# This resource adds what only a boss needs: its attack patterns, movement
# limits, the arrival warning, how later appearances scale, and its music.
#
# OWNERSHIP
# Shared, read-only. BossDirector (scripts/boss/boss_director.gd) holds a
# reference and hands a sanitized() COPY plus the stage number to the boss
# node before it enters the tree. Nothing writes to it at runtime.
#
# STAGES (repeated appearances in Endless; explicit prototype design)
# Endless fights the SAME boss again every scheduled event (stage 1, 2, 3 ...)
# with bounded growth, so endless difficulty never makes it unreadable:
#   health  x min(1 + health_growth_per_stage x (stage - 1), max_stage_health_multiplier)
#   XP      x min(1 + xp_growth_per_stage x (stage - 1), max_stage_xp_multiplier)
#   recovery/cooldown x max(min_recovery_scale, 1 - recovery_shrink_per_stage x (stage - 1))
# Telegraphs, speeds and hazard counts NEVER scale: every stage keeps the
# full reaction windows. Survival only ever meets stage 1.
# ---------------------------------------------------------------------------

@export var id: StringName = &"dune_abomination"
# Shown in the top HUD bar and the arrival warning.
@export var display_name: String = "THE DUNE ABOMINATION"
@export var enemy: EnemyDefinition
@export var patterns: Array[BossAttackPattern] = []

@export_group("Movement")
# Pursuit speed (m/s) while approaching; the player runs at 8 m/s.
@export var approach_speed: float = 2.8
# Used instead while farther than catch_up_distance (off-screen), so the
# boss closes in instead of losing the fight far away. Still below the
# player's speed and hard bounded by Enemy.MAX_PURSUIT_SPEED (6 m/s).
@export var catch_up_speed: float = 5.0
@export var catch_up_distance: float = 15.0
# Maximum turn rate of the body/heading (degrees per second): the boss
# cannot spin on the spot, so circling it opens the flanks.
@export var turn_rate_degrees: float = 110.0
# RELOCATION: farther than relocate_distance for relocate_seconds in a row
# (the player ran away) -> the boss burrows and re-emerges near the player
# after a new, shorter marked warning. Keeps the fight on screen.
@export var relocate_distance: float = 26.0
@export var relocate_seconds: float = 3.0

@export_group("Timing")
# Rising out of the sand after the arrival warning (harmless, see boss script).
@export var emerge_seconds: float = 1.4
# Sinking into the sand before a relocation (harmless).
@export var burrow_seconds: float = 0.8
# No attack may start within this long after emerging.
@export var first_attack_delay: float = 1.5
# An attack may only start after the boss has been ON SCREEN this long,
# measured at least screen_margin pixels inside the viewport edge.
@export var min_visible_seconds: float = 0.5
@export var screen_margin: float = 60.0

@export_group("Arrival")
# Marked warning before the FIRST emergence (banner, ground marker, HUD arrow).
@export var arrival_warning_seconds: float = 3.0
# Marked warning before a re-emergence after a relocation.
@export var relocate_warning_seconds: float = 1.6
# The emergence point is chosen this far from the player when the warning
# starts and stays FIXED during the warning...
@export var arrival_distance: float = 12.0
# ...except that it is pushed out to at least this distance from the player
# at the moment of emergence, so the boss never rises on top of the player.
@export var min_emerge_distance: float = 9.0

@export_group("Stage scaling")
@export var health_growth_per_stage: float = 0.6
@export var max_stage_health_multiplier: float = 5.0
@export var xp_growth_per_stage: float = 0.25
@export var max_stage_xp_multiplier: float = 3.0
@export var recovery_shrink_per_stage: float = 0.08
@export var min_recovery_scale: float = 0.7

@export_group("Optional encounter")
# Package 10. Used ONLY when this definition is summoned as an OPTIONAL
# event (BossDirector OPTIONAL EVENTS); scheduled bosses ignore it and keep
# their STAGES scaling. An optional boss always fights at stage 1 (its own
# health/telegraphs, no schedule stage), and its health follows the ordinary
# endless health curve of the SpawnDirector at the moment of the summon,
# bounded by this cap, so a late run still meets a real fight while the
# reaction windows never change. 1.0 = never scaled.
@export var optional_health_scale_cap: float = 1.0

@export_group("Audio")
# Music that replaces the map's combat loop while the boss is alive.
@export var music_cue: StringName = &"boss_battle"
# Arrival warning, emergence and burrow cues (one per event).
@export var warning_sound: StringName = &"boss_warning"
@export var emerge_sound: StringName = &"boss_emerge"
@export var burrow_sound: StringName = &"boss_burrow"

# Absolute bounds (independent of any data file).
const HARD_MAX_SPEED := 6.0
const HARD_MIN_WARNING := 1.0
const HARD_MIN_EMERGE_DISTANCE := 6.0
const MAX_PATTERNS := 8


func sanitized() -> BossDefinition:
	# A clamped COPY; patterns are sanitized copies as well.
	var copy := BossDefinition.new()
	copy.id = id if id != &"" else &"boss"
	copy.display_name = display_name if display_name != "" else "BOSS"
	copy.enemy = enemy
	for pattern in patterns:
		if pattern != null and copy.patterns.size() < MAX_PATTERNS:
			copy.patterns.append(pattern.sanitized())
	copy.approach_speed = _finite_clamp(approach_speed, 0.5, HARD_MAX_SPEED, 2.8)
	copy.catch_up_speed = _finite_clamp(catch_up_speed, copy.approach_speed, HARD_MAX_SPEED, 5.0)
	copy.catch_up_distance = _finite_clamp(catch_up_distance, 4.0, 60.0, 15.0)
	copy.turn_rate_degrees = _finite_clamp(turn_rate_degrees, 20.0, 720.0, 110.0)
	copy.relocate_distance = _finite_clamp(relocate_distance, copy.catch_up_distance, 80.0, 26.0)
	copy.relocate_seconds = _finite_clamp(relocate_seconds, 0.5, 30.0, 3.0)
	copy.emerge_seconds = _finite_clamp(emerge_seconds, 0.3, 5.0, 1.4)
	copy.burrow_seconds = _finite_clamp(burrow_seconds, 0.2, 5.0, 0.8)
	copy.first_attack_delay = _finite_clamp(first_attack_delay, 0.0, 10.0, 1.5)
	copy.min_visible_seconds = _finite_clamp(min_visible_seconds, 0.0, 5.0, 0.5)
	copy.screen_margin = _finite_clamp(screen_margin, 0.0, 300.0, 60.0)
	copy.arrival_warning_seconds = _finite_clamp(arrival_warning_seconds, HARD_MIN_WARNING, 15.0, 3.0)
	copy.relocate_warning_seconds = _finite_clamp(relocate_warning_seconds, HARD_MIN_WARNING, 15.0, 1.6)
	copy.min_emerge_distance = _finite_clamp(min_emerge_distance, HARD_MIN_EMERGE_DISTANCE, 30.0, 9.0)
	copy.arrival_distance = _finite_clamp(arrival_distance, copy.min_emerge_distance, 40.0, 12.0)
	copy.health_growth_per_stage = _finite_clamp(health_growth_per_stage, 0.0, 5.0, 0.6)
	copy.max_stage_health_multiplier = _finite_clamp(max_stage_health_multiplier, 1.0, 20.0, 5.0)
	copy.xp_growth_per_stage = _finite_clamp(xp_growth_per_stage, 0.0, 5.0, 0.25)
	copy.max_stage_xp_multiplier = _finite_clamp(max_stage_xp_multiplier, 1.0, 10.0, 3.0)
	copy.recovery_shrink_per_stage = _finite_clamp(recovery_shrink_per_stage, 0.0, 0.5, 0.08)
	copy.min_recovery_scale = _finite_clamp(min_recovery_scale, 0.3, 1.0, 0.7)
	copy.optional_health_scale_cap = _finite_clamp(optional_health_scale_cap, 1.0, 10.0, 1.0)
	copy.music_cue = music_cue
	copy.warning_sound = warning_sound
	copy.emerge_sound = emerge_sound
	copy.burrow_sound = burrow_sound
	return copy


func stage_health_multiplier(stage: int) -> float:
	# Bounded growth per repeated appearance (see STAGES).
	var steps := float(maxi(1, stage) - 1)
	return clampf(1.0 + health_growth_per_stage * steps, 1.0, max_stage_health_multiplier)


func stage_xp(stage: int) -> int:
	# The boss kill XP for this stage, clamped to RunState's single-grant cap
	# so the reward a boss reports is exactly what RunState can award.
	var base := enemy.xp_reward if enemy != null else 1
	var steps := float(maxi(1, stage) - 1)
	var factor := clampf(1.0 + xp_growth_per_stage * steps, 1.0, max_stage_xp_multiplier)
	return clampi(roundi(float(base) * factor), 1, RunState.MAX_XP_PER_GRANT)


func stage_recovery_scale(stage: int) -> float:
	# Recovery and cooldown get a little shorter at later stages, bounded.
	var steps := float(maxi(1, stage) - 1)
	return clampf(1.0 - recovery_shrink_per_stage * steps, min_recovery_scale, 1.0)


static func _finite_clamp(value: float, low: float, high: float, fallback: float) -> float:
	if not is_finite(value):
		return clampf(fallback, low, high)
	return clampf(value, low, high)
