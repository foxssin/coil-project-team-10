extends Node3D

# This node coordinates a single run: projectiles, contacts, cures, XP and
# Game Over. Individual enemies and bullets handle their own movement and
# collisions. Since package 2 the SpawnDirector child node owns every enemy
# ARRIVAL (schedule, markers, difficulty modifiers, rescue carrier) and the
# HazardField child node owns ground hazards; see SPAWN DIRECTOR AND
# HAZARDS below. preload() loads these resources when the script loads.
# instantiate() creates a separate node hierarchy from a PackedScene.
const BULLET_SCENE := preload("res://scenes/bullet.tscn")
# Package 1 replaced the three fixed kill milestones (20/50/90) with endless
# character LEVELS: kills award XP at once (RunState), and every level gained
# grants one choice from up to three random upgrade cards.
const OFFER_SIZE := 3
const MELEE_SLASH := preload("res://scripts/melee_slash.gd")
const CURE_PICKUP := preload("res://scripts/cure_pickup.gd")
# Package 10: the BossDirector script, only for its OptionalStatus enum.
const BOSS_DIRECTOR := preload("res://scripts/boss/boss_director.gd")

# Absolute bound on live projectiles. Normal play stays far below it (a
# maxed pistol fan peaks near 100); it only guards against runaway data.
const MAX_LIVE_BULLETS := 256

# GAME OVER MUSIC HANDOVER
# On defeat the combat loop fades out under the short "defeat" stinger, and
# the longer game-over loop fades in as the stinger rings out. Victory keeps
# only its stinger and starts no music. See GameAudio.play_music_after().
const DEFEAT_MUSIC_CUE := &"game_over"
const DEFEAT_MUSIC_DELAY := 1.35
const DEFEAT_MUSIC_FADE_IN := 1.6

# Pitch of the hit cue for a hit that shortens a running infection; a new
# infection uses the normal pitch, so the two are easy to tell apart.
const WORSENED_HIT_PITCH := 0.8

# The crosshair texture is 32 by 32 pixels. Its center will be used as
# the cursor hotspot, which is the exact point reported as mouse position.
const CROSSHAIR := preload("res://assets/ui/crosshair.svg")

# (Package 2 removed the old SpawnTimer exports spawn_interval,
# initial_spawn_delay, difficulty_step_seconds, spawn_interval_multiplier,
# minimum_spawn_interval and max_difficulty_level. Spawn pacing, the live
# enemy cap and the endless difficulty curves are now tuned in
# data/run/standard_director_rules.tres, assigned to the SpawnDirector node.)

# Survival requires at least this many active gameplay seconds AND the finale
# boss defeated; the clock continues into overtime if necessary. Inspector access
# allows shorter test runs without editing code. The menu advertises the
# default five minutes, so keep 300 for normal builds.
@export var survival_duration: float = 300.0

# Per-map rules: which enemy variants are unlocked at which run time (and
# their relative weights), and the optional arena music cue. The director
# reads the stages; Desert Dunes adds Jackals at 90 s and Bloated Zombies at
# 165 s to the original Walkers / Runners (60 s) / Tanks (120 s). Assign
# another MapDefinition here to retune the surface fallback. Other areas use
# their AreaDefinition.map and visual scene, registered with AreaController.
@export var map: MapDefinition = preload("res://data/maps/desert_dunes.tres")

# Infection, cure and XP tuning (see scripts/data/run_rules.gd). A copy is
# sanitized into this run's RunState; the shared file is never modified.
@export var run_rules: RunRules = preload("res://data/run/standard_run_rules.tres")

# Seed for the upgrade-offer RandomNumberGenerator. 0 (default) randomizes
# every run; validation sets a fixed value to reproduce exact offers.
@export var upgrade_seed: int = 0

# Seed for cure-drop rolls, the same convention as upgrade_seed.
@export var loot_seed: int = 0

# Seed for the spawn director (enemy sequence, health rolls, elites, marker
# choice and jitter), the same convention as upgrade_seed.
@export var spawn_seed: int = 0

# Package 3 seeds (same convention): boss arrival points / boss behaviour
# rolls, and oasis opportunity rolls / placement. Package 4: the oasis
# reward draw (which blessing is offered) derives its seed from oasis_seed.
@export var boss_seed: int = 0
@export var oasis_seed: int = 0

# Package 4 tuning (see CURE ECONOMY AND OASIS REWARDS below). Both files are
# read-only; the models work on sanitized copies.
@export var cure_economy_rules: CureEconomyRules = preload("res://data/run/standard_cure_economy_rules.tres")
@export var oasis_reward_rules: OasisRewardRules = preload("res://data/run/standard_oasis_reward_rules.tres")
# Prints ONE compact economy summary when the run ends (balancing sessions
# only; off by default, never per frame, nothing on the HUD).
@export var log_economy_summary: bool = false

# Package 5: seconds of EACH half of the black travel fade (out, then in).
# Validation sets 0.0 (the steps then run as plain deferred calls).
@export var travel_fade_seconds: float = 0.35
# Seed for the quicksand placement rolls (same convention as upgrade_seed).
@export var area_seed: int = 0

# Cache the nodes used throughout the run. @onready waits until the
# children are available, immediately before Godot calls _ready().
# $ paths are relative to this Arena node and must match arena.tscn.
# The Enemies and Bullets containers own the spawned objects, so player
# movement does not move projectiles or enemies along with the player.
@onready var player: CharacterBody3D = $Player
@onready var camera: Camera3D = $Player/Camera3D
@onready var spawn_points: Node3D = $SpawnPoints
@onready var enemies: Node3D = $Enemies
@onready var bullets: Node3D = $Bullets
@onready var pickups: Node3D = $Pickups
@onready var game_over: Control = $GameUI/GameOver
@onready var hud: Control = $GameUI/RunHUD
@onready var upgrade_menu: Control = $GameUI/UpgradeMenu
@onready var pause_menu: Control = $GameUI/PauseMenu
# Package 4: the paused "choose one gift" modal of the oasis.
@onready var oasis_menu: Control = $GameUI/OasisRewardMenu
@onready var effects: Node3D = $Effects
# Package 2: the spawn director and the ground-hazard owner (see below).
@onready var director: SpawnDirector = $SpawnDirector
@onready var hazards: Node3D = $Hazards
# Package 3: boss events and the oasis (see BOSS EVENTS AND THE OASIS).
@onready var bosses: Node3D = $BossDirector
@onready var oases: Node3D = $Oases
# Package 5: areas, area visuals and portals (see AREA TRAVEL).
@onready var areas: AreaController = $Areas

# ---------------------------------------------------------------------------
# RUN FLOW STATE MACHINE (package 0 refactor)
#
# Before this, three independent booleans (run_finished, upgrade_pending,
# manually_paused) plus the pause menu's busy flag described ONE flow, so
# impossible mixes were representable and every callback had to re-check
# the right combination. One explicit state now owns that question:
#
#   PLAYING     normal gameplay; the ONLY state that advances run time,
#               infection, hit immunity, cure pickups, the spawn director
#               and ground hazards, accepts attacks, zombie and hazard
#               hits, and opens level-ups
#   PAUSED      Escape pause menu is open (tree paused)
#   UPGRADE     a level was gained: combat is disarmed at once, the modal
#               opens deferred (outside the physics callback) and stays
#               until a VALID choice was made for every queued level
#   RESULT      victory or defeat decided; terminal for this scene
#   TRANSITION  the pause menu asked for Restart/Title; waiting for Godot
#               to replace the scene (the tree is unpaused for that frame)
#   OASIS       (package 4, APPENDED so the older values 0..4 keep their
#               numbers) an oasis drinking channel completed: combat is
#               disarmed at once, the paused reward modal opens deferred and
#               stays until ONE valid gift was claimed (no Escape skip)
#   AREA_TRAVEL (package 5, APPENDED, value 6) a portal channel committed:
#               combat disarmed at once, the tree pauses deferred for the
#               fade and the area swap (see AREA TRAVEL below)
#
# Allowed transitions (FLOW_TRANSITIONS, enforced by _set_flow() only):
#   PLAYING    -> PAUSED, UPGRADE, RESULT, OASIS, AREA_TRAVEL, MUTATION, DISCOVERY
#   AREA_TRAVEL -> PLAYING, UPGRADE, RESULT   (package 5)
#   PAUSED     -> PLAYING, TRANSITION
#   UPGRADE    -> PLAYING, MUTATION, RESULT (RESULT: a boss kill landing in the
#                                       frame the modal was queued can still
#                                       win Survival, see SURVIVAL VICTORY)
#   OASIS      -> PLAYING, UPGRADE, RESULT
#                                      (UPGRADE: the Supplies XP, or a kill
#                                       in the frame the modal was queued,
#                                       gained a level; the upgrade modal
#                                       follows DIRECTLY, the tree stays
#                                       paused, no combat frame in between.
#                                       RESULT: same-frame boss kill win)
#   TRANSITION -> PAUSED               (only if Godot rejects the scene change)
#   RESULT     -> (none)               (Restart/Title reload the whole scene)
#   MUTATION   -> PLAYING, UPGRADE, RESULT
#   DISCOVERY  -> PLAYING, UPGRADE, MUTATION, RESULT (no unpause between choices)
# Queued level-ups stay inside UPGRADE (no unpause between them).
# Only PLAYING advances run time, infection, the boss/spawn directors,
# hazards, cure lifetimes, the cure-drop cooldown, the oasis and blessings.
#
# Every deferred or signal-driven callback (deferred modal opening, deferred
# result screen, late contact/defeat/hazard signals, Sand Step protection
# ending) now asks for a transition or checks the state, so a
# stale callback simply finds itself in the wrong state and does nothing.
# Example fixed by this: a zombie touching the player during the single
# unpaused frame of a pause-menu Restart used to be able to start a result
# screen (and pause the tree) just as the scene was being replaced; now
# TRANSITION -> RESULT is rejected.
#
# Entry side effects (pausing the tree, cursor, music duck, disarming the
# player) live in _enter_flow(), so each state looks the same no matter
# which path led to it. UI cue sounds stay with the action that caused them.
# The arena keeps its normal PAUSABLE process mode; only the overlays
# (pause menu, upgrade menu, oasis reward menu, result screen) process
# Always, so timers, movement and run time cannot advance while the tree is
# paused.
# ---------------------------------------------------------------------------
enum Flow { PLAYING, PAUSED, UPGRADE, RESULT, TRANSITION, OASIS, AREA_TRAVEL, MUTATION, DISCOVERY }
const FLOW_TRANSITIONS := {
	Flow.PLAYING: [Flow.PAUSED, Flow.UPGRADE, Flow.RESULT, Flow.OASIS, Flow.AREA_TRAVEL, Flow.MUTATION, Flow.DISCOVERY],
	Flow.PAUSED: [Flow.PLAYING, Flow.TRANSITION],
	Flow.UPGRADE: [Flow.PLAYING, Flow.RESULT, Flow.MUTATION],
	Flow.RESULT: [],
	Flow.TRANSITION: [Flow.PAUSED],
	Flow.OASIS: [Flow.PLAYING, Flow.UPGRADE, Flow.RESULT, Flow.MUTATION],
	Flow.AREA_TRAVEL: [Flow.PLAYING, Flow.UPGRADE, Flow.RESULT, Flow.MUTATION],
	Flow.MUTATION: [Flow.PLAYING, Flow.UPGRADE, Flow.RESULT],
	Flow.DISCOVERY: [Flow.PLAYING, Flow.UPGRADE, Flow.MUTATION, Flow.RESULT],
}
# Package 5: minimum distance between the player and a bounded-area spawn.
const AREA_SPAWN_MIN_PLAYER_DISTANCE := 8.0
# Package 5: the carried rescue cure lands this far from the arrival point.
const RESCUE_CARRY_DISTANCE := 3.0
const FLOW_HISTORY_LIMIT := 64
var flow_state: Flow = Flow.PLAYING
# Accepted states in order (capped) and rejected requests, for validation.
var flow_history: Array[int] = [Flow.PLAYING]
var rejected_flow_transitions: int = 0
# Outcome remembered between _finish_run() and the deferred result screen.
var _result_victory := false

# Read-only views kept for readability and for existing callers/tests.
# They are DERIVED from flow_state and cannot be set independently.
var run_finished: bool:
	get:
		return flow_state == Flow.RESULT
var upgrade_pending: bool:
	get:
		return flow_state == Flow.UPGRADE
var manually_paused: bool:
	get:
		return flow_state == Flow.PAUSED or flow_state == Flow.TRANSITION
var oasis_choice_pending: bool:
	get:
		return flow_state == Flow.OASIS

