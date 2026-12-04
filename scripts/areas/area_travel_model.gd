class_name AreaTravelModel
extends RefCounted

# ---------------------------------------------------------------------------
# AreaTravelModel: the pure MODEL behind quicksand travel.
#
# WHY A SEPARATE MODEL
# Like RunState, SpawnBudget, BossSchedule and OasisModel it holds no nodes,
# timers or audio. It decides WHEN the surface quicksand is discovered, WHEN
# a portal is usable, how far a channel has progressed, whether a commit is
# allowed and which global reuse cooldown runs. AreaController (the node)
# turns its events into the portal visual, sounds and positions; the Arena
# turns a COMMIT into the actual travel. Nothing here advances on its own:
# pause, modals, results and the travel fade freeze it because nobody calls
# advance() / advance_channel() then.
#
# PORTALS (one stable portal per area, never stacked)
# portals[area_id] = {"state": PortalState, "position": Vector3,
#                     "forming_remaining": float, "target": StringName}
#   HIDDEN   not discovered yet (no entry at all, in fact)
#   FORMING  visible warning, NOT usable (QuicksandRules.forming_seconds)
#   OPEN     usable; a channel may run while no blocker applies
# A portal, once placed, never moves and is never created twice: its
# position is remembered for the whole run, also while the player is in
# another area. After a verified Cistern clear and return, the home portal
# is retired for the rest of the run. Surface discovery rolls begin after
# first_discovery_seconds of active surface play; a fixed portal (the
# cistern stairs) is registered OPEN the first time its area is entered.
#
# CHANNEL AND COMMIT (advance_channel, from the arena's PHYSICS step, after
# the contact poll)
#   inside an OPEN portal, no blocker, no cooldown -> progress += delta
#   left the ring                                   -> progress = 0
#   interrupt()  (an ACCEPTED hit, shared pipeline) -> progress = 0
#   any blocker (boss event, eligible victory, cooldown, failed destination)
#                                                   -> progress = 0, BLOCKED
#   progress >= channel_seconds with delta > 0      -> EVENT_COMMIT
# The arena REVALIDATES at commit time (can_commit) and then either calls
# complete_travel() or fail_travel(); cancel_commit() drops a commit it could
# not start. A zero-time step can never commit (same rule as OasisModel).
#
# COOLDOWN
# One GLOBAL reuse cooldown (reuse_cooldown_seconds, 30 s) starts after
# every completed or failed travel, in BOTH directions, and counts active
# play in any area. Counters (travels, discovery) never reset on return.
#
# RANDOMNESS
# Placement uses exactly two randf() draws (angle, distance). Discovery odds
# use a separate seeded RNG, one draw per interval, so failed discovery rolls
# never disturb placement randomness. Seed 0 randomizes both streams.
# ---------------------------------------------------------------------------

enum PortalState { HIDDEN, FORMING, OPEN }

const EVENT_NONE := &""
const EVENT_DISCOVERED := &"discovered"
const EVENT_PORTAL_OPEN := &"portal_open"
const EVENT_CHANNEL_STARTED := &"channel_started"
const EVENT_INTERRUPTED := &"interrupted"
const EVENT_BLOCKED := &"blocked"
const EVENT_COMMIT := &"commit"

# Block reasons (also shown by the HUD). External ones come from the arena.
const BLOCK_NONE := &""
const BLOCK_COOLDOWN := &"cooldown"
const BLOCK_FORMING := &"forming"
const BLOCK_FAILED := &"failed"
const BLOCK_BOSS := &"boss"
const BLOCK_VICTORY := &"victory"
const BLOCK_NO_PORTAL := &"no_portal"

const SNAPSHOT_VERSION := 1

var rules: QuicksandRules
var rng := RandomNumberGenerator.new()
var home_area: StringName = &"surface"
var current_area: StringName = &"surface"

