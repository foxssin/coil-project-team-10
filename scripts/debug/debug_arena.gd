extends Node

const CharacterCatalog := preload("res://scripts/characters/character_catalog.gd")
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"

# ---------------------------------------------------------------------------
# Developer fixture owner (F6 on scenes/debug/debug_arena.tscn).
#
# This owner processes ALWAYS so Reset/Exit/inspection work in real paused
# upgrade, oasis, pause and result modals. The child Arena is explicitly
# PAUSABLE: inheriting this owner's process mode would break every modal.
# No gameplay is copied here. All actions go through its scoped DebugHooks.
#
# A lifetime lease blocks preference writes while this scene exists. The
# original character/mode, audio levels and Engine.time_scale are restored on
# _exit_tree, including external scene changes. GameProgress is leased too:
# fixture runs are tainted (they never count), and the lease additionally
# keeps the real profile out of reach while the fixture is open. Reset preserves the fixture
# settings but frees the WHOLE old arena (never partially resets live models).
# A generation token cancels old startup/time-jump work after Reset or Exit.
# ---------------------------------------------------------------------------

var arena: Node3D
var generation := 0
var jumping := false
var arm_cursor := false
var _leased := false
var _saved: Dictionary = {}
var fields: Dictionary = {}
var panel: PanelContainer
var banner: Label
var status: Label
var inspector: TextEdit
var _inspect_at := 0
var _cursor_block_until := 0
var _consume_trigger := false
var _last_flow := -1
var fixture := {"character": 0, "mode": 0, "area": 0, "upgrade": 101, "loot": 202,
	"spawn": 303, "boss": 404, "oasis": 505, "area_seed": 606, "start": 0.0}


func _ready() -> void:
	if not OS.is_debug_build():
		# Release exports must never construct an arena or developer controls.
		get_tree().change_scene_to_file.call_deferred(TITLE_SCENE)
		return
	_saved = {"mode": RunSession.selected_mode, "character": RunSession.selected_character,
		"scale": Engine.time_scale, "music": GameAudio.music_volume, "sfx": GameAudio.sfx_volume}
	GameAudio.debug_persistence_leases += 1
	# The same no-write lease for input and language settings.
	# Both services snapshot their live settings now and restore them when
	# the last lease ends (see their begin/end_debug_lease).
	GameInput.begin_debug_lease()
	GameLocale.begin_debug_lease()
	GameProgress.begin_debug_lease()
	if OS.get_cmdline_user_args().has("--debug-arena"):
		RunSession.debug_cli_consumed = true
	_leased = true
	_build_ui()
	reset_fixture.call_deferred()


func _exit_tree() -> void:
	generation += 1
	_cancel_arena_fade()
	if not _leased:
		return
	get_tree().paused = false
	Engine.time_scale = _saved.scale
	RunSession.selected_mode = _saved.mode
	RunSession.selected_character = _saved.character
	GameAudio.music_volume = _saved.music
	GameAudio.sfx_volume = _saved.sfx
	GameAudio.debug_persistence_leases = maxi(0, GameAudio.debug_persistence_leases - 1)
	GameInput.end_debug_lease()
	GameLocale.end_debug_lease()
	GameProgress.end_debug_lease()
	GameAudio.stop_music(0.0)
	GameAudio.stop_gameplay_sfx()
	GameAudio.set_music_ducked(false)
	_leased = false


