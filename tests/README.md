# Tests

Persistence recovery edge cases are covered by
`tests/regression/progression_recovery_edges.gd`: after an interrupted save,
a second failed or altered write must retain the latest verified temporary
copy. Run it with the same headless arguments as the other regression suites.
It prints `PROGRESSION RECOVERY EDGES checks=N failures=M`.

These are versioned test suites for Undead Dunes (Godot **4.7.2**, standard GDScript). They are plain `SceneTree` scripts with no third-party test framework.

`tests/*` is excluded from every export (`export_presets.cfg`), so nothing here ships.

## Layout

| Folder | Contents |
|---|---|
| `regression/` | Headless gameplay and architecture regressions: core rules, the optional boss, presentation, **arena composition**, **platform seam**, **resource paths and script UIDs**, **meta progression** (profiles/store/rules and scene wiring) |
| `validation/` | Headless validation of presentation, controls and rumble, and languages |
| `audio/` | Headless PCM checks of synthesized music and SFX recipes |
| `visual/` | Screenshot captures. They need a rendering device (not `--headless`), except where noted |
| `tools/` | Developer tools: parse scan, strict-warning setup, input-map dump |
| `fixtures/` | Test-only doubles: `probe_encounter.gd` (alternative `RunEncounter`), `fake_platform_provider.gd`, `faulty_profile_store.gd` (disk-backed, failure injection inside `tests/output/`), `faulty_memory_profile_store.gd` (in-memory, failure injection). Never referenced by production code |
| `support/` | `test_paths.gd`: output folder resolution (`--out=` or `res://tests/output/<suite>/`) |
| `output/` | Generated files (git-ignored, created on demand) |

## Preconditions

1. Use **Godot 4.7.2**, preferably the console executable on Windows (`Godot_v4.7.2-stable_win64_console.exe`), so output and exit codes reach the terminal. Below it is written as `<godot_console.exe>`.
2. Run every command from the project root. No path in any suite is absolute. The suites resolve everything through `res://` and use `--path .`.
3. Import the project first:
   ```
   <godot_console.exe> --headless --path . --editor --import --quit
   ```
   Import after adding, moving or removing resources so the class and UID caches match the current checkout.
4. Every suite exits with code **0** on success and **1** on failure, and prints one summary line.

## Headless entry points

All of these use `--headless --audio-driver Dummy`:

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/core_regression.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/arena_composition.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/platform_seam.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/resource_paths.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/saint_independent.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/presentation_independent.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/progression_profiles.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/progression_wiring.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/specialist_enemies.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/identity_encounter.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/combat_identity_progression.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/body_collisions.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/mutation_shards.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/mutation_shards_load.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/validation/combat_identity_validation.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/validation/presentation_validation.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/validation/controls_rumble_validation.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/validation/language_validation.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/audio/audio_recipes.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/audio/scythe_saint_audio.gd
<godot_console.exe> --headless --path . --script res://tests/visual/merge_sprite_check.gd
<godot_console.exe> --headless --path . --script res://tests/tools/scan_scripts.gd
<godot_console.exe> --headless --path . --script res://tests/tools/input_dump.gd
```

| Suite | Summary line |
|---|---|
| `regression/core_regression.gd` | `COORDINATOR REGRESSION PASS checks=N` (stops at the first failure) |
| `regression/arena_composition.gd` | `ARENA COMPOSITION checks=N failures=M` |
| `regression/platform_seam.gd` | `PLATFORM SEAM checks=N failures=M` |
| `regression/resource_paths.gd` | `RESOURCE PATHS checks=N failures=M` |
| `regression/saint_independent.gd` | `INDEPENDENT SAINT checks=N failures=M` |
| `regression/presentation_independent.gd` | `PRESENTATION INDEPENDENT checks=N failures=M` |
| `regression/progression_profiles.gd` | `PROGRESSION PROFILES checks=N failures=M` |
| `regression/progression_wiring.gd` | `PROGRESSION WIRING checks=N failures=M` |
| `regression/specialist_enemies.gd` | `SPECIALIST ENEMIES checks=N failures=M` |
| `regression/identity_encounter.gd` | `IDENTITY ENCOUNTER checks=N failures=M` |
| `regression/combat_identity_progression.gd` | `COMBAT IDENTITY PROGRESSION checks=N failures=M` |
| `regression/body_collisions.gd` | `BODY COLLISIONS checks=N failures=M` |
| `regression/mutation_shards.gd` | `MUTATION SHARDS checks=N failures=M` |
| `regression/mutation_shards_load.gd` | `MUTATION SHARDS LOAD checks=N failures=M` (plus informational `info:` timing lines) |
| `validation/combat_identity_validation.gd` | `COMBAT IDENTITY VALIDATION checks=N failures=M` |
| `validation/presentation_validation.gd` | `PRESENTATION VALIDATION passed=N failed=M` |
| `validation/controls_rumble_validation.gd` | `CONTROLS RUMBLE VALIDATION passed=N failed=M` |
| `validation/language_validation.gd` | `LANGUAGE VALIDATION checks=N failures=M` |
| `audio/audio_recipes.gd`, `audio/scythe_saint_audio.gd` | `AUDIO PCM checked=N failed=M` |
| `visual/merge_sprite_check.gd` | `MERGE SPRITES checks=N failures=M` |
| `tools/scan_scripts.gd` | `COORDINATOR PARSER checked=N failed=M` |
| `tools/input_dump.gd` | Input map listing (informational; no pass or fail) |

### Interpreting counts

Check counts reflect assertions, not separate hardware scenarios. Counts can
grow as resources, scripts or regression cases are added. `scan_scripts` counts
every `.gd` under `res://scripts`; `resource_paths` discovers the current tree.

