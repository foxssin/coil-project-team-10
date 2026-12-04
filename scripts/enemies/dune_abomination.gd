extends "res://scripts/enemies/enemy.gd"

# ---------------------------------------------------------------------------
# THE DUNE ABOMINATION: the first boss. A huge, hunched, infected
# desert brute with dragging club arms. It is still an Enemy (enemy.gd), so
# bullets, crits, Execution (damage only, never an instant kill), bleed,
# the saber test, knockback resistance, kill XP and the ONE `defeated`
# signal all work exactly as for every other enemy. This script adds the
# boss behavior on top through the enemy.gd hooks.
#
# STATE MACHINE (one enum, one _set_state() boundary, like the Jackal)
#   EMERGE    rises out of the sand at the point the BossDirector marked
#             during its arrival warning. Harmless: no contact infection, no
#             body push. It can already be shot.
#   APPROACH  turns towards the player at most turn_rate_degrees per second
#             and walks along its heading (catch-up speed when far away).
#             An attack may start only when ALL of these hold:
#               - the attack cooldown has elapsed (first_attack_delay after
#                 emerging, then the last pattern's cooldown);
#               - the boss has been ON SCREEN for min_visible_seconds,
#                 screen_margin pixels inside the edge (no off-screen attack);
#               - some pattern's [min_range, max_range] contains the distance.
#             Far away for too long -> BURROW (relocation, see below).
#   WINDUP    stands still for the pattern's windup. Aim and ground positions
#             were SNAPSHOTTED on entry and never follow the player:
#               CHARGE  a ground lane exactly as wide as the body sweep shows
#                       the path and fills up as the sprint approaches;
#               SLAM    one centre disc and a ring of pulse discs were
#                       requested from the HazardField on entry; their WARNING
#                       phase is the telegraph and their ACTIVE phase the hurt.
#             Every windup lasts at least BossAttackPattern.HARD_MIN_TELEGRAPH
#             (0.65 s). Knockback is ignored from here until RECOVERY, so
#             nothing can push the body off the marked lane.
#   ATTACK    CHARGE: committed sprint along the snapshot (not homing) until
#             charge_distance is covered, a wall or the player blocks it, or
#             a safety time. It passes ordinary enemies (_passes_enemy_bodies).
#
# BODY (enemy.gd BODY COLLISIONS)
# Present (solid, blocks the player) only in APPROACH/WINDUP/ATTACK/RECOVERY
# (is_grounded). Immovable by walking pushes and knocked neighbours
# (body_shove_resistance 1.0 in its data); an obstacle, never a pushable.
#             SLAM: planted for attack_seconds while the discs fire.
#   RECOVERY  stands still, dim purple glow: the punish window.
#   BURROW    (relocation) sinks into the sand, intangible, then HIDDEN.
#   HIDDEN    waits, intangible and invisible, until BossDirector shows a new
#             marked warning near the player and calls emerge_at().
#   DEATH     entered once from _on_death(); a long collapse, then freed.
#
# HOW IT HURTS (no second damage path)
# Body contact is judged by the Arena's normal contact poll
# (is_touching_player + can_infect -> Arena._try_contact_hit ->
# RunState.register_hit), with the same 2 s immunity, Sand Step protection
# and cures-first order as any zombie. Slam discs are HazardField hazards,
# judged by the same poll. This script never calls RunState, never kills the
# player and never touches the player's movement or camera.
#
# PAUSE / RESULT / RESTART
# Every timer is advanced from _physics_process (enemy.gd), which stops while
# the tree is paused (pause menu, upgrade modal, result screen). There is no
# Timer node; the only tweens are node-bound cosmetic ones (hit flash, death
# collapse) that pause with the tree and die with the scene on Restart/Title.
#
# BODY
# Code-built placeholder (boxes, spheres, prisms) sharing hit_material, so
# the white hit flash and the death squash cover it. The real hitbox is the
# capsule from enemy.tscn sized by data/enemies/dune_abomination.tres
# (radius 1.1 m, height 3.0 m), so bullets on the Y = 0.9 plane always hit.
# ---------------------------------------------------------------------------

enum BossState { EMERGE, APPROACH, WINDUP, ATTACK, RECOVERY, BURROW, HIDDEN, DEATH }

# The BossDirector waits for this after a burrow (see HIDDEN).
signal relocation_requested(boss_node: Node3D)

