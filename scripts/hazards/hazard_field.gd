extends Node3D

# ---------------------------------------------------------------------------
# HazardField: the single owner of temporary ground hazards (package 2).
#
# WHERE REQUESTS COME FROM
# Any enemy may emit Enemy.hazard_requested(definition, position). The
# Bloated Zombie does so once on a REAL death (EnemyDefinition.death_hazard);
# a future boss attack module can do the same at any time. The Arena checks
# its flow state (PLAYING or UPGRADE only) and calls request_hazard(). There
# is no enemy-ID branch: the HazardDefinition resource is the whole recipe.
#
# WHY REQUESTS ARE QUEUED
# A death usually happens inside a physics callback (a bullet's ray sweep, a
# melee test inside the player's physics step, a bleed tick). Creating nodes
# right there is avoidable risk, so requests are queued and created by ONE
# deferred flush at the end of the frame. The flush runs even if the frame's
# kill opened the paused upgrade modal; the new hazard then simply waits,
# frozen, in its WARNING phase until play resumes.
#
# TIME
# advance(delta) is called by Arena._process() ONLY while PLAYING. All
# hazard phases, visuals and the ambient bubble cue advance there and
# nowhere else, so pause menus, upgrade modals and result screens freeze
# every hazard, and Restart/Title free them with the arena scene.
#
# CONTACT (no damage timer here)
# find_touching(point) returns an ACTIVE hazard under the player, or null.
# The Arena's contact poll calls it right after the zombie contacts, inside
# the same cures-first order and only while the player can be hit, then
# judges it with the same _try_contact_hit() as a bite. Standing in a puddle
# therefore re-infects/worsens only after the SAME 2 s global immunity, and
# never during Sand Step protection.
#
# CAPS AND EVICTION POLICY (density stays readable)
#   per kind   at most HazardDefinition.max_concurrent hazards of one id are
#              LIVE (warning or active). A new request at that cap EVICTS
#              the OLDEST live hazard of that id: it stops infecting at once
#              and fades out in 0.25 s. Oldest first because it is the one
#              closest to expiring anyway and was usually left behind; the
#              newest puddle (the one the player is reacting to) always
#              appears, even when its zombie died off-screen.
#   nodes      at most HARD_MAX_HAZARDS hazard NODES (including fading ones)
#              exist. Beyond that the oldest node is removed immediately:
#              fading ones first, then (package 3) the oldest LIVE hazard
#              with the lowest HazardDefinition.cap_priority. Puddles all
#              have priority 0, so for them this is the package 2 rule; boss
#              attack markers have priority 1 and therefore survive a burst
#              of puddles while the player is reading them.
#   requests   at most MAX_PENDING_REQUESTS are queued per frame; a request
#              from the same source for the same hazard id AT THE SAME
#              POSITION in the same frame is ignored (a death can never drop
#              two puddles). Package 3: the boss slam legitimately requests
#              several ring discs of one id in one frame, at different
#              positions, so the position is part of the duplicate test.
#   kind       evict_kind(id) fades out every live hazard of one id (the boss
#              uses it when it dies, so its pending markers disappear).
#
# AUDIO (one cue per event, never per frame)
#   activation  HazardDefinition.activation_sound once per WARNING -> ACTIVE
#   ambient     at most one ambient_sound per ambient_interval for the WHOLE
#               field, only while an active hazard is near the player
# Both are gameplay sounds throttled per group in sound_bank.gd.
# ---------------------------------------------------------------------------

const PUDDLE_SCRIPT := preload("res://scripts/hazards/infectious_puddle.gd")
const HARD_MAX_HAZARDS := 12
const MAX_PENDING_REQUESTS := 16
# The ambient cue only plays while an active hazard is this close (metres).
const AMBIENT_RANGE := 14.0

# The player: provides the ground height for new hazards and the ambient
# range check. Assigned by the Arena.
var ground_reference: Node3D
# False rejects every new request (the Arena never needs it in normal play;
# kept as an explicit off switch for future events and tests).
var accepting := true

var _pending: Array[Dictionary] = []
var _flush_queued := false
var _spawn_counter: int = 0
var _ambient_cooldown: float = 0.0

# Diagnostics for validation (never read by gameplay).
var requests_received: int = 0
var requests_rejected: int = 0
var hazards_created: int = 0
var hazards_evicted: int = 0
var hazards_expired: int = 0
var hazards_removed_at_node_cap: int = 0
var activation_cues: int = 0
var ambient_cues: int = 0


func request_hazard(definition: HazardDefinition, position_value: Vector3, source_id: int = 0) -> bool:
	# Queue one hazard; returns false when it was rejected (invalid input,
	# field closed, duplicate from the same source, or too many this frame).
	requests_received += 1
	if not accepting or definition == null or not position_value.is_finite():
		requests_rejected += 1
		return false
	if _pending.size() >= MAX_PENDING_REQUESTS:
		requests_rejected += 1
		return false
	if source_id != 0:
		for entry in _pending:
			if int(entry["source"]) == source_id and (entry["definition"] as HazardDefinition).id == definition.id \
					and (entry["position"] as Vector3).is_equal_approx(position_value):
				requests_rejected += 1
				return false
	_pending.append({"definition": definition, "position": position_value, "source": source_id})
	if not _flush_queued:
		_flush_queued = true
		_flush_pending.call_deferred()
	return true


func flush_now() -> void:
	# Test helper: create queued hazards immediately (same code path).
	_flush_pending()


func _flush_pending() -> void:
	_flush_queued = false
	var batch := _pending
	_pending = []
	if not is_inside_tree():
		return
	for entry in batch:
		_create_hazard(entry["definition"], entry["position"])


