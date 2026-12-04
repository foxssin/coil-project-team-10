extends SceneTree

# ---------------------------------------------------------------------------
# Enemy geometry regression (crowd optimization, first pass).
#
# Spawns TWO copies of each of the ten enemy types (Walker, Runner, Tank,
# Bloated, Jackal, Scarab, Carrion Vulture, Burrowing Scorpion, Dune
# Abomination, Thirsting Saint) through the real SpawnDirector of a real
# arena, then checks:
#   - render structure: MeshInstance3D count per type, the hidden capsule of
#     every custom body, visual_root, initially hidden telegraphs, and the
#     Scarab's single merged "ScarabBody" (no part children, no extra node);
#   - shared IMMUTABLE geometry: equal parts of equal enemies use the SAME
#     cached mesh (SharedGeometry), different dimensions never do, and the
#     telegraph lanes that are resized at runtime (Carrion Vulture, both
#     bosses) keep PRIVATE meshes;
#   - the merged Scarab mesh is the exact BoxMesh vertex/normal/UV/index data
#     of its nine parts (2 shell halves, head, 6 legs) at the same offsets;
#   - private materials and per-instance animation: hit flash, lethal squash
#     or boss collapse, breathing, turning, lanes, reflections, burrowing,
#     hiding and dust of one enemy never change its twin, and no property of
#     any shared mesh changes at all;
#   - per-instance Carrion Vulture shadow fade on one shared shadow plane,
#     with the nearest pixel texture, alpha, depth test and draw priority;
#   - collision shapes stay private per enemy (this pass does not touch
#     physics; the body-collision work may change shapes, reconcile here);
#   - the bounded cache: exact keys, and a correct private fallback (and no
#     growth) once MAX_ENTRIES is reached.
# All four persistence leases are held: no profile or settings are written.
#   <godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/enemy_geometry.gd
# Summary: ENEMY GEOMETRY checks=N failures=M
# ---------------------------------------------------------------------------

const SharedGeometry := preload("res://scripts/presentation/shared_geometry.gd")
const IDS: Array[String] = ["walker", "runner", "tank", "bloated", "jackal", "scarab", "carrion_vulture",
	"burrowing_scorpion", "dune_abomination", "thirsting_saint"]
# MeshInstance3D nodes per enemy right after spawning (hidden ones included).
# Unchanged for every type except the Scarab (11 before: hidden capsule,
# nine parts, shadow; now hidden capsule, one merged body, shadow).
const MESH_NODES := {"walker": 2, "runner": 2, "tank": 2, "bloated": 8, "jackal": 17, "scarab": 3,
	"carrion_vulture": 26, "burrowing_scorpion": 44, "dune_abomination": 26, "thirsting_saint": 35}
# Types whose capsule is hidden behind a code-built body, and that body's name.
const CUSTOM_BODY := {"jackal": "CanineBody", "scarab": "ScarabBody", "carrion_vulture": "VultureBody",
	"burrowing_scorpion": "ScorpionBody", "dune_abomination": "AbominationBody", "thirsting_saint": "SaintBody"}
# Crowd types that must draw exactly two instances (body + ground shadow).
const TWO_INSTANCE_TYPES: Array[String] = ["walker", "runner", "tank", "scarab"]
const DESCRIBED := ["size", "radius", "height", "top_radius", "bottom_radius", "radial_segments", "rings",
	"inner_radius", "outer_radius", "ring_segments", "left_to_right", "subdivide_width", "subdivide_height",
	"subdivide_depth", "orientation", "center_offset", "flip_faces", "add_uv2", "material"]

var checks := 0
var failures := 0
# mesh instance id -> description taken when first seen (shared meshes only).
var shared_snapshots: Dictionary = {}
var shared_meshes: Dictionary = {}


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL: ", message)


func frames(count: int = 4) -> void:
	for index in range(count):
		await process_frame


func _initialize() -> void:
	run.call_deferred()


# ----------------------------------------------------------------- helpers --

func mesh_parts(enemy: Node) -> Array:
	return enemy.find_children("*", "MeshInstance3D", true, false)


func node_count(enemy: Node) -> int:
	return enemy.find_children("*", "", true, false).size() + 1


func visible_instances(enemy: Node) -> int:
	var count := 0
	for part: MeshInstance3D in mesh_parts(enemy):
		if part.is_visible_in_tree():
			count += 1
	return count


