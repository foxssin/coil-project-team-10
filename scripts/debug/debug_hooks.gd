extends RefCounted

# ---------------------------------------------------------------------------
# DebugHooks is a per-fixture command adapter, never a gameplay singleton.
# Arena creates it only after BOTH gates: debug engine + explicit fixture.
# Its WeakRef avoids the cycle Arena -> hooks -> Arena and makes stale UI
# commands harmless after Reset. Commands reuse production models/services;
# they never edit the shared resources loaded from .tres files.
#
# All mutable commands require PLAYING. The two Godmode switches may also be
# changed in a paused modal, but cannot resurrect a finished run. Return text
# is displayed in the overlay instead of printing errors for rejected inputs.
# ---------------------------------------------------------------------------

const EXPIRY_FLOOR := 0.05
const ENEMY_PATH := "res://data/enemies/"
var _owner: WeakRef
var no_new_damage := false
var no_fatal_expiry := false
var suppressed_contacts := 0
var guarded_expiries := 0
var commands := 0
var rejections := 0


func _init(owner_arena: Node3D) -> void:
	_owner = weakref(owner_arena)


func arena() -> Node3D:
	var node: Node3D = _owner.get_ref()
	if not OS.is_debug_build() or not is_instance_valid(node) or not node.is_inside_tree() or not bool(node.get("debug_fixture")):
		return null
	return node


func suppress_contact() -> bool:
	if arena() == null or not no_new_damage:
		return false
	suppressed_contacts += 1
	return true


func guard_clock(delta: float) -> void:
	# Prevent expiry BEFORE RunState.advance() can mark the run terminal.
	# The infection remains active at 50 ms; warnings/rescue/cures still work.
	var a := arena()
	if a == null or not no_fatal_expiry or not is_finite(delta) or delta <= 0.0:
		return
	var state: RunState = a.get("run_state")
	if state.is_infected() and state.infection_remaining <= delta + EXPIRY_FLOOR:
		state.infection_remaining = delta + EXPIRY_FLOOR
		guarded_expiries += 1


func guard_hit() -> void:
	# The same protection applies when a further bite subtracts five seconds.
	# An immune contact must not extend the clock. register_hit still records
	# the real accepted hit and grants its ordinary immunity afterward.
	var a := arena()
	if a == null or not no_fatal_expiry:
		return
	var state: RunState = a.get("run_state")
	if state.is_infected() and state.immunity_remaining <= 0.0 and state.infection_remaining <= state.rules.extra_hit_penalty_seconds + EXPIRY_FLOOR:
		state.infection_remaining = state.rules.extra_hit_penalty_seconds + EXPIRY_FLOOR
		guarded_expiries += 1


func reject(reason: String) -> String:
	rejections += 1
	return "Refused: " + reason


