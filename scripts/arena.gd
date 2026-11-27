extends Node3D

# This node coordinates a single run: spawning, projectiles and Game Over.
# Individual enemies and bullets handle their own movement and collisions.
# preload() loads these resources when the script loads. instantiate()
# creates a separate node hierarchy from a PackedScene whenever needed.
const ENEMY_SCENE := preload("res://scenes/enemy.tscn")
const BULLET_SCENE := preload("res://scenes/bullet.tscn")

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

# Guard against duplicate Game Over requests or late spawning signals.
# Reloading the arena creates a new instance with this reset to false.
var run_finished := false

# Keep the timers in the same order as the SpawnPoints children:
# west = 0, north = 1, east = 2, south = 3. The side index links them.
var spawn_timers: Array[Timer] = []


func _ready() -> void:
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


func _spawn_enemy(side: int) -> void:
	# Ignore any timeout delivered after the run has already ended.
	if run_finished:
		return

	# Restart this side even when the population cap has been reached.
	# The cap avoids unbounded growth if a player survives for a long time.
	spawn_timers[side].start(maxf(0.1, spawn_interval))
	if enemies.get_child_count() >= max_enemies:
		return

	# Assign the target and connect the contact signal before add_child().
	# Adding the enemy to an active scene runs its _ready() method.
	# Set global_position afterward, once the enemy is inside the tree.
	var enemy := ENEMY_SCENE.instantiate()
	enemy.player = player
	enemy.player_touched.connect(_on_player_touched)
	enemies.add_child(enemy)
	enemy.global_position = _get_spawn_position(side)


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


func _spawn_bullet(origin: Vector3, direction: Vector3) -> void:
	# A shot signal must not create new projectiles after Game Over.
	if run_finished:
		return
	# direction was normalized by the player. Parenting to Bullets keeps
	# the shot independent of later player movement or camera movement.
	var bullet := BULLET_SCENE.instantiate()
	bullet.direction = direction
	bullets.add_child(bullet)
	bullet.global_position = origin


func _on_player_touched() -> void:
	# Several enemies can touch the player during the same physics step.
	# Mark the run immediately, then open the UI outside the physics query.
	if run_finished:
		return
	run_finished = true
	# call_deferred() schedules the method outside the active physics
	# callback, rather than changing the paused state inside an area query.
	_show_game_over.call_deferred()


func _show_game_over() -> void:
	# Stop the spawn schedule explicitly before pausing the scene tree.
	for timer in spawn_timers:
		timer.stop()
	# Menu interaction uses the normal arrow, not the aiming crosshair.
	Input.set_custom_mouse_cursor(null)
	game_over.show()

	# The arena, player, enemies and bullets inherit pausable processing.
	# GameOver is configured as Always in game_over.tscn, so its buttons
	# remain interactive even though the gameplay beneath it is frozen.
	get_tree().paused = true
	# Give keyboard users an immediate action without requiring a click.
	game_over.get_node("CenterContainer/PanelContainer/MarginContainer/VBoxContainer/RestartButton").grab_focus()


func _exit_tree() -> void:
	# Scene changes must not leave the gameplay cursor in the title menu.
	# Mouse cursor settings belong to Input and outlive individual scenes.
	Input.set_custom_mouse_cursor(null)
