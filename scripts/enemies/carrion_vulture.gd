extends "res://scripts/enemies/specialist_enemy.gd"

# ---------------------------------------------------------------------------
# Carrion Vulture: an infected scavenger bird. It circles out of reach, marks
# a landing zone, dives, and is then stuck on the ground for a moment.
#
# WHY THIS ENEMY EXISTS
# Every other ordinary enemy can be shot at any time. The vulture teaches a
# timing rule: it is UNTOUCHABLE in the air, it only hurts where it lands,
# and it pays for every dive with a long grounded recovery. Step out of the
# circle, then punish it.
#
# STATE MACHINE (one enum, one _set_state() boundary, like the Jackal)
#   APPROACH  flies towards the player at movement_speed (airborne)
#   CIRCLE    orbits at DiveAttack.orbit_radius for a seeded time. A dive may
#             only start when ALL hold: the cooldown elapsed, the player is
#             within trigger_distance, the vulture has been ON SCREEN for
#             min_visible_seconds, and the run's SpecialistAttackBudget grants
#             a slot (at most max_concurrent vultures diving at once).
#   WARNING   hovers. The landing point is FIXED now (the player's position,
#             at most max_dive_distance away). A faint lane from the bird's
#             ground shadow to the landing point and a strike circle fill for
#             warning_seconds. A screech plays once.
#   DIVE      committed straight descent along the lane at dive_speed. The
#             shadow slides along the lane and shrinks as the bird drops.
#   STRIKE    lands: the marked circle infects for strike_seconds through the
#             run's ordinary contact judge (one hit, immunity, Sand Step,
#             cures first). This is the ONLY harmful phase.
#   RECOVER   grounded, dazed (gold glow), HITTABLE and HARMLESS for
#             recovery_seconds (1.9 s by default: about 9 Pistol shots, two
#             Shotgun blasts or two Scythe swings at base cadence).
#   ASCEND    lifts off (untargetable) for ascend_seconds, then CIRCLE; the
#             next dive waits cooldown_seconds from here.
#   DEATH     terminal; entered once from a REAL death (enemy.gd take_hit).
#
# HONEST AIRBORNE INVULNERABILITY
# The collision root never leaves the ground: only the code-built bird body
# (bird_root) is lifted, so the capsule stays in the shared Y = 0.9 weapon
# plane. While airborne, can_take_damage() is false: bullets skip it without
# spending pierce, ricochets ignore it, the Scythe skips it, bleed ticks
# PAUSE with their remaining ticks intact, knockback is ignored. The bird is
# visibly high above its ground shadow, so "it cannot be hit up there" reads
# at a glance. It never pushes or infects on incidental contact. Once landed
# (STRIKE, RECOVER) it is a light solid body (is_grounded(); data: Body group
# of carrion_vulture.tres) that a recovering bird lets the player shove a little.
#
# Despawn, travel clean-up and cap replacement free it silently (no kill, no
# XP, no drop) and release its budget slot in _exit_tree.
# ---------------------------------------------------------------------------

enum VultureState { APPROACH, CIRCLE, WARNING, DIVE, STRIKE, RECOVER, ASCEND, DEATH }

const WARNING_GLOW := Color(1.0, 0.36, 0.1)
const MARKER_COLOR := Color(1.0, 0.3, 0.12)
const LANE_COLOR := Color(1.0, 0.5, 0.18)
const HEAD_COLOR := Color(0.78, 0.36, 0.34)
const BEAK_COLOR := Color(0.93, 0.85, 0.62)
const RUFF_COLOR := Color(0.86, 0.83, 0.76)
const EYE_COLOR := Color(1.0, 0.86, 0.2)
const LANE_WIDTH := 0.55

var dive: DiveAttack
var state: VultureState = VultureState.APPROACH
var circle_duration: float = 1.8
# +1 or -1: orbit direction, chosen per circling phase.
var orbit_sign: float = 1.0
# Visual height of the body above its (grounded) collision root.
var altitude: float = 0.0
# The committed dive: start point on the ground, length and duration.
var dive_origin := Vector3.ZERO
var dive_distance: float = 0.0
var dive_seconds: float = 0.2
var facing := Vector3(0.0, 0.0, -1.0)
# Diagnostics for validation (never read by gameplay).
var state_history: Array[int] = [VultureState.APPROACH]
var dives_started: int = 0
var landings: int = 0
var recoveries: int = 0

var bird_root: Node3D
var _wing_left: Node3D
var _wing_right: Node3D
var _head: Node3D
var _shadow: MeshInstance3D
var _shadow_material: StandardMaterial3D
var _lane: MeshInstance3D
var _lane_material: StandardMaterial3D


