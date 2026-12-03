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
| `scenes/enemies/` | `enemy.tscn` (base) and inherited variant scenes (jackal, bloated, bosses) |
| `scenes/combat/` | `bullet.tscn` |
| `scenes/areas/` | area visuals (`surface_area.tscn`, `cistern_area.tscn`) and `desert_tile.tscn` |
| `scenes/ui/menus/` | title, character select and card, pause, game over, upgrade, audio options |
| `scenes/ui/hud/` | `run_hud.tscn` |
| `scenes/ui/progression/` | *(extension skeleton, empty)* |
| `scenes/debug/` | `debug_arena.tscn` (debug-only fixture; never exported) |

### Scripts

| Path | Responsibility |
|---|---|
| `scripts/run/` | Run core: `arena.gd`, `run_flow.gd`, `run_modal.gd`, `run_encounter.gd`, `encounter_context.gd`, `run_session.gd` (autoload), per-run models (`run_state`, `mutation_state`, `insight_state`, `blessing_state`), `mutation_controller.gd` |
| `scripts/combat/` | `combat_controller.gd`, `bullet.gd`, `melee_slash.gd` |
| `scripts/cures/` | `cure_controller.gd`, `cure_pickup.gd` |
| `scripts/upgrades/` | `level_up_controller.gd`, catalog, rank state, weapon stats, attack payload, melee arc |
| `scripts/oasis/` | `oasis_controller.gd`, oasis field, site, models |
| `scripts/boss/` | `boss_director.gd`, `boss_schedule.gd`, `optional_boss_controller.gd` |
| `scripts/insight/` | `discovery_controller.gd`, discovery field, model, visibility |
| `scripts/areas/` | `area_controller.gd`, `travel_controller.gd`, travel model, portal, area visuals, desert ground |
| `scripts/challenges/` | authored encounters (`cistern_challenge.gd`, a `RunEncounter`) |
| `scripts/director/` | spawn director, spawn budget, spawn points |
| `scripts/enemies/` | `enemy.gd` (base) and enemy and boss behaviours |
| `scripts/player/` | `player.gd` |
| `scripts/characters/` | `character_catalog.gd` (stable character index order) |
| `scripts/economy/` | `cure_economy_model.gd` |
| `scripts/hazards/` | hazard field, infectious puddle |
| `scripts/definitions/` | Resource classes (`*Definition`, `*Rules`) used by `data/**/*.tres` |
| `scripts/ui/menus/` | every menu script, including Controls, mutation, oasis gift and Insight discovery |
| `scripts/ui/hud/` | `run_hud.gd`, `cure_locator.gd` |
| `scripts/ui/` | shared UI helpers: prompt glyph and bar, menu focus |
| `scripts/ui/progression/` | *(extension skeleton, empty)* |
| `scripts/input/` | `GameInput` autoload, input settings, prompt catalog |
| `scripts/localization/` | `GameLocale` autoload, `LocText` |
| `scripts/audio/` | `GameAudio` autoload, synthesizer, sound bank |
| `scripts/progression/` | Extension skeleton: `profiles/`, `achievements/`, `unlocks/`; no gameplay implementation yet |
| `scripts/platform/` | storefront seam: `PlatformProvider` contract and the offline `NullPlatformProvider` (scaffolding only) |
| `scripts/debug/` | debug fixture and hooks (debug builds only; never exported) |

### Data, tests and other folders

| Path | Responsibility |
|---|---|
| `data/` | shared read-only tuning resources (`.tres`) |
| `data/progression/` | Extension skeleton: `achievements/` and `unlocks/` for authored definitions; user profiles belong in `user://` |
| `tests/` | versioned headless and visual test suites; see [`tests/README.md`](../tests/README.md). Never exported |
| `tools/migration/` | `file_moves.json`, the move manifest for the coordinator installer. Never exported |
| `docs/` | Versioned: this file, `STEAM_INTEGRATION_PLAN.md`, `ENGINE_UPGRADE_DECISION.md`. All other reports are local only (git-ignored) |
| `addons/` | third-party addons with their licenses (untouched) |

### Extension skeletons

These folders are reserved and contain only `.gitkeep`. Nothing loads them yet.