func _create_hazard(source: HazardDefinition, position_value: Vector3) -> Node3D:
	var definition := source.sanitized()
	# Per-kind cap: evict the oldest LIVE hazard of this id until there is room.
	var live := _live_of_kind(definition.id)
	while live.size() >= definition.max_concurrent:
		var oldest: Node3D = live.pop_front()
		oldest.evict()
		hazards_evicted += 1
	# Node cap: remove the oldest node outright (fading ones first).
	while _node_count() >= HARD_MAX_HAZARDS:
		var victim := _oldest_node(true)
		if victim == null:
			victim = _lowest_priority_live_node()
		if victim == null:
			victim = _oldest_node(false)
		if victim == null:
			break
		remove_child(victim)
		victim.queue_free()
		hazards_removed_at_node_cap += 1
	var hazard := PUDDLE_SCRIPT.new()
	_spawn_counter += 1
	hazard.configure(source, _spawn_counter)
	add_child(hazard)
	var ground_y := position_value.y
	if is_instance_valid(ground_reference) and ground_reference.is_inside_tree():
		ground_y = ground_reference.global_position.y
	hazard.global_position = Vector3(position_value.x, ground_y, position_value.z)
	hazards_created += 1
	return hazard


func advance(delta: float) -> void:
	# Called by Arena._process() only while PLAYING (see TIME).
	if not is_finite(delta) or delta <= 0.0:
		return
	var ambient_sound: StringName = &""
	var ambient_interval := 1.6
	for hazard in get_children():
		if hazard.is_queued_for_deletion():
			continue
		var event: StringName = hazard.advance(delta)
		if event == PUDDLE_SCRIPT.EVENT_ACTIVATED:
			activation_cues += 1
			GameAudio.play_sfx(hazard.definition.activation_sound)
		elif event == PUDDLE_SCRIPT.EVENT_DONE:
			remove_child(hazard)
			hazard.queue_free()
			hazards_expired += 1
			continue
		if ambient_sound == &"" and hazard.is_active() and _is_near_player(hazard):
			ambient_sound = hazard.definition.ambient_sound
			ambient_interval = hazard.definition.ambient_interval
	# ONE ambient cue for the whole field, at most once per interval.
	_ambient_cooldown = maxf(0.0, _ambient_cooldown - delta)
	if ambient_sound != &"" and _ambient_cooldown <= 0.0:
		ambient_cues += 1
		GameAudio.play_sfx(ambient_sound)
		_ambient_cooldown = ambient_interval


func find_touching(point: Vector3) -> Node3D:
	# The first ACTIVE hazard containing the point (the player's position).
	for hazard in get_children():
		if not hazard.is_queued_for_deletion() and hazard.can_infect() and hazard.contains_point(point):
			return hazard
	return null


func live_hazards() -> Array[Node3D]:
	# Hazards still in WARNING or ACTIVE (for tests and future HUD use).
	var result: Array[Node3D] = []
	for hazard in get_children():
		if not hazard.is_queued_for_deletion() and hazard.is_live():
			result.append(hazard)
	return result


func pending_count() -> int:
	return _pending.size()


func clear_all() -> void:
	# Removes every hazard and pending request for the current area swap.
	# Restart/Title free this field together with the whole arena.
	_pending.clear()
	for hazard in get_children():
		remove_child(hazard)
		hazard.queue_free()


func _live_of_kind(id: StringName) -> Array[Node3D]:
	# Live hazards of one id, oldest first (children are in creation order,
	# spawn_order breaks any tie explicitly).
	var result: Array[Node3D] = []
	for hazard in get_children():
		if not hazard.is_queued_for_deletion() and hazard.is_live() and hazard.definition.id == id:
			result.append(hazard)
	result.sort_custom(func(a: Node3D, b: Node3D) -> bool: return a.spawn_order < b.spawn_order)
	return result


func _node_count() -> int:
	var count := 0
	for hazard in get_children():
		if not hazard.is_queued_for_deletion():
			count += 1
	return count


func evict_kind(id: StringName) -> int:
	# Fade out every LIVE hazard of one id (and drop queued requests of it).
	# Returns how many were evicted. Safe to call at any time.
	var kept: Array[Dictionary] = []
	for entry in _pending:
		if (entry["definition"] as HazardDefinition).id != id:
			kept.append(entry)
	_pending = kept
	var count := 0
	for hazard in _live_of_kind(id):
		hazard.evict()
		hazards_evicted += 1
		count += 1
	return count


func _lowest_priority_live_node() -> Node3D:
	# Node-cap victim among LIVE hazards: lowest cap_priority, then oldest.
	var best: Node3D = null
	for hazard in get_children():
		if hazard.is_queued_for_deletion() or not hazard.is_live():
			continue
		if best == null:
			best = hazard
			continue
		var priority: int = hazard.definition.cap_priority
		var best_priority: int = best.definition.cap_priority
		if priority < best_priority or (priority == best_priority and hazard.spawn_order < best.spawn_order):
			best = hazard
	return best


func _oldest_node(fading_only: bool) -> Node3D:
	var best: Node3D = null
	for hazard in get_children():
		if hazard.is_queued_for_deletion() or (fading_only and hazard.is_live()):
			continue
		if best == null or hazard.spawn_order < best.spawn_order:
			best = hazard
	return best


func _is_near_player(hazard: Node3D) -> bool:
	if not is_instance_valid(ground_reference) or not ground_reference.is_inside_tree():
		return false
	return hazard.global_position.distance_squared_to(ground_reference.global_position) <= AMBIENT_RANGE * AMBIENT_RANGE
