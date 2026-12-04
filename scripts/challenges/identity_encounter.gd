class_name IdentityEncounter
extends RunEncounter

# ---------------------------------------------------------------------------
# IdentityEncounter: an optional, authored identity encounter. One place, one
# choice, two identity presentations. The shipped instance is the Forgotten
# Shelter (node Encounters/ForgottenShelter in scenes/run/arena.tscn,
# area_id = surface, data/encounters/forgotten_shelter.tres). The Arena never
# names it: it only binds the shared EncounterContext, registers get_modal()
# and forwards commit_milestone().
#
# PER-RUN LIFECYCLE (Phase; one node per arena, so area swaps never reset it)
#   DORMANT   waiting for the seeded appearance time (ACTIVE play only: pause,
#             menus and travel never age it). On the bound area only, never
#             during a boss warning or fight, while a scheduled boss is due,
#             or when a Survival win is due; it simply waits.
#   ABSENT    the seeded roll said this run has no shelter (rare encounter).
#   REVEALED  the place stands at a fixed point (place_min..max_distance from
#             the player, keep_clear_radius from portals, the boss marker, the
#             oasis and Insight sites). Interact within interact_radius opens
#             the paused card (RunFlow ENCOUNTER) unless blocked; a refusal
#             shows its reason and changes nothing.
#   CLAIMED   the single reward was reserved and granted. The identity
#             details fade; nothing more can be offered this run.
# Leaving the area hides the place; returning shows it again, unchanged.
#
# IDENTITY
# The presentation follows the run's ACTUAL identity at the moment the card
# opens (MutationState.is_human(): Human until a mutation is really chosen).
# Human reads human remnants; a mutated survivor senses an organic trail. The
# card is frozen for that identity; if the identity changes while it is open
# (or between opening and confirming) the stale token is refused and the card
# is redrawn with a new token for the new identity. Both paths share ONE
# reservation, so Human-then-mutated, repeated clicks, signals, re-entering
# the area and stale callbacks can never pay twice.
#
# REWARD ORDER
#   1. IdentityEncounterModel.claim() re-validates and RESERVES (completed);
#   2. the identity's temporary blessing is granted through the run's
#      existing BlessingState (EncounterContext.grant_blessing);
#   3. only after a valid grant: commit_milestone(milestone_id, identity).
# Leave/cancel earns nothing and allows a later retry. A result, travel or a
# boss never commits anything. A milestone stays committed even if the run is
# abandoned later (same policy as the cistern trial and the optional boss).
#
# Debug: debug_reveal()/debug_visit() work only for an authorized debug
# fixture and use the same placement, offer and claim paths.
# ---------------------------------------------------------------------------

enum Phase { DORMANT, ABSENT, REVEALED, CLAIMED }

const MODAL_SCRIPT := preload("res://scripts/challenges/identity_encounter_modal.gd")
const HINT_RANGE := 9.0
const NOTICE_RANGE := 16.0
const PLACEMENT_SAMPLES := 16
const PLACEMENT_WALL_MARGIN := 2.0
const HUMAN_COLOR := Color(1.0, 0.78, 0.35)
const MUTATED_COLOR := Color(0.55, 0.9, 0.3)
# WORLD PROMPT: the actionable "Examine" hint is a WorldPrompt (the live,
# localized PromptBar glyph of `interact`: Cross symbol, Xbox A, the real key,
# any remapping), shown only in reach and unblocked. The Label3D above it
# carries the place name and, when blocked, the reason instead of the glyph;
# it never prints a textual button. Both share one anchor PROMPT_HEIGHT above
# the site; the label is bottom-aligned and lifted by a pixel offset so its
# lowest line starts LABEL_GAP above the prompt (same layout as reward chests).
const PROMPT_HEIGHT := 2.3
const LABEL_PIXEL_SIZE := 0.008
const LABEL_GAP := 0.08

@export var definition: IdentityEncounterDefinition

