extends Node3D

# ---------------------------------------------------------------------------
# BossDirector: the ONE owner of boss events.
#
# WHO DOES WHAT
#   BossSchedule (pure model)  WHEN an event starts; Survival requirement.
#   BossDirector (this node)   the arrival warning (banner data, ground
#                              marker, HUD arrow target, warning cue), the
#                              boss spawn through the SpawnDirector, the
#                              relocation warnings, add pressure, boss music
#                              hand-overs and cleanup.
#   Boss node (dune_abomination.gd)  movement, telegraphs and attacks.
#   Arena                      run flow, kills/XP, the victory decision, the
#                              contact judge; it calls this node at fixed
#                              points (see ARENA CONTRACT).
#
# LIFECYCLE OF ONE EVENT (phases; all time is ACTIVE play time)
#   IDLE     nothing happening; each PLAYING frame asks schedule.is_due().
#   WARNING  arrival_warning_seconds (3 s): a FIXED emergence point was chosen
#            arrival_distance (12 m) from the player when the warning began;
#            a pulsing ground marker and a beam stand there, the HUD shows a
#            banner with a countdown and an edge arrow while it is off-screen,
#            and boss_warning plays once. Ordinary adds are already reduced.
#   (spawn)  at the end of the warning the point is pushed out to at least
#            min_emerge_distance (9 m) from where the player now stands, a
#            slot is made if the arena is full, and the boss is instanced
#            through SpawnDirector.spawn_definition() (never elite, never from
#            a map stage, stage-scaled health/XP). It starts in EMERGE
#            (harmless), so it can neither appear on nor strike the player
#            instantly. Should the spawn fail (no room, an old boss still
#            collapsing) the warning simply retries next frame.
#   ACTIVE   the boss lives; boss music replaces the map loop. A relocation
#            (the boss burrowed because the player ran far away) re-enters
#            WARNING with relocate_warning_seconds and a new fixed point,
#            then calls boss.emerge_at() instead of spawning a second boss.
#   (end)    Arena reports the kill (on_boss_defeated); the schedule plans
#            the next slot; the map music returns on the next PLAYING frame
#            unless the run has ended by then.
#
# ARENA CONTRACT
#   _ready()                configure(...)
#   _process() while PLAYING advance(delta, elapsed)  BEFORE the SpawnDirector
#   boss killed             on_boss_defeated(enemy, elapsed)  (from the single
#                           defeated signal path, before the victory check)
#   result screen           shutdown()
# Pause, the upgrade modal and the result screen never call advance(), so the
# warning countdown, the schedule, relocations and music hand-overs freeze;
# the boss's own timers freeze because physics stops. shutdown() cancels a
# pending music hand-over so nothing can restart music behind a result.
# Restart/Title free this node with the arena scene.
#
# LIMITS
#   - at most one event at a time (schedule) and at most one live boss: a
#     spawn is refused while any node of group "bosses" is still alive;
#   - the boss counts towards max_enemies; it is never removed by distance
#     cleanup, the rescue carrier or cap replacement (SpawnDirector);
#   - one marker node, reused for every warning; no per-frame allocations;
#   - music_history and spawn diagnostics are capped.
#
# AREAS (area travel)
# This node survives area travel with its schedule, stage, RNG and pending
# state untouched. Travel is impossible while an event is active (warning,
# fight or relocation), so a boss is never despawned by a transfer. The
# arena calls set_area_context(music_cue, bounds) after every swap:
#   - the cached map cue becomes the AREA cue, so a pending boss-death music
#     restore can only ever request the music of the area the player is in;
#   - in a bounded room every warning point, (re-)emergence point and the
#     boss's charge lane stay inside the walls (AreaBounds). A future event
#     can therefore start inside the cistern with the same boss and fair
#     geometry: the charge lane ends at the wall instead of promising a path
#     the body cannot run.
#
# OPTIONAL EVENTS (the Thirsting Saint)
# This node is still the ONE exclusive boss-event owner. An optional,
# player-summoned encounter is a second EVENT KIND of the very same
# phase machine, not a second director:
#   event_kind  REGULAR (scheduled) or OPTIONAL (summoned).
#   phase       the SAME IDLE / WARNING / ACTIVE for both kinds.
# EXCLUSIVITY INVARIANT: at most one event of either kind exists, because
# both start only from Phase.IDLE with no live boss, and a regular event
# only starts from the IDLE branch of advance(). Everything that already
# reads is_event_active()/is_boss_alive() (portal travel block, discovery
# block, cistern trial, crowd pressure, HUD, music) therefore covers the
# optional fight automatically, and music/pressure/HUD have one owner.
#
#   begin_optional_event(elapsed, anchor, activation_id, insight)
#       Called by the Arena right after InsightDiscoveryModel confirmed a
#       summon (activation recorded, one completion slot reserved). Refused
#       (returns false, changes nothing) unless optional_block_reason() is
#       empty: no event/live boss, the regular schedule NOT due, the
#       encounter still DORMANT, the definition valid. The warning point is
#       arrival_distance from the player, straight THROUGH the mirror
#       (anchor), from a separate RNG stream so the regular boss's placement
#       sequence is untouched.
#   WARNING -> spawn   identical to a regular event (fixed marked point,
#       pushed to min_emerge_distance at emergence, harmless EMERGE), but the
#       boss is ALWAYS stage 1, its kill XP is 0 (the reward is the bonus
#       level below) and its health follows the endless health curve at the
#       summon, capped by optional_health_scale_cap. A spawn that keeps
#       failing for OPTIONAL_SPAWN_GIVE_UP_SECONDS of active play ABORTS the
#       encounter (no reward, reservation released, status ABORTED) instead
#       of blocking the schedule forever.
#   ACTIVE   music/pressure/relocations exactly as for a regular boss.
#   end      on_boss_defeated() -> status VICTORY; the Arena then calls
#            commit_optional_reward() ONCE, which spends the reserved slot on
#            the completion id (activation id + ".victory") and only then may
#            the Arena grant the bonus level + Cure. A lost actor -> LOST, an
#            impossible spawn -> ABORTED: both release the reservation, pay
#            nothing and return to IDLE.
# The optional path NEVER calls schedule.start_event()/finish_event(), never
# touches first_boss_defeated, stage, next_event_time or the Survival
# requirement. A regular event that becomes due during the optional fight
# simply WAITS (is_due() stays true) and starts on the first IDLE frame
# after it: no slot is consumed, skipped or reset.
# The status (DORMANT/WARNING/ACTIVE/VICTORY/LOST/ABORTED) lives on this node,
# which survives area travel; the activation/completion ids live in the
# RunState Insight ledger, which is part of RunState snapshots. Restart/Title
# free this node and the RunState together.
# ---------------------------------------------------------------------------

