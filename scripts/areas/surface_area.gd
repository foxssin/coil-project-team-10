extends "res://scripts/areas/area_visual.gd"

# ---------------------------------------------------------------------------
# The SURFACE (Desert Dunes) visual scene, scenes/areas/surface_area.tscn.
#
# Area travel moved the Sun and the endless DesertGround (the 3 x 3 recycled
# desert tiles with the user's desert texture, unchanged) out of arena.tscn
# into this scene, so the surface is swapped exactly like any other area.
# DesertGround follows the player through its exported `player` property;
# this script forwards the live Player before the scene enters the tree, so
# DesertGround._ready() lays the tiles out around the player's CURRENT
# position (also when returning from the cistern far away from the origin).
# ---------------------------------------------------------------------------


func _on_bound() -> void:
	var ground := get_node_or_null("DesertGround")
	if ground != null:
		ground.set("player", player)
