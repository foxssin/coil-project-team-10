class_name RunState
extends RefCounted

# ---------------------------------------------------------------------------
# RunState: everything ONE run knows about the character's condition and
# progress that is not a weapon rank: infection, hit immunity, carried cures
# and the endless character level / XP.
#
# OWNERSHIP AND LIFETIME
# The Arena owns one RunState created in _ready() (RunState.new(run_rules));
# its services act on that same instance. Restart and Back to Title replace
# the arena scene, so the next run starts from a fresh state. No run progress
# is stored in RunSession, which holds menu choices and a one-shot debug-entry
# flag. Weapon ranks stay in the Player's UpgradeState: "character
# level" (this file) and "weapon investment" (UpgradeState) are different
# things. Each level grants one upgrade CHOICE; the rank itself is bought
# through UpgradeState as before.
#
# WHY A PLAIN OBJECT (no node, no timers, no audio)
# The model is advanced explicitly by the Arena with advance(delta), and the
# Arena only does that while its flow state is PLAYING. Pausing, the upgrade
# modal, result screens and scene transitions therefore freeze infection and
# immunity automatically, and the rules can be tested headlessly by calling
# methods in any order. Area travel retains this same live model; snapshots
# support inspection/validation and possible future persistence instead.
#
# RESULT CODES
# Infection and pickup methods return StringName outcome codes for sound/HUD
# feedback. XP helpers instead report level counts or the awarded bonus XP.
#   register_hit()   HIT_IMMUNE    ignored: inside the post-hit immunity
#                    HIT_ENDED     ignored: the infection already ran out
#                    HIT_CURED     a carried cure was used up automatically
#                    HIT_INFECTED  a new infection countdown started
#                    HIT_WORSENED  the running countdown lost penalty seconds
#                    HIT_FATAL     the penalty emptied the countdown (defeat)
#   advance()        TICK_NONE / TICK_EXPIRED (countdown reached zero now)
#   collect_cure()   PICKUP_HEALED  infected: cured on the spot (and immune
#                                   for the normal post-hit time)
#                    PICKUP_STORED  healthy: added to the inventory
#                    PICKUP_FULL    inventory full: the pickup stays on the ground
#                    PICKUP_ENDED   the run is already lost: nothing happens
#
# INVARIANTS (checked by the validation script)
#   - 0 <= cures <= capacity
#   - infected implies cures == 0 (a carried cure is used at once; a cure
#     picked up while infected heals instead of being stored)
#   - once expired, nothing changes any more (terminal, like RESULT)
#   - level >= 1, 0 <= xp < xp_required(level), pending_level_ups >= 0
#   - once an infection has started, minimum_infection_seconds <=
#     infection_duration <= infection_seconds, and while infected
#     0 <= infection_remaining <= infection_duration (SHRINKING COUNTDOWN)
# ---------------------------------------------------------------------------

const HIT_IMMUNE := &"immune"
const HIT_ENDED := &"ended"
const HIT_CURED := &"cured"
const HIT_INFECTED := &"infected"
const HIT_WORSENED := &"worsened"
const HIT_FATAL := &"fatal"

const TICK_NONE := &""
const TICK_EXPIRED := &"expired"

const PICKUP_HEALED := &"healed"
const PICKUP_STORED := &"stored"
const PICKUP_FULL := &"full"
const PICKUP_ENDED := &"ended"

# Snapshot version 4 adds Insight and its discovery ledger. Version 3 added
# the permanent mutation decision. Version 2 added
# the current infection's start duration. Versions 1/2 restore as Human;
# version 1 derives the missing duration from its episode count.
const SNAPSHOT_VERSION := 5
const OLDEST_SUPPORTED_SNAPSHOT := 1