func _ready() -> void:
	super()
	dive = special as DiveAttack
	orbit_sign = -1.0 if behavior_rng.randf() < 0.5 else 1.0
	circle_duration = behavior_rng.randf_range(dive.circle_time_min, dive.circle_time_max)
	altitude = dive.air_height
	_build_lane()
	_update_visuals()


func _default_attack() -> SpecialistAttack:
	return DiveAttack.new()


# --------------------------------------------------------------- policy --

func is_targetable() -> bool:
	return state == VultureState.STRIKE or state == VultureState.RECOVER


func is_striking() -> bool:
	return state == VultureState.STRIKE


func accepts_knockback() -> bool:
	return state == VultureState.RECOVER


func is_airborne() -> bool:
	return not is_targetable() and state != VultureState.DEATH


func is_grounded() -> bool:
	# BODY COLLISIONS (enemy.gd): only the landed bird is a solid body
	# (STRIKE, RECOVER). Airborne it never blocks the player or other bodies,
	# and the dive follows its committed lane untouched.
	return state == VultureState.STRIKE or state == VultureState.RECOVER


func get_specialist_state_name() -> String:
	return String(VultureState.keys()[state])


func _on_attack_requested() -> void:
	circle_duration = 0.0


# -------------------------------------------------------------- behavior --

func _behavior_velocity(delta: float, to_player: Vector3) -> Vector3:
	# Called by Enemy._physics_process (never while paused).
	tick_clocks(delta)
	var distance := to_player.length()
	match state:
		VultureState.APPROACH:
			if distance <= dive.orbit_radius + 0.8:
				_set_state(VultureState.CIRCLE)
				return _orbit_velocity(to_player, distance)
			return to_player.normalized() * movement_speed
		VultureState.CIRCLE:
			if distance > dive.orbit_radius + 5.0:
				_set_state(VultureState.APPROACH)
				return to_player.normalized() * movement_speed
			if state_time >= circle_duration and try_begin_warning(distance):
				_start_warning(to_player)
				return Vector3.ZERO
			return _orbit_velocity(to_player, distance)
		VultureState.WARNING:
			update_marker(state_time / dive.warning_seconds)
			_update_lane(state_time / dive.warning_seconds)
			if state_time >= dive.warning_seconds:
				_set_state(VultureState.DIVE)
		VultureState.STRIKE:
			if state_time >= dive.strike_seconds:
				_set_state(VultureState.RECOVER)
		VultureState.RECOVER:
			if state_time >= dive.recovery_seconds:
				_set_state(VultureState.ASCEND)
		VultureState.ASCEND:
			if state_time >= dive.ascend_seconds:
				_set_state(VultureState.CIRCLE)
	return Vector3.ZERO


func _after_move(_delta: float) -> void:
	# The dive follows the committed lane exactly (no homing, no physics
	# detours); the landing is the marked point.
	if state == VultureState.DIVE:
		var progress := clampf(state_time / dive_seconds, 0.0, 1.0)
		var point := dive_origin.lerp(strike_center, progress)
		global_position = Vector3(point.x, dive_origin.y, point.z)
		velocity = Vector3.ZERO
		if progress >= 1.0:
			_set_state(VultureState.STRIKE)
	elif state == VultureState.APPROACH or state == VultureState.CIRCLE:
		if velocity.length_squared() > 0.01:
			facing = Vector3(velocity.x, 0.0, velocity.z).normalized()
	_update_visuals()


func _orbit_velocity(to_player: Vector3, distance: float) -> Vector3:
	if distance < 0.001:
		return Vector3.ZERO
	var inward := to_player / distance
	var tangent := inward.cross(Vector3.UP) * orbit_sign
	var correction := clampf(distance - dive.orbit_radius, -1.5, 1.5) * 0.8
	return (tangent + inward * correction).normalized() * dive.orbit_speed


func try_begin_warning(distance: float) -> bool:
	# The fairness gate (see CIRCLE). Reserving the budget slot is the last
	# check, so a refused bird keeps circling and retries next step.
	if is_dead or state != VultureState.CIRCLE or cooldown_remaining > 0.0:
		return false
	if distance > dive.trigger_distance or visible_time < dive.min_visible_seconds:
		return false
	return reserve_attack_slot()


func _start_warning(to_player: Vector3) -> void:
	# Snapshot the landing point NOW; it never changes until the strike.
	var origin := global_position
	var offset := Vector3(to_player.x, 0.0, to_player.z)
	if offset.length() > dive.max_dive_distance:
		offset = offset.normalized() * dive.max_dive_distance
	dive_origin = origin
	strike_center = Vector3(origin.x + offset.x, origin.y, origin.z + offset.z)
	dive_distance = offset.length()
	dive_seconds = dive.get_dive_seconds(dive_distance)
	if offset.length_squared() > 0.0001:
		facing = offset.normalized()
	_set_state(VultureState.WARNING)


