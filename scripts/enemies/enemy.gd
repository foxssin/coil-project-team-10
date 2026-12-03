extends CharacterBody3D

# Ordinary chasers use enemy.tscn; specialists use scenes extending this script.
# The SpawnDirector assigns an EnemyDefinition
# (data/enemies/*.tres) before add_child(), letting _ready() configure
# independent stats, geometry, materials and sounds. The former Kind enum
# and its match statement became data, so a new variant needs no edit here.
# A scene placed by hand (or an F6 test) without a definition becomes a Walker.
#
# DAMAGE PRECISION
# Health and damage are floats. A Heavy Rounds pistol deals 1.25, so a
# base 6-health Tank needs five hits at rank 1 but four at rank 2 (1.5 each).
# Fractional damage from bleed and pierce falloff accumulates instead of being
# rounded away. Double Blast is weaker by pellet COUNT, not damage per pellet.
# Death uses a tiny epsilon so whole-damage hits still kill at the boundary.
#
# BLEED (Desert Reaper's Bleeding Edge)
# apply_bleed() adds a stack that deals its total damage in equal ticks over
# its duration. Stacks are capped per enemy (the weapon's cap, and at most
# MAX_BLEED_STACKS); a new stack at the cap REPLACES the oldest one, which
# refreshes the bleed without growing it. Ticks call take_hit() with
# from_bleed = true: no hit sound spam, no knockback, and no new bleed or
# other proc, so on-hit effects can never recurse.
#
# UNTARGETABLE PHASES (one shared policy: can_take_damage())
# While can_take_damage() is false (dead, a burrowed boss, an airborne Carrion
# Vulture, a buried Burrowing Scorpion) this base rejects take_hit(),
# apply_bleed() and apply_knockback(), and _update_bleed() SUSPENDS: earned
# stacks keep their remaining ticks and the shared tick timer stands still,
# so nothing is dropped and no hidden burst accumulates. Ticks resume when the
# enemy is targetable again. For ordinary enemies can_take_damage() is simply
# "not dead", so these guards change nothing for them.
#
# SIGNALS WITH CONTEXT
# player_touched and defeated pass this enemy as their argument. The
# arena reads definition.xp_reward / cure_drop_chance and the death position
# from it, so every kill is rewarded exactly once through ONE signal (there
# is no second "reward" event to keep in sync). Distance cleanup still frees
# the enemy without emitting defeated: no XP, no drop.
#
# RESCUE CARRIER
# The run may turn ONE Tank into the cure-carrying rescue elite by calling
# configure_cure_carrier() before add_child(). Nothing about its movement or
# AI changes: it is a Tank with a finite health multiplier, a green glow and
# a floating cross beacon. It is exempt from distance cleanup while marked,
# so the rescue cannot silently vanish. release_cure_carrier() turns it back
# into an ordinary (but still tougher) Tank when the player is cured some
# other way; see CureController, RESCUE CARRIER, for the full rules.
#
# DIRECTOR MODIFIERS
# The SpawnDirector calls configure_spawn() before add_child() with this
# instance's difficulty: a health multiplier (time curve, stochastic steps,
# elite factor), the elite flag (gold glow) and the XP this kill is worth.
# They are stored HERE, per instance; the shared EnemyDefinition stays
# read-only. The arena asks get_xp_reward() / get_cure_drop_chance() instead
# of reading the definition, so the reward policy has one home (SpawnBudget).
# Pursuit speed is clamped to MAX_PURSUIT_SPEED whatever the data says.
#
# BEHAVIOR AND BODY HOOKS
# Variants with different behavior use their own scene whose script EXTENDS
# this one (EnemyDefinition.scene), and override small hooks instead of
# copying the physics step:
#   _behavior_velocity(delta, to_player)  desired horizontal velocity
#   _after_move(delta)                     bookkeeping after move_and_slide
#   _build_body_visual(radius, height, color)  extra/alternative geometry
#   _base_glow()                           persistent emission (telegraphs)
#   _on_death()                            cleanup when killed
#   _is_despawn_exempt()                   skip distance cleanup (bosses)
#   get_hit_radius_bonus()                 wider melee target (wide bodies)
# Knockback, bleed, the dash collision exception, distance cleanup, hit
# flash and the death squash stay here, so they work for every variant.
# The boss (scripts/enemies/dune_abomination.gd) is such a variant;
# it also overrides can_infect()/can_take_damage() while underground.
#
# HAZARD REQUESTS
# hazard_requested(definition, position) asks the run for a ground hazard
# (HazardField resolves it outside the physics callback). Every enemy emits
# it once for EnemyDefinition.death_hazard on a REAL death (take_hit); a
# future boss attack module can emit the same signal at any time. Distance
# cleanup and cap replacement never emit it.
#
# EMISSION LAYERS (one material, one owner)
# hit_material shows, in priority order: the short hit/bleed flash (tween),
# then the persistent glow from _base_glow() (attack telegraph > rescue
# carrier > elite), else nothing. refresh_base_emission() re-applies the
# glow after a state change but never interrupts a running flash; the flash
# tween re-applies it when it ends. Nothing else writes emission, so the
# carrier marker, elite glow, Jackal telegraph and hit flash never fight.
const DEFAULT_DEFINITION := preload("res://data/enemies/walker.tres")
const DEATH_EPSILON := 0.001
const MAX_BLEED_STACKS := 5
const BLEED_TICK_INTERVAL := 0.5
const BLEED_FLASH := Color(0.9, 0.05, 0.05)
const CARRIER_GLOW := Color(0.3, 1.0, 0.35)
const CARRIER_GLOW_ENERGY := 0.9
const MAX_CARRIER_HEALTH_MULTIPLIER := 10.0
const ELITE_GLOW := Color(1.0, 0.76, 0.22)
const ELITE_GLOW_ENERGY := 0.6
# Reaction-critical bound: no data file can make a chaser faster than this
# (the player runs at 8 m/s). Charges have their own bound in ChargeAttack.
const MAX_PURSUIT_SPEED := 6.0
# Numeric overflow guard only (see SpawnBudget.MAX_HEALTH_MULTIPLIER).
const MAX_DIFFICULTY_HEALTH_MULTIPLIER := 1000000.0
signal player_touched(enemy: Node3D)
signal defeated(enemy: Node3D)
signal hazard_requested(definition: HazardDefinition, position: Vector3)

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

