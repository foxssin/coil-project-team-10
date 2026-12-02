class_name CureEconomyModel
extends RefCounted

# ---------------------------------------------------------------------------
# CureEconomyModel: the pure MODEL behind cure drops (package 4).
#
# WHY A SEPARATE MODEL
# The arena used to roll every kill's drop chance inline. Package 4 adds a
# cooldown, a separate cap for ordinary ground cures, a full-pouch rule and
# balancing telemetry. Keeping those counters and decisions here keeps
# arena.gd an orchestrator ("a kill happened -> ask the model -> spawn"),
# and allows thousands of seeded kill opportunities to be checked without a scene.
#
# OWNERSHIP AND LIFETIME
# The Arena creates one model in _ready() with its CureEconomyRules and is
# its only caller. Restart/Title replace the arena, so a new run always
# starts with a READY cooldown and zeroed statistics. No nodes, timers, audio
# or randomness of its own: the arena passes its seeded loot_rng in, so a
# fixed loot_seed reproduces every roll.
#
# CURE SOURCES (also stored on every cure_pickup.gd as `source`)
#   SOURCE_NORMAL  a random kill drop (EnemyDefinition.cure_drop_chance)
#   SOURCE_BOSS    the boss's guaranteed reward (exempt from every gate)
#   SOURCE_RESCUE  the rescue carrier's guaranteed cure (exempt as well)
#   SOURCE_CHALLENGE the cistern's one-time guaranteed reward (exempt)
#   SOURCE_INSIGHT the optional Insight boss's one-time victory Cure (exempt)
#
# DECISION FOR ONE ORDINARY KILL (try_normal_drop), see CureEconomyRules:
#   chance <= 0            -> no opportunity (nothing is counted)
#   otherwise: one OPPORTUNITY, then the first closed gate is counted:
#     cooldown running     -> suppressed_cooldown
#     pouch full           -> suppressed_pouch_full
#     normal ground cap    -> suppressed_normal_cap
#     global ground cap    -> suppressed_ground_cap
#   all gates open         -> ONE randf() roll (normal_rolls); a hit is a
#                             success and the arena spawns the cure. Gates are
#                             checked BEFORE rolling, so a suppressed kill
#                             consumes no random number.
# The cooldown starts in record_spawn(SOURCE_NORMAL), i.e. only once the
# pickup really exists. Boss/rescue spawns never touch it.
#
# TIME
# advance(delta) is called by the arena from PLAYING frames only, so pause,
# upgrade modal, oasis reward modal and result screens freeze the cooldown.
#
# TELEMETRY (no prints, no HUD): snapshot() returns plain counters. What
# each counter means, so nothing is counted twice:
#   spawned[source]          pickups created in the world
#   picked_up[source]        pickups collected from the GROUND, split into
#                            "healed" (cured an infection on the spot) and
#                            "stored" (went into the pouch)
#   expired[source]          pickups that rotted away untouched
#   replaced[source]         pickups removed to make room for a guaranteed
#                            boss/rescue cure at the global cap
# Carried-cure auto-consumption, oasis drinks and the total "cures used" are
# NOT counted here: RunState.cures_used / cures_collected / infection_episode
# remain the single source of truth for those (the pouch is a plain integer,
# so no per-source attribution is invented for carried cures).
# ---------------------------------------------------------------------------

const SOURCE_NORMAL := &"normal"
const SOURCE_BOSS := &"boss"
const SOURCE_RESCUE := &"rescue"
# Challenge rewards are guaranteed but tracked separately from boss loot.
const SOURCE_CHALLENGE := &"challenge"
# Package 10: the optional Insight boss's one-time victory Cure (exempt from
# every ordinary gate like the challenge reward). APPENDED, so existing
# telemetry keys and their order are unchanged.
const SOURCE_INSIGHT := &"insight"
const SOURCES: Array[StringName] = [SOURCE_NORMAL, SOURCE_BOSS, SOURCE_RESCUE, SOURCE_CHALLENGE, SOURCE_INSIGHT]

