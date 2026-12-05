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
# pass over the enemy. Radius also sets the infecting contact area (+0.05).
#
# ADDING A VARIANT
# Duplicate walker.tres, change the values, then add it with a weight to a
# stage in a MapDefinition (data/maps/*.tres). No script edit is required.
#
# DIRECTOR, BEHAVIOR AND ATTACK MODULES
# - spawn_cost / max_alive feed the points-budget SpawnDirector.
# - scene selects an alternative enemy scene whose script EXTENDS enemy.gd
#   (null = the shared scenes/enemies/enemy.tscn chaser). The Jackal uses this for
#   its circling/charging state machine, the Bloated Zombie for its body.
# - charge_attack (ChargeAttack), special_attack (SpecialistAttack) and
#   death_hazard (HazardDefinition) are small data modules. An enemy without
#   them simply has no such attack.
# - body_shove_resistance / body_shove_max_speed / body_mass (group "Body")
#   decide how solid the body is against walking pushes (see the group).
# Like every definition this resource is shared and READ-ONLY: per-instance
# difficulty (health multiplier, elite status, XP) is passed to the enemy
# by the director (Enemy.configure_spawn) and never written back here.
# ---------------------------------------------------------------------------

@export var id: StringName = &"walker"
@export var display_name: String = "Walker"
# Bosses need BossDirector's setup and encounter ownership. Mark them by
# role, never by a filename convention: renaming an asset must not turn it
# into an ordinary debug or trial-wave spawn. Defaults keep existing chasers
# unchanged; BossDefinition.enemy provides a fallback for older untagged data.
@export var is_boss: bool = false
# World units per second while chasing the player.
@export var movement_speed: float = 2.0
# Number of damage points before death; 1 means any hit kills. Damage is a
# float, so 3 health can take 1.5 + 1.5 from upgraded hits.
@export var max_health: int = 1
# Fraction of knockback ignored (0 = full push, 0.6 = keeps 40%). The
# shipped Walker/Runner/Tank keep 0 so the existing saber push is unchanged.
# Boss definitions can use a high value (the Dune Abomination uses 0.85),
# reducing Heavy Impact and scythe knockback without making them ineffective.
@export_range(0.0, 0.95) var knockback_resistance: float = 0.0
@export var radius: float = 0.45
@export var height: float = 1.8
# Base albedo; the white emission flash on hit is shared by all variants.
@export var color: Color = Color(0.85, 0.08, 0.07)

@export_group("Rewards")
# REWARDS. A real kill (the enemy's `defeated` signal) drops its xp_reward
# (scaled by the director, see Enemy.get_xp_reward) as a collectible
# Mutation Shard at the death position; the XP is added only when the player
# collects it (scripts/shards/). Stronger enemies give more: Walker 1,
# Runner 2, Tank 4. Removal for being far away is not a kill and gives
# nothing, not even a shard.
@export_range(0, 1000) var xp_reward: int = 1
# Chance (0..1) that a kill drops a physical cure pickup where the enemy
# fell. The rescue carrier ignores this and always drops one. Shipped
# cure-economy values: Walker 0.15%, Runner 0.3%, Jackal 0.4%,
# Bloated 0.75%, Tank 1%, boss 100%. An ordinary (non-boss) roll is further
# gated by CureEconomyRules (one success per 30 active seconds, at most 2
# ordinary cures on the ground, none while the pouch is full); see
# scripts/economy/cure_economy_model.gd. The default 0 keeps a new variant
# from dropping cures until a designer decides it should. The 0.0001 step
# lets the inspector show these small per-mille values exactly.
@export_range(0.0, 1.0, 0.0001) var cure_drop_chance: float = 0.0

@export_group("Director")
# Points the spawn director pays for one of these (Walker 1, Runner 2,
# Jackal 3, Tank 4, Bloated 5). Higher cost = rarer and later in a run.
@export_range(0.1, 100.0) var spawn_cost: float = 1.0
# At most this many of this variant alive at once (0 = only the global cap).
# Keeps specialists readable: a screen full of charging Jackals is not fair.
@export_range(0, 120) var max_alive: int = 0

@export_group("Behavior")
# Alternative scene (root script must extend scripts/enemies/enemy.gd). Null
# keeps the shared straight-line chaser scene, scenes/enemies/enemy.tscn.
@export var scene: PackedScene
# Telegraphed sprint module (Jackal). Read by scripts/enemies/jackal_enemy.gd.
@export var charge_attack: ChargeAttack
# Specialist attack module: a SpecialistAttack subclass read ONLY by the
# matching specialist script (DiveAttack -> carrion_vulture.gd, BurrowAttack
# -> burrowing_scorpion.gd). Null keeps that script's sanitized defaults; an
# ordinary chaser ignores it. See scripts/enemies/specialist_enemy.gd.
@export var special_attack: SpecialistAttack
# Hazard requested ONCE on a real death (never on distance cleanup or cap
# replacement), e.g. the Bloated Zombie's infectious puddle.
@export var death_hazard: HazardDefinition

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
# Optional attack cues used by behavior scripts (empty = silent). The Jackal
# plays telegraph_sound once when its lane appears and attack_sound once
# when the sprint starts: one cue per event, never per frame.
@export var telegraph_sound: StringName = &""
@export var attack_sound: StringName = &""

@export_group("Body")
# BODY COLLISIONS (scripts/physics/body_contacts.gd). Living, grounded enemy
# capsules are solid: they block the player and each other. Whether a WALKING
# body (the player, or a weapon-knocked neighbour) can move this one is data,
# never an id check in movement code. Deliberately separate from
# knockback_resistance above, which only scales WEAPON knockback.
# Fraction of a walking push this body ignores: 0 = moves with the pusher,
# 1 = immovable by walking (Tank, Bloated, bosses stay obstacles). The
# defaults are the Walker's.
@export_range(0.0, 1.0) var body_shove_resistance: float = 0.5
# Fastest any shove may move this body, in m/s (hard bounded in code too).
@export_range(0.0, 6.0) var body_shove_max_speed: float = 3.5
# Relative weight used when a weapon-knocked enemy bumps into this one:
# heavier neighbours yield less (BodyContacts.mass_factor).
@export_range(0.1, 50.0) var body_mass: float = 1.0


func is_boss_definition(configured_boss: EnemyDefinition = null) -> bool:
	# Shared decision for the debug menu, command validation and trial data.
	# Identity catches an active legacy boss missing its explicit marker;
	# the marker also works for new bosses, duplicates and renamed files.
	return is_boss or (configured_boss != null and self == configured_boss)
