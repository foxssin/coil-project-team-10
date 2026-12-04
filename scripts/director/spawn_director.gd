class_name SpawnDirector
extends Node

# ---------------------------------------------------------------------------
# SpawnDirector: the ONE owner of enemy arrivals.
#
# WHAT MOVED HERE FROM arena.gd
# Originally the arena ran a one-shot SpawnTimer whose interval shrank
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
# max_enemies (default from DirectorRules.max_live_enemies, 240) is never
# exceeded, not even by the rescue carrier: at the cap the farthest ordinary
# enemy is removed with remove_child() + queue_free() and emits NOTHING (no
# kill, no XP, no cure drop, no death puddle), exactly like distance cleanup.
# A cap of 1 works: the carrier replaces the single ordinary enemy.
#
# TEST AND FUTURE-EVENT HOOKS
#   spawning_enabled   false stops the NORMAL schedule only (rescue still
#                      works); tests use it for a clean arena.
#   spawn_definition() the same instancing path for scripted spawns (the
#                      boss too); modifiers may carry a "setup" Callable that
#                      runs on the new instance BEFORE it enters the tree.
#   model / to_snapshot()  the seedable SpawnBudget behind the schedule.
#
# BOSS EVENTS
# The BossDirector does not stop this schedule. While an event is active it
# calls set_event_pressure(true, income_scale, live_cap): ordinary income is
# scaled down and ordinary arrivals stop at min(max_enemies -
# reserved_slots, live_cap) live enemies (the boss counts as one), which
# keeps one slot free for the rescue carrier. A crowd that was already
# larger than that is thinned gradually (thin_crowd: farthest off-screen
# ordinary enemies dissolve, no rewards). Each ON/OFF transition discards
# the banked points, the tick phase and the planned pick, so the end of a
# boss fight never releases a saved-up wave. The boss is spawned through
# spawn_definition() with explicit modifiers (never elite, never from a map
# stage) after make_room_for_special() made a slot if the arena was full.
# Neither the rescue nor the boss ever removes the boss or a marked carrier.
#
# TIMED TIMELINE PRESSURE (Timed Survival only; scripts/timed/)
# The TimedEventController calls set_timeline_pressure(hold, income_scale)
# every PLAYING frame (defaults mean "no event"):
#   hold          the normal schedule earns and spends NOTHING (the Runner
#                 ring briefly pauses ordinary arrivals); markers still follow
#                 the camera and the rescue path is untouched
#   income_scale  multiplies ordinary income (the Vulture wave REPLACES part
#                 of the ordinary arrivals instead of stacking on top)
# Like boss pressure, every change discards the bank, tick phase and planned
# pick, so releasing a hold can never spend a saved-up burst. Boss pressure
# and timeline pressure combine (the smaller income wins).
#
# PROTECTED ACTORS
# An enemy with is_event_protected (a required Timed obelisk guardian) is
# treated like the marked rescue carrier and the boss: cap replacement
# (_make_room) and crowd thinning never remove it, and distance cleanup
# exempts it (Enemy._is_despawn_exempt).
#
# AREAS (area travel)
# The arena keeps THIS director (same SpawnBudget instance, RNG, points,
# tick phase and statistics) when the player travels. It only calls:
#   set_map(map)          retarget the stage table. Only the map-dependent,
#                         UNSPENT planned pick is discarded (it may name an
#                         enemy the new map does not use); points, tick phase,
#                         RNG state, live counts and history stay. Stages keep
#                         using the GLOBAL run time (a cistern visit at 4:10
#                         uses the cistern's 240 s stage at once).
#   set_area_bounds(rect) empty rect = the endless desert (the original
#                         marker rule, unchanged draw for draw). A bounded room
#                         validates every candidate: inside the walls (with
#                         SPAWN_WALL_MARGIN), off-screen and at least
#                         min_player_distance (8 m) from the player. At most
#                         MAX_MARKER_TRIES marker draws, then MAX_INTERIOR_TRIES
#                         random points on a ring 8-24 m around the player
#                         (inside the room); if all fail the spawn is
#                         SKIPPED (the normal schedule refunds the pick, the
#                         rescue retries next frame). No unavoidable on-screen
#                         pop, no spawn behind a wall, and never an unbounded
#                         loop, whatever the viewport size.
#   relocate_carrier()    the marked rescue carrier (same node, health and
#                         marker) is moved to a valid spawn point of the new
#                         area instead of being freed or re-created.
# ---------------------------------------------------------------------------

