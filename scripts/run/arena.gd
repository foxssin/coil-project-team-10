extends Node3D

# ---------------------------------------------------------------------------
# Arena: the composition root and run loop of ONE run.
#
# The Arena keeps only what every arena shares (see docs/ARCHITECTURE.md):
#   - wiring: it creates the per-run RunState and RunFlow, composes the
#     feature controllers with explicit typed dependencies, binds authored
#     encounters, and owns the shared actor containers and UI nodes
#   - the ONE run-flow state machine (RunFlow) and every flow ENTRY effect
#     (pause, cursor, music duck, disarming, modal exclusivity)
#   - the ONE active clock (elapsed_time) and the fixed per-frame and
#     per-physics-step ORDER in which controllers advance
#   - the generic kill pipeline (kill count, the kill's XP DROPPED as a
#     Mutation Shard, scheduled boss bookkeeping; a genuine scheduled boss
#     defeat reserves its reward chest)
#   - the Survival victory decision, the result (finalized exactly once),
#     pause, Restart/Title and controller-loss handling, run teardown
#   - combining blockers from the generic boss director and every encounter
# It names no area, map, trial, oasis gift, Insight site or optional boss.
#
# OWNERSHIP (who owns which per-run state; each controller is a child node
# under "Controllers", created in _compose_controllers(), freed with the scene)
#   CombatController        attacks, contact/hazard hit judging
#   CureController          ground cures, drops, rescue cure, heartbeat
#   MutationShardController collectible enemy-kill XP (Mutation Shards):
#                           drop at the death point, proximity pickup,
#                           bounded drain into RunState, area ownership,
#                           one-way-return and finale sweeps
#   LevelUpController      UPGRADE modal, frozen upgrade offer, upgrade rng
#   MutationController      MUTATION modal (RunState.mutations owns identity)
#   OasisController         OASIS modal, gift offer, blessings
#   OptionalBossController  optional boss summon permission and reward
#   DiscoveryController     DISCOVERY modal, Insight sites, interact input
#   TravelController        AREA_TRAVEL sequence, generation-guarded fade
#   TimedEventController    Timed Survival only (RunModePolicy.timed_events):
#                           the authored timeline (its event content lives
#                           in scripts/timed/), its HUD and
#                           the SECURED finale panel; composed just before
#                           the reward chests (it owns no input)
#   RewardChestController   collectible reward chests (reservation, bounded
#                           placement, explicit interact opening); composed
#                           LAST so it gets the interact press first
#   RunEncounter nodes      authored map/area encounters (Encounters node); an
#                           encounter may own ONE EncounterModal (flow state
#                           ENCOUNTER), registered here like every modal
# Shared nodes authored in the arena scene keep their own contracts:
#   SpawnDirector, HazardField, BossDirector, OasisField, AreaController.
#
# MODULE INTERFACES
#   Controllers receive the RunFlow model (read state, request transitions)
#   and the concrete services they use. They report back with signals:
#     resolved            a modal/travel finished -> _resume_after_modal()
#     changed             presentation changed -> refresh_hud()
#     infection_cleared   -> notify_infection_cleared()
#     hit_accepted        -> _on_hit_accepted() (channels, fatal result)
#   Cross-cutting questions are injected as Callables (clock, blockers,
#   victory check), so no controller holds a reference to the Arena.
#
# INITIALIZATION ORDER (_ready)
#   1. debug hooks (only debug engine + explicit fixture), RunFlow, RunState
#   2. controllers (combat, cures, shards, level-ups, mutation, optional boss,
#      discovery, oasis, travel, [timed], reward chests); their signals are
#      connected ONCE here
#   3. pause menu, cursor, spawn markers
#   4. AreaController (home area loaded synchronously), SpawnDirector,
#      HazardField, BossDirector
#   5. area context, encounters (bound to one EncounterContext)
#   6. HUD, audio hand-over, GameInput subscriptions and held-input guard
#
# PER-FRAME ORDER (_process, PLAYING only; any other state freezes the clock,
# infection, immunity, cures, blessing, directors, hazards, oasis and travel)
#   pending mutation -> clock -> Survival win (BEFORE the infection clock) ->
#   infection expiry -> cure lifetimes/economy -> blessing -> rescue ->
#   scheduled boss (unless an encounter holds it) -> Timed timeline (Survival
#   only) -> encounters -> spawn director -> hazards -> oasis field -> travel
#   -> heartbeat -> HUD -> discovery hints -> reward chests -> Mutation
#   Shards (LAST: a collection that queues a level-up opens the modal after
#   every other system of this frame ran, exactly like a kill did)
# The SECURED finale phase runs advance_secured() instead (see SECURED FINALE).
# PHYSICS ORDER (_physics_process, PLAYING only; re-checked after each step)
#   cure pickups -> oasis channel -> contact poll -> portal channel ->
#   weapon effects (bounded Bleeding Edge spread queue)
# so a cure or a completed drink reached in the same step is applied before a
# bite is judged, and an accepted hit resets the portal channel before a
# travel could commit. The end of Sand Step protection replays the first
# three steps with zero added time.
#
# RUN MODE POLICY (scripts/run/run_mode_policy.gd)
# _ready() builds one RunModePolicy from RunSession.selected_mode and hands
# its plain flags to the owners, once, before the first frame:
#   UpgradeState.set_excluded_stats   mode-excluded cards (Survival: Insight)
#   OasisController.set_events_enabled / DiscoveryController.events_enabled
#   AreaController.set_travel_enabled no portal, so no other area at all
#   SpawnDirector.set_pacing_scale    the director pacing clock (Survival 2x)
#   BossDirector.apply_mode_policy    Survival: one finale slot at the timer
#                                     (finale lead 0), no optional summon
#   _bind_encounters                  authored encounters are never bound
#   interaction/summon blockers       "Not available in this mode."
#   timed_events                      the TimedEventController (Survival)
#   secured_finale                    the finale kill enters RunFlow SECURED
# No other script compares mode ids. Endless keeps every event and composes
# no TimedEventController.
#
# SURVIVAL VICTORY
# Victory needs BOTH elapsed_time >= survival_duration AND the scheduled
# Survival boss defeated (BossSchedule.survival_requirement_met). Timed
# Survival's finale warning starts exactly at survival_duration, so 300 s
# alone never wins; the clock keeps running (OVERTIME) until the genuine kill.
# _check_survival_victory() is the single decision; it runs at the start of
# every PLAYING frame (before the infection clock), right after a boss or
# optional-boss kill (before a level-up from that XP could open), before a
# pending mutation choice, and before an Insight interaction.
#
# SECURED FINALE (RunModePolicy.secured_finale; Timed Survival)
# The decision does not open the result: _secure_victory() runs ONCE, inside
# the kill call, before any modal callback:
#   1. RunFlow.secure(): PLAYING -> SECURED (a same-frame modal resumes there;
#      PLAYING can never be entered again). Genuine deaths of the SAME frame
#      (one blast) still count; the window closes at the end of the frame
#      (_freeze_after_secure -> RunFlow.close_secure_window)
#   2. at the end of that frame the progress result is committed (victory,
#      real requirement, every accepted kill) exactly once, so a
#      Restart/Title in the reward phase cannot lose the win
#   3. every hostile path stops: timeline closed, boss director shut down,
#      spawning off, hazards cleared and refused, bullets and pending bleed
#      spreads removed, every live enemy frozen (PROCESS_MODE_DISABLED also
#      removes its bodies and contact areas from physics) and then retired a
#      few per frame WITHOUT death (no kill, XP, drop or achievement)
#   4. the finale's earned guaranteed Cure goes into ONE reward chest
#      (request_chest, key "timed_finale:<id>"); no extra level or slot
#   5. MUTATION SHARDS: every remaining run-owned shard (the boss's own kill
#      reward and same-frame kills included) starts a bounded sweep into the
#      player (MutationShardController.begin_finale_sweep)
# SECURED frames (advance_secured) run only: queued level-up/identity choices,
# the shard sweep and its bounded drain, chest placement/opening, enemy
# retirement, the HUD and the finish hold.
# OUTCOME BOUNDARY: once secured, finish_run() refuses every defeat request
# and _on_hit_accepted() ignores stale hits before any side effect, in every
# state (SECURED, PAUSED, a choice queued in the finale frame); a defeat
# accepted BEFORE the finale kill still ends the run as before.
# The run ends (finish_run(true), the one RESULT) when the chest was opened,
# every shard was collected and paid, and every resulting choice resolved
# (after SECURED_SETTLE_SECONDS), or when the player holds the dash action
# for the labelled finish/skip route. The skip shortens only the VISUAL
# shard sweep: the owed XP is still paid (bounded per frame), its queued
# choices still open, and the run finishes on its own once that settled (no
# second hold). No chest reward is re-paid and no progress fact re-committed.
#
# CONTROLLER DISCONNECT AND HELD INPUT
# GameInput owns the device state machine. A lost ACTIVE controller pauses a
# PLAYING run at once; behind any modal/travel the request is remembered and
# applied the moment the flow returns to PLAYING (same call, no unpaused
# frame). RESULT/TRANSITION ignore it. Every return to PLAYING suppresses
# held gameplay actions until they are released once.
#
# TEARDOWN
# Restart/Title replace the scene; every controller, model, tween, menu and
# encounter is freed with it. _exit_tree() restores the cursor, stops rumble,
# cancels the travel fade and disconnects the GameInput subscriptions.
#
# META PROGRESSION (GameProgress owns the policy; the Arena reports facts)
#   _enter_tree   run-start gate, BEFORE the Player reads the session: a
#                 locked character or starting map is replaced by the first
#                 available one; only an explicit debug fixture may keep it
#                 (that run is tainted)
#   _ready        begin_run() freezes character id, mode, starting map id and
#                 eligibility (a debug fixture run is tainted and commits
#                 nothing). One ProgressRun per Arena.
#   milestones    encounters' milestone_committed and the optional boss
#                 controller's reward_committed are forwarded unchanged; the
#                 Arena names no milestone content
#   kill tally    every ACCEPTED kill reports its EnemyDefinition.id to the
#                 run's ProgressRun (record_kill); which ids feed which metric
#                 is ProgressMetrics policy, never an Arena branch
#   RESULT entry  the frozen result is committed exactly once
#   _exit_tree    Restart/Title/Reset keep runtime facts but add no completion statistics
# ---------------------------------------------------------------------------