Record the summary and any failures for the exact checkout being reviewed.

### What the suites cover

- **`resource_paths.gd`**
  - Loads authored production resources and scenes, compiles first-party scripts,
    and checks that every script has a valid, unique, registered UID resolving to
    its current path. Generated test output and third-party addon scripts are
    excluded. No historical move list or network connection is required.

- **`arena_composition.gd`**
  - Composition: ten controllers under `Controllers` (the Mutation Shard controller right after the cures, the reward-chest controller last), one shared `RunFlow`, every signal connected exactly once, the default authored encounter bound, no debug hooks in a normal run, GameUI menu order.
  - Two runs: Restart and Title free the old arena with its controllers, menus and models; the second run starts clean; GameInput subscriptions and the pause flag are released.
  - Exclusivity: one paused choice at a time; Escape and travel cannot skip it; redraws never reroll; a result replaces it exactly once; late clicks are ignored.
  - Stale deferred openings after a same-frame result, and resume order (mutation before queued level-up, without an unpaused frame).
  - Configurations: an alternative arena bound to the `probe_encounter` fixture; the debug fixture with `debug_skip_encounters`; a source scan proving that the base Arena names no concrete area or encounter.
  - A result during the travel fade: the tween is killed, nothing is swapped, and the result is shown once.
  - Meta progression wiring: one eligible `ProgressRun` per arena with frozen character, mode and starting map, milestone signals wired once, Restart abandons the old record without a result, a stale result is rejected, the explicit debug fixture is tainted.
  - The authored encounter list is counted from the scene (the cistern trial first, then the Forgotten Shelter); the Shelter's `EncounterModal` is registered once; the base Arena also names no `shelter`, `vulture` or `scorpion`.
- **`specialist_enemies.gd`** (Combat and Identity, real arena, manual fixed-step enemies)
  - Every Carrion Vulture and Burrowing Scorpion phase transition in order; landing/emerge point fixed at the warning start and never following the player; full warning before any strike; harmless airborne, buried and emerging phases; strikes infect only inside the marked circle through the ordinary contact judge; hittable, harmless recovery of at least 1.4 s; pause freezes the warning; no attack starts off screen; bounded hiding surfaces without a strike.
  - Real Pistol, Shotgun and Scythe paths: untargetable phases take no damage or bleed and do not spend pierce (the shot hits a zombie behind); preexisting bleed pauses with its remaining ticks and resumes; knockback only in accepting phases; the vulnerable phase is hit.
  - The run-owned attack budget (at most two committed specialist attacks, one vulture); slots released on death, despawn, area clean-up and distance cleanup, which reward nothing; genuine kills are tallied by enemy id.
  - Spawn tables: weights moved (each stage still sums to 1), both specialists before 4:00 on the surface, none in the cistern pool, unchanged trial waves, income and live cap; a seeded SpawnBudget simulation respects `max_alive`.
- **`identity_encounter.gd`** (the Forgotten Shelter with real scenes, flow, BlessingState and GameProgress leases)
  - Data, equal power budget of both identity blessings, catalogs; the seeded appearance roll; safe placement; pause and boss events delay it.
  - Human, Mutated and undecided-mutation (still Human) paths; Leave/cancel and retry; one shared reward reservation against repeated confirmation, replayed milestones, mutating later, travel and re-entry; an identity change while the card is open (signal and silent paths).
  - Blockers at open and confirmation (due boss, boss warning, due Survival win), travel and pause cannot skip the card, a result preempts it, the Survival schedule is untouched and a due boss starts right after; debug fixture taint; an abandoned run keeps its milestone.
- **`combat_identity_progression.gd`** (models, GameProgress under a lease, one real arena)
  - New metrics, per-enemy kill metrics bounded by the run's kills (never double-counted), tampered and legacy facts, the shelter milestone's identity subjects, the bounded ProgressRun tally, an old schema-1 profile without the new keys (unknown ids kept, round trip, reload repeats nothing), the new achievement rules, stale/tainted/abandoned runs, and genuine kills committed at a lost result.
- **`combat_identity_validation.gd`** (real input events)
  - Keyboard (E, Escape = Leave, Enter on Accept), mouse and synthetic controller (A, D-pad, B) from gameplay through the Shelter card and back; held input safety; live German/Polish switch without reroll; the longest card fits 1280x720 in the pseudo locale, German and Polish.
- **`platform_seam.gd`**
  - The readiness state machine of `PlatformProvider` with `NullPlatformProvider` and the test-only fake: refusal before READY, duplicate collapse, confirmation only after flush, terminal SHUT_DOWN, retry from FAILED.
  - No storefront autoload, no Steam SDK symbol in production scripts, no `steam_appid.txt`.
  - It says nothing about Steam itself.
