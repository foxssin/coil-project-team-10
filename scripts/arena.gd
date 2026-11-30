extends Node3D

# This node coordinates a single run: spawning, projectiles and Game Over.
# Individual enemies and bullets handle their own movement and collisions.
# preload() loads these resources when the script loads. instantiate()
# creates a separate node hierarchy from a PackedScene whenever needed.
const ENEMY_SCENE := preload("res://scenes/enemy.tscn")
const BULLET_SCENE := preload("res://scenes/bullet.tscn")

# Reuse the enemy script's named enum instead of repeating numeric IDs.
const ENEMY_TYPES := preload("res://scripts/enemy.gd")
const UPGRADE_MILESTONES := [20, 50, 90]

# The crosshair texture is 32 by 32 pixels. Its center will be used as
# the cursor hotspot, which is the exact point reported as mouse position.
const CROSSHAIR := preload("res://assets/ui/crosshair.svg")

# Seconds between later arrivals from the same side. Each side has its
# own timer, so changing this value affects four independent streams.
# @export exposes these tuning values in the Arena node's Inspector.
@export var spawn_interval: float = 4.0

# Delay before the first enemy arrives from the first side (west).
@export var initial_spawn_delay: float = 1.0

# Additional first-spawn delay for each following side. With defaults,
# west/north/east/south start after 1/2/3/4 seconds respectively.
@export var side_spawn_offset: float = 1.0

# Limit the total number of live enemy nodes across all four sides.
# Spawning resumes when enemies die or are removed for being far away.
@export var max_enemies: int = 80

# Survival ends after this many active gameplay seconds. Inspector access
# allows shorter test runs without editing code. The menu advertises the
# default five minutes, so keep 300 for normal builds.
@export var survival_duration: float = 300.0

# Increase difficulty every 30 seconds. Each new level multiplies the
# base interval by 0.85: 4.0 -> 3.4 -> 2.89 seconds. Clamp interval and
# level so Endless mode cannot create an unbounded spawn rate.
# This changes arrival frequency; the existing enemy speed stays intact.
@export var difficulty_step_seconds: float = 30.0
@export var spawn_interval_multiplier: float = 0.85
@export var minimum_spawn_interval: float = 0.75
@export var max_difficulty_level: int = 12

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

# Track how many thresholds were consumed, not just the latest kill count.
# Several kills in one physics step may cross a threshold together; the
# pending flag prevents scheduling duplicate modals before pause applies.
var upgrades_claimed: int = 0
var upgrade_pending := false
var spawn_rng := RandomNumberGenerator.new()

# RunSession persists only the mode choice. Store statistics here so a
# reloaded Arena begins with zero elapsed time, zero kills and level 1.
# Cache the mode at startup so the current run cannot change modes later.
var is_survival := false
var elapsed_time: float = 0.0
var kill_count: int = 0
var difficulty_level: int = 1

# Guard against duplicate Game Over requests or late spawning signals.
# Reloading the arena creates a new instance with this reset to false.
var run_finished := false

# Keep the timers in the same order as the SpawnPoints children:
# west = 0, north = 1, east = 2, south = 3. The side index links them.
var spawn_timers: Array[Timer] = []


func _ready() -> void:
	spawn_rng.randomize()
	upgrade_menu.upgrade_chosen.connect(_on_upgrade_chosen)
	# Initialize the HUD before the first frame: Survival starts at 05:00,
	# while Endless starts at 00:00. Autoloads exist before normal scenes.
	is_survival = RunSession.selected_mode == RunSession.Mode.SURVIVAL
	_update_hud()
	# Replace the normal arrow with a crosshair during gameplay. The
	# (16, 16) hotspot puts the actual aiming point at the texture's center.
	Input.set_custom_mouse_cursor(CROSSHAIR, Input.CURSOR_ARROW, Vector2(16, 16))

	# The player calculates where to shoot and emits a signal. The arena
	# receives its origin/direction and owns the projectile it creates.
	player.shot_requested.connect(_spawn_bullet)

	# Create one timer per marker. one_shot stops each timer on timeout;
	# _spawn_enemy() manually restarts it with the regular spawn interval.
	# This allows the first delay to differ from all subsequent delays.
	for index in range(spawn_points.get_child_count()):
		var timer := Timer.new()
		timer.one_shot = true
		add_child(timer)
		# bind(index) appends this side's index to the signal callback.
		# timeout itself has no arguments, so the callback receives only index.
		timer.timeout.connect(_spawn_enemy.bind(index))
		spawn_timers.append(timer)
		# Clamp the delay above zero so an invalid Inspector value cannot
		# accidentally use Timer.start()'s default interval behavior.
		timer.start(maxf(0.1, initial_spawn_delay + index * side_spawn_offset))


