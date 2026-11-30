extends CharacterBody3D

# The arena creates the projectile so bullets are not children of the
# moving player. Signals pass the firing position and direction to it.
# The direction is a normalized world-space vector on the X/Z plane.
# This script requests a shot; arena.gd chooses which scene to instantiate.
signal shot_requested(origin: Vector3, direction: Vector3, damage: int)

# Card IDs correspond to these choices. Ranks live on this Player instance
# instead of RunSession, so restarting the arena resets the entire weapon.
enum Upgrade { FIRE_RATE, MULTISHOT, DAMAGE }
const MAX_UPGRADE_RANK := 3

# Movement speed in Godot units per second.
# @export lets us tune this value in the Inspector on the Player scene.
@export var movement_speed: float = 8.0

# Holding the left mouse button fires repeatedly at this interval.
# The value is in seconds: 0.2 allows approximately five shots per second.
@export var shot_interval: float = 0.2

# Each multishot rank adds two shots, keeping a central aiming projectile.
# Damage and fan spacing are base values editable in the Inspector.
@export var base_damage: int = 1
@export var fan_spacing_degrees: float = 12.0
var fire_rate_rank: int = 0
var multishot_rank: int = 0
var damage_rank: int = 0

# Remaining wait before the next shot. Starting at zero allows an
# immediate first shot, with no initial delay when a run begins.
var shot_cooldown := 0.0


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

	# Read shooting after movement so every shot uses the latest position.
	# The cooldown limits the firing rate independently of the frame rate.
	# maxf() clamps the countdown at zero, and is_action_pressed() stays
	# true while held. The shoot action is mapped to the left mouse button
	# in project.godot, keeping the binding separate from this behavior.
	shot_cooldown = maxf(0.0, shot_cooldown - delta)
	if Input.is_action_pressed("shoot") and shot_cooldown <= 0.0:
		_try_shoot()


func _try_shoot() -> void:
	# Mouse position is measured in viewport pixels. The helper projects
	# it onto the arena plane and returns a world-space firing direction.
	var direction := _get_aim_direction(get_viewport().get_mouse_position())
	# A zero direction means there was no valid target. In particular,
	# clicking at the player's exact projected center must not create
	# a stationary projectile or consume the firing cooldown.
	if direction == Vector3.ZERO:
		return
	# The player scene's capsule is 1.8 units tall, centered 0.9 units
	# above its root. Fire from that center height toward the target.
	# Center a symmetric fan around the mouse direction. With three shots,
	# offsets are -12/0/+12 degrees. World-Y rotation keeps bullets level.
	var count := get_projectile_count()
	for index in range(count):
		var offset := float(index) - float(count - 1) * 0.5
		var angle := deg_to_rad(clampf(fan_spacing_degrees, 0.0, 20.0) * offset)
		shot_requested.emit(global_position + Vector3.UP * 0.9, direction.rotated(Vector3.UP, angle), get_damage())
	# Keep a small positive interval even if an Inspector value is zero
	# or negative. This avoids treating an invalid interval as intentional.
	shot_cooldown = get_shot_interval()


func get_shot_interval() -> float:
	# A rank shortens the interval by 20%. The absolute floor protects
	# performance even if the Inspector base value is unusually small.
	return maxf(0.08, shot_interval * pow(0.8, fire_rate_rank))


func get_projectile_count() -> int:
	return mini(7, 1 + multishot_rank * 2)


func get_damage() -> int:
	return maxi(1, base_damage) + damage_rank


func get_weapon_level() -> int:
	# Each accepted card raises the weapon level once, regardless of type.
	return 1 + fire_rate_rank + multishot_rank + damage_rank


func get_upgrade_rank(upgrade: int) -> int:
	match upgrade:
		Upgrade.FIRE_RATE: return fire_rate_rank
		Upgrade.MULTISHOT: return multishot_rank
		Upgrade.DAMAGE: return damage_rank
	return MAX_UPGRADE_RANK


func apply_upgrade(upgrade: int) -> bool:
	# Validate again even though capped cards are disabled. The arena must
	# consume a threshold only when a rank actually changed successfully.
	if get_upgrade_rank(upgrade) >= MAX_UPGRADE_RANK:
		return false
	match upgrade:
		Upgrade.FIRE_RATE: fire_rate_rank += 1
		Upgrade.MULTISHOT: multishot_rank += 1
		Upgrade.DAMAGE: damage_rank += 1
		_: return false
	return true


func _get_aim_direction(mouse_position: Vector2) -> Vector3:
	# Use the active camera registered with the viewport. The reusable
	# Player scene itself does not require a camera child; arena.tscn
	# supplies it. Return a safe value if used without an active camera.
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return Vector3.ZERO

	# Convert the mouse's 2D position into a ray through the 3D world.
	# Intersect it with a horizontal plane at the capsule's center height.
	# Enemies have the same height, so aiming at their center lines up
	# with the projectile even though the camera views the arena at an angle.
	var origin := global_position + Vector3.UP * 0.9
	var aim_plane := Plane(Vector3.UP, origin.y)
	# project_ray_origin() and project_ray_normal() work with the arena's
	# orthographic camera as well as a perspective camera. Intersecting
	# this ray with the plane compensates for the tilted camera view.
	var target = aim_plane.intersects_ray(
		camera.project_ray_origin(mouse_position),
		camera.project_ray_normal(mouse_position)
	)
	# Plane.intersects_ray() can return null for a parallel ray or an
	# intersection behind its origin. The caller treats this as no shot.
	if target == null:
		return Vector3.ZERO
	# Subtract the source from the target to obtain the aiming vector.
	# Explicitly clear Y so projectiles remain horizontal, then reject
	# an almost-zero vector before normalizing it to unit length.
	var direction: Vector3 = target - origin
	direction.y = 0.0
	if direction.length_squared() < 0.001:
		return Vector3.ZERO
	return direction.normalized()