func execute(command: StringName, value: Variant = null) -> String:
	var a := arena()
	if a == null:
		return reject("fixture no longer exists")
	commands += 1
	var flow: int = a.get("flow_state")
	if command == &"no_damage" or command == &"no_expiry":
		if flow in [3, 4, 6]:
			return reject("reset the finished/travelling fixture first")
		if command == &"no_damage":
			no_new_damage = bool(value)
		else:
			no_fatal_expiry = bool(value)
		return "Godmode updated (debug fixture only)"
	if command == &"pause":
		if flow not in [0, 1]:
			return reject("close the current modal first")
		a.call("_toggle_pause")
		return "Pause toggled"
	if flow != 0:
		return reject("requires active play; close the modal or Reset")
	var state: RunState = a.get("run_state")
	var player: Node3D = a.get("player")
	if command in [&"xp", &"boss", &"cures", &"episode", &"remaining", &"blessing", &"insight"]:
		if not (value is int or value is float) or not is_finite(float(value)):
			return reject("finite numeric value required")
	match command:
		&"spawn":
			if not value is Dictionary:
				return reject("spawn options required")
			return _spawn(a, value)
		&"boss":
			var bosses: Node = a.get("bosses")
			var schedule: BossSchedule = bosses.get("schedule")
			# Optional events deliberately leave BossSchedule untouched. Consult
			# the shared event owner BEFORE changing the requested regular stage.
			if bool(bosses.call("is_event_active")) or schedule.event_active or schedule.finished:
				return reject("boss event active or Survival finale already completed")
			var stage := clampi(int(value), 1, 100)
			if stage <= schedule.stage:
				return reject("choose a stage above the last started stage")
			schedule.stage = stage - 1
			bosses.call("debug_force_event", a.get("elapsed_time"))
			bosses.call("advance", 0.0, a.get("elapsed_time"))
		&"defeat_boss":
			var boss: Node3D = a.get("bosses").get("current_boss")
			if not is_instance_valid(boss) or not boss.call("can_take_damage"):
				return reject("no vulnerable boss; wait for emergence")
			boss.call("take_hit", float(boss.get("health")) + 1.0)
		&"relocate_boss":
			var boss: Node3D = a.get("bosses").get("current_boss")
			if not is_instance_valid(boss) or not boss.call("can_take_damage"):
				return reject("no active vulnerable boss")
			boss.call("_set_state", 5) # Real BURROW -> HIDDEN -> relocation warning.
		&"xp", &"level":
			if command == &"level":
				state.grant_bonus_level()
			else:
				state.add_xp(clampi(int(value), 1, 100000))
			a.call("_check_level_up")
		&"upgrade":
			if not player.call("apply_upgrade", StringName(value)):
				return reject("upgrade capped, prerequisite missing, or wrong character")
			if StringName(value) == &"dune_sight":
				state.insight.set_rank(player.get("upgrades").get("stats").get("insight_rank"))
		&"insight":
			# Fixture-only rank editing, including lowering/resetting, uses the
			# same rank table/stat builder as real offers. Never edit .tres data.
			var rank := clampi(int(clampf(float(value), 0.0, float(InsightState.MAX_RANK))), 0, InsightState.MAX_RANK)
			var upgrades: UpgradeState = player.get("upgrades")
			if rank == 0:
				upgrades.ranks.erase(&"dune_sight")
			else:
				upgrades.ranks[&"dune_sight"] = rank
			upgrades.refresh_stats()
			state.insight.set_rank(upgrades.get_stats().insight_rank)
		&"insight_probes":
			var probes := a.get_node_or_null("InsightProbes")
			if probes == null:
				probes = load("res://scripts/debug/insight_probes.gd").new()
				probes.name = "InsightProbes"
				a.add_child(probes)
				probes.call("configure", state.insight, state.mutations)
			# Bring the same samples near the current player after a trip.
			(probes as Node3D).global_position = player.global_position + Vector3(0, 0, -6)
		&"insight_visit":
			if not a.call("debug_visit_discovery", StringName(value)):
				return reject("unlock its Insight stage and finish the active boss/trial first")
		# Package 10: the optional Thirsting Saint. Every command below goes
		# through production paths: the real site/offer/claim, the real
		# BossDirector event, the real kill/lost-actor pipelines. None of them
		# fakes a ledger entry, a reward or a status.
		&"saint_summon":
			# Visit the mirror (real offer, DISCOVERY flow), then submit Summon
			# through the Arena's own claim handler with the CURRENT token.
			if not a.call("debug_visit_discovery", &"thirsting_saint"):
				return reject("needs Insight 3 on the surface, an unclaimed mirror, and no boss/trial")
			var model: InsightDiscoveryModel = a.get("discovery_model")
			a.call("_on_discovery_chosen", model.token, InsightDiscoveryModel.ACCEPT)
			if not bool(a.get("bosses").call("is_optional_event_active")):
				# The real modal stays open (Leave works) and shows the reason.
				return reject("summon refused: " + String(a.call("_optional_summon_block_reason")))
		&"saint_attack":
			# Prefer one pattern at the NEXT legal attack (all gates still apply).
			var saint: Node3D = a.get("bosses").call("get_boss")
			if not bool(a.get("bosses").call("is_optional_event_active")) or not is_instance_valid(saint) \
					or not ("debug_next_pattern" in saint):
				return reject("no active Thirsting Saint")
			var pattern_id := StringName(value)
			if pattern_id not in [&"saint_lunge", &"saint_pools"]:
				return reject("unknown Saint pattern")
			saint.set("debug_next_pattern", pattern_id)
		&"saint_despawn":
			# Lost-actor test: remove the live Saint WITHOUT a death. The
			# director notices on the next PLAYING frame (LOST, no reward).
			var lost: Node3D = a.get("bosses").call("get_boss")
			if not bool(a.get("bosses").call("is_optional_event_active")) or not is_instance_valid(lost):
				return reject("no live Thirsting Saint")
			lost.get_parent().remove_child(lost)
			lost.queue_free()
		&"cures":
			state.cures = clampi(int(value), 0, state.rules.cure_capacity)
		&"drop":
			var source := StringName(value)
			if source not in [&"normal", &"boss", &"rescue"]:
				return reject("unknown cure source")
			if source == &"rescue" and (not state.is_infected() or a.call("_has_rescue_pickup") or a.call("_has_marked_carrier")):
				return reject("rescue requires infection and no existing rescue assignment")
			var pickup: Node3D = a.call("_spawn_cure", player.global_position + Vector3(3, 0, 0), source == &"rescue", source == &"boss", source)
			if pickup == null:
				return reject("global pickup cap reached")
			if source == &"rescue":
				a.set("rescue_pickup", pickup)
		&"infect":
			# Explicit simulation bypasses No new damage, not the live infection
			# rules. Immunity/cures still behave exactly as for a real bite.
			guard_hit()
			var result := state.register_hit()
			if result == RunState.HIT_FATAL:
				a.set("defeat_cause", &"hit")
				a.call("_finish_run", false)
			a.call("_update_rescue")
		&"heal":
			if not state.is_infected():
				return reject("player is healthy")
			state.collect_cure()
			a.call("_on_infection_cleared")
		&"episode":
			if state.is_infected():
				return reject("clear infection before changing its episode counter")
			state.infection_episode = clampi(int(value), 0, 10000)
			# Lowering the fixture counter must not make the next real episode
			# look already rescued. Existing ground rescue pickups still count
			# through the production _update_rescue() reuse check.
			state.rescue_episode = mini(state.rescue_episode, state.infection_episode)
		&"remaining":
			if not state.is_infected() or not is_finite(float(value)):
				return reject("finite time and active infection required")
			state.infection_remaining = clampf(float(value), EXPIRY_FLOOR, state.infection_duration)
		&"immunity":
			state.immunity_remaining = 0.0
		&"oasis":
			if not a.get("oases").call("debug_spawn_now"):
				return reject("oasis already present or unavailable in this area")
		&"oasis_reward":
			var oases: Node = a.get("oases")
			var site: Node3D = oases.get("site")
			if not is_instance_valid(site):
				return reject("spawn an oasis first")
			player.global_position = site.global_position + Vector3.UP * 0.05
			a.call("_advance_oasis_channel", 2.0)
		&"blessing":
			var definitions := OasisRewardRules.default_blessings()
			a.get("blessings").call("apply", definitions[clampi(int(value), 0, definitions.size() - 1)])
			a.call("_apply_blessing_modifiers")
		&"discover":
			a.call("debug_discover_portal_now")
			a.get("areas").call("advance", 0.0001)
		&"open":
			a.call("debug_open_portal_now")
		&"travel":
			if not a.call("debug_travel_now", true):
				return reject("portal blocked (boss, victory or unavailable destination)")
		&"fail_load":
			a.get("areas").set("debug_fail_next_load", true)
		&"spawns":
			var challenge: Node = a.get("cistern_challenge")
			if challenge != null and challenge.call("blocks_return"):
				return reject("ordinary spawning is owned by the active cistern trial")
			a.get("director").set("spawning_enabled", bool(value))
		&"challenge_wave":
			var challenge: Node = a.get("cistern_challenge")
			if challenge == null or not challenge.call("debug_defeat_wave"):
				return reject("wait for an active challenge wave")
		_:
			return reject("unknown command")
	if int(a.get("flow_state")) == 0:
		a.call("_update_hud")
	return "OK: " + String(command)