var rules: IdentityEncounterDefinition
var phase: Phase = Phase.DORMANT
var model := IdentityEncounterModel.new()
var modal: MODAL_SCRIPT
# Active-play time at which the place appears (-1 when ABSENT).
var appear_at: float = -1.0
var appear_roll: float = 1.0
var site_point := Vector3.ZERO
var site: Node3D
var rng := RandomNumberGenerator.new()
# Diagnostics for validation and the debug inspector (never gameplay).
var reveal_attempts: int = 0
var placement_failures: int = 0
var reveals: int = 0
var offers_opened: int = 0
var interactions_refused: int = 0
var choice_rejections: int = 0
var rewards_granted: int = 0
var reward_identity: StringName = &""
var reward_result: StringName = &""
var milestones_sent: int = 0
var debug_forced := false
var _hint_label: Label3D
var _prompt: WorldPrompt
var _details: Node3D
var _noticed := false


# ---------------------------------------------------------------- binding --

func _on_bound() -> void:
	rules = (definition if definition != null else IdentityEncounterDefinition.new()).sanitized()
	# One seeded roll per run, fixed draw order (chance, then time).
	if context.seed_value != 0:
		rng.seed = context.seed_value ^ String(rules.id).hash()
	else:
		rng.randomize()
	appear_roll = rng.randf()
	var appear_time := rng.randf_range(rules.appear_min_seconds, rules.appear_max_seconds)
	if appear_roll < rules.appear_chance and rules.is_valid():
		phase = Phase.DORMANT
		appear_at = appear_time
	else:
		phase = Phase.ABSENT
		appear_at = -1.0
	var ui_parent: Node = context.hud.get_parent() if context.hud.get_parent() != null else context.hud
	modal = MODAL_SCRIPT.new()
	modal.name = "IdentityModal"
	add_child(modal)
	modal.setup(context.flow, ui_parent, get_offer_view, choose, cancel_offer, interrupt_channels)
	context.run_state.mutations.identity_changed.connect(_on_identity_changed)


func get_modal() -> EncounterModal:
	return modal


func _exit_tree() -> void:
	if context != null and context.run_state != null \
			and context.run_state.mutations.identity_changed.is_connected(_on_identity_changed):
		context.run_state.mutations.identity_changed.disconnect(_on_identity_changed)


# ------------------------------------------------------------- lifecycle --

func advance(delta: float) -> void:
	# Arena calls every PLAYING frame (before the spawn director).
	if not is_finite(delta) or delta <= 0.0 or not context.flow.is_playing():
		return
	if phase == Phase.DORMANT and appear_at >= 0.0 and context.elapsed() >= appear_at:
		_try_reveal()
	_update_site()


func on_area_entered(_area: StringName) -> void:
	# Leaving hides the place (completion and placement are kept).
	_update_site()


func on_run_result() -> void:
	model.cancel()
	if is_instance_valid(_hint_label):
		_hint_label.visible = false
	if is_instance_valid(_prompt):
		_prompt.visible = false


func _try_reveal() -> bool:
	if phase != Phase.DORMANT or not is_in_bound_area() or not reveal_block_reason().is_empty():
		return false
	reveal_attempts += 1
	var found: Variant = _find_placement()
	if not (found is Vector3):
		placement_failures += 1
		return false
	site_point = found
	phase = Phase.REVEALED
	reveals += 1
	_build_site()
	GameAudio.play_sfx(&"shelter_reveal")
	return true


func reveal_block_reason() -> String:
	# Appearance waits (never forced) while an event owns the space.
	if context.run_state.expired:
		return LocText.mark("The run is over.")
	if bool(context.bosses.is_event_active()) or bool(context.bosses.is_boss_alive()):
		return LocText.mark("Finish the boss first")
	# A due Survival win outranks everything else that is "due".
	if bool(context.bosses.survival_requirement_met(context.elapsed())):
		return LocText.mark("Victory is at hand.")
	var schedule: BossSchedule = context.bosses.schedule
	if schedule != null and schedule.is_due(context.elapsed()):
		return LocText.mark("A scheduled boss is arriving first.")
	return ""


