extends Node3D

# This node coordinates a single run: spawning, projectiles and Game Over.
# Individual enemies and bullets handle their own movement and collisions.
# preload() loads these resources when the script loads. instantiate()
# creates a separate node hierarchy from a PackedScene whenever needed.
const ENEMY_SCENE := preload("res://scenes/enemy.tscn")
const BULLET_SCENE := preload("res://scenes/bullet.tscn")
# Package 0 keeps the three kill milestones on purpose: the roadmap switches
# to endless XP levels only in the NEXT package, avoiding two migrations at
# once. Each milestone grants one choice from up to three random cards.
const UPGRADE_MILESTONES := [20, 50, 90]
const OFFER_SIZE := 3
const MELEE_SLASH := preload("res://scripts/melee_slash.gd")

# Absolute bound on live projectiles. Normal play stays far below it (a
# maxed pistol fan peaks near 100); it only guards against runaway data.
const MAX_LIVE_BULLETS := 256

# GAME OVER MUSIC HANDOVER
# On defeat the combat loop fades out under the short "defeat" stinger, and
# the longer game-over loop fades in as the stinger rings out. Victory keeps
# only its stinger and starts no music. See GameAudio.play_music_after().
const DEFEAT_MUSIC_CUE := &"game_over"
const DEFEAT_MUSIC_DELAY := 1.35
const DEFEAT_MUSIC_FADE_IN := 1.6

# The crosshair texture is 32 by 32 pixels. Its center will be used as
# the cursor hotspot, which is the exact point reported as mouse position.
const CROSSHAIR := preload("res://assets/ui/crosshair.svg")

# Seconds between global arrivals. The previous four streams each used
# 4.0 seconds; one 1.0-second stream preserves their combined spawn rate.
# @export exposes tuning values in the Arena node's Inspector.
@export var spawn_interval: float = 1.0

# Delay before the first arrival at a randomly selected marker.
@export var initial_spawn_delay: float = 1.0

# Limit the total number of live enemy nodes across all twelve points.
# Spawning resumes when enemies die or are removed for being far away.
@export var max_enemies: int = 80

# Survival ends after this many active gameplay seconds. Inspector access
# allows shorter test runs without editing code. The menu advertises the
# default five minutes, so keep 300 for normal builds.
@export var survival_duration: float = 300.0

# Increase difficulty every 30 seconds. Each new level multiplies the
# base interval by 0.85: 1.0 -> 0.85 -> 0.7225 seconds. Clamp interval and
# level so Endless mode cannot create an unbounded spawn rate.
# This changes arrival frequency; the existing enemy speed stays intact.
@export var difficulty_step_seconds: float = 30.0
@export var spawn_interval_multiplier: float = 0.85
@export var minimum_spawn_interval: float = 0.1875
@export var max_difficulty_level: int = 12

# Per-map rules: which enemy variants arrive at which run time, and the
# optional arena music cue. The default Desert Dunes data reproduces the
# previous hardcoded mixture exactly (Walkers only, Runners from 60 s,
# Tanks from 120 s). Assign another MapDefinition in the Inspector of an
# inherited arena scene to build a new map without editing this script.
@export var map: MapDefinition = preload("res://data/maps/desert_dunes.tres")

# Seed for the upgrade-offer RandomNumberGenerator. 0 (default) randomizes
# every run; validation sets a fixed value to reproduce exact offers.
@export var upgrade_seed: int = 0

# Cache the nodes used throughout the run. @onready waits until the
# children are available, immediately before Godot calls _ready().
# $ paths are relative to this Arena node and must match arena.tscn.
# The Enemies and Bullets containers own the spawned objects, so player
# movement does not move projectiles or enemies along with the player.
@onready var player: CharacterBody3D = $Player
@onready var camera: Camera3D = $Player/Camera3D
@onready var spawn_points: Node3D = $SpawnPoints
@onready var enemies: Node3D = $Enemies
@onready var bullets: Node3D = $Bullets
@onready var game_over: Control = $GameUI/GameOver
@onready var hud: Control = $GameUI/RunHUD
@onready var upgrade_menu: Control = $GameUI/UpgradeMenu
@onready var pause_menu: Control = $GameUI/PauseMenu
@onready var spawn_timer: Timer = $SpawnTimer
@onready var effects: Node3D = $Effects