signal debug_navigation_requested(restart: bool)

# The crosshair texture is 32 by 32 pixels; its center is the hotspot.
const CROSSHAIR := preload("res://assets/ui/crosshair.svg")
const TITLE_SCENE := "res://scenes/ui/menus/title_screen.tscn"
const DEBUG_HOOKS_SCRIPT := "res://scripts/debug/debug_hooks.gd"
# GAME OVER MUSIC HANDOVER: on defeat the combat loop fades out under the
# short "defeat" stinger and the game-over loop fades in as it rings out.
# Victory keeps only its stinger. See GameAudio.play_music_after().
const DEFEAT_MUSIC_CUE := &"game_over"
const DEFEAT_MUSIC_DELAY := 1.35
const DEFEAT_MUSIC_FADE_IN := 1.6
# SECURED FINALE: enemies retired per secured frame, and the pause between the
# last resolved reward and the automatic victory result.
const SECURED_RETIRE_PER_FRAME := 16
const SECURED_SETTLE_SECONDS := 1.5
const FINALE_CHEST_SOURCE := &"timed_finale"

# Survival requires at least this many active gameplay seconds AND the finale
# boss defeated. The menu advertises five minutes, so keep 300 for builds.
@export var survival_duration: float = 300.0
# The home area's fallback map (spawn stages, music). Other areas use their
# AreaDefinition.map, registered with the AreaController.
@export var map: MapDefinition = preload("res://data/maps/desert_dunes.tres")
# Infection, cure and XP tuning; a sanitized copy goes into this run's
# RunState. The shared file is never modified.
@export var run_rules: RunRules = preload("res://data/run/standard_run_rules.tres")
# Seeds: 0 randomizes every run; validation and the debug fixture set fixed
# values to reproduce exact offers, drops, arrivals, bosses, oases and areas.
@export var upgrade_seed: int = 0
@export var loot_seed: int = 0
@export var spawn_seed: int = 0
@export var boss_seed: int = 0
@export var oasis_seed: int = 0
@export var area_seed: int = 0
# Cure-economy and oasis-reward tuning (read-only; models use copies).
@export var cure_economy_rules: CureEconomyRules = preload("res://data/run/standard_cure_economy_rules.tres")
@export var oasis_reward_rules: OasisRewardRules = preload("res://data/run/standard_oasis_reward_rules.tres")
# Prints ONE compact economy summary when the run ends (balancing only).
@export var log_economy_summary: bool = false
# Seconds of EACH half of the area-travel fade. Validation may set 0.0.
@export var travel_fade_seconds: float = 0.35
# Debug fixture: only an explicit fixture in a debug engine allocates hooks.
@export var debug_fixture: bool = false
# Debug fixture only: leave the authored encounters unbound and freed.
@export var debug_skip_encounters: bool = false
# The authored Timed Survival timeline (read-only; the controller sanitizes a
# copy). Validation may assign an instance with other times.
@export var timed_schedule: TimedEventSchedule = preload("res://data/run/standard_timed_events.tres")

@onready var player: CharacterBody3D = $Player
@onready var camera: Camera3D = $Player/Camera3D
@onready var spawn_points: Node3D = $SpawnPoints
@onready var enemies: Node3D = $Enemies
@onready var bullets: Node3D = $Bullets
@onready var pickups: Node3D = $Pickups
@onready var effects: Node3D = $Effects
@onready var director: SpawnDirector = $SpawnDirector
@onready var hazards: Node3D = $Hazards
@onready var bosses: Node3D = $BossDirector
@onready var oases: Node3D = $Oases
@onready var areas: AreaController = $Areas
@onready var encounter_root: Node = get_node_or_null(^"Encounters")
@onready var game_ui: CanvasLayer = $GameUI
@onready var hud: Control = $GameUI/RunHUD
@onready var game_over: Control = $GameUI/GameOver
@onready var upgrade_menu: Control = $GameUI/UpgradeMenu
@onready var oasis_menu: Control = $GameUI/OasisRewardMenu
@onready var pause_menu: Control = $GameUI/PauseMenu

var flow: RunFlow
# Read-only numeric view of the flow (debug/test contract: 0 = PLAYING).
var flow_state: int:
	get:
		return int(flow.state) if flow != null else int(RunFlow.State.PLAYING)
var run_state: RunState

var combat: CombatController
var cures: CureController
# Collectible enemy-kill XP (see MutationShardController).
var shards: MutationShardController
var level_ups: LevelUpController
var mutation: MutationController
var oasis: OasisController
var optional_boss: OptionalBossController
var discovery: DiscoveryController
var travel: TravelController
var reward_chests: RewardChestController
# Timed Survival only (null in Endless).
var timed_events: TimedEventController
var encounters: Array[RunEncounter] = []
var encounter_context: EncounterContext
var debug_hooks: RefCounted
# This run's meta-progression record (see META PROGRESSION).
var progress_run: ProgressRun

# What this run's MODE switches on or off (see RUN MODE POLICY). Rebuilt from
# RunSession.selected_mode by every new Arena (start and Restart).
var mode_policy: RunModePolicy = RunModePolicy.new()

# Run statistics. A reloaded Arena begins with zero time, zero kills, level 1.
var is_survival := false
var elapsed_time: float = 0.0
var kill_count: int = 0
# Scheduled-boss kills only (optional bosses are counted by their owner).
var boss_kills: int = 0
# Endless time-based difficulty level from the director (HUD only).
var difficulty_level: int = 1
# Why the run was lost: &"infection" or &"hit". Empty for victories.
var defeat_cause: StringName = &""
var controller_pauses: int = 0
# Result screens actually shown (exactly one per finished run).
var results_shown: int = 0

var _result_victory := false
# SECURED FINALE state (see the header).
var victory_secured := false
var finale_chest_id: int = 0
var secured_time: float = 0.0
var secured_retired: int = 0
var _secured_settle: float = -1.0
# The explicit finish hold completed while shard XP or its choices were still
# owed: the run finishes on its own once they settled (no second hold).
var secured_finish_requested := false
# Defeat/hit requests refused after the secured victory (diagnostics).
var stale_outcomes_refused: int = 0
var _progress_committed := false
var _controller_pause_pending := false
var _controller_pause_requested := false
# Modal owners in registration order; entering one hides every other one.
var _modals: Array[RunModal] = []
# Registered encounter modals and the one that requested ENCOUNTER last.
var _encounter_modals: Array[EncounterModal] = []
var _active_encounter_modal: EncounterModal
# Run-start gate (see META PROGRESSION): evaluated once per Arena.
var _start_gate_done := false
var _start_bypass := false


func _enter_tree() -> void:
	# Children are not ready yet, so the Player still reads the gated choice.
	if _start_gate_done:
		return
	_start_gate_done = true
	var start: Dictionary = GameProgress.resolve_run_start(RunSession.selected_character,
		map.id if map != null else &"", debug_fixture and OS.is_debug_build())
	RunSession.selected_character = int(start.character_index)
	_start_bypass = bool(start.bypass)
	var fallback: Variant = start.get("fallback_map", null)
	if not bool(start.map_available) and fallback is MapDefinition:
		map = fallback


