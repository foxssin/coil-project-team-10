class_name MutationShardController
extends Node

# ---------------------------------------------------------------------------
# MutationShardController: collectible Mutation Shards of ONE run. Enemy-kill
# XP is no longer granted at the kill: the Arena's kill pipeline drops the
# kill's actual (director-scaled) XP as a shard at the death position, and
# only COLLECTING it adds XP. Created and wired by the Arena (composed right
# after the CureController); freed with the arena scene.
#
# OWNS
#   model    MutationShardModel: records, merging, the bounded drain
#   visuals  ONE root ("ShardVisuals") with one MultiMeshInstance3D per value
#            tier (camera-facing quads, nearest-filtered procedural pixel
#            textures from MutationShardArt, alpha scissor, unshaded, no
#            shadow casting) plus one MultiMesh of PixelShadows ground blots.
#            Resources are created once per run and never mutated; no node,
#            physics body, Area3D, light or tween per shard.
# USES (not owned): RunFlow, RunState (add_xp through the model's drain), the
#   Player (feet position), the Camera (billboard basis), the AreaController
#   (portal reachability after travel) and the Arena's check_level_up.
#
# LIFECYCLE / FREEZE (Arena drives every step; this node has no _process)
#   drop()              kill pipeline, any state that accepts same-frame kills
#   advance(delta)      the LAST step of Arena.advance_frame (PLAYING) and a
#                       step of Arena.advance_secured (SECURED): proximity
#                       pickup, flights, bounded drain, then request_level_up
#                       when levels were gained. Pause, every choice, travel
#                       and the result never call it, so attraction timers
#                       and collection freeze and no XP accrues behind a modal.
#                       Guarded as a WHOLE step: a `changed` listener (or the
#                       level-up request) calling advance() again inside it is
#                       refused, so one outer step never advances model time,
#                       collects or drains a second budget
#   set_area_context()  travel arrival (and _ready): presence of the new area
#   on_area_entered()   after the encounters reacted (a cleared Cistern
#                       return retires the home portal there): the departed
#                       area's shards are CARRIED and swept when the run can
#                       no longer reach that area
#   begin_finale_sweep()  the secured Timed finale (inside the finale kill)
#   skip_sweep()        the explicit finish hold: XP moves to `owed` at once
#   cancel_for_result() RESULT: closed; nothing is collected or granted again
#
# TUNING (documented in MUTATION-SHARDS-REPORT.md)
#   pickup radius MutationShardModel.PICKUP_RADIUS (1.75 m, horizontal)
#   attraction    ATTRACT_SECONDS 0.28 s; sweep SWEEP_SECONDS 0.9 s + <= 0.5 s
#                 stagger; one step is capped at MAX_STEP 0.25 s
#   grants        at most MAX_GRANTS_PER_STEP chunks of
#                 RunState.MAX_XP_PER_GRANT per collecting frame
#   drawing       at most MAX_RECORDS_PER_AREA instances per tier, records
#                 farther than RENDER_RADIUS from the player are not drawn
#   sound         one throttled `shard_pickup` request per collecting frame,
#                 at most every SOUND_MIN_INTERVAL of collecting time
# ---------------------------------------------------------------------------

signal changed

const SharedGeometry := preload("res://scripts/presentation/shared_geometry.gd")
const MAX_GRANTS_PER_STEP := 16
const RENDER_RADIUS := 48.0
const HOVER_HEIGHT := 0.32
const BOB_HEIGHT := 0.06
const BOB_SPEED := 3.2
const SOUND_MIN_INTERVAL := 0.07
const FLIGHT_TINT := Color(1.35, 1.25, 1.35, 1.0)
const SHADOW_SIZE := Vector2(0.6, 0.4)
const SHADOW_SCALES := [0.75, 0.95, 1.2, 1.6]
const VISUAL_EXTENT := 64.0

var flow: RunFlow
var run_state: RunState
var player: Node3D
var camera: Camera3D
var areas: AreaController
# func(): opens queued level-ups if the flow allows it (Arena.check_level_up).
var request_level_up: Callable
var model := MutationShardModel.new()
var area: StringName = &""
var bounds := Rect2()

