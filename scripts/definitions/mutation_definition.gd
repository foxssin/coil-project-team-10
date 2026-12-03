class_name MutationDefinition
extends Resource

# One permanent, optional trade-off. These resources are shared READ-ONLY:
# choosing one stores its stable ID in MutationState, never edits the resource.
# Weapon multipliers are applied after rank calculations, before attacks copy
# their payload. Walking changes independently of Sand Step distance/speed.
@export var id: StringName = &""
@export var display_name: String = ""
@export_multiline var description: String = ""
@export var damage_multiplier: float = 1.0
@export var move_multiplier: float = 1.0
@export var attack_rate_multiplier: float = 1.0
@export var infection_duration_multiplier: float = 1.0
@export var extra_hit_penalty_add: float = 0.0


func multiplier(field: StringName) -> float:
	# Bound designer data without rewriting it. A malformed multiplier falls
	# back to neutral, so shared resources never inject NaN into live physics.
	var value := float(get(field))
	return clampf(value, 0.1, 3.0) if is_finite(value) else 1.0


func hit_penalty_add() -> float:
	return clampf(extra_hit_penalty_add, 0.0, 30.0) if is_finite(extra_hit_penalty_add) else 0.0
