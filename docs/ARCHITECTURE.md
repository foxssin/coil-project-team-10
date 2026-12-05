# Undead Dunes architecture

This document describes the project layout and how one run is composed. It covers:
- who owns which state;
- how the parts talk to each other;
- how to extend the game without growing the Arena.

It is versioned with the code (see [Versioned documents](#versioned-documents)).

Engine: **Godot 4.7.2** standard (GDScript), Jolt Physics, Forward+ (D3D12 on Windows) by default; the Compatibility renderer is also supported.

## 1. Folder layout

### Scenes

| Path | Responsibility |
|---|---|
| `scenes/run/` | `arena.tscn`: one run (composition root, actor containers, GameUI, authored `Encounters`) |
| `scenes/player/` | `player.tscn` |
| `scenes/enemies/` | `enemy.tscn` (base) and inherited variant scenes (jackal, bloated, carrion vulture, burrowing scorpion, bosses) |
| `scenes/combat/` | `bullet.tscn` |
| `scenes/areas/` | area visuals (`surface_area.tscn`, `cistern_area.tscn`) and `desert_tile.tscn` |
| `scenes/ui/menus/` | title, character select and card, pause, game over, upgrade, audio options |
| `scenes/ui/hud/` | `run_hud.tscn` |
| `scenes/ui/progression/` | `progress_screen.tscn` (read-only Progress screen, instanced by Title and Pause) |
| `scenes/debug/` | `debug_arena.tscn` (debug-only fixture; never exported) |

### Scripts

| Path | Responsibility |
|---|---|
| `scripts/run/` | Run core: `arena.gd`, `run_flow.gd`, `run_modal.gd`, `run_encounter.gd`, `encounter_context.gd`, `encounter_modal.gd` (paused choice owned by an encounter), `run_session.gd` (autoload), per-run models (`run_state`, `mutation_state`, `insight_state`, `blessing_state`), `mutation_controller.gd` |
| `scripts/combat/` | `combat_controller.gd`, `bullet.gd`, `melee_slash.gd` |
| `scripts/cures/` | `cure_controller.gd`, `cure_pickup.gd` |
| `scripts/shards/` | Mutation Shards: `mutation_shard_controller.gd`, `mutation_shard_model.gd` (pure ledger), `mutation_shard_art.gd` (procedural pixel textures) |
| `scripts/upgrades/` | `level_up_controller.gd`, catalog, rank state, weapon stats, attack payload, melee arc |
| `scripts/oasis/` | `oasis_controller.gd`, oasis field, site, models |
| `scripts/boss/` | `boss_director.gd`, `boss_schedule.gd`, `optional_boss_controller.gd` |
| `scripts/insight/` | `discovery_controller.gd`, discovery field, model, visibility |
| `scripts/areas/` | `area_controller.gd`, `travel_controller.gd`, travel model, portal, area visuals, desert ground |
| `scripts/challenges/` | authored encounters (`cistern_challenge.gd`; `identity_encounter.gd` with its model and modal, used by the Forgotten Shelter) |
| `scripts/director/` | spawn director, spawn budget, spawn points, `specialist_attack_budget.gd` (run-owned bound on simultaneous specialist attacks) |
| `scripts/enemies/` | `enemy.gd` (base), `specialist_enemy.gd` (shared specialist layer) and enemy and boss behaviours |
| `scripts/player/` | `player.gd` |
| `scripts/characters/` | `character_catalog.gd` (stable character index order) |
| `scripts/economy/` | `cure_economy_model.gd` |
| `scripts/hazards/` | hazard field, infectious puddle |
| `scripts/definitions/` | Resource classes (`*Definition`, `*Rules`) used by `data/**/*.tres` |
| `scripts/ui/menus/` | every menu script, including Controls, mutation, oasis gift and Insight discovery |
| `scripts/ui/hud/` | `run_hud.gd`, `cure_locator.gd` |
| `scripts/ui/` | shared UI helpers: prompt glyph and bar, menu focus |
| `scripts/ui/progression/` | `progress_screen.gd`, `achievement_banner.gd` (non-interactive notice owned by `GameProgress`; it reports its occupied area so the run HUD's centre notifications stay clear of it) |
| `scripts/input/` | `GameInput` autoload, input settings, prompt catalog, keyboard key-label resolver (`KeyLabelResolver`: stable special-key names, dead-key composition rejection, test seam) |
| `scripts/localization/` | `GameLocale` autoload, `LocText` |
| `scripts/audio/` | `GameAudio` autoload, synthesizer, sound bank |
| `scripts/progression/` | `GameProgress` autoload (`progression_service.gd`), `ProgressRun`, `ProgressionRules`, `ProgressionCatalog`; `profiles/` (owner, data, codec, stores), `achievements/` (definition, metrics), `unlocks/` (definition, policy) |
| `scripts/platform/` | storefront seam: `PlatformProvider` contract and the offline `NullPlatformProvider`; `steam/` is an empty folder reserved for the future adapter |
| `scripts/debug/` | debug fixture and hooks (debug builds only; never exported) |

### Data, tests and other folders

| Path | Responsibility |
|---|---|
| `data/` | shared read-only tuning resources (`.tres`) |
| `data/progression/` | `progression_catalog.tres` (the registration point), `achievements/*.tres`, `unlocks/*.tres`. Player profiles live in `user://profiles/<id>/`, never in `res://` |
| `tests/` | versioned headless and visual test suites; see [`tests/README.md`](../tests/README.md). Never exported |
| `docs/` | Versioned: this file, `META_PROGRESSION.md`, `COMBAT_AND_IDENTITY.md`, `STEAM_INTEGRATION_PLAN.md`, `ENGINE_UPGRADE_DECISION.md`. All other reports are local only (git-ignored) |
| `addons/` | third-party addons with their licenses (untouched) |

### Meta progression folders

Local meta progression is implemented; the storefront adapter is not. Details, the profile schema and the commit rules are in [`META_PROGRESSION.md`](META_PROGRESSION.md).

| Folder | Content | Rules |
|---|---|---|
| `scripts/progression/` | `GameProgress` autoload: profile load/save, run facts, achievement and unlock policy, save batching, leases, taint handling, optional platform mirror. `ProgressRun` (one run's frozen facts and lifecycle), `ProgressionRules`, `ProgressionCatalog` | Gameplay reports **facts** (run result, trial cleared, optional boss reward). Only this service decides achievements and unlocks. Grants are idempotent per stable ID |
| `scripts/progression/profiles/` | `ProfileOwner`, `ProfileData`, `ProfileCodec`, `ProfileStore`, `MemoryProfileStore` | Pure models; versioned, bounded, validated JSON; atomic temp/backup protocol |
| `scripts/progression/achievements/` | `AchievementDefinition`, `ProgressMetrics` | Only supported metrics; no expressions or scripts in data |
| `scripts/progression/unlocks/` | `UnlockDefinition`, `UnlockPolicy` | Locks are enforced at selection and run start |
| `data/progression/` | Catalog, achievement and unlock resources, optional platform API names | Stable IDs never change; API names are never renamed after publishing |
| `scripts/ui/progression/`, `scenes/ui/progression/` | Progress screen, achievement notice | Read-only views of `GameProgress` |
| `scripts/platform/` | `PlatformProvider` contract, `NullPlatformProvider`; `steam/` reserved for a provider loaded by path | A mirror only. It never grants local rewards (see [`STEAM_INTEGRATION_PLAN.md`](STEAM_INTEGRATION_PLAN.md)) |

## 2. Ownership of one run

`Arena` ([`scripts/run/arena.gd`](../scripts/run/arena.gd)) is the **composition root and run loop**. It names no area, trial, oasis gift, Insight site or optional boss.

### What the Arena owns

| State | Notes |
|---|---|
| `RunFlow` | The one run-flow state machine, plus every **entry effect**: pause, cursor, music duck, rumble stop, disarming, modal exclusivity |
| `elapsed_time` | The one active clock, plus the fixed per-frame and per-physics-step order |
| Kill pipeline | Kill count, the kill's XP dropped as a Mutation Shard, scheduled-boss bookkeeping |
| Run end | Survival victory decision; result finalized exactly once; pause, Restart/Title, controller loss; teardown |
| Blockers | Combines blockers from the boss director and every encounter |

### Controllers

Each controller is a child of the `Controllers` node, created in `_compose_controllers()`.

| Owner | Owns | Reports with |
|---|---|---|
| `CombatController` | attacks (bullets, melee), contact and hazard hit judging, transient actor cleanup | `hit_accepted(result, source)` |
| `CureController` | ground cures, drops (`CureEconomyModel`, loot rng), rescue cure, infection heartbeat | `infection_cleared`, `changed` |
| `MutationShardController` (composed right after the cures) | collectible enemy-kill XP: run-owned ledger (`MutationShardModel`: records, spatial buckets, merging, per-area cap with exact aggregation, bounded drain into `RunState.add_xp`), proximity pickup, area ownership, the one-way-return carry and the finale sweep, MultiMesh pixel visuals, the throttled pickup sound. No `_process`: the Arena drives it; `advance` is guarded as a whole step, so a listener re-entering it during `changed` or the level-up request is refused (at most one drain budget per outer frame) | `changed`; requests level-ups through `check_level_up`; the Arena calls `drop`, `advance`, `set_area_context`, `on_area_entered`, `begin_finale_sweep`, `skip_sweep`, `is_settled`, `cancel_for_result` |
| `LevelUpController` (`RunModal`) | UPGRADE modal, frozen offer, upgrade rng | `resolved`, `changed`, `upgrade_applied(id)` |
| `MutationController` (`RunModal`) | MUTATION modal (identity lives in `RunState.mutations`) | `resolved`, `changed` |
| `OasisController` (`RunModal`) | OASIS modal, gift offer (`OasisRewardModel`), blessings, drinking channel | `infection_cleared`, `resolved`, `changed` |
| `OptionalBossController` | optional-boss summon permission, reward ledger commit | (called by Discovery and the kill pipeline) |
| `DiscoveryController` (`RunModal`) | DISCOVERY modal, Insight sites (field, model, menu), Interact input | `resolved`, `changed` |
| `TravelController` | AREA_TRAVEL sequence, portal channel, generation-guarded fade tween | `arrived`, `entered`, `resolved`, `changed` |
| `TimedEventController` (Timed Survival only; [`scripts/timed/`](../scripts/timed/)) | the authored Timed timeline as explicit run-owned states (`TimedEventModel`: event phases, obelisk hold, guardian ledger; data `TimedEventSchedule`): Runner ring, optional Cursed Obelisk + guardians, Vulture wave, the finale hand-over, timeline pressure on the `SpawnDirector`, its HUD lines/locator and the SECURED finale panel with the finish hold | `changed`; reserves the obelisk chest through `request_chest()`; the Arena calls `advance`, `on_kill_accepted`, `close_for_victory`, `cancel_for_result`, `advance_secured` |
| `RewardChestController` (composed LAST) | collectible reward chests: run-owned ledger (`RewardChestModel`), bounded placement, Interact opening (gets the press before Discovery/encounters), return-portal hint; pays bonus levels, Cures and the run-only second slot through `RunState`/`CureController` | `changed`, `opened(id, outcome)`; producers call `request_chest()` (Arena kill pipeline, `OptionalBossController`, `context.reward_chests`) |
| `RunEncounter` nodes | authored map- or area-specific encounters (children of `Encounters` in the arena scene: `CisternTrial`, `ForgottenShelter`); per-run state, optional `EncounterModal` | answers to blocker queries; `context.request_level_up`, `context.request_modal`, `context.grant_blessing`; `milestone_committed(id, subject)` |

### Shared scene nodes

These keep their own contracts: `SpawnDirector`, `HazardField`, `BossDirector`, `OasisField`, `AreaController`.

Autoloads (`RunSession`, `GameAudio`, `GameLocale`, `GameInput`, `GameProgress`) outlive scenes and hold **no** run state, apart from the session choices kept in `RunSession`. `GameProgress` holds the profile and only a reference to the currently active `ProgressRun`; the Arena owns that record.

### Meta-progression facts

| Fact | Reported by | Boundary |
|---|---|---|
| Run start (character id, mode, starting map id, eligibility) | Arena `_ready` → `GameProgress.begin_run()` | After the run-start gate in `_enter_tree` |
| Verified encounter milestone | `RunEncounter.commit_milestone(id, subject)` → Arena forwards (`milestone_committed`) | Right after the encounter's own once-only reward reservation (and, where it grants one, the reward commit) |
| Genuine kill by enemy id | Arena kill pipeline → `ProgressRun.record_kill(definition.id)` | Every accepted kill; committed only with the run result |
| Optional boss victory | `OptionalBossController.reward_committed(boss_id)` → Arena forwards | Only after `commit_optional_reward()` succeeded |
| Run result | Arena `_enter_result()` → `ProgressRun.finish()` | The single RESULT entry; Survival wins only with the real requirement. A Timed Survival secured finale commits once at the end of the finale frame instead (the RESULT entry then commits nothing again) |
| Run abandoned | Arena `_exit_tree()` → `ProgressRun.abandon()` | Restart, Title, debug Reset, exit |

Character level and XP are not progression facts. Shard collection therefore commits nothing; the result screen reads `RunState.level` when it opens, which after a secured finale is after the shard sweep was paid (the progress commit at the end of the finale frame is unchanged and never repeated).

The Arena forwards milestone ids without naming them. A run is tainted (commits nothing) when it is an explicit debug fixture or used a debug lock bypass; a debug engine alone never taints a run.

## 3. Interfaces

- **RunFlow** ([`run_flow.gd`](../scripts/run/run_flow.gd), RefCounted)
  - It is a pure model: the `TRANSITIONS` table, `request(next) -> bool`, `can_enter`, `is_playing`, a bounded history and a rejected-request counter.
  - Exactly **one** entry handler is passed to the constructor, and that handler is the Arena. Controllers get the RunFlow to read the state and request transitions. They never subscribe to entries.
  - A rejected request changes nothing. This is how stale deferred calls and late signals are neutralized.
- **RunModal** ([`run_modal.gd`](../scripts/run/run_modal.gd), Node)
  - Base class for paused choices. `modal_state` names its flow state.
  - When its state is entered, the Arena calls `enter_modal(previous)`. The modal opens **deferred**, and only if it is still in the tree and the flow is still in its state; otherwise it counts as a stale opening. On opening it pauses the tree, hides the custom cursor, ducks music and calls `open_modal()`.
  - `hide_modal()` and `cancel_for_result()` close it.
  - When the choice is complete, the modal emits `resolved`. The Arena then applies the **single resume policy** (`_resume_after_modal`):
    1. a pending mutation, unless a Survival win is due;
    2. otherwise queued level-ups (`present_next()` if UPGRADE is already open);
    3. otherwise `RunFlow.resume_state()`: PLAYING, or SECURED after a secured Timed finale.
- **RunEncounter** ([`run_encounter.gd`](../scripts/run/run_encounter.gd), Node)
  - `area_id` restricts the encounter to one area; empty means every area.
  - Hooks: `bind_context`, `_on_bound`, `advance`, `on_area_entered`, `allows_boss_advance`, `travel_block_reason`, `sealed_portal_caption`, `interaction_block_reason`, `summon_block_reason`, `owns_spawning`, `on_run_result`, `snapshot`, `debug_defeat_wave`, `get_modal`.
  - Every default is neutral, so an encounter overrides only what it changes.
- **EncounterModal** ([`encounter_modal.gd`](../scripts/run/encounter_modal.gd), RunModal)
  - A paused choice owned by an encounter (flow state `ENCOUNTER`). The encounter creates it in `_on_bound` and returns it from `get_modal()`. The Arena registers it like every modal (flow, music duck, `resolved` → single resume policy, `changed` → HUD, result cancellation) and remembers which encounter modal requested `ENCOUNTER`, so several encounters may own one.
- **EncounterContext** ([`encounter_context.gd`](../scripts/run/encounter_context.gd), RefCounted)
  - Typed service bundle: flow, run state, player, spawn director, boss director, areas, HUD, cures, a read-only `blessings` view, `clock`, `request_level_up`, `refresh_portal`, `request_modal`, `grant_blessing` (the existing BlessingState rules), `interaction_blocker`, `reserved_points` (active event spaces to keep clear of), `interrupt_channels`, `seed_value` (the run's area seed), `debug_enabled`.
  - Encounters never receive the Arena.
- **Callables instead of back-references.** Controllers receive cross-cutting questions as Callables, so none of them holds the Arena:
  - the clock (`get_elapsed_time`);
  - blockers (`travel_block_reason`, `interaction_block_reason`, `_summon_block_reason`, `sealed_portal_caption`);
  - the victory check (`_check_survival_victory`).
- **No reflective access.** Nothing uses `get()`, `set()` or `call()` with string names on the Arena. Debug hooks and tests use the public controller APIs, for example `arena.level_ups.choose(id)`, `arena.travel.debug_travel_now()` and `arena.finish_run(false, &"hit")`.

## 4. Run-flow state machine and event flow

```
PLAYING -> PAUSED | UPGRADE | RESULT | OASIS | AREA_TRAVEL | MUTATION | DISCOVERY | ENCOUNTER | SECURED
PAUSED -> PLAYING | TRANSITION | SECURED        TRANSITION -> PAUSED (scene change rejected)
UPGRADE -> PLAYING | RESULT | MUTATION | SECURED
OASIS / AREA_TRAVEL -> PLAYING | UPGRADE | RESULT | MUTATION | SECURED
MUTATION -> PLAYING | UPGRADE | RESULT | SECURED
DISCOVERY / ENCOUNTER -> PLAYING | UPGRADE | MUTATION | RESULT | SECURED
SECURED -> PAUSED | UPGRADE | MUTATION | RESULT
RESULT -> (terminal; Restart/Title reload the scene)
```

The numeric values are a debug and test contract (0 = PLAYING … 8 = DISCOVERY, 9 = ENCOUNTER, 10 = SECURED). New states must be **appended**.

**SECURED (Timed Survival finale, fail closed).** `RunFlow.secure()` is a one-way flag: PLAYING can never be entered again, SECURED cannot be entered before it, and every resume (`resume_state()`) goes to SECURED. Because the clock, infection, contact/hazard judging, projectiles, the directors and the timeline are all gated on PLAYING, none of them runs after the victory; `accepts_same_frame_events()` stays true only for the finale frame itself (one blast that killed the boss and its neighbours) and closes at its end. The tree keeps running (the player walks), the player is disarmed, enemies are frozen (`PROCESS_MODE_DISABLED` removes their bodies from physics) and retired a few per frame without death, and only `advance_secured()` runs: queued choices, the Mutation Shard sweep (every remaining shard, the boss's own reward and same-frame drops included, flies in within `SWEEP_SECONDS` + `MAX_SWEEP_STAGGER` of model time, independent of visuals) and its bounded drain, the reward chest (`RunFlow.allows_world_interaction()`), the HUD and the finish hold. Pause, UPGRADE and MUTATION return to SECURED; RESULT follows once the finale chest was opened, every shard was paid and every choice resolved (then `SECURED_SETTLE_SECONDS`), or after the finish hold. The hold skips only the visual sweep (`skip_sweep` moves every shard's XP to the owed queue); the owed XP is still paid in bounded steps, its choices still open, and the run finishes by itself once settled (no second hold, no chest re-payment, no second progress commit).

**Per frame** (`advance_frame`, PLAYING only):

> pending mutation → clock → Survival win → infection expiry → cures → blessing → rescue → scheduled boss (unless an encounter holds it) → Timed timeline (Timed Survival only) → encounters → spawn director → hazards → oasis field → travel → heartbeat → locators and HUD → discovery hints → reward chests → Mutation Shards (last: proximity pickup, flights, bounded drain; a gained level requests UPGRADE like a kill did)

**Per frame in SECURED** (`advance_secured`): pending mutation → Mutation Shard sweep and bounded drain → queued level-up → enemy retirement → reward chests → status visuals, locators and HUD → finish hold (skips only the visual sweep) → automatic finish after the opened finale chest once every shard was paid.

**Per physics step** (PLAYING only, re-checked after each step):

> cure pickups → oasis channel → contact hits → portal channel

The end of Sand Step protection replays the first three steps with zero added time.

**Kill pipeline** (`on_enemy_defeated`): kills are accepted in PLAYING and in the states that a PLAYING step can enter mid-frame (`RunFlow.accepts_same_frame_events`). The order is:
1. an optional boss lost without a real kill is rejected;
2. count the kill (and tally it by stable `EnemyDefinition.id` in the run's `ProgressRun`);
3. XP: the kill's actual, director-scaled `get_xp_reward()` is **dropped** as a Mutation Shard at the death position in the current area (zero XP drops nothing; nothing is granted here, only collection pays through `RunState.add_xp`);
4. cure drop;
5. the Timed timeline's guardian credit (accepted kills only), then optional-boss reward or scheduled-boss bookkeeping; a Timed Survival finale kill secures the victory here (before any modal callback) and reserves the finale chest with the boss's earned Cure;
6. Survival check (before any level-up can open);
7. HUD refresh;
8. level-up check (for levels queued by other sources; the kill itself queues none).

Removal paths (distance cleanup, cap replacement, crowd thinning, travel clean-up, secured retirement, encounter aborts) never emit `defeated`, so they never drop a shard.

**Mutation Shards and travel.** Shards belong to the area they fell in; other areas' shards stay in the model, hidden and uncollectable. `_apply_area_context` tells the controller the new area (an attraction interrupted by travel falls back to its ground point). After a genuine arrival, `_on_area_entered` first runs the encounters' `on_area_entered` (a cleared Cistern return retires the home portal there) and then `MutationShardController.on_area_entered`: if no portal of the new area leads back to the departed area (or its load failed for good), that area's shards are carried next to the arrival point during the black fade and swept into the player once play resumes. Nothing is paid during AREA_TRAVEL, so no modal can open behind the fade; rejected travel and failed loads never reach this. A result during the fade cancels the travel before any swap.

**Result:** only the first accepted `finish_run` enters RESULT. The RESULT entry then:
1. commits the frozen run facts to the run's `ProgressRun` (exactly once);
2. disarms the player;
3. cancels every modal and closes the Mutation Shard ledger (nothing is collected or paid after the outcome);
4. hides event widgets;
5. notifies the encounters;
6. shuts the boss director down;
7. cancels travel (kills the fade tween; no swap);
8. shows the result screen deferred, exactly once.

## 5. Initialization order and teardown

**`Arena._enter_tree()`** (before any child is ready): the meta-progression run-start gate replaces a locked character or starting world (an explicit debug fixture may keep it and is tainted).

**`Arena._ready()`:**

1. Debug hooks (only `debug_fixture` in a debug engine), `RunFlow`, `RunState`, the run's `ProgressRun` (`GameProgress.begin_run`), player upgrade bindings.
2. `_compose_controllers()` in this order: combat, cures, shards, level-ups, mutation, optional boss, discovery, oasis, travel, (Timed Survival only: the timeline, moved before the chests), reward chests (last: it receives the Interact press first; the optional boss gets its reference right after).
   - Every signal is connected **once** here.
   - Menu creation order is preserved (MutationMenu before the discovery card).
3. Pause menu signals, contact protection, cursor, spawn markers.
4. `AreaController.configure` (the home area loads synchronously), `SpawnDirector`, `HazardField`, `BossDirector`.
5. Area context, then `_bind_encounters()`: one shared `EncounterContext`. The debug fixture may skip authored encounters and free them.
6. First HUD refresh, audio hand-over, `GameInput` subscriptions, held-input guard, cursor.

**Teardown:**
- Restart, Title and debug Reset replace the scene. Every controller, model, tween, menu and encounter is freed with it.
- `Arena._exit_tree()` restores the cursor, stops rumble, abandons the run's `ProgressRun` (no run-end statistics), cancels the travel fade and disconnects the `GameInput` subscriptions.
- Encounters free their own UI in `_exit_tree`.
- `RunFlow` and the models are RefCounted and are released with the scene.
- The SceneTree `paused` flag is cleared before every scene change (`leave_paused_run`).

## 6. Extension recipes

- **New arena or map**
  1. Make an inherited scene of `scenes/run/arena.tscn`, or a copy.
  2. Set the `map`, rules and seed exports.
  3. Put its own `RunEncounter` nodes under `Encounters`.

  The base Arena works with no encounters, as the composition test shows with an alternative configuration.
- **New area**
  1. Add an `AreaDefinition` in `data/areas/` and its visual scene in `scenes/areas/`.
  2. Register it with the `AreaController`.
  3. Bind area-specific rules as an encounter with `area_id = &"<id>"`, never as Arena code.
- **New encounter**
  1. Write a script that `extends RunEncounter` (see `scripts/challenges/cistern_challenge.gd`).
  2. Set `area_id`.
  3. Override only the hooks it needs.
  4. Add the node under `Encounters` in the arena scene.

  Use `context` for every service. Never reach into the Arena. Rewards go through `context.request_level_up` and the cure controller. Keep per-run state on the node.
- **New paused choice (modal)**
  1. Append a `RunFlow.State` and its transitions.
  2. Write a `RunModal` subclass that owns its menu and offer and emits `resolved`.
  3. Compose it in `_compose_controllers()` and add it to `_modals`.

  The Arena's generic modal branch handles the entry effects. **A choice that belongs to authored content** does not need steps 1 and 3: subclass `EncounterModal`, return it from `RunEncounter.get_modal()` and open it with `context.request_modal` (see `scripts/challenges/identity_encounter.gd`).
- **New character, weapon, upgrade or enemy:** these are data-first; see the README sections. Resource classes are in `scripts/definitions/`.
- **New specialist enemy** (telegraphed attack, untargetable phases): extend `scripts/enemies/specialist_enemy.gd`. It derives `can_take_damage()` / `can_infect()` / `is_touching_player()` from three policy answers, draws the fixed strike marker and uses the run-owned `SpecialistAttackBudget` that the `SpawnDirector` binds before the enemy enters the tree. Tunables go into a `SpecialistAttack` subclass referenced by `EnemyDefinition.special_attack`. No Arena change, no new autoload. Recipe: README *Combat and Identity*.
- **New identity encounter:** an `IdentityEncounterDefinition` resource plus an `identity_encounter.gd` node under `Encounters`. The milestone mapping lives in `ProgressMetrics`.
- **Achievements and unlock rules:** data-first; see the README section *Meta progression* (recipes) and [`META_PROGRESSION.md`](META_PROGRESSION.md). A new verified milestone is committed by its owning encounter or controller at its reward boundary and forwarded by the Arena, never from a debug command or status change.
- **Steam (future):** implement a `PlatformProvider` in `scripts/platform/steam/`, loaded by path, and hand it to `GameProgress`. It mirrors local grants only. See [`STEAM_INTEGRATION_PLAN.md`](STEAM_INTEGRATION_PLAN.md).

## 7. Debug and tests

- **Debug fixture:** `scenes/debug/debug_arena.tscn` builds a real arena with `debug_fixture = true`. In a debug engine the Arena allocates `DebugHooks`, which drive the game only through public controller APIs. `debug_skip_encounters` leaves authored encounters out. Release builds never construct hooks, and the export preset excludes `scenes/debug/*` and `scripts/debug/*`.
- **Tests:** `tests/` (regression, validation, audio, visual, tools, fixtures, support). Fake providers, failure-injecting profile stores and probe encounters live only in `tests/fixtures/`. Every harness that creates gameplay scenes holds a `GameProgress` debug lease first, so no test writes a real profile. Entry points and expected output are in [`tests/README.md`](../tests/README.md).
- **Debug fixture and progression:** fixture runs are tainted and the fixture also holds a `GameProgress` lease for its lifetime.

## 8. Deviations from a strict per-feature grouping

| Choice | Reason |
|---|---|
| All menu scripts in `scripts/ui/menus/`, including Controls, mutation, oasis gift and Insight discovery | One home for menus, so focus, prompt and localization rules are applied consistently |
| `scripts/data/` renamed to `scripts/definitions/` | Avoids confusion with the root `data/` resources. Class names and UIDs are unchanged |
| `mutation_controller.gd` in `scripts/run/` | Kept next to `mutation_state.gd`, which owns the identity |
| `melee_arc.gd` stays in `scripts/upgrades/` | Belongs with the weapon stats that it visualizes |
| `cure_economy_model.gd` stays in `scripts/economy/` | Pure balancing model with no node dependencies |
| `scripts/challenges/` kept | Home for authored encounters; more trials go here |

## 9. Maintaining resource paths

Move a script together with its `.gd.uid` file and update every scene, resource,
preload, autoload and debug entrypoint that refers to it. Keep stable gameplay
IDs and existing UIDs unchanged. Reimport after a path change, then run
`tests/regression/resource_paths.gd` and the relevant gameplay suites.

The resource-path regression scans the current `data/`, `scenes/`, `scripts/`
and `tests/` trees. It checks resource loading, script compilation, unique UID
sidecars and current UID resolution without requiring a historical file list.
Completed folder transitions remain available in Git history.

## Versioned documents

`.gitignore` ignores `docs/*` except these files:
- `docs/ARCHITECTURE.md`
- `docs/META_PROGRESSION.md`
- `docs/COMBAT_AND_IDENTITY.md`
- `docs/STEAM_INTEGRATION_PLAN.md`
- `docs/ENGINE_UPGRADE_DECISION.md`

Historical package and handoff reports stay local evidence.
