class_name WeaponStats
extends RefCounted

# ---------------------------------------------------------------------------
# WeaponStats: the FINAL numbers of one weapon after upgrades and caps.
#
# WHY THIS EXISTS (the "modifier service")
# Upgrades are data (UpgradeDefinition.rank_values). Something has to turn
# "Quickdraw rank 2 + Mastery rank 1" into "attack interval 0.162 s, damage
# 1.1". That is this script, and ONLY this script:
#   1. start every stat at its neutral value (multiply by 1, add 0 ...);
#   2. fold in each owned upgrade's contribution using STAT_RULES;
#   3. apply the weapon's base values;
#   4. clamp to the WeaponDefinition caps AND to the absolute HARD_* limits.
# Player, the upgrade previews and the "does this rank change anything?"
# check all call build(), so they can never disagree with each other.
#
# A NEW UPGRADE KIND
# Numeric variants need only a new .tres file. A new stat needs one entry in
# STAT_RULES, one field below, one line in _apply_modifiers() and, if it
# should appear on cards, one DISPLAY entry. Gameplay code then reads the
# field from the AttackPayload snapshot (scripts/upgrades/attack_payload.gd).
#
# THREAD/OWNERSHIP NOTES
# A WeaponStats is a plain value object, rebuilt whenever ranks change. It is
# never shared with in-flight projectiles: Player copies the numbers into an
# AttackPayload at the moment of attacking (a "snapshot").
# ---------------------------------------------------------------------------

# How several contributions to the same stat combine. Contributions are the
# TOTAL value of one upgrade at its current rank (see UpgradeDefinition).
const RULE_MUL := 0           # product of all values (neutral 1.0)
const RULE_ADD := 1           # sum of all values (neutral 0.0)
const RULE_MAX := 2           # the largest value (neutral 0.0)
const RULE_MIN_POSITIVE := 3  # the smallest value above zero (0.0 = "none")

# Every stat name an UpgradeDefinition may use. The catalog validation
# reports any other name as an error, so a typo cannot silently do nothing.
const STAT_RULES := {
	"insight_rank": RULE_MAX,         # perception only, never attack damage
	"interval_mult": RULE_MUL,        # attack interval multiplier
	"damage_mult": RULE_MUL,          # damage multiplier (also Mastery)
	"extra_projectiles": RULE_ADD,    # added projectiles / pellets
	"crit_chance": RULE_ADD,          # added critical chance (0..1)
	"pierce": RULE_ADD,               # extra targets per projectile
	"pierce_keep": RULE_MAX,          # damage kept per pierce (0..1)
	"ricochet": RULE_ADD,             # redirects to new targets
	"speed_mult": RULE_MUL,           # projectile speed multiplier
	"range_mult": RULE_MUL,           # projectile lifetime multiplier
	"execute_threshold": RULE_MAX,    # health fraction that counts as "low"
	"execute_mult": RULE_MAX,         # damage multiplier against low health
	"spread_mult": RULE_MUL,          # spread angle multiplier
	"knockback_add": RULE_ADD,        # flat knockback added to the base
	"knockback_mult": RULE_MUL,       # knockback multiplier
	"double_blast_chance": RULE_ADD,  # chance of a follow-up volley
	"reach_add": RULE_ADD,            # melee radius added (world units)
	"arc_add": RULE_ADD,              # melee arc added (degrees)
	"bleed_stacks": RULE_ADD,         # max bleed stacks per enemy
	"bleed_fraction": RULE_MAX,       # bleed damage per stack / hit damage
	"whirlwind_every": RULE_MIN_POSITIVE,  # every Nth swing is radial
	"dash_cooldown": RULE_MIN_POSITIVE,    # Sand Step cooldown (0 = locked)
	"dash_distance": RULE_MAX,             # Sand Step distance
}

# Absolute safety limits, independent of weapon data. Weapon caps are the
# designer's intended limits; these exist so that a mistyped .tres or a very
# high Mastery rank can still never create unbounded work or speed.
const HARD_MIN_INTERVAL := 0.05
const HARD_MAX_PROJECTILES := 15
const HARD_MAX_CRIT := 0.5
const HARD_MAX_PIERCE := 4
const HARD_MAX_RICOCHET := 4
const HARD_MAX_SPEED := 64.0
const HARD_MAX_RANGE := 100.0
const HARD_MIN_SPREAD := 4.0
const HARD_MAX_KNOCKBACK := 12.0
const HARD_MAX_DOUBLE_BLAST := 0.5
const HARD_MAX_REACH := 6.0
const HARD_MAX_ARC := 300.0
const HARD_MAX_BLEED_STACKS := 5
const HARD_MAX_BLEED_FRACTION := 1.0
const HARD_MIN_WHIRLWIND_EVERY := 2
const HARD_MIN_DASH_COOLDOWN := 1.0
const HARD_MAX_DASH_DISTANCE := 8.0
const HARD_MAX_EXECUTE_THRESHOLD := 0.75
const HARD_MAX_EXECUTE_MULT := 3.0

