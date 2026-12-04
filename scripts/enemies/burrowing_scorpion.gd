extends "res://scripts/enemies/specialist_enemy.gd"

# ---------------------------------------------------------------------------
# Burrowing Scorpion: an armoured desert scorpion that tunnels under the sand
# and erupts beneath the spot where the player stood.
#
# WHY THIS ENEMY EXISTS
# It punishes standing still at mid range and rewards reading the ground: a
# marked circle appears the moment it digs in, a sand mound and a dust trail
# show it travelling, and nothing can hurt until it has fully surfaced.
#
# STATE MACHINE (one enum, one _set_state() boundary)
#   SURFACE  walks at movement_speed. Hittable; body contact infects like any
#            zombie. It digs in only when ALL hold: the cooldown elapsed, the
#            player is between burrow_min_distance and burrow_max_distance,
#            it has been ON SCREEN for min_visible_seconds, and the run's
#            SpecialistAttackBudget grants a slot.
#   BURROW   the emerge point (the player's position NOW, at most
#            max_tunnel_distance away) is FIXED and its circle shown. Sinks for
#            burrow_seconds. Untargetable, harmless.
#   TUNNEL   travels straight to the emerge point at tunnel_speed. A sand
#            mound moves with it and leaves a dust trail. Untargetable,
#            harmless.
#   WARNING  waits beneath the fixed point; the circle fills for
#            warning_seconds and a rumble plays. Untargetable, harmless.
#   EMERGE   rises for emerge_seconds. Hittable, HARMLESS.
#   WINDUP   tail cocked for windup_seconds. Hittable, harmless.
#   STRIKE   the marked circle infects for strike_seconds (the run's
#            ordinary contact judge).
#   RECOVER  tail down, dazed (gold glow): hittable and harmless for
#            recovery_seconds, then SURFACE; the next burrow waits
#            cooldown_seconds.
#   DEATH    terminal; entered once from a REAL death.
# BOUNDED HIDING: BURROW + TUNNEL + WARNING never exceed max_hidden_seconds.
# Tunnel travel is interpolated (it cannot get stuck), so the bound is a pure
# safety net: if it were ever reached, the scorpion surfaces where it is and
# SKIPS its strike (no unwarned hit, never a lock).
#
# UNTARGETABLE WHILE BURIED (shared policy, see specialist_enemy.gd)
# Bullets pass without spending pierce, ricochets and the Scythe ignore it,
# bleed ticks pause and resume after it surfaces, knockback is ignored.
# Despawn, travel clean-up and cap replacement free it silently and release
# its budget slot.
# ---------------------------------------------------------------------------

enum ScorpionState { SURFACE, BURROW, TUNNEL, WARNING, EMERGE, WINDUP, STRIKE, RECOVER, DEATH }

const STRIKE_GLOW := Color(1.0, 0.45, 0.08)
const MARKER_COLOR := Color(1.0, 0.72, 0.15)
const SAND_COLOR := Color(0.78, 0.64, 0.4)
const DARK_CHITIN := Color(0.32, 0.22, 0.12)
const EYE_COLOR := Color(1.0, 0.2, 0.12)
const BURIED_DEPTH := 1.1
const DUST_COUNT := 8
const DUST_INTERVAL := 0.12
const DUST_LIFETIME := 0.9

var burrow: BurrowAttack
var state: ScorpionState = ScorpionState.SURFACE
var tunnel_origin := Vector3.ZERO
var tunnel_seconds: float = 0.2
# Active seconds spent buried during the current attack (see BOUNDED HIDING).
var hidden_time: float = 0.0
var skip_strike := false
var facing := Vector3(0.0, 0.0, -1.0)
# Diagnostics for validation (never read by gameplay).
var state_history: Array[int] = [ScorpionState.SURFACE]
var burrows_started: int = 0
var emergences: int = 0
var forced_surfacings: int = 0
var recoveries: int = 0
var max_hidden_observed: float = 0.0

var body_root: Node3D
var _tail_pivot: Node3D
var _claws: Array[Node3D] = []
var _mound: MeshInstance3D
var _dust: Array[MeshInstance3D] = []
var _dust_age: Array[float] = []
var _dust_index: int = 0
var _dust_timer: float = 0.0
var _dust_material: StandardMaterial3D


func _ready() -> void:
	super()
	burrow = special as BurrowAttack
	_build_trace()
	_update_visuals(0.0)


func _default_attack() -> SpecialistAttack:
	return BurrowAttack.new()


# --------------------------------------------------------------- policy --

func is_buried() -> bool:
	return state == ScorpionState.BURROW or state == ScorpionState.TUNNEL or state == ScorpionState.WARNING


func is_targetable() -> bool:
	return not is_buried() and state != ScorpionState.DEATH


