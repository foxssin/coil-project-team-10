extends "res://scripts/enemies/enemy.gd"

# ---------------------------------------------------------------------------
# Infected Jackal: circles the player, TELEGRAPHS a committed
# directional sprint, CHARGES along that snapshotted line, then RECOVERS.
#
# WHY THIS ENEMY EXISTS
# Walkers, Runners and Tanks all walk straight at the player, so kiting in a
# straight line beats them. A Jackal circles at mid range and then sprints
# across the player's path; the player must READ the lane and step aside.
#
# STATE MACHINE (same enum style as Arena.Flow and Player.MovePhase)
#   APPROACH   run towards the player at movement_speed until within
#              ChargeAttack.circle_radius (+ a little slack).
#   CIRCLE     orbit at circle_radius for a random circle time. A telegraph
#              may start only when ALL of these hold:
#                - the cooldown since the last charge has elapsed;
#                - the Jackal is within trigger_distance of the player;
#                - it has been ON SCREEN for min_visible_seconds (no attack
#                  ever starts from off-screen, see _is_on_screen());
#                - fewer than max_concurrent_attackers enemies are already
#                  telegraphing/charging (group ATTACK_GROUP).
#              Falling far behind sends it back to APPROACH.
#   TELEGRAPH  stand still for telegraph_seconds. The aim was SNAPSHOTTED on
#              entry; a ground lane (lane_width x charge_distance) shows the
#              exact path and fills up as the sprint approaches. The body
#              glows orange and the growl plays ONCE. This is the reaction
#              window (0.7 s by default).
#   CHARGE     sprint straight along the snapshot at charge_speed (NOT
#              homing). Ends after charge_distance (the last step is
#              shortened, so the distance is never exceeded), on hitting a
#              wall, after a safety time, or when a strong knockback
#              staggers it. The lunge cue plays ONCE on entry.
#   RECOVER    stand nearly still for recover_seconds (punish window), then
#              CIRCLE again; the next telegraph waits for cooldown_seconds.
# A knockback of at least stagger_knockback during TELEGRAPH or CHARGE
# cancels the attack (the lane would no longer match the start point) and
# goes straight to RECOVER, so the scythe's base knockback and Heavy Impact
# pellets are counters.
#
# FAIRNESS RULES
# - Contact is judged by the arena exactly like any zombie bite (polled
#   ContactArea, one hit, then the global hit immunity). A charge never deals
#   extra damage, never kills outright and never touches the player's
#   movement or camera (enemies never move the player; it only collides).
# - Sand Step phasing works through the shared body collision step
#   (enemy.gd BODY COLLISIONS).
# - BODY: a circling/recovering Jackal is a heavy-ish solid body that a
#   walking player shoves only slightly (jackal.tres Body group). A CHARGE is
#   committed to its lane: _passes_enemy_bodies() lets it pass other enemies
#   (walls and the player still stop it), and neither shoves nor knockback
#   transfer can move it off the lane while TELEGRAPH/CHARGE.
# - Every timer here is advanced from _physics_process, which stops while
#   the tree is paused (pause menu, upgrade modal, result screen). There is
#   no Timer node and no tween with a callback, so nothing can fire late.
# - Charge speed/distance and the telegraph length are hard bounded by
#   ChargeAttack.sanitized().
#
# BODY
# A code-built, canine-looking placeholder (long body, head, snout, ears,
# legs, tail, glowing eyes) that shares hit_material, so the white hit flash,
# bleed flash and death squash all work. The real hitbox is still the
# capsule from enemy.tscn (sized by jackal.tres: height 1.3 m), so bullets on
# the Y = 0.9 plane always hit it; the visible body spans about 0.57-1.0 m.
# ---------------------------------------------------------------------------

enum JackalState { APPROACH, CIRCLE, TELEGRAPH, CHARGE, RECOVER }