func _process(delta: float) -> void:
	# delta is elapsed frame time in seconds. Pausing the tree stops this
	# callback, so only active gameplay counts. The guard also freezes
	# results immediately while the deferred modal-opening call is pending.
	if run_finished or upgrade_pending:
		return
	elapsed_time += delta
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


func _get_spawn_interval() -> float:
	# Level 1 uses power 0 and therefore the original spawn interval.
	# Guard exported values: a multiplier above 1 would reduce difficulty,
	# and a nonpositive interval is invalid for Timer.start().
	var multiplier := clampf(spawn_interval_multiplier, 0.1, 1.0)
	var scaled := maxf(0.1, spawn_interval) * pow(multiplier, difficulty_level - 1)
	return maxf(maxf(0.1, minimum_spawn_interval), scaled)


func _spawn_enemy(side: int) -> void:
	# Ignore any timeout delivered after the run has already ended.
	if run_finished:
		return
	if upgrade_pending:
		# A timeout can arrive during the short deferred-opening window.
		# Keep this side scheduled rather than permanently losing its timer.
		spawn_timers[side].start(0.1)
		return

	# Restart this side even when the population cap has been reached.
	# The cap avoids unbounded growth if a player survives for a long time.
	# Use the latest difficulty for this side's next arrival. Do not reset
	# all timers at a level boundary: that would remove their stagger.
	spawn_timers[side].start(_get_spawn_interval())
	if enemies.get_child_count() >= max_enemies:
		return

	# Assign the target and connect the contact signal before add_child().
	# Adding the enemy to an active scene runs its _ready() method.
	# Set global_position afterward, once the enemy is inside the tree.
	var enemy := ENEMY_SCENE.instantiate()
	enemy.kind = _choose_enemy_kind(spawn_rng.randf())
	enemy.player = player
	enemy.player_touched.connect(_on_player_touched)
	# take_hit() emits defeated once; distance-based despawning does not.
	# Only actual kills should increase the run's score.
	enemy.defeated.connect(_on_enemy_defeated)
	enemies.add_child(enemy)
	enemy.global_position = _get_spawn_position(side)


func _choose_enemy_kind(roll: float) -> int:
	# Mix variants using active run time, which freezes during upgrades.
	# Walkers remain present in every stage. Before 60s: only Walkers.
	# 60-120s: 30% Runners. After 120s: 20% Tanks, 35% Runners, 45% Walkers.
	if elapsed_time >= 120.0:
		if roll < 0.2:
			return ENEMY_TYPES.Kind.TANK
		if roll < 0.55:
			return ENEMY_TYPES.Kind.RUNNER
	elif elapsed_time >= 60.0 and roll < 0.3:
		return ENEMY_TYPES.Kind.RUNNER
	return ENEMY_TYPES.Kind.WALKER


