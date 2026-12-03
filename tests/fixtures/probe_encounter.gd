extends RunEncounter

# Test-only RunEncounter. It proves that the generic Arena drives authored
# encounters through the contract alone (no concrete encounter, area or
# reward is known to the Arena). Never referenced by production code.

var bound_count := 0
var advances := 0
var area_entries: Array[StringName] = []
var results := 0
var sealed := true


func _on_bound() -> void:
	bound_count += 1


func advance(_delta: float) -> void:
	if is_in_bound_area():
		advances += 1


func on_area_entered(area: StringName) -> void:
	area_entries.append(area)


func travel_block_reason() -> StringName:
	return &"probe" if sealed and is_in_bound_area() else &""


func sealed_portal_caption() -> String:
	return "PROBE SEALED"


func interaction_block_reason() -> String:
	return "Probe blocks interaction" if sealed and is_in_bound_area() else ""


func summon_block_reason() -> String:
	return "Probe blocks summon" if sealed and is_in_bound_area() else ""


func on_run_result() -> void:
	results += 1


func snapshot() -> Dictionary:
	return {"advances": advances, "results": results}
