class_name CombatController
extends Node

# ---------------------------------------------------------------------------
# CombatController: world-space attack resolution and the ONE contact-hit
# judging path of a run. Created and wired by the Arena.
#
# OWNS
#   - projectile creation (Player.shot_requested) with the live-bullet bound
#   - melee resolution (Player.melee_requested): one sector test per living
#     enemy per swing, bleed and knockback (same maths as MeleeArc)
#   - the contact poll and _try_contact_hit(): Sand Step protection, global
#     immunity via RunState.register_hit(), hazards judged like bites, and the
#     immediate hit feedback (sound, HUD flash, rumble)
#   - hazard requests from enemies (forwarded to HazardField when the flow
#     accepts same-frame events)
#   - clearing transient actors for an area swap (no death, no XP, no drops)
#   - WEAPON DEATH PROCS of accepted kills (on_kill_accepted, called by the
#     Arena's kill pipeline AFTER its duplicate guard): Soul Harvest counting
#     and the bounded Bleeding Edge spread queue (scripts/combat/
#     bleed_spread.gd, advanced once per PLAYING physics step). The killing
#     DamageSource kind decides; secondary kills (inherited bleed, Heavy
#     Impact) never start a proc, so nothing chains.
# DOES NOT OWN
#   - flow transitions (it only reads RunFlow) and the run result: an accepted
#     hit is reported through hit_accepted; the Arena interrupts channels and
#     decides a fatal result
#   - kills, XP and drops (the Arena's kill pipeline receives `defeated`)
#
# CONTACT HITS (unchanged rules)
#   Sand Step protection postpones contacts; otherwise a contact is an
#   accepted hit unless the 2 s global immunity runs. Several zombies touching
#   in the same physics step count once: the first accepted hit starts the
#   immunity synchronously. body_entered is only a diagnostic, because Godot
#   emits it before _physics_process; the poll judges every overlap after the
#   cure pickups of the same step (see Arena SIMULTANEOUS EVENTS).
# ---------------------------------------------------------------------------

# An ACCEPTED hit after its own feedback was played. result is a
# RunState.HIT_* code; source is the enemy or hazard node.
signal hit_accepted(result: StringName, source: Node3D)

const BULLET_SCENE := preload("res://scenes/combat/bullet.tscn")
const MELEE_SLASH := preload("res://scripts/combat/melee_slash.gd")
const DamageSource := preload("res://scripts/combat/damage_source.gd")
const BleedSpread := preload("res://scripts/combat/bleed_spread.gd")
# Absolute bound on live projectiles. Normal play stays far below it (a maxed
# pistol fan peaks near 100); it only guards against runaway data.
const MAX_LIVE_BULLETS := 256
# Pitch of the hit cue for a hit that shortens a running infection; a new
# infection uses the normal pitch, so the two are easy to tell apart.
const WORSENED_HIT_PITCH := 0.8

var flow: RunFlow
var run_state: RunState
var player: Node3D
var enemies: Node3D
var bullets: Node3D
var effects: Node3D
var hazards: Node3D
var hud: Control
# Optional developer guard (DebugHooks); null in every normal run.
var debug_guard: RefCounted

# Diagnostics (validation and the debug inspector; never read by gameplay).
var protected_contacts: int = 0
var immune_contacts: int = 0
var hazard_hits: int = 0
var hazard_requests_ignored: int = 0
var bullets_spawned: int = 0
var melee_swings: int = 0
var death_procs_handled: int = 0
var soul_kills_reported: int = 0

# Bleeding Edge death spread (run-owned, bounded; see bleed_spread.gd).
var bleed_spread := BleedSpread.new()


func setup(run_flow: RunFlow, state: RunState, actor: Node3D, enemy_root: Node3D,
		bullet_root: Node3D, effect_root: Node3D, hazard_field: Node3D, run_hud: Control) -> void:
	flow = run_flow
	run_state = state
	player = actor
	enemies = enemy_root
	bullets = bullet_root
	effects = effect_root
	hazards = hazard_field
	hud = run_hud
	player.shot_requested.connect(spawn_bullet)
	player.melee_requested.connect(perform_melee)


func track_enemy(enemy: Node3D) -> void:
	# Called for every enemy the SpawnDirector announces, BEFORE it enters the
	# tree. The enemy's instance ID travels with its hazard requests, so
	# HazardField can ignore a duplicate from one death.
	enemy.player_touched.connect(_on_player_touched)
	enemy.hazard_requested.connect(_on_hazard_requested.bind(enemy.get_instance_id()))


