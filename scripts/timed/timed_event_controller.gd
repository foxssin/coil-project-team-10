class_name TimedEventController
extends Node

# ---------------------------------------------------------------------------
# TimedEventController: the ONE owner of the authored Timed Survival timeline
# (RunModePolicy.timed_events). Composed by the Arena under "Controllers" in
# Timed Survival only (Endless composes nothing here and stays unchanged).
#
# OWNS
#   model      TimedEventModel: event phases, obelisk hold, guardian ledger
#   nodes      one ring marker and one obelisk marker (built once, reused)
#   pressure   SpawnDirector.set_timeline_pressure(hold, income_scale)
#   HUD data   banner/objective lines, obelisk charge bar and edge arrow,
#              and the SECURED finale panel (chest + finish prompts)
# USES (not owned): RunFlow, RunState, the Player, Camera, SpawnDirector (the
#   ONE instancing path, the live cap, make_room_for_special), BossDirector
#   (finale state), RewardChestController (request_chest only), the HUD.
#
# TIME AND FREEZE
# advance() is called by Arena.advance_frame on PLAYING frames only (after the
# BossDirector, before the SpawnDirector), so pause, every modal, travel and
# the result freeze warnings, emissions, the hold and the waves. Internal
# timers credit at most MAX_STEP per frame (a hitch or a closed modal never
# completes a warning, a batch train or the 12 s hold in one frame). At most
# ONE timeline event starts per frame (TimedEventModel.next_start).
#
# RUNNER RING (event 1)
#   WARNING   ring_warning_seconds: cue + banner + a ground ring centred on the
#             player (it follows the player), ordinary arrivals HELD
#   ACTIVE    the centre freezes where the player stands; ring_count slots on
#             ring_radius are emitted in batches (<= ring_batch_size per
#             frame, one batch per ring_batch_interval). A slot is SKIPPED
#             (never moved onto the player) when it is outside the area, inside
#             a world obstacle, within RING_ENEMY_CLEARANCE of a live enemy,
#             closer than RING_MIN_PLAYER_DISTANCE to the player, or the live
#             cap is full. Runners are unscaled (1 HP), not elite, base XP,
#             ordinary actors otherwise (they count toward the 240 cap and may
#             be cleaned up like any ordinary enemy). Arrivals stay held for
#             ring_hold_after_seconds after the last batch, then resume (the
#             director's bank was discarded, so no burst follows).
# CURSED OBELISK (event 2, optional)
#   WARNING   bounded placement search (OBELISK_SAMPLES per frame) for a
#             grounded, obstacle-free circle obelisk_distance metres away
#   ACTIVE    standing inside charges TimedEventModel.advance_hold; leaving
#             resets it. Completion summons the guardian cohort: one guardian
#             per frame, each after make_room_for_special() (a reserved slot
#             even at 240 live), protected (is_event_protected), elite, fair
#             point >= GUARDIAN_MIN_PLAYER_DISTANCE away. Only the Arena's
#             ACCEPTED kill pipeline (on_kill_accepted) defeats a slot; a
#             guardian leaving without it is a loss that is refilled at most
#             obelisk_replacements times, else the cohort is abandoned. A
#             cleared cohort reserves ONE chest (1 bonus level + 1 Cure) via
#             RewardChestController.request_chest (key "timed_obelisk").
#   The finale closes an uncompleted obelisk; a summoned cohort keeps going.
# VULTURE WAVE (event 3)
#   WARNING   vulture_warning_seconds: cue + banner
#   ACTIVE    vulture_wave_seconds: subwaves every vulture_subwave_interval,
#             one bird per frame through the ordinary marker placement, never
#             above vulture_max_alive live Vultures (ordinary ones included);
#             ordinary income x vulture_income_scale. The Vulture's own
#             telegraphs and the run's SpecialistAttackBudget (unchanged)
#             bound concurrent dives.
# FINALE AND VICTORY
#   finale reached (time >= finale or a boss warning) -> pending events are
#   MISSED, the ring/wave stop producing, pressure is released (the boss
#   director's own pressure takes over). close_for_victory() (secured finale)
#   and cancel_for_result() close everything: no spawn, no reward, no HUD.
#   SECURED PANEL: advance_secured(delta, chest_state) draws the finish
#   prompts and reports a completed finish hold (FINISH_HOLD_SECONDS of the
#   `dash` action, which has no other meaning there: combat is disabled).
# ---------------------------------------------------------------------------

signal changed