# Active seconds spent in the home area while the first portal is unknown.
var discovery_elapsed: float = 0.0
var discovered := false
var home_portal_retired := false
# RunModePolicy.optional_events. False (Timed Survival): area travel does not
# exist in this run. No discovery time accrues, no roll is made, no portal is
# placed (neither discovered nor fixed, including debug placement/forcing),
# so no channel or commit can ever start. Set once before the first frame.
var travel_enabled := true
var discovery_attempts := 0
var discovery_next_time := 90.0
var discovery_rng := RandomNumberGenerator.new()
var _discovery_won := false
var _force_discovery := false
# True after EVENT_DISCOVERED until place_portal() / decline_discovery().
var discovery_pending := false
var portals: Dictionary = {}
var cooldown_remaining: float = 0.0
var channel_progress: float = 0.0
# True between EVENT_COMMIT and complete/fail/cancel (no second commit).
var commit_pending := false
# Destinations whose visual scene failed to load (never retried this run).
var failed_destinations: Dictionary = {}

# Statistics (validation and the report; never read by gameplay).
var travels: int = 0
var failed_travels: int = 0
var commits: int = 0
var cancelled_commits: int = 0
var interruptions: int = 0
var blocked_steps: int = 0
var placement_rolls: int = 0
var declined_discoveries: int = 0
var travel_log: Array[StringName] = []
const LOG_LIMIT := 64


func _init(source_rules: QuicksandRules = null, home: StringName = &"surface", seed_value: int = 0) -> void:
	rules = (source_rules if source_rules != null else QuicksandRules.new()).sanitized()
	home_area = home
	current_area = home
	discovery_next_time = rules.first_discovery_seconds
	if seed_value != 0:
		rng.seed = seed_value
		discovery_rng.seed = seed_value ^ 0x43A17
	else:
		rng.randomize()
		discovery_rng.randomize()


# ------------------------------------------------------------------ queries --

func has_portal(area_id: StringName) -> bool:
	return portals.has(area_id)


func get_portal_state(area_id: StringName) -> int:
	if not portals.has(area_id):
		return PortalState.HIDDEN
	return int((portals[area_id] as Dictionary).get("state", PortalState.HIDDEN))


func get_portal_position(area_id: StringName) -> Variant:
	if not portals.has(area_id):
		return null
	return (portals[area_id] as Dictionary).get("position", Vector3.ZERO)


func get_portal_target(area_id: StringName) -> StringName:
	if not portals.has(area_id):
		return &""
	return StringName((portals[area_id] as Dictionary).get("target", &""))


func get_forming_remaining(area_id: StringName) -> float:
	if not portals.has(area_id):
		return 0.0
	return float((portals[area_id] as Dictionary).get("forming_remaining", 0.0))


func get_channel_ratio() -> float:
	return clampf(channel_progress / maxf(rules.channel_seconds, 0.001), 0.0, 1.0)


func get_discovery_remaining() -> float:
	if discovered:
		return 0.0
	return maxf(0.0, discovery_next_time - discovery_elapsed)


func get_block_reason(area_id: StringName, external_reason: StringName = BLOCK_NONE) -> StringName:
	# The FIRST reason why the portal of area_id cannot be channelled now.
	# Order: missing / forming portal, then the arena's blocker (boss event,
	# eligible victory), then a failed destination, then the cooldown.
	var state := get_portal_state(area_id)
	if state == PortalState.HIDDEN:
		return BLOCK_NO_PORTAL
	if state == PortalState.FORMING:
		return BLOCK_FORMING
	if external_reason != BLOCK_NONE:
		return external_reason
	if failed_destinations.has(get_portal_target(area_id)):
		return BLOCK_FAILED
	if cooldown_remaining > 0.0:
		return BLOCK_COOLDOWN
	return BLOCK_NONE


func can_commit(area_id: StringName, external_reason: StringName = BLOCK_NONE) -> bool:
	# Revalidation at commit time (the arena calls it right before travelling).
	return commit_pending and area_id == current_area and get_block_reason(area_id, external_reason) == BLOCK_NONE


# ------------------------------------------------------------------ advance --

