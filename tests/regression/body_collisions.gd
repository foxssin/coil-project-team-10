extends SceneTree

# ---------------------------------------------------------------------------
# BODY COLLISIONS: real physics contacts between the player and enemies and
# among enemies (scripts/physics/body_contacts.gd, enemy.gd BODY COLLISIONS,
# player.gd BODY COLLISIONS).
#
#   data         per-variant shove data, layers, the shipped 240 cap (both
#                areas) versus the rejected 300 candidate and the technical
#                500 guard, no enemy-id matches or copied physics loops in
#                common movement code
#   heavy        Tank, Bloated, Dune Abomination, Thirsting Saint block the
#                walking player and are never moved by it
#   pushable     Walker, Runner, Scarab yield with real resistance, bounded by
#                their data cap, without weapon knockback, and stop at once
#   weak/light   Jackal and surfaced Scorpion barely move; a grounded Vulture
#                moves lightly; a telegraphing Jackal is never moved
#   lines/walls  a crowded line stops the player (no train), a wall and a
#                narrow corridor stop a pushed body; the player still escapes
#   separation   overlapping spawns separate; nobody overlaps the player
#   knockback    a knocked enemy nudges a light neighbour a bounded little,
#                never transfers knockback, damage or procs, never recurses,
#                and heavy neighbours stay put
#   phases       airborne Vulture, buried Scorpion and an emerging/burrowed
#                boss never block the player or other bodies; landing or
#                surfacing on the player never pops it; damage phases intact
#   Sand Step    phases through bodies (never walls), restores blocking, and
#                ending inside a body neither pops nor hides the contact
#   death        a dead enemy stops blocking in the same step
#   crowds       surrounding pressure never moves the player; pushing out is
#                slowed and bounded; Sand Step escapes
#   charges      a Jackal charge follows its lane through a crowd; circling
#                never shoves the player
#   arena        a blocked zombie still infects through the real contact
#                poll, a real bullet kill rewards once and clears the body
#   presence     ENEMY_PRESENT (16) stops a MOVING player at a charging Jackal
#                or boss while ENEMY_BODY (8) is dropped so the charge phases
#                through the crowd; bullets still use 4; airborne/buried
#                phases have no 16; the Sand Step restore query finds 16
#   crowd rest   a blocked distant pursuer really reduces its native motion
#                queries; bleed and AI clocks still tick; a removed blocker or
#                wall opens the path within 100 ms; shoves/knockback wake it
#                for the next step; near the player and specialists never rest
#   stress       240 real actors (the shipped cap, NOT the 300 research
#                candidate or the technical 500 guard) through real physics
#                frames
#
# Physics runs only through real physics frames (await physics_frame); this
# suite never calls _physics_process or move_and_slide itself. Movement input
# is Input.action_press/release on the real move actions; every press is
# released again. The isolated sandbox scene (floor, walls, the real
# player.tscn and enemy scenes) keeps geometry deterministic; the real arena
# covers the run pipeline and the 240-actor gameplay smoke.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/body_collisions.gd
# Prints "BODY COLLISIONS checks=N failures=M"; exits 1 on failure.
# GameInput, GameLocale, GameAudio and GameProgress leases are taken before
# the first scene, so no preference or profile is written; the real profile's
# existence and modification time are compared before and after.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PLAYER_SCENE := "res://scenes/player/player.tscn"
const ENEMY_SCENE := "res://scenes/enemies/enemy.tscn"
const BODY := preload("res://scripts/physics/body_contacts.gd")
# enemy.gd references autoload globals (GameAudio, ...). A top-level preload
# would compile it while the SceneTree script itself is being compiled, BEFORE
# the CLI autoloads exist ("Identifier not found: GameAudio"). Load it only at
# runtime, after run() has started (see _enemy_constant).
const ENEMY_SCRIPT_PATH := "res://scripts/enemies/enemy.gd"
# The same applies to SpawnDirector (it preloads enemy.tscn): never reference
# the class name statically here; load the script at runtime instead.
const DIRECTOR_SCRIPT_PATH := "res://scripts/director/spawn_director.gd"
const WALKER := "res://data/enemies/walker.tres"
const RUNNER := "res://data/enemies/runner.tres"
const SCARAB := "res://data/enemies/scarab.tres"
const JACKAL := "res://data/enemies/jackal.tres"
const SCORPION := "res://data/enemies/burrowing_scorpion.tres"
const VULTURE := "res://data/enemies/carrion_vulture.tres"
const TANK := "res://data/enemies/tank.tres"
const BLOATED := "res://data/enemies/bloated.tres"
const ABOMINATION := "res://data/enemies/dune_abomination.tres"
const SAINT := "res://data/enemies/thirsting_saint.tres"
const REAL_PROFILE := "user://profiles/local/profile.json"
const MOVE_ACTIONS: Array[StringName] = [&"move_left", &"move_right", &"move_forward", &"move_back"]
const CHARACTER_PISTOL := 0
const CHARACTER_REAPER := 1
const PLAYER_RADIUS := 0.45
# Slack for "touching" (safe margins, solver tolerance).
const TOUCH_SLACK := 0.06

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var sandbox: Node3D
var player: CharacterBody3D
# Free walking speed measured in the sandbox (m/s).
var baseline_speed := 8.0
# Push distances per variant id (filled by the push tests, compared later).
var pushed := {}


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(maxi(count, 0)):
		await physics_frame


# Reads a named integer constant from the real enemy script, loaded lazily
# after the autoloads are ready. A missing script or constant is a FAILED check
# (never a silent default), so the constant-value comparisons stay meaningful.
# A missing value returns -1, which can never equal a real slide count.
func _enemy_int_constant(constant_name: String) -> int:
	var script: Script = load(ENEMY_SCRIPT_PATH) as Script
	check(script != null, "the enemy script loads at runtime")
	if script == null:
		return -1
	var constants: Dictionary = script.get_script_constant_map()
	check(constants.has(constant_name) and typeof(constants.get(constant_name)) == TYPE_INT,
		"enemy.gd defines the integer %s" % constant_name)
	if not constants.has(constant_name) or typeof(constants.get(constant_name)) != TYPE_INT:
		return -1
	return int(constants[constant_name])