const BOSS_GROUP := &"bosses"
const TELEGRAPH_GLOW := Color(1.0, 0.32, 0.06)
const RECOVERY_GLOW := Color(0.55, 0.2, 0.85)
const LANE_COLOR := Color(1.0, 0.24, 0.08)
const SKIN_SPOT_COLOR := Color(0.62, 1.0, 0.25)
const BONE_COLOR := Color(0.88, 0.82, 0.68)
const EYE_COLOR := Color(1.0, 0.85, 0.2)
const STATE_HISTORY_LIMIT := 64
# Extra seconds a charge may last beyond distance / speed (blocked sprint).
const CHARGE_TIME_MARGIN := 0.3
# A pattern may not be chosen a third time in a row while another fits.
const MAX_PATTERN_STREAK := 2

var boss: BossDefinition
var stage: int = 1
# Recovery/cooldown factor for this stage (BossDefinition STAGES).
var recovery_scale: float = 1.0
var state: BossState = BossState.EMERGE
# Seconds of ACTIVE play spent in the current state.
var state_time: float = 0.0
# Horizontal unit heading; the body turns towards the player at a bounded
# rate and walks along this vector.
var facing := Vector3(0.0, 0.0, 1.0)
var cooldown_remaining: float = 0.0
# Continuous on-screen time (resets whenever it leaves the screen).
var visible_time: float = 0.0
# Continuous time spent farther than relocate_distance.
var far_time: float = 0.0
# The pattern being telegraphed/performed (a sanitized copy), else null.
var active_pattern: BossAttackPattern = null
var windup_seconds: float = 0.0
# SNAPSHOT taken on WINDUP entry: start point and unit direction.
var aim_origin := Vector3.ZERO
var aim_direction := Vector3.ZERO
var charge_travelled: float = 0.0
var slam_center := Vector3.ZERO
var pulse_positions: Array[Vector3] = []
var last_pattern_id: StringName = &""
var pattern_streak: int = 0
var relocation_pending := false
# Test hook: -1 uses the real camera, 0 forces "off screen", 1 "on screen".
var screen_check_override: int = -1
# BOUNDED ROOMS (area travel). The BossDirector passes the area's walls
# (empty rect = the endless desert). On WINDUP entry of a CHARGE the sprint
# length is SNAPSHOTTED as min(pattern distance, free distance to the wall
# minus the body radius), so the marked lane ends exactly where the body
# will stop instead of promising a path through the wall. Unbounded areas
# keep the full pattern distance (the open-desert behaviour is unchanged).
var arena_bounds: Rect2 = Rect2()
var charge_distance_snapshot: float = -1.0
# False while underground (BURROW, HIDDEN): bullet rays skip the capsule.
var _tangible := true

# Diagnostics for validation (never read by gameplay).
var state_history: Array[int] = [BossState.EMERGE]
var windups_started: int = 0
var attacks_by_id: Dictionary = {}
var last_windup_seconds: float = 0.0
var knockback_ignored: int = 0
var relocations: int = 0
var emergences: int = 0

var behavior_rng := RandomNumberGenerator.new()
var body_root: Node3D
var arm_pivots: Array[Node3D] = []
var lane: MeshInstance3D
var lane_fill: MeshInstance3D
var lane_material: StandardMaterial3D
var lane_fill_material: StandardMaterial3D
var _body_height: float = 3.0


func configure_boss(boss_definition: BossDefinition, stage_value: int) -> void:
	# Called by BossDirector BEFORE add_child() (through the SpawnDirector's
	# "setup" hook). Works on a sanitized copy; the shared data is read-only.
	boss = (boss_definition if boss_definition != null else BossDefinition.new()).sanitized()
	stage = maxi(1, stage_value)
	recovery_scale = boss.stage_recovery_scale(stage)
	add_to_group(BOSS_GROUP)


func _ready() -> void:
	# Enemy._ready() sizes the capsule, builds the body (_build_body_visual)
	# and connects the contact area. The definition's spawn_sound is empty:
	# the emergence cue below replaces it.
	super()
	if boss == null:
		configure_boss(null, 1)
	add_to_group(BOSS_GROUP)
	if behavior_seed != 0:
		behavior_rng.seed = behavior_seed
	else:
		behavior_rng.randomize()
	if is_instance_valid(player):
		var to_player := player.global_position - global_position
		to_player.y = 0.0
		if to_player.length_squared() > 0.0001:
			facing = to_player.normalized()
	_build_lane()
	_enter_emerge()


# --------------------------------------------------------------- queries --

func can_infect() -> bool:
	# Contact only counts while the boss is fully present (see EMERGE/BURROW).
	if is_dead:
		return false
	return state == BossState.APPROACH or state == BossState.WINDUP \
		or state == BossState.ATTACK or state == BossState.RECOVERY


func can_take_damage() -> bool:
	# Intangible underground; bullets skip it (no collision layer) and the
	# arena's melee test asks this method.
	if is_dead:
		return false
	return state != BossState.BURROW and state != BossState.HIDDEN