# Fields shown on upgrade cards, in display order: [field, label, format].
# Formats: "s" seconds, "f2" two decimals, "i" integer, "deg" degrees,
# "m" world units, "pct" percent, "x" multiplier, "ups" units per second,
# "swing" every N swings. A value of 0 in OFF_WHEN_ZERO prints "off".
const DISPLAY := [
	["insight_rank", "Insight stage", "i"],
	["interval", "Attack interval", "s"],
	["damage", "Damage per hit", "f2"],
	["projectile_count", "Projectiles", "i"],
	["spread_degrees", "Spread", "deg"],
	["projectile_speed", "Bullet speed", "ups"],
	["projectile_range", "Range", "m"],
	["crit_chance", "Critical chance", "pct"],
	["pierce", "Extra targets pierced", "i"],
	["pierce_damage_keep", "Damage kept per pierce", "pct"],
	["ricochet", "Ricochets", "i"],
	["execute_threshold", "Execute below health", "pct"],
	["execute_damage_mult", "Execute damage", "x"],
	["knockback", "Knockback", "f1"],
	["double_blast_chance", "Double Blast chance", "pct"],
	["melee_reach", "Reach", "m"],
	["arc_degrees", "Arc", "deg"],
	["bleed_stacks", "Bleed stacks", "i"],
	["bleed_fraction", "Bleed per stack", "pct_hit"],
	["whirlwind_every", "Whirlwind", "swing"],
	["dash_distance", "Dash distance", "m"],
	["dash_cooldown", "Dash cooldown", "s"],
]
const OFF_WHEN_ZERO := ["crit_chance", "pierce", "ricochet", "execute_threshold", "knockback",
	"double_blast_chance", "bleed_stacks", "bleed_fraction", "whirlwind_every", "dash_distance", "dash_cooldown"]

# ---------------------------------------------------------------- fields --
# Cadence and damage (all weapons).
var interval: float = 0.5
# Exposed to previews/eligibility; Arena copies the purchased stage into
# RunState.insight. It is intentionally absent from attack payloads.
var insight_rank: int = 0
var damage: float = 1.0
var crit_chance: float = 0.0
var crit_multiplier: float = 2.0
var execute_threshold: float = 0.0
var execute_damage_mult: float = 1.0
var knockback: float = 0.0
# Projectile weapons.
var projectile_count: int = 0
var spread_degrees: float = 0.0
var projectile_speed: float = 32.0
var projectile_lifetime: float = 1.0
var projectile_range: float = 32.0
var pierce: int = 0
var pierce_damage_keep: float = 1.0
var ricochet: int = 0
var ricochet_range: float = 0.0
var ricochet_damage_keep: float = 1.0
var double_blast_chance: float = 0.0
var double_blast_pellet_fraction: float = 0.6
var double_blast_delay: float = 0.12
# Melee weapons.
var melee_reach: float = 0.0
var arc_degrees: float = 0.0
var bleed_stacks: int = 0
var bleed_fraction: float = 0.0
var bleed_duration: float = 2.0
var whirlwind_every: int = 0
# Sand Step dash (0 cooldown = not unlocked).
var dash_distance: float = 0.0
var dash_cooldown: float = 0.0


static func build(weapon: WeaponDefinition, ranks: Dictionary, definitions: Array) -> WeaponStats:
	# ranks: upgrade id (StringName) -> owned rank (int). definitions: the
	# UpgradeDefinitions that may contribute (normally the character's pool).
	# Unknown IDs in ranks are ignored; zero ranks contribute nothing.
	var modifiers := neutral_modifiers()
	for definition in definitions:
		var upgrade := definition as UpgradeDefinition
		if upgrade == null:
			continue
		var rank: int = int(ranks.get(upgrade.id, 0))
		if rank <= 0:
			continue
		if not upgrade.is_uncapped():
			rank = mini(rank, upgrade.max_rank)
		for stat in upgrade.get_stat_names():
			if not STAT_RULES.has(stat):
				# Reported by UpgradeCatalog.validate(); never crash a run.
				continue
			modifiers[stat] = _combine(int(STAT_RULES[stat]), float(modifiers[stat]), upgrade.get_value(stat, rank))
	var stats := WeaponStats.new()
	stats._apply_modifiers(weapon, modifiers)
	return stats


