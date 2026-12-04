extends "res://scripts/enemies/enemy.gd"

# ---------------------------------------------------------------------------
# SpecialistEnemy: the small shared layer of the Combat and Identity
# specialists (Carrion Vulture, Burrowing Scorpion). It still is an Enemy
# (enemy.gd): damage, death, the ONE `defeated` signal, kill XP, drops, bleed,
# hit flash, distance cleanup and the contact judge are NOT duplicated here.
# This file only adds what both specialists share:
#
# ONE DAMAGE/INFECTION POLICY (answered by the concrete state machine)
#   is_targetable()    can bullets, ricochets, the Scythe, bleed ticks and
#                      knockback affect this body right now?
#   is_striking()      is the marked strike circle harmful right now?
#   is_body_harmful()  does ordinary body contact infect right now?
# From those, can_take_damage() / can_infect() / is_touching_player() are
# derived ONCE here, so projectile pierce, ricochet target selection, melee,
# bleed suspension (enemy.gd UNTARGETABLE PHASES) and the contact poll all
# follow the same answer. A rejected hit never consumes pierce, never adds
# bleed and never rewards anything.
#
# FIXED, FULLY WARNED STRIKES
# strike_center is snapshotted when a warning starts and never follows the
# player. The ground marker (an outline ring of the exact strike_radius plus a
# fill that grows) is a top_level child: world anchored, freed with the enemy.
# Every timer advances from _physics_process (enemy.gd), which stops while the
# tree is paused, so pause, modals, results and travel freeze the warning: an
# attack can never snap onto the player after a pause.
#
# ATTACK BUDGET
# A committed attack (warning to strike) reserves a slot of the run-owned
# SpecialistAttackBudget (SpawnDirector.attack_budget). The slot is released
# when the attack ends, on a real death and in _exit_tree (despawn, cap
# replacement, area clean-up, teardown); the budget also prunes dead holders.
#
# BEHAVIOR SEED
# behavior_seed (assigned by the SpawnDirector) seeds circle times, orbit
# directions and other cosmetic choices, so seeded runs are reproducible.
# ---------------------------------------------------------------------------

const STATE_HISTORY_LIMIT := 32
# Matches HazardDefinition.contact_margin: "a good part of the body" inside.
const CONTACT_MARGIN := 0.2
const MARKER_LIFT := 0.06
const STRIKE_FLASH_COLOR := Color(1.0, 0.95, 0.7)
const RECOVERY_GLOW := Color(1.0, 0.86, 0.3)
const RECOVERY_GLOW_ENERGY := 0.9

var special: SpecialistAttack
var attack_budget: SpecialistAttackBudget
# Seconds of ACTIVE play spent in the current state.
var state_time: float = 0.0
var cooldown_remaining: float = 0.0
# Continuous on-screen time (resets whenever the body leaves the screen).
var visible_time: float = 0.0
var screen_margin: float = 48.0
# Test hook: -1 uses the real camera, 0 forces "off screen", 1 "on screen".
var screen_check_override: int = -1
var behavior_rng := RandomNumberGenerator.new()
# The FIXED centre and radius of the current strike (see header).
var strike_center := Vector3.ZERO
var strike_radius: float = 1.6
# Diagnostics for validation and the debug inspector (never gameplay).
var attacks_started: int = 0
var strikes: int = 0
var budget_refusals: int = 0
var marker: Node3D
var _marker_ring: MeshInstance3D
var _marker_fill: MeshInstance3D
var _marker_ring_material: StandardMaterial3D
var _marker_fill_material: StandardMaterial3D
var _marker_color := Color(1.0, 0.35, 0.1)
var _anim_clock: float = 0.0


func bind_attack_budget(budget: SpecialistAttackBudget) -> void:
	# Called by SpawnDirector BEFORE add_child().
	attack_budget = budget


func _ready() -> void:
	# Enemy._ready() sizes the capsule, builds the body (_build_body_visual)
	# and connects the contact area; then the attack module is prepared.
	super()
	special = _resolve_attack()
	screen_margin = special.screen_margin
	strike_radius = special.strike_radius
	if behavior_seed != 0:
		behavior_rng.seed = behavior_seed
	else:
		behavior_rng.randomize()
	_build_marker()


