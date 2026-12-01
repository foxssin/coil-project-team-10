extends Node3D

# ---------------------------------------------------------------------------
# One temporary infectious ground hazard (package 2), e.g. the puddle a
# Bloated Zombie leaves when it dies.
#
# WHO DOES WHAT
# HazardField (scripts/hazards/hazard_field.gd) creates, advances, evicts
# and frees these nodes. The Arena's contact poll asks the field for a
# hazard under the player and then judges the hit with the SAME code as a
# zombie bite (Arena._try_contact_hit -> RunState.register_hit), so global
# hit immunity, Sand Step protection and the cures-before-contact order
# apply automatically. This node itself never damages anything; it only:
#   - shows its warning, active and fading looks;
#   - answers contains_point() (a horizontal circle test) and can_infect();
#   - ages when the field calls advance(delta) and reports phase changes.
#
# PHASES (a tiny state machine, all time is ACTIVE play time)
#   WARNING  definition.warning_seconds (0.6 s): an outline ring at the exact
#            radius blinks and an inner disc grows towards it. Harmless.
#   ACTIVE   definition.active_seconds: full disc with rising bubbles. Infects.
#   FADING   definition.fade_seconds: everything fades out. Harmless.
#   DONE     the field frees the node.
# evict() (the field's cap policy) jumps straight to a short FADING.
#
# WHY NO TIMERS, TWEENS OR AREA3D
# advance() is only called by HazardField.advance(), which the Arena calls
# only while PLAYING, so pause menus, upgrade modals and result screens
# freeze the warning, the lifetime, the bubbles and the fade together, and
# no callback can fire after a run ended. A geometric circle test needs no
# physics query flush and works the same in every physics step.
# ---------------------------------------------------------------------------

enum Phase { WARNING, ACTIVE, FADING, DONE }

# Events returned by advance().
const EVENT_NONE := &""
const EVENT_ACTIVATED := &"activated"
const EVENT_DONE := &"done"
# Eviction fades faster than a natural expiry.
const EVICT_FADE_SECONDS := 0.25
const BUBBLE_COUNT := 4

var definition: HazardDefinition
var phase: Phase = Phase.WARNING
# Seconds spent in the current phase and in total.
var phase_time: float = 0.0
var age: float = 0.0
var evicted := false
# Creation order inside the field (smaller = older), used for eviction.
var spawn_order: int = 0
var _fade_seconds: float = 0.6

var _disc: MeshInstance3D
var _ring: MeshInstance3D
var _disc_material: StandardMaterial3D
var _ring_material: StandardMaterial3D
var _bubbles: Array[MeshInstance3D] = []


func configure(source: HazardDefinition, order: int) -> void:
	# Call before add_child(). Always works on a sanitized copy.
	definition = (source if source != null else HazardDefinition.new()).sanitized()
	spawn_order = order
	_fade_seconds = definition.fade_seconds


func _ready() -> void:
	if definition == null:
		configure(null, 0)
	add_to_group(&"hazards")
	_build_visual()
	_update_visual()


func is_active() -> bool:
	return phase == Phase.ACTIVE


func is_live() -> bool:
	# Counts towards the per-kind cap (WARNING or ACTIVE, not fading).
	return phase == Phase.WARNING or phase == Phase.ACTIVE


func can_infect() -> bool:
	# The Arena's contact judge asks every infection source this question.
	return phase == Phase.ACTIVE and not evicted and is_inside_tree()


func contains_point(point: Vector3) -> bool:
	# Horizontal distance from the centre, see HazardDefinition.contact_margin.
	var offset := Vector2(point.x - global_position.x, point.z - global_position.z)
	var reach := definition.radius + definition.contact_margin
	return offset.length_squared() <= reach * reach


func advance(delta: float) -> StringName:
	# Called by HazardField while PLAYING. Returns EVENT_ACTIVATED on the
	# WARNING -> ACTIVE step and EVENT_DONE once fully faded (the field then
	# frees this node). A long frame may cross several phases; the loop is
	# bounded because every phase has a positive length.
	if phase == Phase.DONE or not is_finite(delta) or delta <= 0.0:
		return EVENT_NONE
	age += delta
	phase_time += delta
	var event := EVENT_NONE
	var guard := 0
	while guard < 4:
		guard += 1
		if phase == Phase.WARNING and phase_time >= definition.warning_seconds:
			phase_time -= definition.warning_seconds
			phase = Phase.ACTIVE
			event = EVENT_ACTIVATED
		elif phase == Phase.ACTIVE and phase_time >= definition.active_seconds:
			phase_time -= definition.active_seconds
			phase = Phase.FADING
		elif phase == Phase.FADING and phase_time >= _fade_seconds:
			phase = Phase.DONE
			event = EVENT_DONE
			break
		else:
			break
	_update_visual()
	return event