func _ready() -> void:
	if debug_fixture and OS.is_debug_build():
		debug_hooks = load(DEBUG_HOOKS_SCRIPT).new(self)
	flow = RunFlow.new(_on_flow_entered)
	# Player._ready() already applied the persistent character choice. Run
	# statistics, ranks and models are local and reset by a scene reload.
	run_state = RunState.new(run_rules)
	is_survival = RunSession.selected_mode == RunSession.Mode.SURVIVAL
	mode_policy = RunModePolicy.for_mode(RunSession.selected_mode)
	_begin_progress_run()
	player.upgrades.allow_disabled_upgrades = debug_hooks != null
	# Mode-excluded cards (Timed Survival: Insight) BEFORE any offer exists.
	player.upgrades.set_excluded_stats(mode_policy.excluded_upgrade_stats)
	player.upgrades.bind_mutations(run_state.mutations)
	_compose_controllers()
	oasis.set_events_enabled(mode_policy.optional_events)
	discovery.events_enabled = mode_policy.optional_events
	pause_menu.toggle_requested.connect(toggle_pause)
	pause_menu.restart_requested.connect(leave_paused_run.bind(true))
	pause_menu.title_requested.connect(leave_paused_run.bind(false))
	player.contact_protection_ended.connect(_on_contact_protection_ended)
	Input.set_custom_mouse_cursor(CROSSHAIR, Input.CURSOR_ARROW, Vector2(16, 16))
	spawn_points.update_positions(camera, player.global_position.y)

	# The home area is loaded synchronously, so its floor exists before the
	# first physics step. It uses this arena's `map` export as fallback.
	areas.configure(player, map, area_seed)
	areas.set_travel_enabled(mode_policy.optional_events)
	# The director announces every enemy before it enters the tree.
	director.enemy_spawned.connect(_on_enemy_spawned)
	director.configure(player, camera, spawn_points, enemies, areas.get_map(), spawn_seed,
		run_state.rules.rescue_health_multiplier)
	director.set_pacing_scale(mode_policy.director_pacing_scale)
	hazards.ground_reference = player
	# The boss director hands the music back to the CURRENT area's cue after
	# a boss dies.
	var map_cue: StringName = areas.get_music_cue()
	bosses.configure(player, camera, director, hazards, map_cue, is_survival,
		maxf(0.1, survival_duration), boss_seed)
	bosses.apply_mode_policy(mode_policy.scheduled_boss_events, mode_policy.optional_events,
		mode_policy.finale_lead_seconds)
	_apply_area_context(false)
	_bind_encounters()
	refresh_hud()

	# GameAudio survives this scene. Cut stingers or enemy sounds left over
	# from a previous run, then start the starting area's music from bar one.
	GameAudio.stop_gameplay_sfx()
	if map_cue != &"":
		GameAudio.play_music(map_cue)
	else:
		GameAudio.stop_music(0.6)
	GameInput.active_controller_lost.connect(_on_active_controller_lost)
	GameInput.aim_source_changed.connect(_on_aim_source_changed)
	# The button that started the run must be released before it can act as
	# Attack/Interact in this new arena.
	GameInput.suppress_held_gameplay_actions()
	_apply_gameplay_cursor()


func _compose_controllers() -> void:
	var root := Node.new()
	root.name = "Controllers"
	add_child(root)
	combat = CombatController.new()
	combat.name = "Combat"
	root.add_child(combat)
	combat.setup(flow, run_state, player, enemies, bullets, effects, hazards, hud)
	combat.hit_accepted.connect(_on_hit_accepted)

	cures = CureController.new()
	cures.name = "Cures"
	root.add_child(cures)
	cures.setup(flow, run_state, player, pickups, director, areas, hud, cure_economy_rules, loot_seed)
	cures.infection_cleared.connect(notify_infection_cleared)
	cures.changed.connect(refresh_hud)

	# MUTATION SHARDS: enemy-kill XP is dropped by the kill pipeline and paid
	# only on collection (scripts/shards/mutation_shard_controller.gd).
	shards = MutationShardController.new()
	shards.name = "Shards"
	root.add_child(shards)
	shards.setup(flow, run_state, player, camera, areas, check_level_up)
	shards.changed.connect(refresh_hud)

	level_ups = LevelUpController.new()
	level_ups.name = "LevelUps"
	root.add_child(level_ups)
	level_ups.setup(flow, player, run_state, upgrade_menu, upgrade_seed)
	level_ups.resolved.connect(_resume_after_modal)
	level_ups.changed.connect(refresh_hud)

	# Menu creation order defines GameUI order: MutationMenu, then the
	# discovery card (later = receives Escape first, as before).
	mutation = MutationController.new()
	mutation.name = "Mutation"
	root.add_child(mutation)
	mutation.setup(flow, player, run_state, game_ui)
	mutation.resolved.connect(_resume_after_modal)
	mutation.changed.connect(refresh_hud)

	optional_boss = OptionalBossController.new()
	optional_boss.name = "OptionalBoss"
	root.add_child(optional_boss)
	optional_boss.setup(flow, run_state, bosses, areas, cures, hud, get_elapsed_time, _summon_block_reason)
	optional_boss.reward_committed.connect(_on_optional_boss_reward)

	discovery = DiscoveryController.new()
	discovery.name = "Discovery"
	root.add_child(discovery)
	discovery.setup(flow, run_state, player, areas, hud, optional_boss, game_ui, area_seed,
		interaction_block_reason, _check_survival_victory)
	discovery.resolved.connect(_resume_after_modal)
	discovery.changed.connect(refresh_hud)
	level_ups.upgrade_applied.connect(discovery.on_upgrade_applied)

	oasis = OasisController.new()
	oasis.name = "Oasis"
	root.add_child(oasis)
	oasis.setup(flow, run_state, player, oases, oasis_menu, hud, oasis_reward_rules, oasis_seed)
	oasis.infection_cleared.connect(notify_infection_cleared)
	oasis.resolved.connect(_resume_after_modal)
	oasis.changed.connect(refresh_hud)

	travel = TravelController.new()
	travel.name = "Travel"
	root.add_child(travel)
	travel.setup(flow, areas, player, camera, spawn_points, director, combat, run_state, hud,
		travel_fade_seconds, travel_block_reason, sealed_portal_caption)
	travel.arrived.connect(_on_area_arrived)
	travel.entered.connect(_on_area_entered)
	travel.resolved.connect(_resume_after_modal)
	travel.changed.connect(_on_presentation_changed)

	# Examining a site interrupts partial channels (portal first, then oasis),
	# so closing the card never activates either under the player.
	discovery.add_channel_interrupt(travel.interrupt_channel)
	discovery.add_channel_interrupt(oasis.interrupt_channel)

	# Reward chests are composed LAST: of all interact owners this one gets
	# the press first and consumes it only when it opened a chest (see
	# scripts/rewards/reward_chest_controller.gd INTERACTION).
	reward_chests = RewardChestController.new()
	reward_chests.name = "RewardChests"
	root.add_child(reward_chests)
	reward_chests.setup(flow, run_state, player, areas, cures, hud, check_level_up, _reserved_points)
	reward_chests.changed.connect(refresh_hud)
	optional_boss.reward_chests = reward_chests
	if mode_policy.timed_events:
		# Timed Survival's authored timeline, placed BEFORE the chests so the
		# chest controller stays the last child (first interact receiver).
		timed_events = TimedEventController.new()
		timed_events.name = "TimedEvents"
		root.add_child(timed_events)
		root.move_child(timed_events, reward_chests.get_index())
		timed_events.setup(flow, run_state, player, camera, director, bosses, enemies, hud, reward_chests,
			timed_schedule, maxf(0.1, survival_duration), spawn_seed)
	_modals = [level_ups, oasis, mutation, discovery]
	for modal in _modals:
		modal.set_music_ducked = GameAudio.set_music_ducked

	if debug_hooks != null:
		combat.debug_guard = debug_hooks
		discovery.debug_enabled = true
		travel.debug_enabled = true


