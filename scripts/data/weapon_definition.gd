class_name WeaponDefinition
extends Resource

# ---------------------------------------------------------------------------
# WeaponDefinition: read-only tuning data for one weapon (or "ability").
#
# OWNERSHIP
# A .tres file in res://data/weapons/ holds one instance of this Resource.
# CharacterDefinition references it, and Player reads it at runtime. Player
# owns the mutable state (cooldown and upgrade ranks); this Resource must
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
# UPGRADE SLOTS
# The upgrade menu always offers three slots that match Player.Upgrade:
#   0 = cadence (interval multiplier), 1 = "multishot" slot, 2 = damage.
# Slot 1 means extra projectiles for PROJECTILE weapons and extra reach for
# MELEE_ARC weapons. upgrade_names supplies the label shown for each slot.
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

# Name shown in the HUD and on the character card ("Pistol", "Saber" ...).
@export var display_name: String = "Weapon"
@export var attack_style: AttackStyle = AttackStyle.PROJECTILE

@export_group("Cadence")
# Seconds between attacks at rank 0 while the attack button is held.
@export var base_interval: float = 0.5
# Each cadence rank multiplies the interval: interval * multiplier^rank.
@export var interval_multiplier_per_rank: float = 0.85
# Absolute floor so stacked upgrades cannot reach an unbounded attack speed.
@export var minimum_interval: float = 0.1

@export_group("Damage")
# Damage per projectile or per enemy hit by a melee sweep.
@export var damage: int = 1
@export var damage_per_rank: int = 1

@export_group("Projectiles")
# Ignored by MELEE_ARC weapons.
@export var projectiles: int = 1
@export var projectiles_per_rank: int = 2
@export var max_projectiles: int = 7
@export var spread_mode: SpreadMode = SpreadMode.FAN_STEP
# FAN_STEP: degrees between neighbors. FIXED_TOTAL: total fan width.
@export var spread_degrees: float = 12.0
# Bullet travels at 32 units/s (bullet.gd), so lifetime controls range:
# 2.0 s is long range, 0.28 s is shotgun range (about 9 units).
@export var projectile_lifetime: float = 2.0

@export_group("Melee")
# Ignored by PROJECTILE weapons. Reach is a horizontal radius in world units
# measured from the player's capsule center; arc is the full sector angle.
@export var melee_reach: float = 2.8
@export var reach_per_rank: float = 0.4
@export var arc_degrees: float = 120.0
# Horizontal impulse applied to survivors; enemy.gd clamps it to 12.
@export var knockback: float = 6.0

@export_group("Upgrades")
# Exactly three labels, in Player.Upgrade order (cadence, slot 1, damage).
@export var upgrade_names: PackedStringArray = PackedStringArray(["FIRE RATE", "MULTISHOT", "DAMAGE"])

@export_group("Presentation")
# Placeholder weapon box built by Player. Z is the barrel/blade length.
@export var model_size: Vector3 = Vector3(0.18, 0.18, 0.7)
@export var model_color: Color = Color(0.18, 0.18, 0.2)
# Sound IDs from scripts/audio/sound_bank.gd. attack_sound plays exactly once
# per attack trigger, never once per projectile. Leave empty for silence.
@export var attack_sound: StringName = &""
# Optional delayed mechanical cue (the shotgun pump). It is scheduled as a
# fraction of the current attack interval, so it always lands between two
# shots even after fire-rate upgrades shorten the cadence.
@export var follow_up_sound: StringName = &""
@export_range(0.05, 0.95) var follow_up_delay_fraction: float = 0.45


func get_upgrade_name(slot: int) -> String:
	# Missing labels fall back to a generic name instead of crashing the menu.
	if slot >= 0 and slot < upgrade_names.size():
		return upgrade_names[slot]
	return "UPGRADE %d" % (slot + 1)