# ---------------------------------------------------------------------------
# RUN FLOW STATE MACHINE (package 0 refactor)
#
# Before this, three independent booleans (run_finished, upgrade_pending,
# manually_paused) plus the pause menu's busy flag described ONE flow, so
# impossible mixes were representable and every callback had to re-check
# the right combination. One explicit state now owns that question:
#
#   PLAYING     normal gameplay; the only state that advances run time,
#               spawns enemies, accepts attacks and checks milestones
#   PAUSED      Escape pause menu is open (tree paused)
#   UPGRADE     a milestone was crossed: combat is disarmed at once, the
#               modal opens deferred (outside the physics callback) and
#               stays until a VALID choice for the last queued milestone
#   RESULT      victory or defeat decided; terminal for this scene
#   TRANSITION  the pause menu asked for Restart/Title; waiting for Godot
#               to replace the scene (the tree is unpaused for that frame)
#
# Allowed transitions (FLOW_TRANSITIONS, enforced by _set_flow() only):
#   PLAYING    -> PAUSED, UPGRADE, RESULT
#   PAUSED     -> PLAYING, TRANSITION
#   UPGRADE    -> PLAYING, RESULT      (a contact defeat wins over a modal)
#   TRANSITION -> PAUSED               (only if Godot rejects the scene change)
#   RESULT     -> (none)               (Restart/Title reload the whole scene)
# Queued milestones in a burst stay inside UPGRADE (no unpause between them).
#
# Every deferred or signal-driven callback (deferred modal opening, deferred
# result screen, late contact/defeat signals, the spawn timer, Sand Step
# protection ending) now asks for a transition or checks the state, so a
# stale callback simply finds itself in the wrong state and does nothing.
# Example fixed by this: a zombie touching the player during the single
# unpaused frame of a pause-menu Restart used to be able to start a result
# screen (and pause the tree) just as the scene was being replaced; now
# TRANSITION -> RESULT is rejected.
#
# Entry side effects (pausing the tree, cursor, music duck, disarming the
# player) live in _enter_flow(), so each state looks the same no matter
# which path led to it. UI cue sounds stay with the action that caused them.
# The arena keeps its normal PAUSABLE process mode; only the overlays
# (pause menu, upgrade menu, result screen) process Always, so timers,
# movement and run time cannot advance while the tree is paused.
# ---------------------------------------------------------------------------
enum Flow { PLAYING, PAUSED, UPGRADE, RESULT, TRANSITION }
const FLOW_TRANSITIONS := {
	Flow.PLAYING: [Flow.PAUSED, Flow.UPGRADE, Flow.RESULT],
	Flow.PAUSED: [Flow.PLAYING, Flow.TRANSITION],
	Flow.UPGRADE: [Flow.PLAYING, Flow.RESULT],
	Flow.RESULT: [],
	Flow.TRANSITION: [Flow.PAUSED],
}
const FLOW_HISTORY_LIMIT := 64
var flow_state: Flow = Flow.PLAYING
# Accepted states in order (capped) and rejected requests, for validation.
var flow_history: Array[int] = [Flow.PLAYING]
var rejected_flow_transitions: int = 0
# Outcome remembered between _finish_run() and the deferred result screen.
var _result_victory := false

# Read-only views kept for readability and for existing callers/tests.
# They are DERIVED from flow_state and cannot be set independently.
var run_finished: bool:
	get:
		return flow_state == Flow.RESULT
