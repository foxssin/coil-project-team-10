extends RefCounted

# ---------------------------------------------------------------------------
# BleedSpread: the bounded, run-owned queue of Bleeding Edge death spreads.
#
# OWNERSHIP
# One instance per CombatController (one per Arena). Restart frees it with
# the scene; area travel calls clear() (clear_transient_actors). It holds only
# plain data (positions, instance IDs, schedules), never node references, so
# a dead or despawned source can never be kept alive by it.
#
# FLOW
#   1. A genuine, accepted kill (CombatController.on_kill_accepted, exactly
#      once per enemy) whose death kind may spread (direct or PRIMARY bleed,
#      see DamageSource) and which still had remaining PRIMARY bleed calls
#      enqueue() with that enemy's residue: an exact per-tick schedule, the
#      seconds until its next tick, the recipient allowance (1/2/3 by
#      Bleeding Edge rank, snapshotted on the stacks) and the radius.
#      No scan happens inside the death callback.
#   2. advance() runs once per PLAYING physics step (Arena physics order).
#      It processes at most MAX_SOURCES_PER_STEP requests in FIFO order and
#      performs at most MAX_TRANSFERS_PER_STEP transfers. Each processed
#      request does ONE bounded scan of the enemy root (<= 240 live actors)
#      and keeps the k nearest eligible living enemies within the radius
#      (k = the allowance): alive, damageable now (untargetable phases are
#      never chosen) and with a free inherited slot; never the source.
#   3. CONSERVATION: the remaining schedule is SPLIT, never copied. Each of
#      the k recipients receives schedule[i] / k for every remaining tick i,
#      with the same tick timer, so the total damage, the tick count and the
#      tick times equal what the source still owed. Nothing is rounded up,
#      no tick is added, nothing is compressed into a burst. Inherited bleed
#      is proc-free and never spreads again (DamageSource.INHERITED_BLEED).
#
# ACTIVE-TIME AGING (queue delay never extends the duration)
# A request that waits keeps aging by the ACTIVE physics time of every step
# it is not processed in (advance() only runs while PLAYING, so pauses,
# modals and travel freeze it). On processing, ticks whose time has already
# passed are dropped (they belong to the past; dealing them late would be a
# burst) and the timer is shifted, so the remaining ticks land exactly when
# they would have landed on the living source. A request whose ticks all
# passed EXPIRES. In practice a request is processed in the very next step.
#
# DETERMINISTIC LIMITS
#   MAX_PENDING (32) requests; a request arriving at a full queue is REJECTED
#   (counted in overflowed); the queued ones are never replaced.
#   Recipients are chosen by distance; ties keep enemy-root order.
#   A request without any eligible recipient is dropped (no_target).
# Diagnostics are plain counters for validation; gameplay never reads them.
#
# FEEDBACK
# Every transfer flashes the recipient's OWN private material (dark red) and
# draws one short red streak from the source position: one MeshInstance3D
# with a shared immutable mesh/material, parented to the effect root (freed
# by travel clean-up), at most MAX_LIVE_STREAKS alive. No physics body, no
# area, no per-transfer material.
# ---------------------------------------------------------------------------

const MAX_PENDING := 32
const MAX_SOURCES_PER_STEP := 2
const MAX_TRANSFERS_PER_STEP := 6
const MAX_TARGETS := 3
const MAX_VERTICAL_GAP := 1.5
const TICK_INTERVAL := 0.5
const MAX_LIVE_STREAKS := 12
const STREAK_SECONDS := 0.16
const STREAK_COLOR := Color(0.85, 0.05, 0.05)

static var _streak_mesh: BoxMesh

# FIFO of {"position": Vector3, "source_id": int, "schedule":
# PackedFloat64Array, "timer": float, "spread": int, "radius": float,
# "age": float}.
var _pending: Array[Dictionary] = []
# Untyped on purpose: entries may already be freed when pruned.
var _streaks: Array = []

# Diagnostics.
var requested: int = 0
var overflowed: int = 0
var processed: int = 0
var expired: int = 0
var no_target: int = 0
var transfers: int = 0
var cleared: int = 0
var damage_queued: float = 0.0
var damage_transferred: float = 0.0
var damage_aged_out: float = 0.0
var max_pending_seen: int = 0
var scans: int = 0
var candidates_checked: int = 0


func pending_count() -> int:
	return _pending.size()


func enqueue(position: Vector3, source_id: int, residue: Dictionary) -> bool:
	var schedule: PackedFloat64Array = residue.get("schedule", PackedFloat64Array())
	var spread := clampi(int(residue.get("spread", 0)), 0, MAX_TARGETS)
	if schedule.is_empty() or spread <= 0:
		return false
	requested += 1
	if _pending.size() >= MAX_PENDING:
		overflowed += 1
		return false
	var total := 0.0
	for value in schedule:
		total += value
	damage_queued += total
	_pending.append({"position": position, "source_id": source_id, "schedule": schedule,
		"timer": clampf(float(residue.get("timer", TICK_INTERVAL)), 0.0, TICK_INTERVAL),
		"spread": spread, "radius": maxf(0.5, float(residue.get("radius", 3.0))), "age": 0.0})
	max_pending_seen = maxi(max_pending_seen, _pending.size())
	return true


func clear() -> void:
	# Travel/teardown: cancel everything still waiting (deterministic, no
	# transfer, no damage). Streak nodes live under the effect root, which the
	# same clean-up frees.
	cleared += _pending.size()
	_pending.clear()
	_streaks.clear()


