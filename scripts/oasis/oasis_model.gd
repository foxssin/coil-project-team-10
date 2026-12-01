class_name OasisModel
extends RefCounted

# ---------------------------------------------------------------------------
# OasisModel: the pure MODEL behind the oasis (package 3).
#
# WHY A SEPARATE MODEL
# Spawn opportunities, the lifetime, the cooldown and the channel progress
# are plain arithmetic on ACTIVE play time, with ONE seeded random number per
# opportunity. No nodes, timers or audio: OasisField (the node) turns events
# into visuals/sounds, the Arena turns a finished channel into a RunState
# call. Pause, upgrade modal and result screens freeze everything because
# nobody calls advance() then. Fully deterministic with a fixed seed
# (validation/oasis_check.gd).
#
# STATES
#   IDLE      no oasis. After rules.first_check_seconds of the run, eligible
#             time accumulates and one roll happens per check interval.
#   ACTIVE    one oasis exists (at most one, ever). Its lifetime runs; the
#             channel progress grows while the player stands in the ring.
#   COOLDOWN  after a use or an expiry; nothing accumulates until it ends.
# Transitions: IDLE -> ACTIVE (appear(), called by the field after it found a
# position for a rolled EVENT_APPEAR), ACTIVE -> COOLDOWN (complete_used() or
# lifetime expiry), COOLDOWN -> IDLE (cooldown elapsed).
#
# CHANNEL (advance_channel, called from the Arena's PHYSICS step, before the
# contact poll, so a finished channel is judged before a same-step bite)
#   inside the ring and able to benefit -> progress += delta
#   left the ring / cannot benefit      -> progress resets to 0 (interrupt)
#   interrupt()  (an accepted hit)      -> progress resets to 0
#   progress >= channel_seconds         -> EVENT_CHANNEL_COMPLETE; the Arena
#                                          resolves it and reports back with
#                                          complete_used() or
#                                          complete_rejected().
#
# PACKAGE 4: REWARD CHOICE PENDING
# Since package 4 a completed channel opens the paused oasis reward modal
# (arena Flow.OASIS) instead of applying a cure at once. Between
# EVENT_CHANNEL_COMPLETE and the arena's answer, awaiting_choice is true:
# advance_channel() then reports nothing (no second completion, no reset),
# and only complete_used() (a VALID reward was claimed; the oasis dries up)
# or complete_rejected() (nothing was claimed; the oasis stays) end it.
# A completion also needs a POSITIVE time step: the zero-time re-check the
# arena runs when Sand Step protection ends can never complete (or credit)
# a channel twice.
#
# RANDOMNESS: exactly one randf() per opportunity roll, nothing else, so a
# seed reproduces the whole appearance sequence. Seed 0 randomizes.
# ---------------------------------------------------------------------------

enum State { IDLE, ACTIVE, COOLDOWN }

const EVENT_NONE := &""
const EVENT_APPEAR := &"appear"
const EVENT_EXPIRED := &"expired"
const EVENT_CHANNEL_STARTED := &"channel_started"
const EVENT_CHANNEL_COMPLETE := &"channel_complete"
const EVENT_INTERRUPTED := &"interrupted"

var rules: OasisRules
var rng := RandomNumberGenerator.new()
var state: State = State.IDLE
# Eligible seconds since the last appearance (drives the chance).
var eligible_seconds: float = 0.0
# Seconds since the last roll.
var check_timer: float = 0.0
var cooldown_remaining: float = 0.0
var lifetime_remaining: float = 0.0
# Seconds of uninterrupted standing in the ring (0 .. channel_seconds).
var channel_progress: float = 0.0
# True after EVENT_APPEAR was returned until appear()/decline_appear().
var appear_pending := false
# Package 4: true between EVENT_CHANNEL_COMPLETE and complete_used() /
# complete_rejected() (see REWARD CHOICE PENDING).
var awaiting_choice := false

# Statistics (validation and the report; never read by gameplay).
var rolls: int = 0
var appearances: int = 0
var expiries: int = 0
var uses: int = 0
var rejections: int = 0
var interruptions: int = 0
var declined: int = 0
# The chance used by every roll so far (capped), for distribution tests.
var roll_chances: Array[float] = []
const ROLL_HISTORY_LIMIT := 256
# Longest frame credited to eligible time / the roll timer (seconds).
const MAX_STEP := 0.25


func _init(source_rules: OasisRules = null, seed_value: int = 0) -> void:
	rules = (source_rules if source_rules != null else OasisRules.new()).sanitized()
	if seed_value != 0:
		rng.seed = seed_value
	else:
		rng.randomize()


func current_chance() -> float:
	return clampf(rules.base_chance + rules.chance_per_eligible_second * eligible_seconds, 0.0, rules.max_chance)


func is_active() -> bool:
	return state == State.ACTIVE