func _bind_encounters() -> void:
	# Authored encounters (children of the Encounters node) share ONE context.
	# The base arena works without any (alternative arenas and tests).
	encounter_context = EncounterContext.new()
	encounter_context.flow = flow
	encounter_context.run_state = run_state
	encounter_context.player = player
	encounter_context.director = director
	encounter_context.bosses = bosses
	encounter_context.areas = areas
	encounter_context.hud = hud
	encounter_context.cures = cures
	encounter_context.reward_chests = reward_chests
	encounter_context.clock = get_elapsed_time
	encounter_context.request_level_up = check_level_up
	encounter_context.refresh_portal = travel.refresh_portal_visual
	encounter_context.blessings = oasis.blessings
	encounter_context.request_modal = _request_encounter_modal
	encounter_context.grant_blessing = oasis.grant_blessing
	encounter_context.interaction_blocker = interaction_block_reason
	encounter_context.reserved_points = _reserved_points
	encounter_context.interrupt_channels = _interrupt_channels
	encounter_context.seed_value = area_seed
	encounter_context.debug_enabled = debug_hooks != null
	if encounter_root == null:
		return
	# A mode without optional events (Timed Survival) never binds authored
	# encounters: they are freed before their first frame, exactly like the
	# debug skip, so no trial, site, marker, prompt or reward can exist.
	var skip_all := not mode_policy.optional_events or (debug_hooks != null and debug_skip_encounters)
	for child in encounter_root.get_children():
		var encounter := child as RunEncounter
		if encounter == null:
			continue
		if skip_all:
			encounter_root.remove_child(encounter)
			encounter.queue_free()
			continue
		encounters.append(encounter)
		encounter.milestone_committed.connect(_on_encounter_milestone)
		encounter.bind_context(encounter_context)
		_register_encounter_modal(encounter.get_modal())


func _register_encounter_modal(modal: EncounterModal) -> void:
	# An encounter's paused choice joins the ordinary modal machinery: the
	# same entry effects, music duck, single resume policy and result
	# cancellation as every controller-owned modal.
	if modal == null or _modals.has(modal):
		return
	modal.flow = flow
	modal.set_music_ducked = GameAudio.set_music_ducked
	modal.resolved.connect(_resume_after_modal)
	modal.changed.connect(refresh_hud)
	_modals.append(modal)
	_encounter_modals.append(modal)


func _request_encounter_modal(modal: EncounterModal) -> bool:
	# EncounterContext.request_modal: only a registered modal, only from a
	# state that may enter ENCOUNTER (PLAYING). A refused request changes
	# nothing.
	if modal == null or not _encounter_modals.has(modal) or not flow.can_enter(RunFlow.State.ENCOUNTER):
		return false
	_active_encounter_modal = modal
	return flow.request(RunFlow.State.ENCOUNTER)


# ------------------------------------------------------------ run flow --

func can_enter_flow(next: RunFlow.State) -> bool:
	return flow.can_enter(next)


func _on_flow_entered(state: int, previous: int) -> void:
	_enter_flow(state, previous)
	# A controller lost behind a modal pauses the run the moment play would
	# resume without it (see CONTROLLER DISCONNECT AND HELD INPUT).
	if (state == RunFlow.State.PLAYING or state == RunFlow.State.SECURED) and int(flow.state) == state \
			and _controller_pause_pending:
		_controller_pause_pending = false
		if GameInput.is_controller_lost():
			_controller_pause_requested = true
			if flow.request(RunFlow.State.PAUSED):
				controller_pauses += 1


func _enter_flow(state: int, previous: int) -> void:
	# Entry effects per state, identical no matter which path led there. Keep
	# them idempotent: PAUSED can be entered from PLAYING or TRANSITION.
	# No rumble may continue under any menu or result.
	if state != RunFlow.State.PLAYING:
		GameInput.stop_rumble()
	match state:
		RunFlow.State.PLAYING:
			pause_menu.hide_menu()
			_hide_modals(null)
			player.combat_enabled = true
			Input.set_custom_mouse_cursor(CROSSHAIR, Input.CURSOR_ARROW, Vector2(16, 16))
			GameAudio.set_music_ducked(false)
			get_tree().paused = false
			# Whatever closed the menu must be released first.
			GameInput.suppress_held_gameplay_actions()
		RunFlow.State.SECURED:
			# The secured finale (see SECURED FINALE): the tree runs so the
			# player can walk and open the chest, but the player is disarmed
			# for good and nothing gated on PLAYING runs.
			pause_menu.hide_menu()
			_hide_modals(null)
			player.combat_enabled = false
			Input.set_custom_mouse_cursor(CROSSHAIR, Input.CURSOR_ARROW, Vector2(16, 16))
			GameAudio.set_music_ducked(false)
			get_tree().paused = false
			GameInput.suppress_held_gameplay_actions()
		RunFlow.State.PAUSED:
			player.combat_enabled = false
			Input.set_custom_mouse_cursor(null)
			get_tree().paused = true
			if previous == RunFlow.State.PLAYING or previous == RunFlow.State.SECURED:
				GameAudio.stop_gameplay_sfx()
				GameAudio.set_music_ducked(true)
			pause_menu.present(_controller_pause_requested)
			_controller_pause_requested = false
		RunFlow.State.TRANSITION:
			# Lock every pause-menu action while Godot replaces the scene.
			pause_menu.set_busy(true)
		RunFlow.State.AREA_TRAVEL:
			player.combat_enabled = false
			travel.on_travel_entered()
		RunFlow.State.RESULT:
			_enter_result()
		_:
			# A paused choice (UPGRADE, OASIS, MUTATION, DISCOVERY): disarm now,
			# hide every other choice, let the owner open it deferred.
			player.combat_enabled = false
			var owner_modal := _modal_for(state)
			_hide_modals(owner_modal)
			if owner_modal != null:
				owner_modal.enter_modal(previous)
	# Every state shows the cursor except PLAYING with stick aim.
	_apply_gameplay_cursor()


func _modal_for(state: int) -> RunModal:
	# Several encounters may own modals of the shared ENCOUNTER state; the
	# one that requested it is its owner.
	if state == RunFlow.State.ENCOUNTER:
		return _active_encounter_modal
	for modal in _modals:
		if modal.modal_state == state:
			return modal
	return null


func _hide_modals(except: RunModal) -> void:
	for modal in _modals:
		if modal != except:
			modal.hide_modal()


func _enter_result() -> void:
	# Permanently disarm this run's player (a pending pump or volley freezes),
	# cancel every frozen offer, hide live-run widgets and stop the event
	# owners at once (idempotent; repeated in _show_result). A pending travel
	# fade and commit are dropped. The result screen opens deferred, outside
	# the physics callback; only the first accepted outcome reaches this.
	# The frozen run facts are committed first, before any owner shuts down.
	_commit_progress_result()
	player.combat_enabled = false
	for modal in _modals:
		modal.cancel_for_result()
	# No shard is collected or paid after the outcome (a lost run leaves its
	# ground XP uncollected).
	shards.cancel_for_result()
	reward_chests.cancel_for_result()
	if timed_events != null:
		timed_events.cancel_for_result()
	hud.update_locator(false, Vector2.ZERO)
	hud.hide_event_widgets()
	for encounter in encounters:
		encounter.on_run_result()
	bosses.shutdown()
	travel.cancel_for_result()
	_show_result.call_deferred(_result_victory)


func _resume_after_modal() -> void:
	# THE single resume policy after any paused choice or a travel: a pending
	# mutation first (a due Survival win still wins), then queued level-ups
	# (the tree stays paused, no combat frame in between), else PLAYING (or
	# SECURED after a secured finale: RunFlow.resume_state()).
	if _try_open_mutation():
		return
	if run_state.pending_level_ups > 0:
		if flow.state == RunFlow.State.UPGRADE:
			level_ups.present_next()
		else:
			flow.request(RunFlow.State.UPGRADE)
	else:
		flow.request(flow.resume_state())


func _try_open_mutation() -> bool:
	if not mutation.has_pending_choice():
		return false
	if not flow.can_enter(RunFlow.State.MUTATION):
		return false
	# Preserve the existing same-frame Survival victory priority. After a
	# SECURED victory the identity choice still resolves (in SECURED).
	if not flow.secured and _check_survival_victory():
		return true
	return flow.request(RunFlow.State.MUTATION)


func check_level_up() -> void:
	# Only PLAYING (or the SECURED finale phase) may open a level-up. Inside
	# UPGRADE, levels gained by kills in the same frame are queued and handled
	# after each choice.
	if not flow.is_playing() and not flow.is_secured_phase():
		return
	if run_state.pending_level_ups > 0:
		flow.request(RunFlow.State.UPGRADE)


func notify_infection_cleared() -> void:
	# Pickup/oasis/debug heal. Healing within the oasis finishes claiming its
	# gift first; its resume opens the pending identity choice.
	cures.on_infection_cleared()
	if flow.is_playing() or flow.is_secured_phase():
		_try_open_mutation()


# ------------------------------------------------------- pause and scene --

