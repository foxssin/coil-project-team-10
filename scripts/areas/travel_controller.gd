class_name TravelController
extends Node

# ---------------------------------------------------------------------------
# TravelController: the area-travel SEQUENCE of one run (quicksand, the way
# down and the way back). The AreaController owns areas, visuals and the
# portal; this controller decides when a committed channel becomes a travel
# and performs the swap. One live Arena per run: travel never reloads it.
#
# TRAVEL / PERSISTENCE CONTRACT
#   SAME objects before and after (identity, not copies): Player, RunState,
#   UpgradeState, every controller model, BossSchedule, SpawnBudget, every
#   RNG and the run clock. The ONLY change to the run is the arrival
#   protection: RunState.immunity_remaining = max(existing, protection)
#   (never a cure, never an infection reset). Travelling grants nothing.
#
# FLOW (RunFlow.State.AREA_TRAVEL, separate from Restart/Title TRANSITION)
#   PLAYING -> AREA_TRAVEL  a portal channel committed (physics step, after
#                           the contact poll, revalidated by begin_travel)
#   AREA_TRAVEL -> ...      resolved: the Arena's single resume policy picks
#                           MUTATION / UPGRADE (tree stays paused) / PLAYING
#   AREA_TRAVEL -> RESULT   a same-frame eligible result preempts it
#                           (cancel_for_result kills the fade, drops the commit)
#
# SEQUENCE (every step checks is_inside_tree(), the flow AND the travel
# generation, so a stale deferred call or tween callback does nothing)
#   1. enter: disarm, cancel transient player actions (cooldowns kept), sink
#      cue, music duck; kills already in flight in this frame still count
#   2. deferred: pause the tree, fade to black (fade_seconds)
#   3. swap: load the new visual FIRST. Failure -> rollback (nothing touched;
#      cooldown starts; a non-home destination closes for the run). Success
#      -> clear transient actors, move the player to the arrival point,
#      activate the new visual, emit `arrived` (the Arena retargets every
#      long-lived system and carries the rescue cure), relocate the marked
#      carrier, arrival protection, spawn markers, area music, arrival toast,
#      then emit `entered` (encounters react, e.g. a trial seals the return)
#   4. fade in, then emit `resolved`
#
# SIGNALS
#   arrived(arrival)  point of no return passed; the player is in the new area
#   entered(area_id)  after the arrival toast; encounter hooks run here
#   resolved          the sequence finished (success or rollback)
#   changed           HUD/locator data changed
# ---------------------------------------------------------------------------

signal arrived(arrival: Vector3)
signal entered(area_id: StringName)
signal resolved
signal changed

# Minimum distance between the player and a bounded-area spawn.
const AREA_SPAWN_MIN_PLAYER_DISTANCE := 8.0

var flow: RunFlow
var areas: AreaController
var player: Node3D
var camera: Camera3D
var spawn_points: Node3D
var director: SpawnDirector
var combat: CombatController
var run_state: RunState
var hud: Control
# Seconds of EACH half of the black travel fade. 0 = plain deferred steps.
var fade_seconds: float = 0.35
# func() -> StringName: the run-level portal blocker (boss, victory, encounter).
var blocker: Callable
# func() -> String: caption of a portal sealed by an encounter ("" = default).
var sealed_caption: Callable
# Only an authorized debug fixture enables the debug_* entry points.
var debug_enabled := false

# The generation invalidates every deferred step / tween callback of an older
# (or cancelled) travel.
var _generation: int = 0
var _target: StringName = &""
var _tween: Tween

# Diagnostics (validation and the debug inspector; never read by gameplay).
var travels_completed: int = 0
var travel_failures: int = 0
var travel_rejections: int = 0
var enemies_cleared: int = 0
var bullets_cleared: int = 0
var stale_steps: int = 0


func setup(run_flow: RunFlow, area_controller: AreaController, actor: Node3D, view: Camera3D,
		markers: Node3D, spawn_director: SpawnDirector, combat_controller: CombatController,
		state: RunState, run_hud: Control, fade: float, block_provider: Callable,
		caption_provider: Callable) -> void:
	flow = run_flow
	areas = area_controller
	player = actor
	camera = view
	spawn_points = markers
	director = spawn_director
	combat = combat_controller
	run_state = state
	hud = run_hud
	fade_seconds = fade
	blocker = block_provider
	sealed_caption = caption_provider