func block_reason() -> String:
	# The live interaction/confirmation permission ("" = allowed). Rechecked
	# when the card opens AND at confirmation (see REWARD ORDER).
	if context.run_state.expired:
		return LocText.mark("The run is over.")
	var reason := context.interaction_block_reason()
	if not reason.is_empty():
		return reason
	var due := reveal_block_reason()
	if not due.is_empty():
		return due
	return ""


func _find_placement() -> Variant:
	# Seeded samples on a ring around the player; inside the area and clear
	# of every active event space. null = retry on a later frame.
	if not is_instance_valid(context.player):
		return null
	var feet := context.player.global_position
	var bounds := context.areas.get_bounds() if context.areas != null else Rect2()
	var reserved := context.get_reserved_points()
	var start := rng.randf() * TAU
	for index in range(PLACEMENT_SAMPLES):
		var angle := start + TAU * float(index) / float(PLACEMENT_SAMPLES)
		var radius := lerpf(rules.place_min_distance, rules.place_max_distance, float(index % 3) * 0.5)
		var candidate := Vector3(feet.x + cos(angle) * radius, feet.y, feet.z + sin(angle) * radius)
		if AreaBounds.is_bounded(bounds) and not AreaBounds.contains(bounds, candidate, PLACEMENT_WALL_MARGIN):
			continue
		if _is_clear(candidate, reserved):
			return candidate
	return null


func _is_clear(point: Vector3, reserved: Array) -> bool:
	for other: Variant in reserved:
		if other is Vector3:
			var offset: Vector3 = point - (other as Vector3)
			if Vector2(offset.x, offset.z).length() < rules.keep_clear_radius:
				return false
	return true


# ------------------------------------------------------------ interaction --

func _unhandled_input(event: InputEvent) -> void:
	# The deliberate `interact` action, exactly like Insight sites: GUI
	# controls receive the event first; echoes and a button still held from
	# closing a modal cannot reopen the card.
	if event.is_echo() or not event.is_action_pressed(&"interact"):
		return
	if GameInput.is_suppressed(&"interact"):
		return
	if try_interaction():
		get_viewport().set_input_as_handled()


func is_player_in_reach() -> bool:
	if phase != Phase.REVEALED or not is_instance_valid(context.player):
		return false
	var offset := context.player.global_position - site_point
	return Vector2(offset.x, offset.z).length() <= rules.interact_radius


func try_interaction(from_debug: bool = false) -> bool:
	if phase != Phase.REVEALED or context.flow == null or not context.flow.is_playing():
		return false
	if not is_in_bound_area() or (from_debug and not context.debug_enabled):
		return false
	var actor := context.player
	if not from_debug and (actor.debug_pointer_blocked or actor.debug_typing \
			or get_viewport().gui_get_focus_owner() != null):
		return false
	if not is_player_in_reach():
		return false
	var reason := block_reason()
	if not reason.is_empty():
		interactions_refused += 1
		context.hud.show_toast(LocText.msg(reason))
		return false
	if not model.create_offer(rules, context.run_state, context.current_area(), site_point, actor.global_position):
		return false
	if not bool(context.request_modal.call(modal)):
		model.cancel()
		return false
	offers_opened += 1
	return true


func interrupt_channels() -> void:
	if context.interrupt_channels.is_valid():
		context.interrupt_channels.call()


func cancel_offer() -> void:
	model.cancel()


func get_offer_view() -> Dictionary:
	# The frozen offer as LocText descriptors (rendered by the card in the
	# current language). Empty when there is nothing to show.
	if not model.has_offer():
		return {}
	var identity := StringName(model.pending.get("identity", IdentityEncounterModel.HUMAN))
	var info: Array = [LocText.msg(rules.text_for(identity))]
	if bool(model.pending.get("hint", false)) and not rules.hint_for(identity).is_empty():
		info.append(LocText.msg(rules.hint_for(identity)))
	info.append(LocText.msg("The run is paused."))
	return {"heading": rules.display_name, "info": info, "options": _options(identity), "token": model.token,
		"identity": identity}