var upgrade_pending: bool:
	get:
		return flow_state == Flow.UPGRADE
var manually_paused: bool:
	get:
		return flow_state == Flow.PAUSED or flow_state == Flow.TRANSITION

# Track how many thresholds were consumed, not just the latest kill count.
# Several kills in one physics step may cross a threshold together; the
# UPGRADE state prevents scheduling duplicate modals before pause applies.
var upgrades_claimed: int = 0
var spawn_rng := RandomNumberGenerator.new()

# FROZEN OFFERS. current_offer holds the stable upgrade IDs shown for the
# milestone being resolved. It is generated ONCE when a milestone opens and
# cleared only after a valid choice was accepted. Menu redraws, resizing,
# focus movement and rejected (invalid/stale) submissions reuse it as-is,
# so nothing can reroll the cards. The next queued milestone draws a fresh
# offer from the UPDATED ranks, without unpausing in between.
var upgrade_rng := RandomNumberGenerator.new()
var current_offer: Array[StringName] = []
# Diagnostics for validation: how many offers were drawn and rejected.
var offers_generated: int = 0
var rejected_choices: int = 0
# Contacts ignored because the player was inside Sand Step protection.
var protected_contacts: int = 0

# RunSession persists mode and character choices. Store statistics here so a
# reloaded Arena begins with zero elapsed time, zero kills and level 1.
# Cache the mode at startup so the current run cannot change modes later.
var is_survival := false
var elapsed_time: float = 0.0
var kill_count: int = 0
var difficulty_level: int = 1

# (Duplicate Game Over requests, late spawn signals and Escape during an
# upgrade or result are now rejected by the flow state machine above.
# Reloading the arena creates a new instance that starts in PLAYING.)

# A single global schedule replaces four per-side schedules. Base 1.0s
# and minimum 0.1875s preserve the old total rates (4.0/4 and 0.75/4).
# Remember the last marker to avoid consecutive spawns at the same point.
var last_spawn_index: int = -1


func _ready() -> void:
	# Player._ready() has already applied the persistent character choice.
	# Statistics and ranks remain local and are reset by scene reload.
	spawn_rng.randomize()
	if upgrade_seed != 0:
		upgrade_rng.seed = upgrade_seed
	else:
		upgrade_rng.randomize()
	upgrade_menu.upgrade_chosen.connect(_on_upgrade_chosen)
	pause_menu.toggle_requested.connect(_toggle_pause)
	pause_menu.restart_requested.connect(_change_paused_scene.bind(true))
	pause_menu.title_requested.connect(_change_paused_scene.bind(false))
	is_survival = RunSession.selected_mode == RunSession.Mode.SURVIVAL
	_update_hud()
	Input.set_custom_mouse_cursor(CROSSHAIR, Input.CURSOR_ARROW, Vector2(16, 16))
	player.shot_requested.connect(_spawn_bullet)
	player.melee_requested.connect(_perform_melee)
	player.contact_protection_ended.connect(_on_contact_protection_ended)
	spawn_points.update_positions(camera, player.global_position.y)

	# One-shot mode lets each arrival schedule its next interval from the
	# current difficulty. More markers change direction variety, not volume.
	spawn_timer.timeout.connect(_spawn_enemy)
	spawn_timer.start(maxf(0.1, initial_spawn_delay))

	# GameAudio is an autoload, so it survives this scene. Cut stingers or
	# enemy sounds left over from a previous run (Restart reloads this scene
	# while a result stinger may still be ringing), then hand the music over:
	# the title theme fades out unless this map requests its own cue. Desert
	# Dunes requests &"desert_combat" (the "Revenant Dunes" loop), which
	# replaces the title on the single music player and starts from its
	# first bar on every new run or Restart. If it is still rendering in
	# the background, GameAudio starts it as soon as it is ready.
	GameAudio.stop_gameplay_sfx()
	if map != null and map.music_cue != &"":
		GameAudio.play_music(map.music_cue)
	else:
		GameAudio.stop_music(0.6)


