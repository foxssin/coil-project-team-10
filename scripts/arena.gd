extends Node3D

# This node coordinates a single run: spawning, projectiles and Game Over.
# Individual enemies and bullets handle their own movement and collisions.
# preload() loads these resources when the script loads. instantiate()
# creates a separate node hierarchy from a PackedScene whenever needed.
const ENEMY_SCENE := preload("res://scenes/enemy.tscn")
const BULLET_SCENE := preload("res://scenes/bullet.tscn")
const UPGRADE_MILESTONES := [20, 50, 90]
const MELEE_SLASH := preload("res://scripts/melee_slash.gd")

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

# Track how many thresholds were consumed, not just the latest kill count.
# Several kills in one physics step may cross a threshold together; the
# pending flag prevents scheduling duplicate modals before pause applies.
var upgrades_claimed: int = 0
var upgrade_pending := false
var spawn_rng := RandomNumberGenerator.new()

# RunSession persists mode and character choices. Store statistics here so a
# reloaded Arena begins with zero elapsed time, zero kills and level 1.
# Cache the mode at startup so the current run cannot change modes later.
var is_survival := false
var elapsed_time: float = 0.0
var kill_count: int = 0
var difficulty_level: int = 1

# Guard against duplicate Game Over requests or late spawning signals.
# Reloading the arena creates a new instance with this reset to false.
var run_finished := false

# Manual pause is separate from upgrade_pending and run_finished: only the
# manual menu may resume its own pause. Escape cannot skip a required choice
# or revive a finished run. Arena keeps its normal pausable process mode.
var manually_paused := false

# A single global schedule replaces four per-side schedules. Base 1.0s
# and minimum 0.1875s preserve the old total rates (4.0/4 and 0.75/4).
# Remember the last marker to avoid consecutive spawns at the same point.
var last_spawn_index: int = -1


func _ready() -> void:
	# Player._ready() has already applied the persistent character choice.
	# Statistics and ranks remain local and are reset by scene reload.
	spawn_rng.randomize()
	upgrade_menu.upgrade_chosen.connect(_on_upgrade_chosen)
	pause_menu.toggle_requested.connect(_toggle_pause)
	pause_menu.restart_requested.connect(_change_paused_scene.bind(true))
	pause_menu.title_requested.connect(_change_paused_scene.bind(false))
	is_survival = RunSession.selected_mode == RunSession.Mode.SURVIVAL
	_update_hud()
	Input.set_custom_mouse_cursor(CROSSHAIR, Input.CURSOR_ARROW, Vector2(16, 16))
	player.shot_requested.connect(_spawn_bullet)
	player.melee_requested.connect(_perform_melee)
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


func _toggle_pause() -> void:
	# This method is called by the Always-processing overlay, even when the
	# arena itself cannot receive input. A queued upgrade/result has priority.
	if run_finished or upgrade_pending:
		return
	manually_paused = not manually_paused
	player.combat_enabled = not manually_paused
	if manually_paused:
		Input.set_custom_mouse_cursor(null)
		get_tree().paused = true
		GameAudio.stop_gameplay_sfx()
		GameAudio.set_music_ducked(true)
		GameAudio.play_sfx(&"ui_select")
		pause_menu.present()
	else:
		pause_menu.hide()
		GameAudio.play_sfx(&"ui_back")
		GameAudio.set_music_ducked(false)
		Input.set_custom_mouse_cursor(CROSSHAIR, Input.CURSOR_ARROW, Vector2(16, 16))
		get_tree().paused = false


func _change_paused_scene(restart: bool) -> void:
	if not manually_paused or run_finished or pause_menu.busy:
		return
	pause_menu.set_busy(true)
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
		get_tree().paused = true
		pause_menu.present()
		push_error("Could not leave pause menu. Error: %s" % error)
		return
	# Restart requests the same music cue. Stop the old instance first so
	# GameAudio's idempotent play_music() starts the new run from bar one.
	GameAudio.stop_music(0.0)
	GameAudio.set_music_ducked(false)


func _process(delta: float) -> void:
	# delta is elapsed frame time in seconds. Pausing the tree stops this
	# callback, so only active gameplay counts. The guard also freezes
	# results immediately while the deferred modal-opening call is pending.
	if run_finished or upgrade_pending:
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


func _get_spawn_interval() -> float:
	# Level 1 uses power 0 and therefore the original spawn interval.
	# Guard exported values: a multiplier above 1 would reduce difficulty,
	# and a nonpositive interval is invalid for Timer.start().
	var multiplier := clampf(spawn_interval_multiplier, 0.1, 1.0)
	var scaled := maxf(0.1, spawn_interval) * pow(multiplier, difficulty_level - 1)
	return maxf(maxf(0.1, minimum_spawn_interval), scaled)


func _spawn_enemy() -> void:
	if run_finished:
		return
	if upgrade_pending:
		# Preserve a pending timeout during deferred upgrade opening.
		spawn_timer.start(0.1)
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


func _spawn_bullet(origin: Vector3, direction: Vector3, damage: int = 1, lifetime: float = 2.0) -> void:
	if run_finished or upgrade_pending:
		return
	# Shotgun pellets use the existing cyan visuals and collision sweep,
	# but expire quickly to limit their range. Each pellet can damage one
	# enemy; different pellets may legitimately hit the same Tank.
	var bullet := BULLET_SCENE.instantiate()
	bullet.direction = direction
	bullet.damage = damage
	bullet.lifetime = lifetime
	bullets.add_child(bullet)
	bullet.global_position = origin


