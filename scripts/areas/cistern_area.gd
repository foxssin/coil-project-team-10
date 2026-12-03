extends "res://scripts/areas/area_visual.gd"

# ---------------------------------------------------------------------------
# THE SUNKEN CISTERN: the first underground area, visual scene
# scenes/areas/cistern_area.tscn. Everything is code-built placeholder art
# (boxes, cylinders, planes, one small generated stone texture); no external
# assets, and the user's desert texture/portraits stay untouched.
#
# GEOMETRY COMES FROM THE AreaDefinition (single source of truth)
# The room is built from area.bounds (data/areas/cistern.tres: 96 x 72 m on
# the X/Z plane, centred far away from the desert origin so hidden surface
# objects can never overlap it). The SAME rect is what the SpawnDirector,
# BossDirector, AreaController and arena use to keep actors inside, so the
# walls and the placement rules can never disagree.
#
# WHAT IS WALKABLE / SOLID (world collision layer 1, like the desert tiles)
#   Floor      one StaticBody3D box covering the room plus the wall footprint
#              (top surface exactly at area.floor_y).
#   Walls      four StaticBody3D boxes, 2 m thick, WALL_COLLISION_HEIGHT tall,
#              whose INNER faces lie exactly on the rect edges. Player and
#              enemies (mask includes layer 1) cannot leave the room; bullets
#              (ray mask 1 | 4) stop at them.
# The VISIBLE wall heights differ from the collision: the south wall (between
# the tilted camera and the player) is only a low lip so it never hides the
# player, east/west are medium, the north wall is tall.
#
# COSMETIC ONLY (no collision, so AI steering is unaffected)
# Columns, shallow water pools and channels, rubble, the return stairs and the
# glowing rift, lamps. The ONE return portal node itself is owned by the
# AreaController (scripts/areas/quicksand_portal.gd), placed at
# area.portal_point at the foot of these stairs.
#
# LIGHT
# A WorldEnvironment (dark blue background, teal ambient light, light fog), a
# dim cool directional light without shadows and a few teal / warm omni
# lights. Freed with the scene, so the surface gets its old look back.
# ---------------------------------------------------------------------------

const FLOOR_COLOR := Color(0.24, 0.42, 0.46)
const FLOOR_LINE_COLOR := Color(0.13, 0.25, 0.29)
const WALL_COLOR := Color(0.16, 0.26, 0.31)
const COLUMN_COLOR := Color(0.36, 0.5, 0.52)
const WATER_COLOR := Color(0.18, 0.62, 0.72, 0.55)
const STAIR_COLOR := Color(0.55, 0.5, 0.38)
const RIFT_COLOR := Color(1.0, 0.82, 0.45)
const LAMP_COLOR := Color(0.35, 0.95, 0.9)
const WALL_THICKNESS := 2.0
const WALL_COLLISION_HEIGHT := 4.0
const TEXTURE_SIZE := 32
const TEXTURE_HALF := 16

var _water_materials: Array[StandardMaterial3D] = []
var _rift_material: StandardMaterial3D
var _clock: float = 0.0


func _ready() -> void:
	if area == null:
		# Opened on its own (F6/editor): a default room around the origin.
		area = AreaDefinition.new()
		area.bounded = true
		area.bounds = Rect2(-48.0, -36.0, 96.0, 72.0)
		area.portal_point = Vector3(0.0, 0.0, -26.0)
		area = area.sanitized()
	_build_environment()
	_build_floor_and_walls()
	_build_water()
	_build_columns()
	_build_stairs()
	_build_lamps()


func _process(delta: float) -> void:
	# Gentle water shimmer and a breathing rift glow. Pausable: freezes with
	# menus and the travel fade like every other visual.
	_clock += delta
	var shimmer := 0.5 + 0.08 * sin(_clock * 1.7)
	for material in _water_materials:
		material.albedo_color.a = shimmer
	if _rift_material != null:
		_rift_material.emission_energy_multiplier = 1.6 + 0.5 * sin(_clock * 2.3)


# ------------------------------------------------------------------ builders --

func _build_environment() -> void:
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.02, 0.04, 0.06)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.3, 0.52, 0.58)
	environment.ambient_light_energy = 0.75
	environment.fog_enabled = true
	environment.fog_light_color = Color(0.08, 0.16, 0.2)
	environment.fog_density = 0.008
	var world := WorldEnvironment.new()
	world.name = "CisternEnvironment"
	world.environment = environment
	add_child(world)
	var light := DirectionalLight3D.new()
	light.name = "CisternLight"
	light.light_color = Color(0.6, 0.85, 0.95)
	light.light_energy = 0.45
	light.shadow_enabled = false
	light.rotation = Vector3(deg_to_rad(-60.0), deg_to_rad(25.0), 0.0)
	add_child(light)