- **`progression_profiles.gd`** (no gameplay scenes)
  - Owner ids and safe profile folders; codec round trip, deterministic output, preserved unknown ids; empty, truncated, oversized, wrong-type, non-integral and infinite input; future schema and foreign owner.
  - Disk store in isolated `tests/output/progression_profiles/` folders: loading creates nothing, backup rotation, recovery from backup and temp, quarantine of unreadable files (bounded), protected newer and foreign files, interrupted rotation and promotion, truncated and failed writes. The folders are deleted at the end.
  - Metrics from run facts and milestones (Survival only with the real requirement, Endless without victory, optional and scheduled bosses separate), deterministic evaluation with prerequisite chains, idempotence across reloads.
  - Catalog validation of every authoring mistake, the shipped catalog (default access for every character and the Desert Dunes, no Cistern lock), test-only future character and starting-world locks, random selection of available content only.
  - `ProgressRun` lifecycle and taint; `GameProgress` under a lease: one batched save per frame, mirror only to a READY fake provider, stale and tainted runs ignored, save failure kept in memory and retried, read-only newer profile, unreadable profile, lease restore.
- **`progression_wiring.gd`** (real scenes, synthetic controller and keyboard input)
  - Title and Pause Progress screen: focus order, D-pad/stick, Confirm, Back/Escape close only the screen, mouse, a paused run stays paused, the pause button is ignored behind it.
  - A finished run commits once (duplicates, stale commits, Restart, Title and reload add nothing); a genuine Survival win and a forged one; a real cistern trial clear and an aborted trial; a real Thirsting Saint victory, replays, a late status and a lost Saint.
  - Debug fixture taint and its nested lease; a locked shipped character in a TEST catalog: disabled card, fallback, refused Play, run-start gate, starting-world fallback, debug bypass taint, unlock by the real rule.
  - Live German and Polish re-rendering without awards; the non-focus, deduplicated notice; layout budget at 1280x720 in pseudo, German and Polish.

## Visual entry points (rendering device required)

Run these without `--headless`. Captures go to `res://tests/output/<suite>/` (git-ignored) unless `-- --out=<folder>` is given:

```
<godot_console.exe> --path . --script res://tests/visual/saint_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --script res://tests/visual/presentation_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --script res://tests/visual/language_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --script res://tests/visual/prompt_glyph_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --script res://tests/visual/merge_sprite_check.gd [-- --out=<folder>]
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/progression_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/combat_identity_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/hud_layout_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --audio-driver Dummy --script res://tests/visual/mutation_shards_visual.gd [-- --out=<folder>]
```

`mutation_shards_visual.gd` captures the Mutation Shards over real arenas (fixed seeds, paused tree, fixed steps): the four value tiers beside a Cure pickup (`tiers.png`), twelve neighbouring kills merged into one 60 XP mass (`merged.png`), a proximity pickup in flight (`attract.png`), the surface before travel (`surface.png`), the Cistern after travel drawing only its own shard (`cistern.png`) and the secured Timed finale sweep in flight (`finale.png`). Headless it runs its checks without captures. It prints `MUTATION SHARDS VISUAL captures=N checks=N failures=M`.

`hud_layout_visual.gd` captures the HUD notification layout over a real, paused Timed Survival arena: the obelisk toast beside the Desert Reaper's panel, the finale toast with the SECURED panel (keyboard and PlayStation glyphs), and a stress stack (boss bar, relocation banner, ring banner, multiline chest toast and an achievement notice) in English, German and Polish at 1280x720, 1920x1080 and 640x480. It prints `HUD LAYOUT VISUAL captures=N`.

`combat_identity_visual.gd` captures the Carrion Vulture (airborne, warning lane and circle, dive, strike, grounded recovery), the Burrowing Scorpion (surface, tunnel trace and marker, warning, emerge, windup, strike, recovery), the Forgotten Shelter in the world, and both identity cards in English, German, Polish and the pseudo locale at 1280x720 and 640x480. It prints `COMBAT IDENTITY VISUAL captures=N`.

The audio suite `audio/audio_recipes.gd` also renders every `vulture_*`, `scorpion_*` and `shelter_*` recipe.

`progression_visual.gd` captures the Progress screen (achievements and content, earned, in-progress, default-access and locked states) in English, German, Polish and the pseudo locale at 1280x720 and 640x480, a locked test-only character card, Progress nested over a paused run, and the achievement notice over a result screen. It prints `PROGRESSION VISUAL captures=N`.

Add `--rendering-method gl_compatibility` to check the Compatibility renderer as well as the default Forward+ (D3D12) path.

## Isolation rules

