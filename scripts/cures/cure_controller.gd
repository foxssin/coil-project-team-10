class_name CureController
extends Node

# ---------------------------------------------------------------------------
# CureController: everything a run does with GROUND cures and infection
# recovery support. Created and wired by the Arena; one per run.
#
# OWNS
#   economy        CureEconomyModel: ordinary-drop gates and telemetry
#   loot_rng       cure-drop rolls (seeded from Arena.loot_seed)
#   rescue_pickup  the ONE rescue cure lying in the world (or null)
#   the urgent infection heartbeat and the cure locator target
# USES (not owned): RunState (cures/infection), the Pickups container, the
#   SpawnDirector (rescue carrier), the AreaController (area tags, safe
#   points) and the HUD (flashes).
#
# CURE DROPS
# A real kill (never distance cleanup or cap thinning) may drop a cure at the
# player's ground height, pulled towards the player to at most
# RunRules.cure_drop_max_distance. At most RunRules.max_cure_pickups lie
# around at once; each expires after its lifetime, which only advances while
# PLAYING. An ORDINARY kill first asks CureEconomyModel whether it may roll at
# all; boss, rescue, insight and challenge cures bypass those gates and, at
# the global cap, replace an older ordinary pickup (never the current rescue).
# REWARD CHESTS: boss, insight and challenge Cures are no longer dropped at
# the defeat/clear; their reward chest pays them through grant_reward_cure()
# (the same collect policy; only a full pouch leaves a ground pickup).
#
# RESCUE CARRIER
# An infected player who carries no cure gets ONE rescue per infection
# episode (RunState.needs_rescue / mark_rescue_granted). The SpawnDirector
# spawns, replaces and releases the marked Tank; this controller decides WHEN
# and owns the rescue cure pickup. A rescue cure still lying on the ground
# counts as this episode's rescue, so there is never more than one.
#
# SIGNALS
#   infection_cleared  a ground pickup healed the infection; the Arena then
#                      releases recovery helpers and may open the mutation
#   changed            presentation data changed (the Arena refreshes the HUD)
# ---------------------------------------------------------------------------

signal infection_cleared
signal changed

const CURE_PICKUP := preload("res://scripts/cures/cure_pickup.gd")
# Area travel: the carried rescue cure lands this far from the arrival point.
const RESCUE_CARRY_DISTANCE := 3.0

var flow: RunFlow
var run_state: RunState
var player: Node3D
var pickups: Node3D
var director: SpawnDirector
var areas: AreaController
var hud: Control
var economy: CureEconomyModel
var loot_rng := RandomNumberGenerator.new()
var rescue_pickup: Node3D = null

# Seconds of active play until the next urgent infection warning beat.
var _warning_cooldown: float = 0.0

# Diagnostics (validation and the debug inspector; never read by gameplay).
var cure_drops: int = 0
var cure_drops_skipped: int = 0
var cure_pickups_expired: int = 0
var warning_beats: int = 0
var rescue_pickups_carried: int = 0


func setup(run_flow: RunFlow, state: RunState, actor: Node3D, pickup_root: Node3D,
		spawn_director: SpawnDirector, area_controller: AreaController, run_hud: Control,
		economy_rules: CureEconomyRules, seed_value: int) -> void:
	flow = run_flow
	run_state = state
	player = actor
	pickups = pickup_root
	director = spawn_director
	areas = area_controller
	hud = run_hud
	economy = CureEconomyModel.new(economy_rules)
	if seed_value != 0:
		loot_rng.seed = seed_value
	else:
		loot_rng.randomize()


# ------------------------------------------------------------ per frame --

func collect_touching() -> void:
	# Physics step, PLAYING only, FIRST (before oasis channel and contacts).
	# Polled overlap (see cure_pickup.gd). Each pickup can be taken exactly
	# once: consume() flags it before freeing. A full inventory leaves it.
	for pickup in pickups.get_children():
		if not pickup.is_touching(player):
			continue
		var result := run_state.collect_cure()
		if result != RunState.PICKUP_HEALED and result != RunState.PICKUP_STORED:
			# FULL (or the run already ended): every other pickup would get the
			# same answer, so stop here and leave them on the ground.
			return
		if pickup == rescue_pickup:
			rescue_pickup = null
		pickup.consume()
		economy.record_pickup(pickup.source, result == RunState.PICKUP_HEALED)
		if result == RunState.PICKUP_HEALED:
			GameAudio.play_sfx(&"cure_heal")
			hud.flash(&"cure")
			infection_cleared.emit()
		else:
			GameAudio.play_sfx(&"cure_pickup")
		changed.emit()
		if not flow.is_playing():
			return


func advance(delta: float) -> void:
	# _process, PLAYING only: pickup lifetimes, then the ordinary-drop cooldown.
	for pickup in pickups.get_children():
		if pickup.consumed:
			continue
		if pickup.advance(delta):
			if pickup == rescue_pickup:
				rescue_pickup = null
			pickup.consume()
			cure_pickups_expired += 1
			economy.record_expired(pickup.source)
	economy.advance(delta)


