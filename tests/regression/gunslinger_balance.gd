extends SceneTree

# Gunslinger balance contract, previews and real emitted Bullet snapshots.
# All scenes run under settings/progress leases.
var checks := 0
var failures := 0
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL: ", message)
func frames(count: int = 4) -> void:
	for index in range(count):
		await process_frame
func _initialize() -> void:
	run.call_deferred()
func run() -> void:
	var input: Node = root.get_node("GameInput")
	var locale: Node = root.get_node("GameLocale")
	var audio: Node = root.get_node("GameAudio")
	var progress: Node = root.get_node("GameProgress")
	input.begin_debug_lease()
	locale.begin_debug_lease()
	audio.debug_persistence_leases += 1
	progress.begin_debug_lease()
	locale.set_locale_now("en")
	var character: CharacterDefinition = load("res://data/characters/gunslinger.tres")
	var upgrades := UpgradeState.new(character)
	var base := upgrades.get_stats()
	check(is_equal_approx(base.interval, 0.45) and is_equal_approx(base.projectile_range, 18.0), "starting pistol is 0.45s and 18m")
	check(is_equal_approx(base.damage, 1.0), "single bullet keeps one damage")
	var pool: Array = load("res://scripts/upgrades/upgrade_catalog.gd").for_character(&"gunslinger")
	for split in range(4):
		for heavy in [0, 1, 5]:
			var ranks := {&"split_shot": split, &"heavy_rounds": heavy}
			var stats := WeaponStats.build(character.weapon, ranks, pool)
			var unsplit := WeaponStats.build(character.weapon, {&"heavy_rounds": heavy}, pool)
			check(is_equal_approx(stats.damage * stats.projectile_count, unsplit.damage), "split %d heavy %d conserves volley damage" % [split, heavy])
			var payload := AttackPayload.from_stats(stats)
			check(is_equal_approx(payload.hit_damage(null, true) * stats.projectile_count, unsplit.damage * 2.0), "critical damage scales after division")
			check(payload.hit_damage(null, false, 0.4) <= stats.damage + 0.00001, "chain floor never raises a fractional split bullet")
	var mastery := WeaponStats.build(character.weapon, {&"split_shot": 3, &"dune_mastery": 10}, pool)
	var unsplit_mastery := WeaponStats.build(character.weapon, {&"dune_mastery": 10}, pool)
	check(is_equal_approx(mastery.damage * mastery.projectile_count, unsplit_mastery.damage) and unsplit_mastery.damage > 1.0, "mastery increases the shared volley budget")
	var capped := character.weapon.duplicate() as WeaponDefinition
	capped.max_projectiles = 4
	var clamped := WeaponStats.build(capped, {&"split_shot": 3}, pool)
	check(clamped.projectile_count == 4 and is_equal_approx(clamped.damage * 4.0, 1.0), "division uses the actual capped count")
	for rank in range(5):
		check(upgrades.apply(&"quickdraw"), "Quickdraw rank remains effective")
		check(upgrades.get_stats().interval >= character.weapon.minimum_interval, "Quickdraw respects cadence floor")
	check(is_equal_approx(upgrades.get_stats().interval, 0.27), "Quickdraw 5 is 0.27 seconds")
	# Hot Barrel (stable id long_barrel) replaced Long Barrel: 3 effective
	# ranks, ordinary shots keep the base 32 m/s and 18 m, the hot salvo flies
	# at the bounded 64 m/s special allowance over the same 18 m.
	var periods := [12, 10, 8]
	for rank in range(3):
		check(upgrades.apply(&"long_barrel"), "Hot Barrel rank %d remains effective" % (rank + 1))
		check(upgrades.get_stats().hot_barrel_every == periods[rank], "Hot Barrel rank %d fires every %d pulls" % [rank + 1, periods[rank]])
	check(not upgrades.is_eligible(&"long_barrel"), "Hot Barrel stops at 3 ranks")
	check(is_equal_approx(upgrades.get_stats().projectile_range, 18.0) and is_equal_approx(upgrades.get_stats().projectile_speed, 32.0),
		"ordinary shots lose the old permanent range/speed increase")
	check(is_equal_approx(upgrades.get_stats().hot_projectile_speed, 64.0)
		and is_equal_approx(upgrades.get_stats().hot_projectile_speed * upgrades.get_stats().hot_projectile_lifetime, 18.0),
		"the hot salvo doubles speed and keeps the ordinary range")
	var lines := upgrades.preview_lines(&"split_shot")
	check(str(lines).contains("Damage per hit") and str(lines).contains("Projectiles"), "Split Shot preview exposes the damage tradeoff")
	var arm := MutationState.new()
	arm.restore_snapshot({"recovered": true, "choice": "infected_arm"})
	var arm_stats := WeaponStats.build(character.weapon, {&"split_shot": 3, &"heavy_rounds": 5}, pool)
	arm.apply_weapon_stats(arm_stats, character.weapon)
	check(is_equal_approx(arm_stats.damage * arm_stats.projectile_count, 2.5 * 1.25), "Infected Arm scales the divided budget without multiplying it by bullet count")
	var fever := MutationState.new()
	fever.restore_snapshot({"recovered": true, "choice": "fevered_body"})
	var fast := WeaponStats.build(character.weapon, {&"quickdraw": 5}, pool)
	fever.apply_weapon_stats(fast, character.weapon)
	check(is_equal_approx(fast.interval, 0.25), "Fevered Body plus Quickdraw respects the new 0.25s floor")
	check(is_equal_approx(BlessingState.blessed_interval(fast.interval, 1.3, character.weapon.minimum_interval), 0.25), "attack-rate blessing cannot bypass the pistol cadence floor")
	var shotgun: CharacterDefinition = load("res://data/characters/scattergunner.tres")
	var shells := UpgradeState.new(shotgun)
	for rank in range(3):
		shells.apply(&"extra_pellets")
	check(shells.stats.projectile_count == 11 and is_equal_approx(shells.stats.damage * 11.0, 8.0), "shotgun upgraded volley shares its eight-damage budget")
	var reaper: CharacterDefinition = load("res://data/characters/desert_reaper.tres")
	var scythe := UpgradeState.new(reaper)
	check(is_equal_approx(scythe.stats.damage, 2.0) and is_equal_approx(scythe.stats.interval, 0.65), "scythe tuning unchanged")
	root.get_node("RunSession").selected_character = 0
	var arena: Node = load("res://scenes/run/arena.tscn").instantiate()
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	var player: Node = arena.player
	for rank in range(3):
		player.upgrades.apply(&"split_shot")
	for rank in range(5):
		player.upgrades.apply(&"heavy_rounds")
	var emitted: Array[AttackPayload] = []
	var observe := func(_origin: Vector3, _direction: Vector3, payload: AttackPayload, _critical: bool) -> void:
		emitted.append(payload)
	player.shot_requested.connect(observe)
	player._perform_attack(Vector3.FORWARD)
	check(emitted.size() == 7 and arena.bullets.get_child_count() == 7, "real trigger emits seven split bullets")
	check(is_equal_approx(float(player.shot_cooldown), 0.45), "real trigger uses the new cooldown")
	var tank: Node = arena.director.spawn_definition(load("res://data/enemies/tank.tres"), {}, player.global_position + Vector3(0, 0, -3))
	tank.set_physics_process(false)
	var initial_health: float = tank.health
	for bullet: Node in arena.bullets.get_children():
		bullet.set_physics_process(false)
		check(is_equal_approx(float(bullet.damage), 2.5 / 7.0) and is_equal_approx(float(bullet.lifetime), 0.5625), "real bullet receives fractional damage and short flight lifetime")
		bullet._strike(tank)
	check(is_equal_approx(float(tank.health), initial_health - 2.5), "seven actual bullet impacts deal one upgraded volley budget")
	var snapshot := emitted[0]
	player.upgrades.ranks[&"split_shot"] = 0
	player.upgrades.refresh_stats()
	check(is_equal_approx(snapshot.damage, 2.5 / 7.0) and snapshot.projectile_count == 7, "in-flight snapshot survives later rank changes")
	check(is_equal_approx(snapshot.hit_damage(tank, true), 5.0 / 7.0), "critical split hit remains fractional")
	snapshot.execute_threshold = 1.0
	snapshot.execute_damage_mult = 2.0
	check(is_equal_approx(snapshot.hit_damage(tank, true), 10.0 / 7.0), "Execution and critical combine after split damage")
	player.shot_requested.disconnect(observe)
	change_scene_to_file("res://scenes/ui/menus/title_screen.tscn")
	await frames(8)
	progress.end_debug_lease()
	locale.end_debug_lease()
	input.end_debug_lease()
	audio.debug_persistence_leases -= 1
	audio.stop_all_sfx()
	audio.stop_music(0.0)
	print("GUNSLINGER BALANCE checks=", checks, " failures=", failures)
	quit(1 if failures else 0)