func is_attacking() -> bool:
	return state == BossState.WINDUP or state == BossState.ATTACK


func get_hit_radius_bonus() -> float:
	# Melee reach is measured to the target's CENTRE. A 1.1 m boss would
	# otherwise force the Desert Reaper almost into contact range; this
	# bonus measures reach to the boss's surface like a normal 0.45 m enemy.
	var radius := definition.radius if definition != null else 0.45
	return maxf(0.0, radius - 0.45)


func get_phase_text() -> String:
	# Short HUD hint under the boss bar: English SOURCE messages (marked);
	# the HUD translates them when it draws each frame.
	match state:
		BossState.EMERGE:
			return LocText.mark("EMERGING")
		BossState.WINDUP:
			if active_pattern != null and active_pattern.kind == BossAttackPattern.Kind.CHARGE:
				return LocText.mark("CHARGE INCOMING - leave the lane")
			return LocText.mark("SLAM INCOMING - leave the marked circles")
		BossState.ATTACK:
			return LocText.mark("ATTACKING")
		BossState.RECOVERY:
			return LocText.mark("STAGGERED - strike now")
		BossState.BURROW, BossState.HIDDEN:
			return LocText.mark("BURROWING")
	return ""


func _is_despawn_exempt() -> bool:
	# The boss never vanishes through distance cleanup; it relocates instead.
	return true


func set_arena_bounds(bounds: Rect2) -> void:
	# See BOUNDED ROOMS.
	arena_bounds = bounds


func get_charge_distance() -> float:
	# The sprint length of the CURRENT charge (snapshot), else the pattern's.
	if charge_distance_snapshot >= 0.0:
		return charge_distance_snapshot
	return active_pattern.charge_distance if active_pattern != null else 0.0


# -------------------------------------------------------------- behavior --

func _behavior_velocity(delta: float, to_player: Vector3) -> Vector3:
	# Called by Enemy._physics_process (never while paused). Advances the
	# state clock and returns the desired horizontal velocity.
	state_time += delta
	cooldown_remaining = maxf(0.0, cooldown_remaining - delta)
	if _is_on_screen():
		visible_time += delta
	else:
		visible_time = 0.0
	var distance := to_player.length()
	match state:
		BossState.EMERGE:
			_update_rise_visual(state_time / boss.emerge_seconds)
			if state_time >= boss.emerge_seconds:
				_set_state(BossState.APPROACH)
			return Vector3.ZERO
		BossState.APPROACH:
			return _approach_velocity(delta, to_player, distance)
		BossState.WINDUP:
			_update_windup_visual(clampf(state_time / maxf(windup_seconds, 0.001), 0.0, 1.0))
			if state_time >= windup_seconds:
				_set_state(BossState.ATTACK)
				return _attack_velocity(delta)
			return Vector3.ZERO
		BossState.ATTACK:
			return _attack_velocity(delta)
		BossState.RECOVERY:
			if state_time >= _recovery_seconds():
				_set_state(BossState.APPROACH)
			return Vector3.ZERO
		BossState.BURROW:
			_update_rise_visual(1.0 - state_time / boss.burrow_seconds)
			if state_time >= boss.burrow_seconds:
				_set_state(BossState.HIDDEN)
			return Vector3.ZERO
	return Vector3.ZERO


func _approach_velocity(delta: float, to_player: Vector3, distance: float) -> Vector3:
	# Leash: a player who simply runs away does not leave the boss stranded
	# off-screen; after relocate_seconds it burrows and re-emerges nearby.
	if distance > boss.relocate_distance:
		far_time += delta
	else:
		far_time = 0.0
	if far_time >= boss.relocate_seconds:
		_set_state(BossState.BURROW)
		return Vector3.ZERO
	_turn_towards(to_player, delta)
	if can_start_attack(distance):
		var pattern := choose_pattern(distance)
		if pattern != null:
			_start_windup(pattern, to_player)
			return Vector3.ZERO
	if distance < 0.5:
		return Vector3.ZERO
	var speed := boss.catch_up_speed if distance > boss.catch_up_distance else boss.approach_speed
	# Walk along the heading; slower while still turning towards the target,
	# so circling the boss is a real (bounded) advantage.
	var alignment := clampf(facing.dot(to_player / distance), 0.0, 1.0)
	return facing * speed * lerpf(0.35, 1.0, alignment)


func _turn_towards(to_player: Vector3, delta: float) -> void:
	var target := Vector3(to_player.x, 0.0, to_player.z)
	if target.length_squared() < 0.0001:
		return
	target = target.normalized()
	var current := atan2(facing.x, facing.z)
	var wanted := atan2(target.x, target.z)
	var difference := wrapf(wanted - current, -PI, PI)
	var max_step := deg_to_rad(boss.turn_rate_degrees) * delta
	current += clampf(difference, -max_step, max_step)
	facing = Vector3(sin(current), 0.0, cos(current))


