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
# Those stacks are PRIMARY bleed (bleed_stacks; the scythe applied them). A
# bleeding kill may hand its remaining primary budget to nearby enemies
# (CombatController + scripts/combat/bleed_spread.gd); recipients store it as
# INHERITED bleed (inherited_bleed: at most MAX_INHERITED_BLEED entries, each
# an exact per-tick schedule with its own tick timer, so the remaining tick
# count and timing are conserved). Inherited ticks are attributed
# INHERITED_BLEED: they never spread again and never count as a scythe kill.
#
# DAMAGE ATTRIBUTION (scripts/combat/damage_source.gd)
# take_attributed_hit(damage, kind) is take_hit() plus an explicit source
# kind; the kind of the killing hit is stored in death_cause BEFORE `defeated`
# fires, and a death that may spread snapshots its remaining primary bleed in
# death_bleed_residue. The run consumes both exactly once
# (CombatController.on_kill_accepted, guarded by death_procs_claimed).
#
# HEAVY IMPACT (scripts/combat/impact_context.gd)
# A pellet that hits this enemy while it SURVIVES and accepts real knockback
# arms it (arm_impact). While it still carries that knockback, the first
# eligible enemy body among its own slide contacts (the same loop that offers
# the harmless neighbour nudge) takes the trigger's impact damage, once per
# source and target, at most 3 per trigger. It disarms on proc, when the
# knockback has decayed, on death and on leaving the tree.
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
# arena reads get_xp_reward() / cure_drop_chance and the death position
# from it, so every kill is rewarded exactly once through ONE signal (there
# is no second "reward" event to keep in sync): its XP becomes one Mutation
# Shard at that position, paid on collection. Distance cleanup still frees
# the enemy without emitting defeated: no shard, no XP, no drop.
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
#   is_grounded()                          physically on the sand right now
#   _passes_enemy_bodies()                 committed charge: pass other enemies
#   is_hit_layer_enabled()                 capsule visible to bullet rays
#   accepts_body_shove()                   may a walking push move it now?
# Knockback, bleed, body collisions and shoves, the Sand Step phasing,
# distance cleanup, hit flash and the death squash stay here, so they work
# for every variant. The boss (scripts/enemies/dune_abomination.gd) is such a
# variant; it also overrides can_infect()/can_take_damage() while underground.
#
# BODY COLLISIONS (rules and layers: scripts/physics/body_contacts.gd)
# The ONE capsule is both bullet target and solid body. Every physics step
# _update_body_collision() derives its layer/mask bits from the hooks above:
#   present  = alive and is_grounded()   layer ENEMY_PRESENT (16): blocks and
#              is blocked by the player, even during a committed charge
#   solid    = present and not _passes_enemy_bodies()   layer/mask ENEMY_BODY
#              (8): blocks other enemies and is blocked by them
# An airborne Vulture, a buried Scorpion and an emerging/burrowed boss are
# not present: they never block the player or other bodies, while their
# damage phases (can_take_damage/can_infect) are unchanged. Death clears every
# bit at once. Walking pushes arrive through receive_body_shove() as a
# bounded pending velocity consumed by THIS body's own move_and_slide (so it
# only moves when it has room) and are never passed on; only weapon
# knockback is offered, weakly and bounded, to the enemies it bumps into.
# Variants override the hooks, never this physics step.
#
# CROWD MOTION REST (performance; shared by every rest-capable variant)
# In a jammed crowd most distant pursuers press into a neighbour every step
# and move nowhere, yet each move_and_slide costs several native queries.
# Such a body RESTS its motion query only:
#   - eligible: _allows_crowd_rest() (ordinary chasers; specialists and
#     bosses return false and never rest), solid (is_body_active), on the
#     floor, at least CROWD_REST_MIN_PLAYER_DISTANCE from the player, no
#     knockback, no pending shove and no pending overlap release;
#   - a rest begins after CROWD_REST_STALL_STEPS consecutive resolved steps
#     that touched a wall/body (is_on_wall) and made less than
#     CROWD_REST_PROGRESS of the requested progress. _begin_crowd_rest()
#     records every anchor first (origin, heading to the player, up to
#     CROWD_REST_MAX_BLOCKERS blocking enemies by INSTANCE ID); pressing on
#     the player never rests;
#   - while resting: _behavior_velocity() (AI, phase and attack clocks),
#     bleed ticks, the body bits, _after_move() and the ContactArea run
#     every step; velocity is zero and NO motion is banked (a retry is one
#     ordinary step, never a catch-up teleport). The tick rate is unchanged;
#   - it wakes at the latest after CROWD_REST_MAX_SECONDS (<= 100 ms, the
#     retries are staggered per instance) and immediately (next step) when it
#     stops being eligible, a weapon hit, knockback or an accepted shove
#     arrives (wake_crowd_motion), it was moved, the player's direction
#     turned by about 20 degrees, or a recorded blocker died, left, started
#     phasing or moved away. Then the full native solver (and its
#     depenetration) runs again. Nothing scans the crowd; nothing is pooled.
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
const BODY := preload("res://scripts/physics/body_contacts.gd")
# Bounded cache of IMMUTABLE render meshes shared by equal enemy parts (see
# scripts/presentation/shared_geometry.gd). Variants inherit this constant.
# Never resize a mesh obtained from it; materials stay private per enemy.
const SharedGeometry := preload("res://scripts/presentation/shared_geometry.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ImpactContext := preload("res://scripts/combat/impact_context.gd")
const DEATH_EPSILON := 0.001
const MAX_BLEED_STACKS := 5
const BLEED_TICK_INTERVAL := 0.5
# Inherited (spread) bleed entries one enemy may hold at once. A full enemy is
# simply not an eligible recipient, so no budget is ever overwritten.
const MAX_INHERITED_BLEED := 3
# Longest inherited schedule accepted (ticks): bounded memory per entry.
const MAX_INHERITED_TICKS := 12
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
# Pending BODY shove (see BODY COLLISIONS): set by receive_body_shove(),
# consumed and cleared by the next physics step. Never weapon knockback.
var body_shove_velocity := Vector3.ZERO
# Diagnostics for validation (never read by gameplay).
var body_shoves_received: int = 0
var knockback_transfers: int = 0
# Temporary exceptions with a player this body became solid inside of.
var _body_release: BODY.OverlapRelease = BODY.OverlapRelease.new()
var _body_present_last := false

# CROWD MOTION REST (see the header section of the same name).
# Longest time between two motion queries of a resting body (<= 100 ms).
const CROWD_REST_MAX_SECONDS := 0.1
# Nearby combat never rests (metres, planar).
const CROWD_REST_MIN_PLAYER_DISTANCE := 3.0
# Consecutive blocked, no-progress steps before a rest begins.
const CROWD_REST_STALL_STEPS := 2
# "No progress": planar displacement below this share of the request.
const CROWD_REST_PROGRESS := 0.2
# Wake when the direction to the player turned by more than ~20 degrees.
const CROWD_REST_WAKE_HEADING_DOT := 0.94
# Wake when something moved THIS body (teleport, relocation), metres.
const CROWD_REST_WAKE_DRIFT := 0.1
# Wake when a recorded blocker moved this far (metres), died or left.
const CROWD_REST_BLOCKER_DRIFT := 0.15
const CROWD_REST_MAX_BLOCKERS := 2
# Slide iterations for rest-capable (ordinary) bodies. Jammed bodies spend
# every iteration; specialists and bosses keep the engine default.
const CROWD_MAX_SLIDES := 4
# Remaining skipped steps of the ACTIVE rest; 0 = awake (every wake check is
# gated on this, so no anchor is ever read before a rest initialised it).
var _crowd_retry := 0
var _crowd_stalled := 0
var _crowd_rest_ticks := 5
var _crowd_rest_origin := Vector3.ZERO
var _crowd_rest_heading := Vector3.ZERO
var _crowd_blocker_ids: Array[int] = []
var _crowd_blocker_spots: Array[Vector3] = []
# Diagnostics (benchmarks/validation; never read by gameplay).
var crowd_motion_queries := 0
var crowd_rest_steps := 0
var crowd_rests_started := 0
var crowd_wakes := 0

# The contact Area3D, resolved once. The contact judge polls
# is_touching_player() on every live enemy every physics step while the player
# can be hit (240 x 60 Hz); this avoids a NodePath lookup per poll. Same node,
# same overlaps_body() answer.
@onready var _contact_area: Area3D = $ContactArea


# Active PRIMARY bleed stacks: each entry is {"per_tick": float,
# "ticks_left": int} plus an optional "spread": int (the recipients its
# payload allows on death). All stacks share one tick timer, so the cost per
# enemy is one countdown.
var bleed_stacks: Array[Dictionary] = []
var bleed_tick_timer: float = 0.0
# Total bleed damage this enemy has received (diagnostics for validation).
var bleed_damage_taken: float = 0.0
# INHERITED bleed (see BLEED): {"schedule": PackedFloat64Array (damage per
# remaining tick, next first), "index": int, "timer": float}.
var inherited_bleed: Array[Dictionary] = []
var inherited_bleed_taken: float = 0.0

# DAMAGE ATTRIBUTION (see header). _incoming_cause is only set for the
# duration of one take_attributed_hit() call.
var _incoming_cause: int = DamageSource.NONE
var death_cause: int = DamageSource.NONE
# {"schedule": PackedFloat64Array, "timer": float, "spread": int,
# "radius": float} or empty; consumed once by take_bleed_residue().
var death_bleed_residue: Dictionary = {}
# Set by the run when it consumed this death's procs (duplicate guard).
var death_procs_claimed := false

# HEAVY IMPACT (see header): the armed trigger context, or null.
var _impact_context: ImpactContext = null
# Diagnostics (validation; never read by gameplay).
var impact_procs_dealt: int = 0
var impact_arms: int = 0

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
# A REQUIRED event actor (set by its producer before add_child, never by the
# director): exempt from distance cleanup, cap replacement and crowd thinning,
# exactly like the marked rescue carrier. Its kill stays an ordinary kill.
var is_event_protected := false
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
	# Initial body bits from the hooks (an airborne Vulture or an emerging
	# boss starts non-solid). Overlap release waits for the first physics
	# step: the director sets the spawn position after add_child().
	_refresh_body_collision()
	# CROWD MOTION REST budget from the real tick rate: at most
	# CROWD_REST_MAX_SECONDS between two motion queries (5 skipped steps at 60 Hz).
	_crowd_rest_ticks = maxi(1, int(floorf(CROWD_REST_MAX_SECONDS * float(Engine.physics_ticks_per_second) + 0.0001)) - 1)
	if _allows_crowd_rest():
		max_slides = CROWD_MAX_SLIDES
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

	# PackedScene instances can share mesh/shape resources. Never resize the
	# scene's own capsule (a new Tank would resize existing Walkers). The
	# RENDER capsule is immutable after sizing, so every enemy with the same
	# (scene capsule, radius, height) gets ONE cached, pre-sized duplicate;
	# its surface material is overridden per enemy below. The COLLISION shapes
	# stay private duplicates per enemy (physics is outside this pass).
	mesh.mesh = SharedGeometry.capsule_from(mesh.mesh as CapsuleMesh, radius, height)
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
	# variant, so Heavy Impact pellets and the scythe push Jackals and Bloated too.
	var desired := _behavior_velocity(delta, to_player)
	# A pending body shove (BODY COLLISIONS). The part of the pursuit that
	# presses back into the pusher is dropped for this step: the pusher's body
	# would block it anyway, and keeping it would cancel the shove.
	var shove := _consume_body_shove()
	if shove != Vector3.ZERO:
		var away := shove.normalized()
		var pressing := desired.dot(away)
		if pressing < 0.0:
			desired -= away * pressing
	var knock := knockback_velocity
	velocity.x = desired.x + knock.x + shove.x
	velocity.z = desired.z + knock.z + shove.z
	knockback_velocity = knockback_velocity.move_toward(Vector3.ZERO, 18.0 * delta)
	_update_body_collision(delta)
	if not is_on_floor():
		velocity += get_gravity() * delta
	# CROWD MOTION REST: only the native motion query of a blocked, distant
	# pursuer is deferred; the behavior step above, bleed, phases and the
	# contact area ran normally this step.
	if _resolve_motion_now(to_player, knock, shove):
		var before := global_position
		var requested := Vector2(velocity.x, velocity.z).length() * delta
		move_and_slide()
		crowd_motion_queries += 1
		_record_crowd_motion(to_player, knock, shove, before, requested)
		# Only weapon knockback, never a received shove, can nudge a neighbour
		# (and, when armed, deal one Heavy Impact).
		_transfer_knockback_contacts(knock)
		if _impact_context != null and (is_dead or knockback_velocity.length() < BODY.KNOCKBACK_TRANSFER_MIN_SPEED):
			# The shove is over (or the body died from an impact elsewhere).
			_impact_context = null
	else:
		# Resting: the body stays exactly where it is and NOTHING is banked
		# (the skipped step's motion is simply not requested). The zero
		# velocity is the truth for visuals reading it (it is not moving).
		crowd_rest_steps += 1
		velocity = Vector3.ZERO
	_after_move(delta)
	if ground_shadow != null:
		ground_shadow.visible = _ground_shadow_visible()


# ------------------------------------------------------ crowd motion rest --

func _allows_crowd_rest() -> bool:
	# Hook: specialists and bosses return false, so their phase and committed
	# motions (charges, dives, burrows) always resolve at full rate.
	return true


func is_crowd_resting() -> bool:
	return _crowd_retry > 0


func wake_crowd_motion() -> void:
	# Ends an active rest at once: the NEXT physics step resolves motion.
	# Called for weapon hits, knockback and accepted shoves; harmless when
	# awake. Only resets counters (safe inside physics/bullet callbacks).
	if _crowd_retry > 0:
		crowd_wakes += 1
	_crowd_retry = 0
	_crowd_stalled = 0


func _crowd_rest_eligible(to_player: Vector3, knock: Vector3, shove: Vector3) -> bool:
	# May this body rest at all right now? Nearby combat, impulses, phases,
	# falling and pending overlap releases always resolve immediately.
	return _allows_crowd_rest() and is_body_active() and is_on_floor() \
		and to_player.length_squared() >= CROWD_REST_MIN_PLAYER_DISTANCE * CROWD_REST_MIN_PLAYER_DISTANCE \
		and knock.length_squared() <= 0.0001 and shove.length_squared() <= 0.0001 \
		and _body_release.is_empty()


func _resolve_motion_now(to_player: Vector3, knock: Vector3, shove: Vector3) -> bool:
	# Awake bodies always resolve. Wake checks run ONLY inside an active rest,
	# whose anchors (origin, heading, blockers) _begin_crowd_rest() set.
	if _crowd_retry <= 0:
		return true
	if not _crowd_rest_eligible(to_player, knock, shove) or _crowd_rest_disturbed(to_player):
		wake_crowd_motion()
		return true
	_crowd_retry -= 1
	return false


func _crowd_rest_disturbed(to_player: Vector3) -> bool:
	# Something changed since the rest began: we were moved, the player is
	# now in another direction, or a recorded blocker died, left, started
	# phasing (charge, take-off, burrow) or moved away (a gap may be open).
	if global_position.distance_squared_to(_crowd_rest_origin) > CROWD_REST_WAKE_DRIFT * CROWD_REST_WAKE_DRIFT:
		return true
	if BODY.flat_direction(to_player).dot(_crowd_rest_heading) < CROWD_REST_WAKE_HEADING_DOT:
		return true
	for index in range(_crowd_blocker_ids.size()):
		var blocker := instance_from_id(_crowd_blocker_ids[index]) as Node3D
		if blocker == null or not blocker.is_inside_tree() or not bool(blocker.call("is_body_active")):
			return true
		if blocker.global_position.distance_squared_to(_crowd_blocker_spots[index]) \
				> CROWD_REST_BLOCKER_DRIFT * CROWD_REST_BLOCKER_DRIFT:
			return true
	return false


func _record_crowd_motion(to_player: Vector3, knock: Vector3, shove: Vector3, before: Vector3, requested: float) -> void:
	# After a resolved step: count consecutive blocked, no-progress steps.
	# is_on_wall() covers body and wall contacts without allocating
	# collision objects; those are only read when a rest actually begins.
	if requested < 0.001 or not _crowd_rest_eligible(to_player, knock, shove):
		_crowd_stalled = 0
		return
	var progress := Vector2(global_position.x - before.x, global_position.z - before.z).length()
	if not is_on_wall() or progress >= requested * CROWD_REST_PROGRESS:
		_crowd_stalled = 0
		return
	_crowd_stalled += 1
	if _crowd_stalled >= CROWD_REST_STALL_STEPS:
		_begin_crowd_rest(to_player)


func _begin_crowd_rest(to_player: Vector3) -> void:
	# Initialise EVERY anchor before the rest becomes active.
	_crowd_blocker_ids.clear()
	_crowd_blocker_spots.clear()
	for index in range(mini(get_slide_collision_count(), BODY.MAX_SLIDE_SCAN)):
		if _crowd_blocker_ids.size() >= CROWD_REST_MAX_BLOCKERS:
			break
		var contact := get_slide_collision(index)
		if absf(contact.get_normal().y) >= 0.5:
			continue
		var other := contact.get_collider() as Node3D
		if other == null or other == self:
			continue
		if other == player:
			# Pressing on the player is combat, never a rest.
			_crowd_stalled = 0
			return
		if other.has_method("is_body_active"):
			_crowd_blocker_ids.append(other.get_instance_id())
			_crowd_blocker_spots.append(other.global_position)
	_crowd_rest_origin = global_position
	_crowd_rest_heading = BODY.flat_direction(to_player)
	# Stagger the retry (by instance) so a jammed ring never wakes in one
	# burst; the gap between two queries is at most _crowd_rest_ticks + 1.
	_crowd_retry = maxi(1, _crowd_rest_ticks - posmod(get_instance_id(), mini(3, _crowd_rest_ticks)))
	crowd_rests_started += 1


func _ground_shadow_visible() -> bool:
	return true


func _is_despawn_exempt() -> bool:
	# Hook: true keeps this enemy alive however far away it is.
	# The marked rescue carrier and a REQUIRED event actor (is_event_protected,
	# e.g. a Timed Survival obelisk guardian) are exempt here; the boss script
	# overrides it.
	return is_cure_carrier or is_event_protected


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


# ------------------------------------------------------- body collisions --

func is_grounded() -> bool:
	# Hook: is the body physically on the sand right now? Airborne, buried
	# and emerging/burrowed phases return false (variants override).
	return true


func is_body_present() -> bool:
	# Alive and grounded: blocks the player and is blocked by it.
	return not is_dead and is_grounded()


func _passes_enemy_bodies() -> bool:
	# Hook: true during a COMMITTED motion that must follow its telegraphed
	# lane through a crowd (Jackal and boss charges). Walls and the player
	# still stop it; other enemies neither block it nor are pushed by it.
	return false


func is_body_active() -> bool:
	# Solid in the crowd: blocks other enemies and is blocked by them.
	return is_body_present() and not _passes_enemy_bodies()


func is_hit_layer_enabled() -> bool:
	# Hook: whether bullet rays (layer value 4) see this capsule. Untargetable
	# phases keep it and are skipped through can_take_damage(); only a boss
	# underground removes it.
	return true


func accepts_body_shove() -> bool:
	# Hook: may a walking push (player or knocked neighbour) move this body
	# now? Committed attack phases refuse it so telegraphs stay honest.
	return is_body_active()


func get_body_radius() -> float:
	return definition.radius if definition != null else 0.45


func get_body_shove_resistance() -> float:
	return clampf(definition.body_shove_resistance, 0.0, 1.0) if definition != null else 0.5


func get_body_shove_max_speed() -> float:
	return clampf(definition.body_shove_max_speed, 0.0, BODY.MAX_SHOVE_SPEED) if definition != null else 3.5


func get_body_mass() -> float:
	return clampf(definition.body_mass, 0.1, 50.0) if definition != null else 1.0


func receive_body_shove(push: Vector3, _source: Node = null) -> float:
	# A walking body offers `push` (m/s). Resistance scales it, the data cap
	# bounds it, and the result is PENDING until this body's own next
	# move_and_slide, which moves it only if there is room. Returns the speed
	# accepted (0 = refused: dead, airborne, buried, attacking or immovable).
	# This is never knockback: no damage, bleed, stagger or proc follows.
	if is_dead or not accepts_body_shove():
		return 0.0
	push.y = 0.0
	var speed := push.length()
	if not is_finite(speed) or speed < 0.0001:
		return 0.0
	var resistance := get_body_shove_resistance()
	var cap := get_body_shove_max_speed()
	if resistance >= 1.0 or cap <= 0.0:
		return 0.0
	var accepted := minf(speed * (1.0 - resistance), cap)
	body_shove_velocity = (body_shove_velocity + push / speed * accepted).limit_length(cap)
	body_shoves_received += 1
	# A pending shove is resolved by the very next step, never by a rest.
	wake_crowd_motion()
	return accepted


func _consume_body_shove() -> Vector3:
	var shove := body_shove_velocity
	body_shove_velocity = Vector3.ZERO
	if not accepts_body_shove():
		return Vector3.ZERO
	shove.y = 0.0
	return shove


func _transfer_knockback_contacts(knock: Vector3) -> void:
	# A weapon-knocked enemy that bumps into other enemies offers each of
	# at most MAX_KNOCKBACK_CONTACTS a small, capped BODY shove (never
	# knockback). Neighbours only accept it through their own resistance and
	# room; they never pass it on. Cheap: only its own slide contacts.
	var planar := Vector3(knock.x, 0.0, knock.z)
	if planar.length() < BODY.KNOCKBACK_TRANSFER_MIN_SPEED:
		return
	var count := mini(get_slide_collision_count(), BODY.MAX_SLIDE_SCAN)
	var handled := 0
	for index in range(count):
		if handled >= BODY.MAX_KNOCKBACK_CONTACTS:
			break
		var collision := get_slide_collision(index)
		var other := collision.get_collider() as Node
		if other == null or other == self or other == player or not other.has_method("receive_body_shove"):
			continue
		var normal := BODY.flat_direction(collision.get_normal())
		if normal == Vector3.ZERO:
			continue
		var into := -planar.dot(normal)
		if into <= 0.0:
			continue
		handled += 1
		if _impact_context != null:
			_try_impact(other)
		var offer := minf(into * BODY.KNOCKBACK_TRANSFER_FRACTION, BODY.KNOCKBACK_TRANSFER_MAX_SPEED) \
			* BODY.mass_factor(get_body_mass(), float(other.get_body_mass()))
		if float(other.receive_body_shove(-normal * offer, self)) > 0.0:
			knockback_transfers += 1


# ---------------------------------------------------------- heavy impact --

func arm_impact(context: ImpactContext) -> bool:
	# Called by a pellet right after it knocked this SURVIVOR back. Only real,
	# accepted knockback arms (a telegraphing boss or an untargetable phase
	# refuses knockback and therefore stays unarmed). A newer trigger's
	# context replaces an older one; one source procs once per trigger.
	if context == null or is_dead or not can_take_damage():
		return false
	if knockback_velocity.length() < BODY.KNOCKBACK_TRANSFER_MIN_SPEED:
		return false
	if not context.can_arm(get_instance_id()):
		return false
	_impact_context = context
	impact_arms += 1
	return true


func is_impact_armed() -> bool:
	return _impact_context != null


func _try_impact(other: Node) -> void:
	# `other` is a slide contact this knocked body pressed into (a wall or the
	# player never reaches here). Eligible: a live, damageable enemy body.
	if not other.has_method("take_attributed_hit") or not other.has_method("can_take_damage"):
		return
	if bool(other.get("is_dead")) or not bool(other.call("can_take_damage")):
		return
	var context := _impact_context
	var result := context.claim(get_instance_id(), other.get_instance_id())
	if result == ImpactContext.CLAIM_TARGET_USED or result == ImpactContext.CLAIM_SELF:
		# Not eligible for THIS trigger; a later contact may still be.
		return
	_impact_context = null
	if result != ImpactContext.CLAIM_OK:
		return
	impact_procs_dealt += 1
	# Flat damage only: no knockback, bleed, crit or proc of any kind.
	other.call("take_attributed_hit", context.damage, DamageSource.IMPACT)


func _update_body_collision(delta: float) -> void:
	# One physics-step entry point for every variant (see BODY COLLISIONS).
	var present := is_body_present()
	if present and not _body_present_last:
		# Became solid (spawned, landed, surfaced, risen): never pop a player
		# standing inside us; phase through them until separated.
		_release_player_overlap()
	elif not present and _body_present_last:
		_body_release.clear()
	_body_present_last = present
	if not _body_release.is_empty():
		_body_release.update(self, get_body_radius(), delta)
	_refresh_body_collision()


func _release_player_overlap() -> void:
	if not is_instance_valid(player) or not (player is CollisionObject3D) or not player.is_inside_tree():
		return
	var reach := get_body_radius() + BODY.body_radius_of(player) - BODY.OverlapRelease.SEPARATION_TOLERANCE
	if BODY.planar_distance(global_position, player.global_position) < reach:
		_body_release.add(self, player as CollisionObject3D)


func _refresh_body_collision() -> void:
	# Layer/mask bits from the hooks; written only when they change.
	if is_dead:
		return
	var solid := is_body_active()
	var layer := 0
	if is_hit_layer_enabled():
		layer |= BODY.ENEMY_HIT
	if is_body_present():
		layer |= BODY.ENEMY_PRESENT
	if solid:
		layer |= BODY.ENEMY_BODY
	var mask := BODY.WORLD
	if solid:
		mask |= BODY.ENEMY_BODY
	if _collides_with_player_now():
		mask |= BODY.PLAYER
	if collision_layer != layer:
		collision_layer = layer
	if collision_mask != mask:
		collision_mask = mask


func _collides_with_player_now() -> bool:
	# Sand Step (dash + grace) phases through every enemy body: during contact
	# protection this body ignores the player (and the player ignores layer
	# ENEMY_PRESENT), so the zombie is neither shoved along by the dash nor left
	# blocking. ContactArea still monitors the player throughout. Hit
	# immunity is NOT contact protection: an immune player still bumps.
	if not is_body_present() or not is_instance_valid(player):
		return false
	if player.has_method("is_contact_protected") and player.is_contact_protected():
		return false
	return true


func get_body_release_count() -> int:
	return _body_release.size()


func _update_player_collision() -> void:
	# Older name, kept for existing callers: the bits now follow every hook.
	_refresh_body_collision()


func _exit_tree() -> void:
	# Despawn, cap replacement, area clean-up and teardown: drop temporary
	# exceptions while both RIDs are still valid. Variants call super().
	# An armed Heavy Impact never survives leaving the arena.
	_body_release.clear()
	_impact_context = null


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
	# Knockback is resolved by the very next step (CROWD MOTION REST).
	wake_crowd_motion()


func is_touching_player() -> bool:
	# True while this live enemy's contact area overlaps the player. The
	# contact judge asks this every physics step while the player can
	# be hit (and right when Sand Step protection ends): an enemy that keeps
	# overlapping counts again after the hit immunity, because body_entered
	# would not fire a second time for it.
	if is_dead or not is_instance_valid(player):
		return false
	var area := _contact_area if _contact_area != null else get_node_or_null(^"ContactArea") as Area3D
	return area != null and area.overlaps_body(player)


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
	else:
		# A weapon hit is nearby combat: resolve motion on the next step.
		wake_crowd_motion()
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
	# DAMAGE ATTRIBUTION: record the killing kind and, for a death that may
	# spread, the remaining PRIMARY bleed, BEFORE `defeated` fires.
	death_cause = _incoming_cause
	if DamageSource.may_spread_bleed(death_cause):
		death_bleed_residue = _primary_bleed_residue()
	bleed_stacks.clear()
	inherited_bleed.clear()
	_impact_context = null

	# Guard immediately, before listeners react and before animation ends.
	# Disable body collisions now so the corpse does not block more shots,
	# the player or other enemies (BODY COLLISIONS), and drop any pending
	# shove or temporary exception.
	is_dead = true
	velocity = Vector3.ZERO
	body_shove_velocity = Vector3.ZERO
	collision_layer = 0
	collision_mask = 0
	_body_present_last = false
	_body_release.clear()
	# Monitoring changes must be deferred if physics is flushing queries.
	# Contact callbacks are also protected by is_dead in the meantime.
	$ContactArea.set_deferred("monitoring", false)
	# Variant cleanup (the Jackal hides its lane and frees its attack slot).
	_on_death()
	# The is_dead guard above means each enemy requests its death sound once.
	# A shotgun kill of five Walkers is still limited by the death group cap.
	GameAudio.play_sfx(definition.death_sound)
	# The enemy itself travels with the signal: the arena reads its XP value
	# (dropped as a Mutation Shard here), its carrier flag and the position
	# where a cure may drop.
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


func take_attributed_hit(damage: float, kind: int) -> bool:
	# take_hit() with an explicit DamageSource kind (see DAMAGE ATTRIBUTION).
	# Goes through the (possibly overridden) take_hit, so every phase rule of
	# a variant still decides. Bleed kinds are proc-free bleed damage.
	_incoming_cause = kind
	var killed := take_hit(damage, DamageSource.is_bleed(kind))
	_incoming_cause = DamageSource.NONE
	return killed


func take_bleed_residue() -> Dictionary:
	# The run consumes the death's remaining primary bleed exactly once.
	var residue := death_bleed_residue
	death_bleed_residue = {}
	return residue


func _primary_bleed_residue() -> Dictionary:
	# Remaining PRIMARY bleed as one exact schedule: entry i is the damage of
	# the (i+1)-th future tick, `timer` the seconds until the first of them
	# (the shared tick timer). Stacks never applied with a spread allowance
	# (spread 0) do not spread. Inherited bleed is never part of it.
	var spread := 0
	var longest := 0
	for stack in bleed_stacks:
		spread = maxi(spread, int(stack.get("spread", 0)))
		longest = maxi(longest, int(stack["ticks_left"]))
	if spread <= 0 or longest <= 0:
		return {}
	var schedule := PackedFloat64Array()
	schedule.resize(mini(longest, MAX_INHERITED_TICKS))
	schedule.fill(0.0)
	var radius := 0.0
	for stack in bleed_stacks:
		radius = maxf(radius, float(stack.get("radius", 0.0)))
		for index in range(mini(int(stack["ticks_left"]), schedule.size())):
			schedule[index] += float(stack["per_tick"])
	return {"schedule": schedule, "timer": clampf(bleed_tick_timer, 0.0, BLEED_TICK_INTERVAL),
		"spread": spread, "radius": radius}


func apply_bleed(total_damage: float, duration: float, max_stacks: int, spread_targets: int = 0,
		spread_radius: float = 0.0) -> void:
	# Called by CombatController for a SURVIVING enemy hit by a Bleeding Edge
	# slash. total_damage is spread over ticks every BLEED_TICK_INTERVAL
	# seconds. max_stacks comes from the attack snapshot and is clamped again
	# here, so neither data nor a bug can grow an unbounded stack list.
	# spread_targets/radius: the snapshot's death-spread allowance (0 = none).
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
	var stack := {"per_tick": total_damage / float(ticks), "ticks_left": ticks}
	if spread_targets > 0:
		stack["spread"] = clampi(spread_targets, 0, 3)
		stack["radius"] = maxf(0.0, spread_radius)
	bleed_stacks.append(stack)


func can_receive_inherited_bleed() -> bool:
	return not is_dead and can_take_damage() and inherited_bleed.size() < MAX_INHERITED_BLEED


func receive_inherited_bleed(schedule: PackedFloat64Array, timer: float) -> bool:
	# One spread transfer (CombatController / bleed_spread.gd). The schedule
	# is kept EXACTLY (no rounding, no extra tick, no compression): entry i
	# lands at timer + i * BLEED_TICK_INTERVAL from now. Refused (false) when
	# untargetable or full, so the caller can pick another recipient.
	if not can_receive_inherited_bleed() or schedule.is_empty():
		return false
	var kept := schedule.slice(0, MAX_INHERITED_TICKS)
	inherited_bleed.append({"schedule": kept, "index": 0,
		"timer": clampf(timer, 0.0001, BLEED_TICK_INTERVAL) if is_finite(timer) else BLEED_TICK_INTERVAL})
	return true


func get_inherited_bleed_remaining() -> float:
	# Damage still owed by inherited entries (validation reads it).
	var total := 0.0
	for entry in inherited_bleed:
		var schedule: PackedFloat64Array = entry["schedule"]
		for index in range(int(entry["index"]), schedule.size()):
			total += schedule[index]
	return total


func flash_bleed_transfer() -> void:
	# A short dark-red pulse on THIS enemy's private material (no sound).
	if not is_dead and hit_material != null:
		_play_hit_feedback(false, BLEED_FLASH)


func get_bleed_stack_count() -> int:
	return bleed_stacks.size()


func _update_bleed(delta: float) -> void:
	# Suspended (not dropped) while untargetable; see UNTARGETABLE PHASES.
	if (bleed_stacks.is_empty() and inherited_bleed.is_empty()) or not can_take_damage():
		return
	if not bleed_stacks.is_empty():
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
		take_attributed_hit(tick_damage, DamageSource.PRIMARY_BLEED)
		if is_dead:
			return
	if not inherited_bleed.is_empty():
		_update_inherited_bleed(delta)


func _update_inherited_bleed(delta: float) -> void:
	# Each inherited entry keeps its own timer (exact timing of the dead
	# source). All ticks due this step are dealt as ONE proc-free hit.
	var due := 0.0
	for entry in inherited_bleed:
		var schedule: PackedFloat64Array = entry["schedule"]
		var timer := float(entry["timer"]) - delta
		var index := int(entry["index"])
		var guard := 0
		while timer <= 0.0 and index < schedule.size() and guard < 16:
			guard += 1
			due += schedule[index]
			index += 1
			timer += BLEED_TICK_INTERVAL
		entry["timer"] = timer
		entry["index"] = index
	var remaining: Array[Dictionary] = []
	for entry in inherited_bleed:
		if int(entry["index"]) < (entry["schedule"] as PackedFloat64Array).size():
			remaining.append(entry)
	inherited_bleed = remaining
	if due > 0.0:
		inherited_bleed_taken += due
		take_attributed_hit(due, DamageSource.INHERITED_BLEED)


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
