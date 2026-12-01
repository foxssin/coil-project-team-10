extends Node3D

# ---------------------------------------------------------------------------
# The ONE portal node of the run (package 5): purely VISUAL plus the ring
# test. AreaController creates it once, re-styles and moves it when the
# current area changes, and frees it with the arena. Because only the
# CURRENT area's portal is ever shown, a single node is enough and portals
# can never stack (the travel model remembers every area's position).
#
# STYLES
#   &"quicksand"  the surface entrance: a dark, slowly rotating sand swirl
#                 inside a bright amber BOUNDARY ring (the ring's outer edge
#                 is exactly the portal radius = the channel rule) and a tall
#                 amber beacon. While FORMING it shows a pulsing red-orange
#                 warning ring that grows to the full radius over the 3 s
#                 warning; the swirl only darkens once it is usable.
#   &"stairs"     the cistern exit at the foot of the stairs: a gold/teal
#                 rift ring and beacon (the stairs and the sign are part of the
#                 cistern visual scene).
# PHASES (set_phase): FORMING, OPEN (usable), DORMANT (cooldown or blocked:
# dim and grey-ish, still visible so the player knows where it is).
# set_progress(ratio) fills the ring centre while the player channels.
# All animation is driven by advance(delta), which the controller only calls
# from PLAYING frames: it freezes with menus and the travel fade. No Timer,
# no Area3D, no tween.
# ---------------------------------------------------------------------------

enum Phase { HIDDEN, FORMING, OPEN, DORMANT }

const QUICKSAND_RING := Color(1.0, 0.78, 0.3)
const QUICKSAND_SWIRL := Color(0.32, 0.2, 0.1)
const FORMING_COLOR := Color(1.0, 0.32, 0.12)
const STAIRS_RING := Color(1.0, 0.86, 0.45)
const DORMANT_COLOR := Color(0.55, 0.52, 0.48)
const FILL_COLOR := Color(1.0, 0.92, 0.6)
const ARM_COUNT := 5

var radius: float = 1.8
var style: StringName = &"quicksand"
var phase: Phase = Phase.HIDDEN
var forming_ratio: float = 0.0
var progress: float = 0.0
var age: float = 0.0

var _swirl: Node3D
var _ring_material: StandardMaterial3D
var _swirl_material: StandardMaterial3D
var _beam_material: StandardMaterial3D
var _fill: MeshInstance3D
var _fill_material: StandardMaterial3D
var _warning: MeshInstance3D
var _warning_material: StandardMaterial3D
var _label: Label3D


func _ready() -> void:
	# World-anchored (never inherits a parent transform). configure() may
	# already have built the meshes before the node entered the tree.
	top_level = true
	visible = phase != Phase.HIDDEN
	if _ring_material == null:
		_build()


func configure(style_value: StringName, radius_value: float, label_text: String) -> void:
	# Re-style for the current area (called by the controller on every area
	# change). Rebuilds the meshes so the radius always matches the rule.
	style = style_value
	radius = maxf(0.5, radius_value)
	for child in get_children():
		remove_child(child)
		child.queue_free()
	_build()
	if _label != null:
		_label.text = label_text
	_refresh()


func set_caption(text: String) -> void:
	# A sealed return uses an in-world hint, never a side-panel status line.
	if _label != null:
		_label.text = text


func contains_point(point: Vector3) -> bool:
	# Horizontal distance from the centre; the player's CENTRE must be inside.
	var offset := Vector2(point.x - global_position.x, point.z - global_position.z)
	return offset.length_squared() <= radius * radius


func set_phase(value: Phase, forming_value: float = 0.0) -> void:
	phase = value
	forming_ratio = clampf(forming_value, 0.0, 1.0)
	visible = phase != Phase.HIDDEN
	_refresh()


func set_progress(value: float) -> void:
	progress = clampf(value, 0.0, 1.0)
	_refresh()


func advance(delta: float) -> void:
	if not is_finite(delta) or delta < 0.0:
		return
	age += delta
	if _swirl != null:
		# The swirl turns faster while it is usable and while channelling.
		var speed := 0.6 if phase == Phase.FORMING else (1.6 + 2.5 * progress)
		if phase == Phase.DORMANT:
			speed = 0.25
		_swirl.rotation.y = fmod(_swirl.rotation.y + speed * delta, TAU)
	_refresh()


# ------------------------------------------------------------------ visuals --