func can_start_attack(distance: float) -> bool:
	# The off-screen/fairness guard (see APPROACH). Public for tests.
	if is_dead or state != BossState.APPROACH or boss.patterns.is_empty():
		return false
	if cooldown_remaining > 0.0 or not is_instance_valid(player):
		return false
	if visible_time < boss.min_visible_seconds:
		return false
	for pattern in boss.patterns:
		if distance >= pattern.min_range and distance <= pattern.max_range:
			return true
	return false


func choose_pattern(distance: float) -> BossAttackPattern:
	# Weighted choice among the patterns whose range fits, avoiding a third
	# repeat in a row while another candidate exists. One randf per decision.
	var candidates: Array[BossAttackPattern] = []
	for pattern in boss.patterns:
		if distance >= pattern.min_range and distance <= pattern.max_range:
			candidates.append(pattern)
	if candidates.is_empty():
		return null
	if candidates.size() > 1 and pattern_streak >= MAX_PATTERN_STREAK:
		var others: Array[BossAttackPattern] = []
		for pattern in candidates:
			if pattern.id != last_pattern_id:
				others.append(pattern)
		if not others.is_empty():
			candidates = others
	var total := 0.0
	for pattern in candidates:
		total += pattern.weight
	var roll := behavior_rng.randf() * total
	for pattern in candidates:
		roll -= pattern.weight
		if roll <= 0.0:
			return pattern
	return candidates[candidates.size() - 1]


func _start_windup(pattern: BossAttackPattern, to_player: Vector3) -> void:
	# SNAPSHOT everything the attack will use, then telegraph it.
	active_pattern = pattern
	windup_seconds = pattern.get_windup_seconds()
	aim_origin = global_position
	var direction := Vector3(to_player.x, 0.0, to_player.z)
	if direction.length_squared() < 0.0001:
		direction = facing
	aim_direction = direction.normalized()
	facing = aim_direction
	charge_travelled = 0.0
	charge_distance_snapshot = -1.0
	if pattern.kind == BossAttackPattern.Kind.CHARGE:
		# End the lane at the wall (see BOUNDED ROOMS).
		var free_distance := AreaBounds.distance_to_wall(arena_bounds, aim_origin, aim_direction)
		var body_radius := definition.radius if definition != null else 0.45
		charge_distance_snapshot = clampf(free_distance - body_radius - 0.1, 0.0, pattern.charge_distance)
	pulse_positions.clear()
	if pattern.id == last_pattern_id:
		pattern_streak += 1
	else:
		pattern_streak = 1
		last_pattern_id = pattern.id
	if pattern.kind == BossAttackPattern.Kind.SLAM:
		slam_center = aim_origin
		# The hazards' WARNING phase is the telegraph; the HazardField places
		# them at the player's ground height, outside this physics callback.
		if pattern.slam_hazard != null:
			hazard_requested.emit(pattern.slam_hazard, slam_center)
		if pattern.pulse_hazard != null and pattern.pulse_count > 0:
			var start_angle := behavior_rng.randf() * TAU
			for index in range(pattern.pulse_count):
				var angle := start_angle + TAU * float(index) / float(pattern.pulse_count)
				var spot := slam_center + Vector3(cos(angle), 0.0, sin(angle)) * pattern.pulse_ring_radius
				pulse_positions.append(spot)
				hazard_requested.emit(pattern.pulse_hazard, spot)
	_set_state(BossState.WINDUP)


func _attack_velocity(delta: float) -> Vector3:
	if active_pattern == null:
		_set_state(BossState.RECOVERY)
		return Vector3.ZERO
	if active_pattern.kind == BossAttackPattern.Kind.CHARGE:
		# Straight along the snapshot; the final step is shortened so the
		# sprint covers exactly charge_distance (never past the lane).
		var remaining := maxf(0.0, get_charge_distance() - charge_travelled)
		var speed := active_pattern.charge_speed
		if delta > 0.0:
			speed = minf(speed, remaining / delta)
		charge_travelled += speed * delta
		return aim_direction * speed
	# SLAM: planted while the discs fire.
	if state_time >= active_pattern.attack_seconds:
		_set_state(BossState.RECOVERY)
	return Vector3.ZERO