func _options(identity: StringName) -> Array:
	var blessing := rules.blessing_for(identity)
	var permission := block_reason()
	var enabled := model.can_claim(rules, context.run_state, context.current_area(), context.player.global_position)
	var lines: Array = []
	if blessing != null:
		lines.append(LocText.msg("{blessing}: {effect}", {"blessing": LocText.msg(blessing.display_name),
			"effect": blessing.describe_effect_msg()}))
		var preview := OasisRewardModel.preview_msg(blessing, _preview_context())
		if not preview.is_empty():
			lines.append(preview)
		var current := context.blessings
		if current != null and current.is_active():
			if current.get_active_id() == blessing.id:
				lines.append(LocText.msg("Refreshes your blessing to {seconds}s (no stacking)",
					{"seconds": roundi(blessing.duration_seconds)}))
			else:
				lines.append(LocText.msg("Replaces {blessing} ({seconds}s left)",
					{"blessing": LocText.msg(current.active.display_name), "seconds": ceili(current.remaining)}))
		lines.append(LocText.msg("Once per run."))
	if not enabled:
		lines = [LocText.msg("Unavailable: already taken or out of reach.")]
	elif not permission.is_empty():
		enabled = false
		lines = [LocText.msg("Unavailable right now."), LocText.msg(permission)]
	return [
		{"kind": IdentityEncounterModel.ACCEPT, "title": LocText.msg(rules.accept_for(identity)), "lines": lines,
			"enabled": enabled},
		{"kind": IdentityEncounterModel.LEAVE, "title": LocText.msg(rules.leave_title),
			"lines": [LocText.msg(rules.leave_text)], "enabled": true},
	]


func _preview_context() -> Dictionary:
	var actor := context.player
	var speed: float = actor.movement_speed * context.run_state.mutations.multiplier(&"move_multiplier")
	return {"walk_speed": speed}


func choose(offer_token: int, kind: StringName) -> void:
	# The card's single submission. Every rule is checked again here, in
	# this same call, right before the reservation (see REWARD ORDER).
	if modal == null or not modal.is_modal_active():
		choice_rejections += 1
		return
	var result := model.claim(offer_token, kind, rules, context.run_state, context.current_area(),
		context.player.global_position, block_reason())
	if not bool(result.get("ok", false)):
		choice_rejections += 1
		if bool(result.get("stale", false)):
			model.refresh_identity(rules, context.run_state)
		_present()
		return
	if bool(result.get("left", false)):
		GameAudio.play_sfx(&"ui_back")
		modal.finish_choice()
		return
	_commit_reward(StringName(result.get("identity", IdentityEncounterModel.HUMAN)))
	modal.finish_choice()


func _commit_reward(identity: StringName) -> void:
	# The model already holds the single reservation (completed = true).
	phase = Phase.CLAIMED
	reward_identity = identity
	var blessing := rules.blessing_for(identity)
	reward_result = BlessingState.RESULT_REJECTED
	if context.grant_blessing.is_valid():
		reward_result = StringName(context.grant_blessing.call(blessing))
	_refresh_claimed_site()
	if reward_result == BlessingState.RESULT_REJECTED:
		# Defensive (validated data cannot reach this): reserved, nothing paid,
		# so nothing is published.
		return
	rewards_granted += 1
	GameAudio.play_sfx(&"shelter_claim")
	context.hud.show_toast(LocText.msg("{blessing}: {effect}", {"blessing": LocText.msg(blessing.display_name),
		"effect": blessing.describe_effect_msg()}))
	if rules.milestone_id != &"":
		milestones_sent += 1
		commit_milestone(rules.milestone_id, identity)


func _present() -> void:
	if modal != null:
		modal.present()


func _on_identity_changed() -> void:
	# A changed identity redraws an open card with a new token (the old one
	# can never claim); without an open card nothing is frozen yet.
	if model.has_offer() and model.refresh_identity(rules, context.run_state):
		if modal != null and modal.is_modal_active():
			_present()
	_update_site()


# ------------------------------------------------------------------ site --