func _spawn(a: Node3D, options: Dictionary) -> String:
	# Only catalog filenames are accepted; arbitrary paths cannot be loaded.
	var file := String(options.get("file", ""))
	if not file.ends_with(".tres") or file.contains("/") or file.contains("\\"):
		return reject("choose an ordinary enemy resource")
	if not ResourceLoader.exists(ENEMY_PATH + file):
		return reject("enemy resource does not exist")
	var definition: Resource = load(ENEMY_PATH + file)
	if not definition is EnemyDefinition:
		return reject("resource is not an enemy")
	# Recheck at the command boundary: hiding a menu item is not validation.
	# Renamed/new bosses and the active legacy boss all require BossDirector.
	var boss: BossDefinition = a.get("bosses").get("boss_definition")
	if (definition as EnemyDefinition).is_boss_definition(boss.enemy if boss != null else null):
		return reject("boss enemies must use the boss-event controls")
	var count := clampi(int(options.get("count", 1)), 1, 12)
	var made := 0
	var point: Variant = options.get("point", null)
	if point is Vector3:
		if not point.is_finite() or not AreaBounds.contains(a.get("areas").call("get_bounds"), point, 1.5):
			return reject("cursor outside the active area's floor")
	for index in range(count):
		if a.get("director").call("spawn_definition", definition, {}, point) != null:
			made += 1
	return "Spawned %d / %d (live cap and placement rules apply)" % [made, count]