# ------------------------------------------------------------- attacks --

func spawn_bullet(origin: Vector3, direction: Vector3, payload: AttackPayload, critical: bool) -> void:
	if not flow.is_playing():
		return
	if bullets.get_child_count() >= MAX_LIVE_BULLETS:
		return
	# configure() copies the payload snapshot (damage, speed, lifetime,
	# pierce/ricochet budgets) before the bullet enters the tree.
	var bullet := BULLET_SCENE.instantiate()
	bullet.direction = direction
	bullet.configure(payload, critical)
	bullets.add_child(bullet)
	bullet.global_position = origin
	bullets_spawned += 1


func perform_melee(origin: Vector3, direction: Vector3, payload: AttackPayload, critical: bool) -> void:
	if not flow.is_playing():
		return
	# One angular/distance test per living enemy, once per swing. Animation is
	# visual only, so lingering in the slash never adds hits. A Whirlwind swing
	# is the same single test with a full 360-degree arc.
	melee_swings += 1
	var reach := payload.reach
	var arc := 360.0 if payload.is_whirlwind else payload.arc_degrees
	var slash := MELEE_SLASH.new()
	effects.add_child(slash)
	slash.configure(origin, direction, reach, arc, payload.is_whirlwind)
	for enemy in enemies.get_children():
		if enemy.is_dead or absf(enemy.global_position.y - player.global_position.y) > 1.0:
			continue
		# An intangible boss (underground) cannot be slashed, and a wide body
		# adds its extra radius to the reach (both hooks are neutral for
		# every ordinary enemy).
		if not enemy.can_take_damage():
			continue
		if not MeleeArc.contains(player.global_position, direction, enemy.global_position, reach, arc,
				enemy.get_hit_radius_bonus()):
			continue
		var offset: Vector3 = enemy.global_position - player.global_position
		offset.y = 0.0
		var away := offset.normalized()
		var amount := payload.hit_damage(enemy, critical)
		var killed: bool = enemy.take_attributed_hit(amount, DamageSource.MELEE)
		# Surviving targets retreat briefly; dead targets keep their squash.
		# Continue the whole swing even if one kill queues an upgrade menu.
		if killed:
			continue
		enemy.apply_knockback(away, payload.knockback)
		# Bleeding Edge: only survivors bleed, the stack size is capped by the
		# snapshot and enemy.gd, and bleed ticks never re-apply bleed. The
		# stack carries the snapshot's death-spread allowance.
		if payload.bleed_stacks > 0 and payload.bleed_fraction > 0.0:
			enemy.apply_bleed(amount * payload.bleed_fraction, payload.bleed_duration, payload.bleed_stacks,
				payload.bleed_spread_targets, payload.bleed_spread_radius)


# ------------------------------------------------------- death procs --

func on_kill_accepted(enemy: Node3D) -> void:
	# Called by the Arena for every ACCEPTED kill (after its dedupe), before
	# XP. The enemy's own flag makes a duplicated callback a no-op, so a kill
	# can never advance Soul Harvest twice or enqueue two spreads.
	if enemy == null or not is_instance_valid(enemy) or not ("death_procs_claimed" in enemy):
		return
	if bool(enemy.death_procs_claimed):
		return
	enemy.death_procs_claimed = true
	death_procs_handled += 1
	var cause := int(enemy.death_cause)
	if DamageSource.counts_for_soul_harvest(cause) and player.has_method("register_scythe_kill"):
		soul_kills_reported += 1
		player.register_scythe_kill()
	var residue: Dictionary = enemy.take_bleed_residue()
	if not residue.is_empty() and DamageSource.may_spread_bleed(cause):
		bleed_spread.enqueue(enemy.global_position, enemy.get_instance_id(), residue)


func advance_effects(delta: float) -> void:
	# One PLAYING physics step (Arena PHYSICS ORDER): bounded spread work.
	bleed_spread.advance(delta, enemies, effects)


# ------------------------------------------------------------ contact hits --

func poll_contact_hits() -> void:
	# Ask every live enemy whether it is still touching the player, but only
	# when such a contact could count (no Sand Step protection, no immunity).
	if player.is_contact_protected() or not run_state.can_be_hit():
		return
	for enemy in enemies.get_children():
		if enemy.has_method("is_touching_player") and enemy.is_touching_player():
			if _try_contact_hit(enemy):
				return
	# An ACTIVE ground hazard under the player is judged by the very same
	# path (same immunity, same protection, same cures-first order). There is
	# no separate hazard damage timer.
	var hazard: Node3D = hazards.find_touching(player.global_position)
	if hazard != null:
		_try_contact_hit(hazard)


