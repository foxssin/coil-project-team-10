extends SceneTree

# ---------------------------------------------------------------------------
# Screenshot captures of Combat and Identity for human review (not a
# pass/fail suite): both animal silhouettes with their telegraphs, attacks
# and recovery, and the Forgotten Shelter (world place and both identity
# cards) in English, German, Polish and the pseudo locale at 1280x720 and
# 640x480. Real scenes only, under GameInput/GameLocale/GameAudio/GameProgress
# leases; nothing is written outside the output folder.
#
# Run with a rendering device (not --headless), from the project root:
#   <godot_console.exe> --path . --audio-driver Dummy \
#       --script res://tests/visual/combat_identity_visual.gd [-- --out=<folder>]
# Default output: tests/output/combat_identity/ (git-ignored).
# Prints "COMBAT IDENTITY VISUAL captures=N".
# ---------------------------------------------------------------------------

const TestPaths := preload("res://tests/support/test_paths.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const SUBFOLDER := "combat_identity"
const STEP := 1.0 / 60.0

var captures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node


func _initialize() -> void:
	run.call_deferred()


func settle() -> void:
	for index in range(5):
		await process_frame
	await RenderingServer.frame_post_draw


func capture(file_name: String) -> void:
	await settle()
	root.get_texture().get_image().save_png(TestPaths.output_file(SUBFOLDER, file_name))
	captures += 1


func set_size(size: Vector2i) -> void:
	DisplayServer.window_set_size(size)
	root.size = size


func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	session = root.get_node("RunSession")
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gl.set_locale_now("en")
	set_size(Vector2i(1280, 720))
	await _capture_vulture()
	await _capture_scorpion()
	await _capture_shelter()
	gl.disable_pseudo_locale()
	gl.set_locale_now("en")
	set_size(Vector2i(1280, 720))
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await settle()
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await settle()
	print("COMBAT IDENTITY VISUAL captures=", captures)
	quit()


func new_arena(character: int = 0) -> Node:
	paused = false
	session.selected_character = character
	session.selected_mode = 0
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("debug_fixture", true)
	arena.set("area_seed", 31)
	change_scene_to_node(arena)
	await settle()
	arena.director.spawning_enabled = false
	arena.debug_hooks.execute(&"no_damage", true)
	return arena


func spawn(arena: Node, path: String, offset: Vector3) -> Node:
	var enemy: Node = arena.director.spawn_definition(load(path), {}, arena.player.global_position + offset)
	if enemy != null:
		enemy.set_physics_process(false)
		enemy.screen_check_override = 1
	return enemy


func step_until(enemy: Node, state_name: String, limit: float) -> void:
	var elapsed := 0.0
	while elapsed < limit and is_instance_valid(enemy) and String(enemy.get_specialist_state_name()) != state_name:
		enemy._physics_process(STEP)
		elapsed += STEP


func step(enemy: Node, seconds: float) -> void:
	for index in range(int(ceilf(seconds / STEP))):
		if is_instance_valid(enemy):
			enemy._physics_process(STEP)


func _capture_vulture() -> void:
	var arena: Node = await new_arena()
	var vulture: Node = spawn(arena, "res://data/enemies/carrion_vulture.tres", Vector3(-3, 0, -5))
	step_until(vulture, "CIRCLE", 3.0)
	step(vulture, 0.4)
	await capture("vulture-airborne.png")
	vulture.debug_ready_attack()
	step_until(vulture, "WARNING", 4.0)
	step(vulture, 0.6)
	await capture("vulture-warning-lane-and-circle.png")
	arena.player.global_position += Vector3(4, 0, 0)
	step_until(vulture, "DIVE", 3.0)
	step(vulture, 0.25)
	await capture("vulture-dive.png")
	step_until(vulture, "STRIKE", 2.0)
	await capture("vulture-strike.png")
	step_until(vulture, "RECOVER", 1.0)
	step(vulture, 0.5)
	await capture("vulture-grounded-recovery.png")


func _capture_scorpion() -> void:
	var arena: Node = await new_arena()
	var scorpion: Node = spawn(arena, "res://data/enemies/burrowing_scorpion.tres", Vector3(3, 0, -5))
	step(scorpion, 0.2)
	await capture("scorpion-surface.png")
	scorpion.debug_ready_attack()
	step_until(scorpion, "TUNNEL", 4.0)
	step(scorpion, 0.25)
	await capture("scorpion-tunnel-trace-and-marker.png")
	arena.player.global_position += Vector3(-4, 0, 0)
	step_until(scorpion, "WARNING", 3.0)
	step(scorpion, 0.6)
	await capture("scorpion-warning.png")
	step_until(scorpion, "EMERGE", 2.0)
	step(scorpion, 0.25)
	await capture("scorpion-emerge.png")
	step_until(scorpion, "WINDUP", 2.0)
	step(scorpion, 0.2)
	await capture("scorpion-windup.png")
	step_until(scorpion, "STRIKE", 2.0)
	await capture("scorpion-strike.png")
	step_until(scorpion, "RECOVER", 1.0)
	step(scorpion, 0.4)
	await capture("scorpion-recovery.png")


func _open_card(arena: Node, mutated: bool) -> Node:
	var shelter := arena.get_node("Encounters/ForgottenShelter") as Node
	if mutated:
		arena.run_state.mutations.note_recovery()
		arena.run_state.mutations.choose(&"infected_arm", 1.0, 0.1)
	arena.run_state.insight.set_rank(1)
	arena.debug_hooks.execute(&"shelter_reveal")
	arena.player.global_position = shelter.site_point + Vector3(2.5, 0, 3.0)
	await capture("shelter-world-%s.png" % ("mutated" if mutated else "human"))
	arena.debug_hooks.execute(&"shelter_visit")
	await settle()
	return shelter


func _capture_shelter() -> void:
	for mutated in [false, true]:
		var arena: Node = await new_arena()
		var shelter := await _open_card(arena, mutated)
		var identity := "mutated" if mutated else "human"
		gl.enable_pseudo_locale()
		for locale in ["en", "de", "pl", "en_XA"]:
			gl.set_locale_now(locale)
			for size in [Vector2i(1280, 720), Vector2i(640, 480)]:
				set_size(size)
				await capture("shelter-card-%s-%s-%dx%d.png" % [identity, locale, size.x, size.y])
		gl.disable_pseudo_locale()
		gl.set_locale_now("en")
		set_size(Vector2i(1280, 720))
		if shelter.model.has_offer():
			shelter.choose(shelter.model.token, &"leave")
		await settle()
