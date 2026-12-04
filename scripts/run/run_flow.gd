class_name RunFlow
extends RefCounted

# ---------------------------------------------------------------------------
# RunFlow: THE single authoritative run-flow state machine of one Arena.
#
# It is a pure model: it stores the state, validates transitions against
# TRANSITIONS and keeps a bounded history. It never pauses the tree, shows a
# menu or plays a sound. Entry side effects belong to exactly ONE owner, the
# Arena, which passes its handler to the constructor. Feature controllers
# receive this object so they can (a) ask which state is active, for example
# to neutralize a stale deferred callback, and (b) request a transition. They
# never get a second way to change the state, and they never subscribe to
# entries themselves, so the order of entry effects stays in one place.
#
#   PLAYING     normal gameplay; the ONLY state that advances run time,
#               infection, hit immunity, cure pickups, the directors and
#               ground hazards, accepts attacks and hits, and opens level-ups
#   PAUSED      the Escape pause menu is open (tree paused)
#   UPGRADE     a level was gained: the modal stays until a VALID choice was
#               made for every queued level
#   RESULT      victory or defeat decided; terminal for this scene
#   TRANSITION  the pause menu asked for Restart/Title; waiting for Godot to
#               replace the scene (the tree is unpaused for that frame)
#   OASIS       an oasis drinking channel completed; one gift must be claimed
#   AREA_TRAVEL a portal channel committed; fade and area swap
#   MUTATION    the once-per-run identity choice after a real cure
#   DISCOVERY   an Insight site (or the optional boss mirror) is examined
#   ENCOUNTER   a paused choice owned by an authored RunEncounter (its
#               EncounterModal), for example the Forgotten Shelter. The Arena
#               only knows the generic EncounterModal contract
#   SECURED     the Timed Survival finale boss genuinely died: victory is
#               decided (see SECURED PHASE). The tree runs so the player can
#               walk to the finale reward chest and open it, but NOTHING that
#               is gated on PLAYING runs: no run clock, infection, contact or
#               hazard judging, projectiles, spawns, events or level-up from
#               kills. Choices (UPGRADE, MUTATION) and PAUSED return here.
#
# The numeric values are part of the debug/test contract (0 = PLAYING,
# 3 = RESULT, 8 = DISCOVERY, 10 = SECURED ...). New states must be APPENDED.
#
# Allowed transitions:
#   PLAYING     -> PAUSED, UPGRADE, RESULT, OASIS, AREA_TRAVEL, MUTATION, DISCOVERY,
#                  ENCOUNTER, SECURED
#   PAUSED      -> PLAYING, TRANSITION, SECURED
#   UPGRADE     -> PLAYING, RESULT, MUTATION, SECURED
#   RESULT      -> (none)                (Restart/Title reload the whole scene)
#   TRANSITION  -> PAUSED                (only if Godot rejects the scene change)
#   OASIS       -> PLAYING, UPGRADE, RESULT, MUTATION, SECURED
#   AREA_TRAVEL -> PLAYING, UPGRADE, RESULT, MUTATION, SECURED
#   MUTATION    -> PLAYING, UPGRADE, RESULT, SECURED
#   DISCOVERY   -> PLAYING, UPGRADE, MUTATION, RESULT, SECURED
#   ENCOUNTER   -> PLAYING, UPGRADE, MUTATION, RESULT, SECURED
#   SECURED     -> PAUSED, UPGRADE, MUTATION, RESULT
# Queued level-ups stay inside UPGRADE (no unpause between them). A rejected
# request changes nothing and returns false, which is how stale deferred calls
# and late signals are neutralized.
#
# SECURED PHASE (fail closed)
# secure() sets the one-way `secured` flag. From then on PLAYING can never be
# entered again (can_enter refuses it, whoever asks) and SECURED is the only
# resume target (resume_state()); before secure() SECURED cannot be entered.
# A finale kill accepted in the same frame as a queued modal (UPGRADE ...)
# only sets the flag; the modal's resume then lands in SECURED. Because every
# damage, infection, spawn and event path of the run is gated on PLAYING (or
# on accepts_same_frame_events(), which is false here), none of them can run
# again after the victory without an explicit, reviewed opt-in.
# ---------------------------------------------------------------------------

enum State { PLAYING, PAUSED, UPGRADE, RESULT, TRANSITION, OASIS, AREA_TRAVEL, MUTATION, DISCOVERY, ENCOUNTER,
	SECURED }