func _set_flow(next: Flow) -> bool:
	# THE single transition boundary. Returns false (and changes nothing) for
	# a transition that FLOW_TRANSITIONS does not allow, which is how stale
	# deferred calls and late signals are neutralized.
	if not can_enter_flow(next):
		rejected_flow_transitions += 1
		return false
	var previous := flow_state
	flow_state = next
	flow_history.append(next)
	if flow_history.size() > FLOW_HISTORY_LIMIT:
		flow_history.remove_at(0)
	_enter_flow(next, previous)
	return true


func can_enter_flow(next: Flow) -> bool:
	return (FLOW_TRANSITIONS[flow_state] as Array).has(next)


func _enter_flow(state: Flow, previous: Flow) -> void:
	# Entry effects per state. Keep these idempotent: PAUSED can be entered
	# from PLAYING (Escape) or from TRANSITION (a failed scene change).
	match state:
		Flow.PLAYING:
			pause_menu.hide()
			upgrade_menu.hide()
			player.combat_enabled = true
			Input.set_custom_mouse_cursor(CROSSHAIR, Input.CURSOR_ARROW, Vector2(16, 16))
			# Bring the music back to full level as the fight resumes.
			GameAudio.set_music_ducked(false)
			get_tree().paused = false
		Flow.PAUSED:
			player.combat_enabled = false
			Input.set_custom_mouse_cursor(null)
			get_tree().paused = true
			if previous == Flow.PLAYING:
				GameAudio.stop_gameplay_sfx()
				GameAudio.set_music_ducked(true)
			pause_menu.present()
		Flow.UPGRADE:
			# Disarm now; pause/open outside the active physics callback.
			# Until the deferred pause applies, a shot in this frame would be
			# rejected by _spawn_bullet but could still play its sound.
			player.combat_enabled = false
			_open_upgrade.call_deferred()
		Flow.RESULT:
			# Permanently disarm this run's player: no more shots, and a pending
			# shotgun pump or Double Blast volley is frozen so it can never
			# sound over the result screen.
			player.combat_enabled = false
			upgrade_menu.hide()
			# call_deferred() schedules the method outside the active physics
			# callback, rather than changing the paused state inside an area
			# query. Contact and timeout may occur very close together; only
			# the first accepted outcome reaches this state.
			_show_result.call_deferred(_result_victory)
		Flow.TRANSITION:
			# Lock every pause-menu action while Godot replaces the scene.
			pause_menu.set_busy(true)


func _toggle_pause() -> void:
	# This method is called by the Always-processing overlay, even when the
	# arena itself cannot receive input. Escape toggles PLAYING <-> PAUSED
	# only; in UPGRADE, RESULT or TRANSITION the request is ignored, so it
	# can never skip a required choice or revive a finished run.
	if flow_state == Flow.PLAYING:
		if _set_flow(Flow.PAUSED):
			GameAudio.play_sfx(&"ui_select")
	elif flow_state == Flow.PAUSED:
		if _set_flow(Flow.PLAYING):
			GameAudio.play_sfx(&"ui_back")


func _change_paused_scene(restart: bool) -> void:
	if flow_state != Flow.PAUSED or pause_menu.busy:
		return
	_set_flow(Flow.TRANSITION)
	GameAudio.play_sfx(&"ui_confirm" if restart else &"ui_back")
	# The paused flag belongs to SceneTree and survives scene replacement.
	# Clear it before loading, restoring it if Godot rejects the request.
	get_tree().paused = false
	var error: Error
	if restart:
		error = get_tree().reload_current_scene()
	else:
		error = get_tree().change_scene_to_file("res://scenes/title_screen.tscn")
	if error != OK:
		# TRANSITION -> PAUSED re-pauses and re-presents (unlocked) the menu.
		_set_flow(Flow.PAUSED)
		push_error("Could not leave pause menu. Error: %s" % error)
		return
	# Restart requests the same music cue. Stop the old instance first so
	# GameAudio's idempotent play_music() starts the new run from bar one.
	GameAudio.stop_music(0.0)
	GameAudio.set_music_ducked(false)