func get_channel_ratio() -> float:
	return clampf(channel_progress / maxf(rules.channel_seconds, 0.001), 0.0, 1.0)


func advance(delta: float, elapsed: float, rolls_allowed: bool = true) -> StringName:
	# One frame of ACTIVE play (Arena._process while PLAYING). Returns
	# EVENT_APPEAR (the field must call appear() or decline_appear()),
	# EVENT_EXPIRED or EVENT_NONE. A long frame performs at most one roll.
	# Package 5: rolls_allowed = false (an area without oases, the cistern)
	# stops IDLE eligibility from accumulating and rolling there, while an
	# ACTIVE oasis keeps losing lifetime and a COOLDOWN keeps running: time
	# passes everywhere, new oases only appear where they are allowed.
	if not is_finite(delta) or delta <= 0.0 or appear_pending:
		return EVENT_NONE
	match state:
		State.IDLE:
			if not rolls_allowed:
				return EVENT_NONE
			if not is_finite(elapsed) or elapsed < rules.first_check_seconds:
				return EVENT_NONE
			# A hitch (debugger break, slow frame) credits at most MAX_STEP of
			# eligible time, so it can neither raise the chance in one jump
			# nor bank several rolls.
			var step := minf(delta, MAX_STEP)
			eligible_seconds += step
			check_timer += step
			if check_timer < rules.check_interval_seconds:
				return EVENT_NONE
			# One roll per interval; the remainder is kept (never a 2nd roll).
			check_timer = clampf(check_timer - rules.check_interval_seconds, 0.0, rules.check_interval_seconds * 0.5)
			var chance := current_chance()
			rolls += 1
			roll_chances.append(chance)
			if roll_chances.size() > ROLL_HISTORY_LIMIT:
				roll_chances.remove_at(0)
			if rng.randf() < chance:
				appear_pending = true
				return EVENT_APPEAR
		State.ACTIVE:
			lifetime_remaining = maxf(0.0, lifetime_remaining - delta)
			if lifetime_remaining <= 0.0:
				expiries += 1
				_enter_cooldown(rules.cooldown_after_expiry)
				return EVENT_EXPIRED
		State.COOLDOWN:
			cooldown_remaining = maxf(0.0, cooldown_remaining - delta)
			if cooldown_remaining <= 0.0:
				state = State.IDLE
				check_timer = 0.0
	return EVENT_NONE


func appear() -> void:
	# The field placed the oasis. The chance resets with the eligible time.
	appear_pending = false
	state = State.ACTIVE
	lifetime_remaining = rules.lifetime_seconds
	eligible_seconds = 0.0
	check_timer = 0.0
	channel_progress = 0.0
	appearances += 1


func decline_appear() -> void:
	# The field could not place it (no player yet): keep the eligible time
	# so the chance is not reset by an appearance that never happened.
	appear_pending = false
	declined += 1


func advance_channel(delta: float, inside: bool, can_benefit: bool) -> StringName:
	# See CHANNEL in the header. Physics step, PLAYING only.
	if state != State.ACTIVE or awaiting_choice or not is_finite(delta) or delta < 0.0:
		return EVENT_NONE
	if not inside or not can_benefit:
		if channel_progress > 0.0:
			channel_progress = 0.0
			interruptions += 1
			return EVENT_INTERRUPTED
		return EVENT_NONE
	var was_idle := channel_progress <= 0.0
	channel_progress = minf(channel_progress + delta, rules.channel_seconds)
	if delta > 0.0 and channel_progress >= rules.channel_seconds - 0.000001:
		awaiting_choice = true
		return EVENT_CHANNEL_COMPLETE
	return EVENT_CHANNEL_STARTED if was_idle and delta > 0.0 else EVENT_NONE


func interrupt() -> bool:
	# An accepted hit resets the channel. Returns true if progress was lost.
	# A finished channel waiting for the reward choice is not interrupted
	# (no hit can be accepted outside PLAYING anyway).
	if channel_progress <= 0.0 or awaiting_choice:
		return false
	channel_progress = 0.0
	interruptions += 1
	return true


func complete_used() -> void:
	# The Arena applied ONE reward (package 4: drink, supplies or blessing;
	# package 3: healed or stored a cure): one use only.
	awaiting_choice = false
	if state != State.ACTIVE:
		return
	uses += 1
	_enter_cooldown(rules.cooldown_after_use)


func complete_rejected() -> void:
	# The Arena could not apply anything: the oasis stays, the progress
	# starts again from zero.
	awaiting_choice = false
	rejections += 1
	channel_progress = 0.0


func _enter_cooldown(seconds: float) -> void:
	state = State.COOLDOWN
	cooldown_remaining = seconds
	lifetime_remaining = 0.0
	channel_progress = 0.0
	check_timer = 0.0
	if cooldown_remaining <= 0.0:
		state = State.IDLE
