extends SceneTree

# ---------------------------------------------------------------------------
# Combat and Identity specialists: Carrion Vulture and Burrowing Scorpion,
# exercised with the REAL arena scene, the real SpawnDirector instancing path,
# the real Player weapons (Pistol, Shotgun, Scythe) and the run's contact
# judge.
#
#   data       definitions, scenes, sanitized attack bounds, weapon plane
#   vulture    every phase transition, fixed landing point, full warning,
#              harmless airborne contact, strike infects only in its circle,
#              grounded recovery is hittable and harmless, pause freeze,
#              off-screen gate
#   scorpion   every phase transition, fixed emerge point, visible trace,
#              full warning, harmless emergence, recovery, bounded hiding
#              (the safety exit surfaces WITHOUT a strike)
#   weapons    real Pistol / Shotgun / Scythe paths against untargetable and
#              vulnerable phases: rejected hits spend no pierce, add no bleed
#              and reward nothing; preexisting bleed is suspended (not lost)
#              and resumes; knockback only in accepting phases
#   budget     simultaneous committed attacks bounded; slots released on
#              death, despawn, travel clean-up and distance cleanup; no
#              reward on despawn
#   spawns     authored weights/costs/time/area pools, per-type caps under a
#              seeded SpawnBudget simulation, unchanged income and live cap,
#              unchanged cistern trial waves
#
# Enemies are advanced through real physics frames, then disabled between
# observations; move_and_slide is never called outside the physics loop. The arena's contact poll is
# called explicitly where a hit is part of the check.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/specialist_enemies.gd
# Prints "SPECIALIST ENEMIES checks=N failures=M"; exits 1 on failure.
# GameInput, GameLocale, GameAudio and GameProgress leases are taken before
# the first scene, so no preference or profile is written.
# ---------------------------------------------------------------------------

const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const VULTURE := "res://data/enemies/carrion_vulture.tres"
const SCORPION := "res://data/enemies/burrowing_scorpion.tres"
const WALKER := "res://data/enemies/walker.tres"
const STEP := 1.0 / 60.0
const CHARACTER_PISTOL := 0
const CHARACTER_SCYTHE := 1
const CHARACTER_SHOTGUN := 2

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node


func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func physics(count: int) -> void:
	for index in range(count):
		await physics_frame


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	var saved_character: int = session.selected_character
	var saved_mode: int = session.selected_mode
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	_test_data()
	_test_spawn_tables()
	await _test_vulture_lifecycle()
	await _test_scorpion_lifecycle()
	await _test_bounded_hiding()
	await _test_weapons()
	await _test_budget_and_cleanup()
	await _test_kill_pipeline()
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
	await create_timer(0.3, true, false, true).timeout
	print("SPECIALIST ENEMIES checks=", checks, " failures=", failures)
	quit(1 if failures > 0 else 0)


# ------------------------------------------------------------- helpers --

func new_arena(character: int = CHARACTER_PISTOL) -> Node:
	paused = false
	session.selected_character = character
	session.selected_mode = 0
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("spawn_seed", 4242)
	change_scene_to_node(arena)
	await frames(4)
	arena.director.spawning_enabled = false
	return arena


func spawn(arena: Node, path: String, offset: Vector3) -> Node:
	var definition: EnemyDefinition = load(path)
	var point: Vector3 = arena.player.global_position + offset
	var enemy: Node = arena.director.spawn_definition(definition, {}, point)
	if enemy != null:
		enemy.set_physics_process(false)
		if "screen_check_override" in enemy:
			enemy.screen_check_override = 1
	return enemy


func _step_ticks(enemy: Node) -> int:
	# Enables the enemy's real physics step from one physics_frame to the next
	# process_frame and returns how many physics ticks it really processed.
	# Usually 1; under host load the main loop runs several catch-up physics
	# ticks before one process frame, and the enemy processes EVERY one of
	# them (its clocks advance by each real delta). Counting only one per loop
	# under-reported real durations (e.g. a full 1.9 s recovery read 1.67 s).
	var extra := [0]
	var count_extra := func() -> void: extra[0] = int(extra[0]) + 1
	enemy.set_physics_process(true)
	await physics_frame
	physics_frame.connect(count_extra)
	await process_frame
	physics_frame.disconnect(count_extra)
	if is_instance_valid(enemy):
		enemy.set_physics_process(false)
	return 1 + int(extra[0])


func step(enemy: Node, seconds: float) -> void:
	var count := int(ceilf(seconds / STEP))
	var done := 0
	while done < count:
		if not is_instance_valid(enemy) or bool(enemy.is_dead):
			return
		done += await _step_ticks(enemy)


