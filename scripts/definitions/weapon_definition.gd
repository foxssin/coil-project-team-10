class_name WeaponDefinition
extends Resource

# ---------------------------------------------------------------------------
# WeaponDefinition: read-only tuning data for one weapon (or "ability").
#
# OWNERSHIP
# A .tres file in res://data/weapons/ holds one instance of this Resource.
# CharacterDefinition references it, and Player reads it at runtime. Player
# owns the mutable state (cooldowns and its UpgradeState); this Resource must
# never be modified during a run because every Player, menu and future scene
# loading the same .tres file shares a single cached instance.
#
# WHY DATA INSTEAD OF BRANCHES
# Before this file existed, player.gd contained checks such as
# "if character_id == SCATTERGUNNER". Every new character meant hunting for
# those checks. Now a new weapon is a new .tres file: duplicate pistol.tres in
# the FileSystem dock, change the numbers in the Inspector, and assign it to a
# CharacterDefinition. No script edit is needed unless the weapon needs a new
# AttackStyle (see EXTENSION POINT below).
#
# BASE VALUES VERSUS UPGRADES
# This file now only holds the rank-0 weapon and its CAPS. The old fixed
# three upgrade slots (upgrade_names, *_per_rank fields) were removed: rank
# gains live in UpgradeDefinition resources (data/upgrades/*.tres), and
# scripts/upgrades/weapon_stats.gd combines "base + upgrades" and clamps the
# result to the caps below. A cap therefore bounds every upgrade, including
# Mastery and any future shared upgrade, without an extra check elsewhere.
# WeaponStats also has absolute HARD_* limits so even a mistyped cap here
# cannot create unbounded projectiles, ricochets or attack speed.
#
# EXTENSION POINT
# AttackStyle lists the attack behaviors that Player knows how to perform.
# To add a genuinely new behavior (for example a ground-slam nova), add an
# enum value here, add one branch in Player._perform_attack() that emits a
# request signal, and let arena.gd resolve it like melee_requested. Purely
# numeric variations (faster pistol, wider shotgun) need no code at all.
# ---------------------------------------------------------------------------

# PROJECTILE spawns bullets through Arena; MELEE_ARC resolves one sector test.
enum AttackStyle { PROJECTILE, MELEE_ARC }

# FAN_STEP spaces projectiles a fixed angle apart, so the fan widens as the
# count grows (pistol). FIXED_TOTAL spreads any count across one constant
# total angle, so upgrades make the pattern denser instead (shotgun).
enum SpreadMode { FAN_STEP, FIXED_TOTAL }

# Name shown in the HUD and on the character card ("Pistol", "Scythe" ...).
# An English SOURCE message, translated at display.
# The Desert Reaper's file keeps its historical path data/weapons/saber.tres
# so existing references stay valid; its content is the Scythe, which
# replaced the earlier saber placeholder.
@export var display_name: String = "Weapon"
@export var attack_style: AttackStyle = AttackStyle.PROJECTILE

@export_group("Cadence")
# Seconds between attacks at rank 0 while the attack button is held.
@export var base_interval: float = 0.5
# Absolute floor so stacked upgrades cannot reach an unbounded attack speed.
@export var minimum_interval: float = 0.1

@export_group("Damage")
# Damage per projectile (or per-volley budget when sharing is enabled),
# or per enemy hit by a melee sweep. Damage is a float
# and enemy health is a float too, so a +25% rank on a 1-damage
# pistol really is 1.25 and a base 6-health Tank needs fewer hits once the
# fractions add up (see enemy.gd take_hit()).
@export var damage: float = 1.0
# Critical hits multiply one projectile's damage. The chance starts at 0 and
# is raised by upgrades such as Deadeye, never beyond max_crit_chance.
@export var crit_multiplier: float = 2.0
@export_range(0.0, 0.5) var max_crit_chance: float = 0.3