func toggle_pause() -> void:
	# Called by the Always-processing pause overlay. Escape toggles PLAYING
	# (or SECURED) <-> PAUSED only; every other state ignores it, so it can
	# never skip a required choice or revive a finished run.
	if flow.state == RunFlow.State.PLAYING or flow.state == RunFlow.State.SECURED:
		if flow.request(RunFlow.State.PAUSED):
			GameAudio.play_sfx(&"ui_select")
	elif flow.state == RunFlow.State.PAUSED:
		if flow.request(flow.resume_state()):
			GameAudio.play_sfx(&"ui_back")


func leave_paused_run(restart: bool) -> void:
	if flow.state != RunFlow.State.PAUSED or pause_menu.busy:
		return
	if debug_hooks != null:
		debug_navigation_requested.emit(restart)
		return
	flow.request(RunFlow.State.TRANSITION)
	GameAudio.play_sfx(&"ui_confirm" if restart else &"ui_back")
	# The paused flag belongs to SceneTree and survives scene replacement.
	get_tree().paused = false
	var error: Error
	if restart:
		error = get_tree().reload_current_scene()
	else:
		error = get_tree().change_scene_to_file(TITLE_SCENE)
	if error != OK:
		# TRANSITION -> PAUSED re-pauses and re-presents (unlocked) the menu.
		flow.request(RunFlow.State.PAUSED)
		push_error("Could not leave pause menu. Error: %s" % error)
		return
	# Restart requests the same music cue; stop the old instance first so the
	# new run starts from bar one.
	GameAudio.stop_music(0.0)
	GameAudio.set_music_ducked(false)


func _on_active_controller_lost(_device: int) -> void:
	if flow.state == RunFlow.State.PLAYING or flow.state == RunFlow.State.SECURED:
		_controller_pause_requested = true
		if flow.request(RunFlow.State.PAUSED):
			controller_pauses += 1
	elif flow.state != RunFlow.State.RESULT and flow.state != RunFlow.State.TRANSITION:
		_controller_pause_pending = true


func _on_aim_source_changed(_source: int) -> void:
	_apply_gameplay_cursor()


func _apply_gameplay_cursor() -> void:
	# Hidden only while PLAYING with stick aim; every other case shows it.
	if DisplayServer.get_name() == "headless":
		return
	var hide_cursor: bool = (flow.is_playing() or flow.is_secured_phase()) and GameInput.is_stick_aim()
	Input.mouse_mode = Input.MOUSE_MODE_HIDDEN if hide_cursor else Input.MOUSE_MODE_VISIBLE


# ------------------------------------------------------------- run loop --

func _physics_process(delta: float) -> void:
	if not flow.is_playing():
		return
	cures.collect_touching()
	if flow.is_playing():
		oasis.advance_channel(delta)
	if flow.is_playing():
		combat.poll_contact_hits()
	if flow.is_playing():
		travel.advance_channel(delta)
	if flow.is_playing():
		combat.advance_effects(delta)


func _on_contact_protection_ended() -> void:
	# An enemy entered during Sand Step and still overlapping must count now.
	# Keep cures-before-contacts; the oasis channel gets ZERO added time (this
	# step's time was already credited), so nothing is counted twice.
	if not flow.is_playing():
		return
	cures.collect_touching()
	if flow.is_playing():
		oasis.advance_channel(0.0)
	if flow.is_playing():
		combat.poll_contact_hits()


func _process(delta: float) -> void:
	if flow != null and flow.is_secured_phase():
		advance_secured(delta)
		return
	advance_frame(delta)


func advance_frame(delta: float) -> void:
	# One PLAYING frame of the run loop (see PER-FRAME ORDER). The debug
	# fixture's clock jump calls this directly while the tree is paused.
	if not flow.is_playing():
		return
	# A recovery queued behind another modal/travel must not lose its offer.
	if _try_open_mutation():
		return
	elapsed_time += delta
	if is_survival:
		var limit := maxf(0.1, survival_duration)
		if bosses.is_survival_finale_settled():
			# Clamp to the exact limit once the boss fell (or when the mode has
			# no finale at all); otherwise overtime.
			elapsed_time = minf(elapsed_time, limit)
		if _check_survival_victory():
			return
	if progress_run != null:
		progress_run.record_elapsed(elapsed_time)
	# The optional fixture hook guards expiry BEFORE the model judges it.
	if debug_hooks != null:
		debug_hooks.guard_clock(delta)
	if run_state.advance(delta) == RunState.TICK_EXPIRED:
		refresh_hud()
		finish_run(false, &"infection")
		return
	cures.advance(delta)
	oasis.advance_blessing(delta)
	# The rescue gets its slot before the normal schedule spends this frame.
	cures.update_rescue()
	# The boss director first, so this frame's add pressure is known before
	# ordinary arrivals. An encounter may hold a newly due boss until its
	# current wave ends; existing events always advance.
	if _encounters_allow_boss_advance():
		bosses.advance(delta, elapsed_time)
	# The Timed timeline after the boss (it sees a finale warning at once) and
	# before ordinary arrivals (a Runner-ring hold applies to this frame).
	if timed_events != null:
		timed_events.advance(delta, elapsed_time)
		if not flow.is_playing():
			return
	if not encounters.is_empty():
		for encounter in encounters:
			encounter.advance(delta)
			if not flow.is_playing():
				return
	director.advance(delta, elapsed_time)
	hazards.advance(delta)
	oasis.advance_field(delta, elapsed_time)
	travel.advance(delta)
	cures.update_infection_warning(delta)
	difficulty_level = director.get_difficulty_level()
	player.set_status_visuals(run_state.is_infected(), run_state.get_warning_level(),
		run_state.is_immune(), elapsed_time)
	_update_locators()
	refresh_hud()
	discovery.advance()
	reward_chests.advance(delta)
	# Mutation Shards LAST (see PER-FRAME ORDER): proximity pickup, flights
	# and the bounded drain; a gained level requests the modal itself.
	if flow.is_playing():
		shards.advance(delta)


func advance_secured(delta: float) -> void:
	# One SECURED frame (see SECURED FINALE). Nothing here can damage, spawn,
	# advance the run clock or the infection, or credit a kill.
	if not flow.is_secured_phase() or not is_finite(delta) or delta < 0.0:
		return
	secured_time += delta
	# Queued choices first (shard XP, the chest level, an identity choice
	# after the chest Cure healed), exactly like the ordinary resume policy.
	if _try_open_mutation():
		return
	# The finale shard sweep (bounded model time, independent of visuals) and
	# its bounded drain; a gained level requests UPGRADE from in here.
	shards.advance(delta)
	if not flow.is_secured_phase():
		return
	if run_state.pending_level_ups > 0:
		flow.request(RunFlow.State.UPGRADE)
		return
	_retire_secured_enemies()
	reward_chests.advance(delta)
	if not flow.is_secured_phase():
		return
	player.set_status_visuals(run_state.is_infected(), run_state.get_warning_level(), run_state.is_immune(), elapsed_time)
	_update_locators()
	refresh_hud()
	var chest_state := finale_chest_state()
	var finish := false
	if timed_events != null:
		finish = timed_events.advance_secured(delta, chest_state)
	if finish and not secured_finish_requested:
		# The explicit finish/skip hold: skip only the VISUAL shard sweep. The
		# owed XP stays owed (paid by the bounded drain above on the next
		# frames, opening its choices); the run then finishes by itself.
		secured_finish_requested = true
		shards.skip_sweep()
	# (An expired RunState can accept no XP at all; it never blocks the end.)
	var shards_done: bool = shards.is_settled() or run_state.expired
	if secured_finish_requested:
		if shards_done:
			finish_run(true)
		return
	# Automatic finish once the finale chest was opened, every shard was
	# collected and paid, and every resulting choice resolved (we are back in
	# SECURED with nothing pending). Late/in-flight shard XP restarts the wait.
	if chest_state == TimedEventController.CHEST_OPENED and shards_done:
		if _secured_settle < 0.0:
			_secured_settle = SECURED_SETTLE_SECONDS
		_secured_settle -= delta
		if _secured_settle <= 0.0:
			finish_run(true)
	else:
		_secured_settle = -1.0


func finale_chest_state() -> int:
	# TimedEventController.CHEST_* for the secured panel and the auto-finish.
	if finale_chest_id <= 0:
		return TimedEventController.CHEST_NONE
	var record := reward_chests.model.get_record(finale_chest_id)
	if record.is_empty() or int(record.state) == RewardChestModel.State.OPENED:
		return TimedEventController.CHEST_OPENED
	if int(record.state) == RewardChestModel.State.READY:
		return TimedEventController.CHEST_READY
	return TimedEventController.CHEST_PENDING


func get_elapsed_time() -> float:
	return elapsed_time


# ----------------------------------------------------------- blockers --

func is_victory_due() -> bool:
	return is_survival and bool(bosses.survival_requirement_met(elapsed_time))