# Every enemy using a ChargeAttack joins this group while TELEGRAPH/CHARGE.
# Nodes leave groups automatically when freed, so a despawned or replaced
# attacker can never block the slot.
const ATTACK_GROUP := &"charge_attackers"
const TELEGRAPH_GLOW := Color(1.0, 0.42, 0.08)
const LANE_COLOR := Color(1.0, 0.32, 0.08)
const EYE_COLOR := Color(0.85, 1.0, 0.2)
const STATE_HISTORY_LIMIT := 32
# Extra seconds a charge may last beyond distance / speed (wall scraping).
const CHARGE_TIME_MARGIN := 0.25

var attack: ChargeAttack
var state: JackalState = JackalState.APPROACH
# Seconds of ACTIVE play spent in the current state.
var state_time: float = 0.0
var circle_duration: float = 1.2
# +1 or -1: orbit direction, chosen per circling phase.
var orbit_sign: float = 1.0
var cooldown_remaining: float = 0.0
# Continuous on-screen time (resets to 0 whenever it leaves the screen).
var visible_time: float = 0.0
# The snapshotted sprint: start point, unit direction, distance so far.
var charge_origin := Vector3.ZERO
var charge_direction := Vector3.ZERO
var charge_travelled: float = 0.0
# Diagnostics for validation (never read by gameplay).
var telegraphs_started: int = 0
var charges_started: int = 0
var staggers: int = 0
var state_history: Array[int] = [JackalState.APPROACH]
# Test hook: -1 uses the real camera, 0 forces "off screen", 1 "on screen".
var screen_check_override: int = -1

var behavior_rng := RandomNumberGenerator.new()
var canine_root: Node3D
var lane: MeshInstance3D
var lane_fill: MeshInstance3D
var lane_material: StandardMaterial3D
var lane_fill_material: StandardMaterial3D


func _ready() -> void:
	# Enemy._ready() sizes the capsule, builds the body (_build_body_visual)
	# and connects the contact area; then this attack is prepared.
	super()
	attack = (definition.charge_attack if definition.charge_attack != null else ChargeAttack.new()).sanitized()
	if behavior_seed != 0:
		behavior_rng.seed = behavior_seed
	else:
		behavior_rng.randomize()
	orbit_sign = -1.0 if behavior_rng.randf() < 0.5 else 1.0
	_build_lane()


# --------------------------------------------------------------- behavior --

func _behavior_velocity(delta: float, to_player: Vector3) -> Vector3:
	# Called by Enemy._physics_process (never while paused). Advances this
	# state's clock and returns the desired horizontal velocity.
	state_time += delta
	cooldown_remaining = maxf(0.0, cooldown_remaining - delta)
	if _is_on_screen():
		visible_time += delta
	else:
		visible_time = 0.0
	var distance := to_player.length()
	if state == JackalState.APPROACH:
		if distance <= attack.circle_radius + 0.5:
			_set_state(JackalState.CIRCLE)
			return _orbit_velocity(to_player, distance)
		return to_player.normalized() * movement_speed
	if state == JackalState.CIRCLE:
		if distance > attack.circle_radius + 3.0:
			_set_state(JackalState.APPROACH)
			return to_player.normalized() * movement_speed
		if state_time >= circle_duration and can_start_telegraph(distance):
			_start_telegraph(to_player)
			return Vector3.ZERO
		return _orbit_velocity(to_player, distance)
	if state == JackalState.TELEGRAPH:
		_update_lane(clampf(state_time / attack.telegraph_seconds, 0.0, 1.0))
		if state_time >= attack.telegraph_seconds:
			_set_state(JackalState.CHARGE)
			return _charge_velocity(delta)
		return Vector3.ZERO
	if state == JackalState.CHARGE:
		return _charge_velocity(delta)
	# RECOVER: a short, nearly motionless punish window.
	if state_time >= attack.recover_seconds:
		_set_state(JackalState.CIRCLE)
	return Vector3.ZERO