signal boss_spawned(boss: Node3D)
# The optional encounter changed status (see OPTIONAL EVENTS).
signal optional_status_changed(status: int)

enum Phase { IDLE, WARNING, ACTIVE }
enum EventKind { REGULAR, OPTIONAL }
enum OptionalStatus { DORMANT, WARNING, ACTIVE, VICTORY, LOST, ABORTED }
# Seconds of ACTIVE play an optional spawn may keep failing before the
# encounter is aborted (see OPTIONAL EVENTS).
const OPTIONAL_SPAWN_GIVE_UP_SECONDS := 10.0
const OPTIONAL_COMPLETION_SUFFIX := ".victory"

const HISTORY_LIMIT := 32
const MARKER_COLOR := Color(1.0, 0.3, 0.08)
const MARKER_RING_RADIUS := 2.6
# Crowd thinning during an event (see _apply_pressure): removals per PLAYING
# frame and the minimum distance (metres) of a removed enemy.
const THIN_PER_FRAME := 2
const THIN_MIN_DISTANCE := 12.0

@export var boss_definition: BossDefinition = preload("res://data/bosses/dune_abomination.tres")
@export var rules: BossEventRules = preload("res://data/run/standard_boss_rules.tres")
# The boss an Insight summon calls (see OPTIONAL EVENTS).
@export var optional_definition: BossDefinition = preload("res://data/bosses/thirsting_saint.tres")

var schedule: BossSchedule
# RunModePolicy.optional_events (see apply_mode_policy). False: every summon is
# refused with a mode reason before anything is recorded.
var optional_events_enabled := true
# Sanitized copy of boss_definition (the REGULAR boss; external callers such
# as the cistern trial and debug filters read this, never the optional one).
var boss: BossDefinition
# Optional-encounter state (see OPTIONAL EVENTS).
var optional_boss: BossDefinition
var event_kind: EventKind = EventKind.REGULAR
var optional_status: OptionalStatus = OptionalStatus.DORMANT
var optional_activation_id: StringName = &""
var optional_anchor := Vector3.ZERO
var optional_health_multiplier: float = 1.0
var optional_spawn_retry_seconds: float = 0.0
var optional_rng := RandomNumberGenerator.new()
# Diagnostics (validation / inspector).
var optional_events_started: int = 0
var optional_defeats: int = 0
var optional_losses: int = 0
var optional_aborts: int = 0
var optional_reward_claims: int = 0
var optional_reward_refusals: int = 0
# Instance id of the spawned optional boss. Kept after the fight so a stale
# kill signal of that node is still recognised as OPTIONAL (never regular).
var _optional_node_id: int = 0
var _optional_insight: InsightState
var _optional_reservation_held := false
var phase: Phase = Phase.IDLE
var warning_total: float = 0.0
var warning_remaining: float = 0.0
var warning_point := Vector3.ZERO
var warning_is_relocation := false
var current_boss: Node3D = null
var current_stage: int = 0
# False after shutdown(): nothing advances, spawns or changes music.
var accepting := true
var placement_rng := RandomNumberGenerator.new()

