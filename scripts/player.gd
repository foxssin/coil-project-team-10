extends CharacterBody3D

# Character and weapon data come from CharacterDefinition/WeaponDefinition
# resources (data/characters, data/weapons) listed by the catalog. Player
# no longer contains "if this is the Scattergunner" branches: every difference
# between the pistol, saber and shotgun is a value in a .tres file.
# Signals request gameplay objects from the arena; they are not parented
# to the moving player, so projectiles and slashes stay in world space.
#
# UPGRADES (package 0)
# The old three fixed upgrade slots are gone. Player owns one UpgradeState
# (scripts/upgrades/upgrade_state.gd) holding this run's ranks; its
# WeaponStats are the final, capped numbers every attack uses. Each attack
# copies those numbers into an AttackPayload SNAPSHOT that travels with the
# signal, so an upgrade chosen mid-flight never alters existing projectiles.
# Upgrade-specific behavior is driven by stat values, not by upgrade IDs:
#   crit_chance > 0            roll a critical hit per projectile
#   double_blast_chance > 0    maybe schedule ONE weaker follow-up volley
#   whirlwind_every > 0        every Nth swing becomes a 360-degree swing
#   dash_cooldown > 0          Sand Step dash on the "dash" action (Space)
#
# Since package 1 the choices come from endless character LEVELS (kill XP,
# owned by the arena's RunState), not from fixed kill milestones. Player
# still owns only the weapon ranks; the character level is not stored here.
const CHARACTERS := preload("res://scripts/character_catalog.gd")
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

# STATUS VISUALS (package 1)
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

# BLESSINGS (package 4)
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
	body_sprite = get_node_or_null("AnimatedSprite3D") as AnimatedSprite3D
	_build_weapon_placeholder()


func _build_weapon_placeholder() -> void:
	# Rotate this pivot to aim, not the CharacterBody3D itself. The arena's
	# camera is a child of Player and must not orbit whenever the mouse moves.
	weapon_pivot = Node3D.new()
	add_child(weapon_pivot)
	weapon_pivot.position = Vector3(0, 0.95, 0)
	weapon_mesh = MeshInstance3D.new()
	# The box dimensions and color are presentation data on the weapon. Its
	# local -Z axis is "forward" because look_at() points -Z at the target.
	var shape := BoxMesh.new()
	shape.size = weapon.model_size
	var material := StandardMaterial3D.new()
	material.albedo_color = weapon.model_color
	shape.material = material
	weapon_mesh.mesh = shape
	weapon_pivot.add_child(weapon_mesh)
	weapon_mesh.position.z = -shape.size.z * 0.5 - 0.3
	# Hide the placeholder box when a sprite representation is active so it
	# does not clip through the 2.5D character art.
	if body_sprite != null:
		weapon_mesh.visible = false


func _physics_process(delta: float) -> void:
	# Input.get_vector() normalizes diagonal input. Map its Y axis to world
	# Z because the arena is horizontal on X/Z, with world Y reserved for height.
	var input_direction := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	if debug_typing:
		input_direction = Vector2.ZERO
	var move_direction := Vector3(input_direction.x, 0.0, input_direction.y)
	if move_direction.length_squared() > 0.0001:
		last_move_direction = move_direction.normalized()

	# Aim even between attacks. A direction of zero means the mouse ray
	# has no useful intersection, so skip aiming/firing safely in that case.
	var direction := _get_aim_direction(get_viewport().get_mouse_position())

	# Dash timers run before movement so a dash started this step moves now.
	# A new dash needs combat enabled: no dashing out of a result screen or
	# during the frame in which an upgrade modal is being opened.
	_update_dash_timers(delta)
	if combat_enabled and not debug_typing and not debug_pointer_blocked and _dash_action_available and Input.is_action_just_pressed(DASH_ACTION):
		request_dash(choose_dash_direction(move_direction, direction))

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
	if not is_on_floor():
		velocity += get_gravity() * delta
	move_and_slide()
	_update_sprite_animation(move_direction, direction)

	if direction != Vector3.ZERO:
		weapon_pivot.look_at(weapon_pivot.global_position + direction, Vector3.UP)
	if not combat_enabled:
		return
	_update_follow_up(delta)
	_update_pending_volley(delta)
	shot_cooldown = maxf(0.0, shot_cooldown - delta)
	if not debug_pointer_blocked and not debug_typing and Input.is_action_pressed("shoot") and shot_cooldown <= 0.0 and direction != Vector3.ZERO:
		_perform_attack(direction)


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
			_animate_blade(payload.is_whirlwind)
		_:
			_fire_volley(origin, direction, payload)
			# Double Blast: roll only for a primary trigger, only when no
			# follow-up is already pending. Bounded to one extra volley.
			if stats.double_blast_chance > 0.0 and pending_volley == null \
					and combat_rng.randf() < stats.double_blast_chance:
				pending_volley = payload.make_follow_up(stats.double_blast_pellet_fraction)
				pending_volley_direction = direction
				pending_volley_remaining = stats.double_blast_delay
	# Exactly ONE attack sound per trigger, outside the pellet loop:
	# a five-pellet shotgun blast must not play five overlapping blasts.
	GameAudio.play_sfx(sound)
	# Package 4: an attack-rate blessing shortens the cooldown from the live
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
	var count := maxi(1, payload.projectile_count)
	for index in range(count):
		var angle := _projectile_angle(index, count, payload.spread_degrees)
		shot_requested.emit(origin, direction.rotated(Vector3.UP, angle), payload, _roll_critical(payload))


