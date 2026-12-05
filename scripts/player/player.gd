extends CharacterBody3D

# Character and weapon data come from CharacterDefinition/WeaponDefinition
# resources (data/characters, data/weapons) listed by the catalog. Player
# no longer contains "if this is the Scattergunner" branches: every difference
# between the pistol, scythe and shotgun is a value in a .tres file.
# Signals request gameplay objects from the arena; they are not parented
# to the moving player, so projectiles and slashes stay in world space.
#
# UPGRADES
# The old three fixed upgrade slots are gone. Player owns one UpgradeState
# (scripts/upgrades/upgrade_state.gd) holding this run's ranks; its
# WeaponStats are the final, capped numbers every attack uses. Each attack
# copies those numbers into an AttackPayload SNAPSHOT that travels with the
# signal, so an upgrade chosen mid-flight never alters existing projectiles.
# Upgrade-specific behavior is driven by stat values, not by upgrade IDs:
#   crit_chance > 0            roll a critical hit per projectile
#   double_blast_chance > 0    maybe schedule ONE weaker follow-up volley
#   whirlwind_every > 0        every Nth swing becomes a 360-degree swing
#   dash_cooldown > 0          Sand Step dash on the "dash" action (Space);
#                              a weapon may own it from rank 0
#                              (WeaponDefinition.base_dash_*, the Reaper)
#   hot_barrel_every > 0       every Nth valid trigger pull is ONE hot salvo
#   impact_damage > 0          each trigger shares one Heavy Impact budget
#   soul_harvest_every > 0     every Nth scythe kill: short walk-speed burst
#
# HOT BARREL (run-owned, this Player)
# hot_barrel_counter counts VALID trigger pulls of a projectile weapon:
# _perform_attack() only runs for an enabled, unpaused, ready, aimed attack,
# so blocked/paused/disabled attempts never count. Projectiles, pellets,
# impacts, ricochets and Double Blast follow-ups never count. When the counter
# reaches hot_barrel_every, THIS trigger fires one empowered salvo
# (AttackPayload.make_empowered) and the counter restarts at 0; a rank change
# never banks catch-up shots (at most one empowered salvo per trigger).
# Restart creates a new Player (counter 0); area travel keeps it.
#
# SOUL HARVEST (run-owned, this Player)
# CombatController reports every ACCEPTED scythe kill (DamageSource: direct
# melee or primary bleed) once through register_scythe_kill(). Every
# soul_harvest_every-th one starts (or REFRESHES, never stacks) a walking
# buff of soul_speed_mult for soul_seconds of active time; the duration only
# counts down in physics steps with combat enabled, so pause/modals/travel
# freeze it. get_walk_speed() applies it under MAX_WALK_MULTIPLIER together
# with blessings and identity; the Sand Step dash never uses it.
#
# The choices come from endless character LEVELS (kill XP collected as
# Mutation Shards, owned by the arena's RunState), not from fixed kill
# milestones. Player
# still owns only the weapon ranks; the character level is not stored here.
#
# CONTROLLER AIM AND INPUT
# Movement, attack and dash are read through the GameInput autoload:
#   - movement: GameInput.get_move_vector() (WASD/arrows unchanged, left
#     stick with the player's radial move deadzone);
#   - aim: the LAST MEANINGFUL AIMING INPUT decides (GameInput aim source).
#     MOUSE keeps the original camera-ray aim. STICK maps the right stick
#     from SCREEN space onto the horizontal XZ plane through the live camera
#     basis (stick up = away from the camera on screen). Inside the aim
#     deadzone the last valid stick direction is retained; before the first
#     stick input the last movement direction is used, so a pad player can
#     attack without ever touching the right stick. Optional smoothing
#     (InputSettings.aim_response) turns the aim towards the stick instead
#     of snapping. A small ground arrow shows the stick aim direction;
#   - attack/dash: GameInput.gameplay_pressed / gameplay_just_pressed, which
#     ignore a button still held from closing a menu (see GameInput).
# Holding the aim stick never fires by itself: attacking needs the attack
# action (right trigger by default), exactly like the mouse button.
#
# PRESENTATION
# CharacterDefinition decides whether the shared scene's sprite art is used
# (uses_scene_sprite / sprite_frames). Without art the coloured capsule and
# the weapon model stay visible. WeaponDefinition.model_kind chooses the
# code-built weapon: BOX (pistol, shotgun) or SCYTHE (Desert Reaper). A
# scythe swing rotates the model across the payload's REAL arc, centred on
# the aim, in WeaponDefinition.swing_seconds; the ground sector drawn by the
# arena shows the exact reach and arc of the one hit test.
#
# BODY COLLISIONS (rules and layers: scripts/physics/body_contacts.gd)
# The player is blocked by grounded enemy bodies (layer value 16) and walls, and
# enemies are blocked by the player; nothing an enemy does ever moves the
# player. Walking into a pushable enemy offers it the pressing part of the
# walking velocity (at most MAX_PLAYER_SHOVE_CONTACTS contacts per step); the
# enemy's data decides how much it yields (Walker/Runner/Scarab with real
# resistance, Jackal/surfaced Scorpion slightly, a landed Vulture lightly,
# Tank/Bloated/bosses not at all) and it only moves if it has room, so a
# crowded line or a wall stops the player instead of a pushed train.
# Sand Step (dash + grace) drops the enemy-body bit: it phases through bodies,
# never walls. When protection ends inside a body, that body is excepted
# until the two separate (no pop), while contact infection is judged as
# before by the enemies' ContactAreas.
const CHARACTERS := preload("res://scripts/characters/character_catalog.gd")
const BODY := preload("res://scripts/physics/body_contacts.gd")
const ImpactContext := preload("res://scripts/combat/impact_context.gd")
signal shot_requested(origin: Vector3, direction: Vector3, payload: AttackPayload, critical: bool)
signal melee_requested(origin: Vector3, direction: Vector3, payload: AttackPayload, critical: bool)
# Sand Step feedback for the HUD/tests, and the end of contact protection so
# the arena can re-check enemies that are still overlapping the player.
signal dash_started(direction: Vector3)
signal contact_protection_ended

# SAND STEP TIMING (seconds). The dash itself lasts DASH_DURATION and moves
# dash_distance units (about 28-34 units/s instead of the normal 8). Contact
# is ignored during the dash plus DASH_GRACE afterwards: 0.28 s in total, a
# short, readable "slip through the crowd" window, not invulnerability. When
# it ends, the arena immediately checks for enemies still overlapping the
# player, so ending a dash INSIDE a zombie is still instant contact death.
const DASH_DURATION := 0.16
const DASH_GRACE := 0.12
const DASH_TIME_MARGIN := 0.05
const DASH_ACTION := &"dash"
const DASH_COLOR := Color(1.0, 0.78, 0.42)