func _after_move(_delta: float) -> void:
	# Charge bookkeeping (nominal distance, so the path length is bounded by
	# charge_distance even if something slowed the body) and body facing.
	if state == BossState.ATTACK and active_pattern != null \
			and active_pattern.kind == BossAttackPattern.Kind.CHARGE:
		if charge_travelled >= get_charge_distance() - 0.001 or is_on_wall() \
				or state_time >= active_pattern.get_charge_seconds() + CHARGE_TIME_MARGIN:
			_set_state(BossState.RECOVERY)
	_face(facing)


func _recovery_seconds() -> float:
	if active_pattern == null:
		return 0.5
	return active_pattern.recovery_seconds * recovery_scale


func _set_state(next: BossState) -> void:
	# The only place the state changes. Entry effects (lane, sounds, glow,
	# collision, timers) live here so every path into a state looks the same.
	if next == state or state == BossState.DEATH:
		return
	var previous := state
	state = next
	state_time = 0.0
	state_history.append(next)
	if state_history.size() > STATE_HISTORY_LIMIT:
		state_history.remove_at(0)
	match next:
		BossState.APPROACH:
			if previous == BossState.RECOVERY and active_pattern != null:
				cooldown_remaining = active_pattern.cooldown_seconds * recovery_scale
			elif previous == BossState.EMERGE:
				cooldown_remaining = maxf(cooldown_remaining, boss.first_attack_delay)
				_update_rise_visual(1.0)
			active_pattern = null
			charge_distance_snapshot = -1.0
			far_time = 0.0
			_hide_lane()
			_reset_pose()
		BossState.WINDUP:
			windups_started += 1
			last_windup_seconds = windup_seconds
			# Nothing may push the body off its marked lane from now on.
			knockback_velocity = Vector3.ZERO
			_on_windup_entered()
		BossState.ATTACK:
			attacks_by_id[active_pattern.id] = int(attacks_by_id.get(active_pattern.id, 0)) + 1
			charge_travelled = 0.0
			GameAudio.play_sfx(active_pattern.attack_sound)
			_update_attack_pose()
		BossState.RECOVERY:
			_hide_lane()
			_reset_pose()
		BossState.BURROW:
			relocations += 1
			_hide_lane()
			_reset_pose()
			_set_tangible(false)
			GameAudio.play_sfx(boss.burrow_sound)
		BossState.HIDDEN:
			if body_root != null:
				body_root.visible = false
			relocation_pending = true
			relocation_requested.emit(self)
		BossState.DEATH:
			_hide_lane()
	refresh_base_emission()


func _on_windup_entered() -> void:
	# Override hook for subclasses (behaviour unchanged for this boss): the visible and
	# audible telegraph of a freshly entered WINDUP. The Thirsting Saint
	# overrides it to show its harmless reflections FIRST and to defer this
	# lane/cue until its strike tell begins.
	if active_pattern.kind == BossAttackPattern.Kind.CHARGE:
		_show_lane()
	GameAudio.play_sfx(active_pattern.telegraph_sound)


func _enter_emerge() -> void:
	# Shared by the first arrival and every re-emergence.
	emergences += 1
	_set_tangible(true)
	if body_root != null:
		body_root.visible = true
	_update_rise_visual(0.0)
	GameAudio.play_sfx(boss.emerge_sound)


func emerge_at(point: Vector3) -> bool:
	# Called by BossDirector after the relocation warning. Returns false if
	# the boss is not waiting for one (stale call).
	if is_dead or state != BossState.HIDDEN:
		return false
	global_position = point
	relocation_pending = false
	far_time = 0.0
	visible_time = 0.0
	state = BossState.EMERGE
	state_time = 0.0
	state_history.append(BossState.EMERGE)
	if state_history.size() > STATE_HISTORY_LIMIT:
		state_history.remove_at(0)
	_enter_emerge()
	refresh_base_emission()
	return true


func _set_tangible(value: bool) -> void:
	# Underground: no hit layer (bullet rays skip it). The body bits follow
	# the shared hooks below (enemy.gd BODY COLLISIONS).
	_tangible = value
	_refresh_body_collision()


func is_hit_layer_enabled() -> bool:
	return _tangible


func is_grounded() -> bool:
	# Fully present only: while rising, sinking or hidden the boss never
	# blocks or shoves the player or any other body (EMERGE stays shootable).
	return state == BossState.APPROACH or state == BossState.WINDUP \
		or state == BossState.ATTACK or state == BossState.RECOVERY


func _passes_enemy_bodies() -> bool:
	# A committed CHARGE follows its marked lane through ordinary enemies;
	# walls and the player still stop it (is_on_wall ends the sprint).
	return state == BossState.ATTACK and active_pattern != null \
		and active_pattern.kind == BossAttackPattern.Kind.CHARGE


