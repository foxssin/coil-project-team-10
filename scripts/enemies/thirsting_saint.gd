extends "res://scripts/enemies/dune_abomination.gd"

# ---------------------------------------------------------------------------
# THE THIRSTING SAINT: the OPTIONAL Insight boss that answers a
# summon at the Mirrored Oasis (rank-3 Dune Sight, surface only). A gaunt,
# robed pilgrim with a cracked golden halo who drank from a poisoned mirror.
#
# WHY IT EXTENDS THE DUNE ABOMINATION
# The whole fair-boss lifecycle already exists and is validated there:
# harmless EMERGE, rate-limited APPROACH with the on-screen attack gate,
# snapshotted WINDUP, committed ATTACK, RECOVERY punish window, BURROW /
# HIDDEN relocation when the player kites far away, the DEATH collapse,
# knockback immunity while telegraphing, bleed pausing underground. Reusing
# it (instead of copying it) means every one of those guarantees holds for
# this boss too. It is still an Enemy (enemy.gd), registered through an
# EnemyDefinition with is_boss = true and spawned ONLY by the BossDirector via
# the SpawnDirector, so bullets, crits, pierce, ricochet, Execution (damage,
# never an instant kill), bleed, Double Blast, Whirlwind, kill XP, the single
# `defeated` signal and the contact pipeline all work without boss branches.
#
# THE TELL SUB-STATE (explicit, small; lives INSIDE the parent's WINDUP)
#   NONE        not telegraphing (any parent state other than WINDUP)
#   REFLECTION  the EARLY tell, pattern.reflection_seconds long. Harmless
#               cyan REFLECTIONS of the Saint rise exactly where the attack
#               will land (the lunge's end point / every pool centre). The
#               body stands still, the halo flares cyan, reflection_sound
#               plays once. Nothing damaging exists yet.
#   STRIKE      the REAL telegraph, the pattern's full windup long (never
#               shortened): the orange charge lane appears, or the pool discs
#               are requested from the HazardField (their own WARNING phase is
#               the marker). telegraph_sound plays once. Reflections fade.
#   Then the parent moves to ATTACK (lunge sprint / discs active) and the
#   reflections are hidden on every exit from WINDUP.
# All positions are COMMITTED on windup entry (snapshot): nothing follows the
# player afterwards. If a long frame hitch crosses the reflection stage, the
# strike tell still gets its full length from the moment it appears
# (windup_seconds is extended), so a hitch can never shorten a telegraph.
#
# THE TWO ATTACKS (data: data/bosses/thirsting_saint.tres)
#   MIRROR LUNGE (CHARGE)  reflection at the lane END, then the lane, then
#       a committed straight sprint. The hurt is the body itself (contact).
#   WEEPING POOLS (VOLLEY) reflections on the player's snapshot position and
#       on an arc of at most 180 degrees on the BOSS side of it; then pool
#       discs at exactly those points. The away-from-boss half is always free,
#       so a step back always escapes. Hurt = HazardField discs.
#
# HOW IT HURTS (no second damage path)
# Body contact: Arena's contact poll (is_touching_player + can_infect) ->
# Arena._try_contact_hit -> RunState.register_hit, with the same 2 s global
# immunity, Sand Step protection and cures-first order as any zombie. Pools:
# HazardField hazards judged by the same poll. Reflections are plain meshes
# (no collision, no Area3D, no group): they can neither hurt nor be hit.
#
# LIMITS / ALLOCATIONS
#   - MAX_REFLECTIONS (4) reflection nodes are built ONCE in _ready() and
#     reused; a volley never commits more points than that (every disc has a
#     reflection), well under HazardField's per-kind and node caps;
#   - no per-frame allocation besides the parent's small bookkeeping.
#
# PAUSE / RESULT / RESTART
# Everything advances from enemy.gd's _physics_process, which stops while the
# tree is paused; no Timer nodes; the reflections are children of this node
# and die with it (Restart/Title free the arena).
# ---------------------------------------------------------------------------

enum Tell { NONE, REFLECTION, STRIKE }

const MAX_REFLECTIONS := 4
const REFLECTION_COLOR := Color(0.55, 0.93, 1.0)
const REFLECTION_GLOW := Color(0.45, 0.9, 1.0)
const ROBE_TRIM_COLOR := Color(0.95, 0.9, 0.75)
const HALO_COLOR := Color(1.0, 0.82, 0.35)
const TEAR_COLOR := Color(0.4, 0.9, 1.0)

