extends CharacterBody3D

# All variants share enemy.tscn. The arena sets kind before add_child(),
# letting _ready() configure independent stats, geometry and materials.
enum Kind { WALKER, RUNNER, TANK }
signal player_touched
signal defeated

@export var kind: Kind = Kind.WALKER
@export var despawn_distance: float = 70.0

# Stats belong to this instance and are filled from its variant at startup.
# The player reference is assigned by the arena before adding the enemy.
var movement_speed: float = 2.0
var max_health: int = 1
var health: int = 1
var player: Node3D
var is_dead := false

# A private material prevents one enemy's flash recoloring the whole crowd.
# Replace the feedback tween on each hit so old callbacks cannot interfere.
@onready var mesh: MeshInstance3D = $MeshInstance3D
var hit_material: StandardMaterial3D
var hit_tween: Tween


func _ready() -> void:
	_configure_variant()
	# The area selects player layer 2; the callback checks body identity too.
	$ContactArea.body_entered.connect(_on_body_entered)


func _configure_variant() -> void:
	# Match visible and collision sizes. Roots remain at floor level.
	# All capsules intersect the player's horizontal firing plane at Y=0.9.
	var radius := 0.45
	var height := 1.8
	var color := Color(0.85, 0.08, 0.07)
	match kind:
		Kind.RUNNER:
			movement_speed = 3.5
			max_health = 1
			radius = 0.32
			height = 1.5
			color = Color(1.0, 0.48, 0.06)
		Kind.TANK:
			movement_speed = 1.2
			max_health = 3
			radius = 0.7
			height = 2.3
			color = Color(0.55, 0.16, 0.8)
		_:
			movement_speed = 2.0
			max_health = 1
	health = max_health

	# PackedScene instances can share mesh/shape resources. Duplicate them
	# before editing, otherwise a new Tank could resize existing Walkers.
	var visual := mesh.mesh.duplicate() as CapsuleMesh
	visual.radius = radius
	visual.height = height
	mesh.mesh = visual
	mesh.position.y = height * 0.5
	var body_shape := $CollisionShape3D.shape.duplicate() as CapsuleShape3D
	body_shape.radius = radius
	body_shape.height = height
	$CollisionShape3D.shape = body_shape
	$CollisionShape3D.position.y = height * 0.5
	var contact_shape := $ContactArea/CollisionShape3D.shape.duplicate() as CapsuleShape3D
	contact_shape.radius = radius + 0.05
	contact_shape.height = height + 0.1
	$ContactArea/CollisionShape3D.shape = contact_shape
	$ContactArea/CollisionShape3D.position.y = height * 0.5

	# Preserve the existing emission flash and give each type a base color.
	# Fall back safely if a future scene revision removes the material.
	# Duplicate material once, so that only the hit enemy blinks
	var source := mesh.get_active_material(0) as StandardMaterial3D
	hit_material = source.duplicate() if source != null else StandardMaterial3D.new()
	hit_material.albedo_color = color
	mesh.set_surface_override_material(0, hit_material)


func _physics_process(delta: float) -> void:
	if is_dead or not is_instance_valid(player):
		return
	# Recalculate horizontal pursuit each physics step; gravity handles Y.
	var direction := player.global_position - global_position
	direction.y = 0.0
	if direction.length_squared() > despawn_distance * despawn_distance:
		# Distance cleanup does not emit defeated and therefore awards no kill.
		queue_free()
		return
	direction = direction.normalized()
	velocity.x = direction.x * movement_speed
	velocity.z = direction.z * movement_speed
	if not is_on_floor():
		velocity += get_gravity() * delta
	# move_and_slide() applies the physics timestep internally.
	move_and_slide()


func can_take_damage() -> bool:
	# Physics queries may still see a body during the same step it died.
	# Projectiles use this immediate guard to skip it without wasting a shot.
	return not is_dead


func take_hit(damage: int = 1) -> void:
	# Reject invalid damage rather than healing or producing a false hit.
	# The default also keeps simple take_hit() calls useful in editor tests.
	if is_dead or damage <= 0:
		return
	health = maxi(0, health - damage)
	if health > 0:
		_play_hit_feedback(false)
		return

	# Guard immediately, before listeners react and before animation ends.
	# Disable body collisions now so the corpse does not block more shots.
	is_dead = true
	velocity = Vector3.ZERO
	collision_layer = 0
	collision_mask = 0
	# Monitoring changes must be deferred if physics is flushing queries.
	# Contact callbacks are also protected by is_dead in the meantime.
	$ContactArea.set_deferred("monitoring", false)
	defeated.emit()
	# Short visual hit feedback before removal
	_play_hit_feedback(true)


func _play_hit_feedback(lethal: bool) -> void:
	# Keep the user's white flash and lethal squash. Nonlethal Tank hits
	# flash too, then fade back to the normal material without disappearing.
	if hit_tween != null and hit_tween.is_valid():
		hit_tween.kill()
	hit_material.emission_enabled = true
	hit_material.emission = Color.WHITE
	hit_material.emission_energy_multiplier = 4.0
	hit_tween = create_tween()
	if lethal:
		# Upset (compress) it until it is short and wide/flat, while it is
		# glowing white-hot.tet
		hit_tween.tween_property(mesh, "scale", Vector3(1.35, 0.5, 1.35), 0.08)
		hit_tween.tween_callback(queue_free)
	else:
		hit_tween.tween_property(hit_material, "emission_energy_multiplier", 0.0, 0.1)
	# Node-bound tweens pause with gameplay and are destroyed with the enemy.
	# An upgrade may freeze the flash safely until a card has been chosen.


func _on_body_entered(body: Node3D) -> void:
	if not is_dead and body == player:
		player_touched.emit()