func reset_fixture() -> void:
	# Called deferred from UI/navigation so no signal emitter is freed during
	# its own callback. Removing the old arena immediately neutralizes stale
	# deferred upgrade/result/fade callbacks, which all check is_inside_tree.
	generation += 1
	var token := generation
	jumping = false
	arm_cursor = false
	get_tree().paused = false
	if is_instance_valid(arena):
		_cancel_arena_fade()
		remove_child(arena)
		arena.queue_free()
	GameAudio.stop_music(0.0)
	GameAudio.stop_gameplay_sfx()
	GameAudio.set_music_ducked(false)
	# Keep fixture values as catalog IDs, not dropdown positions. Reordering
	# cards or appending a character must not silently select another survivor.
	fixture.character = clampi(int(fixture.character), 0, CharacterCatalog.count() - 1)
	RunSession.selected_character = fixture.character
	RunSession.selected_mode = fixture.mode
	var packed: PackedScene = load(ARENA_SCENE)
	arena = packed.instantiate()
	arena.process_mode = Node.PROCESS_MODE_PAUSABLE
	arena.set("debug_fixture", true)
	for key in ["upgrade", "loot", "spawn", "boss", "oasis"]:
		arena.set(key + "_seed", fixture[key])
	arena.set("area_seed", fixture.area_seed)
	arena.connect("debug_navigation_requested", _navigate)
	add_child(arena)
	# Player normally randomizes combat independently in _ready(). For a
	# repeatable fixture derive its crit/proc stream from the upgrade seed
	# AFTER that callback and before the first gameplay physics frame.
	if int(fixture.upgrade) != 0:
		arena.get("player").get("combat_rng").seed = int(fixture.upgrade) * 7919 + 17
	arena.get("director").set("spawning_enabled", false)
	fields.no_damage.set_pressed_no_signal(false)
	fields.no_expiry.set_pressed_no_signal(false)
	fields.spawns.set_pressed_no_signal(false)
	_refresh_upgrades()
	_refresh_enemies()
	if int(fixture.area) == 1:
		arena.travel.debug_travel_now(true)
		for frame in range(600):
			if token != generation or not is_inside_tree():
				return
			if int(arena.get("flow_state")) == 0:
				break
			await get_tree().process_frame
	if token != generation or not is_inside_tree():
		return
	status.text = "Fresh seeded fixture. Normal spawning and Godmode are OFF."
	if float(fixture.start) > 0.0:
		jump_clock(float(fixture.start))


func _navigate(restart: bool) -> void:
	if restart:
		reset_fixture.call_deferred()
	else:
		exit_fixture.call_deferred()


func exit_fixture() -> void:
	# _exit_tree owns restoration even when a caller changes scene directly.
	get_tree().paused = false
	get_tree().change_scene_to_file(TITLE_SCENE)


func _cancel_arena_fade() -> void:
	# The arena also cancels its travel fade when it leaves the tree; doing it
	# first keeps a Reset from racing a tween callback of the old arena.
	if is_instance_valid(arena) and arena.get("travel") != null:
		arena.travel.cancel_fade()


func _command(command: StringName, value: Variant = null) -> void:
	if jumping or not is_instance_valid(arena):
		status.text = "Busy: wait for the clock jump, or Reset."
		return
	var hooks: RefCounted = arena.get("debug_hooks")
	if hooks == null:
		return
	status.text = hooks.call("execute", command, value)
	_refresh_upgrades()


func jump_clock(seconds: float) -> void:
	# Clock stepping is deliberately NOT a physics fast-forward. It pauses
	# the tree while manually advancing Arena._process in 0.1 s steps, at
	# most sixteen steps per rendered frame. No duplicate automatic tick,
	# movement, collision, or shooting runs during the batch. A modal/result
	# or boss warning stops the jump so the tester can inspect that event.
	if jumping or not is_instance_valid(arena) or int(arena.get("flow_state")) != 0 or not is_finite(seconds):
		status.text = "Clock jump requires active play and a finite duration."
		return
	if int(arena.get("bosses").get("phase")) != 0:
		status.text = "Clock jump stopped: inspect the current boss event first."
		return
	jumping = true
	var token := generation
	var remaining := clampf(seconds, 0.0, 3600.0)
	var completed := 0.0
	get_tree().paused = true
	while remaining > 0.00001:
		for step in range(16):
			if int(arena.get("flow_state")) != 0 or int(arena.get("bosses").get("phase")) != 0:
				remaining = 0.0
				break
			# Respect the spawn director's max_frame_delta, so its income is
			# not discarded by the hitch guard during a manual clock jump.
			var delta := minf(0.1, remaining)
			arena.advance_frame(delta)
			remaining -= delta
			completed += delta
			if remaining <= 0.00001:
				break
		status.text = "Clock only: advanced %.2fs; physics is frozen." % completed
		await get_tree().process_frame
		if not is_inside_tree() or token != generation:
			return
	jumping = false
	# Deferred modal opening may still be queued. Its flow flag is already
	# changed, so do not unpause the frame preceding that opening.
	get_tree().paused = int(arena.get("flow_state")) != 0
	status.text = "Clock jump finished/stopped at event: +%.2fs (no physics simulation)." % completed