# STATUS VISUALS
# The arena owns infection and hit immunity (RunState) and pushes them here
# once per frame with set_status_visuals(). The body material (and optional
# AnimatedSprite3D) then shows, in priority order:
#   1. the warm Sand Step glow while dash protection is active;
#   2. a sickly green pulse while infected, pulsing faster when time is short;
#   3. no glow while healthy.
# Hit immunity is shown separately by blinking the body semi-transparent.
# The pulse/blink phase comes from the arena's run clock, so it freezes with
# the pause menu and the upgrade modal like everything else.
const INFECTION_COLOR := Color(0.35, 1.0, 0.3)
const SOUL_COLOR := Color(0.55, 0.85, 1.0)
const IMMUNITY_BLINK_HZ := 8.0
const IMMUNITY_TRANSPARENCY := 0.55

# MOVEMENT PHASE (a deliberately tiny state machine)
#   NORMAL   -> DASHING  request_dash() succeeded (Sand Step owned and ready)
#   DASHING  -> GRACE    dash distance used up (or its safety timer ran out)
#   GRACE    -> NORMAL   DASH_GRACE elapsed; emits contact_protection_ended
# Contact protection is simply "phase != NORMAL". Making the end of
# protection ONE explicit transition is the point: the arena's overlap
# re-check hangs off that edge, so a missed timer branch can no longer leave
# the player immune until they leave and re-enter a zombie. Combat
# enable/disable is NOT part of this machine: it is the arena's flow state
# (pause/upgrade/result) projected onto the player and is orthogonal to
# movement; the dash cooldown is an independent timer for the same reason.
enum MovePhase { NORMAL, DASHING, GRACE }

# BLESSINGS
# A temporary oasis blessing (BlessingState, owned by the arena) reaches the
# Player ONLY as two plain multipliers pushed through
# set_blessing_modifiers(); Player never stores the blessing, never changes
# movement_speed, its UpgradeState or any definition resource:
#   blessing_move_multiplier         scales WALKING velocity only. The Sand
#                                    Step dash keeps its own distance, speed
#                                    and protection window untouched.
#   blessing_attack_rate_multiplier  get_attack_interval() divides the FINAL
#                                    weapon interval (after upgrades/caps)
#                                    by it, but never below the weapon's
#                                    existing interval floor and never above
#                                    the unblessed interval.
# Both are recomputed from the live stats on every use, so an expiring or
# replaced blessing simply returns them to 1.0: nothing is divided back and
# nothing can drift or stack across frames. They are clamped here as a final
# guard (MAX_BLESSING_*). The pump cue and Double Blast keep their timing
# rules: the pump is still scheduled inside the (now shorter) cooldown.
const MAX_BLESSING_MOVE_MULTIPLIER := 1.5
const MAX_BLESSING_ATTACK_RATE_MULTIPLIER := 1.5
# Total WALKING multiplier a temporary perk (Soul Harvest) may reach together
# with blessings and identity. It never lowers what those already give.
const MAX_WALK_MULTIPLIER := 1.5

@export var movement_speed: float = 8.0
var blessing_move_multiplier: float = 1.0
var blessing_attack_rate_multiplier: float = 1.0

# Only this Player owns ranks and cooldowns. A new scene always resets them,
# while RunSession remembers just the character and Endless/Survival choice.
var character_id: int = 0
var character: CharacterDefinition
var weapon: WeaponDefinition
var upgrades: UpgradeState
# All gameplay randomness of this player (critical hits, Double Blast).
# Validation seeds it (combat_rng.seed = ...) for reproducible checks.
var combat_rng := RandomNumberGenerator.new()
var shot_cooldown: float = 0.0
var weapon_pivot: Node3D
var weapon_mesh: MeshInstance3D
var weapon_tween: Tween
var body_material: StandardMaterial3D

# The arena switches this off while an upgrade modal is being opened and
# permanently once the run has a result. It blocks new attacks and freezes
# the delayed follow-up cue below, so no sound or shot can belong to a run
# that has already ended. Scene reload creates a new Player set to true.
var combat_enabled := true
# Set only by the debug fixture overlay. GUI event consumption alone cannot
# stop Input.is_action_pressed polling, so pointer and typing gates are explicit.
var debug_pointer_blocked := false
var debug_typing := false

# Seconds until the weapon's delayed follow-up sound (shotgun pump), or a
# negative value when nothing is scheduled. It is counted down inside
# _physics_process, which Godot stops while the tree is paused, and it is
# destroyed with this node on Restart or Back to Title. That ties the cue to
# this live Player and run instead of to a global timer that could outlive it.
var follow_up_remaining: float = -1.0

# DOUBLE BLAST: at most ONE pending follow-up volley. It is a snapshot with
# is_follow_up = true, and only non-follow-up attacks may roll a new one, so
# a follow-up can never trigger itself. Like the pump cue it freezes with
# pause/upgrade selection and dies with this node.
var pending_volley: AttackPayload = null
var pending_volley_direction := Vector3.ZERO
var pending_volley_remaining: float = -1.0
var double_blast_count: int = 0

# WHIRLWIND: counts ordinary swings; the Nth swing is radial and resets it.
var swing_counter: int = 0
var whirlwind_count: int = 0

# HOT BARREL (see header): valid trigger pulls since the last hot salvo.
var hot_barrel_counter: int = 0
var hot_salvos: int = 0
# Valid projectile triggers in total (diagnostics for validation).
var projectile_triggers: int = 0

# SOUL HARVEST (see header).
var soul_kill_counter: int = 0
var soul_buff_remaining: float = 0.0
var soul_buff_multiplier: float = 1.0
var soul_procs: int = 0
var soul_kills_counted: int = 0

# SAND STEP state. dash_cooldown_remaining counts from the START of a dash.
var move_phase: MovePhase = MovePhase.NORMAL
var dash_time_remaining: float = 0.0
var dash_protection_remaining: float = 0.0
var dash_cooldown_remaining: float = 0.0
var dash_direction := Vector3.ZERO
var dash_speed: float = 0.0
var dash_distance_left: float = 0.0
var dash_count: int = 0
# Last non-zero movement input, the final fallback direction for a dash.
var last_move_direction := Vector3.FORWARD
var _dash_action_available := false

# Body collisions (see BODY COLLISIONS). The restore flag is set when contact
# protection ends and handled in the next movement step, inside physics.
var _body_release: BODY.OverlapRelease = BODY.OverlapRelease.new()
var _body_restore_pending := false
# Position after the last physics step (idle guard in _physics_process). INF
# forces the first step to resolve motion.
var _motion_anchor := Vector3.INF
# Diagnostics for validation (never read by gameplay).
var body_shoves_sent: int = 0
var body_restore_overlaps: int = 0

# Status pushed by the arena (see STATUS VISUALS). warning: 0 calm,
# 1 urgent, 2 critical. Read by validation as plain values.
var status_infected := false
var status_warning: int = 0
var status_immune := false
var _status_clock: float = 0.0
var body_mesh: MeshInstance3D
# Optional 2.5D sprite representation; driven by movement/aim facing and kept
# synchronized with the status visuals above.
var body_sprite: AnimatedSprite3D
var _last_facing := "down"