func is_grounded() -> bool:
	# BODY COLLISIONS (enemy.gd): solid whenever it is above the sand; while
	# buried (BURROW, TUNNEL, WARNING) it never blocks the player or others.
	return not is_buried()


func is_striking() -> bool:
	return state == ScorpionState.STRIKE


func is_body_harmful() -> bool:
	return state == ScorpionState.SURFACE


func accepts_knockback() -> bool:
	return state == ScorpionState.SURFACE or state == ScorpionState.RECOVER


func get_specialist_state_name() -> String:
	return String(ScorpionState.keys()[state])


# -------------------------------------------------------------- behavior --

func _behavior_velocity(delta: float, to_player: Vector3) -> Vector3:
	# Called by Enemy._physics_process (never while paused).
	tick_clocks(delta)
	if is_buried():
		hidden_time += delta
		max_hidden_observed = maxf(max_hidden_observed, hidden_time)
		if hidden_time > burrow.max_hidden_seconds:
			_force_surface()
			return Vector3.ZERO
	var distance := to_player.length()
	match state:
		ScorpionState.SURFACE:
			if try_begin_burrow(distance):
				_start_burrow(to_player)
				return Vector3.ZERO
			if distance > 0.001:
				facing = to_player / distance
			return to_player.normalized() * movement_speed
		ScorpionState.BURROW:
			if state_time >= burrow.burrow_seconds:
				_set_state(ScorpionState.TUNNEL)
		ScorpionState.WARNING:
			update_marker(state_time / burrow.warning_seconds)
			if state_time >= burrow.warning_seconds:
				_set_state(ScorpionState.EMERGE)
		ScorpionState.EMERGE:
			if state_time >= burrow.emerge_seconds:
				if skip_strike:
					_set_state(ScorpionState.RECOVER)
				else:
					_set_state(ScorpionState.WINDUP)
		ScorpionState.WINDUP:
			if state_time >= burrow.windup_seconds:
				_set_state(ScorpionState.STRIKE)
		ScorpionState.STRIKE:
			if state_time >= burrow.strike_seconds:
				_set_state(ScorpionState.RECOVER)
		ScorpionState.RECOVER:
			if state_time >= burrow.recovery_seconds:
				_set_state(ScorpionState.SURFACE)
	return Vector3.ZERO


func _after_move(delta: float) -> void:
	# Underground travel is interpolated along the committed line.
	if state == ScorpionState.TUNNEL:
		var progress := clampf(state_time / tunnel_seconds, 0.0, 1.0)
		var point := tunnel_origin.lerp(strike_center, progress)
		global_position = Vector3(point.x, tunnel_origin.y, point.z)
		velocity = Vector3.ZERO
		if progress >= 1.0:
			_set_state(ScorpionState.WARNING)
	_update_visuals(delta)


func try_begin_burrow(distance: float) -> bool:
	# The fairness gate (see SURFACE); the budget slot is checked last.
	if is_dead or state != ScorpionState.SURFACE or cooldown_remaining > 0.0:
		return false
	if distance < burrow.burrow_min_distance or distance > burrow.burrow_max_distance:
		return false
	if visible_time < burrow.min_visible_seconds:
		return false
	return reserve_attack_slot()


func _start_burrow(to_player: Vector3) -> void:
	# Snapshot the emerge point NOW; it never follows the player.
	var origin := global_position
	var offset := Vector3(to_player.x, 0.0, to_player.z)
	if offset.length() > burrow.max_tunnel_distance:
		offset = offset.normalized() * burrow.max_tunnel_distance
	tunnel_origin = origin
	strike_center = Vector3(origin.x + offset.x, origin.y, origin.z + offset.z)
	tunnel_seconds = burrow.get_tunnel_seconds(offset.length())
	hidden_time = 0.0
	skip_strike = false
	if offset.length_squared() > 0.0001:
		facing = offset.normalized()
	_set_state(ScorpionState.BURROW)


func _force_surface() -> void:
	# Safety exit of BOUNDED HIDING: surface here, without a strike.
	forced_surfacings += 1
	skip_strike = true
	hide_marker()
	_set_state(ScorpionState.EMERGE)