func _process(_delta: float) -> void:
	_update_input_gate()
	if not is_instance_valid(arena) or not is_instance_valid(banner):
		return
	var hooks: RefCounted = arena.get("debug_hooks")
	if hooks == null:
		return
	var flow: int = arena.get("flow_state")
	if flow != _last_flow:
		_last_flow = flow
		if flow != 0:
			# Clear the product modal once on entry. Tools can still be
			# reopened while paused to inspect, Reset or toggle protection.
			panel.hide()
	banner.text = "DEBUG RUN | No damage: %s | No expiry: %s" % [str(hooks.get("no_new_damage")).to_upper(), str(hooks.get("no_fatal_expiry")).to_upper()]
	if Time.get_ticks_msec() >= _inspect_at:
		_inspect_at = Time.get_ticks_msec() + 200
		if inspector.is_visible_in_tree():
			var scroll := inspector.scroll_vertical
			inspector.text = JSON.stringify(hooks.call("snapshot"), "  ")
			inspector.scroll_vertical = scroll


func _physics_process(_delta: float) -> void:
	_update_input_gate()


func _update_input_gate() -> void:
	if not is_instance_valid(arena) or not is_instance_valid(panel):
		return
	var player: Node3D = arena.get("player")
	var focus := get_viewport().gui_get_focus_owner()
	# Keyboard navigation inside an OptionButton/inspector also owns arrows;
	# the same gate covers both typing and navigating developer controls.
	var typing := focus != null and panel.is_ancestor_of(focus)
	var mouse := get_viewport().get_mouse_position()
	if not Input.is_action_pressed("shoot"):
		_consume_trigger = false
	player.set("debug_typing", typing)
	player.set("debug_pointer_blocked", typing or arm_cursor or _consume_trigger or Time.get_ticks_msec() < _cursor_block_until or (panel.visible and panel.get_global_rect().has_point(mouse)) or mouse.y < 36.0)


func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and is_instance_valid(panel):
		if not panel.visible or not panel.get_global_rect().has_point(event.position):
			get_viewport().gui_release_focus()
	if not arm_cursor or not event is InputEventMouseButton or not event.pressed or event.button_index != MOUSE_BUTTON_LEFT:
		return
	if panel.visible and panel.get_global_rect().has_point(event.position):
		return
	if event.position.y < 36:
		return
	var camera: Camera3D = arena.get("player").get_node("Camera3D")
	var ray := camera.project_ray_normal(event.position)
	var origin := camera.project_ray_origin(event.position)
	var plane := Plane(Vector3.UP, arena.get("player").global_position.y)
	var point: Variant = plane.intersects_ray(origin, ray)
	arm_cursor = false
	_consume_trigger = true
	_cursor_block_until = Time.get_ticks_msec() + 250
	get_viewport().set_input_as_handled()
	if point is Vector3:
		_command(&"spawn", {"file": _selected("enemy"), "count": int(fields.count.value), "point": point})


# ------------------------------------------------------------------------- UI
# The overlay is built from standard Godot Controls. This keeps it separate
# from product menus and makes adding developer commands a small local edit.
# Scroll containers and wrapping labels keep every command reachable at the
# project's 640x480 minimum. The top banner stays visible when collapsed.

