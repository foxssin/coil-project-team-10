extends SceneTree

# ---------------------------------------------------------------------------
# CHARACTER BALANCE: the approved character-balance package, natively.
#
#   hot barrel    Hot Barrel (stable id long_barrel): 12/10/8 VALID trigger
#                 periodicity (projectiles, splits, impacts never count;
#                 disabled and paused attempts never count), no catch-up on
#                 rank changes, split damage conservation of the doubled
#                 budget, bounded 64 m/s special speed with the ordinary 18 m
#                 range (real flight), in-flight snapshots, truthful preview,
#                 shared immutable trail/crit resources
#   ricochet      Pierce is spent before Ricochet on a real flight; the first
#                 real redirect turns the bullet gold (halo + gold trail),
#                 hot keeps its fire trail, crit keeps its core; hit-ID dedup
#                 and chain damage unchanged
#   heavy impact  Heavy Impact (stable id stopping_power): knockback 4/6.5/9,
#                 reference pellet = budget / BASE pellets (5 -> 1.0, Extra
#                 Pellets 3 -> 1.6 regardless of 11 pellets), real slide-
#                 contact impacts: 3 per trigger (shared with Double Blast),
#                 once per source, once per target, never self, walls and
#                 airborne phases give nothing, a Tank stops the shove without
#                 a train, no recursion, a secondary kill rewards once
#   soul harvest  Soul Harvest (stable id heavy_slash): 8/6/4 scythe kills
#                 (melee and primary bleed only), duplicate callbacks ignored,
#                 refresh not stack, 1.5 s of ACTIVE time (pause and modal
#                 freeze it), walk cap 1.5 with blessings, dash unaffected,
#                 rank-up fabricates nothing, base scythe knockback 6
#   sand step     the Desert Reaper owns Sand Step at rank 0 (3.2 s / 4.5 m,
#                 no slot, real dash distance), ranks 3.0/2.4/1.8 s and
#                 4.5/5.0/5.5 m take one slot; other characters have none
#   bleed spread  remaining PRIMARY bleed splits (1/2/3 nearest within 3 m),
#                 conserved exactly, tick times kept, phased/full enemies
#                 skipped, inherited bleed never spreads or counts, impact
#                 kills never spread, queue bounds 32 / 2 sources / 6
#                 transfers per step, active-time aging, travel cancels
#   lifecycle     travel keeps counters and cancels pending spreads; Restart
#                 resets everything
#   stress        240 real actors: a mass bleed death wave and repeated Heavy
#                 Impact salvos stay within every per-step bound (headless
#                 functional coverage, NOT rendered-FPS proof)
#
# Physics runs only through real physics frames. The SpawnDirector and enemy
# scenes are never named statically: the arena owns its director and enemies
# are spawned through it at runtime (cold SceneTree CLI start safe).
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/character_balance.gd
# Prints "CHARACTER BALANCE checks=N failures=M"; exits 1 on failure.
# GameInput, GameLocale, GameAudio and GameProgress leases are taken first, so
# no preference or profile is written; the real profile stamp is compared.
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/upgrades/upgrade_catalog.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const ImpactContext := preload("res://scripts/combat/impact_context.gd")
const BleedSpread := preload("res://scripts/combat/bleed_spread.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PLAYER_SCENE := "res://scenes/player/player.tscn"
const REAL_PROFILE := "user://profiles/local/profile.json"
const WALKER := "res://data/enemies/walker.tres"
const TANK := "res://data/enemies/tank.tres"
const VULTURE := "res://data/enemies/carrion_vulture.tres"
const GUNSLINGER := 0
const REAPER := 1
const SCATTERGUNNER := 2
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_UPGRADE := 2

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node
var captured: Array = []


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


func steps(seconds: float) -> int:
	return int(ceilf(seconds * float(Engine.physics_ticks_per_second)))


func near(a: float, b: float, tolerance: float = 0.0001) -> bool:
	return absf(a - b) <= tolerance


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
	gl.set_locale_now("en")
	_test_stable_ids_and_data()
	_test_stats_and_previews()
	_test_sand_step_model()
	_test_attribution_policy_and_contexts()
	_test_spread_queue_model()
	await _test_hot_barrel_periodicity()
	await _test_hot_barrel_damage_speed_range()
	await _test_pierce_then_ricochet_visuals()
	await _test_heavy_impact_single()
	await _test_heavy_impact_budget()
	await _test_heavy_impact_contacts()
	await _test_heavy_impact_double_blast()
	await _test_soul_harvest()
	await _test_sand_step_runtime()
	await _test_bleed_spread_runtime()
	await _test_bleed_spread_secondary()
	await _test_travel_and_restart()
	await _test_stress_bleed_wave()
	await _test_stress_impact_salvos()
	release_inputs()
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
	print("CHARACTER BALANCE checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)


# ------------------------------------------------------------- helpers --

func _real_profile_stamp() -> String:
	if not FileAccess.file_exists(REAL_PROFILE):
		return "missing"
	return "present:%d" % FileAccess.get_modified_time(REAL_PROFILE)


func release_inputs() -> void:
	for action: StringName in [&"shoot", &"dash", &"move_left", &"move_right", &"move_forward", &"move_back"]:
		Input.action_release(action)


func character(index: int) -> CharacterDefinition:
	return load("res://scripts/characters/character_catalog.gd").get_definition(index)


func new_arena(character_index: int, mode: int = 0) -> Node:
	release_inputs()
	paused = false
	session.selected_character = character_index
	session.selected_mode = mode
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	arena.set("spawn_seed", 9191)
	arena.set("upgrade_seed", 6161)
	arena.set("area_seed", 77)
	change_scene_to_node(arena)
	await frames(5)
	arena.director.spawning_enabled = false
	arena.run_state.immunity_remaining = 1.0e6
	arena.combat.clear_transient_actors(null)
	await physics(2)
	return arena


func spawn(arena: Node, path: String, offset: Vector3, health_multiplier: float = 1.0, xp: int = 0) -> Node3D:
	# The real director path; the actor then stands still (instance speed 0)
	# but keeps its real physics step, collisions and bleed. XP defaults to 0
	# so mass kills never open a level-up modal (which pauses the tree)
	# unless a check asks for the reward explicitly.
	var hero: Node3D = arena.player
	var at := hero.global_position + offset
	var enemy: Node3D = arena.director.spawn_definition(load(path),
		{"health_multiplier": health_multiplier, "xp_reward": xp}, at)
	if enemy != null:
		enemy.set("movement_speed", 0.0)
		if "screen_check_override" in enemy:
			enemy.set("screen_check_override", 0)
		var dive: Variant = enemy.get("dive")
		if dive is DiveAttack:
			(dive as DiveAttack).orbit_speed = 0.0
	return enemy


func give(arena: Node, id: StringName, ranks: int) -> bool:
	var ok := true
	for index in range(ranks):
		ok = bool(arena.player.apply_upgrade(id)) and ok
	return ok


func capture(_origin: Vector3, _direction: Vector3, payload: AttackPayload, critical: bool) -> void:
	captured.append([payload, critical])


func health_lost(enemy: Node) -> float:
	return float(enemy.get("max_health")) - float(enemy.get("health"))


func add_wall(arena: Node, center: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "TestWall"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	arena.add_child(body)
	body.global_position = center
	return body


# -------------------------------------------------------------- model --

func _test_stable_ids_and_data() -> void:
	# Stable IDs kept (no migration): only names, descriptions and data change.
	var hot: UpgradeDefinition = Catalog.get_definition(&"long_barrel")
	var impact: UpgradeDefinition = Catalog.get_definition(&"stopping_power")
	var harvest: UpgradeDefinition = Catalog.get_definition(&"heavy_slash")
	check(hot != null and hot.display_name == "HOT BARREL" and hot.max_rank == 3, "long_barrel is HOT BARREL with 3 ranks")
	check(impact != null and impact.display_name == "HEAVY IMPACT" and impact.max_rank == 3, "stopping_power is HEAVY IMPACT with 3 ranks")
	check(harvest != null and harvest.display_name == "SOUL HARVEST" and harvest.max_rank == 3, "heavy_slash is SOUL HARVEST with 3 ranks")
	check(not hot.has_stat("speed_mult") and not hot.has_stat("range_mult"), "Hot Barrel has no permanent speed/range increase")
	check(not harvest.has_stat("knockback_mult") and not harvest.has_stat("knockback_add"), "Soul Harvest removed Heavy Slash's knockback multiplier")
	check(Catalog.validate().is_empty(), "the upgrade catalog validates (%s)" % str(Catalog.validate()))
	var split: UpgradeDefinition = Catalog.get_definition(&"split_shot")
	check(split.get_value("extra_projectiles", 1) == 2.0 and split.get_value("extra_projectiles", 3) == 6.0,
		"Split Shot keeps 3/5/7 projectiles (no 4-projectile nerf)")
	var pellets: UpgradeDefinition = Catalog.get_definition(&"extra_pellets")
	check(is_equal_approx(pellets.get_value("damage_mult", 3), 1.6), "Extra Pellets keeps its 5/6/7/8 salvo budget")
	# Descriptions are explicit about the pierce-first policy.
	check(String(Catalog.get_definition(&"piercing_rounds").description).contains("before any Ricochet")
		and String(Catalog.get_definition(&"ricochet").description).contains("Pierce is spent"),
		"Pierce and Ricochet descriptions state the pierce-first order")
	for locale in ["de", "pl"]:
		var translation: Translation = TranslationServer.get_translation_object(locale)
		for message in ["HOT BARREL", "HEAVY IMPACT", "SOUL HARVEST", "Hot Barrel: READY", "Impact damage",
				"every {count} kills", String(hot.description), String(impact.description), String(harvest.description)]:
			check(not String(translation.get_message(message)).is_empty(), "%s translates %s" % [locale, message])


func _test_stats_and_previews() -> void:
	var pistol := character(GUNSLINGER)
	var pistol_pool: Array = Catalog.for_character(&"gunslinger")
	for rank in range(1, 4):
		var stats := WeaponStats.build(pistol.weapon, {&"long_barrel": rank}, pistol_pool)
		check(stats.hot_barrel_every == [12, 10, 8][rank - 1] and is_equal_approx(stats.hot_damage_mult, 2.0),
			"Hot Barrel rank %d: every %d, x2 damage" % [rank, stats.hot_barrel_every])
		check(is_equal_approx(stats.projectile_speed, 32.0) and is_equal_approx(stats.hot_projectile_speed, 64.0)
			and is_equal_approx(stats.hot_projectile_speed * stats.hot_projectile_lifetime, stats.projectile_range),
			"Hot Barrel rank %d: 32 -> 64 m/s over the ordinary range" % rank)
	# The special allowance is bounded by 2x the ordinary cap and HARD_MAX_SPEED.
	var fast := pistol.weapon.duplicate() as WeaponDefinition
	fast.projectile_speed = 50.0
	fast.max_projectile_speed = 50.0
	var bounded := WeaponStats.build(fast, {&"long_barrel": 3}, pistol_pool)
	check(bounded.hot_projectile_speed <= WeaponStats.HARD_MAX_SPEED + 0.001 and is_equal_approx(bounded.hot_projectile_speed, 64.0),
		"a faster weapon's hot salvo is still clamped to the 64 m/s hard limit")
	check(is_equal_approx(pistol.weapon.max_projectile_speed, 32.0), "the shared pistol data was not modified by the test copy")
	var state := UpgradeState.new(pistol)
	var preview := str(state.preview_lines(&"long_barrel"))
	check(preview.contains("Hot Barrel") and preview.contains("every 12 shots") and preview.contains("Hot salvo speed"),
		"the Hot Barrel preview is truthful (%s)" % preview)
	# Heavy Impact: knockback kept, reference pellet from the BASE count.
	var shotgun := character(SCATTERGUNNER)
	var shotgun_pool: Array = Catalog.for_character(&"scattergunner")
	for rank in range(1, 4):
		var stats := WeaponStats.build(shotgun.weapon, {&"stopping_power": rank}, shotgun_pool)
		check(is_equal_approx(stats.knockback, [4.0, 6.5, 9.0][rank - 1]), "Heavy Impact rank %d keeps knockback %.1f" % [rank, stats.knockback])
		check(is_equal_approx(stats.impact_damage, [0.5, 0.75, 1.0][rank - 1]), "Heavy Impact rank %d = %.2f of reference 1.0" % [rank, stats.impact_damage])
	var pellets := WeaponStats.build(shotgun.weapon, {&"stopping_power": 3, &"extra_pellets": 3}, shotgun_pool)
	check(pellets.projectile_count == 11 and is_equal_approx(pellets.impact_damage, 1.6),
		"Extra Pellets 3 (11 pellets, budget 8): reference 8/5 = 1.6 (%.3f)" % pellets.impact_damage)
	var arm := MutationState.new()
	arm.restore_snapshot({"recovered": true, "choice": "infected_arm"})
	var mutated := UpgradeState.new(shotgun)
	mutated.bind_mutations(arm)
	mutated.apply(&"stopping_power")
	check(is_equal_approx(mutated.stats.impact_damage, 0.5 * mutated.stats.damage * 5.0 / 5.0),
		"the impact reference follows a damage mutation (refresh_derived)")
	var impact_state := UpgradeState.new(shotgun)
	var impact_preview := str(impact_state.preview_lines(&"stopping_power"))
	check(impact_preview.contains("Knockback") and impact_preview.contains("Impact damage"), "Heavy Impact preview lists knockback and impact (%s)" % impact_preview)
	# Soul Harvest and Bleeding Edge spread.
	var reaper := character(REAPER)
	var reaper_pool: Array = Catalog.for_character(&"desert_reaper")
	for rank in range(1, 4):
		var stats := WeaponStats.build(reaper.weapon, {&"heavy_slash": rank}, reaper_pool)
		check(stats.soul_harvest_every == [8, 6, 4][rank - 1] and is_equal_approx(stats.soul_speed_mult, 1.25)
			and is_equal_approx(stats.soul_seconds, 1.5), "Soul Harvest rank %d: every %d kills, +25%% for 1.5 s" % [rank, stats.soul_harvest_every])
		check(is_equal_approx(stats.knockback, 6.0), "Soul Harvest rank %d keeps the base scythe knockback 6" % rank)
		var bleed := WeaponStats.build(reaper.weapon, {&"sharpened_edge": 1, &"bleeding_edge": rank}, reaper_pool)
		check(bleed.bleed_spread_targets == rank and is_equal_approx(bleed.bleed_spread_radius, 3.0),
			"Bleeding Edge rank %d spreads to %d targets within 3 m" % [rank, rank])
	var harvest_state := UpgradeState.new(reaper)
	var harvest_preview := str(harvest_state.preview_lines(&"heavy_slash"))
	check(harvest_preview.contains("Soul Harvest") and harvest_preview.contains("every 8 kills") and harvest_preview.contains("x1.25"),
		"Soul Harvest preview is truthful (%s)" % harvest_preview)
	# New stats are meaningful changes: every rank is offered, then maxed.
	for entry in [[pistol, &"long_barrel"], [shotgun, &"stopping_power"], [reaper, &"heavy_slash"]]:
		var model := UpgradeState.new(entry[0])
		var applied := 0
		while model.is_eligible(entry[1]) and applied < 10:
			model.apply(entry[1])
			applied += 1
		check(applied == 3 and model.check_rank_up(entry[1]) == UpgradeState.REASON_MAXED, "%s offers exactly 3 effective ranks" % entry[1])
	var spread_model := UpgradeState.new(reaper)
	spread_model.apply(&"sharpened_edge")
	var spread_ranks := 0
	while spread_model.is_eligible(&"bleeding_edge") and spread_ranks < 10:
		spread_model.apply(&"bleeding_edge")
		spread_ranks += 1
	check(spread_ranks == 3, "Bleeding Edge still offers exactly 3 ranks")


func _test_sand_step_model() -> void:
	var reaper := character(REAPER)
	var state := UpgradeState.new(reaper)
	check(state.stats.has_dash() and is_equal_approx(state.stats.dash_cooldown, 3.2) and is_equal_approx(state.stats.dash_distance, 4.5),
		"a fresh Desert Reaper owns Sand Step (3.2 s, 4.5 m)")
	check(state.get_selected_count() == 0 and state.get_rank(&"sand_step") == 0 and state.ranks.is_empty(),
		"the base dash takes no slot and fakes no rank")
	var preview := str(state.preview_lines(&"sand_step"))
	check(preview.contains("3.20s -> 3.00s"), "the Sand Step rank 1 preview shows the faster recharge (%s)" % preview)
	var cooldowns := [3.0, 2.4, 1.8]
	var distances := [4.5, 5.0, 5.5]
	for rank in range(3):
		check(state.apply(&"sand_step"), "Sand Step rank %d applies" % (rank + 1))
		check(is_equal_approx(state.stats.dash_cooldown, cooldowns[rank]) and is_equal_approx(state.stats.dash_distance, distances[rank]),
			"Sand Step rank %d: %.1f s / %.1f m" % [rank + 1, cooldowns[rank], distances[rank]])
	check(state.get_selected_count() == 1 and state.get_selected_skills().size() == 1 and state.get_selected_skills()[0] == &"sand_step",
		"a chosen Sand Step takes exactly one slot")
	# Five selected improvement skills including Sand Step; no sixth.
	for id in [&"swift_cuts", &"sharpened_edge", &"long_reach", &"heavy_slash"]:
		check(state.apply(id), "%s selected beside Sand Step" % id)
	check(state.get_selected_count() == 5 and state.is_build_full(), "five selected skills including Sand Step")
	check(state.check_rank_up(&"wide_sweep") == UpgradeState.REASON_BUILD_FULL, "a sixth skill is refused")
	for index in [GUNSLINGER, SCATTERGUNNER]:
		var other := UpgradeState.new(character(index))
		check(not other.stats.has_dash() and other.stats.dash_cooldown == 0.0, "%s has no base dash" % character(index).id)
	check(is_equal_approx(reaper.weapon.base_dash_cooldown, 3.2) and character(GUNSLINGER).weapon.base_dash_cooldown == 0.0,
		"the base dash is weapon data, not a character branch")
	var movement := FileAccess.get_file_as_string("res://scripts/player/player.gd")
	check(not movement.contains("desert_reaper") and not movement.contains("character_id =="), "player movement names no character")


func _test_attribution_policy_and_contexts() -> void:
	check(DamageSource.counts_for_soul_harvest(DamageSource.MELEE) and DamageSource.counts_for_soul_harvest(DamageSource.PRIMARY_BLEED),
		"melee and primary bleed kills are scythe kills")
	for kind in [DamageSource.NONE, DamageSource.PROJECTILE, DamageSource.INHERITED_BLEED, DamageSource.IMPACT]:
		check(not DamageSource.counts_for_soul_harvest(kind), "kind %d never counts for Soul Harvest" % kind)
	for kind in [DamageSource.NONE, DamageSource.INHERITED_BLEED, DamageSource.IMPACT]:
		check(not DamageSource.may_spread_bleed(kind), "kind %d never starts a bleed spread" % kind)
	var context := ImpactContext.new(1.0)
	check(context.claim(5, 5) == ImpactContext.CLAIM_SELF, "a body never impacts itself")
	check(context.claim(1, 10) == ImpactContext.CLAIM_OK, "first impact claimed")
	check(context.claim(1, 11) == ImpactContext.CLAIM_SOURCE_USED, "one source procs once per trigger")
	check(context.claim(2, 10) == ImpactContext.CLAIM_TARGET_USED, "one target is hit once per trigger")
	check(context.claim(2, 11) == ImpactContext.CLAIM_OK and context.claim(3, 12) == ImpactContext.CLAIM_OK, "second and third impacts")
	check(context.claim(4, 13) == ImpactContext.CLAIM_SPENT and context.procs == 3 and context.is_spent(), "at most 3 impacts per trigger")
	# The follow-up shares the context; the empowered salvo is a new snapshot.
	var stats := WeaponStats.build(character(SCATTERGUNNER).weapon, {&"stopping_power": 3}, Catalog.for_character(&"scattergunner"))
	var payload := AttackPayload.from_stats(stats)
	payload.impact = ImpactContext.new(stats.impact_damage)
	var follow := payload.make_follow_up(0.6)
	check(follow.impact == payload.impact and follow.is_follow_up and not follow.empowered and follow.projectile_count == 3,
		"Double Blast shares the trigger's impact budget and is never empowered")
	var gun := WeaponStats.build(character(GUNSLINGER).weapon, {&"long_barrel": 1, &"split_shot": 3}, Catalog.for_character(&"gunslinger"))
	var ordinary := AttackPayload.from_stats(gun)
	var hot := ordinary.make_empowered(gun)
	check(hot.empowered and not ordinary.empowered and is_equal_approx(ordinary.damage, gun.damage)
		and is_equal_approx(hot.damage * hot.projectile_count, 2.0 * ordinary.damage * ordinary.projectile_count),
		"the hot salvo doubles the shared budget without touching the ordinary snapshot")


func _test_spread_queue_model() -> void:
	var schedule := PackedFloat64Array([0.25, 0.25, 0.25, 0.25])
	var same := BleedSpread.age_schedule(schedule, 0.3, 0.1)
	check((same["schedule"] as PackedFloat64Array).size() == 4 and near(float(same["timer"]), 0.2), "aging inside one interval only moves the timer")
	var one := BleedSpread.age_schedule(schedule, 0.3, 0.35)
	check((one["schedule"] as PackedFloat64Array).size() == 3 and near(float(one["timer"]), 0.45) and near(float(one["dropped"]), 0.25),
		"a passed tick is dropped, never delivered late")
	var gone := BleedSpread.age_schedule(schedule, 0.3, 2.0)
	check((gone["schedule"] as PackedFloat64Array).is_empty() and near(float(gone["dropped"]), 1.0), "a request older than its duration expires")
	var queue := BleedSpread.new()
	var accepted := 0
	for index in range(40):
		if queue.enqueue(Vector3(index * 10.0, 0.0, 500.0), 1000 + index, {"schedule": PackedFloat64Array([0.1, 0.1]), "timer": 0.5, "spread": 3, "radius": 3.0}):
			accepted += 1
	check(accepted == BleedSpread.MAX_PENDING and queue.pending_count() == 32 and queue.overflowed == 8 and queue.requested == 40,
		"the queue holds at most 32 requests; the rest are rejected deterministically")
	check(not queue.enqueue(Vector3.ZERO, 1, {"schedule": PackedFloat64Array(), "spread": 3}) and not queue.enqueue(Vector3.ZERO, 1,
		{"schedule": PackedFloat64Array([1.0]), "spread": 0}), "empty or zero-spread residues are not queued")
	queue.advance(1.0 / 60.0, null, null)
	check(queue.processed == 2 and queue.pending_count() == 30 and queue.no_target == 2, "two source requests per step")
	queue.clear()
	check(queue.pending_count() == 0 and queue.cleared == 30, "clear() cancels pending work")


# --------------------------------------------------------- hot barrel --

func _hot_flags(arena: Node, triggers: int) -> Array[bool]:
	var flags: Array[bool] = []
	var player: Node = arena.player
	for index in range(triggers):
		captured.clear()
		player._perform_attack(Vector3.RIGHT)
		var hot := false
		var all_same := true
		for entry: Array in captured:
			if (entry[0] as AttackPayload).empowered:
				hot = true
			if (entry[0] as AttackPayload).empowered != (captured[0][0] as AttackPayload).empowered:
				all_same = false
		check(all_same, "every projectile of one trigger shares the same hot state")
		flags.append(hot)
		player.shot_cooldown = 0.0
	arena.combat.clear_transient_actors(null)
	return flags


func _hot_positions(flags: Array[bool]) -> Array[int]:
	var result: Array[int] = []
	for index in range(flags.size()):
		if flags[index]:
			result.append(index + 1)
	return result


func _test_hot_barrel_periodicity() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var player: Node = arena.player
	player.shot_requested.connect(capture)
	var before: Array[bool] = _hot_flags(arena, 15)
	check(_hot_positions(before).is_empty() and int(player.hot_barrel_counter) == 0, "without Hot Barrel nothing is counted or empowered")
	check(give(arena, &"long_barrel", 1), "Hot Barrel rank 1 applies")
	var rank_one := str(_hot_positions(_hot_flags(arena, 36)))
	check(rank_one == "[12, 24, 36]", "rank 1: every 12th valid trigger is hot (%s)" % rank_one)
	check(give(arena, &"long_barrel", 1), "Hot Barrel rank 2 applies")
	var rank_two := str(_hot_positions(_hot_flags(arena, 30)))
	check(rank_two == "[10, 20, 30]", "rank 2: every 10th valid trigger is hot (%s)" % rank_two)
	check(give(arena, &"split_shot", 3), "Split Shot 3 applies")
	check(give(arena, &"long_barrel", 1), "Hot Barrel rank 3 applies")
	var rank_three := str(_hot_positions(_hot_flags(arena, 24)))
	check(rank_three == "[8, 16, 24]", "rank 3: every 8th trigger is hot; 7 projectiles per trigger count once (%s)" % rank_three)
	check(int(player.projectile_triggers) == 15 + 36 + 30 + 24, "every trigger counted once, never per projectile")
	# No catch-up on a rank change: rank 1 at 11/12, then rank 2.
	var fresh: Node = await new_arena(GUNSLINGER)
	fresh.player.shot_requested.connect(capture)
	give(fresh, &"long_barrel", 1)
	_hot_flags(fresh, 11)
	check(int(fresh.player.hot_barrel_counter) == 11, "eleven triggers counted at rank 1")
	give(fresh, &"long_barrel", 1)
	var after_rank := str(_hot_positions(_hot_flags(fresh, 21)))
	check(after_rank == "[1, 11, 21]", "after a rank change exactly ONE hot salvo, then the new period (%s)" % after_rank)
	# Disabled and paused attempts never count; real held input does.
	var counter_before: int = fresh.player.hot_barrel_counter
	var triggers_before: int = fresh.player.projectile_triggers
	fresh.player.combat_enabled = false
	Input.action_press(&"shoot")
	await physics(steps(1.0))
	check(int(fresh.player.projectile_triggers) == triggers_before and int(fresh.player.hot_barrel_counter) == counter_before,
		"disabled firing attempts never advance Hot Barrel")
	release_inputs()
	fresh.player.combat_enabled = true
	await physics(2)
	fresh.toggle_pause()
	check(int(fresh.flow_state) == FLOW_PAUSED, "the run pauses")
	Input.action_press(&"shoot")
	await frames(20)
	check(int(fresh.player.projectile_triggers) == triggers_before and int(fresh.player.hot_barrel_counter) == counter_before,
		"paused firing attempts never advance Hot Barrel")
	release_inputs()
	fresh.toggle_pause()
	await physics(3)
	Input.action_press(&"shoot")
	await physics(steps(1.2))
	release_inputs()
	var fired: int = int(fresh.player.projectile_triggers) - triggers_before
	check(fired >= 2, "held real input fires valid triggers (%d)" % fired)
	check(int(fresh.player.hot_barrel_counter) == (counter_before + fired) % 10, "every valid real trigger advanced the counter once")
	fresh.refresh_hud()
	var hud_text := String(fresh.hud.ability_label.text)
	check(hud_text.contains("Hot Barrel"), "the HUD shows the Hot Barrel counter (%s)" % hud_text)
	release_inputs()


func _test_hot_barrel_damage_speed_range() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var player: Node = arena.player
	player.shot_requested.connect(capture)
	give(arena, &"long_barrel", 3)
	give(arena, &"split_shot", 3)
	give(arena, &"heavy_rounds", 5)
	var stats: WeaponStats = player.get_stats()
	var budget: float = stats.damage * float(stats.projectile_count)
	player.hot_barrel_counter = stats.hot_barrel_every - 1
	captured.clear()
	player._perform_attack(Vector3.RIGHT)
	check(captured.size() == 7 and (captured[0][0] as AttackPayload).empowered, "the hot trigger emits one 7-projectile salvo")
	var tank: Node = spawn(arena, TANK, Vector3(0.0, 0.0, -6.0), 20.0)
	tank.set_physics_process(false)
	var hot_bullets: Array = arena.bullets.get_children()
	var trails := {}
	for bullet: Node in hot_bullets:
		bullet.set_physics_process(false)
		trails[bullet.call("get_trail_material")] = true
		check(is_equal_approx(float(bullet.speed), 64.0) and is_equal_approx(float(bullet.speed) * float(bullet.lifetime), 18.0),
			"a hot bullet flies 64 m/s for the ordinary 18 m")
		bullet._strike(tank)
	check(near(health_lost(tank), 2.0 * budget, 0.0005), "seven hot impacts deal exactly twice the upgraded budget (%.3f vs %.3f)" % [health_lost(tank), 2.0 * budget])
	check(trails.size() == 1 and trails.has(load("res://scripts/combat/bullet.gd").shared_hot_trail()), "every hot bullet shares ONE immutable fire trail")
	# In-flight snapshot survives a rank change.
	var snapshot: AttackPayload = captured[0][0]
	player.upgrades.ranks[&"long_barrel"] = 0
	player.upgrades.refresh_stats()
	check(snapshot.empowered and is_equal_approx(snapshot.projectile_speed, 64.0) and is_equal_approx(float(hot_bullets[0].speed), 64.0),
		"an in-flight hot salvo keeps its snapshot after the rank is removed")
	check(player.get_stats().hot_barrel_every == 0, "the live stats lost Hot Barrel")
	arena.combat.clear_transient_actors(null)
	# Real flight range: ordinary versus hot, single projectile, no targets.
	var single: Node = await new_arena(GUNSLINGER)
	give(single, &"long_barrel", 3)
	var ranges := []
	for hot in [false, true]:
		single.player.hot_barrel_counter = 7 if hot else 0
		single.player.shot_cooldown = 0.0
		single.player._perform_attack(Vector3.RIGHT)
		var bullet: Node3D = single.bullets.get_child(single.bullets.get_child_count() - 1)
		var start := bullet.global_position
		var travelled := 0.0
		var speed := float(bullet.get("speed"))
		for index in range(steps(1.5)):
			await physics_frame
			if not is_instance_valid(bullet):
				break
			travelled = maxf(travelled, Vector2(bullet.global_position.x - start.x, bullet.global_position.z - start.z).length())
		ranges.append([speed, travelled])
	check(is_equal_approx(float(ranges[0][0]), 32.0) and is_equal_approx(float(ranges[1][0]), 64.0), "ordinary 32 m/s, hot 64 m/s")
	for entry: Array in ranges:
		var step := float(entry[0]) / float(Engine.physics_ticks_per_second)
		check(float(entry[1]) <= 18.0 + 0.01 and float(entry[1]) >= 18.0 - step - 0.01,
			"real flight keeps the 18 m range at %.0f m/s (%.2f m)" % [float(entry[0]), float(entry[1])])


func _test_pierce_then_ricochet_visuals() -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var player: Node = arena.player
	give(arena, &"piercing_rounds", 1)
	give(arena, &"ricochet", 1)
	give(arena, &"long_barrel", 1)
	var bullet_script: Script = load("res://scripts/combat/bullet.gd")
	var cases := [[false, false], [true, false], [false, true], [true, true]]
	var crit_materials := {}
	for entry: Array in cases:
		var hot: bool = entry[0]
		var critical: bool = entry[1]
		arena.combat.clear_transient_actors(null)
		await physics(1)
		var first := spawn(arena, TANK, Vector3(3.0, 0.0, 0.0), 20.0)
		var second := spawn(arena, TANK, Vector3(5.5, 0.0, 0.0), 20.0)
		var third := spawn(arena, TANK, Vector3(5.5, 0.0, 3.2), 20.0)
		await physics(2)
		var stats: WeaponStats = player.get_stats()
		var payload := AttackPayload.from_stats(stats)
		if hot:
			payload = payload.make_empowered(stats)
		arena.combat.spawn_bullet(player.global_position + Vector3.UP * 0.9, Vector3.RIGHT, payload, critical)
		var bullet: Node3D = arena.bullets.get_child(arena.bullets.get_child_count() - 1)
		var mesh := bullet.get_node("MeshInstance3D") as MeshInstance3D
		if critical:
			crit_materials[mesh.material_override] = true
		var redirect_seen_before_pierce_spent := false
		var hit_log: Array = []
		for index in range(steps(1.5)):
			await physics_frame
			if not is_instance_valid(bullet):
				break
			hit_log = (bullet.get("hit_log") as Array).duplicate()
			if bool(bullet.get("redirected")) and int(bullet.get("pierce_left")) > 0:
				redirect_seen_before_pierce_spent = true
			if bool(bullet.get("redirected")):
				var label := "hot=%s crit=%s" % [hot, critical]
				check(bullet.get_node_or_null("RicochetHalo") != null, "%s: a real redirect adds the gold halo" % label)
				var trail: Material = bullet.call("get_trail_material")
				if hot:
					check(trail == bullet_script.shared_hot_trail(), "%s: the hot fire trail is kept after a ricochet" % label)
				else:
					check(trail == bullet_script.shared_gold_trail(), "%s: the trail turns gold after a ricochet" % label)
				if critical:
					check(mesh.material_override == bullet_script.shared_crit_material() and is_equal_approx(mesh.scale.x, 1.35),
						"%s: the crit core stays visible" % label)
				else:
					check(mesh.material_override == null, "%s: the ordinary core keeps the scene material" % label)
				break
		var ids := [first.get_instance_id(), second.get_instance_id(), third.get_instance_id()]
		check(hit_log.size() >= 2 and hit_log[0] == ids[0] and hit_log[1] == ids[1], "pierce hits the two tanks in line first (%s)" % str(hit_log))
		await physics(steps(0.5))
		check(not redirect_seen_before_pierce_spent, "a ricochet never happens before the pierce budget is spent")
		var expected_first := 2.0 if hot else 1.0
		if critical:
			expected_first *= 2.0
		check(near(health_lost(first), expected_first, 0.001), "the first tank takes exactly one hit (%.3f)" % health_lost(first))
		check(health_lost(third) > 0.0 and health_lost(second) > 0.0, "the ricochet reached the third tank")
	check(crit_materials.size() == 1, "critical bullets share one immutable crit material")
	# The scene's cyan bullet material is untouched by any of this.
	var probe: Node = (load("res://scenes/combat/bullet.tscn") as PackedScene).instantiate()
	var sphere := (probe.get_node("MeshInstance3D") as MeshInstance3D).mesh as SphereMesh
	check((sphere.material as StandardMaterial3D).albedo_color.is_equal_approx(Color(0, 0.9607843, 1, 1)), "the shared cyan bullet material is never recoloured")
	probe.free()


# ------------------------------------------------------- heavy impact --

func _shotgun_arena(rank: int, extra_pellets: int = 0) -> Node:
	var arena: Node = await new_arena(SCATTERGUNNER)
	give(arena, &"stopping_power", rank)
	give(arena, &"extra_pellets", extra_pellets)
	return arena


func _test_heavy_impact_single() -> void:
	for setup in [[1, 0, 0.5], [3, 0, 1.0], [3, 3, 1.6]]:
		var arena: Node = await _shotgun_arena(setup[0], setup[1])
		var label := "rank %d / Extra Pellets %d" % [setup[0], setup[1]]
		var source := spawn(arena, WALKER, Vector3(2.5, 0.0, 0.0), 50.0)
		var target := spawn(arena, WALKER, Vector3(3.5, 0.0, 0.0), 50.0)
		await physics(3)
		arena.player.shot_requested.connect(capture)
		captured.clear()
		arena.player._perform_attack(Vector3.RIGHT)
		var context: ImpactContext = (captured[0][0] as AttackPayload).impact
		arena.player.shot_requested.disconnect(capture)
		await physics(steps(0.8))
		check(context != null and is_equal_approx(context.damage, float(setup[2])), "%s: the trigger carries impact %.2f" % [label, float(setup[2])])
		check(near(health_lost(target), float(setup[2]), 0.0005), "%s: the slammed enemy takes exactly %.2f (%.3f)" % [label, float(setup[2]), health_lost(target)])
		check(int(source.get("impact_procs_dealt")) == 1 and context.procs == 1, "%s: one source procs once although several pellets hit it" % label)
		check(not bool(source.call("is_impact_armed")) and not bool(target.call("is_impact_armed")), "%s: nothing stays armed; the target is never armed" % label)
		check(target.get("knockback_velocity") == Vector3.ZERO, "%s: the target receives no weapon knockback" % label)


func _test_heavy_impact_budget() -> void:
	var arena: Node = await _shotgun_arena(3)
	var sources: Array[Node3D] = []
	var targets: Array[Node3D] = []
	for index in range(5):
		var angle := deg_to_rad(-25.0 + 12.5 * float(index))
		var ray := Vector3.RIGHT.rotated(Vector3.UP, angle)
		sources.append(spawn(arena, WALKER, ray * 4.5, 50.0))
		targets.append(spawn(arena, WALKER, ray * 5.5, 50.0))
	await physics(3)
	arena.player.shot_requested.connect(capture)
	captured.clear()
	arena.player._perform_attack(Vector3.RIGHT)
	arena.player.shot_requested.disconnect(capture)
	var context: ImpactContext = (captured[0][0] as AttackPayload).impact
	await physics(steps(1.0))
	var armed := 0
	var dealt := 0
	var damaged := 0
	var total := 0.0
	for source in sources:
		armed += int(source.get("impact_arms"))
		dealt += int(source.get("impact_procs_dealt"))
	for target in targets:
		if health_lost(target) > 0.0:
			damaged += 1
			total += health_lost(target)
	check(armed == 5, "all five directly hit survivors were armed (%d)" % armed)
	check(context.procs == 3 and dealt == 3 and damaged == 3 and near(total, 3.0, 0.001),
		"one trigger deals at most 3 impacts (procs %d, damaged %d, total %.2f)" % [context.procs, damaged, total])


func _test_heavy_impact_contacts() -> void:
	var arena: Node = await _shotgun_arena(3)
	var hero: Node3D = arena.player
	# Wall: a source slammed into a wall deals nothing and disarms.
	var source := spawn(arena, WALKER, Vector3(2.5, 0.0, 0.0), 50.0)
	add_wall(arena, hero.global_position + Vector3(3.6, 1.0, 0.0), Vector3(0.4, 2.0, 3.0))
	await physics(3)
	arena.player._perform_attack(Vector3.RIGHT)
	await physics(steps(0.8))
	check(int(source.get("impact_arms")) == 1 and int(source.get("impact_procs_dealt")) == 0 and not bool(source.call("is_impact_armed")),
		"a wall contact deals no impact and the source disarms when the shove ends")
	arena = await _shotgun_arena(3)
	# Airborne Vulture behind the source: not a body, takes nothing.
	source = spawn(arena, WALKER, Vector3(2.5, 0.0, 0.0), 50.0)
	var vulture := spawn(arena, VULTURE, Vector3(3.5, 0.0, 0.0), 10.0)
	await physics(2)
	var airborne := not bool(vulture.call("can_take_damage")) and not bool(vulture.call("is_body_present"))
	arena.player._perform_attack(Vector3.RIGHT)
	await physics(steps(0.8))
	check(airborne and health_lost(vulture) == 0.0 and int(source.get("impact_procs_dealt")) == 0, "an airborne Vulture is never an impact target")
	arena.combat.clear_transient_actors(null)
	# Tank: stops the shove, takes one impact, no shove train behind it.
	source = spawn(arena, WALKER, Vector3(2.5, 0.0, 0.0), 50.0)
	var tank := spawn(arena, TANK, Vector3(2.5 + 0.45 + 0.7 + 0.1, 0.0, 0.0), 50.0)
	var behind := spawn(arena, WALKER, Vector3(2.5 + 0.45 + 1.4 + 0.45 + 0.15, 0.0, 0.0), 50.0)
	await physics(3)
	var tank_start := tank.global_position
	arena.player._perform_attack(Vector3.RIGHT)
	await physics(steps(1.0))
	check(near(health_lost(tank), 1.0, 0.001), "the Tank takes exactly one impact (%.3f)" % health_lost(tank))
	check(Vector2(tank.global_position.x - tank_start.x, tank.global_position.z - tank_start.z).length() < 0.02, "the immovable Tank is not moved")
	check(health_lost(behind) == 0.0 and int(behind.get("body_shoves_received")) == 0, "no shove train or recursive impact behind the Tank")
	check(source.global_position.x < tank.global_position.x - 0.45 - 0.7 + 0.06, "the Tank stopped the shoved source")
	arena.combat.clear_transient_actors(null)
	# A shared target: two sources slam the same enemy, it is hit once.
	# Two sources converge on one Tank from opposite sides (never on each
	# other); both shots belong to ONE trigger budget.
	var left := spawn(arena, WALKER, Vector3(3.0, 0.0, -1.4), 50.0)
	var right := spawn(arena, WALKER, Vector3(3.0, 0.0, 1.4), 50.0)
	var shared := spawn(arena, TANK, Vector3(4.4, 0.0, 0.0), 50.0)
	await physics(3)
	var context := ImpactContext.new(1.0)
	var payload := AttackPayload.from_stats(arena.player.get_stats())
	payload.impact = context
	for actor: Node3D in [left, right]:
		var direction := shared.global_position - actor.global_position
		direction.y = 0.0
		direction = direction.normalized()
		arena.combat.spawn_bullet(actor.global_position - direction * 2.0 + Vector3.UP * 0.9, direction, payload, false)
	await physics(steps(1.0))
	var shared_procs := int(left.get("impact_procs_dealt")) + int(right.get("impact_procs_dealt"))
	check(near(health_lost(shared), 1.0, 0.001) and shared_procs == 1,
		"one target receives at most one impact per trigger (lost %.2f, procs %d)" % [health_lost(shared), shared_procs])
	arena.combat.clear_transient_actors(null)
	# A secondary kill: the slammed Walker dies once, rewarded once, no procs.
	source = spawn(arena, WALKER, Vector3(2.5, 0.0, 0.0), 50.0)
	var victim := spawn(arena, WALKER, Vector3(3.5, 0.0, 0.0), 1.0, 1)
	await physics(3)
	var kills: int = arena.kill_count
	var xp: int = arena.run_state.total_xp
	# Mutation Shards patch: the kill's XP is dropped as one shard (3.5 m from
	# the standing hero, outside the pickup radius), paid only on collection.
	var dropped: int = arena.shards.model.dropped_total
	var handled: int = arena.combat.death_procs_handled
	var spread_requests: int = arena.combat.bleed_spread.requested
	arena.player._perform_attack(Vector3.RIGHT)
	var cause := -1
	for index in range(steps(0.8)):
		await physics_frame
		if is_instance_valid(victim) and bool(victim.get("is_dead")) and cause < 0:
			cause = int(victim.get("death_cause"))
			arena.on_enemy_defeated(victim)
	check(cause == DamageSource.IMPACT, "the slammed Walker died from the impact (cause %d)" % cause)
	check(int(arena.kill_count) == kills + 1 and int(arena.shards.model.dropped_total) == dropped + 1
		and int(arena.run_state.total_xp) == xp, "a secondary impact kill rewards exactly once (one 1 XP shard, not yet collected)")
	check(int(arena.combat.death_procs_handled) == handled + 1 and int(arena.combat.bleed_spread.requested) == spread_requests,
		"the impact kill starts no death proc; a repeated callback is ignored")


func _test_heavy_impact_double_blast() -> void:
	var arena: Node = await _shotgun_arena(3)
	check(give(arena, &"fast_pump", 1) and give(arena, &"double_blast", 3), "Double Blast (after Fast Pump) applies")
	var chance: float = arena.player.get_stats().double_blast_chance
	var probe := RandomNumberGenerator.new()
	var seed_value := 0
	for candidate in range(1, 500):
		probe.seed = candidate
		if probe.randf() < chance:
			seed_value = candidate
			break
	var sources: Array[Node3D] = []
	for index in range(5):
		var ray := Vector3.RIGHT.rotated(Vector3.UP, deg_to_rad(-25.0 + 12.5 * float(index)))
		sources.append(spawn(arena, WALKER, ray * 4.5, 50.0))
		sources.append(spawn(arena, WALKER, ray * 5.5, 50.0))
	await physics(3)
	arena.player.combat_rng.seed = seed_value
	arena.player.shot_requested.connect(capture)
	captured.clear()
	arena.player._perform_attack(Vector3.RIGHT)
	check(arena.player.pending_volley != null, "the seeded trigger schedules a Double Blast")
	await physics(steps(1.2))
	arena.player.shot_requested.disconnect(capture)
	var contexts := {}
	var follow_ups := 0
	for entry: Array in captured:
		var payload: AttackPayload = entry[0]
		contexts[payload.impact] = true
		if payload.is_follow_up:
			follow_ups += 1
	check(follow_ups > 0 and contexts.size() == 1, "every pellet of the trigger and its Double Blast share ONE impact budget")
	var context: ImpactContext = contexts.keys()[0]
	var dealt := 0
	for source in sources:
		dealt += int(source.get("impact_procs_dealt"))
	check(context.procs <= 3 and dealt == context.procs, "main volley plus Double Blast stay within 3 impacts (%d)" % context.procs)


# ------------------------------------------------------- soul harvest --

func _melee_kill(arena: Node, offset: Vector3 = Vector3(1.6, 0.0, 0.0)) -> Node3D:
	var victim := spawn(arena, WALKER, offset)
	var hero: Node3D = arena.player
	var payload := AttackPayload.from_stats(arena.player.get_stats())
	arena.combat.perform_melee(hero.global_position + Vector3.UP * 0.9, offset.normalized(), payload, false)
	return victim


func _test_soul_harvest() -> void:
	var arena: Node = await new_arena(REAPER)
	var player: Node = arena.player
	_melee_kill(arena)
	check(int(player.soul_kill_counter) == 0 and int(arena.kill_count) == 1, "without Soul Harvest a kill counts nothing")
	check(is_equal_approx(player.get_stats().knockback, 6.0), "the scythe keeps base knockback 6")
	give(arena, &"heavy_slash", 1)
	check(not bool(player.is_soul_harvest_active()) and int(player.soul_kill_counter) == 0, "taking Soul Harvest fabricates no kill or buff")
	var base_speed: float = player.get_walk_speed()
	for index in range(7):
		var victim := _melee_kill(arena)
		check(bool(victim.get("is_dead")) and int(victim.get("death_cause")) == DamageSource.MELEE, "melee kill %d is attributed MELEE" % (index + 1))
		arena.on_enemy_defeated(victim)
	check(int(player.soul_kill_counter) == 7 and not bool(player.is_soul_harvest_active()), "seven kills (with duplicate callbacks) count seven")
	# Non-scythe kills never count.
	var shot := spawn(arena, WALKER, Vector3(0.0, 0.0, 3.0))
	shot.take_attributed_hit(5.0, DamageSource.PROJECTILE)
	var bumped := spawn(arena, WALKER, Vector3(0.0, 0.0, -3.0))
	bumped.take_attributed_hit(5.0, DamageSource.IMPACT)
	var inherited := spawn(arena, WALKER, Vector3(-3.0, 0.0, 0.0))
	inherited.take_attributed_hit(5.0, DamageSource.INHERITED_BLEED)
	var hazard := spawn(arena, WALKER, Vector3(-3.0, 0.0, 2.0))
	hazard.take_hit(5.0)
	check(int(player.soul_kill_counter) == 7 and int(arena.kill_count) == 12, "projectile, impact, inherited and unattributed kills never count")
	# The eighth scythe kill: a PRIMARY bleed kill through the real tick.
	var bleeder := spawn(arena, WALKER, Vector3(0.0, 0.0, 4.0), 3.0)
	bleeder.apply_bleed(8.0, 2.0, 1)
	for index in range(steps(1.2)):
		await physics_frame
		if bool(bleeder.get("is_dead")):
			break
	check(bool(bleeder.get("is_dead")) and int(bleeder.get("death_cause")) == DamageSource.PRIMARY_BLEED, "the bleed kill is attributed PRIMARY_BLEED")
	check(bool(player.is_soul_harvest_active()) and int(player.soul_procs) == 1 and int(player.soul_kill_counter) == 0,
		"the 8th scythe kill starts Soul Harvest")
	check(near(player.get_walk_speed(), base_speed * 1.25, 0.001), "walking is 25%% faster (%.2f)" % player.get_walk_speed())
	arena.refresh_hud()
	check(String(arena.hud.ability_label.text).contains("Soul Harvest: +25%"), "the HUD shows the active burst (%s)" % String(arena.hud.ability_label.text))
	# Dash is not boosted.
	player.dash_cooldown_remaining = 0.0
	player.request_dash(Vector3.LEFT)
	check(near(float(player.dash_speed), 4.5 / 0.16, 0.01), "the dash keeps its own speed under Soul Harvest")
	await physics(steps(0.4))
	# Pause and modal freeze the remaining duration.
	var remaining: float = player.soul_buff_remaining
	arena.toggle_pause()
	await frames(30)
	check(near(float(player.soul_buff_remaining), remaining), "pause freezes Soul Harvest")
	arena.toggle_pause()
	arena.run_state.grant_bonus_level()
	arena.check_level_up()
	await frames(20)
	check(int(arena.flow_state) == FLOW_UPGRADE and near(float(player.soul_buff_remaining), remaining, 0.02),
		"the upgrade modal freezes Soul Harvest")
	arena.level_ups.choose(arena.level_ups.current_offer[0])
	await frames(3)
	# Refresh, never stack: rank 2 needs 6 kills.
	if player.upgrades.is_eligible(&"heavy_slash"):
		give(arena, &"heavy_slash", 1)
	var rank: int = player.upgrades.get_rank(&"heavy_slash")
	var needed: int = player.get_stats().soul_harvest_every
	check((rank == 2 and needed == 6) or (rank == 3 and needed == 4), "a higher rank lowers the kill count (rank %d: %d)" % [rank, needed])
	for index in range(needed):
		var victim := _melee_kill(arena)
		arena.on_enemy_defeated(victim)
	check(int(player.soul_procs) == 2 and near(float(player.soul_buff_remaining), 1.5, 0.02) and near(float(player.soul_buff_multiplier), 1.25),
		"a new proc refreshes the duration without stacking the speed")
	# Active-time duration: about 1.5 s.
	await physics(steps(1.3))
	check(bool(player.is_soul_harvest_active()), "still active after 1.3 s")
	await physics(steps(0.35))
	check(not bool(player.is_soul_harvest_active()) and near(player.get_walk_speed(), base_speed, 0.001), "expired after 1.5 s of active time")
	# The walking cap with a blessing.
	player.set_blessing_modifiers(1.3, 1.0)
	player.soul_buff_remaining = 1.0
	player.soul_buff_multiplier = 1.25
	check(near(player.get_walk_multiplier(), 1.5, 0.0001), "blessing 1.3 x harvest 1.25 is capped at 1.5")
	player.set_blessing_modifiers(1.5, 1.0)
	check(near(player.get_walk_multiplier(), 1.5, 0.0001), "a full blessing gains nothing more")
	player.set_blessing_modifiers(1.0, 1.0)
	player.soul_buff_remaining = 0.0
	player.soul_buff_multiplier = 1.0
	# Rank-up with a partial counter fabricates nothing.
	var fresh: Node = await new_arena(REAPER)
	give(fresh, &"heavy_slash", 1)
	for index in range(5):
		_melee_kill(fresh)
	give(fresh, &"heavy_slash", 1)
	check(int(fresh.player.soul_kill_counter) == 5 and not bool(fresh.player.is_soul_harvest_active()), "rank 2 at 5 kills activates nothing by itself")
	_melee_kill(fresh)
	check(bool(fresh.player.is_soul_harvest_active()) and int(fresh.player.soul_procs) == 1, "the 6th kill after rank 2 procs once")


# ---------------------------------------------------------- sand step --

func _test_sand_step_runtime() -> void:
	var arena: Node = await new_arena(REAPER)
	var player: Node = arena.player
	check(bool(player.has_dash()) and player.upgrades.get_selected_count() == 0 and float(player.dash_cooldown_remaining) == 0.0,
		"a fresh Reaper run has a ready dash and zero selected skills")
	arena.refresh_hud()
	var dash_text: String = arena.hud.get_ability_text()
	var dash_glyphs: Array = arena.hud.dash_line.get_glyphs()
	check(dash_text.contains("Sand Step") and dash_text.contains("READY") and dash_glyphs.size() == 1
		and dash_glyphs[0].action == &"dash", "the HUD shows Sand Step READY with the live dash glyph from the start")
	var verbs: PackedStringArray = arena.hud.controls_hint.get_verb_labels()
	check(verbs.has("Sand Step (dash)"), "the controls hint shows the dash prompt (%s)" % str(verbs))
	var gun: Node = await new_arena(GUNSLINGER)
	gun.refresh_hud()
	check(not bool(gun.player.has_dash()) and not String(gun.hud.get_ability_text()).contains("Sand Step")
		and not gun.hud.dash_line.visible
		and not (gun.hud.controls_hint.get_verb_labels() as PackedStringArray).has("Sand Step (dash)"), "the Gunslinger still has no dash or prompt")
	# Real dash distance in an open sandbox (real player scene).
	session.selected_character = REAPER
	var scene := Node3D.new()
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200.0, 0.4, 200.0)
	shape.shape = box
	floor_body.add_child(shape)
	floor_body.position = Vector3(0.0, -0.2, 0.0)
	scene.add_child(floor_body)
	var actor := (load(PLAYER_SCENE) as PackedScene).instantiate() as CharacterBody3D
	scene.add_child(actor)
	change_scene_to_node(scene)
	await frames(3)
	actor.global_position = Vector3.ZERO
	await physics(4)
	var start := actor.global_position
	check(bool(actor.call("request_dash", Vector3.RIGHT)), "the base dash starts at rank 0")
	check(near(float(actor.get("dash_cooldown_remaining")), 3.2, 0.001), "base cooldown 3.2 s")
	await physics(steps(0.4))
	check(absf(actor.global_position.x - start.x - 4.5) < 0.2, "the base dash covers 4.5 m (%.2f)" % (actor.global_position.x - start.x))
	check(not bool(actor.call("request_dash", Vector3.LEFT)), "the dash is cooling down")
	check(bool(actor.call("apply_upgrade", &"sand_step")) and near(float(actor.call("get_dash_cooldown_total")), 3.0),
		"Sand Step rank 1 shortens the next cooldown to 3.0 s")


# ------------------------------------------------------ bleed spread --

func _spread_setup(arena: Node, rank: int) -> Dictionary:
	# Source 2.5 m ahead; recipients 3.3 m+ from the player (outside the 3 m
	# scythe reach) but within 3 m of the source; one outside the radius.
	var source := spawn(arena, WALKER, Vector3(2.5, 0.0, 0.0), 50.0)
	var offsets := [Vector3(1.0, 0.0, 0.0), Vector3(1.2, 0.0, 1.0), Vector3(1.3, 0.0, -1.5), Vector3(2.4, 0.0, 1.2)]
	var recipients: Array[Node3D] = []
	for offset: Vector3 in offsets:
		recipients.append(spawn(arena, WALKER, Vector3(2.5, 0.0, 0.0) + offset, 50.0))
	var outside := spawn(arena, WALKER, Vector3(2.5 + 3.4, 0.0, 0.0), 50.0)
	var flyer := spawn(arena, VULTURE, Vector3(2.5 + 0.6, 0.0, -0.6), 10.0)
	return {"source": source, "recipients": recipients, "outside": outside, "flyer": flyer, "rank": rank}


func _test_bleed_spread_runtime() -> void:
	var arena: Node = await new_arena(REAPER)
	give(arena, &"sharpened_edge", 1)
	for rank in range(1, 4):
		give(arena, &"bleeding_edge", 1)
		arena.combat.clear_transient_actors(null)
		await physics(2)
		var setup := _spread_setup(arena, rank)
		await physics(2)
		var source: Node3D = setup.source
		var flyer: Node3D = setup.flyer
		var flyer_phased := not bool(flyer.call("can_take_damage"))
		var hero: Node3D = arena.player
		var payload := AttackPayload.from_stats(arena.player.get_stats())
		check(payload.bleed_spread_targets == rank, "rank %d: the swing snapshot carries %d spread targets" % [rank, rank])
		arena.combat.perform_melee(hero.global_position + Vector3.UP * 0.9, Vector3.RIGHT, payload, false)
		var stacks: Array = source.get("bleed_stacks")
		check(stacks.size() == 1 and int(stacks[0].get("spread", 0)) == rank, "rank %d: the primary stack carries the allowance" % rank)
		var residue_total := 0.0
		for stack: Dictionary in stacks:
			residue_total += float(stack["per_tick"]) * float(stack["ticks_left"])
		var recipients: Array[Node3D] = setup.recipients
		var untouched := true
		for recipient in recipients:
			if health_lost(recipient) > 0.0:
				untouched = false
		check(untouched, "rank %d: the recipients stand outside the scythe reach" % rank)
		var requested: int = arena.combat.bleed_spread.requested
		source.set("health", 0.01)
		arena.combat.perform_melee(hero.global_position + Vector3.UP * 0.9, Vector3.RIGHT, payload, false)
		check(bool(source.get("is_dead")) and int(source.get("death_cause")) == DamageSource.MELEE, "rank %d: the source dies from the swing" % rank)
		check(int(arena.combat.bleed_spread.requested) == requested + 1, "rank %d: one spread request queued in the death callback" % rank)
		check(int(arena.combat.bleed_spread.scans) >= 0 and arena.combat.bleed_spread.pending_count() == 1, "rank %d: no scan inside the callback" % rank)
		await physics_frame
		check(arena.combat.bleed_spread.pending_count() == 0, "rank %d: processed on the next physics step" % rank)
		var receivers := 0
		var delivered := 0.0
		var nearest_ok := true
		for index in range(recipients.size()):
			var entries: Array = recipients[index].get("inherited_bleed")
			if not entries.is_empty():
				receivers += 1
				delivered += float(recipients[index].call("get_inherited_bleed_remaining"))
				if index >= rank:
					nearest_ok = false
		check(receivers == rank and nearest_ok, "rank %d: exactly the %d nearest eligible enemies receive bleed" % [rank, rank])
		check(near(delivered, residue_total, 0.00001), "rank %d: the remaining %.3f is split, not copied (%.5f)" % [rank, residue_total, delivered])
		check((setup.outside.get("inherited_bleed") as Array).is_empty(), "rank %d: nobody beyond 3 m receives bleed" % rank)
		check(flyer_phased and (flyer.get("inherited_bleed") as Array).is_empty(), "rank %d: an untargetable Vulture is never chosen" % rank)
		# Timing: first inherited tick at the source's timer; all delivered once.
		var first_tick := -1
		for index in range(steps(2.6)):
			await physics_frame
			if first_tick < 0 and float(recipients[0].get("inherited_bleed_taken")) > 0.0:
				first_tick = index + 2
		var taken := 0.0
		for recipient in recipients:
			taken += float(recipient.get("inherited_bleed_taken"))
		check(first_tick >= steps(0.5) - 2 and first_tick <= steps(0.5) + 2, "rank %d: the first inherited tick keeps the source timing (step %d)" % [rank, first_tick])
		check(near(taken, residue_total, 0.00001), "rank %d: exactly the residue is dealt over time (%.5f / %.5f)" % [rank, taken, residue_total])
		for recipient in recipients:
			check((recipient.get("inherited_bleed") as Array).is_empty() and (recipient.get("bleed_stacks") as Array).is_empty(),
				"rank %d: inherited bleed ends without extra ticks or primary stacks" % rank)


func _test_bleed_spread_secondary() -> void:
	var arena: Node = await new_arena(REAPER)
	give(arena, &"heavy_slash", 1)
	var player: Node = arena.player
	# Primary-bleed death spreads once.
	var source := spawn(arena, WALKER, Vector3(0.0, 0.0, 4.0), 1.0)
	var weak := spawn(arena, WALKER, Vector3(1.0, 0.0, 4.0), 1.0)
	source.apply_bleed(4.0, 2.0, 1, 3, 3.0)
	var requested: int = arena.combat.bleed_spread.requested
	var kills: int = arena.kill_count
	var soul_before: int = player.soul_kills_counted
	var source_cause := -1
	for index in range(steps(0.7)):
		await physics_frame
		if bool(source.get("is_dead")):
			source_cause = int(source.get("death_cause"))
			break
	await physics(2)
	check(source_cause == DamageSource.PRIMARY_BLEED, "a primary bleed tick kills the source")
	check(int(arena.combat.bleed_spread.requested) == requested + 1, "a primary bleed death spreads once")
	check(int(player.soul_kills_counted) == soul_before + 1, "the primary bleed kill counts for Soul Harvest")
	# The weak recipient dies from INHERITED bleed: no spread, no soul count.
	var weak_cause := -1
	for index in range(steps(2.2)):
		await physics_frame
		if bool(weak.get("is_dead")):
			weak_cause = int(weak.get("death_cause"))
			break
	check(weak_cause == DamageSource.INHERITED_BLEED, "the recipient dies from inherited bleed (cause %d)" % weak_cause)
	await physics(2)
	check(int(arena.combat.bleed_spread.requested) == requested + 1, "an inherited bleed death never spreads again")
	check(int(player.soul_kills_counted) == soul_before + 1, "an inherited bleed kill never counts for Soul Harvest")
	check(int(arena.kill_count) == kills + 2, "both deaths are rewarded exactly once")
	# A Heavy Impact kill with primary bleed left never spreads.
	var bumped := spawn(arena, WALKER, Vector3(-3.0, 0.0, 0.0), 1.0)
	spawn(arena, WALKER, Vector3(-3.0, 0.0, 1.0), 50.0)
	bumped.apply_bleed(4.0, 2.0, 1, 3, 3.0)
	bumped.take_attributed_hit(5.0, DamageSource.IMPACT)
	var bumped_cause := int(bumped.get("death_cause"))
	var bumped_residue := (bumped.get("death_bleed_residue") as Dictionary).is_empty()
	await physics(2)
	check(bumped_cause == DamageSource.IMPACT and bumped_residue and int(arena.combat.bleed_spread.requested) == requested + 1,
		"an impact kill never starts a bleed spread")
	# A full recipient (3 inherited entries) is skipped, so nothing is lost.
	arena.combat.clear_transient_actors(null)
	await physics(1)
	var full := spawn(arena, WALKER, Vector3(0.0, 0.0, 5.0), 50.0)
	for index in range(3):
		full.receive_inherited_bleed(PackedFloat64Array([0.01, 0.01, 0.01, 0.01]), 0.5)
	check(not bool(full.call("can_receive_inherited_bleed")), "three inherited entries fill an enemy")
	var spare := spawn(arena, WALKER, Vector3(0.0, 0.0, 6.6), 50.0)
	var dying := spawn(arena, WALKER, Vector3(0.0, 0.0, 5.8), 1.0)
	dying.apply_bleed(2.0, 2.0, 1, 1, 3.0)
	dying.take_attributed_hit(5.0, DamageSource.MELEE)
	await physics(2)
	check((full.get("inherited_bleed") as Array).size() == 3 and (spare.get("inherited_bleed") as Array).size() == 1,
		"a full nearer enemy is skipped for the next eligible one")
	# Active-time aging: a request waiting through a pause keeps its age.
	arena.combat.bleed_spread.enqueue(Vector3(500.0, 0.0, 500.0), 7, {"schedule": PackedFloat64Array([0.1, 0.1]), "timer": 0.5, "spread": 1, "radius": 3.0})
	var pending_age := float(arena.combat.bleed_spread._pending[0]["age"])
	arena.toggle_pause()
	await frames(20)
	check(arena.combat.bleed_spread.pending_count() == 1 and near(float(arena.combat.bleed_spread._pending[0]["age"]), pending_age),
		"paused time never ages or processes pending spreads")
	arena.toggle_pause()
	await physics(2)
	check(arena.combat.bleed_spread.pending_count() == 0, "the request is processed once play resumes")


# ---------------------------------------------------- travel, restart --

func _test_travel_and_restart() -> void:
	var arena: Node = await new_arena(REAPER)
	give(arena, &"heavy_slash", 1)
	for index in range(3):
		_melee_kill(arena)
	arena.player.soul_buff_remaining = 0.9
	arena.player.soul_buff_multiplier = 1.25
	arena.player.hot_barrel_counter = 4
	arena.combat.bleed_spread.enqueue(Vector3(500.0, 0.0, 500.0), 9, {"schedule": PackedFloat64Array([0.1]), "timer": 0.5, "spread": 1, "radius": 3.0})
	arena.travel.debug_enabled = true
	check(bool(arena.travel.debug_travel_now(true)), "travel to the Cistern starts")
	await frames(10)
	check(arena.get_area_id() == &"cistern", "the run arrived in the Cistern")
	check(int(arena.player.soul_kill_counter) == 3 and float(arena.player.soul_buff_remaining) > 0.6
		and float(arena.player.soul_buff_remaining) <= 0.9 and int(arena.player.hot_barrel_counter) == 4,
		"travel keeps the run-owned counters and the buff (%.2f s left)" % float(arena.player.soul_buff_remaining))
	check(arena.combat.bleed_spread.pending_count() == 0 and int(arena.combat.bleed_spread.cleared) >= 1, "travel cancels pending spreads")
	arena.toggle_pause()
	arena.leave_paused_run(true)
	await frames(8)
	var fresh: Node = current_scene
	check(fresh != arena and fresh.has_method("advance_frame"), "Restart created a fresh arena")
	if fresh.has_method("advance_frame"):
		check(int(fresh.player.soul_kill_counter) == 0 and float(fresh.player.soul_buff_remaining) == 0.0
			and int(fresh.player.hot_barrel_counter) == 0 and fresh.player.upgrades.ranks.is_empty(), "Restart resets every counter")
		check(fresh.combat.bleed_spread.pending_count() == 0 and int(fresh.combat.bleed_spread.requested) == 0, "Restart starts an empty spread queue")
		check(bool(fresh.player.has_dash()), "the restarted Reaper still owns the base dash")


# ------------------------------------------------------------- stress --

func _grid(arena: Node, count: int, health_for: Callable) -> Array[Node3D]:
	var actors: Array[Node3D] = []
	var cell := 0
	while actors.size() < count and cell < 2000:
		var gx := (float(cell % 25) - 12.0) * 1.25
		var gz := (floorf(float(cell) / 25.0) - 12.0) * 1.25
		cell += 1
		if Vector2(gx, gz).length() < 3.0:
			continue
		var actor := spawn(arena, WALKER, Vector3(gx, 0.0, gz), float(health_for.call(actors.size())))
		if actor != null:
			actors.append(actor)
	return actors


func _test_stress_bleed_wave() -> void:
	var arena: Node = await new_arena(REAPER)
	var cap: int = DirectorRules.SHIPPED_MAX_LIVE_ENEMIES
	var actors := _grid(arena, cap, func(index: int) -> float: return 1.0 if index % 2 == 0 else 40.0)
	check(actors.size() == cap, "%d real actors spawned for the bleed wave" % cap)
	var dying := 0
	for index in range(actors.size()):
		if index % 2 == 0:
			actors[index].apply_bleed(3.0, 2.0, 1, 3, 3.0)
			dying += 1
	var spread: RefCounted = arena.combat.bleed_spread
	var kills: int = arena.kill_count
	var worst_processed := 0
	var worst_transfers := 0
	var worst_pending := 0
	var processed: int = spread.processed
	var transfers: int = spread.transfers
	var started := Time.get_ticks_usec()
	var frames_run := steps(3.0)
	for index in range(frames_run):
		await physics_frame
		worst_processed = maxi(worst_processed, int(spread.processed) - processed)
		worst_transfers = maxi(worst_transfers, int(spread.transfers) - transfers)
		worst_pending = maxi(worst_pending, spread.pending_count())
		processed = spread.processed
		transfers = spread.transfers
	var per_frame_ms := float(Time.get_ticks_usec() - started) / 1000.0 / float(frames_run)
	print("CHARACTER BALANCE bleed wave: %d actors, %d bleeding deaths, requested %d, overflowed %d, processed %d, transfers %d, %.2f ms per frame (headless wall clock, informational only)"
		% [cap, dying, int(spread.requested), int(spread.overflowed), int(spread.processed), int(spread.transfers), per_frame_ms])
	check(int(arena.kill_count) == kills + dying, "every bleeding death is rewarded exactly once (%d)" % (int(arena.kill_count) - kills))
	check(int(spread.requested) == dying and int(spread.overflowed) > 0 and int(spread.max_pending_seen) <= 32, "the death wave overflows the 32-request queue deterministically")
	check(worst_processed <= 2 and worst_transfers <= 6 and worst_pending <= 32,
		"per step: at most 2 sources, 6 transfers, 32 pending (%d / %d / %d)" % [worst_processed, worst_transfers, worst_pending])
	check(int(spread.transfers) > 0 and int(spread.scans) <= int(spread.processed), "transfers happened with one bounded scan per processed source")
	check(int(spread.candidates_checked) <= int(spread.scans) * cap, "each scan touched at most the %d live actors" % cap)
	check(per_frame_ms < 1000.0, "smoke: no recursive stall during the bleed wave")
	var max_entries := 0
	for actor in actors:
		if is_instance_valid(actor) and not bool(actor.get("is_dead")):
			max_entries = maxi(max_entries, (actor.get("inherited_bleed") as Array).size())
	check(max_entries <= 3, "no recipient ever holds more than 3 inherited entries")


func _test_stress_impact_salvos() -> void:
	var arena: Node = await _shotgun_arena(3, 3)
	check(give(arena, &"fast_pump", 1) and give(arena, &"double_blast", 3), "Double Blast applies for the salvo stress")
	var cap: int = DirectorRules.SHIPPED_MAX_LIVE_ENEMIES
	var actors := _grid(arena, cap, func(_index: int) -> float: return 8.0)
	check(actors.size() == cap, "%d real actors spawned for impact salvos" % cap)
	arena.player.shot_requested.connect(capture)
	captured.clear()
	var started := Time.get_ticks_usec()
	var frames_run := 0
	for salvo in range(16):
		var angle := TAU * float(salvo) / 16.0
		arena.player.shot_cooldown = 0.0
		arena.player._perform_attack(Vector3.RIGHT.rotated(Vector3.UP, angle))
		for index in range(6):
			await physics_frame
			frames_run += 1
	await physics(steps(1.0))
	frames_run += steps(1.0)
	arena.player.shot_requested.disconnect(capture)
	var per_frame_ms := float(Time.get_ticks_usec() - started) / 1000.0 / float(maxi(frames_run, 1))
	var contexts := {}
	for entry: Array in captured:
		var payload: AttackPayload = entry[0]
		if payload.impact != null:
			contexts[payload.impact] = true
	var worst := 0
	var total := 0
	for context: ImpactContext in contexts.keys():
		worst = maxi(worst, context.procs)
		total += context.procs
	var dealt := 0
	for actor in actors:
		if is_instance_valid(actor):
			dealt += int(actor.get("impact_procs_dealt"))
	print("CHARACTER BALANCE impact salvos: %d actors, %d triggers, %d impacts, worst trigger %d, %.2f ms per frame (headless wall clock, informational only)"
		% [cap, contexts.size(), total, worst, per_frame_ms])
	check(contexts.size() == 16, "one impact budget per trigger (%d)" % contexts.size())
	check(worst <= 3 and total > 0, "every trigger stays within 3 impacts in a 240 crowd (worst %d, total %d)" % [worst, total])
	check(dealt <= total, "no impact outside a trigger budget (%d <= %d)" % [dealt, total])
	check(per_frame_ms < 1000.0, "smoke: no recursive stall during impact salvos")
