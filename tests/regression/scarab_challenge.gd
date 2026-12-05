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
		# Mutation Shards patch: the real pipeline drops the kill XP as ONE
		# shard at the death position; collecting it grants the XP.
		var scarab_xp: int = enemy.get_xp_reward()
		check(kills.size() == 1 and arena.shards.model.dropped_total == scarab_xp and arena.shards.model.drops == 1
			and arena.run_state.total_xp == xp, "duplicate hit cannot duplicate kill; real pipeline drops one shard")
		arena.player.global_position = enemy.global_position
		for step in range(12):
			arena.advance_frame(0.05)
		check(arena.run_state.total_xp == xp + scarab_xp, "collecting the Scarab's shard grants its XP once")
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
	var premature_pressure := false
	for step in range(500):
		if trial.phase == 4:
			break
		# Post-clear pressure must not start (or even tick) during the trial.
		if trial.pressure_rounds != 0 or trial.pressure_spawned != 0 or trial.pressure_pending != 0:
			premature_pressure = true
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
	check(not premature_pressure, "no pressure tick, queue or spawn before the verified clear")
	check(is_equal_approx(trial.PRESSURE_INTERVAL, 7.0), "post-clear groups arrive every seven active seconds")
	check(not trial._banner.text.contains("swarm") and not trial._banner.text.contains("Limit"), "completion banner hides spawn countdown and cap")
	check(trial.phase == 4 and trial.defeated == 83 and scarabs_seen == 62, "all 83 deaths including 62 Scarabs clear authored challenge")
	check(trial.replacements == 1, "missing Scarab is requeued without free completion")
	# Reward-chest patch (intentional timing change): the verified clear
	# RESERVES one reward chest; the second slot, bonus level and Cure are
	# paid when the player opens it. Clear, return and milestone stay immediate.
	check(arena.run_state.get_capacity() == 1 and trial.reward_chest_id > 0
		and arena.reward_chests.unopened_in_current_area() == 1, "verified trial clear reserves one reward chest (slot paid on opening)")
	check(trial.reward_claims == 1 and not trial.blocks_return(), "one reward unlocks return")
	trial._complete()
	check(trial.reward_claims == 1 and arena.run_state.get_capacity() == 1 and arena.reward_chests.model.live_count() == 1,
		"duplicate completion cannot repeat reward, add slots or reserve a second chest")
	# Resolve level-ups earned by the wave kills before opening the chest.
	# Mutation Shards patch (intentional migration): the wave kills' XP lies
	# in the room as shards. Sweep them into the player (the same bounded
	# model sweep a one-way return uses), on fixed PLAYING steps, and resolve
	# the level-ups they earn before the chest is opened.
	paused = true
	arena.shards.model.sweep_area(arena.get_area_id())
	for attempt in range(300):
		if arena.flow_state == 0:
			if arena.shards.is_settled():
				break
			arena.advance_frame(0.05)
		elif arena.flow_state == 2:
			await frames(2)
			if not arena.level_ups.current_offer.is_empty():
				arena.level_ups.choose(arena.level_ups.current_offer[0])
			paused = true
		else:
			await frames(1)
			paused = true
	paused = false
	check(arena.flow_state == 0 and arena.shards.is_settled() and arena.shards.model.area_count(&"cistern") == 0
		and arena.shards.model.is_conserved(), "every wave shard was collected (choices resolved) before the chest")
	for step in range(12):
		if not arena.reward_chests.reserved_points().is_empty():
			break
		await frames(1)
	var chest_points: Array = arena.reward_chests.reserved_points()
	check(chest_points.size() == 1, "the Cistern chest is placed while the pressure room is live")
	var level_before_chest: int = arena.run_state.level
	if chest_points.size() == 1:
		arena.player.global_position = (chest_points[0] as Vector3) + Vector3(0.0, 0.0, 1.2)
		root.gui_release_focus()
		check(arena.reward_chests.try_open(), "the chest opens through the real interaction path")
	check(arena.run_state.get_capacity() == 2, "opening grants the second run-owned Cure slot")
	check(arena.run_state.level == level_before_chest + 1, "opening grants exactly one bonus level")
	arena.refresh_hud()
	check(arena.hud.cure_label.text.replace(" ", "").contains("/2"), "HUD displays the second Cure slot")
	check(not arena.reward_chests.try_open() and arena.run_state.get_capacity() == 2, "an opened chest pays nothing again")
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
	var director: Node = arena.director
	# Shipped caps versus the technical guard (DirectorRules LIVE CAPS).
	check(DirectorRules.SHIPPED_MAX_LIVE_ENEMIES == 240 and DirectorRules.CANDIDATE_MAX_LIVE_ENEMIES == 300
		and DirectorRules.HARD_MAX_LIVE_ENEMIES == 500, "shipped 240, research candidate 300 and the technical 500 guard are distinct constants")
	check(trial.PRESSURE_TIERS == [30, 60, 120, 240] and trial.PRESSURE_BATCH == 8,
		"exactly four refill tiers 30/60/120/240 with eight spawns per frame")
	check(trial.PRESSURE_CAP == 240 and trial.PRESSURE_CAP == DirectorRules.SHIPPED_MAX_LIVE_ENEMIES
		and trial.PRESSURE_CAP < DirectorRules.CANDIDATE_MAX_LIVE_ENEMIES,
		"the Cistern top tier is the shipped 240, never the 300 candidate or the technical guard")
	check(trial.pressure_rounds == 0 and trial.pressure_pending == 0 and director.max_enemies == 30,
		"before the first tick nothing is queued and the cap is the first tier")
	# Twelve actors already alive: the first tick queues only the gap to 30.
	var runner_definition: EnemyDefinition = load("res://data/enemies/runner.tres")
	for attempt in range(60):
		if director.live_enemy_count() >= 12:
			break
		director.spawn_definition(runner_definition, {})
	var already_alive: int = director.live_enemy_count()
	check(already_alive >= 12 and already_alive < 30, "a dozen actors stand before the first tick (%d)" % already_alive)
	var expected_tiers := [30, 60, 120, 240, 240]
	for round_index in range(expected_tiers.size()):
		var tier: int = expected_tiers[round_index]
		check(trial.pressure_next_group == tier, "tick %d refills to %d" % [round_index + 1, tier])
		var live_before: int = director.live_enemy_count()
		var spawned_before: int = trial.pressure_spawned
		trial.advance(7.0)
		check(trial.pressure_rounds == round_index + 1 and trial.pressure_current_limit == tier
			and director.max_enemies == tier, "tick %d reaches tier %d (cap %d)" % [round_index + 1, tier, director.max_enemies])
		check(trial.pressure_pending + (trial.pressure_spawned - spawned_before) == maxi(0, tier - live_before),
			"tick %d queues only the gap to %d (no additive group)" % [round_index + 1, tier])
		var first_batch: int = int(trial.pressure_spawned) - spawned_before
		var first_bound: int = int(director.live_enemy_count()) + int(trial.pressure_pending)
		var batch_ok: bool = first_batch <= 8
		var bound_ok: bool = first_bound <= tier
		for batch in range(ceili(float(tier) / 8.0) + 24):
			if trial.pressure_pending <= 0:
				break
			var batch_before: int = trial.pressure_spawned
			trial.advance(0.001)
			batch_ok = batch_ok and trial.pressure_spawned - batch_before <= 8
			bound_ok = bound_ok and director.live_enemy_count() + trial.pressure_pending <= tier
		check(batch_ok, "tier %d: every frame creates at most eight actors" % tier)
		check(bound_ok, "tier %d: live + pending never exceed the reached tier" % tier)
		check(director.live_enemy_count() == tier and trial.pressure_pending == 0,
			"tier %d is filled exactly (%d live)" % [tier, director.live_enemy_count()])
	check(trial.pressure_stage == 4 and trial.pressure_next_group == 240, "after four tiers every tick refills to 240")
	# Already full: later ticks queue nothing, so nothing is banked.
	for idle_round in range(3):
		var full_spawned: int = trial.pressure_spawned
		trial.advance(7.0)
		trial.advance(0.001)
		check(trial.pressure_pending == 0 and trial.pressure_spawned == full_spawned and director.live_enemy_count() == 240,
			"a full room queues and spawns nothing on tick (round %d)" % idle_round)
	# Lost actors are refilled by exactly the gap, never more. They leave like
	# distance cleanup/cap replacement (remove_child + queue_free); a real kill
	# frees its node the same way after the death squash. Real kills are not
	# used here: their XP could open a level-up modal mid-check.
	var victims: Array = []
	for enemy in arena.enemies.get_children():
		if victims.size() >= 10:
			break
		if not enemy.is_dead and not enemy.is_cure_carrier:
			victims.append(enemy)
	for victim: Node in victims:
		victim.get_parent().remove_child(victim)
		victim.queue_free()
	check(director.live_enemy_count() == 230, "ten actors were removed (%d live)" % director.live_enemy_count())
	var refill_spawned: int = trial.pressure_spawned
	trial.advance(7.0)
	check(trial.pressure_pending + (trial.pressure_spawned - refill_spawned) == 10, "the next tick queues exactly the ten missing actors")
	# Something else takes slots meanwhile (as a rescue would): pending shrinks.
	for index in range(4):
		director.spawn_definition(runner_definition, {})
	trial.advance(0.001)
	check(director.live_enemy_count() + trial.pressure_pending <= 240, "pending is clamped when other arrivals take slots")
	for batch in range(8):
		trial.advance(0.001)
	check(director.live_enemy_count() == 240 and trial.pressure_pending == 0, "the refill ends exactly at 240")
	check(trial.pressure_spawned - refill_spawned <= 10, "the refill never exceeds the missing gap")
	var swarm_runners := 0
	var swarm_scarabs := 0
	var swarm_foreign := false
	for enemy in arena.enemies.get_children():
		if enemy.definition.id == &"runner":
			swarm_runners += 1
		elif enemy.definition.id == &"scarab":
			swarm_scarabs += 1
		else:
			swarm_foreign = true
	check(not swarm_foreign and swarm_runners > 0 and swarm_scarabs > 0, "post-clear swarm contains only Runners and Scarabs sharing the cap")
	check(not trial._banner.text.contains("240") and not trial._banner.text.contains("30"), "no cap or tier number in the banner")
	# Rescue remains possible at the cap and also uses a Fast Zombie in Cistern.
	check(director.provide_rescue(false), "rescue can reserve a slot at the 240 tier")
	check(director.rescue_carrier.definition.id == &"runner" and director.live_enemy_count() == 240, "Cistern rescue is a Runner, never a hidden Tank or 241st actor")
	# The technical guard is a research clamp only; gameplay re-applies its tier.
	director.max_enemies = 1000
	check(director.max_enemies == DirectorRules.HARD_MAX_LIVE_ENEMIES, "the setter clamps research requests to the technical guard")
	trial.advance(0.001)
	check(director.max_enemies == 240, "the next pressure frame restores the shipped 240 tier")
	paused = false
	for frame in range(5):
		await physics_frame
	check(director.live_enemy_count() <= 240 and director.max_enemies == 240, "the 240 crowd runs through real physics frames within its tier")
	check(arena.travel.debug_travel_now(true), "return to surface after clear")
	await frames(8)
	check(arena.get_area_id() == &"surface" and arena.run_state.get_capacity() == 2, "second slot survives area travel")
	check(director.max_enemies == 240 and director.max_enemies == DirectorRules.SHIPPED_MAX_LIVE_ENEMIES,
		"leaving Cistern restores the shipped surface 240 cap (the same cap in both areas)")
	check(trial.pressure_pending == 0, "travel clears pending pressure")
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