func _set_state(next: ScorpionState) -> void:
	# The only place the state changes; entry effects live here.
	if next == state or (is_dead and next != ScorpionState.DEATH):
		return
	state = next
	state_time = 0.0
	record_state(state_history, int(next))
	match next:
		ScorpionState.BURROW:
			attacks_started += 1
			burrows_started += 1
			show_marker(MARKER_COLOR)
			update_marker(0.0)
			GameAudio.play_sfx(burrow.burrow_sound)
		ScorpionState.WARNING:
			GameAudio.play_sfx(definition.telegraph_sound)
		ScorpionState.EMERGE:
			emergences += 1
			hidden_time = 0.0
			_face_player()
			GameAudio.play_sfx(burrow.emerge_sound)
		ScorpionState.WINDUP:
			update_marker(1.0)
			GameAudio.play_sfx(definition.attack_sound)
		ScorpionState.STRIKE:
			strikes += 1
			flash_marker()
			GameAudio.play_sfx(burrow.strike_sound)
		ScorpionState.RECOVER:
			recoveries += 1
			hide_marker()
			release_attack_slot()
		ScorpionState.SURFACE:
			hide_marker()
			release_attack_slot()
			cooldown_remaining = burrow.cooldown_seconds
		ScorpionState.DEATH:
			hide_marker()
			release_attack_slot()
	refresh_base_emission()


func _face_player() -> void:
	if not is_instance_valid(player):
		return
	var to_player := player.global_position - global_position
	to_player.y = 0.0
	if to_player.length_squared() > 0.0001:
		facing = to_player.normalized()


func _on_death() -> void:
	super()
	_set_state(ScorpionState.DEATH)


func _base_glow() -> Dictionary:
	if state == ScorpionState.WINDUP or state == ScorpionState.STRIKE:
		return {"color": STRIKE_GLOW, "energy": 1.3}
	if state == ScorpionState.RECOVER:
		return {"color": RECOVERY_GLOW, "energy": RECOVERY_GLOW_ENERGY}
	return super()


# --------------------------------------------------------------- visuals --

func get_body_depth() -> float:
	# How far the body is sunk into the sand for the current state.
	if burrow == null:
		return 0.0
	match state:
		ScorpionState.BURROW:
			return -BURIED_DEPTH * clampf(state_time / burrow.burrow_seconds, 0.0, 1.0)
		ScorpionState.TUNNEL, ScorpionState.WARNING:
			return -BURIED_DEPTH
		ScorpionState.EMERGE:
			return -BURIED_DEPTH * (1.0 - clampf(state_time / burrow.emerge_seconds, 0.0, 1.0))
	return 0.0


func _update_visuals(delta: float) -> void:
	if body_root == null or is_dead:
		return
	body_root.position.y = get_body_depth()
	body_root.visible = state != ScorpionState.TUNNEL and state != ScorpionState.WARNING
	face_towards(body_root, facing)
	# Tail: resting curl, cocked back, stinging forward, drooped when dazed.
	var tail := 0.0
	match state:
		ScorpionState.SURFACE:
			tail = sin(_anim_clock * 2.5) * 0.06
		ScorpionState.WINDUP:
			tail = 0.32 + sin(_anim_clock * 30.0) * 0.04
		ScorpionState.STRIKE:
			tail = -0.6
		ScorpionState.RECOVER:
			tail = 0.95
	if _tail_pivot != null:
		_tail_pivot.rotation.x = tail
	var pinch := 0.25 + sin(_anim_clock * 6.0) * 0.2 if state == ScorpionState.SURFACE else 0.1
	for index in range(_claws.size()):
		_claws[index].rotation.y = pinch * (1.0 if index == 0 else -1.0)
	# Sand trace: a mound while sinking, travelling and waiting.
	if _mound != null:
		var buried := is_buried() or (state == ScorpionState.EMERGE and state_time < burrow.emerge_seconds * 0.6)
		_mound.visible = buried and not (state == ScorpionState.BURROW and state_time < burrow.burrow_seconds * 0.3)
		var shake := sin(_anim_clock * 40.0) * 0.06 if state == ScorpionState.WARNING else 0.0
		_mound.position = Vector3(shake, 0.06, 0.0)
	_update_dust(delta)


func _update_dust(delta: float) -> void:
	# A short trail of dust puffs behind the travelling mound (pooled nodes,
	# never more than DUST_COUNT).
	if _dust.is_empty() or delta <= 0.0:
		return
	if state == ScorpionState.TUNNEL:
		_dust_timer -= delta
		if _dust_timer <= 0.0:
			_dust_timer = DUST_INTERVAL
			var puff := _dust[_dust_index]
			_dust_age[_dust_index] = 0.0
			puff.global_position = Vector3(global_position.x, global_position.y + 0.04, global_position.z)
			puff.visible = true
			_dust_index = (_dust_index + 1) % _dust.size()
	for index in range(_dust.size()):
		if not _dust[index].visible:
			continue
		_dust_age[index] += delta
		var life := clampf(1.0 - _dust_age[index] / DUST_LIFETIME, 0.0, 1.0)
		_dust[index].scale = Vector3(0.4 + life * 0.6, 1.0, 0.4 + life * 0.6)
		if life <= 0.0:
			_dust[index].visible = false