# Rescue carrier state (see RESCUE CARRIER above). health_multiplier is set
# by configure_cure_carrier() before _ready() and applied once there.
var is_cure_carrier := false
var health_multiplier: float = 1.0
var carrier_beacon: Node3D
var beacon_tween: Tween

# Director modifiers (see DIRECTOR MODIFIERS). Set by configure_spawn()
# before _ready(); the defaults describe an unscaled, ordinary enemy.
var difficulty_health_multiplier: float = 1.0
var is_elite := false
# XP this kill is worth; -1 = the definition's xp_reward.
var xp_reward_override: int = -1
# Seed for behavior randomness (Jackal circling time/direction), so seeded
# validation runs are reproducible. 0 = randomize.
var behavior_seed: int = 0

# A private material prevents one enemy's flash recoloring the whole crowd.
# Replace the feedback tween on each hit so old callbacks cannot interfere.
@onready var mesh: MeshInstance3D = $MeshInstance3D
var hit_material: StandardMaterial3D
var hit_tween: Tween
# The node squashed by the death animation. The capsule mesh by default; a
# variant that builds its own body (the Jackal) points this at that body.
var visual_root: Node3D
var ground_shadow: MeshInstance3D


func configure_spawn(health_multiplier_value: float, elite: bool, xp_reward: int, seed_value: int = 0) -> void:
	# Called by SpawnDirector BEFORE add_child(); _ready() applies it once.
	# Non-finite or too small multipliers fall back to 1.0 (never healing,
	# never zero health); huge ones hit the numeric overflow guard.
	if is_finite(health_multiplier_value):
		difficulty_health_multiplier = clampf(health_multiplier_value, 1.0, MAX_DIFFICULTY_HEALTH_MULTIPLIER)
	else:
		difficulty_health_multiplier = 1.0
	is_elite = elite
	xp_reward_override = xp_reward
	behavior_seed = seed_value