Tracked subfolders distinguish profile persistence (`scripts/progression/profiles/`),
achievement policy (`scripts/progression/achievements/`) and character/map unlock
policy (`scripts/progression/unlocks/`). Authored definitions will live under
`data/progression/achievements/` and `data/progression/unlocks/`. The future Steam
adapter has its own `scripts/platform/steam/` folder; the existing offline contract
stays in `scripts/platform/`. These are directory placeholders, not SDK integration.

| Folder | Intended content | Rules |
|---|---|---|
| `scripts/progression/` | `ProgressionService` (future autoload): per-user local profiles, a meta-progression ledger, unlock policy, achievement records, the taint flag for debug runs | Gameplay reports **facts** (run won, trial cleared). Only this service decides unlocks. It is idempotent per stable ID |
| `data/progression/` | Authored achievement and unlock definitions, and the local-ID → platform-API-name map | Stable IDs never change; API names are never renamed after publishing |
| `scripts/ui/progression/` | Profile, achievement and unlock screens (logic) | Read-only views of `ProgressionService` |
| `scenes/ui/progression/` | Their scenes | Same as above |
| `scripts/platform/` | Exists: `PlatformProvider` contract, `NullPlatformProvider`. Later: a Steam provider loaded by path | A mirror only. It never grants local rewards (see [`STEAM_INTEGRATION_PLAN.md`](STEAM_INTEGRATION_PLAN.md)) |

## 2. Ownership of one run

`Arena` ([`scripts/run/arena.gd`](../scripts/run/arena.gd)) is the **composition root and run loop**. It names no area, trial, oasis gift, Insight site or optional boss.

### What the Arena owns

| State | Notes |
|---|---|
| `RunFlow` | The one run-flow state machine, plus every **entry effect**: pause, cursor, music duck, rumble stop, disarming, modal exclusivity |
| `elapsed_time` | The one active clock, plus the fixed per-frame and per-physics-step order |
| Kill pipeline | Kill count, XP, scheduled-boss bookkeeping |
| Run end | Survival victory decision; result finalized exactly once; pause, Restart/Title, controller loss; teardown |
| Blockers | Combines blockers from the boss director and every encounter |

### Controllers

Each controller is a child of the `Controllers` node, created in `_compose_controllers()`.

| Owner | Owns | Reports with |
|---|---|---|
| `CombatController` | attacks (bullets, melee), contact and hazard hit judging, transient actor cleanup | `hit_accepted(result, source)` |
| `CureController` | ground cures, drops (`CureEconomyModel`, loot rng), rescue cure, infection heartbeat | `infection_cleared`, `changed` |
| `LevelUpController` (`RunModal`) | UPGRADE modal, frozen offer, upgrade rng | `resolved`, `changed`, `upgrade_applied(id)` |
| `MutationController` (`RunModal`) | MUTATION modal (identity lives in `RunState.mutations`) | `resolved`, `changed` |
| `OasisController` (`RunModal`) | OASIS modal, gift offer (`OasisRewardModel`), blessings, drinking channel | `infection_cleared`, `resolved`, `changed` |
| `OptionalBossController` | optional-boss summon permission, reward ledger commit | (called by Discovery and the kill pipeline) |
| `DiscoveryController` (`RunModal`) | DISCOVERY modal, Insight sites (field, model, menu), Interact input | `resolved`, `changed` |
| `TravelController` | AREA_TRAVEL sequence, portal channel, generation-guarded fade tween | `arrived`, `entered`, `resolved`, `changed` |
| `RunEncounter` nodes | authored map- or area-specific encounters (children of `Encounters` in the arena scene) | answers to blocker queries; `context.request_level_up` |

### Shared scene nodes

These keep their own contracts: `SpawnDirector`, `HazardField`, `BossDirector`, `OasisField`, `AreaController`.

Autoloads (`RunSession`, `GameAudio`, `GameLocale`, `GameInput`) outlive scenes and hold **no** run state, apart from the session choices kept in `RunSession`.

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
    3. otherwise PLAYING.
- **RunEncounter** ([`run_encounter.gd`](../scripts/run/run_encounter.gd), Node)
  - `area_id` restricts the encounter to one area; empty means every area.
  - Hooks: `bind_context`, `_on_bound`, `advance`, `on_area_entered`, `allows_boss_advance`, `travel_block_reason`, `sealed_portal_caption`, `interaction_block_reason`, `summon_block_reason`, `owns_spawning`, `on_run_result`, `snapshot`, `debug_defeat_wave`.
  - Every default is neutral, so an encounter overrides only what it changes.