func step_until(enemy: Node, state_name: String, limit: float = 15.0) -> float:
	# Real physics seconds stepped until `state_name` is the current state, or -1.0.
	var elapsed := 0.0
	while elapsed < limit:
		if not is_instance_valid(enemy):
			return -1.0
		if String(enemy.get_specialist_state_name()) == state_name:
			return elapsed
		elapsed += STEP * float(await _step_ticks(enemy))
	return elapsed if String(enemy.get_specialist_state_name()) == state_name else -1.0


func flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func state_names(enemy: Node, enum_name: String) -> Array:
	# The enemy's state history as enum names (read from its script).
	var table: Dictionary = enemy.get_script().get_script_constant_map()[enum_name]
	var by_value := {}
	for key: Variant in table:
		by_value[int(table[key])] = String(key)
	var names: Array = []
	for value: int in enemy.state_history:
		names.append(by_value.get(value, "?"))
	return names


func sound_exists(sound: StringName) -> bool:
	if sound == &"":
		return false
	var constants: Dictionary = load("res://scripts/audio/sound_bank.gd").get_script_constant_map()
	return (constants.SFX as Dictionary).has(sound)


func poll_hit(arena: Node) -> bool:
	# One explicit contact poll; true when it was an ACCEPTED hit.
	var before: int = arena.run_state.hits_taken
	arena.combat.poll_contact_hits()
	return int(arena.run_state.hits_taken) > before


func clear_immunity(arena: Node) -> void:
	arena.run_state.immunity_remaining = 0.0


# ---------------------------------------------------------------- data --

func _test_data() -> void:
	var vulture: EnemyDefinition = load(VULTURE)
	var scorpion: EnemyDefinition = load(SCORPION)
	check(vulture != null and vulture.id == &"carrion_vulture" and not vulture.is_boss, "the Carrion Vulture is an ordinary enemy definition")
	check(scorpion != null and scorpion.id == &"burrowing_scorpion" and not scorpion.is_boss, "the Burrowing Scorpion is an ordinary enemy definition")
	check(vulture.special_attack is DiveAttack and scorpion.special_attack is BurrowAttack, "each uses its own attack module")
	check(vulture.scene != null and scorpion.scene != null, "each has a dedicated scene")
	for definition: EnemyDefinition in [vulture, scorpion]:
		check(definition.height >= 1.0 and definition.radius > 0.3, "%s keeps its capsule in the Y = 0.9 weapon plane" % definition.id)
		check(definition.max_alive > 0 and definition.spawn_cost >= 3.0, "%s has a per-type cap and a specialist cost" % definition.id)
		check(definition.xp_reward > 0 and definition.cure_drop_chance <= 0.01, "%s rewards like an ordinary specialist" % definition.id)
		for sound: StringName in [definition.spawn_sound, definition.hit_sound, definition.death_sound,
				definition.telegraph_sound, definition.attack_sound, definition.special_attack.strike_sound]:
			check(sound_exists(sound), "%s sound %s exists in the SoundBank" % [definition.id, sound])
	var burrow := scorpion.special_attack as BurrowAttack
	for sound: StringName in [burrow.burrow_sound, burrow.emerge_sound]:
		check(sound_exists(sound), "scorpion sound %s exists in the SoundBank" % sound)
	# Hard bounds: no data can remove the warning or the recovery window.
	var broken := DiveAttack.new()
	broken.warning_seconds = 0.0
	broken.recovery_seconds = -5.0
	broken.dive_speed = 999.0
	broken.max_dive_distance = INF
	var clean := broken.sanitized() as DiveAttack
	check(clean != null and clean.warning_seconds >= SpecialistAttack.HARD_MIN_WARNING
		and clean.recovery_seconds >= SpecialistAttack.HARD_MIN_RECOVERY
		and clean.dive_speed <= DiveAttack.HARD_MAX_DIVE_SPEED and clean.max_dive_distance <= DiveAttack.HARD_MAX_DIVE_DISTANCE,
		"DiveAttack.sanitized() keeps the warning, recovery and dive bounded")
	var hidden := BurrowAttack.new()
	hidden.max_hidden_seconds = 0.1
	hidden.warning_seconds = 0.1
	var bounded := hidden.sanitized() as BurrowAttack
	check(bounded.warning_seconds >= SpecialistAttack.HARD_MIN_WARNING and bounded.max_hidden_seconds
		>= bounded.burrow_seconds + bounded.max_tunnel_distance / bounded.tunnel_speed + bounded.warning_seconds,
		"BurrowAttack.sanitized() leaves room for a full burrow, tunnel and warning")
	var shared := vulture.special_attack as DiveAttack
	var warning_before := shared.warning_seconds
	var copy := shared.sanitized()
	check(copy != shared and is_equal_approx(shared.warning_seconds, warning_before), "sanitized() returns a copy; shared data stays read-only")