const MAX_STEP := 0.25
const RING_SOUND := &"runner_shriek"
const OBELISK_SOUND := &"insight_reveal"
const SUMMON_SOUND := &"tank_roar"
const VULTURE_SOUND := &"vulture_screech"
const RING_COLOR := Color(1.0, 0.55, 0.15)
const OBELISK_COLOR := Color(0.66, 0.4, 1.0)
const RING_MIN_PLAYER_DISTANCE := 6.0
const RING_ENEMY_CLEARANCE := 0.9
const RING_PROBE_RADIUS := 0.4
const WALL_MARGIN := 1.5
const OBELISK_SAMPLES := 8
const OBELISK_MIN_PLAYER_DISTANCE := 7.0
const GUARDIAN_RING_RADIUS := 9.0
const GUARDIAN_MIN_PLAYER_DISTANCE := 6.0
const GUARDIAN_SAMPLES := 8
const GUARDIAN_PROBE_RADIUS := 0.8
const WORLD_MASK := 1
const MAX_FLOOR_STEP := 0.6
const GOLDEN_ANGLE := 2.399963
const FINISH_HOLD_SECONDS := 1.0
const FINISH_ACTION := &"dash"
# Chest states handed to advance_secured() by the Arena.
const CHEST_NONE := 0
const CHEST_PENDING := 1
const CHEST_READY := 2
const CHEST_OPENED := 3
const CHEST_KEY := "timed_obelisk"
const CHEST_SOURCE := &"timed_obelisk"

var flow: RunFlow
var run_state: RunState
var player: Node3D
var camera: Camera3D
var director: SpawnDirector
var bosses: Node
var enemies: Node3D
var hud: Control
var reward_chests: RewardChestController
var model: TimedEventModel
var bounds := Rect2()
var rng := RandomNumberGenerator.new()

# Runner ring.
var ring_center := Vector3.ZERO
var ring_warning_left: float = 0.0
var ring_emitting := false
var ring_next_slot: int = 0
var ring_batch_timer: float = 0.0
var ring_hold_left: float = 0.0
var ring_objective_left: float = 0.0
var ring_start_angle: float = 0.0
# Obelisk.
var obelisk_center: Variant = null
var obelisk_inside := false
var obelisk_attempts: int = 0
var guardian_wait: float = 0.0
var guardian_angle: float = 0.0
var last_guardian_point := Vector3.ZERO
var obelisk_chest_id: int = 0
# Vulture wave.
var vulture_warning_left: float = 0.0
var vulture_wave_left: float = 0.0
var vulture_subwave: int = 0
var vulture_subwave_timer: float = 0.0
var vulture_pending: int = 0
# Finale / secured.
var finale_reached := false
var finish_hold: float = 0.0
var _closed := false
var _elapsed: float = 0.0

# Diagnostics (validation and the debug inspector; never read by gameplay).
var ring_spawned: int = 0
var ring_skipped: int = 0
var ring_batches: int = 0
var ring_max_batch: int = 0
var ring_ids: Dictionary = {}
var guardians_spawned: int = 0
var guardian_spawn_failures: int = 0
var vultures_spawned: int = 0
var vultures_skipped: int = 0
var vulture_max_alive_seen: int = 0
var obelisk_samples: int = 0
var finish_requests: int = 0
var spawned_per_frame_max: int = 0

var _ring_marker: Node3D
var _ring_material: StandardMaterial3D
var _obelisk_marker: Node3D
var _obelisk_ring_material: StandardMaterial3D
var _obelisk_disc: MeshInstance3D
var _probe: PhysicsShapeQueryParameters3D
var _ray: PhysicsRayQueryParameters3D
var _frame_spawns: int = 0


func setup(run_flow: RunFlow, state: RunState, actor: Node3D, view: Camera3D, spawn_director: SpawnDirector,
		boss_director: Node, enemy_root: Node3D, run_hud: Control, chests: RewardChestController,
		schedule: TimedEventSchedule, finale_seconds: float, seed_value: int = 0) -> void:
	flow = run_flow
	run_state = state
	player = actor
	camera = view
	director = spawn_director
	bosses = boss_director
	enemies = enemy_root
	hud = run_hud
	reward_chests = chests
	model = TimedEventModel.new(schedule, finale_seconds)
	if seed_value != 0:
		rng.seed = seed_value * 6151 + 29
	else:
		rng.randomize()
	_probe = PhysicsShapeQueryParameters3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = RING_PROBE_RADIUS
	_probe.shape = sphere
	_probe.collision_mask = WORLD_MASK
	_ray = PhysicsRayQueryParameters3D.new()
	_ray.collision_mask = WORLD_MASK
	_build_markers()


func set_area_context(area_bounds: Rect2) -> void:
	bounds = area_bounds


