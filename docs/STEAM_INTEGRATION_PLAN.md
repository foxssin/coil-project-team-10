# Steam integration plan

Status: **local meta progression is implemented; the Steam adapter is not. There is no working Steam integration.**
Research as of **3 Dec 2026**. Engine: Godot **4.7.2** standard (GDScript, Jolt, Forward+/D3D12 by default, Compatibility also supported).

What exists:
- **Local, offline meta progression** (see [`META_PROGRESSION.md`](META_PROGRESSION.md)): the `GameProgress` autoload, a versioned local profile per owner, declarative achievements with optional platform API names, unlock rules, the Progress screen, run-fact wiring, taint rules and test leases. It works without any storefront.
- **The platform-neutral seam**: [`scripts/platform/platform_provider.gd`](../scripts/platform/platform_provider.gd) (contract and readiness state machine), [`scripts/platform/null_platform_provider.gd`](../scripts/platform/null_platform_provider.gd) (the offline default that `GameProgress` uses), and [`tests/regression/platform_seam.gd`](../tests/regression/platform_seam.gd).

The project does **not** contain:
- an SDK, a GDExtension or `steam_appid.txt`;
- an AppID, a storefront autoload, a Steam provider, a published achievement schema, an upload/retry queue or a Cloud configuration.

No part of this document has been tested against Steam, the Steamworks partner site, a Steam client, Linux or a Steam Deck.

| Exists now | Still needed for a working Steam integration |
|---|---|
| `PlatformProvider` contract and its readiness states | `SteamPlatformProvider` built on GodotSteam, loaded by path from `scripts/platform/steam/` |
| `NullPlatformProvider` (always offline), used by `GameProgress` | Selecting the Steam provider in Steam builds and pumping `poll()` |
| `GameProgress`: local profiles, achievements, unlocks, taint, leases; mirrors a grant only to a `READY` provider | The batched flush, bounded retries and reconciliation policy described below |
| `AchievementDefinition.platform_api_name` (local ID to API name, metadata) | A published partner-site schema whose names match those fields |
| `ProfileOwner` seam (`user://profiles/<id>/`, owner check) | Reading the SteamID and passing it to `ProfileOwner.for_account` |
| Seam test with a test-only fake provider; progression suites | Real AppID, Steam-enabled export preset, depots |

## 1. Verified version matrix

| Item | Value | Evidence |
|---|---|---|
| GodotSteam GDExtension | **v4.24-gde**, released 7 Nov 2026, MIT. Asset `godotsteam-4.24-gdextension-plugin-4.4.zip` | Codeberg release listing |
| Steamworks SDK in that release | **1.65** ("Godot 4.4+ - Steamworks 1.65") | Codeberg release title |
| Minimum Godot for the GDExtension | `compatibility_minimum = "4.4"` | `godotsteam.gdextension` (raw source) |
| Godot 4.7.2 | Expected to load: Godot documents that extensions built for an older 4.x minor version generally work on newer ones. **Not tested natively.** | Godot GDExtension docs |
| Windows x86_64 files | `addons/godotsteam/win64/libgodotsteam.windows.template_debug.x86_64.dll`, `…template_release.x86_64.dll`, `steam_api64.dll` | `.gdextension` library list |
| Linux x86_64 files | `addons/godotsteam/linux64/libgodotsteam…so`, `libsteam_api.so` | `.gdextension` library list |
| Module (pre-compiled editor) build | v4.24 ships Godot **4.7.2** and 4.5.2 editors | Codeberg release listing |
| Repository home | GitHub `GodotSteam/GodotSteam` was archived on 10 Nov 2026. Upstream is now **codeberg.org/godotsteam/godotsteam** | GitHub archive notice, Codeberg |
| Newest Valve SDK version | **Unverified**: the SDK download page requires a partner login | Steamworks SDK page |
| Linux / Steam Deck behaviour | **Unverified** | — |

**Floating-point precision:** the GDExtension must match the engine. Both use single precision, which the project already uses. Check this again whenever the engine or the extension changes.

### Choice of binding