- **EncounterContext** ([`encounter_context.gd`](../scripts/run/encounter_context.gd), RefCounted)
  - Typed service bundle: flow, run state, player, spawn director, boss director, areas, HUD, cures, `clock`, `request_level_up`, `refresh_portal`, `debug_enabled`.
  - Encounters never receive the Arena.
- **Callables instead of back-references.** Controllers receive cross-cutting questions as Callables, so none of them holds the Arena:
  - the clock (`get_elapsed_time`);
  - blockers (`travel_block_reason`, `interaction_block_reason`, `_summon_block_reason`, `sealed_portal_caption`);
  - the victory check (`_check_survival_victory`).
- **No reflective access.** Nothing uses `get()`, `set()` or `call()` with string names on the Arena. Debug hooks and tests use the public controller APIs, for example `arena.level_ups.choose(id)`, `arena.travel.debug_travel_now()` and `arena.finish_run(false, &"hit")`.

## 4. Run-flow state machine and event flow

```
PLAYING -> PAUSED | UPGRADE | RESULT | OASIS | AREA_TRAVEL | MUTATION | DISCOVERY
PAUSED -> PLAYING | TRANSITION        TRANSITION -> PAUSED (scene change rejected)
UPGRADE -> PLAYING | RESULT | MUTATION
OASIS / AREA_TRAVEL -> PLAYING | UPGRADE | RESULT | MUTATION
MUTATION -> PLAYING | UPGRADE | RESULT
DISCOVERY -> PLAYING | UPGRADE | MUTATION | RESULT
RESULT -> (terminal; Restart/Title reload the scene)
```

The numeric values are a debug and test contract (0 = PLAYING … 8 = DISCOVERY). New states must be **appended**.

**Per frame** (`advance_frame`, PLAYING only):

> pending mutation → clock → Survival win → infection expiry → cures → blessing → rescue → scheduled boss (unless an encounter holds it) → encounters → spawn director → hazards → oasis field → travel → heartbeat → locators and HUD → discovery hints

**Per physics step** (PLAYING only, re-checked after each step):

> cure pickups → oasis channel → contact hits → portal channel

The end of Sand Step protection replays the first three steps with zero added time.

**Kill pipeline** (`on_enemy_defeated`): kills are accepted in PLAYING and in the states that a PLAYING step can enter mid-frame (`RunFlow.accepts_same_frame_events`). The order is:
1. an optional boss lost without a real kill is rejected;
2. count the kill;
3. XP (queued as level-ups);
4. cure drop;
5. optional-boss reward or scheduled-boss bookkeeping;
6. Survival check (before any level-up can open);
7. HUD refresh;
8. level-up check.

**Result:** only the first accepted `finish_run` enters RESULT. The RESULT entry then:
1. disarms the player;
2. cancels every modal;
3. hides event widgets;
4. notifies the encounters;
5. shuts the boss director down;
6. cancels travel (kills the fade tween; no swap);
7. shows the result screen deferred, exactly once.

## 5. Initialization order and teardown

**`Arena._ready()`:**

1. Debug hooks (only `debug_fixture` in a debug engine), `RunFlow`, `RunState`, player upgrade bindings.
2. `_compose_controllers()` in this order: combat, cures, level-ups, mutation, optional boss, discovery, oasis, travel.
   - Every signal is connected **once** here.
   - Menu creation order is preserved (MutationMenu before the discovery card).
3. Pause menu signals, contact protection, cursor, spawn markers.
4. `AreaController.configure` (the home area loads synchronously), `SpawnDirector`, `HazardField`, `BossDirector`.
5. Area context, then `_bind_encounters()`: one shared `EncounterContext`. The debug fixture may skip authored encounters and free them.
6. First HUD refresh, audio hand-over, `GameInput` subscriptions, held-input guard, cursor.

**Teardown:**
- Restart, Title and debug Reset replace the scene. Every controller, model, tween, menu and encounter is freed with it.
- `Arena._exit_tree()` restores the cursor, stops rumble, cancels the travel fade and disconnects the `GameInput` subscriptions.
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

  The Arena's generic modal branch handles the entry effects.