# Controller aim state (see CONTROLLER AIM AND INPUT). The stick
# direction belongs to this Player, so every new run starts without one.
var stick_aim_direction := Vector3.ZERO
var aim_indicator: MeshInstance3D
# Last aim direction used this physics step (validation reads it).
var current_aim_direction := Vector3.ZERO
const AIM_INDICATOR_DISTANCE := 1.35
# Aim smoothing: response 1.0 turns at AIM_SMOOTH_MIN_RATE (rad/s-like
# exponential rate); response 0.0 snaps instantly.
const AIM_SMOOTH_MIN_RATE := 6.0
const AIM_SMOOTH_MAX_RATE := 40.0


func _ready() -> void:
	character_id = clampi(RunSession.selected_character, 0, CHARACTERS.count() - 1)
	character = CHARACTERS.get_definition(character_id)
	weapon = character.weapon
	# A fresh, empty rank table for this run (see UpgradeState).
	upgrades = UpgradeState.new(character)
	combat_rng.randomize()
	# Guard against a project without the action, which would otherwise spam
	# errors every physics step instead of simply disabling the key.
	_dash_action_available = InputMap.has_action(DASH_ACTION)
	# Duplicate material before tinting: selecting a character must not
	# recolor shared resources used by another scene or future instance.
	body_mesh = get_node_or_null("MeshInstance3D") as MeshInstance3D
	if body_mesh != null:
		body_material = StandardMaterial3D.new()
		body_material.albedo_color = character.body_color
		body_mesh.material_override = body_material
	# Generalized sprite selection: the shared
	# scene's sprite sheet is the Gunslinger's art, not a universal
	# replacement. CharacterDefinition.uses_sprite_art() decides per character
	# (see PRESENTATION); Jean-Luc's frames, import settings and the sprite/
	# shadow nodes stay untouched. Characters without art keep their distinct
	# body colour and their visible weapon (the Reaper's scythe included).
	var supplied_sprite := get_node_or_null("AnimatedSprite3D") as AnimatedSprite3D
	var uses_sprite := character.uses_sprite_art() and supplied_sprite != null
	if uses_sprite and character.sprite_frames != null:
		supplied_sprite.sprite_frames = character.sprite_frames
	if supplied_sprite != null:
		supplied_sprite.visible = uses_sprite
	body_sprite = supplied_sprite if uses_sprite else null
	var shadow := get_node_or_null("Shadow") as Sprite3D
	if shadow != null:
		PixelShadows.configure_sprite(shadow)
	if body_mesh != null:
		body_mesh.visible = not uses_sprite
	_build_weapon_model()
	_build_aim_indicator()
	# Solid enemy bodies block the player from the first frame.
	_refresh_body_collision()


func _build_weapon_model() -> void:
	# Rotate this pivot to aim, not the CharacterBody3D itself. The arena's
	# camera is a child of Player and must not orbit whenever the mouse moves.
	weapon_pivot = Node3D.new()
	weapon_pivot.name = "WeaponPivot"
	add_child(weapon_pivot)
	weapon_pivot.position = Vector3(0, 0.95, 0)
	# weapon_mesh is the SWING ORIGIN: an empty MeshInstance3D exactly at the
	# pivot (the hands). The visible model is its child, so a melee swing
	# rotates the whole weapon around the hands, and hiding weapon_mesh hides
	# every part of it (the merge check reads weapon_mesh.visible).
	weapon_mesh = MeshInstance3D.new()
	weapon_mesh.name = "WeaponModel"
	weapon_pivot.add_child(weapon_mesh)
	if weapon.model_kind == WeaponDefinition.ModelKind.SCYTHE:
		weapon_mesh.add_child(_build_scythe())
	else:
		var block := MeshInstance3D.new()
		block.name = "Box"
		# The box dimensions and color are presentation data on the weapon.
		# Its local -Z axis is "forward" because look_at() points -Z at the
		# target.
		var shape := BoxMesh.new()
		shape.size = weapon.model_size
		var material := StandardMaterial3D.new()
		material.albedo_color = weapon.model_color
		shape.material = material
		block.mesh = shape
		block.position.z = -shape.size.z * 0.5 - 0.3
		weapon_mesh.add_child(block)
	# Hide the weapon only when sprite art that already draws it is active,
	# so it does not clip through the 2.5D character art.
	if body_sprite != null and character.hide_weapon_with_sprite:
		weapon_mesh.visible = false


func _build_scythe() -> MeshInstance3D:
	# A clearly identifiable, original code-built scythe (no art assets):
	#   shaft   a long dark-wood cylinder along local -Z (the aim direction),
	#           held near its end so most of it extends forward
	#   collar  a small metal band where the blade meets the shaft
	#   blade   a flat curved steel crescent at the far end, perpendicular to
	#           the shaft and sweeping back towards the holder, readable from
	#           the tilted top-down camera
	# The returned node is the shaft; the parts are its children, so the swing
	# rotates the whole scythe around the pivot (the player's hands).
	var length := maxf(0.6, weapon.model_size.z)
	var radius := clampf(weapon.model_size.x * 0.5, 0.015, 0.08)
	var shaft := MeshInstance3D.new()
	shaft.name = "Scythe"
	var tube := CylinderMesh.new()
	tube.top_radius = radius
	tube.bottom_radius = radius * 1.15
	tube.height = length
	var wood := StandardMaterial3D.new()
	wood.albedo_color = weapon.model_color
	wood.roughness = 0.8
	tube.material = wood
	shaft.mesh = tube
	# CylinderMesh is vertical: lay it along -Z; the grip end sits 0.25 m
	# behind the pivot, the head end at -(length - 0.25).
	shaft.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	shaft.position = Vector3(0.0, 0.0, -length * 0.5 + 0.25)
	# Children are placed in shaft-local space; undo the shaft rotation once.
	var head := Node3D.new()
	head.name = "Head"
	head.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	head.position = Vector3(0.0, length * 0.5, 0.0)
	shaft.add_child(head)
	var steel := StandardMaterial3D.new()
	steel.albedo_color = Color(0.86, 0.88, 0.9)
	steel.metallic = 0.6
	steel.roughness = 0.3
	steel.emission_enabled = true
	steel.emission = Color(0.35, 0.36, 0.38)
	steel.cull_mode = BaseMaterial3D.CULL_DISABLED
	var collar := MeshInstance3D.new()
	collar.name = "Collar"
	var band := BoxMesh.new()
	band.size = Vector3(radius * 3.2, radius * 3.2, 0.12)
	band.material = steel
	collar.mesh = band
	head.add_child(collar)
	var blade := MeshInstance3D.new()
	blade.name = "Blade"
	blade.mesh = _scythe_blade_mesh(steel)
	head.add_child(blade)
	return shaft