1. **Recommended: the GodotSteam GDExtension (plugin).** It keeps the official Godot 4.7.2 editor and export templates, so the engine stays pinned. It can be added to and removed from the project as files. It is MIT-licensed and its upstream is active on Codeberg.
2. **Alternative: the GodotSteam module build** (a custom 4.7.2 editor with matching templates). It is useful only if a GDExtension limitation appears. Its cost is that the editor and the export templates are no longer the official binaries, which conflicts with the engine pin and with the installer chain.
3. **Not now: Heathen "Foundation for Steamworks".** It targets Godot 4.6, needs a user-supplied SDK 1.63 and depends on the Godot-Game-Framework addon. Its 4.7.2 compatibility is unverified.
4. **Excluded:** Steamworks.NET and Facepunch.Steamworks, because both require C#/.NET and this project is standard GDScript.

**Adopting the addon is a separate, reviewed change.** It adds the `addons/godotsteam/` files with their license. It is pinned to an exact release and the hash of each binary is recorded. Existing third-party addons are not touched.

## 2. Ownership architecture

```mermaid
flowchart TD
    Gameplay["Arena and controllers"] -->|Facts| Progression["GameProgress: implemented"]
    Progression -->|Owns unlocks and records| Profile["Local user profile: implemented"]
    Progression -->|Mirrors achievements when READY| Provider["Platform provider"]
    Provider --> Offline["Offline provider: default"]
    Provider --> Steam["Steam provider: future"]
```

**Rules:**
- **Gameplay never calls a provider.** Run controllers report facts such as "run result", "cistern trial cleared" or "optional boss reward committed". `GameProgress` turns facts into local records (implemented; see [`META_PROGRESSION.md`](META_PROGRESSION.md)).
- **Achievement confirmation stays separate from the gameplay unlock policy.** Unlocks (characters, modes and so on) depend only on the local profile. A Steam confirmation never grants, revokes or delays a local unlock, and a Steam failure never erases local progress.
- **The provider is a mirror.** It receives Steam API names, queues them, flushes in batches and reports confirmations. It holds no gameplay state.
- **Loading is guarded.** The concrete Steam provider script is loaded **by path** only after `ClassDB.class_exists("Steam")` / `Engine.has_singleton("Steam")` returns true. Builds without the extension never parse a `Steam.` reference. The seam test fails if any script under `scripts/` names a Steam SDK symbol, so the concrete provider must live in its own clearly scoped folder, and that test rule must then be relaxed for that folder in the same reviewed change.

## 3. Initialization, failure and shutdown

**Startup order (Steam build only):**

1. **Optional restart:** `restartAppIfNecessary(app_id)` runs with the **real** AppID, before anything else. If it returns true, quit immediately: Steam relaunches the game. Valve skips the relaunch while a `steam_appid.txt` exists next to the executable.
2. **Initialize:** `Steam.steamInitEx(app_id, embed_callbacks)` (GodotSteam ≥ 4.14 signature) returns `{status, verbal}`. The status follows `ESteamAPIInitResult`: OK, FailedGeneric, NoSteamClient, VersionMismatch. GodotSteam sets `SteamAppId`/`SteamGameId` when `app_id` is non-zero, then calls `SteamAPI_InitEx`.
   - **Signature trap:** since 4.14 there is no `retrieve_stats` argument. An old call `steamInitEx(true, 480, true)` becomes `steamInitEx(480, true)`. A stale `steamInitEx(true)` would silently pass **AppID 1**. Always pass named constants.
   - **Automatic initialization:** GodotSteam 4.23 reworked it, and 4.23.2 removed `set_auto_init`/`set_embed_callbacks`. Keep any GodotSteam project setting for automatic initialization **disabled**: the provider initializes explicitly, so failures go through its state machine.
3. **Outcome:**
   - OK moves the provider to `STARTING`. It reaches `READY` after the first successful stats/achievement read (§5).
   - Any other status moves it to `FAILED`. `last_error` holds `verbal`, the game continues offline, and nothing is shown that blocks play. A non-blocking "Steam features unavailable" notice is optional.

**Failure while running:** callbacks reporting errors and a Steam client exit both move the provider to `FAILED`. Local play and local progress continue. A later `start()` is allowed (`FAILED → STARTING`).

**Shutdown:**
- `steamShutdown()` runs exactly once, when the application exits: on `NOTIFICATION_WM_CLOSE_REQUEST` or the `GameProgress` `_exit_tree` (which already flushes the local profile and calls `provider.shutdown()`), **after** a final best-effort platform flush.
- GodotSteam disconnects its callbacks and calls `SteamAPI_Shutdown`.
- `SHUT_DOWN` is terminal: stale callbacks cannot revive the provider. The seam test checks this.
- Scene changes (Restart, Title, debug Reset) never shut the provider down.

