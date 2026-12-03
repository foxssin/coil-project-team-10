class_name EncounterModal
extends RunModal

# ---------------------------------------------------------------------------
# EncounterModal: the generic paused choice OWNED BY AN AUTHORED RunEncounter
# (RunFlow.State.ENCOUNTER). It lets content such as the Forgotten Shelter use
# the Arena's ordinary modal machinery without the Arena naming it:
#
#   1. the encounter creates its modal (a subclass of this) in _on_bound() and
#      returns it from RunEncounter.get_modal();
#   2. the Arena registers it like every other modal (flow, music duck,
#      `resolved` -> the single resume policy, `changed` -> HUD, result
#      cancellation) right after bind_context();
#   3. the encounter asks EncounterContext.request_modal(modal) to open it.
#      Only a registered modal can enter ENCOUNTER, and only from PLAYING; the
#      Arena remembers which one asked, so several encounters may own modals.
# Entry effects (disarm, hide other modals, deferred open with pause, cursor
# and duck, stale-opening protection) are the RunModal contract unchanged.
# Subclasses own their menu, frozen offer and reward, and call
# finish_choice() exactly once per completed (or left) choice.
# ---------------------------------------------------------------------------

signal resolved
signal changed


func _init() -> void:
	modal_state = RunFlow.State.ENCOUNTER


func finish_choice() -> void:
	# The choice is complete: refresh presentation, then let the Arena apply
	# its single resume policy (mutation, queued level-ups, else PLAYING).
	changed.emit()
	resolved.emit()
