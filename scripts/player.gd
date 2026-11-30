extends CharacterBody3D

# Character and weapon data come from CharacterDefinition/WeaponDefinition
# resources (data/characters, data/weapons) listed by the catalog. Player no
# longer contains "if this is the Scattergunner" branches: every difference
# between the pistol, saber and shotgun is a value in a .tres file.
# Signals request gameplay objects from the arena; they are not parented
# to the moving player, so projectiles and slashes stay in world space.
const CHARACTERS := preload("res://scripts/character_catalog.gd")
signal shot_requested(origin: Vector3, direction: Vector3, damage: int, lifetime: float)
signal melee_requested(origin: Vector3, direction: Vector3, damage: int, reach: float, arc: float, push: float)

# The middle slot means Multishot for firearms and Long Reach for the saber.
# Keeping IDs consistent lets one shared menu display nine named upgrades.
enum Upgrade { FIRE_RATE, MULTISHOT, DAMAGE }
const MAX_UPGRADE_RANK := 3
@export var movement_speed: float = 8.0

# Only this Player owns ranks and cooldowns. A new scene always resets them,
# while RunSession remembers just the character and Endless/Survival choice.
var character_id: int = 0
var character: CharacterDefinition
var weapon: WeaponDefinition
var fire_rate_rank: int = 0
var multishot_rank: int = 0
var damage_rank: int = 0
var shot_cooldown: float = 0.0
var weapon_pivot: Node3D
var weapon_mesh: MeshInstance3D
var weapon_tween: Tween

# The arena switches this off while an upgrade modal is being opened and
# permanently once the run has a result. It blocks new attacks and freezes
# the delayed follow-up cue below, so no sound or shot can belong to a run
# that has already ended. Scene reload creates a new Player set to true.
var combat_enabled := true

# Seconds until the weapon's delayed follow-up sound (shotgun pump), or a
# negative value when nothing is scheduled. It is counted down inside
# _physics_process, which Godot stops while the tree is paused, and it is
# destroyed with this node on Restart or Back to Title. That ties the cue to
# this live Player and run instead of to a global timer that could outlive it.
var follow_up_remaining: float = -1.0


func _ready() -> void:
	character_id = clampi(RunSession.selected_character, 0, CHARACTERS.count() - 1)
	character = CHARACTERS.get_definition(character_id)
	weapon = character.weapon
	# Duplicate material before tinting: selecting a character must not
	# recolor shared resources used by another scene or future instance.
	var body_mesh := $MeshInstance3D as MeshInstance3D
	var material := StandardMaterial3D.new()
	material.albedo_color = character.body_color
	body_mesh.material_override = material
	_build_weapon_placeholder()


func _build_weapon_placeholder() -> void:
	# Rotate this pivot to aim, not the CharacterBody3D itself. The arena's
	# camera is a child of Player and must not orbit whenever the mouse moves.
	weapon_pivot = Node3D.new()
	add_child(weapon_pivot)
	weapon_pivot.position = Vector3(0, 0.95, 0)
	weapon_mesh = MeshInstance3D.new()
	# The box dimensions and color are presentation data on the weapon. Its
	# local -Z axis is "forward" because look_at() points -Z at the target.
	var shape := BoxMesh.new()
	shape.size = weapon.model_size
	var material := StandardMaterial3D.new()
	material.albedo_color = weapon.model_color
	shape.material = material
	weapon_mesh.mesh = shape
	weapon_pivot.add_child(weapon_mesh)
	weapon_mesh.position.z = -shape.size.z * 0.5 - 0.3


func _physics_process(delta: float) -> void:
	# Input.get_vector() normalizes diagonal input. Map its Y axis to world
	# Z because the arena is horizontal on X/Z, with world Y reserved for height.
	var input_direction := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	velocity.x = input_direction.x * movement_speed
	velocity.z = input_direction.y * movement_speed
	if not is_on_floor():
		velocity += get_gravity() * delta
	move_and_slide()

	# Aim even between attacks. A direction of zero means the mouse ray
	# has no useful intersection, so skip aiming/firing safely in that case.
	var direction := _get_aim_direction(get_viewport().get_mouse_position())
	if direction != Vector3.ZERO:
		weapon_pivot.look_at(weapon_pivot.global_position + direction, Vector3.UP)
	if not combat_enabled:
		return
	_update_follow_up(delta)
	shot_cooldown = maxf(0.0, shot_cooldown - delta)
	if Input.is_action_pressed("shoot") and shot_cooldown <= 0.0 and direction != Vector3.ZERO:
		_perform_attack(direction)


func _update_follow_up(delta: float) -> void:
	# Fire the pending mechanical cue once when its countdown crosses zero.
	if follow_up_remaining < 0.0:
		return
	follow_up_remaining -= delta
	if follow_up_remaining <= 0.0:
		follow_up_remaining = -1.0
		GameAudio.play_sfx(weapon.follow_up_sound)