static func _scythe_blade_mesh(material: Material) -> ArrayMesh:
	# Flat crescent in the head's local XZ plane: it leaves the shaft tip
	# sideways (+X) and curves back towards the holder (+Z), thick at the
	# root and tapering to a point. Two arcs (outer edge, inner edge).
	var outer := PackedVector3Array()
	var inner := PackedVector3Array()
	var segments := 14
	for index in range(segments + 1):
		var t := float(index) / float(segments)
		var angle := lerpf(-0.15, 1.45, t)
		var outer_radius := 0.95
		var width := lerpf(0.26, 0.0, t)
		var center := Vector3(0.0, 0.0, 0.62)
		outer.append(center + Vector3(sin(angle) * outer_radius, 0.0, -cos(angle) * outer_radius))
		inner.append(center + Vector3(sin(angle) * (outer_radius - width), 0.0, -cos(angle) * (outer_radius - width)))
	var vertices := PackedVector3Array()
	for index in range(segments):
		vertices.append_array(PackedVector3Array([outer[index], outer[index + 1], inner[index],
			inner[index], outer[index + 1], inner[index + 1]]))
	var normals := PackedVector3Array()
	normals.resize(vertices.size())
	normals.fill(Vector3.UP)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	return mesh


func _build_aim_indicator() -> void:
	# A small flat arrow on the ground that shows the STICK aim direction
	# (mouse players already see the crosshair). Cosmetic only, no physics.
	aim_indicator = MeshInstance3D.new()
	aim_indicator.name = "AimIndicator"
	var geometry := ImmediateMesh.new()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.albedo_color = Color(1.0, 0.88, 0.55, 0.75)
	geometry.surface_begin(Mesh.PRIMITIVE_TRIANGLES, material)
	for vertex in [Vector3(0.0, 0.0, -0.35), Vector3(0.22, 0.0, 0.1), Vector3(-0.22, 0.0, 0.1)]:
		geometry.surface_add_vertex(vertex)
	geometry.surface_end()
	aim_indicator.mesh = geometry
	aim_indicator.visible = false
	add_child(aim_indicator)
	aim_indicator.position = Vector3(0.0, 0.08, 0.0)


func _physics_process(delta: float) -> void:
	# Input.get_vector() normalizes diagonal input. Map its Y axis to world
	# Z because the arena is horizontal on X/Z, with world Y reserved for height.
	# GameInput applies the radial stick deadzone; keys
	# still report full strength, so keyboard movement is unchanged.
	var input_direction: Vector2 = GameInput.get_move_vector()
	if debug_typing:
		input_direction = Vector2.ZERO
	var move_direction := Vector3(input_direction.x, 0.0, input_direction.y)
	if move_direction.length_squared() > 0.0001:
		last_move_direction = move_direction.normalized()

	# Aim even between attacks. A direction of zero means the mouse ray
	# has no useful intersection, so skip aiming/firing safely in that case.
	# The stick aims instead when it was the last aiming input.
	var direction := _compute_aim_direction(delta)
	current_aim_direction = direction
	_update_aim_indicator(direction)

	# Dash timers run before movement so a dash started this step moves now.
	# A new dash needs combat enabled: no dashing out of a result screen or
	# during the frame in which an upgrade modal is being opened.
	_update_dash_timers(delta)
	if combat_enabled and not debug_typing and not _pointer_blocked() and _dash_action_available \
			and GameInput.gameplay_just_pressed(DASH_ACTION):
		request_dash(choose_dash_direction(move_direction, direction))
	# After the phase is final for this step: phase through bodies while
	# protected, restore blocking (with overlap release) when it ended.
	_update_body_collision(delta)

	if move_phase == MovePhase.DASHING:
		# Move by the remaining distance at most, so the dash covers exactly
		# dash_distance regardless of how physics steps divide its duration.
		var step_speed := minf(dash_speed, dash_distance_left / maxf(delta, 0.0001))
		dash_distance_left = maxf(0.0, dash_distance_left - step_speed * delta)
		velocity.x = dash_direction.x * step_speed
		velocity.z = dash_direction.z * step_speed
		if dash_distance_left <= 0.0001:
			_end_dash()
	else:
		# Walking only: a blessing never touches the dash branch above.
		var walk_speed := get_walk_speed()
		velocity.x = input_direction.x * walk_speed
		velocity.z = input_direction.y * walk_speed
	var intended := Vector3(velocity.x, 0.0, velocity.z)
	if not is_on_floor():
		velocity += get_gravity() * delta
	# A stationary grounded character is an obstacle, not a passive object
	# carried by tiny neighbour recovery corrections. Keep aim/actions/timers
	# running, but do not ask the motion solver to depenetrate an idle body.
	# Falling, every intentional walking/dash movement and the first step
	# after anything else moved us (travel, discovery or debug placement:
	# is_on_floor() would be stale there) still resolve fully.
	var moved_externally := global_position.distance_squared_to(_motion_anchor) > 0.000001
	if velocity.length_squared() > 0.000001 or not is_on_floor() or moved_externally:
		move_and_slide()
		_shove_enemy_bodies(intended)
	_motion_anchor = global_position
	_update_sprite_animation(move_direction, direction)

	if direction != Vector3.ZERO:
		weapon_pivot.look_at(weapon_pivot.global_position + direction, Vector3.UP)
	if not combat_enabled:
		return
	_update_soul_harvest(delta)
	_update_follow_up(delta)
	_update_pending_volley(delta)
	shot_cooldown = maxf(0.0, shot_cooldown - delta)
	if not _pointer_blocked() and not debug_typing and GameInput.gameplay_pressed(&"shoot") \
			and shot_cooldown <= 0.0 and direction != Vector3.ZERO:
		_perform_attack(direction)


func _pointer_blocked() -> bool:
	# The debug fixture blocks MOUSE attacks over its panel/top bar. A stick
	# aim does not point at the panel, so it is not blocked by the pointer.
	return debug_pointer_blocked and not GameInput.is_stick_aim()


func _compute_aim_direction(delta: float) -> Vector3:
	# See CONTROLLER AIM AND INPUT in the header.
	if not GameInput.is_stick_aim():
		return _get_aim_direction(get_viewport().get_mouse_position())
	var stick: Vector2 = GameInput.get_aim_vector()
	if stick.length_squared() > 0.0001:
		var target := screen_to_world_direction(stick)
		if target != Vector3.ZERO:
			stick_aim_direction = _smooth_aim(stick_aim_direction, target, delta)
	if stick_aim_direction != Vector3.ZERO:
		return stick_aim_direction
	# No stick input yet: attack where the player last moved.
	return last_move_direction.normalized() if last_move_direction.length_squared() > 0.0001 else Vector3.FORWARD