func _build_ui() -> void:
	var canvas := CanvasLayer.new()
	canvas.layer = 100
	add_child(canvas)
	var top := HBoxContainer.new()
	top.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	top.offset_left = 6
	top.offset_right = -6
	canvas.add_child(top)
	banner = Label.new()
	banner.add_theme_font_size_override("font_size", 14)
	banner.add_theme_color_override("font_color", Color.YELLOW)
	banner.add_theme_color_override("font_outline_color", Color.BLACK)
	banner.add_theme_constant_override("outline_size", 6)
	banner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(banner)
	var toggle := Button.new()
	toggle.text = "Tools"
	toggle.focus_mode = Control.FOCUS_NONE
	toggle.pressed.connect(_toggle_panel)
	top.add_child(toggle)
	panel = PanelContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_RIGHT_WIDE)
	panel.offset_left = -378
	panel.offset_right = -6
	panel.offset_top = 38
	panel.offset_bottom = -8
	canvas.add_child(panel)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.035, 0.045, 0.055, 0.98)
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	panel.add_theme_stylebox_override("panel", style)
	var column := VBoxContainer.new()
	panel.add_child(column)
	var nav := HBoxContainer.new()
	column.add_child(nav)
	_button(nav, "Reset fixture", _apply_fixture)
	_button(nav, "Title", exit_fixture)
	_button(nav, "Pause", _command.bind(&"pause", null))
	status = Label.new()
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.add_theme_font_size_override("font_size", 13)
	column.add_child(status)
	var tabs := TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(tabs)
	var setup := _tab(tabs, "Fixture")
	_label(setup, "Apply fields with Reset. Seeds 0 = random. Every Reset starts with Godmode/spawning OFF.")
	# Use the same data and stable IDs as CharacterSelect. A fourth character
	# only needs its definition/catalog entry, not another hard-coded UI list.
	var character_labels: Array[String] = []
	var character_ids := CharacterCatalog.get_menu_order()
	for id in character_ids:
		character_labels.append(CharacterCatalog.get_definition(id).get_card_title().replace("\n", " / "))
	_choice(setup, "character", character_labels, character_ids)
	fields.character.select(maxi(0, character_ids.find(int(fixture.character))))
	_choice(setup, "mode", ["Endless", "Survive 5 Min"], [0, 1])
	_choice(setup, "area", ["Surface", "Sunken Cistern"], [0, 1])
	for key in ["upgrade", "loot", "spawn", "boss", "oasis", "area_seed"]:
		_number(setup, key, key + " seed", 0, 2147483647, fixture[key])
	_number(setup, "start", "Start clock (stops at event)", 0, 3600, 0)
	_label(setup, "Time controls: slow motion changes simulation speed. Clock jumps freeze physics and advance only live clocks; they stop for boss warnings, modals or results.")
	var speed := HSlider.new()
	speed.min_value = 0.1
	speed.max_value = 1.0
	speed.step = 0.1
	speed.value = 1.0
	speed.value_changed.connect(_set_speed)
	setup.add_child(speed)
	_button(setup, "Clock +10 s", jump_clock.bind(10.0))
	_button(setup, "Clock +60 s", jump_clock.bind(60.0))
	var combat := _tab(tabs, "Combat")
	_check(combat, "no_damage", "Godmode: no new damage", &"no_damage")
	_check(combat, "no_expiry", "Godmode: no fatal infection", &"no_expiry")
	_check(combat, "spawns", "Normal enemy spawning", &"spawns")
	_number(combat, "count", "Enemy count (1-12)", 1, 12, 1)
	# Populate only after the actual arena exists, so menu and command can
	# consult the SAME configured BossDefinition, including legacy assets.
	_choice(combat, "enemy", ["Loading enemy definitions..."], [""])
	_button(combat, "Spawn off-screen", _spawn_offscreen)
	_button(combat, "Spawn at next floor click", _arm_spawn)
	_label(combat, "Specialists (carrion_vulture.tres, burrowing_scorpion.tres): Inspect > specialists shows state, targetability and budget.")
	_button(combat, "Specialists: attack at next legal moment", _command.bind(&"specialist_attack", null))
	_number(combat, "stage", "Boss stage", 1, 100, 1)
	_button(combat, "Start boss event", _number_command.bind(&"boss", "stage"))
	_button(combat, "Relocate boss", _command.bind(&"relocate_boss", null))
	_button(combat, "Defeat boss", _command.bind(&"defeat_boss", null))
	_number(combat, "xp", "Grant XP", 1, 100000, 20)
	_button(combat, "Grant XP (normal offers)", _number_command.bind(&"xp", "xp"))
	_button(combat, "Gain next level", _command.bind(&"level", null))
	_choice(combat, "upgrade_id", ["Ready after reset"], [""])
	_button(combat, "Apply selected upgrade rank", _upgrade)
	var world := _tab(tabs, "World")
	_label(world, "Dune Sight reveals real discoveries. Probes remain visual-only developer samples.")
	_number(world, "insight", "Insight stage (0-3)", 0, 3, 0)
	_button(world, "Set Insight stage", _number_command.bind(&"insight", "insight"))
	_button(world, "Show / relocate Insight visibility probes", _command.bind(&"insight_probes", null))
	_button(world, "Visit memory cache (Insight 2)", _command.bind(&"insight_visit", &"memory_cache"))
	_button(world, "Visit echo shrine (Insight 3)", _command.bind(&"insight_visit", &"echo_shrine"))
	# The optional Thirsting Saint, through production paths only
	# (real site, real Summon/Leave modal, real BossDirector event and kill).
	_label(world, "Thirsting Saint (optional Insight boss, surface, Insight 3):")
	_button(world, "Visit mirrored oasis (opens the real Summon/Leave)", _command.bind(&"insight_visit", &"thirsting_saint"))
	_button(world, "Summon Saint (visit + real Summon click)", _command.bind(&"saint_summon", null))
	_button(world, "Saint: next legal attack = Mirror Lunge", _command.bind(&"saint_attack", &"saint_lunge"))
	_button(world, "Saint: next legal attack = Weeping Pools", _command.bind(&"saint_attack", &"saint_pools"))
	_button(world, "Defeat current boss (real kill, real reward)", _command.bind(&"defeat_boss", null))
	_button(world, "Lose Saint without a kill (no-reward test)", _command.bind(&"saint_despawn", null))
	_button(world, "Reset encounter (fresh seeded fixture run)", _apply_fixture)
	# The Forgotten Shelter (surface, no Insight needed), production paths only.
	_label(world, "Forgotten Shelter (surface, once per run; identity decides the card):")
	_button(world, "Reveal shelter now (real placement and blockers)", _command.bind(&"shelter_reveal", null))
	_button(world, "Visit shelter (opens the real card)", _command.bind(&"shelter_visit", null))
	_number(world, "cures", "Carried cures", 0, 1, 0)
	_button(world, "Set carried cures", _number_command.bind(&"cures", "cures"))
	for source in [&"normal", &"boss", &"rescue"]:
		_button(world, "Drop " + String(source) + " cure", _command.bind(&"drop", source))
	_button(world, "Simulate infection hit", _command.bind(&"infect", null))
	_button(world, "Clear infection (real cure)", _command.bind(&"heal", null))
	_button(world, "Clear current hit immunity", _command.bind(&"immunity", null))
	_number(world, "episode", "Completed infection episodes", 0, 10000, 0)
	_button(world, "Set episode counter", _number_command.bind(&"episode", "episode"))
	_number(world, "remaining", "Infection seconds remaining", 0.05, 30, 5, 0.05)
	_button(world, "Set infection countdown", _number_command.bind(&"remaining", "remaining"))
	_button(world, "Spawn oasis", _command.bind(&"oasis", null))
	_button(world, "Visit oasis / open real rewards", _command.bind(&"oasis_reward", null))
	_button(world, "Movement blessing", _command.bind(&"blessing", 0))
	_button(world, "Attack rate blessing", _command.bind(&"blessing", 1))
	_button(world, "Defeat current challenge wave", _command.bind(&"challenge_wave", null))
	for entry in [["Discover quicksand", &"discover"], ["Open portal", &"open"], ["Travel now (skip cooldown)", &"travel"], ["Fail next area load", &"fail_load"]]:
		_button(world, entry[0], _command.bind(entry[1], null))
	var details := _tab(tabs, "Inspect")
	_label(details, "Live model snapshots (5 Hz). No values here are editable.")
	inspector = TextEdit.new()
	inspector.editable = false
	inspector.custom_minimum_size = Vector2(0, 850)
	inspector.add_theme_font_size_override("font_size", 12)
	details.add_child(inspector)