- **Real preferences are never written.** Suites that open menus or change settings take the `GameInput`, `GameLocale` and `GameAudio` leases, which block writes to `user://input_settings.cfg`, `locale_settings.cfg` and `audio_settings.cfg`.
- **The real progress profile is never touched.** Every suite that creates a gameplay scene (title, character select, arena, player, debug fixture) calls `root.get_node("GameProgress").begin_debug_lease()` **before** the first scene and `end_debug_lease()` at the end. The lease swaps in a temporary in-memory profile (or a test store/catalog/provider passed in its options) and restores the previous state untouched, so no fake progress remains in the autoload. Notices stay off unless a lease passes `{"notifications": true}`. The progression suites also compare the existence and modification time of `user://profiles/local/profile.json` before and after.
- **Temporary settings files** used to test migration and parsing are explicit fixtures under `res://tests/output/`. The suite deletes them before it exits.
- **Seeds are fixed** wherever a suite compares offers, drops or arrivals, so those results are reproducible.
- **Fakes stay here.** Fake providers and probe encounters live only in `tests/fixtures/`.
- **Autoloads are looked up at runtime.** `SceneTree --script` entry points are parsed before autoload names exist, so suites fetch autoloads from `/root/<Name>` at runtime instead of naming them as globals.

## Strict-warning procedure

`setup_strict.gd` rewrites `project.godot`, so run it **only on a disposable copy**:

```
<godot_console.exe> --headless --path <copy> --script res://tests/tools/setup_strict.gd
<godot_console.exe> --headless --path <copy> --editor --import --quit
<godot_console.exe> --headless --path <copy> --script res://tests/tools/scan_scripts.gd
```

The scan must report `failed=0`. Then run the headless suites against the same copy.

## Status

Record native results for each reviewed change. Physical controllers are not covered by any suite: input is simulated. The platform seam suite uses an offline provider and a test double; it does not verify a real Steam integration.

## Cistern presentation regression

`tests/regression/cistern_presentation.gd` checks surface-only tracks and memory caches, preserved placement across real area travel, live world-space interaction glyphs (PlayStation, Xbox, keyboard), locale refresh, boss blocking and water transparency ordering. It takes all four persistence leases. Run headless for assertions, or with a rendering device and `-- --out=<folder>` for cache-glyph and Gunslinger-in-water screenshots.

Expected summary: `CISTERN PRESENTATION checks=N failures=0`.

## Pixel shadow policy

`tests/visual/pixel_shadows.gd` is a headless-compatible regression and optional screenshot fixture. It checks all three player characters, the nine enemy/boss definitions, discrete opacity bands, nearest filtering, shared textures, depth policy, surface light shadow policy, buried visibility and the vulture height cue. It acquires settings/progress leases before real scenes. With a rendering device it captures three character/enemy/cactus comparisons; `-- --out=<folder>` overrides the output location.

Expected summary: `PIXEL SHADOWS checks=N failures=0`.

## Gunslinger balance regression

`tests/regression/gunslinger_balance.gd` checks base cadence/range, Split Shot budget conservation at all ranks with Heavy Rounds, critical and chain damage, Mastery, final projectile caps, meaningful Quickdraw and Hot Barrel (stable id `long_barrel`) ranks with the bounded 64 m/s hot speed over the unchanged 18 m range, accurate upgrade previews, unchanged Shotgun/Scythe tuning, and real emitted bullets dealing fractional damage through Enemy.take_hit. It also checks in-flight snapshots and Execution. All real scenes use settings/progress leases.

Expected summary: `GUNSLINGER BALANCE checks=N failures=0`.

## Character balance regression

`tests/regression/character_balance.gd` covers the character-balance package with real arenas and real physics frames: Hot Barrel 12/10/8 valid-trigger periodicity (disabled and paused attempts never count, no catch-up after a rank change), doubled split budget conservation, 64 m/s / 18 m real flight, in-flight snapshots and shared immutable trail/crit resources; Pierce-before-Ricochet with gold redirect visuals layered over hot and crit; Heavy Impact reference damage (1.0 / 1.6 with Extra Pellets), 3 impacts per trigger shared with Double Blast, once per source/target, walls, airborne Vultures, a Tank without a shove train, no recursion and single rewards; Soul Harvest 8/6/4 attribution (melee and primary bleed only, duplicate callbacks ignored), refresh, 1.5 s active duration frozen by pause/modal, the 1.5 walk cap and an unaffected dash; the Reaper's free base Sand Step and its 3 slot-taking ranks; conserved Bleeding Edge spread to the 1/2/3 nearest, tick timing, phased/full recipients, inherited/impact kills never spreading, queue bounds, active-time aging and travel cancellation; travel/Restart lifecycle; and 240-actor bleed-wave and impact-salvo stress (headless functional coverage, not rendered FPS). The SpawnDirector and enemy scenes are only reached at runtime through the arena.

Expected summary: `CHARACTER BALANCE checks=N failures=0`.

`regression/scarab_challenge.gd`: exclusive wave authoring, real weapons/contact/XP, full three-wave completion, missing-actor replacement, modal freeze and once-only reward (since the reward-chest patch: the clear reserves one chest; the second slot, bonus level and Cure are asserted after opening it); shotgun volley and Double Blast rumble gating.

The Scarab fixture also runs the current 83-actor Cistern trial, shared Shotgun
volley damage and the post-clear pressure: no tick, queue or spawn before the
verified clear; exactly four refill tiers (30, 60, 120, 240, then 240 every
7 active seconds) that queue only the gap to the tier; a full room queues
nothing (no additive bank); removed actors are refilled by exactly the gap;
live + pending never exceed the reached tier, even when other arrivals take
slots; at most eight spawns per frame; Runner rescue at the 240 tier; a paused
clock; the technical 500 guard only as an explicit research clamp that the
next pressure frame replaces with the tier; surface restoration of the shipped
240 cap (the same cap in both areas); seeded discovery odds and once-only
portal retirement. Physics load is
a smoke check, not a frame-rate benchmark.