func steps(seconds: float) -> int:
	return int(ceilf(seconds * float(Engine.physics_ticks_per_second)))


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var profile_before := _real_profile_stamp()
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	_test_data_and_architecture()
	await _test_free_walk()
	await _test_heavy_blocks()
	await _test_pushable()
	await _test_weak_and_light()
	await _test_line_and_corridor()
	await _test_enemy_separation()
	await _test_knockback_transfer()
	await _test_airborne_and_buried()
	await _test_boss_phases()
	await _test_sand_step()
	await _test_death_cleanup()
	await _test_crowd_pressure()
	await _test_charges_and_circles()
	await _test_presence_layer()
	await _test_crowd_rest()
	await _test_arena_contact_and_rewards()
	await _test_stress_standard_cap()
	release_moves()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	check(_real_profile_stamp() == profile_before, "the real progress profile is untouched")
	await create_timer(0.3, true, false, true).timeout
	print("BODY COLLISIONS checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)


# ------------------------------------------------------------- helpers --

func _real_profile_stamp() -> String:
	if not FileAccess.file_exists(REAL_PROFILE):
		return "missing"
	return "present:%d" % FileAccess.get_modified_time(REAL_PROFILE)


func planar(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func has_bits(value: int, bits: int) -> bool:
	return (value & bits) == bits


func release_moves() -> void:
	for action: StringName in MOVE_ACTIONS:
		Input.action_release(action)


func walk(action: StringName, seconds: float) -> void:
	Input.action_press(action)
	await physics(steps(seconds))
	release_moves()
	await physics(2)


func new_sandbox(character: int = CHARACTER_PISTOL, boxes: Array = []) -> void:
	# A flat floor, optional wall boxes [centre, size] on world layer 1, and
	# the real player scene at the origin.
	release_moves()
	paused = false
	session.selected_character = character
	session.selected_mode = 0
	var scene := Node3D.new()
	scene.name = "BodyCollisionSandbox"
	_add_box(scene, "Floor", Vector3(0.0, -0.2, 0.0), Vector3(200.0, 0.4, 200.0))
	for entry: Array in boxes:
		_add_box(scene, "Wall", entry[0], entry[1])
	var actor := (load(PLAYER_SCENE) as PackedScene).instantiate() as CharacterBody3D
	scene.add_child(actor)
	change_scene_to_node(scene)
	await frames(3)
	sandbox = scene
	player = actor
	player.global_position = Vector3.ZERO
	player.velocity = Vector3.ZERO
	await physics(3)


func _add_box(parent: Node3D, label: String, center: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = label
	body.collision_layer = BODY.WORLD
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	body.position = center
	parent.add_child(body)
	return body


func add_enemy(path: String, at: Vector3, passive: bool = true) -> CharacterBody3D:
	# The same instancing contract as SpawnDirector._instantiate/_add_enemy:
	# definition, player and local spawn transform before add_child.
	var definition: EnemyDefinition = load(path)
	var scene: PackedScene = definition.scene
	if scene == null:
		scene = load(ENEMY_SCENE)
	var enemy := scene.instantiate() as CharacterBody3D
	enemy.set("definition", definition)
	enemy.set("player", player)
	if "screen_check_override" in enemy:
		# Off screen: no telegraph, dive, burrow or boss attack starts by itself.
		enemy.set("screen_check_override", 0)
	enemy.position = sandbox.to_local(at)
	sandbox.add_child(enemy)
	if passive:
		make_passive(enemy)
	return enemy


func make_passive(enemy: Node) -> void:
	# A body that stands still on its own but keeps its real physics step,
	# collisions and shove handling (pursuit/orbit speeds are instance data).
	enemy.set("movement_speed", 0.0)
	var charge: Variant = enemy.get("attack")
	if charge is ChargeAttack:
		(charge as ChargeAttack).circle_speed = 0.0
	var dive: Variant = enemy.get("dive")
	if dive is DiveAttack:
		(dive as DiveAttack).orbit_speed = 0.0
	var boss: Variant = enemy.get("boss")
	if boss is BossDefinition:
		(boss as BossDefinition).approach_speed = 0.0
		(boss as BossDefinition).catch_up_speed = 0.0


func enum_value(node: Node, enum_name: String, key: String) -> int:
	# Reads a state enum from the node's script or one of its base scripts.
	var script: Script = node.get_script()
	while script != null:
		var constants: Dictionary = script.get_script_constant_map()
		if constants.has(enum_name):
			return int((constants[enum_name] as Dictionary)[key])
		script = script.get_base_script()
	return -1


func is_excepted(body: PhysicsBody3D, other: Node) -> bool:
	for entry: PhysicsBody3D in body.get_collision_exceptions():
		if entry == other:
			return true
	return false


func radius_of(path: String) -> float:
	return (load(path) as EnemyDefinition).radius


# ---------------------------------------------------- data, architecture --

func _test_data_and_architecture() -> void:
	check(BODY.WORLD == 1 and BODY.PLAYER == 2 and BODY.ENEMY_HIT == 4 and BODY.ENEMY_BODY == 8
		and BODY.ENEMY_PRESENT == 16, "body layer bits are distinct: world, player, enemy hit, crowd body, player-facing presence")
	for path in [WALKER, RUNNER, SCARAB]:
		var definition: EnemyDefinition = load(path)
		check(definition.body_shove_resistance >= 0.4 and definition.body_shove_resistance < 0.7
			and definition.body_shove_max_speed >= 2.5, "%s is pushable with meaningful resistance" % definition.id)
	for path in [JACKAL, SCORPION]:
		var definition: EnemyDefinition = load(path)
		check(definition.body_shove_resistance >= 0.8 and definition.body_shove_resistance < 1.0
			and definition.body_shove_max_speed > 0.0 and definition.body_shove_max_speed <= 1.2,
			"%s is only slightly pushable" % definition.id)
	var vulture: EnemyDefinition = load(VULTURE)
	check(vulture.body_shove_resistance > 0.5 and vulture.body_shove_resistance < 0.8
		and vulture.body_shove_max_speed > 1.2 and vulture.body_mass < 1.0, "a grounded Vulture is a light, lightly pushable body")
	for path in [TANK, BLOATED, ABOMINATION, SAINT]:
		var definition: EnemyDefinition = load(path)
		check(is_equal_approx(definition.body_shove_resistance, 1.0) and definition.body_mass >= 4.0,
			"%s is non-pushable by walking" % definition.id)
		check(definition.knockback_resistance <= 0.95, "%s weapon knockback data is separate and unchanged in range" % definition.id)
	# Shipped gameplay caps versus the technical guard (DirectorRules LIVE CAPS).
	# The 300 Overworld candidate failed native profiling: 240 ships in BOTH
	# areas; 300 and 500 remain research-only values.
	check(DirectorRules.SHIPPED_MAX_LIVE_ENEMIES == 240 and DirectorRules.CANDIDATE_MAX_LIVE_ENEMIES == 300,
		"shipped cap 240 (both areas); the rejected 300 candidate stays a distinct research value")
	check(DirectorRules.HARD_MAX_LIVE_ENEMIES == 500 and DirectorRules.HARD_MAX_LIVE_ENEMIES > DirectorRules.CANDIDATE_MAX_LIVE_ENEMIES
		and DirectorRules.CANDIDATE_MAX_LIVE_ENEMIES > DirectorRules.SHIPPED_MAX_LIVE_ENEMIES,
		"the technical guard (500) is separate from and above the research candidate and the shipped cap")
	var rules: DirectorRules = load("res://data/run/standard_director_rules.tres")
	check(rules.max_live_enemies == 240 and rules.sanitized().max_live_enemies == 240, "the Overworld live cap is 240")
	check(DirectorRules.new().max_live_enemies == 240, "the DirectorRules default is the shipped 240")
	var greedy := DirectorRules.new()
	greedy.max_live_enemies = 500
	check(greedy.sanitized().max_live_enemies == DirectorRules.SHIPPED_MAX_LIVE_ENEMIES,
		"no data file can ship the technical 500 (clamped to 240)")
	greedy.max_live_enemies = DirectorRules.CANDIDATE_MAX_LIVE_ENEMIES
	check(greedy.sanitized().max_live_enemies == DirectorRules.SHIPPED_MAX_LIVE_ENEMIES,
		"no data file can ship the rejected 300 candidate (clamped to 240)")
	var boss_rules := BossEventRules.new()
	boss_rules.boss_live_cap = 1000
	check(boss_rules.sanitized().boss_live_cap == DirectorRules.SHIPPED_MAX_LIVE_ENEMIES, "the boss-event cap never names more than 240")
	# The director script is loaded and instantiated at RUNTIME only. A static
	# `SpawnDirector` reference would make the analyzer resolve its interface
	# (const ENEMY_SCENE = preload(enemy.tscn), RESCUE_CARRIER_DEFINITION) while
	# THIS script is compiled, i.e. before the CLI autoloads are registered, and
	# enemy.gd would fail with "Identifier not found: GameAudio" for the whole run.
	var director_script := load(DIRECTOR_SCRIPT_PATH) as GDScript
	check(director_script != null and director_script.can_instantiate(), "the spawn director script loads at runtime")
	var enemy_script := load(ENEMY_SCRIPT_PATH) as GDScript
	check(enemy_script != null and enemy_script.can_instantiate(),
		"the enemy script compiles with the autoloads present (no eager cold-start dependency)")
	if director_script != null and director_script.can_instantiate():
		var probe_director: Node = director_script.new() as Node
		check(int(probe_director.get("max_enemies")) == DirectorRules.SHIPPED_MAX_LIVE_ENEMIES
			and int(probe_director.get("event_live_cap")) == 240, "an unconfigured director defaults to the shipped 240")
		probe_director.set("max_enemies", DirectorRules.CANDIDATE_MAX_LIVE_ENEMIES)
		check(int(probe_director.get("max_enemies")) == 300, "a research harness may still assign the 300 candidate explicitly")
		probe_director.set("max_enemies", 1000)
		check(int(probe_director.get("max_enemies")) == DirectorRules.HARD_MAX_LIVE_ENEMIES,
			"only an explicit research request reaches the 500 guard")
		probe_director.free()
	var trial_script := load("res://scripts/challenges/cistern_challenge.gd") as GDScript
	var constants: Dictionary = trial_script.get_script_constant_map()
	check(int(constants["PRESSURE_CAP"]) == 240 and int(constants["PRESSURE_BATCH"]) == 8
		and is_equal_approx(float(constants["PRESSURE_INTERVAL"]), 7.0), "Cistern post-clear pressure: 240 cap, 8 per frame, every 7 s")
	check(constants["PRESSURE_TIERS"] == [30, 60, 120, 240], "Cistern pressure has exactly four tiers 30/60/120/240")
	# Common movement code decides from data and hooks, never from enemy ids,
	# and never scans the whole crowd.
	for path in ["res://scripts/enemies/enemy.gd", "res://scripts/player/player.gd", "res://scripts/physics/body_contacts.gd"]:
		var text := FileAccess.get_file_as_string(path)
		check(not text.is_empty(), "%s is readable" % path)
		check(not text.contains(".id ==") and not text.contains("id == &\""), "%s has no enemy-id matches" % path)
		check(not text.contains("get_nodes_in_group(") and not text.contains("get_children()"), "%s has no all-enemy scan" % path)
	# Variants use the shared hooks instead of copying the physics loop.
	for path in ["res://scripts/enemies/specialist_enemy.gd", "res://scripts/enemies/carrion_vulture.gd",
			"res://scripts/enemies/burrowing_scorpion.gd", "res://scripts/enemies/jackal_enemy.gd",
			"res://scripts/enemies/dune_abomination.gd", "res://scripts/enemies/thirsting_saint.gd",
			"res://scripts/enemies/bloated_enemy.gd", "res://scripts/enemies/scarab_enemy.gd"]:
		var text := FileAccess.get_file_as_string(path)
		check(not text.contains("func _physics_process") and not text.contains("move_and_slide(")
			and not text.contains("collision_mask =") and not text.contains("collision_layer ="),
			"%s overrides hooks, not the physics step or raw collision bits" % path.get_file())
	for pair in [["res://scripts/enemies/carrion_vulture.gd", "func is_grounded"],
			["res://scripts/enemies/burrowing_scorpion.gd", "func is_grounded"],
			["res://scripts/enemies/dune_abomination.gd", "func is_grounded"],
			["res://scripts/enemies/dune_abomination.gd", "func _passes_enemy_bodies"],
			["res://scripts/enemies/jackal_enemy.gd", "func _passes_enemy_bodies"]]:
		check(FileAccess.get_file_as_string(pair[0]).contains(pair[1]), "%s uses the shared hook %s" % [String(pair[0]).get_file(), pair[1]])


# ------------------------------------------------------------ free walk --

func _test_free_walk() -> void:
	await new_sandbox()
	check(has_bits(player.collision_mask, BODY.WORLD | BODY.ENEMY_PRESENT) and player.collision_layer == BODY.PLAYER,
		"the player collides with the world and solid enemy bodies")
	var start := player.global_position
	await walk(&"move_right", 0.5)
	baseline_speed = (player.global_position.x - start.x) / 0.5
	check(baseline_speed > 6.5 and baseline_speed < 9.5, "free walking speed is unchanged (%.2f m/s)" % baseline_speed)
	check(absf(player.global_position.y - start.y) < 0.05, "the player stays on the floor")


# --------------------------------------------------------------- heavy --

func _test_heavy_blocks() -> void:
	for path in [TANK, BLOATED, ABOMINATION, SAINT]:
		await new_sandbox()
		var definition: EnemyDefinition = load(path)
		var contact := definition.radius + PLAYER_RADIUS
		var enemy := add_enemy(path, Vector3(contact + 0.6, 0.0, 0.0))
		if definition.is_boss:
			enemy.call("_set_state", enum_value(enemy, "BossState", "APPROACH"))
		await physics(3)
		check(has_bits(enemy.collision_layer, BODY.ENEMY_HIT | BODY.ENEMY_BODY)
			and has_bits(enemy.collision_mask, BODY.WORLD | BODY.PLAYER | BODY.ENEMY_BODY),
			"%s is a solid, hittable body" % definition.id)
		var start := enemy.global_position
		await walk(&"move_right", 1.0)
		var reach := enemy.global_position.x - contact
		check(planar(enemy.global_position, start) < 0.05, "%s is not moved by a walking player" % definition.id)
		check(player.global_position.x > 0.45, "the player reached the %s" % definition.id)
		check(player.global_position.x <= reach + 0.05, "the player is blocked at the %s surface" % definition.id)
		check(int(enemy.get("body_shoves_received")) == 0, "%s data refuses every shove" % definition.id)
		check(absf(player.global_position.z) < 0.05, "a head-on block does not deflect the player")


# ------------------------------------------------------------ pushable --

func _push_once(path: String, seconds: float = 1.0) -> Dictionary:
	# One head-on push from a 0.6 m gap. Returns the measured displacements.
	await new_sandbox()
	var definition: EnemyDefinition = load(path)
	var enemy := add_enemy(path, Vector3(definition.radius + PLAYER_RADIUS + 0.6, 0.0, 0.0))
	return await _push_existing(enemy, seconds)


func _push_existing(enemy: CharacterBody3D, seconds: float) -> Dictionary:
	await physics(3)
	var start := enemy.global_position
	var player_start := player.global_position
	var knocked := false
	var overlap := false
	var contact := float(enemy.call("get_body_radius")) + PLAYER_RADIUS
	Input.action_press(&"move_right")
	for index in range(steps(seconds)):
		await physics_frame
		var knock: Vector3 = enemy.get("knockback_velocity")
		if knock != Vector3.ZERO:
			knocked = true
		if planar(enemy.global_position, player.global_position) < contact - TOUCH_SLACK:
			overlap = true
	release_moves()
	await physics(2)
	var rest := enemy.global_position
	await physics(15)
	return {"moved": enemy.global_position.x - start.x, "advance": player.global_position.x - player_start.x,
		"knocked": knocked, "overlap": overlap, "settle": planar(enemy.global_position, rest),
		"received": int(enemy.get("body_shoves_received")), "enemy": enemy}


func _test_pushable() -> void:
	for path in [WALKER, RUNNER, SCARAB]:
		var definition: EnemyDefinition = load(path)
		var result := await _push_once(path)
		var moved := float(result.moved)
		pushed[definition.id] = moved
		check(moved > 1.0, "%s yields to a walking push (%.2f m)" % [definition.id, moved])
		check(moved <= definition.body_shove_max_speed * 1.0 + 0.15, "%s push is bounded by its data cap" % definition.id)
		check(float(result.advance) < baseline_speed * 0.6, "%s resists: the player is clearly slowed (%.2f m)" % [definition.id, float(result.advance)])
		check(not bool(result.knocked), "%s shove never becomes weapon knockback" % definition.id)
		check(not bool(result.overlap), "%s and the player never overlap while pushing" % definition.id)
		check(int(result.received) > 0 and player.body_shoves_sent > 0, "%s shoves arrive through the bounded contact path" % definition.id)
		check(float(result.settle) < 0.05, "%s stops when the push stops (no residual slide)" % definition.id)


func _test_weak_and_light() -> void:
	for path in [JACKAL, SCORPION]:
		var definition: EnemyDefinition = load(path)
		var result := await _push_once(path)
		var moved := float(result.moved)
		pushed[definition.id] = moved
		check(moved > 0.15, "%s yields slightly (%.2f m)" % [definition.id, moved])
		check(moved <= definition.body_shove_max_speed + 0.15, "%s barely moves (data cap)" % definition.id)
		check(float(result.advance) < 2.0, "%s nearly stops the player" % definition.id)
		check(not bool(result.overlap) and not bool(result.knocked), "%s: no overlap, no knockback" % definition.id)
	# A landed (recovering) Vulture is a light body.
	await new_sandbox()
	var vulture := add_enemy(VULTURE, Vector3(radius_of(VULTURE) + PLAYER_RADIUS + 0.6, 0.0, 0.0))
	(vulture.get("dive") as DiveAttack).recovery_seconds = 1000.0
	vulture.call("_set_state", enum_value(vulture, "VultureState", "RECOVER"))
	var landed := await _push_existing(vulture, 1.0)
	var vulture_moved := float(landed.moved)
	check(bool(vulture.call("is_body_present")) and bool(vulture.call("can_take_damage")) and not bool(vulture.call("can_infect")),
		"a recovering Vulture is solid, hittable and harmless")
	check(vulture_moved > 0.6 and vulture_moved <= 2.4 + 0.15, "a grounded Vulture is lightly pushable (%.2f m)" % vulture_moved)
	check(not bool(landed.overlap), "the landed Vulture never overlaps the player")
	check(vulture_moved > float(pushed.get(&"jackal", 0.0)) and vulture_moved < float(pushed.get(&"walker", 99.0)),
		"push order: Walker > grounded Vulture > Jackal")
	check(float(pushed.get(&"walker", 0.0)) > float(pushed.get(&"jackal", 99.0)) * 2.0
		and float(pushed.get(&"scarab", 0.0)) > float(pushed.get(&"burrowing_scorpion", 99.0)) * 2.0,
		"ordinary chasers yield far more than Jackal/Scorpion")
	# A telegraphing Jackal keeps its snapshotted lane: shoves are refused.
	await new_sandbox()
	var jackal := add_enemy(JACKAL, Vector3(radius_of(JACKAL) + PLAYER_RADIUS + 0.6, 0.0, 0.0))
	await physics(2)
	(jackal.get("attack") as ChargeAttack).telegraph_seconds = 100.0
	jackal.call("_start_telegraph", Vector3(0.0, 0.0, 1.0))
	var telegraph := enum_value(jackal, "JackalState", "TELEGRAPH")
	var lane := await _push_existing(jackal, 0.8)
	check(absf(float(lane.moved)) < 0.03 and int(lane.received) == 0, "a telegraphing Jackal is never shoved off its lane")
	check(int(jackal.get("state")) == telegraph and int(jackal.get("staggers")) == 0, "the telegraph is neither cancelled nor staggered")


# ------------------------------------------------------- lines and walls --

func _test_line_and_corridor() -> void:
	# A crowded line: four touching Walkers. The first one has no room, so
	# the player stops; nothing is passed down the line.
	await new_sandbox()
	var line: Array[CharacterBody3D] = []
	for index in range(4):
		line.append(add_enemy(WALKER, Vector3(1.5 + 0.92 * float(index), 0.0, 0.0)))
	await physics(3)
	var starts: Array[Vector3] = []
	for walker in line:
		starts.append(walker.global_position)
	var player_start := player.global_position
	await walk(&"move_right", 1.5)
	var advance := player.global_position.x - player_start.x
	check(advance < 1.5, "a crowded line stops the player (advance %.2f m)" % advance)
	check(planar(line[3].global_position, starts[3]) < 0.3 and planar(line[2].global_position, starts[2]) < 0.4,
		"the far end of the line is not pushed as a train")
	var closest := 99.0
	for a in range(line.size()):
		for b in range(a + 1, line.size()):
			closest = minf(closest, planar(line[a].global_position, line[b].global_position))
	check(closest > 0.8, "the line bodies never overlap (closest %.2f m)" % closest)
	check(planar(player.global_position, line[0].global_position) > 0.9 - TOUCH_SLACK, "the player never overlaps the line")
	# A narrow corridor (2.2 m, like a cistern passage) with an end wall.
	var corridor := [
		[Vector3(5.0, 1.5, 1.6), Vector3(20.0, 3.0, 1.0)],
		[Vector3(5.0, 1.5, -1.6), Vector3(20.0, 3.0, 1.0)],
		[Vector3(6.5, 1.5, 0.0), Vector3(1.0, 3.0, 2.2)],
	]
	await new_sandbox(CHARACTER_PISTOL, corridor)
	var walker := add_enemy(WALKER, Vector3(2.0, 0.0, 0.0))
	await physics(3)
	var deepest := -99.0
	var widest := 0.0
	Input.action_press(&"move_right")
	for index in range(steps(2.5)):
		await physics_frame
		deepest = maxf(deepest, walker.global_position.x)
		widest = maxf(widest, maxf(absf(walker.global_position.z), absf(player.global_position.z)))
	release_moves()
	await physics(2)
	check(deepest <= 6.0 - 0.45 + 0.03, "the pushed body never enters the end wall (%.3f)" % deepest)
	check(walker.global_position.x > 6.0 - 0.45 - 0.3, "the push carried the body to the wall")
	check(widest <= 1.1 - 0.45 + 0.03, "bodies stay inside the narrow corridor")
	check(player.global_position.x <= walker.global_position.x - 0.9 + 0.05, "the wall-pinned body blocks the player")
	# Escape: walking away is never held back by the pinned body.
	var pinned := player.global_position
	await walk(&"move_left", 0.5)
	check(pinned.x - player.global_position.x > baseline_speed * 0.5 * 0.8, "the player walks away from a pinned body freely")


# ---------------------------------------------------------- separation --

func _test_enemy_separation() -> void:
	await new_sandbox()
	var crowd: Array[CharacterBody3D] = []
	for index in range(8):
		# Spawned almost on top of each other, like a burst at one marker.
		crowd.append(add_enemy(WALKER, Vector3(5.0 + 0.12 * float(index), 0.0, 0.1 * float(index % 2)), false))
	var home := player.global_position
	var player_shift := 0.0
	for index in range(steps(3.0)):
		await physics_frame
		player_shift = maxf(player_shift, planar(player.global_position, home))
	var closest := 99.0
	for a in range(crowd.size()):
		for b in range(a + 1, crowd.size()):
			closest = minf(closest, planar(crowd[a].global_position, crowd[b].global_position))
	var nearest_player := 99.0
	var touching := 0
	for walker in crowd:
		nearest_player = minf(nearest_player, planar(walker.global_position, player.global_position))
		if bool(walker.call("is_touching_player")):
			touching += 1
	check(closest > 0.9 * 0.75, "overlapping spawns separate into solid bodies (closest %.2f m)" % closest)
	check(nearest_player > 0.9 - TOUCH_SLACK, "no enemy overlaps the player (nearest %.2f m)" % nearest_player)
	check(player_shift < 0.05, "pressing enemies never move the player (%.3f m)" % player_shift)
	check(touching >= 1, "blocked chasers still reach the infection contact area")


# ----------------------------------------------------------- knockback --

func _test_knockback_transfer() -> void:
	# Reference: the full knockback distance of a lone Walker.
	await new_sandbox()
	var lone := add_enemy(WALKER, Vector3(3.0, 0.0, 0.0))
	await physics(3)
	lone.call("apply_knockback", Vector3.RIGHT, 12.0)
	await physics(steps(1.0))
	var free := lone.global_position.x - 3.0
	check(free > 2.0, "reference knockback moves a lone Walker (%.2f m)" % free)
	# A knocked Walker bumps a light neighbour that has room.
	await new_sandbox()
	var knocked := add_enemy(WALKER, Vector3(3.0, 0.0, 0.0))
	var neighbour := add_enemy(WALKER, Vector3(3.92, 0.0, 0.0))
	await physics(3)
	var neighbour_start := neighbour.global_position
	var bleed_before := (neighbour.get("bleed_stacks") as Array).size()
	knocked.call("apply_knockback", Vector3.RIGHT, 12.0)
	var neighbour_knocked := false
	var passed := false
	for index in range(steps(1.0)):
		await physics_frame
		var knock: Vector3 = neighbour.get("knockback_velocity")
		if knock != Vector3.ZERO:
			neighbour_knocked = true
		if knocked.global_position.x > neighbour.global_position.x - 0.9 + TOUCH_SLACK:
			passed = true
	var nudge := neighbour.global_position.x - neighbour_start.x
	check(nudge > 0.05, "a knocked enemy physically moves a light neighbour a little (%.2f m)" % nudge)
	check(nudge < free * 0.5 and nudge < 1.0, "the neighbour never receives the full attack knockback")
	check(not neighbour_knocked, "the neighbour is shoved, never knocked back")
	check(is_equal_approx(float(neighbour.get("health")), float(neighbour.get("max_health")))
		and (neighbour.get("bleed_stacks") as Array).size() == bleed_before and not bool(neighbour.get("is_dead")),
		"no chain damage, bleed or proc reaches the neighbour")
	check(int(knocked.get("knockback_transfers")) > 0 and not passed, "the knocked body is blocked by its neighbour")
	# A jammed line: the knocked Walker's neighbour has no room; nothing recurses.
	await new_sandbox()
	var first := add_enemy(WALKER, Vector3(3.0, 0.0, 0.0))
	var middle := add_enemy(WALKER, Vector3(3.92, 0.0, 0.0))
	var last := add_enemy(WALKER, Vector3(4.84, 0.0, 0.0))
	await physics(3)
	var middle_start := middle.global_position
	var last_start := last.global_position
	first.call("apply_knockback", Vector3.RIGHT, 12.0)
	await physics(steps(1.0))
	check(planar(last.global_position, last_start) < 0.05 and int(last.get("body_shoves_received")) == 0,
		"no recursive propagation: the second neighbour is never shoved")
	check(planar(middle.global_position, middle_start) < 0.2, "a jammed neighbour barely moves")
	# Heavy bodies stay obstacles.
	await new_sandbox()
	var striker := add_enemy(WALKER, Vector3(3.0, 0.0, 0.0))
	var tank := add_enemy(TANK, Vector3(3.0 + 0.45 + radius_of(TANK) + 0.02, 0.0, 0.0))
	await physics(3)
	var tank_start := tank.global_position
	striker.call("apply_knockback", Vector3.RIGHT, 12.0)
	await physics(steps(1.0))
	check(planar(tank.global_position, tank_start) < 0.02 and int(tank.get("body_shoves_received")) == 0,
		"a knocked Walker never moves a Tank")
	check(striker.global_position.x <= tank.global_position.x - 0.45 - radius_of(TANK) + 0.05, "the Tank stops the knocked Walker")
	# A telegraphing Jackal neighbour is neither moved nor staggered.
	await new_sandbox()
	var bumper := add_enemy(WALKER, Vector3(3.0, 0.0, 0.0))
	var jackal := add_enemy(JACKAL, Vector3(3.92, 0.0, 0.0))
	await physics(2)
	(jackal.get("attack") as ChargeAttack).telegraph_seconds = 100.0
	jackal.call("_start_telegraph", Vector3(0.0, 0.0, 1.0))
	var jackal_start := jackal.global_position
	bumper.call("apply_knockback", Vector3.RIGHT, 12.0)
	await physics(steps(0.8))
	check(planar(jackal.global_position, jackal_start) < 0.02 and int(jackal.get("staggers")) == 0
		and int(jackal.get("state")) == enum_value(jackal, "JackalState", "TELEGRAPH"),
		"a bumped telegraphing Jackal keeps its lane and is not staggered")


# --------------------------------------------------- airborne and buried --

func _test_airborne_and_buried() -> void:
	# Airborne Vulture: no body at all, damage phases unchanged.
	await new_sandbox()
	var vulture := add_enemy(VULTURE, Vector3(2.5, 0.0, 0.0))
	await physics(3)
	check(not bool(vulture.call("is_body_present")) and (vulture.collision_layer & (BODY.ENEMY_BODY | BODY.ENEMY_PRESENT)) == 0
		and (vulture.collision_mask & (BODY.PLAYER | BODY.ENEMY_BODY)) == 0, "an airborne Vulture has no solid body and no presence bit")
	check((vulture.collision_layer & BODY.ENEMY_HIT) != 0 and not bool(vulture.call("can_take_damage"))
		and not bool(vulture.call("can_infect")), "airborne damage phase is unchanged (bullets skip it, harmless)")
	var vulture_start := vulture.global_position
	await walk(&"move_right", 0.6)
	check(player.global_position.x > vulture.global_position.x + 0.5, "the player walks through an airborne Vulture")
	check(planar(vulture.global_position, vulture_start) < 0.02, "walking through never moves the airborne Vulture")
	# Landing on the player: solid again, but excepted until separated.
	vulture.global_position = Vector3(player.global_position.x, vulture.global_position.y, player.global_position.z)
	(vulture.get("dive") as DiveAttack).recovery_seconds = 1000.0
	var landing := player.global_position
	vulture.call("_set_state", enum_value(vulture, "VultureState", "RECOVER"))
	await physics(6)
	check(bool(vulture.call("is_body_present")) and has_bits(vulture.collision_layer, BODY.ENEMY_BODY | BODY.ENEMY_PRESENT),
		"a landed Vulture becomes solid and present")
	check(int(vulture.call("get_body_release_count")) == 1 and is_excepted(player, vulture),
		"landing on the player adds one temporary mutual exception")
	check(planar(player.global_position, landing) < 0.03, "landing on the player never pops it")
	check(bool(vulture.call("can_take_damage")) and not bool(vulture.call("can_infect")), "the recovering Vulture stays hittable and harmless")
	await walk(&"move_left", 0.5)
	check(int(vulture.call("get_body_release_count")) == 0 and not is_excepted(player, vulture),
		"the exception is released once the bodies separate")
	var gap_low := 99.0
	Input.action_press(&"move_right")
	for index in range(steps(0.5)):
		await physics_frame
		gap_low = minf(gap_low, planar(player.global_position, vulture.global_position))
	release_moves()
	await physics(2)
	check(gap_low > radius_of(VULTURE) + PLAYER_RADIUS - TOUCH_SLACK, "after separation the landed Vulture blocks again")
	# Taking off removes the body again.
	(vulture.get("dive") as DiveAttack).ascend_seconds = 1000.0
	vulture.call("_set_state", enum_value(vulture, "VultureState", "ASCEND"))
	await physics(3)
	check((vulture.collision_layer & BODY.ENEMY_BODY) == 0, "an ascending Vulture stops being solid")
	await walk(&"move_right", 0.4)
	check(player.global_position.x > vulture.global_position.x + 0.5, "the player walks through it again")
	# Other bodies pass an airborne Vulture too.
	await new_sandbox()
	var flyer := add_enemy(VULTURE, Vector3(3.0, 0.0, 0.0))
	var chaser := add_enemy(WALKER, Vector3(6.0, 0.0, 0.0), false)
	var flyer_start := flyer.global_position
	await physics(steps(2.5))
	check(chaser.global_position.x < 2.0, "a chasing Walker passes through an airborne Vulture")
	check(planar(flyer.global_position, flyer_start) < 0.02, "the airborne Vulture is never pushed by bodies")
	# Buried Scorpion: no body; surfacing under the player never pops it.
	await new_sandbox()
	var scorpion := add_enemy(SCORPION, Vector3(2.5, 0.0, 0.0))
	await physics(2)
	var burrow := scorpion.get("burrow") as BurrowAttack
	burrow.burrow_seconds = 1000.0
	burrow.max_hidden_seconds = 5000.0
	scorpion.call("_start_burrow", Vector3(0.0, 0.0, 0.5))
	await physics(3)
	check(not bool(scorpion.call("is_body_present")) and (scorpion.collision_layer & (BODY.ENEMY_BODY | BODY.ENEMY_PRESENT)) == 0
		and (scorpion.collision_mask & (BODY.PLAYER | BODY.ENEMY_BODY)) == 0, "a buried Scorpion has no solid body and no presence bit")
	check((scorpion.collision_layer & BODY.ENEMY_HIT) != 0, "a buried Scorpion keeps its bullet layer (rejected by can_take_damage)")
	check(not bool(scorpion.call("can_take_damage")) and not bool(scorpion.call("can_infect")), "the buried damage phase is unchanged")
	Input.action_press(&"move_right")
	for index in range(steps(1.0)):
		await physics_frame
		if player.global_position.x >= scorpion.global_position.x - 0.02:
			break
	release_moves()
	await physics(2)
	check(planar(player.global_position, scorpion.global_position) < 0.3, "the player stands on top of the buried Scorpion")
	burrow.emerge_seconds = 1000.0
	var standing := player.global_position
	var scorpion_spot := scorpion.global_position
	scorpion.call("_set_state", enum_value(scorpion, "ScorpionState", "EMERGE"))
	await physics(6)
	check(bool(scorpion.call("is_body_present")) and int(scorpion.call("get_body_release_count")) == 1,
		"surfacing under the player is excepted until separated")
	check(planar(player.global_position, standing) < 0.03 and planar(scorpion.global_position, scorpion_spot) < 0.03,
		"surfacing pops neither body")
	check(bool(scorpion.call("can_take_damage")) and not bool(scorpion.call("can_infect")), "an emerging Scorpion is hittable and harmless")
	await walk(&"move_left", 0.6)
	check(int(scorpion.call("get_body_release_count")) == 0, "the surfacing exception is released after separation")
	var emerged := scorpion.global_position
	await walk(&"move_right", 0.6)
	check(player.global_position.x <= scorpion.global_position.x - radius_of(SCORPION) - PLAYER_RADIUS + 0.05,
		"the surfaced Scorpion blocks the player again")
	check(planar(scorpion.global_position, emerged) < 0.03, "an emerging Scorpion refuses shoves (committed phase)")


func _test_boss_phases() -> void:
	await new_sandbox()
	var boss := add_enemy(ABOMINATION, Vector3(3.0, 0.0, 0.0))
	await physics(3)
	check(not bool(boss.call("is_body_present")) and has_bits(boss.collision_layer, BODY.ENEMY_HIT)
		and (boss.collision_layer & (BODY.ENEMY_BODY | BODY.ENEMY_PRESENT)) == 0 and (boss.collision_mask & BODY.PLAYER) == 0,
		"an emerging boss is shootable but neither solid nor present")
	var boss_start := boss.global_position
	await walk(&"move_right", 0.6)
	check(player.global_position.x > 3.0 and planar(boss.global_position, boss_start) < 0.02,
		"an emerging boss neither blocks nor is pushed by the player")
	boss.call("_set_state", enum_value(boss, "BossState", "APPROACH"))
	await physics(4)
	check(bool(boss.call("is_body_present")) and int(boss.call("get_body_release_count")) <= 1,
		"a risen boss is solid (excepting a player it rose under)")
	# A committed charge passes ordinary enemies but still meets the player.
	var pattern := BossAttackPattern.new()
	pattern.kind = BossAttackPattern.Kind.CHARGE
	boss.set("active_pattern", pattern)
	boss.set("state", enum_value(boss, "BossState", "ATTACK"))
	boss.call("_refresh_body_collision")
	check((boss.collision_layer & BODY.ENEMY_BODY) == 0 and (boss.collision_mask & BODY.ENEMY_BODY) == 0
		and has_bits(boss.collision_mask, BODY.WORLD | BODY.PLAYER) and has_bits(boss.collision_layer, BODY.ENEMY_HIT | BODY.ENEMY_PRESENT),
		"a charging boss passes enemy bodies but not walls or the player")
	boss.set("state", enum_value(boss, "BossState", "APPROACH"))
	boss.set("active_pattern", null)
	boss.call("_refresh_body_collision")
	check(has_bits(boss.collision_layer, BODY.ENEMY_BODY), "the boss is solid again after the charge")
	boss.call("_set_state", enum_value(boss, "BossState", "BURROW"))
	check(boss.collision_layer == 0 and (boss.collision_mask & (BODY.PLAYER | BODY.ENEMY_BODY)) == 0,
		"a burrowing boss loses its hit layer and its body at once")


# ----------------------------------------------------------- Sand Step --

func _test_sand_step() -> void:
	# Phasing through an immovable body, then restored blocking.
	await new_sandbox(CHARACTER_REAPER)
	check(bool(player.call("apply_upgrade", &"sand_step")), "Sand Step applies to the Desert Reaper")
	var tank := add_enemy(TANK, Vector3(2.5, 0.0, 0.0))
	await physics(3)
	var start := player.global_position
	var tank_start := tank.global_position
	check(bool(player.call("request_dash", Vector3.RIGHT)), "the dash starts")
	await physics(2)
	check((player.collision_mask & BODY.ENEMY_PRESENT) == 0 and has_bits(player.collision_mask, BODY.WORLD),
		"during Sand Step the player ignores enemy bodies but not the world")
	check((tank.collision_mask & BODY.PLAYER) == 0, "during Sand Step enemies ignore the player body")
	await physics(steps(0.5))
	var travelled := player.global_position.x - start.x
	check(absf(travelled - 4.5) < 0.2, "the dash covers its full distance through a Tank (%.2f m)" % travelled)
	check(planar(tank.global_position, tank_start) < 0.02, "the dash never shoves the Tank")
	check(not bool(player.call("is_contact_protected")) and has_bits(player.collision_mask, BODY.ENEMY_PRESENT)
		and has_bits(tank.collision_mask, BODY.PLAYER), "blocking is restored after the grace window")
	await walk(&"move_left", 0.6)
	check(player.global_position.x >= tank.global_position.x + radius_of(TANK) + PLAYER_RADIUS - 0.05,
		"after restoration the Tank blocks the player again")
	# Walls are never phased.
	await new_sandbox(CHARACTER_REAPER, [[Vector3(2.5, 1.5, 0.0), Vector3(1.0, 3.0, 6.0)]])
	player.call("apply_upgrade", &"sand_step")
	await physics(2)
	var deepest := -99.0
	player.call("request_dash", Vector3.RIGHT)
	for index in range(steps(0.5)):
		await physics_frame
		deepest = maxf(deepest, player.global_position.x)
	check(deepest <= 2.0 - PLAYER_RADIUS + 0.03, "Sand Step never phases through a wall (%.3f)" % deepest)
	# Ending inside a body: no pop, contact still judged, then restored.
	await new_sandbox(CHARACTER_REAPER)
	player.call("apply_upgrade", &"sand_step")
	var walker := add_enemy(WALKER, Vector3(4.5, 0.0, 0.0))
	await physics(3)
	player.call("request_dash", Vector3.RIGHT)
	await physics(steps(0.5))
	check(planar(player.global_position, walker.global_position) < 0.5, "the dash ended inside the Walker")
	check(player.get_body_release_count() >= 1 and is_excepted(player, walker), "the overlapped body is excepted, not popped")
	check(bool(walker.call("is_touching_player")), "the infection ContactArea still sees the overlap")
	var inside := player.global_position
	var walker_inside := walker.global_position
	await physics(10)
	check(planar(player.global_position, inside) < 0.03 and planar(walker.global_position, walker_inside) < 0.03,
		"neither body is popped while they overlap")
	await walk(&"move_left", 0.6)
	check(player.get_body_release_count() == 0 and not is_excepted(player, walker), "separation releases the exception")
	# Walk back far enough to reach the Walker and press into it.
	var gap_low := 99.0
	Input.action_press(&"move_right")
	for index in range(steps(0.8)):
		await physics_frame
		gap_low = minf(gap_low, planar(player.global_position, walker.global_position))
	release_moves()
	await physics(2)
	check(gap_low > 0.9 - TOUCH_SLACK, "the restored Walker is solid again (closest %.2f m)" % gap_low)


# --------------------------------------------------------------- death --

func _test_death_cleanup() -> void:
	await new_sandbox()
	var walker := add_enemy(WALKER, Vector3(1.5, 0.0, 0.0))
	await physics(3)
	Input.action_press(&"move_right")
	await physics(20)
	check(player.global_position.x < walker.global_position.x - 0.8, "the Walker blocks before its death")
	var spot := walker.global_position
	check(bool(walker.call("take_hit", 100.0)), "the Walker dies")
	check(walker.collision_layer == 0 and walker.collision_mask == 0 and not bool(walker.call("is_body_present")),
		"a dead enemy stops blocking in the same step")
	var shove: Vector3 = walker.get("body_shove_velocity")
	check(shove == Vector3.ZERO, "a dead enemy drops its pending shove")
	await physics(steps(0.4))
	release_moves()
	await physics(2)
	check(player.global_position.x > spot.x + 0.3, "the player walks through the dying body")
	# A landed Vulture excepted with the player releases it on death.
	await new_sandbox()
	var vulture := add_enemy(VULTURE, Vector3(0.0, 0.0, 0.0))
	(vulture.get("dive") as DiveAttack).recovery_seconds = 1000.0
	vulture.call("_set_state", enum_value(vulture, "VultureState", "RECOVER"))
	await physics(4)
	check(is_excepted(player, vulture), "the landed Vulture is excepted with the player")
	vulture.call("take_hit", 1000.0)
	check(bool(vulture.get("is_dead")) and int(vulture.call("get_body_release_count")) == 0
		and not is_excepted(player, vulture), "death releases temporary exceptions at once")
	# A boss stops blocking the moment it dies (long collapse animation).
	await new_sandbox()
	var boss := add_enemy(ABOMINATION, Vector3(2.0, 0.0, 0.0))
	boss.call("_set_state", enum_value(boss, "BossState", "APPROACH"))
	await physics(3)
	boss.call("take_hit", 1.0e7)
	check(bool(boss.get("is_dead")) and boss.collision_layer == 0 and boss.collision_mask == 0, "a dead boss stops blocking at once")
	await walk(&"move_right", 0.6)
	check(player.global_position.x > 2.5, "the player walks through the collapsing boss")


# -------------------------------------------------------------- crowds --

func _test_crowd_pressure() -> void:
	await new_sandbox(CHARACTER_REAPER)
	var crowd: Array[CharacterBody3D] = []
	for index in range(16):
		# Six equal discs can contact an equal-size central player; an inner
		# eight-disc symmetric ring geometrically jams before reaching it.
		# Keep sixteen attackers: six approach inside ten outer pursuers.
		var inner := index < 6
		var ring := (2.5 if inner else 4.0) + float(index % 3) * 0.11
		var slot := index if inner else index - 6
		var angle := TAU * float(slot) / (6.0 if inner else 10.0) + (0.0 if inner else PI / 10.0)
		crowd.append(add_enemy(WALKER, Vector3(cos(angle) * ring, 0.0, sin(angle) * ring), false))
	var home := player.global_position
	var shift := 0.0
	var overlap := 99.0
	for index in range(steps(3.0)):
		await physics_frame
		shift = maxf(shift, planar(player.global_position, home))
		for walker in crowd:
			overlap = minf(overlap, planar(walker.global_position, player.global_position))
	var touching := 0
	var closest := 99.0
	for a in range(crowd.size()):
		if bool(crowd[a].call("is_touching_player")):
			touching += 1
		for b in range(a + 1, crowd.size()):
			closest = minf(closest, planar(crowd[a].global_position, crowd[b].global_position))
	check(shift < 0.05, "a surrounding crowd never moves the player (%.3f m)" % shift)
	check(overlap > 0.9 - TOUCH_SLACK, "no crowd body overlaps the player (closest %.2f m)" % overlap)
	check(closest > 0.9 * 0.75, "crowd bodies keep apart under pressure (closest %.2f m)" % closest)
	check(touching >= 3, "crowd pressure keeps several zombies on the contact area (%d)" % touching)
	# Pushing out of the crowd is possible but slowed and bounded.
	var before_push := player.global_position
	var push_overlap := 99.0
	Input.action_press(&"move_right")
	for index in range(steps(1.0)):
		await physics_frame
		for walker in crowd:
			push_overlap = minf(push_overlap, planar(walker.global_position, player.global_position))
	release_moves()
	await physics(2)
	var advance := player.global_position.x - before_push.x
	check(advance < baseline_speed * 0.75, "pushing out of a crowd is slowed (%.2f m)" % advance)
	check(push_overlap > 0.9 - TOUCH_SLACK, "pushing through a crowd never overlaps a body")
	# Sand Step is the escape tool: it phases through the whole crowd.
	check(bool(player.call("apply_upgrade", &"sand_step")), "Sand Step applies for the escape")
	var before_dash := player.global_position
	check(bool(player.call("request_dash", Vector3.RIGHT)), "the escape dash starts inside the crowd")
	await physics(steps(0.4))
	check(player.global_position.x - before_dash.x > 4.0, "Sand Step escapes through the surrounding crowd")


# ---------------------------------------------------- charges and circles --

func _test_charges_and_circles() -> void:
	# A Jackal charge follows its lane through a body standing in it.
	await new_sandbox()
	var blocker := add_enemy(WALKER, Vector3(-4.0, 0.0, 1.0))
	var jackal := add_enemy(JACKAL, Vector3(-4.0, 0.0, 5.0))
	await physics(3)
	var attack := jackal.get("attack") as ChargeAttack
	var origin := jackal.global_position
	var blocker_start := blocker.global_position
	jackal.call("_start_telegraph", Vector3(0.0, 0.0, -1.0))
	var charge_state := enum_value(jackal, "JackalState", "CHARGE")
	var recover_state := enum_value(jackal, "JackalState", "RECOVER")
	var saw_charge := false
	var solid_while_charging := false
	var blocker_moved := 0.0
	for index in range(steps(4.0)):
		await physics_frame
		var state := int(jackal.get("state"))
		if state == charge_state:
			saw_charge = true
			if (jackal.collision_layer & BODY.ENEMY_BODY) != 0 or (jackal.collision_mask & BODY.ENEMY_BODY) != 0:
				solid_while_charging = true
		blocker_moved = maxf(blocker_moved, planar(blocker.global_position, blocker_start))
		if state == recover_state:
			break
	var travelled := origin.z - jackal.global_position.z
	check(saw_charge and int(jackal.get("state")) == recover_state, "the Jackal telegraphs, charges and recovers")
	check(not solid_while_charging, "a charging Jackal passes enemy bodies")
	check(absf(travelled - attack.charge_distance) < 0.35 and absf(jackal.global_position.x - origin.x) < 0.05,
		"the charge covers its telegraphed lane through the crowd (%.2f m)" % travelled)
	check(blocker_moved < 0.05, "a body in the lane is neither shoved nor popped by the charge")
	# RECOVER began after this step's bits were written; the next step restores them.
	await physics(2)
	check(has_bits(jackal.collision_layer, BODY.ENEMY_BODY), "the recovering Jackal is solid again")
	# Circling around obstacles never shoves or overlaps the player. The
	# bodies sit just inside/outside the 5.5 m orbit, so contacts are glancing.
	await new_sandbox()
	for spot: Vector3 in [Vector3(0.0, 0.0, 4.6), Vector3(0.0, 0.0, -6.4), Vector3(-4.6, 0.0, 0.0), Vector3(4.5, 0.0, 4.5)]:
		add_enemy(WALKER, spot)
	var circler := add_enemy(JACKAL, Vector3(7.0, 0.0, 0.0), false)
	var home := player.global_position
	var shift := 0.0
	var nearest := 99.0
	var path := 0.0
	var last := circler.global_position
	for index in range(steps(3.0)):
		await physics_frame
		shift = maxf(shift, planar(player.global_position, home))
		nearest = minf(nearest, planar(circler.global_position, player.global_position))
		path += planar(circler.global_position, last)
		last = circler.global_position
	check(shift < 0.05, "a circling Jackal never shoves the player")
	check(nearest > 0.9 - TOUCH_SLACK, "a circling Jackal never overlaps the player")
	check(path > 3.0, "the Jackal keeps circling around solid bodies (%.1f m)" % path)


# ------------------------------------------------------------ presence --

func _charge_into_walking_player(charger: CharacterBody3D, charging: Callable, lane_walker: CharacterBody3D) -> Dictionary:
	# Waits for the committed charge, then walks the player INTO it. Samples
	# every physics step: the player must never overlap or pass the charger
	# while the charger phases through the crowd (no bit 8).
	var contact := float(charger.call("get_body_radius")) + PLAYER_RADIUS
	for index in range(steps(2.0)):
		await physics_frame
		if bool(charging.call()):
			break
	var result := {"charged": bool(charging.call()), "bits_ok": true, "player_mask_ok": true, "rays_ok": true,
		"closest": 99.0, "passed_player": false, "charge_frames": 0}
	if not bool(result.charged):
		return result
	var charge_start := charger.global_position
	# Bullets still see the charging capsule through bit 4, never through 8.
	var space := sandbox.get_world_3d().direct_space_state
	var at := charger.global_position
	var bullet := PhysicsRayQueryParameters3D.create(at + Vector3(0.0, 0.9, 3.0), at + Vector3(0.0, 0.9, -3.0), BODY.WORLD | BODY.ENEMY_HIT)
	var crowd := PhysicsRayQueryParameters3D.create(at + Vector3(0.0, 0.9, 3.0), at + Vector3(0.0, 0.9, -3.0), BODY.ENEMY_BODY)
	result.rays_ok = space.intersect_ray(bullet).get("collider") == charger and space.intersect_ray(crowd).is_empty()
	var walker_start := lane_walker.global_position
	result["walker_start"] = walker_start
	Input.action_press(&"move_right")
	var after_charge := 0
	for index in range(steps(1.5)):
		await physics_frame
		var gap := planar(charger.global_position, player.global_position)
		result.closest = minf(float(result.closest), gap)
		if player.global_position.x > charger.global_position.x:
			result.passed_player = true
		if not has_bits(player.collision_mask, BODY.ENEMY_PRESENT):
			result.player_mask_ok = false
		if bool(charging.call()):
			if (charger.collision_layer & BODY.ENEMY_BODY) != 0 or (charger.collision_mask & BODY.ENEMY_BODY) != 0 \
					or not has_bits(charger.collision_layer, BODY.ENEMY_HIT | BODY.ENEMY_PRESENT) \
					or not has_bits(charger.collision_mask, BODY.WORLD | BODY.PLAYER):
				result.bits_ok = false
			result.charge_frames = int(result.charge_frames) + 1
		else:
			after_charge += 1
			if after_charge > 10:
				break
	release_moves()
	await physics(2)
	result["contact"] = contact
	result["walker_moved"] = planar(lane_walker.global_position, walker_start)
	result["charger_end"] = charger.global_position
	# How far the sprint got: the player, not the lane length, ended it.
	result["charge_travel"] = planar(charger.global_position, charge_start)
	result["final_gap"] = planar(charger.global_position, player.global_position)
	return result


func _test_presence_layer() -> void:
	# A committed Jackal charge: phases through a Walker in its lane (bit 8
	# dropped) but stops at the MOVING player (bit 16 kept).
	await new_sandbox()
	var lane_walker := add_enemy(WALKER, Vector3(5.0, 0.0, 0.0))
	var jackal := add_enemy(JACKAL, Vector3(7.0, 0.0, 0.0))
	await physics(3)
	var charge_state := enum_value(jackal, "JackalState", "CHARGE")
	jackal.call("_start_telegraph", Vector3(-1.0, 0.0, 0.0))
	var jackal_run := await _charge_into_walking_player(jackal,
		func() -> bool: return int(jackal.get("state")) == charge_state, lane_walker)
	check(bool(jackal_run.charged), "the Jackal telegraphs and charges at the player")
	check(bool(jackal_run.bits_ok), "a charging Jackal keeps 4 and 16 but drops crowd bit 8 (layer and mask)")
	check(bool(jackal_run.rays_ok), "bullets (1|4) still hit the charging Jackal; a bit-8 query does not")
	check(bool(jackal_run.player_mask_ok), "the walking player keeps ENEMY_PRESENT in its mask")
	check(float(jackal_run.closest) > float(jackal_run.get("contact", 0.9)) - TOUCH_SLACK,
		"the moving player never overlaps the charging Jackal (closest %.2f m)" % float(jackal_run.closest))
	check(not bool(jackal_run.passed_player), "the moving player never walks through the charging Jackal")
	check(int(jackal_run.charge_frames) > 0 and float(jackal_run.get("charge_travel", 99.0)) < (jackal.get("attack") as ChargeAttack).charge_distance - 0.5
		and float(jackal_run.get("final_gap", 99.0)) < float(jackal_run.get("contact", 0.9)) + 0.15,
		"the walking player stopped the charge at its surface (sprint %.2f m)" % float(jackal_run.get("charge_travel", -1.0)))
	check(float(jackal_run.get("charger_end", Vector3.ZERO).x) < 5.0 - 1.0 and float(jackal_run.get("walker_moved", 99.0)) < 0.05,
		"the charge phased through the lane Walker without shoving it")
	# The same for a boss CHARGE (immovable, wide body).
	await new_sandbox()
	var boss_walker := add_enemy(WALKER, Vector3(7.0, 0.0, 0.0))
	var boss := add_enemy(ABOMINATION, Vector3(10.0, 0.0, 0.0))
	boss.call("_set_state", enum_value(boss, "BossState", "APPROACH"))
	await physics(3)
	var pattern := BossAttackPattern.new().sanitized()
	pattern.kind = BossAttackPattern.Kind.CHARGE
	boss.call("_start_windup", pattern, Vector3(-10.0, 0.0, 0.0))
	var boss_run := await _charge_into_walking_player(boss,
		func() -> bool: return bool(boss.call("_passes_enemy_bodies")), boss_walker)
	check(bool(boss_run.charged), "the boss winds up and charges at the player")
	check(bool(boss_run.bits_ok), "a charging boss keeps 4 and 16 but drops crowd bit 8")
	check(bool(boss_run.rays_ok), "bullets still hit the charging boss through bit 4 only")
	check(float(boss_run.closest) > float(boss_run.get("contact", 1.55)) - TOUCH_SLACK,
		"the moving player never overlaps the charging boss (closest %.2f m)" % float(boss_run.closest))
	check(not bool(boss_run.passed_player), "the moving player never walks through the charging boss")
	check(int(boss_run.charge_frames) > 0 and float(boss_run.get("charge_travel", 99.0)) < pattern.charge_distance - 0.5
		and float(boss_run.get("final_gap", 99.0)) < float(boss_run.get("contact", 1.55)) + 0.15,
		"the walking player stopped the boss charge at its surface (sprint %.2f m)" % float(boss_run.get("charge_travel", -1.0)))
	check(float(boss_run.get("charger_end", Vector3.ZERO).x) < 7.0 - 1.0 and float(boss_run.get("walker_moved", 99.0)) < 0.05,
		"the boss charge phased through the lane Walker without shoving it")
	# Sand Step ending inside a CHARGING (bit-8-less) Jackal: the restore query
	# uses 16, so the body is excepted instead of popping the player.
	await new_sandbox(CHARACTER_REAPER)
	player.call("apply_upgrade", &"sand_step")
	var standing := add_enemy(JACKAL, Vector3(4.5, 0.0, 0.0))
	await physics(3)
	var stand_attack := standing.get("attack") as ChargeAttack
	stand_attack.charge_distance = 1000.0
	standing.set("charge_direction", Vector3.ZERO)
	standing.call("_set_state", charge_state)
	await physics(2)
	check((standing.collision_layer & BODY.ENEMY_BODY) == 0 and has_bits(standing.collision_layer, BODY.ENEMY_PRESENT),
		"a committed (standing) charge has 16 without 8")
	player.call("request_dash", Vector3.RIGHT)
	for index in range(steps(1.0)):
		await physics_frame
		if not bool(player.call("is_contact_protected")):
			break
	await physics(2)
	check(planar(player.global_position, standing.global_position) < 0.5, "the dash ended inside the charging Jackal")
	check(int(jackal_state_or(standing)) == charge_state and (standing.collision_layer & BODY.ENEMY_BODY) == 0,
		"the Jackal is still charging (no bit 8) when protection ends")
	check(player.get_body_release_count() >= 1 and is_excepted(player, standing),
		"the restore query (mask 16) excepts a charging body instead of popping the player")


func jackal_state_or(enemy: Node) -> int:
	return int(enemy.get("state")) if is_instance_valid(enemy) else -1


# ---------------------------------------------------------- crowd rest --

func _corridor() -> Array:
	# A 1.1 m wide corridor along +X from x = 5 to 14 (inner faces z = +-0.55):
	# a pursuer inside it cannot slide around whatever blocks it.
	return [
		[Vector3(9.5, 1.5, 1.05), Vector3(9.0, 3.0, 1.0)],
		[Vector3(9.5, 1.5, -1.05), Vector3(9.0, 3.0, 1.0)],
	]


func _await_rest(enemy: Node, seconds: float = 1.5) -> bool:
	for index in range(steps(seconds)):
		if bool(enemy.call("is_crowd_resting")):
			return true
		await physics_frame
	return bool(enemy.call("is_crowd_resting"))


func _max_x_over(enemy: Node3D, count: int) -> float:
	# Largest x reached during the next `count` physics steps (a woken pursuer
	# walks back into its blocker right after the impulse).
	var best := enemy.global_position.x
	for index in range(count):
		await physics_frame
		best = maxf(best, enemy.global_position.x)
	return best


func _test_crowd_rest() -> void:
	# A Walker pursuing the player along a corridor is blocked head-on by a
	# standing Walker 6.9 m from the player: it must rest its motion queries.
	await new_sandbox(CHARACTER_PISTOL, _corridor())
	var blocker := add_enemy(WALKER, Vector3(6.0, 0.0, 0.0))
	var pursuer := add_enemy(WALKER, Vector3(8.0, 0.0, 0.0), false)
	var crowd_max_slides := _enemy_int_constant("CROWD_MAX_SLIDES")
	check(crowd_max_slides > 0 and crowd_max_slides < 6, "the crowd slide bound is below the engine default 6 (%d)" % crowd_max_slides)
	check(int(pursuer.get("max_slides")) == crowd_max_slides, "ordinary chasers use the bounded crowd slide count")
	check(await _await_rest(pursuer), "a blocked distant pursuer begins to rest")
	check(absf(pursuer.global_position.x - (6.0 + 0.9)) < 0.1, "the pursuer is blocked at its neighbour (x %.2f)" % pursuer.global_position.x)
	var spot := pursuer.global_position
	var queries_before := int(pursuer.get("crowd_motion_queries"))
	var rests_before := int(pursuer.get("crowd_rest_steps"))
	pursuer.call("apply_bleed", 0.5, 2.0, 1)
	var measured := steps(1.0)
	var longest_gap := 0
	var gap := 0
	var last_queries := queries_before
	for index in range(measured):
		await physics_frame
		var now := int(pursuer.get("crowd_motion_queries"))
		if now == last_queries:
			gap += 1
			longest_gap = maxi(longest_gap, gap)
		else:
			gap = 0
		last_queries = now
	var queries := int(pursuer.get("crowd_motion_queries")) - queries_before
	var rested := int(pursuer.get("crowd_rest_steps")) - rests_before
	print("BODY COLLISIONS crowd rest: %d motion queries and %d rest steps in %d physics steps" % [queries, rested, measured])
	check(queries <= int(float(measured) * 0.4) and rested * 2 >= measured, "resting really reduces native motion queries (%d of %d)" % [queries, measured])
	check(longest_gap <= int(pursuer.get("_crowd_rest_ticks")) + 1 and longest_gap <= steps(0.1),
		"no rest lasts longer than 100 ms (%d steps)" % longest_gap)
	check(float(pursuer.get("bleed_damage_taken")) > 0.1 and not bool(pursuer.get("is_dead")), "bleed keeps ticking while the body rests")
	check(planar(pursuer.global_position, spot) < 0.03, "a resting body neither drifts nor accumulates motion")
	# A pending walking shove wakes it for the very next step.
	check(await _await_rest(pursuer), "the pursuer rests again before the shove")
	var shove_queries := int(pursuer.get("crowd_motion_queries"))
	var shove_x := pursuer.global_position.x
	check(float(pursuer.call("receive_body_shove", Vector3(4.0, 0.0, 0.0), null)) > 0.0, "the resting Walker accepts a shove")
	check(not bool(pursuer.call("is_crowd_resting")), "an accepted shove ends the rest at once")
	var shove_peak := await _max_x_over(pursuer, 2)
	check(int(pursuer.get("crowd_motion_queries")) > shove_queries and shove_peak > shove_x + 0.01,
		"the shove is resolved on the next step (moved %.3f m)" % (shove_peak - shove_x))
	# Weapon knockback wakes it for the next step as well.
	check(await _await_rest(pursuer), "the pursuer rests again before the knockback")
	var knock_queries := int(pursuer.get("crowd_motion_queries"))
	var knock_x := pursuer.global_position.x
	pursuer.call("apply_knockback", Vector3.RIGHT, 6.0)
	check(not bool(pursuer.call("is_crowd_resting")), "knockback ends the rest at once")
	var knock_peak := await _max_x_over(pursuer, 2)
	check(int(pursuer.get("crowd_motion_queries")) > knock_queries and knock_peak > knock_x + 0.02,
		"the knockback is resolved on the next step (moved %.3f m)" % (knock_peak - knock_x))
	# A removed blocker opens the path within 100 ms (here: the next steps).
	check(await _await_rest(pursuer), "the pursuer rests again before the blocker leaves")
	var held_x := pursuer.global_position.x
	blocker.get_parent().remove_child(blocker)
	blocker.queue_free()
	var opened_after := -1
	var largest_step := 0.0
	var previous := pursuer.global_position
	for index in range(steps(0.1) + 2):
		await physics_frame
		largest_step = maxf(largest_step, planar(pursuer.global_position, previous))
		previous = pursuer.global_position
		if opened_after < 0 and pursuer.global_position.x < held_x - 0.01:
			opened_after = index + 1
	check(opened_after > 0 and opened_after <= steps(0.1) + 1, "a removed blocker opens the path within 100 ms (%d steps)" % opened_after)
	check(largest_step <= 2.0 / float(Engine.physics_ticks_per_second) * 1.5 + 0.005,
		"waking never releases banked motion (largest step %.3f m)" % largest_step)
	# The retry bound alone (a wall is not a tracked blocker): removing the
	# end wall is noticed by the next retry, at most 100 ms later.
	await new_sandbox(CHARACTER_PISTOL, _corridor())
	var end_wall := _add_box(sandbox, "EndWall", Vector3(5.75, 1.5, 0.0), Vector3(0.5, 3.0, 1.1))
	var walled := add_enemy(WALKER, Vector3(8.0, 0.0, 0.0), false)
	check(await _await_rest(walled), "a pursuer pressing a wall far from the player rests too")
	var wall_x := walled.global_position.x
	end_wall.get_parent().remove_child(end_wall)
	end_wall.queue_free()
	var wall_opened := -1
	for index in range(steps(0.1) + 2):
		await physics_frame
		if wall_opened < 0 and walled.global_position.x < wall_x - 0.01:
			wall_opened = index + 1
	check(wall_opened > 0 and wall_opened <= steps(0.1) + 1, "a removed wall is noticed within 100 ms (%d steps)" % wall_opened)
	# AI clocks keep running during a rest (Scarab weave phase).
	await new_sandbox(CHARACTER_PISTOL, _corridor())
	add_enemy(WALKER, Vector3(6.0, 0.0, 0.0))
	var scarab := add_enemy(SCARAB, Vector3(8.5, 0.0, 0.0), false)
	var weave_while_resting := false
	for index in range(steps(1.5)):
		var resting := bool(scarab.call("is_crowd_resting"))
		var weave := float(scarab.get("weave_time"))
		await physics_frame
		await physics_frame
		if resting and bool(scarab.call("is_crowd_resting")) and not is_equal_approx(float(scarab.get("weave_time")), weave):
			weave_while_resting = true
			break
	check(weave_while_resting, "the Scarab weave clock advances while its motion rests")
	# Near the player a blocked chaser never rests (nearby combat).
	await new_sandbox()
	add_enemy(WALKER, Vector3(1.6, 0.0, 0.0))
	var near := add_enemy(WALKER, Vector3(2.7, 0.0, 0.0), false)
	var near_frames := steps(1.0)
	await physics(near_frames)
	check(int(near.get("crowd_rest_steps")) == 0 and int(near.get("crowd_rests_started")) == 0,
		"a blocked chaser within 3 m of the player never rests")
	check(int(near.get("crowd_motion_queries")) >= near_frames - 2, "it resolves motion every step")
	# Specialists and bosses never rest; their committed motion stays full rate.
	await new_sandbox(CHARACTER_PISTOL, _corridor())
	add_enemy(WALKER, Vector3(8.0, 0.0, 0.0))
	var approaching := add_enemy(JACKAL, Vector3(10.0, 0.0, 0.0), false)
	var jackal_frames := steps(1.0)
	await physics(jackal_frames)
	check(int(approaching.get("state")) == enum_value(approaching, "JackalState", "APPROACH")
		and approaching.global_position.x < 9.2, "the Jackal pursues into the blocker")
	check(int(approaching.get("crowd_rest_steps")) == 0 and int(approaching.get("crowd_motion_queries")) >= jackal_frames - 2,
		"a blocked specialist never rests")
	var crowd_slide_bound := _enemy_int_constant("CROWD_MAX_SLIDES")
	check(crowd_slide_bound > 0 and int(approaching.get("max_slides")) != crowd_slide_bound,
		"specialists keep the default slide count")
	for path in [VULTURE, SCORPION, ABOMINATION, SAINT]:
		var specialist := add_enemy(path, Vector3(-6.0, 0.0, -6.0))
		check(not bool(specialist.call("_allows_crowd_rest")), "%s never rests its motion" % String(path).get_file())
		specialist.get_parent().remove_child(specialist)
		specialist.queue_free()


# --------------------------------------------------------------- arena --

func new_arena(character: int) -> Node:
	release_moves()
	paused = false
	session.selected_character = character
	session.selected_mode = 0
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("spawn_seed", 4243)
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	return arena


func _test_arena_contact_and_rewards() -> void:
	var arena := await new_arena(CHARACTER_PISTOL)
	var hero: CharacterBody3D = arena.player
	arena.run_state.immunity_remaining = 1.0e6
	var walker: CharacterBody3D = arena.director.spawn_definition(load(WALKER), {}, hero.global_position + Vector3(3.0, 0.0, 0.0))
	check(walker != null, "the real director spawns a Walker")
	if walker == null:
		return
	var home := hero.global_position
	var nearest := 99.0
	for index in range(steps(2.5)):
		await physics_frame
		nearest = minf(nearest, planar(walker.global_position, hero.global_position))
	check(planar(hero.global_position, home) < 0.05, "a pressing zombie never moves the real player")
	check(nearest > 0.9 - TOUCH_SLACK, "the real zombie is blocked at the body surface (%.2f m)" % nearest)
	check(bool(walker.call("is_touching_player")), "a blocked zombie still overlaps the infection ContactArea")
	arena.run_state.immunity_remaining = 0.0
	var hits: int = arena.run_state.hits_taken
	arena.combat.poll_contact_hits()
	check(int(arena.run_state.hits_taken) > hits, "contact while blocked infects through the real pipeline")
	arena.run_state.immunity_remaining = 1.0e6
	# A real bullet kills the pressing zombie: one reward, body cleared at once.
	var kills: int = arena.kill_count
	var xp: int = arena.run_state.total_xp
	# Mutation Shards patch: the kill's XP is dropped as ONE shard (paid on
	# collection, covered by tests/regression/mutation_shards.gd).
	var reward: int = int(walker.call("get_xp_reward"))
	var dropped: int = arena.shards.model.dropped_total
	var aim := walker.global_position - hero.global_position
	aim.y = 0.0
	hero.call("_perform_attack", aim.normalized())
	var seen_dead := false
	var cleared := false
	for index in range(12):
		await physics_frame
		if not is_instance_valid(walker):
			break
		if bool(walker.get("is_dead")):
			seen_dead = true
			cleared = walker.collision_layer == 0 and walker.collision_mask == 0
			break
	check(seen_dead or not is_instance_valid(walker), "a real bullet kills the blocked zombie")
	check(cleared or not is_instance_valid(walker), "the dead zombie's body is cleared at once")
	check(int(arena.kill_count) == kills + 1 and reward > 0 and int(arena.shards.model.dropped_total) == dropped + reward
		and int(arena.shards.model.drops) >= 1, "the kill rewards exactly once (one shard with its XP)")
	check(int(arena.run_state.total_xp) >= xp and int(arena.run_state.total_xp) <= xp + reward,
		"no XP beyond that one shard was paid")


func _test_stress_standard_cap() -> void:
	# GAMEPLAY stress at the SHIPPED cap (240, both areas), through the real
	# director default; the 300 candidate and the 500 guard are never used here.
	var arena := await new_arena(CHARACTER_PISTOL)
	var hero: CharacterBody3D = arena.player
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	var cap: int = DirectorRules.SHIPPED_MAX_LIVE_ENEMIES
	check(int(arena.director.max_enemies) == cap, "the real arena runs the shipped %d cap" % cap)
	var definitions: Array[EnemyDefinition] = []
	for path: String in [WALKER, RUNNER, SCARAB]:
		definitions.append(load(path) as EnemyDefinition)
	var center := hero.global_position
	var spawned := 0
	var cell := 0
	var columns := 25
	while spawned < cap and cell < 2000:
		# A 25-wide grid at 1.25 m spacing around the player, 3 m hole.
		var gx := (float(cell % columns) - 12.0) * 1.25
		var gz := (floorf(float(cell) / float(columns)) - 12.0) * 1.25
		cell += 1
		if Vector2(gx, gz).length() < 3.0:
			continue
		var enemy: Node = arena.director.spawn_definition(definitions[spawned % 3], {}, center + Vector3(gx, 0.0, gz))
		if enemy != null:
			spawned += 1
	check(spawned == cap and int(arena.director.live_enemy_count()) == cap, "%d real actors are spawned" % cap)
	check(arena.director.spawn_definition(definitions[0], {}, center + Vector3(40.0, 0.0, 0.0)) == null,
		"actor %d is refused by the shipped cap" % (cap + 1))
	var shift := 0.0
	var started := Time.get_ticks_usec()
	var frames_run := steps(2.0)
	for index in range(frames_run):
		await physics_frame
		shift = maxf(shift, planar(hero.global_position, center))
	var per_frame_ms := float(Time.get_ticks_usec() - started) / 1000.0 / float(frames_run)
	var queries := 0
	var rest_steps := 0
	for child: Node in arena.enemies.get_children():
		queries += int(child.get("crowd_motion_queries"))
		rest_steps += int(child.get("crowd_rest_steps"))
	print("BODY COLLISIONS stress: %d solid actors, %d physics frames, %.2f ms per frame (headless wall clock, informational only), %d motion queries, %d rest steps"
		% [cap, frames_run, per_frame_ms, queries, rest_steps])
	check(per_frame_ms < 1000.0, "smoke: no pathological stall with %d solid bodies" % cap)
	check(rest_steps > 0, "blocked distant pursuers rest under real crowd load (the rest is reachable)")
	var actors: Array[CharacterBody3D] = []
	var solid := true
	var grounded := true
	for child: Node in arena.enemies.get_children():
		var actor := child as CharacterBody3D
		if actor == null or bool(actor.get("is_dead")):
			continue
		actors.append(actor)
		if not has_bits(actor.collision_layer, BODY.ENEMY_HIT | BODY.ENEMY_BODY):
			solid = false
		if absf(actor.global_position.y - center.y) > 0.5:
			grounded = false
	check(actors.size() == cap and int(arena.director.live_enemy_count()) <= cap, "all %d actors stay alive within the cap" % cap)
	check(solid, "every crowd actor is a solid, hittable body")
	check(grounded, "no crowd actor falls through the floor or climbs onto another body")
	check(absf(hero.global_position.y - center.y) < 0.2, "the player is never lifted by the crowd")
	check(shift < 0.1, "a %d-body crowd never shoves the player (%.3f m)" % [cap, shift])
	# Bounded neighbour check through a spatial hash (no all-pairs scan).
	var grid := {}
	for actor in actors:
		var key := Vector2i(floori(actor.global_position.x), floori(actor.global_position.z))
		if not grid.has(key):
			grid[key] = []
		(grid[key] as Array).append(actor)
	var worst := 99.0
	for actor in actors:
		var key := Vector2i(floori(actor.global_position.x), floori(actor.global_position.z))
		var radius_a := float(actor.call("get_body_radius"))
		for dx in range(-1, 2):
			for dz in range(-1, 2):
				for other: CharacterBody3D in grid.get(key + Vector2i(dx, dz), []):
					if other == actor:
						continue
					var ratio := planar(actor.global_position, other.global_position) / (radius_a + float(other.call("get_body_radius")))
					worst = minf(worst, ratio)
	check(worst > 0.7, "no uncontrolled overlap in the %d crowd (closest %.2f of contact distance)" % [cap, worst])
	var kills: int = arena.kill_count
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	check(kills == 0, "the crowd test created no kills")