# Diagnostics for validation (never read by gameplay).
var warnings_started: int = 0
var bosses_spawned: int = 0
var bosses_defeated: int = 0
var bosses_lost: int = 0
var spawn_retries: int = 0
var relocations_completed: int = 0
var music_history: Array[StringName] = []

var _player: Node3D
var _camera: Camera3D
var _spawn_director: Node
var _hazards: Node
var _map_music_cue: StringName = &""
# Empty rect = unbounded (see AREAS).
var placement_bounds: Rect2 = Rect2()
var _music_restore_pending := false
var _boss_left_tree := false
var _elapsed: float = 0.0

var _marker: Node3D
var _marker_ring_material: StandardMaterial3D
var _marker_disc: MeshInstance3D
var _marker_disc_material: StandardMaterial3D
var _marker_beam_material: StandardMaterial3D


func configure(player: Node3D, camera: Camera3D, spawn_director: Node, hazards: Node,
		map_music_cue: StringName, survival: bool, survival_duration: float, seed_value: int = 0) -> void:
	# Called once by Arena._ready(). seed_value 0 randomizes (arena convention).
	_player = player
	_camera = camera
	_spawn_director = spawn_director
	_hazards = hazards
	_map_music_cue = map_music_cue
	boss = (boss_definition if boss_definition != null else BossDefinition.new()).sanitized()
	optional_boss = optional_definition.sanitized() if optional_definition != null else null
	schedule = BossSchedule.new(rules, survival, survival_duration)
	if seed_value != 0:
		placement_rng.seed = seed_value * 104729 + 31
		# A SEPARATE stream, so a summon never shifts the regular
		# boss's arrival points in a seeded run.
		optional_rng.seed = seed_value * 7727 + 911
	else:
		placement_rng.randomize()
		optional_rng.randomize()
	_build_marker()


func apply_mode_policy(scheduled_events: bool, optional_events: bool, finale_lead_seconds: float = -1.0) -> void:
	# Called once by Arena._ready() right after configure() (RunModePolicy).
	# Timed Survival passes true/false/0: the single Survival finale event is
	# due exactly at survival_duration (BossSchedule FINALE LEAD) and optional
	# summons are refused. false for scheduled_events leaves the schedule
	# without any slot (BossSchedule NO SCHEDULED EVENTS).
	optional_events_enabled = optional_events
	if not scheduled_events and schedule != null:
		schedule.disable_scheduled_events()
	elif schedule != null and finale_lead_seconds >= 0.0:
		schedule.set_finale_lead(finale_lead_seconds)


func is_survival_finale_settled() -> bool:
	# The Survival clock may be clamped to its limit: the finale fell, or this
	# run has no scheduled finale at all.
	return schedule != null and schedule.finale_settled()


func set_area_context(map_music_cue: StringName, bounds: Rect2) -> void:
	# See AREAS. Never touches the schedule, stage or RNG.
	_map_music_cue = map_music_cue
	placement_bounds = bounds
	if _boss_valid() and current_boss.has_method("set_arena_bounds"):
		current_boss.set_arena_bounds(bounds)


func get_map_music_cue() -> StringName:
	return _map_music_cue


func is_music_restore_pending() -> bool:
	return _music_restore_pending


# ------------------------------------------------------------------ queries --

func is_event_active() -> bool:
	return phase != Phase.IDLE


func is_boss_alive() -> bool:
	return _boss_valid() and not current_boss.is_dead


func get_boss() -> Node3D:
	return current_boss if _boss_valid() else null


func is_first_boss_defeated() -> bool:
	return schedule != null and schedule.first_boss_defeated


func survival_requirement_met(elapsed: float) -> bool:
	return schedule != null and schedule.survival_requirement_met(elapsed)


func is_optional_event_active() -> bool:
	# An optional warning or fight is running right now.
	return event_kind == EventKind.OPTIONAL and phase != Phase.IDLE


func is_optional_boss(enemy: Node) -> bool:
	# True for the node spawned by the optional event, also AFTER the event
	# ended (a stale kill must never be mistaken for a regular boss kill).
	return enemy != null and is_instance_valid(enemy) and _optional_node_id != 0 \
		and enemy.get_instance_id() == _optional_node_id


func get_event_display_name() -> String:
	# The name of the CURRENT event's boss (capture BEFORE on_boss_defeated
	# resets the event kind).
	var definition := _def()
	return definition.display_name if definition != null else "BOSS"