`regression/runtime_achievements.gd`: live threshold crossings, cumulative-delta deduplication, real enemy callbacks, non-completion on abandonment, taint/stale exclusion, batched saves, save failure/retry and persisted reload. Its world-cap fixture instantiates the shipped Overworld cap of 240 real actors and rejects the 241st.

## Body collisions regression

`tests/regression/body_collisions.gd` drives real physics frames (never
`_physics_process` or `move_and_slide` directly) in an isolated sandbox scene
(floor, wall boxes, the real `player.tscn` and enemy scenes) and in the real
arena. It checks: Tank, Bloated and both bosses block the walking player and
are never moved; Walker, Runner and Scarab yield with real resistance bounded
by their data; Jackal and a surfaced Scorpion yield only slightly, a grounded
Vulture lightly, and a telegraphing Jackal not at all; a crowded line stops the
player (no train), walls and a 2.2 m corridor stop a pushed body; overlapping
spawns separate; a weapon-knocked enemy nudges a light neighbour a bounded
little without knockback, damage, bleed or recursion, and never moves a Tank;
airborne Vultures, buried Scorpions and emerging/burrowed bosses never block
anyone while their damage phases stay intact, and landing/surfacing on the
player never pops it; Sand Step phases through bodies but never walls and
restores blocking (ending inside a body is excepted until separated while the
ContactArea still sees it); a dead enemy stops blocking in the same step;
surrounding crowds never move the player, pushing out is slowed and Sand Step
escapes; a Jackal charge follows its lane through a crowd; a charging Jackal
or boss keeps the player-facing presence bit 16 (a MOVING player never walks
through it, it stops the charge) while dropping crowd bit 8 (it phases through
a Walker in its lane), bullets still use bit 4, and the Sand Step restore query
finds a bit-16-only body; a blocked distant pursuer rests its motion queries
(really fewer native queries, bleed and AI clocks still tick, no rest longer
than 100 ms, a removed blocker or wall opens the path within 100 ms, a shove
or knockback wakes it for the next step, no banked motion), while chasers near
the player and specialists never rest; a blocked zombie still infects through
the real contact poll and a real bullet kill rewards once; and 240 real actors
(the shipped cap, never the 300 research candidate or the technical 500
guard) run through real
physics frames with the rest engaging (wall-clock time per frame is printed for
information only). Movement uses
`Input.action_press/release` on the real move actions. It takes all four
persistence leases and compares the real profile stamp before and after.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/body_collisions.gd
```

Expected summary: `BODY COLLISIONS checks=N failures=0`.

## Timed Survival regression

`tests/regression/timed_survival.gd` (headless, real arenas, all four
persistence leases, real profile stamp compared) checks the RunModePolicy:
Timed Survival binds no encounter, never discovers a portal, places no oasis,
builds no Insight site and refuses travel, Insight interaction and the optional
summon (including the debug entry points) after long active-time advancement;
its only scheduled boss is the 5:00 finale (no boss event before it) and 5:00
alone does not win; Insight cards
are absent for every character across seeded offers, queued level-ups and a
restart, while Endless still offers them and keeps its portal, oasis, encounters
and boss schedule; the director pacing clock runs at 2x (stage, income and mixture
at 60 s equal Endless at 120 s, the initial income is unchanged) while health,
elite chance, XP and the HUD difficulty keep real time; pause freezes the
pacing clock; live and per-tick arrivals stay within the shipped cap.

Intentionally changed expectations (Timed Survival Patch 2, commented in the
suite): the policy now holds one scheduled finale slot, the HUD objective is
"SURVIVE 5 MIN + SLAY THE BOSS", the former "a forced scheduled boss is
refused" check is replaced by "no boss event before the 5:00 finale", and
5:00 starts the finale instead of winning. `progression_wiring.gd`'s Survival
test now kills the real finale boss (win recorded once, Abomination Slayer
earned) instead of winning by time.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/timed_survival.gd
```

Expected summary: `TIMED SURVIVAL checks=N failures=0`.

## Timed Survival events regression (Patch 2)