func _boss_blocks() -> bool:
	return bool(bosses.is_event_active()) or bool(bosses.is_boss_alive())


func _encounters_allow_boss_advance() -> bool:
	for encounter in encounters:
		if not encounter.allows_boss_advance():
			return false
	return true


func travel_block_reason() -> StringName:
	# Run-level blockers of every portal (the travel model adds forming,
	# cooldown and failed destinations itself). A boss can never be
	# despawned by travelling; a due Survival win wins.
	if _boss_blocks():
		return AreaTravelModel.BLOCK_BOSS
	if is_victory_due():
		return AreaTravelModel.BLOCK_VICTORY
	for encounter in encounters:
		var reason := encounter.travel_block_reason()
		if reason != AreaTravelModel.BLOCK_NONE:
			return reason
	return AreaTravelModel.BLOCK_NONE


func sealed_portal_caption() -> String:
	# Only a portal sealed BY an encounter shows that encounter's caption.
	if _boss_blocks() or is_victory_due():
		return ""
	for encounter in encounters:
		if encounter.travel_block_reason() != AreaTravelModel.BLOCK_NONE:
			return encounter.sealed_portal_caption()
	# An OPEN return portal of a non-home area names an unopened reward chest
	# left in this area (a hint only; leaving stays possible).
	return reward_chests.portal_caption()


func interaction_block_reason() -> String:
	# Source messages (translated where shown: site hint and toast).
	if not mode_policy.optional_events:
		return LocText.mark("Not available in this mode.")
	if _boss_blocks():
		return LocText.mark("Finish the boss first")
	for encounter in encounters:
		var reason := encounter.interaction_block_reason()
		if not reason.is_empty():
			return reason
	return ""


func _reserved_points() -> Array[Vector3]:
	# Active event spaces new encounter placements keep clear of: the current
	# portal, a boss warning marker or live boss, the oasis and Insight sites.
	var points: Array[Vector3] = []
	var portal: Variant = areas.get_portal_point()
	if portal is Vector3:
		points.append(portal)
	var boss_point: Variant = bosses.get_locator_point()
	if boss_point is Vector3:
		points.append(boss_point)
	var oasis_point: Variant = oasis.field.get_site_position()
	if oasis_point is Vector3:
		points.append(oasis_point)
	points.append_array(discovery.field.reserved_points())
	points.append_array(reward_chests.reserved_points())
	return points


func _interrupt_channels() -> void:
	# A paused encounter choice interrupts partial portal and oasis channels,
	# so closing it never activates either under the player.
	travel.interrupt_channel()
	oasis.interrupt_channel()


func _summon_block_reason() -> String:
	# The run-level part of an optional summon permission after "run over"
	# (see OptionalBossController); the director adds its event rules.
	if not mode_policy.optional_events:
		return LocText.mark("Not available in this mode.")
	if is_victory_due():
		return LocText.mark("Victory is at hand.")
	for encounter in encounters:
		var reason := encounter.summon_block_reason()
		if not reason.is_empty():
			return reason
	return ""


# --------------------------------------------------------- kills / hits --

func _on_enemy_spawned(enemy: Node3D) -> void:
	# Every enemy (ordinary arrivals, scripted spawns, rescue carrier, bosses)
	# reports kills to the ONE kill pipeline, and contacts/hazards to combat.
	enemy.defeated.connect(on_enemy_defeated)
	combat.track_enemy(enemy)


func on_enemy_defeated(enemy: Node3D) -> void:
	# Kills landing in the frame a modal or travel was queued still count
	# (their shard is dropped, drop rules apply, a boss kill may still win
	# Survival). Kills after a result or during a scene transition do not.
	# Removal paths (distance cleanup, cap replacement, thinning, travel
	# clean-up, secured retirement, encounter aborts) never emit `defeated`,
	# so they never reach this pipeline: no kill, shard or XP.
	if not flow.accepts_same_frame_events():
		return
	if optional_boss.rejects_defeat(enemy):
		return
	# Dedupe the accepted enemy identity before XP, counters, drops or boss
	# handling. Removal/replacement never enters this real death pipeline.
	if not is_instance_valid(enemy) or enemy.definition == null or not enemy.is_dead:
		return
	if progress_run != null and not progress_run.record_kill(enemy.definition.id, enemy.get_instance_id()):
		return
	kill_count += 1
	# Weapon death procs (Soul Harvest, Bleeding Edge spread) for THIS
	# accepted kill, once; the controller decides from the killing kind.
	combat.on_kill_accepted(enemy)
	# The Timed timeline credits a guardian ONLY from this accepted kill.
	if timed_events != null:
		timed_events.on_kill_accepted(enemy)
	var reward := 1
	var drop_chance := 0.0
	var carrier := false
	var boss_kill := false
	var optional_kill := false
	var fallen_name := ""
	var origin := player.global_position
	if is_instance_valid(enemy):
		origin = enemy.global_position
		carrier = bool(enemy.is_cure_carrier)
		boss_kill = enemy.is_in_group(&"bosses")
		if boss_kill:
			# Decided BEFORE the director is notified (it resets the event).
			optional_kill = optional_boss.is_optional_kill(enemy)
			fallen_name = String(bosses.get_event_display_name())
		# The enemy reports its own (director-scaled, bounded) XP and its
		# UNSCALED drop chance. One kill always counts as exactly one kill.
		if enemy.has_method("get_xp_reward"):
			reward = enemy.get_xp_reward()
			drop_chance = enemy.get_cure_drop_chance()
		elif enemy.definition != null:
			reward = enemy.definition.xp_reward
			drop_chance = enemy.definition.cure_drop_chance
	# MUTATION SHARDS: the kill's ACTUAL (director-scaled, bounded) XP budget
	# is dropped as a collectible shard at the death position (merged with a
	# shard lying right there). Nothing is granted here: only collecting it
	# adds XP through RunState.add_xp(), which queues one choice per level.
	# Zero-XP kills (the optional boss) create nothing. Kill counters, cure
	# drops, boss ownership, chest reservation and achievement facts below
	# stay on this genuine kill.
	shards.drop(origin, reward)
	# Boss reward Cures earned by this kill (rolled here, paid by its chest).
	var reward_cures: int = cures.on_enemy_killed(enemy, origin, drop_chance, carrier, boss_kill, optional_kill)
	if optional_kill:
		# Never boss_kills, never the schedule or the Survival requirement.
		optional_boss.on_defeated(enemy, origin, fallen_name)
		if _check_survival_victory():
			return
	elif boss_kill:
		# The scheduled boss's kill is THIS kill. Decide a Survival win BEFORE
		# any level-up could open the modal. Kill, boss and
		# achievement facts stay HERE (genuine defeat); only the transferable
		# Cure moves into the reward chest, opened later by the player.
		# FINALE CHEST MIGRATION (Patch 2): an Endless boss keeps its chest
		# exactly as before. The Timed Survival finale (secured_finale) used to
		# reserve nothing because its kill ended the run at once; now its kill
		# SECURES the victory first (RunFlow SECURED, before any modal
		# callback) and the same earned guaranteed Cure goes into ONE finale
		# chest the player can still open. Kill XP is unchanged (now the boss's
		# Mutation Shard, swept into the player by the secured finale); no
		# extra level or slot is invented.
		boss_kills += 1
		if progress_run != null:
			progress_run.record_scheduled_boss(enemy.get_instance_id())
		var accepted: bool = bosses.on_boss_defeated(enemy, elapsed_time)
		var chest_id := 0
		if accepted and is_victory_due() and mode_policy.secured_finale:
			if _secure_victory():
				if reward_cures > 0:
					chest_id = reward_chests.request_chest({"key": "timed_finale:%d" % enemy.get_instance_id(),
						"source": FINALE_CHEST_SOURCE, "origin": origin,
						"reward": {"cures": reward_cures, "cure_source": CureEconomyModel.SOURCE_BOSS}})
				finale_chest_id = chest_id
			if chest_id > 0:
				hud.show_toast(LocText.msg("{boss} has fallen! Victory secured. A reward chest appeared.",
					{"boss": LocText.msg(fallen_name)}))
			else:
				hud.show_toast(LocText.msg("{boss} has fallen! Victory secured.", {"boss": LocText.msg(fallen_name)}))
			refresh_hud()
			check_level_up()
			return
		if accepted and reward_cures > 0 and not is_victory_due():
			chest_id = reward_chests.request_chest({"key": "boss:%d" % enemy.get_instance_id(),
				"source": &"scheduled_boss", "origin": origin,
				"reward": {"cures": reward_cures, "cure_source": CureEconomyModel.SOURCE_BOSS}})
		if chest_id > 0:
			hud.show_toast(LocText.msg("{boss} has fallen! A reward chest appeared.", {"boss": LocText.msg(fallen_name)}))
		else:
			hud.show_toast(LocText.msg("{boss} has fallen!", {"boss": LocText.msg(fallen_name)}))
		if _check_survival_victory():
			return
	refresh_hud()
	check_level_up()


