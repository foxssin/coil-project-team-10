extends RefCounted

# ---------------------------------------------------------------------------
# SharedGeometry: a bounded cache of IMMUTABLE render geometry (crowd
# optimization, first pass). Preloaded as a constant by enemy.gd and
# PixelShadows; it has no class_name on purpose, so no global class cache
# entry is needed.
#
# WHAT IT SHARES
# Equal primitive meshes (boxes, spheres, prisms, cylinders, tori, ground
# planes, enemy capsules) and the merged Scarab body are created ONCE per
# exact configuration and handed to every MeshInstance3D that asks for the
# same configuration. Each enemy still owns its MeshInstance3D nodes, its
# private hit_material and every other material: sharing a Mesh never shares
# a hit flash, an emission, a fade or a transform. Squash, breathing, flapping,
# lifting and the telegraph fills are NODE transforms and stay per instance.
#
# THE ONE RULE
# A mesh returned from here is shared: never write its properties (size,
# radius, height, material, ...). Geometry that is resized at runtime (the
# Carrion Vulture's dive lane, both bosses' charge lanes) must keep using a
# private BoxMesh.new(). The regression tests/regression/enemy_geometry.gd
# checks that no shared mesh changes while enemies flash, die, breathe, fly
# and telegraph.
#
# KEYS AND BOUNDS
# The key is the exact configuration (kind plus every property that is set,
# compared as exact floats/ints), so two different dimensions can never get
# the same mesh. The cache holds at most MAX_ENTRIES meshes; when it is full a
# NEW configuration gets a fresh, private mesh exactly like the old code did
# (correct, just not shared), and already cached entries keep working.
# Entries live until the process ends (like PixelShadows' textures); they are
# small and there are only a few dozen distinct configurations in the game.
#
# WHAT IT DOES NOT DO
# It does not share materials, so instances that keep private materials are
# NOT eligible for Forward+ automatic instancing. The gain is fewer Mesh
# resources/RIDs, less allocation per spawn and, for the Scarab, far fewer
# render instances (one merged body instead of nine parts).
# ---------------------------------------------------------------------------

const MAX_ENTRIES := 512

static var _meshes: Dictionary = {}
# instance id -> true for every mesh handed out from the cache (tests/probes).
static var _shared_ids: Dictionary = {}
# Diagnostics (never read by gameplay).
static var hits: int = 0
static var misses: int = 0
static var overflows: int = 0


# ------------------------------------------------------------------ public --

static func box(size: Vector3) -> BoxMesh:
	var key: Array = [&"box", size]
	var cached := _lookup(key)
	if cached != null:
		return cached as BoxMesh
	var mesh := BoxMesh.new()
	mesh.size = size
	return _store(key, mesh) as BoxMesh


static func prism(size: Vector3) -> PrismMesh:
	var key: Array = [&"prism", size]
	var cached := _lookup(key)
	if cached != null:
		return cached as PrismMesh
	var mesh := PrismMesh.new()
	mesh.size = size
	return _store(key, mesh) as PrismMesh


static func sphere(radius: float, height: float) -> SphereMesh:
	var key: Array = [&"sphere", radius, height]
	var cached := _lookup(key)
	if cached != null:
		return cached as SphereMesh
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = height
	return _store(key, mesh) as SphereMesh


static func ball(radius: float) -> SphereMesh:
	# A round sphere: height = radius * 2.0, the exact expression the enemy
	# helpers used before (dune_abomination.gd _sphere()).
	return sphere(radius, radius * 2.0)


static func cylinder(top_radius: float, bottom_radius: float, height: float, radial_segments: int = -1) -> CylinderMesh:
	# radial_segments -1 keeps the CylinderMesh default (never written).
	var key: Array = [&"cylinder", top_radius, bottom_radius, height, radial_segments]
	var cached := _lookup(key)
	if cached != null:
		return cached as CylinderMesh
	var mesh := CylinderMesh.new()
	mesh.top_radius = top_radius
	mesh.bottom_radius = bottom_radius
	mesh.height = height
	if radial_segments >= 0:
		mesh.radial_segments = radial_segments
	return _store(key, mesh) as CylinderMesh


static func torus(inner_radius: float, outer_radius: float, rings: int = -1, ring_segments: int = -1) -> TorusMesh:
	# rings / ring_segments -1 keep the TorusMesh defaults (never written).
	var key: Array = [&"torus", inner_radius, outer_radius, rings, ring_segments]
	var cached := _lookup(key)
	if cached != null:
		return cached as TorusMesh
	var mesh := TorusMesh.new()
	mesh.inner_radius = inner_radius
	mesh.outer_radius = outer_radius
	if rings >= 0:
		mesh.rings = rings
	if ring_segments >= 0:
		mesh.ring_segments = ring_segments
	return _store(key, mesh) as TorusMesh


static func plane(size: Vector2) -> PlaneMesh:
	var key: Array = [&"plane", size]
	var cached := _lookup(key)
	if cached != null:
		return cached as PlaneMesh
	var mesh := PlaneMesh.new()
	mesh.size = size
	return _store(key, mesh) as PlaneMesh