func _set_state(next: VultureState) -> void:
	# The only place the state changes; entry effects live here.
	if next == state or (is_dead and next != VultureState.DEATH):
		return
	state = next
	state_time = 0.0
	record_state(state_history, int(next))
	match next:
		VultureState.CIRCLE:
			circle_duration = behavior_rng.randf_range(dive.circle_time_min, dive.circle_time_max)
			if behavior_rng.randf() < 0.35:
				orbit_sign = -orbit_sign
		VultureState.WARNING:
			attacks_started += 1
			show_marker(MARKER_COLOR)
			_show_lane()
			GameAudio.play_sfx(definition.telegraph_sound)
		VultureState.DIVE:
			dives_started += 1
			update_marker(1.0)
			GameAudio.play_sfx(definition.attack_sound)
		VultureState.STRIKE:
			landings += 1
			strikes += 1
			flash_marker()
			_hide_lane()
			GameAudio.play_sfx(dive.strike_sound)
		VultureState.RECOVER:
			recoveries += 1
			hide_marker()
			release_attack_slot()
		VultureState.ASCEND:
			hide_marker()
			release_attack_slot()
			cooldown_remaining = dive.cooldown_seconds
		VultureState.APPROACH:
			hide_marker()
			_hide_lane()
			release_attack_slot()
		VultureState.DEATH:
			hide_marker()
			_hide_lane()
			release_attack_slot()
	refresh_base_emission()


func _on_death() -> void:
	super()
	_set_state(VultureState.DEATH)


func _base_glow() -> Dictionary:
	if state == VultureState.WARNING or state == VultureState.DIVE:
		return {"color": WARNING_GLOW, "energy": 1.3}
	if state == VultureState.RECOVER:
		return {"color": RECOVERY_GLOW, "energy": RECOVERY_GLOW_ENERGY}
	return super()


# --------------------------------------------------------------- visuals --

func get_target_altitude() -> float:
	# Height of the body above its grounded root for the current state.
	if dive == null:
		return 0.0
	match state:
		VultureState.DIVE:
			return dive.air_height * (1.0 - clampf(state_time / dive_seconds, 0.0, 1.0))
		VultureState.STRIKE, VultureState.RECOVER, VultureState.DEATH:
			return 0.0
		VultureState.ASCEND:
			return dive.air_height * clampf(state_time / dive.ascend_seconds, 0.0, 1.0)
	return dive.air_height


func _update_visuals() -> void:
	if bird_root == null or is_dead:
		return
	altitude = get_target_altitude()
	var bob := 0.0
	if is_airborne() and state != VultureState.DIVE:
		bob = sin(_anim_clock * 2.2) * 0.12
	bird_root.position.y = altitude + bob
	face_towards(bird_root, facing)
	# Wings: beating in flight, swept back in the dive, spread low on the
	# ground while dazed.
	var wing := 0.35 + sin(_anim_clock * 9.0) * 0.45
	match state:
		VultureState.WARNING:
			wing = 0.15 + sin(_anim_clock * 4.0) * 0.12
		VultureState.DIVE:
			wing = 0.95
		VultureState.STRIKE, VultureState.RECOVER:
			wing = -0.22
	if _wing_left != null:
		_wing_left.rotation.z = wing
		_wing_right.rotation.z = -wing
	if _head != null:
		_head.rotation.x = -0.35 + sin(_anim_clock * 3.0) * 0.12 if state == VultureState.RECOVER else 0.0
	# The ground shadow grows and fades with height: it is always under the
	# real (grounded) collision root, so it shows where the bird can land.
	if _shadow != null:
		var spread := 1.0 + altitude * 0.14
		_shadow.scale = Vector3(spread, 1.0, spread)
		_shadow_material.albedo_color.a = clampf(0.32 - altitude * 0.035, 0.16, 0.32)