# Results of try_normal_drop_result() (tests and telemetry).
const DROP_NO_CHANCE := &"no_chance"
const DROP_COOLDOWN := &"cooldown"
const DROP_POUCH_FULL := &"pouch_full"
const DROP_NORMAL_CAP := &"normal_cap"
const DROP_GROUND_CAP := &"ground_cap"
const DROP_MISSED := &"missed"
const DROP_SUCCESS := &"success"

const SNAPSHOT_VERSION := 1

var rules: CureEconomyRules
# Seconds of active play until the next ordinary drop may happen (0 = ready).
var cooldown_remaining: float = 0.0

# ----------------------------------------------------------------- statistics
var normal_opportunities: int = 0
var normal_rolls: int = 0
var normal_successes: int = 0
var suppressed_cooldown: int = 0
var suppressed_pouch_full: int = 0
var suppressed_normal_cap: int = 0
var suppressed_ground_cap: int = 0
# A successful roll whose spawn the arena could not perform (should stay 0).
var normal_spawn_failures: int = 0
var spawned: Dictionary = {}
var expired: Dictionary = {}
var replaced: Dictionary = {}
# source -> {"healed": n, "stored": n}
var picked_up: Dictionary = {}


func _init(source_rules: CureEconomyRules = null) -> void:
	rules = (source_rules if source_rules != null else CureEconomyRules.new()).sanitized()
	for source in SOURCES:
		spawned[source] = 0
		expired[source] = 0
		replaced[source] = 0
		picked_up[source] = {"healed": 0, "stored": 0}


static func normalize_source(source: StringName) -> StringName:
	# Unknown or empty sources count as ordinary drops (backward compatible
	# with pickups created by older callers that pass no source).
	return source if SOURCES.has(source) else SOURCE_NORMAL


# ------------------------------------------------------------------- queries --

func is_cooldown_ready() -> bool:
	return cooldown_remaining <= 0.0


# ------------------------------------------------------------------ advance --

func advance(delta: float) -> void:
	# PLAYING frames only (see TIME). Negative/non-finite deltas are ignored.
	if not is_finite(delta) or delta <= 0.0 or cooldown_remaining <= 0.0:
		return
	cooldown_remaining = maxf(0.0, cooldown_remaining - delta)


# ----------------------------------------------------------------- decision --

func try_normal_drop(chance: float, rng: RandomNumberGenerator, pouch_full: bool,
		normal_on_ground: int, total_on_ground: int, total_cap: int) -> bool:
	# One ORDINARY kill. Returns true when the arena should spawn a normal
	# cure now (it then reports record_spawn(SOURCE_NORMAL)).
	return try_normal_drop_result(chance, rng, pouch_full, normal_on_ground, total_on_ground, total_cap) == DROP_SUCCESS


func try_normal_drop_result(chance: float, rng: RandomNumberGenerator, pouch_full: bool,
		normal_on_ground: int, total_on_ground: int, total_cap: int) -> StringName:
	# Same as try_normal_drop() but names the outcome (see DECISION above).
	if not is_finite(chance) or chance <= 0.0:
		return DROP_NO_CHANCE
	normal_opportunities += 1
	if cooldown_remaining > 0.0:
		suppressed_cooldown += 1
		return DROP_COOLDOWN
	if pouch_full and rules.suppress_when_pouch_full:
		suppressed_pouch_full += 1
		return DROP_POUCH_FULL
	if normal_on_ground >= rules.max_normal_ground_cures:
		suppressed_normal_cap += 1
		return DROP_NORMAL_CAP
	if total_on_ground >= total_cap:
		suppressed_ground_cap += 1
		return DROP_GROUND_CAP
	normal_rolls += 1
	var roll := rng.randf() if rng != null else 1.0
	if roll >= minf(chance, 1.0):
		return DROP_MISSED
	normal_successes += 1
	return DROP_SUCCESS


# ------------------------------------------------------------------ reports --

