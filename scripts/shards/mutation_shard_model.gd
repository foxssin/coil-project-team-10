class_name MutationShardModel
extends RefCounted

# ---------------------------------------------------------------------------
# MutationShardModel: the pure, run-owned LEDGER of collectible Mutation
# Shards (enemy-kill XP on the ground). No nodes, audio or visuals: the
# MutationShardController turns it into pixel shards, sounds and HUD refreshes
# and advances it only from Arena frames that may collect (PLAYING and the
# SECURED finale phase), so pause, choices, travel and results freeze it.
#
# RECORDS (one record = one visible shard)
#   {id, area, pos, home, xp, state, t, delay, from, drops}
#   GROUND   lies at `pos` (== `home`) in its area; indexed in a spatial bucket
#   ATTRACT  proximity pickup: flies from `from` into the player in
#            ATTRACT_SECONDS (eased), then is collected
#   SWEEP    bounded sweep (one-way area return, Timed finale): waits `delay`
#            (<= MAX_SWEEP_STAGGER), then flies into the player in
#            SWEEP_SECONDS and is collected
#   Flight completion is model time, never an animation: a missing, hidden or
#   distant visual can never stall a collection.
#
# EXACT ECONOMY (invariants checked by tests/regression/mutation_shards.gd)
#   dropped_total == pending_xp() + collected_total
#   collected_total == granted_total + owed
#   XP enters only through drop(); it leaves a record only by collection
#   (record erased FIRST, then added to `owed`), and `owed` reaches RunState
#   only through drain(), in chunks of at most RunState.MAX_XP_PER_GRANT and at
#   most `max_grants` chunks per call (bounded work, nothing lost or doubled).
#   There is no expiry: a living run never loses ground XP.
#
# MERGING AND BOUNDS (no unbounded growth, no full scans per drop)
#   A drop within MERGE_RADIUS of a GROUND record of the same area adds its XP
#   to that record (nearest wins; 3x3 bucket cells of CELL_SIZE). At
#   MAX_RECORDS_PER_AREA records the drop is AGGREGATED instead: into the
#   nearest GROUND record within AGGREGATE_CELLS (5x5 cells), else into the
#   area's oldest record (any state: it is collected with the extra XP). The
#   record count per area never exceeds the cap; total records are bounded by
#   cap x areas (areas are finite authored data: two shipped).
# ---------------------------------------------------------------------------

enum State { GROUND, ATTRACT, SWEEP }

# Horizontal pickup radius around the player's feet (metres). Conservative:
# about two body widths, so ordinary play never pulls distant XP across the
# screen (no magnet upgrade exists).
const PICKUP_RADIUS := 1.75
# A flying shard closer than this to the player is collected at once.
const COLLECT_RADIUS := 0.45
const ATTRACT_SECONDS := 0.28
const SWEEP_SECONDS := 0.9
const SWEEP_STAGGER := 0.012
const MAX_SWEEP_STAGGER := 0.5
# Upper bound of one model step; a long hitch never teleports the sweep.
const MAX_STEP := 0.25
# Drops closer than this merge into one record.
const MERGE_RADIUS := 1.2
# Spatial bucket edge; >= MERGE_RADIUS and >= PICKUP_RADIUS so 3x3 cells
# cover both searches.
const CELL_SIZE := 2.0
const AGGREGATE_CELLS := 2
const MAX_RECORDS_PER_AREA := 160
# Defensive input bound of one drop; enemy rewards are far below it.
const MAX_DROP_XP := 1 << 40
# Carried records (one-way return / finale from another area) land on rings
# around the anchor before they fly in.
const CARRY_RING_MIN := 2.6
const CARRY_RING_STEP := 0.6
const CARRY_RINGS := 4
const CARRY_MARGIN := 1.0
const GOLDEN_ANGLE := 2.399963
# Size/shape tiers (never colour alone): sliver, shard, cluster, mass.
const TIER_SHARD_XP := 4
const TIER_CLUSTER_XP := 15
const TIER_MASS_XP := 60
const TIER_COUNT := 4

var owed: int = 0
# Finale: every record (and every later same-frame drop) sweeps.
var sweep_all := false
var closed := false

# Statistics (validation and the debug inspector; never read by gameplay).
var dropped_total: int = 0
var collected_total: int = 0
var granted_total: int = 0
var drops: int = 0
var merges: int = 0
var aggregations: int = 0
var collections: int = 0
var refused_drops: int = 0
var carried: int = 0
var max_records_seen: int = 0