func snapshot() -> Dictionary:
	var a := arena()
	if a == null:
		return {}
	return {
		"area": a.call("get_area_id"), "flow": a.get("flow_state"),
		"time": a.get("elapsed_time"), "scale": Engine.time_scale,
		"level": a.get("run_state").get("level"), "xp": a.get("run_state").get("xp"),
		"infection": a.get("run_state").get("infection_remaining"),
		"episode": a.get("run_state").get("infection_episode"),
		"immunity": a.get("run_state").get("immunity_remaining"),
		"cures": a.get("run_state").get("cures"),
		"mutation": a.get("run_state").get("mutations").call("to_snapshot"),
		"insight": a.get("run_state").get("insight").call("to_snapshot"),
		"discoveries": a.get("discoveries").call("snapshot"),
		"discovery_offer": a.get("discovery_model").get("pending").duplicate(),
		"ranks": a.get("player").get("upgrades").get("ranks").duplicate(),
		"spawn": a.get("director").call("to_snapshot"),
		"boss": a.get("bosses").get("schedule").call("to_snapshot"),
		"boss_phase": a.get("bosses").get("phase"),
		# Package 10: the optional event's source (ledger id) and status.
		"optional_boss": a.get("bosses").call("get_optional_snapshot"),
		"optional_rewards": {"kills": a.get("optional_boss_kills"), "granted": a.get("optional_rewards_granted"),
			"rejected": a.get("optional_reward_rejections"), "summons": a.get("optional_summons_started"),
			"refused": a.get("optional_summons_refused"),
			"reserved_ledger_slots": a.get("run_state").get("insight").call("get_reserved_count")},
		"economy": a.call("get_economy_telemetry"), "travel": a.call("get_travel_snapshot"),
		"hazards": a.get("hazards").get_child_count(),
		"oasis": a.get("oases").get("model").get("state"),
		"blessing": a.get("blessings").get("remaining"),
		"suppressed_contacts": suppressed_contacts, "guarded_expiries": guarded_expiries,
		"commands": commands, "rejections": rejections,
		"challenge": a.get("cistern_challenge").call("snapshot") if a.get("cistern_challenge") != null else {},
		# Package 11: input device state and language (read-only).
		"input": GameInput.snapshot(), "locale": GameLocale.current_locale,
		"controller_pauses": a.get("controller_pauses"),
	}