func record_spawn(source: StringName) -> void:
	# A pickup now exists in the world. ONLY an ordinary spawn starts the
	# cooldown; boss and rescue spawns are exempt and never touch it.
	source = normalize_source(source)
	spawned[source] = int(spawned[source]) + 1
	if source == SOURCE_NORMAL:
		cooldown_remaining = rules.normal_drop_cooldown_seconds


func record_spawn_failure() -> void:
	# A successful ordinary roll the arena could not turn into a pickup.
	normal_spawn_failures += 1


func record_pickup(source: StringName, healed: bool) -> void:
	source = normalize_source(source)
	var entry: Dictionary = picked_up[source]
	var key := "healed" if healed else "stored"
	entry[key] = int(entry[key]) + 1


func record_expired(source: StringName) -> void:
	source = normalize_source(source)
	expired[source] = int(expired[source]) + 1


func record_replaced(source: StringName) -> void:
	source = normalize_source(source)
	replaced[source] = int(replaced[source]) + 1


# ---------------------------------------------------------------- telemetry --

func snapshot() -> Dictionary:
	# Plain data (deep copies), safe to keep after the run ends.
	return {
		"version": SNAPSHOT_VERSION,
		"cooldown_remaining": cooldown_remaining,
		"normal_opportunities": normal_opportunities,
		"normal_rolls": normal_rolls,
		"normal_successes": normal_successes,
		"suppressed_cooldown": suppressed_cooldown,
		"suppressed_pouch_full": suppressed_pouch_full,
		"suppressed_normal_cap": suppressed_normal_cap,
		"suppressed_ground_cap": suppressed_ground_cap,
		"normal_spawn_failures": normal_spawn_failures,
		"spawned": spawned.duplicate(true),
		"picked_up": picked_up.duplicate(true),
		"expired": expired.duplicate(true),
		"replaced": replaced.duplicate(true),
	}


static func format_summary(telemetry: Dictionary) -> String:
	# One compact multi-line summary of Arena.get_economy_telemetry() for an
	# optional end-of-run log (Arena.log_economy_summary). Never per frame.
	var cure: Dictionary = telemetry.get("cure", {})
	var oasis: Dictionary = telemetry.get("oasis", {})
	var run: Dictionary = telemetry.get("run", {})
	var spawned_by: Dictionary = cure.get("spawned", {})
	var picked: Dictionary = cure.get("picked_up", {})
	var lines := PackedStringArray()
	lines.append("[economy] %.0fs played, %d infections, %d cures used, %d collected" % [
		float(telemetry.get("elapsed", 0.0)), int(run.get("infections", 0)),
		int(run.get("cures_used", 0)), int(run.get("cures_collected", 0))])
	lines.append("[economy] normal: %d opportunities, %d rolls, %d successes; suppressed cooldown %d / pouch %d / normal cap %d / ground cap %d" % [
		int(cure.get("normal_opportunities", 0)), int(cure.get("normal_rolls", 0)),
		int(cure.get("normal_successes", 0)), int(cure.get("suppressed_cooldown", 0)),
		int(cure.get("suppressed_pouch_full", 0)), int(cure.get("suppressed_normal_cap", 0)),
		int(cure.get("suppressed_ground_cap", 0))])
	var parts := PackedStringArray()
	for source in SOURCES:
		var entry: Dictionary = picked.get(source, {})
		parts.append("%s %d spawned / %d healed / %d stored" % [String(source), int(spawned_by.get(source, 0)),
			int(entry.get("healed", 0)), int(entry.get("stored", 0))])
	lines.append("[economy] pickups: " + ", ".join(parts))
	lines.append("[economy] oasis: %d offers, %d claimed (drink heal %d, drink store %d, supplies %d, blessing %d)" % [
		int(oasis.get("offers_created", 0)), int(oasis.get("claimed", 0)), int(oasis.get("drink_healed", 0)),
		int(oasis.get("drink_stored", 0)), int(oasis.get("supplies", 0)), int(oasis.get("blessing", 0))])
	return "\n".join(lines)