func block_reason() -> StringName:
	return StringName(blocker.call()) if blocker.is_valid() else AreaTravelModel.BLOCK_NONE


func refresh_portal_visual() -> void:
	var caption: String = String(sealed_caption.call()) if sealed_caption.is_valid() else ""
	areas.update_portal_visual(block_reason(), caption)


# ------------------------------------------------------------ per frame --

func advance(delta: float) -> void:
	# _process, PLAYING only: discovery, forming, cooldown, portal visuals.
	var event: StringName = areas.advance(delta)
	if event == AreaTravelModel.EVENT_DISCOVERED:
		hud.show_toast(LocText.msg("Quicksand is forming nearby... wait for it to settle"))
	elif event == AreaTravelModel.EVENT_PORTAL_OPEN:
		hud.show_toast(LocText.msg("The quicksand is open: stand in it to sink below"))
	refresh_portal_visual()


func advance_channel(delta: float) -> void:
	# Physics step, PLAYING only, AFTER the contact poll: an accepted hit in
	# this same step resets the channel first. A completed channel commits.
	var event: StringName = areas.advance_channel(delta, block_reason())
	if event == AreaTravelModel.EVENT_COMMIT:
		begin_travel()


func interrupt_channel() -> void:
	areas.interrupt_channel()


func begin_travel() -> bool:
	# REVALIDATION at commit time: the same blockers again, the flow must
	# allow AREA_TRAVEL and the destination must be known. Anything wrong
	# drops the commit (the portal stays; nothing else changed).
	var from_id := areas.get_current_id()
	var target_id := areas.get_current_target()
	var reason := block_reason()
	if not flow.can_enter(RunFlow.State.AREA_TRAVEL) or not areas.model.can_commit(from_id, reason):
		areas.model.cancel_commit()
		travel_rejections += 1
		return false
	if areas.get_definition(target_id) == null:
		# An unknown destination is a failed load without any visual change.
		areas.model.cancel_commit()
		areas.fail_travel(target_id)
		travel_failures += 1
		return false
	_generation += 1
	_target = target_id
	flow.request(RunFlow.State.AREA_TRAVEL)
	return true


func on_travel_entered() -> void:
	# Synchronous AREA_TRAVEL entry (the Arena already disarmed the player).
	# Cancel what would carry over into the new area (pending volley, pump
	# cue, a dash in progress); every cooldown is preserved.
	player.cancel_transient_actions()
	GameAudio.play_sfx(&"quicksand_sink")
	GameAudio.set_music_ducked(true)
	_fade_out.call_deferred(_generation)


func cancel_for_result() -> void:
	# A result preempts a travel (same-frame boss win) or a pending commit:
	# the fade dies, the commit is dropped and every queued step finds the
	# wrong flow and does nothing.
	cancel_fade()
	if areas != null and areas.model != null:
		areas.model.cancel_commit()


func cancel_fade() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = null


func is_fade_running() -> bool:
	return _tween != null and _tween.is_valid()


# --------------------------------------------------------------- sequence --

func _step_valid(generation: int) -> bool:
	if is_inside_tree() and flow.state == RunFlow.State.AREA_TRAVEL and generation == _generation:
		return true
	stale_steps += 1
	return false


func _fade_out(generation: int) -> void:
	if not _step_valid(generation):
		return
	# Freeze everything (enemies, bullets, player physics) for the fade.
	get_tree().paused = true
	_run_fade(1.0, _swap.bind(generation))


func _swap(generation: int) -> void:
	if not _step_valid(generation):
		return
	perform_swap(_target)
	_run_fade(0.0, _finish.bind(generation))


func _finish(generation: int) -> void:
	if not _step_valid(generation):
		return
	hud.set_travel_fade(0.0)
	changed.emit()
	resolved.emit()


func _run_fade(target_alpha: float, then: Callable) -> void:
	# A tween that keeps running while the tree is paused, bound to THIS node
	# (freed with the arena). With fade_seconds 0 the next step runs deferred.
	cancel_fade()
	var seconds := maxf(0.0, fade_seconds) if is_finite(fade_seconds) else 0.0
	if seconds <= 0.0:
		hud.set_travel_fade(target_alpha)
		then.call_deferred()
		return
	_tween = create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_tween.tween_method(Callable(hud, &"set_travel_fade"), float(hud.get_travel_fade()), target_alpha, seconds)
	_tween.tween_callback(then)