func get_hud_state(elapsed: float) -> Dictionary:
	# Plain data for RunHUD; formatting stays in the HUD.
	var optional := is_optional_event_active()
	var state := {
		"phase": phase,
		"name": get_event_display_name(),
		"optional": optional,
		# An optional boss has no schedule stage; the HUD shows no "STAGE n".
		"stage": 1 if optional else current_stage,
		"warning_remaining": warning_remaining,
		"warning_total": warning_total,
		"relocation": warning_is_relocation,
		"next_in": schedule.seconds_until_next(elapsed) if schedule != null else -1.0,
		"survival": schedule != null and schedule.survival,
		"defeated": is_first_boss_defeated(),
		"health_fraction": 0.0,
		"phase_text": "",
	}
	if _boss_valid():
		state["health_fraction"] = current_boss.get_health_fraction()
		state["phase_text"] = current_boss.get_phase_text()
	return state


func get_locator_point() -> Variant:
	# World point the HUD edge arrow should follow, or null: the marked
	# emergence point during a warning, the boss itself while it lives.
	if phase == Phase.WARNING:
		return warning_point + Vector3.UP
	if phase == Phase.ACTIVE and is_boss_alive() and current_boss.is_inside_tree():
		return current_boss.global_position + Vector3.UP * 1.5
	return null


# ------------------------------------------------------------------ advance --

func advance(delta: float, elapsed: float) -> void:
	# One PLAYING frame (Arena._process, before the SpawnDirector).
	if not accepting or schedule == null or not is_finite(delta) or delta < 0.0:
		return
	_elapsed = elapsed
	if _music_restore_pending:
		_music_restore_pending = false
		_request_music(_map_music_cue)
	match phase:
		Phase.IDLE:
			if schedule.is_due(elapsed):
				_begin_event(elapsed)
		Phase.WARNING:
			warning_remaining = maxf(0.0, warning_remaining - delta)
			if warning_is_relocation and not _boss_valid():
				_on_boss_lost()
			elif warning_remaining <= 0.0:
				_finish_warning(delta)
		Phase.ACTIVE:
			if _boss_left_tree or not _boss_valid():
				_on_boss_lost()
	_update_marker()
	_apply_pressure()


func _begin_event(elapsed: float) -> void:
	# A REGULAR (scheduled) event. Only reached from the IDLE branch.
	var stage := schedule.start_event(elapsed)
	if stage <= 0:
		return
	event_kind = EventKind.REGULAR
	current_stage = stage
	warnings_started += 1
	_begin_warning(boss.arrival_warning_seconds, false)


func _begin_warning(seconds: float, relocation: bool) -> void:
	warning_is_relocation = relocation
	warning_total = seconds
	warning_remaining = seconds
	warning_point = _choose_point()
	phase = Phase.WARNING
	GameAudio.play_sfx(_def().warning_sound)


func _finish_warning(delta: float = 0.0) -> void:
	var point := safe_emerge_point(warning_point)
	if not is_fair_emerge_point(point):
		# A bounded room offered no inside point at least
		# min_emerge_distance away this frame (only possible in a malformed,
		# tiny room). Never emerge closer: keep the warning and retry.
		_spawn_failed(delta)
		return
	if warning_is_relocation:
		if _boss_valid() and current_boss.emerge_at(point):
			relocations_completed += 1
			phase = Phase.ACTIVE
		elif not _boss_valid():
			_on_boss_lost()
		return
	# Maximum one boss: never spawn while another (even a collapsing one
	# that is still alive) exists. Retry next frame.
	if _live_boss_count() > 0 or _spawn_director == null:
		_spawn_failed(delta)
		return
	if not _spawn_director.make_room_for_special():
		_spawn_failed(delta)
		return
	var definition := _def()
	var optional := event_kind == EventKind.OPTIONAL
	# An optional boss is always stage 1 with 0 kill XP (see OPTIONAL EVENTS).
	var stage := 1 if optional else current_stage
	var modifiers := {
		"health_multiplier": optional_health_multiplier if optional else definition.stage_health_multiplier(stage),
		"elite": false,
		"xp_reward": 0 if optional else definition.stage_xp(stage),
		"setup": func(spawned_boss: Node3D) -> void: spawned_boss.configure_boss(definition, stage),
	}
	var enemy: Node3D = _spawn_director.spawn_definition(definition.enemy, modifiers, point)
	if enemy == null:
		_spawn_failed(delta)
		return
	current_boss = enemy
	_boss_left_tree = false
	if enemy.has_method("set_arena_bounds"):
		enemy.set_arena_bounds(placement_bounds)
	if enemy.has_signal("relocation_requested"):
		enemy.relocation_requested.connect(_on_relocation_requested)
	enemy.tree_exiting.connect(_on_boss_tree_exiting.bind(enemy), CONNECT_ONE_SHOT)
	bosses_spawned += 1
	phase = Phase.ACTIVE
	if optional:
		_optional_node_id = enemy.get_instance_id()
		_set_optional_status(OptionalStatus.ACTIVE)
	_request_music(definition.music_cue)
	boss_spawned.emit(enemy)