var _next_id: int = 1
var _records: Dictionary = {}
# area -> Array[int] of record ids in creation order.
var _order: Dictionary = {}
# area -> {Vector2i cell -> Array[int] GROUND record ids}.
var _buckets: Dictionary = {}
var _moving: Array[int] = []
var _pending_xp: int = 0


# ------------------------------------------------------------------ queries --

static func tier_of(xp: int) -> int:
	if xp >= TIER_MASS_XP:
		return 3
	if xp >= TIER_CLUSTER_XP:
		return 2
	if xp >= TIER_SHARD_XP:
		return 1
	return 0


func live_count() -> int:
	return _records.size()


func area_count(area: StringName) -> int:
	return (_order.get(area, []) as Array).size()


func area_ids(area: StringName) -> Array:
	# Creation order; read-only use (the controller draws from it).
	return _order.get(area, []) as Array


func get_record(id: int) -> Dictionary:
	return _records.get(id, {}) as Dictionary


func records() -> Array:
	return _records.values()


func pending_xp() -> int:
	return _pending_xp


func area_xp(area: StringName) -> int:
	var total := 0
	for id: int in area_ids(area):
		total += int((_records[id] as Dictionary).xp)
	return total


func moving_count() -> int:
	return _moving.size()


func is_settled() -> bool:
	return _records.is_empty() and owed <= 0


func is_conserved() -> bool:
	return dropped_total == _pending_xp + collected_total and collected_total == granted_total + owed


# -------------------------------------------------------------------- drops --

func drop(area: StringName, point: Vector3, xp: int) -> int:
	# One genuine kill reward (or a test drop). Returns the record id holding
	# the XP, 0 when nothing was recorded (no XP, closed ledger, bad point).
	if closed or xp <= 0 or not point.is_finite():
		if xp > 0:
			refused_drops += 1
		return 0
	xp = mini(xp, MAX_DROP_XP)
	drops += 1
	dropped_total += xp
	_pending_xp += xp
	var target := _nearest_ground(area, point, MERGE_RADIUS, 1)
	if target > 0:
		_add_xp(target, xp)
		merges += 1
		return target
	if area_count(area) >= MAX_RECORDS_PER_AREA:
		target = _nearest_ground(area, point, CELL_SIZE * float(AGGREGATE_CELLS) + CELL_SIZE, AGGREGATE_CELLS)
		if target <= 0:
			target = int(area_ids(area)[0])
		_add_xp(target, xp)
		aggregations += 1
		return target
	var id := _next_id
	_next_id += 1
	var record := {"id": id, "area": area, "pos": point, "home": point, "xp": xp, "state": State.GROUND,
		"t": 0.0, "delay": 0.0, "from": point, "drops": 1}
	_records[id] = record
	if not _order.has(area):
		_order[area] = []
	(_order[area] as Array).append(id)
	max_records_seen = maxi(max_records_seen, _records.size())
	if sweep_all:
		_start_flight(record, State.SWEEP, 0.0)
	else:
		_bucket_add(record)
	return id


# ---------------------------------------------------------------- advancing --

func advance(delta: float, player_pos: Vector3, area: StringName) -> Dictionary:
	# One collecting frame in `area`: proximity activation (3x3 cells around
	# the player), then every flying record of this area moves (eased) and
	# is collected on arrival. Returns {"xp", "count", "tier"} collected now.
	var result := {"xp": 0, "count": 0, "tier": -1}
	if closed or not is_finite(delta) or delta < 0.0 or not player_pos.is_finite():
		return result
	var step := minf(delta, MAX_STEP)
	_activate_near(area, player_pos)
	if _moving.is_empty():
		return result
	var still: Array[int] = []
	for id: int in _moving:
		if not _records.has(id):
			continue
		var record: Dictionary = _records[id]
		if StringName(record.area) != area:
			still.append(id)
			continue
		record.t = float(record.t) + step
		var duration := ATTRACT_SECONDS if int(record.state) == State.ATTRACT else SWEEP_SECONDS
		var progress := clampf((float(record.t) - float(record.delay)) / duration, 0.0, 1.0)
		var eased := progress * progress
		var from: Vector3 = record.from
		var point := from.lerp(player_pos, eased)
		point.y = from.y + (player_pos.y - from.y) * eased + 0.6 * sin(progress * PI)
		record.pos = point
		var flat := Vector2(point.x - player_pos.x, point.z - player_pos.z).length()
		if progress >= 1.0 or (progress > 0.0 and flat <= COLLECT_RADIUS):
			var tier := tier_of(int(record.xp))
			var gained := _collect(id)
			result.xp = int(result.xp) + gained
			result.count = int(result.count) + 1
			result.tier = maxi(int(result.tier), tier)
		else:
			still.append(id)
	_moving = still
	return result