func _test_spawn_tables() -> void:
	var dunes: MapDefinition = load("res://data/maps/desert_dunes.tres")
	var cistern: MapDefinition = load("res://data/maps/sunken_cistern.tres")
	var first_seen := {}
	for stage in dunes.spawn_stages:
		check(stage.weights.size() == stage.enemies.size(), "stage %.0fs has one weight per enemy" % stage.start_time)
		var total := 0.0
		for weight in stage.weights:
			total += weight
		check(absf(total - 1.0) < 0.001, "stage %.0fs weights still sum to 1 (replaced, not added)" % stage.start_time)
		for definition in stage.enemies:
			if not first_seen.has(definition.id):
				first_seen[definition.id] = stage.start_time
	check(first_seen.has(&"burrowing_scorpion") and float(first_seen[&"burrowing_scorpion"]) < 240.0,
		"the Burrowing Scorpion joins the surface pool before the 4:00 boss")
	check(first_seen.has(&"carrion_vulture") and float(first_seen[&"carrion_vulture"]) < 240.0,
		"the Carrion Vulture joins the surface pool before the 4:00 boss")
	var late := dunes.get_stage(600.0)
	var late_ids: Array = []
	for definition in late.enemies:
		late_ids.append(definition.id)
	check(late_ids.has(&"carrion_vulture") and late_ids.has(&"burrowing_scorpion"), "both stay in every later surface stage")
	for stage in cistern.spawn_stages:
		for definition in stage.enemies:
			check(definition.id != &"carrion_vulture" and definition.id != &"burrowing_scorpion",
				"the Sunken Cistern pool has no surface specialist (%.0fs)" % stage.start_time)
	var trial_ids := {}
	for wave in (load("res://scripts/challenges/cistern_challenge.gd") as GDScript).WAVES:
		for recipe in wave:
			trial_ids[String(recipe.id)] = true
	check(trial_ids.keys().size() == 2 and trial_ids.has("runner") and trial_ids.has("scarab") and not trial_ids.has("carrion_vulture") and not trial_ids.has("burrowing_scorpion"),
		"the scripted cistern trial includes Scarabs but no surface specialists")
	var rules: DirectorRules = load("res://data/run/standard_director_rules.tres")
	check(rules.max_live_enemies == DirectorRules.SHIPPED_MAX_LIVE_ENEMIES and rules.max_live_enemies == 240
		and is_equal_approx(rules.base_points_per_second, 1.0)
		and is_equal_approx(rules.points_linear_per_minute, 0.4) and is_equal_approx(rules.points_quadratic_per_minute, 0.07),
		"standard live cap is the shipped 240 and points income is unchanged")
	# Seeded SpawnBudget simulation: per-type caps hold, the overall density
	# never exceeds the live cap, and a specialist appears before 4:00.
	var caps := {&"carrion_vulture": 2, &"burrowing_scorpion": 3}
	for seed_value in [101, 202, 303, 404, 505]:
		var model := SpawnBudget.new(rules, dunes, seed_value)
		var live := {}
		var order: Array = []
		var peak := {}
		var first_specialist := INF
		var specialists := 0
		var total_spawns := 0
		var elapsed := 0.0
		while elapsed < 600.0:
			elapsed += 0.1
			var picks := model.advance(0.1, elapsed, order.size(), live, rules.max_live_enemies)
			for pick in picks:
				var definition: EnemyDefinition = pick.get("definition", null)
				var id: StringName = definition.id if definition != null else &"walker"
				live[id] = int(live.get(id, 0)) + 1
				order.append(id)
				total_spawns += 1
				peak[id] = maxi(int(peak.get(id, 0)), int(live[id]))
				if caps.has(id):
					specialists += 1
					first_specialist = minf(first_specialist, elapsed)
			# Simulated deaths keep a crowd of about 30 (oldest first).
			while order.size() > 30:
				var gone: StringName = order.pop_front()
				live[gone] = maxi(0, int(live.get(gone, 0)) - 1)
		for id: StringName in caps:
			check(int(peak.get(id, 0)) <= int(caps[id]), "seed %d: %s never exceeds max_alive %d" % [seed_value, id, int(caps[id])])
		check(first_specialist < 240.0, "seed %d: a new specialist appears before the 4:00 boss (%.1fs)" % [seed_value, first_specialist])
		check(total_spawns > 0 and float(specialists) / float(total_spawns) < 0.2,
			"seed %d: specialists stay a modest share of arrivals (%d / %d)" % [seed_value, specialists, total_spawns])


# ------------------------------------------------------------- vulture --