func update_rescue() -> void:
	# One rescue per infection episode, at most one marked carrier alive.
	# Retries next frame if no spawn point exists.
	if not run_state.needs_rescue():
		return
	if director.provide_rescue(has_rescue_pickup()):
		run_state.mark_rescue_granted()


func update_infection_warning(delta: float) -> void:
	# Heartbeat below urgent_warning_seconds: one beat per
	# urgent_warning_interval, faster below critical_warning_seconds. Counts
	# ACTIVE play only (called while PLAYING).
	var level := run_state.get_warning_level()
	if level == 0:
		_warning_cooldown = 0.0
		return
	# Crossing into the critical phase shortens an already-running cooldown,
	# never restarts or extends it.
	var interval := run_state.rules.critical_warning_interval if level >= 2 else run_state.rules.urgent_warning_interval
	_warning_cooldown = minf(_warning_cooldown, interval)
	_warning_cooldown -= delta
	if _warning_cooldown > 0.0:
		return
	warning_beats += 1
	GameAudio.play_sfx(&"infection_warning")
	_warning_cooldown = interval


func on_infection_started() -> void:
	# A NEW infection starts its heartbeat cadence from zero.
	_warning_cooldown = 0.0


func on_infection_cleared() -> void:
	# The player is no longer infected (pickup, carried cure in the oasis,
	# debug heal): the carrier loses its marker/guaranteed cure, and the
	# heartbeat resets. Safe to call repeatedly.
	director.release_rescue_carrier()
	_warning_cooldown = 0.0


# ------------------------------------------------------------- spawning --

func live_pickups() -> Array[Node]:
	var result: Array[Node] = []
	for pickup in pickups.get_children():
		if not pickup.consumed:
			result.append(pickup)
	return result


func has_rescue_pickup() -> bool:
	return is_instance_valid(rescue_pickup) and not rescue_pickup.consumed


func has_marked_carrier() -> bool:
	return director.has_marked_carrier()


func spawn_cure(origin: Vector3, rescue: bool, guaranteed: bool = false, source: StringName = &"") -> Node3D:
	# Creates one cure pickup near `origin`. Ordinary drops are skipped at the
	# pickup cap; a rescue cure is guaranteed and makes room by removing the
	# oldest ORDINARY pickup instead (only with no ordinary pickup left does it
	# replace an older rescue cure). A guaranteed reward (boss, insight,
	# challenge) uses the same replacement but stays an ordinary pickup. An
	# empty `source` is derived: rescue -> "rescue", guaranteed -> "boss",
	# otherwise "normal". This low-level helper only enforces the GLOBAL cap;
	# the ordinary-drop gates are decided before it in _try_normal_drop().
	# A rescue pickup created here becomes THE rescue pickup.
	if source == &"":
		if rescue:
			source = CureEconomyModel.SOURCE_RESCUE
		elif guaranteed:
			source = CureEconomyModel.SOURCE_BOSS
		else:
			source = CureEconomyModel.SOURCE_NORMAL
	var live := live_pickups()
	var cap := run_state.rules.max_cure_pickups
	if live.size() >= cap:
		if not rescue and not guaranteed:
			cure_drops_skipped += 1
			return null
		# Children are in creation order, so the front is the oldest.
		var count := live.size()
		for pass_index in range(2):
			for old in live:
				if count < cap:
					break
				if old.consumed or (pass_index == 0 and old == rescue_pickup):
					continue
				if old == rescue_pickup:
					rescue_pickup = null
				old.consume()
				economy.record_replaced(old.source)
				count -= 1
	var lifetime := run_state.rules.rescue_cure_lifetime if rescue else run_state.rules.cure_pickup_lifetime
	var pickup := CURE_PICKUP.new()
	pickup.configure(lifetime, rescue, source)
	# Every pickup belongs to the area it dropped in (cure_pickup.gd AREA
	# PRESENCE); the global caps above count all areas.
	pickup.area_id = areas.get_current_id()
	pickups.add_child(pickup)
	pickup.global_position = _drop_position(origin)
	cure_drops += 1
	economy.record_spawn(source)
	if rescue:
		rescue_pickup = pickup
	return pickup


func on_enemy_killed(enemy: Node3D, origin: Vector3, drop_chance: float, carrier: bool,
		boss_kill: bool, optional_kill: bool) -> int:
	# One kill from the Arena's kill pipeline, after its XP was dropped as a
	# Mutation Shard (collected later; cure drops stay on the kill).
	# Returns the number of boss reward Cures EARNED by this kill (0 or 1).
	# REWARD CHESTS: the scheduled boss's guaranteed Cure is no longer dropped
	# on the ground here; the Arena puts it into the boss's reward chest
	# (scripts/rewards/reward_chest_controller.gd), paid on opening.
	if carrier:
		# The rescue carrier's cure is guaranteed and does not roll loot_rng.
		director.forget_carrier(enemy)
		spawn_cure(origin, true)
	elif optional_kill:
		# No loot roll at all: the optional boss pays its ledger reward only.
		pass
	elif boss_kill:
		# The boss reward is EXEMPT from the economy gates. A chance below 1.0
		# in some future boss data still rolls loot_rng (same draw as before).
		if drop_chance > 0.0 and (drop_chance >= 1.0 or loot_rng.randf() < drop_chance):
			return 1
	else:
		_try_normal_drop(origin, drop_chance)
	return 0