func _build_floor_and_walls() -> void:
	var rect := area.bounds
	var floor_y := area.floor_y
	var center := Vector3(rect.get_center().x, floor_y, rect.get_center().y)
	# Floor collision: covers the room AND the wall footprint.
	var floor_body := StaticBody3D.new()
	floor_body.name = "CisternFloor"
	add_child(floor_body)
	floor_body.position = center + Vector3(0.0, -0.2, 0.0)
	var floor_shape := CollisionShape3D.new()
	var floor_box := BoxShape3D.new()
	floor_box.size = Vector3(rect.size.x + WALL_THICKNESS * 4.0, 0.4, rect.size.y + WALL_THICKNESS * 4.0)
	floor_shape.shape = floor_box
	floor_body.add_child(floor_shape)
	# Visible stone floor: a tiled, generated texture (nearest filtering for
	# the retro look), one tile per 4 m.
	var floor_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(rect.size.x, rect.size.y)
	floor_mesh.mesh = plane
	var floor_material := StandardMaterial3D.new()
	floor_material.albedo_texture = _make_stone_texture()
	floor_material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
	floor_material.uv1_scale = Vector3(rect.size.x / 4.0, rect.size.y / 4.0, 1.0)
	floor_material.roughness = 0.9
	floor_mesh.material_override = floor_material
	floor_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	floor_mesh.position = Vector3(0.0, 0.2, 0.0)
	floor_body.add_child(floor_mesh)
	# Walls: [centre offset, size of the collision box, visible height].
	var half_x := rect.size.x * 0.5
	var half_z := rect.size.y * 0.5
	var t := WALL_THICKNESS
	var walls := [
		["NorthWall", Vector3(0.0, 0.0, -half_z - t * 0.5), Vector3(rect.size.x + t * 2.0, WALL_COLLISION_HEIGHT, t), 4.0],
		["SouthWall", Vector3(0.0, 0.0, half_z + t * 0.5), Vector3(rect.size.x + t * 2.0, WALL_COLLISION_HEIGHT, t), 0.6],
		["WestWall", Vector3(-half_x - t * 0.5, 0.0, 0.0), Vector3(t, WALL_COLLISION_HEIGHT, rect.size.y), 2.4],
		["EastWall", Vector3(half_x + t * 0.5, 0.0, 0.0), Vector3(t, WALL_COLLISION_HEIGHT, rect.size.y), 2.4],
	]
	var wall_material := _flat_material(WALL_COLOR, false)
	for entry in walls:
		var body := StaticBody3D.new()
		body.name = String(entry[0])
		add_child(body)
		var size: Vector3 = entry[2]
		body.position = center + (entry[1] as Vector3) + Vector3(0.0, size.y * 0.5, 0.0)
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = size
		shape.shape = box
		body.add_child(shape)
		var visible_height := float(entry[3])
		var wall_mesh := MeshInstance3D.new()
		var visual := BoxMesh.new()
		visual.size = Vector3(size.x, visible_height, size.z)
		wall_mesh.mesh = visual
		wall_mesh.material_override = wall_material
		wall_mesh.position = Vector3(0.0, visible_height * 0.5 - size.y * 0.5, 0.0)
		body.add_child(wall_mesh)


func _build_water() -> void:
	# Shallow, purely cosmetic pools and a long channel (no collision, no
	# slowdown): the "cistern" read from the top-down camera.
	var rect := area.bounds
	var center := Vector3(rect.get_center().x, area.floor_y, rect.get_center().y)
	var pools := [
		[Vector3(-22.0, 0.0, -12.0), Vector2(14.0, 9.0)],
		[Vector3(23.0, 0.0, 10.0), Vector2(12.0, 10.0)],
		[Vector3(-18.0, 0.0, 18.0), Vector2(9.0, 6.0)],
		[Vector3(0.0, 0.0, 2.0), Vector2(4.0, rect.size.y * 0.55)],
	]
	for pool in pools:
		var material := _flat_material(WATER_COLOR, true)
		# Ground overlays draw before transparent billboard characters.
		# Keep normal depth testing so walls still occlude the water.
		material.render_priority = -10
		material.emission_enabled = true
		material.emission = Color(0.1, 0.4, 0.45)
		material.emission_energy_multiplier = 0.4
		_water_materials.append(material)
		var water := MeshInstance3D.new()
		var plane := PlaneMesh.new()
		plane.size = pool[1]
		water.mesh = plane
		water.material_override = material
		water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(water)
		water.position = center + (pool[0] as Vector3) + Vector3(0.0, 0.03, 0.0)


func _build_columns() -> void:
	# Two colonnades along the long sides plus broken stumps (cosmetic).
	var rect := area.bounds
	var center := Vector3(rect.get_center().x, area.floor_y, rect.get_center().y)
	var material := _flat_material(COLUMN_COLOR, false)
	var column_mesh := CylinderMesh.new()
	column_mesh.top_radius = 0.8
	column_mesh.bottom_radius = 0.95
	column_mesh.height = 3.2
	var stump_mesh := CylinderMesh.new()
	stump_mesh.top_radius = 0.7
	stump_mesh.bottom_radius = 0.95
	stump_mesh.height = 1.1
	var x_offset := rect.size.x * 0.5 - 8.0
	var z := -rect.size.y * 0.5 + 10.0
	var index := 0
	while z < rect.size.y * 0.5 - 6.0:
		for side in [-1.0, 1.0]:
			var column := MeshInstance3D.new()
			# Every third column is broken: a short stump.
			var broken := index % 3 == 2
			column.mesh = stump_mesh if broken else column_mesh
			column.material_override = material
			add_child(column)
			var height := 1.1 if broken else 3.2
			column.position = center + Vector3(x_offset * float(side), height * 0.5, z)
			index += 1
		z += 12.0