func private_parts(id: String, enemy: Node) -> Array:
	# Geometry that is RESIZED at runtime and therefore must never be shared.
	if id == "carrion_vulture":
		return [enemy._lane]
	if id == "dune_abomination" or id == "thirsting_saint":
		return [enemy.lane, enemy.lane_fill]
	return []


func describe(mesh: Mesh) -> Dictionary:
	var names := {}
	for info: Dictionary in mesh.get_property_list():
		names[info["name"]] = true
	var data := {"class": mesh.get_class(), "surfaces": mesh.get_surface_count(), "aabb": mesh.get_aabb()}
	for property: String in DESCRIBED:
		if names.has(property):
			data[property] = mesh.get(property)
	return data


func remember(mesh: Mesh) -> void:
	var key := mesh.get_instance_id()
	if not shared_snapshots.has(key):
		shared_snapshots[key] = describe(mesh)
		shared_meshes[key] = mesh


func uses_material(part: MeshInstance3D, material: Material) -> bool:
	if part.material_override == material:
		return true
	if part.mesh != null and part.mesh.get_surface_count() > 0:
		return part.get_surface_override_material(0) == material
	return false


# --------------------------------------------------------------------- run --

func run() -> void:
	var input: Node = root.get_node("GameInput")
	var locale: Node = root.get_node("GameLocale")
	var audio: Node = root.get_node("GameAudio")
	var progress: Node = root.get_node("GameProgress")
	input.begin_debug_lease()
	locale.begin_debug_lease()
	audio.debug_persistence_leases += 1
	progress.begin_debug_lease()
	var arena: Node = load("res://scenes/run/arena.tscn").instantiate()
	change_scene_to_node(arena)
	await frames(6)
	arena.director.spawning_enabled = false
	arena.player.set_physics_process(false)
	# Nothing here needs the run clock, the contact poll or the boss schedule.
	arena.set_process(false)
	arena.set_physics_process(false)
	var origin: Vector3 = arena.player.global_position
	var spawned: Dictionary = {}
	for index in range(IDS.size()):
		var id: String = IDS[index]
		var definition: EnemyDefinition = load("res://data/enemies/%s.tres" % id)
		var copies: Array = []
		for copy in range(2):
			var point := origin + Vector3(float(index % 5 - 2) * 7.0 + float(copy) * 3.0, 0.0,
				-12.0 - 10.0 * floorf(float(index) / 5.0))
			var enemy: Node = arena.director.spawn_definition(definition, {}, point)
			check(enemy != null, "%s copy %d spawned through the real director" % [id, copy])
			if enemy == null:
				continue
			enemy.set_physics_process(false)
			copies.append(enemy)
		spawned[id] = copies
	await frames(2)
	for id: String in IDS:
		var copies: Array = spawned[id]
		if copies.size() == 2:
			check_structure(id, copies[0], copies[1])
	check_cross_type(spawned)
	check_scarab_merge(spawned)
	for id: String in IDS:
		var copies: Array = spawned[id]
		if copies.size() == 2:
			check_private_flash(id, copies[0], copies[1])
			check_animation_isolation(id, copies[0], copies[1])
	var vultures: Array = spawned["carrion_vulture"]
	if vultures.size() == 2:
		check_vulture_shadow_fade(vultures[0], vultures[1])
	for id: String in IDS:
		var copies: Array = spawned[id]
		if copies.size() == 2:
			check_lethal_squash(id, copies[0], copies[1])
	await frames(3)
	for id: String in IDS:
		var copies: Array = spawned[id]
		if copies.size() != 2:
			continue
		check(not is_instance_valid(copies[0]), "%s squashed copy was freed" % id)
		check(is_instance_valid(copies[1]), "%s twin survives its sibling's death" % id)
		if is_instance_valid(copies[1]):
			var still_shared := true
			for part: MeshInstance3D in mesh_parts(copies[1]):
				if not private_parts(id, copies[1]).has(part) and not SharedGeometry.is_shared(part.mesh):
					still_shared = false
			check(still_shared, "%s twin still renders cached geometry after the sibling was freed" % id)
	check_shared_unchanged()
	check_cache_bounds(arena, spawned, origin)
	change_scene_to_file("res://scenes/ui/menus/title_screen.tscn")
	await frames(8)
	progress.end_debug_lease()
	locale.end_debug_lease()
	input.end_debug_lease()
	audio.debug_persistence_leases -= 1
	audio.stop_all_sfx()
	audio.stop_music(0.0)
	await create_timer(0.3, true, false, true).timeout
	print("ENEMY GEOMETRY checks=%d failures=%d" % [checks, failures])
	quit(1 if failures else 0)