# ---------------------------------------------------------------------------
# INFECTION, CURES AND LEVELS (package 1)
#
# run_state (scripts/run/run_state.gd) is the per-run model: infection
# countdown, hit immunity, carried cures, character level and XP. This arena
# is its only writer and translates world events into model calls:
#   zombie contact       -> run_state.register_hit()     (_try_contact_hit)
#   PLAYING frame        -> run_state.advance(delta)     (_process)
#   player on a cure     -> run_state.collect_cure()     (_collect_touching_cures)
#   real kill            -> run_state.add_xp(reward)     (_on_enemy_defeated)
#   upgrade accepted     -> run_state.consume_level_up() (_on_upgrade_chosen)
# A new arena (new run, Restart) creates a new RunState, so nothing leaks
# between runs and RunSession keeps only the menu choices.
#
# CONTACT HITS
# A zombie contact used to end the run instantly. Now:
#   - Sand Step protection (dash + grace) still postpones contacts;
#   - otherwise the contact is an accepted hit unless the global post-hit
#     immunity (2 s) is running. Several zombies touching in the SAME physics
#     step therefore count once: the first accepted hit starts the immunity
#     synchronously, before the next contact is examined;
#   - ONE judging path: _physics_process polls every enemy's
#     is_touching_player() whenever the player can be hit. That poll makes
#     a zombie that simply stays inside the player hit AGAIN as soon as the
#     immunity ends (body_entered would never fire a second time), and the
#     end of Sand Step protection triggers the same poll at once. The
#     enemies' body_entered signal is only used as a diagnostic, because
#     Godot emits it BEFORE _physics_process (see _on_player_touched).
#   - Contacts outside PLAYING are ignored. They cannot be "lost": if the
#     zombie is still touching when play resumes, the poll reports it.
#
# SIMULTANEOUS EVENTS (one consistent order, first outcome wins)
# Godot runs the physics steps of a frame before the frame's _process():
#   1. physics step: cure pickups are collected first, then contact hits.
#      So a cure reached in the same step as a hit is in the inventory (or
#      has already cured the infection) before the hit is judged. A cure
#      that HEALS also grants the normal 2 s immunity (RunState), so the
#      zombie next to the cure cannot re-infect in that same step.
#   2. _process: the run clock advances; a Survival victory reached in this
#      frame wins BEFORE the infection clock is advanced, so a same-frame
#      infection expiry never overrides a reached survival limit (the player
#      lasted the full duration). Otherwise the infection clock advances and
#      an expiry ends the run in defeat.
# Only the first accepted outcome enters RESULT; RESULT is terminal and the
# model is terminal once expired, so nothing can revive a finished run.
#
# CURE DROPS
# A real kill (defeated signal, never distance cleanup or cap thinning) may
# drop a cure. A dropped cure lands where the enemy fell, at the player's
# ground height, pulled towards the player to at most
# RunRules.cure_drop_max_distance so it is always inside the visible play
# area. At most RunRules.max_cure_pickups (4) lie around at once and each
# expires after its lifetime, which only advances while PLAYING.
# Restart/Title free them with the scene.
# Since package 4 an ORDINARY kill first asks CureEconomyModel (see CURE
# ECONOMY AND OASIS REWARDS below) whether it may roll at all; the boss
# reward and the rescue cure are exempt and never touch its cooldown.
#
# RESCUE CARRIER
# An infected player who carries no cure gets ONE rescue per infection
# episode (RunState.needs_rescue / mark_rescue_granted): a Tank marked as the
# cure carrier, with a finite health multiplier, a green glow, a floating
# cross and a HUD edge arrow. Its kill ALWAYS drops a long-lived rescue cure.
# Since package 2 the SpawnDirector spawns, replaces and releases it; this
# arena still decides WHEN (RunState) and owns the rescue cure pickup.
#   - At most one marked carrier exists at a time, and at most one rescue
#     cure lies in the world: if the previous rescue cure is still on the
#     ground when a new infection starts, IT is this episode's rescue (the
#     arrow points at it) and no carrier spawns.
#   - Hit immunity never makes zombies intangible: only Sand Step's dash
#     protection drops the enemy-player body collision (enemy.gd).
#   - It counts towards max_enemies. If the arena is full, the farthest
#     ordinary enemy is removed (no kill, no XP, no drop, no puddle) to make
#     room, so the cap is never exceeded and the rescue is never delayed.
#   - It is exempt from distance cleanup while marked.
#   - Its health follows the difficulty curve only up to
#     DirectorRules.rescue_health_scale_cap; it is never an elite and always
#     awards the base Tank XP.
#   - If the player is cured some other way, it is released: the marker and
#     the guaranteed drop disappear and it becomes an ordinary (tougher)
#     Tank. It awards the normal Tank XP either way, so nothing about it can
#     be farmed: the next carrier needs a NEW infection, i.e. a real hit.
#
# SPAWN DIRECTOR AND HAZARDS (package 2)
# The old one-shot SpawnTimer (interval x 0.85 every 30 s, capped at level
# 12) is gone. The SpawnDirector node (scripts/director/spawn_director.gd)
# runs a points budget with staged unlocks, per-enemy costs, growing income,
# a bounded reserve and per-tick/live caps, plus endless health, elite and
# mixture curves (DirectorRules). This arena calls it once per PLAYING frame
# (_process) and connects every new enemy in _on_enemy_spawned(). The HUD
# "Difficulty" number is the director's endless time level, unrelated to
# the character level earned from XP.
# Ground hazards (the Bloated Zombie's death puddle) are requested by enemies
# through hazard_requested and owned by the HazardField node
# (scripts/hazards/hazard_field.gd). This arena only forwards requests while
# PLAYING/UPGRADE, advances the field while PLAYING, and asks it for an
# active hazard under the player in the contact poll, which judges it like
# any bite: cures first, then contacts, one global hit immunity.
#
# BOSS EVENTS AND THE OASIS (package 3)
# The BossDirector node (scripts/boss/boss_director.gd) owns boss events:
# schedule (Endless: 300 s, then every 300 s; Survival: one boss at
# survival_duration - 60 s = 240 s), the marked arrival warning, the spawn
# through the SpawnDirector, reduced add pressure, relocations and the boss
# music. The boss is an ordinary enemy node (group "bosses") under Enemies:
# its kill arrives through the SAME defeated signal (one kill, one XP grant,
# one drop roll) and its body/slam hits through the SAME contact poll and
# _try_contact_hit(). This arena calls the director before the SpawnDirector
# each PLAYING frame and reports the kill (_on_enemy_defeated).
# The OasisField node (scripts/oasis/oasis_field.gd) owns the rare oasis.
# Its drinking channel advances in the PHYSICS step right after cure pickups
# and BEFORE the contact poll. An accepted hit interrupts the channel.
# (Package 3 applied a completed channel directly through
# RunState.collect_cure(); package 4 replaced that with the reward choice
# described next.)
#
# CURE ECONOMY AND OASIS REWARDS (package 4)
# Three small per-run models, all created in _ready() and advanced ONLY from
# PLAYING frames, keep the counters and rules out of this orchestrator:
#   cure_economy   CureEconomyModel (scripts/economy/): the ordinary-drop
#                  gates (one success per 30 active s, cooldown starts only
#                  on a real spawn; at most 2 ordinary ground cures; none
#                  while the healthy pouch is full; the global cap of 4) and
#                  the balancing telemetry by cure source. Boss and rescue
#                  cures bypass every gate; at the global cap they replace
#                  an older ordinary pickup, never the current rescue.
#   oasis_rewards  OasisRewardModel (scripts/oasis/): the FROZEN three-gift
#                  offer (Drink / Supplies / Desert Blessing) and the rules
#                  that apply ONE of them to run_state / blessings.
#   blessings      BlessingState (scripts/run/): the one temporary blessing;
#                  its multipliers are pushed to Player (walk speed only,
#                  attack interval with the existing floor).
# Oasis sequence: the channel completes in the physics step (before the
# contact poll, so the old cure/oasis-before-hit priority holds) -> the
# offer is created and frozen -> PLAYING -> OASIS disarms at once -> the
# modal opens deferred, pauses the tree and ducks the music (-8 dB, like an
# upgrade) -> a valid claim applies the gift, tells the field to dry the
# oasis (resolve_reward(true): no faked RunState code for XP/blessings) and
# continues to UPGRADE if levels are queued, else PLAYING. Invalid, stale or
# duplicate clicks re-present the SAME offer and change nothing. A result
# (e.g. a same-frame boss kill win) preempts the modal and cancels the offer.
# Kills and hazard requests landing in the frame the modal was queued still
# count in OASIS, exactly as in UPGRADE.
#
# SURVIVAL VICTORY (package 3; replaces "survive 300 s")
# Victory needs BOTH elapsed_time >= survival_duration AND the Survival boss
# defeated (BossSchedule.survival_requirement_met). _check_survival_victory()
# is the single decision and runs at two points:
#   1. at the start of every PLAYING frame, BEFORE the infection clock moves
#      (a same-frame expiry never beats an eligible win, as before);
#   2. right after a boss kill in _on_enemy_defeated, BEFORE _check_level_up,
#      so a level-up modal queued by the boss's XP cannot delay the win
#      (UPGRADE -> RESULT is an allowed transition).
# If the boss is still alive at the time limit the run goes into OVERTIME:
# the clock keeps counting, the HUD demands the kill, and the infection can
# still end the run. A boss killed before the limit never wins early. Once
# the boss is dead the clock is clamped to the exact limit as before.
#
# AREA TRAVEL (package 5: quicksand, the Sunken Cistern and the way back)
# ONE live arena per run. Travel does NOT reload this scene: the Areas node
# (AreaController, scripts/areas/area_controller.gd) swaps the area VISUAL
# scene inside its AreaRoot and this arena retargets the long-lived systems.
#
# TRAVEL / PERSISTENCE CONTRACT
#   SAME objects before and after (identity, not copies): Player, run_state
#   (RunState), player.upgrades (UpgradeState), cure_economy, blessings,
#   oasis_rewards, bosses.schedule (BossSchedule), director.model
#   (SpawnBudget), every RNG. Therefore mode, character, weapon, ranks,
#   pending choices, level/XP, cures, infection remaining/episode/start
#   duration, immunity, shot and dash cooldowns, the blessing time, the 30 s
#   ordinary-drop cooldown, RNG states, the next boss slot/stage and the run
#   clock are all preserved. The ONLY change to the run is the arrival
#   protection: RunState.immunity_remaining = max(existing, 2 s) (never a
#   cure, never an infection reset). No XP, cure, level, upgrade, blessing
#   refresh or new run is ever granted by travelling. Restart/Title still
#   free this arena, so a new run always starts on the surface from scratch.
#
# FLOW
#   Flow.AREA_TRAVEL is APPENDED (value 6); 0..5 keep their numbers, and it
#   is separate from TRANSITION (Restart/Title scene changes).
#     PLAYING     -> AREA_TRAVEL   a portal channel committed (physics step)
#     AREA_TRAVEL -> PLAYING       arrived (or rolled back), no level queued
#     AREA_TRAVEL -> UPGRADE       arrived with queued levels: the upgrade
#                                  modal follows with the tree STILL paused,
#                                  no unpaused combat frame in the new area
#     AREA_TRAVEL -> RESULT        a same-frame eligible result preempts it
#   Escape, oasis/upgrade modals and level-ups cannot start during it, and a
#   portal can only commit from PLAYING (never from pause, upgrade, oasis,
#   result or a Restart/Title transition).
#
# SEQUENCE (every step checks is_inside_tree(), the flow AND the travel
# generation, so a stale deferred call or tween callback does nothing)
#   1. commit (physics step, after the contact poll, revalidated: boss event,
#      eligible Survival win, cooldown, failed destination) -> AREA_TRAVEL:
#      disarm at once, cancel the pending Double Blast volley/pump cue and a
#      running dash (cooldowns kept), sink cue, music duck. Kills already in
#      flight in this frame still count (XP queued, drops tagged with the
#      old area), like UPGRADE/OASIS.
#   2. deferred: pause the tree, fade to black (travel_fade_seconds).
#   3. swap: load the new visual FIRST. Failure -> rollback (the old visual,
#      music, models and position were never touched; the cooldown starts
#      and a non-home destination is closed for the run). Success -> clear
#      transient actors, move the player to the arrival point (>= 4 m from
#      the destination portal), activate the new visual (old one freed),
#      retarget director/boss/oasis/pickups, relocate the marked rescue
#      carrier and carry the rescue cure, arrival protection, area music.
#   4. fade in, then PLAYING (unpause) or UPGRADE (stay paused).
# Only PLAYING advances clocks, so the whole sequence freezes run time,
# infection, immunity, cooldowns, blessings, pickups, oases and the boss.
#
# TRANSIENTS ON TRAVEL
#   removed without death/XP/drops/puddles: every enemy except the marked
#   rescue carrier, all bullets, melee effects, hazards (and queued ones);
#   relocated: the marked rescue carrier (same node, health, marker) and the
#   rescue cure pickup (same node, SAME remaining lifetime, never a copy);
#   kept hidden: ordinary/boss cures of the other area (they keep ageing and
#   keep counting towards the global cap of 4 and the ordinary cap of 2,
#   but cannot be seen, collected or pointed at) and a surface oasis (its
#   lifetime/cooldown keep running; no new rolls in the cistern).
#   A boss event blocks every portal, so a boss can never be despawned or
#   farmed by travelling, and RunState.rescue_episode is never reset.
#
# OPTIONAL INSIGHT BOSS (package 10: the Thirsting Saint)
# Rank-3 Dune Sight reveals a Mirrored Oasis on the surface (an ordinary
# InsightDiscoveryField site). E within 3 m opens the paused DISCOVERY modal
# (same flow, menu and input safety as the Echo Shrine) with Summon / Leave.
#   - Summon is revalidated at the click: token, proximity, area, rank,
#     identity, ledger room for activation + one reserved completion slot
#     (InsightDiscoveryModel) AND _optional_summon_block_reason() here
#     (BossDirector.optional_block_reason: no event/live boss, regular
#     schedule not due, encounter dormant; plus a due Survival win and the
#     cistern trial). A blocked Summon re-presents the SAME token with the
#     reason on the disabled card; Leave always works.
#   - On success the BossDirector begins an OPTIONAL event (same phases,
#     warning marker, spawn path, pressure, music and HUD as a regular boss,
#     see BossDirector OPTIONAL EVENTS). Travel and further discoveries are
#     blocked by the existing is_event_active() checks.
#   - Its kill arrives through the SAME defeated signal. _on_enemy_defeated
#     recognises it with bosses.is_optional_boss() BEFORE notifying the
#     director, never counts it in boss_kills (the result's "slew the Dune
#     Abomination" line and the Survival requirement are untouched), and
#     pays the reward only if bosses.commit_optional_reward() returns true:
#     run_state.grant_bonus_level() (the normal upgrade modal follows) plus
#     ONE guaranteed ground Cure (source "insight", global pickup cap and
#     replacement rules as for the cistern reward, carried capacity stays 1).
#   - Lost actor / aborted spawn / Leave / a failed summon / Restart / Title /
#     a result: no reward (status toasts come from optional_status_changed).
#   - Same-frame kills in UPGRADE/OASIS/AREA_TRAVEL/MUTATION/DISCOVERY are
#     accepted exactly like other kills; RESULT preempts.
#
# CONTROLLER DISCONNECT AND HELD INPUT (package 11)
# GameInput owns the device-mode state machine; this arena only decides what
# a lost ACTIVE controller means for the run. No new flow state is added:
#   - PLAYING: the run enters the normal PAUSED state at once (infection,
#     boss phases, timers all freeze with the tree) and the pause menu says
#     why. Reconnecting never resumes automatically; Continue (any device)
#     or the pause button resumes explicitly.
#   - UPGRADE / OASIS / MUTATION / DISCOVERY / AREA_TRAVEL / PAUSED: those
#     screens already pause the game and must not be replaced. The request
#     is remembered (_controller_pause_pending); if the controller is STILL
#     lost when the flow next returns to PLAYING (e.g. a travel fade ending
#     on its own), _set_flow enters PAUSED in the same call, so not one
#     unpaused gameplay frame runs without a controller.
#   - RESULT / TRANSITION: ignored; results are never overwritten.
# Keyboard and mouse always keep working, so there is no softlock.
# Every return to PLAYING calls GameInput.suppress_held_gameplay_actions():
# a button still held from closing a modal (Confirm, Attack, Interact) can
# neither fire, dash nor reopen a site until it is released once.
# Interaction uses the semantic `interact` action (E, pad A by default).
# While the stick aims, the mouse cursor is hidden during PLAYING; any mouse
# movement switches back to mouse aim and shows the crosshair again.
# ---------------------------------------------------------------------------
var run_state: RunState
# Package 11 (see CONTROLLER DISCONNECT AND HELD INPUT).
var _controller_pause_pending := false
var _controller_pause_requested := false
var controller_pauses: int = 0
# The run model owns identity; this UI only presents its once-per-run choice.
var mutation_menu: Control
var mutation_rejections := 0
# Insight positions/visuals stay in this arena, while claim IDs stay in the
# run model. There is only one pending discovery offer and one UI owner.
var discoveries: InsightDiscoveryField
var discovery_model := InsightDiscoveryModel.new()
var discovery_menu: Control
var loot_rng := RandomNumberGenerator.new()
# The rescue cure dropped by the carrier (the carrier itself lives in the
# SpawnDirector; rescue_carrier below is a read-only view for old callers).
var rescue_pickup: Node3D = null
# Seconds of active play until the next urgent infection warning beat.
var _warning_cooldown: float = 0.0
# Why the run was lost: &"infection" (countdown ran out) or &"hit" (a hit
# penalty emptied the countdown). Empty for victories.
var defeat_cause: StringName = &""