static func neutral_modifiers() -> Dictionary:
	# Starting value of every stat before any upgrade contributes.
	var modifiers := {}
	for stat in STAT_RULES.keys():
		modifiers[stat] = 1.0 if int(STAT_RULES[stat]) == RULE_MUL else 0.0
	return modifiers


static func _combine(rule: int, current: float, value: float) -> float:
	match rule:
		RULE_MUL:
			return current * value
		RULE_ADD:
			return current + value
		RULE_MAX:
			return maxf(current, value)
		RULE_MIN_POSITIVE:
			if value <= 0.0:
				return current
			return value if current <= 0.0 else minf(current, value)
	return current


func _apply_modifiers(weapon: WeaponDefinition, m: Dictionary) -> void:
	insight_rank = clampi(roundi(float(m["insight_rank"])), 0, 3)
	# Base value -> modified value -> weapon cap -> absolute hard limit.
	# Every line clamps in the direction that would otherwise be unbounded.
	interval = maxf(maxf(weapon.minimum_interval, HARD_MIN_INTERVAL), weapon.base_interval * float(m["interval_mult"]))
	damage = maxf(0.0, weapon.damage * float(m["damage_mult"]))
	crit_multiplier = maxf(1.0, weapon.crit_multiplier)
	crit_chance = clampf(float(m["crit_chance"]), 0.0, minf(weapon.max_crit_chance, HARD_MAX_CRIT))
	execute_threshold = clampf(float(m["execute_threshold"]), 0.0, HARD_MAX_EXECUTE_THRESHOLD)
	execute_damage_mult = clampf(maxf(1.0, float(m["execute_mult"])), 1.0, HARD_MAX_EXECUTE_MULT)
	knockback = clampf((weapon.knockback + float(m["knockback_add"])) * float(m["knockback_mult"]),
		0.0, minf(weapon.max_knockback, HARD_MAX_KNOCKBACK))

	if weapon.attack_style == WeaponDefinition.AttackStyle.PROJECTILE:
		var count_cap := mini(weapon.max_projectiles, HARD_MAX_PROJECTILES)
		projectile_count = clampi(weapon.projectiles + roundi(float(m["extra_projectiles"])), 1, maxi(1, count_cap))
		# Conserve the volley damage budget after all damage upgrades and the
		# final projectile cap. Previews and attack snapshots use this same value.
		if weapon.share_damage_across_projectiles:
			damage /= float(projectile_count)
		spread_degrees = maxf(minf(weapon.min_spread_degrees, weapon.spread_degrees), weapon.spread_degrees * float(m["spread_mult"]))
		spread_degrees = maxf(minf(HARD_MIN_SPREAD, weapon.spread_degrees), spread_degrees)
		projectile_speed = clampf(weapon.projectile_speed * float(m["speed_mult"]), 1.0,
			minf(maxf(weapon.max_projectile_speed, weapon.projectile_speed), HARD_MAX_SPEED))
		projectile_lifetime = maxf(0.05, weapon.projectile_lifetime * float(m["range_mult"]))
		# Range is speed * lifetime. Shorten the lifetime if the cap is hit, so
		# Long Barrel's extra speed never turns into unbounded reach.
		var range_cap := minf(maxf(weapon.max_projectile_range, 1.0), HARD_MAX_RANGE)
		if projectile_speed * projectile_lifetime > range_cap:
			projectile_lifetime = range_cap / projectile_speed
		projectile_range = projectile_speed * projectile_lifetime
		pierce = clampi(roundi(float(m["pierce"])), 0, mini(weapon.max_pierce, HARD_MAX_PIERCE))
		pierce_damage_keep = clampf(maxf(weapon.pierce_damage_keep, float(m["pierce_keep"])), 0.1, 1.0)
		ricochet = clampi(roundi(float(m["ricochet"])), 0, mini(weapon.max_ricochets, HARD_MAX_RICOCHET))
		ricochet_range = maxf(0.0, weapon.ricochet_range)
		ricochet_damage_keep = clampf(weapon.ricochet_damage_keep, 0.1, 1.0)
		double_blast_chance = clampf(float(m["double_blast_chance"]), 0.0,
			minf(weapon.max_double_blast_chance, HARD_MAX_DOUBLE_BLAST))
		double_blast_pellet_fraction = clampf(weapon.double_blast_pellet_fraction, 0.1, 1.0)
		double_blast_delay = clampf(weapon.double_blast_delay, 0.02, 0.5)
	else:
		melee_reach = clampf(weapon.melee_reach + float(m["reach_add"]), 0.5,
			minf(maxf(weapon.max_melee_reach, weapon.melee_reach), HARD_MAX_REACH))
		arc_degrees = clampf(weapon.arc_degrees + float(m["arc_add"]), 10.0,
			minf(maxf(weapon.max_arc_degrees, weapon.arc_degrees), HARD_MAX_ARC))
		bleed_stacks = clampi(roundi(float(m["bleed_stacks"])), 0, mini(weapon.max_bleed_stacks, HARD_MAX_BLEED_STACKS))
		bleed_fraction = clampf(float(m["bleed_fraction"]), 0.0, HARD_MAX_BLEED_FRACTION) if bleed_stacks > 0 else 0.0
		bleed_duration = clampf(weapon.bleed_duration, 0.5, 6.0)
		var every := roundi(float(m["whirlwind_every"]))
		whirlwind_every = 0 if every <= 0 else maxi(every, maxi(weapon.min_whirlwind_every, HARD_MIN_WHIRLWIND_EVERY))

	# Sand Step is independent of the attack style, so a future shared
	# mobility upgrade could reuse it for any character.
	var cooldown := float(m["dash_cooldown"])
	if cooldown > 0.0:
		dash_cooldown = maxf(cooldown, HARD_MIN_DASH_COOLDOWN)
		dash_distance = clampf(float(m["dash_distance"]), 1.0, HARD_MAX_DASH_DISTANCE)
	else:
		dash_cooldown = 0.0
		dash_distance = 0.0


