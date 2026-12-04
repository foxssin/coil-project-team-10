class_name AreaController
extends Node3D

# ---------------------------------------------------------------------------
# AreaController: the ONE owner of areas, area visuals and portals.
#
# WHO DOES WHAT
#   AreaDefinition (data)     what an area is (scene, map, bounds, rules,
#                             portal and arrival metadata)
#   AreaTravelModel (pure)    discovery schedule, portal states, channel,
#                             commit, global reuse cooldown, failed loads
#   AreaController (this)     loads/instantiates/frees the area VISUAL scene
#                             inside AreaRoot (exactly one child there), owns
#                             the ONE portal node (Portal), places the
#                             discovered quicksand, answers spatial questions
#                             (bounds, arrival point, safe points) and gives
#                             the HUD plain data
#   TravelController          the travel sequence: it decides when a commit
#                             becomes a travel, clears transient actors and
#                             performs the swap; the Arena then retargets
#                             the long-lived systems
#                             (see scripts/areas/travel_controller.gd)
#
# ARENA CONTRACT
#   _ready()                     configure(player, fallback map, seed)
#                                (loads the home area synchronously, so the
#                                floor exists before the first physics step)
#   _process while PLAYING       advance(delta) -> model events
#   _physics_process (PLAYING)   advance_channel(delta, blocker) AFTER the
#                                contact poll -> EVENT_COMMIT starts travel
#   accepted hit                 interrupt_channel()
#   travel                       instantiate_visual(), compute_arrival(),
#                                activate(), complete_travel() / fail_travel()
# Nothing here advances on its own, so pause, modals, results and the travel
# fade freeze discovery, forming warnings, the channel and the cooldown.
#
# FAILURE SAFETY
# instantiate_visual() never throws: a missing path, a scene that is not an
# area visual (no bind_area) or the validation hook debug_fail_next_load
# return null BEFORE anything was changed, so the arena can roll back with
# the old visual, music, models and player position untouched. If even the
# home area cannot be loaded at startup, a plain fallback floor keeps the run
# playable instead of dropping the player into the void.
# ---------------------------------------------------------------------------

const PORTAL_SCRIPT := preload("res://scripts/areas/quicksand_portal.gd")
const AREA_VISUAL_SCRIPT := preload("res://scripts/areas/area_visual.gd")
const DEFAULT_AREAS: Array[AreaDefinition] = [
	preload("res://data/areas/surface.tres"),
	preload("res://data/areas/cistern.tres"),
]
# Bounded tries when placing the discovered portal (never a retry loop).
const PLACEMENT_TRIES := 6
# Arrivals keep this distance from bounded walls.
const ARRIVAL_WALL_MARGIN := 3.0
# The player's feet hover this much above the floor on arrival (like the
# arena's starting position), physics settles them on the next step.
const ARRIVAL_HEIGHT := 0.05

@export var rules: QuicksandRules = preload("res://data/run/standard_quicksand_rules.tres")
# Empty = DEFAULT_AREAS (surface + cistern). Order does not matter; ids must
# be unique (the first one wins).
@export var area_definitions: Array[AreaDefinition] = []
@export var home_area_id: StringName = &"surface"

var model: AreaTravelModel
var current: AreaDefinition
var current_visual: Node3D
var portal: Node3D
# Validation hook: the next instantiate_visual() call fails (no engine
# error is printed, exactly like a missing scene would be handled).
var debug_fail_next_load := false

# Diagnostics (validation and the debug inspector; never read by gameplay).
var visuals_loaded: int = 0
var visuals_freed: int = 0
var load_failures: int = 0
var channel_cues: int = 0
var used_fallback_floor := false

var _definitions: Dictionary = {}
var _player: Node3D
var _fallback_map: MapDefinition
var _portal_style_key: String = ""

@onready var area_root: Node3D = $AreaRoot


func configure(player: Node3D, fallback_map: MapDefinition, seed_value: int = 0) -> void:
	# Called once by the Arena's _ready(). seed_value 0 randomizes (arena convention).
	_player = player
	_fallback_map = fallback_map
	_definitions.clear()
	var sources: Array[AreaDefinition] = area_definitions if not area_definitions.is_empty() else DEFAULT_AREAS
	for source in sources:
		if source == null:
			continue
		var definition := source.sanitized()
		if not _definitions.has(definition.id):
			_definitions[definition.id] = definition
	if not _definitions.has(home_area_id):
		# Defensive: an unbounded home area without a scene (fallback floor).
		var home_default := AreaDefinition.new()
		home_default.id = home_area_id
		_definitions[home_area_id] = home_default.sanitized()
	model = AreaTravelModel.new(rules, home_area_id, seed_value)
	_build_portal()
	var home := get_definition(home_area_id)
	var visual := instantiate_visual(home)
	if visual == null:
		push_warning("AreaController: home area scene could not be loaded; using a fallback floor.")
		visual = _make_fallback_visual()
		used_fallback_floor = true
	activate(home, visual)