func _test_vulture_lifecycle() -> void:
	var arena: Node = await new_arena(CHARACTER_PISTOL)
	var player: Node3D = arena.player
	var home: Vector3 = player.global_position
	var vulture: Node = spawn(arena, VULTURE, Vector3(0, 0, -9))
	check(vulture != null, "a Carrion Vulture spawns through the real director path")
	if vulture == null:
		return
	var dive: DiveAttack = vulture.dive
	check(vulture.attack_budget == arena.director.attack_budget, "the run-owned attack budget is bound before the enemy enters the tree")
	check(vulture.is_airborne() and not vulture.can_take_damage() and not vulture.can_infect(), "it arrives airborne: untargetable and harmless")
	check(absf(float(vulture.bird_root.position.y) - dive.air_height) < 0.2, "the body flies at air_height")
	check(absf(vulture.global_position.y - player.global_position.y) < 0.3, "the collision root stays on the ground")
	var shape: CollisionShape3D = vulture.get_node("CollisionShape3D")
	var capsule := shape.shape as CapsuleShape3D
	check(capsule != null and shape.position.y - capsule.height * 0.5 <= 0.9 and shape.position.y + capsule.height * 0.5 >= 0.9,
		"the hit capsule spans the shared Y = 0.9 weapon plane")
	check(vulture.get_node_or_null("GroundShadow") != null, "a ground shadow marks the airborne bird")
	# Incidental contact while airborne never infects.
	player.global_position = vulture.global_position
	check(not vulture.is_touching_player() and not poll_hit(arena), "flying over the player is never an infection")
	player.global_position = home
	# Off-screen gate: no dive may start off screen.
	vulture.screen_check_override = 0
	check(await step_until(vulture, "CIRCLE", 3.0) >= 0.0, "APPROACH -> CIRCLE near orbit radius")
	vulture.debug_ready_attack()
	await step(vulture, 2.0)
	check(String(vulture.get_specialist_state_name()) == "CIRCLE" and vulture.attacks_started == 0, "no dive starts while off screen")
	vulture.screen_check_override = 1
	vulture.debug_ready_attack()
	var to_warning := await step_until(vulture, "WARNING", 3.0)
	check(to_warning >= 0.0, "CIRCLE -> WARNING once on screen, in range and with a budget slot")
	var snapshot_point: Vector3 = player.global_position
	var center: Vector3 = vulture.strike_center
	check(flat(vulture.dive_origin, snapshot_point) <= dive.max_dive_distance and flat(center, snapshot_point) < 0.05,
		"the landing point is the player's position when the warning starts")
	check(vulture.holds_attack_slot() and vulture.is_marker_visible() and vulture.is_lane_visible(),
		"the warning reserves a slot and shows the lane and strike circle")
	check(not vulture.can_take_damage() and not vulture.can_infect(), "the warning is untargetable and harmless")
	var marker: Node3D = vulture.marker
	check(flat(marker.global_position, center) < 0.01, "the circle sits exactly at the fixed landing point")
	# Observe each real physics tick, including the final warning tick.
	var warning_clock := {"elapsed": float(vulture.state_time)}
	var observe_warning := func() -> void:
		if is_instance_valid(vulture) and String(vulture.get_specialist_state_name()) == "WARNING":
			warning_clock.elapsed = maxf(float(warning_clock.elapsed), float(vulture.state_time))
	physics_frame.connect(observe_warning)
	# Fixed aim: moving the player never moves the landing point.
	player.global_position = home + Vector3(5, 0, 0)
	await step(vulture, 0.4)
	check(vulture.strike_center.is_equal_approx(center), "the landing point never follows the player")
	# Pause freeze: the real physics step stops with the tree.
	var frozen_time: float = vulture.state_time
	paused = true
	vulture.set_physics_process(true)
	await physics(12)
	vulture.set_physics_process(false)
	paused = false
	check(is_equal_approx(float(vulture.state_time), frozen_time), "a paused tree freezes the warning")
	var rest := await step_until(vulture, "DIVE", 3.0)
	physics_frame.disconnect(observe_warning)
	var warning_elapsed: float = float(warning_clock.elapsed) + STEP
	check(rest >= 0.0 and warning_elapsed >= dive.warning_seconds - 0.001,
		"the full warning (%.2fs) elapses before the committed dive" % warning_elapsed)
	check(not vulture.can_take_damage() and not vulture.can_infect() and vulture.dives_started == 1, "the dive is committed, untargetable and harmless")
	var dive_start: Vector3 = vulture.global_position
	await step(vulture, 0.1)
	check(flat(vulture.global_position, center) < flat(dive_start, center) or String(vulture.get_specialist_state_name()) == "STRIKE",
		"the dive follows the lane towards the fixed point")
	check(await step_until(vulture, "STRIKE", 2.0) >= 0.0, "DIVE -> STRIKE at the landing point")
	check(flat(vulture.global_position, center) < 0.05, "it lands exactly on the marked point")
	check(vulture.can_take_damage() and vulture.can_infect() and vulture.is_striking(), "the strike is hittable and harmful")
	check(float(vulture.bird_root.position.y) < 0.05, "the body is on the ground at the strike")
	# Inside the circle: one accepted bite through the ordinary judge.
	clear_immunity(arena)
	player.global_position = Vector3(center.x + 0.6, home.y, center.z)
	check(poll_hit(arena), "the landing infects inside the marked circle")
	player.global_position = home
	check(await step_until(vulture, "RECOVER", 1.0) >= 0.0, "STRIKE -> RECOVER")
	check(vulture.can_take_damage() and not vulture.can_infect() and not vulture.holds_attack_slot(),
		"recovery is hittable, harmless and releases the budget slot")
	clear_immunity(arena)
	player.global_position = vulture.global_position
	check(not poll_hit(arena), "touching a recovering vulture never infects")
	player.global_position = home
	vulture.apply_knockback(Vector3(1, 0, 0), 4.0)
	check(vulture.knockback_velocity.length() > 0.0, "recovery accepts knockback")
	var recover_time := await step_until(vulture, "ASCEND", 5.0)
	check(recover_time >= dive.recovery_seconds - 0.001 and recover_time >= SpecialistAttack.HARD_MIN_RECOVERY,
		"the grounded recovery lasts %.2fs" % recover_time)
	check(not vulture.can_take_damage() and vulture.cooldown_remaining > 0.0, "ASCEND is untargetable and starts the cooldown")
	vulture.knockback_velocity = Vector3.ZERO
	vulture.apply_knockback(Vector3(1, 0, 0), 4.0)
	check(vulture.knockback_velocity.length() == 0.0, "airborne phases ignore knockback")
	check(await step_until(vulture, "CIRCLE", 2.0) >= 0.0, "ASCEND -> CIRCLE")
	var names := state_names(vulture, "VultureState")
	check(str(names).contains("APPROACH") and names.slice(names.find("WARNING")) == ["WARNING", "DIVE", "STRIKE", "RECOVER", "ASCEND", "CIRCLE"],
		"every vulture phase is visited in order %s" % str(names))
	# A second dive with the player outside the circle is harmless.
	clear_immunity(arena)
	vulture.debug_ready_attack()
	await step_until(vulture, "WARNING", 6.0)
	player.global_position = vulture.strike_center + Vector3(dive.strike_radius + 1.5, 0, 0)
	await step_until(vulture, "STRIKE", 4.0)
	check(not poll_hit(arena), "a strike outside the player's position does not infect")
	player.global_position = home