func _spawn_failed(delta: float) -> void:
	# Every failed emergence/spawn attempt retries next frame. A REGULAR event
	# keeps retrying. An OPTIONAL one gives up after
	# OPTIONAL_SPAWN_GIVE_UP_SECONDS of active play (broken data, impossible
	# room): the summon must never block the regular schedule forever.
	spawn_retries += 1
	if event_kind != EventKind.OPTIONAL or warning_is_relocation:
		return
	if is_finite(delta) and delta > 0.0:
		optional_spawn_retry_seconds += delta
	if optional_spawn_retry_seconds >= OPTIONAL_SPAWN_GIVE_UP_SECONDS:
		_abort_optional()


# ------------------------------------------------------- optional events --

func optional_block_reason(elapsed: float) -> String:
	# "" when an optional event may begin NOW (see OPTIONAL EVENTS); otherwise
	# a short player-facing reason (shown on the disabled Summon card).
	# Each reason is a COMPLETE source sentence, translated where
	# it is displayed; it is never glued into another sentence.
	if not accepting or schedule == null:
		return LocText.mark("The run is over.")
	if not optional_events_enabled:
		return LocText.mark("Not available in this mode.")
	if not is_optional_definition_valid():
		return LocText.mark("The reflection is broken.")
	if optional_status != OptionalStatus.DORMANT:
		return LocText.mark("The Saint already answered this run.")
	if phase != Phase.IDLE or is_boss_alive() or _live_boss_count() > 0:
		return LocText.mark("Another boss fight is underway.")
	if schedule.is_due(elapsed):
		return LocText.mark("A scheduled boss is arriving first.")
	return ""


func is_optional_definition_valid() -> bool:
	# Validated before anything is recorded, so broken data refuses the summon
	# (Leave stays available) instead of consuming the encounter.
	if optional_boss == null or optional_boss.enemy == null or optional_boss.patterns.is_empty():
		return false
	var enemy_definition := optional_boss.enemy
	if enemy_definition.scene == null or not enemy_definition.is_boss:
		return false
	return boss == null or enemy_definition != boss.enemy


func begin_optional_event(elapsed: float, anchor: Vector3, activation_id: StringName,
		insight: InsightState) -> bool:
	# Called by the Arena right after a confirmed summon (the activation id is
	# recorded and one completion slot is reserved in `insight`). Returns
	# false and changes NOTHING when the event may not begin; the Arena then
	# releases the reservation. Plays the arrival warning (see OPTIONAL EVENTS).
	if not optional_block_reason(elapsed).is_empty() or insight == null or not anchor.is_finite() \
			or activation_id == &"":
		return false
	# A caller cannot start an unconfirmed event or borrow a nonexistent hold.
	# The production model records both before handing control to this owner.
	if not insight.has_discovered(activation_id) or insight.get_reserved_count() <= 0:
		return false
	_elapsed = elapsed
	event_kind = EventKind.OPTIONAL
	optional_activation_id = activation_id
	optional_anchor = anchor
	_optional_insight = insight
	_optional_reservation_held = true
	optional_spawn_retry_seconds = 0.0
	optional_health_multiplier = 1.0
	if _spawn_director != null and _spawn_director.get("model") != null:
		var budget: SpawnBudget = _spawn_director.get("model")
		optional_health_multiplier = clampf(budget.health_multiplier(elapsed), 1.0, optional_boss.optional_health_scale_cap)
	optional_events_started += 1
	_set_optional_status(OptionalStatus.WARNING)
	_begin_warning(optional_boss.arrival_warning_seconds, false)
	return true


func commit_optional_reward() -> bool:
	# THE reward boundary of an optional victory. Returns true exactly once
	# per run, only after a genuine kill (status VICTORY) and only if the
	# completion id could be recorded with the reserved slot. A false result
	# means "grant nothing" (duplicate callback, replayed ledger id, no
	# victory). The Arena grants the bonus level + Cure only on true.
	if not accepting or optional_status != OptionalStatus.VICTORY or optional_reward_claims > 0 or _optional_insight == null \
			or optional_activation_id == &"":
		optional_reward_refusals += 1
		return false
	var completion := get_optional_completion_id()
	# Rank 0: the rank gate was checked at the summon; a later (debug) rank
	# change must not swallow a genuinely earned victory.
	if not _optional_insight.try_discover_reserved(completion, 0):
		optional_reward_refusals += 1
		_release_optional_reservation()
		return false
	# This summon's reservation was the one spent (the only holder).
	_optional_reservation_held = false
	optional_reward_claims += 1
	return true


func get_optional_completion_id() -> StringName:
	if optional_activation_id == &"":
		return &""
	return StringName(String(optional_activation_id) + OPTIONAL_COMPLETION_SUFFIX)


