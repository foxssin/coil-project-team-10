extends CharacterBody3D

# All variants share enemy.tscn. The arena assigns an EnemyDefinition
# (data/enemies/*.tres) before add_child(), letting _ready() configure
# independent stats, geometry, materials and sounds. The former Kind enum
# and its match statement became data, so a new variant needs no edit here.
# A scene placed by hand (or an F6 test) without a definition becomes a Walker.
#
# DAMAGE PRECISION (package 0)
# Health and damage are floats. A Heavy Rounds pistol deals 1.25, so a
# 3-health Tank still needs three plain hits at rank 1 but only two at rank 2
# (1.5 + 1.5), and partial damage from bleed, pierce falloff or a weaker
# Double Blast volley accumulates instead of being rounded away. Death uses a
# tiny epsilon so 3 x 1.0 always kills despite float rounding.
#
# BLEED (Desert Reaper's Bleeding Edge)
# apply_bleed() adds a stack that deals its total damage in equal ticks over
# its duration. Stacks are capped per enemy (the weapon's cap, and at most
# MAX_BLEED_STACKS); a new stack at the cap REPLACES the oldest one, which
# refreshes the bleed without growing it. Ticks call take_hit() with
# from_bleed = true: no hit sound spam, no knockback, and no new bleed or
# other proc, so on-hit effects can never recurse.
const DEFAULT_DEFINITION := preload("res://data/enemies/walker.tres")
const DEATH_EPSILON := 0.001
const MAX_BLEED_STACKS := 5
const BLEED_TICK_INTERVAL := 0.5
const BLEED_FLASH := Color(0.9, 0.05, 0.05)
signal player_touched
signal defeated

@export var definition: EnemyDefinition
@export var despawn_distance: float = 70.0

# Stats belong to this instance and are filled from its variant at startup.
# The player reference is assigned by the arena before adding the enemy.
var movement_speed: float = 2.0
var max_health: float = 1.0
var health: float = 1.0
var player: Node3D
var is_dead := false

# Saber hits can temporarily push a surviving enemy away. Keeping this
# separate from pursuit lets it decay smoothly without changing base speed.
var knockback_velocity := Vector3.ZERO

# Active bleed stacks: each entry is {"per_tick": float, "ticks_left": int}.
# All stacks share one tick timer, so the cost per enemy is one countdown.
var bleed_stacks: Array[Dictionary] = []
var bleed_tick_timer: float = 0.0
# Total bleed damage this enemy has received (diagnostics for validation).
var bleed_damage_taken: float = 0.0

# A private material prevents one enemy's flash recoloring the whole crowd.
# Replace the feedback tween on each hit so old callbacks cannot interfere.
@onready var mesh: MeshInstance3D = $MeshInstance3D
var hit_material: StandardMaterial3D
var hit_tween: Tween


func _ready() -> void:
	_configure_variant()
	# The area selects player layer 2; the callback checks body identity too.
	$ContactArea.body_entered.connect(_on_body_entered)
	# Announce the arrival. The chance keeps common Walkers from groaning on
	# every spawn; GameAudio additionally throttles the shared voice group.
	if randf() < definition.spawn_sound_chance:
		GameAudio.play_sfx(definition.spawn_sound)


func _configure_variant() -> void:
	# Match visible and collision sizes. Roots remain at floor level.
	# All capsules intersect the player's horizontal firing plane at Y=0.9.
	# The values come from the shared, read-only EnemyDefinition resource.
	if definition == null:
		definition = DEFAULT_DEFINITION
	movement_speed = definition.movement_speed
	max_health = float(maxi(1, definition.max_health))
	var radius := definition.radius
	var height := definition.height
	var color := definition.color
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
	if is_dead:
		return
	# Bleed ticks even without a player reference (editor/headless tests).
	# Physics processing stops while the tree is paused, so bleed freezes
	# under the upgrade and pause menus exactly like movement does.
	_update_bleed(delta)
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
	velocity.x = direction.x * movement_speed + knockback_velocity.x
	velocity.z = direction.z * movement_speed + knockback_velocity.z
	knockback_velocity = knockback_velocity.move_toward(Vector3.ZERO, 18.0 * delta)
	# Player ignores enemy bodies, but this enemy normally collides with the
	# player (mask layer 2). During Sand Step that asymmetric collision would
	# push the zombie along in front of the dash and leave it touching at the
	# destination. Temporarily exclude ONLY the body collision while contact
	# protection is active; ContactArea still monitors layer 2 throughout.
	# Restore it after protection so ordinary pursuit keeps its old behavior.
	var collide_with_player := true
	if player.has_method("is_contact_protected"):
		collide_with_player = not player.is_contact_protected()
	if get_collision_mask_value(2) != collide_with_player:
		set_collision_mask_value(2, collide_with_player)
	if not is_on_floor():
		velocity += get_gravity() * delta
	# move_and_slide() applies the physics timestep internally.
	move_and_slide()


func can_take_damage() -> bool:
	# Physics queries may still see a body during the same step it died.
	# Projectiles use this immediate guard to skip it without wasting a shot.
	return not is_dead


func get_health_fraction() -> float:
	# 1.0 = untouched, 0.0 = dead. AttackPayload uses this for Execution.
	return clampf(health / maxf(max_health, 0.001), 0.0, 1.0)