func get_xp_reward() -> int:
	# The XP this kill awards (SpawnBudget policy; the definition by default).
	if xp_reward_override >= 0:
		return xp_reward_override
	return definition.xp_reward if definition != null else 1


func get_cure_drop_chance() -> float:
	# Deliberately NOT scaled by difficulty or elite status (no loot farming);
	# see DirectorRules "XP / KILL / DROP POLICY".
	return definition.cure_drop_chance if definition != null else 0.0


func can_infect() -> bool:
	# Whether a contact with this enemy may count as a hit right now. The
	# run's contact judge asks every infection source the same question
	# (enemies and HazardField hazards alike).
	return not is_dead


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
	# Pursuit speed is reaction-critical and therefore hard bounded.
	movement_speed = clampf(definition.movement_speed, 0.0, MAX_PURSUIT_SPEED)
	# The carrier multiplier is 1.0 for every ordinary enemy; only the rescue
	# carrier raises it, and it is clamped so it always stays finite. The
	# difficulty multiplier comes from the director (configure_spawn) and is
	# 1.0 for unscaled enemies; both scale this instance only.
	max_health = float(maxi(1, definition.max_health)) * clampf(health_multiplier, 1.0, MAX_CARRIER_HEALTH_MULTIPLIER) \
		* clampf(difficulty_health_multiplier, 1.0, MAX_DIFFICULTY_HEALTH_MULTIPLIER)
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
	visual_root = mesh
	# Variants may add or replace geometry here; they reuse hit_material so
	# the white hit flash still covers their whole body.
	_build_body_visual(radius, height, color)
	ground_shadow = get_node_or_null("GroundShadow") as MeshInstance3D
	if ground_shadow == null:
		ground_shadow = PixelShadows.add_to(self, Vector2(radius * 2.6, radius * 1.7))
	if is_cure_carrier:
		_build_carrier_beacon(height)
	refresh_base_emission()


func _build_body_visual(_radius: float, _height: float, _color: Color) -> void:
	# Hook (see BEHAVIOR AND BODY HOOKS). The shared chaser keeps its capsule.
	pass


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
	var to_player := player.global_position - global_position
	to_player.y = 0.0
	if to_player.length_squared() > despawn_distance * despawn_distance and not _is_despawn_exempt():
		# Distance cleanup does not emit defeated and therefore awards no kill,
		# no XP and no cure drop (and requests no death hazard). A marked
		# rescue carrier is exempt: it keeps walking towards the player, so
		# the one rescue per infection cannot disappear just because the
		# player ran the other way. (Bosses are exempt as well, see
		# _is_despawn_exempt(); they relocate near the player instead.)
		queue_free()
		return
	# The behavior decides where to go; knockback is added on top for every
	# variant, so Stopping Power and Heavy Slash push Jackals and Bloated too.
	var desired := _behavior_velocity(delta, to_player)
	velocity.x = desired.x + knockback_velocity.x
	velocity.z = desired.z + knockback_velocity.z
	knockback_velocity = knockback_velocity.move_toward(Vector3.ZERO, 18.0 * delta)
	_update_player_collision()
	if not is_on_floor():
		velocity += get_gravity() * delta
	# move_and_slide() applies the physics timestep internally.
	move_and_slide()
	_after_move(delta)
	if ground_shadow != null:
		ground_shadow.visible = _ground_shadow_visible()


func _ground_shadow_visible() -> bool:
	return true


func _is_despawn_exempt() -> bool:
	# Hook: true keeps this enemy alive however far away it is.
	# The marked rescue carrier is exempt here; the boss script overrides it.
	return is_cure_carrier


func get_hit_radius_bonus() -> float:
	# Hook: extra metres added to MELEE reach against this enemy,
	# because the melee resolver measures reach to the target's centre.
	# Ordinary enemies (radius about 0.45 m) add nothing; a much wider body
	# (the boss) returns its extra radius so the saber reaches its surface,
	# not its core.
	return 0.0