func screen_to_world_direction(screen: Vector2) -> Vector3:
	# Camera-space mapping onto the horizontal plane: the camera's right axis
	# and its up axis projected onto XZ. For the tilted top-down camera
	# "stick up" therefore points away from the camera on screen. y is
	# screen-down, as Godot reports joystick axes.
	var camera := get_viewport().get_camera_3d()
	var right := Vector3.RIGHT
	var up := Vector3.FORWARD
	if camera != null:
		right = camera.global_basis.x
		right.y = 0.0
		up = camera.global_basis.y
		up.y = 0.0
		if up.length_squared() < 0.0001:
			up = -camera.global_basis.z
			up.y = 0.0
		if right.length_squared() < 0.0001 or up.length_squared() < 0.0001:
			right = Vector3.RIGHT
			up = Vector3.FORWARD
	var world := right.normalized() * screen.x + up.normalized() * -screen.y
	world.y = 0.0
	return world.normalized() if world.length_squared() > 0.0001 else Vector3.ZERO


func _smooth_aim(current: Vector3, target: Vector3, delta: float) -> Vector3:
	var response: float = clampf(GameInput.settings.aim_response, 0.0, 1.0)
	if current == Vector3.ZERO or response <= 0.0 or delta <= 0.0:
		return target
	# Exponential approach of the ANGLE (stays on the XZ plane; never flips
	# through a vertical axis like a 3D slerp of opposite vectors could).
	var rate := lerpf(AIM_SMOOTH_MAX_RATE, AIM_SMOOTH_MIN_RATE, response)
	var weight := 1.0 - exp(-rate * delta)
	var from_angle := atan2(current.x, current.z)
	var to_angle := atan2(target.x, target.z)
	var angle := lerp_angle(from_angle, to_angle, weight)
	return Vector3(sin(angle), 0.0, cos(angle))


func _update_aim_indicator(direction: Vector3) -> void:
	if aim_indicator == null:
		return
	var show_arrow: bool = combat_enabled and direction != Vector3.ZERO and GameInput.is_stick_aim()
	aim_indicator.visible = show_arrow
	if show_arrow:
		aim_indicator.position = direction * AIM_INDICATOR_DISTANCE + Vector3(0.0, 0.08, 0.0)
		aim_indicator.basis = Basis.looking_at(direction, Vector3.UP)


func _update_follow_up(delta: float) -> void:
	# Fire the pending mechanical cue once when its countdown crosses zero.
	if follow_up_remaining < 0.0:
		return
	follow_up_remaining -= delta
	if follow_up_remaining <= 0.0:
		follow_up_remaining = -1.0
		GameAudio.play_sfx(weapon.follow_up_sound)


func _update_pending_volley(delta: float) -> void:
	# Release the Double Blast follow-up once its short delay has passed.
	# It leaves from the player's CURRENT position (the player may have moved
	# a little) in the direction snapshotted at the trigger.
	if pending_volley == null:
		return
	pending_volley_remaining -= delta
	if pending_volley_remaining > 0.0:
		return
	var volley := pending_volley
	pending_volley = null
	pending_volley_remaining = -1.0
	double_blast_count += 1
	_fire_volley(global_position + Vector3.UP * 0.9, pending_volley_direction, volley)
	# One sound for the whole follow-up volley, never one per pellet.
	GameAudio.play_sfx(weapon.double_blast_sound)


func _perform_attack(direction: Vector3) -> void:
	# This method resolves one attack request, not the held-input cadence.
	# Snapshot current stats into a payload, so an upgrade cannot change
	# a projectile already in flight or an attack already being resolved.
	var stats := upgrades.get_stats()
	var origin := global_position + Vector3.UP * 0.9
	var payload := AttackPayload.from_stats(stats)
	var sound := weapon.attack_sound
	match weapon.attack_style:
		WeaponDefinition.AttackStyle.MELEE_ARC:
			if stats.whirlwind_every > 0:
				# Count swings; the Nth one is radial and counts as ONE attack
				# (one sound, one hit per enemy, one cooldown).
				swing_counter += 1
				if swing_counter >= stats.whirlwind_every:
					swing_counter = 0
					payload.is_whirlwind = true
					whirlwind_count += 1
					if weapon.whirlwind_sound != &"":
						sound = weapon.whirlwind_sound
			melee_requested.emit(origin, direction, payload, _roll_critical(payload))
			_animate_swing(payload)
		_:
			projectile_triggers += 1
			# Heavy Impact: ONE budget per original trigger, shared by every
			# pellet, Pierce hit and the Double Blast follow-up below.
			if stats.impact_damage > 0.0:
				payload.impact = ImpactContext.new(stats.impact_damage)
			# Hot Barrel: count this valid trigger pull (see HOT BARREL).
			var salvo := payload
			if stats.hot_barrel_every > 0:
				hot_barrel_counter += 1
				if hot_barrel_counter >= stats.hot_barrel_every:
					hot_barrel_counter = 0
					hot_salvos += 1
					salvo = payload.make_empowered(stats)
					# A heavier report: the same one shot sound, lower pitch.
					sound = &""
					GameAudio.play_sfx(weapon.attack_sound, 0.78)
			_fire_volley(origin, direction, salvo)
			# Double Blast: roll only for a primary trigger, only when no
			# follow-up is already pending. Bounded to one extra volley.
			# Built from the ORDINARY payload: never empowered.
			if stats.double_blast_chance > 0.0 and pending_volley == null \
					and combat_rng.randf() < stats.double_blast_chance:
				pending_volley = payload.make_follow_up(stats.double_blast_pellet_fraction)
				pending_volley_direction = direction
				pending_volley_remaining = stats.double_blast_delay
	# Exactly ONE attack sound per trigger, outside the pellet loop:
	# a five-pellet shotgun blast must not play five overlapping blasts.
	GameAudio.play_sfx(sound)
	# An attack-rate blessing shortens the cooldown from the live
	# stats (see BLESSINGS); without one this is exactly stats.interval.
	shot_cooldown = get_attack_interval(stats)
	# Schedule the optional pump/reload cue inside the existing cooldown.
	# A fraction below 1.0 guarantees it lands before the next shot is
	# allowed, even after Fast Pump ranks shorten the interval.
	if weapon.follow_up_sound != &"":
		follow_up_remaining = shot_cooldown * weapon.follow_up_delay_fraction


func _fire_volley(origin: Vector3, direction: Vector3, payload: AttackPayload) -> void:
	# Count and spread come from the snapshot too, so a follow-up volley
	# matches the trigger it belongs to.
	# Only reached when a real volley is emitted. GameInput owns active-pad,
	# intensity and disabled checks; the pump sound never triggers this pulse.
	if weapon.rumble_seconds > 0.0:
		GameInput.rumble(weapon.rumble_weak, weapon.rumble_strong, weapon.rumble_seconds)
	var count := maxi(1, payload.projectile_count)
	for index in range(count):
		var angle := _projectile_angle(index, count, payload.spread_degrees)
		shot_requested.emit(origin, direction.rotated(Vector3.UP, angle), payload, _roll_critical(payload))