func _process(delta: float) -> void:
	# delta is elapsed frame time in seconds. Pausing the tree stops this
	# callback, so only active gameplay counts. The state check also freezes
	# the clock immediately while a deferred modal/result call is pending,
	# and during the one unpaused frame of a pause-menu TRANSITION.
	if flow_state != Flow.PLAYING:
		return
	elapsed_time += delta
	spawn_points.update_positions(camera, player.global_position.y)
	if is_survival:
		# Clamp to the exact limit to avoid a result just above five minutes
		# caused by the last frame crossing the deadline.
		var limit := maxf(0.1, survival_duration)
		elapsed_time = minf(elapsed_time, limit)
		if elapsed_time >= limit:
			_update_hud()
			_finish_run(true)
			return

	# Derive difficulty from total elapsed time rather than a second timer.
	# A long frame can cross several boundaries without losing a level.
	var step := maxf(0.1, difficulty_step_seconds)
	difficulty_level = mini(1 + floori(elapsed_time / step), maxi(1, max_difficulty_level))
	_update_hud()


func _update_hud() -> void:
	# Let the HUD script own label paths and display formatting. The arena
	# remains the single source of truth for statistics and the time limit.
	hud.update_run(is_survival, elapsed_time, kill_count, difficulty_level, maxf(0.1, survival_duration))
	hud.update_weapon(player.get_weapon_level(), _next_upgrade_threshold(), kill_count)
	hud.update_character(player.character.display_name, player.weapon.display_name)
	_update_ability_hud()


func _update_ability_hud() -> void:
	# Ability lines come from stats, not from character IDs: any character
	# that owns a dash or a Whirlwind period gets the same feedback.
	var lines := PackedStringArray()
	var dash_ratio := -1.0
	if player.has_dash():
		var total: float = maxf(player.get_dash_cooldown_total(), 0.001)
		var remaining: float = player.dash_cooldown_remaining
		if remaining <= 0.0:
			lines.append("Sand Step [Space]: READY")
		else:
			lines.append("Sand Step: %.1fs" % remaining)
		dash_ratio = clampf(1.0 - remaining / total, 0.0, 1.0)
	var swings: int = player.get_whirlwind_swings_left()
	if swings == 0:
		lines.append("Whirlwind: next swing")
	elif swings > 0:
		lines.append("Whirlwind in %d swings" % (swings + 1))
	hud.update_abilities("\n".join(lines), dash_ratio)


func _get_spawn_interval() -> float:
	# Level 1 uses power 0 and therefore the original spawn interval.
	# Guard exported values: a multiplier above 1 would reduce difficulty,
	# and a nonpositive interval is invalid for Timer.start().
	var multiplier := clampf(spawn_interval_multiplier, 0.1, 1.0)
	var scaled := maxf(0.1, spawn_interval) * pow(multiplier, difficulty_level - 1)
	return maxf(maxf(0.1, minimum_spawn_interval), scaled)


func _spawn_enemy() -> void:
	if flow_state == Flow.UPGRADE:
		# Preserve a pending timeout during deferred upgrade opening.
		spawn_timer.start(0.1)
		return
	if flow_state != Flow.PLAYING:
		return
	spawn_timer.start(_get_spawn_interval())
	if enemies.get_child_count() >= max_enemies or spawn_points.get_child_count() == 0:
		return

	# Choose a marker uniformly except the one used immediately before.
	# Typed variants and their time-based mixture remain independent of it.
	var index := _choose_spawn_index()
	last_spawn_index = index
	var enemy := ENEMY_SCENE.instantiate()
	enemy.definition = _choose_enemy_definition(spawn_rng.randf())
	enemy.player = player
	enemy.player_touched.connect(_on_player_touched)
	enemy.defeated.connect(_on_enemy_defeated)
	enemies.add_child(enemy)
	enemy.global_position = _get_spawn_position(index)


