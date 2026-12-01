extends Node3D

# ---------------------------------------------------------------------------
# Base script of every AREA VISUAL SCENE (package 5).
#
# An area visual scene owns everything that LOOKS like the area and that the
# walkable world needs: ground and wall collision (world layer 1), lights,
# an optional WorldEnvironment and decoration. It owns NO gameplay: no
# enemies, pickups, hazards, timers or run state. The AreaController keeps
# exactly one of these under its AreaRoot container and frees the old one
# when the player travels (see scripts/areas/area_controller.gd).
#
# CONTRACT (called by AreaController, in this order)
#   bind_area(definition, player)  BEFORE add_child(): the sanitized
#                                  AreaDefinition (bounds, portal point ...)
#                                  and the live Player (for ground that
#                                  follows the player, like the desert tiles)
#   _ready()                       build / position the geometry
# A scene that does not use this script (or a subclass) is rejected by the
# controller as a failed load, so the travel rolls back safely.
#
# Visual scenes inherit the arena's PAUSABLE process mode, so any animation
# here freezes with pause menus, modals and the travel fade.
# ---------------------------------------------------------------------------

var area: AreaDefinition
var player: Node3D


func bind_area(definition: AreaDefinition, player_node: Node3D) -> void:
	area = definition
	player = player_node
	_on_bound()


func _on_bound() -> void:
	# Hook for subclasses (forward the player to child nodes, read bounds).
	pass