func _roll_critical(payload: AttackPayload) -> bool:
	# Consume RNG only when a chance exists, so characters without Deadeye
	# keep identical random sequences for Double Blast tests.
	return payload.crit_chance > 0.0 and combat_rng.randf() < payload.crit_chance


func _animate_swing(payload: AttackPayload) -> void:
	# The weapon sweeps across the payload's REAL arc, centred on the aim:
	# from +arc/2 to -arc/2 around the pivot (the hands), so the blade's path
	# and the arena's ground sector cover the same angles as the single hit
	# test. The Whirlwind swing spins the weapon once around (360 degrees).
	# Visual only: damage was already resolved by the arena for this swing.
	if weapon_tween != null and weapon_tween.is_valid():
		weapon_tween.kill()
	weapon_tween = create_tween()
	var duration := clampf(weapon.swing_seconds, 0.05, 0.4)
	if payload.is_whirlwind:
		weapon_mesh.rotation.y = 0.0
		weapon_tween.tween_property(weapon_mesh, "rotation:y", TAU, duration + 0.08)
		weapon_tween.tween_callback(func() -> void: weapon_mesh.rotation.y = 0.0)
		return
	# weapon_mesh is the swing origin AT the pivot (see _build_weapon_model),
	# so rotating it sweeps the whole model around the hands.
	var half_arc := deg_to_rad(clampf(payload.arc_degrees, 10.0, 300.0) * 0.5)
	weapon_mesh.rotation.y = half_arc
	weapon_tween.tween_property(weapon_mesh, "rotation:y", -half_arc, duration) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	weapon_tween.tween_property(weapon_mesh, "rotation:y", 0.0, duration * 0.4)


func _projectile_angle(index: int, count: int, spread: float) -> float:
	# FAN_STEP (pistol) broadens a fan by spread_degrees per extra slot.
	# FIXED_TOTAL (shotgun) adds density within a fixed total spread.
	# A single projectile always flies straight ahead in either mode.
	if count <= 1:
		return 0.0
	if weapon.spread_mode == WeaponDefinition.SpreadMode.FIXED_TOTAL:
		return deg_to_rad(-spread * 0.5 + spread * float(index) / float(count - 1))
	return deg_to_rad((float(index) - float(count - 1) * 0.5) * spread)


# ------------------------------------------------------------- Sand Step --

func has_dash() -> bool:
	return upgrades.get_stats().has_dash()


func is_dashing() -> bool:
	return move_phase == MovePhase.DASHING


func is_contact_protected() -> bool:
	# True during the dash and its short grace period (see DASH_GRACE).
	return move_phase != MovePhase.NORMAL


func _set_move_phase(next: MovePhase) -> void:
	# The only place the movement phase changes (see MOVEMENT PHASE above).
	# Entry effects keep the glow, timers and the protection-ended signal in
	# one spot, so protection can never be left on by a missed code path.
	if next == move_phase:
		return
	var previous := move_phase
	move_phase = next
	match next:
		MovePhase.DASHING:
			# Refresh visuals immediately so both the mesh material and the
			# sprite modulate show the warm Sand Step glow on frame one.
			_refresh_body_visual()
		MovePhase.GRACE:
			# Dash finished: the grace window starts in the same step, so the
			# protection is continuous rather than flickering off for a frame.
			dash_time_remaining = 0.0
			dash_distance_left = 0.0
			dash_protection_remaining = DASH_GRACE
		MovePhase.NORMAL:
			dash_time_remaining = 0.0
			dash_distance_left = 0.0
			dash_protection_remaining = 0.0
			# Back to the infection tint (or no glow) instead of switching the
			# emission off blindly; see STATUS VISUALS.
			_refresh_body_visual()
			if previous != MovePhase.NORMAL:
				# Body blocking returns in the next movement step, excepting
				# any body we ended inside (see BODY COLLISIONS).
				_body_restore_pending = true
				# The arena re-checks enemies still overlapping the player.
				contact_protection_ended.emit()


func get_dash_cooldown_total() -> float:
	return upgrades.get_stats().dash_cooldown


func choose_dash_direction(move_direction: Vector3, aim_direction: Vector3) -> Vector3:
	# Movement keys first (dash where you are running), else towards the
	# mouse aim, else the last direction the player moved in.
	if move_direction.length_squared() > 0.0001:
		return move_direction.normalized()
	if aim_direction.length_squared() > 0.0001:
		return aim_direction.normalized()
	return last_move_direction


func request_dash(direction: Vector3) -> bool:
	# Starts a dash if Sand Step is owned and ready. Returns false otherwise
	# (locked, cooling down, already dashing, or no usable direction).
	# Only from NORMAL: no dash chaining out of a dash or its grace window.
	var stats := upgrades.get_stats()
	if not stats.has_dash() or dash_cooldown_remaining > 0.0 or move_phase != MovePhase.NORMAL:
		return false
	direction.y = 0.0
	if direction.length_squared() < 0.0001:
		return false
	dash_direction = direction.normalized()
	dash_speed = stats.dash_distance / DASH_DURATION
	dash_distance_left = stats.dash_distance
	# The distance normally ends the dash after DASH_DURATION; the timer is a
	# safety net with a small margin (for example when a wall blocks it).
	dash_time_remaining = DASH_DURATION + DASH_TIME_MARGIN
	dash_cooldown_remaining = stats.dash_cooldown
	dash_count += 1
	_set_move_phase(MovePhase.DASHING)
	GameAudio.play_sfx(&"sand_step")
	dash_started.emit(dash_direction)
	return true


func cancel_transient_actions() -> void:
	# Area travel: called by the travel sequence the moment a travel is
	# committed. Things that would otherwise CONTINUE into the new area are
	# cancelled; everything that belongs to the run is PRESERVED.
	#   cancelled  the pending Double Blast volley (an old shot must never
	#              appear in, or hit anything of, the new area), the delayed
	#              pump cue, a running Sand Step dash/grace (the physical move)
	#              and the current velocity
	#   preserved  shot_cooldown, dash_cooldown_remaining, ranks, the
	#              Whirlwind swing counter, blessing multipliers, RNG
	# Ending the dash goes through _set_move_phase(), so the normal
	# contact_protection_ended signal fires; the arena ignores it outside
	# PLAYING, and the arrival protection covers the first seconds anyway.
	pending_volley = null
	pending_volley_direction = Vector3.ZERO
	pending_volley_remaining = -1.0
	follow_up_remaining = -1.0
	if move_phase != MovePhase.NORMAL:
		_set_move_phase(MovePhase.NORMAL)
	dash_direction = Vector3.ZERO
	dash_speed = 0.0
	velocity = Vector3.ZERO


func _end_dash() -> void:
	# Called when the dash distance is used up (or its safety timer ends).
	if move_phase == MovePhase.DASHING:
		_set_move_phase(MovePhase.GRACE)