signal enemy_spawned(enemy: Node3D)

# Shared default enemy scene. Variants with an EnemyDefinition.scene (Jackal,
# Bloated) use their own scene, whose script extends enemy.gd.
const ENEMY_SCENE := preload("res://scenes/enemies/enemy.tscn")
# The rescue carrier is an ordinary Tank (same data, same AI) marked by
# Enemy.configure_cure_carrier().
const RESCUE_CARRIER_DEFINITION := preload("res://data/enemies/tank.tres")
const MARKER_HISTORY_LIMIT := 64
# Bounded-area placement (see AREAS).
const MAX_MARKER_TRIES := 6
const MAX_INTERIOR_TRIES := 10
const SPAWN_WALL_MARGIN := 1.5
const OFF_SCREEN_GROW_PIXELS := 40.0
const INTERIOR_RING_WIDTH := 16.0

# Tuning (read-only; SpawnBudget sanitizes a copy).
@export var rules: DirectorRules = preload("res://data/run/standard_director_rules.tres")

var model: SpawnBudget
# Live-enemy cap. Defaults to the SHIPPED cap and is set from the sanitized
# rules (<= DirectorRules.SHIPPED_MAX_LIVE_ENEMIES, 240) in configure(); the
# Cistern pressure lowers it to its tier and restores the shipped surface cap
# on leaving. The setter only enforces the TECHNICAL guard
# (DirectorRules.HARD_MAX_LIVE_ENEMIES, 500) so an isolated research harness
# may raise it explicitly (e.g. to the rejected 300 candidate); no gameplay
# path assigns more than the shipped cap (see DirectorRules LIVE CAPS).
var max_enemies: int = DirectorRules.SHIPPED_MAX_LIVE_ENEMIES:
	set(value):
		max_enemies = clampi(value, 1, DirectorRules.HARD_MAX_LIVE_ENEMIES)
var spawning_enabled := true

# Boss-event pressure (see BOSS EVENTS). Set every PLAYING frame
# by the BossDirector; the defaults mean "no event".
var event_pressure_active := false
var event_income_scale: float = 1.0
var event_live_cap: int = DirectorRules.SHIPPED_MAX_LIVE_ENEMIES
var event_reserved_slots: int = 0
# Ordinary arrivals while an event was active (diagnostics for validation).
var event_arrivals: int = 0
# Enemies removed to make room for a boss (no kill, no XP, no drop).
var enemies_replaced_for_boss: int = 0
# Off-screen ordinary enemies dissolved by thin_crowd() during an event.
var enemies_thinned: int = 0
# Pressure ON/OFF transitions (each one discarded the budget's bank).
var event_transitions: int = 0
# Timed timeline pressure (see TIMED TIMELINE PRESSURE).
var timeline_hold := false
var timeline_income_scale: float = 1.0
var timeline_transitions: int = 0
# Ordinary director steps skipped by a timeline hold (diagnostics).
var timeline_held_steps: int = 0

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

# Run-owned bound on simultaneous specialist attacks (Combat and Identity).
# Handed to every enemy with bind_attack_budget() before it enters the tree;
# it lives exactly as long as this director, i.e. one run.
var attack_budget := SpecialistAttackBudget.new()

# See AREAS: empty rect = unbounded.
var area_bounds: Rect2 = Rect2()
var min_player_distance: float = 8.0
# Diagnostics: bounded placements that found no valid point (skipped).
var bounded_spawn_skips: int = 0
var carriers_relocated: int = 0
var map_retargets: int = 0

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


func set_pacing_scale(scale: float) -> void:
	# RunModePolicy.director_pacing_scale, once after configure() (see
	# SpawnBudget PACING CLOCK). advance() keeps receiving the REAL run time.
	if model != null:
		model.pacing_scale = scale


func get_pacing_time() -> float:
	# The pacing-clock position of the last advance() (diagnostics/tests).
	return model.pacing_time(_elapsed) if model != null else _elapsed


