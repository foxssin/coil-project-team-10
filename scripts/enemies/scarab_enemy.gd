extends "res://scripts/enemies/enemy.gd"

# Cistern-trial exclusive ground chaser. A bounded lateral weave changes
# approach lanes without speed bursts, invulnerability or hidden damage rules.
# Contact, fractional damage, bleed, knockback, XP and deaths remain shared.
#
# BODY (crowd optimization)
# The Scarab is spawned by the hundreds, so its nine box parts (two shell
# halves, a head and six legs) are ONE cached ArrayMesh per (radius, height)
# (SharedGeometry.merged_boxes): the exact BoxMesh data of every part, offset
# to the same positions as before, in a single MeshInstance3D named
# "ScarabBody". It uses the Scarab's private hit_material (white hit flash,
# bleed flash), turns with the movement (_after_move) and is the death-squash
# target (visual_root), exactly like the former parent node of the parts.
# One render instance and one transform update instead of nine. If the merge
# is ever unavailable the original nine-part body is built instead.
const WEAVE_RATE := 5.0
const WEAVE_STRENGTH := 1.1
var weave_time := 0.0
var scarab_body: Node3D
# True when scarab_body is the single merged MeshInstance3D (diagnostics).
var merged_body := false

func _ready() -> void:
	super()
	# Reproducible per-spawn phase prevents an entire swarm moving in lockstep.
	var rng := RandomNumberGenerator.new()
	if behavior_seed != 0:
		rng.seed = behavior_seed
	else:
		rng.randomize()
	weave_time = rng.randf_range(0.0, TAU / WEAVE_RATE)

func _behavior_velocity(delta: float, to_player: Vector3) -> Vector3:
	weave_time = fmod(weave_time + delta, TAU / WEAVE_RATE)
	var forward := to_player.normalized()
	var side := Vector3(-forward.z, 0.0, forward.x)
	return (forward + side * sin(weave_time * WEAVE_RATE) * WEAVE_STRENGTH).normalized() * movement_speed

static func body_layout(radius: float, height: float) -> Array:
	# [label, size, position] of every body box, in the original build order.
	# Low polygon shell plates and square legs read distinctly from capsules.
	var parts: Array = [
		["ShellLeft", Vector3(radius * 0.8, height * 0.65, radius * 1.65), Vector3(-radius * 0.43, height * 0.5, 0.0)],
		["ShellRight", Vector3(radius * 0.8, height * 0.65, radius * 1.65), Vector3(radius * 0.43, height * 0.5, 0.0)],
		["Head", Vector3(radius * 0.9, height * 0.4, radius * 0.6), Vector3(0.0, height * 0.4, -radius)],
	]
	for side in [-1.0, 1.0]:
		for index in range(3):
			parts.append(["Leg", Vector3(radius * 0.9, 0.12, 0.14), Vector3(side * radius, 0.16, (index - 1) * radius * 0.6)])
	return parts

func _build_body_visual(radius: float, height: float, _color: Color) -> void:
	mesh.hide()
	var layout := body_layout(radius, height)
	var boxes: Array = []
	for part in layout:
		boxes.append([part[1], part[2]])
	var merged := SharedGeometry.merged_boxes(boxes)
	if merged != null:
		var body := MeshInstance3D.new()
		body.name = "ScarabBody"
		body.mesh = merged
		body.material_override = hit_material
		body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(body)
		scarab_body = body
		merged_body = true
	else:
		# Fallback: the original parent node with nine separate parts.
		scarab_body = Node3D.new()
		scarab_body.name = "ScarabBody"
		add_child(scarab_body)
		for part in layout:
			_part(part[0], part[1], part[2])
	visual_root = scarab_body

func _part(label: String, size: Vector3, point: Vector3) -> void:
	var part := MeshInstance3D.new()
	part.name = label
	part.mesh = SharedGeometry.box(size)
	part.material_override = hit_material
	part.position = point
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	scarab_body.add_child(part)

func _after_move(_delta: float) -> void:
	if scarab_body != null and velocity.length_squared() > 0.01:
		scarab_body.rotation.y = atan2(-velocity.x, -velocity.z)
