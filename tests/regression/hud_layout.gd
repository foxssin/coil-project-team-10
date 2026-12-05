extends SceneTree

# ---------------------------------------------------------------------------
# HUD notification layout regression (headless, the real RunHUD scene in a
# sized host Control, all four persistence leases; the real input, locale,
# audio and progress files are compared by SHA-256 before and after).
#
#   reservation  toast, boss/event banners and the boss bar never intersect
#                the MEASURED side panel, for a minimal and a fully grown
#                panel (abilities + dash glyph, infection, objectives,
#                blessing, oasis, chests, build) in English, German, Polish
#                and the pseudo locale, at 1280x720, 1920x1080 and 1280x960
#                (the logical size of a 640x480 window)
#   readability  every line of every region is visible (no clipped lines),
#                regions stay on screen and within the former 1040 px box,
#                a short message stays centred on the screen, a long English
#                line slides beside the panel instead of wrapping
#   stacking     boss bar, boss banner, event banner and a long multiline
#                toast shown together never overlap and keep their order;
#                realistic combinations end above the screen centre (the
#                player) and inside the gameplay budget
#   dynamics     a host resize, a growing side panel, a language switch
#                while paused and a prompt-family switch re-flow the visible
#                regions through the HUD's own signals (no manual refresh);
#                the toast keeps its tween (no timer restart), stays frozen
#                while paused and fades/hides afterwards
#   notice       the GameProgress achievement notice is reserved while shown
#                and no region intersects it
#   allocator    synthetic reserved rects: a fixed-size panel keeps its full
#                width and moves to the nearest free row (boss bar below the
#                notice, SECURED panel above a rect), gaps on all four sides,
#                split rows, touching edges only when no gap is possible
#   fixed panels the reviewed stack-pl-1280x720 overlap: the 560 px boss bar,
#                the notice and a grown side panel at once (plus the visual
#                fixture's full stack and the SECURED finale with the hint
#                row) at every size in EN/DE/PL: real rects, pairwise apart,
#                on screen, gaps kept, panels at full size, text visible; a
#                resize round trip re-flows to the same rects; the boss bar
#                returns to its top row once the notice is gone
#   secured      the SECURED panel keeps its bottom-centre place, stays clear
#                of the side panel, the controls hint and the top stack, its
#                prompt lines (live interact/dash glyphs, keyboard and pad)
#                fit inside it in EN/DE/PL
#   result       hide_event_widgets() leaves no notification region
#
# Run (from the project root, after a fresh import):
#   <godot_console.exe> --headless --path . --audio-driver Dummy \
#       --script res://tests/regression/hud_layout.gd
# Prints "HUD LAYOUT checks=N failures=M"; exits 1 on failure.
# ---------------------------------------------------------------------------

const HUD_SCENE := "res://scenes/ui/hud/run_hud.tscn"
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const PERSISTED := ["user://input_settings.cfg", "user://locale_settings.cfg", "user://audio_settings.cfg",
	"user://profiles/local/profile.json"]
const PAD := 4
const SIZES := [Vector2(1280, 720), Vector2(1920, 1080), Vector2(1280, 960)]
const BOSS_NAME := "THE DUNE ABOMINATION"
const OBELISK_TOAST := "A Cursed Obelisk rises. Hold its circle for {seconds} s to summon its guardians."
const FINALE_TOAST := "{boss} has fallen! Victory secured. A reward chest appeared."
const SHELTER_TOAST := "A forgotten shelter stands half-buried nearby. Approach and press {input:interact}."
const RING_BANNER := "RUNNER RING  {seconds}s\nBreak through the circle!"

var checks := 0
var failures := 0
var gi: Node
var gl: Node
var ga: Node
var gp: Node
var locales: Array[String] = ["en", "de", "pl"]
var host: Control
var hud: Control


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL: ", label)