func advance(delta: float, elapsed: float) -> int:
	# One director step, called by Arena._process() ONLY while PLAYING.
	# Returns how many enemies arrived. Markers follow the camera even when
	# spawning is disabled, so scripted spawns stay off-screen too.
	_elapsed = elapsed
	if _spawn_points != null and _camera != null and is_instance_valid(_player):
		_spawn_points.update_positions(_camera, _player.global_position.y)
	if not spawning_enabled or model == null or _enemies == null:
		return 0
	if timeline_hold:
		# See TIMED TIMELINE PRESSURE: no income, no tick, no arrival.
		timeline_held_steps += 1
		return 0
	var cap := get_ordinary_cap()
	var income_scale := event_income_scale if event_pressure_active else 1.0
	income_scale = minf(income_scale, timeline_income_scale)
	var picks := model.advance(delta, elapsed, _enemies.get_child_count(), live_by_id, cap, income_scale)
	var spawned := 0
	for pick in picks:
		# The per-event cap is enforced here too (spawn_definition only knows
		# max_enemies), so a boss event can never be crowded by ordinary adds.
		var enemy: Node3D = null
		if _enemies.get_child_count() < cap:
			enemy = spawn_definition(pick.get("definition", null), pick)
		if enemy == null:
			# No marker / no room after all: return the points to the bank.
			model.refund(pick)
			spawn_failures += 1
		else:
			spawned += 1
			if event_pressure_active:
				event_arrivals += 1
	return spawned


func set_event_pressure(active: bool, income_scale: float = 1.0, live_cap: int = 120, reserved_slots: int = 0) -> void:
	# Called by the BossDirector every PLAYING frame (see BOSS EVENTS). The
	# values are instance-local; the shared DirectorRules are never touched.
	# On every ON/OFF TRANSITION the budget's bank, tick phase and planned
	# pick are discarded, so neither the start nor the end of a boss event
	# can release points that were saved up under the other regime (no
	# stored burst when the boss dies).
	if active != event_pressure_active:
		event_transitions += 1
		if model != null:
			model.points = 0.0
			model.tick_accumulator = 0.0
			model.next_pick = {}
	event_pressure_active = active
	event_income_scale = clampf(income_scale, 0.0, 1.0) if is_finite(income_scale) else 1.0
	event_live_cap = clampi(live_cap, 1, DirectorRules.HARD_MAX_LIVE_ENEMIES)
	event_reserved_slots = clampi(reserved_slots, 0, 4)


func set_timeline_pressure(hold: bool, income_scale: float = 1.0) -> void:
	# See TIMED TIMELINE PRESSURE. Instance-local; rules are never touched.
	var scale := clampf(income_scale, 0.0, 1.0) if is_finite(income_scale) else 1.0
	if hold != timeline_hold or not is_equal_approx(scale, timeline_income_scale):
		timeline_transitions += 1
		if model != null:
			model.points = 0.0
			model.tick_accumulator = 0.0
			model.next_pick = {}
	timeline_hold = hold
	timeline_income_scale = scale


static func is_protected_actor(enemy: Node) -> bool:
	# Never removed by cap replacement or crowd thinning (see PROTECTED ACTORS).
	# Every child of the Enemies container is an enemy.gd instance.
	return enemy.is_in_group(&"bosses") or bool(enemy.is_cure_carrier) or bool(enemy.is_event_protected)


func thin_crowd(max_removals: int, min_distance: float) -> int:
	# While a boss event is active and MORE ordinary enemies live
	# than the event cap allows, remove up to max_removals of the FARTHEST
	# ordinary enemies that are at least min_distance away AND off-screen,
	# so nobody sees them vanish. Exactly like distance cleanup: no kill, no
	# XP, no cure drop, no death puddle. The rescue carrier and the boss are
	# never removed; visible enemies are left for the player to fight.
	if not event_pressure_active or _enemies == null or not is_instance_valid(_player):
		return 0
	var removed := 0
	var cap := get_ordinary_cap()
	var min_sq := min_distance * min_distance
	while removed < max_removals and _enemies.get_child_count() > cap:
		var farthest: Node3D = null
		var best := min_sq
		for enemy in _enemies.get_children():
			if is_protected_actor(enemy) or enemy.is_dead:
				continue
			var offset: Vector3 = enemy.global_position - _player.global_position
			offset.y = 0.0
			var distance := offset.length_squared()
			if distance >= best and _is_off_screen(enemy):
				best = distance
				farthest = enemy
		if farthest == null:
			break
		_enemies.remove_child(farthest)
		farthest.queue_free()
		removed += 1
	enemies_thinned += removed
	return removed


func _is_off_screen(enemy: Node3D) -> bool:
	# Projected body centre outside the viewport grown by 60 px. Without a
	# usable camera (headless edge cases) only the distance rule applies.
	if _camera == null or not _camera.is_inside_tree() or not enemy.is_inside_tree():
		return true
	var point := enemy.global_position + Vector3.UP * 0.9
	if _camera.is_position_behind(point):
		return true
	var rect := _camera.get_viewport().get_visible_rect().grow(60.0)
	return not rect.has_point(_camera.unproject_position(point))