var tell: Tell = Tell.NONE
# Ground points committed on windup entry: the lunge end, or the pool centres.
var strike_points: Array[Vector3] = []
# state_time at which the STRIKE tell began (for the lane fill progress).
var strike_started_at: float = 0.0
# Debug fixture only (DebugHooks "saint_attack"): the id of the pattern to
# prefer at the NEXT legal attack. Every gate still applies; consumed once.
var debug_next_pattern: StringName = &""

# Diagnostics for validation (never read by gameplay).
var reflections_shown: int = 0
var strike_tells: int = 0
var volley_requests: int = 0
var last_reflection_seconds: float = 0.0
var last_strike_seconds: float = 0.0

var reflection_nodes: Array[Node3D] = []
# The flat ground spot of each reflection; scaled on show to the REAL radius
# of what follows (a pool's disc radius, or the lane's half width), so the
# early tell already shows the size of the danger, not just its centre.
var reflection_spots: Array[MeshInstance3D] = []
var _spot_base_radius: float = 0.9
var reflection_material: StandardMaterial3D
var halo_material: StandardMaterial3D


func _ready() -> void:
	super()
	_build_reflections()


# --------------------------------------------------------------- queries --

func get_phase_text() -> String:
	# Short HUD hint under the boss bar (see THE TELL SUB-STATE): marked
	# English SOURCE messages, translated by the HUD when drawn.
	match state:
		BossState.EMERGE:
			return LocText.mark("RISING FROM THE MIRROR")
		BossState.WINDUP:
			if tell == Tell.REFLECTION:
				return LocText.mark("REFLECTION - see where it will strike")
			if active_pattern != null and active_pattern.kind == BossAttackPattern.Kind.CHARGE:
				return LocText.mark("LUNGE INCOMING - leave the lane")
			return LocText.mark("POOLS FORMING - step back out of the circles")
		BossState.ATTACK:
			return LocText.mark("STRIKING")
		BossState.RECOVERY:
			return LocText.mark("PARCHED - strike now")
		BossState.BURROW, BossState.HIDDEN:
			return LocText.mark("SINKING INTO THE SAND")
	return ""


func get_reflection_count() -> int:
	# How many reflection nodes are visible right now (validation/inspect).
	var count := 0
	for node in reflection_nodes:
		if node.visible:
			count += 1
	return count


# ------------------------------------------------------------- behaviour --

func choose_pattern(distance: float) -> BossAttackPattern:
	# The debug fixture may ask for a specific pattern at the next legal
	# attack. It is honoured only if that pattern's range fits right now;
	# otherwise the normal weighted choice runs (and the request remains).
	if debug_next_pattern != &"":
		for pattern in boss.patterns:
			if pattern.id == debug_next_pattern and distance >= pattern.min_range and distance <= pattern.max_range:
				debug_next_pattern = &""
				return pattern
	return super(distance)


func _start_windup(pattern: BossAttackPattern, to_player: Vector3) -> void:
	# Commit the VOLLEY points BEFORE the parent snapshots and enters WINDUP
	# (its entry hook shows the reflections at these points).
	strike_points.clear()
	tell = Tell.NONE
	if pattern.kind == BossAttackPattern.Kind.VOLLEY:
		_plan_volley(pattern, to_player)
	super(pattern, to_player)


func _plan_volley(pattern: BossAttackPattern, to_player: Vector3) -> void:
	# One disc on the player's snapshot position, the rest on an arc of at
	# most 180 degrees on the boss side (see THE TWO ATTACKS). Bounded by
	# MAX_REFLECTIONS so every disc has a visible reflection first.
	var target := global_position + Vector3(to_player.x, 0.0, to_player.z)
	if is_instance_valid(player):
		target.y = player.global_position.y
	var count := clampi(pattern.pulse_count, 1, MAX_REFLECTIONS)
	var toward_boss := Vector3(-to_player.x, 0.0, -to_player.z)
	if toward_boss.length_squared() < 0.0001:
		toward_boss = -facing
	toward_boss = toward_boss.normalized()
	var base := atan2(toward_boss.z, toward_boss.x)
	strike_points.append(_inside_bounds(target, pattern))
	var ring := count - 1
	for index in range(ring):
		var offset := 0.0 if ring == 1 else lerpf(-PI * 0.5, PI * 0.5, float(index) / float(ring - 1))
		var angle := base + offset
		var spot := target + Vector3(cos(angle), 0.0, sin(angle)) * pattern.pulse_ring_radius
		strike_points.append(_inside_bounds(spot, pattern))