func advance(delta: float, area_id: StringName) -> StringName:
	# One PLAYING frame. Counts the global cooldown, the first-discovery timer
	# (home area only) and the forming warnings. Returns EVENT_DISCOVERED
	# (the controller must call place_portal() or decline_discovery()),
	# EVENT_PORTAL_OPEN (a forming warning ended) or EVENT_NONE.
	if not is_finite(delta) or delta <= 0.0:
		return EVENT_NONE
	cooldown_remaining = maxf(0.0, cooldown_remaining - delta)
	var event := EVENT_NONE
	for key in portals.keys():
		var portal: Dictionary = portals[key]
		if int(portal["state"]) != PortalState.FORMING:
			continue
		portal["forming_remaining"] = maxf(0.0, float(portal["forming_remaining"]) - delta)
		if float(portal["forming_remaining"]) <= 0.0:
			portal["state"] = PortalState.OPEN
			event = EVENT_PORTAL_OPEN
	if travel_enabled and not discovered and not home_portal_retired and not discovery_pending and area_id == home_area:
		discovery_elapsed += delta
		if _force_discovery:
			_discovery_won = true
			_force_discovery = false
		if not _discovery_won and discovery_elapsed + 0.000001 >= discovery_next_time:
			var chance := get_discovery_chance()
			discovery_attempts = mini(discovery_attempts + 1, 1000000)
			discovery_next_time = discovery_elapsed + rules.discovery_roll_seconds
			_discovery_won = discovery_rng.randf() < chance
		if _discovery_won:
			discovery_pending = true
			return EVENT_DISCOVERED
	return event


func roll_portal_offset() -> Vector3:
	# A horizontal offset from the player: random direction, distance in
	# [min_spawn_distance, max_spawn_distance]. Exactly two randf() draws.
	placement_rolls += 1
	var angle := rng.randf() * TAU
	var distance := lerpf(rules.min_spawn_distance, rules.max_spawn_distance, rng.randf())
	return Vector3(cos(angle) * distance, 0.0, sin(angle) * distance)


func place_portal(area_id: StringName, position_value: Vector3, target: StringName, forming: bool = true) -> bool:
	# Places the ONE portal of area_id. Refused (false) if it already exists:
	# a portal never moves and is never stacked.
	if not travel_enabled or (area_id == home_area and home_portal_retired) or portals.has(area_id) \
			or not position_value.is_finite():
		return false
	portals[area_id] = {
		"state": PortalState.FORMING if forming else PortalState.OPEN,
		"position": position_value,
		"forming_remaining": rules.forming_seconds if forming else 0.0,
		"target": target,
	}
	if area_id == home_area:
		discovered = true
		discovery_pending = false
	return true


func decline_discovery() -> void:
	# No valid position this frame: keep the elapsed time, retry next frame.
	discovery_pending = false
	declined_discoveries += 1


func ensure_fixed_portal(area_id: StringName, position_value: Vector3, target: StringName) -> void:
	# Fixed layouts (the cistern stairs) are open from the first visit.
	if not portals.has(area_id):
		place_portal(area_id, position_value, target, false)


func open_now(area_id: StringName) -> void:
	# Debug/preview hook: skip a running forming warning.
	if portals.has(area_id) and int((portals[area_id] as Dictionary)["state"]) == PortalState.FORMING:
		(portals[area_id] as Dictionary)["state"] = PortalState.OPEN
		(portals[area_id] as Dictionary)["forming_remaining"] = 0.0


func force_discovery_due() -> void:
	# Debug/preview hook: the next advance() in the home area discovers.
	if travel_enabled and not discovered and not home_portal_retired:
		_force_discovery = true


func advance_channel(delta: float, area_id: StringName, inside: bool, external_reason: StringName = BLOCK_NONE) -> StringName:
	# Physics step, PLAYING only (see CHANNEL AND COMMIT).
	if commit_pending or not is_finite(delta) or delta < 0.0:
		return EVENT_NONE
	if not inside or area_id != current_area:
		if channel_progress > 0.0:
			channel_progress = 0.0
			interruptions += 1
			return EVENT_INTERRUPTED
		return EVENT_NONE
	if get_block_reason(area_id, external_reason) != BLOCK_NONE:
		if channel_progress > 0.0:
			channel_progress = 0.0
		blocked_steps += 1
		return EVENT_BLOCKED
	var was_idle := channel_progress <= 0.0
	channel_progress = minf(channel_progress + delta, rules.channel_seconds)
	if delta > 0.0 and channel_progress >= rules.channel_seconds - 0.000001:
		commit_pending = true
		commits += 1
		return EVENT_COMMIT
	return EVENT_CHANNEL_STARTED if was_idle and delta > 0.0 else EVENT_NONE