func apply_knockback(direction: Vector3, strength: float) -> void:
	# A dead enemy only plays its existing flash. Ignore pushes then, and
	# keep impulses horizontal so they cannot launch capsules off the floor.
	# Heavy variants resist (EnemyDefinition.knockback_resistance): a Tank
	# keeps only part of the impulse, and a future boss should resist more.
	# The impulse REPLACES the previous one instead of adding to it, so
	# eleven pellets landing together push no further than a single pellet.
	if is_dead:
		return
	direction.y = 0.0
	if direction.length_squared() < 0.0001:
		return
	var resistance := clampf(definition.knockback_resistance, 0.0, 0.95)
	knockback_velocity = direction.normalized() * clampf(strength * (1.0 - resistance), 0.0, 12.0)


func is_touching_player() -> bool:
	# True while this live enemy's contact area overlaps the player. Arena asks
	# this when Sand Step protection ends: an enemy that was entered during
	# the dash and is STILL overlapping afterwards counts as a touch, because
	# body_entered would not fire a second time for it.
	if is_dead or not is_instance_valid(player):
		return false
	return $ContactArea.overlaps_body(player)


func take_hit(damage: float = 1.0, from_bleed: bool = false) -> bool:
	# Returns true only when THIS hit killed the enemy. Callers use that to
	# skip knockback/bleed on corpses. Reject invalid damage rather than
	# healing or producing a false hit. The default also keeps simple
	# take_hit() calls useful in editor tests.
	if is_dead or not (damage > 0.0) or not is_finite(damage):
		return false
	health = maxf(0.0, health - damage)
	if from_bleed:
		bleed_damage_taken += damage
	if health > DEATH_EPSILON:
		if from_bleed:
			# A dark red pulse and a throttled, quiet tick: many bleeding
			# enemies must not drown the weapon sounds.
			_play_hit_feedback(false, BLEED_FLASH)
			GameAudio.play_sfx(&"bleed_tick")
			return false
		_play_hit_feedback(false)
		# Audible confirmation that a Tank absorbed the hit. Several pellets
		# landing in one frame are merged by GameAudio's per-group throttle.
		GameAudio.play_sfx(definition.hit_sound)
		return false
	health = 0.0
	bleed_stacks.clear()

	# Guard immediately, before listeners react and before animation ends.
	# Disable body collisions now so the corpse does not block more shots.
	is_dead = true
	velocity = Vector3.ZERO
	collision_layer = 0
	collision_mask = 0
	# Monitoring changes must be deferred if physics is flushing queries.
	# Contact callbacks are also protected by is_dead in the meantime.
	$ContactArea.set_deferred("monitoring", false)
	# The is_dead guard above means each enemy requests its death sound once.
	# A shotgun kill of five Walkers is still limited by the death group cap.
	GameAudio.play_sfx(definition.death_sound)
	defeated.emit()
	# Short visual hit feedback before removal
	_play_hit_feedback(true)
	return true


func apply_bleed(total_damage: float, duration: float, max_stacks: int) -> void:
	# Called by arena.gd for a SURVIVING enemy hit by a Bleeding Edge slash.
	# total_damage is spread over ticks every BLEED_TICK_INTERVAL seconds.
	# max_stacks comes from the attack snapshot and is clamped again here,
	# so neither data nor a bug can grow an unbounded stack list.
	if is_dead or not (total_damage > 0.0) or max_stacks <= 0:
		return
	var cap := mini(max_stacks, MAX_BLEED_STACKS)
	var ticks := maxi(1, roundi(maxf(duration, BLEED_TICK_INTERVAL) / BLEED_TICK_INTERVAL))
	while bleed_stacks.size() >= cap:
		# At the cap, the oldest stack is replaced: refresh, not growth.
		bleed_stacks.remove_at(0)
	if bleed_stacks.is_empty():
		# First stack: the first tick lands one interval after the slash.
		bleed_tick_timer = BLEED_TICK_INTERVAL
	bleed_stacks.append({"per_tick": total_damage / float(ticks), "ticks_left": ticks})


func get_bleed_stack_count() -> int:
	return bleed_stacks.size()


func _update_bleed(delta: float) -> void:
	if bleed_stacks.is_empty():
		return
	bleed_tick_timer -= delta
	# A very long frame may owe several ticks; the loop is bounded by the
	# largest possible tick count so it can never spin.
	var guard := 0
	while bleed_tick_timer <= 0.0 and not bleed_stacks.is_empty() and guard < 16:
		guard += 1
		bleed_tick_timer += BLEED_TICK_INTERVAL
		var tick_damage := 0.0
		for stack in bleed_stacks:
			tick_damage += float(stack["per_tick"])
			stack["ticks_left"] = int(stack["ticks_left"]) - 1
		# Remove finished stacks before dealing damage, so a kill below
		# (which clears the list) cannot be followed by stale entries.
		var remaining: Array[Dictionary] = []
		for stack in bleed_stacks:
			if int(stack["ticks_left"]) > 0:
				remaining.append(stack)
		bleed_stacks = remaining
		take_hit(tick_damage, true)
		if is_dead:
			return


func _play_hit_feedback(lethal: bool, flash_color: Color = Color.WHITE) -> void:
	# Keep the user's white flash and lethal squash. Nonlethal Tank hits
	# flash too, then fade back to the normal material without disappearing.
	# Bleed ticks pass a dark red flash_color instead of white.
	if hit_tween != null and hit_tween.is_valid():
		hit_tween.kill()
	hit_material.emission_enabled = true
	hit_material.emission = flash_color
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