func _inside_bounds(point: Vector3, pattern: BossAttackPattern) -> Vector3:
	# In a bounded room every disc stays fully inside the walls.
	if not AreaBounds.is_bounded(arena_bounds):
		return point
	var radius := pattern.pulse_hazard.radius if pattern.pulse_hazard != null else 1.0
	return AreaBounds.clamp_point(arena_bounds, point, radius)


func _on_windup_entered() -> void:
	# Replaces the parent's immediate lane/cue (see THE TELL SUB-STATE).
	windup_seconds = active_pattern.reflection_seconds + active_pattern.get_windup_seconds()
	last_windup_seconds = windup_seconds
	if active_pattern.kind == BossAttackPattern.Kind.CHARGE:
		# The parent already snapshotted origin, direction and the bounded
		# sprint length: the reflection kneels exactly where the body stops.
		strike_points.clear()
		var lane_end := aim_origin + aim_direction * get_charge_distance()
		if is_instance_valid(player):
			lane_end.y = player.global_position.y
		strike_points.append(lane_end)
	if active_pattern.reflection_seconds > 0.0:
		tell = Tell.REFLECTION
		reflections_shown += 1
		last_reflection_seconds = active_pattern.reflection_seconds
		_show_reflections()
		GameAudio.play_sfx(active_pattern.reflection_sound)
	else:
		_begin_strike_tell()


func _begin_strike_tell() -> void:
	# REFLECTION -> STRIKE: the real, dangerous telegraph. The full windup of
	# the pattern always follows from THIS moment (hitch guard).
	tell = Tell.STRIKE
	strike_tells += 1
	strike_started_at = state_time
	windup_seconds = maxf(windup_seconds, state_time + active_pattern.get_windup_seconds())
	last_strike_seconds = windup_seconds - state_time
	if active_pattern.kind == BossAttackPattern.Kind.CHARGE:
		_show_lane()
	elif active_pattern.kind == BossAttackPattern.Kind.VOLLEY and active_pattern.pulse_hazard != null:
		# One request per committed point; the points differ, so HazardField's
		# same-source/same-position duplicate filter keeps every disc.
		for point in strike_points:
			hazard_requested.emit(active_pattern.pulse_hazard, point)
			volley_requests += 1
	GameAudio.play_sfx(active_pattern.telegraph_sound)
	refresh_base_emission()


func _set_state(next: BossState) -> void:
	super(next)
	# Any exit from WINDUP (attack, death, burrow) ends the tell at once.
	if state != BossState.WINDUP:
		tell = Tell.NONE
		_hide_reflections()


func _base_glow() -> Dictionary:
	# Cyan during the harmless reflection, then the shared orange telegraph.
	if state == BossState.WINDUP and tell == Tell.REFLECTION:
		return {"color": REFLECTION_GLOW, "energy": 1.2}
	return super()


# ----------------------------------------------------------------- visuals --

func _update_windup_visual(progress: float) -> void:
	# Called every WINDUP physics frame by the parent BEFORE it checks for the
	# end of the windup, so the stage switch below always precedes ATTACK.
	if active_pattern == null or body_root == null:
		return
	if tell == Tell.REFLECTION and state_time >= active_pattern.reflection_seconds:
		_begin_strike_tell()
	_update_reflections()
	if active_pattern.kind == BossAttackPattern.Kind.CHARGE:
		# Leans back first (gathering), then forward over the lane.
		body_root.rotation.x = 0.2 * progress if tell == Tell.REFLECTION else -0.3 * progress
		for pivot in arm_pivots:
			pivot.rotation.x = 0.8 * progress
		if tell == Tell.STRIKE:
			var span := maxf(windup_seconds - strike_started_at, 0.001)
			_update_lane(clampf((state_time - strike_started_at) / span, 0.0, 1.0))
	else:
		# Both arms raised in a weeping prayer.
		body_root.rotation.x = 0.12 * progress
		for pivot in arm_pivots:
			pivot.rotation.x = -2.2 * progress
	if halo_material != null:
		halo_material.albedo_color = REFLECTION_COLOR if tell == Tell.REFLECTION else HALO_COLOR