var _previous_area: StringName = &""
var _closed := false
var _advancing := false
var _draining := false
var _clock: float = 0.0
var _last_sound: float = -1.0
var _refresh_queued := false
var _root: Node3D
var _tiers: Array[MultiMeshInstance3D] = []
var _shadow: MultiMeshInstance3D

# Diagnostics (validation and the debug inspector; never read by gameplay).
var drops_refused: int = 0
var sound_requests: int = 0
var level_requests: int = 0
var visual_refreshes: int = 0
var drawn_last: int = 0
var sweeps_started: int = 0
var carried_areas: int = 0
var reentry_refused: int = 0


func setup(run_flow: RunFlow, state: RunState, actor: Node3D, view: Camera3D, area_controller: AreaController,
		level_up: Callable) -> void:
	flow = run_flow
	run_state = state
	player = actor
	camera = view
	areas = area_controller
	request_level_up = level_up
	_build_visuals()


# ------------------------------------------------------------------- drops --

func drop(origin: Vector3, xp: int) -> int:
	# One genuine kill (Arena.on_enemy_defeated): the kill's XP budget becomes
	# a shard at the death point (ground height of the current area). Zero XP
	# (optional boss, data with no reward) creates nothing. Returns the record
	# id that holds the XP, or 0.
	if xp <= 0:
		return 0
	if _closed:
		drops_refused += 1
		return 0
	var point := Vector3(origin.x, _ground_y(), origin.z)
	point = AreaBounds.clamp_point(bounds, point, 0.6)
	var id := model.drop(area, point, xp)
	if id > 0:
		_queue_refresh()
	return id


# ---------------------------------------------------------------- per frame --

func advance(delta: float) -> void:
	# See LIFECYCLE. Collecting frames only (PLAYING or SECURED).
	# Whole-step reentrancy guard: everything this step triggers (the
	# `changed` notification, the level-up request) runs while it is set, so a
	# nested advance() is refused instead of advancing time, collecting or
	# draining a second MAX_GRANTS_PER_STEP budget in the same outer frame.
	# The unpaid remainder simply stays `owed` for the next outer step.
	if _advancing:
		reentry_refused += 1
		return
	if _closed or flow == null or not flow.allows_world_interaction() or not is_finite(delta) or delta < 0.0:
		return
	if not is_instance_valid(player) or not player.is_inside_tree():
		return
	_advancing = true
	var step := minf(delta, MutationShardModel.MAX_STEP)
	_clock += step
	var collected: Dictionary = model.advance(step, player.global_position, area)
	if int(collected.count) > 0:
		_play_pickup_sound()
	_drain()
	_refresh_visuals()
	_advancing = false


func _drain() -> void:
	# Bounded: at most MAX_GRANTS_PER_STEP chunks now, the rest next frame.
	# Only called from inside the guarded advance(); the flag stays set through
	# the notification and the level-up request as well (defence in depth).
	if _draining or model.owed <= 0 or _closed:
		return
	_draining = true
	var result: Dictionary = model.drain(run_state, MAX_GRANTS_PER_STEP)
	if int(result.granted) > 0:
		changed.emit()
		if int(result.levels) > 0 or run_state.pending_level_ups > 0:
			level_requests += 1
			if request_level_up.is_valid():
				request_level_up.call()
	_draining = false


# ---------------------------------------------------------- finale / skip --

func begin_finale_sweep() -> void:
	# The secured Timed finale: every remaining shard of the run (the boss's
	# own reward included) and every same-frame drop sweeps into the player.
	# The sweep is model time, bounded by SWEEP_SECONDS + MAX_SWEEP_STAGGER.
	if _closed:
		return
	sweeps_started += model.begin_sweep_all(area, _feet(), bounds)
	_queue_refresh()


func skip_sweep() -> int:
	# Explicit finish/skip: the VISUAL sweep is skipped; every record's exact
	# XP moves to `owed` and is still paid by the bounded drain (queued
	# choices included). Returns the XP moved.
	if _closed:
		return 0
	var moved := model.collect_all()
	_queue_refresh()
	return moved