# --------------------------------------------------------------- structure --

func check_structure(id: String, a: Node, b: Node) -> void:
	var definition: EnemyDefinition = a.definition
	check(String(definition.id) == id, "%s spawns from its own definition" % id)
	var parts_a := mesh_parts(a)
	var parts_b := mesh_parts(b)
	var expected: int = MESH_NODES[id]
	check(parts_a.size() == expected and parts_b.size() == expected,
		"%s has %d mesh nodes (got %d and %d)" % [id, expected, parts_a.size(), parts_b.size()])
	if parts_a.size() != parts_b.size():
		return
	var privates_a := private_parts(id, a)
	var privates_b := private_parts(id, b)
	for index in range(parts_a.size()):
		var part_a: MeshInstance3D = parts_a[index]
		var part_b: MeshInstance3D = parts_b[index]
		check(part_a.mesh != null and part_b.mesh != null, "%s part '%s' has a mesh" % [id, part_a.name])
		if part_a.mesh == null or part_b.mesh == null:
			continue
		var private_part := privates_a.has(part_a)
		check(private_part == privates_b.has(part_b), "%s part %d is private in both twins or in neither" % [id, index])
		if private_part:
			check(part_a.mesh != part_b.mesh and not SharedGeometry.is_shared(part_a.mesh)
				and not SharedGeometry.is_shared(part_b.mesh),
				"%s resized telegraph '%s' keeps private geometry" % [id, part_a.name])
			continue
		check(part_a.mesh == part_b.mesh, "%s part '%s' shares one immutable mesh with its twin" % [id, part_a.name])
		check(SharedGeometry.is_shared(part_a.mesh), "%s part '%s' comes from the bounded shared cache" % [id, part_a.name])
		remember(part_a.mesh)
		if part_a != a.mesh and part_a.mesh is PrimitiveMesh:
			check((part_a.mesh as PrimitiveMesh).material == null,
				"%s part '%s' keeps its material on the node, never on the shared mesh" % [id, part_a.name])
	# Capsule: shared render geometry sized from the definition, private flash.
	for enemy: Node in [a, b]:
		var capsule_node: MeshInstance3D = enemy.mesh
		var capsule := capsule_node.mesh as CapsuleMesh
		check(capsule != null and is_equal_approx(capsule.radius, definition.radius)
			and is_equal_approx(capsule.height, definition.height),
			"%s render capsule matches its definition" % id)
		check(capsule_node.get_surface_override_material(0) == enemy.hit_material,
			"%s capsule surface uses the private hit material" % id)
		var capsule_visible := not CUSTOM_BODY.has(id)
		check(capsule_node.visible == capsule_visible,
			"%s capsule is %s" % [id, "the visible body" if capsule_visible else "hidden behind its custom body"])
	# Private hit materials: the flash material is never shared with the twin.
	var material_a: Material = a.hit_material
	check(material_a != null and material_a != b.hit_material, "%s twins own private hit materials" % id)
	var leaked := false
	var flashing_parts := 0
	for part: MeshInstance3D in parts_b:
		if uses_material(part, material_a):
			leaked = true
	for part: MeshInstance3D in parts_a:
		if uses_material(part, material_a):
			flashing_parts += 1
	check(not leaked, "%s twin uses none of the other's hit material" % id)
	check(flashing_parts > 0, "%s has flashing parts on its private hit material" % id)
	# visual_root: the death squash target.
	var root_a: Node3D = a.visual_root
	if CUSTOM_BODY.has(id):
		check(root_a != null and String(root_a.name) == String(CUSTOM_BODY[id]) and root_a.get_parent() == a,
			"%s squashes its own %s" % [id, CUSTOM_BODY[id]])
	else:
		check(root_a == a.mesh, "%s squashes its capsule" % id)
	# Ground shadows: one shared plane per footprint, private materials.
	var shadow_a := a.get_node_or_null("GroundShadow") as MeshInstance3D
	var shadow_b := b.get_node_or_null("GroundShadow") as MeshInstance3D
	check(shadow_a != null and shadow_b != null and a.ground_shadow == shadow_a, "%s has its ground shadow" % id)
	if shadow_a != null and shadow_b != null:
		check(shadow_a.mesh is PlaneMesh and shadow_a.mesh == shadow_b.mesh and SharedGeometry.is_shared(shadow_a.mesh),
			"%s ground shadows share one immutable plane" % id)
		var shade_a := shadow_a.material_override as StandardMaterial3D
		var shade_b := shadow_b.material_override as StandardMaterial3D
		check(shade_a != null and shade_b != null and shade_a != shade_b, "%s shadow materials remain private" % id)
		if shade_a != null and shade_b != null:
			check(shade_a.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST
				and shade_a.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA
				and shade_a.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED
				and shade_a.render_priority == PixelShadows.DRAW_PRIORITY and not shade_a.no_depth_test
				and shade_a.albedo_texture != null and shade_a.albedo_texture == shade_b.albedo_texture
				and shadow_a.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
				"%s shadow keeps the nearest pixel texture, alpha band, depth test and draw priority" % id)
			if id != "carrion_vulture":
				check(shade_a.albedo_color == PixelShadows.SHADOW_COLOR, "%s shadow keeps the shared shadow colour" % id)
	# Collision shapes are physics resources: still private per enemy.
	var body_a := a.get_node_or_null("CollisionShape3D") as CollisionShape3D
	var body_b := b.get_node_or_null("CollisionShape3D") as CollisionShape3D
	var contact_a := a.get_node_or_null("ContactArea/CollisionShape3D") as CollisionShape3D
	var contact_b := b.get_node_or_null("ContactArea/CollisionShape3D") as CollisionShape3D
	if body_a != null and body_b != null and contact_a != null and contact_b != null:
		check(body_a.shape != body_b.shape and contact_a.shape != contact_b.shape and body_a.shape is CapsuleShape3D,
			"%s collision shapes stay private per enemy (not touched by this pass)" % id)
	if TWO_INSTANCE_TYPES.has(id):
		check(visible_instances(a) == 2, "%s draws exactly two instances: body and ground shadow (got %d)" % [id, visible_instances(a)])
	# Telegraphs and phase visuals start hidden.
	match id:
		"jackal":
			check(not a.lane.visible and a.lane.mesh == b.lane.mesh and a.lane_fill.mesh == b.lane_fill.mesh,
				"Jackal lanes start hidden on shared, never-resized geometry")
		"carrion_vulture":
			check(not a.is_lane_visible() and not a.is_marker_visible(), "Vulture lane and landing circle start hidden")
		"burrowing_scorpion":
			check(not a.is_marker_visible() and not a.is_trace_visible() and a.body_root.visible,
				"Scorpion starts on the surface with its circle and mound hidden")
		"dune_abomination":
			check(not a.lane.visible and a.body_root.visible, "Abomination starts visible with its lane hidden")
		"thirsting_saint":
			check(not a.lane.visible and a.body_root.visible and a.get_reflection_count() == 0,
				"Saint starts visible with its lane and reflections hidden")