func _choose_spawn_index() -> int:
	var count := spawn_points.get_child_count()
	if count <= 1:
		return 0
	if last_spawn_index < 0:
		return spawn_rng.randi_range(0, count - 1)
	# Draw from one fewer entry, then skip the excluded index. This avoids
	# retry loops and gives every other marker the same probability.
	var index := spawn_rng.randi_range(0, count - 2)
	return index + 1 if index >= last_spawn_index else index


func _choose_enemy_definition(roll: float) -> EnemyDefinition:
	# Mix variants using active run time, which freezes during upgrades.
	# The timeline now lives in the MapDefinition's spawn stages. For Desert
	# Dunes: before 60s only Walkers; 60-120s 30% Runners; after 120s 20%
	# Tanks, 35% Runners, 45% Walkers. Null makes the enemy a Walker.
	if map == null:
		return null
	return map.choose_enemy(elapsed_time, roll)


func _get_spawn_position(index: int) -> Vector3:
	# The helper projects a jittered screen-edge point through the camera.
	# Keep projection math separate from enemy creation and difficulty.
	return spawn_points.get_spawn_position(index, camera, player.global_position.y, spawn_rng)


func _spawn_bullet(origin: Vector3, direction: Vector3, payload: AttackPayload, critical: bool) -> void:
	if flow_state != Flow.PLAYING:
		return
	if bullets.get_child_count() >= MAX_LIVE_BULLETS:
		return
	# Shotgun pellets use the existing cyan visuals and collision sweep,
	# but expire quickly to limit their range. Different pellets may
	# legitimately hit the same Tank; one pellet never hits it twice.
	# configure() copies the payload snapshot (damage, speed, lifetime,
	# pierce/ricochet budgets) before the bullet enters the tree.
	var bullet := BULLET_SCENE.instantiate()
	bullet.direction = direction
	bullet.configure(payload, critical)
	bullets.add_child(bullet)
	bullet.global_position = origin


func _perform_melee(origin: Vector3, direction: Vector3, payload: AttackPayload, critical: bool) -> void:
	if flow_state != Flow.PLAYING:
		return
	# Use one angular/distance test per living enemy, once per swing.
	# Animation is visual only, so lingering in the slash never adds hits.
	# A Whirlwind swing is the same single test with a full 360-degree arc:
	# it still counts as ONE attack and hits every enemy at most once.
	var reach := payload.reach
	var arc := 360.0 if payload.is_whirlwind else payload.arc_degrees
	var slash := MELEE_SLASH.new()
	effects.add_child(slash)
	slash.configure(origin, direction, reach, arc, payload.is_whirlwind)
	var minimum_dot := cos(deg_to_rad(arc * 0.5))
	for enemy in enemies.get_children():
		if enemy.is_dead or absf(enemy.global_position.y - player.global_position.y) > 1.0:
			continue
		var offset: Vector3 = enemy.global_position - player.global_position
		offset.y = 0.0
		if offset.length_squared() > reach * reach:
			continue
		var away := offset.normalized()
		if not payload.is_whirlwind and offset.length_squared() > 0.001 and direction.dot(away) < minimum_dot:
			continue
		var amount := payload.hit_damage(enemy, critical)
		var killed: bool = enemy.take_hit(amount)
		# Surviving targets retreat briefly; dead targets keep their squash.
		# Continue the whole swing even if one kill queues an upgrade menu.
		if killed:
			continue
		enemy.apply_knockback(away, payload.knockback)
		# Bleeding Edge: only survivors bleed, the stack size is capped by
		# the snapshot and enemy.gd, and bleed ticks never re-apply bleed.
		if payload.bleed_stacks > 0 and payload.bleed_fraction > 0.0:
			enemy.apply_bleed(amount * payload.bleed_fraction, payload.bleed_duration, payload.bleed_stacks)


