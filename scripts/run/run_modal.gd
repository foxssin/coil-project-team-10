class_name RunModal
extends Node

# ---------------------------------------------------------------------------
# RunModal: the small lifecycle contract of a controller that owns ONE paused
# choice state of the run flow (UPGRADE, OASIS, MUTATION, DISCOVERY).
#
# The Arena keeps the generic part of every modal entry in one place:
#   synchronous (inside the request): disarm the player, hide every OTHER
#       registered modal, then call enter_modal(previous) on the owner;
#   deferred (outside the physics callback that requested it): this base
#       class re-checks that the node is still in the tree AND that the flow
#       still is modal_state, pauses the tree, restores the normal arrow
#       cursor, ducks the music, and calls open_modal() exactly once.
# A same-frame result, a Restart/Title scene replacement or a newer state
# therefore makes the queued opening harmless.
#
# Subclasses override only what they own: open_modal() (cue and first
# presentation), hide_modal() and cancel_for_result() (hide and drop any
# frozen offer, so a late click after a result cannot claim it).
# This is a lifecycle contract, not a framework: there is no generic menu or
# reward logic here.
# ---------------------------------------------------------------------------

# The RunFlow.State this controller presents. Set by the subclass setup.
var modal_state: int = -1
var flow: RunFlow
# Injected presentation effect; this base has no autoload dependency.
var set_music_ducked: Callable
# Diagnostics: deferred openings that found the flow/tree already changed.
var stale_openings: int = 0
var openings: int = 0


func enter_modal(_previous: int) -> void:
	# Synchronous entry hook. Subclasses that need extra synchronous effects
	# call super.enter_modal(previous) after them.
	_open_deferred.call_deferred()


func is_modal_active() -> bool:
	return flow != null and int(flow.state) == modal_state


func open_modal() -> void:
	pass


func hide_modal() -> void:
	pass


func cancel_for_result() -> void:
	hide_modal()


func _open_deferred() -> void:
	if not is_inside_tree() or not is_modal_active():
		stale_openings += 1
		return
	openings += 1
	Input.set_custom_mouse_cursor(null)
	get_tree().paused = true
	# The -8 dB duck shared by every paused choice; PLAYING restores it, and a
	# directly following modal keeps it.
	if set_music_ducked.is_valid():
		set_music_ducked.call(true)
	open_modal()
