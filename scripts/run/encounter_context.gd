class_name EncounterContext
extends RefCounted

# ---------------------------------------------------------------------------
# EncounterContext: the explicit, read-only set of run services an authored
# RunEncounter may use. The Arena builds ONE instance per run and hands it to
# every encounter under its Encounters node.
#
# It replaces the old untyped Arena.get()/call() access of the cistern trial.
# It holds SERVICE REFERENCES and three narrow callables, never run state of
# its own and never the Arena itself, so an encounter cannot reach private
# Arena fields or the flow entry effects:
#   flow              read the run flow (stale-callback guards)
#   run_state         bonus levels, terminal state
#   player            position for reward placement
#   director          spawn suspension and real spawns
#   bosses            boss-event exclusivity and boss definitions
#   areas             current area, safe points, portal cooldown
#   hud               objective banner and toasts
#   cures             guaranteed, source-tagged reward pickups
#   clock             func() -> float: the run's active clock
#   request_level_up  func(): open queued level-ups if the flow allows it
#   refresh_portal    func(): redraw the current portal after a block change
#   debug_enabled     true only for an authorized debug fixture
# Adding a service here is a deliberate API change for every encounter.
# ---------------------------------------------------------------------------

var flow: RunFlow
var run_state: RunState
var player: Node3D
var director: SpawnDirector
var bosses: Node3D
var areas: AreaController
var hud: Control
var cures: CureController
var clock: Callable
var request_level_up: Callable
var refresh_portal: Callable
var debug_enabled := false


func elapsed() -> float:
	return float(clock.call()) if clock.is_valid() else 0.0


func current_area() -> StringName:
	return areas.get_current_id() if areas != null else &""