func accepts_body_shove() -> bool:
	# Bosses are immovable by walking (data: resistance 1.0); this also keeps
	# telegraphs honest should a future boss be authored as pushable.
	return super() and (state == BossState.APPROACH or state == BossState.RECOVERY)


func apply_knockback(direction: Vector3, strength: float) -> void:
	# Reduced knockback (knockback_resistance in the definition) while
	# walking or recovering; ignored entirely during a telegraph/attack (the
	# snapshot must stay valid) and while emerging/underground.
	if state == BossState.APPROACH or state == BossState.RECOVERY:
		super(direction, strength)
		return
	knockback_ignored += 1


func take_hit(damage: float = 1.0, from_bleed: bool = false) -> bool:
	# Underground the boss cannot be damaged.
	if not can_take_damage():
		return false
	return super(damage, from_bleed)


func _update_bleed(delta: float) -> void:
	# Bleed stacks PAUSE while the boss is underground (instead of ticking
	# into an intangible body and being lost) and resume when it is back.
	if not can_take_damage():
		return
	super(delta)


func _on_death() -> void:
	# Runs once, right after is_dead was set by take_hit().
	_set_state(BossState.DEATH)


func _play_hit_feedback(lethal: bool, flash_color: Color = Color.WHITE) -> void:
	# Non-lethal hits keep the shared white flash. The lethal one gets a
	# slow, readable collapse instead of the 0.08 s squash of small enemies.
	# The tween is node-bound: it pauses with the tree and dies with the scene.
	if not lethal:
		super(lethal, flash_color)
		return
	if hit_tween != null and hit_tween.is_valid():
		hit_tween.kill()
	hit_material.emission_enabled = true
	hit_material.emission = Color(1.0, 0.95, 0.8)
	hit_material.emission_energy_multiplier = 3.0
	hit_tween = create_tween()
	var target: Node3D = visual_root if visual_root != null else mesh
	hit_tween.set_parallel(true)
	hit_tween.tween_property(target, "scale", Vector3(1.4, 0.25, 1.4), 1.1).set_ease(Tween.EASE_IN)
	hit_tween.tween_property(target, "position:y", -0.6, 1.1).set_ease(Tween.EASE_IN)
	hit_tween.tween_property(hit_material, "emission_energy_multiplier", 0.0, 1.1)
	hit_tween.set_parallel(false)
	hit_tween.tween_callback(queue_free)


func _base_glow() -> Dictionary:
	# Telegraph/attack orange > recovery purple > elite/carrier (never set
	# for a boss) > none. See EMISSION LAYERS in enemy.gd.
	if state == BossState.WINDUP or state == BossState.ATTACK:
		return {"color": TELEGRAPH_GLOW, "energy": 1.6}
	if state == BossState.RECOVERY:
		return {"color": RECOVERY_GLOW, "energy": 0.7}
	return super()


func _is_on_screen() -> bool:
	if screen_check_override >= 0:
		return screen_check_override == 1
	if not is_inside_tree() or state == BossState.HIDDEN:
		return false
	var camera := get_viewport().get_camera_3d()
	if camera == null or not camera.is_inside_tree():
		return false
	var point := global_position + Vector3.UP * 1.4
	if camera.is_position_behind(point):
		return false
	var rect := get_viewport().get_visible_rect().grow(-boss.screen_margin)
	return rect.has_point(camera.unproject_position(point))


# ----------------------------------------------------------------- visuals --

func _face(direction: Vector3) -> void:
	direction.y = 0.0
	if body_root == null or direction.length_squared() < 0.01:
		return
	body_root.rotation.y = atan2(-direction.x, -direction.z)


func _update_rise_visual(progress: float) -> void:
	# 0 = fully underground, 1 = standing. Visual only (the hitbox does not
	# move), which is why EMERGE/BURROW are harmless.
	if body_root == null or is_dead:
		return
	var p := clampf(progress, 0.0, 1.0)
	body_root.position.y = lerpf(-_body_height * 0.9, 0.0, p)


func _update_windup_visual(progress: float) -> void:
	# Charge: lean forward and paw; slam: raise both club arms high. The lane
	# fill is the precise countdown; the pose is the readable silhouette.
	if active_pattern == null or body_root == null:
		return
	if active_pattern.kind == BossAttackPattern.Kind.CHARGE:
		body_root.rotation.x = -0.35 * progress
		_update_lane(progress)
		for pivot in arm_pivots:
			pivot.rotation.x = 0.6 * progress
	else:
		body_root.rotation.x = 0.15 * progress
		for pivot in arm_pivots:
			pivot.rotation.x = -2.4 * progress


