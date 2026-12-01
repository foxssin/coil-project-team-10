extends Node3D

# ---------------------------------------------------------------------------
# OasisField: the single owner of oases in the arena (package 3).
#
# WHO DOES WHAT
#   OasisModel (pure)   opportunities, chance, lifetime, cooldown, channel.
#   OasisField (this)   placement, the one site node, its visuals, the
#                       appear/channel/dry sounds, HUD/locator queries.
#   Arena               the ONLY place an oasis changes the run. Since
#                       package 4 a completed channel opens the paused
#                       reward choice (Flow.OASIS, OasisRewardModel); once a
#                       VALID reward of ANY kind was claimed the arena calls
#                       resolve_reward(true) and the site dries up. The
#                       field never learns WHICH reward was taken: it does
#                       not need a faked RunState code for XP or a blessing.
#                       (resolve_completion(RunState code) is kept as a thin
#                       wrapper for package 3 callers.)
#
# ARENA CONTRACT (all calls only while the run is PLAYING)
#   _process         advance(delta, elapsed)       spawn rolls, lifetime, visuals
#   _physics_process advance_channel(delta, can_benefit)
#                                                  AFTER cure pickups and
#                                                  BEFORE the contact poll
#   accepted hit     interrupt()                   progress back to zero
#   reward claimed   resolve_reward(true/false)    (from the paused OASIS
#                                                  flow, see above)
#   result screen    shutdown()
# Pause, upgrade modal and result never call it, so nothing ages behind a
# menu; Restart/Title free this node and its site with the arena.
#
# PLACEMENT (bounded, reachable, never on top of the player)
# A random direction and a distance in [min_distance, max_distance] (10-15 m)
# from the player's CURRENT position, at the player's ground height. The
# desert ground is an endless walkable plane, so every such point is
# reachable. A tall beacon marks it; the HUD arrow shows direction and
# distance while it is off-screen.
#
# LIMITS
#   - at most ONE live site (the model has a single ACTIVE state) plus at
#     most one drying site; a third node is never created: a new oasis can
#     only appear after a cooldown that outlasts the dry animation;
#   - no per-frame allocations; all sounds are one-shot per event and the
#     channel cue is additionally throttled by its sound group.
# ---------------------------------------------------------------------------

const SITE_SCRIPT := preload("res://scripts/oasis/oasis_site.gd")
const MAX_SITE_NODES := 2

@export var rules: OasisRules = preload("res://data/run/standard_oasis_rules.tres")

var model: OasisModel
var site: Node3D = null
var placement_rng := RandomNumberGenerator.new()
var accepting := true
# AREA PRESENCE (package 5). False while the player is in an area where
# oases are not allowed (AreaDefinition.oasis_allowed, the cistern):
#   - no new opportunity rolls and no eligible time there (OasisModel);
#   - an existing site (and a drying one) is HIDDEN and inert: not active
#     for the HUD/locator, no channel, no drink, no "dried up" hiss;
#   - its 45 s lifetime and any cooldown keep running in PLAYING frames, so
#     returning restores it only if it is still alive. Nothing about the
#     one-use state or the eligibility counter is reset by travel.
var present := true

# Diagnostics for validation (never read by gameplay).
var sites_created: int = 0
var sites_freed: int = 0
var channel_cues: int = 0
var last_completion: StringName = &""

var _player: Node3D
var _drying: Array[Node3D] = []


func configure(player: Node3D, seed_value: int = 0) -> void:
	# Called once by Arena._ready(). seed_value 0 randomizes.
	_player = player
	model = OasisModel.new(rules, seed_value)
	if seed_value != 0:
		placement_rng.seed = seed_value * 6271 + 7
	else:
		placement_rng.randomize()


func is_active() -> bool:
	return present and model != null and model.is_active() and is_instance_valid(site)


func set_area_presence(value: bool) -> void:
	# Package 5 (see AREA PRESENCE). Visibility of every site node follows.
	present = value
	for child in get_children():
		(child as Node3D).visible = value
	if not value and model != null:
		# Leaving the area interrupts a drink in progress (never a pending
		# reward choice: travel is impossible while one is open).
		model.interrupt()


func get_site_position() -> Variant:
	# Absence is represented by null, while an active site returns Vector3.
	# Separate returns preserve this Variant contract without mixing the two
	# incompatible branch types in a ternary expression.
	if is_active() and site.is_inside_tree():
		return site.global_position
	return null


func get_channel_ratio() -> float:
	return model.get_channel_ratio() if model != null else 0.0


func get_lifetime_remaining() -> float:
	return model.lifetime_remaining if is_active() else 0.0


func is_player_inside() -> bool:
	return is_active() and is_instance_valid(_player) and site.contains_point(_player.global_position)