# NUMERICAL BOUNDS (endless levels without overflow or endless loops)
# - XP is an integer, so there is no float precision drift however long a
#   run lasts. One grant is clamped to MAX_XP_PER_GRANT.
# - The requirement formula grows until LEVEL_CURVE_CAP and stays flat after
#   it: requirement(10,000) = 50,090,010 XP with the standard rules, far below
#   the 64-bit integer range. Reaching that level would need about 1.7e11 XP
#   (millions of hours of play), so the plateau is never seen in practice;
#   it only guarantees the arithmetic stays bounded. Levels keep counting.
# - RunRules.sanitized() keeps every requirement >= 5 XP, so one grant can
#   cross at most MAX_XP_PER_GRANT / 5 = 2,000 levels; MAX_LEVELS_PER_GRANT
#   is an extra guard for the loop in add_xp().
const MAX_XP_PER_GRANT := 10000
const LEVEL_CURVE_CAP := 10000
const MAX_LEVELS_PER_GRANT := 10000
# Remaining time at or below this counts as zero (float safety).
const TIME_EPSILON := 0.0001
# Upper bound of grant_arrival_protection() (area travel).
const MAX_ARRIVAL_PROTECTION := 5.0

var rules: RunRules
# Identity survives healing and area travel, but belongs to this run only.
var mutations := MutationState.new()
# Persistent perception/ledger within this run, not a second death timer.
var insight := InsightState.new()

# ---------------------------------------------------------------- infection
var infected := false
# Seconds of active play left before the infection ends the run.
var infection_remaining: float = 0.0
# Seconds of active play during which further hits are ignored.
var immunity_remaining: float = 0.0
# True once the countdown has run out (by time or by a hit penalty).
var expired := false
# Counts infections that actually started (a hit cured instantly by a
# carried cure does not start one). Identifies the current "episode", and
# it is also THE counter behind the shrinking countdown
# (episode_duration()): healing never lowers it, only a new run does.
var infection_episode: int = 0
# The countdown length the CURRENT (or last) infection started with, e.g.
# 24 s for the third infection. The HUD bar and get_infection_ratio() use it,
# so a shortened infection still starts at a full bar.
var infection_duration: float = 0.0
# The episode that already received its rescue carrier (0 = none yet).
var rescue_episode: int = 0

# -------------------------------------------------------------------- cures
var cures: int = 0
# Run-owned reward, never a mutation of the shared RunRules resource.
var cistern_cure_slot_unlocked := false

# --------------------------------------------------------------- experience
var level: int = 1
# XP collected towards the NEXT level (always below xp_required(level)).
var xp: int = 0
# Every XP point earned this run (statistics only).
var total_xp: int = 0
# Level-ups whose upgrade choice has not been made yet. The Arena resolves
# them one at a time (consume_level_up) without unpausing in between.
var pending_level_ups: int = 0

# --------------------------------------------------------------- statistics
var hits_taken: int = 0
var hits_ignored: int = 0
var cures_collected: int = 0
var cures_used: int = 0


func _init(source_rules: RunRules = null) -> void:
	# Always work on a sanitized copy (see RunRules.sanitized()).
	rules = (source_rules if source_rules != null else RunRules.new()).sanitized()


# ------------------------------------------------------------------ queries --

func is_infected() -> bool:
	return infected and not expired


func is_immune() -> bool:
	return immunity_remaining > 0.0


func can_be_hit() -> bool:
	# True when a contact right now would count as an accepted hit.
	return not expired and immunity_remaining <= 0.0


func get_capacity() -> int:
	return maxi(rules.cure_capacity, 2) if cistern_cure_slot_unlocked else rules.cure_capacity


func unlock_cistern_cure_slot() -> bool:
	# Exactly one second slot for this run; no item refill or repeated growth.
	if expired or cistern_cure_slot_unlocked:
		return false
	cistern_cure_slot_unlocked = true
	return true


func can_collect_cure() -> bool:
	# Healing always works while infected; otherwise there must be room.
	if expired:
		return false
	return infected or cures < get_capacity()


func needs_rescue() -> bool:
	# An infected player without a carried cure who has not had a rescue
	# carrier during THIS infection. One rescue per infection episode, so a
	# player cannot farm carriers by staying infected.
	return is_infected() and cures == 0 and rescue_episode != infection_episode


func get_infection_ratio() -> float:
	# 1.0 = just infected, 0.0 = expired; 0.0 while healthy. Relative to THIS
	# infection's start duration (see SHRINKING COUNTDOWN).
	if not infected:
		return 0.0
	return clampf(infection_remaining / maxf(get_infection_duration(), 0.001), 0.0, 1.0)