func _behavior_velocity(_delta: float, to_player: Vector3) -> Vector3:
	# Hook: desired horizontal velocity. The shared chaser walks straight at
	# the player (a zero vector normalizes to zero, so standing on top of the
	# player is safe).
	return to_player.normalized() * movement_speed


func _after_move(_delta: float) -> void:
	# Hook: runs after move_and_slide() (walls, travelled distance, facing).
	pass


func _update_player_collision() -> void:
	# Player ignores enemy bodies, but this enemy normally collides with the
	# player (mask layer 2). During Sand Step that asymmetric collision would
	# push the zombie along in front of the dash and leave it touching at the
	# destination. Temporarily exclude ONLY the body collision while contact
	# protection is active; ContactArea still monitors layer 2 throughout.
	# Restore it after protection so ordinary pursuit keeps its old behavior.
	# Hit immunity is NOT contact protection: an immune player still bumps
	# into zombies (only the dash and its grace window phase through them).
	var collide_with_player := true
	if player.has_method("is_contact_protected"):
		collide_with_player = not player.is_contact_protected()
	if get_collision_mask_value(2) != collide_with_player:
		set_collision_mask_value(2, collide_with_player)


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
	# EnemyDefinition.knockback_resistance reduces the impulse only when
	# nonzero: 0 keeps the full push, while 0.85 keeps just 15 percent.
	# The impulse REPLACES the previous one instead of adding to it, so
	# eleven pellets landing together push no further than a single pellet.
	if not can_take_damage():
		return
	direction.y = 0.0
	if direction.length_squared() < 0.0001:
		return
	var resistance := clampf(definition.knockback_resistance, 0.0, 0.95)
	knockback_velocity = direction.normalized() * clampf(strength * (1.0 - resistance), 0.0, 12.0)


func is_touching_player() -> bool:
	# True while this live enemy's contact area overlaps the player. The
	# contact judge asks this every physics step while the player can
	# be hit (and right when Sand Step protection ends): an enemy that keeps
	# overlapping counts again after the hit immunity, because body_entered
	# would not fire a second time for it.
	if is_dead or not is_instance_valid(player):
		return false
	return $ContactArea.overlaps_body(player)


func take_hit(damage: float = 1.0, from_bleed: bool = false) -> bool:
	# Returns true only when THIS hit killed the enemy. Callers use that to
	# skip knockback/bleed on corpses. Reject invalid damage rather than
	# healing or producing a false hit. The default also keeps simple
	# take_hit() calls useful in editor tests.
	if is_dead or not can_take_damage() or not (damage > 0.0) or not is_finite(damage):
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
	# Variant cleanup (the Jackal hides its lane and frees its attack slot).
	_on_death()
	# The is_dead guard above means each enemy requests its death sound once.
	# A shotgun kill of five Walkers is still limited by the death group cap.
	GameAudio.play_sfx(definition.death_sound)
	# The enemy itself travels with the signal: the arena reads its XP value,
	# its carrier flag and the position where a cure may drop.
	defeated.emit(self)
	# A real death may leave a hazard (the Bloated Zombie's puddle). The
	# is_dead guard makes this exactly ONE request per enemy; HazardField
	# creates the node later, outside this physics/bullet callback.
	if definition.death_hazard != null:
		hazard_requested.emit(definition.death_hazard, global_position)
	# Short visual hit feedback before removal
	_play_hit_feedback(true)
	return true


func _on_death() -> void:
	# Hook (see BEHAVIOR AND BODY HOOKS). Runs once, right after is_dead.
	pass


func apply_bleed(total_damage: float, duration: float, max_stacks: int) -> void:
	# Called by CombatController for a SURVIVING enemy hit by a Bleeding Edge
	# slash. total_damage is spread over ticks every BLEED_TICK_INTERVAL
	# seconds. max_stacks comes from the attack snapshot and is clamped again
	# here, so neither data nor a bug can grow an unbounded stack list.
	if not can_take_damage() or not (total_damage > 0.0) or max_stacks <= 0:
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
	# Suspended (not dropped) while untargetable; see UNTARGETABLE PHASES.
	if bleed_stacks.is_empty() or not can_take_damage():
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
		# (visual_root is the capsule mesh, or a variant's own body node.)
		hit_tween.tween_property(visual_root if visual_root != null else mesh, "scale", Vector3(1.35, 0.5, 1.35), 0.08)
		hit_tween.tween_callback(queue_free)
	else:
		hit_tween.tween_property(hit_material, "emission_energy_multiplier", 0.0, 0.1)
		# Back to the persistent glow (carrier green, elite gold, a Jackal's
		# telegraph), or to no glow at all; see EMISSION LAYERS.
		hit_tween.tween_callback(_apply_base_emission)
	# Node-bound tweens pause with gameplay and are destroyed with the enemy.
	# An upgrade may freeze the flash safely until a card has been chosen.