func _exit_tree() -> void:
	# Teardown (Restart/Title): late tree_exiting callbacks of guardians that
	# leave with the scene must never count as losses or refill anything.
	_closed = true


# ------------------------------------------------------------------ advance --

func advance(delta: float, elapsed: float) -> void:
	# One PLAYING frame (see TIME AND FREEZE).
	if _closed or flow == null or not flow.is_playing() or not is_finite(delta) or delta < 0.0:
		return
	_elapsed = elapsed
	_frame_spawns = 0
	var step := minf(delta, MAX_STEP)
	if not finale_reached and (elapsed + TimedEventModel.TIME_EPSILON >= model.finale_time \
			or (bosses != null and bool(bosses.is_event_active()))):
		_on_finale_reached()
	if not finale_reached:
		var id := model.next_start(elapsed)
		if id != &"":
			_start(id, elapsed)
	_advance_ring(step)
	_advance_obelisk(step, elapsed)
	_advance_vultures(step, elapsed)
	_apply_pressure()
	_update_markers()
	spawned_per_frame_max = maxi(spawned_per_frame_max, _frame_spawns)
	refresh_hud()


func _start(id: StringName, elapsed: float) -> void:
	if not model.mark_started(id, elapsed):
		return
	match id:
		TimedEventModel.EVENT_RING:
			ring_warning_left = model.schedule.ring_warning_seconds
			ring_center = player.global_position
			GameAudio.play_sfx(RING_SOUND)
		TimedEventModel.EVENT_OBELISK:
			obelisk_center = null
			obelisk_attempts = 0
		TimedEventModel.EVENT_VULTURES:
			vulture_warning_left = model.schedule.vulture_warning_seconds
			GameAudio.play_sfx(VULTURE_SOUND)
	changed.emit()


func _on_finale_reached() -> void:
	# See FINALE AND VICTORY: a bounded, truthful hand-over to the boss.
	finale_reached = true
	model.close_pending()
	if model.phase_of(TimedEventModel.EVENT_RING) == TimedEventModel.Phase.WARNING:
		model.set_phase(TimedEventModel.EVENT_RING, TimedEventModel.Phase.DONE)
	if model.phase_of(TimedEventModel.EVENT_VULTURES) == TimedEventModel.Phase.WARNING \
			or model.phase_of(TimedEventModel.EVENT_VULTURES) == TimedEventModel.Phase.ACTIVE:
		model.set_phase(TimedEventModel.EVENT_VULTURES, TimedEventModel.Phase.DONE)
		vulture_pending = 0
	var obelisk := model.phase_of(TimedEventModel.EVENT_OBELISK)
	if (obelisk == TimedEventModel.Phase.WARNING or obelisk == TimedEventModel.Phase.ACTIVE) \
			and model.cohort_state == TimedEventModel.Cohort.NONE:
		model.set_phase(TimedEventModel.EVENT_OBELISK, TimedEventModel.Phase.DONE)
		if obelisk_center is Vector3:
			hud.show_toast(LocText.msg("The Cursed Obelisk sinks into the sand."))
		obelisk_center = null
	ring_hold_left = 0.0
	ring_emitting = false
	changed.emit()


func _apply_pressure() -> void:
	var hold := model.phase_of(TimedEventModel.EVENT_RING) == TimedEventModel.Phase.WARNING or ring_emitting \
		or ring_hold_left > 0.0
	var scale := 1.0
	if model.phase_of(TimedEventModel.EVENT_VULTURES) == TimedEventModel.Phase.ACTIVE:
		scale = model.schedule.vulture_income_scale
	if finale_reached:
		hold = false
		scale = 1.0
	director.set_timeline_pressure(hold, scale)


# -------------------------------------------------------------- runner ring --

func _advance_ring(step: float) -> void:
	var phase := model.phase_of(TimedEventModel.EVENT_RING)
	if phase == TimedEventModel.Phase.WARNING:
		ring_center = player.global_position
		ring_warning_left = maxf(0.0, ring_warning_left - step)
		if ring_warning_left <= 0.0:
			model.set_phase(TimedEventModel.EVENT_RING, TimedEventModel.Phase.ACTIVE)
			ring_center = player.global_position
			ring_start_angle = rng.randf() * TAU
			ring_emitting = true
			ring_next_slot = 0
			ring_batch_timer = 0.0
		return
	if phase != TimedEventModel.Phase.ACTIVE:
		return
	if ring_emitting:
		ring_batch_timer -= step
		if ring_batch_timer <= 0.0:
			_emit_ring_batch()
			ring_batch_timer = model.schedule.ring_batch_interval
		if ring_next_slot >= model.schedule.ring_count:
			ring_emitting = false
			ring_hold_left = model.schedule.ring_hold_after_seconds
			ring_objective_left = model.schedule.ring_objective_seconds
		return
	ring_hold_left = maxf(0.0, ring_hold_left - step)
	ring_objective_left = maxf(0.0, ring_objective_left - step)
	if ring_hold_left <= 0.0 and ring_objective_left <= 0.0:
		model.set_phase(TimedEventModel.EVENT_RING, TimedEventModel.Phase.DONE)
		changed.emit()


