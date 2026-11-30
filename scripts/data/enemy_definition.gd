class_name EnemyDefinition
extends Resource

# ---------------------------------------------------------------------------
# EnemyDefinition: stats, body size, color and sounds for one enemy variant.
#
# OWNERSHIP
# Files live in res://data/enemies/. MapDefinition spawn stages reference
# them; Arena picks one per spawn and assigns it to enemy.definition BEFORE
# add_child(), so Enemy._ready() can size its capsule from these values.
# Health, knockback and death state remain per-instance in enemy.gd.
#
# PHYSICS ASSUMPTIONS
# The capsule root stays at floor level and its center is raised by
# height / 2. Bullets travel on the horizontal plane at Y = 0.9 (player
# capsule center), so height must stay above roughly 1.0, otherwise bullets
# pass over the enemy. Radius also sets the lethal contact area (+0.05).
#
# ADDING A VARIANT
# Duplicate walker.tres, change the values, then add it with a weight to a
# stage in a MapDefinition (data/maps/*.tres). No script edit is required.
# ---------------------------------------------------------------------------

@export var id: StringName = &"walker"
@export var display_name: String = "Walker"
# World units per second while chasing the player.
@export var movement_speed: float = 2.0
# Number of damage points before death; 1 means any hit kills.
@export var max_health: int = 1
@export var radius: float = 0.45
@export var height: float = 1.8
# Base albedo; the white emission flash on hit is shared by all variants.
@export var color: Color = Color(0.85, 0.08, 0.07)

@export_group("Audio")
# Sound IDs from scripts/audio/sound_bank.gd. GameAudio throttles the whole
# "enemy_voice" group, so large waves cannot stack dozens of groans.
@export var spawn_sound: StringName = &""
# Chance (0..1) that a spawn even requests its voice. Lower values for common
# enemies keep the crowd readable; Tanks use 1.0 so they are always announced.
@export_range(0.0, 1.0) var spawn_sound_chance: float = 0.5
# Played for non-lethal hits (only multi-health variants can survive a hit).
@export var hit_sound: StringName = &"enemy_hit"
@export var death_sound: StringName = &""