# ------------------------------------------------------------ scorpion --

func _test_scorpion_lifecycle() -> void:
	var arena: Node = await new_arena(CHARACTER_PISTOL)
	var player: Node3D = arena.player
	var home: Vector3 = player.global_position
	var scorpion: Node = spawn(arena, SCORPION, Vector3(0, 0, -7))
	check(scorpion != null, "a Burrowing Scorpion spawns through the real director path")
	if scorpion == null:
		return
	var burrow: BurrowAttack = scorpion.burrow
	check(scorpion.can_take_damage() and scorpion.can_infect(), "on the surface it is hittable and its body infects like a zombie")
	scorpion.debug_ready_attack()
	var to_burrow := await step_until(scorpion, "BURROW", 3.0)
	check(to_burrow >= 0.0, "SURFACE -> BURROW in range, on screen and with a slot")
	var center: Vector3 = scorpion.strike_center
	check(flat(center, player.global_position) < 0.05, "the emerge point is the player's position when it digs in")
	check(scorpion.holds_attack_slot() and scorpion.is_marker_visible(), "the circle is shown the moment it digs in")
	check(not scorpion.can_take_damage() and not scorpion.can_infect(), "BURROW is untargetable and harmless")
	player.global_position = home + Vector3(-6, 0, 0)
	var burrow_time := await step_until(scorpion, "TUNNEL", 2.0)
	check(burrow_time >= burrow.burrow_seconds - 0.02, "it sinks for burrow_seconds")
	check(scorpion.is_trace_visible() and not scorpion.can_take_damage(), "a sand mound shows it underground")
	var tunnel_start: Vector3 = scorpion.global_position
	await step(scorpion, 0.2)
	check(flat(scorpion.global_position, center) < flat(tunnel_start, center), "it travels towards the fixed point")
	check(scorpion.strike_center.is_equal_approx(center), "the emerge point never follows the player")
	var tunnel_time := await step_until(scorpion, "WARNING", 3.0)
	check(tunnel_time >= 0.0 and flat(scorpion.global_position, center) < 0.05, "TUNNEL -> WARNING under the marked point")
	clear_immunity(arena)
	player.global_position = center
	check(not scorpion.can_infect() and not poll_hit(arena), "standing on the buried scorpion never infects")
	player.global_position = home + Vector3(-6, 0, 0)
	var warning_time := await step_until(scorpion, "EMERGE", 3.0)
	check(warning_time >= burrow.warning_seconds - 0.001, "the full warning (%.2fs) elapses under the marker" % warning_time)
	check(scorpion.can_take_damage() and not scorpion.can_infect(), "EMERGE is hittable and harmless")
	clear_immunity(arena)
	player.global_position = center
	check(not poll_hit(arena), "emergence never hurts, even on top of the player")
	player.global_position = home + Vector3(-6, 0, 0)
	check(await step_until(scorpion, "WINDUP", 2.0) >= burrow.emerge_seconds - 0.02, "EMERGE -> WINDUP")
	check(scorpion.can_take_damage() and not scorpion.can_infect(), "the windup is hittable and harmless")
	check(await step_until(scorpion, "STRIKE", 2.0) >= burrow.windup_seconds - 0.02, "WINDUP -> STRIKE")
	clear_immunity(arena)
	player.global_position = center + Vector3(0.5, 0, 0)
	check(scorpion.is_striking() and poll_hit(arena), "the sting infects inside the marked circle")
	player.global_position = home + Vector3(-6, 0, 0)
	check(await step_until(scorpion, "RECOVER", 1.0) >= 0.0, "STRIKE -> RECOVER")
	check(scorpion.can_take_damage() and not scorpion.can_infect() and not scorpion.holds_attack_slot(),
		"recovery is hittable, harmless and releases the slot")
	var recover_time := await step_until(scorpion, "SURFACE", 4.0)
	check(recover_time >= burrow.recovery_seconds - 0.001, "recovery lasts %.2fs" % recover_time)
	check(scorpion.cooldown_remaining > 0.0 and scorpion.max_hidden_observed <= burrow.max_hidden_seconds,
		"back on the surface with a cooldown; hiding stayed bounded (%.2fs)" % scorpion.max_hidden_observed)
	var names := state_names(scorpion, "ScorpionState")
	check(names == ["SURFACE", "BURROW", "TUNNEL", "WARNING", "EMERGE", "WINDUP", "STRIKE", "RECOVER", "SURFACE"],
		"every scorpion phase is visited in order %s" % str(names))
	player.global_position = home