func check_cross_type(spawned: Dictionary) -> void:
	# Equal capsule dimensions share ONE mesh; different ones never do.
	var capsules := {}
	for id: String in IDS:
		var copies: Array = spawned[id]
		if copies.is_empty():
			continue
		var enemy: Node = copies[0]
		var definition: EnemyDefinition = enemy.definition
		var key := Vector2(definition.radius, definition.height)
		var capsule: Mesh = (enemy.mesh as MeshInstance3D).mesh
		for other_key: Vector2 in capsules:
			var other: Mesh = capsules[other_key]
			if other_key == key:
				check(other == capsule, "%s reuses the capsule of an equal-sized type" % id)
			else:
				check(other != capsule, "%s capsule %s never shares a mesh with size %s" % [id, key, other_key])
		capsules[key] = capsule
	# No two distinct cached meshes describe the same geometry (no duplicates).
	var seen := {}
	var duplicates := 0
	for key: int in shared_meshes:
		var snapshot: Dictionary = shared_snapshots[key]
		var description := snapshot.duplicate()
		var material: Variant = description.get("material")
		description.erase("material")
		var text := var_to_str(description) + "#" + str(material.get_instance_id() if material != null else 0)
		if seen.has(text):
			duplicates += 1
			print("  duplicate shared geometry: ", text)
		seen[text] = true
	check(duplicates == 0 and shared_meshes.size() > 10, "equal geometry is cached once across all enemy types (%d meshes)" % shared_meshes.size())


