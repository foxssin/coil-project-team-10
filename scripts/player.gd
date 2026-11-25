extends CharacterBody3D

# Movement speed in Godot units per second.
# @export lets us tune this value in the Inspector on the Player scene.
@export var movement_speed: float = 8.0


func _physics_process(delta: float) -> void:
	# Read the four movement actions defined in project.godot.
	# The resulting Vector2 uses X for left/right and Y for forward/back.
	# Input.get_vector() limits the vector length to 1, which keeps
	# diagonal movement at the same maximum speed as straight movement.
	var input_direction := Input.get_vector(
		"move_left", "move_right", "move_forward", "move_back"
	)

	# The arena floor lies on the X/Z plane. Map the input's Y component
	# to world Z, where negative Z is forward. World Y is vertical and
	# is handled separately by gravity.
	velocity.x = input_direction.x * movement_speed
	velocity.z = input_direction.y * movement_speed

	# is_on_floor() reflects the floor contact recorded by the last
	# move_and_slide() call. While airborne, apply the project's gravity.
	# Multiplying by delta converts acceleration into a change in velocity
	# for this physics step.
	if not is_on_floor():
		velocity += get_gravity() * delta

	# Move using the current velocity and resolve collisions with the arena.
	# move_and_slide() handles the physics timestep internally and updates
	# contact information such as is_on_floor() for the next step.
	move_and_slide()