func _test_bounded_hiding() -> void:
	var arena: Node = await new_arena(CHARACTER_PISTOL)
	var scorpion: Node = spawn(arena, SCORPION, Vector3(0, 0, -7))
	if scorpion == null:
		check(false, "scorpion for the bounded-hiding check")
		return
	scorpion.debug_ready_attack()
	await step_until(scorpion, "TUNNEL", 4.0)
	check(String(scorpion.get_specialist_state_name()) == "TUNNEL", "the scorpion is travelling underground")
	var strikes_before: int = scorpion.strikes
	# Simulate an impossible stall: the safety bound must surface it at once.
	scorpion.hidden_time = scorpion.burrow.max_hidden_seconds + 0.01
	await step(scorpion, STEP)
	check(String(scorpion.get_specialist_state_name()) == "EMERGE" and scorpion.forced_surfacings == 1,
		"exceeding max_hidden_seconds surfaces the scorpion immediately")
	check(not scorpion.is_marker_visible(), "the forced exit hides the strike marker")
	await step_until(scorpion, "RECOVER", 2.0)
	check(scorpion.strikes == strikes_before and not scorpion.holds_attack_slot(),
		"a forced surfacing skips the strike (no unwarned hit) and frees its slot")


# ------------------------------------------------------------- weapons --

func _test_weapons() -> void:
	for entry in [[CHARACTER_PISTOL, "Pistol"], [CHARACTER_SHOTGUN, "Shotgun"], [CHARACTER_SCYTHE, "Scythe"]]:
		var arena: Node = await new_arena(int(entry[0]))
		check(String(arena.player.weapon.display_name) == String(entry[1]), "%s run uses the real weapon" % entry[1])
		await _weapon_case(arena, VULTURE, "WARNING", "RECOVER", String(entry[1]))
		arena = await new_arena(int(entry[0]))
		await _weapon_case(arena, SCORPION, "WARNING", "RECOVER", String(entry[1]))


func _place_front(arena: Node, enemy: Node, distance: float) -> Vector3:
	# Stand `distance` metres behind the enemy (+Z) and aim at it (-Z).
	var spot: Vector3 = enemy.global_position + Vector3(0, 0, distance)
	arena.player.global_position = Vector3(spot.x, arena.player.global_position.y, spot.z)
	var aim: Vector3 = enemy.global_position - arena.player.global_position
	aim.y = 0.0
	return aim.normalized()