`tests/regression/timed_survival_events.gd` (headless, real arenas, all four
persistence leases; the real input, locale, audio and progress files are
compared by SHA-256 before and after) covers the authored Timed timeline and
the finale: RunFlow SECURED (appended state 10, PLAYING refused once secured,
pause/choices resume in SECURED, the finale frame's own genuine deaths still
count, later ones never); the policy flags; the BossSchedule finale lead (5:00
exactly, time alone never meets the requirement, a lost finale retries); the
TimedEventModel (one start per frame, late events MISSED, events at or after
the finale never start, the continuous hold with reset, a 0.25 s per-frame
credit cap and once-only completion, the guardian ledger with genuine kills,
bounded refills, abandonment and a once-only reward); composition (Timed
composes TimedEvents before the chests, Endless composes nothing new); the
Runner ring (warning, held arrivals, three batches of at most six, 18 weak
Runners on the 11 m ring, nothing on/near the player or overlapping, no burst
after the hold, at most the free slots at 240 live, and a real escape for all
three characters: one base-weapon hit per Runner, then walking out without a
dash or a hit); the Cursed Obelisk (placement, HUD and locator, 11.9 s is not
enough, leaving resets, pause and an upgrade choice freeze, one long frame
adds at most 0.25 s, one protected elite guardian per frame, exemptions from
distance cleanup and thinning, ordinary kills/deletions/replays never count,
bounded refills, abandonment, spawn give-up, reserved slots at 240 live, ONE
chest of exactly 1 level + 1 Cure opened explicitly, Dune Mastery for a MAX
build); the Vulture wave (warning, at most one bird per frame and six alive
including ordinary ones, income x0.5, unchanged telegraphs and attack budget,
live physics with at most one committed dive); large deltas; the finale (no
win at 5:00 or 100 s later, overtime HUD, a deleted boss is no victory and
retries, the genuine kill secures and commits once); the SECURED phase
(contact, poll, hazard, projectile, melee, forced late death, infection clock,
spawns and rescue all closed; enemies frozen then retired without credit;
pause; walking without dash/attack; queued choices first; same-frame modal
kill; chest Cure stored / pouch full / heal + identity choice; one result;
keyboard Space, PlayStation L2 and remapped finish holds; interact never
finishes; an unplaceable chest; Restart keeps the single committed win;
EN/DE/PL panel text with live glyphs and no bracketed button text); the
outcome boundary after the victory (stale accepted-hit callbacks and direct
or deferred defeat requests are refused in SECURED, behind a finale-frame
upgrade choice and behind the pause menu, while the finish hold, the chest
flow and `finish_run(true)` still end in one victory, and a defeat before the
finale kill or in Endless still defeats); and an ignored obelisk still
winning with every character. The ring escape walks for a fixed number of
physics steps (2.4 s of simulated time), not a wall-clock window; the wall
clock only bounds a hung engine.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/timed_survival_events.gd
```

Expected summary: `TIMED SURVIVAL EVENTS checks=N failures=0`.

## Five-skill build regression

`tests/regression/five_skill_builds.gd` (headless, all four persistence leases)
checks the five-skill limit for every character in both modes with
deterministic seeded offers and exact upgrade IDs: rank-ups of a selected skill
take no slot; a sixth skill is refused at the apply() boundary and by the real
level-up controller (stale cards included); prerequisites and no-effect ranks
never leave an empty modal; "MAX LEVEL" appears in the HUD and the level-up card
once the build is exhausted; Dune Mastery is offered from the next level-up
while other catalog cards stay unowned, remains uncapped and keeps its exact
damage curve; queued level-ups, restart reset and area-travel retention.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/five_skill_builds.gd
```

Expected summary: `FIVE SKILL BUILDS checks=N failures=0`.

## Reward chests regression

`tests/regression/reward_chests.gd` (headless, real arenas, all four
persistence leases, real profile stamp compared) checks the collectible reward
chests (`scripts/rewards/`): the run-owned ledger (unique keys, per-chest
snapshots, once-only payouts, pruning, bounded key history, invalid requests
refused rather than clamped); OVERFLOW conservation: 24 one-Cure boss
completions in one area keep all 24 Cures in 12 chests, 20 merged levels are
all kept, source tags survive merges, the drain pays at most one level and one
Cure per opening and every accepted unit exactly once; in a real arena the
merged chest is drained by separate interactions while an upgrade choice,
repeated/same-frame calls and the result neither pay nor drop the owed
remainder, and a partly paid chest keeps its remainder across Cistern travel;
PENDING -> READY -> OPENED with the HUD count and label; no
walking-over pickup; range, other-area hiding and the deterministic nearest /
lowest-id target; one real E press opens one chest and never also the
Forgotten Shelter card; E, pad A, the PlayStation Cross / Xbox A world glyph,
live locale and a remapped Interact key; LABEL LAYOUT: for a 2-line boss
chest and a 4-line Cistern chest in English, German and Polish with
keyboard, PlayStation and Xbox glyphs, the shaped label quads (from
`generate_triangle_mesh()`, not the orientation-padded AABB) lie entirely
above the prompt quad at the shared anchor, glyph and verb fit the prompt
viewport, and the whole label projects on screen; repeated keys, input spam, deferred
and post-result calls; a bonus level opening the deferred upgrade modal and
queued levels resolving into Dune Mastery at five MAX skills; stored, full
(explicit toast, one ground Cure) and infected (heal, mutation choice, then
the level) Cures; SAFE PLACEMENT: obstacle avoidance; the coordinator
reproducer (reserved points exhaust the preferred search and a solid box
stands on the former fallback spot) ends in a relaxed, grounded,
obstacle-free spot; a fully caged player keeps three rewards reserved with at
most 12 samples per frame, a wait between cycles and turns for every pending
chest, then all three are placed safely and apart once the cage is removed; a
player standing in the portal keeps the reward waiting until they move away;
no floor means no placement until the ground exists; one placement per frame;
pause/modal/result freeze of
placement, opening and animation; the unchanged Memory Cache (same geometry,
its own card and XP) and shared immutable chest resources; the scheduled boss
migration (kill XP dropped as the boss's Mutation Shard at the defeat,
counters and achievement at the defeat, the Cure only in the chest, replayed
callbacks and deletion reserve and drop nothing); the Cistern
clear (immediate facts, chest inside the room while the 30-tier pressure
runs, return caption and one approach hint, slot before Cure on a full pouch,
travel keeps/hides chests, leaving unopened pays nothing, Restart resets);
Timed Survival reserves no chest during its first 20 s (its finale and
obelisk chests are covered by `timed_survival_events.gd`).

