class_name InsightDiscoveryField
extends Node3D

# One live visual field per arena. Only the current area's sites have
# nodes; placements are remembered for return trips. Stable reward ownership
# is NOT stored here: RunState.insight is the authoritative claim ledger.
# No site has collision/AI. Seeing a silhouette never creates a hidden enemy.
#
# The Mirrored Oasis is appended last (data/insight/thirsting_saint.tres,
# rank 3, surface only). It is a site like the others: a cosmetic pool with a
# kneeling REFLECTION under the water. The reflection is a mesh, never an
# enemy: the Thirsting Saint only exists after the player confirms the summon
# and the BossDirector spawns it through the SpawnDirector. Appending (not
# inserting) keeps the placement ring radius and RNG stream of the three
# older sites unchanged (each site derives them from its own index/id).
# The site hides itself through InsightVisibility once its activation id is
# recorded, so a used mirror cannot be examined again on a return trip.
# The notice payload is a LocText descriptor (rendered by the HUD in the
# current language), never a pre-built English string.
signal notice(message: Dictionary)

const DEFINITIONS := [
	preload("res://data/insight/traces.tres"),
	preload("res://data/insight/memory_cache.tres"),
	preload("res://data/insight/echo_shrine.tres"),
	preload("res://data/insight/thirsting_saint.tres"),
]
const MAX_AREAS := 16
# The Memory Cache placeholder chest: [box size, offset, colour] per part.
# Reward chests (scripts/rewards/reward_chest_controller.gd) build the SAME
# geometry from this table with their own shared, immutable materials.
const CACHE_MODEL := [
	[Vector3(0.85, 0.55, 0.55), Vector3(0, 0.3, 0), Color(0.3, 0.85, 0.95, 0.42)],
	[Vector3(0.9, 0.08, 0.08), Vector3(0, 0.55, 0), Color(1, 0.8, 0.4, 0.7)],
]
var state: RunState
var player: Node3D
var area: StringName = &""
var bounds := Rect2()
var seed_value := 0
var placements: Dictionary = {}
var sites: Dictionary = {}
var _seen: Dictionary = {}
# Arena supplies this hint; the field never decides whether a boss/trial
# blocks an interaction. The gameplay boundary validates that separately.
var block_hint := ""


func configure(run: RunState, actor: Node3D, source_seed: int) -> void:
	state = run
	player = actor
	seed_value = source_seed if source_seed != 0 else int(randi())


static func get_definition(id: StringName) -> InsightDiscoveryDefinition:
	for definition: InsightDiscoveryDefinition in DEFINITIONS:
		if definition.id == id:
			return definition
	return null


func set_area_context(id: StringName, area_bounds: Rect2) -> void:
	if area != id:
		# Remove before deferred deletion: old visual gates disconnect now and
		# cannot remain visible/interactive during the destination's fade-in.
		for node in sites.values():
			remove_child(node)
			node.queue_free()
		sites.clear()
	area = id
	bounds = area_bounds


func ensure_sites() -> void:
	# Lazily place each tier when it is first unlocked in this area, near
	# the CURRENT player (rather than miles behind a late Endless level-up).
	# Once placed it stays fixed. Returning cannot reroll positions or claims.
	if state == null or not is_instance_valid(player) or not player.is_inside_tree() or area == &"":
		return
	if state.insight.get_rank() <= 0:
		return
	if not placements.has(area):
		if placements.size() >= MAX_AREAS:
			return
		placements[area] = {}
	var records: Dictionary = placements[area]
	for index in range(DEFINITIONS.size()):
		var definition: InsightDiscoveryDefinition = DEFINITIONS[index]
		if not definition.allows(area) or not state.insight.can_access(definition.required_rank,
				state.mutations.is_human(), StringName(definition.identity)):
			continue
		if definition.reward_kind != "none" and state.insight.has_discovered(definition.claim_id(area)):
			continue
		if not records.has(definition.id):
			# Separate RNG streams leave combat/loot/boss schedules untouched.
			var rng := RandomNumberGenerator.new()
			rng.seed = seed_value ^ String(area).hash() ^ String(definition.id).hash()
			var point: Variant = AreaBounds.ring_point(bounds, player.global_position,
				12.0 + 3.0 * float(index), 2.0, rng.randf_range(0.0, TAU))
			# Tiny or broken bounded rooms simply have no optional site; never
			# place a shrine in a wall, on the player, or in an endless retry loop.
			if not (point is Vector3):
				continue
			records[definition.id] = point
		if not sites.has(definition.id):
			_build_site(definition, records[definition.id])