func advance(delta: float, enemy_root: Node, effect_root: Node) -> void:
	_prune_streaks()
	var sources := 0
	var transfers_left := MAX_TRANSFERS_PER_STEP
	while not _pending.is_empty() and sources < MAX_SOURCES_PER_STEP and transfers_left > 0:
		var request: Dictionary = _pending.pop_front()
		sources += 1
		processed += 1
		transfers_left -= _process(request, enemy_root, effect_root, transfers_left)
	# Everything still waiting ages by this step's ACTIVE time.
	for request in _pending:
		request["age"] = float(request["age"]) + maxf(delta, 0.0)


static func age_schedule(schedule: PackedFloat64Array, timer: float, age: float) -> Dictionary:
	# Drops the ticks whose time (timer + i * interval) is <= age and shifts
	# the timer. Returns {"schedule", "timer", "dropped"} (dropped = damage).
	if age <= 0.0:
		return {"schedule": schedule, "timer": timer, "dropped": 0.0}
	var passed := 0
	if age >= timer:
		passed = 1 + floori((age - timer) / TICK_INTERVAL + 0.000001)
	passed = mini(passed, schedule.size())
	var dropped := 0.0
	for index in range(passed):
		dropped += schedule[index]
	var next_timer := timer + float(passed) * TICK_INTERVAL - age
	if next_timer <= 0.0:
		next_timer = TICK_INTERVAL
	return {"schedule": schedule.slice(passed), "timer": next_timer, "dropped": dropped}


func _process(request: Dictionary, enemy_root: Node, effect_root: Node, transfers_left: int) -> int:
	var aged := age_schedule(request["schedule"], float(request["timer"]), float(request["age"]))
	damage_aged_out += float(aged["dropped"])
	var schedule: PackedFloat64Array = aged["schedule"]
	if schedule.is_empty():
		expired += 1
		return 0
	var wanted := mini(mini(int(request["spread"]), MAX_TARGETS), transfers_left)
	var recipients := _choose(request, enemy_root, wanted)
	if recipients.is_empty():
		no_target += 1
		return 0
	var share := 1.0 / float(recipients.size())
	var part := PackedFloat64Array()
	part.resize(schedule.size())
	for index in range(schedule.size()):
		part[index] = schedule[index] * share
	var part_total := 0.0
	for value in part:
		part_total += value
	var done := 0
	for recipient in recipients:
		if bool(recipient.call("receive_inherited_bleed", part, float(aged["timer"]))):
			done += 1
			transfers += 1
			damage_transferred += part_total
			recipient.call("flash_bleed_transfer")
			_streak(effect_root, request["position"], recipient.global_position)
	return done


func _choose(request: Dictionary, enemy_root: Node, wanted: int) -> Array[Node3D]:
	# ONE bounded pass over the live actors; keeps the `wanted` nearest.
	var chosen: Array[Node3D] = []
	var distances: Array[float] = []
	if enemy_root == null or wanted <= 0:
		return chosen
	scans += 1
	var origin: Vector3 = request["position"]
	var radius := float(request["radius"])
	var limit := radius * radius
	var source_id := int(request["source_id"])
	for node in enemy_root.get_children():
		var enemy := node as Node3D
		if enemy == null or enemy.get_instance_id() == source_id:
			continue
		candidates_checked += 1
		if absf(enemy.global_position.y - origin.y) > MAX_VERTICAL_GAP:
			continue
		var distance := Vector2(enemy.global_position.x - origin.x, enemy.global_position.z - origin.z).length_squared()
		if distance > limit:
			continue
		if not enemy.has_method("can_receive_inherited_bleed") or not bool(enemy.call("can_receive_inherited_bleed")):
			continue
		var slot := chosen.size()
		while slot > 0 and distances[slot - 1] > distance:
			slot -= 1
		if slot >= wanted:
			continue
		chosen.insert(slot, enemy)
		distances.insert(slot, distance)
		if chosen.size() > wanted:
			chosen.resize(wanted)
			distances.resize(wanted)
	return chosen


func _streak(effect_root: Node, from: Vector3, to: Vector3) -> void:
	if effect_root == null or not effect_root.is_inside_tree() or _streaks.size() >= MAX_LIVE_STREAKS:
		return
	var offset := to - from
	offset.y = 0.0
	var length := offset.length()
	if length < 0.05:
		return
	var streak := MeshInstance3D.new()
	streak.name = "BleedTransfer"
	streak.mesh = _shared_streak_mesh()
	streak.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	effect_root.add_child(streak)
	var middle := (from + to) * 0.5
	middle.y = from.y + 0.9
	streak.global_position = middle
	streak.basis = Basis.looking_at(offset / length, Vector3.UP)
	streak.scale = Vector3(1.0, 1.0, length)
	_streaks.append(streak)
	# Node-bound: pauses with the tree, dies with the effect root.
	var tween := streak.create_tween()
	tween.tween_interval(STREAK_SECONDS)
	tween.tween_callback(streak.queue_free)


func _prune_streaks() -> void:
	for index in range(_streaks.size() - 1, -1, -1):
		var entry: Variant = _streaks[index]
		if not is_instance_valid(entry) or (entry as Node).is_queued_for_deletion():
			_streaks.remove_at(index)


static func _shared_streak_mesh() -> BoxMesh:
	if _streak_mesh == null:
		_streak_mesh = BoxMesh.new()
		_streak_mesh.size = Vector3(0.09, 0.09, 1.0)
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.albedo_color = STREAK_COLOR
		_streak_mesh.material = material
	return _streak_mesh