func _emit_ring_batch() -> void:
	var schedule := model.schedule
	var definition := schedule.ring_enemy
	var emitted := 0
	var end := mini(ring_next_slot + schedule.ring_batch_size, schedule.ring_count)
	while ring_next_slot < end:
		var slot := ring_next_slot
		ring_next_slot += 1
		var angle := ring_start_angle + TAU * float(slot) / float(schedule.ring_count)
		var point := Vector3(ring_center.x + cos(angle) * schedule.ring_radius, player.global_position.y,
			ring_center.z + sin(angle) * schedule.ring_radius)
		if definition == null or not is_fair_ring_point(point):
			ring_skipped += 1
			continue
		var enemy := director.spawn_definition(definition, {"health_multiplier": 1.0, "elite": false, "xp_reward": -1}, point)
		if enemy == null:
			ring_skipped += 1
			continue
		ring_ids[enemy.get_instance_id()] = true
		ring_spawned += 1
		emitted += 1
		_frame_spawns += 1
	ring_batches += 1
	ring_max_batch = maxi(ring_max_batch, emitted)


func is_fair_ring_point(point: Vector3) -> bool:
	# See RUNNER RING: inside the area, far from the player, not inside a world
	# obstacle and not overlapping a live enemy.
	if AreaBounds.is_bounded(bounds) and not AreaBounds.contains(bounds, point, WALL_MARGIN):
		return false
	if _flat(point, player.global_position) < RING_MIN_PLAYER_DISTANCE:
		return false
	var clearance := RING_ENEMY_CLEARANCE * RING_ENEMY_CLEARANCE
	for enemy in enemies.get_children():
		var other := enemy as Node3D
		if other == null or bool(other.get("is_dead")):
			continue
		var dx := other.global_position.x - point.x
		var dz := other.global_position.z - point.z
		if dx * dx + dz * dz < clearance:
			return false
	return _body_clear(point, RING_PROBE_RADIUS)


# ------------------------------------------------------------------ obelisk --

func _advance_obelisk(step: float, elapsed: float) -> void:
	var phase := model.phase_of(TimedEventModel.EVENT_OBELISK)
	if phase == TimedEventModel.Phase.WARNING:
		var found: Variant = _search_obelisk_point()
		if found is Vector3:
			obelisk_center = found
			model.set_phase(TimedEventModel.EVENT_OBELISK, TimedEventModel.Phase.ACTIVE)
			GameAudio.play_sfx(OBELISK_SOUND)
			hud.show_toast(LocText.msg("A Cursed Obelisk rises. Hold its circle for {seconds} s to summon its guardians.",
				{"seconds": roundi(model.schedule.obelisk_hold_seconds)}))
			changed.emit()
		return
	if phase != TimedEventModel.Phase.ACTIVE:
		return
	match model.cohort_state:
		TimedEventModel.Cohort.NONE:
			_advance_hold(step)
		TimedEventModel.Cohort.SUMMONING:
			_summon_guardian(step, elapsed)
		TimedEventModel.Cohort.CLEARED, TimedEventModel.Cohort.FAILED:
			model.set_phase(TimedEventModel.EVENT_OBELISK, TimedEventModel.Phase.DONE)
			obelisk_center = null
			changed.emit()


func _advance_hold(step: float) -> void:
	if not (obelisk_center is Vector3):
		return
	var was_charging := model.hold_charge > 0.0
	obelisk_inside = _flat(player.global_position, obelisk_center) <= model.schedule.obelisk_radius
	if model.advance_hold(obelisk_inside, step):
		if model.begin_cohort(model.schedule.elite_count()):
			guardian_wait = 0.0
			guardian_angle = rng.randf() * TAU
			GameAudio.play_sfx(SUMMON_SOUND)
			hud.show_toast(LocText.msg("Guardians summoned! Defeat all {count} for a reward chest.",
				{"count": model.cohort_size}))
		else:
			model.set_phase(TimedEventModel.EVENT_OBELISK, TimedEventModel.Phase.DONE)
		changed.emit()
	elif was_charging and not obelisk_inside:
		hud.show_toast(LocText.msg("You left the circle. The obelisk's charge was reset."))