# Level-up choices accepted this run (each one bought one upgrade rank).
var upgrades_claimed: int = 0

# FROZEN OFFERS. current_offer holds the stable upgrade IDs shown for the
# level-up being resolved. It is generated ONCE when that level-up opens and
# cleared only after a valid choice was accepted. Menu redraws, resizing,
# focus movement and rejected (invalid/stale) submissions reuse it as-is,
# so nothing can reroll the cards. The next queued level-up draws a fresh
# offer from the UPDATED ranks, without unpausing in between.
var upgrade_rng := RandomNumberGenerator.new()
var current_offer: Array[StringName] = []
# Diagnostics for validation: how many offers were drawn and rejected.
var offers_generated: int = 0
var rejected_choices: int = 0
# Contacts ignored because the player was inside Sand Step protection.
var protected_contacts: int = 0
# Package 1 diagnostics (read by validation, never by gameplay).
var immune_contacts: int = 0
var cure_drops: int = 0
var cure_drops_skipped: int = 0
var cure_pickups_expired: int = 0
var warning_beats: int = 0
# Package 2 diagnostics: accepted hits whose source was a ground hazard, and
# hazard requests ignored because the run was not PLAYING/UPGRADE.
var hazard_hits: int = 0
var hazard_requests_ignored: int = 0
# Package 3 diagnostics: boss kills counted by THIS arena (one per real
# kill) and oasis outcomes applied through RunState.collect_cure().
var boss_kills: int = 0
var oasis_heals: int = 0
var oasis_cures_stored: int = 0
# Package 4: oasis gifts claimed by kind (heals/stores above are the Drink
# gift) and rejected/stale reward choices (formerly: full-pouch rejections).
var oasis_supplies: int = 0
var oasis_blessings: int = 0
var oasis_rejections: int = 0
# Package 10 diagnostics (see OPTIONAL INSIGHT BOSS): optional boss kills
# (never part of boss_kills), rewards actually paid, and refused commits.
var optional_boss_kills: int = 0
var optional_rewards_granted: int = 0
var optional_reward_rejections: int = 0
var optional_summons_started: int = 0
var optional_summons_refused: int = 0

# Package 4 models (see CURE ECONOMY AND OASIS REWARDS).
var cure_economy: CureEconomyModel
var oasis_rewards: OasisRewardModel
var blessings: BlessingState

# Package 5 travel state (see AREA TRAVEL). The generation invalidates every
# deferred step / tween callback of an older (or cancelled) travel.
var _travel_generation: int = 0
var _travel_target: StringName = &""
var _travel_tween: Tween
# Diagnostics (validation and the debug inspector; never read by gameplay).
var travels_completed: int = 0
var travel_failures: int = 0
var travel_rejections: int = 0
var travel_enemies_cleared: int = 0
var travel_bullets_cleared: int = 0
var rescue_pickups_carried: int = 0

# Read-only views of state that moved into the SpawnDirector (package 2),
# kept so existing callers and validation keep working unchanged.
var rescue_carrier: Node3D:
	get:
		return director.rescue_carrier if director != null else null
var rescue_carriers_spawned: int:
	get:
		return director.rescue_carriers_spawned if director != null else 0
var enemies_replaced_for_rescue: int:
	get:
		return director.enemies_replaced_for_rescue if director != null else 0
# The live-enemy hard cap, owned by the director (DirectorRules default 80).
# Setting it (validation uses 1) forwards to the director, clamped to 1..120.
var max_enemies: int:
	get:
		return director.max_enemies if director != null else 0
	set(value):
		if director != null:
			director.max_enemies = value

# RunSession persists mode and character choices. Store statistics here so a
# reloaded Arena begins with zero elapsed time, zero kills and level 1.
# Cache the mode at startup so the current run cannot change modes later.
var is_survival := false
var elapsed_time: float = 0.0
var kill_count: int = 0
# Endless time-based difficulty level from the director (HUD only).
var difficulty_level: int = 1

# (Duplicate Game Over requests, late spawn signals and Escape during an
# upgrade or result are now rejected by the flow state machine above.
# Reloading the arena creates a new instance that starts in PLAYING.)


# Package 6: only an explicit debug fixture in a debug engine allocates hooks.
# Normal runs carry neither cheat state nor a dependency on excluded tools.
@export var debug_fixture: bool = false
var debug_hooks: RefCounted
@export var debug_skip_cistern_challenge: bool = false
var cistern_challenge: Node
signal debug_navigation_requested(restart: bool)


func _ready() -> void:
	if debug_fixture and OS.is_debug_build():
		debug_hooks = load("res://scripts/debug/debug_hooks.gd").new(self)
	# Player._ready() has already applied the persistent character choice.
	# Statistics, ranks and the run model remain local and are reset by
	# scene reload.
	run_state = RunState.new(run_rules)
	player.upgrades.allow_disabled_upgrades = debug_hooks != null
	player.upgrades.bind_mutations(run_state.mutations)
	mutation_menu = load("res://scripts/mutation_menu.gd").new()
	mutation_menu.name = "MutationMenu"
	$GameUI.add_child(mutation_menu)
	mutation_menu.reward_chosen.connect(_on_mutation_chosen)
	discoveries = InsightDiscoveryField.new()
	discoveries.name = "InsightDiscoveries"
	add_child(discoveries)
	discoveries.configure(run_state, player, area_seed)
	discoveries.notice.connect(_on_insight_notice)
	discovery_menu = load("res://scripts/insight/insight_discovery_menu.gd").new()
	discovery_menu.name = "InsightDiscoveryMenu"
	$GameUI.add_child(discovery_menu)
	discovery_menu.reward_chosen.connect(_on_discovery_chosen)
	# Package 4 per-run models (fresh on every Restart/Title, see CURE
	# ECONOMY AND OASIS REWARDS). The reward draw gets its own seed derived
	# from oasis_seed, so the oasis appearance sequence is unchanged.
	cure_economy = CureEconomyModel.new(cure_economy_rules)
	oasis_rewards = OasisRewardModel.new(oasis_reward_rules, oasis_seed * 7919 + 13 if oasis_seed != 0 else 0)
	blessings = BlessingState.new()
	if upgrade_seed != 0:
		upgrade_rng.seed = upgrade_seed
	else:
		upgrade_rng.randomize()
	if loot_seed != 0:
		loot_rng.seed = loot_seed
	else:
		loot_rng.randomize()
	upgrade_menu.upgrade_chosen.connect(_on_upgrade_chosen)
	oasis_menu.reward_chosen.connect(_on_oasis_reward_chosen)
	# A new Player starts neutral anyway; this makes the contract explicit.
	player.set_blessing_modifiers(1.0, 1.0)
	pause_menu.toggle_requested.connect(_toggle_pause)
	pause_menu.restart_requested.connect(_change_paused_scene.bind(true))
	pause_menu.title_requested.connect(_change_paused_scene.bind(false))
	is_survival = RunSession.selected_mode == RunSession.Mode.SURVIVAL
	_update_hud()
	Input.set_custom_mouse_cursor(CROSSHAIR, Input.CURSOR_ARROW, Vector2(16, 16))
	player.shot_requested.connect(_spawn_bullet)
	player.melee_requested.connect(_perform_melee)
	player.contact_protection_ended.connect(_on_contact_protection_ended)
	spawn_points.update_positions(camera, player.global_position.y)

	# Package 5: the home area (the surface) is loaded synchronously, so its
	# floor exists before the first physics step. The surface uses this
	# arena's `map` export (AreaDefinition.map is empty for it).
	areas.configure(player, map, area_seed)
	var area_map := areas.get_map()

	# The director owns arrivals from now on (see SPAWN DIRECTOR AND
	# HAZARDS). It is advanced from _process while PLAYING only; the first
	# Walker arrives after about one second of play, as before. Every enemy
	# it creates is announced through enemy_spawned before entering the tree.
	director.enemy_spawned.connect(_on_enemy_spawned)
	director.configure(player, camera, spawn_points, enemies, area_map, spawn_seed,
		run_state.rules.rescue_health_multiplier)
	# New hazards sit at the player's ground height.
	hazards.ground_reference = player
	# Package 3: boss events and the oasis. Both are advanced only from
	# PLAYING frames below; the boss director hands the music back to the
	# map cue after a boss dies (package 5: the CURRENT AREA's cue).
	var map_cue: StringName = areas.get_music_cue()
	bosses.configure(player, camera, director, hazards, map_cue, is_survival,
		maxf(0.1, survival_duration), boss_seed)
	# Package 10: status toasts of the optional Insight boss.
	bosses.optional_status_changed.connect(_on_optional_status_changed)
	oases.configure(player, oasis_seed)
	# Package 5: bounds / oasis presence / pickups of the starting area.
	_apply_area_context(false)
	# The encounter lives for the whole run, so repeat visits cannot reset it
	# or farm its reward. Only explicit headless/debug fixtures may bypass it.
	if not (debug_hooks != null and debug_skip_cistern_challenge):
		cistern_challenge = load("res://scripts/challenges/cistern_challenge.gd").new()
		add_child(cistern_challenge)
		cistern_challenge.configure(self)

	# GameAudio is an autoload, so it survives this scene. Cut stingers or
	# enemy sounds left over from a previous run (Restart reloads this scene
	# while a result stinger may still be ringing), then hand the music over:
	# the title theme fades out unless this map requests its own cue. Desert
	# Dunes requests &"desert_combat" (the "Revenant Dunes" loop), which
	# replaces the title on the single music player and starts from its
	# first bar on every new run or Restart. If it is still rendering in
	# the background, GameAudio starts it as soon as it is ready.
	# (Package 5: the cue comes from the starting area, i.e. this map.)
	GameAudio.stop_gameplay_sfx()
	if map_cue != &"":
		GameAudio.play_music(map_cue)
	else:
		GameAudio.stop_music(0.6)
	# Package 11: controller loss and aim-source cursor (see CONTROLLER
	# DISCONNECT AND HELD INPUT). Disconnected again in _exit_tree.
	GameInput.active_controller_lost.connect(_on_active_controller_lost)
	GameInput.aim_source_changed.connect(_on_aim_source_changed)
	# The button that started the run (Play) must be released before it can
	# act as Attack/Interact in this new arena.
	GameInput.suppress_held_gameplay_actions()
	_apply_gameplay_cursor()


func _on_active_controller_lost(_device: int) -> void:
	if flow_state == Flow.PLAYING:
		_controller_pause_requested = true
		if _set_flow(Flow.PAUSED):
			controller_pauses += 1
	elif flow_state != Flow.RESULT and flow_state != Flow.TRANSITION:
		_controller_pause_pending = true


func _on_aim_source_changed(_source: int) -> void:
	_apply_gameplay_cursor()


func _apply_gameplay_cursor() -> void:
	# Hidden only while PLAYING with stick aim; every other case shows it.
	if DisplayServer.get_name() == "headless":
		return
	var hide_cursor: bool = flow_state == Flow.PLAYING and GameInput.is_stick_aim()
	Input.mouse_mode = Input.MOUSE_MODE_HIDDEN if hide_cursor else Input.MOUSE_MODE_VISIBLE


func _set_flow(next: Flow) -> bool:
	# THE single transition boundary. Returns false (and changes nothing) for
	# a transition that FLOW_TRANSITIONS does not allow, which is how stale
	# deferred calls and late signals are neutralized.
	if not can_enter_flow(next):
		rejected_flow_transitions += 1
		return false
	var previous := flow_state
	flow_state = next
	flow_history.append(next)
	if flow_history.size() > FLOW_HISTORY_LIMIT:
		flow_history.remove_at(0)
	_enter_flow(next, previous)
	# Package 11: a controller lost behind a modal pauses the run the moment
	# play would resume without it (see CONTROLLER DISCONNECT AND HELD INPUT).
	if next == Flow.PLAYING and flow_state == Flow.PLAYING and _controller_pause_pending:
		_controller_pause_pending = false
		if GameInput.is_controller_lost():
			_controller_pause_requested = true
			if _set_flow(Flow.PAUSED):
				controller_pauses += 1
	return true


func can_enter_flow(next: Flow) -> bool:
	return (FLOW_TRANSITIONS[flow_state] as Array).has(next)


