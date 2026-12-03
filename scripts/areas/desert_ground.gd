extends Node3D

# The surface area scene provides a 3 x 3 grid of reusable ground tiles.
# TILE_SIZE must match the X and Z dimensions of both the mesh and the
# collision shape in desert_tile.tscn.
const GRID_WIDTH := 3
const TILE_COUNT := GRID_WIDTH * GRID_WIDTH
const TILE_SIZE := 32.0
const INV_TILE_SIZE := 1.0 / TILE_SIZE

# Keep a small margin from the tile edges so cacti do not clip across
# adjacent tile boundaries or look cut off when tiles wrap around.
const CACTUS_EDGE_MARGIN := 2.0
const SECTOR_PADDING_RATIO := 0.2
const HASH_PRIME_X := 73856093
const HASH_PRIME_Z := 19349663

@export var player: Node3D
@export var cactus_scene: PackedScene
@export_range(1, 5) var cactus_subdivisions := 2
@export_range(0, 25) var min_cacti_per_tile := 1
@export_range(0, 25) var max_cacti_per_tile := 3

var _tiles: Array[Node3D] = []
var _tile_cells: Array[Vector2i] = []
var _tile_cacti: Array[Array] = []
var _cactus_pool: Array[Node3D] = []

var _rng := RandomNumberGenerator.new()
var _sector_origins: Array[Vector2] = []
var _sector_jitter := 0.0
var _spawn_low := 0
var _spawn_high := 0

# Vector2i.MAX forces the initial update to place all 9 tiles around the player.
var _center_cell := Vector2i.MAX


func _ready() -> void:
	_cache_tiles()
	_rebuild_sector_cache()
	_update_tiles()


func _exit_tree() -> void:
	# Free pooled cacti that are currently detached from the scene tree
	# to avoid orphan node leaks when the ground scene unloads.
	for cactus in _cactus_pool:
		if is_instance_valid(cactus):
			cactus.queue_free()
	_cactus_pool.clear()


func _physics_process(_delta: float) -> void:
	_update_tiles()


func _cache_tiles() -> void:
	_tiles.clear()
	_tile_cells.clear()
	_tile_cacti.clear()

	for child in get_children():
		if child is Node3D:
			_tiles.append(child)
			_tile_cells.append(Vector2i.MAX)
			_tile_cacti.append([])

	assert(_tiles.size() == TILE_COUNT, "DesertGround expects exactly %d Node3D tile children." % TILE_COUNT)


func _rebuild_sector_cache() -> void:
	_sector_origins.clear()

	var usable_size := TILE_SIZE - (CACTUS_EDGE_MARGIN * 2.0)
	var sector_size := usable_size / float(cactus_subdivisions)
	var half_usable := usable_size * 0.5
	var sector_padding := sector_size * SECTOR_PADDING_RATIO

	_sector_jitter = maxf(0.0, sector_size - (sector_padding * 2.0))

	for sz in range(cactus_subdivisions):
		for sx in range(cactus_subdivisions):
			_sector_origins.append(Vector2(
				-half_usable + (sx * sector_size) + sector_padding,
				-half_usable + (sz * sector_size) + sector_padding
			))

	var sector_count := _sector_origins.size()
	_spawn_low = mini(min_cacti_per_tile, sector_count)
	_spawn_high = clampi(max_cacti_per_tile, _spawn_low, sector_count)


func _update_tiles() -> void:
	if not is_instance_valid(player):
		return

	var player_pos := to_local(player.global_position)
	var new_center := Vector2i(
		floori(player_pos.x * INV_TILE_SIZE + 0.5),
		floori(player_pos.z * INV_TILE_SIZE + 0.5)
	)

	if new_center == _center_cell:
		return

	_center_cell = new_center

	for z in range(_center_cell.y - 1, _center_cell.y + 2):
		var wrapped_z := posmod(z, GRID_WIDTH) * GRID_WIDTH
		for x in range(_center_cell.x - 1, _center_cell.x + 2):
			var index := wrapped_z + posmod(x, GRID_WIDTH)
			var cell := Vector2i(x, z)

			# Exact integer check avoids floating-point comparisons and skips
			# the 4–6 tiles that remain in place when the player crosses a border.
			if _tile_cells[index] != cell:
				_tile_cells[index] = cell
				var tile := _tiles[index]
				tile.position = Vector3(x * TILE_SIZE, 0.0, z * TILE_SIZE)
				_populate_tile_cacti(index, tile, cell)


func _populate_tile_cacti(tile_index: int, tile: Node3D, cell: Vector2i) -> void:
	# Return active cacti on this tile back to the pool instead of freeing them.
	var active_cacti: Array = _tile_cacti[tile_index]
	for cactus: Node3D in active_cacti:
		tile.remove_child(cactus)
		_cactus_pool.append(cactus)
	active_cacti.clear()

	# Leave the origin cell clear so no obstacle spawns on top of the player.
	if cell == Vector2i.ZERO or cactus_scene == null or _spawn_high <= 0:
		return

	_rng.seed = hash((cell.x * HASH_PRIME_X) ^ (cell.y * HASH_PRIME_Z))

	# Fisher-Yates shuffle directly on the prebuilt sector origins array.
	for i in range(_sector_origins.size() - 1, 0, -1):
		var swap_index := _rng.randi_range(0, i)
		var temp := _sector_origins[i]
		_sector_origins[i] = _sector_origins[swap_index]
		_sector_origins[swap_index] = temp

	var spawn_count := _rng.randi_range(_spawn_low, _spawn_high)

	for i in range(spawn_count):
		var cactus := _acquire_cactus()
		var origin := _sector_origins[i]

		cactus.position = Vector3(
			origin.x + _rng.randf() * _sector_jitter,
			0.0,
			origin.y + _rng.randf() * _sector_jitter
		)

		var sprite := cactus.get_node_or_null("Sprite3D") as Sprite3D
		if sprite != null:
			sprite.frame = _rng.randi_range(0, 8)

		tile.add_child(cactus)
		active_cacti.append(cactus)


func _acquire_cactus() -> Node3D:
	if not _cactus_pool.is_empty():
		return _cactus_pool.pop_back()
	return cactus_scene.instantiate() as Node3D
