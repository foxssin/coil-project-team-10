extends SceneTree

# Regression and optional rendered captures for surface-only discoveries,
# live world glyphs and ground-water transparency ordering.
const Paths := preload("res://tests/support/test_paths.gd")
var checks := 0
var failures := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL: ", message)

func frames(count: int = 5) -> void:
	for index in range(count):
		await process_frame

func _initialize() -> void:
	run.call_deferred()

func capture(name: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await frames()
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(Paths.output_file("cistern_presentation", name))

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
	var arena: Node = load("res://scenes/run/arena.tscn").instantiate()
	arena.set("debug_fixture", true)
	arena.set("area_seed", 31)
	arena.set("travel_fade_seconds", 0.0)
	change_scene_to_node(arena)
	await frames(8)
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	arena.debug_hooks.execute(&"no_damage", true)
	arena.run_state.insight.set_rank(3)
	var field: Node = arena.discovery.field
	field.ensure_sites()
	await frames()
	for id in [&"memory_cache", &"traces"]:
		check(field.get_definition(id).allows(&"surface"), "%s allows surface" % id)
		check(not field.get_definition(id).allows(&"cistern"), "%s rejects cistern" % id)
		check(field.sites.has(id), "%s has surface visual" % id)
	var cache: Node3D = field.sites[&"memory_cache"]
	var original_point: Vector3 = cache.global_position
	arena.player.global_position = original_point + Vector3(0, 0, 1.2)
	await frames()
	field.advance()
	var prompt: Sprite3D = cache.get_node("InteractionPrompt")
	var label: Label3D = cache.get_node("Hint")
	check(prompt.visible, "unblocked nearby cache shows a glyph")
	check(not label.text.contains("[Cross]") and not label.text.contains("[E]"), "world label has no textual button placeholder")
	var bar: Node = prompt.get_node("PromptViewport/PromptBar")
	var glyph: Control = bar.get_glyphs()[0]
	glyph.configure(&"interact", 1)
	input.set_prompt_family(&"playstation")
	await frames()
	check(glyph.get_symbol() == "cross", "PlayStation interact is the actual Cross glyph")
	await capture("cache-playstation.png")
	input.set_prompt_family(&"xbox")
	await frames()
	check(glyph.get_label_text() == "A", "family switch updates the world glyph")
	locale.set_locale_now("de")
	await frames()
	check(bar.get_verb_labels()[0] != "Examine", "world verb follows live locale")
	field.block_hint = "Finish the boss first"
	field.advance()
	check(not prompt.visible and label.text.contains("\n"), "boss blocker replaces interaction glyph")
	field.block_hint = ""
	locale.set_locale_now("en")
	glyph = bar.get_glyphs()[0]
	glyph.configure(&"interact")
	input._on_keyboard_mouse_activity()
	field.advance()
	check(prompt.visible and glyph.prompt.device == "keyboard", "keyboard activity restores the live key glyph")
	var remembered: Dictionary = field.placements[&"surface"].duplicate()
	# Exercise the real transition path and its field teardown.
	arena.debug_hooks.execute(&"discover")
	arena.debug_hooks.execute(&"open")
	arena.debug_hooks.execute(&"travel")
	await frames(24)
	check(arena.areas.get_current_id() == &"cistern", "real travel enters cistern")
	field.ensure_sites()
	await frames()
	check(not field.sites.has(&"memory_cache") and not field.sites.has(&"traces"), "cistern has neither cache nor footprints")
	check(field.get_point(&"memory_cache") == null and field.get_point(&"traces") == null, "absent sites cannot be queried or interacted with")
	check(field.placements[&"surface"] == remembered, "travel preserves surface placements")
	var definition: Resource = arena.areas.get_definition(&"cistern")
	var visual: Node = arena.areas.instantiate_visual(definition)
	root.add_child(visual)
	for material: StandardMaterial3D in visual._water_materials:
		check(material.render_priority == -10 and not material.no_depth_test, "ground water draws before transparent actors with depth testing")
	visual.queue_free()
	var center: Vector2 = arena.areas.get_bounds().get_center()
	arena.player.global_position = Vector3(center.x, definition.floor_y, center.y + 2.0)
	arena.run_state.immunity_remaining = 0.0
	arena.player.set_status_visuals(false, 0, false, 0.0)
	await frames(12)
	check(arena.player.body_sprite != null, "Gunslinger uses the real sprite")
	await capture("gunslinger-cistern-water.png")
	field.set_area_context(&"surface", Rect2())
	field.ensure_sites()
	check(field.sites.has(&"memory_cache") and field.get_point(&"memory_cache") == original_point, "return rebuilds the same unclaimed surface cache")
	change_scene_to_file("res://scenes/ui/menus/title_screen.tscn")
	await frames(10)
	progress.end_debug_lease()
	locale.end_debug_lease()
	input.end_debug_lease()
	audio.debug_persistence_leases -= 1
	audio.stop_all_sfx()
	audio.stop_music(0.0)
	print("CISTERN PRESENTATION checks=", checks, " failures=", failures)
	quit(1 if failures else 0)