func _perform_melee(origin: Vector3, direction: Vector3, damage: int, reach: float, arc: float, push: float) -> void:
	if run_finished or upgrade_pending:
		return
	# Use one angular/distance test per living enemy, once per swing.
	# Animation is visual only, so lingering in the slash never adds hits.
	var slash := MELEE_SLASH.new()
	effects.add_child(slash)
	slash.configure(origin, direction, reach, arc)
	var minimum_dot := cos(deg_to_rad(arc * 0.5))
	for enemy in enemies.get_children():
		if enemy.is_dead or absf(enemy.global_position.y - player.global_position.y) > 1.0:
			continue
		var offset: Vector3 = enemy.global_position - player.global_position
		offset.y = 0.0
		if offset.length_squared() > reach * reach:
			continue
		var away := offset.normalized()
		if offset.length_squared() > 0.001 and direction.dot(away) < minimum_dot:
			continue
		enemy.take_hit(damage)
		# Surviving targets retreat briefly; dead targets keep their squash.
		# Continue the whole swing even if one kill queues an upgrade menu.
		if not enemy.is_dead:
			enemy.apply_knockback(away, push)


func _on_player_touched() -> void:
	# Enemy contact ends either mode in defeat.
	_finish_run(false)


func _on_enemy_defeated() -> void:
	# Freeze the score after the outcome is decided. The enemy's is_dead
	# guard already prevents multiple bullets counting the same kill twice.
	if run_finished:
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
	if run_finished or upgrade_pending:
		return
	var threshold := _next_upgrade_threshold()
	if threshold > 0 and kill_count >= threshold:
		# Set the guard now; pause/open outside the active physics callback.
		# Disarm the player too: until the deferred pause applies, a shot in
		# this frame would be rejected here but could still play its sound.
		upgrade_pending = true
		player.combat_enabled = false
		_open_upgrade.call_deferred()


func _open_upgrade() -> void:
	# A contact defeat may have been decided after this call was queued.
	# Never let a stale upgrade modal obscure the accepted result.
	if run_finished or not upgrade_pending:
		return
	Input.set_custom_mouse_cursor(null)
	get_tree().paused = true
	# GameAudio processes Always, so this jingle plays although the tree is
	# paused. It plays once per opening, not on every menu redraw. The arena
	# music keeps looping under the modal but is ducked so the jingle and
	# menu blips stand out; it is restored when play resumes below.
	GameAudio.set_music_ducked(true)
	GameAudio.play_sfx(&"upgrade_unlock")
	upgrade_menu.present(player, _next_upgrade_threshold())


func _on_upgrade_chosen(upgrade: int) -> void:
	if run_finished or not upgrade_pending:
		return
	if not player.apply_upgrade(upgrade):
		# Invalid/capped input cannot consume a milestone or lock the menu.
		upgrade_menu.present(player, _next_upgrade_threshold())
		return
	upgrades_claimed += 1
	# Confirm only accepted choices; a rejected/capped click stays silent.
	GameAudio.play_sfx(&"upgrade_choose")
	_update_hud()
	var next_threshold := _next_upgrade_threshold()
	if next_threshold > 0 and kill_count >= next_threshold:
		# A burst may cross multiple milestones. Present the next one while
		# still paused, without briefly allowing gameplay between choices.
		upgrade_menu.present(player, next_threshold)
		return
	upgrade_menu.hide()
	upgrade_pending = false
	player.combat_enabled = true
	Input.set_custom_mouse_cursor(CROSSHAIR, Input.CURSOR_ARROW, Vector2(16, 16))
	# Bring the music back to full level as the fight resumes.
	GameAudio.set_music_ducked(false)
	get_tree().paused = false


func _finish_run(victory: bool) -> void:
	# Several enemies can touch the player during the same physics step.
	# Mark the run immediately, then open the UI outside the physics query.
	if run_finished:
		return
	run_finished = true
	upgrade_pending = false
	# Permanently disarm this run's player: no more shots, and a pending
	# shotgun pump is frozen so it can never sound over the result screen.
	player.combat_enabled = false
	upgrade_menu.hide()
	# call_deferred() schedules the method outside the active physics
	# callback, rather than changing the paused state inside an area query.
	# Contact and timeout may occur very close together. Only the first
	# accepted outcome wins; a late signal cannot overwrite that result.
	_show_result.call_deferred(victory)


func _show_result(victory: bool) -> void:
	# Stop the spawn schedule explicitly before pausing the scene tree.
	spawn_timer.stop()
	# Menu interaction uses the normal arrow, not the aiming crosshair.
	Input.set_custom_mouse_cursor(null)
	# Reuse the existing modal for defeat and victory. It formats the
	# final statistics and focuses Restart after becoming visible.
	game_over.show_result(victory, elapsed_time, kill_count)
	# One result stinger per run (the run_finished guard ensures this method
	# runs once). The arena loop yields to it: stop_music() clears the wanted
	# cue (so even a late background render cannot restart it here) and
	# fades the loop out in 0.3 s while the stinger rings.
	GameAudio.stop_music(0.3)
	GameAudio.play_sfx(&"victory" if victory else &"defeat")

	# The arena, player, enemies and bullets inherit pausable processing.
	# GameOver is configured as Always in game_over.tscn, so its buttons
	# remain interactive even though the gameplay beneath it is frozen.
	get_tree().paused = true


func _exit_tree() -> void:
	# Scene changes must not leave the gameplay cursor in the title menu.
	# Mouse cursor settings belong to Input and outlive individual scenes.
	Input.set_custom_mouse_cursor(null)
