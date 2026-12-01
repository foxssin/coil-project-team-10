class_name SpawnDirector
extends Node

# ---------------------------------------------------------------------------
# SpawnDirector: the ONE owner of enemy arrivals (package 2).
#
# WHAT MOVED HERE FROM arena.gd
# Before package 2 the arena ran a one-shot SpawnTimer whose interval shrank
# every 30 s down to a floor, picked a marker, chose a variant and also
# spawned, replaced and released the rescue carrier. All of that now lives
# here, and the SpawnTimer node is gone (there is no second spawn system):
#   - the normal spawn schedule: SpawnBudget (scripts/director/
#     spawn_budget.gd), a points budget that is advanced by THIS node;
#   - the random spawn-marker choice (twelve viewport-relative markers under
#     SpawnPoints, jittered along their edge, never the same marker twice in
#     a row) and the instancing of the right enemy scene;
#   - per-instance difficulty modifiers (health multiplier, elite flag, XP)
#     handed to Enemy.configure_spawn() BEFORE add_child(); the shared
#     EnemyDefinition resources are never modified;
#   - the rescue carrier: spawning it (one per infection episode, decided by
#     RunState), making room at the live cap by replacing the farthest
#     ordinary enemy, reusing a rescue cure that is still on the ground, and
#     releasing the marker when the player is cured another way.
#
# WHAT STAYS IN THE ARENA
# Run flow, kills/XP, cure pickups and drops, contact hits, hazards and the
# result screen. The arena calls this node at well-defined points:
#   _ready()                    configure(...)
#   _process() while PLAYING    provide_rescue(...) then advance(delta, time)
#   enemy killed                forget_carrier(enemy) for the marked carrier
#   infection cleared           release_rescue_carrier()
# and listens to enemy_spawned(enemy) to connect the enemy's signals
# (player_touched, defeated, hazard_requested). Because advance() is only
# called while PLAYING, pause/upgrade/result screens freeze the director
# completely: no income, no ticks, no arrivals.
#
# HARD CAPS
# max_enemies (default from DirectorRules.max_live_enemies, 80) is never
# exceeded, not even by the rescue carrier: at the cap the farthest ordinary
# enemy is removed with remove_child() + queue_free() and emits NOTHING (no
# kill, no XP, no cure drop, no death puddle), exactly like distance cleanup.
# A cap of 1 works: the carrier replaces the single ordinary enemy.
#
# TEST AND FUTURE-EVENT HOOKS
#   spawning_enabled   false stops the NORMAL schedule only (rescue still
#                      works); a future boss event can use it, tests use it
#                      for a clean arena.
#   spawn_definition() the same instancing path for scripted spawns.
#   model / to_snapshot()  the seedable SpawnBudget behind the schedule.
# ---------------------------------------------------------------------------

signal enemy_spawned(enemy: Node3D)

# Shared default enemy scene. Variants with an EnemyDefinition.scene (Jackal,
# Bloated) use their own scene, whose script extends enemy.gd.
const ENEMY_SCENE := preload("res://scenes/enemy.tscn")
# The rescue carrier is an ordinary Tank (same data, same AI) marked by
# Enemy.configure_cure_carrier().
const RESCUE_CARRIER_DEFINITION := preload("res://data/enemies/tank.tres")
const MARKER_HISTORY_LIMIT := 64

# Tuning (read-only; SpawnBudget sanitizes a copy).
@export var rules: DirectorRules = preload("res://data/run/standard_director_rules.tres")

var model: SpawnBudget
# Live-enemy hard cap. Set from the rules in configure(); validation may
# lower it (Arena.max_enemies forwards here). Always clamped to 1..120.
var max_enemies: int = 80:
	set(value):
		max_enemies = clampi(value, 1, DirectorRules.HARD_MAX_LIVE_ENEMIES)
var spawning_enabled := true

# The marked rescue carrier (null when none). See RESCUE CARRIER in arena.gd.
var rescue_carrier: Node3D = null
# Diagnostics (read by validation, never by gameplay).
var rescue_carriers_spawned: int = 0
var enemies_replaced_for_rescue: int = 0
var spawned_count: int = 0
var spawn_failures: int = 0
# Marker indices used, newest last (capped), to verify "no immediate repeat".
var marker_history: Array[int] = []

# Remember the last marker to avoid consecutive spawns at the same point.
var last_spawn_index: int = -1
# Marker choice, edge jitter and per-enemy behavior seeds. Separate from the
# model's RNG so marker draws never shift the enemy sequence.
var marker_rng := RandomNumberGenerator.new()
# Live enemies per definition ID (for EnemyDefinition.max_alive). Kept up to
# date with each spawned enemy's tree_exiting signal.
var live_by_id: Dictionary = {}

