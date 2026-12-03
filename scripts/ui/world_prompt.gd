class_name WorldPrompt
extends Sprite3D

# World-space projection of the existing live, localized PromptBar. The
# viewport and glyph subscriptions are owned by this node and freed with it.
func _ready() -> void:
	billboard = BaseMaterial3D.BILLBOARD_ENABLED
	pixel_size = 0.014
	texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var viewport := SubViewport.new()
	viewport.name = "PromptViewport"
	viewport.size = Vector2i(512, 80)
	viewport.transparent_bg = true
	viewport.gui_disable_input = true
	viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	add_child(viewport)
	var bar := PromptBar.new()
	bar.name = "PromptBar"
	bar.glyph_height = 48.0
	bar.font_size = 32
	bar.size = Vector2(512, 80)
	bar.set_entries([[&"interact", LocText.mark("Examine")]])
	viewport.add_child(bar)
	texture = viewport.get_texture()