func advance() -> void:
	# Arena calls only while PLAYING. Visual hints and once-only reveal cues
	# therefore do not run underneath any pause/upgrade/result/travel modal.
	ensure_sites()
	for id: StringName in sites:
		var gate: InsightVisibility = sites[id]
		if not gate.is_visible_in_tree():
			continue
		var definition := get_definition(id)
		var distance := player.global_position.distance_to(gate.global_position)
		var label := gate.get_node("Hint") as Label3D
		label.visible = distance <= 8.0
		# Translated name plus the live world-space PromptBar glyph; the block hint is
		# a source message from Arena. Rendered every PLAYING frame, so a
		# device or language change shows up immediately.
		var prompt := gate.get_node("InteractionPrompt") as Sprite3D
		prompt.visible = false
		var text := LocText.translate(definition.display_name)
		if distance <= InsightDiscoveryModel.INTERACT_DISTANCE and definition.reward_kind != "none":
			if block_hint.is_empty():
				prompt.visible = true
			else:
				text += "\n" + LocText.translate(block_hint)
		label.text = text
		if definition.reward_kind == "none":
			if distance <= 4.0 and state.insight.try_discover(definition.claim_id(area), definition.required_rank):
				GameAudio.play_sfx(&"insight_reveal")
				notice.emit(LocText.msg(definition.describe(state.mutations.is_human())))
		elif distance <= 10.0:
			var seen_key := String(area) + ":" + String(id)
			if not _seen.has(seen_key):
				_seen[seen_key] = true
				GameAudio.play_sfx(&"insight_reveal")
				notice.emit(LocText.msg("Dune Sight reveals a {site}. Approach to examine it.",
					{"site": LocText.msg(definition.display_name)}))


func nearest() -> StringName:
	# Only visible, current-area sites with a real reward can be examined.
	# Proximity is checked again by the model on both open and commit.
	var closest := &""
	var distance := InsightDiscoveryModel.INTERACT_DISTANCE + 0.00001
	for id: StringName in sites:
		var gate: InsightVisibility = sites[id]
		if not gate.is_visible_in_tree() or get_definition(id).reward_kind == "none":
			continue
		var candidate := player.global_position.distance_to(gate.global_position)
		if candidate < distance:
			distance = candidate
			closest = id
	return closest


func get_point(id: StringName) -> Variant:
	# Query used by Arena and explicit debug visits; no synthetic reward path.
	if sites.has(id) and (sites[id] as Node3D).is_visible_in_tree():
		return (sites[id] as Node3D).global_position
	return null


func reserved_points() -> Array[Vector3]:
	# Remembered site positions of the CURRENT area (placed or not yet
	# visible): other content keeps clear of them. Read-only query.
	var points: Array[Vector3] = []
	var records: Variant = placements.get(area, {})
	if records is Dictionary:
		for point: Variant in (records as Dictionary).values():
			if point is Vector3:
				points.append(point)
	return points


func snapshot() -> Dictionary:
	return {"area": area, "seed": seed_value, "placements": placements.duplicate(true),
		"live_sites": sites.size(), "seen": _seen.keys()}