func check_scarab_merge(spawned: Dictionary) -> void:
	var copies: Array = spawned["scarab"]
	var runners: Array = spawned["runner"]
	if copies.size() != 2 or runners.is_empty():
		return
	var a: Node = copies[0]
	var b: Node = copies[1]
	var body := a.get_node_or_null("ScarabBody") as MeshInstance3D
	check(body != null and a.merged_body and a.scarab_body == body and a.visual_root == body,
		"Scarab body is ONE MeshInstance3D named ScarabBody (merged path, squash target)")
	if body == null:
		return
	check(body.get_child_count() == 0 and body.mesh is ArrayMesh and body.mesh.get_surface_count() == 1,
		"the nine Scarab parts are one single-surface mesh, not child nodes")
	check(body.material_override == a.hit_material and body.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		and body.position == Vector3.ZERO and body.rotation == Vector3.ZERO and body.scale == Vector3.ONE,
		"merged Scarab body keeps the private flash material, no shadow casting and the unrotated origin pivot")
	var body_b := b.get_node_or_null("ScarabBody") as MeshInstance3D
	check(body_b != null and body_b.mesh == body.mesh and SharedGeometry.is_shared(body.mesh),
		"every Scarab of one size reuses the cached merged mesh")
	var runner: Node = runners[0]
	check(node_count(a) == node_count(runner) + 1 and node_count(a) - mesh_parts(a).size() == node_count(runner) - mesh_parts(runner).size(),
		"Scarab is the base scene plus ONE body node (was a parent plus nine parts): %d nodes" % node_count(a))
	var definition: EnemyDefinition = a.definition
	# The script's own layout (static, called through the live instance).
	var layout: Array = a.body_layout(definition.radius, definition.height)
	var legs := 0
	for part: Array in layout:
		if String(part[0]) == "Leg":
			legs += 1
	check(layout.size() == 9 and legs == 6, "Scarab layout has two shell halves, a head and six legs")
	var arrays: Array = body.mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var exact := normals.size() == vertices.size() and uvs.size() == vertices.size() and not vertices.is_empty()
	var vertex_cursor := 0
	var index_cursor := 0
	var expected_bounds := AABB()
	for part_index in range(layout.size()):
		var part: Array = layout[part_index]
		var size: Vector3 = part[1]
		var offset: Vector3 = part[2]
		var box := BoxMesh.new()
		box.size = size
		var source: Array = box.get_mesh_arrays()
		var source_vertices: PackedVector3Array = source[Mesh.ARRAY_VERTEX]
		var source_normals: PackedVector3Array = source[Mesh.ARRAY_NORMAL]
		var source_uvs: PackedVector2Array = source[Mesh.ARRAY_TEX_UV]
		var source_indices: PackedInt32Array = source[Mesh.ARRAY_INDEX]
		for k in range(source_vertices.size()):
			var at := vertex_cursor + k
			if not exact or at >= vertices.size():
				exact = false
				break
			if vertices[at].distance_to(source_vertices[k] + offset) > 0.00001 \
					or normals[at].distance_to(source_normals[k]) > 0.001 \
					or uvs[at].distance_to(source_uvs[k]) > 0.00001:
				exact = false
		for k in range(source_indices.size()):
			var at := index_cursor + k
			if at >= indices.size() or indices[at] != source_indices[k] + vertex_cursor:
				exact = false
				break
		var part_bounds := AABB(offset - size * 0.5, size)
		expected_bounds = part_bounds if part_index == 0 else expected_bounds.merge(part_bounds)
		vertex_cursor += source_vertices.size()
		index_cursor += source_indices.size()
	check(exact and vertex_cursor == vertices.size() and index_cursor == indices.size(),
		"merged Scarab mesh is the exact vertex/normal/UV/index data of its nine BoxMesh parts")
	var bounds: AABB = body.mesh.get_aabb()
	check(bounds.position.distance_to(expected_bounds.position) < 0.0001 and bounds.size.distance_to(expected_bounds.size) < 0.0001,
		"merged Scarab silhouette bounds equal the nine former parts")


# ---------------------------------------------------- per-instance behaviour --

func check_private_flash(id: String, a: Node, b: Node) -> void:
	var material_a: StandardMaterial3D = a.hit_material
	var material_b: StandardMaterial3D = b.hit_material
	var b_enabled := material_b.emission_enabled
	var b_energy := material_b.emission_energy_multiplier
	var b_emission := material_b.emission
	a._play_hit_feedback(false)
	check(material_a.emission_enabled and is_equal_approx(material_a.emission_energy_multiplier, 4.0)
		and material_a.emission == Color.WHITE, "%s hit flash lights its own private material" % id)
	check(material_b.emission_enabled == b_enabled and is_equal_approx(material_b.emission_energy_multiplier, b_energy)
		and material_b.emission == b_emission, "%s hit flash never reaches its twin" % id)
	var tween: Tween = a.hit_tween
	tween.custom_step(0.05)
	check(material_a.emission_energy_multiplier < 4.0 and material_a.emission_energy_multiplier > 0.0
		and is_equal_approx(material_b.emission_energy_multiplier, b_energy), "%s flash fades per instance" % id)
	tween.custom_step(1.0)
	check(material_a.emission_enabled == b_enabled, "%s flash returns to the same base glow as its idle twin" % id)