func is_settled() -> bool:
	# No shard left anywhere and nothing owed (the secured auto-finish waits
	# for this).
	return model.is_settled()


func cancel_for_result() -> void:
	# RESULT: no collection or grant after the outcome. Lost runs keep their
	# uncollected ground XP uncollected (it is simply never paid).
	_closed = true
	model.close()


# ------------------------------------------------------------------- areas --

func set_area_context(current_id: StringName, area_bounds: Rect2) -> void:
	# Arena._apply_area_context (start and every completed travel). Shards of
	# other areas stay in the model, hidden and uncollectable; an attraction
	# interrupted by travel falls back to its ground point.
	if current_id != area:
		_previous_area = area
		model.settle_area_change(current_id)
	area = current_id
	bounds = area_bounds
	_queue_refresh()


func on_area_entered(current_id: StringName) -> void:
	# After a GENUINE arrival (TravelController `entered`, after the
	# encounters' on_area_entered): if the area just left can no longer be
	# reached (no portal of this area leads back, or its load failed for
	# good), its shards are carried here and swept into the player once play
	# resumes. Rejected travel and failed loads never reach this.
	if _closed or _previous_area == &"" or _previous_area == current_id:
		return
	if _is_reachable(_previous_area):
		return
	if model.area_count(_previous_area) > 0:
		model.carry_area(_previous_area, current_id, _feet(), bounds)
		carried_areas += 1
		_queue_refresh()


func _is_reachable(target: StringName) -> bool:
	if areas == null or areas.model == null:
		return false
	if areas.model.failed_destinations.has(target):
		return false
	return areas.get_current_target() == target


# ------------------------------------------------------------- inspection --

func live_count() -> int:
	return model.live_count()


func visible_count() -> int:
	return drawn_last


func tier_instance_count(tier: int) -> int:
	if tier < 0 or tier >= _tiers.size():
		return 0
	return _tiers[tier].multimesh.visible_instance_count


func get_visual_root() -> Node3D:
	return _root


func snapshot() -> Dictionary:
	var data := model.snapshot()
	data["area"] = area
	data["drawn"] = drawn_last
	data["sound_requests"] = sound_requests
	data["level_requests"] = level_requests
	data["reentry_refused"] = reentry_refused
	data["closed"] = _closed
	return data


# ----------------------------------------------------------------- visuals --

func _build_visuals() -> void:
	_root = Node3D.new()
	_root.name = "ShardVisuals"
	add_child(_root)
	var cull := AABB(Vector3(-VISUAL_EXTENT, -8.0, -VISUAL_EXTENT), Vector3(VISUAL_EXTENT * 2.0, 16.0, VISUAL_EXTENT * 2.0))
	for tier in range(MutationShardArt.tier_count()):
		var quad := QuadMesh.new()
		quad.size = MutationShardArt.world_size(tier)
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		material.alpha_scissor_threshold = 0.5
		material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		material.albedo_texture = MutationShardArt.texture_for(tier)
		material.vertex_color_use_as_albedo = true
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
		quad.material = material
		var instance := MultiMeshInstance3D.new()
		instance.name = "ShardTier%d" % tier
		instance.multimesh = _make_multimesh(quad, true)
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		instance.custom_aabb = cull
		_root.add_child(instance)
		_tiers.append(instance)
	var plane := SharedGeometry.plane(SHADOW_SIZE)
	var shadow_material := StandardMaterial3D.new()
	shadow_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	shadow_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	shadow_material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	shadow_material.albedo_texture = PixelShadows.texture_for(Vector2i(6, 4))
	shadow_material.albedo_color = PixelShadows.SHADOW_COLOR
	shadow_material.render_priority = PixelShadows.DRAW_PRIORITY
	_shadow = MultiMeshInstance3D.new()
	_shadow.name = "ShardShadows"
	_shadow.multimesh = _make_multimesh(plane, false)
	_shadow.material_override = shadow_material
	_shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_shadow.custom_aabb = cull
	_root.add_child(_shadow)