# ------------------------------------------------------------------ queries --

func get_definition(id: StringName) -> AreaDefinition:
	return _definitions.get(id, null)


func get_current_id() -> StringName:
	return current.id if current != null else home_area_id


func get_current_target() -> StringName:
	return model.get_portal_target(get_current_id()) if model != null else &""


func is_bounded() -> bool:
	return current != null and current.bounded


func get_bounds() -> Rect2:
	# Empty rect = unbounded (see AreaBounds).
	return current.bounds if is_bounded() else Rect2()


func get_map() -> MapDefinition:
	if current != null and current.map != null:
		return current.map
	return _fallback_map


func get_music_cue() -> StringName:
	if current != null and current.music_cue != &"":
		return current.music_cue
	var map_value := get_map()
	return map_value.music_cue if map_value != null else &""


func is_oasis_allowed() -> bool:
	return current == null or current.oasis_allowed


func get_display_name(id: StringName = &"") -> String:
	var definition := get_definition(id if id != &"" else get_current_id())
	return definition.display_name if definition != null else ""


func get_portal_point() -> Variant:
	# The current area's portal (Vector3) or null.
	if model == null:
		return null
	return model.get_portal_position(get_current_id())


func is_player_in_portal() -> bool:
	var point: Variant = get_portal_point()
	if not (point is Vector3) or not is_instance_valid(_player):
		return false
	var center: Vector3 = point
	var feet := _player.global_position
	var radius := model.rules.portal_radius
	return Vector2(feet.x - center.x, feet.z - center.z).length_squared() <= radius * radius


func get_distance_to_portal() -> float:
	var point: Variant = get_portal_point()
	if not (point is Vector3) or not is_instance_valid(_player):
		return -1.0
	var center: Vector3 = point
	return Vector2(_player.global_position.x - center.x, _player.global_position.z - center.z).length()


func area_root_child_count() -> int:
	return area_root.get_child_count() if area_root != null else 0


func get_hud_state(external_reason: StringName) -> Dictionary:
	# Plain data for RunHUD.update_portal(); formatting stays in the HUD.
	var id := get_current_id()
	var has_portal := model != null and model.has_portal(id)
	var target := get_current_target()
	return {
		"visible": has_portal,
		"label": current.portal_label if current != null else "PORTAL",
		"style": current.portal_style if current != null else &"quicksand",
		"target_name": get_display_name(target) if target != &"" else "",
		"state": model.get_portal_state(id) if model != null else 0,
		"forming_remaining": model.get_forming_remaining(id) if model != null else 0.0,
		"distance": get_distance_to_portal(),
		"inside": is_player_in_portal(),
		"progress": model.get_channel_ratio() if model != null else 0.0,
		"block": model.get_block_reason(id, external_reason) if has_portal else &"",
		"cooldown": model.cooldown_remaining if model != null else 0.0,
	}


# ------------------------------------------------------------------ advance --

func advance(delta: float) -> StringName:
	# One PLAYING frame: model clocks, portal placement on discovery and the
	# portal animation. Returns the model event (the arena toasts on it).
	if model == null:
		return AreaTravelModel.EVENT_NONE
	var event := model.advance(delta, get_current_id())
	if event == AreaTravelModel.EVENT_DISCOVERED:
		if _place_discovered_portal():
			GameAudio.play_sfx(&"quicksand_form")
			_refresh_portal_node()
		else:
			model.decline_discovery()
			event = AreaTravelModel.EVENT_NONE
	if is_instance_valid(portal):
		portal.advance(delta)
	return event


func advance_channel(delta: float, external_reason: StringName) -> StringName:
	# Physics step, PLAYING only, after the contact poll (see ARENA CONTRACT).
	if model == null:
		return AreaTravelModel.EVENT_NONE
	var event := model.advance_channel(delta, get_current_id(), is_player_in_portal(), external_reason)
	if event == AreaTravelModel.EVENT_CHANNEL_STARTED:
		channel_cues += 1
		GameAudio.play_sfx(&"portal_channel")
	if is_instance_valid(portal):
		portal.set_progress(model.get_channel_ratio())
	return event