# ------------------------------------------------------- shrinking countdown --
# User request: the more often a run actually becomes infected,
# the shorter each new countdown is:
#   duration(n) = max(minimum_infection_seconds,
#                     infection_seconds - infection_reduction_per_episode x (n - 1))
# for the n-th infection that STARTS in this run. Standard: 30, 27, 24, 21,
# 18, 15, 12, 9, 6, then 5, 5, 5 ... seconds (10th infection onwards). A 5 s
# infection starts directly in the critical warning phase (threshold 5 s);
# the warning cadence and its sound throttle are unchanged, so the cue still
# plays at most twice per second. infection_episode is the only counter: a carried
# cure that stops a hit does not start an episode, a worsening hit inside an
# episode does not start one either, and healing keeps the count. A new
# RunState (new run, Restart) starts again at 30 s.

func episode_duration(episode: int) -> float:
	# Start duration of the given infection number (1 = first of the run).
	var index := maxi(1, episode) - 1
	# float(index) is at most a few thousand in any real run; the max()
	# keeps even absurd counts finite and at the floor.
	var value := rules.infection_seconds - rules.infection_reduction_per_episode * float(index)
	return clampf(value * mutations.multiplier(&"infection_duration_multiplier"),
		rules.minimum_infection_seconds, rules.infection_seconds)


func get_infection_duration() -> float:
	# Start duration of the current infection, or of the last one while
	# healthy (rules.infection_seconds before the first infection).
	if infection_duration > 0.0:
		return infection_duration
	return rules.infection_seconds


func get_next_infection_duration() -> float:
	# What the NEXT infection would start with (the HUD hint while healthy).
	return episode_duration(infection_episode + 1)


func get_warning_level() -> int:
	# 0 = calm (healthy or plenty of time), 1 = urgent, 2 = critical.
	if not is_infected():
		return 0
	if infection_remaining <= rules.critical_warning_seconds:
		return 2
	if infection_remaining <= rules.urgent_warning_seconds:
		return 1
	return 0


# ------------------------------------------------------- infection actions --

func register_hit() -> StringName:
	# One zombie contact that reached the player (the Arena has already
	# rejected contacts during Sand Step protection). See RESULT CODES.
	if expired:
		return HIT_ENDED
	if immunity_remaining > 0.0:
		hits_ignored += 1
		return HIT_IMMUNE
	hits_taken += 1
	# Every accepted hit grants the same global immunity, whatever happened.
	immunity_remaining = rules.hit_immunity_seconds
	if infected:
		infection_remaining = maxf(0.0, infection_remaining - get_extra_hit_penalty())
		if infection_remaining <= TIME_EPSILON:
			_expire()
			return HIT_FATAL
		return HIT_WORSENED
	if cures > 0:
		# The infection would start now, but a carried cure stops it at once.
		cures -= 1
		cures_used += 1
		return HIT_CURED
	infected = true
	infection_episode += 1
	# Each started infection is shorter than the previous one (floored).
	infection_duration = episode_duration(infection_episode)
	infection_remaining = infection_duration
	return HIT_INFECTED


func advance(delta: float) -> StringName:
	# Called by the Arena once per frame, ONLY while the run is PLAYING.
	# Negative or non-finite deltas are ignored rather than adding time.
	if expired or not is_finite(delta) or delta <= 0.0:
		return TICK_NONE
	immunity_remaining = maxf(0.0, immunity_remaining - delta)
	if infected:
		infection_remaining = maxf(0.0, infection_remaining - delta)
		if infection_remaining <= TIME_EPSILON:
			_expire()
			return TICK_EXPIRED
	return TICK_NONE


func get_extra_hit_penalty() -> float:
	# The mutation adds to local rules; it never edits shared RunRules data.
	return rules.extra_hit_penalty_seconds + mutations.hit_penalty_add()


func collect_cure() -> StringName:
	# The player touched a cure pickup. Only HEALED/STORED consume the pickup;
	# FULL leaves it on the ground for later.
	if expired:
		return PICKUP_ENDED
	if infected:
		infected = false
		infection_remaining = 0.0
		mutations.note_recovery()
		cures_collected += 1
		cures_used += 1
		# Healing grants the normal post-hit immunity (the larger of the
		# running and the full value, never added up). Without it, a player
		# who grabs a cure while still pressed against a zombie would be
		# re-infected in the very same physics step and the cure would feel
		# wasted. Storing a cure while healthy does NOT touch the immunity.
		immunity_remaining = maxf(immunity_remaining, rules.hit_immunity_seconds)
		return PICKUP_HEALED
	if cures >= get_capacity():
		return PICKUP_FULL
	cures += 1
	cures_collected += 1
	return PICKUP_STORED