func check_animation_isolation(id: String, a: Node, b: Node) -> void:
	var b_root: Node3D = b.visual_root
	var b_transform := b_root.transform
	match id:
		"scarab":
			a.velocity = Vector3(1.0, 0.0, 0.0)
			a._after_move(1.0 / 60.0)
			var body_a: Node3D = a.scarab_body
			var body_b: Node3D = b.scarab_body
			check(is_equal_approx(body_a.rotation.y, atan2(-1.0, -0.0)) and is_zero_approx(body_b.rotation.y),
				"the merged Scarab body turns with its own movement only")
			a.velocity = Vector3.ZERO
		"bloated":
			a._after_move(0.5)
			var belly_a: MeshInstance3D = a.belly
			var belly_b: MeshInstance3D = b.belly
			check(belly_a.scale != Vector3.ONE and belly_b.scale == Vector3.ONE and belly_a.mesh == belly_b.mesh,
				"breathing scales only this Bloated's belly node, never the shared sphere")
		"jackal":
			a.charge_origin = a.global_position
			a.charge_direction = Vector3.FORWARD
			a._show_lane()
			a._update_lane(0.5)
			var fill_a: Node3D = a.lane_fill
			var fill_b: Node3D = b.lane_fill
			check(a.lane.visible and not b.lane.visible and fill_a.scale.z < 1.0 and fill_b.scale == Vector3.ONE,
				"a Jackal telegraph fills only its own lane (node scale on shared geometry)")
			a.lane.visible = false
		"carrion_vulture":
			var lane_b: BoxMesh = b._lane.mesh
			var size_b := lane_b.size
			a.dive_origin = a.global_position
			a.strike_center = a.global_position + Vector3(0.0, 0.0, -4.0)
			a.dive_distance = 4.0
			a._show_lane()
			var lane_a: BoxMesh = a._lane.mesh
			check(a.is_lane_visible() and is_equal_approx(lane_a.size.z, 4.0) and lane_b.size == size_b and lane_a != lane_b,
				"resizing one Vulture's dive lane leaves its twin's private lane untouched")
			a._hide_lane()
		"burrowing_scorpion":
			a.state = a.ScorpionState.TUNNEL
			a._update_visuals(0.0)
			var body_a: Node3D = a.body_root
			var body_b: Node3D = b.body_root
			check(not body_a.visible and not a._ground_shadow_visible() and body_b.visible and b._ground_shadow_visible(),
				"a tunnelling Scorpion hides only its own body and shadow")
			a._update_visuals(0.2)
			var puffs_a := 0
			var puffs_b := 0
			for puff: MeshInstance3D in a._dust:
				if puff.visible:
					puffs_a += 1
			for puff: MeshInstance3D in b._dust:
				if puff.visible:
					puffs_b += 1
			check(puffs_a > 0 and puffs_b == 0 and a.is_trace_visible() and not b.is_trace_visible(),
				"dust and mound (shared geometry) appear only for the tunnelling Scorpion")
			a.state = a.ScorpionState.SURFACE
			a._update_visuals(0.0)
			check(body_a.visible and not a.is_trace_visible(), "surfacing shows the Scorpion body again")
		"dune_abomination", "thirsting_saint":
			a._set_state(a.BossState.BURROW)
			a._set_state(a.BossState.HIDDEN)
			var body_a: Node3D = a.body_root
			var body_b: Node3D = b.body_root
			check(not body_a.visible and not a._ground_shadow_visible() and body_b.visible and b._ground_shadow_visible(),
				"a hidden %s hides only its own body" % id)
			check(a.emerge_at(a.global_position) and body_a.visible, "re-emerging shows the %s body again" % id)
			var lane_b: BoxMesh = b.lane.mesh
			var size_b := lane_b.size
			a.active_pattern = BossAttackPattern.new()
			a.aim_origin = a.global_position
			a.aim_direction = Vector3.FORWARD
			a.charge_distance_snapshot = 6.0
			a._show_lane()
			var lane_a: BoxMesh = a.lane.mesh
			var length: float = a.get_lane_length()
			check(a.lane.visible and is_equal_approx(lane_a.size.z, length) and lane_b.size == size_b
				and not SharedGeometry.is_shared(lane_a), "resizing one %s charge lane leaves its twin untouched" % id)
			a._hide_lane()
			a.active_pattern = null
			a.charge_distance_snapshot = -1.0
			if id == "thirsting_saint":
				a.strike_points.clear()
				a.strike_points.append(a.global_position + Vector3(3.0, 0.0, 0.0))
				a.strike_points.append(a.global_position + Vector3(-3.0, 0.0, 0.0))
				a._show_reflections()
				check(a.get_reflection_count() == 2 and b.get_reflection_count() == 0,
					"Saint reflections (shared geometry) appear only for the telegraphing Saint")
				a._hide_reflections()
				a.strike_points.clear()
	check(b_root.transform == b_transform, "%s twin body transform is untouched by the sibling's animation" % id)