func get_optional_snapshot() -> Dictionary:
	# Plain data for the debug inspector and validation (never gameplay).
	return {
		"source": "insight:%s" % optional_activation_id if optional_activation_id != &"" else "insight:(not summoned)",
		"definition": optional_boss.id if optional_boss != null else &"",
		"status": OptionalStatus.keys()[optional_status],
		"event_kind": EventKind.keys()[event_kind],
		"event_active": is_optional_event_active(),
		"regular_waiting": event_kind == EventKind.OPTIONAL and phase != Phase.IDLE \
			and schedule != null and schedule.is_due(_elapsed),
		"health_multiplier": optional_health_multiplier,
		"spawn_retry_seconds": optional_spawn_retry_seconds,
		"reservation_held": _optional_reservation_held,
		"started": optional_events_started,
		"defeats": optional_defeats,
		"losses": optional_losses,
		"aborts": optional_aborts,
		"reward_claims": optional_reward_claims,
		"reward_refusals": optional_reward_refusals,
		"completion_id": get_optional_completion_id(),
	}


func _set_optional_status(status: OptionalStatus) -> void:
	if optional_status == status:
		return
	optional_status = status
	optional_status_changed.emit(status)


func _release_optional_reservation() -> void:
	# Idempotent: the flag guarantees at most ONE release per summon.
	if _optional_reservation_held and _optional_insight != null:
		_optional_insight.release_slot()
	_optional_reservation_held = false


func _abort_optional() -> void:
	# The optional boss could not be spawned (see _spawn_failed). No reward,
	# reservation released, back to IDLE. Music never changed (it only
	# changes at the spawn), so nothing needs restoring.
	optional_aborts += 1
	_release_optional_reservation()
	phase = Phase.IDLE
	event_kind = EventKind.REGULAR
	warning_is_relocation = false
	current_boss = null
	_update_marker()
	_apply_pressure()
	_set_optional_status(OptionalStatus.ABORTED)


func safe_emerge_point(point: Vector3) -> Vector3:
	# The marked point, at the player's ground height, pushed out to at least
	# min_emerge_distance from the player's CURRENT position (spawn safety).
	# Distances come from the CURRENT event's definition (regular or optional).
	if not is_instance_valid(_player):
		return point
	var definition := _def()
	var feet := _player.global_position
	var offset := Vector3(point.x - feet.x, 0.0, point.z - feet.z)
	if offset.length() < definition.min_emerge_distance:
		if offset.length_squared() < 0.0001:
			offset = Vector3(0.0, 0.0, 1.0)
		offset = offset.normalized() * definition.min_emerge_distance
	var result := Vector3(feet.x + offset.x, feet.y, feet.z + offset.z)
	if AreaBounds.is_bounded(placement_bounds):
		# Bounded area: inside the walls (body radius + margin) AND still at
		# least min_emerge_distance from the player; if pushing out left the
		# room, take the first inside point on that ring (always exists in a
		# 96 x 72 m room), else the farthest inside point.
		# Only rings of AT LEAST the minimum radius are searched (never the
		# reduced radii of best_ring_point), then the farthest inside point;
		# is_fair_emerge_point() rejects anything that is still too close.
		var margin := _boss_wall_margin()
		if not AreaBounds.contains(placement_bounds, result, margin):
			var start := atan2(offset.z, offset.x)
			var found: Variant = null
			for ring_scale in [1.0, 1.25, 1.5, 2.0]:
				found = AreaBounds.ring_point(placement_bounds, feet, definition.min_emerge_distance * float(ring_scale), margin, start)
				if found is Vector3:
					break
			if found is Vector3:
				result = found
			else:
				result = AreaBounds.farthest_inside_point(placement_bounds, feet, margin)
			result.y = feet.y
	return result


func is_fair_emerge_point(point: Vector3) -> bool:
	# Inside the walls (when bounded) AND at least min_emerge_distance from
	# the player's current position. Always true for the endless desert.
	if not is_instance_valid(_player) or not AreaBounds.is_bounded(placement_bounds):
		return true
	var feet := _player.global_position
	var distance := Vector2(point.x - feet.x, point.z - feet.z).length()
	return distance >= _def().min_emerge_distance - 0.001 \
		and AreaBounds.contains(placement_bounds, point, _boss_wall_margin() - 0.001)