func _build_stairs() -> void:
	# The clear RETURN landmark: stone steps rising towards the north wall
	# behind the portal point, a glowing rift arch and a floating sign.
	var origin := area.portal_point
	var stair_material := _flat_material(STAIR_COLOR, false)
	for step in range(5):
		var mesh_instance := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(7.0 - float(step) * 0.6, 0.35 * float(step + 1), 1.2)
		mesh_instance.mesh = box
		mesh_instance.material_override = stair_material
		add_child(mesh_instance)
		mesh_instance.position = origin + Vector3(0.0, box.size.y * 0.5, -2.6 - 1.2 * float(step))
	_rift_material = StandardMaterial3D.new()
	_rift_material.albedo_color = RIFT_COLOR
	_rift_material.emission_enabled = true
	_rift_material.emission = RIFT_COLOR
	_rift_material.emission_energy_multiplier = 1.8
	for side in [-1.0, 1.0]:
		var pillar := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.5, 4.2, 0.5)
		pillar.mesh = box
		pillar.material_override = _rift_material
		add_child(pillar)
		pillar.position = origin + Vector3(2.6 * float(side), 2.1, -8.4)
	var lintel := MeshInstance3D.new()
	var top := BoxMesh.new()
	top.size = Vector3(5.7, 0.5, 0.5)
	lintel.mesh = top
	lintel.material_override = _rift_material
	add_child(lintel)
	lintel.position = origin + Vector3(0.0, 4.4, -8.4)
	var glow := OmniLight3D.new()
	glow.light_color = RIFT_COLOR
	glow.light_energy = 2.2
	glow.omni_range = 11.0
	add_child(glow)
	glow.position = origin + Vector3(0.0, 2.5, -4.0)
	var sign_label := Label3D.new()
	sign_label.name = "ReturnSign"
	sign_label.text = "RETURN TO THE DUNES"
	sign_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	sign_label.font_size = 72
	sign_label.outline_size = 14
	sign_label.modulate = RIFT_COLOR
	sign_label.outline_modulate = Color(0.08, 0.05, 0.0)
	sign_label.pixel_size = 0.012
	sign_label.no_depth_test = true
	add_child(sign_label)
	sign_label.position = origin + Vector3(0.0, 5.6, -6.0)


func _build_lamps() -> void:
	# A few teal lamps (small glowing cubes with an omni light) for mood.
	var rect := area.bounds
	var center := Vector3(rect.get_center().x, area.floor_y, rect.get_center().y)
	var lamp_material := _flat_material(LAMP_COLOR, false)
	lamp_material.emission_enabled = true
	lamp_material.emission = LAMP_COLOR
	lamp_material.emission_energy_multiplier = 2.0
	var spots := [Vector3(-30.0, 0.0, -20.0), Vector3(30.0, 0.0, -20.0), Vector3(-30.0, 0.0, 22.0), Vector3(30.0, 0.0, 22.0)]
	for spot in spots:
		var lamp := MeshInstance3D.new()
		var cube := BoxMesh.new()
		cube.size = Vector3(0.4, 0.4, 0.4)
		lamp.mesh = cube
		lamp.material_override = lamp_material
		add_child(lamp)
		lamp.position = center + (spot as Vector3) + Vector3(0.0, 2.2, 0.0)
		var light := OmniLight3D.new()
		light.light_color = LAMP_COLOR
		light.light_energy = 1.4
		light.omni_range = 14.0
		add_child(light)
		light.position = lamp.position


# ------------------------------------------------------------------ helpers --

func _make_stone_texture() -> ImageTexture:
	# A 32 x 32 stone tile: four slabs separated by dark mortar lines, with a
	# deterministic speckle so repeats do not look perfectly flat.
	var image := Image.create(TEXTURE_SIZE, TEXTURE_SIZE, false, Image.FORMAT_RGB8)
	var half := TEXTURE_HALF
	for y in range(TEXTURE_SIZE):
		for x in range(TEXTURE_SIZE):
			var mortar := x % half == 0 or y % half == 0
			var color := FLOOR_LINE_COLOR if mortar else FLOOR_COLOR
			if not mortar:
				var speckle := float((x * 37 + y * 91 + (x * y) % 13) % 17) / 17.0
				color = color.darkened(0.12 * speckle)
			image.set_pixel(x, y, color)
	return ImageTexture.create_from_image(image)


static func _flat_material(color: Color, transparent: bool) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.85
	if transparent:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return material