func _update_site() -> void:
	if not is_instance_valid(site):
		return
	site.visible = is_in_bound_area()
	if not site.visible or _hint_label == null:
		return
	var distance := 1000.0
	if is_instance_valid(context.player):
		var offset := context.player.global_position - site_point
		distance = Vector2(offset.x, offset.z).length()
	_hint_label.visible = distance <= HINT_RANGE and context.flow.is_playing()
	# See WORLD PROMPT: glyph when actionable, the reason as text when blocked.
	var text := LocText.translate(rules.display_name)
	var actionable := false
	if phase == Phase.REVEALED and distance <= rules.interact_radius:
		var reason := block_reason()
		if reason.is_empty():
			actionable = true
		else:
			text += "\n" + LocText.translate(reason)
	_hint_label.text = text
	if _prompt != null:
		_prompt.visible = actionable and _hint_label.visible
	if phase == Phase.REVEALED and not _noticed and distance <= NOTICE_RANGE and context.flow.is_playing():
		_noticed = true
		if not rules.reveal_notice.is_empty():
			context.hud.show_toast(LocText.msg(rules.reveal_notice))


func _build_site() -> void:
	# Code-built placeholder: a lean-to of planks under a torn tarp, a cold
	# fire ring, and two identity-specific detail branches (InsightVisibility
	# with rank 0): a lantern and scattered belongings for Human, a glowing
	# organic trail for a mutated survivor. Purely cosmetic: no collision,
	# area, AI, hazard or reward code lives under it.
	site = Node3D.new()
	site.name = "Site"
	site.top_level = true
	add_child(site)
	site.global_position = site_point
	PixelShadows.add_to(site, Vector2(2.4, 1.7))
	var wood := _material(Color(0.42, 0.29, 0.17))
	var cloth := _material(Color(0.6, 0.55, 0.45))
	var stone := _material(Color(0.55, 0.52, 0.48))
	for side in [-1.0, 1.0]:
		_part(site, _box(Vector3(0.14, 1.6, 0.14)), Vector3(0.9 * side, 0.8, -0.6), wood)
		_part(site, _box(Vector3(0.14, 0.9, 0.14)), Vector3(0.9 * side, 0.45, 0.7), wood)
	_part(site, _box(Vector3(2.0, 0.1, 0.12)), Vector3(0.0, 1.6, -0.6), wood)
	var tarp := _part(site, _box(Vector3(2.1, 0.04, 1.6)), Vector3(0.0, 1.25, 0.05), cloth)
	tarp.rotation.x = 0.45
	var flap := _part(site, _box(Vector3(0.7, 0.03, 0.7)), Vector3(0.75, 0.75, 0.75), cloth)
	flap.rotation = Vector3(1.1, 0.3, 0.2)
	for index in range(6):
		var angle := TAU * float(index) / 6.0
		_part(site, _box(Vector3(0.22, 0.14, 0.22)), Vector3(cos(angle) * 0.45 - 1.6, 0.07, sin(angle) * 0.45 + 0.4), stone)
	_details = Node3D.new()
	_details.name = "IdentityDetails"
	site.add_child(_details)
	var human := InsightVisibility.new()
	human.name = "HumanRemnants"
	human.required_rank = 0
	human.required_identity = "human"
	_details.add_child(human)
	human.bind(context.run_state.insight, context.run_state.mutations)
	_part(human, _box(Vector3(0.2, 0.3, 0.2)), Vector3(-0.4, 0.15, -0.2), _material(Color(0.3, 0.3, 0.32)))
	var flame := SphereMesh.new()
	flame.radius = 0.1
	flame.height = 0.2
	_part(human, flame, Vector3(-0.4, 0.36, -0.2), _material(HUMAN_COLOR, true))
	_part(human, _box(Vector3(0.36, 0.02, 0.26)), Vector3(0.3, 0.03, 0.1), _material(Color(0.92, 0.9, 0.82)))
	_part(human, _box(Vector3(0.24, 0.16, 0.16)), Vector3(0.55, 0.08, -0.35), _material(Color(0.45, 0.45, 0.5)))
	var mutated := InsightVisibility.new()
	mutated.name = "OrganicTrail"
	mutated.required_rank = 0
	mutated.required_identity = "mutated"
	_details.add_child(mutated)
	mutated.bind(context.run_state.insight, context.run_state.mutations)
	for step in range(7):
		var smear := _part(mutated, _box(Vector3(0.35, 0.02, 0.5)),
			Vector3(sin(float(step) * 0.9) * 0.5, 0.03, 1.0 + float(step) * 0.75),
			_material(Color(MUTATED_COLOR.r, MUTATED_COLOR.g, MUTATED_COLOR.b, 0.75), true))
		smear.rotation.y = sin(float(step) * 1.3) * 0.5
	var insight := InsightVisibility.new()
	insight.name = "InsightTallies"
	insight.required_rank = maxi(1, rules.hint_rank)
	_details.add_child(insight)
	insight.bind(context.run_state.insight, context.run_state.mutations)
	for tally in range(4):
		_part(insight, _box(Vector3(0.03, 0.22, 0.02)), Vector3(-0.92 + 0.05 * float(tally), 1.1, -0.52),
			_material(Color(0.3, 0.85, 0.95, 0.8), true))
	_hint_label = Label3D.new()
	_hint_label.name = "Hint"
	_hint_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_hint_label.position.y = PROMPT_HEIGHT
	_hint_label.pixel_size = LABEL_PIXEL_SIZE
	_hint_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_hint_label.offset = Vector2(0.0, (WorldPrompt.half_height() + LABEL_GAP) / LABEL_PIXEL_SIZE)
	_hint_label.font_size = 28
	_hint_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_hint_label.modulate = Color(1.0, 0.9, 0.7)
	_hint_label.visible = false
	site.add_child(_hint_label)
	# The verb is WorldPrompt's default source message "Examine".
	_prompt = WorldPrompt.new()
	_prompt.name = "InteractionPrompt"
	_prompt.position.y = PROMPT_HEIGHT
	_prompt.visible = false
	site.add_child(_prompt)
	_update_site()