func get_distance_to_player() -> float:
	if not is_active() or not is_instance_valid(_player):
		return -1.0
	var offset := site.global_position - _player.global_position
	offset.y = 0.0
	return offset.length()


# ------------------------------------------------------------------ advance --

func advance(delta: float, elapsed: float) -> StringName:
	# One PLAYING frame. Returns the model event (for tests and the arena).
	if not accepting or model == null:
		return OasisModel.EVENT_NONE
	var event := model.advance(delta, elapsed, present)
	if event == OasisModel.EVENT_APPEAR:
		if _place_site():
			model.appear()
			GameAudio.play_sfx(&"oasis_appear")
		else:
			model.decline_appear()
			event = OasisModel.EVENT_NONE
	elif event == OasisModel.EVENT_EXPIRED:
		_dry_current(false)
	if is_instance_valid(site):
		site.advance(delta)
	_advance_drying(delta)
	return event


func advance_channel(delta: float, can_benefit: bool) -> StringName:
	# Physics step (see ARENA CONTRACT). Returns EVENT_CHANNEL_COMPLETE when
	# the arena must resolve the drink now, else another model event.
	if not accepting or model == null or not is_active():
		return OasisModel.EVENT_NONE
	var inside := is_player_inside()
	var event := model.advance_channel(delta, inside, can_benefit)
	if event == OasisModel.EVENT_CHANNEL_STARTED:
		channel_cues += 1
		GameAudio.play_sfx(&"oasis_channel")
	site.set_progress(model.get_channel_ratio())
	return event


func resolve_reward(claimed: bool) -> bool:
	# Package 4: the arena reports the end of a completed channel.
	#   claimed = true   ONE valid reward (drink, supplies or blessing) was
	#                    applied: the oasis is used up and dries.
	#   claimed = false  nothing was applied: the oasis stays, progress 0.
	# Returns true if the oasis was used up. Safe to call when no channel is
	# pending (a duplicate call cannot dry a second site: the used site has
	# already left `site`, and complete_used() ignores a non-ACTIVE model).
	if model == null:
		return false
	if claimed:
		last_completion = &"claimed"
		if not model.is_active():
			model.awaiting_choice = false
			return false
		model.complete_used()
		_dry_current(true)
		return true
	last_completion = &"rejected"
	model.complete_rejected()
	if is_instance_valid(site):
		site.set_progress(0.0)
	return false


func resolve_completion(result: StringName) -> bool:
	# Package 3 wrapper (RunState.collect_cure() codes): healed or stored
	# means "a reward was claimed". Kept for backward compatibility.
	var used := resolve_reward(result == RunState.PICKUP_HEALED or result == RunState.PICKUP_STORED)
	last_completion = result
	return used


func is_awaiting_choice() -> bool:
	return model != null and model.awaiting_choice


func interrupt() -> void:
	# An accepted hit resets the drinking progress.
	if model != null and model.interrupt() and is_instance_valid(site):
		site.set_progress(0.0)


func shutdown() -> void:
	# Result screen: freeze for good (the scene is freed by Restart/Title).
	accepting = false


func debug_spawn_now() -> bool:
	# Validation hook: place an oasis immediately through the normal path.
	if model == null or not present or model.state != OasisModel.State.IDLE or not _place_site():
		return false
	model.appear()
	return true


# ---------------------------------------------------------------- internals --

func _place_site() -> bool:
	if not is_instance_valid(_player) or not _player.is_inside_tree():
		return false
	if is_instance_valid(site) or get_child_count() >= MAX_SITE_NODES:
		return false
	var feet := _player.global_position
	var angle := placement_rng.randf() * TAU
	var distance := placement_rng.randf_range(model.rules.min_distance, model.rules.max_distance)
	var node := SITE_SCRIPT.new()
	node.configure(model.rules.ring_radius, model.rules.lifetime_seconds, model.rules.blink_seconds, model.rules.dry_seconds)
	add_child(node)
	node.global_position = Vector3(feet.x + cos(angle) * distance, feet.y, feet.z + sin(angle) * distance)
	site = node
	sites_created += 1
	return true


func _dry_current(after_use: bool) -> void:
	if not is_instance_valid(site):
		site = null
		return
	site.start_drying(after_use)
	_drying.append(site)
	site = null
	# A used oasis is announced by the arena's oasis_heal chime; only an
	# untouched one that runs out gets the falling "dried up" hiss (and only
	# where the player can see it: a hidden oasis of another area dries up
	# silently, package 5).
	if not after_use and present:
		GameAudio.play_sfx(&"oasis_dry")


func _advance_drying(delta: float) -> void:
	for index in range(_drying.size() - 1, -1, -1):
		var node := _drying[index]
		if not is_instance_valid(node):
			_drying.remove_at(index)
			continue
		if node.advance(delta):
			_drying.remove_at(index)
			remove_child(node)
			node.queue_free()
			sites_freed += 1
