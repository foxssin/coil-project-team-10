extends RefCounted

# ---------------------------------------------------------------------------
# BODY CONTACTS: the one home of the physical body rules between the player
# and enemies. Preloaded (never a global class) by scripts/player/player.gd
# and scripts/enemies/enemy.gd; every variant inherits the enemy side.
#
# NO SECOND HITBOX
# The enemy capsule (CollisionShape3D in enemy.tscn) is the bullet target AND
# the solid body; only its layer bits change. The ContactArea (infection) is
# untouched: it stays radius + 0.05, so a body pressed against the player
# still overlaps it and the run's contact poll keeps judging infection.
#
# LAYERS (bit values)
#   WORLD       1   floor, walls, cacti
#   PLAYER      2   the player's capsule
#   ENEMY_HIT   4   targetable enemy capsules (bullet rays use 1 | 4)
#   ENEMY_BODY  8   CROWD-SOLID enemy capsules (enemy vs enemy): alive,
#                   grounded (is_grounded()) and not in a committed
#                   pass-through motion (a Jackal/boss charge, see
#                   Enemy._passes_enemy_bodies()).
#   ENEMY_PRESENT 16 PLAYER-FACING presence: alive and grounded, INCLUDING a
#                   charging Jackal/boss. Independent of 8, so a charge phases
#                   through the crowd but never through the player.
# The same ONE capsule carries 4, 8 and 16; only the bits change.
# MASKS
#   player      WORLD | ENEMY_PRESENT. ENEMY_PRESENT is dropped while Sand
#               Step protection (dash + grace) is active; WORLD never is, so
#               the dash phases through bodies but never through walls. The
#               restore overlap query (player.gd) uses ENEMY_PRESENT too.
#   enemy       WORLD, + ENEMY_BODY while crowd-solid, + PLAYER while present
#               (grounded, alive) and the player is not contact protected.
#   bullets     WORLD | ENEMY_HIT (1 | 4) only: body bits never affect shots.
# Airborne (Vulture), buried (Scorpion) and rising/burrowed (boss) phases have
# neither 8 nor 16. A dead enemy has layer 0 and mask 0 at once (take_hit).
#
# SHOVES (bounded, data driven, never recursive)
# Godot character bodies never push each other; they block. Movement through
# a crowd is therefore explicit and bounded:
#   - after its move_and_slide the PLAYER offers each blocking enemy (at most
#     MAX_PLAYER_SHOVE_CONTACTS slide contacts) the part of its walking
#     velocity that pressed into it;
#   - an enemy carrying WEAPON knockback offers the same to at most
#     MAX_KNOCKBACK_CONTACTS enemies it bumps into, scaled by
#     KNOCKBACK_TRANSFER_FRACTION, capped at KNOCKBACK_TRANSFER_MAX_SPEED and
#     by mass_factor(). This is a body shove, never knockback: the neighbour
#     takes no damage, no bleed, no stagger and no procs.
# The receiver (Enemy.receive_body_shove) scales the offer by its
# EnemyDefinition.body_shove_resistance (1 = immovable: Tank, Bloated, bosses),
# caps it by body_shove_max_speed and stores it as a PENDING velocity that its
# own next move_and_slide consumes. So a shoved body moves only if it has room:
# a wall or another body behind it stops it, and the pusher stays blocked.
# A received shove is never passed on (only knockback_velocity is
# transferred), so a crowded line stops the player instead of being pushed as
# a train, and a knocked enemy moves at most its direct neighbours a little.
# Nothing here scans all enemies: every step looks only at its own slide
# contacts.
#
# OVERLAP RELEASE (no pops)
# A body can become solid while already overlapping the player: a Vulture
# landing, a Scorpion surfacing, a boss rising, or Sand Step protection
# ending inside a zombie. Physics recovery would then shove the player out.
# Instead OverlapRelease adds a mutual collision exception for exactly those
# bodies (at most MAX_ENTRIES), released as soon as they no longer overlap,
# when either body stops being present, or after RELEASE_TIMEOUT. Contact
# infection is unaffected: areas ignore collision exceptions.
# ---------------------------------------------------------------------------

const WORLD := 1
const PLAYER := 2
const ENEMY_HIT := 4
const ENEMY_BODY := 8
# Player-facing presence is independent of crowd phasing during charges.
const ENEMY_PRESENT := 16

# Slide collisions scanned per step (move_and_slide reports at most
# max_slides = 6; floor contacts may occupy some of them), and the most
# ENEMY contacts acted on per step.
const MAX_SLIDE_SCAN := 6
const MAX_PLAYER_SHOVE_CONTACTS := 4
const MAX_KNOCKBACK_CONTACTS := 2
# Absolute bound on any body shove speed (m/s), whatever the data says.
const MAX_SHOVE_SPEED := 6.0
# Knockback below this speed is not transferred to neighbours (m/s).
const KNOCKBACK_TRANSFER_MIN_SPEED := 0.75
# Share of the pressing knockback offered to a neighbour, and its cap (m/s).
# Weapon knockback starts at <= 12 m/s and decays at 18 m/s^2, so a neighbour
# is offered at most 2 m/s for well under a second: a small, bounded nudge.
const KNOCKBACK_TRANSFER_FRACTION := 0.35
const KNOCKBACK_TRANSFER_MAX_SPEED := 2.0