@export_group("Projectiles")
# Ignored by MELEE_ARC weapons.
@export var projectiles: int = 1
# Hard upper bound for base count + Split Shot / Extra Pellets ranks.
@export var max_projectiles: int = 7
# When enabled, damage is one volley budget, divided by the FINAL capped
# projectile count in WeaponStats. Pellet weapons keep per-projectile damage.
@export var share_damage_across_projectiles: bool = false
@export var spread_mode: SpreadMode = SpreadMode.FAN_STEP
# FAN_STEP: degrees between neighbors. FIXED_TOTAL: total fan width.
@export var spread_degrees: float = 12.0
# Narrowing upgrades (Tight Choke) stop at this angle.
@export var min_spread_degrees: float = 12.0
# Seconds a projectile lives at rank 0. Range = speed * lifetime.
# 2.0 s at 32 units/s is long range; 0.28 s is shotgun range (about 9 units).
@export var projectile_lifetime: float = 2.0
# World units per second. bullet.gd sweeps each step with a ray, so a fast
# projectile cannot tunnel through a capsule between physics frames.
@export var projectile_speed: float = 32.0
@export var max_projectile_speed: float = 48.0
# Range (speed * lifetime) never exceeds this; longer shots are shortened.
@export var max_projectile_range: float = 80.0
# Extra enemies one projectile may pass through (Piercing Rounds, Breach).
@export var max_pierce: int = 3
# Damage kept after each pierce at rank 0 of the pierce upgrades (0.65 = the
# next target receives 65% of the previous target's damage).
@export_range(0.1, 1.0) var pierce_damage_keep: float = 0.65
# Redirects to NEW nearby targets after the pierce budget is spent.
@export var max_ricochets: int = 3
# Horizontal search radius (world units) for the next ricochet target.
@export var ricochet_range: float = 7.0
@export_range(0.1, 1.0) var ricochet_damage_keep: float = 0.75
# Double Blast: a weaker follow-up volley that can never trigger itself.
# "Weaker" means FEWER pellets (this fraction of the volley, rounded up) at
# the original per-pellet damage (including fractional shared damage).
@export_range(0.0, 0.5) var max_double_blast_chance: float = 0.35
@export_range(0.1, 1.0) var double_blast_pellet_fraction: float = 0.6
# Seconds between the main volley and the follow-up volley.
@export var double_blast_delay: float = 0.12

@export_group("Melee")
# Ignored by PROJECTILE weapons. Reach is a horizontal radius in world units
# measured from the player's capsule center; arc is the full sector angle.
@export var melee_reach: float = 2.8
@export var max_melee_reach: float = 4.4
@export var arc_degrees: float = 120.0
@export var max_arc_degrees: float = 200.0
# Bleeding Edge: maximum simultaneous stacks per enemy, and how long one
# stack takes to deal its total damage.
@export var max_bleed_stacks: int = 3
@export var bleed_duration: float = 2.0
# Whirlwind: the shortest allowed "every Nth swing" period.
@export var min_whirlwind_every: int = 3
# Bleeding Edge death spread: a bleeding kill splits its remaining PRIMARY
# bleed among at most max_bleed_spread_targets living enemies within this
# horizontal radius (see scripts/combat/bleed_spread.gd). 0 targets = never.
@export var bleed_spread_radius: float = 3.0
@export_range(0, 3) var max_bleed_spread_targets: int = 0

@export_group("Mobility")
# Sand Step owned from rank 0 (no skill slot): cooldown 0 = no base dash.
# Upgrades (Sand Step ranks) can only shorten the cooldown and lengthen the
# distance; WeaponStats combines both, so has_dash() is data driven and no
# movement code names a character.
@export var base_dash_cooldown: float = 0.0
@export var base_dash_distance: float = 0.0

@export_group("Knockback")
# Horizontal impulse applied to survivors. Projectile weapons use it per
# pellet hit (0 = none, raised by Heavy Impact); melee uses it per swing.
# enemy.gd scales it by the enemy's resistance and clamps it to 12.
@export var knockback: float = 6.0
@export var max_knockback: float = 12.0

@export_group("Feedback")
# One optional pulse per emitted volley, including Double Blast, never per pellet.
@export_range(0.0, 1.0) var rumble_weak: float = 0.0
@export_range(0.0, 1.0) var rumble_strong: float = 0.0
@export_range(0.0, 0.3) var rumble_seconds: float = 0.0

@export_group("Presentation")
# Which code-built model Player shows. BOX is the original
# placeholder block (model_size/model_color). SCYTHE builds a shaft with a
# curved blade (the Desert Reaper); its swing sweeps the REAL hit arc (see
# Player._animate_swing) while the ground sector shows the exact reach.
enum ModelKind { BOX, SCYTHE }
@export var model_kind: ModelKind = ModelKind.BOX
# Placeholder weapon box built by Player. Z is the barrel/blade length. For
# SCYTHE, Z is the shaft length and model_color the shaft (wood) colour.
@export var model_size: Vector3 = Vector3(0.18, 0.18, 0.7)
@export var model_color: Color = Color(0.18, 0.18, 0.2)
# Seconds of one melee swing animation (visual only; the hit is resolved
# once at the start of the swing, see arena.gd _perform_melee).
@export_range(0.05, 0.4) var swing_seconds: float = 0.12
# Sound IDs from scripts/audio/sound_bank.gd. attack_sound plays exactly once
# per attack trigger, never once per projectile. Leave empty for silence.
@export var attack_sound: StringName = &""
# Optional delayed mechanical cue (the shotgun pump). It is scheduled as a
# fraction of the current attack interval, so it always lands between two
# shots even after fire-rate upgrades shorten the cadence.
@export var follow_up_sound: StringName = &""
@export_range(0.05, 0.95) var follow_up_delay_fraction: float = 0.45
# Played once per Double Blast follow-up volley (not per pellet).
@export var double_blast_sound: StringName = &"double_blast"
# Played instead of attack_sound when a melee swing is a Whirlwind.
@export var whirlwind_sound: StringName = &"whirlwind"