func _get_spawn_position(side: int) -> Vector3:
	# Preserve the four original placeholder offsets, but center them on
	# the moving player so enemies keep arriving from all four directions.
	# marker.position is treated as an offset, not a fixed world location.
	# This assumes SpawnPoints remains unrotated and unscaled, as authored.
	var marker := spawn_points.get_child(side) as Marker3D
	var spawn_position := player.global_position + marker.position
	spawn_position.y = player.global_position.y

	# A wide window can expose a position that was off-screen at 16:9.
	# If necessary, push that spawn beyond the corresponding screen edge.
	# unproject_position() converts a world point into viewport pixels.
	# Add 0.9 because the capsule center is above its ground-level root.
	var screen_position := camera.unproject_position(spawn_position + Vector3.UP * 0.9)
	var screen_size := get_viewport().get_visible_rect().size

	# Include a 64-pixel margin around the viewport in the unsafe area.
	# This prevents a capsule from appearing partially at a screen edge.
	var safe_rect := Rect2(Vector2(-64, -64), screen_size + Vector2(128, 128))
	if safe_rect.has_point(screen_position):
		# Change only the coordinate corresponding to this spawn side.
		# The other coordinate retains the marker's projected position.
		match side:
			0: screen_position.x = -80.0
			1: screen_position.y = -80.0
			2: screen_position.x = screen_size.x + 80.0
			3: screen_position.y = screen_size.y + 80.0

		# Convert that adjusted screen position back into a world position.
		# A horizontal plane at capsule-center height intersects the camera
		# ray at the place where the enemy's center should appear.
		var plane := Plane(Vector3.UP, spawn_position.y + 0.9)
		var intersection = plane.intersects_ray(
			camera.project_ray_origin(screen_position),
			camera.project_ray_normal(screen_position)
		)
		# No intersection is possible for a parallel ray or a hit behind
		# the ray origin. In that case keep the original marker-based value.
		if intersection != null:
			# Convert capsule-center height back to the enemy root position.
			spawn_position = intersection - Vector3.UP * 0.9
	return spawn_position


func _spawn_bullet(origin: Vector3, direction: Vector3, damage: int = 1) -> void:
	# A shot signal must not create new projectiles after Game Over.
	if run_finished or upgrade_pending:
		return
	# direction was normalized by the player. Parenting to Bullets keeps
	# the shot independent of later player movement or camera movement.
	var bullet := BULLET_SCENE.instantiate()
	bullet.direction = direction
	bullet.damage = damage
	bullets.add_child(bullet)
	bullet.global_position = origin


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
		upgrade_pending = true
		_open_upgrade.call_deferred()


func _open_upgrade() -> void:
	# A contact defeat may have been decided after this call was queued.
	# Never let a stale upgrade modal obscure the accepted result.
	if run_finished or not upgrade_pending:
		return
	Input.set_custom_mouse_cursor(null)
	get_tree().paused = true
	upgrade_menu.present(player, _next_upgrade_threshold())


func _on_upgrade_chosen(upgrade: int) -> void:
	if run_finished or not upgrade_pending:
		return
	if not player.apply_upgrade(upgrade):
		# Invalid/capped input cannot consume a milestone or lock the menu.
		upgrade_menu.present(player, _next_upgrade_threshold())
		return
	upgrades_claimed += 1
	_update_hud()
	var next_threshold := _next_upgrade_threshold()
	if next_threshold > 0 and kill_count >= next_threshold:
		# A burst may cross multiple milestones. Present the next one while
		# still paused, without briefly allowing gameplay between choices.
		upgrade_menu.present(player, next_threshold)
		return
	upgrade_menu.hide()
	upgrade_pending = false
	Input.set_custom_mouse_cursor(CROSSHAIR, Input.CURSOR_ARROW, Vector2(16, 16))
	get_tree().paused = false


func _finish_run(victory: bool) -> void:
	# Several enemies can touch the player during the same physics step.
	# Mark the run immediately, then open the UI outside the physics query.
	if run_finished:
		return
	run_finished = true
	upgrade_pending = false
	upgrade_menu.hide()
	# call_deferred() schedules the method outside the active physics
	# callback, rather than changing the paused state inside an area query.
	# Contact and timeout may occur very close together. Only the first
	# accepted outcome wins; a late signal cannot overwrite that result.
	_show_result.call_deferred(victory)


func _show_result(victory: bool) -> void:
	# Stop the spawn schedule explicitly before pausing the scene tree.
	for timer in spawn_timers:
		timer.stop()
	# Menu interaction uses the normal arrow, not the aiming crosshair.
	Input.set_custom_mouse_cursor(null)
	# Reuse the existing modal for defeat and victory. It formats the
	# final statistics and focuses Restart after becoming visible.
	game_over.show_result(victory, elapsed_time, kill_count)

	# The arena, player, enemies and bullets inherit pausable processing.
	# GameOver is configured as Always in game_over.tscn, so its buttons
	# remain interactive even though the gameplay beneath it is frozen.
	get_tree().paused = true


func _exit_tree() -> void:
	# Scene changes must not leave the gameplay cursor in the title menu.
	# Mouse cursor settings belong to Input and outlive individual scenes.
	Input.set_custom_mouse_cursor(null)