## 4. Callback pump ownership (including pause)

- **One owner:** the `GameProgress` autoload. Its `process_mode` is already `PROCESS_MODE_ALWAYS`; the Steam change adds a `_process` that calls `provider.poll(delta)` every frame, and `poll()` calls `Steam.run_callbacks()`. The offline provider needs no pump today.
  - Valve requires callbacks at least once per second. Every frame is the normal approach.
  - The run pauses the SceneTree for menus, modals and the pause menu, so a pausable pump would starve. That is why the owner is `ALWAYS`.
- **Alternative:** `embed_callbacks = true` connects GodotSteam to `SceneTree.process_frame`, which keeps pumping during pause.
  - In that mode `run_callbacks()` does nothing, as it also does after a failed init.
  - Choose **one** mode per build and record it in the provider. Manual pumping is preferred because tests can see it and the owner controls it.
- The debug arena time scale and slow motion do not affect the pump.

## 5. Readiness state machine

`PlatformProvider.State` (one owner: the provider):

```
UNAVAILABLE -> STARTING -> READY | FAILED;  FAILED -> STARTING;  any -> SHUT_DOWN (terminal)
```

| State | Meaning | Achievement requests |
|---|---|---|
| UNAVAILABLE | No backend: non-Steam build, missing extension, debug run, or platform sync disabled | refused. The caller keeps its local record |
| STARTING | Init OK, waiting for the first valid stats/achievement read | refused (re-queued later from the local ledger) |
| READY | Reads and writes allowed | queued; flushed in batches |
| FAILED | Init or backend error; `last_error` explains it | refused |
| SHUT_DOWN | Terminal | refused |

**RequestCurrentStats discrepancy:**
- Valve's ISteamUserStats page marks `RequestCurrentStats` as *deprecated*: the Steam client loads stats before launch, so calling it is "no longer necessary".
- The same page still says, under `GetStat`/`SetAchievement`, that you "must always call this first".
- GodotSteam 4.24's header **has no `requestCurrentStats` binding**.

**Plan:** do not depend on it. After init succeeds, the provider calls `getAchievement(<first mapped API name>)` and checks the returned dictionary's success flag.
- Success means `READY`.
- Failure keeps `STARTING` and retries with a bounded backoff (1 s, 5 s, 30 s, then give up and go to `FAILED`).
- Re-check this when the SDK or GodotSteam is updated.

## 6. Local IDs versus Steam API names

- **Local stable IDs** are the `AchievementDefinition.id` values (for example `cistern_trial_cleared`). They are the keys of the local profile and never change.
- **Steam API names** are the schema names on the partner site (for example `ACH_INTO_THE_DEPTHS`). After publishing they are never renamed: existing unlocks are attached to them.
- **The mapping is authored data (implemented):** each achievement resource has an optional `platform_api_name` (UPPER_SNAKE_CASE, unique, validated by `ProgressionCatalog.validate()`). The shipped names are listed in [`META_PROGRESSION.md`](META_PROGRESSION.md). Stat bindings do not exist yet.
  - It is never hard-coded in gameplay.
  - An empty name means "local only", never an error that blocks play.
- **Player-facing text:** achievement names and descriptions that Steam shows come from the Steamworks schema localization, not from `localization/*.po`. In-game progression UI uses the local catalog. Keep both sets of wording aligned in review.

## 7. Schema publishing (partner site)

1. Create the achievements and stats (API name, type, min/max, increment-only where it fits) under *Stats & Achievements*. Upload the achieved and unachieved icons (check the current icon size requirements on the partner page).
2. **Publish** the schema change. Unpublished changes are invisible to clients.
3. Keep a copy of the schema next to the mapping data, as a reviewed text export or table, so reviewers can compare local data with Steam.
4. Never reuse or rename a published API name. Retire unused ones by hiding them; never repurpose them.

## 8. Stats: get, set, store