var _player: Node3D
var _camera: Camera3D
var _spawn_points: Node3D
var _enemies: Node3D
var _rescue_health_multiplier: float = 2.0
var _elapsed: float = 0.0


func configure(player: Node3D, camera: Camera3D, spawn_points: Node3D, enemies: Node3D,
		map: MapDefinition, seed_value: int = 0, rescue_health_multiplier: float = 2.0) -> void:
	# Called once by Arena._ready(). seed_value 0 randomizes (like the other
	# Arena seeds); a fixed seed reproduces both the enemy sequence (model)
	# and the marker sequence (marker_rng).
	_player = player
	_camera = camera
	_spawn_points = spawn_points
	_enemies = enemies
	_rescue_health_multiplier = rescue_health_multiplier
	model = SpawnBudget.new(rules, map, seed_value)
	max_enemies = model.rules.max_live_enemies
	if seed_value != 0:
		# Derived, different stream for markers; still fully reproducible.
		marker_rng.seed = seed_value * 7919 + 17
	else:
		marker_rng.randomize()


func advance(delta: float, elapsed: float) -> int:
	# One director step, called by Arena._process() ONLY while PLAYING.
	# Returns how many enemies arrived. Markers follow the camera even when
	# spawning is disabled, so scripted spawns stay off-screen too.
	_elapsed = elapsed
	if _spawn_points != null and _camera != null and is_instance_valid(_player):
		_spawn_points.update_positions(_camera, _player.global_position.y)
	if not spawning_enabled or model == null or _enemies == null:
		return 0
	var picks := model.advance(delta, elapsed, _enemies.get_child_count(), live_by_id, max_enemies)
	var spawned := 0
	for pick in picks:
		var enemy := spawn_definition(pick.get("definition", null), pick)
		if enemy == null:
			# No marker / no room after all: return the points to the bank.
			model.refund(pick)
			spawn_failures += 1
		else:
			spawned += 1
	return spawned


func spawn_definition(definition: EnemyDefinition, modifiers: Dictionary = {}, at_position: Variant = null) -> Node3D:
	# The single instancing path (normal schedule, scripted spawns, tests).
	# modifiers: {"health_multiplier", "elite", "xp_reward"} from SpawnBudget;
	# missing keys mean "unscaled". at_position null = random off-screen marker.
	# Returns null (and spawns nothing) at the live cap or without markers.
	if _enemies == null or _enemies.get_child_count() >= max_enemies:
		return null
	var position: Vector3
	if at_position is Vector3:
		position = at_position
	else:
		if _spawn_points == null or _spawn_points.get_child_count() == 0:
			return null
		position = _next_marker_position()
	var enemy := _instantiate(definition)
	if enemy == null:
		return null
	enemy.configure_spawn(
		float(modifiers.get("health_multiplier", 1.0)),
		bool(modifiers.get("elite", false)),
		int(modifiers.get("xp_reward", -1)),
		marker_rng.randi())
	_add_enemy(enemy, position)
	return enemy


func get_difficulty_level() -> int:
	# HUD "Difficulty" number (time based, endless, separate from char level).
	if model == null:
		return 1
	return model.difficulty_level(_elapsed)


func live_enemy_count() -> int:
	return _enemies.get_child_count() if _enemies != null else 0


func to_snapshot() -> Dictionary:
	# Model state plus the marker memory (for deterministic tests).
	var data := model.to_snapshot() if model != null else {}
	data["last_spawn_index"] = last_spawn_index
	data["marker_rng_state"] = marker_rng.state
	return data


# --------------------------------------------------------------- markers --

func _next_marker_position() -> Vector3:
	var index := _choose_spawn_index()
	last_spawn_index = index
	marker_history.append(index)
	if marker_history.size() > MARKER_HISTORY_LIMIT:
		marker_history.remove_at(0)
	# The helper projects a jittered screen-edge point through the camera.
	return _spawn_points.get_spawn_position(index, _camera, _player.global_position.y, marker_rng)


func _choose_spawn_index() -> int:
	# Choose a marker uniformly except the one used immediately before.
	var count := _spawn_points.get_child_count()
	if count <= 1:
		return 0
	if last_spawn_index < 0:
		return marker_rng.randi_range(0, count - 1)
	# Draw from one fewer entry, then skip the excluded index. This avoids
	# retry loops and gives every other marker the same probability.
	var index := marker_rng.randi_range(0, count - 2)
	return index + 1 if index >= last_spawn_index else index


# -------------------------------------------------------------- instancing --

