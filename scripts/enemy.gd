extends CharacterBody3D

# The arena decides what happens when an enemy reaches the player or dies.
# Signals keep the enemy independent of the menu and spawning systems.
signal player_touched

# Emitted once on death. No listener is required for the enemy to work;
# a future score system can subscribe without changing bullet behavior.
signal defeated

# Enemies move more slowly than the player so they can be avoided.
# The value is measured in Godot units per second. @export exposes it
# in the Inspector on the enemy scene or an individual instance.
@export var movement_speed: float = 2.0

# Remove enemies left far behind in the scrolling arena. Otherwise an
# unreachable old crowd could eventually consume the spawner's limit.
@export var despawn_distance: float = 70.0

# The spawner assigns the current player before adding this enemy.
# Only its position is needed here, so the reference uses Node3D.
var player: Node3D

# queue_free() removes a node at the end of the frame, not immediately.
# Track death separately to reject hits or contact during that delay.
var is_dead := false

# Reference to the mesh for visual hit feedback (hit flash & squash).
@onready var mesh: MeshInstance3D = $MeshInstance3D


func _ready() -> void:
	# Only the player's physics layer is monitored by this contact area.
	# ContactArea uses collision_mask = 2 in enemy.tscn, selecting layer 2.
	# body_entered passes the detected body into _on_body_entered().
	$ContactArea.body_entered.connect(_on_body_entered)


func _physics_process(delta: float) -> void:
	# A player reference can become invalid when its node is freed.
	# Avoid reading that node or moving an enemy already marked as dead.
	if is_dead or not is_instance_valid(player):
		return

	# Follow the player's current position on the horizontal X/Z plane.
	# Recalculating each physics step lets enemies track a moving target.
	var direction := player.global_position - global_position
	# Y represents height. Removing it makes pursuit horizontal, while
	# gravity controls vertical movement independently below.
	direction.y = 0.0

	# Compare squared distances to avoid calculating a square root every
	# physics step. Distant enemies despawn silently rather than emitting
	# defeated: leaving the arena is not a kill.
	if direction.length_squared() > despawn_distance * despawn_distance:
		queue_free()
		return

	# Normalization keeps pursuit speed constant regardless of distance.
	# A zero vector remains zero if both horizontal positions coincide.
	direction = direction.normalized()
	velocity.x = direction.x * movement_speed
	velocity.z = direction.z * movement_speed

	# Apply gravity only while not grounded. delta is elapsed time in
	# seconds, converting acceleration into this step's velocity change.
	# is_on_floor() uses the result of the previous move_and_slide() call.
	if not is_on_floor():
		velocity += get_gravity() * delta
	# CharacterBody3D moves using velocity and resolves body collisions.
	# move_and_slide() applies the physics timestep internally, so velocity
	# is not multiplied by delta before assigning it.
	move_and_slide()


func take_hit() -> void:
	# One bullet defeats an enemy. The guard prevents multiple bullets
	# from counting the same enemy before queue_free() removes it.
	if is_dead:
		return
	# Set the guard before notifying other nodes. Signal listeners may
	# react immediately, while actual removal is deferred by queue_free().
	is_dead = true
	defeated.emit()
	
	# Short visual hit feedback before removal
	await _play_death_flash()
	queue_free()


func _play_death_flash() -> void:
	if not is_instance_valid(mesh):
		return
		
	# Duplicate material once, so that only the hit enemy blinks
	var mat := mesh.get_active_material(0)
	if mat:
		var flash_mat: StandardMaterial3D = mat.duplicate()
		flash_mat.emission_enabled = true
		flash_mat.emission = Color.WHITE
		flash_mat.emission_energy_multiplier = 4.0
		mesh.set_surface_override_material(0, flash_mat)
	
	# Upset (compress) it until it is short and wide/flat, while it is 
	# glowing white-hot.tet
	var tween := create_tween()
	tween.tween_property(mesh, "scale", Vector3(1.35, 0.5, 1.35), 0.08)
	await tween.finished


func _on_body_entered(body: Node3D) -> void:
	# The layer mask filters candidates; this identity check confirms
	# that the body is this run's actual player. Dead enemies cannot end
	# a run while waiting for their queued removal.
	if not is_dead and body == player:
		player_touched.emit()