func _choose_point() -> Vector3:
	# A fixed point arrival_distance from the player in a random direction.
	# In a bounded room the same single random angle is the start of a
	# bounded ring search for a point inside the walls.
	# An optional boss's FIRST arrival rises straight through the mirror
	# (direction player -> anchor); optional relocations use a random angle.
	# Optional events draw from optional_rng only (see OPTIONAL EVENTS).
	var definition := _def()
	var feet := _player.global_position if is_instance_valid(_player) else Vector3.ZERO
	var optional := event_kind == EventKind.OPTIONAL
	var rng := optional_rng if optional else placement_rng
	var angle := rng.randf() * TAU
	if optional and not warning_is_relocation:
		var toward := Vector2(optional_anchor.x - feet.x, optional_anchor.z - feet.z)
		if toward.length_squared() > 0.01:
			angle = atan2(toward.y, toward.x)
	var offset := Vector3(cos(angle), 0.0, sin(angle)) * definition.arrival_distance
	if AreaBounds.is_bounded(placement_bounds):
		var inside := AreaBounds.best_ring_point(placement_bounds, feet, definition.arrival_distance, _boss_wall_margin(), angle)
		return Vector3(inside.x, feet.y, inside.z)
	return Vector3(feet.x + offset.x, feet.y, feet.z + offset.z)


func _def() -> BossDefinition:
	# The definition of the CURRENT (or most recently started) event.
	if event_kind == EventKind.OPTIONAL and optional_boss != null:
		return optional_boss
	return boss


func _boss_wall_margin() -> float:
	# The boss body radius plus one metre of air to the wall.
	var radius := 1.1
	var definition := _def()
	if definition != null and definition.enemy != null:
		radius = definition.enemy.radius
	return radius + 1.0


func _on_relocation_requested(boss_node: Node3D) -> void:
	# The boss burrowed (player far away). Show a new, shorter warning near
	# the player; the same boss re-emerges there (never a second boss). This
	# also keeps a kited OPTIONAL fight alive: it follows the player instead
	# of being lost, and travel stays blocked by is_event_active().
	if boss_node != current_boss or phase != Phase.ACTIVE or not accepting:
		return
	_begin_warning(_def().relocate_warning_seconds, true)


func on_boss_defeated(enemy: Node3D, elapsed: float) -> bool:
	# Called by Arena._on_enemy_defeated for a node of group "bosses", inside
	# the single kill path (XP already awarded there). Returns true if this
	# was the current boss. An OPTIONAL boss never reaches the
	# schedule; it only sets the optional status to VICTORY (the Arena then
	# calls commit_optional_reward()).
	# Only the real death pipeline can finish an event. A stale signal or a
	# live actor passed by an external caller must never commit a victory.
	if not is_instance_valid(enemy) or enemy != current_boss or not enemy.is_dead:
		return false
	_elapsed = elapsed
	var optional := event_kind == EventKind.OPTIONAL
	if optional:
		optional_defeats += 1
	else:
		schedule.finish_event(elapsed, true)
		bosses_defeated += 1
	current_boss = null
	phase = Phase.IDLE
	warning_is_relocation = false
	# Evict with the CURRENT event's patterns, then return to the regular kind.
	_evict_boss_hazards()
	event_kind = EventKind.REGULAR
	_update_marker()
	_apply_pressure()
	# Map music returns on the next PLAYING frame (never behind a result).
	_music_restore_pending = accepting
	if optional:
		_set_optional_status(OptionalStatus.VICTORY)
	return true


func _on_boss_lost() -> void:
	# The boss left without a kill (only tests or a bug can cause this).
	# A lost OPTIONAL boss pays nothing, releases its reserved
	# completion slot and never touches the schedule.
	var optional := event_kind == EventKind.OPTIONAL
	if optional:
		optional_losses += 1
		_release_optional_reservation()
	else:
		if schedule != null:
			schedule.finish_event(_elapsed, false)
		bosses_lost += 1
	current_boss = null
	_boss_left_tree = false
	phase = Phase.IDLE
	warning_is_relocation = false
	_evict_boss_hazards()
	event_kind = EventKind.REGULAR
	_music_restore_pending = accepting
	if optional:
		_set_optional_status(OptionalStatus.LOST)


func _on_boss_tree_exiting(enemy: Node3D) -> void:
	if enemy == current_boss:
		_boss_left_tree = true


func shutdown() -> void:
	# Result screen: freeze for good and cancel any pending music hand-over.
	accepting = false
	_music_restore_pending = false
	# Results cancel the active encounter, including its transient ledger
	# hold. The activation remains remembered; cancellation never pays loot.
	_release_optional_reservation()
	if optional_status in [OptionalStatus.WARNING, OptionalStatus.ACTIVE]:
		_set_optional_status(OptionalStatus.ABORTED)
	if _marker != null:
		_marker.visible = false
	if _spawn_director != null:
		_spawn_director.set_event_pressure(false)


func debug_force_event(elapsed: float) -> void:
	# Validation hook: make the next event due now (the normal path follows).
	if accepting and phase == Phase.IDLE and schedule != null and not schedule.event_active and not schedule.finished:
		schedule.next_event_time = elapsed


# ---------------------------------------------------------------- internals --

func _boss_valid() -> bool:
	return current_boss != null and is_instance_valid(current_boss)