- `getStatInt`/`getStatFloat` read values and `setStatInt`/`setStatFloat` set them. The type must match the schema.
- `SetStat` takes **absolute** values: the provider writes the local profile value, never a delta.
- `setAchievement(name)` and `SetStat` only change memory. Nothing reaches Steam, and no unlock notification appears, until `storeStats()`.
- `IndicateAchievementProgress` is optional for progress toasts and is throttled by our own policy.
- `ResetAllStats`/`clearAchievement` exist only in developer tools behind debug builds, never in a player-reachable path. Valve documents them as testing aids. Prefer the Steam console (`steam.exe -console`, then `achievement_clear <appid> <name>` / `reset_all_stats <appid>`).

## 9. Asynchronous confirmation, bounded retries, batching

- **Confirmation:** an achievement is confirmed only when **both** of these hold:
  - a `user_stats_stored` callback reports OK for our game ID (`user_achievement_stored` may also arrive);
  - a following `getAchievement(name)` reports it as achieved.

  Until then it is "requested". `is_achievement_confirmed()` returns true only after confirmation.
- **Batching:** `StoreStats` "can be rate limited … on the order of minutes" (Valve), so the provider flushes in batches, never per event.
  - **Flush points:** run result, return to Title, application exit, and a debounce of at least 60 s between flushes during play.
  - Several pending requests share one flush. Duplicate requests collapse; the seam test covers this.
- **Retries:**
  - If a store fails or is never confirmed, the queue stays dirty and the provider retries at the next flush point with backoff (30 s, 2 min, 10 min).
  - After three failed attempts it stops until the next launch or until the provider returns to `READY`.
  - The local ledger stays the source, so nothing is lost.
- **Never block:** a flush never waits on a frame and never pauses the game.

## 10. Offline use and reconciliation

- **Steam offline mode:** Valve stores achievement and stat changes locally and uploads them later. When data from several machines conflicts, Steam keeps the greater progress.
- **No Steam at all** (provider unavailable or failed): the local ledger records everything and the mirror resumes later.
- **Reconciliation at each `READY`:**
  - Every **locally earned** achievement whose Steam state is not achieved is re-queued. This is idempotent.
  - Stats are pushed as `max(local, steam)` for increment-only stats. Other stats use local values.
- **Steam knows more than the local profile** (another machine, an old install): show it as achieved on Steam, but **never grant local rewards or unlocks** from it. Unlock policy reads only the local profile. Profile sync across machines is a Cloud question (§14), not an achievement question.

## 11. Per-user identity and profile isolation

- Each Steam account gets its own profile root: `user://profiles/steam_<SteamID64>/` (`getSteamID()`; confirm the exact binding name in the 4.24 header). The seam exists: the adapter passes the id it read to `ProfileOwner.for_account("steam", <SteamID64>)`, which validates it and derives the folder. Builds without Steam use `user://profiles/local/` (implemented). The two are never merged automatically.
- **Owner check (implemented locally):**
  - The profile file stores its owner kind and account; `ProfileStore` treats a mismatching file as `FOREIGN_OWNER`, never uses it and never overwrites it.
  - The future mirror must also refuse to push a profile whose owner differs from the signed-in Steam user, for example a different account on the same PC.
  - Family Sharing borrowers have their own SteamID and therefore their own profile.
- **Shared settings:** input, audio and language settings stay machine-level (the existing `user://*.cfg` files) and are never part of a profile.

## 12. Debug and test runs never grant achievements

- **Taint flag (implemented):** a run is tainted when it is an explicit debug fixture (`Arena.debug_fixture` in a debug engine, which is also the only way debug commands exist) or when it used a debug bypass of a locked character or starting world.
  - **Decision:** a debug/editor build alone does **not** taint a run. Ordinary F5/F6 play counts locally, so the earlier idea of an opt-in for debug builds is superseded. A future Steam provider may still stay `UNAVAILABLE` in non-Steam or developer builds, which skips the mirror without touching local progress.
- **Effect:** tainted runs record no statistics, achievements or unlocks and never call the provider.
- **Tests:** test suites hold a `GameProgress` debug lease (temporary profile) and use the fake provider from `tests/fixtures/`, never a real one.
- **Export:** the shipped Steam export preset excludes `scenes/debug/*` and `scripts/debug/*`, as the current preset does.

## 13. No duplicate local rewards

- Local rewards come from the local profile only (implemented: `ProfileData` records each achievement and unlock id once; grants survive reloads and are never revoked).
- Steam confirmations, reconciliation and Cloud downloads never call reward code.
- A second Steam confirmation of the same achievement is a no-op. The fake-provider test covers "already confirmed → not queued again".