func _enter_flow(state: Flow, previous: Flow) -> void:
	# Entry effects per state. Keep these idempotent: PAUSED can be entered
	# from PLAYING (Escape) or from TRANSITION (a failed scene change).
	# Package 11: no rumble may continue under any menu or result.
	if state != Flow.PLAYING:
		GameInput.stop_rumble()
	match state:
		Flow.PLAYING:
			pause_menu.hide_menu()
			upgrade_menu.hide()
			oasis_menu.hide()
			mutation_menu.hide()
			discovery_menu.hide()
			player.combat_enabled = true
			Input.set_custom_mouse_cursor(CROSSHAIR, Input.CURSOR_ARROW, Vector2(16, 16))
			# Bring the music back to full level as the fight resumes.
			GameAudio.set_music_ducked(false)
			get_tree().paused = false
			# Package 11: whatever closed the menu must be released first.
			GameInput.suppress_held_gameplay_actions()
			_apply_gameplay_cursor()
		Flow.PAUSED:
			player.combat_enabled = false
			Input.set_custom_mouse_cursor(null)
			get_tree().paused = true
			if previous == Flow.PLAYING:
				GameAudio.stop_gameplay_sfx()
				GameAudio.set_music_ducked(true)
			pause_menu.present(_controller_pause_requested)
			_controller_pause_requested = false
			_apply_gameplay_cursor()
		Flow.UPGRADE:
			discovery_menu.hide()
			mutation_menu.hide()
			# Disarm now; pause/open outside the active physics callback.
			# Until the deferred pause applies, a shot in this frame would be
			# rejected by _spawn_bullet but could still play its sound.
			# From OASIS (package 4) the tree is already paused and stays so:
			# the gift modal closes and the upgrade modal follows directly.
			player.combat_enabled = false
			oasis_menu.hide()
			_open_upgrade.call_deferred()
		Flow.OASIS:
			# Package 4: same pattern as UPGRADE. Disarm now; pause, duck and
			# present the frozen offer outside the active physics callback.
			player.combat_enabled = false
			_open_oasis_reward.call_deferred()
		Flow.MUTATION:
			discovery_menu.hide()
			# Stop combat synchronously, then open safely outside physics.
			# OASIS/UPGRADE hand over without an intervening gameplay frame.
			player.combat_enabled = false
			oasis_menu.hide()
			upgrade_menu.hide()
			_open_mutation.call_deferred()
		Flow.DISCOVERY:
			player.combat_enabled = false
			# Interrupt partial channels so closing the menu never causes an
			# immediate unintended oasis/portal activation under the player.
			areas.interrupt_channel()
			oases.interrupt()
			_open_discovery.call_deferred()
		Flow.RESULT:
			discovery_menu.hide()
			discovery_model.cancel()
			mutation_menu.hide()
			# Permanently disarm this run's player: no more shots, and a pending
			# shotgun pump or Double Blast volley is frozen so it can never
			# sound over the result screen.
			player.combat_enabled = false
			upgrade_menu.hide()
			# Package 4: a result preempts an open (or queued) oasis gift modal;
			# the stale offer is cancelled, so no late click can claim it.
			oasis_menu.hide()
			oasis_rewards.cancel()
			# The cure arrow belongs to a live run; hide it under the result.
			hud.update_locator(false, Vector2.ZERO)
			# Package 3: so do the boss/oasis arrows, banner and bars. The
			# boss director and oasis field stop at once (idempotent; repeated
			# in _show_result), cancelling a pending boss-death music restore
			# before any later frame could apply it.
			hud.hide_event_widgets()
			if cistern_challenge != null:
				cistern_challenge.hide_objective()
			bosses.shutdown()
			oases.shutdown()
			# Package 5: a result preempts a travel (same-frame boss win) or a
			# pending commit: the fade tween dies, the commit is dropped (the
			# portal and the run's models stay as they are) and every queued
			# travel step finds the wrong flow and does nothing.
			_kill_travel_tween()
			if areas != null and areas.model != null:
				areas.model.cancel_commit()
			# call_deferred() schedules the method outside the active physics
			# callback, rather than changing the paused state inside an area
			# query. Contact and timeout may occur very close together; only
			# the first accepted outcome reaches this state.
			_show_result.call_deferred(_result_victory)
		Flow.TRANSITION:
			# Lock every pause-menu action while Godot replaces the scene.
			pause_menu.set_busy(true)
		Flow.AREA_TRAVEL:
			# Package 5 (see AREA TRAVEL). Disarm NOW and cancel what would
			# carry over into the new area (pending volley, pump cue, a dash
			# in progress); every cooldown is preserved. Pause/fade/swap run
			# deferred, outside the physics callback that committed.
			player.combat_enabled = false
			player.cancel_transient_actions()
			GameAudio.play_sfx(&"quicksand_sink")
			GameAudio.set_music_ducked(true)
			_travel_fade_out.call_deferred(_travel_generation)
	# Package 11: every state shows the cursor except PLAYING with stick aim.
	_apply_gameplay_cursor()


func _toggle_pause() -> void:
	# This method is called by the Always-processing overlay, even when the
	# arena itself cannot receive input. Escape toggles PLAYING <-> PAUSED
	# only; in UPGRADE, OASIS, RESULT or TRANSITION the request is ignored,
	# so it can never skip a required choice or revive a finished run.
	if flow_state == Flow.PLAYING:
		if _set_flow(Flow.PAUSED):
			GameAudio.play_sfx(&"ui_select")
	elif flow_state == Flow.PAUSED:
		if _set_flow(Flow.PLAYING):
			GameAudio.play_sfx(&"ui_back")


func _change_paused_scene(restart: bool) -> void:
	if flow_state != Flow.PAUSED or pause_menu.busy:
		return
	if debug_hooks != null:
		debug_navigation_requested.emit(restart)
		return
	_set_flow(Flow.TRANSITION)
	GameAudio.play_sfx(&"ui_confirm" if restart else &"ui_back")
	# The paused flag belongs to SceneTree and survives scene replacement.
	# Clear it before loading, restoring it if Godot rejects the request.
	get_tree().paused = false
	var error: Error
	if restart:
		error = get_tree().reload_current_scene()
	else:
		error = get_tree().change_scene_to_file("res://scenes/title_screen.tscn")
	if error != OK:
		# TRANSITION -> PAUSED re-pauses and re-presents (unlocked) the menu.
		_set_flow(Flow.PAUSED)
		push_error("Could not leave pause menu. Error: %s" % error)
		return
	# Restart requests the same music cue. Stop the old instance first so
	# GameAudio's idempotent play_music() starts the new run from bar one.
	GameAudio.stop_music(0.0)
	GameAudio.set_music_ducked(false)


func _physics_process(delta: float) -> void:
	# Overlap-based run events, once per physics step and only while PLAYING
	# (the tree is paused in PAUSED/UPGRADE/RESULT anyway; the state check
	# also covers the frame before a deferred pause or scene change applies).
	# Order matters, see SIMULTANEOUS EVENTS: cures first, then (package 3)
	# the oasis channel, then hits. A drink completed in this step is
	# therefore applied (healing grants the normal immunity) before a bite
	# in the same step is judged, exactly like a cure pickup.
	# Package 5: the portal channel runs LAST, after the contact poll, so an
	# accepted hit in this same step resets it first (shared pipeline:
	# _try_contact_hit -> areas.interrupt_channel()) and can never be skipped
	# by a travel committing in the same step.
	if flow_state != Flow.PLAYING:
		return
	_collect_touching_cures()
	if flow_state == Flow.PLAYING:
		_advance_oasis_channel(delta)
	if flow_state == Flow.PLAYING:
		_poll_contact_hits()
	if flow_state == Flow.PLAYING:
		_advance_portal_channel(delta)


func _process(delta: float) -> void:
	# delta is elapsed frame time in seconds. Pausing the tree stops this
	# callback, so only active gameplay counts. The state check also freezes
	# the clock immediately while a deferred modal/result call is pending,
	# and during the one unpaused frame of a pause-menu TRANSITION. The
	# infection countdown, hit immunity, cure lifetimes and the warning
	# cadence all advance HERE and nowhere else, so they freeze together.
	if flow_state != Flow.PLAYING:
		return
	# A recovery queued behind another modal/travel must not lose its offer.
	# Ordinary Cure healing opens immediately; this also handles debug hooks.
	if _try_open_mutation():
		return
	elapsed_time += delta
	if is_survival:
		var limit := maxf(0.1, survival_duration)
		if bosses.is_first_boss_defeated():
			# The boss already fell: clamp to the exact limit to avoid a result
			# just above five minutes caused by the last frame crossing the
			# deadline. With the boss still alive the clock runs on (OVERTIME).
			elapsed_time = minf(elapsed_time, limit)
		# Victory is decided BEFORE the infection clock moves in this frame
		# (see SIMULTANEOUS EVENTS and SURVIVAL VICTORY).
		if _check_survival_victory():
			return

	# Infection and immunity tick with the run clock. An expiry is final.
	# The optional fixture hook guards expiry BEFORE the model judges it.
	# No shared RunRules or normal-run clocks are changed by developer tools.
	if debug_hooks != null:
		debug_hooks.guard_clock(delta)
	if run_state.advance(delta) == RunState.TICK_EXPIRED:
		defeat_cause = &"infection"
		_update_hud()
		_finish_run(false)
		return
	_advance_cure_pickups(delta)
	# Package 4: the ordinary-drop cooldown and the blessing timer count
	# ACTIVE play only (this point is never reached outside PLAYING).
	cure_economy.advance(delta)
	_advance_blessing(delta)
	# The rescue gets its slot before the normal schedule spends this frame.
	_update_rescue()
	# Package 3: the boss director first, so this frame's add pressure (and a
	# boss emerging into a full arena) is known before ordinary arrivals.
	# Finish the current challenge wave before starting a newly due boss.
	# Between waves the due boss keeps priority and the next wave waits.
	# Existing events always advance; no boss schedule/time is reset.
	if cistern_challenge == null or cistern_challenge.allows_boss_advance():
		bosses.advance(delta, elapsed_time)
	if cistern_challenge != null:
		cistern_challenge.advance(delta)
		if flow_state != Flow.PLAYING:
			return
	director.advance(delta, elapsed_time)
	hazards.advance(delta)
	oases.advance(delta, elapsed_time)
	# Package 5: discovery schedule, forming warnings and the global reuse
	# cooldown (ACTIVE time only, like everything above).
	_advance_areas(delta)
	_update_infection_warning(delta)

	# The director derives the endless difficulty level from active time
	# (1 + floor(time / 30 s), no upper limit; HUD only).
	difficulty_level = director.get_difficulty_level()
	player.set_status_visuals(run_state.is_infected(), run_state.get_warning_level(),
		run_state.is_immune(), elapsed_time)
	_update_locator()
	_update_hud()
	discoveries.block_hint = _discovery_block_reason()
	discoveries.advance()


func _update_hud() -> void:
	# Let the HUD script own label paths and display formatting. The arena
	# remains the single source of truth for statistics and the time limit.
	hud.update_run(is_survival, elapsed_time, kill_count, difficulty_level, maxf(0.1, survival_duration))
	hud.update_level(run_state.level, run_state.xp, run_state.xp_to_next_level())
	# The bar and the "/ 27s" suffix use THIS infection's start duration, which
	# shrinks with every infection of the run (RunState SHRINKING COUNTDOWN).
	hud.update_condition(run_state.is_infected(), run_state.infection_remaining,
		run_state.get_infection_duration(), run_state.immunity_remaining,
		run_state.get_warning_level(), run_state.cures, run_state.get_capacity(), elapsed_time)
	# Package 11: source messages; the HUD translates them.
	var identity := LocText.mark("Human")
	var mutation := MutationState.get_definition(run_state.mutations.get_id())
	if mutation != null:
		identity = mutation.display_name
	hud.update_character(player.character.display_name, player.weapon.display_name, identity, run_state.insight.get_rank())
	_update_ability_hud()
	_update_event_hud()


func _update_event_hud() -> void:
	# Package 3: boss bar / arrival banner / schedule line and the oasis
	# status. The nodes hand over plain data; the HUD formats it. Under a
	# result (a fatal hit updates the HUD after entering RESULT) everything
	# stays hidden.
	if flow_state == Flow.RESULT:
		hud.hide_event_widgets()
		return
	if bosses != null and bosses.schedule != null:
		hud.update_boss(bosses.get_hud_state(elapsed_time), is_survival, elapsed_time, maxf(0.1, survival_duration))
	if oases != null and oases.model != null:
		# Package 4: every player can drink (a full pouch still has two other
		# gifts), so "can benefit" is simply "the run can still use it".
		hud.update_oasis(oases.is_active(), oases.get_distance_to_player(), oases.get_channel_ratio(),
			oases.is_player_inside(), _oasis_can_reward(), oases.get_lifetime_remaining(),
			run_state.cures, run_state.get_capacity())
	if blessings != null:
		hud.update_blessing(blessings.describe_active(), blessings.get_ratio())
	if areas != null and areas.model != null:
		hud.update_portal(areas.get_hud_state(_portal_block_reason()))


func _accepts_same_frame_events() -> bool:
	# Kills and hazard requests are accepted while PLAYING, and in the
	# states a PLAYING physics step can enter mid-frame (UPGRADE, since
	# package 4 OASIS, since package 5 AREA_TRAVEL): a bullet that was
	# already resolving in that step still lands. RESULT, PAUSED and
	# TRANSITION reject them. (During AREA_TRAVEL the actors are cleared at
	# the swap, so only kills before it can arrive.)
	# MUTATION follows the same same-frame rule: resolving bullets may still
	# grant XP or a winning boss kill before the deferred pause takes effect.
	return flow_state == Flow.PLAYING or flow_state == Flow.UPGRADE or flow_state == Flow.OASIS \
		or flow_state == Flow.AREA_TRAVEL or flow_state == Flow.MUTATION or flow_state == Flow.DISCOVERY


func _check_survival_victory() -> bool:
	# THE Survival victory decision (see SURVIVAL VICTORY): the full time AND
	# the Survival boss defeated. Returns true when it ended the run.
	if not is_survival or not can_enter_flow(Flow.RESULT):
		return false
	if not bosses.survival_requirement_met(elapsed_time):
		return false
	_update_hud()
	_finish_run(true)
	return true


func _update_ability_hud() -> void:
	# Ability lines come from stats, not from character IDs: any character
	# that owns a dash or a Whirlwind period gets the same feedback.
	# Package 11: translated each frame; {input:dash} shows the LIVE dash
	# binding ([Space], [LT], a rebound key ...) instead of a fixed "[Space]".
	var lines := PackedStringArray()
	var dash_ratio := -1.0
	if player.has_dash():
		var total: float = maxf(player.get_dash_cooldown_total(), 0.001)
		var remaining: float = player.dash_cooldown_remaining
		if remaining <= 0.0:
			lines.append(LocText.tr_format("Sand Step {input:dash}: READY"))
		else:
			lines.append(LocText.tr_format("Sand Step: {seconds}s", {"seconds": "%.1f" % remaining}))
		dash_ratio = clampf(1.0 - remaining / total, 0.0, 1.0)
	var swings: int = player.get_whirlwind_swings_left()
	if swings == 0:
		lines.append(LocText.translate("Whirlwind: next swing"))
	elif swings > 0:
		lines.append(LocText.tr_format("Whirlwind in {count} swings", {"count": swings + 1}))
	hud.update_abilities("\n".join(lines), dash_ratio)


func _on_enemy_spawned(enemy: Node3D) -> void:
	# The director announces every new enemy (ordinary arrivals, scripted
	# spawns and the rescue carrier) BEFORE it enters the tree. One place
	# connects the context signals, so every enemy reports hits, kills and
	# hazard requests the same way. The enemy's instance ID travels with its
	# hazard requests, so HazardField can ignore a duplicate from one death.
	enemy.player_touched.connect(_on_player_touched)
	enemy.defeated.connect(_on_enemy_defeated)
	enemy.hazard_requested.connect(_on_hazard_requested.bind(enemy.get_instance_id()))


func _on_hazard_requested(definition: HazardDefinition, at_position: Vector3, source_id: int) -> void:
	# A hazard (e.g. a death puddle) is only accepted while the run is live:
	# PLAYING, or UPGRADE/OASIS for a kill in the frame that opened the modal
	# (the kill itself still counts there too, see _on_enemy_defeated). The
	# field creates it at the end of the frame, outside this physics callback.
	if not _accepts_same_frame_events():
		hazard_requests_ignored += 1
		return
	hazards.request_hazard(definition, at_position, source_id)


