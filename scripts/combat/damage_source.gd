extends RefCounted

# ---------------------------------------------------------------------------
# DamageSource: EXPLICIT damage attribution for kills and death procs.
#
# Preloaded (never a global class) by enemy.gd, bullet.gd, player.gd and
# CombatController. Every damaging call that matters for a proc passes one of
# these kinds through Enemy.take_attributed_hit(); the enemy records the kind
# of the hit that killed it (Enemy.death_cause) before `defeated` fires.
# Plain take_hit() calls (hazards, tests, debug tools) stay NONE.
#
#   NONE             unattributed (never triggers a weapon death proc)
#   PROJECTILE       a direct bullet/pellet hit (Pierce and Ricochet included)
#   MELEE            a direct melee (scythe) hit, Whirlwind included
#   PRIMARY_BLEED    a tick of bleed the scythe applied itself (Bleeding Edge)
#   INHERITED_BLEED  a tick of bleed received from a dying enemy (spread)
#   IMPACT           Heavy Impact collision damage (a shoved body)
#
# PROC POLICY (one place, read by CombatController.on_kill_accepted)
#   Soul Harvest counts MELEE and PRIMARY_BLEED kills only.
#   Bleed spread may start from a DIRECT (PROJECTILE/MELEE) or PRIMARY_BLEED
#   death only, and only with remaining PRIMARY bleed. INHERITED_BLEED and
#   IMPACT kills are secondary: they never start another death proc, so no
#   chain can recurse. Every genuine kill, secondary or not, still goes
#   through the ONE arena kill pipeline (single XP/drop/achievement credit).
# ---------------------------------------------------------------------------

const NONE := 0
const PROJECTILE := 1
const MELEE := 2
const PRIMARY_BLEED := 3
const INHERITED_BLEED := 4
const IMPACT := 5


static func is_bleed(kind: int) -> bool:
	return kind == PRIMARY_BLEED or kind == INHERITED_BLEED


static func counts_for_soul_harvest(kind: int) -> bool:
	# Scythe-attributed kills: the swing itself or the scythe's own bleed.
	return kind == MELEE or kind == PRIMARY_BLEED


static func may_spread_bleed(kind: int) -> bool:
	# Direct or primary-bleed deaths only; secondary kills never chain.
	return kind == PROJECTILE or kind == MELEE or kind == PRIMARY_BLEED


static func is_secondary(kind: int) -> bool:
	return kind == INHERITED_BLEED or kind == IMPACT
