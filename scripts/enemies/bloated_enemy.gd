extends "res://scripts/enemies/enemy.gd"

# ---------------------------------------------------------------------------
# Bloated Zombie: a slow, tough, visibly swollen chaser whose
# REAL death leaves one temporary infectious puddle.
#
# WHAT THIS SCRIPT DOES (and what it deliberately does not)
# Movement is the shared straight-line chase from enemy.gd (slow: see
# data/enemies/bloated.tres). The puddle is pure DATA: bloated.tres sets
# EnemyDefinition.death_hazard, and enemy.gd emits hazard_requested ONCE in
# its death path, which the Arena forwards to HazardField. Distance cleanup,
# cap replacement and scene changes never emit it, so they leave no puddle.
# This script only builds the swollen body and its breathing animation.
#
# BODY
# The normal capsule (wide and tall from bloated.tres, so bullets on the
# Y = 0.9 plane always hit the real hitbox) gets a big belly sphere and a few
# glowing pustules as CHILDREN of the capsule mesh:
#   - the belly shares hit_material, so the hit flash covers it;
#   - the death squash scales the capsule mesh (visual_root), the breathing
#     scales only the belly, so the two never fight over the same property;
#   - breathing is driven by active physics time, so it freezes with pause.
# ---------------------------------------------------------------------------

const PUSTULE_COLOR := Color(0.62, 1.0, 0.25)
# Breaths per second and how much the belly swells (fraction of its size).
const BREATH_RATE := 0.55
const BREATH_DEPTH := 0.06

var belly: MeshInstance3D
var _breath_phase: float = 0.0


func _build_body_visual(radius: float, height: float, _color: Color) -> void:
	# The capsule mesh is centred at height / 2; children use its local space.
	# Geometry is SHARED (SharedGeometry, immutable): breathing scales the
	# belly NODE, never its mesh. Materials below stay private per enemy.
	belly = MeshInstance3D.new()
	belly.name = "Belly"
	belly.mesh = SharedGeometry.sphere(radius * 1.12, radius * 1.9)
	belly.material_override = hit_material
	# Slightly below the capsule centre and pushed forward a little: a sagging
	# gut is readable from the tilted top-down camera.
	belly.position = Vector3(0.0, -height * 0.06, -radius * 0.18)
	mesh.add_child(belly)
	# Pustules: small unshaded spheres on the belly surface. Their material is
	# separate (they keep glowing while the skin flashes white).
	var pustule_material := StandardMaterial3D.new()
	pustule_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	pustule_material.albedo_color = PUSTULE_COLOR
	var spots := [
		Vector3(0.55, 0.25, -0.55), Vector3(-0.6, 0.1, -0.45), Vector3(0.15, 0.45, -0.75),
		Vector3(-0.25, -0.2, -0.8), Vector3(0.7, -0.15, 0.2),
	]
	for index in range(spots.size()):
		var spot: Vector3 = spots[index]
		var pustule := MeshInstance3D.new()
		var size := 0.11 + 0.03 * float(index % 3)
		pustule.mesh = SharedGeometry.sphere(size, size * 2.0)
		pustule.material_override = pustule_material
		pustule.position = spot.normalized() * radius * 1.05
		belly.add_child(pustule)


func _after_move(delta: float) -> void:
	# Slow breathing swell (belly only; see BODY). Active time only.
	if belly == null:
		return
	_breath_phase = fmod(_breath_phase + delta * BREATH_RATE, 1.0)
	var swell := 1.0 + BREATH_DEPTH * sin(_breath_phase * TAU)
	belly.scale = Vector3(swell, 1.0 + (swell - 1.0) * 0.5, swell)