func _spawn_bullet(origin: Vector3, direction: Vector3, payload: AttackPayload, critical: bool) -> void:
	if flow_state != Flow.PLAYING:
		return
	if bullets.get_child_count() >= MAX_LIVE_BULLETS:
		return
	# Shotgun pellets use the existing cyan visuals and collision sweep,
	# but expire quickly to limit their range. Different pellets may
	# legitimately hit the same Tank; one pellet never hits it twice.
	# configure() copies the payload snapshot (damage, speed, lifetime,
	# pierce/ricochet budgets) before the bullet enters the tree.
	var bullet := BULLET_SCENE.instantiate()
	bullet.direction = direction
	bullet.configure(payload, critical)
	bullets.add_child(bullet)
	bullet.global_position = origin


func _perform_melee(origin: Vector3, direction: Vector3, payload: AttackPayload, critical: bool) -> void:
	if flow_state != Flow.PLAYING:
		return
	# Use one angular/distance test per living enemy, once per swing.
	# Animation is visual only, so lingering in the slash never adds hits.
	# A Whirlwind swing is the same single test with a full 360-degree arc:
	# it still counts as ONE attack and hits every enemy at most once.
	var reach := payload.reach
	var arc := 360.0 if payload.is_whirlwind else payload.arc_degrees
	var slash := MELEE_SLASH.new()
	effects.add_child(slash)
	slash.configure(origin, direction, reach, arc, payload.is_whirlwind)
	for enemy in enemies.get_children():
		if enemy.is_dead or absf(enemy.global_position.y - player.global_position.y) > 1.0:
			continue
		# Package 3: an intangible boss (underground) cannot be slashed, and
		# a wide body adds its extra radius to the reach (both hooks are
		# neutral for every package 0-2 enemy).
		if not enemy.can_take_damage():
			continue
		# Package 11: the sector test lives in MeleeArc (same maths as before:
		# centre distance <= reach + radius bonus, angle <= arc/2, the centre
		# itself always hit, Whirlwind skips the angle).
		if not MeleeArc.contains(player.global_position, direction, enemy.global_position, reach, arc,
				enemy.get_hit_radius_bonus()):
			continue
		var offset: Vector3 = enemy.global_position - player.global_position
		offset.y = 0.0
		var away := offset.normalized()
		var amount := payload.hit_damage(enemy, critical)
		var killed: bool = enemy.take_hit(amount)
		# Surviving targets retreat briefly; dead targets keep their squash.
		# Continue the whole swing even if one kill queues an upgrade menu.
		if killed:
			continue
		enemy.apply_knockback(away, payload.knockback)
		# Bleeding Edge: only survivors bleed, the stack size is capped by
		# the snapshot and enemy.gd, and bleed ticks never re-apply bleed.
		if payload.bleed_stacks > 0 and payload.bleed_fraction > 0.0:
			enemy.apply_bleed(amount * payload.bleed_fraction, payload.bleed_duration, payload.bleed_stacks)


# ------------------------------------------------------------ contact hits --

func _on_player_touched(enemy: Node3D) -> void:
	# body_entered of one enemy (a NEW overlap). It is deliberately NOT
	# judged here. Godot emits area signals in flush_queries() at the START
	# of a physics iteration, before any _physics_process(); judging here
	# would let a hit overtake a cure reached in the same step. The poll in
	# _physics_process (cures first, then hits) sees this same overlap a
	# moment later in the same iteration, so nothing is delayed or lost.
	# Only contacts arriving during Sand Step protection are counted here,
	# as a diagnostic of "postponed" contacts.
	if flow_state == Flow.PLAYING and is_instance_valid(enemy) and player.is_contact_protected():
		protected_contacts += 1


func _poll_contact_hits() -> void:
	# Ask every live enemy whether it is still touching the player, but only
	# when such a contact could count (no Sand Step protection, no immunity).
	# At most 120 cheap overlap queries per physics step, and none at all
	# during the 2 s immunity that follows every accepted hit.
	if player.is_contact_protected() or not run_state.can_be_hit():
		return
	for enemy in enemies.get_children():
		if enemy.has_method("is_touching_player") and enemy.is_touching_player():
			if _try_contact_hit(enemy):
				return
	# Package 2: an ACTIVE ground hazard under the player is judged by the
	# very same path (same immunity, same Sand Step protection, same
	# cures-first order, since this poll always runs after the cure check).
	# There is no separate hazard damage timer: standing in a puddle hits
	# again only once the global immunity has run out.
	var hazard: Node3D = hazards.find_touching(player.global_position)
	if hazard != null:
		_try_contact_hit(hazard)


func _on_contact_protection_ended() -> void:
	# body_entered fires once per entry. An enemy entered during the dash and
	# still overlapping now must count, so re-check immediately at the end of
	# Sand Step protection (the regular poll would also catch it in the next
	# physics step; doing it here keeps the same-step behavior of package 0).
	# A dash helps you slip THROUGH a gap, not stand inside a zombie.
	if flow_state != Flow.PLAYING:
		return
	# This callback can arrive from Player before Arena's regular physics
	# poll. Preserve the same cure-before-contact priority here as well:
	# ending a dash on a cure must not take a fatal hit before collecting it.
	# Package 3: the oasis channel keeps the same "before contacts" place
	# here, with ZERO added time: this step's time was already credited by
	# _physics_process, so nothing is counted twice; a drink can only
	# complete while time is added, and is resolved at that moment.
	_collect_touching_cures()
	if flow_state == Flow.PLAYING:
		_advance_oasis_channel(0.0)
	if flow_state == Flow.PLAYING:
		_poll_contact_hits()


func _try_contact_hit(enemy: Node3D) -> bool:
	# Returns true when the contact was ACCEPTED as a hit (it changed the
	# run state), false when it was ignored for any reason. `enemy` is any
	# infection source: a zombie, or (package 2) a ground hazard. Both answer
	# can_infect(); a dead zombie or a puddle that is still warning, fading
	# or evicted is ignored without touching the immunity.
	if flow_state != Flow.PLAYING:
		return false
	if enemy == null or not is_instance_valid(enemy):
		return false
	if enemy.has_method("can_infect"):
		if not enemy.can_infect():
			return false
	elif enemy.is_dead:
		return false
	if player.is_contact_protected():
		# Postponed, not forgiven: the poll re-checks after protection ends.
		protected_contacts += 1
		return false
	if debug_hooks != null:
		if debug_hooks.suppress_contact():
			return false
		debug_hooks.guard_hit()
	var result := run_state.register_hit()
	if result == RunState.HIT_IMMUNE:
		immune_contacts += 1
		return false
	if result == RunState.HIT_ENDED:
		return false
	if enemy.is_in_group(&"hazards"):
		hazard_hits += 1
	# Package 3: every ACCEPTED hit interrupts an oasis drink in progress.
	oases.interrupt()
	# Package 5: ... and a portal channel (the same shared pipeline).
	areas.interrupt_channel()
	# Package 11: optional controller rumble mirrors the hit severity. It is
	# scaled/disabled by the player's setting and stopped by every menu.
	if result == RunState.HIT_CURED:
		# The bite still lands (sound and flash), but the carried cure
		# removes the infection at once: heal cue and green flash.
		GameAudio.play_sfx(&"infection_hit")
		GameAudio.play_sfx(&"cure_heal")
		hud.flash(&"cure")
		GameInput.rumble(0.25, 0.3, 0.15)
	elif result == RunState.HIT_INFECTED:
		GameAudio.play_sfx(&"infection_hit")
		hud.flash(&"hit")
		_warning_cooldown = 0.0
		GameInput.rumble(0.5, 0.7, 0.3)
	elif result == RunState.HIT_WORSENED:
		GameAudio.play_sfx(&"infection_hit", WORSENED_HIT_PITCH)
		hud.flash(&"hit")
		GameInput.rumble(0.5, 0.8, 0.3)
	elif result == RunState.HIT_FATAL:
		GameAudio.play_sfx(&"infection_hit", WORSENED_HIT_PITCH)
		hud.flash(&"hit")
		defeat_cause = &"hit"
		_finish_run(false)
	_update_hud()
	return true


# ---------------------------------------------------------------- cures --

func _collect_touching_cures() -> void:
	# Polled overlap (see cure_pickup.gd for why). Each pickup can be taken
	# exactly once: consume() flags it before freeing, and is_touching()
	# ignores consumed pickups. A full inventory leaves the cure lying.
	for pickup in pickups.get_children():
		if not pickup.is_touching(player):
			continue
		var result := run_state.collect_cure()
		if result != RunState.PICKUP_HEALED and result != RunState.PICKUP_STORED:
			# FULL (or the run already ended): every other pickup would get
			# the same answer, so stop here and leave them on the ground.
			return
		if pickup == rescue_pickup:
			rescue_pickup = null
		pickup.consume()
		# Package 4 telemetry: one ground pickup, attributed to its source.
		cure_economy.record_pickup(pickup.source, result == RunState.PICKUP_HEALED)
		if result == RunState.PICKUP_HEALED:
			GameAudio.play_sfx(&"cure_heal")
			hud.flash(&"cure")
			_on_infection_cleared()
		else:
			GameAudio.play_sfx(&"cure_pickup")
		_update_hud()
		if flow_state != Flow.PLAYING:
			return


func _oasis_can_reward() -> bool:
	# Package 4: a full pouch no longer blocks the channel (Supplies and the
	# Desert Blessing are still useful), so any live run may drink.
	return not run_state.expired


func _advance_oasis_channel(delta: float) -> void:
	# Physics step, PLAYING only, after cure pickups and before the contact
	# poll (see BOSS EVENTS AND THE OASIS). Package 4: a completed channel no
	# longer applies a cure here. It FREEZES the three-gift offer and enters
	# Flow.OASIS; because _physics_process re-checks the flow before the
	# contact poll, a bite in this same step is not judged (it is not lost
	# either: the poll sees a still-touching zombie once play resumes).
	# Called with delta 0.0 when Sand Step protection ends: zero time can
	# never complete a channel (OasisModel), so nothing is credited twice.
	var event: StringName = oases.advance_channel(delta, _oasis_can_reward())
	if event != OasisModel.EVENT_CHANNEL_COMPLETE:
		return
	if not can_enter_flow(Flow.OASIS):
		# Defensive: only PLAYING reaches this point. Leave the oasis intact.
		oases.resolve_reward(false)
		return
	oasis_rewards.create_offer(run_state, blessings, _oasis_preview_context())
	_set_flow(Flow.OASIS)


func _oasis_preview_context() -> Dictionary:
	# Live numbers for the blessing card ("Attack interval 0.20s -> 0.17s").
	return {
		"interval": player.get_stats().interval,
		"interval_floor": player.get_attack_interval_floor(),
		"walk_speed": player.movement_speed * run_state.mutations.multiplier(&"move_multiplier"),
	}


func _open_oasis_reward() -> void:
	# Deferred from _enter_flow(OASIS). Same guards as _open_upgrade(): a
	# result decided after this call was queued, or an arena that already
	# left the tree (Restart/Title), must not open a modal.
	if not is_inside_tree() or flow_state != Flow.OASIS:
		return
	Input.set_custom_mouse_cursor(null)
	get_tree().paused = true
	# The same -8 dB duck as the upgrade modal; restored by PLAYING, kept if
	# an upgrade modal follows directly.
	GameAudio.set_music_ducked(true)
	GameAudio.play_sfx(&"oasis_reward_open")
	_present_oasis_reward()


func _present_oasis_reward() -> void:
	# Shows the FROZEN offer. create_offer() returns the pending one if it
	# exists, so a redraw can never reroll it.
	oasis_rewards.create_offer(run_state, blessings, _oasis_preview_context())
	oasis_menu.present(oasis_rewards.options, oasis_rewards.token)


func _on_oasis_reward_chosen(offer_token: int, kind: StringName) -> void:
	# The modal emitted one click. Only meaningful while OASIS; a late
	# emission (after a result, or after the gift was already claimed) is
	# ignored. OasisRewardModel validates token/kind/availability and
	# applies the gift to run_state / blessings; a rejection changes nothing
	# and re-presents the SAME offer.
	if flow_state != Flow.OASIS:
		oasis_rejections += 1
		return
	var result: Dictionary = oasis_rewards.claim(offer_token, kind, run_state, blessings)
	if not bool(result.get("ok", false)):
		oasis_rejections += 1
		if oasis_rewards.has_offer():
			oasis_menu.present(oasis_rewards.options, oasis_rewards.token)
		return
	# ONE gift per oasis: it dries up only now, after a valid claim.
	oases.resolve_reward(true)
	var outcome := StringName(result.get("outcome", &""))
	if outcome == OasisRewardModel.OUTCOME_HEALED:
		# RunState.collect_cure() healed: normal 2 s immunity, episode kept.
		oasis_heals += 1
		GameAudio.play_sfx(&"oasis_heal")
		hud.flash(&"cure")
		hud.show_toast(LocText.msg("The oasis cleansed the infection!"))
		_on_infection_cleared()
	elif outcome == OasisRewardModel.OUTCOME_STORED:
		oasis_cures_stored += 1
		GameAudio.play_sfx(&"oasis_heal")
		hud.show_toast(LocText.msg("The oasis filled a cure flask (+1 cure)"))
	elif outcome == OasisRewardModel.OUTCOME_SUPPLIES:
		oasis_supplies += 1
		# ui_confirm (UI group), not upgrade_choose: an upgrade modal may
		# follow at once and its unlock jingle shares the upgrade group's
		# throttle, which would otherwise swallow it.
		GameAudio.play_sfx(&"ui_confirm")
		hud.show_toast(LocText.msg("Supplies found: +{xp} XP", {"xp": int(result.get("xp", 0))}))
	elif outcome == OasisRewardModel.OUTCOME_BLESSING:
		oasis_blessings += 1
		_apply_blessing_modifiers()
		GameAudio.play_sfx(&"blessing_gain")
		var blessing: BlessingDefinition = result.get("blessing", null)
		if blessing != null:
			hud.show_toast(LocText.msg("{blessing}: {effect}", {"blessing": LocText.msg(blessing.display_name),
				"effect": blessing.describe_effect_msg()}))
	_update_hud()
	if _try_open_mutation():
		return
	if run_state.pending_level_ups > 0:
		# Supplies (or a same-frame kill) gained a level: OASIS -> UPGRADE
		# directly. The tree stays paused, so no combat frame runs between
		# the two modals.
		_set_flow(Flow.UPGRADE)
	else:
		_set_flow(Flow.PLAYING)


# ------------------------------------------------------------ blessings --

func _apply_blessing_modifiers() -> void:
	# Push the CURRENT multipliers (1.0 when no blessing is active). Called
	# when a blessing starts, refreshes, is replaced or expires.
	player.set_blessing_modifiers(blessings.get_move_multiplier(), blessings.get_attack_rate_multiplier())


func _advance_blessing(delta: float) -> void:
	# PLAYING frames only (from _process): menus freeze the blessing time.
	if blessings.advance(delta) == BlessingState.EVENT_EXPIRED:
		_apply_blessing_modifiers()
		hud.show_toast(LocText.msg("The desert blessing fades"))