static func capsule_from(source: CapsuleMesh, radius: float, height: float) -> CapsuleMesh:
	# The enemy body capsule: a duplicate of the scene's authored CapsuleMesh
	# (same segments, rings and default material) resized ONCE, exactly what
	# enemy.gd did per instance before. The source resource is part of the
	# key, so a different authored capsule can never be confused with it.
	if source == null:
		var fallback := CapsuleMesh.new()
		fallback.radius = radius
		fallback.height = height
		return fallback
	var key: Array = [&"capsule", source.get_instance_id(), radius, height]
	var cached := _lookup(key)
	if cached != null:
		return cached as CapsuleMesh
	var mesh := source.duplicate() as CapsuleMesh
	mesh.radius = radius
	mesh.height = height
	return _store(key, mesh) as CapsuleMesh


static func merged_boxes(parts: Array) -> ArrayMesh:
	# One single-surface ArrayMesh made of axis-aligned boxes.
	# parts: Array of [size: Vector3, offset: Vector3]. Every box is the EXACT
	# vertex/normal/tangent/UV/index data of a BoxMesh of that size, offset by
	# its position (no rotation), so the result matches the former separate
	# BoxMesh parts placed at those positions under one unrotated parent.
	# Returns null if the source arrays are not in the expected form; the
	# caller then keeps its original multi-part body.
	var key: Array = [&"merged_boxes"]
	for part: Variant in parts:
		if not (part is Array):
			return null
		var entry: Array = part
		if entry.size() < 2 or not (entry[0] is Vector3) or not (entry[1] is Vector3):
			return null
		key.append(entry[0])
		key.append(entry[1])
	var cached := _lookup(key)
	if cached != null:
		return cached as ArrayMesh
	var mesh := _build_merged_boxes(parts)
	if mesh == null:
		return null
	return _store(key, mesh) as ArrayMesh


static func is_shared(mesh: Mesh) -> bool:
	# True when this mesh came from the cache (tests and probes only).
	return mesh != null and _shared_ids.has(mesh.get_instance_id())


static func entry_count() -> int:
	return _meshes.size()


# ----------------------------------------------------------------- private --

static func _lookup(key: Array) -> Mesh:
	var cached: Variant = _meshes.get(key)
	if cached is Mesh:
		hits += 1
		return cached as Mesh
	return null


static func _store(key: Array, mesh: Mesh) -> Mesh:
	misses += 1
	if _meshes.size() >= MAX_ENTRIES:
		# Full: this configuration stays private (the pre-cache behaviour).
		overflows += 1
		return mesh
	var frozen := key.duplicate(true)
	frozen.make_read_only()
	_meshes[frozen] = mesh
	_shared_ids[mesh.get_instance_id()] = true
	return mesh


static func _build_merged_boxes(parts: Array) -> ArrayMesh:
	if parts.is_empty():
		return null
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var tangents := PackedFloat32Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	for part: Variant in parts:
		var entry: Array = part
		var size: Vector3 = entry[0]
		var offset: Vector3 = entry[1]
		var source := BoxMesh.new()
		source.size = size
		var arrays := source.get_mesh_arrays()
		if arrays.size() != Mesh.ARRAY_MAX:
			return null
		if not (arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array and arrays[Mesh.ARRAY_NORMAL] is PackedVector3Array
				and arrays[Mesh.ARRAY_TANGENT] is PackedFloat32Array and arrays[Mesh.ARRAY_TEX_UV] is PackedVector2Array
				and arrays[Mesh.ARRAY_INDEX] is PackedInt32Array):
			return null
		var part_vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var part_normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var part_tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
		var part_uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		var part_indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var count := part_vertices.size()
		if count == 0 or part_normals.size() != count or part_tangents.size() != count * 4 \
				or part_uvs.size() != count or part_indices.is_empty():
			return null
		# A BoxMesh carries nothing else; anything more would be dropped, so
		# refuse to merge instead of changing the look.
		for slot: int in [Mesh.ARRAY_COLOR, Mesh.ARRAY_TEX_UV2, Mesh.ARRAY_CUSTOM0, Mesh.ARRAY_CUSTOM1,
				Mesh.ARRAY_CUSTOM2, Mesh.ARRAY_CUSTOM3, Mesh.ARRAY_BONES, Mesh.ARRAY_WEIGHTS]:
			var extra: Variant = arrays[slot]
			if extra != null and extra.size() > 0:
				return null
		var base := vertices.size()
		for vertex: Vector3 in part_vertices:
			vertices.append(vertex + offset)
		normals.append_array(part_normals)
		tangents.append_array(part_tangents)
		uvs.append_array(part_uvs)
		for index: int in part_indices:
			indices.append(index + base)
	var merged: Array = []
	merged.resize(Mesh.ARRAY_MAX)
	merged[Mesh.ARRAY_VERTEX] = vertices
	merged[Mesh.ARRAY_NORMAL] = normals
	merged[Mesh.ARRAY_TANGENT] = tangents
	merged[Mesh.ARRAY_TEX_UV] = uvs
	merged[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, merged)
	return mesh