## 14. Steam Cloud: saves, versioning, conflicts

- **Mechanism:** use **Auto-Cloud** first (configured on the partner site, no code), syncing only `profiles/`.
  - Use `ISteamRemoteStorage` only if per-file control becomes necessary.
  - The Windows root must match where Godot's `user://` resolves for this project (an AppData root). Linux uses `LinuxXdgDataHome`. Configure root overrides per OS.
- **Excluded from Cloud:** settings files (device-specific: controllers, audio devices) and logs.
- **File rules:**
  - Keep profile files small and split by concern (implemented: one bounded JSON file of at most 256 KiB per owner).
  - Write atomically (implemented: verified temporary file, backup rotation, rename; see [`META_PROGRESSION.md`](META_PROGRESSION.md)). Auto-Cloud must sync `profile.json` and may ignore the temp and unreadable files.
  - Respect the per-user quota and Valve's write limits.
  - Users can disable Cloud, so the game must work without it.
- **Versioning (implemented locally):**
  - The profile has `schema_version` and a migration chain in `ProfileCodec._migrate()`.
  - A file from a **newer** version is never overwritten: the service enters `READ_ONLY`, the Progress screen shows a notice and the file is kept.
- **Conflicts:**
  - Auto-Cloud asks the player at launch when the local and cloud copies have diverged.
  - The profile is also designed to merge safely: union of earned achievements and unlocks, maximum for monotonic stats, and a revision counter for diagnostics. Picking either copy therefore never loses an earned unlock that the other copy had once the next merge-capable launch sees both.

## 15. Overlay without auto-resume

- **Overlay opens:** the provider forwards the GodotSteam signal for `GameOverlayActivated_t` (confirm the exact signal name in the 4.24 header). If the run is in `RunFlow.PLAYING`, `GameProgress` emits a platform-neutral "overlay opened" event (future signal). The Arena handles it like a controller loss: it requests `PAUSED` and shows the normal pause menu.
- **Overlay closes:** **nothing resumes automatically.** The player chooses *Continue*, the same policy as controller reconnection.
- **Modals:** an open modal, a result or a travel transition is never replaced. The pending pause applies when play would resume, which reuses the existing controller-loss path.
- **Unverified:**
  - The overlay may not work when the game is started from the editor (GodotSteam README).
  - Overlay behaviour with D3D12 (Forward+ default) and OpenGL (Compatibility) on 4.7.2 must be tested in a real Steam launch.

## 16. Steam Input glyphs versus our semantic input layer

- **`GameInput` stays the owner** of actions, rebinding, the active controller and prompts. No Steam Input action sets (IGA) are planned. The game keeps reading the Godot Input Map.
- **Steam Input scope: glyph accuracy only.** Under Steam Input gamepad emulation every pad looks like an Xbox controller to Godot. Optional improvement for the *Automatic* prompt family when the provider is `READY`:
  - `GetControllerForGamepadIndex(i)` gives the handle and `GetInputTypeForHandle(handle)` the real device type (PlayStation, Switch, Deck…). Use the result to choose the existing prompt family.
  - Optionally, `GetActionOriginFromXboxOrigin` + `GetGlyphForActionOrigin` (with `TranslateActionOrigin` for newer devices) give the official art for a button. Fall back to our code-drawn glyphs whenever the lookup fails.
  - GodotSteam wrapper names must be confirmed against the 4.24 Input class.
- Manual family selection in Options stays authoritative.
- **Partner configuration:** publish a default controller configuration (gamepad emulation) for the AppID, including the Steam Deck. This is not code.

## 17. Builds without Steam

- **Default:** the current Windows preset stays storefront-neutral. It contains no `addons/godotsteam/`, no `steam_api64.dll` and no AppID, and the `NullPlatformProvider` is used. A missing extension is a normal state (`UNAVAILABLE`), not an error.
- **Separate preset:** a "Windows Desktop (Steam)" preset will include `addons/godotsteam/*`. Other storefronts or itch-style builds keep the neutral preset.
- **AppID:**
  - **AppID 480 (Spacewar) is never a default.** It is not in code, presets, project settings or `steam_appid.txt`.
  - A developer may opt in locally to Spacewar for a quick SDK smoke test by creating an **uncommitted** `steam_appid.txt` with `480`. That file is git-ignored and listed in depot `FileExclusion`.
  - The real AppID is a single constant in the Steam provider's configuration.