func has_dash() -> bool:
	return dash_cooldown > 0.0


func get_field_value(field: String) -> float:
	# Numeric read access by name for previews, tests and the no-effect check.
	return float(get(field))


func differs_from(other: WeaponStats) -> bool:
	return not changed_fields(other).is_empty()


func changed_fields(other: WeaponStats) -> PackedStringArray:
	# Every DISPLAY field whose value differs. Every gameplay-relevant stat is
	# listed in DISPLAY, so "no changed field" means "this rank is useless".
	# is_equal_approx ignores float noise such as 0.81 vs 0.8100001.
	var changed := PackedStringArray()
	for entry in DISPLAY:
		var field: String = entry[0]
		if not is_equal_approx(get_field_value(field), other.get_field_value(field)):
			changed.append(field)
	return changed


func describe_changes(after: WeaponStats) -> PackedStringArray:
	# "Label: before -> after" for every changed field, in DISPLAY order.
	# Labels and units are translated at the moment of display
	# (the upgrade menu calls this while drawing). Numbers keep the same
	# precision as before; in English the text is unchanged.
	var lines := PackedStringArray()
	for entry in DISPLAY:
		var field: String = entry[0]
		var before_value := get_field_value(field)
		var after_value := after.get_field_value(field)
		if is_equal_approx(before_value, after_value):
			continue
		lines.append(LocText.tr_format("{stat}: {before} -> {after}", {
			"stat": LocText.msg(String(entry[1])),
			"before": format_value(field, String(entry[2]), before_value),
			"after": format_value(field, String(entry[2]), after_value)}))
	return lines


static func display_label(field: String) -> String:
	# The English source label of a DISPLAY field ("" when unknown).
	for entry in DISPLAY:
		if String(entry[0]) == field:
			return String(entry[1])
	return ""


static func format_value(field: String, kind: String, value: float) -> String:
	# Unit patterns are source messages so languages can reorder or respace
	# them ("{value} m", "{value}%"); the number itself is preformatted.
	if is_zero_approx(value) and OFF_WHEN_ZERO.has(field):
		return LocText.translate("off")
	match kind:
		"s":
			return LocText.tr_format("{value}s", {"value": "%.2f" % value})
		"f1":
			return "%.1f" % value
		"f2":
			return "%.2f" % value
		"i":
			return "%d" % roundi(value)
		"deg":
			return LocText.tr_format("{value} deg", {"value": roundi(value)})
		"m":
			return LocText.tr_format("{value} m", {"value": "%.1f" % value})
		"ups":
			return LocText.tr_format("{value}/s", {"value": "%.0f" % value})
		"pct":
			return LocText.tr_format("{value}%", {"value": roundi(value * 100.0)})
		"pct_hit":
			return LocText.tr_format("{value}% of hit", {"value": roundi(value * 100.0)})
		"x":
			return LocText.tr_format("x{value}", {"value": "%.2f" % value})
		"swing":
			return LocText.tr_format("every {count} swings", {"count": roundi(value)})
	return "%.2f" % value
