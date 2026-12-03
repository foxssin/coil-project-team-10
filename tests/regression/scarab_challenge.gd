extends SceneTree

var checks := 0
var failures := 0
func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL: ", label)
func frames(count: int = 4) -> void:
	for index in range(count):
		await process_frame
func _initialize() -> void:
	run.call_deferred()
func run() -> void:
	var gi: Node = root.get_node("GameInput")
	var gl: Node = root.get_node("GameLocale")
	var ga: Node = root.get_node("GameAudio")
	var gp: Node = root.get_node("GameProgress")
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	# Portal odds are active-home-time only, capped, and can never guarantee a roll.
	var odds := AreaTravelModel.new(null, &"surface", 123)
	check(odds.advance(89.0, &"surface") == AreaTravelModel.EVENT_NONE and odds.discovery_attempts == 0, "no odds before ninety seconds")
	odds.advance(300.0, &"cistern")
	check(odds.discovery_attempts == 0, "underground time cannot roll surface portal")
	for attempt in range(10):
		odds.discovery_attempts = attempt
		check(is_equal_approx(odds.get_discovery_chance(), minf(0.4, 0.1 + attempt * 0.05)), "portal chance rises by five points and caps at forty percent")
	var never_rules := QuicksandRules.new()
	never_rules.discovery_base_chance = 0.0
	never_rules.discovery_chance_step = 0.0
	never_rules.discovery_max_chance = 0.0
	var never := AreaTravelModel.new(never_rules, &"surface", 12)
	for attempt in range(20):
		check(never.advance(90.0 if attempt == 0 else 30.0, &"surface") == AreaTravelModel.EVENT_NONE, "failed rolls never force a guaranteed portal")
	check(never.discovery_attempts == 20, "one bounded odds roll per interval")
	never.force_discovery_due()
	check(never.advance(0.01, &"surface") == AreaTravelModel.EVENT_DISCOVERED, "explicit debug discovery remains deterministic")
	never.decline_discovery()
	check(never.advance(0.01, &"surface") == AreaTravelModel.EVENT_DISCOVERED and never.discovery_attempts == 20, "placement retry does not reroll odds")
	check(never.place_portal(&"surface", Vector3.ZERO, &"cistern"), "successful discovery places one portal")
	never.retire_home_portal()
	never.force_discovery_due()
	check(not never.has_portal(&"surface") and never.advance(10000.0, &"surface") == AreaTravelModel.EVENT_NONE, "retired portal never rediscovers")
	check(not never.place_portal(&"surface", Vector3.ZERO, &"cistern"), "retired portal refuses recreation")
	var model := RunState.new()
	check(model.get_capacity() == 1, "fresh run starts with one Cure slot")
	model.collect_cure()
	check(not model.can_collect_cure(), "1/1 pouch is initially full")
	check(model.unlock_cistern_cure_slot() and model.get_capacity() == 2 and model.cures == 1, "unlock adds capacity without refilling")
	check(model.collect_cure() == RunState.PICKUP_STORED and not model.can_collect_cure(), "second Cure stores; third is rejected")
	check(model.collect_cure() == RunState.PICKUP_FULL, "full 2/2 pouch retains ground pickup")
	check(not model.unlock_cistern_cure_slot() and model.get_capacity() == 2, "second slot cannot stack")
	var restored := RunState.new()
	check(restored.restore_snapshot(model.to_snapshot()) and restored.get_capacity() == 2 and restored.cures == 2, "current snapshot preserves both carried Cures and slot")
	var legacy := model.to_snapshot()
	legacy.version = 4
	check(restored.restore_snapshot(legacy) and restored.get_capacity() == 1 and restored.cures == 1, "legacy snapshot resets reward and clamps inventory")
	check(model.register_hit() == RunState.HIT_CURED and model.cures == 1, "first carried Cure is consumed")
	model.immunity_remaining = 0.0
	check(model.register_hit() == RunState.HIT_CURED and model.cures == 0, "second carried Cure is consumed")
	check(RunState.new().get_capacity() == 1 and model.rules.cure_capacity == 1, "new run and shared rules keep base capacity")
	var definition: EnemyDefinition = load("res://data/enemies/scarab.tres")
	check(definition.max_health == 3 and definition.height > 0.9 and definition.scene != null, "Scarab has real weapon-plane hitbox and authored stats")
	for path in ["res://data/maps/desert_dunes.tres", "res://data/maps/sunken_cistern.tres"]:
		var map: MapDefinition = load(path)
		for stage in map.spawn_stages:
			for enemy in stage.enemies:
				check(enemy.id != &"scarab", "Scarab excluded from regular pool")
	var cistern: MapDefinition = load("res://data/maps/sunken_cistern.tres")
	for stage in cistern.spawn_stages:
		check(stage.enemies.size() == 1 and stage.enemies[0].id == &"runner", "only Fast Zombies in ordinary Cistern spawns")
	var shotgun: CharacterDefinition = load("res://data/characters/scattergunner.tres")
	var shells := UpgradeState.new(shotgun)
	for rank in range(4):
		var stats := shells.get_stats()
		check(stats.projectile_count == 5 + rank * 2 and is_equal_approx(stats.damage * stats.projectile_count, 5.0 + rank), "Extra Pellets rank %d shares the growing volley budget" % rank)
		var payload := AttackPayload.from_stats(stats)
		check(payload.hit_damage(null, false, 0.5) <= stats.damage, "pierce floor cannot inflate a fractional pellet")
		var follow_up := payload.make_follow_up(0.6)
		check(is_equal_approx(follow_up.damage, stats.damage) and follow_up.projectile_count < stats.projectile_count, "Double Blast keeps per-pellet fraction and weaker total")
		if rank < 3:
			check(shells.apply(&"extra_pellets"), "all Extra Pellets ranks remain eligible")
	var plan: Array = (load("res://scripts/challenges/cistern_challenge.gd") as GDScript).WAVES
	var total := 0
	for wave in plan:
		var scarabs := 0
		for recipe in wave:
			check(recipe.id in ["runner", "scarab"], "only Fast Zombies and Scarabs in the trial")
			total += int(recipe.count)
			if recipe.id == "scarab":
				scarabs += int(recipe.count)
		check(scarabs == (22 if wave == plan[2] else 20), "authored wave has twenty or twenty-two Scarabs")
	check(total == 83, "challenge has 83 actors")
	var session: Node = root.get_node("RunSession")
	var saved_character: int = session.selected_character
	for character in [0, 1, 2]:
		session.selected_character = character
		var arena: Node = load("res://scenes/run/arena.tscn").instantiate()
		change_scene_to_node(arena)
		await frames(6)
		arena.director.spawning_enabled = false
		arena.player.set_physics_process(false)
		var enemy: Node = arena.director.spawn_definition(definition, {}, arena.player.global_position + Vector3(0, 0, -2))
		check(enemy != null, "real director creates Scarab")
		if enemy == null:
			continue
		enemy.set_physics_process(false)
		var before: float = enemy.health
		check(enemy.can_infect() and enemy.can_take_damage(), "ground Scarab infects and is always vulnerable")
		enemy.weave_time = 0.0
		var first: Vector3 = enemy._behavior_velocity(0.1, Vector3.FORWARD * 5.0)
		var later: Vector3 = enemy._behavior_velocity(1.0, Vector3.FORWARD * 5.0)
		check(absf(first.x) > 2.0 and first.x * later.x < 0.0 and definition.movement_speed > 3.5, "Scarab has a strong alternating weave and outruns Runners")
		check(not is_equal_approx(first.x, later.x) and is_equal_approx(first.length(), 4.8), "weave changes direction at bounded speed")
		var kills: Array = []
		enemy.defeated.connect(func(value: Node) -> void: kills.append(value.get_instance_id()))
		var xp: float = arena.run_state.total_xp
		if character == 2:
			for rank in range(3):
				arena.player.upgrades.apply(&"extra_pellets")
		arena.player._perform_attack(Vector3.FORWARD)
		if character != 1:
			# Resolve emitted real bullets against the real target, without flaky aim timing.
			for bullet in arena.bullets.get_children():
				if character == 2:
					check(is_equal_approx(bullet.damage, 8.0 / 11.0), "real upgraded shotgun bullet keeps fractional shared damage")
				bullet._strike(enemy)
		check(enemy.health < before, "real weapon damages Scarab: %d" % character)
		if not enemy.is_dead:
			enemy.take_hit(enemy.health)
		check(kills.size() == 1, "Scarab death signals once")
		enemy.take_hit(100.0)
		check(kills.size() == 1 and arena.run_state.total_xp > xp, "duplicate hit cannot duplicate kill; real pipeline grants XP")
		# Feedback is dispatched once per volley, not per pellet, and settings gate it.
		if character == 2:
			gi.device_mode = 1
			gi.active_device = 5
			gi.set_rumble_enabled(true)
			var count: int = gi.rumble_requests
			arena.player._perform_attack(Vector3.FORWARD)
			check(gi.rumble_requests == count + 1, "one pulse for eleven shotgun pellets")
			arena.player.pending_volley = AttackPayload.from_stats(arena.player.upgrades.get_stats()).make_follow_up(0.6)
			arena.player.pending_volley_remaining = 0.0
			arena.player.pending_volley_direction = Vector3.FORWARD
			arena.player._update_pending_volley(0.01)
			check(gi.rumble_requests == count + 2, "Double Blast gets its own pulse")
			arena.player._update_follow_up(10.0)
			check(gi.rumble_requests == count + 2, "pump cue adds no pulse")
			gi.set_rumble_enabled(false)
			arena.player._perform_attack(Vector3.FORWARD)
			check(gi.rumble_requests == count + 2, "disabled rumble sends no pulse")
			gi.set_rumble_enabled(true)
			gi.device_mode = 0
			arena.player._perform_attack(Vector3.FORWARD)
			check(gi.rumble_requests == count + 2, "mouse mode sends no pulse")
		if character == 0:
			# Contact is judged by the real combat poll after an overlap settles.
			var contact: Node = arena.director.spawn_definition(definition, {}, arena.player.global_position)
			contact.set_physics_process(false)
			for step in range(3):
				await physics_frame
			arena.run_state.immunity_remaining = 0.0
			var hits: int = arena.run_state.hits_taken
			arena.combat.poll_contact_hits()
			check(arena.run_state.hits_taken > hits, "Scarab contact uses real infection pipeline")
		change_scene_to_file("res://scenes/ui/menus/title_screen.tscn")
		await frames()
	# Run all authored swarm waves through the live trial queue and kill/reward path.
	var arena: Node = load("res://scenes/run/arena.tscn").instantiate()
	arena.travel_fade_seconds = 0.0
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.travel.debug_enabled = true
	check(arena.travel.debug_travel_now(true), "travel to challenge succeeds")
	await frames(8)
	var trial: Node = arena.encounters[0]
	check(arena.get_area_id() == &"cistern" and trial.blocks_return(), "challenge seals return in cistern")
	check(trial.allows_boss_advance(), "boss schedule has priority during intro")
	paused = true
	var scarabs_seen := 0
	var replaced := false
	for step in range(500):
		if trial.phase == 4:
			break
		if arena.flow_state == 2:
			await frames(2)
			var frozen: Dictionary = trial.snapshot()
			trial.advance(1.0)
			check(trial.snapshot() == frozen, "upgrade modal freezes challenge queue")
			if not arena.level_ups.current_offer.is_empty():
				arena.level_ups.choose(arena.level_ups.current_offer[0])
			paused = true
			continue
		arena.advance_frame(0.25)
		if trial.phase == 2:
			check(not trial.allows_boss_advance(), "active wave defers new boss slot")
			for enemy in arena.enemies.get_children():
				if enemy.is_dead:
					continue
				if enemy.definition.id == &"scarab":
					if not replaced:
						# Lost actors must be replaced rather than counted as kills.
						enemy.get_parent().remove_child(enemy)
						enemy.queue_free()
						replaced = true
						continue
					scarabs_seen += 1
				enemy.take_hit(enemy.health + 1.0)
	paused = false
	check(is_equal_approx(trial.PRESSURE_INTERVAL, 7.0), "post-clear groups arrive every seven active seconds")
	check(not trial._banner.text.contains("swarm") and not trial._banner.text.contains("Limit"), "completion banner hides spawn countdown and cap")
	check(trial.phase == 4 and trial.defeated == 83 and scarabs_seen == 62, "all 83 deaths including 62 Scarabs clear authored challenge")
	check(trial.replacements == 1, "missing Scarab is requeued without free completion")
	check(arena.run_state.get_capacity() == 2, "verified trial clear grants second run-owned Cure slot")
	arena.refresh_hud()
	check(arena.hud.cure_label.text.replace(" ", "").contains("/2"), "HUD displays the second Cure slot")
	check(trial.reward_claims == 1 and not trial.blocks_return(), "one reward unlocks return")
	trial._complete()
	check(trial.reward_claims == 1 and arena.run_state.get_capacity() == 2, "duplicate completion cannot repeat reward or add slots")
	# Resolve the real bonus upgrade before returning to the surface.
	for attempt in range(10):
		await frames(2)
		if arena.flow_state == 2 and not arena.level_ups.current_offer.is_empty():
			arena.level_ups.choose(arena.level_ups.current_offer[0])
		if arena.flow_state == 0:
			break
	# Dispose only already-defeated visual corpses before counting live load.
	for corpse in arena.enemies.get_children():
		if corpse.is_dead:
			corpse.get_parent().remove_child(corpse)
			corpse.queue_free()
	# Escalation starts only AFTER the verified clear and pauses with the flow.
	check(trial.pressure_rounds == 0, "no post-clear groups during the challenge")
	arena.flow.request(RunFlow.State.PAUSED)
	var pressure_time: float = trial.pressure_remaining
	trial.advance(7.0)
	check(is_equal_approx(trial.pressure_remaining, pressure_time), "pause freezes escalation")
	arena.flow.request(RunFlow.State.PLAYING)
	await frames(2)
	paused = true
	for group_size in [10, 20, 40, 80, 160, 320, 640, 1000]:
		check(trial.pressure_next_group == group_size, "next pressure group doubles up to 1000")
		var spawned_before: int = trial.pressure_spawned
		trial.advance(7.0)
		check(trial.pressure_spawned - spawned_before <= 8, "one frame emits at most eight pressure actors")
		for batch in range(130):
			trial.advance(0.001)
		check(arena.director.live_enemy_count() <= 1000 and trial.pressure_pending <= 1000, "live actors and pending queue stay bounded")
	check(arena.director.live_enemy_count() == 1000 and trial.pressure_spawned >= 1000 and arena.director.max_enemies == 1000, "real director creates 1000 actors without old 120 truncation")
	for enemy in arena.enemies.get_children():
		check(enemy.definition.id in [&"runner", &"scarab"], "post-clear swarm contains only requested types")
	# Rescue remains possible at the cap and also uses a Fast Zombie in Cistern.
	check(arena.director.provide_rescue(false), "rescue can reserve a slot at the 1000 cap")
	check(arena.director.rescue_carrier.definition.id == &"runner" and arena.director.live_enemy_count() == 1000, "Cistern rescue is a Runner, never a hidden Tank or 1001st actor")
	paused = false
	for frame in range(5):
		await physics_frame
	check(arena.director.live_enemy_count() <= 1000, "1000 crowd runs through real physics frames within cap")
	check(arena.travel.debug_travel_now(true), "return to surface after clear")
	await frames(8)
	check(arena.get_area_id() == &"surface" and arena.run_state.get_capacity() == 2, "second slot survives area travel")
	check(arena.director.max_enemies == 500, "leaving Cistern restores the surface 500 cap")
	check(arena.areas.model.home_portal_retired and not arena.areas.model.has_portal(&"surface"), "verified return permanently removes quicksand for this run")
	check(not arena.areas.get_hud_state(&"").visible and arena.areas.get_portal_point() == null, "retired portal has no HUD marker or world target")
	check(not arena.travel.debug_travel_now(true), "even debug travel cannot revisit the cleared Cistern")
	var pressure_rounds: int = trial.pressure_rounds
	var pressure_clock: float = trial.pressure_remaining
	trial.advance(30.0)
	check(trial.pressure_rounds == pressure_rounds and is_equal_approx(trial.pressure_remaining, pressure_clock), "surface time cannot advance underground pressure")
	change_scene_to_file("res://scenes/ui/menus/title_screen.tscn")
	await frames(8)
	session.selected_character = saved_character
	gp.end_debug_lease()
	ga.debug_persistence_leases -= 1
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	print("SCARAB CHALLENGE checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)

