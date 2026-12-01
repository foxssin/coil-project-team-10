class_name EnemySpawnStage
extends Resource

# ---------------------------------------------------------------------------
# EnemySpawnStage: one row of a map's enemy mixture timeline.
#
# A stage becomes active once the run's active elapsed time (which freezes
# while the upgrade menu pauses the game) reaches start_time. It stays
# active until a later stage starts. MapDefinition chooses the stage; this
# Resource only turns a random roll into an EnemyDefinition.
#
# WEIGHTS
# enemies[i] is chosen with probability weights[i] / sum(weights). Weights
# do not need to add up to 1. The ORDER matters only for reproducing a given
# roll exactly: entries are tested from first to last with a running sum,
# which matches the previous hardcoded "if roll < 0.2 ... elif roll < 0.55"
# chain in arena.gd when the weights are 0.2, 0.35 and 0.45.
# ---------------------------------------------------------------------------

@export var start_time: float = 0.0
@export var enemies: Array[EnemyDefinition] = []
@export var weights: PackedFloat32Array = PackedFloat32Array()


func choose(roll: float) -> EnemyDefinition:
	# roll is expected in [0, 1). Missing weights count as 1.0 so a designer
	# who adds an enemy but forgets its weight still sees it spawn.
	if enemies.is_empty():
		return null
	var total := 0.0
	for index in range(enemies.size()):
		total += _weight_at(index)
	if total <= 0.0:
		return enemies[0]
	var threshold := clampf(roll, 0.0, 1.0) * total
	var running := 0.0
	for index in range(enemies.size()):
		running += _weight_at(index)
		if threshold < running:
			return enemies[index]
	# Floating-point rounding can leave roll == total; return the last entry.
	return enemies[enemies.size() - 1]


func choose_filtered(roll: float, cost_bias: float = 0.0, excluded: Dictionary = {}) -> EnemyDefinition:
	# Package 2 (SpawnDirector) variant of choose():
	#   cost_bias  every weight is multiplied by spawn_cost ^ cost_bias. 0.0
	#              gives exactly the stage weights; 1.0 makes a 5-point enemy
	#              five times as likely as its weight alone (late-run shift
	#              towards tougher enemies, see DirectorRules "Mixture shift").
	#   excluded   {definition id: true} for variants that already reached
	#              their EnemyDefinition.max_alive. They get weight 0, so the
	#              roll is spread over the remaining entries WITHOUT a retry
	#              loop (one roll, deterministic for a seeded RNG).
	# Returns null when every entry is excluded or weightless.
	if enemies.is_empty():
		return null
	var effective := PackedFloat32Array()
	effective.resize(enemies.size())
	var total := 0.0
	for index in range(enemies.size()):
		var definition := enemies[index]
		var weight := _weight_at(index)
		if definition == null or excluded.has(definition.id):
			weight = 0.0
		elif cost_bias > 0.0:
			weight *= pow(maxf(definition.spawn_cost, 0.1), cost_bias)
		effective[index] = weight
		total += weight
	if total <= 0.0:
		return null
	var threshold := clampf(roll, 0.0, 1.0) * total
	var running := 0.0
	var last_valid: EnemyDefinition = null
	for index in range(enemies.size()):
		if effective[index] <= 0.0:
			continue
		last_valid = enemies[index]
		running += effective[index]
		if threshold < running:
			return enemies[index]
	# Rounding can leave roll == total; return the last selectable entry.
	return last_valid


func _weight_at(index: int) -> float:
	return maxf(0.0, weights[index]) if index < weights.size() else 1.0
