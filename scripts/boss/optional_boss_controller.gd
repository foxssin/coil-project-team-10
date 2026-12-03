class_name OptionalBossController
extends Node

# ---------------------------------------------------------------------------
# OptionalBossController: the run-level policy of an OPTIONAL boss encounter
# started from an Insight site (today the Thirsting Saint from the Mirrored
# Oasis). The BossDirector still owns the event itself (phases, warning,
# spawn, pressure, music, exclusivity with scheduled bosses, and the one-time
# ledger commit); this controller owns what the RUN does around it:
#   - the run-level part of the summon permission (run over, Survival win
#     due, an encounter such as an unfinished trial); the director adds its
#     own event rules (optional_block_reason)
#   - starting the event after the discovery claim reserved its ledger slots
#   - recognising an optional kill in the Arena's kill pipeline BEFORE any
#     score/XP/drop effect (replays and stale callbacks are rejected)
#   - paying the reward exactly once: one bonus level (the normal upgrade
#     choice follows) and ONE guaranteed ground Cure tagged "insight"
#   - player-facing status toasts (presentation only, never a reward)
#
# INVARIANTS
#   The optional boss never counts as the scheduled boss (Arena.boss_kills,
#   the Survival requirement and BossSchedule are untouched). Lost actor,
#   failed spawn, Leave, a refused summon, Restart/Title and a result grant
#   nothing. A verified defeat grants once; a refused commit grants nothing.
#
# META PROGRESSION
#   reward_committed(boss_id) is emitted ONLY after commit_optional_reward()
#   succeeded, i.e. once per run for a genuine kill. A lost actor, aborted
#   summon, late status change, refused commit or replayed defeat never
#   emits it. The Arena forwards it to the run's progression record; the
#   scheduled boss is reported separately through the run result.
# ---------------------------------------------------------------------------

signal reward_committed(boss_id: StringName)

const BOSS_DIRECTOR := preload("res://scripts/boss/boss_director.gd")
# The reward cure is placed this close to where the boss fell.
const REWARD_DROP_RADIUS := 1.5

var flow: RunFlow
var run_state: RunState
var bosses: Node3D
var areas: AreaController
var cures: CureController
var hud: Control
# func() -> float: the run clock.
var clock: Callable
# func() -> String: the run-level summon blocker (source message or "").
var run_blocker: Callable

# Diagnostics (never part of boss_kills).
var kills: int = 0
var rewards_granted: int = 0
var reward_rejections: int = 0
var summons_started: int = 0
var summons_refused: int = 0


func setup(run_flow: RunFlow, state: RunState, boss_director: Node3D, area_controller: AreaController,
		cure_controller: CureController, run_hud: Control, run_clock: Callable, blocker: Callable) -> void:
	flow = run_flow
	run_state = state
	bosses = boss_director
	areas = area_controller
	cures = cure_controller
	hud = run_hud
	clock = run_clock
	run_blocker = blocker
	bosses.optional_status_changed.connect(_on_status_changed)


func summon_block_reason() -> String:
	# Complete source sentences, shown on their own card line.
	if run_state.expired:
		return LocText.mark("The run is over.")
	var reason: String = run_blocker.call() if run_blocker.is_valid() else ""
	if not reason.is_empty():
		return reason
	return bosses.optional_block_reason(float(clock.call()))


func begin(point: Vector3, activation_id: StringName) -> bool:
	# The discovery ledger now holds the activation + one reserved completion
	# slot. Permission was checked synchronously by the caller in the same
	# call; the release branch only keeps the books straight if the director
	# ever refuses.
	if bosses.begin_optional_event(float(clock.call()), point, activation_id, run_state.insight):
		summons_started += 1
		hud.show_toast(LocText.msg("Something rises to answer the mirror..."))
		return true
	run_state.insight.release_slot()
	hud.show_toast(LocText.msg("The reflection shattered."))
	return false


func record_refused_summon() -> void:
	summons_refused += 1


func is_optional_kill(enemy: Node) -> bool:
	return is_instance_valid(enemy) and bosses.is_optional_boss(enemy)


func rejects_defeat(enemy: Node) -> bool:
	# Optional callbacks are accepted only from the CURRENT, genuinely dead
	# boss. Checked before score/XP/drops, so a replay cannot count a second
	# kill or masquerade as the scheduled boss after a reset.
	if not is_optional_kill(enemy):
		return false
	return enemy != bosses.get_boss() or not enemy.is_dead


func on_defeated(enemy: Node3D, origin: Vector3, fallen_name: String) -> void:
	# The director answers true only for the CURRENT optional boss; the reward
	# then needs the one-time ledger commit.
	kills += 1
	if bosses.on_boss_defeated(enemy, float(clock.call())):
		_grant_reward(origin, fallen_name)
	else:
		reward_rejections += 1


func _grant_reward(origin: Vector3, fallen_name: String) -> void:
	if not bosses.commit_optional_reward():
		reward_rejections += 1
		hud.show_toast(LocText.msg("{boss} has fallen.", {"boss": LocText.msg(fallen_name)}))
		return
	rewards_granted += 1
	run_state.grant_bonus_level()
	var point := areas.find_safe_point_near(origin, REWARD_DROP_RADIUS)
	cures.spawn_cure(point, false, true, CureEconomyModel.SOURCE_INSIGHT)
	GameAudio.play_sfx(&"insight_claim")
	hud.show_toast(LocText.msg("{boss} has fallen! Bonus level + Cure.", {"boss": LocText.msg(fallen_name)}))
	reward_committed.emit(_optional_boss_id())


func _optional_boss_id() -> StringName:
	# Stable BossDefinition.id of the optional encounter (for example
	# &"thirsting_saint"), read from the director's sanitized copy.
	var definition: Variant = bosses.get(&"optional_boss")
	return (definition as BossDefinition).id if definition is BossDefinition else &""


func _on_status_changed(status: int) -> void:
	# Presentation only; the reward is never paid here.
	if flow.state == RunFlow.State.RESULT:
		return
	if status == BOSS_DIRECTOR.OptionalStatus.LOST:
		hud.show_toast(LocText.msg("The Saint's reflection fades away. No reward."))
	elif status == BOSS_DIRECTOR.OptionalStatus.ABORTED:
		hud.show_toast(LocText.msg("The mirror cracked - the Saint cannot answer this run."))


func snapshot() -> Dictionary:
	return {"kills": kills, "granted": rewards_granted, "rejected": reward_rejections,
		"summons": summons_started, "refused": summons_refused,
		"reserved_ledger_slots": run_state.insight.get_reserved_count()}