func _on_player_touched() -> void:
	# Enemy contact ends either mode in defeat, except during the brief Sand
	# Step protection window (dash + grace, about 0.28 s). Such a contact is
	# only postponed: _on_contact_protection_ended() re-checks overlaps.
	if player.is_contact_protected():
		protected_contacts += 1
		return
	_finish_run(false)


func _on_contact_protection_ended() -> void:
	# body_entered fires once per entry. An enemy entered during the dash and
	# still overlapping now would otherwise never report again, so ask every
	# live enemy directly. This keeps the instant-contact-death baseline: a
	# dash helps you slip THROUGH a gap, not stand inside a zombie.
	# Only PLAYING/UPGRADE can still turn into a defeat; in RESULT or
	# TRANSITION the check is skipped instead of queuing a stale outcome.
	if not can_enter_flow(Flow.RESULT):
		return
	for enemy in enemies.get_children():
		if enemy.has_method("is_touching_player") and enemy.is_touching_player():
			_on_player_touched()
			return


func _on_enemy_defeated() -> void:
	# Freeze the score after the outcome is decided. The enemy's is_dead
	# guard already prevents multiple bullets counting the same kill twice.
	# Kills landing in the frame an upgrade was queued still count (UPGRADE);
	# kills after a result or during a scene transition do not.
	if flow_state != Flow.PLAYING and flow_state != Flow.UPGRADE:
		return
	kill_count += 1
	_update_hud()
	_check_upgrade_threshold()


func _next_upgrade_threshold() -> int:
	# Zero means all three upgrade opportunities have been consumed.
	if upgrades_claimed >= UPGRADE_MILESTONES.size():
		return 0
	return UPGRADE_MILESTONES[upgrades_claimed]


func _check_upgrade_threshold() -> void:
	# Only PLAYING may open a milestone. Inside UPGRADE, queued milestones of
	# a burst are handled by _continue_after_milestone() after each choice.
	if flow_state != Flow.PLAYING:
		return
	var threshold := _next_upgrade_threshold()
	if threshold > 0 and kill_count >= threshold:
		# PLAYING -> UPGRADE disarms the player now and defers the opening
		# (see _enter_flow), outside the active physics callback.
		_set_flow(Flow.UPGRADE)


func _open_upgrade() -> void:
	# A contact defeat may have been decided after this call was queued.
	# Never let a stale upgrade modal obscure the accepted result.
	if flow_state != Flow.UPGRADE:
		return
	Input.set_custom_mouse_cursor(null)
	get_tree().paused = true
	# GameAudio processes Always, so this jingle plays although the tree is
	# paused. It plays once per opening, not on every menu redraw. The arena
	# music keeps looping under the modal but is ducked so the jingle and
	# menu blips stand out; it is restored when play resumes below.
	GameAudio.set_music_ducked(true)
	GameAudio.play_sfx(&"upgrade_unlock")
	_present_upgrade()


func _present_upgrade() -> void:
	# Draw an offer only if none is stored for this milestone yet. Every
	# later call (a rejected choice, a redraw) shows the SAME stored IDs.
	if current_offer.is_empty():
		current_offer = player.upgrades.generate_offers(upgrade_rng, OFFER_SIZE)
		offers_generated += 1
	if current_offer.is_empty():
		# Unreachable with the shipped data (uncapped Mastery always has an
		# effect), but a broken pool must never soft-lock a paused run:
		# consume the milestone without a choice and continue.
		push_warning("No eligible upgrade for this milestone; skipping it.")
		upgrades_claimed += 1
		_continue_after_milestone()
		return
	upgrade_menu.present(player, current_offer, _next_upgrade_threshold())