func get_economy_telemetry() -> Dictionary:
	# Package 4 balancing snapshot (plain data; query any time, e.g. from a
	# validation script or at the end of a run). Counter meanings:
	#   cure      CureEconomyModel.snapshot(): ordinary-drop opportunities,
	#             rolls, successes, suppressions by gate, and spawned /
	#             picked_up (healed|stored) / expired / replaced by SOURCE
	#   oasis     OasisRewardModel.snapshot(): offers and claimed gifts
	#   blessing  BlessingState.stats_snapshot()
	#   run       RunState's own totals, the single source of truth for
	#             infections started, cures used (heals from pickups or the
	#             oasis drink PLUS carried cures consumed by a hit) and cures
	#             collected (ground pickups + oasis drinks). The pouch is a
	#             plain integer, so carried cures have no source.
	return {
		"elapsed": elapsed_time,
		"cure": cure_economy.snapshot(),
		"oasis": oasis_rewards.snapshot(),
		"blessing": blessings.stats_snapshot(),
		"run": {
			"infections": run_state.infection_episode,
			"cures_used": run_state.cures_used,
			"cures_collected": run_state.cures_collected,
			"cures_carried": run_state.cures,
			"hits_taken": run_state.hits_taken,
		},
	}


func _advance_cure_pickups(delta: float) -> void:
	# Lifetimes only move while PLAYING (this runs from _process).
	for pickup in pickups.get_children():
		if pickup.consumed:
			continue
		if pickup.advance(delta):
			if pickup == rescue_pickup:
				rescue_pickup = null
			pickup.consume()
			cure_pickups_expired += 1
			cure_economy.record_expired(pickup.source)


func _live_cure_pickups() -> Array[Node]:
	var result: Array[Node] = []
	for pickup in pickups.get_children():
		if not pickup.consumed:
			result.append(pickup)
	return result


func _spawn_cure(origin: Vector3, rescue: bool, guaranteed: bool = false, source: StringName = &"") -> Node3D:
	# Creates one cure pickup near `origin` (see CURE DROPS). Ordinary drops
	# are skipped when the pickup cap is reached; a rescue cure is guaranteed
	# and makes room by removing the oldest ORDINARY pickup instead. Only if
	# no ordinary pickup is left to remove (tiny caps) does it replace an
	# older rescue cure, so max_cure_pickups is never exceeded.
	# A guaranteed boss reward uses the same slot replacement, but remains
	# an ordinary pickup (normal lifetime/visuals, no new rescue assignment).
	# Its arrival must not delete an existing rescue while normal drops exist.
	# Package 4: `source` tags the pickup (CureEconomyModel.SOURCE_*). Left
	# empty (all older calls) it is derived: rescue -> "rescue", guaranteed
	# -> "boss", otherwise "normal". This low-level helper only enforces the
	# GLOBAL cap; the ordinary-drop gates (cooldown, 2 ordinary on the
	# ground, full pouch) are decided BEFORE it, in _try_normal_cure_drop(),
	# so validation helpers that call it directly are not random kill drops.
	# Every pickup created here is reported with record_spawn(); only an
	# ordinary one starts the drop cooldown.
	if source == &"":
		if rescue:
			source = CureEconomyModel.SOURCE_RESCUE
		elif guaranteed:
			source = CureEconomyModel.SOURCE_BOSS
		else:
			source = CureEconomyModel.SOURCE_NORMAL
	var live := _live_cure_pickups()
	var cap := run_state.rules.max_cure_pickups
	if live.size() >= cap:
		if not rescue and not guaranteed:
			cure_drops_skipped += 1
			return null
		# Children are in creation order, so the front is the oldest.
		var count := live.size()
		for pass_index in range(2):
			for old in live:
				if count < cap:
					break
				if old.consumed or (pass_index == 0 and old == rescue_pickup):
					continue
				if old == rescue_pickup:
					rescue_pickup = null
				old.consume()
				cure_economy.record_replaced(old.source)
				count -= 1
	var lifetime := run_state.rules.rescue_cure_lifetime if rescue else run_state.rules.cure_pickup_lifetime
	var pickup := CURE_PICKUP.new()
	pickup.configure(lifetime, rescue, source)
	# Package 5: every pickup belongs to the area it dropped in (see
	# cure_pickup.gd AREA PRESENCE); the global caps above count all areas.
	pickup.area_id = areas.get_current_id()
	pickups.add_child(pickup)
	pickup.global_position = _cure_drop_position(origin)
	cure_drops += 1
	cure_economy.record_spawn(source)
	return pickup


func _try_normal_cure_drop(origin: Vector3, chance: float) -> Node3D:
	# One ORDINARY kill (not boss, not rescue carrier). CureEconomyModel
	# checks the gates in order (cooldown, full pouch, 2 ordinary ground
	# cures, global cap) BEFORE rolling loot_rng, and counts the outcome.
	# "Pouch full" means a healthy player who cannot store another cure
	# (RunState.can_collect_cure() is false); an infected player always
	# can use a cure. Returns the new pickup or null.
	var live := _live_cure_pickups()
	var normal_on_ground := 0
	for existing in live:
		if existing.source == CureEconomyModel.SOURCE_NORMAL:
			normal_on_ground += 1
	if not cure_economy.try_normal_drop(chance, loot_rng, not run_state.can_collect_cure(),
			normal_on_ground, live.size(), run_state.rules.max_cure_pickups):
		return null
	var dropped := _spawn_cure(origin, false, false, CureEconomyModel.SOURCE_NORMAL)
	if dropped == null:
		cure_economy.record_spawn_failure()
	return dropped


func _cure_drop_position(origin: Vector3) -> Vector3:
	# Ground level at the player's height (enemies and player share the
	# floor), and never farther than cure_drop_max_distance from the player,
	# so a far-off pistol kill still drops its cure inside the visible area.
	var feet := player.global_position
	var offset := Vector3(origin.x - feet.x, 0.0, origin.z - feet.z)
	var limit := run_state.rules.cure_drop_max_distance
	if offset.length() > limit:
		offset = offset.normalized() * limit
	return Vector3(feet.x + offset.x, feet.y, feet.z + offset.z)


# -------------------------------------------------------- rescue carrier --

func _update_rescue() -> void:
	# One rescue per infection episode (RunState decides), at most one
	# marked carrier alive. A guaranteed rescue cure that is STILL lying on
	# the ground (its earlier infection was healed by an ordinary cure)
	# counts as this episode's rescue: the arrow points at it and no new
	# carrier appears, so there is never more than one rescue cure in the
	# world. Retries next frame if no spawn point exists (or nothing could be
	# replaced at the cap). The SpawnDirector performs the spawn, the cap
	# replacement and the reuse check; RunState remembers the episode.
	if not run_state.needs_rescue():
		return
	if director.provide_rescue(_has_rescue_pickup()):
		run_state.mark_rescue_granted()


func _has_marked_carrier() -> bool:
	return director.has_marked_carrier()


func _has_rescue_pickup() -> bool:
	return is_instance_valid(rescue_pickup) and not rescue_pickup.consumed


func _release_rescue_carrier() -> void:
	# The player is no longer infected: the carrier loses its marker and its
	# guaranteed cure (see RESCUE CARRIER). Safe to call repeatedly.
	director.release_rescue_carrier()


func _on_infection_cleared() -> void:
	_release_rescue_carrier()
	_warning_cooldown = 0.0
	# Healing within the oasis must finish claiming its reward first; its
	# handler opens the pending identity choice before any level-up/resume.
	if flow_state == Flow.PLAYING:
		_try_open_mutation()


# ------------------------------------------------------------- mutations --

func _try_open_mutation() -> bool:
	if run_state.expired or not run_state.mutations.has_pending_choice():
		return false
	if not can_enter_flow(Flow.MUTATION):
		return false
	# Preserve the existing same-frame Survival victory priority.
	if _check_survival_victory():
		return true
	return _set_flow(Flow.MUTATION)


func _open_mutation() -> void:
	# Deferred calls become harmless after Result or scene replacement.
	if not is_inside_tree() or flow_state != Flow.MUTATION:
		return
	get_tree().paused = true
	Input.set_custom_mouse_cursor(null)
	GameAudio.stop_gameplay_sfx()
	GameAudio.set_music_ducked(true)
	GameAudio.play_sfx(&"upgrade_unlock")
	mutation_menu.present(run_state.mutations.options(player.get_stats().interval,
		player.get_attack_interval_floor()), 1)


func _on_mutation_chosen(token: int, id: StringName) -> void:
	# One offer per run (token 1). Revalidate all effects at commit time;
	# neither stale UI events nor duplicate clicks can apply a second choice.
	if flow_state != Flow.MUTATION:
		return
	if token != 1 or not run_state.mutations.choose(id, player.get_stats().interval,
			player.get_attack_interval_floor()):
		mutation_rejections += 1
		mutation_menu.present(run_state.mutations.options(player.get_stats().interval,
			player.get_attack_interval_floor()), 1)
		return
	player.upgrades.bind_mutations(run_state.mutations)
	GameAudio.play_sfx(&"upgrade_choose")
	_update_hud()
	# A kill may already have queued XP in the healing frame. Preserve each
	# pending level and keep the tree paused until all decisions are resolved.
	if run_state.pending_level_ups > 0:
		_set_flow(Flow.UPGRADE)
	else:
		_set_flow(Flow.PLAYING)


# ------------------------------------------------------- Insight discoveries --

func _unhandled_input(event: InputEvent) -> void:
	# The `interact` action (E, pad A by default; rebindable) is deliberate
	# interaction, never automatic on contact. GUI controls receive the event
	# first; held-key echoes and a button still held from closing a modal
	# (GameInput suppression) cannot reopen a menu.
	if event.is_echo() or not event.is_action_pressed(&"interact"):
		return
	if GameInput.is_suppressed(&"interact"):
		return
	if _try_discovery_interaction():
		get_viewport().set_input_as_handled()


func _discovery_block_reason() -> String:
	# Source messages (translated where shown: site hint and toast).
	if bosses.is_event_active() or bosses.is_boss_alive():
		return LocText.mark("Finish the boss first")
	if cistern_challenge != null and cistern_challenge.blocks_return():
		return LocText.mark("Finish the cistern trial first")
	return ""


func _on_insight_notice(message: Dictionary) -> void:
	if flow_state == Flow.PLAYING:
		hud.show_toast(message)


func _try_discovery_interaction(id: StringName = &"", from_debug: bool = false) -> bool:
	if flow_state != Flow.PLAYING or run_state.expired:
		return false
	if from_debug and debug_hooks == null:
		return false
	if not from_debug and (player.debug_pointer_blocked or player.debug_typing \
			or get_viewport().gui_get_focus_owner() != null):
		return false
	if _check_survival_victory():
		return false
	discoveries.ensure_sites()
	var selected := id if id != &"" else discoveries.nearest()
	if selected == &"":
		return false
	var reason := _discovery_block_reason()
	if not reason.is_empty():
		hud.show_toast(LocText.msg(reason))
		return false
	var point: Variant = discoveries.get_point(selected)
	if not (point is Vector3):
		return false
	if not discovery_model.create_offer(InsightDiscoveryField.get_definition(selected),
			areas.get_current_id(), point, run_state, player.global_position):
		return false
	return _set_flow(Flow.DISCOVERY)


func _open_discovery() -> void:
	# A same-frame winning boss kill or defeat can preempt this deferred call.
	if not is_inside_tree() or flow_state != Flow.DISCOVERY:
		return
	get_tree().paused = true
	Input.set_custom_mouse_cursor(null)
	GameAudio.stop_gameplay_sfx()
	GameAudio.set_music_ducked(true)
	GameAudio.play_sfx(&"insight_open")
	_present_discovery_menu()


func _present_discovery_menu() -> void:
	# Package 10: a summon offer also shows the live block reason (if any) on
	# its disabled Summon card. Other discoveries pass an empty permission.
	var permission := _optional_summon_block_reason() if discovery_model.is_summon() else ""
	discovery_menu.present_discovery(discovery_model, run_state, areas.get_current_id(),
		player.global_position, permission)


func _optional_summon_block_reason() -> String:
	# The Arena-level part of the summon permission (see OPTIONAL INSIGHT
	# BOSS); BossDirector.optional_block_reason() owns the event rules.
	# Package 11: complete source sentences, shown on their own card line.
	if run_state.expired:
		return LocText.mark("The run is over.")
	if is_survival and bosses.survival_requirement_met(elapsed_time):
		return LocText.mark("Victory is at hand.")
	if cistern_challenge != null and cistern_challenge.blocks_return():
		return LocText.mark("Finish the cistern trial first.")
	return bosses.optional_block_reason(elapsed_time)


func _on_discovery_chosen(token: int, kind: StringName) -> void:
	if flow_state != Flow.DISCOVERY:
		return
	# Package 10: the summon permission is computed in this SAME call, right
	# before the model's ledger write, and handed to begin_optional_event()
	# below without any frame in between (see OPTIONAL INSIGHT BOSS).
	var permission := _optional_summon_block_reason() if discovery_model.is_summon() else ""
	var result := discovery_model.claim(token, kind, run_state, areas.get_current_id(),
		player.global_position, permission)
	if not bool(result.get("ok", false)):
		if discovery_model.is_summon() and kind == InsightDiscoveryModel.ACCEPT:
			optional_summons_refused += 1
		if bool(result.get("consumed", false)):
			# Defensive (unreachable with can_claim's capacity check): the
			# activation was recorded but no completion slot could be held, so
			# no fight starts. Close the modal instead of showing a dead offer.
			hud.show_toast(LocText.msg("The reflection shattered."))
			_resume_after_discovery()
			return
		# Redraw the same frozen token/reward; Leave always remains available.
		_present_discovery_menu()
		return
	if bool(result.get("left", false)):
		GameAudio.play_sfx(&"ui_back")
	elif bool(result.get("summon", false)):
		# The ledger now holds the activation + one reserved completion slot.
		# Permission was checked synchronously above, so the director accepts;
		# the release branch only keeps the books straight if it ever refuses.
		if bosses.begin_optional_event(elapsed_time, result.get("point", player.global_position),
				StringName(result.get("id", &"")), run_state.insight):
			optional_summons_started += 1
			hud.show_toast(LocText.msg("Something rises to answer the mirror..."))
		else:
			run_state.insight.release_slot()
			hud.show_toast(LocText.msg("The reflection shattered."))
	else:
		GameAudio.play_sfx(&"insight_claim")
		if bool(result.get("level", false)):
			hud.show_toast(LocText.msg("The echo grants a level"))
		else:
			hud.show_toast(LocText.msg("Memory recovered: +{xp} XP", {"xp": int(result.get("xp", 0))}))
	_resume_after_discovery()