const TRANSITIONS := {
	State.PLAYING: [State.PAUSED, State.UPGRADE, State.RESULT, State.OASIS, State.AREA_TRAVEL, State.MUTATION, State.DISCOVERY,
		State.ENCOUNTER, State.SECURED],
	State.PAUSED: [State.PLAYING, State.TRANSITION, State.SECURED],
	State.UPGRADE: [State.PLAYING, State.RESULT, State.MUTATION, State.SECURED],
	State.RESULT: [],
	State.TRANSITION: [State.PAUSED],
	State.OASIS: [State.PLAYING, State.UPGRADE, State.RESULT, State.MUTATION, State.SECURED],
	State.AREA_TRAVEL: [State.PLAYING, State.UPGRADE, State.RESULT, State.MUTATION, State.SECURED],
	State.MUTATION: [State.PLAYING, State.UPGRADE, State.RESULT, State.SECURED],
	State.DISCOVERY: [State.PLAYING, State.UPGRADE, State.MUTATION, State.RESULT, State.SECURED],
	State.ENCOUNTER: [State.PLAYING, State.UPGRADE, State.MUTATION, State.RESULT, State.SECURED],
	State.SECURED: [State.PAUSED, State.UPGRADE, State.MUTATION, State.RESULT],
}
const HISTORY_LIMIT := 64

var state: State = State.PLAYING
# Accepted states in order (capped) and rejected requests, for validation.
var history: Array[int] = [State.PLAYING]
var rejected: int = 0
# One-way victory flag (see SECURED PHASE).
var secured := false
# Same-frame acceptance after secure() (see accepts_same_frame_events).
var _secure_window_open := false

# The single entry-effect owner: func(state: int, previous: int).
var _on_entered: Callable


func _init(on_entered: Callable = Callable()) -> void:
	_on_entered = on_entered


func can_enter(next: State) -> bool:
	if next == State.PLAYING and secured:
		return false
	if next == State.SECURED and not secured:
		return false
	return (TRANSITIONS[state] as Array).has(next)


func secure() -> bool:
	# THE victory boundary of a secured finale (see SECURED PHASE). Returns
	# true only for the first call while the run is still live; PLAYING moves
	# to SECURED at once, a same-frame modal keeps its state and resumes there.
	if secured or state == State.RESULT or state == State.TRANSITION or state == State.PAUSED:
		return false
	secured = true
	_secure_window_open = true
	if state == State.PLAYING:
		request(State.SECURED)
	return true


func close_secure_window() -> void:
	# End of the finale frame (see accepts_same_frame_events).
	_secure_window_open = false


func resume_state() -> State:
	# Where a closed choice, a travel or the pause menu returns to.
	return State.SECURED if secured else State.PLAYING


func is_secured_phase() -> bool:
	return state == State.SECURED


func allows_world_interaction() -> bool:
	# Explicit world interactions (opening a reward chest) and their bounded
	# presentation: normal play and the secured finale phase only.
	return state == State.PLAYING or state == State.SECURED


func request(next: State) -> bool:
	# THE single transition boundary.
	if not can_enter(next):
		rejected += 1
		return false
	var previous := state
	state = next
	history.append(next)
	if history.size() > HISTORY_LIMIT:
		history.remove_at(0)
	if _on_entered.is_valid():
		_on_entered.call(next, previous)
	return true


func is_playing() -> bool:
	return state == State.PLAYING


func accepts_same_frame_events() -> bool:
	# Kills and hazard requests are accepted while PLAYING, and in the states a
	# PLAYING physics step can enter mid-frame (UPGRADE, OASIS, AREA_TRAVEL,
	# MUTATION, DISCOVERY, ENCOUNTER): a bullet that was already resolving in
	# that step still lands. RESULT, PAUSED and TRANSITION reject them.
	# After secure() only the SAME frame's genuine deaths still count (one
	# blast that killed the finale boss and its neighbours); the owner closes
	# that window at the end of the frame (close_secure_window), after which
	# every state, SECURED and a choice queued in the finale frame included,
	# rejects them (see SECURED PHASE).
	if secured:
		return _secure_window_open and (state == State.SECURED or state == State.UPGRADE or state == State.MUTATION)
	return state == State.PLAYING or state == State.UPGRADE or state == State.OASIS \
		or state == State.AREA_TRAVEL or state == State.MUTATION or state == State.DISCOVERY \
		or state == State.ENCOUNTER
