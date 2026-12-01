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
# ---------------------------------------------------------------------------

@export var display_name: String = "Map"
# Stages may be listed in any order; the latest start_time <= elapsed wins.
# Since package 2 the stages are read by the points-budget SpawnDirector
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