func interrupt_channel() -> void:
	# An ACCEPTED hit (shared contact pipeline) resets the channel.
	if model != null and model.interrupt() and is_instance_valid(portal):
		portal.set_progress(0.0)


func update_portal_visual(external_reason: StringName, sealed_caption: String = "") -> void:
	# Phase of the ONE portal node for the current area (every PLAYING frame).
	# `sealed_caption` is supplied by the run when an encounter seals this
	# portal (for example the cistern trial's "RETURN - SEALED"); this node
	# never knows which area or encounter that is.
	if not is_instance_valid(portal) or model == null:
		return
	var id := get_current_id()
	# Captions are English source messages; the portal's Label3D
	# translates them automatically (and again on a language change).
	portal.set_caption(sealed_caption if not sealed_caption.is_empty() else current.portal_label)
	if not model.has_portal(id):
		portal.set_phase(PORTAL_SCRIPT.Phase.HIDDEN)
		return
	if model.get_portal_state(id) == AreaTravelModel.PortalState.FORMING:
		var ratio := 1.0 - model.get_forming_remaining(id) / maxf(model.rules.forming_seconds, 0.001)
		portal.set_phase(PORTAL_SCRIPT.Phase.FORMING, ratio)
	elif model.get_block_reason(id, external_reason) == AreaTravelModel.BLOCK_NONE:
		portal.set_phase(PORTAL_SCRIPT.Phase.OPEN)
	else:
		portal.set_phase(PORTAL_SCRIPT.Phase.DORMANT)


# ------------------------------------------------------------------- travel --

func instantiate_visual(definition: AreaDefinition) -> Node3D:
	# Load + instantiate the area's visual scene WITHOUT touching the tree.
	# null = failed (see FAILURE SAFETY); nothing has changed then.
	if debug_fail_next_load:
		debug_fail_next_load = false
		load_failures += 1
		return null
	if definition == null or definition.visual_scene_path == "" \
			or not ResourceLoader.exists(definition.visual_scene_path):
		load_failures += 1
		return null
	var packed := load(definition.visual_scene_path) as PackedScene
	if packed == null:
		load_failures += 1
		return null
	var instance := packed.instantiate()
	if instance == null:
		load_failures += 1
		return null
	if not (instance is Node3D) or not instance.has_method("bind_area"):
		instance.free()
		load_failures += 1
		return null
	return instance as Node3D


func activate(definition: AreaDefinition, visual: Node3D) -> void:
	# The point of no return of a swap: the old visual leaves AreaRoot at once
	# (remove_child, then queue_free), the new one is bound and added, so
	# AreaRoot always holds exactly ONE visual scene. A fixed portal of the
	# new area is registered the first time; the ONE portal node is moved.
	if current_visual != null and is_instance_valid(current_visual):
		if current_visual.get_parent() == area_root:
			area_root.remove_child(current_visual)
		current_visual.queue_free()
		visuals_freed += 1
	visual.call("bind_area", definition, _player)
	area_root.add_child(visual)
	current_visual = visual
	current = definition
	visuals_loaded += 1
	if model != null:
		model.current_area = definition.id
		if definition.portal_fixed:
			model.ensure_fixed_portal(definition.id, definition.portal_point, definition.portal_target)
	_refresh_portal_node()


func compute_arrival(target: AreaDefinition) -> Vector3:
	# Where the player lands in `target`: its fixed arrival point, else the
	# destination portal + arrival_distance towards the camera (+Z). Always
	# at least arrival_distance (>= 4 m) from the destination portal so the
	# traveller never lands inside it, and inside bounded rooms.
	var portal_point: Variant = model.get_portal_position(target.id) if model != null else null
	if not (portal_point is Vector3) and target.portal_fixed:
		portal_point = target.portal_point
	var distance := model.rules.arrival_distance if model != null else QuicksandRules.HARD_MIN_ARRIVAL_DISTANCE
	var point := Vector3(0.0, target.floor_y, 0.0)
	if target.has_arrival_point:
		point = target.arrival_point
	elif portal_point is Vector3:
		point = (portal_point as Vector3) + Vector3(0.0, 0.0, distance)
	point.y = target.floor_y
	if target.bounded:
		point = AreaBounds.clamp_point(target.bounds, point, ARRIVAL_WALL_MARGIN)
	if portal_point is Vector3:
		var center: Vector3 = portal_point
		center.y = target.floor_y
		var away := Vector3(point.x - center.x, 0.0, point.z - center.z)
		if away.length() < distance:
			if away.length_squared() < 0.0001:
				away = Vector3(0.0, 0.0, 1.0)
			point = center + away.normalized() * distance
			if target.bounded and not AreaBounds.contains(target.bounds, point, ARRIVAL_WALL_MARGIN):
				point = AreaBounds.best_ring_point(target.bounds, center, distance, ARRIVAL_WALL_MARGIN, PI * 0.5)
	point.y = target.floor_y + ARRIVAL_HEIGHT
	return point


