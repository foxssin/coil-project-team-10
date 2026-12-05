extends SceneTree

# ---------------------------------------------------------------------------
# Screenshot captures of the HUD notification layout over a real Timed
# Survival arena. Not a pass/fail suite: a human reviews the images (the
# geometry assertions live in tests/regression/hud_layout.gd). Versioned
# test tool, never exported.
#
#   obelisk-<locale>-<size>     the reported case: the Desert Reaper's panel
#                               (Sand Step glyph, obelisk objective + bar) and
#                               the long "A Cursed Obelisk rises..." toast
#   secured-<locale>-<size>     the reported case: an infected Gunslinger's
#                               grown panel, the finale toast and the SECURED
#                               panel with live interact/dash glyphs
#   stack-<locale>-<size>       boss bar + relocation banner + ring banner +
#                               a multiline chest toast + an achievement
#                               notice, all visible at once
#   secured-pad-<locale>-1280x720  the SECURED panel with PlayStation glyphs
# Locales: en, de, pl. Sizes: 1280x720, 1920x1080 and 640x480 windows
# (canvas_items stretch: the HUD keeps its logical 1280-wide layout).
#
# The arena only provides the world and the real side-panel data
# (Arena.refresh_hud); the tree is paused before the HUD is dressed, so no
# gameplay state changes and the run never overwrites the dressed widgets.
# All four persistence leases are taken; nothing is written to user://.
#
# Run with a rendering device (not --headless), from the project root:
#   <godot_console.exe> --path . --audio-driver Dummy \
#       --script res://tests/visual/hud_layout_visual.gd [-- --out=<folder>]
# Default output: tests/output/hud_layout/ (git-ignored).
# ---------------------------------------------------------------------------

const TestPaths := preload("res://tests/support/test_paths.gd")
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const MODE_SURVIVAL := 1
const GUNSLINGER := 0
const REAPER := 1
const PAD := 4
const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(640, 480)]
const BOSS_NAME := "THE DUNE ABOMINATION"

var captures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var session: Node


func _initialize() -> void:
	run.call_deferred()


func settle() -> void:
	for index in range(8):
		await process_frame
	await RenderingServer.frame_post_draw


func capture(label: String) -> void:
	await settle()
	root.get_texture().get_image().save_png(TestPaths.output_file("hud_layout", label + ".png"))
	captures += 1


func set_window(size: Vector2i) -> void:
	DisplayServer.window_set_size(size)
	root.size = size


func new_arena(character: int) -> Node:
	paused = false
	session.selected_mode = MODE_SURVIVAL
	session.selected_character = character
	var arena: Node = (load(ARENA_SCENE) as PackedScene).instantiate()
	arena.set("travel_fade_seconds", 0.0)
	for property in ["upgrade_seed", "loot_seed", "spawn_seed", "boss_seed", "oasis_seed", "area_seed"]:
		arena.set(property, 4242)
	change_scene_to_node(arena)
	await settle()
	arena.director.spawning_enabled = false
	root.gui_release_focus()
	# Freeze the run: the HUD is dressed by hand below.
	paused = true
	arena.refresh_hud()
	return arena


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
	gi.reset_settings()
	gi._on_keyboard_mouse_activity()
	for size: Vector2i in SIZES:
		set_window(size)
		var suffix := "%dx%d" % [size.x, size.y]
		for locale in ["en", "de", "pl"]:
			gl.set_locale_now(locale)
			await _obelisk(locale, suffix)
			await _secured(locale, suffix, false)
			await _stack(locale, suffix)
	set_window(Vector2i(1280, 720))
	gi._on_pad_activity(PAD)
	gi.set_prompt_family(&"playstation")
	for locale in ["en", "de", "pl"]:
		gl.set_locale_now(locale)
		await _secured(locale, "1280x720", true)
	gi.set_prompt_family(&"auto")
	gi._on_keyboard_mouse_activity()
	gl.set_locale_now("en")
	gp.banner.clear()
	paused = false
	change_scene_to_file(TITLE_SCENE)
	await settle()
	session.selected_character = saved_character
	session.selected_mode = saved_mode
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases -= 1
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	print("HUD LAYOUT VISUAL captures=%d" % captures)
	quit()


func _obelisk(locale: String, suffix: String) -> void:
	var arena: Node = await new_arena(REAPER)
	var hud: Control = arena.hud
	hud.update_run(true, 163.0, 0, 2, 300.0, true)
	hud.update_boss({"phase": 0, "next_in": 137.0}, true, 163.0, 300.0)
	hud.update_timed_event(null, [LocText.msg("Cursed Obelisk: hold the circle {seconds} / {total} s",
		{"seconds": "11.9", "total": 12})], 0.99)
	hud.show_toast(LocText.msg("A Cursed Obelisk rises. Hold its circle for {seconds} s to summon its guardians.",
		{"seconds": 12}))
	await capture("obelisk-%s-%s" % [locale, suffix])


func _secured(locale: String, suffix: String, pad: bool) -> void:
	var arena: Node = await new_arena(GUNSLINGER)
	var hud: Control = arena.hud
	hud.update_run(true, 303.0, 1, 4, 300.0, true)
	hud.update_level(2, 20, 30)
	hud.update_build(1, 5, false)
	hud.update_condition(true, 26.4, 30.0, 0.0, 0, 0, 1, 303.0)
	hud.update_boss({"phase": 0, "secured": true}, true, 303.0, 300.0)
	hud.update_reward_chests(1)
	hud.update_secured({"visible": true, "chest": 2, "hold": 0.35})
	hud.show_toast(LocText.msg("{boss} has fallen! Victory secured. A reward chest appeared.",
		{"boss": LocText.msg(BOSS_NAME)}))
	await capture("%s-%s-%s" % ["secured-pad" if pad else "secured", locale, suffix])


func _stack(locale: String, suffix: String) -> void:
	var arena: Node = await new_arena(REAPER)
	var hud: Control = arena.hud
	hud.update_condition(true, 12.5, 24.0, 0.8, 1, 0, 2, 200.0)
	hud.update_blessing("Swift Sands: +10% walk speed (23s)", 0.5)
	hud.update_reward_chests(2)
	hud.update_boss({"phase": 1, "name": BOSS_NAME, "relocation": true, "warning_remaining": 2.5,
		"health_fraction": 0.6, "phase_text": "CHARGE INCOMING", "stage": 2}, true, 200.0, 300.0)
	hud.update_timed_event(LocText.msg("RUNNER RING  {seconds}s\nBreak through the circle!", {"seconds": "1.4"}),
		[LocText.msg("Runner ring: break through and keep moving!")], -1.0)
	hud.show_toast([LocText.msg("The guardians fell! A reward chest appeared."),
		LocText.msg("Cure pouch full ({cures}/{capacity}) - the Cure was left on the ground", {"cures": 2, "capacity": 2}),
		LocText.msg("More rewards remain in this chest. Open it again.")])
	gp.banner.clear()
	gp.banner.announce(&"hud_layout_visual", "Dune Survivor")
	await capture("stack-%s-%s" % [locale, suffix])
	gp.banner.clear()
