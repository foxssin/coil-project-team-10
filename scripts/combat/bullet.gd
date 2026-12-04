extends Node3D

# Bullets travel at a fixed speed and are removed after a short lifetime.
# This also cleans up shots that never hit an enemy.
# speed is measured in world units per second; lifetime is in seconds.
# @export makes both values editable on the Bullet scene in the Inspector.
#
# SNAPSHOTS, PIERCE AND RICOCHET
# CombatController calls configure() with the AttackPayload that Player built
# when the trigger was pulled. Speed, lifetime, damage and the secondary-hit
# budgets are copied from that snapshot, so an upgrade chosen while this
# bullet is flying never changes it.
#
# One bullet may hit several enemies, but only within explicit budgets:
#   1. the first enemy it touches;
#   2. up to `pierce` more enemies straight ahead (Piercing Rounds, Breach
#      Shot); every pierce multiplies chain_scale by pierce_damage_keep;
#   3. once the pierce budget is spent, up to `ricochet` redirects towards
#      the nearest NEW enemy within ricochet_range; every bounce multiplies
#      chain_scale by ricochet_damage_keep.
# _hit_ids remembers every enemy this bullet has damaged, and their physics
# RIDs are excluded from later ray queries, so a bullet can never hit the
# same enemy twice or ping-pong between two targets. MAX_TOTAL_HITS is an
# extra absolute bound in case of bad data.
@export var speed: float = 32.0
@export var lifetime: float = 2.0

# Capture damage at firing time: upgrading a weapon changes future shots,
# not bullets that are already travelling through the arena. Only used as a
# fallback when no payload was supplied (simple editor tests).
@export var damage: float = 1.0

# 1 first hit + WeaponStats.HARD_MAX_PIERCE (4) + HARD_MAX_RICOCHET (4).
const MAX_TOTAL_HITS := 9
# Ray sweeps per physics step (one per pierced enemy plus skipped corpses).
const MAX_SWEEPS_PER_STEP := 12
const CRIT_COLOR := Color(1.0, 0.62, 0.1)

# CombatController assigns a normalized horizontal direction before spawning.
# Normalized means length 1: multiplying it by speed produces the same
# travel speed in every direction, including diagonal directions.
var direction := Vector3.FORWARD

# Snapshot of the attack (see scripts/upgrades/attack_payload.gd).
var payload: AttackPayload
# Rolled once per projectile by Player (Deadeye). A critical bullet stays
# critical for every pierce/ricochet hit it makes.
var critical := false
var pierce_left: int = 0
var ricochet_left: int = 0
# Product of all falloff factors so far (1.0 for the first enemy).
var chain_scale: float = 1.0
var hit_count: int = 0
# Instance IDs of damaged enemies, in order (also read by validation).
var hit_log: Array[int] = []
var _hit_ids := {}
var _excluded: Array[RID] = []