func _fire(arena: Node, direction: Vector3) -> void:
	arena.run_state.immunity_remaining = 5.0
	arena.player._perform_attack(direction)
	await physics(24)


func _weapon_case(arena: Node, path: String, hidden_state: String, open_state: String, weapon: String) -> void:
	var enemy: Node = spawn(arena, path, Vector3(0, 0, -7))
	if enemy == null:
		check(false, "%s: specialist spawned" % weapon)
		return
	var label := "%s vs %s" % [weapon, enemy.definition.id]
	enemy.debug_ready_attack()
	await step(enemy, 0.6)
	await step_until(enemy, hidden_state, 6.0)
	check(String(enemy.get_specialist_state_name()) == hidden_state and not enemy.can_take_damage(),
		"%s: reached the untargetable %s phase" % [label, hidden_state])
	var melee: bool = arena.player.is_melee()
	var aim := _place_front(arena, enemy, 2.2)
	# An ordinary zombie right behind the specialist on the same line.
	var walker: Node = arena.director.spawn_definition(load(WALKER), {}, enemy.global_position + Vector3(0, 0, -1.4))
	if walker != null:
		walker.set_physics_process(false)
	var health: float = enemy.health
	var kills: int = arena.kill_count
	var spawned: int = arena.combat.bullets_spawned
	await _fire(arena, aim)
	check(is_equal_approx(float(enemy.health), health) and enemy.bleed_stacks.is_empty(),
		"%s: the untargetable phase takes no damage and no bleed" % label)
	check(not enemy.is_dead, "%s: no kill or reward from a rejected hit" % label)
	if not melee:
		check(arena.combat.bullets_spawned > spawned, "%s: the real projectile path fired" % label)
		check(not is_instance_valid(walker) or bool(walker.is_dead) or arena.kill_count > kills,
			"%s: the shot passes through without spending pierce and hits the zombie behind" % label)
	else:
		check(arena.combat.melee_swings >= 1, "%s: the real Scythe swing resolved" % label)
	if is_instance_valid(walker) and not bool(walker.is_dead):
		walker.get_parent().remove_child(walker)
		walker.queue_free()
	# Preexisting bleed is SUSPENDED while untargetable (applied directly in
	# an earlier targetable moment would be lost otherwise): forced stack.
	enemy.bleed_stacks.append({"per_tick": 0.1, "ticks_left": 4})
	enemy.bleed_tick_timer = 0.5
	var stacks_before := str(enemy.bleed_stacks)
	var bleed_before: float = enemy.bleed_damage_taken
	await step(enemy, 0.3)
	check(str(enemy.bleed_stacks) == stacks_before and is_equal_approx(float(enemy.bleed_damage_taken), bleed_before)
		and is_equal_approx(float(enemy.bleed_tick_timer), 0.5),
		"%s: earned bleed pauses with its remaining ticks while untargetable" % label)
	# Drive to the vulnerable phase and hit it with the real weapon.
	var reached := await step_until(enemy, open_state, 8.0)
	check(reached >= 0.0 and enemy.can_take_damage(), "%s: reached the vulnerable %s phase" % [label, open_state])
	var bleed_resume: float = enemy.bleed_damage_taken
	await step(enemy, 0.55)
	check(float(enemy.bleed_damage_taken) > bleed_resume or bool(enemy.is_dead), "%s: suspended bleed resumes once targetable" % label)
	if bool(enemy.is_dead) or not is_instance_valid(enemy):
		return
	aim = _place_front(arena, enemy, 2.2)
	health = enemy.health
	await _fire(arena, aim)
	check(not is_instance_valid(enemy) or bool(enemy.is_dead) or float(enemy.health) < health,
		"%s: the real weapon connects during %s" % [label, open_state])


# -------------------------------------------------------------- budget --