func grant_arrival_protection(seconds: float) -> float:
	# Area travel: contact protection after arriving in another
	# area, as immunity_remaining = max(existing, seconds). It NEVER cures,
	# never touches the infection countdown, the episode or the cures, and
	# never shortens a longer running immunity. Clamped to 0..5 s; ignored
	# once the run is lost. Returns the resulting immunity.
	if expired or not is_finite(seconds):
		return immunity_remaining
	immunity_remaining = maxf(immunity_remaining, clampf(seconds, 0.0, MAX_ARRIVAL_PROTECTION))
	return immunity_remaining


func mark_rescue_granted() -> void:
	# The Arena spawned (or otherwise provided) this episode's rescue.
	rescue_episode = infection_episode


func _expire() -> void:
	expired = true
	infection_remaining = 0.0
	# Immunity no longer matters; clear it so displays do not show it.
	immunity_remaining = 0.0


# --------------------------------------------------------------- experience --

func xp_required(for_level: int) -> int:
	# XP needed to go from `for_level` to `for_level + 1` (see RunRules).
	var n := clampi(for_level, 1, LEVEL_CURVE_CAP) - 1
	var quadratic := floori(rules.xp_quadratic * float(n) * float(n))
	return maxi(1, rules.xp_first_level + rules.xp_linear_step * n + quadratic)


func xp_to_next_level() -> int:
	return xp_required(level)


func add_xp(amount: int) -> int:
	# Adds XP from one grant and returns how many levels were gained. Enemy
	# kills reach this only through collected Mutation Shards, whose drain
	# chunks larger totals into grants of at most MAX_XP_PER_GRANT (see
	# scripts/shards/mutation_shard_model.gd); Insight caches and oasis
	# supplies still grant directly. Large
	# grants may cross several levels at once: each one is counted exactly
	# once in pending_level_ups, in order, so no choice is lost or doubled.
	# Kills are only rewarded while the run can still use them.
	if expired or amount <= 0:
		return 0
	amount = mini(amount, MAX_XP_PER_GRANT)
	xp += amount
	total_xp += amount
	var gained := 0
	var required := xp_required(level)
	while xp >= required and gained < MAX_LEVELS_PER_GRANT:
		xp -= required
		level += 1
		pending_level_ups += 1
		gained += 1
		required = xp_required(level)
	return gained


func grant_bonus_level() -> int:
	# A one-time encounter reward fills exactly the current XP bar. This is
	# deliberately separate from a single kill grant's 10,000 XP cap: even a
	# very late Endless level gets ONE level/offer in constant time, without
	# thousands of artificial kill grants or losing the pending choice.
	if expired:
		return 0
	var earned := maxi(1, xp_required(level) - xp)
	total_xp += earned
	xp = 0
	level += 1
	pending_level_ups += 1
	return earned


func consume_level_up() -> bool:
	# One pending choice was resolved (an upgrade was accepted, or the
	# defensive "no eligible card" fallback skipped it).
	if pending_level_ups <= 0:
		return false
	pending_level_ups -= 1
	return true


func get_choice_level() -> int:
	# The level whose choice is resolved next. With level 7 and 2 pending
	# choices, the next modal belongs to level 6, then level 7.
	return maxi(2, level - pending_level_ups + 1)


func get_xp_ratio() -> float:
	return clampf(float(xp) / float(maxi(1, xp_required(level))), 0.0, 1.0)


# ----------------------------------------------------------------- snapshot --

func to_snapshot() -> Dictionary:
	# Plain data (no objects) for inspection and possible future persistence.
	# Current area travel keeps this model alive rather than using a snapshot.
	# World objects (cure pickups on the ground, the rescue carrier) are NOT
	# part of it: they belong to the arena that spawned them.
	return {
		"version": SNAPSHOT_VERSION,
		"mutation": mutations.to_snapshot(),
		"insight": insight.to_snapshot(),
		"infected": infected,
		"infection_remaining": infection_remaining,
		"infection_duration": infection_duration,
		"immunity_remaining": immunity_remaining,
		"expired": expired,
		"infection_episode": infection_episode,
		"rescue_episode": rescue_episode,
		"cures": cures,
		"cistern_cure_slot_unlocked": cistern_cure_slot_unlocked,
		"level": level,
		"xp": xp,
		"total_xp": total_xp,
		"pending_level_ups": pending_level_ups,
		"hits_taken": hits_taken,
		"hits_ignored": hits_ignored,
		"cures_collected": cures_collected,
		"cures_used": cures_used,
	}