func _tab(tabs: TabContainer, title: String) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.name = title
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tabs.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(box)
	return box


func _button(box: Container, title: String, action: Callable) -> void:
	var button := Button.new()
	button.text = title
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(action)
	box.add_child(button)


func _label(box: Container, text: String) -> void:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", 13)
	box.add_child(label)


func _number(box: Container, key: String, title: String, minimum: float, maximum: float, initial: float, step: float = 1.0) -> void:
	_label(box, title)
	var spin := SpinBox.new()
	spin.min_value = minimum
	spin.max_value = maximum
	spin.step = step
	spin.value = initial
	fields[key] = spin
	box.add_child(spin)


func _choice(box: Container, key: String, labels: Array, values: Array) -> void:
	var option := OptionButton.new()
	for index in range(labels.size()):
		option.add_item(str(labels[index]))
		option.set_item_metadata(index, values[index])
	fields[key] = option
	box.add_child(option)


func _check(box: Container, key: String, title: String, command: StringName) -> void:
	var check := CheckButton.new()
	check.text = title
	check.focus_mode = Control.FOCUS_NONE
	check.toggled.connect(_toggle_command.bind(command))
	fields[key] = check
	box.add_child(check)


func _toggle_command(value: bool, command: StringName) -> void:
	_command(command, value)