func _search_obelisk_point() -> Variant:
	# Bounded: OBELISK_SAMPLES candidates per frame on rings around the player.
	var feet := player.global_position
	var radius := model.schedule.obelisk_radius
	for _sample in range(OBELISK_SAMPLES):
		var index := obelisk_attempts
		obelisk_attempts += 1
		obelisk_samples += 1
		var angle := float(index) * GOLDEN_ANGLE + rng.randf() * 0.3
		var distance := model.schedule.obelisk_distance * (1.0 + 0.25 * float(index % 3))
		var center := Vector3(feet.x + cos(angle) * distance, feet.y, feet.z + sin(angle) * distance)
		if AreaBounds.is_bounded(bounds):
			if not AreaBounds.contains(bounds, center, radius + WALL_MARGIN):
				continue
		if _flat(center, feet) < OBELISK_MIN_PLAYER_DISTANCE:
			continue
		var grounded: Variant = _grounded_circle(center, radius)
		if grounded is Vector3:
			return grounded
	return null


func _summon_guardian(step: float, elapsed: float) -> void:
	# One guardian per frame into the lowest open slot (see CURSED OBELISK).
	var slots := model.open_slots()
	if slots.is_empty():
		return
	var definitions := model.schedule.obelisk_elites
	var slot: int = slots[0]
	var definition: EnemyDefinition = definitions[slot % definitions.size()] if not definitions.is_empty() else null
	var anchor: Vector3 = obelisk_center if obelisk_center is Vector3 else player.global_position
	if _flat(anchor, player.global_position) > 20.0:
		anchor = player.global_position
	var point: Variant = _guardian_point(anchor)
	var enemy: Node3D = null
	if definition != null and point is Vector3 and director.make_room_for_special():
		var budget := director.model
		var health := budget.health_multiplier(elapsed) * budget.rules.elite_health_multiplier \
			* model.schedule.obelisk_health_multiplier
		enemy = director.spawn_definition(definition, {"health_multiplier": health, "elite": true,
			"xp_reward": budget.xp_for(definition.xp_reward, elapsed, true),
			"setup": func(node: Node3D) -> void: node.set("is_event_protected", true)}, point)
	if enemy == null:
		guardian_spawn_failures += 1
		guardian_wait += step
		if guardian_wait >= model.schedule.obelisk_spawn_give_up_seconds:
			model.fail_cohort()
			hud.show_toast(LocText.msg("The guardians vanished into the storm."))
			changed.emit()
		return
	guardian_wait = 0.0
	var id := enemy.get_instance_id()
	model.register_member(slot, id)
	enemy.tree_exiting.connect(_on_guardian_exiting.bind(id), CONNECT_ONE_SHOT)
	guardians_spawned += 1
	_frame_spawns += 1
	changed.emit()


func _guardian_point(anchor: Vector3) -> Variant:
	var feet := player.global_position
	for _sample in range(GUARDIAN_SAMPLES):
		guardian_angle += GOLDEN_ANGLE
		var point := Vector3(anchor.x + cos(guardian_angle) * GUARDIAN_RING_RADIUS, feet.y,
			anchor.z + sin(guardian_angle) * GUARDIAN_RING_RADIUS)
		if _flat(point, feet) < GUARDIAN_MIN_PLAYER_DISTANCE:
			continue
		if AreaBounds.is_bounded(bounds) and not AreaBounds.contains(bounds, point, WALL_MARGIN + 0.5):
			continue
		if _body_clear(point, GUARDIAN_PROBE_RADIUS):
			return point
	return null


func on_kill_accepted(enemy: Node3D) -> void:
	# Called by the Arena's kill pipeline for every ACCEPTED, deduplicated kill.
	if _closed or enemy == null or not is_instance_valid(enemy):
		return
	var id := enemy.get_instance_id()
	ring_ids.erase(id)
	if not model.is_member(id):
		return
	if not model.record_kill(id):
		return
	last_guardian_point = enemy.global_position
	if model.cohort_state == TimedEventModel.Cohort.CLEARED and model.claim_reward():
		obelisk_chest_id = reward_chests.request_chest({"key": CHEST_KEY, "source": CHEST_SOURCE,
			"origin": last_guardian_point,
			"reward": {"levels": 1, "cures": 1, "cure_source": CureEconomyModel.SOURCE_CHALLENGE}})
		if obelisk_chest_id > 0:
			hud.show_toast(LocText.msg("The guardians fell! A reward chest appeared."))
	elif model.cohort_state == TimedEventModel.Cohort.FIGHTING or model.cohort_state == TimedEventModel.Cohort.SUMMONING:
		hud.show_toast(LocText.msg("Guardian defeated. {count} left.",
			{"count": model.cohort_size - model.defeated_count()}))
	changed.emit()