func restore_snapshot(data: Dictionary) -> bool:
	# Restores a snapshot made by to_snapshot(). Returns false (and changes
	# nothing) for an unsupported version. Out-of-range values are CLAMPED to
	# the rules of THIS state, so a snapshot can never break the invariants.
	# Before version 5 there is no Cistern slot reward; restore base capacity.
	# Version 1 snapshots carry no infection_duration; it is then
	# derived from the episode count, exactly as register_hit() would have.
	var version := int(data.get("version", -1))
	if version < OLDEST_SUPPORTED_SNAPSHOT or version > SNAPSHOT_VERSION:
		return false
	# Nested unsupported formats reject the whole restore before any fields
	# or signals change. Older outer versions carry no Insight state.
	if version >= 4 and data.get("insight", {}) is Dictionary:
		if (data.get("insight", {}) as Dictionary).get("version", 1) != 1:
			return false
	# Old snapshots represent Human runs with no mutation offer consumed.
	mutations.restore_snapshot(data.get("mutation", {}) if version >= 3 and data.get("mutation", {}) is Dictionary else {})
	insight.restore_snapshot(data.get("insight", {}) if version >= 4 and data.get("insight", {}) is Dictionary else {})
	expired = bool(data.get("expired", false))
	infected = bool(data.get("infected", false))
	immunity_remaining = _clean_float(data.get("immunity_remaining", 0.0), 0.0, rules.hit_immunity_seconds)
	infection_episode = maxi(0, int(data.get("infection_episode", 0)))
	if infected and not expired and infection_episode <= 0:
		# An infection always belongs to an episode: count it as the first.
		infection_episode = 1
	# The start duration must lie between the floor and the first duration;
	# a missing (version 1) or broken value falls back to the formula.
	infection_duration = 0.0
	if infection_episode > 0:
		var raw: Variant = data.get("infection_duration", null)
		var duration := episode_duration(infection_episode)
		if version >= 2 and (raw is float or raw is int) and is_finite(float(raw)):
			duration = float(raw)
		infection_duration = clampf(duration, rules.minimum_infection_seconds, rules.infection_seconds)
	infection_remaining = _clean_float(data.get("infection_remaining", 0.0), 0.0, get_infection_duration())
	rescue_episode = clampi(int(data.get("rescue_episode", 0)), 0, infection_episode)
	cistern_cure_slot_unlocked = version >= 5 and data.get("cistern_cure_slot_unlocked", false) == true
	cures = clampi(int(data.get("cures", 0)), 0, get_capacity())
	level = maxi(1, int(data.get("level", 1)))
	xp = clampi(int(data.get("xp", 0)), 0, xp_required(level) - 1)
	total_xp = maxi(0, int(data.get("total_xp", 0)))
	pending_level_ups = maxi(0, int(data.get("pending_level_ups", 0)))
	hits_taken = maxi(0, int(data.get("hits_taken", 0)))
	hits_ignored = maxi(0, int(data.get("hits_ignored", 0)))
	cures_collected = maxi(0, int(data.get("cures_collected", 0)))
	cures_used = maxi(0, int(data.get("cures_used", 0)))
	if expired:
		infection_remaining = 0.0
		immunity_remaining = 0.0
	elif infected and infection_remaining <= TIME_EPSILON:
		# A live infection with no time left is contradictory; treat it as
		# a fresh infection rather than an instant, unexplained defeat.
		infection_remaining = get_infection_duration()
	if not infected:
		infection_remaining = 0.0
	elif cures > 0 and not expired:
		# Keep the invariant "infected implies no carried cure": the carried
		# cure is used immediately, exactly as register_hit() would have.
		cures -= 1
		cures_used += 1
		infected = false
		infection_remaining = 0.0
	return true


static func _clean_float(value: Variant, low: float, high: float) -> float:
	if not (value is float or value is int):
		return low
	var number := float(value)
	if not is_finite(number):
		return low
	return clampf(number, low, high)