func _selected(key: String) -> Variant:
	var option: OptionButton = fields[key]
	return option.get_item_metadata(option.selected)


func _number_command(command: StringName, key: String) -> void:
	_command(command, fields[key].value)


func _apply_fixture() -> void:
	for key in ["character", "mode", "area"]:
		fixture[key] = _selected(key)
	for key in ["upgrade", "loot", "spawn", "boss", "oasis", "area_seed", "start"]:
		fixture[key] = fields[key].value
	reset_fixture.call_deferred()


func _toggle_panel() -> void:
	arm_cursor = false
	panel.visible = not panel.visible
	get_viewport().gui_release_focus()


func _set_speed(value: float) -> void:
	Engine.time_scale = clampf(value, 0.1, 1.0)


func _spawn_offscreen() -> void:
	_command(&"spawn", {"file": _selected("enemy"), "count": int(fields.count.value)})


func _arm_spawn() -> void:
	if String(_selected("enemy")).is_empty():
		status.text = "No ordinary enemy definition is available."
		return
	arm_cursor = true
	panel.hide()
	get_viewport().gui_release_focus()
	status.text = "Click the floor to place enemies. Tools reopens the panel."


func _refresh_enemies() -> void:
	# Reset rescans the directory and preserves the selected filename when
	# it is still eligible. Non-enemy resources and explicitly marked bosses
	# stay out of this ordinary-spawn list, irrespective of their filenames.
	var option: OptionButton = fields.enemy
	var previous := String(option.get_item_metadata(option.selected)) if option.selected >= 0 else ""
	option.clear()
	var files := DirAccess.get_files_at("res://data/enemies")
	files.sort()
	var boss: BossDefinition = arena.get("bosses").get("boss_definition")
	var configured: EnemyDefinition = boss.enemy if boss != null else null
	for file in files:
		if not file.ends_with(".tres"):
			continue
		var resource: Resource = load("res://data/enemies/" + file)
		if not resource is EnemyDefinition:
			continue
		var definition := resource as EnemyDefinition
		if definition.is_boss_definition(configured):
			continue
		option.add_item(file)
		option.set_item_metadata(option.item_count - 1, file)
		if file == previous:
			option.select(option.item_count - 1)
	option.disabled = option.item_count == 0
	if option.disabled:
		option.add_item("No ordinary enemies available")
		option.set_item_metadata(0, "")


func _upgrade() -> void:
	_command(&"upgrade", _selected("upgrade_id"))


func _refresh_upgrades() -> void:
	if not is_instance_valid(arena):
		return
	var option: OptionButton = fields.upgrade_id
	option.clear()
	var upgrades: RefCounted = arena.get("player").get("upgrades")
	for definition in upgrades.get("pool"):
		option.add_item("%s [%s]" % [definition.display_name, upgrades.call("check_rank_up", definition.id)])
		option.set_item_metadata(option.item_count - 1, definition.id)