func _on_player_touched(enemy: Node3D) -> void:
	# body_entered of one enemy (a NEW overlap). Deliberately NOT judged here
	# (see the class header); only counted as a postponed contact.
	if flow.is_playing() and is_instance_valid(enemy) and player.is_contact_protected():
		protected_contacts += 1


func _try_contact_hit(source: Node3D) -> bool:
	# Returns true when the contact was ACCEPTED as a hit. `source` is any
	# infection source: a zombie or a ground hazard. Both answer can_infect();
	# a dead zombie or an inactive puddle is ignored without touching immunity.
	if not flow.is_playing():
		return false
	if source == null or not is_instance_valid(source):
		return false
	if source.has_method("can_infect"):
		if not source.can_infect():
			return false
	elif source.is_dead:
		return false
	if player.is_contact_protected():
		# Postponed, not forgiven: the poll re-checks after protection ends.
		protected_contacts += 1
		return false
	if debug_guard != null:
		if debug_guard.suppress_contact():
			return false
		debug_guard.guard_hit()
	var result := run_state.register_hit()
	if result == RunState.HIT_IMMUNE:
		immune_contacts += 1
		return false
	if result == RunState.HIT_ENDED:
		return false
	if source.is_in_group(&"hazards"):
		hazard_hits += 1
	# Rumble mirrors the hit severity; GameInput scales it by the player's
	# intensity level, skips it while disabled and stops it under every menu.
	if result == RunState.HIT_CURED:
		# The bite still lands (sound and flash), but the carried cure removes
		# the infection at once: heal cue and green flash.
		GameAudio.play_sfx(&"infection_hit")
		GameAudio.play_sfx(&"cure_heal")
		hud.flash(&"cure")
		GameInput.rumble(0.25, 0.3, 0.15)
	elif result == RunState.HIT_INFECTED:
		GameAudio.play_sfx(&"infection_hit")
		hud.flash(&"hit")
		GameInput.rumble(0.5, 0.7, 0.3)
	elif result == RunState.HIT_WORSENED:
		GameAudio.play_sfx(&"infection_hit", WORSENED_HIT_PITCH)
		hud.flash(&"hit")
		GameInput.rumble(0.5, 0.8, 0.3)
	elif result == RunState.HIT_FATAL:
		GameAudio.play_sfx(&"infection_hit", WORSENED_HIT_PITCH)
		hud.flash(&"hit")
	hit_accepted.emit(result, source)
	return true


func _on_hazard_requested(definition: HazardDefinition, at_position: Vector3, source_id: int) -> void:
	# A hazard is only accepted while the run is live: PLAYING, or a modal
	# state entered in the same frame (the kill itself still counts there).
	if not flow.accepts_same_frame_events():
		hazard_requests_ignored += 1
		return
	hazards.request_hazard(definition, at_position, source_id)


# ---------------------------------------------------------- area swaps --

func clear_transient_actors(keep: Node3D) -> Vector2i:
	# Removed WITHOUT death: no kill, XP, drop or puddle (remove_child +
	# queue_free, exactly like distance cleanup). `keep` (the marked rescue
	# carrier) stays and is relocated by its owner. Queued hazards go too.
	# Returns (enemies removed, bullets removed).
	var removed_enemies := 0
	var removed_bullets := 0
	# Pending spreads belong to the old area: cancelled, never delivered.
	bleed_spread.clear()
	for enemy in enemies.get_children():
		if enemy == keep:
			continue
		enemies.remove_child(enemy)
		enemy.queue_free()
		removed_enemies += 1
	for bullet in bullets.get_children():
		bullets.remove_child(bullet)
		bullet.queue_free()
		removed_bullets += 1
	for effect in effects.get_children():
		effects.remove_child(effect)
		effect.queue_free()
	hazards.clear_all()
	return Vector2i(removed_enemies, removed_bullets)


func snapshot() -> Dictionary:
	return {"protected_contacts": protected_contacts, "immune_contacts": immune_contacts,
		"hazard_hits": hazard_hits, "hazard_requests_ignored": hazard_requests_ignored,
		"bullets_spawned": bullets_spawned, "melee_swings": melee_swings,
		"death_procs_handled": death_procs_handled, "soul_kills_reported": soul_kills_reported,
		"bleed_spread_pending": bleed_spread.pending_count(), "bleed_spread_transfers": bleed_spread.transfers,
		"bleed_spread_overflowed": bleed_spread.overflowed}