func _on_hit_accepted(result: StringName, _source: Node3D) -> void:
	# Every ACCEPTED hit interrupts an oasis drink and a portal channel (the
	# shared pipeline); a new infection restarts the heartbeat cadence.
	# After a SECURED victory no hit can be genuine any more (every judge is
	# gated on PLAYING), so a stale/deferred callback is refused BEFORE any
	# channel, heartbeat, HUD or outcome side effect.
	if victory_secured:
		stale_outcomes_refused += 1
		return
	oasis.interrupt_channel()
	travel.interrupt_channel()
	if result == RunState.HIT_INFECTED:
		cures.on_infection_started()
	elif result == RunState.HIT_FATAL:
		finish_run(false, &"hit")
	refresh_hud()


# ------------------------------------------------------------- results --

func _check_survival_victory() -> bool:
	# THE Survival victory decision. Returns true when it ended the run or
	# (secured_finale) secured the victory; the caller stops this frame.
	if not is_survival:
		return false
	if victory_secured:
		return true
	if not flow.can_enter(RunFlow.State.RESULT):
		return false
	if not bosses.survival_requirement_met(elapsed_time):
		return false
	refresh_hud()
	if mode_policy.secured_finale:
		return _secure_victory()
	finish_run(true)
	return true


func _secure_victory() -> bool:
	# See SECURED FINALE. Exactly once per run; refused after a result.
	if victory_secured or not flow.can_enter(RunFlow.State.RESULT):
		return victory_secured
	victory_secured = true
	_result_victory = true
	flow.secure()
	# 5. Every run-owned Mutation Shard (this kill's reward was dropped just
	#    before) and every same-frame drop sweeps into the player (bounded).
	shards.begin_finale_sweep()
	# 2. The run's result facts are committed at the end of THIS frame
	#    (_freeze_after_secure), after the same-frame window closed.
	# 3. Every hostile producer and actor stops (no kill, XP or drop).
	if timed_events != null:
		timed_events.close_for_victory()
	bosses.shutdown()
	director.spawning_enabled = false
	director.set_timeline_pressure(false, 1.0)
	hazards.accepting = false
	combat.bleed_spread.clear()
	GameInput.stop_rumble()
	# The boss loop hands back to the area music for the reward walk.
	var cue: StringName = areas.get_music_cue()
	if cue != &"":
		GameAudio.play_music(cue)
	# The physical clean-up runs OUTSIDE the physics/bullet callback that
	# delivered the kill (bodies must not leave the space while it flushes).
	# Nothing can hurt the player meanwhile: every judge is gated on PLAYING.
	_freeze_after_secure.call_deferred()
	return true


func _freeze_after_secure() -> void:
	# End of the finale frame: later deaths are never credited again, and the
	# run's result facts (victory, real requirement, kills incl. the same
	# frame's) are committed exactly once, so a Restart/Title from the reward
	# phase cannot lose the win; the RESULT entry later commits nothing.
	flow.close_secure_window()
	if victory_secured:
		_commit_progress_result()
	if not is_inside_tree() or not victory_secured or flow.state == RunFlow.State.TRANSITION:
		return
	hazards.clear_all()
	for bullet in bullets.get_children():
		bullets.remove_child(bullet)
		bullet.queue_free()
	for enemy in enemies.get_children():
		if not bool(enemy.is_dead):
			# Disabled processing also removes the body and its contact area
			# from physics (CollisionObject3D DISABLE_MODE_REMOVE).
			enemy.process_mode = Node.PROCESS_MODE_DISABLED


func _retire_secured_enemies() -> void:
	# SECURED frames: frozen live enemies leave a few at a time, exactly like
	# distance cleanup (remove_child + queue_free: no defeated signal, no
	# kill, XP, drop, puddle or achievement). Dying bodies finish their own
	# death animation (they were never frozen).
	var removed := 0
	for enemy in enemies.get_children():
		if removed >= SECURED_RETIRE_PER_FRAME:
			break
		if bool(enemy.is_dead) or enemy.process_mode != Node.PROCESS_MODE_DISABLED:
			continue
		enemies.remove_child(enemy)
		enemy.queue_free()
		removed += 1
	secured_retired += removed


func finish_run(victory: bool, cause: StringName = &"") -> void:
	# THE terminal outcome boundary. Only the FIRST accepted outcome enters
	# RESULT; later requests (another contact, a same-frame timeout, a stale
	# callback) are rejected. A SECURED victory is that first outcome even
	# though RESULT waits for the reward phase: from then on every defeat
	# request (fatal hit, infection timeout, deferred/stale call, in SECURED,
	# PAUSED or a choice queued in the finale frame) is refused, and only the
	# victory itself may enter RESULT.
	if (victory_secured or flow.secured) and not victory:
		stale_outcomes_refused += 1
		return
	if not flow.can_enter(RunFlow.State.RESULT):
		return
	_result_victory = victory
	if cause != &"":
		defeat_cause = cause
	flow.request(RunFlow.State.RESULT)


# ---------------------------------------------------- meta progression --

func _begin_progress_run() -> void:
	# Frozen facts of THIS run. Ordinary play counts in any engine build;
	# only an explicit debug fixture (or its bypass) taints the run.
	var taint_reason := ""
	if debug_hooks != null:
		taint_reason = "debug_fixture"
	elif _start_bypass:
		taint_reason = "debug_bypass"
	progress_run = GameProgress.begin_run({
		"character_id": player.character.id,
		"mode": ProgressMetrics.MODE_SURVIVAL if is_survival else ProgressMetrics.MODE_ENDLESS,
		"starting_map_id": map.id if map != null else &"",
		"eligible": taint_reason.is_empty(),
		"taint_reason": taint_reason,
	})


func _commit_progress_result() -> void:
	# Called from the single RESULT entry (or, for a SECURED finale, from
	# _secure_victory, after which the RESULT entry commits nothing again).
	# A Survival win counts only when the real requirement (time AND
	# scheduled boss) is met.
	if progress_run == null or _progress_committed:
		return
	_progress_committed = true
	progress_run.finish({
		"victory": _result_victory,
		"survival_requirement_met": is_survival and bool(bosses.survival_requirement_met(elapsed_time)),
		"elapsed": elapsed_time,
		"kills": kill_count,
		"bosses_defeated": boss_kills,
	})


func _on_encounter_milestone(milestone_id: StringName, subject: StringName = &"") -> void:
	if progress_run != null:
		progress_run.record_milestone(milestone_id, subject)


func _on_optional_boss_reward(boss_id: StringName) -> void:
	if progress_run != null:
		progress_run.record_milestone(ProgressMetrics.MILESTONE_OPTIONAL_BOSS, boss_id)


func get_result_details() -> Dictionary:
	# Frozen run facts for the result screen (and validation).
	return {
		"level": run_state.level,
		"cures_used": run_state.cures_used,
		"hits_taken": run_state.hits_taken,
		"infected": run_state.is_infected(),
		"cause": defeat_cause,
		# Scheduled bosses slain, the Survival flag ("survived AND slew the
		# boss") and every claimed oasis gift.
		"bosses_defeated": boss_kills,
		"survival": is_survival,
		"oasis_uses": oasis.get_use_count(),
		# Optional-boss victories, kept OUT of bosses_defeated.
		"optional_bosses_defeated": optional_boss.rewards_granted,
		# Timed Survival: the finale kill secured the victory (SECURED FINALE).
		"victory_secured": victory_secured,
	}


func _show_result(victory: bool) -> void:
	# Deferred from the RESULT entry; RESULT is terminal, so this runs once.
	# A queued result must not touch focus, audio or the tree after this
	# arena was detached by a scene replacement.
	if not is_inside_tree() or flow.state != RunFlow.State.RESULT:
		return
	results_shown += 1
	director.spawning_enabled = false
	hazards.accepting = false
	bosses.shutdown()
	oasis.shutdown()
	oasis.hide_modal()
	if log_economy_summary:
		print(CureEconomyModel.format_summary(get_economy_telemetry()))
	Input.set_custom_mouse_cursor(null)
	game_over.show_result(victory, elapsed_time, kill_count, get_result_details())
	# Result navigation returns through the fixture owner, just like Pause.
	if debug_hooks != null:
		game_over.debug_navigation = debug_navigation_requested.emit
	# One result stinger per run; the arena loop yields to it.
	GameAudio.stop_music(0.3)
	GameAudio.play_sfx(&"victory" if victory else &"defeat")
	if not victory:
		# Tied to the current music generation: Restart/Title cancel it.
		GameAudio.play_music_after(DEFEAT_MUSIC_CUE, DEFEAT_MUSIC_DELAY, DEFEAT_MUSIC_FADE_IN)
	# GameOver processes Always, so its buttons work over the frozen run.
	get_tree().paused = true