func _update_attack_pose() -> void:
	if body_root == null or active_pattern == null:
		return
	if active_pattern.kind == BossAttackPattern.Kind.SLAM:
		# Arms smashed down into the sand.
		body_root.rotation.x = -0.3
		for pivot in arm_pivots:
			pivot.rotation.x = 0.9
	else:
		body_root.rotation.x = -0.45


func _reset_pose() -> void:
	if body_root == null:
		return
	body_root.rotation.x = 0.0
	for pivot in arm_pivots:
		pivot.rotation.x = 0.0


func _build_body_visual(radius: float, height: float, _color: Color) -> void:
	# Hide the capsule and build a hunched brute facing -Z. Skin parts share
	# hit_material (hit flash, death collapse); bones, eyes and pustules have
	# their own materials and keep their colour.
	mesh.visible = false
	_body_height = height
	body_root = Node3D.new()
	body_root.name = "AbominationBody"
	add_child(body_root)
	visual_root = body_root
	var s := radius / 1.1
	# Body GEOMETRY is shared (SharedGeometry, immutable; the same exact
	# sizes as before): the rise/sink, lean, arm swings and the death collapse
	# are NODE transforms, and every material stays private. The charge lane
	# (_build_lane) stays PRIVATE because _show_lane() resizes it.
	# [mesh, position, rotation] for the skin: legs, hips, torso, back hump,
	# low head and jaw.
	var skin_parts := [
		[SharedGeometry.box(Vector3(0.55, 1.1, 0.6) * s), Vector3(0.5, 0.55, 0.1) * s, Vector3.ZERO],
		[SharedGeometry.box(Vector3(0.55, 1.1, 0.6) * s), Vector3(-0.5, 0.55, 0.1) * s, Vector3.ZERO],
		[SharedGeometry.box(Vector3(1.4, 0.55, 0.9) * s), Vector3(0.0, 1.25, 0.05) * s, Vector3.ZERO],
		[SharedGeometry.box(Vector3(2.0, 1.25, 1.35) * s), Vector3(0.0, 1.95, -0.1) * s, Vector3(0.35, 0.0, 0.0)],
		[SharedGeometry.ball(0.85 * s), Vector3(0.0, 2.55, 0.35) * s, Vector3.ZERO],
		[SharedGeometry.box(Vector3(0.65, 0.55, 0.65) * s), Vector3(0.0, 2.3, -0.95) * s, Vector3.ZERO],
		[SharedGeometry.box(Vector3(0.55, 0.22, 0.55) * s), Vector3(0.0, 2.0, -1.05) * s, Vector3(0.25, 0.0, 0.0)],
	]
	for part in skin_parts:
		_add_part(body_root, part[0], part[1], part[2], hit_material)
	# Two long club arms on shoulder pivots, knuckles dragging in the sand.
	for side in [-1.0, 1.0]:
		var pivot := Node3D.new()
		pivot.position = Vector3(1.2 * side, 2.35, -0.2) * s
		body_root.add_child(pivot)
		arm_pivots.append(pivot)
		_add_part(pivot, SharedGeometry.box(Vector3(0.48, 1.15, 0.48) * s), Vector3(0.1 * side, -0.55, 0.0) * s,
			Vector3(0.0, 0.0, 0.18 * side), hit_material)
		_add_part(pivot, SharedGeometry.box(Vector3(0.75, 1.0, 0.75) * s), Vector3(0.2 * side, -1.6, -0.15) * s,
			Vector3.ZERO, hit_material)
	# Bone spikes along the hump.
	var bone := _flat_material(BONE_COLOR)
	var spike := SharedGeometry.prism(Vector3(0.22, 0.55, 0.22) * s)
	for index in range(4):
		_add_part(body_root, spike, Vector3(0.0, 3.05 - 0.12 * float(index), 0.55 - 0.32 * float(index)) * s,
			Vector3(-0.3, 0.0, 0.0), bone)
	# Glowing eyes and infected pustules (do not flash with the skin).
	var eye := _flat_material(EYE_COLOR)
	for side in [-1.0, 1.0]:
		_add_part(body_root, SharedGeometry.box(Vector3(0.12, 0.08, 0.05) * s), Vector3(0.17 * side, 2.38, -1.28) * s,
			Vector3.ZERO, eye)
	var pustule := _flat_material(SKIN_SPOT_COLOR)
	var spots := [Vector3(0.85, 2.5, -0.35), Vector3(-0.9, 2.3, -0.2), Vector3(0.45, 2.9, 0.2),
		Vector3(-0.35, 2.75, 0.55), Vector3(0.7, 1.7, -0.75)]
	for spot in spots:
		_add_part(body_root, SharedGeometry.ball(0.14 * s), spot * s, Vector3.ZERO, pustule)