func _build_reflections() -> void:
	# MAX_REFLECTIONS kneeling silhouettes sharing ONE translucent material.
	# top_level: world-anchored. Meshes only (see HOW IT HURTS).
	reflection_material = StandardMaterial3D.new()
	reflection_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	reflection_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	reflection_material.albedo_color = Color(REFLECTION_COLOR.r, REFLECTION_COLOR.g, REFLECTION_COLOR.b, 0.0)
	var s := (definition.radius if definition != null else 0.9) / 0.9
	# Reflection GEOMETRY is shared (SharedGeometry, immutable): the rise is a
	# NODE scale, the spot size a NODE scale and the fade lives in the private
	# reflection_material, so these meshes are never written after creation.
	for index in range(MAX_REFLECTIONS):
		var node := Node3D.new()
		node.name = "Reflection%d" % index
		node.top_level = true
		node.visible = false
		add_child(node)
		_add_part(node, SharedGeometry.cylinder(0.3 * s, 0.75 * s, 1.5 * s), Vector3(0.0, 0.75, 0.0) * s,
			Vector3.ZERO, reflection_material)
		_add_part(node, SharedGeometry.ball(0.3 * s), Vector3(0.0, 1.75, 0.0) * s, Vector3.ZERO, reflection_material)
		_add_part(node, SharedGeometry.torus(0.28 * s, 0.36 * s), Vector3(0.0, 2.15, 0.1) * s, Vector3(0.4, 0.0, 0.0),
			reflection_material)
		# A flat glowing disc on the sand marks the exact spot from above.
		_spot_base_radius = 0.9 * s
		var spot := SharedGeometry.cylinder(_spot_base_radius, _spot_base_radius, 0.02)
		reflection_spots.append(_add_part(node, spot, Vector3(0.0, 0.05, 0.0), Vector3.ZERO, reflection_material))
		for child in node.get_children():
			(child as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		reflection_nodes.append(node)


func _show_reflections() -> void:
	# Spot radius = the real danger radius (pool disc incl. contact margin,
	# or the lane half width at the lunge's end point).
	var danger_radius := _spot_base_radius
	if active_pattern != null:
		if active_pattern.kind == BossAttackPattern.Kind.VOLLEY and active_pattern.pulse_hazard != null:
			danger_radius = active_pattern.pulse_hazard.radius + active_pattern.pulse_hazard.contact_margin
		elif active_pattern.kind == BossAttackPattern.Kind.CHARGE:
			danger_radius = get_lane_half_width()
	var spot_scale := danger_radius / maxf(_spot_base_radius, 0.01)
	for spot in reflection_spots:
		spot.scale = Vector3(spot_scale, 1.0, spot_scale)
	for index in range(reflection_nodes.size()):
		var node := reflection_nodes[index]
		if index >= strike_points.size():
			node.visible = false
			continue
		node.visible = true
		node.global_position = strike_points[index]
		# Each reflection faces the Saint: a mirror image looking back.
		var back := global_position - strike_points[index]
		back.y = 0.0
		if back.length_squared() > 0.0001:
			node.global_rotation = Vector3(0.0, atan2(-back.x, -back.z), 0.0)
	_update_reflections()


func _update_reflections() -> void:
	# REFLECTION: rise out of the sand and brighten. STRIKE: fade out while
	# the real (orange/disc) marker takes over. Derived from state_time only.
	if reflection_material == null:
		return
	var alpha := 0.0
	var rise := 1.0
	if tell == Tell.REFLECTION and active_pattern != null:
		var p := clampf(state_time / maxf(active_pattern.reflection_seconds, 0.001), 0.0, 1.0)
		alpha = lerpf(0.15, 0.6, p)
		rise = p
	elif tell == Tell.STRIKE:
		var span := maxf(windup_seconds - strike_started_at, 0.001)
		alpha = lerpf(0.45, 0.0, clampf((state_time - strike_started_at) / span, 0.0, 1.0))
	reflection_material.albedo_color.a = alpha
	# The figure grows upward out of the sand while its ground spot stays flat
	# on the floor from the first frame (the spot IS the early tell's area).
	var stretch := Vector3(1.0, lerpf(0.15, 1.0, rise), 1.0)
	for index in range(mini(strike_points.size(), reflection_nodes.size())):
		var node := reflection_nodes[index]
		if node.visible:
			node.scale = stretch


func _hide_reflections() -> void:
	for node in reflection_nodes:
		node.visible = false


func _build_body_visual(radius: float, height: float, _color: Color) -> void:
	# Hide the capsule and build a tall robed pilgrim facing -Z. Robe, hood
	# and arms share hit_material (white hit flash, death collapse); the halo,
	# trim, eyes, tears and the water bowl keep their own colours.
	mesh.visible = false
	_body_height = height
	body_root = Node3D.new()
	body_root.name = "SaintBody"
	add_child(body_root)
	visual_root = body_root
	var s := radius / 0.9
	# Body GEOMETRY is shared (SharedGeometry, immutable; same exact sizes as
	# before): rise/sink, lean, arm prayers and the death collapse are NODE
	# transforms. Every material stays private (the halo recolours per tell).
	# The lunge lane (inherited _build_lane) stays PRIVATE: it is resized.
	_add_part(body_root, SharedGeometry.cylinder(0.38 * s, 0.85 * s, 1.8 * s), Vector3(0.0, 0.9, 0.0) * s,
		Vector3.ZERO, hit_material)
	_add_part(body_root, SharedGeometry.box(Vector3(0.85, 0.75, 0.55) * s), Vector3(0.0, 2.05, 0.0) * s, Vector3(0.12, 0.0, 0.0), hit_material)
	# Hood and gaunt head, bowed forward.
	_add_part(body_root, SharedGeometry.ball(0.36 * s), Vector3(0.0, 2.6, 0.05) * s, Vector3.ZERO, hit_material)
	_add_part(body_root, SharedGeometry.ball(0.27 * s), Vector3(0.0, 2.55, -0.14) * s, Vector3.ZERO, hit_material)
	var trim := _flat_material(ROBE_TRIM_COLOR)
	_add_part(body_root, SharedGeometry.cylinder(0.86 * s, 0.88 * s, 0.1 * s), Vector3(0.0, 0.06, 0.0) * s,
		Vector3.ZERO, trim)
	_add_part(body_root, SharedGeometry.box(Vector3(0.12, 1.5, 0.04) * s), Vector3(0.0, 1.2, -0.62) * s, Vector3(-0.22, 0.0, 0.0), trim)
	# Cracked halo (its colour also signals the tell stage, see visuals).
	halo_material = _flat_material(HALO_COLOR)
	_add_part(body_root, SharedGeometry.torus(0.34 * s, 0.42 * s), Vector3(0.0, 2.95, 0.22) * s,
		Vector3(0.45, 0.0, 0.0), halo_material)
	# Thin arms on shoulder pivots, cupping a bowl of poisoned water.
	var water := _flat_material(TEAR_COLOR)
	for side in [-1.0, 1.0]:
		var pivot := Node3D.new()
		pivot.position = Vector3(0.5 * side, 2.3, -0.05) * s
		body_root.add_child(pivot)
		arm_pivots.append(pivot)
		_add_part(pivot, SharedGeometry.box(Vector3(0.2, 0.95, 0.2) * s), Vector3(0.05 * side, -0.45, -0.15) * s,
			Vector3(-0.35, 0.0, 0.12 * side), hit_material)
		_add_part(pivot, SharedGeometry.ball(0.16 * s), Vector3(0.0, -0.95, -0.42) * s, Vector3.ZERO, water)
	# Glowing eyes and two streaks of tears.
	for side in [-1.0, 1.0]:
		_add_part(body_root, SharedGeometry.box(Vector3(0.09, 0.05, 0.04) * s), Vector3(0.1 * side, 2.58, -0.4) * s,
			Vector3.ZERO, water)
		_add_part(body_root, SharedGeometry.box(Vector3(0.035, 0.35, 0.03) * s), Vector3(0.1 * side, 2.38, -0.38) * s,
			Vector3.ZERO, water)