# ------------------------------------------------------------------ HUD --

func _on_presentation_changed() -> void:
	_update_locators()
	refresh_hud()


func refresh_hud() -> void:
	# The HUD owns label paths and formatting; the run and its controllers
	# hand over plain data.
	hud.update_run(is_survival, elapsed_time, kill_count, difficulty_level, maxf(0.1, survival_duration),
		mode_policy.scheduled_boss_events)
	hud.update_level(run_state.level, run_state.xp, run_state.xp_to_next_level())
	var build: Dictionary = player.upgrades.get_build_status()
	hud.update_build(int(build.selected), int(build.max), bool(build.complete))
	# The bar and the "/ 27s" suffix use THIS infection's start duration.
	hud.update_condition(run_state.is_infected(), run_state.infection_remaining,
		run_state.get_infection_duration(), run_state.immunity_remaining,
		run_state.get_warning_level(), run_state.cures, run_state.get_capacity(), elapsed_time)
	var identity := LocText.mark("Human")
	var current_mutation := MutationState.get_definition(run_state.mutations.get_id())
	if current_mutation != null:
		identity = current_mutation.display_name
	hud.update_character(player.character.display_name, player.weapon.display_name, identity, run_state.insight.get_rank())
	_update_ability_hud()
	_update_event_hud()


func _update_event_hud() -> void:
	# Under a result everything event-related stays hidden.
	if flow.state == RunFlow.State.RESULT:
		hud.hide_event_widgets()
		return
	if bosses.schedule != null:
		var boss_state: Dictionary = bosses.get_hud_state(elapsed_time)
		boss_state["secured"] = victory_secured
		hud.update_boss(boss_state, is_survival, elapsed_time, maxf(0.1, survival_duration))
	oasis.refresh_hud()
	travel.refresh_hud()
	hud.update_reward_chests(reward_chests.unopened_in_current_area())


func _update_ability_hud() -> void:
	# Ability lines come from stats, not character IDs. The Sand Step line is
	# handed over as a descriptor: the HUD draws {input:dash} as the LIVE dash
	# glyph (RunHUD DASH LINE) instead of a fixed or bracketed key.
	var lines := PackedStringArray()
	var dash_ratio := -1.0
	var dash_message := {}
	# After a secured victory the dash binding means "hold to finish" (the
	# player is disarmed), so the Sand Step line and hint are hidden.
	var dash_shown: bool = player.has_dash() and not victory_secured
	if dash_shown:
		var total: float = maxf(player.get_dash_cooldown_total(), 0.001)
		var remaining: float = player.dash_cooldown_remaining
		if remaining <= 0.0:
			dash_message = LocText.msg("Sand Step {input:dash}: READY")
		else:
			dash_message = LocText.msg("Sand Step: {seconds}s", {"seconds": "%.1f" % remaining})
		dash_ratio = clampf(1.0 - remaining / total, 0.0, 1.0)
	var swings: int = player.get_whirlwind_swings_left()
	if swings == 0:
		lines.append(LocText.translate("Whirlwind: next swing"))
	elif swings > 0:
		lines.append(LocText.tr_format("Whirlwind in {count} swings", {"count": swings + 1}))
	var stats: WeaponStats = player.get_stats()
	if stats.hot_barrel_every > 0:
		if player.get_hot_barrel_shots_left() == 0:
			lines.append(LocText.translate("Hot Barrel: READY"))
		else:
			lines.append(LocText.tr_format("Hot Barrel: {count} / {max}",
				{"count": player.hot_barrel_counter, "max": stats.hot_barrel_every}))
	if stats.soul_harvest_every > 0:
		if player.is_soul_harvest_active():
			lines.append(LocText.tr_format("Soul Harvest: +{percent}% walk ({seconds}s)", {
				"percent": roundi((float(player.soul_buff_multiplier) - 1.0) * 100.0),
				"seconds": "%.1f" % float(player.soul_buff_remaining)}))
		else:
			lines.append(LocText.tr_format("Soul Harvest: {count} / {max}",
				{"count": player.soul_kill_counter, "max": stats.soul_harvest_every}))
	hud.update_abilities("\n".join(lines), dash_ratio, dash_message)
	hud.set_dash_prompt(dash_shown)


func _update_locators() -> void:
	# Edge arrows hide themselves while their target is on screen.
	travel.update_locator()
	var boss_point: Variant = bosses.get_locator_point() if camera.is_inside_tree() else null
	if boss_point is Vector3:
		hud.update_boss_locator(true, camera.unproject_position(boss_point))
	else:
		hud.update_boss_locator(false, Vector2.ZERO)
	oasis.update_locator(camera)
	cures.update_locator(camera)


# -------------------------------------------------------------- areas --

func _apply_area_context(retarget_map: bool) -> void:
	# Tell the long-lived systems about the CURRENT area. Never resets a
	# model: the director keeps its SpawnBudget, the boss director its
	# schedule, the oasis field its model.
	if retarget_map:
		director.set_map(areas.get_map())
	director.set_area_bounds(areas.get_bounds(), TravelController.AREA_SPAWN_MIN_PLAYER_DISTANCE)
	bosses.set_area_context(areas.get_music_cue(), areas.get_bounds())
	oasis.set_area_presence(areas.is_oasis_allowed())
	discovery.set_area_context(areas.get_current_id(), areas.get_bounds())
	reward_chests.set_area_context(areas.get_current_id(), areas.get_bounds())
	shards.set_area_context(areas.get_current_id(), areas.get_bounds())
	if timed_events != null:
		timed_events.set_area_context(areas.get_bounds())
	cures.set_area_presence(areas.get_current_id())


func _on_area_arrived(arrival: Vector3) -> void:
	_apply_area_context(true)
	cures.carry_rescue_pickup(arrival)


func _on_area_entered(area_id: StringName) -> void:
	for encounter in encounters:
		encounter.on_area_entered(area_id)
	# AFTER the encounters (an encounter may retire the way back in its hook,
	# making the area just left one-way): shards of an area the run can no
	# longer reach are carried
	# next to the player and swept in once play resumes after the fade. Their
	# exact XP stays owed in the model meanwhile; nothing is paid during the
	# travel freeze, so no modal can open behind the fade. Only a genuine
	# arrival reaches this (rejected travel and failed loads never do).
	shards.on_area_entered(area_id)


# -------------------------------------------------- inspection contract --
# Plain-data views kept for the debug inspector and validation suites.

func get_area_id() -> StringName:
	return areas.get_current_id()


func get_travel_snapshot() -> Dictionary:
	var data := travel.snapshot()
	data["rescue_pickups_carried"] = cures.rescue_pickups_carried
	return data


func get_economy_telemetry() -> Dictionary:
	# Cure-economy balancing snapshot (plain data). RunState is the single
	# source of truth for infections, cures used and cures collected.
	return {
		"elapsed": elapsed_time,
		"cure": cures.economy.snapshot(),
		"oasis": oasis.rewards.snapshot(),
		"blessing": oasis.blessings.stats_snapshot(),
		"run": {
			"infections": run_state.infection_episode,
			"cures_used": run_state.cures_used,
			"cures_collected": run_state.cures_collected,
			"cures_carried": run_state.cures,
			"hits_taken": run_state.hits_taken,
		},
	}


func get_encounter_snapshots() -> Dictionary:
	var data := {}
	for encounter in encounters:
		data[String(encounter.name)] = encounter.snapshot()
	return data


# ------------------------------------------------------------- teardown --

func _exit_tree() -> void:
	# Scene changes must not leave the gameplay cursor, rumble, a travel fade
	# or an autoload connection behind (Restart/Title/debug Reset create a
	# fresh arena; every controller is freed with this scene).
	Input.set_custom_mouse_cursor(null)
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	GameInput.stop_rumble()
	# Leaving without a result (Restart, Title, debug Reset, quitting) never
	# commits run-end statistics; milestones already committed stay.
	if progress_run != null:
		progress_run.abandon()
	if travel != null:
		travel.cancel_fade()
	if GameInput.active_controller_lost.is_connected(_on_active_controller_lost):
		GameInput.active_controller_lost.disconnect(_on_active_controller_lost)
	if GameInput.aim_source_changed.is_connected(_on_aim_source_changed):
		GameInput.aim_source_changed.disconnect(_on_aim_source_changed)
