extends SceneTree

# ---------------------------------------------------------------------------
# Screenshot captures of the meta-progression UI. Not a pass/fail suite: a
# human reviews the images. Versioned test tool, never exported.
#
#   progress-achievements-<locale>[-640]  earned, in-progress and
#                                         prerequisite-gated achievements
#   progress-content-<locale>[-640]       default access, a locked rule and
#                                         an unlocked rule (TEST catalog)
#   character-select-locked-<locale>      a locked (test-only) character card
#   pause-progress-<locale>               Progress nested over a paused run
#   result-notice                         the non-focus achievement notice
# Locales: en, de, pl and the developer pseudo locale (en_XA).
#
# Everything runs under a GameProgress lease with a temporary in-memory
# profile and a TEST catalog that locks the Desert Reaper behind Dune
# Survivor. The shipped game keeps every character available.
#
# Run with a rendering device (not --headless), from the project root:
#   <godot_console.exe> --path . --audio-driver Dummy \
#       --script res://tests/visual/progression_visual.gd [-- --out=<folder>]
# Default output: tests/output/progression/ (git-ignored).
# ---------------------------------------------------------------------------

const TestPaths := preload("res://tests/support/test_paths.gd")
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const CHARACTER_SELECT_SCENE := "res://scenes/ui/menus/character_select.tscn"
const ARENA_SCENE := "res://scenes/run/arena.tscn"
const CATALOG_PATH := "res://data/progression/progression_catalog.tres"

var captures := 0


func _initialize() -> void:
	run.call_deferred()


func settle() -> void:
	for index in range(8):
		await process_frame
	await RenderingServer.frame_post_draw


func capture(label: String) -> void:
	await settle()
	root.get_texture().get_image().save_png(TestPaths.output_file("progression", label + ".png"))
	captures += 1


func set_window(size: Vector2i) -> void:
	DisplayServer.window_set_size(size)
	root.size = size


func _test_catalog() -> ProgressionCatalog:
	var shipped := load(CATALOG_PATH) as ProgressionCatalog
	var catalog := ProgressionCatalog.new()
	catalog.achievements = shipped.achievements.duplicate()
	catalog.starting_maps = shipped.starting_maps.duplicate()
	var rules: Array[UnlockDefinition] = []
	for rule in shipped.unlocks:
		if rule.target_id != &"desert_reaper":
			rules.append(rule)
	var reaper := UnlockDefinition.new()
	reaper.id = &"character.desert_reaper"
	reaper.target_kind = UnlockDefinition.TargetKind.CHARACTER
	reaper.target_id = &"desert_reaper"
	reaper.default_available = false
	reaper.required_achievements.append(&"survival_victory")
	rules.append(reaper)
	catalog.unlocks = rules
	return catalog


func run() -> void:
	var gi := root.get_node("GameInput")
	var gl := root.get_node("GameLocale")
	var ga := root.get_node("GameAudio")
	var gp := root.get_node("GameProgress")
	var session := root.get_node("RunSession")
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease({"catalog": _test_catalog(), "notifications": true})
	gi.reset_settings()
	gi._on_pad_activity(4)
	gi.set_prompt_family(&"xbox")
	gl.enable_pseudo_locale()
	# Seed a believable profile through real run facts (no file is written).
	# Notices stay off while seeding so they do not cover the menu captures.
	gp.notifications_enabled = false
	var first: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"endless", "starting_map_id": &"desert_dunes",
		"eligible": true})
	first.record_milestone(ProgressMetrics.MILESTONE_CISTERN_TRIAL)
	first.finish({"victory": false, "elapsed": 412.0, "kills": 380, "bosses_defeated": 1})
	var second: ProgressRun = gp.begin_run({"character_id": &"scattergunner", "mode": &"endless", "eligible": true})
	second.finish({"victory": false, "elapsed": 95.0, "kills": 61})
	set_window(Vector2i(1280, 720))
	for locale in ["en", "de", "pl", "en_XA"]:
		gl.set_locale_now(locale)
		paused = false
		change_scene_to_file(TITLE_SCENE)
		await settle()
		var title: Node = current_scene
		title._open_progress()
		await capture("progress-achievements-" + locale)
		title.progress_screen._select_tab(1)
		await capture("progress-content-" + locale)
		set_window(Vector2i(640, 480))
		await capture("progress-content-%s-640" % locale)
		title.progress_screen._select_tab(0)
		await capture("progress-achievements-%s-640" % locale)
		set_window(Vector2i(1280, 720))
		title.progress_screen.close()
		session.selected_mode = 0
		session.selected_character = 1
		change_scene_to_file(CHARACTER_SELECT_SCENE)
		await capture("character-select-locked-" + locale)
		session.selected_character = 0
		change_scene_to_file(ARENA_SCENE)
		await settle()
		var arena: Node = current_scene
		arena.director.spawning_enabled = false
		arena.toggle_pause()
		arena.pause_menu._open_progress()
		await capture("pause-progress-" + locale)
		set_window(Vector2i(640, 480))
		await capture("pause-progress-%s-640" % locale)
		set_window(Vector2i(1280, 720))
	gl.set_locale_now("en")
	# The non-focus notice over a real result screen (Dune Survivor).
	paused = false
	session.selected_mode = 1
	session.selected_character = 0
	change_scene_to_file(ARENA_SCENE)
	await settle()
	var survival: Node = current_scene
	survival.director.spawning_enabled = false
	gp.notifications_enabled = true
	var winner: ProgressRun = gp.begin_run({"character_id": &"gunslinger", "mode": &"survival", "eligible": true})
	winner.finish({"victory": true, "survival_requirement_met": true, "elapsed": 300.0, "kills": 120, "bosses_defeated": 1})
	survival.finish_run(false)
	await capture("result-notice")
	paused = false
	session.selected_mode = 0
	change_scene_to_file(TITLE_SCENE)
	await settle()
	gl.disable_pseudo_locale()
	gp.end_debug_lease()
	gl.end_debug_lease()
	gi.end_debug_lease()
	ga.debug_persistence_leases -= 1
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3).timeout
	print("PROGRESSION VISUAL captures=%d" % captures)
	quit()
