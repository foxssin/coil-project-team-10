class_name EncounterContext
extends RefCounted

# ---------------------------------------------------------------------------
# EncounterContext: the explicit, read-only set of run services an authored
# RunEncounter may use. The Arena builds ONE instance per run and hands it to
# every encounter under its Encounters node.
#
# It replaces the old untyped Arena.get()/call() access of the cistern trial.
# It holds SERVICE REFERENCES and narrow callables, never run state of its
# own and never the Arena itself, so an encounter cannot reach private Arena
# fields or the flow entry effects:
#   flow                 read the run flow (stale-callback guards)
#   run_state            bonus levels, terminal state, identity, Insight
#   player               position for reward placement and proximity
#   director             spawn suspension and real spawns
#   bosses               boss-event exclusivity and boss definitions
#   areas                current area, safe points, portal cooldown
#   hud                  objective banner and toasts
#   cures                guaranteed, source-tagged reward pickups
#   reward_chests        RewardChestController: reserve ONE collectible reward
#                        chest per verified completion (request_chest); the
#                        player opens it later with `interact`
#   blessings            READ-ONLY view of the run's one temporary blessing
#                        (card previews such as "Replaces ..."); grant through
#                        grant_blessing only
#   clock                func() -> float: the run's active clock
#   request_level_up     func(): open queued level-ups if the flow allows it
#   refresh_portal       func(): redraw the current portal after a block change
#   request_modal        func(modal: EncounterModal) -> bool: open the
#                        encounter's registered paused choice (from PLAYING)
#   grant_blessing       func(definition: BlessingDefinition) -> StringName:
#                        the existing BlessingState rules (one blessing,
#                        refresh/replace) and the player push; returns a
#                        BlessingState.RESULT_* code
#   interaction_blocker  func() -> String: the run's interaction block reason
#                        (boss events and other encounters), "" = allowed
#   reserved_points      func() -> Array: world points of active event spaces
#                        (portal, boss marker, oasis, Insight sites) that new
#                        placements keep clear of
#   interrupt_channels   func(): interrupt partial portal/oasis channels when
#                        a paused choice opens
#   seed_value           the run's area seed (0 = random), for seeded,
#                        reproducible encounter decisions
#   debug_enabled        true only for an authorized debug fixture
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
var reward_chests: RewardChestController
var blessings: BlessingState
var clock: Callable
var request_level_up: Callable
var refresh_portal: Callable
var request_modal: Callable
var grant_blessing: Callable
var interaction_blocker: Callable
var reserved_points: Callable
var interrupt_channels: Callable
var seed_value: int = 0
var debug_enabled := false


func elapsed() -> float:
	return float(clock.call()) if clock.is_valid() else 0.0


func current_area() -> StringName:
	return areas.get_current_id() if areas != null else &""


func interaction_block_reason() -> String:
	return String(interaction_blocker.call()) if interaction_blocker.is_valid() else ""


func get_reserved_points() -> Array:
	if not reserved_points.is_valid():
		return []
	var points: Variant = reserved_points.call()
	if points is Array:
		return points
	return []