func _perform_attack(direction: Vector3) -> void:
	# This method resolves one attack request, not the held-input cadence.
	# Snapshot current damage/reach into signals, so an upgrade cannot change
	# a projectile already in flight or an attack already being resolved.
	var origin := global_position + Vector3.UP * 0.9
	match weapon.attack_style:
		WeaponDefinition.AttackStyle.MELEE_ARC:
			melee_requested.emit(origin, direction, get_damage(), get_melee_reach(), weapon.arc_degrees, weapon.knockback)
			# A quick blade rotation complements the arena's visible sector.
			if weapon_tween != null and weapon_tween.is_valid():
				weapon_tween.kill()
			weapon_mesh.rotation.y = -PI / 3.0
			weapon_tween = create_tween()
			weapon_tween.tween_property(weapon_mesh, "rotation:y", PI / 3.0, 0.12)
			weapon_tween.tween_property(weapon_mesh, "rotation:y", 0.0, 0.05)
		_:
			var count := get_projectile_count()
			for index in range(count):
				var angle := _projectile_angle(index, count)
				shot_requested.emit(origin, direction.rotated(Vector3.UP, angle), get_damage(), weapon.projectile_lifetime)
	# Exactly ONE attack sound per trigger, outside the pellet loop above:
	# a five-pellet shotgun blast must not play five overlapping blasts.
	GameAudio.play_sfx(weapon.attack_sound)
	shot_cooldown = get_shot_interval()
	# Schedule the optional pump/reload cue inside the existing cooldown.
	# A fraction below 1.0 guarantees it lands before the next shot is
	# allowed, even after fire-rate upgrades shorten the interval.
	if weapon.follow_up_sound != &"":
		follow_up_remaining = shot_cooldown * weapon.follow_up_delay_fraction


func _projectile_angle(index: int, count: int) -> float:
	# FAN_STEP (pistol) broadens a fan by spread_degrees per extra slot.
	# FIXED_TOTAL (shotgun) adds density within a fixed total spread.
	# A single projectile always flies straight ahead in either mode.
	if count <= 1:
		return 0.0
	if weapon.spread_mode == WeaponDefinition.SpreadMode.FIXED_TOTAL:
		return deg_to_rad(-weapon.spread_degrees * 0.5 + weapon.spread_degrees * float(index) / float(count - 1))
	return deg_to_rad((float(index) - float(count - 1) * 0.5) * weapon.spread_degrees)


func is_melee() -> bool:
	return weapon.attack_style == WeaponDefinition.AttackStyle.MELEE_ARC


func get_shot_interval() -> float:
	return _interval_at_rank(fire_rate_rank)


func _interval_at_rank(rank: int) -> float:
	# Weapon-specific multipliers and absolute floors bound attack speed.
	# With the normal three choices, rank 3 is the maximum investment.
	return maxf(weapon.minimum_interval, weapon.base_interval * pow(weapon.interval_multiplier_per_rank, rank))


func get_projectile_count() -> int:
	if is_melee():
		return 0
	return _projectiles_at_rank(multishot_rank)


func _projectiles_at_rank(rank: int) -> int:
	return mini(weapon.max_projectiles, weapon.projectiles + rank * weapon.projectiles_per_rank)


func get_melee_reach() -> float:
	return weapon.melee_reach + weapon.reach_per_rank * multishot_rank


func get_damage() -> int:
	return weapon.damage + damage_rank * weapon.damage_per_rank


func get_weapon_level() -> int:
	return 1 + fire_rate_rank + multishot_rank + damage_rank


func get_upgrade_rank(upgrade: int) -> int:
	match upgrade:
		Upgrade.FIRE_RATE: return fire_rate_rank
		Upgrade.MULTISHOT: return multishot_rank
		Upgrade.DAMAGE: return damage_rank
	# Invalid IDs are treated as capped and rejected by apply_upgrade().
	return MAX_UPGRADE_RANK


func get_upgrade_name(upgrade: int) -> String:
	return weapon.get_upgrade_name(upgrade)


func get_upgrade_description(upgrade: int) -> String:
	# Build previews from the same formulas used by attacks. Do not mutate
	# ranks just to preview them: a menu redraw must never grant an upgrade.
	match upgrade:
		Upgrade.FIRE_RATE:
			return "Attack interval: %.2fs -> %.2fs" % [get_shot_interval(), _interval_at_rank(fire_rate_rank + 1)]
		Upgrade.MULTISHOT:
			if is_melee():
				return "Attack range: %.1f -> %.1f" % [get_melee_reach(), get_melee_reach() + weapon.reach_per_rank]
			return "Projectiles: %d -> %d" % [get_projectile_count(), _projectiles_at_rank(multishot_rank + 1)]
		Upgrade.DAMAGE:
			return "Damage per hit: %d -> %d" % [get_damage(), get_damage() + weapon.damage_per_rank]
	return ""


func apply_upgrade(upgrade: int) -> bool:
	# UI caps are not enough: validate at the gameplay boundary as well.
	# Only a successful rank change lets the arena consume a milestone.
	if get_upgrade_rank(upgrade) >= MAX_UPGRADE_RANK:
		return false
	match upgrade:
		Upgrade.FIRE_RATE: fire_rate_rank += 1
		Upgrade.MULTISHOT: multishot_rank += 1
		Upgrade.DAMAGE: damage_rank += 1
		_: return false
	return true


func _get_aim_direction(mouse_position: Vector2) -> Vector3:
	# Project a camera ray onto the horizontal plane through capsule centers.
	# This compensates for the tilted orthographic view while keeping every
	# shot horizontal. The same direction drives a saber's angular hit test.
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return Vector3.ZERO
	var origin := global_position + Vector3.UP * 0.9
	var target = Plane(Vector3.UP, origin.y).intersects_ray(
		camera.project_ray_origin(mouse_position), camera.project_ray_normal(mouse_position)
	)
	if target == null:
		return Vector3.ZERO
	var direction: Vector3 = target - origin
	direction.y = 0.0
	return direction.normalized() if direction.length_squared() >= 0.001 else Vector3.ZERO