func _test_budget_and_cleanup() -> void:
	var arena: Node = await new_arena(CHARACTER_PISTOL)
	var budget: SpecialistAttackBudget = arena.director.attack_budget
	var list: Array = []
	for offset in [Vector3(-8, 0, -2), Vector3(8, 0, -2)]:
		list.append(spawn(arena, VULTURE, offset))
	for offset in [Vector3(0, 0, -7), Vector3(5, 0, -6), Vector3(-5, 0, -6)]:
		list.append(spawn(arena, SCORPION, offset))
	var peak_total := 0
	var peak_vultures := 0
	for enemy in list:
		enemy.debug_ready_attack()
	for index in range(240):
		for enemy in list:
			if is_instance_valid(enemy) and not bool(enemy.is_dead):
				enemy.set_physics_process(true)
		await physics_frame
		await process_frame
		for enemy in list:
			if is_instance_valid(enemy):
				enemy.set_physics_process(false)
		peak_total = maxi(peak_total, budget.active_count())
		peak_vultures = maxi(peak_vultures, budget.count_kind(&"carrion_vulture"))
	check(peak_total >= 1 and peak_total <= SpecialistAttackBudget.DEFAULT_CAPACITY,
		"simultaneous committed attacks stay within the run budget (peak %d)" % peak_total)
	check(peak_vultures <= 1, "at most one vulture dives at a time")
	check(budget.refused > 0, "surplus specialists were refused and kept waiting")
	var kills: int = arena.kill_count
	# Despawn (no death) releases the slot and rewards nothing.
	var holder: Node = null
	for enemy in list:
		if budget.holds(enemy):
			holder = enemy
			break
	if holder != null:
		var before := budget.active_count()
		holder.get_parent().remove_child(holder)
		holder.queue_free()
		await frames(2)
		check(budget.active_count() == before - 1 and arena.kill_count == kills, "a despawned holder frees its slot without a kill")
	# Travel-style clean-up removes every transient actor: all slots free.
	arena.combat.clear_transient_actors(null)
	await frames(2)
	check(budget.active_count() == 0 and arena.kill_count == kills, "area clean-up releases every slot and rewards nothing")
	check(arena.progress_run.get_kills(&"carrion_vulture") == 0 and arena.progress_run.get_kills(&"burrowing_scorpion") == 0,
		"cleaned-up specialists never reach the kill tally")
	# Real death while holding: a scorpion in its windup.
	var scorpion: Node = spawn(arena, SCORPION, Vector3(0, 0, -7))
	scorpion.debug_ready_attack()
	await step(scorpion, 0.6)
	await step_until(scorpion, "WINDUP", 8.0)
	check(scorpion.holds_attack_slot() and scorpion.can_take_damage(), "a scorpion holds its slot through the windup")
	scorpion.take_hit(float(scorpion.health) + 1.0)
	check(bool(scorpion.is_dead) and not scorpion.holds_attack_slot() and budget.active_count() == 0,
		"a real death releases the slot at once")
	check(arena.kill_count == kills + 1 and arena.progress_run.get_kills(&"burrowing_scorpion") == 1, "the real death is one counted kill")
	# Distance cleanup while holding (no death, no reward).
	var vulture: Node = spawn(arena, VULTURE, Vector3(0, 0, -9))
	vulture.debug_ready_attack()
	await step_until(vulture, "WARNING", 6.0)
	check(vulture.holds_attack_slot(), "a warning vulture holds its slot")
	arena.player.global_position += Vector3(120, 0, 0)
	vulture._physics_process(STEP)
	await frames(2)
	check(not is_instance_valid(vulture) and budget.active_count() == 0 and arena.kill_count == kills + 1,
		"distance cleanup frees the vulture and its slot without a kill")


# --------------------------------------------------------- kill pipeline --

func _test_kill_pipeline() -> void:
	var arena: Node = await new_arena(CHARACTER_PISTOL)
	var vulture: Node = spawn(arena, VULTURE, Vector3(0, 0, -9))
	var xp_before: int = arena.run_state.xp + arena.run_state.level * 100000
	vulture.take_hit(100.0)
	check(not bool(vulture.is_dead) and arena.kill_count == 0, "an airborne vulture cannot be killed directly")
	vulture.debug_ready_attack()
	await step_until(vulture, "WARNING", 6.0)
	arena.player.global_position += Vector3(6, 0, 0)
	await step_until(vulture, "RECOVER", 6.0)
	var reward: int = vulture.get_xp_reward()
	vulture.take_hit(float(vulture.health) + 1.0)
	check(bool(vulture.is_dead) and arena.kill_count == 1, "a grounded vulture dies once through the shared pipeline")
	# Mutation Shards patch: the ordinary pipeline drops the kill XP as one
	# shard at the death position; collecting it awards the XP.
	check(reward > 0 and arena.shards.model.dropped_total == reward and arena.shards.model.drops == 1,
		"its kill drops its XP as one shard through the ordinary pipeline")
	arena.player.global_position = vulture.global_position
	for step in range(12):
		arena.advance_frame(0.05)
	check(arena.run_state.xp + arena.run_state.level * 100000 > xp_before, "its kill awards XP through the ordinary pipeline")
	check(arena.progress_run.get_kills(&"carrion_vulture") == 1, "the kill is tallied by stable enemy id")
	check(String(vulture.get_specialist_state_name()) == "DEATH" and not vulture.is_marker_visible(), "death is terminal and hides the marker")
	vulture.take_hit(5.0)
	check(arena.kill_count == 1, "a corpse cannot die twice")