func _after_move(_delta: float) -> void:
	# Charge bookkeeping and facing. The travelled distance is the nominal
	# sprint (speed x time, shortened on the last step), so the path length
	# is bounded by charge_distance even if something slows the body down.
	if state == JackalState.CHARGE:
		if charge_travelled >= attack.charge_distance - 0.001 or is_on_wall() \
				or state_time >= attack.get_charge_seconds() + CHARGE_TIME_MARGIN:
			_set_state(JackalState.RECOVER)
	_face(charge_direction if state == JackalState.TELEGRAPH or state == JackalState.CHARGE else velocity)


func _orbit_velocity(to_player: Vector3, distance: float) -> Vector3:
	# Tangential motion around the player plus a gentle radial correction
	# towards circle_radius, normalized to circle_speed.
	if distance < 0.001:
		return Vector3.ZERO
	var inward := to_player / distance
	var tangent := inward.cross(Vector3.UP) * orbit_sign
	var correction := clampf(distance - attack.circle_radius, -1.5, 1.5) * 0.8
	var desired := tangent + inward * correction
	return desired.normalized() * attack.circle_speed


func _charge_velocity(delta: float) -> Vector3:
	# Straight along the snapshot. The final step is shortened so the sprint
	# covers exactly charge_distance (no overshoot past the shown lane).
	var remaining := maxf(0.0, attack.charge_distance - charge_travelled)
	var speed := attack.charge_speed
	if delta > 0.0:
		speed = minf(speed, remaining / delta)
	charge_travelled += speed * delta
	return charge_direction * speed


func can_start_telegraph(distance: float) -> bool:
	# The offscreen/fairness guard (see FAIRNESS RULES). Public for tests.
	if is_dead or cooldown_remaining > 0.0:
		return false
	if distance > attack.trigger_distance:
		return false
	if visible_time < attack.min_visible_seconds:
		return false
	return get_tree().get_nodes_in_group(ATTACK_GROUP).size() < attack.max_concurrent_attackers


func _start_telegraph(to_player: Vector3) -> void:
	# Snapshot the aim NOW; it never changes until RECOVER.
	var direction := to_player
	direction.y = 0.0
	if direction.length_squared() < 0.0001:
		direction = -global_transform.basis.z
		direction.y = 0.0
	charge_direction = direction.normalized()
	charge_origin = global_position
	charge_travelled = 0.0
	_set_state(JackalState.TELEGRAPH)


func _set_state(next: JackalState) -> void:
	# The only place the state changes. Entry effects (group slot, lane,
	# sounds, glow, timers) live here so every path into a state looks the
	# same, mirroring Arena._set_flow() / Player._set_move_phase().
	if next == state or is_dead:
		return
	state = next
	state_time = 0.0
	state_history.append(next)
	if state_history.size() > STATE_HISTORY_LIMIT:
		state_history.remove_at(0)
	match next:
		JackalState.CIRCLE:
			circle_duration = behavior_rng.randf_range(attack.circle_time_min, attack.circle_time_max)
			# Occasionally reverse the orbit so circling is less predictable.
			if behavior_rng.randf() < 0.35:
				orbit_sign = -orbit_sign
		JackalState.TELEGRAPH:
			add_to_group(ATTACK_GROUP)
			telegraphs_started += 1
			_show_lane()
			# One growl per telegraph (throttled per group in sound_bank.gd).
			GameAudio.play_sfx(definition.telegraph_sound)
		JackalState.CHARGE:
			charge_travelled = 0.0
			charges_started += 1
			GameAudio.play_sfx(definition.attack_sound)
		JackalState.RECOVER:
			_end_attack()
		JackalState.APPROACH:
			_end_attack()
	refresh_base_emission()