func _build_body_visual(_radius: float, _height: float, _color: Color) -> void:
	# A code-built scorpion facing -Z: carapace, three abdomen segments, a
	# five-segment tail arching over the back with a hooked sting, two big
	# pincers and eight legs. Chitin parts share hit_material.
	mesh.visible = false
	body_root = Node3D.new()
	body_root.name = "ScorpionBody"
	add_child(body_root)
	visual_root = body_root
	var dark := make_material(DARK_CHITIN)
	var eye_material := make_material(EYE_COLOR, true)
	# Body GEOMETRY is shared (SharedGeometry, immutable): sinking, the tail
	# curl, the pinching claws and the death squash are NODE transforms.
	# Every material here stays private.
	add_part(body_root, SharedGeometry.box(Vector3(0.66, 0.26, 0.62)), Vector3(0.0, 0.36, -0.28), hit_material)
	for index in range(3):
		var width := 0.62 - 0.08 * float(index)
		add_part(body_root, SharedGeometry.box(Vector3(width, 0.22, 0.3)), Vector3(0.0, 0.34, 0.12 + 0.3 * float(index)), hit_material)
		add_part(body_root, SharedGeometry.box(Vector3(width + 0.02, 0.04, 0.05)), Vector3(0.0, 0.46, 0.25 + 0.3 * float(index)), dark)
	_tail_pivot = Node3D.new()
	_tail_pivot.name = "Tail"
	_tail_pivot.position = Vector3(0.0, 0.4, 0.8)
	body_root.add_child(_tail_pivot)
	var segments := [Vector3(0.0, 0.1, 0.16), Vector3(0.0, 0.3, 0.26), Vector3(0.0, 0.52, 0.24),
		Vector3(0.0, 0.7, 0.1), Vector3(0.0, 0.8, -0.1)]
	for index in range(segments.size()):
		var size := 0.2 - 0.02 * float(index)
		add_part(_tail_pivot, SharedGeometry.box(Vector3(size, size, size + 0.06)), segments[index], hit_material)
	var sting_part := add_part(_tail_pivot, SharedGeometry.prism(Vector3(0.12, 0.26, 0.12)), Vector3(0.0, 0.72, -0.3), dark)
	sting_part.rotation.x = -PI * 0.75
	for side in [-1.0, 1.0]:
		var arm := Node3D.new()
		arm.name = "Claw"
		arm.position = Vector3(0.26 * side, 0.36, -0.56)
		body_root.add_child(arm)
		add_part(arm, SharedGeometry.box(Vector3(0.12, 0.1, 0.36)), Vector3(0.06 * side, 0.0, -0.18), hit_material)
		add_part(arm, SharedGeometry.box(Vector3(0.2, 0.12, 0.2)), Vector3(0.1 * side, 0.0, -0.42), hit_material)
		add_part(arm, SharedGeometry.box(Vector3(0.06, 0.08, 0.26)), Vector3(0.16 * side, 0.0, -0.62), dark)
		add_part(arm, SharedGeometry.box(Vector3(0.06, 0.08, 0.22)), Vector3(0.04 * side, 0.0, -0.6), dark)
		_claws.append(arm)
		for leg in range(4):
			var part := add_part(body_root, SharedGeometry.box(Vector3(0.42, 0.05, 0.06)),
				Vector3(0.42 * side, 0.2, -0.36 + 0.2 * float(leg)), dark)
			part.rotation.z = -0.55 * side
		add_part(body_root, SharedGeometry.box(Vector3(0.05, 0.05, 0.04)), Vector3(0.09 * side, 0.5, -0.56), eye_material)


func _build_trace() -> void:
	# The sand mound (on the root, so it travels with the hidden body) and a
	# pooled dust trail (top_level, world anchored, freed with the enemy).
	# Mound and dust GEOMETRY is shared (immutable): the shake, the puff
	# shrink and visibility are NODE changes; the materials stay private.
	var sand := make_material(SAND_COLOR)
	_mound = add_part(self, SharedGeometry.sphere(0.62, 0.34), Vector3(0.0, 0.06, 0.0), sand)
	_mound.name = "SandMound"
	_mound.visible = false
	_dust_material = make_material(Color(SAND_COLOR.r, SAND_COLOR.g, SAND_COLOR.b, 0.55), true)
	var disc := SharedGeometry.cylinder(0.32, 0.38, 0.05, 10)
	for index in range(DUST_COUNT):
		var puff := MeshInstance3D.new()
		puff.name = "Dust%d" % index
		puff.mesh = disc
		puff.material_override = _dust_material
		puff.top_level = true
		puff.visible = false
		puff.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(puff)
		_dust.append(puff)
		_dust_age.append(0.0)


func is_trace_visible() -> bool:
	return _mound != null and _mound.visible


func _ground_shadow_visible() -> bool:
	return not is_buried()


func _allows_crowd_rest() -> bool:
	# Phase/charge motion and attack bookkeeping always resolve at full rate.
	return false
