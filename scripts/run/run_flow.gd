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
#
# The numeric values are part of the debug/test contract (0 = PLAYING,
# 3 = RESULT, 8 = DISCOVERY ...). New states must be APPENDED.
#
# Allowed transitions:
#   PLAYING     -> PAUSED, UPGRADE, RESULT, OASIS, AREA_TRAVEL, MUTATION, DISCOVERY,
#                  ENCOUNTER
#   PAUSED      -> PLAYING, TRANSITION
#   UPGRADE     -> PLAYING, RESULT, MUTATION
#   RESULT      -> (none)                (Restart/Title reload the whole scene)
#   TRANSITION  -> PAUSED                (only if Godot rejects the scene change)
#   OASIS       -> PLAYING, UPGRADE, RESULT, MUTATION
#   AREA_TRAVEL -> PLAYING, UPGRADE, RESULT, MUTATION
#   MUTATION    -> PLAYING, UPGRADE, RESULT
#   DISCOVERY   -> PLAYING, UPGRADE, MUTATION, RESULT
#   ENCOUNTER   -> PLAYING, UPGRADE, MUTATION, RESULT
# Queued level-ups stay inside UPGRADE (no unpause between them). A rejected
# request changes nothing and returns false, which is how stale deferred calls
# and late signals are neutralized.
# ---------------------------------------------------------------------------

enum State { PLAYING, PAUSED, UPGRADE, RESULT, TRANSITION, OASIS, AREA_TRAVEL, MUTATION, DISCOVERY, ENCOUNTER }

const TRANSITIONS := {
	State.PLAYING: [State.PAUSED, State.UPGRADE, State.RESULT, State.OASIS, State.AREA_TRAVEL, State.MUTATION, State.DISCOVERY,
		State.ENCOUNTER],
	State.PAUSED: [State.PLAYING, State.TRANSITION],
	State.UPGRADE: [State.PLAYING, State.RESULT, State.MUTATION],
	State.RESULT: [],
	State.TRANSITION: [State.PAUSED],
	State.OASIS: [State.PLAYING, State.UPGRADE, State.RESULT, State.MUTATION],
	State.AREA_TRAVEL: [State.PLAYING, State.UPGRADE, State.RESULT, State.MUTATION],
	State.MUTATION: [State.PLAYING, State.UPGRADE, State.RESULT],
	State.DISCOVERY: [State.PLAYING, State.UPGRADE, State.MUTATION, State.RESULT],
	State.ENCOUNTER: [State.PLAYING, State.UPGRADE, State.MUTATION, State.RESULT],
}
const HISTORY_LIMIT := 64

var state: State = State.PLAYING
# Accepted states in order (capped) and rejected requests, for validation.
var history: Array[int] = [State.PLAYING]
var rejected: int = 0

# The single entry-effect owner: func(state: int, previous: int).
var _on_entered: Callable


func _init(on_entered: Callable = Callable()) -> void:
	_on_entered = on_entered


func can_enter(next: State) -> bool:
	return (TRANSITIONS[state] as Array).has(next)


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
	return state == State.PLAYING or state == State.UPGRADE or state == State.OASIS \
		or state == State.AREA_TRAVEL or state == State.MUTATION or state == State.DISCOVERY \
		or state == State.ENCOUNTER
