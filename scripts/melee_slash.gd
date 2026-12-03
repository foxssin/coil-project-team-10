extends MeshInstance3D

# A purely visual ring sector. Damage is resolved once by arena.gd, not by
# the animation, so frame rate and overlapping triangles cannot add hits.
# Creating this effect under Effects also makes it pause with the arena.
# A Whirlwind swing passes arc = 360 and whirlwind = true: the same code
# draws a full ring in a paler, sand-white color so it reads as special.
# Package 11: a brighter RIM marks the exact reach (the scythe blade's
# path). Reach and arc are the very values of the hit test (MeleeArc), so
# what the player sees is what the swing can hit.
const RIM_FRACTION := 0.93

var reach_drawn: float = 0.0
var arc_drawn: float = 0.0


func configure(origin: Vector3, direction: Vector3, reach: float, arc: float, whirlwind: bool = false) -> void:
	global_position = origin
	reach_drawn = reach
	arc_drawn = arc
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.albedo_color = Color(1.0, 0.95, 0.75, 0.7) if whirlwind else Color(1.0, 0.85, 0.35, 0.65)
	var rim := StandardMaterial3D.new()
	rim.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rim.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rim.cull_mode = BaseMaterial3D.CULL_DISABLED
	rim.albedo_color = Color(1.0, 1.0, 0.92, 0.9)
	var geometry := ImmediateMesh.new()
	# Build two triangles per angular segment. The inner empty space keeps
	# the character visible while the outer edge shows the exact reach.
	# A full ring needs more segments to stay round.
	var segments := 48 if whirlwind else 24
	_add_band(geometry, material, direction, reach, arc, 0.3, RIM_FRACTION, segments)
	_add_band(geometry, rim, direction, reach, arc, RIM_FRACTION, 1.0, segments)
	mesh = geometry
	# Fade without changing the gameplay hit area. Node-bound tweens stop
	# when the run pauses and are cleaned up with this short-lived effect.
	var tween := create_tween()
	tween.set_parallel(true)
	tween.tween_property(material, "albedo_color:a", 0.0, 0.26 if whirlwind else 0.2)
	tween.tween_property(rim, "albedo_color:a", 0.0, 0.26 if whirlwind else 0.2)
	tween.chain().tween_callback(queue_free)


static func _add_band(geometry: ImmediateMesh, material: Material, direction: Vector3, reach: float,
		arc: float, inner_fraction: float, outer_fraction: float, segments: int) -> void:
	geometry.surface_begin(Mesh.PRIMITIVE_TRIANGLES, material)
	for index in range(segments):
		var a := deg_to_rad(-arc * 0.5 + arc * float(index) / segments)
		var b := deg_to_rad(-arc * 0.5 + arc * float(index + 1) / segments)
		var outer_a := direction.rotated(Vector3.UP, a) * reach * outer_fraction
		var outer_b := direction.rotated(Vector3.UP, b) * reach * outer_fraction
		var inner_a := direction.rotated(Vector3.UP, a) * reach * inner_fraction
		var inner_b := direction.rotated(Vector3.UP, b) * reach * inner_fraction
		for vertex in [inner_a, outer_a, outer_b, inner_a, outer_b, inner_b]:
			geometry.surface_add_vertex(vertex)
	geometry.surface_end()