func _build() -> void:
	var ring_color := STAIRS_RING if style == &"stairs" else QUICKSAND_RING
	# Boundary ring: outer edge == radius (marker == rule).
	_ring_material = _material(Color(ring_color.r, ring_color.g, ring_color.b, 0.95))
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = maxf(0.05, radius - 0.2)
	torus.outer_radius = radius
	torus.rings = 48
	ring.mesh = torus
	ring.material_override = _ring_material
	ring.position.y = 0.08
	ring.scale = Vector3(1.0, 0.3, 1.0)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ring)
	# The swirl: a dark disc and rotating arms (quicksand) or a bright rift
	# disc (stairs).
	_swirl = Node3D.new()
	add_child(_swirl)
	var swirl_color := Color(0.15, 0.55, 0.6) if style == &"stairs" else QUICKSAND_SWIRL
	_swirl_material = _material(Color(swirl_color.r, swirl_color.g, swirl_color.b, 0.85))
	var disc := MeshInstance3D.new()
	var cylinder := CylinderMesh.new()
	cylinder.top_radius = radius * 0.94
	cylinder.bottom_radius = radius * 0.94
	cylinder.height = 0.02
	cylinder.radial_segments = 40
	disc.mesh = cylinder
	disc.material_override = _swirl_material
	disc.position.y = 0.04
	disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_swirl.add_child(disc)
	var arm_material := _material(Color(ring_color.r, ring_color.g, ring_color.b, 0.55))
	for index in range(ARM_COUNT):
		var arm := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.12, 0.02, radius * 0.8)
		arm.mesh = box
		arm.material_override = arm_material
		var angle := TAU * float(index) / float(ARM_COUNT)
		# Curved look: each arm is offset from the centre and twisted.
		arm.position = Vector3(cos(angle) * radius * 0.35, 0.06, sin(angle) * radius * 0.35)
		arm.rotation.y = -angle + 0.9
		arm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_swirl.add_child(arm)
	# Channel progress fill.
	_fill_material = _material(Color(FILL_COLOR.r, FILL_COLOR.g, FILL_COLOR.b, 0.5))
	_fill = MeshInstance3D.new()
	var fill_mesh := CylinderMesh.new()
	fill_mesh.top_radius = radius
	fill_mesh.bottom_radius = radius
	fill_mesh.height = 0.02
	fill_mesh.radial_segments = 40
	_fill.mesh = fill_mesh
	_fill.material_override = _fill_material
	_fill.position.y = 0.07
	_fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_fill.visible = false
	add_child(_fill)
	# Forming warning ring (grows to the full radius during the warning).
	_warning_material = _material(Color(FORMING_COLOR.r, FORMING_COLOR.g, FORMING_COLOR.b, 0.9))
	_warning = MeshInstance3D.new()
	var warning_torus := TorusMesh.new()
	warning_torus.inner_radius = maxf(0.05, radius - 0.12)
	warning_torus.outer_radius = radius + 0.08
	warning_torus.rings = 48
	_warning.mesh = warning_torus
	_warning.material_override = _warning_material
	_warning.position.y = 0.1
	_warning.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_warning.visible = false
	add_child(_warning)
	# Beacon visible from far away (the HUD arrow covers off-screen cases).
	_beam_material = _material(Color(ring_color.r, ring_color.g, ring_color.b, 0.2))
	var beam := MeshInstance3D.new()
	var column := CylinderMesh.new()
	column.top_radius = 0.2
	column.bottom_radius = 0.5
	column.height = 12.0
	beam.mesh = column
	beam.material_override = _beam_material
	beam.position.y = 6.0
	beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(beam)
	_label = Label3D.new()
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.font_size = 48
	_label.outline_size = 10
	_label.pixel_size = 0.012
	_label.modulate = ring_color
	_label.outline_modulate = Color(0.08, 0.05, 0.0)
	_label.no_depth_test = true
	_label.position.y = 2.6
	_label.text = "QUICKSAND" if style == &"quicksand" else "RETURN"
	add_child(_label)


func _refresh() -> void:
	if _ring_material == null:
		return
	var ring_color := STAIRS_RING if style == &"stairs" else QUICKSAND_RING
	match phase:
		Phase.FORMING:
			# Not usable yet: the warning ring pulses (4 Hz) and grows; the
			# boundary ring is faint so the player reads "not yet".
			var pulse := 0.5 + 0.5 * sin(age * TAU * 4.0)
			_warning.visible = true
			var grow := lerpf(0.35, 1.0, forming_ratio)
			_warning.scale = Vector3(grow, 0.3, grow)
			_warning_material.albedo_color.a = 0.45 + 0.5 * pulse
			_ring_material.albedo_color = Color(ring_color.r, ring_color.g, ring_color.b, 0.35)
			_swirl_material.albedo_color.a = 0.3 + 0.4 * forming_ratio
			_beam_material.albedo_color = Color(FORMING_COLOR.r, FORMING_COLOR.g, FORMING_COLOR.b, 0.12 + 0.12 * pulse)
		Phase.DORMANT:
			_warning.visible = false
			_ring_material.albedo_color = Color(DORMANT_COLOR.r, DORMANT_COLOR.g, DORMANT_COLOR.b, 0.7)
			_swirl_material.albedo_color.a = 0.45
			_beam_material.albedo_color = Color(DORMANT_COLOR.r, DORMANT_COLOR.g, DORMANT_COLOR.b, 0.1)
		_:
			_warning.visible = false
			var shine := 0.8 + 0.2 * sin(age * 3.0)
			_ring_material.albedo_color = Color(ring_color.r, ring_color.g, ring_color.b, 0.95 * shine)
			_swirl_material.albedo_color.a = 0.85
			_beam_material.albedo_color = Color(ring_color.r, ring_color.g, ring_color.b, 0.16 + 0.08 * sin(age * 1.7))
	_fill.visible = phase == Phase.OPEN and progress > 0.0
	var fill_scale := clampf(progress, 0.02, 1.0)
	_fill.scale = Vector3(fill_scale, 1.0, fill_scale)


static func _material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = color
	return material