static func flat_direction(vector: Vector3) -> Vector3:
	# Horizontal unit vector, or ZERO for a (near) vertical one.
	var planar := Vector3(vector.x, 0.0, vector.z)
	if planar.length_squared() < 0.0001:
		return Vector3.ZERO
	return planar.normalized()


static func mass_factor(source_mass: float, target_mass: float) -> float:
	# 1.0 for equal or lighter targets, falling towards 0 for heavy ones.
	var source := maxf(source_mass, 0.01)
	var target := maxf(target_mass, 0.01)
	return clampf(2.0 * source / (source + target), 0.0, 1.0)


static func planar_distance(a: Vector3, b: Vector3) -> float:
	return OverlapRelease.planar_distance(a, b)


static func body_radius_of(node: Node) -> float:
	return OverlapRelease.radius_of(node)


static func is_present(node: Node) -> bool:
	return OverlapRelease.present(node)


# One owner's bounded list of temporary mutual collision exceptions.
# Self-contained (its helpers live here) so it never depends on how inner
# classes resolve the outer script's functions.
class OverlapRelease extends RefCounted:
	const MAX_ENTRIES := 8
	# Released at the latest after this many seconds (physics then separates
	# whatever still overlaps, a bounded recovery).
	const RELEASE_TIMEOUT := 3.0
	const SEPARATION_TOLERANCE := 0.02
	# {"node": WeakRef, "owner_rid": RID, "rid": RID, "age": float}
	var entries: Array[Dictionary] = []
	# Diagnostics (validation reads them; gameplay never does).
	var added_total: int = 0
	var released_total: int = 0

	static func planar_distance(a: Vector3, b: Vector3) -> float:
		return Vector2(a.x - b.x, a.z - b.z).length()

	static func radius_of(node: Node) -> float:
		if node != null and is_instance_valid(node) and node.has_method("get_body_radius"):
			return float(node.get_body_radius())
		return 0.45

	static func present(node: Node) -> bool:
		# Alive and physically on the ground (players are always present).
		if node == null or not is_instance_valid(node) or not node.is_inside_tree():
			return false
		if node.has_method("is_body_present"):
			return bool(node.is_body_present())
		return true

	func size() -> int:
		return entries.size()

	func is_empty() -> bool:
		return entries.is_empty()

	func has_body(other: Node) -> bool:
		if other == null:
			return false
		for entry in entries:
			if (entry["node"] as WeakRef).get_ref() == other:
				return true
		return false

	func add(owner: CollisionObject3D, other: CollisionObject3D) -> bool:
		if owner == null or other == null or owner == other or not is_instance_valid(other):
			return false
		if entries.size() >= MAX_ENTRIES or has_body(other):
			return false
		var owner_rid := owner.get_rid()
		var other_rid := other.get_rid()
		# Both directions: physics engines check either body's list, and the
		# other body's own move_and_slide must not recover out of us either.
		PhysicsServer3D.body_add_collision_exception(owner_rid, other_rid)
		PhysicsServer3D.body_add_collision_exception(other_rid, owner_rid)
		entries.append({"node": weakref(other), "owner_rid": owner_rid, "rid": other_rid, "age": 0.0})
		added_total += 1
		return true

	func update(owner: Node3D, owner_radius: float, delta: float) -> void:
		# Called from the owner's physics step; bounded by MAX_ENTRIES.
		for index in range(entries.size() - 1, -1, -1):
			var entry: Dictionary = entries[index]
			entry["age"] = float(entry["age"]) + maxf(delta, 0.0)
			var other := (entry["node"] as WeakRef).get_ref() as Node3D
			var keep := other != null and float(entry["age"]) < RELEASE_TIMEOUT
			if keep and not (present(other) and present(owner)):
				keep = false
			if keep:
				var reach := owner_radius + radius_of(other) - SEPARATION_TOLERANCE
				if planar_distance(owner.global_position, other.global_position) >= reach:
					keep = false
			if not keep:
				_remove(index)

	func clear() -> void:
		for index in range(entries.size() - 1, -1, -1):
			_remove(index)

	func _remove(index: int) -> void:
		var entry: Dictionary = entries[index]
		var owner_rid: RID = entry["owner_rid"]
		var other_rid: RID = entry["rid"]
		if owner_rid.is_valid():
			PhysicsServer3D.body_remove_collision_exception(owner_rid, other_rid)
		# A freed body took its own exception list with it; only a live one
		# still needs this direction removed.
		var other := (entry["node"] as WeakRef).get_ref() as Node
		if other != null and is_instance_valid(other) and other_rid.is_valid():
			PhysicsServer3D.body_remove_collision_exception(other_rid, owner_rid)
		entries.remove_at(index)
		released_total += 1