func _resume_after_discovery() -> void:
	_update_hud()
	# A reward or same-frame kill may queue several XP choices. The existing
	# upgrade pipeline resolves them without an unpaused frame in between.
	if _try_open_mutation():
		return
	if run_state.pending_level_ups > 0:
		_set_flow(Flow.UPGRADE)
	else:
		_set_flow(Flow.PLAYING)


func _on_optional_status_changed(status: int) -> void:
	# Player-facing notes for the optional Insight boss. The reward itself is
	# never paid here (see _on_enemy_defeated); this is presentation only.
	if flow_state == Flow.RESULT:
		return
	if status == BOSS_DIRECTOR.OptionalStatus.LOST:
		hud.show_toast(LocText.msg("The Saint's reflection fades away. No reward."))
	elif status == BOSS_DIRECTOR.OptionalStatus.ABORTED:
		hud.show_toast(LocText.msg("The mirror cracked - the Saint cannot answer this run."))


func debug_visit_discovery(id: StringName) -> bool:
	# Explicit fixture-only convenience: move to an EXISTING unlocked site,
	# then use the real proximity/offer/reward pipeline. Never fake a claim.
	if debug_hooks == null or flow_state != Flow.PLAYING or not _discovery_block_reason().is_empty():
		return false
	discoveries.ensure_sites()
	var point: Variant = discoveries.get_point(id)
	if not (point is Vector3):
		return false
	player.cancel_transient_actions()
	player.global_position = point + Vector3(0, 0, 1.4)
	return _try_discovery_interaction(id, true)


func _update_locator() -> void:
	# Package 3: the boss and oasis arrows reuse the same edge-arrow control
	# (they hide themselves while their target is on screen).
	_update_event_locators()
	# While infected, point the HUD arrow at the rescue cure on the ground,
	# else at the marked carrier, else at the nearest ordinary cure.
	var target := _locator_target()
	# A removed carrier/pickup can still be a valid Object until deferred
	# deletion completes. Do not query world transforms on that detached node.
	if not is_instance_valid(target) or not target.is_inside_tree() or not camera.is_inside_tree():
		hud.update_locator(false, Vector2.ZERO)
		return
	hud.update_locator(true, camera.unproject_position(target.global_position + Vector3.UP))


func _update_event_locators() -> void:
	if not camera.is_inside_tree():
		hud.update_boss_locator(false, Vector2.ZERO)
		hud.update_oasis_locator(false, Vector2.ZERO, -1.0)
		hud.update_portal_locator(false, Vector2.ZERO, -1.0, "")
		return
	# Package 5: the current area's portal (direction + distance).
	var portal_point: Variant = areas.get_portal_point()
	if portal_point is Vector3:
		var portal_label := areas.current.portal_label if areas.current != null else "PORTAL"
		hud.update_portal_locator(true, camera.unproject_position((portal_point as Vector3) + Vector3.UP),
			areas.get_distance_to_portal(), portal_label)
	else:
		hud.update_portal_locator(false, Vector2.ZERO, -1.0, "")
	var boss_point: Variant = bosses.get_locator_point()
	if boss_point is Vector3:
		hud.update_boss_locator(true, camera.unproject_position(boss_point))
	else:
		hud.update_boss_locator(false, Vector2.ZERO)
	var oasis_point: Variant = oases.get_site_position()
	if oasis_point is Vector3:
		hud.update_oasis_locator(true, camera.unproject_position(oasis_point + Vector3.UP),
			oases.get_distance_to_player())
	else:
		hud.update_oasis_locator(false, Vector2.ZERO, -1.0)


func _locator_target() -> Node3D:
	if not run_state.is_infected():
		return null
	if _has_rescue_pickup():
		return rescue_pickup
	if _has_marked_carrier():
		return director.get_marked_carrier()
	var nearest: Node3D = null
	var best := INF
	for pickup in _live_cure_pickups():
		# Package 5: hidden cures of another area are never pointed at.
		if not pickup.present:
			continue
		var distance: float = (pickup.global_position - player.global_position).length_squared()
		if distance < best:
			best = distance
			nearest = pickup
	return nearest


func _update_infection_warning(delta: float) -> void:
	# Heartbeat warning below urgent_warning_seconds: one beat per
	# urgent_warning_interval, faster below critical_warning_seconds. The
	# cooldown counts ACTIVE play time (this runs from _process while
	# PLAYING), so the warning cadence freezes under pause and upgrades.
	var level := run_state.get_warning_level()
	if level == 0:
		_warning_cooldown = 0.0
		return
	# Crossing into the critical phase must also shorten an already-running
	# urgent cooldown. Otherwise the faster heartbeat could wait almost a
	# full extra second before starting. Never restart or extend the timer.
	var interval := run_state.rules.critical_warning_interval if level >= 2 else run_state.rules.urgent_warning_interval
	_warning_cooldown = minf(_warning_cooldown, interval)
	_warning_cooldown -= delta
	if _warning_cooldown > 0.0:
		return
	warning_beats += 1
	GameAudio.play_sfx(&"infection_warning")
	_warning_cooldown = interval


# ------------------------------------------------------------ kills / XP --

func _on_enemy_defeated(enemy: Node3D) -> void:
	# Freeze the score after the outcome is decided. The enemy's is_dead
	# guard already prevents multiple bullets counting the same kill twice.
	# Kills landing in the frame an upgrade or (package 4) an oasis gift
	# modal was queued still count (UPGRADE / OASIS): XP is granted and any
	# level is queued for after the modal, the drop rules apply, and a boss
	# kill still updates the boss state and may win Survival (OASIS ->
	# RESULT preempts the gift). Kills after a result or during a scene
	# transition do not count.
	if not _accepts_same_frame_events():
		return
	# Optional callbacks are accepted only from the current genuinely dead
	# boss. Check BEFORE score/XP/drop effects, so a replay cannot count a
	# second kill or masquerade as the required scheduled boss after reset.
	if is_instance_valid(enemy) and bosses.is_optional_boss(enemy):
		if enemy != bosses.get_boss() or not enemy.is_dead:
			return
	kill_count += 1
	var reward := 1
	var drop_chance := 0.0
	var carrier := false
	var boss_kill := false
	# Package 10: decided BEFORE the director is notified (it resets the
	# event kind), together with the name for the toast.
	var optional_kill := false
	var fallen_name := ""
	var origin := player.global_position
	if is_instance_valid(enemy):
		origin = enemy.global_position
		carrier = bool(enemy.is_cure_carrier)
		boss_kill = enemy.is_in_group(&"bosses")
		if boss_kill:
			optional_kill = bosses.is_optional_boss(enemy)
			fallen_name = bosses.get_event_display_name()
		# Package 2: the enemy reports its own (director-scaled, bounded) XP
		# and its UNSCALED drop chance; see DirectorRules "XP / KILL / DROP
		# POLICY". One kill always counts as exactly one kill.
		if enemy.has_method("get_xp_reward"):
			reward = enemy.get_xp_reward()
			drop_chance = enemy.get_cure_drop_chance()
		elif enemy.definition != null:
			reward = enemy.definition.xp_reward
			drop_chance = enemy.definition.cure_drop_chance
	# XP is awarded immediately; RunState queues one choice per level gained.
	run_state.add_xp(reward)
	if carrier:
		# The rescue carrier's cure is guaranteed and does not roll loot_rng.
		director.forget_carrier(enemy)
		rescue_pickup = _spawn_cure(origin, true)
	elif optional_kill:
		# Package 10: no loot roll at all. The optional boss's only Cure is the
		# ledger-committed reward below (_grant_optional_reward).
		pass
	elif boss_kill:
		# The boss's reward (100% in the data) is EXEMPT from the package 4
		# gates: no cooldown read or started, allowed with a full pouch, and
		# at the pickup cap it replaces an older ordinary drop (never the
		# current rescue). A chance below 1.0 in some future boss data still
		# rolls loot_rng.
		if drop_chance > 0.0 and (drop_chance >= 1.0 or loot_rng.randf() < drop_chance):
			_spawn_cure(origin, false, true, CureEconomyModel.SOURCE_BOSS)
	else:
		# Ordinary kill: the cure economy decides (see _try_normal_cure_drop).
		_try_normal_cure_drop(origin, drop_chance)
	if optional_kill:
		# Package 10 (see OPTIONAL INSIGHT BOSS). Never boss_kills, never the
		# schedule. The director answers true only for the CURRENT optional
		# boss; the reward then needs the one-time ledger commit.
		optional_boss_kills += 1
		if bosses.on_boss_defeated(enemy, elapsed_time):
			_grant_optional_reward(origin, fallen_name)
		else:
			optional_reward_rejections += 1
		# A same-frame eligible Survival win (reached independently) still
		# preempts the level-up modal, exactly as for any other kill.
		if _check_survival_victory():
			return
	elif boss_kill:
		# Package 3: the boss's kill is THIS kill (one XP grant above, one
		# drop roll above). Tell the boss director, then decide a Survival
		# win BEFORE a level-up from this XP could open the modal.
		# Package 10: the name was captured before the director reset its
		# current event (fallen_name), so the toast always names THIS boss.
		boss_kills += 1
		bosses.on_boss_defeated(enemy, elapsed_time)
		hud.show_toast(LocText.msg("{boss} has fallen!", {"boss": LocText.msg(fallen_name)}))
		if _check_survival_victory():
			return
	_update_hud()
	_check_level_up()


func _grant_optional_reward(origin: Vector3, fallen_name: String) -> void:
	# THE payout of an optional victory: only after commit_optional_reward()
	# recorded the completion id with the reserved ledger slot (true at most
	# once per run). One bonus level (the normal upgrade choice follows via
	# _check_level_up / the same-frame modal rules) and ONE guaranteed ground
	# Cure tagged "insight" (global cap/replacement rules apply; the carried
	# capacity is unchanged). A refused commit grants nothing at all.
	if not bosses.commit_optional_reward():
		optional_reward_rejections += 1
		hud.show_toast(LocText.msg("{boss} has fallen.", {"boss": LocText.msg(fallen_name)}))
		return
	optional_rewards_granted += 1
	run_state.grant_bonus_level()
	var point := areas.find_safe_point_near(origin, 1.5)
	_spawn_cure(point, false, true, CureEconomyModel.SOURCE_INSIGHT)
	GameAudio.play_sfx(&"insight_claim")
	hud.show_toast(LocText.msg("{boss} has fallen! Bonus level + Cure.", {"boss": LocText.msg(fallen_name)}))


func _check_level_up() -> void:
	# Only PLAYING may open a level-up. Inside UPGRADE, levels gained by kills
	# in the same frame are simply queued and handled after each choice.
	if flow_state != Flow.PLAYING:
		return
	if run_state.pending_level_ups > 0:
		# PLAYING -> UPGRADE disarms the player now and defers the opening
		# (see _enter_flow), outside the active physics callback.
		_set_flow(Flow.UPGRADE)


func _open_upgrade() -> void:
	# A defeat may have been decided after this call was queued.
	# Never let a stale upgrade modal obscure the accepted result.
	# A scene can leave the tree before this queued callback is dispatched.
	# Its flow flag remains set until deletion, but it no longer owns a UI.
	if not is_inside_tree() or flow_state != Flow.UPGRADE:
		return
	Input.set_custom_mouse_cursor(null)
	get_tree().paused = true
	# GameAudio processes Always, so this jingle plays although the tree is
	# paused. It is the level-up cue: once per opening, not per queued level
	# and not on menu redraws. The arena music keeps looping under the modal
	# but is ducked so the jingle and menu blips stand out; it is restored
	# when play resumes.
	GameAudio.set_music_ducked(true)
	GameAudio.play_sfx(&"upgrade_unlock")
	_present_upgrade()


func _present_upgrade() -> void:
	# Draw an offer only if none is stored for this level-up yet. Every later
	# call (a rejected choice, a redraw) shows the SAME stored IDs.
	# The loop only repeats in the defensive "empty offer" case below, and
	# is bounded by the number of pending level-ups.
	while current_offer.is_empty() and run_state.pending_level_ups > 0:
		current_offer = player.upgrades.generate_offers(upgrade_rng, OFFER_SIZE)
		offers_generated += 1
		if current_offer.is_empty():
			# Unreachable with the shipped data (uncapped Mastery always has an
			# effect), but a broken pool must never soft-lock a paused run:
			# consume this level-up without a choice and try the next one.
			push_warning("No eligible upgrade for this level-up; skipping it.")
			run_state.consume_level_up()
	if current_offer.is_empty():
		if not _try_open_mutation():
			_set_flow(Flow.PLAYING)
		return
	upgrade_menu.present(player, current_offer, run_state.get_choice_level(), run_state.pending_level_ups - 1)


func _on_upgrade_chosen(upgrade_id: StringName) -> void:
	# A choice is only meaningful while a level-up is being resolved; a late
	# emission after resuming (or after a result) is ignored.
	if flow_state != Flow.UPGRADE:
		return
	# Gameplay-side validation of the STABLE ID: it must belong to the stored
	# offer (a stale or crafted ID from another menu state is rejected), and
	# Player/UpgradeState re-check pool, cap, prerequisites and effect.
	if not current_offer.has(upgrade_id) or not player.apply_upgrade(upgrade_id):
		# Invalid/capped input cannot consume a level-up, reroll the cards or
		# lock the menu: re-present exactly the same stored offer.
		rejected_choices += 1
		upgrade_menu.present(player, current_offer, run_state.get_choice_level(), run_state.pending_level_ups - 1)
		return
	current_offer.clear()
	if upgrade_id == &"dune_sight":
		run_state.insight.set_rank(player.get_stats().insight_rank)
	run_state.consume_level_up()
	upgrades_claimed += 1
	# Confirm only accepted choices; a rejected/capped click stays silent.
	GameAudio.play_sfx(&"upgrade_choose")
	_update_hud()
	_continue_after_level_up()


func _continue_after_level_up() -> void:
	if _try_open_mutation():
		return
	if run_state.pending_level_ups > 0:
		# One big XP grant (or several kills in one step) may have gained
		# several levels. Present the next one while still paused, without
		# briefly allowing gameplay between choices. current_offer is empty
		# here, so a NEW offer is drawn from the ranks that include the
		# choice just made.
		_present_upgrade()
		return
	# UPGRADE -> PLAYING hides the modal, re-arms the player, restores the
	# crosshair, un-ducks the music and unpauses (see _enter_flow).
	_set_flow(Flow.PLAYING)


# ----------------------------------------------------------- area travel --
# Package 5. See AREA TRAVEL in the header for the contract and sequence.

func _portal_block_reason() -> StringName:
	# The arena-level blockers of every portal (the model adds forming,
	# cooldown and failed destinations itself):
	#   boss     a boss warning, fight or relocation is active (or a boss
	#            still lives): finish it first; travel can never despawn it
	#   victory  an eligible Survival win is due this frame: the win wins
	if bosses.is_event_active() or bosses.is_boss_alive():
		return AreaTravelModel.BLOCK_BOSS
	if is_survival and bosses.survival_requirement_met(elapsed_time):
		return AreaTravelModel.BLOCK_VICTORY
	if cistern_challenge != null and cistern_challenge.blocks_return():
		return &"challenge"
	return AreaTravelModel.BLOCK_NONE