func interrupt() -> bool:
	# An ACCEPTED hit resets the channel (the same rule as the oasis drink).
	if channel_progress <= 0.0 or commit_pending:
		return false
	channel_progress = 0.0
	interruptions += 1
	return true


func begin_forced_commit(area_id: StringName, external_reason: StringName = BLOCK_NONE) -> bool:
	# Debug/preview hook: a commit without the channel, with the SAME
	# blockers. Returns false (nothing changes) when a blocker applies.
	if commit_pending or area_id != current_area or get_block_reason(area_id, external_reason) != BLOCK_NONE:
		return false
	commit_pending = true
	commits += 1
	channel_progress = rules.channel_seconds
	return true


func cancel_commit() -> void:
	# The arena could not start the travel (revalidation failed): the portal
	# stays, the channel starts from zero, no cooldown.
	if commit_pending:
		cancelled_commits += 1
	commit_pending = false
	channel_progress = 0.0


func complete_travel(to_area: StringName) -> void:
	# The swap succeeded: the run is now in to_area. Global cooldown starts.
	commit_pending = false
	channel_progress = 0.0
	current_area = to_area
	cooldown_remaining = rules.reuse_cooldown_seconds
	travels += 1
	_log(to_area)


func fail_travel(target: StringName, permanent: bool) -> void:
	# The destination could not be loaded: the player stays, the cooldown
	# starts (no retry spam) and, when permanent, that destination is closed
	# for the rest of the run (its portal reports BLOCK_FAILED).
	commit_pending = false
	channel_progress = 0.0
	cooldown_remaining = rules.reuse_cooldown_seconds
	failed_travels += 1
	if permanent and target != &"":
		failed_destinations[target] = true
	_log(&"failed")


func _log(entry: StringName) -> void:
	travel_log.append(entry)
	if travel_log.size() > LOG_LIMIT:
		travel_log.remove_at(0)


func to_snapshot() -> Dictionary:
	# Plain data for tests and the debug inspector (positions as Vector3).
	var portal_copy := {}
	for key in portals.keys():
		portal_copy[key] = (portals[key] as Dictionary).duplicate()
	return {
		"version": SNAPSHOT_VERSION,
		"current_area": current_area,
		"discovery_elapsed": discovery_elapsed,
		"discovered": discovered,
		"home_portal_retired": home_portal_retired,
		"discovery_attempts": discovery_attempts,
		"discovery_next_time": discovery_next_time,
		"discovery_rng_state": discovery_rng.state,
		"cooldown_remaining": cooldown_remaining,
		"channel_progress": channel_progress,
		"commit_pending": commit_pending,
		"portals": portal_copy,
		"travel_enabled": travel_enabled,
		"travels": travels,
		"failed_travels": failed_travels,
		"failed_destinations": failed_destinations.keys(),
		"rng_state": rng.state,
	}


func get_discovery_chance() -> float:
	return minf(rules.discovery_max_chance, rules.discovery_base_chance + rules.discovery_chance_step * discovery_attempts)


func disable_travel() -> void:
	# See travel_enabled. Drops any (impossible before the first frame)
	# pending discovery, channel or commit as well, and any portal a fixed
	# home layout registered at configure time.
	travel_enabled = false
	portals.clear()
	discovery_pending = false
	_discovery_won = false
	_force_discovery = false
	channel_progress = 0.0
	commit_pending = false


func retire_home_portal() -> void:
	# Only the verified challenge return calls this. Keep a tombstone so
	# ordinary rolls, debug discovery and manual placement cannot recreate it.
	home_portal_retired = true
	discovered = true
	discovery_pending = false
	_force_discovery = false
	portals.erase(home_area)
	channel_progress = 0.0
	commit_pending = false