- **New character, weapon, upgrade or enemy:** these are data-first; see the README sections. Resource classes are in `scripts/definitions/`.
- **Meta progression and Steam**
  1. Implement `ProgressionService` in `scripts/progression/`, with data in `data/progression/` and UI in `scripts/ui/progression/` and `scenes/ui/progression/`.
  2. Have the Arena or controllers emit run **facts** to it.
  3. Mirror confirmed local achievements through a `PlatformProvider`.

  See [`STEAM_INTEGRATION_PLAN.md`](STEAM_INTEGRATION_PLAN.md).

## 7. Debug and tests

- **Debug fixture:** `scenes/debug/debug_arena.tscn` builds a real arena with `debug_fixture = true`. In a debug engine the Arena allocates `DebugHooks`, which drive the game only through public controller APIs. `debug_skip_encounters` leaves authored encounters out. Release builds never construct hooks, and the export preset excludes `scenes/debug/*` and `scripts/debug/*`.
- **Tests:** `tests/` (regression, validation, audio, visual, tools, fixtures, support). Fake providers and probe encounters live only in `tests/fixtures/`. Entry points and expected output are in [`tests/README.md`](../tests/README.md).

## 8. Deviations from a strict per-feature grouping

| Choice | Reason |
|---|---|
| All menu scripts in `scripts/ui/menus/`, including Controls, mutation, oasis gift and Insight discovery | One home for menus, so focus, prompt and localization rules are applied consistently |
| `scripts/data/` renamed to `scripts/definitions/` | Avoids confusion with the root `data/` resources. Class names and UIDs are unchanged |
| `mutation_controller.gd` in `scripts/run/` | Kept next to `mutation_state.gd`, which owns the identity |
| `melee_arc.gd` stays in `scripts/upgrades/` | Belongs with the weapon stats that it visualizes |
| `cure_economy_model.gd` stays in `scripts/economy/` | Pure balancing model with no node dependencies |
| `scripts/challenges/` kept | Home for authored encounters; more trials go here |

## 9. Old to new paths

Every move is listed with its baseline hash in [`tools/migration/file_moves.json`](../tools/migration/file_moves.json). In short:

| Old | New |
|---|---|
| `scenes/arena.tscn`, `scripts/arena.gd` | `scenes/run/arena.tscn`, `scripts/run/arena.gd` (rewritten as composition root) |
| `scenes/{title_screen,character_select,character_card,pause_menu,game_over,upgrade_menu,audio_options}.tscn` | `scenes/ui/menus/` |
| `scenes/run_hud.tscn` | `scenes/ui/hud/` |
| `scenes/player.tscn`, `enemy.tscn`, `bullet.tscn`, `desert_tile.tscn` | `scenes/player/`, `scenes/enemies/`, `scenes/combat/`, `scenes/areas/` |
| `scripts/{title_screen,character_select,pause_menu,game_over,upgrade_menu,mutation_menu,oasis_reward_menu,audio_options}.gd`, `scripts/ui/controls_menu.gd`, `scripts/insight/insight_discovery_menu.gd` | `scripts/ui/menus/` |
| `scripts/{run_hud,cure_locator}.gd` | `scripts/ui/hud/` |
| `scripts/{bullet,melee_slash}.gd` | `scripts/combat/` |
| `scripts/cure_pickup.gd` | `scripts/cures/` |
| `scripts/{player,enemy}.gd` | `scripts/player/`, `scripts/enemies/` |
| `scripts/{character_catalog,run_session,spawn_points,desert_ground}.gd` | `scripts/characters/`, `scripts/run/`, `scripts/director/`, `scripts/areas/` |
| `scripts/data/*.gd` | `scripts/definitions/*.gd` |
| `_validation/*`, `_coordinator_validation/*` | `tests/validation/`, `tests/regression/`, `tests/audio/`, `tests/visual/`, `tests/tools/` |

`.gd.uid` files move with their scripts, so UIDs are unchanged.

## Versioned documents

`.gitignore` ignores `docs/*` except these files:
- `docs/ARCHITECTURE.md`
- `docs/STEAM_INTEGRATION_PLAN.md`
- `docs/ENGINE_UPGRADE_DECISION.md`

Historical package and handoff reports stay local evidence.