func _on_upgrade_chosen(upgrade_id: StringName) -> void:
	# A choice is only meaningful while a milestone is being resolved; a late
	# emission after resuming (or after a result) is ignored.
	if flow_state != Flow.UPGRADE:
		return
	# Gameplay-side validation of the STABLE ID: it must belong to the stored
	# offer (a stale or crafted ID from another menu state is rejected), and
	# Player/UpgradeState re-check pool, cap, prerequisites and effect.
	if not current_offer.has(upgrade_id) or not player.apply_upgrade(upgrade_id):
		# Invalid/capped input cannot consume a milestone, reroll the cards or
		# lock the menu: re-present exactly the same stored offer.
		rejected_choices += 1
		upgrade_menu.present(player, current_offer, _next_upgrade_threshold())
		return
	current_offer.clear()
	upgrades_claimed += 1
	# Confirm only accepted choices; a rejected/capped click stays silent.
	GameAudio.play_sfx(&"upgrade_choose")
	_update_hud()
	_continue_after_milestone()


func _continue_after_milestone() -> void:
	var next_threshold := _next_upgrade_threshold()
	if next_threshold > 0 and kill_count >= next_threshold:
		# A burst may cross multiple milestones. Present the next one while
		# still paused, without briefly allowing gameplay between choices.
		# current_offer is empty here, so a NEW offer is drawn from the
		# ranks that include the choice just made.
		_present_upgrade()
		return
	# UPGRADE -> PLAYING hides the modal, re-arms the player, restores the
	# crosshair, un-ducks the music and unpauses (see _enter_flow).
	_set_flow(Flow.PLAYING)


func _finish_run(victory: bool) -> void:
	# Several enemies can touch the player during the same physics step.
	# Only the FIRST accepted outcome enters RESULT; every later request
	# (another contact, a timeout in the same frame, a stale protection
	# check) is rejected by the state machine and cannot overwrite it.
	if not can_enter_flow(Flow.RESULT):
		return
	_result_victory = victory
	_set_flow(Flow.RESULT)


func _show_result(victory: bool) -> void:
	# Deferred from _enter_flow(RESULT); RESULT is terminal, so this runs
	# exactly once per run.
	if flow_state != Flow.RESULT:
		return
	# Stop the spawn schedule explicitly before pausing the scene tree.
	spawn_timer.stop()
	# Menu interaction uses the normal arrow, not the aiming crosshair.
	Input.set_custom_mouse_cursor(null)
	# Reuse the existing modal for defeat and victory. It formats the
	# final statistics and focuses Restart after becoming visible.
	game_over.show_result(victory, elapsed_time, kill_count)
	# One result stinger per run (RESULT is entered once, so this method
	# runs once). The arena loop yields to it: stop_music() clears the wanted
	# cue (so even a late background render cannot restart it here) and
	# fades the loop out in 0.3 s while the stinger rings.
	GameAudio.stop_music(0.3)
	GameAudio.play_sfx(&"victory" if victory else &"defeat")
	if not victory:
		# Defeat only: the game-over loop takes over as the stinger's last
		# note rings out, fading in slowly so the two overlap gracefully.
		# The request is tied to the current music generation: Restart or
		# Back to Title before it fires (their play_music calls) cancels it,
		# and a late background render is never started for an old screen.
		GameAudio.play_music_after(DEFEAT_MUSIC_CUE, DEFEAT_MUSIC_DELAY, DEFEAT_MUSIC_FADE_IN)

	# The arena, player, enemies and bullets inherit pausable processing.
	# GameOver is configured as Always in game_over.tscn, so its buttons
	# remain interactive even though the gameplay beneath it is frozen.
	get_tree().paused = true


func _exit_tree() -> void:
	# Scene changes must not leave the gameplay cursor in the title menu.
	# Mouse cursor settings belong to Input and outlive individual scenes.
	Input.set_custom_mouse_cursor(null)