Intentionally changed expectations in older suites (reward timing only):
`arena_composition.gd` counts nine controllers; `saint_independent.gd` and
`scarab_challenge.gd` assert the bonus level, Cure and second slot after
opening the reserved chest instead of at the defeat/clear. Within
`reward_chests.gd` the coordinator review replaced the former clamp
assertion (oversized data was clamped) by refusal, and the former immediate
fallback assertion by the safe-or-retry placement checks above.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/reward_chests.gd
```

Expected summary: `REWARD CHESTS checks=N failures=0`.

## Input prompts regression

`tests/regression/input_prompts.gd` (headless, real Controls menu and arenas,
all four persistence leases, the real input/locale/audio/profile files compared
byte-for-byte) covers three prompt defects:

- **Keyboard labels**: `KeyLabelResolver` policy with an INJECTED engine
  (`set_engine_override`, a fake German layout): a pending `^`/`´` dead key
  (composed "Â"/"Ê", bare "^" for D/Space/Escape, the reported Controls
  pattern), lower-case compositions, AZERTY, Cyrillic, Turkish dotless i,
  empty/unprintable answers, the per-layout trusted-label memory, and named
  keys never querying the engine. In the real Controls menu: defaults
  W/S/A/D/Space/E + Escape under the erroneous engine, repeated refresh/focus/
  reopen, device and family switches, EN/DE/PL, genuine `^`/`´`/Ö rebinds, a
  real captured rebind, Reset to defaults, no spontaneous rebinding, and
  unchanged movement/dash/interact behaviour. The real Windows dead-key state
  is NOT reproduced here; the erroneous OS output is fed deterministically.
- **HUD Sand Step**: the dash line draws the live dash glyph (Space,
  PlayStation L2, Xbox LT, Nintendo ZL, remapped pad/key) between localized
  texts, with rendered geometry (no overlap, centred, inside the panel, above
  the other ability lines and the bar) in EN/DE/PL, at 640x480 and 1920x1080,
  cooldown text and bar without per-frame rebuilds, pause, result, Soul
  Harvest, and the Gunslinger without a dash.
- **Forgotten Shelter**: the actionable hint is a `WorldPrompt` (Cross symbol,
  Xbox A, the real key, remaps, locale), the label has no textual button and
  sits above the prompt, range/blocker visibility, no auto-open, one E opens a
  neighbouring chest only, the next opens the card once, Leave and a claim.

Intentionally changed expectations in older suites: `character_balance.gd`
reads the Sand Step line through `RunHUD.get_ability_text()`/`dash_line`
instead of `ability_label.text`, and `combat_identity_validation.gd` checks the
shelter's `WorldPrompt` instead of "Examine" inside the Label3D text.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/input_prompts.gd
```

Expected summary: `INPUT PROMPTS checks=N failures=0`.

## Enemy geometry regression (crowd optimization)

`tests/regression/enemy_geometry.gd` (headless) spawns two copies of all ten
enemy types through the real director and checks the shared immutable render
geometry (`scripts/presentation/shared_geometry.gd`): equal parts share one
cached mesh, different dimensions never do, resized telegraph lanes stay
private, the merged Scarab body equals its nine former BoxMesh parts, hit
flash / squash / phases / lanes / Vulture shadow fade stay per instance, no
shared mesh property changes, collision shapes stay private, and the bounded
cache falls back to private meshes when full. It takes all four persistence
leases.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/enemy_geometry.gd
```

Expected summary: `ENEMY GEOMETRY checks=N failures=0`.

## HUD notification layout regression

`tests/regression/hud_layout.gd` (headless, the real `run_hud.tscn` inside a
sized host Control, all four persistence leases, the real input, locale,
audio and progress files compared by SHA-256) checks the RunHUD
NOTIFICATION LAYOUT: the toast, the boss/event banners, the boss bar and the
SECURED panel never intersect the MEASURED side panel, the controls hint or
a shown achievement notice, for a minimal and a fully grown panel in
English, German, Polish and the pseudo locale at 1280x720, 1920x1080 and
1280x960 (the logical size of a 640x480 window); every wrapped line stays
visible; a short message stays centred and the long English obelisk toast
slides beside the panel on one line; all four top regions shown together
never overlap and keep their order, and realistic combinations end above the
screen centre; a host resize, a growing or shrinking panel, a language
switch while paused and a prompt-family switch re-flow the regions through
the HUD's own signals while the toast keeps its tween, stays frozen while
paused and hides on its own timer; the SECURED panel keeps its bottom edge,
its live interact/dash glyphs (keyboard, PlayStation, Xbox) fit inside it in
EN/DE/PL; the allocator keeps fixed-size panels at full width against
synthetic reserved rects (next free row below/above, gaps on all four
sides, split rows); the 560 px boss bar, the achievement notice and a grown
panel shown together (also the visual fixture's full stack and the SECURED
finale with the hint row) stay pairwise apart, on screen, gap-clear and
readable in EN/DE/PL at every size and through a resize round trip; a
result leaves no region.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/hud_layout.gd
```