func perform_swap(target_id: StringName) -> bool:
	# Step 3. Returns true when the player is now in target_id.
	var target := areas.get_definition(target_id)
	var visual: Node3D = areas.instantiate_visual(target) if target != null else null
	if visual == null:
		# ROLLBACK: nothing was touched yet. Same area, visual, music, models
		# and player position; the portal goes dormant (cooldown) and a
		# non-home destination is closed for the run.
		areas.fail_travel(target_id)
		travel_failures += 1
		hud.show_toast(LocText.msg("The way is blocked - the sand collapsed"))
		return false
	# Point of no return.
	var cleared := combat.clear_transient_actors(director.get_marked_carrier())
	enemies_cleared += cleared.x
	bullets_cleared += cleared.y
	var arrival := areas.compute_arrival(target)
	# The player moves BEFORE the new visual enters the tree, so ground that
	# follows the player (the desert tiles) lays itself out around it.
	player.global_position = arrival
	player.velocity = Vector3.ZERO
	areas.activate(target, visual)
	areas.complete_travel(target.id)
	arrived.emit(arrival)
	director.relocate_carrier()
	# Arrival protection is max(existing, protection), never a heal or reset.
	run_state.grant_arrival_protection(areas.model.rules.arrival_protection_seconds)
	spawn_points.update_positions(camera, player.global_position.y)
	var cue := areas.get_music_cue()
	if cue != &"":
		GameAudio.play_music(cue, 0.6)
	else:
		GameAudio.stop_music(0.6)
	GameAudio.play_sfx(&"area_arrival")
	hud.show_toast(LocText.msg(areas.get_display_name()))
	entered.emit(target.id)
	refresh_portal_visual()
	travels_completed += 1
	changed.emit()
	return true


# ---------------------------------------------------------- presentation --

func refresh_hud() -> void:
	if areas.model != null:
		hud.update_portal(areas.get_hud_state(block_reason()))


func update_locator() -> void:
	var portal_point: Variant = areas.get_portal_point() if camera.is_inside_tree() else null
	if portal_point is Vector3:
		var portal_label := areas.current.portal_label if areas.current != null else "PORTAL"
		hud.update_portal_locator(true, camera.unproject_position((portal_point as Vector3) + Vector3.UP),
			areas.get_distance_to_portal(), portal_label)
	else:
		hud.update_portal_locator(false, Vector2.ZERO, -1.0, "")


# ---------------------------------------------------- debug / inspection --
# These use the REAL pipeline and the same blockers; only an authorized debug
# fixture enables them (scenes/debug/debug_arena.tscn).

func debug_discover_now() -> void:
	# The next PLAYING frame on a discoverable area places the portal.
	if debug_enabled:
		areas.debug_discover_now()


func debug_open_now() -> void:
	if debug_enabled:
		areas.debug_open_now()


func debug_travel_now(ignore_cooldown: bool = false) -> bool:
	# Starts the real travel through the current area's portal at once
	# (PLAYING only). Blockers still apply; the cooldown is skipped only with
	# the flag. This cannot unlock a sealed (encounter) portal.
	if not debug_enabled or not flow.is_playing():
		return false
	var id := areas.get_current_id()
	if not areas.model.has_portal(id):
		areas.debug_discover_now()
		areas.advance(0.0001)
	areas.debug_open_now()
	if ignore_cooldown:
		areas.model.cooldown_remaining = 0.0
	if not areas.model.begin_forced_commit(id, block_reason()):
		return false
	return begin_travel()


func snapshot() -> Dictionary:
	# Plain data for validation and the live debug inspector.
	var data := areas.model.to_snapshot() if areas.model != null else {}
	data["area"] = areas.get_current_id()
	data["flow"] = flow.state
	data["travels_completed"] = travels_completed
	data["travel_failures"] = travel_failures
	data["travel_rejections"] = travel_rejections
	data["enemies_cleared"] = enemies_cleared
	data["bullets_cleared"] = bullets_cleared
	data["stale_steps"] = stale_steps
	data["visuals_loaded"] = areas.visuals_loaded
	data["visuals_freed"] = areas.visuals_freed
	data["load_failures"] = areas.load_failures
	data["area_root_children"] = areas.area_root_child_count()
	return data