func _live_boss_count() -> int:
	var count := 0
	if not is_inside_tree():
		return 0
	for node in get_tree().get_nodes_in_group(&"bosses"):
		if is_instance_valid(node) and not node.is_queued_for_deletion() and not node.is_dead:
			count += 1
	return count


func _apply_pressure() -> void:
	# Instance-local add pressure for this frame (see SpawnDirector BOSS
	# EVENTS). A crowd that is larger than the event cap when the warning
	# starts is thinned gradually: at most THIN_PER_FRAME far, off-screen
	# ordinary enemies dissolve per frame (no rewards; carrier/boss exempt).
	if _spawn_director == null or schedule == null:
		return
	var active := phase != Phase.IDLE
	_spawn_director.set_event_pressure(active, schedule.rules.boss_income_scale,
		schedule.rules.boss_live_cap, schedule.rules.rescue_reserved_slots)
	if active:
		_spawn_director.thin_crowd(THIN_PER_FRAME, THIN_MIN_DISTANCE)


func _evict_boss_hazards() -> void:
	# A dead boss's pending slam/pool markers fade out at once (the CURRENT
	# event's definition: callers evict before resetting event_kind).
	var definition := _def()
	if _hazards == null or not _hazards.has_method("evict_kind") or definition == null:
		return
	for pattern in definition.patterns:
		if pattern.slam_hazard != null:
			_hazards.evict_kind(pattern.slam_hazard.id)
		if pattern.pulse_hazard != null:
			_hazards.evict_kind(pattern.pulse_hazard.id)


func _request_music(cue: StringName) -> void:
	# The single place this node changes music. GameAudio's generation tokens
	# make every older fade/hand-over stale automatically.
	music_history.append(cue)
	if music_history.size() > HISTORY_LIMIT:
		music_history.remove_at(0)
	if cue == &"":
		GameAudio.stop_music(0.6)
	else:
		GameAudio.play_music(cue)


# ------------------------------------------------------------------ marker --

func _build_marker() -> void:
	# One reusable ground marker: a ring at the emergence point, a disc that
	# grows with the countdown, and a tall translucent beam visible from far
	# away. top_level, unshaded, no shadows; hidden while not warning.
	if _marker != null:
		return
	_marker = Node3D.new()
	_marker.name = "BossArrivalMarker"
	_marker.top_level = true
	_marker.visible = false
	add_child(_marker)
	_marker_ring_material = _make_material(Color(MARKER_COLOR.r, MARKER_COLOR.g, MARKER_COLOR.b, 0.9))
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = MARKER_RING_RADIUS - 0.18
	torus.outer_radius = MARKER_RING_RADIUS
	torus.rings = 40
	ring.mesh = torus
	ring.material_override = _marker_ring_material
	ring.position.y = 0.06
	ring.scale = Vector3(1.0, 0.3, 1.0)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_marker.add_child(ring)
	_marker_disc_material = _make_material(Color(0.55, 0.38, 0.18, 0.55))
	_marker_disc = MeshInstance3D.new()
	var disc := CylinderMesh.new()
	disc.top_radius = MARKER_RING_RADIUS
	disc.bottom_radius = MARKER_RING_RADIUS
	disc.height = 0.02
	disc.radial_segments = 32
	_marker_disc.mesh = disc
	_marker_disc.material_override = _marker_disc_material
	_marker_disc.position.y = 0.04
	_marker_disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_marker.add_child(_marker_disc)
	_marker_beam_material = _make_material(Color(MARKER_COLOR.r, MARKER_COLOR.g, MARKER_COLOR.b, 0.22))
	var beam := MeshInstance3D.new()
	var column := CylinderMesh.new()
	column.top_radius = 0.35
	column.bottom_radius = 0.7
	column.height = 14.0
	beam.mesh = column
	beam.material_override = _marker_beam_material
	beam.position.y = 7.0
	beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_marker.add_child(beam)


func _update_marker() -> void:
	# Derived from the warning countdown only, so it freezes with the run.
	if _marker == null:
		return
	if phase != Phase.WARNING or not accepting:
		_marker.visible = false
		return
	_marker.visible = true
	_marker.global_position = warning_point
	var progress := 1.0 - clampf(warning_remaining / maxf(warning_total, 0.001), 0.0, 1.0)
	var grow := lerpf(0.15, 1.0, progress)
	_marker_disc.scale = Vector3(grow, 1.0, grow)
	# The ring blinks faster as the emergence approaches (3 -> 9 Hz).
	var rate := lerpf(3.0, 9.0, progress)
	var blink := fmod((warning_total - warning_remaining) * rate, 1.0) < 0.55
	_marker_ring_material.albedo_color.a = 0.95 if blink else 0.35
	_marker_beam_material.albedo_color.a = 0.12 + 0.2 * progress


static func _make_material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = color
	return material