func get_ordinary_cap() -> int:
	# Live-enemy limit for ORDINARY arrivals right now (the boss and the
	# rescue carrier are placed through their own paths and only ever obey
	# max_enemies). Never below 1.
	if not event_pressure_active:
		return max_enemies
	return clampi(mini(max_enemies - event_reserved_slots, event_live_cap), 1, max_enemies)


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
		# A bounded area may find no valid point (null = skip).
		var found: Variant = _find_spawn_position()
		if not (found is Vector3):
			return null
		position = found
	var enemy := _instantiate(definition)
	if enemy == null:
		return null
	enemy.configure_spawn(
		float(modifiers.get("health_multiplier", 1.0)),
		bool(modifiers.get("elite", false)),
		int(modifiers.get("xp_reward", -1)),
		marker_rng.randi())
	# Optional per-spawn setup before _ready() (for example, the boss receives
	# its BossDefinition and stage here). Never present in ordinary picks.
	var setup: Variant = modifiers.get("setup", null)
	if setup is Callable and (setup as Callable).is_valid():
		(setup as Callable).call(enemy)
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


# ----------------------------------------------------------------- areas --

func set_map(map: MapDefinition) -> void:
	# See AREAS: retarget WITHOUT configure()/reset. The SAME
	# SpawnBudget keeps its RNG, bank, tick phase and statistics; only the
	# planned-but-unspent pick (map dependent) is discarded and re-planned
	# from the new map on the next step.
	if model == null:
		return
	if model.map != map:
		map_retargets += 1
	model.map = map
	model.next_pick = {}


func set_area_bounds(bounds: Rect2, player_distance: float = 8.0) -> void:
	area_bounds = bounds
	min_player_distance = maxf(0.0, player_distance) if is_finite(player_distance) else 8.0


func relocate_carrier() -> bool:
	# Area travel: move the SAME marked rescue carrier (health, marker, XP,
	# identity unchanged) to a valid spawn point of the current area. If no
	# ideal point exists this frame it goes to the inside point farthest from
	# the player (never outside the walls, never deleted, never re-created).
	if not has_marked_carrier() or not is_instance_valid(_player):
		return false
	var found: Variant = _find_spawn_position()
	var point: Vector3
	if found is Vector3:
		point = found
	else:
		point = AreaBounds.farthest_inside_point(area_bounds, _player.global_position, SPAWN_WALL_MARGIN) \
			if AreaBounds.is_bounded(area_bounds) else _player.global_position + Vector3(0.0, 0.0, -20.0)
	point.y = _player.global_position.y
	rescue_carrier.global_position = point
	rescue_carrier.velocity = Vector3.ZERO
	rescue_carrier.knockback_velocity = Vector3.ZERO
	carriers_relocated += 1
	return true


func _find_spawn_position() -> Variant:
	# One placement decision (Vector3, or null = skip this spawn).
	# Unbounded (the desert): exactly the original marker rule, one marker
	# draw, so seeded desert sequences are unchanged. Bounded: see AREAS.
	if _spawn_points == null or _spawn_points.get_child_count() == 0 or not is_instance_valid(_player):
		return null
	if not AreaBounds.is_bounded(area_bounds):
		return _next_marker_position()
	for _attempt in range(MAX_MARKER_TRIES):
		var candidate := _next_marker_position()
		if is_valid_bounded_spawn(candidate):
			return candidate
	# Fallback: random points on a ring just beyond the minimum distance
	# (min .. min + INTERIOR_RING_WIDTH metres), so arrivals stay close to the
	# action and a rescue carrier stays reachable even under the 5 s
	# infection floor (8 m/s x 5 s = 40 m > the 24 m outer ring).
	var feet := _player.global_position
	for _attempt in range(MAX_INTERIOR_TRIES):
		var angle := marker_rng.randf() * TAU
		var distance := min_player_distance + marker_rng.randf() * INTERIOR_RING_WIDTH
		var candidate := Vector3(feet.x + cos(angle) * distance, feet.y, feet.z + sin(angle) * distance)
		if is_valid_bounded_spawn(candidate):
			return candidate
	bounded_spawn_skips += 1
	return null