func _refresh_claimed_site() -> void:
	if is_instance_valid(_details):
		_details.visible = false
	_update_site()


func is_site_visible() -> bool:
	return is_instance_valid(site) and site.is_visible_in_tree()


func get_prompt() -> WorldPrompt:
	# The live interact glyph of the site (see WORLD PROMPT); null before reveal.
	return _prompt if is_instance_valid(_prompt) else null


static func _material(color: Color, unshaded: bool = false) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	if color.a < 0.999:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if unshaded:
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return material


static func _box(size: Vector3) -> BoxMesh:
	var shape := BoxMesh.new()
	shape.size = size
	return shape


static func _part(parent: Node3D, shape: Mesh, offset: Vector3, material: Material) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.mesh = shape
	part.material_override = material
	part.position = offset
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(part)
	return part


# ----------------------------------------------------------------- debug --

func debug_reveal() -> bool:
	# Fixture-only: make the place appear NOW through the real placement and
	# blockers (an ABSENT roll is overridden for this fixture run only).
	if not context.debug_enabled or phase == Phase.REVEALED or phase == Phase.CLAIMED:
		return false
	if phase == Phase.ABSENT:
		if not rules.is_valid():
			return false
		phase = Phase.DORMANT
	debug_forced = true
	appear_at = context.elapsed()
	return _try_reveal()


func debug_visit() -> bool:
	# Fixture-only: walk to the revealed place and open the REAL card.
	if not context.debug_enabled or phase != Phase.REVEALED or not context.flow.is_playing():
		return false
	var actor := context.player
	actor.cancel_transient_actions()
	actor.global_position = site_point + Vector3(0.0, 0.0, 1.4)
	return try_interaction(true)


func snapshot() -> Dictionary:
	return {"area_id": area_id, "id": rules.id if rules != null else &"", "phase": Phase.keys()[phase],
		"appear_at": appear_at, "appear_roll": snappedf(appear_roll, 0.0001), "site": site_point,
		"reward_claims": 1 if model.completed else 0, "reward_identity": reward_identity,
		"reward_result": reward_result, "rewards_granted": rewards_granted, "milestones_sent": milestones_sent,
		"offers_opened": offers_opened, "refusals": interactions_refused, "choice_rejections": choice_rejections,
		"placement_failures": placement_failures, "debug_forced": debug_forced, "model": model.snapshot()}