# PRIVATE (unshared, resizable) primitives. Body parts above use the shared
# SharedGeometry cache instead; keep these for anything written at runtime.
static func _box(size: Vector3) -> BoxMesh:
	var box := BoxMesh.new()
	box.size = size
	return box


static func _sphere(radius_value: float) -> SphereMesh:
	var sphere := SphereMesh.new()
	sphere.radius = radius_value
	sphere.height = radius_value * 2.0
	return sphere


static func _flat_material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	return material


func _add_part(parent: Node3D, shape: PrimitiveMesh, position_value: Vector3, rotation_value: Vector3,
		material: Material) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.mesh = shape
	part.material_override = material
	part.position = position_value
	part.rotation = rotation_value
	parent.add_child(part)
	return part


func _build_lane() -> void:
	# Ground telegraph for the CHARGE. It marks every position of the
	# player's CENTRE at which the moving body would bite (the same
	# "centre inside the marker" convention as the hazard discs): the body's
	# contact capsule (radius + 0.05) PLUS the player's capsule radius
	# (0.45 m), i.e. half-width 1.6 m for the shipped boss, along the whole
	# sweep including both rounded ends (charge_distance + 2 x half-width).
	# A player whose centre stays outside the lane cannot be bitten by the
	# charge. A brighter fill grows from the boss to the far end during the
	# windup. top_level: world-anchored, freed with the boss.
	lane_material = StandardMaterial3D.new()
	lane_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lane_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	lane_material.albedo_color = Color(LANE_COLOR.r, LANE_COLOR.g, LANE_COLOR.b, 0.28)
	lane = MeshInstance3D.new()
	lane.name = "ChargeLane"
	lane.top_level = true
	lane.mesh = BoxMesh.new()
	lane.material_override = lane_material
	lane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	lane.visible = false
	add_child(lane)
	lane_fill_material = StandardMaterial3D.new()
	lane_fill_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lane_fill_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	lane_fill_material.albedo_color = Color(LANE_COLOR.r, LANE_COLOR.g, LANE_COLOR.b, 0.6)
	lane_fill = MeshInstance3D.new()
	lane_fill.mesh = BoxMesh.new()
	lane_fill.material_override = lane_fill_material
	lane_fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	lane.add_child(lane_fill)


func get_lane_half_width() -> float:
	# Half the marked lane width (see _build_lane): contact capsule radius
	# (definition radius + 0.05, enemy.gd) + the player's capsule radius.
	var radius := definition.radius if definition != null else 0.45
	return radius + 0.05 + get_player_radius()


func get_player_radius() -> float:
	# The live player's capsule radius (0.45 m in player.tscn), read from
	# its collision shape so the marker follows any future resize.
	if is_instance_valid(player):
		var shape_node := player.get_node_or_null("CollisionShape3D") as CollisionShape3D
		if shape_node != null and shape_node.shape is CapsuleShape3D:
			return (shape_node.shape as CapsuleShape3D).radius
	return 0.45


func get_lane_length() -> float:
	if active_pattern == null:
		return 0.0
	return get_charge_distance() + 2.0 * get_lane_half_width()


func _show_lane() -> void:
	if lane == null or active_pattern == null:
		return
	var width := get_lane_half_width() * 2.0
	var length := get_lane_length()
	(lane.mesh as BoxMesh).size = Vector3(width, 0.03, length)
	(lane_fill.mesh as BoxMesh).size = Vector3(width * 0.6, 0.035, length)
	# Centre: halfway along the sprint. Local -Z points along the sprint, so
	# the start (behind the boss's back edge) is at local z = +length / 2.
	var center := aim_origin + aim_direction * (get_charge_distance() * 0.5)
	var ground_y := player.global_position.y if is_instance_valid(player) else aim_origin.y
	lane.global_position = Vector3(center.x, ground_y + 0.07, center.z)
	lane.global_rotation = Vector3(0.0, atan2(-aim_direction.x, -aim_direction.z), 0.0)
	lane.visible = true
	_update_lane(0.0)


func _update_lane(progress: float) -> void:
	if lane == null or lane_fill == null or not lane.visible:
		return
	var length := get_lane_length()
	var p := clampf(progress, 0.02, 1.0)
	lane_fill.scale = Vector3(1.0, 1.0, p)
	lane_fill.position = Vector3(0.0, 0.0, length * 0.5 - length * p * 0.5)
	lane_material.albedo_color.a = 0.24 + 0.3 * progress


func _hide_lane() -> void:
	if lane != null:
		lane.visible = false


func _ground_shadow_visible() -> bool:
	return state != BossState.HIDDEN


func _allows_crowd_rest() -> bool:
	# Phase/charge motion and attack bookkeeping always resolve at full rate.
	return false