func _advance_areas(delta: float) -> void:
	# _process, PLAYING only: discovery, forming, cooldown, portal visuals.
	var event: StringName = areas.advance(delta)
	if event == AreaTravelModel.EVENT_DISCOVERED:
		hud.show_toast(LocText.msg("Quicksand is forming nearby... wait for it to settle"))
	elif event == AreaTravelModel.EVENT_PORTAL_OPEN:
		hud.show_toast(LocText.msg("The quicksand is open: stand in it to sink below"))
	areas.update_portal_visual(_portal_block_reason())


func _advance_portal_channel(delta: float) -> void:
	# Physics step, PLAYING only, AFTER the contact poll (see
	# _physics_process). A completed channel commits a travel.
	var event: StringName = areas.advance_channel(delta, _portal_block_reason())
	if event == AreaTravelModel.EVENT_COMMIT:
		_begin_area_travel()


func _begin_area_travel() -> bool:
	# REVALIDATION at commit time: same blockers again, the flow must allow
	# AREA_TRAVEL and the destination must be a known area. Anything wrong
	# drops the commit (the portal stays; nothing else changed).
	var from_id := areas.get_current_id()
	var target_id := areas.get_current_target()
	var reason := _portal_block_reason()
	if not can_enter_flow(Flow.AREA_TRAVEL) or not areas.model.can_commit(from_id, reason):
		areas.model.cancel_commit()
		travel_rejections += 1
		return false
	if areas.get_definition(target_id) == null:
		# An unknown destination is a failed load without any visual change.
		areas.model.cancel_commit()
		areas.fail_travel(target_id)
		travel_failures += 1
		return false
	_travel_generation += 1
	_travel_target = target_id
	_set_flow(Flow.AREA_TRAVEL)
	return true


func _travel_step_valid(generation: int) -> bool:
	# Every deferred travel step / tween callback checks this first.
	return is_inside_tree() and flow_state == Flow.AREA_TRAVEL and generation == _travel_generation


func _travel_fade_out(generation: int) -> void:
	if not _travel_step_valid(generation):
		return
	# Freeze everything (enemies, bullets, player physics) for the fade.
	get_tree().paused = true
	_run_travel_fade(1.0, _travel_swap.bind(generation))


func _travel_swap(generation: int) -> void:
	if not _travel_step_valid(generation):
		return
	_perform_area_swap(_travel_target)
	_run_travel_fade(0.0, _travel_finish.bind(generation))


func _travel_finish(generation: int) -> void:
	if not _travel_step_valid(generation):
		return
	hud.set_travel_fade(0.0)
	_update_hud()
	if _try_open_mutation():
		return
	if run_state.pending_level_ups > 0:
		# Kills in the commit frame gained a level: open the upgrade modal
		# straight away, the tree stays paused (no combat frame in between).
		_set_flow(Flow.UPGRADE)
	else:
		# Unpauses, re-arms, restores the crosshair and un-ducks the music.
		_set_flow(Flow.PLAYING)


func _run_travel_fade(target_alpha: float, then: Callable) -> void:
	# A tween that keeps running while the tree is paused (TWEEN_PAUSE_
	# PROCESS), bound to THIS arena (freed with it). With travel_fade_seconds
	# 0 the next step simply runs deferred.
	_kill_travel_tween()
	var seconds := maxf(0.0, travel_fade_seconds) if is_finite(travel_fade_seconds) else 0.0
	if seconds <= 0.0:
		hud.set_travel_fade(target_alpha)
		then.call_deferred()
		return
	_travel_tween = create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_travel_tween.tween_method(Callable(hud, &"set_travel_fade"), float(hud.get_travel_fade()), target_alpha, seconds)
	_travel_tween.tween_callback(then)


func _kill_travel_tween() -> void:
	if _travel_tween != null and _travel_tween.is_valid():
		_travel_tween.kill()
	_travel_tween = null


func _perform_area_swap(target_id: StringName) -> bool:
	# Step 3 of AREA TRAVEL. Returns true when the player is now in target_id.
	var target := areas.get_definition(target_id)
	var visual: Node3D = areas.instantiate_visual(target) if target != null else null
	if visual == null:
		# ROLLBACK: nothing was touched yet. Same area, visual, music,
		# models and player position; the portal goes dormant (cooldown) and
		# a non-home destination is closed for the run, so no retry spam and
		# no softlock. The finish step returns to PLAYING / UPGRADE.
		areas.fail_travel(target_id)
		travel_failures += 1
		hud.show_toast(LocText.msg("The way is blocked - the sand collapsed"))
		return false
	# Point of no return.
	_clear_transient_actors()
	var arrival := areas.compute_arrival(target)
	# The player moves BEFORE the new visual enters the tree, so ground that
	# follows the player (the desert tiles) lays itself out around it.
	player.global_position = arrival
	player.velocity = Vector3.ZERO
	areas.activate(target, visual)
	areas.complete_travel(target.id)
	_apply_area_context(true)
	director.relocate_carrier()
	_carry_rescue_pickup(arrival)
	# Arrival protection is max(existing, 2 s), never a heal or timer reset.
	# The area-enter callback below may also start the one-time cistern trial.
	run_state.grant_arrival_protection(areas.model.rules.arrival_protection_seconds)
	spawn_points.update_positions(camera, player.global_position.y)
	var cue := areas.get_music_cue()
	if cue != &"":
		GameAudio.play_music(cue, 0.6)
	else:
		GameAudio.stop_music(0.6)
	GameAudio.play_sfx(&"area_arrival")
	hud.show_toast(LocText.msg(areas.get_display_name()))
	if cistern_challenge != null:
		cistern_challenge.on_area_entered()
		areas.update_portal_visual(_portal_block_reason())
	travels_completed += 1
	_update_locator()
	_update_hud()
	return true


func _apply_area_context(retarget_map: bool) -> void:
	# Tell the long-lived systems about the CURRENT area. Never resets a
	# model: the director keeps its SpawnBudget, the boss director its
	# schedule, the oasis field its model (see each node's AREAS section).
	if retarget_map:
		director.set_map(areas.get_map())
	director.set_area_bounds(areas.get_bounds(), AREA_SPAWN_MIN_PLAYER_DISTANCE)
	bosses.set_area_context(areas.get_music_cue(), areas.get_bounds())
	oases.set_area_presence(areas.is_oasis_allowed())
	discoveries.set_area_context(areas.get_current_id(), areas.get_bounds())
	var current_id := areas.get_current_id()
	for pickup in pickups.get_children():
		if pickup.consumed:
			continue
		var tag: StringName = pickup.area_id
		pickup.set_area_presence(tag == &"" or tag == current_id)


func _clear_transient_actors() -> void:
	# Removed WITHOUT death: no kill, XP, drop or puddle (remove_child +
	# queue_free, exactly like distance cleanup). The marked rescue carrier
	# is kept and relocated afterwards. Queued hazard requests go too.
	var carrier: Node3D = director.get_marked_carrier()
	for enemy in enemies.get_children():
		if enemy == carrier:
			continue
		enemies.remove_child(enemy)
		enemy.queue_free()
		travel_enemies_cleared += 1
	for bullet in bullets.get_children():
		bullets.remove_child(bullet)
		bullet.queue_free()
		travel_bullets_cleared += 1
	for effect in effects.get_children():
		effects.remove_child(effect)
		effect.queue_free()
	hazards.clear_all()


func _carry_rescue_pickup(arrival: Vector3) -> void:
	# The rescue cure travels WITH the player (same node, same remaining
	# lifetime, never duplicated), so an infected traveller is never
	# stranded without it. Non-rescue cures stay hidden in their own area.
	if not _has_rescue_pickup():
		return
	rescue_pickup.area_id = areas.get_current_id()
	rescue_pickup.global_position = areas.find_safe_point_near(arrival, RESCUE_CARRY_DISTANCE)
	rescue_pickup.set_area_presence(true)
	rescue_pickups_carried += 1


# ------------------------------------------------- area debug / inspection --
# Preview and validation hooks (package 5). They use the REAL pipeline and
# the same blockers; they are not cheats for normal play (no input binds
# them). The full fixture is scenes/debug/debug_arena.tscn (F6), and these
# wrappers require its authorized debug_hooks. Boss/trial blockers still apply.

func get_area_id() -> StringName:
	return areas.get_current_id()


func debug_discover_portal_now() -> void:
	# The next PLAYING frame on the surface places the quicksand (forming).
	if debug_hooks != null:
		areas.debug_discover_now()


func debug_open_portal_now() -> void:
	# Skip the current portal's forming warning.
	if debug_hooks != null:
		areas.debug_open_now()


func debug_travel_now(ignore_cooldown: bool = false) -> bool:
	# Starts the real travel through the current area's portal at once
	# (PLAYING only). Places/opens the surface quicksand first if needed.
	# Boss/victory/trial blockers still apply; cooldown is skipped only with
	# the flag. This cannot unlock an unfinished cistern trial.
	if debug_hooks == null or flow_state != Flow.PLAYING:
		return false
	var id := areas.get_current_id()
	if not areas.model.has_portal(id):
		areas.debug_discover_now()
		areas.advance(0.0001)
	areas.debug_open_now()
	if ignore_cooldown:
		areas.model.cooldown_remaining = 0.0
	if not areas.model.begin_forced_commit(id, _portal_block_reason()):
		return false
	return _begin_area_travel()


func get_travel_snapshot() -> Dictionary:
	# Plain data for validation and the live debug inspector.
	var data := areas.model.to_snapshot() if areas.model != null else {}
	data["area"] = areas.get_current_id()
	data["flow"] = flow_state
	data["travels_completed"] = travels_completed
	data["travel_failures"] = travel_failures
	data["travel_rejections"] = travel_rejections
	data["enemies_cleared"] = travel_enemies_cleared
	data["bullets_cleared"] = travel_bullets_cleared
	data["rescue_pickups_carried"] = rescue_pickups_carried
	data["visuals_loaded"] = areas.visuals_loaded
	data["visuals_freed"] = areas.visuals_freed
	data["load_failures"] = areas.load_failures
	data["area_root_children"] = areas.area_root_child_count()
	return data


func _finish_run(victory: bool) -> void:
	# Several enemies can touch the player during the same physics step.
	# Only the FIRST accepted outcome enters RESULT; every later request
	# (another contact, a timeout in the same frame, a stale protection
	# check) is rejected by the state machine and cannot overwrite it.
	if not can_enter_flow(Flow.RESULT):
		return
	_result_victory = victory
	_set_flow(Flow.RESULT)


func get_result_details() -> Dictionary:
	# Frozen run facts for the result screen (and validation).
	return {
		"level": run_state.level,
		"cures_used": run_state.cures_used,
		"hits_taken": run_state.hits_taken,
		"infected": run_state.is_infected(),
		"cause": defeat_cause,
		# Package 3: bosses slain this run, the Survival mode flag (for the
		# "survived AND slew the boss" message) and oasis uses.
		"bosses_defeated": boss_kills,
		"survival": is_survival,
		# Package 4: every claimed oasis gift (drink, supplies or blessing).
		"oasis_uses": oasis_heals + oasis_cures_stored + oasis_supplies + oasis_blessings,
		# Package 10: optional Insight boss victories (kept OUT of
		# bosses_defeated, which names the required Dune Abomination).
		"optional_bosses_defeated": optional_rewards_granted,
	}


func _show_result(victory: bool) -> void:
	# Deferred from _enter_flow(RESULT); RESULT is terminal, so this runs
	# exactly once per run.
	# A queued result must not touch focus, audio or the tree after this
	# arena was detached by a scene replacement. State alone cannot detect
	# that interval between remove_child() and the final queued deletion.
	if not is_inside_tree() or flow_state != Flow.RESULT:
		return
	# Stop the spawn schedule and close the hazard field explicitly before
	# pausing the scene tree. (Both are advanced only while PLAYING anyway,
	# so nothing could arrive or tick behind the result screen.)
	director.spawning_enabled = false
	hazards.accepting = false
	# Package 3: no boss warning, spawn, relocation or music hand-over and
	# no oasis may continue behind the result (they are PLAYING-only anyway;
	# shutdown() also cancels a pending boss-death music restore).
	bosses.shutdown()
	oases.shutdown()
	# Package 4: never leave the gift modal over the result (repeat of the
	# RESULT entry effect, harmless), and optionally log the economy once.
	oasis_menu.hide()
	if log_economy_summary:
		print(CureEconomyModel.format_summary(get_economy_telemetry()))
	# Menu interaction uses the normal arrow, not the aiming crosshair.
	Input.set_custom_mouse_cursor(null)
	# Reuse the existing modal for defeat and victory. It formats the
	# final statistics and focuses Restart after becoming visible.
	game_over.show_result(victory, elapsed_time, kill_count, get_result_details())
	# Result navigation returns through the fixture owner, just like Pause.
	# The modal remains the real production modal with its normal buttons.
	if debug_hooks != null:
		game_over.debug_navigation = debug_navigation_requested.emit
	# One result stinger per run (RESULT is entered once, so this method
	# runs once). The arena loop yields to it: stop_music() clears the wanted
	# cue (so even a late background render cannot restart it here) and
	# fades the loop out in 0.3 s while the stinger rings.
	GameAudio.stop_music(0.3)
	GameAudio.play_sfx(&"victory" if victory else &"defeat")
	if not victory:
		# Defeat only: the game-over loop takes over as the stinger's last
		# note rings out, fading in slowly so the two overlap gracefully.
		# The request is tied to the current music generation: Restart or
		# Back to Title before it fires (their play_music calls) cancels it,
		# and a late background render is never started for an old screen.
		GameAudio.play_music_after(DEFEAT_MUSIC_CUE, DEFEAT_MUSIC_DELAY, DEFEAT_MUSIC_FADE_IN)

	# The arena, player, enemies and bullets inherit pausable processing.
	# GameOver is configured as Always in game_over.tscn, so its buttons
	# remain interactive even though the gameplay beneath it is frozen.
	get_tree().paused = true


func _exit_tree() -> void:
	# Scene changes must not leave the gameplay cursor in the title menu.
	# Mouse cursor settings belong to Input and outlive individual scenes.
	Input.set_custom_mouse_cursor(null)
	# Package 11: leave no hidden cursor, rumble or autoload connection
	# behind (Restart/Title/debug Reset create a fresh arena).
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	GameInput.stop_rumble()
	if GameInput.active_controller_lost.is_connected(_on_active_controller_lost):
		GameInput.active_controller_lost.disconnect(_on_active_controller_lost)
	if GameInput.aim_source_changed.is_connected(_on_aim_source_changed):
		GameInput.aim_source_changed.disconnect(_on_aim_source_changed)
