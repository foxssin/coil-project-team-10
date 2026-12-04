class_name PixelShadows
extends RefCounted

# Shared, nearest-filtered ground shadows matching the pixel-art props.
# Only two opacity bands, no gradient, soft filter or temporal dithering.
# Textures AND the flat plane geometry are cached per footprint (the plane
# is immutable; spreading is a node scale); materials remain private for
# fading (the Carrion Vulture writes its own shadow alpha).
const SharedGeometry := preload("res://scripts/presentation/shared_geometry.gd")
const CELL_SIZE := 0.1
const SHADOW_COLOR := Color(0.18, 0.12, 0.07, 0.28)
const GROUND_LIFT := 0.045
const DRAW_PRIORITY := -5
static var _textures: Dictionary = {}

static func texture_for(cells: Vector2i) -> Texture2D:
	cells = Vector2i(clampi(cells.x, 4, 64), clampi(cells.y, 4, 64))
	if _textures.has(cells):
		return _textures[cells] as Texture2D
	var image := Image.create(cells.x, cells.y, false, Image.FORMAT_RGBA8)
	for y in range(cells.y):
		for x in range(cells.x):
			var nx := (float(x) + 0.5) / float(cells.x) * 2.0 - 1.0
			var ny := (float(y) + 0.5) / float(cells.y) * 2.0 - 1.0
			var distance := nx * nx + ny * ny
			var alpha := 1.0 if distance <= 0.6 else (0.66 if distance <= 1.0 else 0.0)
			image.set_pixel(x, y, Color(1.0, 1.0, 1.0, alpha))
	var texture := ImageTexture.create_from_image(image)
	_textures[cells] = texture
	return texture

static func add_to(parent: Node3D, size: Vector2, offset: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var cells := Vector2i(maxi(4, roundi(size.x / CELL_SIZE)), maxi(4, roundi(size.y / CELL_SIZE)))
	var shadow := MeshInstance3D.new()
	shadow.name = "GroundShadow"
	shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shadow.mesh = SharedGeometry.plane(Vector2(cells) * CELL_SIZE)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	material.albedo_texture = texture_for(cells)
	material.albedo_color = SHADOW_COLOR
	material.render_priority = DRAW_PRIORITY
	shadow.material_override = material
	parent.add_child(shadow)
	shadow.position = offset + Vector3(0.0, GROUND_LIFT, 0.0)
	return shadow

static func configure_sprite(shadow: Sprite3D) -> void:
	shadow.texture = texture_for(Vector2i(12, 8))
	shadow.pixel_size = CELL_SIZE
	shadow.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	shadow.modulate = SHADOW_COLOR
	shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shadow.render_priority = DRAW_PRIORITY
	shadow.scale = Vector3.ONE
	shadow.position = Vector3(0.0, GROUND_LIFT, 0.12)