func drain(state: RunState, max_grants: int) -> Dictionary:
	# Pays `owed` into RunState through its ONLY XP API, in chunks of at most
	# RunState.MAX_XP_PER_GRANT, at most `max_grants` chunks. The amount that
	# actually arrived (total_xp delta) is what leaves `owed`, so an expired
	# run (add_xp refuses) keeps it owed instead of losing or faking it.
	var result := {"granted": 0, "levels": 0}
	if state == null or owed <= 0:
		return result
	for index in range(maxi(0, max_grants)):
		if owed <= 0 or state.expired:
			break
		var chunk := mini(owed, RunState.MAX_XP_PER_GRANT)
		var before := state.total_xp
		var levels := state.add_xp(chunk)
		var added := state.total_xp - before
		if added <= 0:
			break
		owed -= added
		granted_total += added
		result.granted = int(result.granted) + added
		result.levels = int(result.levels) + levels
	return result


# -------------------------------------------------------- sweeps and travel --

func begin_sweep_all(area: StringName, anchor: Vector3, bounds: Rect2 = Rect2()) -> int:
	# Timed finale: every record of every area sweeps into the player (records
	# of another area are carried next to the anchor first) and later drops
	# sweep at once. Returns the number of records now sweeping.
	sweep_all = true
	var started := 0
	for other: StringName in _order.keys():
		if other != area:
			started += carry_area(other, area, anchor, bounds)
	return started + sweep_area(area)


func sweep_area(area: StringName) -> int:
	# Every GROUND/ATTRACT record of `area` starts a staggered sweep.
	var started := 0
	for id: int in area_ids(area):
		var record: Dictionary = _records[id]
		if int(record.state) == State.SWEEP:
			continue
		if int(record.state) == State.GROUND:
			_bucket_remove(record)
		else:
			_moving.erase(id)
		_start_flight(record, State.SWEEP, minf(float(started) * SWEEP_STAGGER, MAX_SWEEP_STAGGER))
		started += 1
	return started


func carry_area(from_area: StringName, to_area: StringName, anchor: Vector3, bounds: Rect2 = Rect2()) -> int:
	# A genuinely completed travel left `from_area` for good: its records (with
	# their exact XP) are re-tagged to `to_area`, placed on rings around the
	# anchor (inside the bounds) and swept into the player. Merging never
	# happens here, so the destination may temporarily exceed its soft cap by
	# the carried records (bounded by the source cap).
	if from_area == to_area or not _order.has(from_area):
		return 0
	var ids: Array = (_order[from_area] as Array).duplicate()
	_order.erase(from_area)
	_buckets.erase(from_area)
	if not _order.has(to_area):
		_order[to_area] = []
	var index := 0
	for id: int in ids:
		var record: Dictionary = _records[id]
		_moving.erase(id)
		var angle := GOLDEN_ANGLE * float(index)
		var radius := CARRY_RING_MIN + CARRY_RING_STEP * float(index % CARRY_RINGS)
		var point := anchor + Vector3(cos(angle) * radius, 0.0, sin(angle) * radius)
		point = AreaBounds.clamp_point(bounds, point, CARRY_MARGIN)
		point.y = anchor.y
		record.area = to_area
		record.pos = point
		record.home = point
		(_order[to_area] as Array).append(id)
		_start_flight(record, State.SWEEP, minf(float(index) * SWEEP_STAGGER, MAX_SWEEP_STAGGER))
		index += 1
	carried += index
	return index


func settle_area_change(current: StringName) -> int:
	# Travel left an area mid-pickup: ATTRACT records outside `current` drop
	# back to their ground point (no XP moves). SWEEP records stay frozen.
	var reverted := 0
	var still: Array[int] = []
	for id: int in _moving:
		var record: Dictionary = _records.get(id, {})
		if record.is_empty():
			continue
		if StringName(record.area) != current and int(record.state) == State.ATTRACT:
			record.state = State.GROUND
			record.pos = record.home
			record.t = 0.0
			_bucket_add(record)
			reverted += 1
		else:
			still.append(id)
	_moving = still
	return reverted