func is_valid_bounded_spawn(point: Vector3) -> bool:
	# Inside the walls (with margin), far enough from the player, off-screen.
	if not AreaBounds.contains(area_bounds, point, SPAWN_WALL_MARGIN):
		return false
	if is_instance_valid(_player):
		var offset := Vector2(point.x - _player.global_position.x, point.z - _player.global_position.z)
		if offset.length() < min_player_distance:
			return false
	return _is_point_off_screen(point + Vector3.UP * 0.9)


func _is_point_off_screen(point: Vector3) -> bool:
	if _camera == null or not _camera.is_inside_tree():
		return true
	if _camera.is_position_behind(point):
		return true
	var rect := _camera.get_viewport().get_visible_rect().grow(OFF_SCREEN_GROW_PIXELS)
	return not rect.has_point(_camera.unproject_position(point))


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
	# Specialists share the run's attack budget (no global owner exists).
	if enemy.has_method("bind_attack_budget"):
		enemy.bind_attack_budget(attack_budget)
	enemy_spawned.emit(enemy)
	var definition: EnemyDefinition = enemy.definition
	var id: StringName = definition.id if definition != null else &"walker"
	live_by_id[id] = int(live_by_id.get(id, 0)) + 1
	# tree_exiting fires once when the enemy leaves (death, cleanup,
	# replacement or scene change), keeping the per-type count exact.
	enemy.tree_exiting.connect(_on_enemy_left.bind(id), CONNECT_ONE_SHOT)
	# Register the body at its actual spawn transform. Adding it at the
	# origin and teleporting afterwards lets early physics recovery/contact
	# callbacks see a body inside the player for one synchronization step.
	enemy.position = _enemies.to_local(spawn_position)
	_enemies.add_child(enemy)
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
	if _spawn_points == null or _spawn_points.get_child_count() == 0:
		return false
	# Find the point FIRST, so a bounded area without a valid
	# point this frame neither replaces an enemy nor creates a node (the
	# arena simply retries next frame).
	var found: Variant = _find_spawn_position()
	if not (found is Vector3) or not _make_room_for_rescue():
		return false
	var carrier_definition := RESCUE_CARRIER_DEFINITION
	if model != null and model.map != null and model.map.rescue_enemy != null:
		carrier_definition = model.map.rescue_enemy
	if carrier_definition.is_boss_definition():
		return false
	var enemy := _instantiate(carrier_definition)
	if enemy == null:
		return false
	enemy.configure_cure_carrier(_rescue_health_multiplier)
	# Difficulty scaling is capped for the rescue (DirectorRules
	# rescue_health_scale_cap); never elite; base Tank XP (xp -1).
	var scale := model.rescue_health_multiplier(_elapsed) if model != null else 1.0
	enemy.configure_spawn(scale, false, -1, marker_rng.randi())
	_add_enemy(enemy, found)
	rescue_carrier = enemy
	rescue_carriers_spawned += 1
	return true


func _make_room_for_rescue() -> bool:
	# Keep max_enemies a hard cap: replace the farthest ordinary enemy rather
	# than exceeding it. remove_child() frees the slot immediately (queue_free
	# alone would still count until the end of the frame). The removed enemy
	# emits nothing, exactly like distance cleanup: no kill, XP, drop or puddle.
	var removed := _make_room()
	enemies_replaced_for_rescue += maxi(0, removed)
	return removed >= 0


func make_room_for_special() -> bool:
	# The boss uses the same replacement rule as the rescue
	# carrier when it must emerge into a full arena. Returns true when a slot
	# is free now.
	if _enemies == null or _player == null:
		return false
	var removed := _make_room()
	enemies_replaced_for_boss += maxi(0, removed)
	return removed >= 0


func _make_room() -> int:
	# Shared replacement loop. Returns how many ordinary enemies were removed,
	# or -1 when the cap could not be met (nothing replaceable is left). A
	# marked carrier and a boss (group "bosses", alive or collapsing) are
	# NEVER removed, so a rescue can never evict the boss and the boss can
	# never evict the rescue. Everything else follows the ordinary
	# replacement rule.
	var removed := 0
	var guard := _enemies.get_child_count()
	while _enemies.get_child_count() >= max_enemies and guard > 0:
		guard -= 1
		var farthest: Node3D = null
		var best := -1.0
		for enemy in _enemies.get_children():
			if is_protected_actor(enemy):
				continue
			var distance: float = (enemy.global_position - _player.global_position).length_squared()
			if distance > best:
				best = distance
				farthest = enemy
		if farthest == null:
			return -1
		_enemies.remove_child(farthest)
		farthest.queue_free()
		removed += 1
	return removed if _enemies.get_child_count() < max_enemies else -1