- **Keys:** no Steam Web API key and no publisher key ever ship in the client, in any build. Anything that needs server trust needs a separate backend, which is not planned.

## 18. DLLs, export and depots

- **Export layout:** the exported Windows build contains the executable, the `.pck` (or an embedded pack), `libgodotsteam.windows.template_release.x86_64.dll` and `steam_api64.dll`.
  - Godot copies GDExtension libraries next to the executable on export.
  - Verify that `steam_api64.dll` lands there too. If it does not, add it as a dependency in the `.gdextension` `[dependencies]` section, following the upstream template.
- **Templates:** use matching Godot 4.7.2 export templates. The final EXE export is still deferred (see README).
- **`steam_appid.txt`:** Valve says to remove it when uploading. It must never be in a depot (FileExclusion) and never committed.
- **SteamPipe:**
  - `app_build_<appid>.vdf` plus one `depot_build_<depotid>.vdf` per OS depot. Use `FileExclusion` for `*.pdb`, `steam_appid.txt` and debug files.
  - The uploading account needs the correct partner permissions.
  - The **default branch must be set live manually** on the partner site.
  - Use a private beta branch for testing.
- **Signing:** separate from Steam and still open.

## 19. Linux and Steam Deck testing

- **Two paths:**
  - a native Linux build (`linux64` GodotSteam library plus `libsteam_api.so`, an x86_64 Linux export template);
  - the Windows build under Proton.

  Choose one per depot. Proton needs no extra binaries but must be tested.
- **Deck checks (all unverified today):**
  - default controller configuration and the glyph family (§16);
  - 1280×800 legibility, especially at 640×480 UI scaling;
  - suspend and resume;
  - overlay pause (§15);
  - Cloud sync across PC and Deck;
  - Forward+ versus Compatibility performance.
- The project makes no Steam Deck Verified claim, and physical controllers are still unverified.

## 20. Prerequisites still pending

1. A Steamworks partner account, registered application, **real AppID** and depot permissions, held by the project owner.
2. The ID map and a schema published on the partner site.
3. A decision on adopting GodotSteam: select an exact reviewed release (v4.24-gde is the researched candidate), record binary hashes and keep the license.
4. A native 4.7.2 load test of the GDExtension, in the editor and in an exported build, on Windows (Forward+/D3D12 and Compatibility).
5. ~~A local progression service and profile format~~: done (`GameProgress`, see [`META_PROGRESSION.md`](META_PROGRESSION.md)); native results are recorded per reviewed change.
6. A Steam-enabled export preset with installed 4.7.2 templates.
7. A SteamPipe build script and a private beta branch.
8. Linux/Proton and Steam Deck test passes, with physical controllers.
9. A review of SDK/addon license notices and Steam store submission requirements before distribution.

## 21. Sources

Research used only the primary sources listed below. No account, partner login or key was used.

- GodotSteam upstream (Codeberg): https://codeberg.org/godotsteam/godotsteam — release listing (v4.24-gde, Steamworks 1.65), raw `godotsteam.h`, `godotsteam.cpp`, `godotsteam.gdextension`, README
- GodotSteam GitHub (archived, points to Codeberg): https://github.com/GodotSteam/GodotSteam
- GodotSteam documentation (via search summaries; direct fetch returned 403): https://godotsteam.com — changelogs for 4.14 (init signature), 4.23 and 4.23.2 (auto-init and embedded callbacks)
- Steamworks SDK / API overview: https://partner.steamgames.com/doc/sdk/api
- ISteamUserStats: https://partner.steamgames.com/doc/api/ISteamUserStats
- Stats and achievements feature guide: https://partner.steamgames.com/doc/features/achievements
- Steam Cloud: https://partner.steamgames.com/doc/features/cloud
- Steam Input: https://partner.steamgames.com/doc/features/steam_controller and the gamepad-emulation best practices page linked from it
- SteamPipe uploading: https://partner.steamgames.com/doc/sdk/uploading
- Godot GDExtension docs (compatibility, `.gdextension` file): https://docs.godotengine.org/en/stable/tutorials/scripting/gdextension/
- Heathen Foundation for Steamworks (comparison only): its GitHub repository and Godot Asset Store page