func _instantiate(definition: EnemyDefinition) -> Node3D:
	# Behavior variants bring their own scene (script extends enemy.gd); the
	# definition must be assigned BEFORE add_child so _ready() can build it.
	var scene: PackedScene = ENEMY_SCENE
	if definition != null and definition.scene != null:
		scene = definition.scene
	var instance := scene.instantiate()
	# Data-driven variants may be assigned the wrong PackedScene or have a
	# script that failed to load. Reject and free that unattached instance
	# instead of calling missing methods and leaking a body on every tick.
	if not instance is Node3D or not instance.has_method("configure_spawn") or not instance.has_signal("defeated"):
		instance.free()
		return null
	var enemy := instance as Node3D
	enemy.definition = definition
	return enemy


func _add_enemy(enemy: Node3D, spawn_position: Vector3) -> void:
	# Shared by ordinary arrivals and the rescue carrier. The arena connects
	# the enemy's context signals in its enemy_spawned handler (before the
	# enemy enters the tree), so every enemy reports hits, kills and hazard
	# requests the same way.
	enemy.player = _player
	enemy_spawned.emit(enemy)
	var definition: EnemyDefinition = enemy.definition
	var id: StringName = definition.id if definition != null else &"walker"
	live_by_id[id] = int(live_by_id.get(id, 0)) + 1
	# tree_exiting fires once when the enemy leaves (death, cleanup,
	# replacement or scene change), keeping the per-type count exact.
	enemy.tree_exiting.connect(_on_enemy_left.bind(id), CONNECT_ONE_SHOT)
	_enemies.add_child(enemy)
	enemy.global_position = spawn_position
	spawned_count += 1


func _on_enemy_left(id: StringName) -> void:
	live_by_id[id] = maxi(0, int(live_by_id.get(id, 0)) - 1)


# ---------------------------------------------------------- rescue carrier --

func provide_rescue(rescue_pickup_available: bool) -> bool:
	# Called by the arena while RunState.needs_rescue() is true. Returns true
	# when this episode HAS its rescue: a rescue cure still lying on the
	# ground (reused, no new carrier), a marked carrier that is still alive,
	# or a carrier spawned right now. False means "retry next frame" (no
	# spawn marker, or no ordinary enemy could be replaced at the cap).
	if rescue_pickup_available or has_marked_carrier():
		return true
	return _spawn_rescue_carrier()


func has_marked_carrier() -> bool:
	return is_instance_valid(rescue_carrier) and rescue_carrier.is_cure_carrier and not rescue_carrier.is_dead


func get_marked_carrier() -> Node3D:
	return rescue_carrier if has_marked_carrier() else null


func forget_carrier(enemy: Node3D) -> void:
	# The marked carrier was killed; the arena drops its guaranteed cure.
	if enemy == rescue_carrier:
		rescue_carrier = null


func release_rescue_carrier() -> void:
	# The player is no longer infected: the carrier loses its marker and its
	# guaranteed cure but keeps its health (see Enemy.release_cure_carrier).
	# Safe to call repeatedly.
	if is_instance_valid(rescue_carrier):
		rescue_carrier.release_cure_carrier()
	rescue_carrier = null


func _spawn_rescue_carrier() -> bool:
	if _spawn_points == null or _spawn_points.get_child_count() == 0 or not _make_room_for_rescue():
		return false
	var enemy := _instantiate(RESCUE_CARRIER_DEFINITION)
	if enemy == null:
		return false
	enemy.configure_cure_carrier(_rescue_health_multiplier)
	# Difficulty scaling is capped for the rescue (DirectorRules
	# rescue_health_scale_cap); never elite; base Tank XP (xp -1).
	var scale := model.rescue_health_multiplier(_elapsed) if model != null else 1.0
	enemy.configure_spawn(scale, false, -1, marker_rng.randi())
	_add_enemy(enemy, _next_marker_position())
	rescue_carrier = enemy
	rescue_carriers_spawned += 1
	return true


func _make_room_for_rescue() -> bool:
	# Keep max_enemies a hard cap: replace the farthest ordinary enemy rather
	# than exceeding it. remove_child() frees the slot immediately (queue_free
	# alone would still count until the end of the frame). The removed enemy
	# emits nothing, exactly like distance cleanup: no kill, XP, drop or puddle.
	var guard := _enemies.get_child_count()
	while _enemies.get_child_count() >= max_enemies and guard > 0:
		guard -= 1
		var farthest: Node3D = null
		var best := -1.0
		for enemy in _enemies.get_children():
			if enemy.is_cure_carrier:
				continue
			var distance: float = (enemy.global_position - _player.global_position).length_squared()
			if distance > best:
				best = distance
				farthest = enemy
		if farthest == null:
			return false
		_enemies.remove_child(farthest)
		farthest.queue_free()
		enemies_replaced_for_rescue += 1
	return _enemies.get_child_count() < max_enemies