func _end_attack() -> void:
	# Leaving TELEGRAPH/CHARGE: free the attack slot, hide the lane and start
	# the cooldown (only if an attack was actually under way).
	if is_in_group(ATTACK_GROUP):
		remove_from_group(ATTACK_GROUP)
		cooldown_remaining = attack.cooldown_seconds
	if lane != null:
		lane.visible = false


func apply_knockback(direction: Vector3, strength: float) -> void:
	# The shared push first (resistance, clamp), then the stagger rule.
	super(direction, strength)
	if is_dead:
		return
	if (state == JackalState.TELEGRAPH or state == JackalState.CHARGE) \
			and knockback_velocity.length() >= attack.stagger_knockback:
		staggers += 1
		_set_state(JackalState.RECOVER)


func _on_death() -> void:
	# A dead Jackal frees its attack slot and hides its lane at once.
	_end_attack()


func is_attacking() -> bool:
	return state == JackalState.TELEGRAPH or state == JackalState.CHARGE


func _passes_enemy_bodies() -> bool:
	# The sprint follows the shown lane through a crowd (see BODY above).
	return state == JackalState.CHARGE


func accepts_body_shove() -> bool:
	# A walking push never moves a telegraphing or charging Jackal off the
	# snapshotted lane (only a strong weapon knockback staggers it).
	return super() and not is_attacking()


func _is_on_screen() -> bool:
	# True when the body's centre projects inside the viewport, at least
	# screen_margin pixels from the edge, and is in front of the camera.
	if screen_check_override >= 0:
		return screen_check_override == 1
	if not is_inside_tree():
		return false
	var camera := get_viewport().get_camera_3d()
	if camera == null or not camera.is_inside_tree():
		return false
	var point := global_position + Vector3.UP * 0.65
	if camera.is_position_behind(point):
		return false
	var rect := get_viewport().get_visible_rect().grow(-attack.screen_margin)
	return rect.has_point(camera.unproject_position(point))


func _base_glow() -> Dictionary:
	# The telegraph/charge glow outranks the elite glow (EMISSION LAYERS).
	if state == JackalState.TELEGRAPH or state == JackalState.CHARGE:
		return {"color": TELEGRAPH_GLOW, "energy": 1.6}
	return super()


# ------------------------------------------------------------------ visuals --

func _face(direction: Vector3) -> void:
	# Turn the canine body (never the hitbox) towards a horizontal direction.
	direction.y = 0.0
	if canine_root == null or direction.length_squared() < 0.01:
		return
	canine_root.rotation.y = atan2(-direction.x, -direction.z)


func _build_body_visual(_radius: float, _height: float, _color: Color) -> void:
	# Hide the capsule and build a low, long, dog-like body facing -Z. Every
	# fur part uses hit_material (one private material per Jackal).
	mesh.visible = false
	canine_root = Node3D.new()
	canine_root.name = "CanineBody"
	add_child(canine_root)
	visual_root = canine_root
	# [size, position] boxes: body, chest, head, snout, four legs, tail.
	var parts := [
		[Vector3(0.44, 0.42, 1.05), Vector3(0.0, 0.78, 0.0)],
		[Vector3(0.38, 0.4, 0.32), Vector3(0.0, 0.93, -0.5)],
		[Vector3(0.32, 0.3, 0.36), Vector3(0.0, 1.08, -0.74)],
		[Vector3(0.18, 0.16, 0.3), Vector3(0.0, 1.0, -1.02)],
		[Vector3(0.12, 0.6, 0.12), Vector3(0.15, 0.3, -0.38)],
		[Vector3(0.12, 0.6, 0.12), Vector3(-0.15, 0.3, -0.38)],
		[Vector3(0.12, 0.6, 0.12), Vector3(0.15, 0.3, 0.38)],
		[Vector3(0.12, 0.6, 0.12), Vector3(-0.15, 0.3, 0.38)],
		[Vector3(0.1, 0.1, 0.48), Vector3(0.0, 0.92, 0.72)],
	]
	# Geometry comes from SharedGeometry (immutable, shared by every Jackal);
	# the tail droop and facing are NODE transforms, materials stay private.
	var tail: MeshInstance3D = null
	for part in parts:
		tail = _add_part(SharedGeometry.box(part[0]), part[1], hit_material)
	# The last part is the tail: let it droop a little.
	tail.rotation.x = 0.45
	# Pointed ears.
	for side in [-1.0, 1.0]:
		_add_part(SharedGeometry.prism(Vector3(0.13, 0.22, 0.07)), Vector3(0.1 * side, 1.33, -0.68), hit_material)
	# Glowing sickly eyes (their own unshaded material; they do not flash).
	var eye_material := StandardMaterial3D.new()
	eye_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	eye_material.albedo_color = EYE_COLOR
	for side in [-1.0, 1.0]:
		_add_part(SharedGeometry.box(Vector3(0.06, 0.05, 0.04)), Vector3(0.09 * side, 1.14, -0.93), eye_material)