func _default_attack() -> SpecialistAttack:
	# Overridden: the module type this specialist expects.
	return SpecialistAttack.new()


func _resolve_attack() -> SpecialistAttack:
	# The definition's module when it has the expected type, else defaults.
	# Always a sanitized copy: the shared resource is never written.
	var fallback := _default_attack()
	var source: SpecialistAttack = definition.special_attack if definition != null else null
	if source == null or source.get_script() != fallback.get_script():
		source = fallback
	return source.sanitized()


# ------------------------------------------------------- policy queries --

func is_targetable() -> bool:
	return true


func is_striking() -> bool:
	return false


func is_body_harmful() -> bool:
	return false


func accepts_knockback() -> bool:
	return is_targetable()


func can_take_damage() -> bool:
	return not is_dead and is_targetable()


func can_infect() -> bool:
	return not is_dead and (is_striking() or is_body_harmful())


func is_touching_player() -> bool:
	# The contact poll asks every enemy; a strike counts inside its marked
	# circle, a harmful body through the ordinary ContactArea overlap.
	if is_dead or not is_instance_valid(player):
		return false
	if is_striking():
		return is_point_in_strike(player.global_position)
	if is_body_harmful():
		return super()
	return false


func is_point_in_strike(point: Vector3) -> bool:
	var offset := point - strike_center
	offset.y = 0.0
	return offset.length() <= strike_radius + CONTACT_MARGIN


func apply_knockback(direction: Vector3, strength: float) -> void:
	# Committed and untargetable phases ignore pushes (the fixed aim stays
	# honest); enemy.gd applies resistance and clamps the rest.
	if not accepts_knockback():
		return
	super(direction, strength)


func accepts_body_shove() -> bool:
	# BODY COLLISIONS (enemy.gd): the body is solid whenever the concrete
	# state machine reports is_grounded() (a landed Vulture, a surfaced
	# Scorpion); airborne and buried phases never block or push anyone. A
	# walking push may move it only in the same phases that accept weapon
	# knockback, so committed strikes keep their fixed aim.
	return super() and accepts_knockback()


func get_specialist_state_name() -> String:
	# Overridden: the current state's enum name (probes, inspector, tests).
	return ""


func specialist_snapshot() -> Dictionary:
	# Plain-data probe for the debug inspector and tests.
	return {"id": definition.id if definition != null else &"", "state": get_specialist_state_name(),
		"state_time": snappedf(state_time, 0.01), "targetable": can_take_damage(), "harmful": can_infect(),
		"striking": is_striking(), "slot": holds_attack_slot(), "cooldown": snappedf(cooldown_remaining, 0.01),
		"visible_time": snappedf(visible_time, 0.01), "strike_center": strike_center,
		"bleed_stacks": bleed_stacks.size(), "health": snappedf(health, 0.01), "attacks": attacks_started,
		"strikes": strikes, "budget_refusals": budget_refusals}


func debug_ready_attack() -> void:
	# Fixture/test helper: skip only the cooldown and circling delay. Every
	# fairness gate (on screen, range, budget) still applies.
	cooldown_remaining = 0.0
	_on_attack_requested()


func _on_attack_requested() -> void:
	pass


# ---------------------------------------------------------------- clocks --

func tick_clocks(delta: float) -> void:
	# Called first by the concrete _behavior_velocity() (physics, PLAYING).
	state_time += delta
	_anim_clock += delta
	cooldown_remaining = maxf(0.0, cooldown_remaining - delta)
	if _is_on_screen():
		visible_time += delta
	else:
		visible_time = 0.0


func record_state(history: Array[int], value: int) -> void:
	history.append(value)
	if history.size() > STATE_HISTORY_LIMIT:
		history.remove_at(0)


func _is_on_screen() -> bool:
	# The body's centre projects inside the viewport, screen_margin pixels
	# from the edge, and in front of the camera. No attack starts off screen.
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
	var rect := get_viewport().get_visible_rect().grow(-screen_margin)
	return rect.has_point(camera.unproject_position(point))


# ---------------------------------------------------------------- budget --

func reserve_attack_slot() -> bool:
	if attack_budget == null:
		return true
	var kind: StringName = definition.id if definition != null else &"specialist"
	if attack_budget.try_reserve(self, kind, special.max_concurrent):
		return true
	budget_refusals += 1
	return false