func _update_dash_timers(delta: float) -> void:
	# Phase timers (DASHING safety timer, GRACE window) and the independent
	# cooldown. Physics processing stops while the tree is paused, so all of
	# them freeze under pause/upgrade/result screens.
	match move_phase:
		MovePhase.DASHING:
			dash_time_remaining = maxf(0.0, dash_time_remaining - delta)
			if dash_time_remaining <= 0.0:
				_end_dash()
		MovePhase.GRACE:
			dash_protection_remaining = maxf(0.0, dash_protection_remaining - delta)
			if dash_protection_remaining <= 0.0:
				_set_move_phase(MovePhase.NORMAL)
	if dash_cooldown_remaining > 0.0:
		dash_cooldown_remaining = maxf(0.0, dash_cooldown_remaining - delta)
		if dash_cooldown_remaining <= 0.0 and has_dash():
			# A soft cue tells the player Sand Step is ready again.
			GameAudio.play_sfx(&"sand_step_ready")


# -------------------------------------------------------- body collisions --

func is_body_present() -> bool:
	return true


func get_body_radius() -> float:
	var shape_node := get_node_or_null("CollisionShape3D") as CollisionShape3D
	if shape_node != null and shape_node.shape is CapsuleShape3D:
		return (shape_node.shape as CapsuleShape3D).radius
	return 0.45


func get_body_release_count() -> int:
	return _body_release.size()


func _update_body_collision(delta: float) -> void:
	# Called from _physics_process once the movement phase of this step is
	# final. Restoration happens here (inside physics) so the overlap query
	# and the mask change land before this step's move_and_slide.
	if not is_contact_protected() and _body_restore_pending:
		_body_restore_pending = false
		_release_overlapping_bodies()
	if not _body_release.is_empty():
		_body_release.update(self, get_body_radius(), delta)
	_refresh_body_collision()


func _refresh_body_collision() -> void:
	# Walls (and anything else in the scene mask) always; solid enemy bodies
	# only outside Sand Step protection.
	var mask := collision_mask & ~(BODY.ENEMY_BODY | BODY.ENEMY_PRESENT)
	if not is_contact_protected():
		mask |= BODY.ENEMY_PRESENT
	if collision_mask != mask:
		collision_mask = mask


func _release_overlapping_bodies() -> void:
	# Protection ended: except every solid body we are still inside (bounded
	# query, at most OverlapRelease.MAX_ENTRIES) until we separate, instead
	# of being popped out. Contact infection is unaffected (areas).
	if not is_inside_tree():
		return
	var shape_node := get_node_or_null("CollisionShape3D") as CollisionShape3D
	if shape_node == null or shape_node.shape == null:
		return
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape_node.shape
	query.transform = shape_node.global_transform
	query.collision_mask = BODY.ENEMY_PRESENT
	query.collide_with_areas = false
	query.collide_with_bodies = true
	var excluded: Array[RID] = [get_rid()]
	query.exclude = excluded
	var hits := get_world_3d().direct_space_state.intersect_shape(query, BODY.OverlapRelease.MAX_ENTRIES)
	for hit in hits:
		var other := hit.get("collider") as CollisionObject3D
		if other != null and BODY.is_present(other) and _body_release.add(self, other):
			body_restore_overlaps += 1


func _shove_enemy_bodies(intended: Vector3) -> void:
	# After move_and_slide: offer each blocking enemy the part of the walking
	# velocity that pressed into it. The enemy's data and room decide whether
	# and how far it yields (see BODY COLLISIONS). Never during Sand Step.
	if is_contact_protected():
		return
	var planar := Vector3(intended.x, 0.0, intended.z)
	if planar.length_squared() < 0.0001:
		return
	var count := mini(get_slide_collision_count(), BODY.MAX_SLIDE_SCAN)
	var handled := 0
	for index in range(count):
		if handled >= BODY.MAX_PLAYER_SHOVE_CONTACTS:
			break
		var collision := get_slide_collision(index)
		var other := collision.get_collider() as Node
		if other == null or not other.has_method("receive_body_shove"):
			continue
		var normal := BODY.flat_direction(collision.get_normal())
		if normal == Vector3.ZERO:
			continue
		var into := -planar.dot(normal)
		if into <= 0.0:
			continue
		handled += 1
		if float(other.receive_body_shove(-normal * into, self)) > 0.0:
			body_shoves_sent += 1


# --------------------------------------------------------- status visuals --

func set_status_visuals(infected: bool, warning: int, immune: bool, clock: float) -> void:
	# Called by the arena every PLAYING frame (and once when the run ends).
	# clock = the arena's active run time, so blinking freezes with pauses.
	status_infected = infected
	status_warning = warning
	status_immune = immune
	_status_clock = clock
	_refresh_body_visual()


func _refresh_body_visual() -> void:
	# Composes dash glow, infection pulse and immunity blink (see STATUS
	# VISUALS). Cheap: a few material/modulate writes per frame.
	var blink_off := status_immune and fmod(_status_clock * IMMUNITY_BLINK_HZ, 1.0) < 0.5
	var rate := 1.5 * pow(2.0, float(clampi(status_warning, 0, 2)))
	var wave := 0.5 + 0.5 * sin(_status_clock * TAU * rate)

	if body_material != null:
		if move_phase != MovePhase.NORMAL:
			body_material.emission_enabled = true
			body_material.emission = DASH_COLOR
			body_material.emission_energy_multiplier = 1.4
		elif status_infected:
			# Calm 1.5 Hz pulse, 3 Hz when urgent, 6 Hz when critical.
			body_material.emission_enabled = true
			body_material.emission = INFECTION_COLOR
			body_material.emission_energy_multiplier = 0.35 + 1.1 * wave
		elif soul_buff_remaining > 0.0:
			# Soul Harvest: a pale spirit glow on THIS player's own material.
			body_material.emission_enabled = true
			body_material.emission = SOUL_COLOR
			body_material.emission_energy_multiplier = 0.9
		else:
			body_material.emission_enabled = false
		if body_mesh != null:
			body_mesh.transparency = IMMUNITY_TRANSPARENCY if blink_off else 0.0

	if body_sprite != null:
		# AnimatedSprite3D has no emission channel on default unshaded materials,
		# so modulate tints/brightens the sprite directly in priority order.
		var alpha := IMMUNITY_TRANSPARENCY if blink_off else 1.0
		if move_phase != MovePhase.NORMAL:
			body_sprite.modulate = Color(1.4, 1.15, 0.7, alpha)
		elif status_infected:
			body_sprite.modulate = Color(0.5, 1.0 + 0.5 * wave, 0.5, alpha)
		elif soul_buff_remaining > 0.0:
			body_sprite.modulate = Color(0.85, 1.1, 1.3, alpha)
		else:
			body_sprite.modulate = Color(1.0, 1.0, 1.0, alpha)