func _add_part(shape: PrimitiveMesh, position_value: Vector3, material: Material) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.mesh = shape
	part.material_override = material
	part.position = position_value
	canine_root.add_child(part)
	return part


func _build_lane() -> void:
	# The ground telegraph: a translucent lane of the exact sprint size plus a
	# brighter fill that grows from the Jackal to the end of the lane while
	# the telegraph runs (a countdown you can read without numbers). It is a
	# top_level child: world-anchored, but freed together with this Jackal.
	lane_material = StandardMaterial3D.new()
	lane_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lane_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	lane_material.albedo_color = Color(LANE_COLOR.r, LANE_COLOR.g, LANE_COLOR.b, 0.25)
	lane_material.no_depth_test = false
	# The lane geometry is sized ONCE from the sanitized attack and never
	# resized (the fill grows by NODE scale), so it is shared geometry; both
	# lane materials stay private (the alpha follows this Jackal's telegraph).
	lane = MeshInstance3D.new()
	lane.name = "ChargeLane"
	lane.top_level = true
	lane.mesh = SharedGeometry.box(Vector3(attack.lane_width, 0.03, attack.charge_distance))
	lane.material_override = lane_material
	lane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	lane.visible = false
	add_child(lane)
	lane_fill_material = StandardMaterial3D.new()
	lane_fill_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lane_fill_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	lane_fill_material.albedo_color = Color(LANE_COLOR.r, LANE_COLOR.g, LANE_COLOR.b, 0.55)
	lane_fill = MeshInstance3D.new()
	lane_fill.mesh = SharedGeometry.box(Vector3(attack.lane_width * 0.6, 0.035, attack.charge_distance))
	lane_fill.material_override = lane_fill_material
	lane_fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	lane.add_child(lane_fill)


func _show_lane() -> void:
	if lane == null:
		return
	# Centre of the lane is half the sprint ahead of the start; its local -Z
	# points along the sprint, so the start sits at local z = +length / 2.
	var center := charge_origin + charge_direction * (attack.charge_distance * 0.5)
	lane.global_position = Vector3(center.x, charge_origin.y + 0.06, center.z)
	lane.global_rotation = Vector3(0.0, atan2(-charge_direction.x, -charge_direction.z), 0.0)
	lane.visible = true
	_update_lane(0.0)


func _update_lane(progress: float) -> void:
	# progress 0..1 through the telegraph: the fill grows from the start and
	# the lane brightens, so the moment of the sprint is predictable.
	if lane == null or lane_fill == null:
		return
	var length := attack.charge_distance
	var p := clampf(progress, 0.02, 1.0)
	lane_fill.scale = Vector3(1.0, 1.0, p)
	lane_fill.position = Vector3(0.0, 0.0, length * 0.5 - length * p * 0.5)
	lane_material.albedo_color.a = 0.22 + 0.25 * progress


func _allows_crowd_rest() -> bool:
	# Phase/charge motion and attack bookkeeping always resolve at full rate.
	return false