func release_attack_slot() -> void:
	if attack_budget != null:
		attack_budget.release(self)


func holds_attack_slot() -> bool:
	return attack_budget != null and attack_budget.holds(self)


func _on_death() -> void:
	# Runs once right after is_dead (enemy.gd). Variants call super() first.
	release_attack_slot()
	hide_marker()


func _exit_tree() -> void:
	# Despawn, cap replacement, area clean-up and teardown never keep a slot
	# (nor a temporary body exception, released by enemy.gd).
	release_attack_slot()
	super()


# ---------------------------------------------------------------- marker --

func _build_marker() -> void:
	marker = Node3D.new()
	marker.name = "StrikeMarker"
	marker.top_level = true
	marker.visible = false
	add_child(marker)
	_marker_ring_material = make_material(Color(_marker_color.r, _marker_color.g, _marker_color.b, 0.8), true)
	_marker_fill_material = make_material(Color(_marker_color.r, _marker_color.g, _marker_color.b, 0.25), true)
	# Shared, immutable geometry sized once from strike_radius: the fill grows
	# by NODE scale (update_marker) and the colours/alpha live in the private
	# marker materials above, so neither mesh is ever written after this.
	_marker_ring = add_part(marker, SharedGeometry.torus(maxf(0.1, strike_radius - 0.12), strike_radius, 48, 6),
		Vector3.ZERO, _marker_ring_material)
	_marker_fill = add_part(marker, SharedGeometry.cylinder(strike_radius, strike_radius, 0.02, 40),
		Vector3.ZERO, _marker_fill_material)


func show_marker(color: Color) -> void:
	# Places the marker at the FIXED strike_center (see header).
	if marker == null:
		return
	_marker_color = color
	_marker_ring_material.albedo_color = Color(color.r, color.g, color.b, 0.7)
	_marker_fill_material.albedo_color = Color(color.r, color.g, color.b, 0.2)
	marker.global_position = Vector3(strike_center.x, strike_center.y + MARKER_LIFT, strike_center.z)
	marker.visible = true
	update_marker(0.0)


func update_marker(progress: float) -> void:
	# progress 0..1 through the warning: the fill grows to the exact radius.
	if marker == null or not marker.visible:
		return
	var p := clampf(progress, 0.05, 1.0)
	_marker_fill.scale = Vector3(p, 1.0, p)
	_marker_fill_material.albedo_color.a = 0.18 + 0.32 * p
	_marker_ring_material.albedo_color.a = 0.6 + 0.35 * p


func flash_marker() -> void:
	# The strike itself: the whole marked circle lights up.
	if marker == null:
		return
	marker.visible = true
	_marker_fill.scale = Vector3.ONE
	_marker_fill_material.albedo_color = Color(STRIKE_FLASH_COLOR.r, STRIKE_FLASH_COLOR.g, STRIKE_FLASH_COLOR.b, 0.65)
	_marker_ring_material.albedo_color = Color(STRIKE_FLASH_COLOR.r, STRIKE_FLASH_COLOR.g, STRIKE_FLASH_COLOR.b, 0.95)


func hide_marker() -> void:
	if marker != null:
		marker.visible = false


func is_marker_visible() -> bool:
	return marker != null and marker.visible


# --------------------------------------------------------- visual helpers --

static func make_material(color: Color, unshaded: bool = false) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	if color.a < 0.999:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if unshaded:
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return material


static func add_part(parent: Node3D, shape: Mesh, offset: Vector3, material: Material) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.mesh = shape
	part.material_override = material
	part.position = offset
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(part)
	return part


static func box(size: Vector3) -> BoxMesh:
	# A PRIVATE, resizable box (the Carrion Vulture's dive lane is resized at
	# runtime). Immutable body parts use SharedGeometry.box() instead.
	var shape := BoxMesh.new()
	shape.size = size
	return shape


static func face_towards(node: Node3D, direction: Vector3) -> void:
	# Turn a visual (never the hitbox) to a horizontal direction; -Z forward.
	direction.y = 0.0
	if node == null or direction.length_squared() < 0.0001:
		return
	node.rotation.y = atan2(-direction.x, -direction.z)


func _base_glow() -> Dictionary:
	return super()