func frames(count: int = 3) -> void:
	for index in range(count):
		await process_frame


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	gi = root.get_node("GameInput")
	gl = root.get_node("GameLocale")
	ga = root.get_node("GameAudio")
	gp = root.get_node("GameProgress")
	var stamps := _file_stamps()
	gi.begin_debug_lease()
	gl.begin_debug_lease()
	ga.debug_persistence_leases += 1
	gp.begin_debug_lease()
	gi.reset_settings()
	gi._on_keyboard_mouse_activity()
	gl.set_locale_now("en")
	if bool(gl.enable_pseudo_locale()):
		locales.append("en_XA")
	await _build_fixture()

	await _test_reservation_matrix()
	await _test_stacking_and_gameplay()
	await _test_dynamic_relayout()
	await _test_toast_timer_and_pause()
	await _test_achievement_notice()
	await _test_allocation_rules()
	await _test_notice_beside_fixed_panels()
	await _test_secured_panel()
	await _test_result_hides_everything()

	paused = false
	gp.banner.clear()
	change_scene_to_file(TITLE_SCENE)
	await frames(6)
	gl.disable_pseudo_locale()
	gi.reset_settings()
	gl.set_locale_now("en")
	gp.end_debug_lease()
	ga.debug_persistence_leases = maxi(0, int(ga.debug_persistence_leases) - 1)
	gl.end_debug_lease()
	gi.end_debug_lease()
	var after := _file_stamps()
	for path: String in PERSISTED:
		check(String(after[path]) == String(stamps[path]), "real user file unchanged byte-for-byte: %s" % path)
	ga.stop_all_sfx()
	ga.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	print("HUD LAYOUT checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)


func _file_stamps() -> Dictionary:
	var result := {}
	for path: String in PERSISTED:
		if not FileAccess.file_exists(path):
			result[path] = "absent"
			continue
		var context := HashingContext.new()
		context.start(HashingContext.HASH_SHA256)
		context.update(FileAccess.get_file_as_bytes(path))
		result[path] = context.finish().hex_encode()
	return result


# ------------------------------------------------------------------ fixture --

func _build_fixture() -> void:
	# The real HUD scene, full-rect inside a host Control whose size stands
	# for the HUD's logical screen size (independent of the headless window).
	paused = false
	var scene := Node.new()
	scene.name = "HudLayoutFixture"
	var layer := CanvasLayer.new()
	layer.name = "GameUI"
	scene.add_child(layer)
	host = Control.new()
	host.name = "Host"
	host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	host.size = Vector2(1280, 720)
	layer.add_child(host)
	hud = (load(HUD_SCENE) as PackedScene).instantiate() as Control
	host.add_child(hud)
	change_scene_to_node(scene)
	await frames(4)
	check(hud.size.is_equal_approx(Vector2(1280, 720)), "the HUD fills the 1280x720 host (%s)" % hud.size)


func set_host_size(value: Vector2) -> void:
	host.size = value
	await frames(4)


func set_locale(locale: String) -> void:
	gl.set_locale_now(locale)
	await frames(2)


func minimal_panel() -> void:
	# Gunslinger at the start of a Timed Survival run: the smallest panel.
	hud.update_run(true, 10.0, 0, 1, 300.0, true)
	hud.update_level(1, 0, 20)
	hud.update_build(0, 5, false)
	hud.update_character("Gunslinger", "Pistol")
	hud.update_condition(false, 0.0, 0.0, 0.0, 0, 0, 1, 10.0)
	hud.update_abilities("", -1.0, {})
	hud.update_boss({"phase": 0, "next_in": 290.0}, true, 10.0, 300.0)
	hud.update_timed_event(null, [], -1.0)
	hud.update_oasis(false, 0.0, 0.0, false, false, 0.0, 0, 1)
	hud.update_blessing("", 0.0)
	hud.update_reward_chests(0)


func full_panel() -> void:
	# Every side-panel line at once: a wide and very tall panel.
	hud.update_run(true, 150.0, 214, 4, 300.0, true)
	hud.update_level(9, 37, 120)
	hud.update_build(4, 5, false)
	hud.update_character("Desert Reaper", "Scythe", "Human", 2)
	hud.update_condition(true, 21.3, 27.0, 1.2, 1, 0, 2, 150.0)
	hud.update_abilities("Whirlwind: every 3rd swing\nSoul Harvest: 5 / 6", 0.6,
		LocText.msg("Sand Step {input:dash}: READY"))
	hud.update_boss({"phase": 0, "next_in": 150.0}, true, 150.0, 300.0)
	hud.update_timed_event(null, [LocText.msg("Cursed Obelisk {distance}m: stand in its circle for {total} s (optional)",
		{"distance": 23, "total": 12})], 0.4)
	hud.update_oasis(true, 18.0, 0.0, false, true, 40.0, 0, 2)
	hud.update_blessing("Swift Sands: +10% walk speed (23s)", 0.5)
	hud.update_reward_chests(2)


func clear_notifications() -> void:
	hud.update_boss({"phase": 0, "next_in": 150.0}, true, 150.0, 300.0)
	hud.update_timed_event(null, [], -1.0)
	if hud.toast_tween != null and hud.toast_tween.is_valid():
		hud.toast_tween.kill()
	hud.toast_label.visible = false
	hud.update_secured({})


func show_relocation_banner() -> void:
	# Boss bar AND arrival banner at once (a relocation warning).
	hud.update_boss({"phase": 1, "name": BOSS_NAME, "relocation": true, "warning_remaining": 2.5,
		"health_fraction": 0.6, "phase_text": "CHARGE INCOMING", "stage": 2}, true, 200.0, 300.0)


func panel_rect() -> Rect2:
	return (hud.side_panel as Control).get_global_rect()


# ----------------------------------------------------------------- checks --

func layout_ok(context: String) -> Dictionary:
	# Shared geometry rules for every visible notification region.
	var regions: Dictionary = hud.get_notification_regions()
	var bounds := Rect2(Vector2.ZERO, hud.size).grow(0.5)
	var reserved: Array[Rect2] = hud.get_reserved_hud_rects()
	var panel := panel_rect()
	check(reserved.size() >= 1 and reserved[0].is_equal_approx(panel), "%s: the measured side panel is reserved" % context)
	var keys := regions.keys()
	for key: String in keys:
		var rect: Rect2 = regions[key]
		check(bounds.encloses(rect), "%s: %s stays on screen %s" % [context, key, rect])
		check(not rect.intersects(panel), "%s: %s clear of the side panel %s / %s" % [context, key, rect, panel])
		for obstacle: Rect2 in reserved:
			check(not rect.intersects(obstacle), "%s: %s clear of reserved HUD space %s" % [context, key, obstacle])
		if key != "secured_panel" and key != "boss_panel":
			check(rect.size.x <= hud.NOTIFICATION_MAX_WIDTH + 0.5, "%s: %s within the former 1040 px box" % [context, key])
		var node := _region_node(key)
		if node is Label:
			var label := node as Label
			check(label.get_visible_line_count() >= label.get_line_count(),
				"%s: every line of %s is visible (%d/%d)" % [context, key, label.get_visible_line_count(), label.get_line_count()])
			check(label.size.y + 0.5 >= label.get_combined_minimum_size().y, "%s: %s is as tall as its text" % [context, key])
	for i in range(keys.size()):
		for j in range(i + 1, keys.size()):
			var a: Rect2 = regions[keys[i]]
			var b: Rect2 = regions[keys[j]]
			check(not a.intersects(b), "%s: %s and %s never overlap (%s / %s)" % [context, keys[i], keys[j], a, b])
	var order := ["boss_panel", "boss_banner", "event_banner", "toast"]
	var last_bottom := -1.0
	for key: String in order:
		if regions.has(key):
			var rect: Rect2 = regions[key]
			check(rect.position.y >= last_bottom, "%s: %s stays below the regions above it" % [context, key])
			last_bottom = rect.end.y
	return regions


func _region_node(key: String) -> Control:
	match key:
		"boss_panel":
			return hud.boss_panel
		"boss_banner":
			return hud.boss_banner
		"event_banner":
			return hud.event_banner
		"toast":
			return hud.toast_label
		"secured_panel":
			return hud.secured_panel
	return null


func centred_spot_is_free(rect: Rect2) -> bool:
	# Would the same rect, centred on the screen, keep NOTIFICATION_GAP from
	# every reserved rect (on all four sides, like the layout)? Then the
	# layout must centre it.
	var centred := Rect2(hud.size.x * 0.5 - rect.size.x * 0.5, rect.position.y, rect.size.x, rect.size.y)
	var reserved: Array[Rect2] = hud.get_reserved_hud_rects()
	for obstacle: Rect2 in reserved:
		if centred.grow(float(hud.NOTIFICATION_GAP)).intersects(obstacle):
			return false
	return true


func centred_or_beside(context: String, key: String, rect: Rect2) -> void:
	# Centred over the player when that spot is free; otherwise it slid just
	# beside the reserved space (left edge = panel edge + gap) or wrapped.
	if centred_spot_is_free(rect):
		check(absf(rect.get_center().x - hud.size.x * 0.5) <= 1.0, "%s: %s stays centred (%s)" % [context, key, rect])
	else:
		var beside := panel_rect().end.x + float(hud.NOTIFICATION_GAP)
		check(rect.position.x >= beside - 0.5, "%s: %s slid beside the reserved space (%s)" % [context, key, rect])


func stack_bottom(regions: Dictionary) -> float:
	var bottom := 0.0
	for key: String in ["boss_panel", "boss_banner", "event_banner", "toast"]:
		if regions.has(key):
			var rect: Rect2 = regions[key]
			bottom = maxf(bottom, rect.end.y)
	return bottom


# ------------------------------------------------------------------ tests --

func _test_reservation_matrix() -> void:
	for size: Vector2 in SIZES:
		await set_host_size(size)
		for locale in locales:
			await set_locale(locale)
			for panel_kind in ["minimal", "full"]:
				clear_notifications()
				if panel_kind == "minimal":
					minimal_panel()
				else:
					full_panel()
				# The long obelisk toast with the ring banner above it.
				hud.update_timed_event(LocText.msg(RING_BANNER, {"seconds": "1.4"}), [], -1.0)
				hud.show_toast(LocText.msg(OBELISK_TOAST, {"seconds": 12}))
				await frames(4)
				var context := "%s %s %s panel" % [size, locale, panel_kind]
				var regions := layout_ok(context)
				check(regions.has("toast") and regions.has("event_banner"), "%s: toast and banner are shown" % context)
				check(stack_bottom(regions) <= hud.size.y * 0.5, "%s: banner + toast end above the player (%.0f)" % [context,
					stack_bottom(regions)])
				if locale == "en" and panel_kind == "minimal" and size == Vector2(1280, 720):
					# The reported overlap: one line beside the panel, no wrap.
					check(hud.toast_label.get_line_count() == 1, "%s: the long English toast slides aside instead of wrapping" % context)
				# A short message stays centred on the screen (over the player).
				hud.show_toast(LocText.msg("The reflection shattered."))
				hud.update_timed_event(null, [], -1.0)
				await frames(3)
				var toast: Rect2 = hud.get_notification_regions().get("toast", Rect2())
				check(toast.has_area(), "%s: the short toast is shown" % context)
				centred_or_beside(context, "the short toast", toast)
				if panel_kind == "minimal" and locale != "en_XA":
					check(absf(toast.get_center().x - hud.size.x * 0.5) <= 1.0,
						"%s: beside a small panel the short toast is centred (%s)" % [context, toast])
				layout_ok(context + " short toast")
	clear_notifications()
	await set_host_size(Vector2(1280, 720))
	await set_locale("en")


func _test_stacking_and_gameplay() -> void:
	for size: Vector2 in SIZES:
		await set_host_size(size)
		for locale in locales:
			await set_locale(locale)
			clear_notifications()
			full_panel()
			# Realistic: relocation (boss bar + banner) and a finale toast.
			show_relocation_banner()
			hud.show_toast(LocText.msg(FINALE_TOAST, {"boss": LocText.msg(BOSS_NAME)}))
			await frames(4)
			var context := "%s %s relocation + toast" % [size, locale]
			var regions := layout_ok(context)
			check(regions.has("boss_panel") and regions.has("boss_banner") and regions.has("toast"),
				"%s: boss bar, banner and toast are shown" % context)
			check(stack_bottom(regions) <= hud.size.y * 0.5, "%s: the stack ends above the player (%.0f)" % [context,
				stack_bottom(regions)])
			# Stress: every top region at once with a long multiline toast.
			hud.update_timed_event(LocText.msg(RING_BANNER, {"seconds": "1.4"}), [], -1.0)
			hud.show_toast([LocText.msg(FINALE_TOAST, {"boss": LocText.msg(BOSS_NAME)}),
				LocText.msg("Cure pouch full ({cures}/{capacity}) - the Cure was left on the ground", {"cures": 2, "capacity": 2}),
				LocText.msg("More rewards remain in this chest. Open it again.")])
			await frames(4)
			context = "%s %s all regions + multiline toast" % [size, locale]
			regions = layout_ok(context)
			check(regions.size() == 4, "%s: four top regions are shown (%s)" % [context, regions.keys()])
			check(hud.toast_label.get_line_count() >= 3, "%s: the multiline toast keeps its lines" % context)
	clear_notifications()
	await set_host_size(Vector2(1280, 720))
	await set_locale("en")


func _test_dynamic_relayout() -> void:
	clear_notifications()
	minimal_panel()
	await frames(3)
	hud.show_toast(LocText.msg(OBELISK_TOAST, {"seconds": 12}))
	await frames(3)
	layout_ok("dynamic start")
	# Resize: the HUD's own resize signal re-flows the toast.
	var passes: int = hud.notification_layouts
	await set_host_size(Vector2(1920, 1080))
	var toast: Rect2 = hud.get_notification_regions().get("toast", Rect2())
	check(int(hud.notification_layouts) > passes, "resize: a layout pass ran without a manual refresh")
	check(absf(toast.get_center().x - 960.0) <= 1.0, "resize 1920x1080: the toast is centred again (%s)" % toast)
	layout_ok("dynamic 1920x1080")
	await set_host_size(Vector2(1280, 720))
	layout_ok("dynamic back to 1280x720")
	# The side panel grows (wider and taller) while the toast is visible.
	var before := panel_rect()
	full_panel()
	await frames(4)
	var grown := panel_rect()
	check(grown.size.y > before.size.y and grown.size.x >= before.size.x,
		"the side panel really grew (%s -> %s)" % [before.size, grown.size])
	layout_ok("dynamic grown panel")
	# And shrinks again: the toast may move back towards the centre.
	minimal_panel()
	await frames(4)
	layout_ok("dynamic shrunk panel")
	# A prompt-family switch re-renders "{input:interact}" and re-flows it.
	hud.show_toast(LocText.msg(SHELTER_TOAST))
	await frames(3)
	var keyboard_text: String = hud.get_toast_text()
	gi._on_pad_activity(PAD)
	gi.set_prompt_family(&"playstation")
	await frames(4)
	check(String(hud.get_toast_text()) != keyboard_text and not String(hud.get_toast_text()).contains("{"),
		"pad prompts re-render the toast (%s)" % hud.get_toast_text())
	layout_ok("dynamic PlayStation prompt toast")
	gi.set_prompt_family(&"auto")
	gi._on_keyboard_mouse_activity()
	await frames(3)
	check(String(hud.get_toast_text()) == keyboard_text, "keyboard prompts return")
	clear_notifications()


func _test_toast_timer_and_pause() -> void:
	clear_notifications()
	full_panel()
	hud.show_toast(LocText.msg(OBELISK_TOAST, {"seconds": 12}))
	await frames(3)
	var tween: Tween = hud.toast_tween
	var english: String = hud.get_toast_text()
	paused = true
	var passes: int = hud.notification_layouts
	await set_locale("pl")
	await frames(3)
	check(String(hud.get_toast_text()) != english, "paused: the toast is re-rendered in Polish")
	check(int(hud.notification_layouts) > passes, "paused: the language switch re-flows the toast (deferred pass ran)")
	layout_ok("paused Polish toast")
	check(hud.toast_tween == tween and tween.is_valid(), "the re-flow keeps the toast's tween (no timer restart)")
	await create_timer(float(hud.TOAST_SECONDS) + 0.8, true, false, true).timeout
	check(bool(hud.toast_label.visible) and is_equal_approx(float(hud.toast_label.modulate.a), 1.0),
		"paused: the toast neither fades nor hides")
	paused = false
	await create_timer(float(hud.TOAST_SECONDS) + 0.9, true, false, true).timeout
	await frames(3)
	check(not bool(hud.toast_label.visible) and not (hud.get_notification_regions() as Dictionary).has("toast"),
		"unpaused: the toast faded and hid on its own timer")
	await set_locale("en")
	clear_notifications()


func _test_achievement_notice() -> void:
	clear_notifications()
	minimal_panel()
	var banner: Node = gp.banner
	check(banner.has_method("get_occupied_rect") and banner.has_signal("area_changed"),
		"the achievement notice reports its area")
	banner.announce(&"hud_layout_probe", "A Deliberately Long Achievement Name That Wraps Over Several Lines")
	for locale in ["en", "pl"]:
		await set_locale(locale)
		clear_notifications()
		show_relocation_banner()
		hud.show_toast(LocText.msg(FINALE_TOAST, {"boss": LocText.msg(BOSS_NAME)}))
		await frames(4)
		var notice: Rect2 = hud._to_hud_rect(banner.get_occupied_rect())
		check(bool(banner.is_showing()) and notice.has_area(), "%s: the notice is shown (%s)" % [locale, notice])
		var reserved: Array[Rect2] = hud.get_reserved_hud_rects()
		var listed := false
		for rect: Rect2 in reserved:
			listed = listed or rect.is_equal_approx(notice)
		check(listed, "%s: the shown notice is reserved HUD space" % locale)
		var regions := layout_ok("%s with the achievement notice" % locale)
		for key: String in regions:
			var rect: Rect2 = regions[key]
			check(not rect.intersects(notice), "%s: %s clear of the achievement notice" % [locale, key])
	var last_notice: Rect2 = hud._to_hud_rect(banner.get_occupied_rect())
	banner.clear()
	await frames(3)
	var hidden_area: Rect2 = banner.get_occupied_rect()
	check(not hidden_area.has_area(), "a hidden notice reports no area")
	var still_listed := false
	var cleared: Array[Rect2] = hud.get_reserved_hud_rects()
	for rect: Rect2 in cleared:
		still_listed = still_listed or rect.is_equal_approx(last_notice)
	check(not still_listed, "a hidden notice reserves nothing")
	await set_locale("en")
	clear_notifications()


# ------------------------------------------- fixed panels and the notice --

func announce_notice() -> void:
	# The real "Achievement earned: Dune Survivor" notice (top-right).
	gp.banner.clear()
	gp.banner.announce(&"hud_layout_fixed_panels", "Dune Survivor")


func visual_stack() -> void:
	# The tests/visual stack-<locale>-<size> capture whose 1280x720 Polish
	# render showed the boss bar under the notice: a grown side panel, boss
	# bar + relocation banner, the runner-ring banner, a multiline chest
	# toast and the notice, all at once.
	full_panel()
	hud.update_condition(true, 12.5, 24.0, 0.8, 1, 0, 2, 200.0)
	hud.update_blessing("Swift Sands: +10% walk speed (23s)", 0.5)
	hud.update_reward_chests(2)
	show_relocation_banner()
	hud.update_timed_event(LocText.msg(RING_BANNER, {"seconds": "1.4"}),
		[LocText.msg("Runner ring: break through and keep moving!")], -1.0)
	hud.show_toast([LocText.msg("The guardians fell! A reward chest appeared."),
		LocText.msg("Cure pouch full ({cures}/{capacity}) - the Cure was left on the ground", {"cures": 2, "capacity": 2}),
		LocText.msg("More rewards remain in this chest. Open it again.")])
	announce_notice()


func notice_case_ok(context: String, expected: Array) -> Dictionary:
	# The notice, the grown side panel and the expected regions visible at
	# once: actual rects, every pair apart (layout_ok), the requested gap to
	# the notice and the panel, panels at full minimum size, text visible.
	var banner: Node = gp.banner
	var canvas_notice: Rect2 = banner.get_occupied_rect()
	var notice: Rect2 = hud._to_hud_rect(canvas_notice)
	check(bool(banner.is_showing()) and notice.has_area() and not String(banner.get_text()).is_empty(),
		"%s: the achievement notice is shown with its text (%s)" % [context, notice])
	check(root.get_visible_rect().grow(0.5).encloses(canvas_notice),
		"%s: the notice stays on screen (%s)" % [context, canvas_notice])
	var listed := false
	var reserved: Array[Rect2] = hud.get_reserved_hud_rects()
	for rect: Rect2 in reserved:
		listed = listed or rect.is_equal_approx(notice)
	check(listed, "%s: the notice is reserved HUD space" % context)
	var regions := layout_ok(context)
	for key: String in expected:
		check(regions.has(key), "%s: %s is shown (%s)" % [context, key, regions.keys()])
	var panel := panel_rect()
	var gap := float(hud.NOTIFICATION_GAP) - 0.5
	for key: String in regions:
		var rect: Rect2 = regions[key]
		check(not rect.grow(gap).intersects(notice), "%s: %s keeps the gap to the notice (%s / %s)" % [context, key, rect,
			notice])
		check(not rect.grow(gap).intersects(panel), "%s: %s keeps the gap to the side panel (%s / %s)" % [context, key,
			rect, panel])
	for key: String in ["boss_panel", "secured_panel"]:
		if not regions.has(key):
			continue
		var node := _region_node(key)
		var minimum := node.get_combined_minimum_size()
		check(node.size.x + 0.5 >= minimum.x and node.size.y + 0.5 >= minimum.y,
			"%s: %s keeps its full minimum size (%s >= %s)" % [context, key, node.size, minimum])
	if regions.has("boss_panel"):
		var boss: Rect2 = (hud.boss_panel as Control).get_global_rect().grow(0.5)
		for label: Label in [hud.boss_name_label, hud.boss_phase_label]:
			if label.is_visible_in_tree() and not label.text.is_empty():
				check(boss.encloses(label.get_global_rect()), "%s: %s fits inside the boss bar" % [context, label.name])
				check(label.get_visible_line_count() >= label.get_line_count(),
					"%s: every line of %s is visible" % [context, label.name])
	return regions


func _clear_with_gap(context: String, rect: Rect2, obstacles: Array[Rect2]) -> void:
	check(Rect2(Vector2.ZERO, hud.size).encloses(rect), "%s stays on screen (%s)" % [context, rect])
	for obstacle: Rect2 in obstacles:
		check(not rect.grow(float(hud.NOTIFICATION_GAP) - 0.5).intersects(obstacle),
			"%s keeps the gap to %s (%s)" % [context, obstacle, rect])


func _test_allocation_rules() -> void:
	# The allocator itself with synthetic reserved rects on a 1280x720 HUD:
	# exact, font-independent expectations.
	clear_notifications()
	await set_host_size(Vector2(1280, 720))
	var boss_height := func(_width: float) -> float:
		return 88.0
	# The reviewed capture: a grown side panel (x 16..420) and the notice
	# (x 944..1264, y 16..87) leave a 500 px band for the 560 px boss bar.
	# It must move just below the notice: not shrink, not stay under the
	# notice and not drop below the whole side panel.
	var capture_rects: Array[Rect2] = [Rect2(16, 16, 404, 500), Rect2(944, 16, 320, 71)]
	var boss: Rect2 = hud._fit_region(14.0, 560.0, boss_height, capture_rects, 1, false)
	check(boss.is_equal_approx(Rect2(432, 99, 560, 88)), "allocator: the 560 px boss bar moves just below the notice (%s)" % boss)
	_clear_with_gap("allocator: boss bar", boss, capture_rects)
	# A fixed panel that does not fit beside a rect is never squeezed: the
	# 520 px SECURED panel moves up to the nearest free row.
	var secured_height := func(_width: float) -> float:
		return 120.0
	var bottom_rects: Array[Rect2] = [Rect2(16, 16, 404, 560), Rect2(800, 560, 400, 60)]
	var secured: Rect2 = hud._fit_region(536.0, 520.0, secured_height, bottom_rects, -1, false)
	check(secured.is_equal_approx(Rect2(432, 428, 520, 120)),
		"allocator: the SECURED panel moves up to the nearest free row (%s)" % secured)
	_clear_with_gap("allocator: SECURED panel", secured, bottom_rects)
	# A rect ending 5 px above the row (less than the gap) still gets its gap.
	var short_height := func(_width: float) -> float:
		return 40.0
	var above: Array[Rect2] = [Rect2(16, 0, 600, 100)]
	var near: Rect2 = hud._fit_region(105.0, 560.0, short_height, above, 1, false)
	check(near.is_equal_approx(Rect2(628, 105, 560, 40)), "allocator: a rect just above the row keeps its gap (%s)" % near)
	_clear_with_gap("allocator: vertical gap", near, above)
	# A reserved rect in the middle of the row: the span nearer the centre.
	var middle: Array[Rect2] = [Rect2(500, 0, 200, 60)]
	var split: Rect2 = hud._fit_region(14.0, 400.0, short_height, middle, 1, false)
	check(split.is_equal_approx(Rect2(712, 14, 400, 40)), "allocator: a split row uses the span nearest the centre (%s)" % split)
	_clear_with_gap("allocator: split row", split, middle)
	# Edges may touch only when no row on screen keeps the gap; never overlap.
	var walls: Array[Rect2] = [Rect2(0, 0, 360, 720), Rect2(920, 0, 360, 720)]
	var tight: Rect2 = hud._fit_region(14.0, 560.0, boss_height, walls, 1, false)
	check(tight.is_equal_approx(Rect2(360, 14, 560, 88)), "allocator: touching edges only when no gap fits (%s)" % tight)
	for wall: Rect2 in walls:
		check(not tight.intersects(wall), "allocator: the tight panel never overlaps %s" % wall)


func _test_notice_beside_fixed_panels() -> void:
	# The reviewed overlap (stack-pl-1280x720): the 560 px boss bar, the
	# achievement notice and a grown side panel visible at the same time,
	# at every size in EN/DE/PL, plus the SECURED finale with the notice.
	for size: Vector2 in SIZES:
		await set_host_size(size)
		for locale in ["en", "de", "pl"]:
			await set_locale(locale)
			# The coordinator's reproduction: grown panel, boss bar + banner.
			clear_notifications()
			full_panel()
			show_relocation_banner()
			announce_notice()
			await frames(6)
			var context := "%s %s boss bar + notice + grown panel" % [size, locale]
			notice_case_ok(context, ["boss_panel", "boss_banner"])
			# The visual fixture's whole stack.
			clear_notifications()
			visual_stack()
			await frames(6)
			context = "%s %s visual stack + notice" % [size, locale]
			notice_case_ok(context, ["boss_panel", "boss_banner", "event_banner", "toast"])
			# The finale: SECURED panel, controls hint row, finale toast, notice.
			clear_notifications()
			full_panel()
			hud.update_run(true, 1.0, 0, 1, 300.0, true)
			hud.update_secured({"visible": true, "chest": 2, "hold": 0.4})
			hud.show_toast(LocText.msg(FINALE_TOAST, {"boss": LocText.msg(BOSS_NAME)}))
			announce_notice()
			await frames(6)
			context = "%s %s SECURED + notice + hint" % [size, locale]
			notice_case_ok(context, ["toast", "secured_panel"])
			_secured_ok(context, 2)
	# The exact reviewed capture, then a resize round trip through the HUD's
	# own resize signal (no manual refresh) back to the same rects.
	await set_host_size(Vector2(1280, 720))
	await set_locale("pl")
	clear_notifications()
	visual_stack()
	await frames(6)
	var stack_keys := ["boss_panel", "boss_banner", "event_banner", "toast"]
	var first := notice_case_ok("stack-pl-1280x720", stack_keys)
	var notice: Rect2 = hud._to_hud_rect(gp.banner.get_occupied_rect())
	var boss: Rect2 = first.get("boss_panel", Rect2())
	check(boss.size.x >= 559.5, "stack-pl-1280x720: the boss bar keeps its 560 px width (%s)" % boss)
	check(not boss.intersects(notice), "stack-pl-1280x720: the boss bar is clear of the notice (%s / %s)" % [boss, notice])
	for size: Vector2 in [Vector2(1920, 1080), Vector2(1280, 960), Vector2(1280, 720)]:
		var passes: int = hud.notification_layouts
		await set_host_size(size)
		check(int(hud.notification_layouts) > passes, "stack-pl resized to %s: a layout pass ran by itself" % size)
		notice_case_ok("stack-pl resized to %s" % size, stack_keys)
	var again: Dictionary = hud.get_notification_regions()
	for key: String in first:
		var rect_again: Rect2 = again.get(key, Rect2())
		check(rect_again.is_equal_approx(first[key]), "stack-pl back at 1280x720: %s returns to %s (%s)" % [key, first[key],
			rect_again])
	# Once the notice is gone the boss bar returns to its own top row.
	gp.banner.clear()
	await frames(4)
	var without_notice := layout_ok("stack-pl-1280x720 after the notice")
	var boss_after: Rect2 = without_notice.get("boss_panel", Rect2())
	check(boss_after.has_area() and is_equal_approx(boss_after.position.y, float(hud.BOSS_PANEL_TOP)),
		"after the notice the boss bar is back at its top row (%s)" % boss_after)
	clear_notifications()
	await set_locale("en")


func _secured_ok(context: String, chest: int) -> void:
	var regions := layout_ok(context)
	check(regions.has("secured_panel"), "%s: the SECURED panel is shown" % context)
	if not regions.has("secured_panel"):
		return
	var panel: Rect2 = regions["secured_panel"]
	check(absf(panel.end.y - (hud.size.y - hud.SECURED_BOTTOM)) <= 1.0, "%s: bottom edge kept %.0f above the screen edge" % [
		context, hud.SECURED_BOTTOM])
	centred_or_beside(context, "the SECURED panel", panel)
	var hint: Control = hud.controls_hint
	if hint.visible:
		check(not panel.intersects(hint.get_global_rect()), "%s: clear of the controls hint row" % context)
	var global_panel: Rect2 = (hud.secured_panel as Control).get_global_rect().grow(0.5)
	var lines: Array = [hud.secured_finish_line]
	if chest == 2:
		lines.append(hud.secured_chest_line)
	for line: PromptLine in lines:
		check(global_panel.encloses(line.get_global_rect()), "%s: %s fits inside the panel" % [context, line.name])
		check(line.get_glyphs().size() == 1, "%s: %s draws one live glyph" % [context, line.name])
	check(hud.secured_chest_line.visible == (chest == 2), "%s: the chest prompt follows the chest state" % context)


func _test_secured_panel() -> void:
	for size: Vector2 in [Vector2(1280, 720), Vector2(1920, 1080)]:
		await set_host_size(size)
		for locale in ["en", "de", "pl"]:
			await set_locale(locale)
			clear_notifications()
			full_panel()
			# The controls hint row is visible early in a run.
			hud.update_run(true, 1.0, 0, 1, 300.0, true)
			for device in ["keyboard", "playstation", "xbox"]:
				if device == "keyboard":
					gi._on_keyboard_mouse_activity()
				else:
					gi._on_pad_activity(PAD)
					gi.set_prompt_family(StringName(device))
				for chest in [1, 2, 3]:
					hud.update_secured({"visible": true, "chest": chest, "hold": 0.4})
					hud.show_toast(LocText.msg(FINALE_TOAST, {"boss": LocText.msg(BOSS_NAME)}))
					await frames(4)
					_secured_ok("%s %s %s chest %d" % [size, locale, device, chest], chest)
			gi.set_prompt_family(&"auto")
			gi._on_keyboard_mouse_activity()
	clear_notifications()
	await set_host_size(Vector2(1280, 720))
	await set_locale("en")


func _test_result_hides_everything() -> void:
	full_panel()
	show_relocation_banner()
	hud.update_timed_event(LocText.msg(RING_BANNER, {"seconds": "1.4"}), [], -1.0)
	hud.update_secured({"visible": true, "chest": 2, "hold": 0.0})
	hud.show_toast(LocText.msg(OBELISK_TOAST, {"seconds": 12}))
	await frames(3)
	check((hud.get_notification_regions() as Dictionary).size() == 5, "every notification region is shown before the result")
	hud.hide_event_widgets()
	await frames(3)
	check((hud.get_notification_regions() as Dictionary).is_empty(), "the result leaves no notification region")
