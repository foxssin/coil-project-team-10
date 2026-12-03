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
	var plan: Array = (load("res://scripts/challenges/cistern_challenge.gd") as GDScript).WAVES
	var total := 0
	for wave in plan:
		var scarabs := 0
		for recipe in wave:
			total += int(recipe.count)
			if recipe.id == "scarab":
				scarabs += int(recipe.count)
		check(scarabs == 2, "two Scarabs per authored wave")
	check(total == 34, "challenge keeps 34 actors")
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
		var first: Vector3 = enemy._behavior_velocity(0.1, Vector3.FORWARD * 5.0)
		var later: Vector3 = enemy._behavior_velocity(1.0, Vector3.FORWARD * 5.0)
		check(not is_equal_approx(first.x, later.x) and is_equal_approx(first.length(), 3.2), "weave changes direction at bounded speed")
		var kills: Array = []
		enemy.defeated.connect(func(value: Node) -> void: kills.append(value.get_instance_id()))
		var xp: float = arena.run_state.total_xp
		arena.player._perform_attack(Vector3.FORWARD)
		if character != 1:
			# Resolve emitted real bullets against the real target, without flaky aim timing.
			for bullet in arena.bullets.get_children():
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
			check(gi.rumble_requests == count + 1, "one pulse for five shotgun pellets")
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
	# Run all authored waves through the live trial queue and kill/reward path.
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
	for step in range(250):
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
	check(trial.phase == 4 and trial.defeated == 34 and scarabs_seen == 6, "all 34 deaths including six Scarabs clear authored challenge")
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
	check(arena.travel.debug_travel_now(true), "return to surface after clear")
	await frames(8)
	check(arena.get_area_id() == &"surface" and arena.run_state.get_capacity() == 2, "second slot survives area travel")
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

