class_name MapDefinition
extends Resource

# ---------------------------------------------------------------------------
# MapDefinition: per-map rules that used to be hardcoded inside arena.gd.
#
# CURRENT SCOPE (deliberately small)
# - which enemy variants appear, and when (spawn_stages)
# - which music cue the arena requests (music_cue; empty = no arena music)
# AreaDefinition references this map's spawn mix and a separate visual scene.
# AreaController swaps that visual under AreaRoot while the SAME Arena and
# run models stay alive. Ground and lighting belong to scenes/areas/; spawn
# markers remain under Arena/SpawnPoints. Arena.map is the surface fallback.
# To add an area, register an AreaDefinition with its visual scene/map and
# portal metadata; do not duplicate the whole arena or reset its run state.
#
# STABLE ID (meta progression)
# `id` names this spawn-rule/music resource for unlock rules and run facts
# (&"desert_dunes", &"sunken_cistern"). It is NOT an AreaDefinition.id
# (&"surface", &"cistern" name the areas of a live run) and it does not make
# a map selectable. Only maps listed in ProgressionCatalog.starting_maps are
# starting worlds; today that is the Desert Dunes, the Arena's home map.
# ---------------------------------------------------------------------------

@export var id: StringName = &""
@export var display_name: String = "Map"
# Stages may be listed in any order; the latest start_time <= elapsed wins.
# The stages are read by the points-budget SpawnDirector
# (scripts/director/spawn_budget.gd): a stage UNLOCKS variants and gives
# their relative weights; how OFTEN anything arrives is the director's
# income (DirectorRules), and each variant's EnemyDefinition.spawn_cost.
# Desert Dunes: Walkers; Runners from 60 s; Jackals from 90 s; Tanks from
# 120 s; Bloated Zombies from 165 s; a heavier late mix from 240 s.
@export var spawn_stages: Array[EnemySpawnStage] = []
# Music cue ID from scripts/audio/sound_bank.gd. Empty keeps the arena quiet
# apart from sound effects (the title theme fades out when a run begins).
# Desert Dunes uses &"desert_combat", the looping arena theme.
@export var music_cue: StringName = &""
# Optional rescue carrier body. Null preserves the surface Tank.
@export var rescue_enemy: EnemyDefinition


func get_stage(elapsed: float) -> EnemySpawnStage:
	var best: EnemySpawnStage = null
	for stage in spawn_stages:
		if stage == null or stage.start_time > elapsed:
			continue
		if best == null or stage.start_time >= best.start_time:
			best = stage
	return best


func choose_enemy(elapsed: float, roll: float) -> EnemyDefinition:
	# Returning null is allowed: Enemy falls back to its default Walker data.
	var stage := get_stage(elapsed)
	return stage.choose(roll) if stage != null else null