func find_safe_point_near(anchor: Vector3, radius: float, margin: float = AreaBounds.DEFAULT_MARGIN) -> Vector3:
	# A walkable point about `radius` from anchor inside the current bounds
	# (the carried rescue cure lands here). Unbounded: anchor + radius south.
	var point := anchor + Vector3(radius, 0.0, 0.0)
	if is_bounded():
		point = AreaBounds.best_ring_point(current.bounds, anchor, radius, margin, 0.0)
	point.y = current.floor_y if current != null else anchor.y
	return point


func complete_travel(to_id: StringName) -> void:
	if model != null:
		model.complete_travel(to_id)
	if is_instance_valid(portal):
		portal.set_progress(0.0)


func fail_travel(target_id: StringName) -> void:
	# The home area is never closed for good (the player could otherwise be
	# kept away from it forever); any other failed destination is.
	if model != null:
		model.fail_travel(target_id, target_id != home_area_id)
	if is_instance_valid(portal):
		portal.set_progress(0.0)


func set_travel_enabled(enabled: bool) -> void:
	# RunModePolicy.optional_events, once by Arena._ready(). Disabled: the run
	# never discovers, places, shows or channels a portal (AreaTravelModel
	# travel_enabled), so it never leaves the home area.
	if enabled or model == null:
		return
	model.disable_travel()
	_refresh_portal_node()


func is_travel_enabled() -> bool:
	return model != null and model.travel_enabled


# ------------------------------------------------------------------- debug --

func debug_discover_now() -> void:
	# Preview hook: the next PLAYING frame on the home area places the portal.
	if model != null:
		model.force_discovery_due()


func debug_open_now() -> void:
	if model != null:
		model.open_now(get_current_id())


# ---------------------------------------------------------------- internals --

func _place_discovered_portal() -> bool:
	if not is_instance_valid(_player) or not _player.is_inside_tree() or current == null:
		return false
	var feet := _player.global_position
	var margin := model.rules.portal_radius + AreaBounds.DEFAULT_MARGIN
	for _attempt in range(PLACEMENT_TRIES):
		var offset := model.roll_portal_offset()
		var point := Vector3(feet.x + offset.x, current.floor_y, feet.z + offset.z)
		if AreaBounds.contains(get_bounds(), point, margin):
			return model.place_portal(current.id, point, current.portal_target, true)
	return false


func _build_portal() -> void:
	if is_instance_valid(portal):
		return
	portal = PORTAL_SCRIPT.new()
	portal.name = "Portal"
	add_child(portal)


func _refresh_portal_node() -> void:
	# Re-style only when the style/label/radius changes (an area swap), then
	# move the node to the current area's remembered portal position.
	if not is_instance_valid(portal) or current == null or model == null:
		return
	var key := "%s|%s|%.2f" % [current.portal_style, current.portal_label, model.rules.portal_radius]
	if key != _portal_style_key:
		_portal_style_key = key
		portal.configure(current.portal_style, model.rules.portal_radius, current.portal_label)
	var point: Variant = get_portal_point()
	if point is Vector3:
		portal.global_position = point
		update_portal_visual(AreaTravelModel.BLOCK_NONE)
	else:
		portal.set_phase(PORTAL_SCRIPT.Phase.HIDDEN)


func _make_fallback_visual() -> Node3D:
	# Emergency floor (only if the home scene failed at startup): a large
	# static plane on world layer 1 and a light, using the area visual script
	# so the normal bind/activate path applies.
	var visual: Node3D = AREA_VISUAL_SCRIPT.new()
	visual.name = "FallbackArea"
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(4000.0, 0.4, 4000.0)
	shape.shape = box
	shape.position.y = -0.2
	body.add_child(shape)
	var mesh_instance := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(4000.0, 4000.0)
	mesh_instance.mesh = plane
	body.add_child(mesh_instance)
	visual.add_child(body)
	var light := DirectionalLight3D.new()
	light.rotation = Vector3(deg_to_rad(-55.0), deg_to_rad(30.0), 0.0)
	visual.add_child(light)
	return visual
