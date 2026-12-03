extends SceneTree

# Independent adversarial checks of real UI events, input ownership and real
# melee damage. Versioned test suite; never exported or installed.
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/presentation_independent.gd
# Prints "PRESENTATION INDEPENDENT checks=N failures=M"; exits 1 on failure.
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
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

func button(device: int, code: JoyButton, down: bool) -> void:
	var event := InputEventJoypadButton.new()
	event.device = device
	event.button_index = code
	event.pressed = down
	Input.parse_input_event(event)

func axis(device: int, code: JoyAxis, value: float) -> void:
	var event := InputEventJoypadMotion.new()
	event.device = device
	event.axis = code
	event.axis_value = value
	Input.parse_input_event(event)

func tap(device: int, code: JoyButton) -> void:
	button(device, code, true)
	await frames(2)
	button(device, code, false)
	await frames(2)

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	session = root.get_node("RunSession")
	gp = root.get_node("GameProgress")
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	# Real menus and arenas below report to a temporary progression profile.
	gp.begin_debug_lease()
	gi.reset_settings()
	gl.set_locale_now("en")
	# Recreate missing aim actions through the real defensive configuration
	# path; a wrong descriptor sign would turn left/up into right/down.
	InputMap.erase_action(&"aim_left")
	InputMap.erase_action(&"aim_up")
	gi._ensure_actions()
	check(InputMap.action_get_events(&"aim_left")[0].axis_value < 0.0,
		"missing left-aim action recreates the negative axis")
	check(InputMap.action_get_events(&"aim_up")[0].axis_value < 0.0,
		"missing up-aim action recreates the negative axis")
	gi._rebuild_input_map()
	# Nested caller-owned descriptors cannot mutate a frozen offer.
	var nested := {"name": {"msg": "Scythe", "params": {}}}
	var frozen := LocText.msg("Weapon: {name}", nested)
	nested.name.msg = "Changed"
	check(LocText.render(frozen) == "Weapon: Scythe", "nested offer parameters are immutable")
	gl.enable_pseudo_locale()
	gl.set_locale_now("en_XA")
	check(LocText.translate("Shift", "input").begins_with("["), "PO context survives pseudo conversion")
	check(not LocText.translate("Shift", "input").contains("\u0004"), "context separator is never visible text")
	gl.set_locale_now("en")
	# Genuine controller GUI events, starting from the actual title scene.
	change_scene_to_file(TITLE_SCENE)
	await frames(5)
	await tap(7, JOY_BUTTON_X)
	current_scene.start_button.grab_focus()
	await tap(7, JOY_BUTTON_A)
	await frames(4)
	check(current_scene.scene_file_path.ends_with("character_select.tscn"), "controller face confirm starts character selection")
	await tap(7, JOY_BUTTON_B)
	await frames(4)
	check(current_scene.scene_file_path.ends_with("title_screen.tscn"), "controller face cancel returns to title")
	gi.set_confirm_button(InputSettings.CONFIRM_EAST)
	current_scene.start_button.grab_focus()
	await tap(7, JOY_BUTTON_B)
	await frames(4)
	check(current_scene.scene_file_path.ends_with("character_select.tscn"), "east-confirm convention drives actual menu activation")
	await tap(7, JOY_BUTTON_A)
	await frames(4)
	check(current_scene.scene_file_path.ends_with("title_screen.tscn"), "east-confirm convention swaps actual cancel too")
	gi.reset_settings()
	# A pad that held a stick must not keep walking after another takes over.
	axis(7, JOY_AXIS_LEFT_X, 1.0)
	await frames()
	check(gi.get_move_vector().x > 0.9, "first controller can move")
	await tap(8, JOY_BUTTON_X)
	check(gi.active_device == 8, "second pad owns the single-player input")
	check(gi.get_move_vector().length() < 0.01, "old controller's held stick clears on takeover")
	axis(7, JOY_AXIS_LEFT_X, 0.0)
	axis(8, JOY_AXIS_LEFT_X, 1.0)
	await frames()
	gi.notify_joy_connection(8, false)
	await frames()
	check(gi.get_move_vector().length() < 0.01, "disconnect clears held movement")
	axis(8, JOY_AXIS_LEFT_X, 0.0)
	gi.notify_joy_connection(8, true)
	# Real Arena melee against targets at both sides of the reach boundary.
	session.selected_character = 1
	change_scene_to_file(ARENA_SCENE)
	await frames(6)
	var arena := current_scene
	arena.director.spawning_enabled = false
	var player: Node3D = arena.player
	player.set_physics_process(false)
	for enemy in arena.enemies.get_children():
		enemy.queue_free()
	await frames()
	var definition: EnemyDefinition = load("res://data/enemies/tank.tres")
	var targets: Array = []
	for distance in [2.95, 3.08]:
		var actor = arena.director.spawn_definition(definition, {}, player.global_position + Vector3.FORWARD * distance)
		actor.set_physics_process(false)
		targets.append(actor)
	var before: Array = [targets[0].health, targets[1].health]
	var payload := AttackPayload.from_stats(player.get_stats())
	arena.combat.perform_melee(player.global_position, Vector3.FORWARD, payload, false)
	check(targets[0].health < before[0], "Scythe real attack damages target inside 3m")
	check(targets[1].health == before[1], "Scythe real attack misses target beyond 3m")
	var near_health: float = targets[0].health
	await frames(8)
	check(is_equal_approx(targets[0].health, near_health), "lingering swing visual does not re-hit")
	arena.toggle_pause()
	var elapsed: float = arena.elapsed_time
	await create_timer(0.12, true).timeout
	check(is_equal_approx(arena.elapsed_time, elapsed), "pause freezes the run clock")
	# Repeated loss while already paused should not force a second Continue.
	gi.notify_joy_connection(8, false)
	arena.toggle_pause()
	check(arena.flow_state == 1, "cannot accidentally resume while a disconnect pause is pending")
	var key := InputEventKey.new()
	key.physical_keycode = KEY_F9
	key.pressed = true
	Input.parse_input_event(key)
	key = key.duplicate()
	key.pressed = false
	Input.parse_input_event(key)
	arena.toggle_pause()
	check(arena.flow_state == 0, "keyboard explicitly resumes after controller loss")
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	gl.disable_pseudo_locale()
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases -= 1
	ga.stop_music(0.0)
	ga.stop_all_sfx()
	await create_timer(0.3).timeout
	print("PRESENTATION INDEPENDENT checks=",checks," failures=",failures)
	quit(0 if failures == 0 else 1)
