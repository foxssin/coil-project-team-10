class_name WorldPrompt
extends Sprite3D

# World-space projection of the existing live, localized PromptBar. The
# viewport and glyph subscriptions are owned by this node and freed with it.
# `verb` is the source message shown next to the live `interact` glyph (set
# BEFORE the node enters the tree): Insight sites keep "Examine", reward
# chests use "Open". The glyph always follows the action's CURRENT binding
# and device family (PromptGlyph), never a literal button name.
# The billboard is VIEWPORT_SIZE x PIXEL_SIZE world units, centred on the
# node; half_height() lets world labels sit clear above it.
const VIEWPORT_SIZE := Vector2i(512, 80)
const PIXEL_SIZE := 0.014

var verb: String = LocText.mark("Examine")


static func half_height() -> float:
	return float(VIEWPORT_SIZE.y) * PIXEL_SIZE * 0.5


func _ready() -> void:
	billboard = BaseMaterial3D.BILLBOARD_ENABLED
	pixel_size = PIXEL_SIZE
	texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var viewport := SubViewport.new()
	viewport.name = "PromptViewport"
	viewport.size = VIEWPORT_SIZE
	viewport.transparent_bg = true
	viewport.gui_disable_input = true
	viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	add_child(viewport)
	var bar := PromptBar.new()
	bar.name = "PromptBar"
	bar.glyph_height = 48.0
	bar.font_size = 32
	bar.size = Vector2(VIEWPORT_SIZE)
	bar.set_entries([[&"interact", verb]])
	viewport.add_child(bar)
	texture = viewport.get_texture()