func _make_multimesh(mesh: Mesh, colors: bool) -> MultiMesh:
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = colors
	multimesh.mesh = mesh
	multimesh.instance_count = MutationShardModel.MAX_RECORDS_PER_AREA
	multimesh.visible_instance_count = 0
	return multimesh


func _queue_refresh() -> void:
	# Drops arrive inside physics/bullet callbacks and travel steps: draw them
	# once, deferred (also while the tree is paused behind a modal).
	if _refresh_queued:
		return
	_refresh_queued = true
	_deferred_refresh.call_deferred()


func _deferred_refresh() -> void:
	_refresh_queued = false
	if is_inside_tree():
		_refresh_visuals()


func _refresh_visuals() -> void:
	# Bounded: at most MAX_RECORDS_PER_AREA instances per tier, records of the
	# current area only, within RENDER_RADIUS of the player.
	if _root == null or not is_instance_valid(player) or not player.is_inside_tree():
		return
	visual_refreshes += 1
	var feet := player.global_position
	var anchor := Vector3(feet.x, 0.0, feet.z)
	_root.global_position = anchor
	var facing := Basis.IDENTITY
	if is_instance_valid(camera) and camera.is_inside_tree():
		facing = camera.global_transform.basis.orthonormalized()
	var counts: Array[int] = [0, 0, 0, 0]
	var shadows := 0
	var limit := MutationShardModel.MAX_RECORDS_PER_AREA
	var radius_sq := RENDER_RADIUS * RENDER_RADIUS
	var drawn := 0
	for id: int in model.area_ids(area):
		var record := model.get_record(id)
		if record.is_empty():
			continue
		var point: Vector3 = record.pos
		if Vector2(point.x - feet.x, point.z - feet.z).length_squared() > radius_sq:
			continue
		var tier := MutationShardModel.tier_of(int(record.xp))
		if counts[tier] >= limit:
			continue
		var flying := int(record.state) != MutationShardModel.State.GROUND
		var local := point - anchor
		var lift := HOVER_HEIGHT + MutationShardArt.world_size(tier).y * 0.5
		var scale_factor := 1.0
		var tint := Color.WHITE
		if flying:
			tint = FLIGHT_TINT
			scale_factor = 0.85
		else:
			lift += BOB_HEIGHT * sin(_clock * BOB_SPEED + float(id) * 1.7)
		var xform := Transform3D(facing.scaled(Vector3.ONE * scale_factor), local + Vector3(0.0, lift, 0.0))
		var multimesh := _tiers[tier].multimesh
		multimesh.set_instance_transform(counts[tier], xform)
		multimesh.set_instance_color(counts[tier], tint)
		counts[tier] += 1
		drawn += 1
		if not flying and shadows < limit:
			var size := float(SHADOW_SCALES[tier])
			var ground := Vector3(local.x, point.y + PixelShadows.GROUND_LIFT, local.z)
			_shadow.multimesh.set_instance_transform(shadows, Transform3D(Basis.IDENTITY.scaled(Vector3(size, 1.0, size)), ground))
			shadows += 1
	for tier in range(_tiers.size()):
		_tiers[tier].multimesh.visible_instance_count = counts[tier]
	_shadow.multimesh.visible_instance_count = shadows
	drawn_last = drawn


# ---------------------------------------------------------------- helpers --

func _play_pickup_sound() -> void:
	# Coalesced: one request per collecting frame, throttled again by the
	# sound's own group (see SoundBank `shard_pickup`).
	if _last_sound >= 0.0 and _clock - _last_sound < SOUND_MIN_INTERVAL:
		return
	_last_sound = _clock
	sound_requests += 1
	GameAudio.play_sfx(&"shard_pickup")


func _feet() -> Vector3:
	if is_instance_valid(player) and player.is_inside_tree():
		return player.global_position
	return Vector3.ZERO


func _ground_y() -> float:
	if areas != null and areas.current != null:
		return areas.current.floor_y
	return _feet().y