func _build_site(definition: InsightDiscoveryDefinition, point: Vector3) -> void:
	# InsightVisibility supplies rank/identity gating and claim-driven hiding.
	# The fallback meshes are replaceable placeholders, all nonphysical.
	var gate := InsightVisibility.new()
	gate.name = String(definition.id)
	gate.required_rank = definition.required_rank
	gate.required_identity = definition.identity
	if definition.reward_kind != "none":
		gate.hide_after_discovery = definition.claim_id(area)
	add_child(gate)
	gate.global_position = point
	gate.bind(state.insight, state.mutations)
	sites[definition.id] = gate
	var custom: Node = definition.visual_scene.instantiate() if definition.visual_scene != null else null
	if custom is Node3D:
		gate.add_child(custom)
	else:
		if custom != null:
			custom.free()
		_build_placeholder(gate, definition.visual_kind)
	var label := Label3D.new()
	label.name = "Hint"
	# advance() writes already translated text every frame.
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.text = LocText.translate(definition.display_name)
	label.position.y = 3.0
	label.pixel_size = 0.01
	label.font_size = 28
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.modulate = Color(0.65, 0.95, 1.0)
	label.visible = false
	gate.add_child(label)
	var prompt := WorldPrompt.new()
	prompt.name = "InteractionPrompt"
	prompt.position.y = 2.1
	prompt.visible = false
	gate.add_child(prompt)


func _build_placeholder(parent: Node3D, kind: String) -> void:
	var cyan := Color(0.3, 0.85, 0.95, 0.42)
	match kind:
		"traces":
			for step in range(6):
				_box(parent, Vector3(0.16, 0.025, 0.32), Vector3(0.25 if step % 2 == 0 else -0.25,
					0.04, float(step) * 0.45), cyan)
			var shape := CapsuleMesh.new()
			shape.radius = 0.22
			shape.height = 1.4
			_mesh(parent, shape, Vector3(0, 0.9, -1), Color(0.5, 0.8, 1, 0.18))
		"cache":
			for part: Array in CACHE_MODEL:
				_box(parent, part[0], part[1], part[2])
		"shrine":
			_box(parent, Vector3(1.3, 0.15, 1.3), Vector3(0, 0.1, 0), cyan)
			_box(parent, Vector3(0.5, 1.3, 0.5), Vector3(0, 0.8, 0), Color(0.55, 0.45, 0.8, 0.5))
			var orb := SphereMesh.new()
			orb.radius = 0.24
			orb.height = 0.48
			_mesh(parent, orb, Vector3(0, 1.7, 0), Color(1, 0.85, 0.4, 0.75))
		"mirror":
			# A still, sky-coloured pool ringed by pale stones, with
			# an UPSIDE-DOWN kneeling figure "under" the surface (the Saint's
			# reflection). Purely cosmetic: no collision, area or script.
			var pool := CylinderMesh.new()
			pool.top_radius = 1.6
			pool.bottom_radius = 1.6
			pool.height = 0.02
			pool.radial_segments = 32
			_mesh(parent, pool, Vector3(0, 0.03, 0), Color(0.55, 0.85, 1.0, 0.55))
			for index in range(8):
				var angle := TAU * float(index) / 8.0
				_box(parent, Vector3(0.32, 0.22, 0.32), Vector3(cos(angle) * 1.85, 0.11, sin(angle) * 1.85),
					Color(0.92, 0.88, 0.78, 0.8))
			# The kneeling figure lies FLAT on the water (a reflection, not a
			# body): a pale robe shape, a head and a faint golden halo.
			_box(parent, Vector3(0.7, 0.01, 1.0), Vector3(0, 0.045, -0.1), Color(0.75, 0.95, 1.0, 0.3))
			var head := CylinderMesh.new()
			head.top_radius = 0.2
			head.bottom_radius = 0.2
			head.height = 0.01
			_mesh(parent, head, Vector3(0, 0.05, 0.55), Color(0.85, 0.97, 1.0, 0.35))
			var halo := CylinderMesh.new()
			halo.top_radius = 0.34
			halo.bottom_radius = 0.34
			halo.height = 0.008
			_mesh(parent, halo, Vector3(0, 0.048, 0.55), Color(1.0, 0.9, 0.55, 0.35))


func _box(parent: Node3D, size: Vector3, offset: Vector3, color: Color) -> void:
	var shape := BoxMesh.new()
	shape.size = size
	_mesh(parent, shape, offset, color)


func _mesh(parent: Node3D, shape: Mesh, offset: Vector3, color: Color) -> void:
	var visual := MeshInstance3D.new()
	visual.mesh = shape
	visual.position = offset
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	visual.material_override = material
	parent.add_child(visual)