func evict() -> void:
	# Cap policy: stop infecting now and fade out quickly. Safe to repeat.
	if phase == Phase.DONE or phase == Phase.FADING:
		evicted = true
		return
	evicted = true
	phase = Phase.FADING
	phase_time = 0.0
	_fade_seconds = minf(EVICT_FADE_SECONDS, definition.fade_seconds)
	_update_visual()


# ------------------------------------------------------------------ visuals --

func _build_visual() -> void:
	# Private, unshaded, translucent materials (freed with this node).
	var color := definition.color
	_disc_material = _make_material(Color(color.r, color.g, color.b, 0.5))
	_ring_material = _make_material(Color(minf(color.r + 0.4, 1.0), minf(color.g + 0.15, 1.0), color.b, 0.9))
	_disc = MeshInstance3D.new()
	_disc.name = "Disc"
	var cylinder := CylinderMesh.new()
	cylinder.top_radius = definition.radius
	cylinder.bottom_radius = definition.radius
	cylinder.height = 0.02
	cylinder.radial_segments = 32
	_disc.mesh = cylinder
	_disc.material_override = _disc_material
	_disc.position.y = 0.03
	_disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_disc)
	# The outline ring sits exactly on the infecting radius.
	_ring = MeshInstance3D.new()
	_ring.name = "Ring"
	var torus := TorusMesh.new()
	torus.inner_radius = maxf(0.05, definition.radius - 0.1)
	torus.outer_radius = definition.radius
	torus.rings = 32
	_ring.mesh = torus
	_ring.material_override = _ring_material
	_ring.position.y = 0.05
	_ring.scale = Vector3(1.0, 0.25, 1.0)
	_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_ring)
	# A few bubbles that rise and pop while ACTIVE (shared bubble material).
	var bubble_material := _make_material(Color(minf(color.r + 0.25, 1.0), 1.0, minf(color.b + 0.2, 1.0), 0.8))
	for index in range(BUBBLE_COUNT):
		var bubble := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 0.09
		sphere.height = 0.18
		bubble.mesh = sphere
		bubble.material_override = bubble_material
		var angle := TAU * float(index) / float(BUBBLE_COUNT) + 0.6
		var distance := definition.radius * (0.3 + 0.15 * float(index % 2))
		bubble.position = Vector3(cos(angle) * distance, 0.05, sin(angle) * distance)
		bubble.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(bubble)
		_bubbles.append(bubble)


static func _make_material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = color
	return material


func _update_visual() -> void:
	# Derived from phase and phase_time only, so it freezes with the run.
	if _disc == null:
		return
	match phase:
		Phase.WARNING:
			var progress := clampf(phase_time / definition.warning_seconds, 0.0, 1.0)
			# The disc grows towards the real radius; the ring blinks at 8 Hz
			# on the final radius, so "where" and "when" are both readable.
			var grow := lerpf(0.2, 1.0, progress)
			_disc.scale = Vector3(grow, 1.0, grow)
			_disc_material.albedo_color.a = 0.25
			_ring.visible = true
			_ring_material.albedo_color.a = 0.95 if fmod(phase_time * 8.0, 1.0) < 0.55 else 0.35
			_set_bubbles_visible(false)
		Phase.ACTIVE:
			_disc.scale = Vector3.ONE
			_disc_material.albedo_color.a = 0.55
			_ring.visible = true
			_ring_material.albedo_color.a = 0.6
			_set_bubbles_visible(true)
			for index in range(_bubbles.size()):
				# Each bubble rises 0.25 m over its own 0.9 s cycle and resets.
				var cycle := fmod(age * 1.1 + float(index) * 0.27, 1.0)
				var bubble := _bubbles[index]
				bubble.position.y = 0.05 + cycle * 0.25
				bubble.scale = Vector3.ONE * (0.5 + cycle)
		Phase.FADING, Phase.DONE:
			var left := 1.0 - clampf(phase_time / maxf(_fade_seconds, 0.001), 0.0, 1.0)
			_disc_material.albedo_color.a = 0.55 * left
			_ring_material.albedo_color.a = 0.6 * left
			_set_bubbles_visible(false)


func _set_bubbles_visible(value: bool) -> void:
	for bubble in _bubbles:
		bubble.visible = value