func _on_guardian_exiting(id: int) -> void:
	# A guardian left the tree. A genuine kill already removed its membership
	# (on_kill_accepted runs in the same synchronous death call); anything else
	# is a LOSS (deletion, cleanup, refused kill).
	if _closed or not is_inside_tree() or not model.is_member(id):
		return
	if not model.record_loss(id):
		hud.show_toast(LocText.msg("The guardians vanished into the storm."))
	changed.emit()


# ------------------------------------------------------------- vulture wave --

func _advance_vultures(step: float, elapsed: float) -> void:
	var phase := model.phase_of(TimedEventModel.EVENT_VULTURES)
	if phase == TimedEventModel.Phase.WARNING:
		vulture_warning_left = maxf(0.0, vulture_warning_left - step)
		if vulture_warning_left <= 0.0:
			model.set_phase(TimedEventModel.EVENT_VULTURES, TimedEventModel.Phase.ACTIVE)
			vulture_wave_left = model.schedule.vulture_wave_seconds
			vulture_subwave = 0
			vulture_subwave_timer = 0.0
			vulture_pending = 0
		return
	if phase != TimedEventModel.Phase.ACTIVE:
		return
	vulture_subwave_timer -= step
	if vulture_subwave_timer <= 0.0 and vulture_subwave < model.schedule.vulture_subwaves:
		vulture_subwave += 1
		# A subwave never banks the birds a previous one could not place.
		vulture_pending = model.schedule.vulture_per_subwave
		vulture_subwave_timer = model.schedule.vulture_subwave_interval
	if vulture_pending > 0:
		_spawn_vulture(elapsed)
	vulture_wave_left = maxf(0.0, vulture_wave_left - step)
	if vulture_wave_left <= 0.0:
		vulture_pending = 0
		model.set_phase(TimedEventModel.EVENT_VULTURES, TimedEventModel.Phase.DONE)
		changed.emit()


func _spawn_vulture(elapsed: float) -> void:
	vulture_pending -= 1
	var definition := model.schedule.vulture_enemy
	var alive := live_vultures()
	vulture_max_alive_seen = maxi(vulture_max_alive_seen, alive)
	if definition == null or alive >= model.schedule.vulture_max_alive:
		vultures_skipped += 1
		return
	var budget := director.model
	var enemy := director.spawn_definition(definition, {"health_multiplier": budget.health_multiplier(elapsed),
		"elite": false, "xp_reward": budget.xp_for(definition.xp_reward, elapsed, false)})
	if enemy == null:
		vultures_skipped += 1
		return
	vultures_spawned += 1
	_frame_spawns += 1
	vulture_max_alive_seen = maxi(vulture_max_alive_seen, live_vultures())


func live_vultures() -> int:
	var definition := model.schedule.vulture_enemy
	if definition == null or director == null:
		return 0
	return int(director.live_by_id.get(definition.id, 0))


# --------------------------------------------------------- victory / result --

func close_for_victory() -> void:
	# The secured finale: nothing of the timeline may spawn, pay or charge.
	_shutdown()


func cancel_for_result() -> void:
	_shutdown()
	hud.update_timed_event(null, [], -1.0)
	hud.update_timed_locator(false, Vector2.ZERO, 0.0)
	hud.update_secured({})


func _shutdown() -> void:
	if _closed:
		return
	_closed = true
	finale_reached = true
	model.close_pending()
	model.cancel_cohort()
	for id: StringName in [TimedEventModel.EVENT_RING, TimedEventModel.EVENT_OBELISK, TimedEventModel.EVENT_VULTURES]:
		var phase := model.phase_of(id)
		if phase == TimedEventModel.Phase.WARNING or phase == TimedEventModel.Phase.ACTIVE:
			model.set_phase(id, TimedEventModel.Phase.DONE)
	ring_emitting = false
	ring_hold_left = 0.0
	vulture_pending = 0
	obelisk_center = null
	if director != null:
		director.set_timeline_pressure(false, 1.0)
	_update_markers()
	if hud != null:
		hud.update_timed_event(null, [], -1.0)
		hud.update_timed_locator(false, Vector2.ZERO, 0.0)
	changed.emit()


func is_closed() -> bool:
	return _closed