func configure(snapshot: AttackPayload, is_critical: bool) -> void:
	# Called by CombatController BEFORE add_child(), so the first physics step
	# already uses the snapshot values.
	payload = snapshot
	critical = is_critical
	if snapshot == null:
		return
	speed = snapshot.projectile_speed
	lifetime = snapshot.projectile_lifetime
	damage = snapshot.damage
	pierce_left = maxi(0, snapshot.pierce)
	ricochet_left = maxi(0, snapshot.ricochet)
	if critical:
		# A private orange material marks critical bullets; the shared cyan
		# material of bullet.tscn is left untouched for every other bullet.
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.albedo_color = CRIT_COLOR
		var mesh := get_node_or_null("MeshInstance3D") as MeshInstance3D
		if mesh != null:
			mesh.material_override = material
			mesh.scale = Vector3.ONE * 1.35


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
	var from := global_position
	var next_position := global_position + direction * speed * delta
	var space := get_world_3d().direct_space_state

	# A pierced enemy does not stop the sweep: the rest of this step's
	# segment is checked again from the impact point, with every enemy hit so
	# far excluded. Corpses still present in this physics snapshot are also
	# excluded and the sweep repeats, rather than wasting the bullet.
	var sweeps := 0
	while sweeps < MAX_SWEEPS_PER_STEP:
		sweeps += 1
		# Collision masks use bit values rather than layer numbers:
		# layer 1 = 1, layer 2 = 2, layer 3 = 4. Bitwise OR combines 1 and 4
		# into a mask that detects the environment and enemies only.
		var query := PhysicsRayQueryParameters3D.create(from, next_position, 1 | 4)
		# Also detect a collider if the ray starts inside its shape, for example
		# when firing while very close to an enemy.
		query.hit_from_inside = true
		query.exclude = _excluded
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			break
		var collider := hit["collider"] as Node
		if collider == null or _hit_ids.has(collider.get_instance_id()) \
				or (collider.has_method("can_take_damage") and not collider.can_take_damage()):
			_excluded.append(hit["rid"])
			continue
		# Enemies provide take_hit(); ordinary environment bodies do not.
		# This keeps the bullet independent of a specific enemy script type.
		# A wall stops the bullet without receiving damage (no wall bounces).
		if not collider.has_method("take_hit"):
			queue_free()
			return
		var impact: Vector3 = hit["position"]
		_strike(collider)
		_excluded.append(hit["rid"])
		if hit_count >= MAX_TOTAL_HITS:
			queue_free()
			return
		if pierce_left > 0:
			pierce_left -= 1
			chain_scale *= payload.pierce_damage_keep
			from = impact
			continue
		if ricochet_left > 0 and _ricochet_from(impact):
			return
		# Budgets spent: this impact consumes the projectile.
		queue_free()
		return
	# With no (further) collision, commit the movement calculated at the start.
	global_position = next_position


func _strike(collider: Node) -> void:
	# Apply one hit using the snapshot's damage formula. take_hit() returns
	# true when it killed; survivors may be pushed by Stopping Power.
	var amount := damage
	if payload != null:
		amount = payload.hit_damage(collider, critical, chain_scale)
	var result: Variant = collider.take_hit(amount)
	# Duck-typed targets may return nothing; only a real `true` means a kill.
	var killed: bool = result is bool and bool(result)
	hit_count += 1
	_hit_ids[collider.get_instance_id()] = true
	hit_log.append(collider.get_instance_id())
	if critical and hit_count == 1:
		# One crit cue per projectile (not per pierce), and GameAudio throttles
		# the crit group so a 7-bullet fan cannot stack seven pings.
		GameAudio.play_sfx(&"crit_hit")
	if not killed and payload != null and payload.knockback > 0.0 and collider.has_method("apply_knockback"):
		collider.apply_knockback(direction, payload.knockback)


func _ricochet_from(impact: Vector3) -> bool:
	# Redirect towards the nearest enemy this bullet has NOT hit yet. Returns
	# false when no such enemy is in range, so the caller frees the bullet.
	var target := _find_ricochet_target(impact)
	if target == null:
		return false
	ricochet_left -= 1
	chain_scale *= payload.ricochet_damage_keep
	global_position = Vector3(impact.x, global_position.y, impact.z)
	var offset := target.global_position - global_position
	offset.y = 0.0
	direction = offset.normalized()
	# Guarantee enough flight time to reach anything inside ricochet_range.
	# Bounded: it can only happen once per remaining ricochet.
	lifetime = maxf(lifetime, payload.ricochet_range / maxf(speed, 1.0) + 0.1)
	GameAudio.play_sfx(&"ricochet")
	return true


func _find_ricochet_target(from: Vector3) -> Node3D:
	# Linear scan of the live enemy group (the director caps it at the shipped
	# 240). It runs once per ricochet event, not per frame; a spatial query is
	# a candidate if native profiling with Ricochet builds shows it.
	var best: Node3D = null
	var best_distance := payload.ricochet_range * payload.ricochet_range
	for node in get_tree().get_nodes_in_group("enemies"):
		var enemy := node as Node3D
		if enemy == null or _hit_ids.has(enemy.get_instance_id()):
			continue
		if enemy.has_method("can_take_damage") and not enemy.can_take_damage():
			continue
		var offset := enemy.global_position - from
		offset.y = 0.0
		var distance := offset.length_squared()
		# Skip a target exactly at the impact point: it has no direction.
		if distance < 0.0001 or distance > best_distance:
			continue
		best = enemy
		best_distance = distance
	return best
