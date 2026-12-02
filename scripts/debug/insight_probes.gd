extends Node3D

# Developer-only visibility samples, never a production discovery/encounter.
# DebugHooks loads this file dynamically inside its existing fixture gate.
# Each sample contains only a mesh and label: no physics, loot or AI. Reset
# frees them with the fixture; relocating/reusing them cannot grant rewards.
func configure(insight: InsightState, mutations: MutationState) -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	var requirements := [[1, "any"], [2, "any"], [3, "any"], [2, "human"], [2, "mutated"]]
	for index in range(requirements.size()):
		var entry: Array = requirements[index]
		var gate := InsightVisibility.new()
		gate.name = "Probe%d" % index
		gate.required_rank = int(entry[0])
		gate.required_identity = String(entry[1])
		gate.position = Vector3((float(index) - 2.0) * 2.0, 0.0, 0.0)
		add_child(gate)
		gate.bind(insight, mutations)
		var mesh := MeshInstance3D.new()
		var shape := CylinderMesh.new()
		shape.top_radius = 0.25
		shape.bottom_radius = 0.4
		shape.height = 0.8
		mesh.mesh = shape
		mesh.position.y = 0.4
		var material := StandardMaterial3D.new()
		material.albedo_color = Color(0.35, 0.75, 0.9)
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mesh.material_override = material
		gate.add_child(mesh)
		var label := Label3D.new()
		label.text = "Insight %d\n%s" % [int(entry[0]), String(entry[1])]
		label.font_size = 32
		label.pixel_size = 0.008
		label.position.y = 1.4
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		gate.add_child(label)