Expected summary: `HUD LAYOUT checks=N failures=0`.

## Mutation Shards regression

`tests/regression/mutation_shards.gd` (headless, real arenas, all four
persistence leases, the real input/locale/audio/progress files compared by
SHA-256) covers collectible enemy-kill XP (`scripts/shards/`):

- **Model:** merge radius (nearest wins, areas never merge), zero/negative XP
  and non-finite points refused; value tiers and the procedural pixel art
  (larger silhouettes with more pixels per tier, crisp alpha, shared
  textures, not Cure green); the 1.75 m radius boundary; other-area frames
  never move or collect; bounded attraction, capped hitch steps, no double
  collection; a multi-level collection equals a reference `RunState`;
  250,000 XP paid as 16 + 9 chunks of `MAX_XP_PER_GRANT`, a 1e12 XP record
  draining in exact bounded steps, the documented `MAX_DROP_XP` input bound,
  an expired run that accepts nothing; 400 drops against the 160 record cap
  (exact aggregation, the far-drop fallback to the oldest shard, per-area
  caps); interrupted attraction on travel, carry + sweep bounded wherever the
  player stands, the destination's own shards untouched; the finale sweep of
  every area with a late drop; the closed ledger.
- **Real arena:** composition (after the cures, chests last, wired once, one
  MultiMesh per tier plus shadows, nearest/alpha-scissor/unshaded, no light,
  Area3D or body, nothing under `Pickups`); death position vs player
  position, director-scaled and elite XP, replayed/deferred callbacks,
  zero-XP kills, five same-frame kills, adjacent merges; distance cleanup,
  plain removal and travel clean-up drop nothing; pickup radius, bounded
  attraction, exact XP and one coalesced sound for a crowd; pause and upgrade
  freeze; a multi-level shard opening the real modal; locale, prompt family
  and window size switches; 250,000 XP chunked per frame with a reentrant
  `changed` listener; one outer frame with a listener re-entering
  `advance()` pays at most one 160,000 XP budget (total delta measured after
  the frame, 90,000 left owed, paid exactly once on the next frame); the
  chest's direct bonus level (no shard); no
  collection after a lost RESULT; Restart frees the old ledger and visuals.
- **Travel:** rejected travel behind a choice and a failed area load change
  nothing; a real Cistern trial cleared by genuine wave kills, then the
  one-way return: during the fade (AREA_TRAVEL) the Cistern's shards are
  carried and sweeping with nothing paid, then exactly their XP is paid on
  the surface while the surface shards stay where they fell.
- **Timed finale:** the genuine kill secures without XP; the boss's shard and
  a same-frame kill sweep; a later death and a replayed callback drop nothing;
  pause freezes the sweep; bounded SECURED frames pay everything and resolve
  every choice before any result; the chest still opens and the automatic
  finish follows once; the 1.5 s auto-finish starts only after the last
  in-flight shard was paid; the finish hold with shards in flight skips only
  the visual sweep (exact XP, one result, no chest payment, one recorded
  win); with queued choices the hold still resolves every choice first.

`tests/regression/mutation_shards_load.gd` is the deterministic bounded-load
diagnostic: 120,000 seeded model drops over 3,000 frames (cap, merges,
aggregation, bounded flights and grants, conservation, bounded final sweep and
drain) and the real Endless arena at the shipped 240 live enemies with 30
genuine kills per frame for 150 frames (live <= 240, records <= cap, no visual
node growth, conserved ledger). Its `info:` timing lines are informational
only (headless, no frame-rate promise).

Intentionally changed expectations in older suites (Mutation Shards patch,
commented in each suite): `arena_composition.gd` counts ten controllers and
`timed_survival_events.gd` eleven (Timed) / ten (Endless); kill-XP checks now
assert ONE shard holding the kill's exact XP at the kill and the XP on
collection (`body_collisions.gd`, `character_balance.gd`,
`specialist_enemies.gd`, `scarab_challenge.gd`, `runtime_achievements.gd`,
`reward_chests.gd` boss migration, `timed_survival_events.gd` ring Runner);
`timed_survival_events.gd`'s `secure_finale` helper and three finale tests
step the bounded SECURED shard sweep (`settle_secured`) where they formerly
relied on the boss XP queuing choices inside the kill; `scarab_challenge.gd`
sweeps the wave shards before opening the Cistern chest.

```
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/mutation_shards.gd
<godot_console.exe> --headless --path . --audio-driver Dummy --script res://tests/regression/mutation_shards_load.gd
```

Expected summaries: `MUTATION SHARDS checks=N failures=0` and
`MUTATION SHARDS LOAD checks=N failures=0`.
