extends Node3D

# Bullets travel at a fixed speed and are removed after a short lifetime.
# This also cleans up shots that never hit an enemy.
# speed is measured in world units per second; lifetime is in seconds.
# @export makes both values editable on the Bullet scene in the Inspector.
@export var speed: float = 32.0
@export var lifetime: float = 2.0

# Capture damage at firing time: upgrading a weapon changes future shots,
# not bullets that are already travelling through the arena.
@export var damage: int = 1

# The arena assigns a normalized horizontal direction before spawning.
# Normalized means length 1: multiplying it by speed produces the same
# travel speed in every direction, including diagonal directions.
var direction := Vector3.FORWARD


func _physics_process(delta: float) -> void:
	# Count down using elapsed seconds instead of a number of frames.
	# Return immediately when expired so the bullet cannot hit afterward.
	lifetime -= delta
	if lifetime <= 0.0:
		queue_free()
		return

	# Sweep the entire movement segment instead of checking only the end.
	# A fast bullet can otherwise jump through an enemy between frames.
	# Layer 1 is the environment and layer 3 is the enemy layer (value 4).
	# The player uses layer 2 and is therefore excluded from this query.
	# The bullet is a Node3D with a visible mesh, not a physics body;
	# this ray query is what detects collisions during its movement.
	var next_position := global_position + direction * speed * delta

	# Collision masks use bit values rather than layer numbers:
	# layer 1 = 1, layer 2 = 2, layer 3 = 4. Bitwise OR combines 1 and 4
	# into a mask that detects the environment and enemies only.
	var query := PhysicsRayQueryParameters3D.create(global_position, next_position, 1 | 4)
	# Also detect a collider if the ray starts inside its shape, for example
	# when firing while very close to an enemy.
	query.hit_from_inside = true

	# Access this world's physics space and request its closest ray hit.
	# The result is an empty Dictionary if the whole movement is clear;
	# otherwise it includes the collider and the intersection position.
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	# A corpse may remain in this physics-step snapshot while flashing.
	# Exclude its RID and repeat the sweep, rather than wasting the bullet.
	# Each iteration excludes a different body, guaranteeing progress.
	var excluded: Array[RID] = []
	while not hit.is_empty():
		var collider := hit["collider"] as Node
		if collider.has_method("can_take_damage") and not collider.can_take_damage():
			excluded.append(hit["rid"])
			query.exclude = excluded
			hit = get_world_3d().direct_space_state.intersect_ray(query)
			continue
		# Enemies provide take_hit(); ordinary environment bodies do not.
		# This keeps the bullet independent of a specific enemy script type.
		if collider.has_method("take_hit"):
			collider.take_hit(damage)
		# Every impact consumes this projectile, so it cannot pierce a row
		# of enemies. A wall also stops the bullet without receiving damage.
		queue_free()
		return
	# With no collision, commit the movement calculated at the start.
	global_position = next_position