func check_vulture_shadow_fade(a: Node, b: Node) -> void:
	var shadow_a: MeshInstance3D = a._shadow
	var shadow_b: MeshInstance3D = b._shadow
	var shade_a: StandardMaterial3D = a._shadow_material
	var shade_b: StandardMaterial3D = b._shadow_material
	check(shadow_a == a.get_node("GroundShadow") and shadow_a.mesh == shadow_b.mesh and shade_a != shade_b
		and shade_a == shadow_a.material_override, "Vultures share the shadow plane but own their shadow materials")
	a.state = a.VultureState.CIRCLE
	b.state = b.VultureState.RECOVER
	a._update_visuals()
	b._update_visuals()
	var high_alpha := shade_a.albedo_color.a
	var low_alpha := shade_b.albedo_color.a
	var bird_a: Node3D = a.bird_root
	var bird_b: Node3D = b.bird_root
	check(high_alpha < low_alpha and shadow_a.scale.x > shadow_b.scale.x,
		"an airborne Vulture fades and spreads only its own shadow")
	check(bird_a.position.y > bird_b.position.y + 0.5 and bird_b.position.y < 0.05,
		"the airborne body is lifted while the grounded twin stays down")
	a.state = a.VultureState.RECOVER
	b.state = b.VultureState.CIRCLE
	a._update_visuals()
	b._update_visuals()
	check(is_equal_approx(shade_a.albedo_color.a, low_alpha) and is_equal_approx(shade_b.albedo_color.a, high_alpha),
		"swapping heights swaps the per-instance fades (no shared shadow state)")
	check(shade_a.albedo_texture == shade_b.albedo_texture and shade_a.texture_filter == BaseMaterial3D.TEXTURE_FILTER_NEAREST
		and shade_b.render_priority == PixelShadows.DRAW_PRIORITY and not shade_b.no_depth_test
		and shade_b.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA,
		"faded Vulture shadows keep the nearest pixel texture, alpha blending, depth test and draw priority")
	a.state = a.VultureState.APPROACH
	b.state = b.VultureState.APPROACH
	a._update_visuals()
	b._update_visuals()


func check_lethal_squash(id: String, a: Node, b: Node) -> void:
	# Visual death feedback only (no kill pipeline): squash/collapse of the
	# visual_root node, never of a shared mesh, never of the twin.
	var root_a: Node3D = a.visual_root
	var root_b: Node3D = b.visual_root
	var b_scale := root_b.scale
	var b_position := root_b.position
	a._play_hit_feedback(true)
	var tween: Tween = a.hit_tween
	tween.custom_step(0.04)
	check(root_a.scale.y < 1.0 and root_a.scale.x > 1.0, "%s lethal feedback squashes its own visual root" % id)
	check(root_b.scale == b_scale and root_b.position == b_position, "%s twin is not squashed" % id)
	tween.custom_step(5.0)
	check(a.is_queued_for_deletion() and not b.is_queued_for_deletion(), "%s squash ends by freeing only that enemy" % id)


func check_shared_unchanged() -> void:
	var changed := 0
	for key: int in shared_snapshots:
		var mesh: Mesh = shared_meshes[key]
		if describe(mesh) != shared_snapshots[key]:
			changed += 1
			print("  changed shared mesh: ", mesh.get_class(), " ", shared_snapshots[key], " -> ", describe(mesh))
	check(changed == 0 and not shared_snapshots.is_empty(),
		"no shared mesh changed through flashes, phases, telegraphs, animations and deaths (%d meshes)" % shared_snapshots.size())


# ------------------------------------------------------------- cache bounds --