func _update_sprite_animation(move_dir: Vector3, aim_dir: Vector3) -> void:
	# Selects the 4-way walk cycle ("walk_down", "walk_up", "walk_left",
	# "walk_right") from aim direction while firing and movement direction
	# otherwise, resting on frame 0 when idle.
	if body_sprite == null:
		return

	var facing_vec := aim_dir if (combat_enabled and not _pointer_blocked() and not debug_typing \
		and GameInput.gameplay_pressed(&"shoot") and aim_dir != Vector3.ZERO) else move_dir
	if facing_vec.length_squared() > 0.001:
		if absf(facing_vec.x) > absf(facing_vec.z):
			_last_facing = "right" if facing_vec.x > 0.0 else "left"
		else:
			_last_facing = "down" if facing_vec.z > 0.0 else "up"

	var is_moving := Vector2(velocity.x, velocity.z).length() > 0.1
	var target_anim := "walk_" + _last_facing
	if body_sprite.sprite_frames != null and body_sprite.sprite_frames.has_animation(target_anim):
		if is_moving:
			if body_sprite.animation != target_anim or not body_sprite.is_playing():
				body_sprite.play(target_anim)
		else:
			body_sprite.animation = target_anim
			body_sprite.stop()
			body_sprite.frame = 0


# -------------------------------------------------------------- upgrades --

func is_melee() -> bool:
	return weapon.attack_style == WeaponDefinition.AttackStyle.MELEE_ARC


func get_stats() -> WeaponStats:
	return upgrades.get_stats()


func get_weapon_level() -> int:
	# 1 + every bought rank, like before (three ranks => level 4).
	return 1 + upgrades.get_total_ranks()


# ------------------------------------------------------------- blessings --

func set_blessing_modifiers(move_multiplier: float, attack_rate_multiplier: float) -> void:
	# Called by the oasis controller when a blessing starts, changes or ends
	# (see BLESSINGS). Non-finite or below-neutral values fall back to 1.0.
	blessing_move_multiplier = clampf(move_multiplier, 1.0, MAX_BLESSING_MOVE_MULTIPLIER) \
		if is_finite(move_multiplier) else 1.0
	blessing_attack_rate_multiplier = clampf(attack_rate_multiplier, 1.0, MAX_BLESSING_ATTACK_RATE_MULTIPLIER) \
		if is_finite(attack_rate_multiplier) else 1.0


func get_walk_speed() -> float:
	# Identity modifies WALKING only. Dash length and dash velocity retain
	# their upgrade-defined limits; oasis blessings multiply independently.
	return movement_speed * get_walk_multiplier()


func get_walk_multiplier() -> float:
	# Blessing x identity as before; an active Soul Harvest multiplies on top
	# but the TOTAL never exceeds MAX_WALK_MULTIPLIER because of it (a value
	# already above the cap from blessing/identity alone is kept, not cut).
	var mutation_move := 1.0
	if upgrades.mutations != null:
		mutation_move = upgrades.mutations.multiplier(&"move_multiplier")
	var base := blessing_move_multiplier * mutation_move
	if soul_buff_remaining > 0.0 and soul_buff_multiplier > 1.0:
		return minf(base * soul_buff_multiplier, maxf(base, MAX_WALK_MULTIPLIER))
	return base


# ---------------------------------------------------------- soul harvest --

func register_scythe_kill() -> bool:
	# One ACCEPTED scythe kill (CombatController guards duplicates). Returns
	# true when this kill started/refreshed the buff. Without Soul Harvest it
	# counts nothing, so taking the card later starts from zero.
	var stats := upgrades.get_stats()
	if stats.soul_harvest_every <= 0:
		return false
	soul_kills_counted += 1
	soul_kill_counter += 1
	if soul_kill_counter < stats.soul_harvest_every:
		return false
	soul_kill_counter = 0
	soul_procs += 1
	# Refresh (not stack): the latest proc's duration and multiplier.
	soul_buff_remaining = stats.soul_seconds
	soul_buff_multiplier = stats.soul_speed_mult
	GameAudio.play_sfx(&"sand_step_ready", 1.35)
	_refresh_body_visual()
	return true


func is_soul_harvest_active() -> bool:
	return soul_buff_remaining > 0.0


func _update_soul_harvest(delta: float) -> void:
	# Active time only (called after the combat_enabled gate).
	if soul_buff_remaining <= 0.0:
		return
	soul_buff_remaining = maxf(0.0, soul_buff_remaining - delta)
	if soul_buff_remaining <= 0.0:
		soul_buff_multiplier = 1.0
		_refresh_body_visual()


func get_attack_interval_floor() -> float:
	# The existing floor of WeaponStats: the weapon's own minimum and the
	# absolute hard minimum, whichever is larger.
	return maxf(weapon.minimum_interval, WeaponStats.HARD_MIN_INTERVAL)


func get_attack_interval(stats: WeaponStats = null) -> float:
	# The cooldown one attack starts. BlessingState.blessed_interval() is
	# the shared formula (also used by the reward card preview).
	if stats == null:
		stats = upgrades.get_stats()
	return BlessingState.blessed_interval(stats.interval, blessing_attack_rate_multiplier,
		get_attack_interval_floor())


func get_upgrade_rank(id: StringName) -> int:
	return upgrades.get_rank(id)


func get_hot_barrel_shots_left() -> int:
	# -1 without Hot Barrel; 0 means "the next valid trigger is hot".
	var every := upgrades.get_stats().hot_barrel_every
	if every <= 0:
		return -1
	return maxi(0, every - hot_barrel_counter - 1)


func get_whirlwind_swings_left() -> int:
	# -1 without Whirlwind; 0 means "the next swing is a Whirlwind".
	var every := upgrades.get_stats().whirlwind_every
	if every <= 0:
		return -1
	return maxi(0, every - swing_counter - 1)


func apply_upgrade(id: StringName) -> bool:
	# UI checks are not enough: validate at the gameplay boundary as well.
	# UpgradeState.apply() re-checks pool, cap, prerequisites and effect;
	# only a successful rank change lets the run consume a pending level-up.
	var had_dash := has_dash()
	if not upgrades.apply(id):
		return false
	if not had_dash and has_dash():
		# Unlocking Sand Step makes it ready immediately.
		dash_cooldown_remaining = 0.0
	# (A shorter Whirlwind period needs no counter fix: the ">=" test in
	# _perform_attack simply makes the next swing the Whirlwind.)
	return true


func _get_aim_direction(mouse_position: Vector2) -> Vector3:
	# Project a camera ray onto the horizontal plane through capsule centers.
	# This compensates for the tilted orthographic view while keeping every
	# shot horizontal. The same direction drives the scythe's angular hit test.
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return Vector3.ZERO
	var origin := global_position + Vector3.UP * 0.9
	var target = Plane(Vector3.UP, origin.y).intersects_ray(
		camera.project_ray_origin(mouse_position), camera.project_ray_normal(mouse_position)
	)
	if target == null:
		return Vector3.ZERO
	var direction: Vector3 = target - origin
	direction.y = 0.0
	return direction.normalized() if direction.length_squared() >= 0.001 else Vector3.ZERO