func _build_body_visual(_radius: float, _height: float, _color: Color) -> void:
	# A code-built vulture facing -Z: torso, white ruff, bald red head on a
	# long neck, hooked beak, broad fingered wings, fanned tail and talons.
	# Torso, wings and tail share hit_material (hit/bleed flash, squash).
	mesh.visible = false
	bird_root = Node3D.new()
	bird_root.name = "VultureBody"
	add_child(bird_root)
	visual_root = bird_root
	var head_material := make_material(HEAD_COLOR)
	var beak_material := make_material(BEAK_COLOR)
	var ruff_material := make_material(RUFF_COLOR)
	var eye_material := make_material(EYE_COLOR, true)
	# Body GEOMETRY is shared (SharedGeometry, immutable): flapping, the head
	# bob, lifting and the death squash are NODE transforms. Every material
	# here stays private. The dive lane (_build_lane) stays a PRIVATE box,
	# because _show_lane() resizes it.
	add_part(bird_root, SharedGeometry.box(Vector3(0.52, 0.4, 0.95)), Vector3(0.0, 0.72, 0.05), hit_material)
	add_part(bird_root, SharedGeometry.box(Vector3(0.44, 0.36, 0.38)), Vector3(0.0, 0.78, -0.44), hit_material)
	add_part(bird_root, SharedGeometry.box(Vector3(0.5, 0.16, 0.24)), Vector3(0.0, 0.96, -0.6), ruff_material)
	_head = Node3D.new()
	_head.name = "Head"
	_head.position = Vector3(0.0, 1.0, -0.66)
	bird_root.add_child(_head)
	add_part(_head, SharedGeometry.box(Vector3(0.13, 0.13, 0.34)), Vector3(0.0, 0.06, -0.14), head_material)
	add_part(_head, SharedGeometry.sphere(0.15, 0.28), Vector3(0.0, 0.12, -0.34), head_material)
	var beak_part := add_part(_head, SharedGeometry.prism(Vector3(0.1, 0.22, 0.12)), Vector3(0.0, 0.07, -0.53), beak_material)
	beak_part.rotation.x = -PI * 0.62
	for side in [-1.0, 1.0]:
		add_part(_head, SharedGeometry.box(Vector3(0.04, 0.04, 0.03)), Vector3(0.08 * side, 0.17, -0.42), eye_material)
	var tail_part := add_part(bird_root, SharedGeometry.prism(Vector3(0.62, 0.5, 0.07)), Vector3(0.0, 0.7, 0.72), hit_material)
	tail_part.rotation.x = PI * 0.5
	for side in [-1.0, 1.0]:
		add_part(bird_root, SharedGeometry.box(Vector3(0.07, 0.44, 0.07)), Vector3(0.14 * side, 0.3, 0.12), beak_material)
		add_part(bird_root, SharedGeometry.box(Vector3(0.16, 0.04, 0.2)), Vector3(0.14 * side, 0.06, 0.06), beak_material)
	_wing_left = _build_wing(-1.0)
	_wing_right = _build_wing(1.0)
	# The ground shadow lives on the root (never lifted with the body). Its
	# plane is shared geometry, but its MATERIAL is private: the height fade
	# below writes this one bird's shadow alpha only.
	_shadow = PixelShadows.add_to(self, Vector2(1.4, 1.0))
	_shadow_material = _shadow.material_override as StandardMaterial3D


func _build_wing(side: float) -> Node3D:
	# One wing on a pivot at the shoulder: a broad plank plus three "finger"
	# primaries at the tip. The pivot rolls around Z to flap.
	var pivot := Node3D.new()
	pivot.name = "WingLeft" if side < 0.0 else "WingRight"
	pivot.position = Vector3(0.26 * side, 0.86, -0.02)
	bird_root.add_child(pivot)
	add_part(pivot, SharedGeometry.box(Vector3(1.2, 0.06, 0.6)), Vector3(0.62 * side, 0.0, 0.04), hit_material)
	for index in range(3):
		var feather := SharedGeometry.box(Vector3(0.34, 0.04, 0.11))
		add_part(pivot, feather, Vector3((1.32 + 0.06 * float(index)) * side, -0.01, -0.18 + 0.16 * float(index)), hit_material)
	return pivot


func _build_lane() -> void:
	# The faint dive lane from the ground shadow to the landing circle.
	_lane_material = make_material(Color(LANE_COLOR.r, LANE_COLOR.g, LANE_COLOR.b, 0.2), true)
	_lane = MeshInstance3D.new()
	_lane.name = "DiveLane"
	_lane.top_level = true
	# PRIVATE geometry on purpose: _show_lane() resizes this box per dive.
	_lane.mesh = box(Vector3(LANE_WIDTH, 0.02, 1.0))
	_lane.material_override = _lane_material
	_lane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_lane.visible = false
	add_child(_lane)


func _show_lane() -> void:
	if _lane == null:
		return
	var length := maxf(0.2, dive_distance)
	(_lane.mesh as BoxMesh).size = Vector3(LANE_WIDTH, 0.02, length)
	var center := dive_origin.lerp(strike_center, 0.5)
	_lane.global_position = Vector3(center.x, dive_origin.y + MARKER_LIFT * 0.5, center.z)
	var direction := strike_center - dive_origin
	_lane.global_rotation = Vector3(0.0, atan2(-direction.x, -direction.z), 0.0)
	_lane.visible = dive_distance > 0.2
	_update_lane(0.0)


func _update_lane(progress: float) -> void:
	if _lane_material != null:
		_lane_material.albedo_color.a = 0.14 + 0.2 * clampf(progress, 0.0, 1.0)


func _hide_lane() -> void:
	if _lane != null:
		_lane.visible = false


func is_lane_visible() -> bool:
	return _lane != null and _lane.visible


func _allows_crowd_rest() -> bool:
	# Phase/charge motion and attack bookkeeping always resolve at full rate.
	return false