func check_cache_bounds(arena: Node, spawned: Dictionary, origin: Vector3) -> void:
	var probe := SharedGeometry.box(Vector3(0.123, 0.456, 0.789))
	check(probe == SharedGeometry.box(Vector3(0.123, 0.456, 0.789)) and SharedGeometry.is_shared(probe)
		and probe.size == Vector3(0.123, 0.456, 0.789), "an equal box configuration returns one cached, correctly sized mesh")
	check(probe != SharedGeometry.box(Vector3(0.123, 0.456, 0.7891)) and probe != SharedGeometry.box(Vector3(0.456, 0.123, 0.789)),
		"nearly equal or permuted sizes get different meshes")
	var round_ball: Mesh = SharedGeometry.ball(0.2)
	var same_sphere: Mesh = SharedGeometry.sphere(0.2, 0.4)
	var taller_sphere: Mesh = SharedGeometry.sphere(0.2, 0.41)
	check(round_ball == same_sphere and round_ball != taller_sphere, "sphere keys use radius AND height exactly")
	var fine_disc := SharedGeometry.cylinder(0.3, 0.3, 0.02, 40)
	var coarse_disc := SharedGeometry.cylinder(0.3, 0.3, 0.02, 10)
	check(fine_disc != coarse_disc and fine_disc.radial_segments == 40 and coarse_disc.radial_segments == 10,
		"cylinder keys include the segment count")
	var plain_ring: Mesh = SharedGeometry.torus(0.3, 0.4)
	var marker_ring: Mesh = SharedGeometry.torus(0.3, 0.4, 48, 6)
	check(plain_ring != marker_ring, "torus keys include rings and ring segments")
	var box_mesh: Mesh = SharedGeometry.box(Vector3.ONE)
	var prism_mesh: Mesh = SharedGeometry.prism(Vector3.ONE)
	var plane_mesh: Mesh = SharedGeometry.plane(Vector2.ONE)
	check(box_mesh != prism_mesh and box_mesh is BoxMesh and prism_mesh is PrismMesh and plane_mesh is PlaneMesh,
		"equal numbers of different primitive kinds never collide")
	# Fill the cache to its finite capacity, then ask for new configurations.
	var guard := 0
	while SharedGeometry.entry_count() < SharedGeometry.MAX_ENTRIES and guard <= SharedGeometry.MAX_ENTRIES:
		SharedGeometry.box(Vector3(100.0 + float(guard), 1.0, 1.0))
		guard += 1
	check(SharedGeometry.entry_count() == SharedGeometry.MAX_ENTRIES, "the cache fills to exactly its finite capacity")
	var overflows_before: int = SharedGeometry.overflows
	var first_overflow := SharedGeometry.box(Vector3(9000.0, 1.0, 1.0))
	var second_overflow := SharedGeometry.box(Vector3(9000.0, 1.0, 1.0))
	check(first_overflow != second_overflow and not SharedGeometry.is_shared(first_overflow)
		and first_overflow.size == Vector3(9000.0, 1.0, 1.0),
		"a new configuration at capacity gets a correct PRIVATE mesh (the pre-cache behaviour)")
	check(SharedGeometry.overflows == overflows_before + 2 and SharedGeometry.entry_count() == SharedGeometry.MAX_ENTRIES,
		"a full cache never grows")
	check(SharedGeometry.box(Vector3(0.123, 0.456, 0.789)) == probe, "existing entries stay shared while the cache is full")
	var private_merge := SharedGeometry.merged_boxes([[Vector3(0.3, 0.3, 0.3), Vector3(0.0, 1.0, 0.0)]])
	check(private_merge != null and not SharedGeometry.is_shared(private_merge) and private_merge.get_surface_count() == 1,
		"a new merged body at capacity is built privately instead of failing")
	# Real spawns keep working with a full cache.
	var survivors: Array = spawned["scarab"]
	var scarab_definition: EnemyDefinition = load("res://data/enemies/scarab.tres")
	var late: Node = arena.director.spawn_definition(scarab_definition, {}, origin + Vector3(0.0, 0.0, 14.0))
	check(late != null, "a Scarab still spawns while the cache is full")
	if late != null:
		late.set_physics_process(false)
		var late_body := late.get_node_or_null("ScarabBody") as MeshInstance3D
		var known_body: MeshInstance3D = null
		if survivors.size() == 2 and is_instance_valid(survivors[1]):
			known_body = (survivors[1] as Node).get_node_or_null("ScarabBody") as MeshInstance3D
		check(late_body != null and known_body != null and late.merged_body and late_body.mesh == known_body.mesh,
			"a Scarab spawned at full capacity still reuses the cached merged body")