func advance_secured(delta: float, chest_state: int) -> bool:
	# One SECURED frame: the finish hold and the secured panel. Returns true
	# once the hold completed (the Arena then finishes the run). Only reads
	# the `dash` action while the flow is SECURED (never under a modal).
	if flow == null or not flow.is_secured_phase():
		finish_hold = 0.0
		return false
	var step := minf(delta, MAX_STEP) if is_finite(delta) and delta > 0.0 else 0.0
	if GameInput.gameplay_pressed(FINISH_ACTION):
		finish_hold = minf(FINISH_HOLD_SECONDS, finish_hold + step)
	else:
		finish_hold = 0.0
	hud.update_secured({"visible": true, "chest": chest_state,
		"hold": clampf(finish_hold / FINISH_HOLD_SECONDS, 0.0, 1.0)})
	if finish_hold >= FINISH_HOLD_SECONDS:
		finish_requests += 1
		finish_hold = 0.0
		return true
	return false


# ---------------------------------------------------------------------- HUD --

func refresh_hud() -> void:
	if _closed or hud == null:
		return
	var banner: Variant = null
	var lines: Array = []
	var ratio := -1.0
	if model.phase_of(TimedEventModel.EVENT_RING) == TimedEventModel.Phase.WARNING:
		banner = LocText.msg("RUNNER RING  {seconds}s\nBreak through the circle!", {"seconds": "%.1f" % ring_warning_left})
	elif model.phase_of(TimedEventModel.EVENT_RING) == TimedEventModel.Phase.ACTIVE:
		lines.append(LocText.msg("Runner ring: break through and keep moving!"))
	if model.phase_of(TimedEventModel.EVENT_VULTURES) == TimedEventModel.Phase.WARNING:
		banner = LocText.msg("CARRION FLOCK  {seconds}s\nWatch the marked circles!", {"seconds": "%.1f" % vulture_warning_left})
	elif model.phase_of(TimedEventModel.EVENT_VULTURES) == TimedEventModel.Phase.ACTIVE:
		lines.append(LocText.msg("Carrion flock: wave {wave} / {waves}", {"wave": vulture_subwave,
			"waves": model.schedule.vulture_subwaves}))
	var locator := false
	var locator_point := Vector2.ZERO
	var distance := 0.0
	if model.phase_of(TimedEventModel.EVENT_OBELISK) == TimedEventModel.Phase.ACTIVE:
		match model.cohort_state:
			TimedEventModel.Cohort.NONE:
				if obelisk_center is Vector3:
					distance = _flat(player.global_position, obelisk_center)
					var total := roundi(model.schedule.obelisk_hold_seconds)
					if obelisk_inside:
						lines.append(LocText.msg("Cursed Obelisk: hold the circle {seconds} / {total} s",
							{"seconds": "%.1f" % model.hold_charge, "total": total}))
					else:
						lines.append(LocText.msg("Cursed Obelisk {distance}m: stand in its circle for {total} s (optional)",
							{"distance": roundi(distance), "total": total}))
					ratio = model.hold_ratio()
					if camera != null and camera.is_inside_tree():
						locator = true
						locator_point = camera.unproject_position((obelisk_center as Vector3) + Vector3.UP)
			TimedEventModel.Cohort.SUMMONING, TimedEventModel.Cohort.FIGHTING:
				lines.append(LocText.msg("Obelisk guardians left: {count}",
					{"count": model.cohort_size - model.defeated_count()}))
	hud.update_timed_event(banner, lines, ratio)
	hud.update_timed_locator(locator, locator_point, distance)


# ------------------------------------------------------------------ helpers --

func _body_clear(point: Vector3, radius: float) -> bool:
	# One sphere query on world layer 1 (cacti, walls). Without a physics
	# world the bounds checks alone decide.
	var space := _space()
	if space == null:
		return true
	(_probe.shape as SphereShape3D).radius = radius
	_probe.transform = Transform3D(Basis.IDENTITY, point + Vector3(0.0, radius + 0.3, 0.0))
	return space.intersect_shape(_probe, 1).is_empty()


func _grounded_circle(center: Vector3, radius: float) -> Variant:
	# The obelisk circle: world floor under its centre and no obstacle within
	# the circle (one ray and one sphere query per candidate).
	var space := _space()
	if space == null:
		return center
	_ray.from = center + Vector3(0.0, 2.5, 0.0)
	_ray.to = center - Vector3(0.0, 2.5, 0.0)
	var hit := space.intersect_ray(_ray)
	if hit.is_empty():
		return null
	var normal: Vector3 = hit.get("normal", Vector3.ZERO)
	var ground: Vector3 = hit.get("position", center)
	if normal.y < 0.7 or absf(ground.y - center.y) > MAX_FLOOR_STEP:
		return null
	if not _body_clear(ground, radius):
		return null
	return ground