func collect_all() -> int:
	# Explicit finale skip: every record's XP moves to `owed` at once (the
	# visual sweep is skipped; the drain stays bounded per frame).
	var total := 0
	for id: int in _records.keys():
		total += _collect(id)
	_moving.clear()
	return total


func close() -> void:
	# RESULT: no further drop, collection or grant.
	closed = true


func snapshot() -> Dictionary:
	var by_area := {}
	for area: StringName in _order.keys():
		by_area[area] = {"records": area_count(area), "xp": area_xp(area)}
	return {"records": _records.size(), "pending_xp": _pending_xp, "owed": owed, "dropped": dropped_total,
		"collected": collected_total, "granted": granted_total, "drops": drops, "merges": merges,
		"aggregations": aggregations, "collections": collections, "moving": _moving.size(),
		"refused": refused_drops, "carried": carried, "sweep_all": sweep_all, "closed": closed,
		"max_records_seen": max_records_seen, "areas": by_area, "conserved": is_conserved()}


# ----------------------------------------------------------------- internal --

func _collect(id: int) -> int:
	# The ONE exit of a record: erased first, so a repeated or reentrant call
	# finds nothing and collects nothing.
	if not _records.has(id):
		return 0
	var record: Dictionary = _records[id]
	_records.erase(id)
	if int(record.state) == State.GROUND:
		_bucket_remove(record)
	var area := StringName(record.area)
	if _order.has(area):
		(_order[area] as Array).erase(id)
		if (_order[area] as Array).is_empty():
			_order.erase(area)
	var xp := int(record.xp)
	_pending_xp -= xp
	collected_total += xp
	owed += xp
	collections += 1
	return xp


func _add_xp(id: int, xp: int) -> void:
	var record: Dictionary = _records[id]
	record.xp = int(record.xp) + xp
	record.drops = int(record.drops) + 1


func _start_flight(record: Dictionary, state: State, delay: float) -> void:
	record.state = state
	record.t = 0.0
	record.delay = delay
	record.from = record.pos
	var id := int(record.id)
	if not _moving.has(id):
		_moving.append(id)


func _activate_near(area: StringName, player_pos: Vector3) -> void:
	var cells: Dictionary = _buckets.get(area, {})
	if cells.is_empty():
		return
	var center := _cell_of(player_pos)
	var radius_sq := PICKUP_RADIUS * PICKUP_RADIUS
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			var key := Vector2i(center.x + dx, center.y + dz)
			if not cells.has(key):
				continue
			for id: int in (cells[key] as Array).duplicate():
				var record: Dictionary = _records[id]
				var point: Vector3 = record.pos
				var flat := Vector2(point.x - player_pos.x, point.z - player_pos.z).length_squared()
				if flat <= radius_sq:
					_bucket_remove(record)
					_start_flight(record, State.ATTRACT, 0.0)


func _nearest_ground(area: StringName, point: Vector3, radius: float, reach: int) -> int:
	var cells: Dictionary = _buckets.get(area, {})
	if cells.is_empty():
		return 0
	var center := _cell_of(point)
	var best := 0
	var best_sq := radius * radius
	for dx in range(-reach, reach + 1):
		for dz in range(-reach, reach + 1):
			var key := Vector2i(center.x + dx, center.y + dz)
			if not cells.has(key):
				continue
			for id: int in cells[key]:
				var other: Vector3 = (_records[id] as Dictionary).pos
				var flat := Vector2(other.x - point.x, other.z - point.z).length_squared()
				if flat <= best_sq and (best == 0 or flat < best_sq or id < best):
					best = id
					best_sq = flat
	return best


func _bucket_add(record: Dictionary) -> void:
	var area := StringName(record.area)
	if not _buckets.has(area):
		_buckets[area] = {}
	var cells: Dictionary = _buckets[area]
	var key := _cell_of(record.pos)
	if not cells.has(key):
		cells[key] = []
	(cells[key] as Array).append(int(record.id))


func _bucket_remove(record: Dictionary) -> void:
	var area := StringName(record.area)
	var cells: Dictionary = _buckets.get(area, {})
	var key := _cell_of(record.pos)
	if not cells.has(key):
		return
	var list: Array = cells[key]
	list.erase(int(record.id))
	if list.is_empty():
		cells.erase(key)


static func _cell_of(point: Vector3) -> Vector2i:
	return Vector2i(floori(point.x / CELL_SIZE), floori(point.z / CELL_SIZE))