func _on_body_entered(body: Node3D) -> void:
	# Report of a NEW overlap. The run judges hits by polling
	# is_touching_player() every physics step while the player can be hit
	# (body_entered never repeats for a zombie that simply stays put, and it
	# arrives before the run's cure pickups are checked); this signal is
	# kept for diagnostics and for any future listener.
	if not is_dead and body == player:
		player_touched.emit(self)


# --------------------------------------------------------- rescue carrier --

func configure_cure_carrier(multiplier: float) -> void:
	# Call BEFORE add_child(): _ready() applies the health multiplier and
	# builds the beacon. Clamped so the elite is always finite.
	is_cure_carrier = true
	health_multiplier = clampf(multiplier, 1.0, MAX_CARRIER_HEALTH_MULTIPLIER)


func release_cure_carrier() -> void:
	# The player was cured another way: this Tank no longer carries the
	# guaranteed cure. It keeps its current health (no free kill) but loses
	# the marker, the despawn exemption and the guaranteed drop; from now on
	# it rolls the ordinary Tank drop chance like any other Tank.
	if not is_cure_carrier:
		return
	is_cure_carrier = false
	if beacon_tween != null and beacon_tween.is_valid():
		beacon_tween.kill()
	if is_instance_valid(carrier_beacon):
		carrier_beacon.queue_free()
	carrier_beacon = null
	# Drop the green glow (an elite would keep its gold one).
	refresh_base_emission()


func _base_glow() -> Dictionary:
	# Hook: the persistent emission of this enemy, {"color", "energy"}, or an
	# empty dictionary for none. Variants call super() as their fallback.
	if is_cure_carrier:
		return {"color": CARRIER_GLOW, "energy": CARRIER_GLOW_ENERGY}
	if is_elite:
		return {"color": ELITE_GLOW, "energy": ELITE_GLOW_ENERGY}
	return {}


func refresh_base_emission() -> void:
	# Re-apply the persistent glow after a state change. A running hit flash
	# is left alone: its tween calls _apply_base_emission() when it ends.
	if hit_tween != null and hit_tween.is_valid() and hit_tween.is_running():
		return
	_apply_base_emission()


func _apply_base_emission() -> void:
	if is_dead or hit_material == null:
		return
	var glow := _base_glow()
	if glow.is_empty():
		hit_material.emission_enabled = false
		return
	hit_material.emission_enabled = true
	hit_material.emission = glow["color"]
	hit_material.emission_energy_multiplier = float(glow["energy"])


func _restore_base_emission() -> void:
	# Older name, kept for existing callers/tests.
	refresh_base_emission()


func _build_carrier_beacon(height: float) -> void:
	# A floating green cross above the head, unshaded so it reads in any
	# light. It slowly spins with a node-bound looping tween, which pauses
	# with the game and dies with this enemy.
	carrier_beacon = Node3D.new()
	carrier_beacon.name = "CureBeacon"
	add_child(carrier_beacon)
	carrier_beacon.position = Vector3(0.0, height + 0.8, 0.0)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = CARRIER_GLOW
	for size in [Vector3(0.9, 0.28, 0.28), Vector3(0.28, 0.9, 0.28)]:
		var bar := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = size
		box.material = material
		bar.mesh = box
		bar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		carrier_beacon.add_child(bar)
	beacon_tween = create_tween().set_loops()
	beacon_tween.tween_property(carrier_beacon, "rotation:y", TAU, 1.6).from(0.0)