func _space() -> PhysicsDirectSpaceState3D:
	if player == null or not player.is_inside_tree() or player.get_world_3d() == null:
		return null
	return player.get_world_3d().direct_space_state


static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


# -------------------------------------------------------------- presentation --

func _build_markers() -> void:
	_ring_marker = Node3D.new()
	_ring_marker.name = "RunnerRingMarker"
	_ring_marker.top_level = true
	_ring_marker.visible = false
	add_child(_ring_marker)
	_ring_material = _material(Color(RING_COLOR.r, RING_COLOR.g, RING_COLOR.b, 0.85))
	var ring_radius := 11.0
	if model != null:
		ring_radius = model.schedule.ring_radius
	_ring_marker.add_child(_torus(ring_radius, 0.22, _ring_material))
	_obelisk_marker = Node3D.new()
	_obelisk_marker.name = "CursedObeliskMarker"
	_obelisk_marker.top_level = true
	_obelisk_marker.visible = false
	add_child(_obelisk_marker)
	var radius := model.schedule.obelisk_radius if model != null else 3.0
	_obelisk_ring_material = _material(Color(OBELISK_COLOR.r, OBELISK_COLOR.g, OBELISK_COLOR.b, 0.9))
	_obelisk_marker.add_child(_torus(radius, 0.18, _obelisk_ring_material))
	_obelisk_disc = MeshInstance3D.new()
	var disc := CylinderMesh.new()
	disc.top_radius = radius
	disc.bottom_radius = radius
	disc.height = 0.02
	disc.radial_segments = 32
	_obelisk_disc.mesh = disc
	_obelisk_disc.material_override = _material(Color(0.35, 0.16, 0.55, 0.45))
	_obelisk_disc.position.y = 0.04
	_obelisk_disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_obelisk_marker.add_child(_obelisk_disc)
	var column := MeshInstance3D.new()
	var prism := CylinderMesh.new()
	prism.top_radius = 0.12
	prism.bottom_radius = 0.55
	prism.height = 3.4
	prism.radial_segments = 4
	column.mesh = prism
	column.material_override = _material(Color(0.16, 0.08, 0.22, 0.95))
	column.position.y = 1.7
	column.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_obelisk_marker.add_child(column)


func _update_markers() -> void:
	if _ring_marker == null:
		return
	var ring_phase := model.phase_of(TimedEventModel.EVENT_RING)
	_ring_marker.visible = not _closed and (ring_phase == TimedEventModel.Phase.WARNING or ring_emitting)
	if _ring_marker.visible:
		_ring_marker.global_position = Vector3(ring_center.x, player.global_position.y, ring_center.z)
		var blink := fmod(ring_warning_left * 4.0, 1.0) < 0.5
		_ring_material.albedo_color.a = 0.95 if blink else 0.4
	var show_obelisk := not _closed and obelisk_center is Vector3 \
		and model.phase_of(TimedEventModel.EVENT_OBELISK) == TimedEventModel.Phase.ACTIVE \
		and model.cohort_state == TimedEventModel.Cohort.NONE
	_obelisk_marker.visible = show_obelisk
	if show_obelisk:
		_obelisk_marker.global_position = obelisk_center
		var grow := lerpf(0.08, 1.0, model.hold_ratio())
		_obelisk_disc.scale = Vector3(grow, 1.0, grow)
		_obelisk_ring_material.albedo_color.a = 0.95 if obelisk_inside else 0.6


static func _torus(radius: float, width: float, material: Material) -> MeshInstance3D:
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = maxf(0.05, radius - width)
	torus.outer_radius = radius
	torus.rings = 48
	ring.mesh = torus
	ring.material_override = material
	ring.position.y = 0.06
	ring.scale = Vector3(1.0, 0.3, 1.0)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return ring


static func _material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = color
	return material


func snapshot() -> Dictionary:
	var data := model.snapshot()
	data["closed"] = _closed
	data["finale_reached"] = finale_reached
	data["ring_spawned"] = ring_spawned
	data["ring_skipped"] = ring_skipped
	data["ring_batches"] = ring_batches
	data["ring_max_batch"] = ring_max_batch
	data["guardians_spawned"] = guardians_spawned
	data["guardian_spawn_failures"] = guardian_spawn_failures
	data["vultures_spawned"] = vultures_spawned
	data["vultures_skipped"] = vultures_skipped
	data["vulture_max_alive_seen"] = vulture_max_alive_seen
	data["obelisk_chest_id"] = obelisk_chest_id
	data["spawned_per_frame_max"] = spawned_per_frame_max
	data["finish_requests"] = finish_requests
	return data
