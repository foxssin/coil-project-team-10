# Tests

These are versioned test suites for Undead Dunes (Godot **4.7.2**, standard GDScript). They are plain `SceneTree` scripts with no third-party test framework.

`tests/*` is excluded from every export (`export_presets.cfg`), so nothing here ships.

## Layout

| Folder | Contents |
|---|---|
| `regression/` | Headless gameplay and architecture regressions: core rules, the optional boss, presentation, **arena composition**, **platform seam**, **resource paths and script UIDs** |
| `validation/` | Headless validation of presentation, controls and rumble, and languages |
| `audio/` | Headless PCM checks of synthesized music and SFX recipes |
| `visual/` | Screenshot captures. They need a rendering device (not `--headless`), except where noted |
| `tools/` | Developer tools: parse scan, strict-warning setup, input-map dump |
| `fixtures/` | Test-only doubles: `probe_encounter.gd` (alternative `RunEncounter`), `fake_platform_provider.gd`. Never referenced by production code |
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
  - Composition: eight controllers under `Controllers`, one shared `RunFlow`, every signal connected exactly once, the default authored encounter bound, no debug hooks in a normal run, GameUI menu order.
  - Two runs: Restart and Title free the old arena with its controllers, menus and models; the second run starts clean; GameInput subscriptions and the pause flag are released.
  - Exclusivity: one paused choice at a time; Escape and travel cannot skip it; redraws never reroll; a result replaces it exactly once; late clicks are ignored.
  - Stale deferred openings after a same-frame result, and resume order (mutation before queued level-up, without an unpaused frame).
  - Configurations: an alternative arena bound to the `probe_encounter` fixture; the debug fixture with `debug_skip_encounters`; a source scan proving that the base Arena names no concrete area or encounter.
  - A result during the travel fade: the tween is killed, nothing is swapped, and the result is shown once.
- **`platform_seam.gd`**
  - The readiness state machine of `PlatformProvider` with `NullPlatformProvider` and the test-only fake: refusal before READY, duplicate collapse, confirmation only after flush, terminal SHUT_DOWN, retry from FAILED.
  - No storefront autoload, no Steam SDK symbol in production scripts, no `steam_appid.txt`.
  - It says nothing about Steam itself.

## Visual entry points (rendering device required)

Run these without `--headless`. Captures go to `res://tests/output/<suite>/` (git-ignored) unless `-- --out=<folder>` is given:

```
<godot_console.exe> --path . --script res://tests/visual/saint_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --script res://tests/visual/presentation_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --script res://tests/visual/language_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --script res://tests/visual/prompt_glyph_visual.gd [-- --out=<folder>]
<godot_console.exe> --path . --script res://tests/visual/merge_sprite_check.gd [-- --out=<folder>]
```

Add `--rendering-method gl_compatibility` to check the Compatibility renderer as well as the default Forward+ (D3D12) path.

## Isolation rules

- **Real preferences are never written.** Suites that open menus or change settings take the `GameInput`, `GameLocale` and `GameAudio` leases, which block writes to `user://input_settings.cfg`, `locale_settings.cfg` and `audio_settings.cfg`.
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
