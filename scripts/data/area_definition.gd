class_name AreaDefinition
extends Resource

# ---------------------------------------------------------------------------
# AreaDefinition: everything the run needs to know about ONE area of the
# area-travel system (surface, Sunken Cistern).
#
# THE ARCHITECTURE IN ONE PARAGRAPH
# A run keeps ONE live Arena with ONE Player, ONE HUD and every per-run model
# (RunState, UpgradeState, CureEconomyModel, BlessingState, BossSchedule,
# SpawnBudget, OasisRewardModel ...). Travelling to another area does NOT
# reload arena.tscn. Instead the AreaController swaps the area's VISUAL SCENE
# inside its AreaRoot container (exactly one visual scene lives there) and
# tells the long-lived systems about the new rules: the SpawnDirector gets the
# area's MapDefinition and bounds, the BossDirector the music cue and bounds,
# the OasisField whether oases are allowed here, GameAudio the area music.
# Because the models are the SAME objects before and after a swap, nothing
# needs to be serialized to "carry" the run. (Saving to disk is a separate,
# unimplemented topic.)
#
# FIELDS
#   id                 stable StringName used by the travel model and pickups
#                      (&"surface", &"cistern"); never shown to the player
#   display_name       arrival toast / HUD text ("The Sunken Cistern")
#   visual_scene_path  .tscn whose root uses scripts/areas/area_visual.gd (or a
#                      script extending it). It owns ground, light, environment
#                      and decoration and is loaded when the area is entered.
#                      A missing/broken scene makes the travel FAIL SAFELY
#                      (rollback, see Arena AREA TRAVEL).
#   map                spawn stages + map music for this area. Empty = the
#                      Arena's own `map` export (the surface uses that, so an
#                      inherited arena scene can still swap the desert map).
#   music_cue          overrides map.music_cue when not empty
#   bounded / bounds   a closed room: Rect2 on the world X/Z plane
#                      (position.x = min X, position.y = min Z). Every spawn,
#                      arrival, boss warning/emergence and cure placement is
#                      kept inside it (see AreaBounds). Unbounded = the
#                      endless desert plane.
#   oasis_allowed      false: no NEW oasis rolls here and an existing oasis of
#                      another area is hidden and cannot be used
#   portal_fixed       true: this area's ONE portal stands at portal_point and
#                      is open from the first visit (the cistern stairs).
#                      false: the portal is DISCOVERED during play (the
#                      surface quicksand, see QuicksandRules).
#   portal_target      area id the portal of this area leads to
#   portal_style       &"quicksand" (sinking swirl) or &"stairs" (exit rift)
#   portal_label       HUD / locator name ("QUICKSAND", "RETURN")
#   arrival_point      where the player lands when ENTERING this area through
#                      a fixed layout (used when has_arrival_point is true);
#                      otherwise the arrival is computed next to the portal
#
# EXTENSION POINT
# A third area is a new .tres + a visual scene + (optionally) a MapDefinition,
# added to AreaController.area_definitions. No arena or gameplay code needs to
# be copied. (The prototype deliberately ships only two areas.)
# ---------------------------------------------------------------------------

@export var id: StringName = &"area"
@export var display_name: String = "Area"
@export_file("*.tscn") var visual_scene_path: String = ""
@export var map: MapDefinition
@export var music_cue: StringName = &""

@export_group("Bounds")
@export var bounded: bool = false
@export var bounds: Rect2 = Rect2()
@export var floor_y: float = 0.0

@export_group("Rules")
@export var oasis_allowed: bool = true

@export_group("Portal")
@export var portal_fixed: bool = false
@export var portal_point: Vector3 = Vector3.ZERO
@export var portal_target: StringName = &""
@export var portal_style: StringName = &"quicksand"
@export var portal_label: String = "PORTAL"

@export_group("Arrival")
@export var has_arrival_point: bool = false
@export var arrival_point: Vector3 = Vector3.ZERO

# A room smaller than this cannot hold a fair fight; sanitized() grows it.
const MIN_BOUNDED_SIZE := 30.0


func sanitized() -> AreaDefinition:
	# A defensive copy: finite numbers, a usable room size, an arrival point
	# and a fixed portal that lie INSIDE the bounds. The shared .tres stays
	# untouched (every AreaController works on its own copies).
	var copy := AreaDefinition.new()
	copy.id = id if id != &"" else &"area"
	copy.display_name = display_name
	copy.visual_scene_path = visual_scene_path
	copy.map = map
	copy.music_cue = music_cue
	copy.bounded = bounded
	copy.floor_y = floor_y if is_finite(floor_y) else 0.0
	copy.oasis_allowed = oasis_allowed
	copy.portal_fixed = portal_fixed
	copy.portal_target = portal_target
	copy.portal_style = portal_style if portal_style != &"" else &"quicksand"
	copy.portal_label = portal_label
	copy.has_arrival_point = has_arrival_point
	var rect := bounds
	if not (is_finite(rect.position.x) and is_finite(rect.position.y) and is_finite(rect.size.x) and is_finite(rect.size.y)):
		rect = Rect2()
	rect = rect.abs()
	if bounded:
		rect.size = Vector2(maxf(rect.size.x, MIN_BOUNDED_SIZE), maxf(rect.size.y, MIN_BOUNDED_SIZE))
	copy.bounds = rect
	copy.portal_point = _clean_point(portal_point, copy)
	copy.arrival_point = _clean_point(arrival_point, copy)
	return copy


static func _clean_point(point: Vector3, area: AreaDefinition) -> Vector3:
	if not point.is_finite():
		point = Vector3.ZERO
	point.y = area.floor_y
	if area.bounded:
		point = AreaBounds.clamp_point(area.bounds, point, AreaBounds.DEFAULT_MARGIN)
	return point
