class_name MutationState
extends RefCounted

# Visual identity gates can react immediately without frame-by-frame polling.
signal identity_changed

# Per-run identity, separate from temporary infection. A Cure can make the
# player healthy without making them Human again. Future encounters should
# query is_human()/get_id(), not RunState.infected or the player's colour.
# No singleton or shared resource is changed; Restart creates a new instance.
const HUMAN := &"human"
const DEFINITIONS := [
	preload("res://data/mutations/infected_arm.tres"),
	preload("res://data/mutations/mutated_legs.tres"),
	preload("res://data/mutations/fevered_body.tres"),
]
var recovered := false
# Empty means undecided; HUMAN means explicitly declined for this run.
var choice: StringName = &""


func note_recovery() -> void:
	# Called ONLY when collect_cure() heals an infection already in progress.
	# Stored Cures preventing a new episode never reach this boundary.
	recovered = true


func has_pending_choice() -> bool:
	return recovered and choice == &""


func is_human() -> bool:
	return choice == &"" or choice == HUMAN


func get_id() -> StringName:
	return HUMAN if is_human() else choice


static func get_definition(id: StringName) -> MutationDefinition:
	for definition: MutationDefinition in DEFINITIONS:
		if definition.id == id:
			return definition
	return null


func multiplier(field: StringName) -> float:
	var definition := get_definition(choice)
	return definition.multiplier(field) if definition != null else 1.0


func hit_penalty_add() -> float:
	var definition := get_definition(choice)
	return definition.hit_penalty_add() if definition != null else 0.0


func can_choose(id: StringName, interval: float, floor_interval: float) -> bool:
	if not has_pending_choice():
		return false
	if id == HUMAN:
		return true
	var definition := get_definition(id)
	if definition == null:
		return false
	# Do not charge a permanent downside for an attack-rate benefit that is
	# already completely lost to the weapon floor. Checked again on commit.
	if definition.attack_rate_multiplier > 1.0:
		return maxf(floor_interval, interval / definition.attack_rate_multiplier) < interval - 0.00001
	return true


func choose(id: StringName, interval: float, floor_interval: float) -> bool:
	# Invalid IDs, duplicates and late clicks have no side effects.
	if not can_choose(id, interval, floor_interval):
		return false
	choice = id
	identity_changed.emit()
	return true


func options(interval: float, floor_interval: float) -> Array:
	# Package 11: titles/descriptions are SOURCE messages (resource text),
	# rendered in the current language by the menu; the description stays
	# one catalog entry (its line break is part of the message).
	var result: Array = []
	for definition: MutationDefinition in DEFINITIONS:
		var enabled := can_choose(definition.id, interval, floor_interval)
		var lines: Array = [LocText.msg(definition.description)]
		if not enabled:
			lines.append(LocText.msg("Unavailable: attack rate already capped"))
		result.append({"kind": definition.id, "title": LocText.msg(definition.display_name),
			"lines": lines, "enabled": enabled})
	result.append({"kind": HUMAN, "title": LocText.msg("Remain Human"),
		"lines": [LocText.msg("Keep your humanity. No bonus or penalty."), LocText.msg("No further mutation offers this run.")],
		"enabled": has_pending_choice()})
	return result


func apply_weapon_stats(stats: WeaponStats, weapon: WeaponDefinition) -> void:
	# Only fresh stat objects are passed here. Rebuilds start from weapon and
	# ranks every time, so refreshes never compound or mutate old payloads.
	stats.damage *= multiplier(&"damage_multiplier")
	stats.interval = maxf(maxf(weapon.minimum_interval, WeaponStats.HARD_MIN_INTERVAL),
		stats.interval / multiplier(&"attack_rate_multiplier"))


func to_snapshot() -> Dictionary:
	return {"recovered": recovered, "choice": String(choice), "human": is_human()}


func restore_snapshot(data: Dictionary) -> void:
	# Derive identity from the validated ID, never trust a separate human bit.
	recovered = bool(data.get("recovered", false))
	var id := StringName(str(data.get("choice", "")))
	choice = &""
	if recovered and (id == HUMAN or get_definition(id) != null):
		choice = id
	identity_changed.emit()
