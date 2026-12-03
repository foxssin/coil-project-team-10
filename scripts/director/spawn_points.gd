extends Node3D

# Twelve Marker3D children carry screen_side (0=top, 1=bottom, 2=left,
# 3=right) and fraction (0.25/0.5/0.75) metadata. Project viewport-edge
# positions onto the ground plane, keeping spawns off-screen at any size.
@export var screen_margin: float = 80.0
@export var jitter_fraction: float = 0.04


func update_positions(camera: Camera3D, feet_y: float) -> void:
	# Keep all markers following the camera/player for editor remote-tree
	# inspection. Their transforms are outputs; metadata defines placement.
	for index in range(get_child_count()):
		var marker := get_child(index) as Marker3D
		marker.global_position = _project_marker(marker, camera, feet_y, 0.0)


func get_spawn_position(index: int, camera: Camera3D, feet_y: float, rng: RandomNumberGenerator) -> Vector3:
	# Jitter only along the chosen edge, never toward the visible viewport.
	# Keeping fractions away from corners maintains distinct spawn lanes.
	var jitter := rng.randf_range(-absf(jitter_fraction), absf(jitter_fraction))
	return _project_marker(get_child(index) as Marker3D, camera, feet_y, jitter)


func _project_marker(marker: Marker3D, camera: Camera3D, feet_y: float, jitter: float) -> Vector3:
	var size := get_viewport().get_visible_rect().size
	var fraction := clampf(float(marker.get_meta("fraction", 0.5)) + jitter, 0.1, 0.9)
	var margin := maxf(32.0, screen_margin)
	var screen := Vector2.ZERO
	match int(marker.get_meta("screen_side", 0)):
		0: screen = Vector2(size.x * fraction, -margin)
		1: screen = Vector2(size.x * fraction, size.y + margin)
		2: screen = Vector2(-margin, size.y * fraction)
		3: screen = Vector2(size.x + margin, size.y * fraction)
	# Aim the projection at capsule-center height, then convert back to a
	# feet-level transform. This matches the camera math used for shooting.
	var plane := Plane(Vector3.UP, feet_y + 0.9)
	var intersection = plane.intersects_ray(camera.project_ray_origin(screen), camera.project_ray_normal(screen))
	if intersection == null:
		return marker.global_position
	return intersection - Vector3.UP * 0.9
