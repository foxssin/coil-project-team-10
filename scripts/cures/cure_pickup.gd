extends Area3D

# ---------------------------------------------------------------------------
# A physical cure lying on the ground.
#
# WHO DOES WHAT
# The run's CureController creates pickups (dropped by killed enemies, see
# cure_controller.gd CURE DROPS), keeps them under the arena's Pickups node,
# and is the ONLY code that decides whether one is collected. This node just:
#   - builds its own small trigger shape and visuals in _ready();
#   - reports whether the player overlaps it (is_touching());
#   - ages when the controller calls advance(delta) and says when it expired;
#   - removes itself exactly once through consume().
#
# WHY THE CONTROLLER POLLS INSTEAD OF REACTING TO body_entered
# body_entered fires once per entry. A player who stands on a cure while the
# inventory is full must still get it the moment a slot frees up (a hit used
# a carried cure), without stepping off and on again. Polling the overlap in
# the arena's physics step covers both cases with ONE code path, never runs
# while the game is paused, and cannot deliver a stale or doubled callback
# after the pickup was consumed (consume() sets `consumed` first).
#
# LIFETIME
# Age only grows inside advance(), which is called only while the run is
# PLAYING, so cures do not rot behind the pause menu or an upgrade modal.
# The last BLINK_SECONDS blink as a warning. A rescue cure (dropped by the
# rescue carrier) is larger, brighter and lives longer than any infection.
#
# SOURCE (cure economy)
# Every pickup remembers WHY it exists: &"normal" (random kill drop),
# &"boss" (guaranteed boss reward), &"rescue" (rescue carrier), or
# &"challenge" (one-time cistern trial reward), the
# CureEconomyModel.SOURCE_* values. The controller uses it to count ordinary
# cures against their own ground cap and to attribute spawn/pickup/expiry
# statistics. It never changes after configure(). Older callers that pass
# no source get &"rescue" for a rescue pickup and &"normal" otherwise.
# ---------------------------------------------------------------------------

const CURE_COLOR := Color(0.35, 1.0, 0.45)
const RESCUE_COLOR := Color(0.75, 1.0, 0.3)
const TRIGGER_RADIUS := 0.75
const TRIGGER_HEIGHT := 0.6
const BLINK_SECONDS := 4.0

var lifetime: float = 20.0
var age: float = 0.0
var is_rescue := false
# See SOURCE above.
var source: StringName = &"normal"
# Set by consume(); a consumed pickup is never collected or counted again.
var consumed := false
# AREA PRESENCE (area travel). Every pickup is tagged with the area it was
# dropped in. Pickups are global run objects (the cap of 4 and the
# ordinary cap of 2 count ALL of them, and their lifetime keeps ageing in
# every PLAYING frame), but only those of the CURRENT area are present:
# visible and collectable. set_area_presence(false) hides the pickup and
# makes is_touching() false at once (monitoring is switched off deferred as
# well), so a hidden cure of another area can never be collected, shown or
# pointed at. The carried rescue cure is re-tagged instead (see
# CureController.carry_rescue_pickup).
var area_id: StringName = &""
var present := true
var _visual: Node3D


func configure(seconds: float, rescue: bool, source_value: StringName = &"") -> void:
	# Call before add_child().
	lifetime = maxf(0.5, seconds)
	is_rescue = rescue
	if source_value != &"":
		source = source_value
	else:
		source = &"rescue" if rescue else &"normal"


func _ready() -> void:
	# Detect only the player body (layer 2); nothing needs to detect this.
	collision_layer = 0
	collision_mask = 2
	monitorable = false
	var shape := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = TRIGGER_RADIUS
	shape.shape = sphere
	shape.position.y = TRIGGER_HEIGHT
	add_child(shape)
	_build_visual()


func _build_visual() -> void:
	# A glowing cross (the same symbol as the rescue carrier's beacon) on a
	# flat disc, so a cure is readable from the tilted camera at a glance.
	_visual = Node3D.new()
	add_child(_visual)
	var color := RESCUE_COLOR if is_rescue else CURE_COLOR
	var scale_factor := 1.35 if is_rescue else 1.0
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	for size in [Vector3(0.7, 0.22, 0.22), Vector3(0.22, 0.7, 0.22)]:
		var bar := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = size * scale_factor
		box.material = material
		bar.mesh = box
		bar.position.y = 0.75
		bar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_visual.add_child(bar)
	var disc := MeshInstance3D.new()
	var cylinder := CylinderMesh.new()
	cylinder.top_radius = 0.6 * scale_factor
	cylinder.bottom_radius = 0.6 * scale_factor
	cylinder.height = 0.04
	var disc_material := StandardMaterial3D.new()
	disc_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	disc_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	disc_material.albedo_color = Color(color.r, color.g, color.b, 0.35)
	cylinder.material = disc_material
	disc.mesh = cylinder
	disc.position.y = 0.05
	disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(disc)


func advance(delta: float) -> bool:
	# Ages the pickup and animates it. Returns true once it has expired; the
	# controller then frees it. Animation is derived from age, so it freezes
	# with the run exactly like the lifetime does.
	if consumed:
		return false
	age += maxf(0.0, delta)
	if _visual != null:
		_visual.rotation.y = age * 2.0
		_visual.position.y = 0.12 * sin(age * 3.0)
		var left := lifetime - age
		# Blink 6 times per second during the last BLINK_SECONDS.
		_visual.visible = left > BLINK_SECONDS or fmod(age * 6.0, 1.0) < 0.6
	return age >= lifetime


func is_touching(body: Node3D) -> bool:
	# Physics overlap with the player. A brand-new pickup reports nothing
	# until the next physics step has updated its overlaps.
	if consumed or not present or body == null or not monitoring:
		return false
	return overlaps_body(body)


func set_area_presence(value: bool) -> void:
	# See AREA PRESENCE. Visibility of the whole pickup (its
	# blink animation only toggles a child) plus the overlap switch.
	present = value
	visible = value
	if not consumed:
		set_deferred("monitoring", value)


func consume() -> void:
	# The single exit for a collected or expired pickup. The flag is set
	# first, so even a second call in the same frame changes nothing.
	if consumed:
		return
	consumed = true
	# Monitoring changes must be deferred if physics is flushing queries.
	set_deferred("monitoring", false)
	queue_free()
