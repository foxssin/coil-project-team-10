class_name AttackPayload
extends RefCounted

# ---------------------------------------------------------------------------
# AttackPayload: a frozen SNAPSHOT of everything one attack trigger needs.
#
# WHY A SNAPSHOT
# Player builds one payload at the moment the attack starts and hands it to
# the arena through shot_requested / melee_requested. Bullets keep a
# reference for their whole flight. If the player picks an upgrade while a
# bullet is still flying (the upgrade modal can open between two physics
# steps), that bullet keeps the damage, pierce and ricochet budget it was
# fired with; only the NEXT trigger uses the new stats. Nothing ever writes
# to a payload after Player.emit(), so sharing one instance between the
# five pellets of a shotgun blast is safe.
#
# ONE DAMAGE FORMULA
# hit_damage() is the single place where final damage is decided:
#   base = damage x damage_scale (damage_scale is 1.0 for normal attacks)
#   chain falloff (pierce / ricochet, chain_scale from bullet.gd), applied
#                 only to the part of base ABOVE CHAIN_DAMAGE_FLOOR
#   x crit_multiplier       (if this projectile rolled a critical hit)
#   x execute_damage_mult   (if the target is at or below execute_threshold)
# Execution only MULTIPLIES damage. It never sets health to zero, so a
# boss with a large health pool is damaged, not instantly killed.
#
# WHY FALLOFF STOPS AT 1.0 DAMAGE (balance decision)
# Walkers and Runners, most of every wave, have exactly 1 health, and the
# rank-zero basic weapons deal at least 1 per projectile. A plain multiplicative falloff
# (1.0 x 0.68) would let a "piercing" bullet pass through a row of Walkers
# without killing the second one, which reads as broken. So a chained hit
# keeps min(base, 1.0) in full and only the BONUS damage above it falls off:
#   pistol 1.0, any chain        -> 1.0 (still kills Walkers)
#   Heavy Rounds 5 (2.5), keep 0.6 -> 1.0 + 1.5 x 0.6 = 1.9 on the 2nd target
# Split Shot and Extra Pellets may produce sub-one damage: keeping min(base, 1.0) never
# raises those fractional hits to 1.0.
# Falloff therefore bounds upgraded damage against Tanks and bosses,
# which is what it exists for.
#
# NO RECURSIVE PROCS
# Payload flags make secondary effects explicit:
#   is_follow_up  this is a Double Blast volley and may not roll another one;
#   is_whirlwind  this swing is the radial Whirlwind (counted as one attack).
# Bleed ticks do not use a payload at all (enemy.gd calls take_hit directly
# with proc-free damage), so bleed can never apply more bleed.
# ---------------------------------------------------------------------------

# Chained hits never fall below this much damage (see header).
const CHAIN_DAMAGE_FLOOR := 1.0

# Base damage of a single hit (already includes Heavy Rounds, Mastery ...).
var damage: float = 1.0
# Extra multiplier for special volleys. 1.0 for every shipped attack; kept
# so a future "weaker echo" effect needs no new damage path.
var damage_scale: float = 1.0
var crit_multiplier: float = 2.0
var execute_threshold: float = 0.0
var execute_damage_mult: float = 1.0
var knockback: float = 0.0

# Chance that one projectile/swing of this attack is critical. Player rolls
# it per projectile when emitting; the follow-up volley reuses it.
var crit_chance: float = 0.0

# Projectile flight and secondary-hit budgets (ignored by melee).
var projectile_count: int = 1
var spread_degrees: float = 0.0
var projectile_speed: float = 32.0
var projectile_lifetime: float = 2.0
var pierce: int = 0
var pierce_damage_keep: float = 1.0
var ricochet: int = 0
var ricochet_range: float = 0.0
var ricochet_damage_keep: float = 1.0
var is_follow_up := false

# Melee shape and on-hit effects (ignored by projectiles).
var reach: float = 0.0
var arc_degrees: float = 0.0
var is_whirlwind := false
var bleed_stacks: int = 0
var bleed_fraction: float = 0.0
var bleed_duration: float = 2.0


static func from_stats(stats: WeaponStats) -> AttackPayload:
	# Copy values, never references: later rank changes rebuild a NEW
	# WeaponStats object, and this payload must not see them anyway.
	var payload := AttackPayload.new()
	payload.damage = stats.damage
	payload.crit_multiplier = stats.crit_multiplier
	payload.execute_threshold = stats.execute_threshold
	payload.execute_damage_mult = stats.execute_damage_mult
	payload.knockback = stats.knockback
	payload.crit_chance = stats.crit_chance
	payload.projectile_count = stats.projectile_count
	payload.spread_degrees = stats.spread_degrees
	payload.projectile_speed = stats.projectile_speed
	payload.projectile_lifetime = stats.projectile_lifetime
	payload.pierce = stats.pierce
	payload.pierce_damage_keep = stats.pierce_damage_keep
	payload.ricochet = stats.ricochet
	payload.ricochet_range = stats.ricochet_range
	payload.ricochet_damage_keep = stats.ricochet_damage_keep
	payload.reach = stats.melee_reach
	payload.arc_degrees = stats.arc_degrees
	payload.bleed_stacks = stats.bleed_stacks
	payload.bleed_fraction = stats.bleed_fraction
	payload.bleed_duration = stats.bleed_duration
	return payload


func make_follow_up(pellet_fraction: float) -> AttackPayload:
	# A Double Blast volley: the same snapshot (damage, spread, budgets) but
	# only pellet_fraction of the pellets, rounded up, so it is clearly the
	# WEAKER volley at the original per-pellet damage. Flagged
	# so Player never rolls another follow-up from it.
	var copy := AttackPayload.new()
	for property in ["damage", "damage_scale", "crit_multiplier", "execute_threshold", "execute_damage_mult",
			"knockback", "crit_chance", "spread_degrees",
			"projectile_speed", "projectile_lifetime", "pierce", "pierce_damage_keep", "ricochet",
			"ricochet_range", "ricochet_damage_keep", "reach", "arc_degrees", "bleed_stacks",
			"bleed_fraction", "bleed_duration"]:
		copy.set(property, get(property))
	copy.projectile_count = clampi(ceili(float(projectile_count) * clampf(pellet_fraction, 0.0, 1.0)), 1, maxi(1, projectile_count))
	copy.is_follow_up = true
	return copy


func hit_damage(target: Object, critical: bool, chain_scale: float = 1.0) -> float:
	# See ONE DAMAGE FORMULA above. `target` only needs get_health_fraction();
	# anything else (a future destructible prop) simply skips Execution.
	var base := damage * damage_scale
	var result := base
	if chain_scale < 1.0:
		var kept := minf(base, CHAIN_DAMAGE_FLOOR)
		result = kept + (base - kept) * clampf(chain_scale, 0.0, 1.0)
	if critical:
		result *= crit_multiplier
	if execute_threshold > 0.0 and target != null and target.has_method("get_health_fraction"):
		var fraction: float = target.get_health_fraction()
		if fraction <= execute_threshold + 0.0001:
			result *= execute_damage_mult
	return result