func grant_reward_cure(point: Vector3, source: StringName) -> StringName:
	# ONE Cure paid by an opened reward chest, through the existing RunState
	# policy (RunState.collect_cure):
	#   infected       -> PICKUP_HEALED: cured on the spot (normal immunity,
	#                     mutation recovery), infection_cleared is emitted
	#   room in pouch  -> PICKUP_STORED: carried
	#   pouch full     -> PICKUP_FULL: exactly like the former ground reward a
	#                     full pouch cannot take, the Cure is left as ONE
	#                     ordinary guaranteed ground pickup at `point` (normal
	#                     lifetime and global cap; no stash, no extra capacity)
	#   run over       -> PICKUP_ENDED: nothing
	# Telemetry counts the reward as spawned plus healed/stored, like a
	# collected ground pickup of the same source.
	var result := run_state.collect_cure()
	if result == RunState.PICKUP_HEALED or result == RunState.PICKUP_STORED:
		economy.record_spawn(source)
		economy.record_pickup(source, result == RunState.PICKUP_HEALED)
		if result == RunState.PICKUP_HEALED:
			GameAudio.play_sfx(&"cure_heal")
			hud.flash(&"cure")
			infection_cleared.emit()
		else:
			GameAudio.play_sfx(&"cure_pickup")
		changed.emit()
	elif result == RunState.PICKUP_FULL:
		spawn_cure(point, false, true, source)
		changed.emit()
	return result


func _try_normal_drop(origin: Vector3, chance: float) -> Node3D:
	# One ORDINARY kill. CureEconomyModel checks the gates in order (cooldown,
	# full pouch, 2 ordinary ground cures, global cap) BEFORE rolling loot_rng.
	var live := live_pickups()
	var normal_on_ground := 0
	for existing in live:
		if existing.source == CureEconomyModel.SOURCE_NORMAL:
			normal_on_ground += 1
	if not economy.try_normal_drop(chance, loot_rng, not run_state.can_collect_cure(),
			normal_on_ground, live.size(), run_state.rules.max_cure_pickups):
		return null
	var dropped := spawn_cure(origin, false, false, CureEconomyModel.SOURCE_NORMAL)
	if dropped == null:
		economy.record_spawn_failure()
	return dropped


func _drop_position(origin: Vector3) -> Vector3:
	# Ground level at the player's height, never farther than
	# cure_drop_max_distance from the player.
	var feet := player.global_position
	var offset := Vector3(origin.x - feet.x, 0.0, origin.z - feet.z)
	var limit := run_state.rules.cure_drop_max_distance
	if offset.length() > limit:
		offset = offset.normalized() * limit
	return Vector3(feet.x + offset.x, feet.y, feet.z + offset.z)


# ------------------------------------------------------------ area travel --

func set_area_presence(current_id: StringName) -> void:
	# Cures of another area keep ageing and counting towards the caps, but
	# cannot be seen, collected or pointed at.
	for pickup in pickups.get_children():
		if pickup.consumed:
			continue
		var tag: StringName = pickup.area_id
		pickup.set_area_presence(tag == &"" or tag == current_id)


func carry_rescue_pickup(arrival: Vector3) -> void:
	# The rescue cure travels WITH the player (same node, same remaining
	# lifetime, never duplicated), so an infected traveller is never stranded.
	if not has_rescue_pickup():
		return
	rescue_pickup.area_id = areas.get_current_id()
	rescue_pickup.global_position = areas.find_safe_point_near(arrival, RESCUE_CARRY_DISTANCE)
	rescue_pickup.set_area_presence(true)
	rescue_pickups_carried += 1


# ------------------------------------------------------------- locator --

func update_locator(camera: Camera3D) -> void:
	# While infected, point the HUD arrow at the rescue cure on the ground,
	# else at the marked carrier, else at the nearest visible ordinary cure.
	var target := _locator_target()
	# A removed carrier/pickup can still be a valid Object until deferred
	# deletion completes. Do not query transforms on a detached node.
	if not is_instance_valid(target) or not target.is_inside_tree() or not camera.is_inside_tree():
		hud.update_locator(false, Vector2.ZERO)
		return
	hud.update_locator(true, camera.unproject_position(target.global_position + Vector3.UP))


func _locator_target() -> Node3D:
	if not run_state.is_infected():
		return null
	if has_rescue_pickup():
		return rescue_pickup
	if has_marked_carrier():
		return director.get_marked_carrier()
	var nearest: Node3D = null
	var best := INF
	for pickup in live_pickups():
		if not pickup.present:
			continue
		var distance: float = (pickup.global_position - player.global_position).length_squared()
		if distance < best:
			best = distance
			nearest = pickup
	return nearest


func snapshot() -> Dictionary:
	return {"drops": cure_drops, "skipped": cure_drops_skipped, "expired": cure_pickups_expired,
		"warning_beats": warning_beats, "rescue_carried": rescue_pickups_carried,
		"rescue_pickup": has_rescue_pickup()}
