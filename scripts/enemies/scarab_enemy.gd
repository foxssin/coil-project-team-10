extends "res://scripts/enemies/enemy.gd"

# Cistern-trial exclusive ground chaser. A bounded lateral weave changes
# approach lanes without speed bursts, invulnerability or hidden damage rules.
# Contact, fractional damage, bleed, knockback, XP and deaths remain shared.
const WEAVE_RATE := 5.0
const WEAVE_STRENGTH := 1.1
var weave_time := 0.0
var scarab_body: Node3D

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

func _build_body_visual(radius: float, height: float, _color: Color) -> void:
	mesh.hide()
	scarab_body = Node3D.new()
	scarab_body.name = "ScarabBody"
	add_child(scarab_body)
	visual_root = scarab_body
	# Low polygon shell plates and square legs read distinctly from capsules.
	_part("ShellLeft", Vector3(radius * 0.8, height * 0.65, radius * 1.65), Vector3(-radius * 0.43, height * 0.5, 0.0))
	_part("ShellRight", Vector3(radius * 0.8, height * 0.65, radius * 1.65), Vector3(radius * 0.43, height * 0.5, 0.0))
	_part("Head", Vector3(radius * 0.9, height * 0.4, radius * 0.6), Vector3(0.0, height * 0.4, -radius))
	for side in [-1.0, 1.0]:
		for index in range(3):
			_part("Leg", Vector3(radius * 0.9, 0.12, 0.14), Vector3(side * radius, 0.16, (index - 1) * radius * 0.6))

func _part(label: String, size: Vector3, point: Vector3) -> void:
	var part := MeshInstance3D.new()
	part.name = label
	var box := BoxMesh.new()
	box.size = size
	part.mesh = box
	part.material_override = hit_material
	part.position = point
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	scarab_body.add_child(part)

func _after_move(_delta: float) -> void:
	if scarab_body != null and velocity.length_squared() > 0.01:
		scarab_body.rotation.y = atan2(-velocity.x, -velocity.z)