func _roll_critical(payload: AttackPayload) -> bool:
	# Consume RNG only when a chance exists, so characters without Deadeye
	# keep identical random sequences for Double Blast tests.
	return payload.crit_chance > 0.0 and combat_rng.randf() < payload.crit_chance


func _animate_blade(whirlwind: bool) -> void:
	# A quick blade rotation complements the arena's visible sector. The
	# Whirlwind swing spins the blade once around instead.
	if weapon_tween != null and weapon_tween.is_valid():
		weapon_tween.kill()
	weapon_tween = create_tween()
	if whirlwind:
		weapon_mesh.rotation.y = 0.0
		weapon_tween.tween_property(weapon_mesh, "rotation:y", TAU, 0.2)
		weapon_tween.tween_callback(func() -> void: weapon_mesh.rotation.y = 0.0)
		return
	weapon_mesh.rotation.y = -PI / 3.0
	weapon_tween.tween_property(weapon_mesh, "rotation:y", PI / 3.0, 0.12)
	weapon_tween.tween_property(weapon_mesh, "rotation:y", 0.0, 0.05)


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
	# Package 5 (area travel): called by the arena the moment a travel is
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
		else:
			body_sprite.modulate = Color(1.0, 1.0, 1.0, alpha)


func _update_sprite_animation(move_dir: Vector3, aim_dir: Vector3) -> void:
	# Selects the 4-way walk cycle ("walk_down", "walk_up", "walk_left",
	# "walk_right") from aim direction while firing and movement direction
	# otherwise, resting on frame 0 when idle.
	if body_sprite == null:
		return

	var facing_vec := aim_dir if (combat_enabled and not debug_pointer_blocked and not debug_typing and Input.is_action_pressed("shoot") and aim_dir != Vector3.ZERO) else move_dir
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
	# Called by the arena when a blessing starts, changes or ends (see
	# BLESSINGS). Non-finite or below-neutral values fall back to 1.0.
	blessing_move_multiplier = clampf(move_multiplier, 1.0, MAX_BLESSING_MOVE_MULTIPLIER) \
		if is_finite(move_multiplier) else 1.0
	blessing_attack_rate_multiplier = clampf(attack_rate_multiplier, 1.0, MAX_BLESSING_ATTACK_RATE_MULTIPLIER) \
		if is_finite(attack_rate_multiplier) else 1.0


func get_walk_speed() -> float:
	# Identity modifies WALKING only. Dash length and dash velocity retain
	# their upgrade-defined limits; oasis blessings multiply independently.
	var mutation_move := 1.0
	if upgrades.mutations != null:
		mutation_move = upgrades.mutations.multiplier(&"move_multiplier")
	return movement_speed * blessing_move_multiplier * mutation_move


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


func get_whirlwind_swings_left() -> int:
	# -1 without Whirlwind; 0 means "the next swing is a Whirlwind".
	var every := upgrades.get_stats().whirlwind_every
	if every <= 0:
		return -1
	return maxi(0, every - swing_counter - 1)


func apply_upgrade(id: StringName) -> bool:
	# UI checks are not enough: validate at the gameplay boundary as well.
	# UpgradeState.apply() re-checks pool, cap, prerequisites and effect;
	# only a successful rank change lets the arena consume a pending level-up.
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
	# shot horizontal. The same direction drives a saber's angular hit test.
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
