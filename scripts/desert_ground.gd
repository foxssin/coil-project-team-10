extends Node3D

# The surface area scene provides a 3 x 3 grid of reusable ground tiles.
# TILE_SIZE must match the X and Z dimensions of both the mesh and the
# collision shape in desert_tile.tscn.
const GRID_WIDTH := 3
const TILE_SIZE := 32.0

# The surface area forwards the live Player reference before entering the
# tree; standalone area previews may leave this property unassigned.
# This script only needs the player's position, so Node3D is sufficient.
@export var player: Node3D

# Each direct child of DesertGround is a StaticBody3D tile with a visible
# mesh and a collision shape. Cache the children once when the scene loads.
@onready var tiles: Array[Node] = get_children()

# Use an initial value far outside the playable area so the first update
# always lays out the nine tiles around the player's starting position.
var center_cell := Vector2i(2147483647, 2147483647)


func _ready() -> void:
	# Position the tiles as soon as the arena is ready.
	_update_tiles()


func _physics_process(_delta: float) -> void:
	# Check the player's current cell during each physics step so the
	# ground layout can follow the player's movement.
	_update_tiles()


func _update_tiles() -> void:
	# Package 5: this ground now lives in scenes/areas/surface_area.tscn and
	# receives the player from the area scene before entering the tree. If
	# that scene is opened on its own (F6, editor preview) there is no player
	# yet; keep the tiles where they are instead of failing every step.
	if not is_instance_valid(player):
		return
	# Convert the player's world position into the ground node's local
	# coordinate space. The tile positions below use that same space.
	var player_position := to_local(player.global_position)

	# Find the grid cell at the player's feet. Cells are centered on
	# multiples of TILE_SIZE. For example, cell (0, 0) extends from
	# -16 up to +16 on each horizontal axis, with +16 in the next cell.
	# Adding 0.5 before flooring gives us that centered layout.
	# Vector2i.y stores the grid row along world Z.
	var new_center := Vector2i(
		floori(player_position.x / TILE_SIZE + 0.5),
		floori(player_position.z / TILE_SIZE + 0.5)
	)

	# The current layout stays valid while the player is inside this cell.
	if new_center == center_cell:
		return

	center_cell = new_center

	# Cover the player's cell and its eight neighbors. range() excludes
	# its end value, so each loop visits the previous, current, and next cell.
	for z in range(center_cell.y - 1, center_cell.y + 2):
		for x in range(center_cell.x - 1, center_cell.x + 2):
			# Wrap each coordinate into 0–2, then use the row and column
			# to select one of the nine tiles. posmod() also wraps negative
			# coordinates correctly when the player moves past the origin.
			#
			# Each cell keeps the same tile index across updates. Cells
			# shared by both layouts keep their positions, while tiles
			# from the far edge are reused on the newly entered side.
			var index := posmod(z, GRID_WIDTH) * GRID_WIDTH + posmod(x, GRID_WIDTH)
			var tile := tiles[index] as StaticBody3D

			# Moving the tile root moves its mesh and collision shape together.
			tile.position = Vector3(x * TILE_SIZE, 0.0, z * TILE_SIZE)
