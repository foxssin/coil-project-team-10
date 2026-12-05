# Undead Dunes

A **Bullet Heaven** (survivor-like) game made as a university team project in Godot 4. You fight waves of desert zombies on an endless sand plain. The world is top-down 3D: the player and enemies are `CharacterBody3D` nodes on the X/Z plane, viewed from a tilted camera.

- **Modes:** *Endless* with recurring boss events and every optional event, and *Survive 5 Min* (Timed Survival). Timed Survival has its own authored timeline instead of the Endless optional events (no Cistern/quicksand, no oasis, no Insight sites or Insight (Dune Sight) upgrades, no Forgotten Shelter, no optional summon): a Runner ring at 1:30, an optional Cursed Obelisk at 2:30, a Carrion Vulture wave at 3:45 and the Dune Abomination finale at 5:00. Only the genuine finale kill wins (never the timer alone); it secures the victory and lets you open the finale reward chest before the result. See [Timed Survival events and finale](#timed-survival-events-and-finale). Its ordinary spawn stages, income and mixture advance on a director pacing clock at twice the active time: 60 s of Survival spawns like 120 s of Endless, from the same initial rate. Enemy health, elites, XP and the run clock keep real time. One `RunModePolicy` (`scripts/run/run_mode_policy.gd`) holds these rules.
- **Characters**, in menu order: Gunslinger (Pistol, Easy), Scattergunner (Shotgun, Medium), Desert Reaper (Scythe, Hard).
- **Input and language:** keyboard/mouse and PC gamepads (Xbox, PlayStation, Nintendo, Steam-style or generic button prompts), rebindable controls, and an English text catalog prepared for more languages. See [Controllers and input](#controllers-and-input) and [Localization](#localization).
- **Infection instead of HP:** the first zombie hit starts a 30 s countdown. Each later infection in the same run starts 3 s shorter, down to 5 s. Another hit while infected removes 5 s. Every accepted hit gives 2 s of immunity. You can carry **1 Cure**. A carried Cure is used automatically by the hit that would infect you. Picking one up while infected heals you at once.
- **Progression:** every kill drops its XP as a small **Mutation Shard** where the enemy fell; walk within 1.75 m and it flies into you (no button). See [Mutation Shards](#mutation-shards). Each level up offers a choice of up to 3 upgrade cards. A run builds at most **five** skills; once they are maxed the HUD shows `MAX LEVEL` and further level-ups offer the endless *Dune Mastery* reward.
- **Quicksand and Sunken Cistern:** after 90 s on the surface, a quicksand portal appears. Stand in its ring to sink into a closed cistern room. The Return is sealed until you clear a 3-wave trial. Clearing it once per run leaves a **reward chest** with one bonus level (a real upgrade choice), a Cure and a second carried-Cure slot for that run.
- **Reward chests:** boss victories, the cistern trial and the Timed Survival obelisk guardians leave a collectible chest (the Memory Cache placeholder model in amber) near where they were won. Open it with **Interact** (E / A / Cross, rebindable) within 2.6 m; walking over it never collects it. See [Reward chests](#reward-chests).
- **Also in the game:** rescue carriers (a marked Tank that always drops a Cure if you are infected with none in hand), rare oases with a gift choice, elites, and the Bloated Zombie's infectious death puddles.
- **Combat and Identity:** two specialist enemies on the desert surface, the **Carrion Vulture** (untouchable in the air, dives onto a marked circle, then is stuck on the ground) and the **Burrowing Scorpion** (digs in, travels under a visible sand trace, erupts under a marked circle). Also the optional **Forgotten Shelter**, a rare place whose one choice reads differently for a Human and for a mutated survivor. See [Combat and Identity](#combat-and-identity).
- **Meta progression (local, offline):** achievements and a Progress screen (Title and Pause) backed by one versioned local profile. Unlock rules for characters and starting worlds exist; every shipped character and the current world stay available. No permanent stat boosts and no currency. See [Meta progression](#meta-progression).

## Contents

[Setup](#setup) · [Controls](#controls) · [Controllers and input](#controllers-and-input) · [Localization](#localization) · [Project layout](#project-layout) · [Add or edit a character](#add-or-edit-a-character) · [Weapons and abilities](#weapons-and-abilities) · [Upgrades](#upgrades) · [Enemies](#enemies) · [Combat and Identity](#combat-and-identity) · [Meta progression](#meta-progression) · [Debug arena](#debug-arena) · [Audio](#audio) · [Windows export](#windows-export) · [Git and team practice](#git-and-team-practice) · [Current limitations](#current-limitations)

## Setup

1. `git clone https://github.com/foxssin/coil-project-team-10.git`
2. Install **Godot 4.7.x, the standard build (GDScript, not .NET)**. The project was tested locally with 4.7.2. Stay on 4.7.2 for now: Godot 4.8 is only a release candidate, and a switch happens later in one agreed commit after a separate evaluation (see `docs/ENGINE_UPGRADE_DECISION.md`, 3 Dec 2026, for the reasons and the go/no-go gates).
3. In the Project Manager, choose **Import** and pick `project.godot`. The first import takes a while. Wait until the progress bar at the bottom finishes before running anything.
4. Press **F5** to run the main scene, [`scenes/ui/menus/title_screen.tscn`](scenes/ui/menus/title_screen.tscn).

Notes:
- **Rendering:** the project uses the default Forward+ renderer (Direct3D 12 on Windows) and Jolt Physics, which is built into Godot. No extra install is needed. If your GPU has trouble, try starting with `--rendering-method gl_compatibility` on the command line. That has worked locally as a fallback and doesn't change the project. Don't commit a renderer change to `project.godot` without agreeing on it with the team.
- **Aseprite Wizard** (`addons/AsepriteWizard`, v9.8.0) is bundled and enabled. It is an optional pipeline for editing assets. You only need the Aseprite executable (set its path in the plugin settings) when you import or export `.aseprite` files. Running the game doesn't need it.

Terminal examples below assume the Godot executable is available as `godot` on your PATH. Otherwise use its full path; in PowerShell, put `&` before a quoted executable path. Run commands from the repository root.

## Controls

Default bindings. Labels on the controller follow the active prompt family (the table shows Xbox / PlayStation names).

| Action | Keyboard and mouse | Controller |
|---|---|---|
| Move | WASD (rebindable) or arrow keys | Left stick or D-pad |
| Aim | Mouse (crosshair cursor) | Right stick (keeps the last direction when released) |
| Attack | **Hold** left mouse button (rebindable) | **Hold** right trigger RT / R2 (rebindable) |
| Sand Step dash | Space (rebindable). Desert Reaper with *Sand Step* only | Left trigger LT / L2 (rebindable) |
| Examine (Insight discovery, Forgotten Shelter) | E within 3 m of a revealed site (rebindable) | A / Cross (rebindable) |
| Open a reward chest | E within 2.6 m (same Interact binding) | A / Cross (same Interact binding) |
| Pause (Continue / Options / Progress / Restart / Title) | Esc | Menu / Options (Start); the prompt shows the button's icon |
| Menus | Mouse, or arrows + Enter; Esc = Back | D-pad or left stick, A / Cross = confirm, B / Circle = back |

Holding the aim stick never attacks on its own. Upgrade, oasis and mutation choices are mandatory (no Back); the Insight discovery and Forgotten Shelter cards treat Back as **Leave**. Options, Controls and Progress are reachable from the title screen and from the pause menu; Back closes only the screen on top, and a paused run stays paused.

Input actions (`move_*`, `shoot`, `dash`, `interact`, `pause`, `aim_*`) are defined in [`project.godot`](project.godot) under *Project Settings → Input Map*. The first keyboard/mouse event and the first joypad event of a rebindable action are its defaults; further events (arrow keys, D-pad) are fixed fallbacks.

## Controllers and input

**Owner:** the [`GameInput`](scripts/input/input_service.gd) autoload. It is narrowly scoped to input presentation and preferences: it owns no run state and no game flow. [`InputSettings`](scripts/input/input_settings.gd) holds the validated preferences, [`PromptCatalog`](scripts/input/prompt_catalog.gd) names and draws buttons per family, [`PromptGlyph`](scripts/ui/prompt_glyph.gd) and [`PromptBar`](scripts/ui/prompt_bar.gd) display them, and the [Controls menu](scripts/ui/menus/controls_menu.gd) edits everything.

**Device mode (explicit state machine).** `KEYBOARD_MOUSE`, `CONTROLLER` and `CONTROLLER_LOST`. A controller button press, or a stick/trigger beyond half travel, selects the controller; a key press, a mouse click or a long mouse movement selects keyboard/mouse. Analog noise below the threshold never switches anything, so drifting sticks cannot make prompts flicker. A mouse movement within 0.6 s of controller input keeps controller prompts. This covers mixed use such as a Steam trackpad acting as a mouse.

**One active controller.** In controller mode every joypad event in the InputMap, including the built-in `ui_*` menu actions, belongs to the active controller only. A second connected controller cannot move the player or press menu buttons twice. Its first meaningful press makes it the active controller, and that one press is consumed. Device IDs are never hard-coded to 0. Keyboard and mouse always keep working.

**Aiming.** The last meaningful *aiming* input decides: mouse movement uses the original mouse ray; the right stick is mapped through the camera onto the ground plane (stick up = away from the camera). When the stick rests, the last direction is kept; before any stick input, the player attacks in the movement direction. A small ground arrow shows the stick direction, and the mouse cursor hides while the stick aims.

**Held buttons.** When any menu returns to play, Attack, Dash and Interact are ignored until they have been released once. The button that closed a menu therefore cannot fire, dash or reopen a site. Menus themselves wait until Confirm/Attack is released before accepting a choice.

**Controller disconnected.** If the active controller disconnects during play, the run enters the normal pause menu at once. Infection, boss phases and timers are frozen, and the menu says what happened. If an upgrade, oasis, mutation, discovery or travel screen is open, it is not replaced; the pause happens the moment play would resume without a controller. Result screens are never replaced. Reconnecting never resumes automatically: choose *Continue* with the controller, the keyboard or the mouse.

**Options › Controls** (applied live, saved when the menu closes):
- *Button prompts*: Automatic, Xbox, PlayStation, Nintendo, Steam, Generic.
- *Menu confirm button*: bottom face button (default: Xbox A, PlayStation Cross, Nintendo B) or right face button (Nintendo A, Circle). Back uses the other one. The prompts follow the choice automatically.
- *Rumble*: Enabled (default) or Disabled. While it is Enabled, a *Rumble intensity* row appears below it: Low, Medium, High (default) or Maximum. Disabling hides that row, stops any vibration at once and remembers the intensity for when you enable it again. Rumble plays only on the active controller (hits, cure saves) and stops under every menu. Changing the setting with a controller plays a short preview.
- *Bindings*: one keyboard/mouse slot for Move up/down/left/right, Attack, Sand Step and Interact; one controller slot for Attack, Sand Step and Interact. Select a slot, then press the new input. Escape cancels a keyboard capture; the controller's pause button (Menu, Options, +, Start) or Escape cancels a controller capture, and the capture also gives up after 6 s. While listening, the hint bar shows the real cancel buttons. Taking an input used by another action **swaps** the two. Reserved, never rebindable: Escape, Start/Menu, the Guide button, the D-pad, both sticks and all menu navigation. *Reset to defaults* restores everything.

Every row works with the mouse, the keyboard (arrows, Enter, Esc) and a controller (D-pad or left stick, confirm/back). Left/Right cycles a dropdown without opening it. The menu also works while a run is paused and never resumes it.

Stick deadzones (movement 0.20, aim 0.25, radial) and aim smoothing (off) are internal defaults with no menu row. They are still validated and kept in the settings file, and *Reset to defaults* restores them.

Preferences live in `user://input_settings.cfg` (versioned; every value is type- and range-checked; a broken file falls back to defaults per entry). This file is separate from audio, language and any run data. **Format version 2** stores `rumble_enabled` and `rumble_intensity` (`low`, `medium`, `high`, `maximum` = strength factors 0.25, 0.50, 0.75, 1.00; players only see the names). A version 1 file is migrated when loaded: `rumble` 0 (or less) becomes Disabled with High remembered; a positive value becomes Enabled with the nearest level, where an exact midpoint (0.375, 0.625, 0.875) picks the stronger level, so the old default 0.7 becomes High. An invalid or missing value falls back to Enabled + High; every other preference and binding is kept. The file is rewritten as version 2 the next time the Controls menu closes. A file from a newer version is ignored (defaults).

**Automatic prompt detection: limits.** Godot only reports a controller name, a GUID and sometimes vendor/product IDs, so *Automatic* is a best-effort guess. **Steam Input usually presents a virtual Xbox controller**, so under Steam a PlayStation or Nintendo pad may show Xbox labels; pick the family manually in Controls. The *Steam* family is an explicit art choice (A/B/X/Y with L1/R1/L2/R2). It is chosen automatically only when the device name says "Steam Deck" or "Steam Controller"; it does not read Steam Input action origins, and no Steam SDK is used. Unknown controllers use the *Generic* family (positional symbols).

**Button prompt glyphs.** Glyphs are drawn in code, so no image files are needed. Text on a glyph is centred from the measured outline of the actual font (with a font-metrics fallback), identically for every family. The Xbox **Menu** button and the PlayStation **Options** button are drawn as simple vector versions of their real icons (a round button with three lines; a slanted DualSense capsule with three lines) wherever the pause button appears: the pause prompt bar, the Controls *Pause / back* row and the rebinding cancel hints. Their tooltips use a localized name ("Menu button"), and sentences still read "[Menu]" / "[Options]". Other system buttons keep their text labels.

**Keyboard key names.** Key glyphs follow the player's layout (AZERTY shows Z for the physical W position, German shows Ö), via [`KeyLabelResolver`](scripts/input/key_label_resolver.gd). Special keys (Space, Escape, Enter, Tab, arrows, modifiers, F-keys, keypad) always use their stable names and never ask the OS. For printable keys the OS's *typed character* is checked against the layout's own key code: a result that is only a dead-key composition (a pending `^` turning A into "Â" or D into "AsciiCircum") is rejected in favour of the last trustworthy name of that key on the same layout, or the layout key code. Genuine accent and punctuation keys (`^`, `´`, Ö, Ä) and non-Latin layouts keep their own names. Physical bindings are never changed by naming.

**Live glyphs in the world and the HUD.** Actionable hints draw the real button instead of "[Cross]" text: Insight sites, reward chests and the Forgotten Shelter use a world-space prompt (`WorldPrompt`: interact glyph + verb, with the name label above it), and the HUD's "Sand Step {input:dash}: READY" line is a [`PromptLine`](scripts/ui/prompt_line.gd) that draws the live dash glyph (Space, L2, LT, or a remapped input) in the translator's word order. Bracketed names such as "[Cross]" remain only in explanatory plain-text sentences (toasts such as the Shelter's "Approach and press [Cross]." notice, upgrade descriptions, the pause notice and Controls status lines), never as the actionable prompt itself.

**Add a controller family:** add a `FAMILY_*` constant to `InputSettings.FAMILIES`, a label table to `PromptCatalog.PAD_BUTTONS`/`TRIGGERS`, a detection rule in `PromptCatalog.detect_family()` and a name in `ControlsMenu.FAMILY_NAMES`. For a button that should show an icon, add a `PromptCatalog.SYSTEM_SYMBOLS` entry, a `SYSTEM_DESCRIPTIONS` name (in every catalog with `msgctxt "input"`) and a drawing branch in `PromptGlyph._draw_system_symbol()`.

**Add a gameplay action:** add it to the Input Map with its keyboard event first and its controller event next. Read it through `GameInput.gameplay_pressed()` / `gameplay_just_pressed()` so held-button suppression applies. To make it rebindable, append it to `InputSettings.KEY_REBINDABLE` / `PAD_REBINDABLE` and to `ControlsMenu.ACTION_NAMES`, and add the name to the catalog. Use `{input:action_name}` in any translatable text to show its live button.

## Localization

**Pipeline.** Godot's own translation system, no external packages or network services. The English text in the game is the message id (gettext style). [`localization/en.po`](localization/en.po) is the maintained, authoritative **English source catalog** (msgstr = msgid). PO files are loaded directly by Godot, with no import step, and are registered in *Project Settings → Localization → Translations*. If a catalog is missing, the English id is shown, so the game never shows empty text.

**Language choice.** Options > Language offers English, Deutsch and Polski, plus Automatic (system language). English is the default for fresh settings; existing saved preferences are preserved. German and Polish are complete initial translations for native proofreading. Planned languages remain visible as disabled **TODO** rows; controller cycling skips them. Choices apply live and persist in the existing versioned `user://locale_settings.cfg`, separate from input, audio and run state. The [`GameLocale`](scripts/localization/locale_service.gd) autoload owns this preference. Frozen upgrade/discovery/oasis offers are never rerolled by a language switch.

**Writing translatable code** ([`LocText`](scripts/localization/loc_text.gd)):
- Static text in a `.tscn`: write English; Godot translates it.
- Immediate text: `LocText.tr_format("Level {level} reached!", {"level": 4})` or `tr("Quit")`.
- Text a model stores and a menu draws later: `LocText.msg("+{xp} XP (once in this area)", {"xp": 12})`, rendered with `LocText.render()`.
- A literal translated later elsewhere: `LocText.mark("BURROWING")`.
- Placeholders are **named** (`{level}`). Translators may move them but must keep them. `{input:dash}` inserts the live button prompt, and `{{` / `}}` are literal braces. Formatting is one safe pass: inserted values are never re-parsed. Never glue sentence fragments: write one complete sentence per case (see the result screen messages). Avoid plurals by phrasing (`Upgrades left to offer: {count}`); if a language needs plural forms later, PO plural entries with `tr_n` are supported by Godot.
- Short ambiguous ids (button and key names) use `msgctxt "input"`.
- Resource display names and descriptions in `data/**/*.tres` are English source messages translated at display. Resources are never modified at runtime.
- **Not translated:** stable IDs, stat keys, save/config keys, node paths, enum names, input action names, recipe IDs, debug-arena UI and developer logs or the cistern `configuration_error` (developer-facing, English by design).

**Add a language** (no script edits):
1. Copy `localization/en.po` to `localization/<locale>.po`, for example `fr.po`. Set `"Language: fr\n"` and a suitable `Plural-Forms` in the header.
2. Translate every `msgstr`, keeping every `{placeholder}`. Translate msgctxt `"language name"` / `"English"` into the language's own name (`Deutsch`); this is what the language list shows.
3. Add the file to *Project Settings → Localization → Translations*. The language now appears in Options. An untranslated entry falls back to English.
4. Check layouts in the game, especially at 640×480. A new script, for example CJK or Arabic, may need a font with those glyphs. Godot falls back to installed system fonts where it can; otherwise assign a font with the needed coverage to the UI theme. Coverage for every script and system is **not** guaranteed. Numbers use the `0.00` format in every language today.
5. CSV catalogs also work in Godot (one `keys` column plus locale columns, imported as `.translation`), but the shipped baseline is PO.

**Developer pseudo locale.** `godot --path . -- --pseudo-locale` (debug builds only) builds an accented, bracketed and about 35 % longer copy of the English catalog in memory (`en_XA`). It reveals untranslated text, clipped layouts and broken placeholders. It is never listed for players and never saved.

## Project layout

| Path | Contents |
|---|---|
| [`project.godot`](project.godot) | Engine settings, input map, translations, autoloads `RunSession`, `GameAudio`, `GameLocale` (language choice), `GameInput` (input devices, bindings, prompts) and `GameProgress` (local meta progression) |
| `localization/` | `en.po`, the English source catalog; future `<locale>.po` files go here |
| [`export_presets.cfg`](export_presets.cfg) | Portable Windows Desktop export preset (see [Windows export](#windows-export)) |
| `scenes/` | `run/` ([`arena.tscn`](scenes/run/arena.tscn), one run), `ui/menus/` (title, character select, pause, game over, upgrade, options), `ui/progression/` (Progress screen), `ui/hud/`, `player/`, `enemies/` (base and variants), `combat/`, `areas/`, `debug/` |
| `scripts/` | All GDScript, grouped by responsibility. `run/` (Arena, RunFlow, run models, encounter contract), one folder per feature controller (`combat/`, `cures/`, `shards/` (Mutation Shards), `upgrades/`, `oasis/`, `boss/`, `insight/`, `areas/`), `challenges/` (authored encounters), `definitions/` (Resource classes `*Definition`, `*Rules`), `progression/` (meta progression: `profiles/`, `achievements/`, `unlocks/`), `ui/menus/`, `ui/progression/`, `ui/hud/`, `input/`, `localization/`, `audio/`, `platform/` (storefront seam, offline only), `debug/` and others |
| `data/` | Tuning resources (`.tres`): `characters/`, `weapons/`, `upgrades/`, `enemies/`, `bosses/`, `hazards/`, `maps/`, `areas/`, `blessings/`, `encounters/` (identity encounters such as the Forgotten Shelter), `run/`, `progression/` (catalog, `achievements/`, `unlocks/`) |
| `tests/` | Versioned test suites (never exported). See [`tests/README.md`](tests/README.md) |
| `docs/` | Versioned: [`ARCHITECTURE.md`](docs/ARCHITECTURE.md), [`META_PROGRESSION.md`](docs/META_PROGRESSION.md), [`COMBAT_AND_IDENTITY.md`](docs/COMBAT_AND_IDENTITY.md), [`STEAM_INTEGRATION_PLAN.md`](docs/STEAM_INTEGRATION_PLAN.md), [`ENGINE_UPGRADE_DECISION.md`](docs/ENGINE_UPGRADE_DECISION.md). Other reports stay local |
| `assets/` | Tiles, shaders, UI crosshair |
| `addons/AsepriteWizard/` | Third-party editor plugin (keep its LICENSE) |

[`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) explains each folder, who owns what in a run and how to add arenas, areas, encounters and modals. [`docs/META_PROGRESSION.md`](docs/META_PROGRESSION.md) covers profiles, achievements and unlocks in depth.

**Ownership and persistence rules**
- Everything in `data/` is **shared and read-only at runtime**. Godot caches each `.tres` once, so never modify a loaded definition from code. Changing values in the Inspector is fine.
- Per-run state lives in objects that the [`Arena`](scripts/run/arena.gd) and its feature controllers create fresh for each run: weapon ranks in `UpgradeState`, level, XP, cures and infection in `RunState`, uncollected kill XP in `MutationShardModel`, plus several other models. Restart or going back to Title throws them all away. Area travel keeps the **same** Arena; the `AreaController` only swaps the visual scene inside `Areas/AreaRoot`.
- The `RunSession` autoload holds the selected mode, character index and a one-shot debug-entry flag, in memory.
- The game saves music/SFX preferences from Options to `user://audio_settings.cfg`, the language to `user://locale_settings.cfg` and controls to `user://input_settings.cfg`. These are three separate files, each written when its menu closes.
- Meta progression (statistics, achievements, unlock records) lives in `user://profiles/local/profile.json`, owned by the `GameProgress` autoload. It is written only after progress was earned (batched, once per frame at most), never on startup and never for debug-fixture runs. It is separate from the three preference files. There is no save game of an in-progress run; engine caches and logs are separate from player progress.

## Add or edit a character

Characters: [`data/characters/*.tres`](data/characters) ([`CharacterDefinition`](scripts/definitions/character_definition.gd)), listed in [`scripts/characters/character_catalog.gd`](scripts/characters/character_catalog.gd).

To edit an existing character, open its `.tres` in the FileSystem dock and change its Inspector fields. To add one:

1. In the FileSystem dock, duplicate an existing file, for example `gunslinger.tres` → `dust_ranger.tres`.
2. In the Inspector, set:
   - `id`: a new, stable `StringName`, for example `dust_ranger`. Upgrades refer to this.
   - `display_name`, `card_title`: two lines, for example `Dust Ranger\nRifle (Medium)`.
   - `style_text`: the strength and weakness lines.
   - `body_color`, `menu_order`, `weapon`.
   - *Presentation*: leave `uses_scene_sprite` off to use the coloured capsule and the visible weapon model. Assign your own `sprite_frames` (with `walk_up/down/left/right`) for sprite art; `hide_weapon_with_sprite` hides the code-built weapon when the art draws one. Only the Gunslinger uses the shared scene's sprite sheet today.
   - Add the new display texts to `localization/en.po` (see [Localization](#localization)).
3. **Append** a `preload(...)` line to the end of `CharacterCatalog.DEFINITIONS`. Never insert in the middle or reorder. The array index is the gameplay ID stored in `RunSession.selected_character` (0 Gunslinger, 1 Desert Reaper, 2 Scattergunner).
4. On-screen order comes from `menu_order` (`get_menu_order()` currently returns `[0, 2, 1]`); ties retain catalog order.
5. Give the character upgrades (see [Upgrades](#upgrades)). Cards are filtered by character `id`, not by weapon. A new character with no tagged cards only gets the shared *Dune Mastery* card.
6. **Debug fixture:** its character dropdown uses the same catalog, card titles and `menu_order` automatically. Appending a character needs no extra debug-UI entry; dropdown positions remain separate from stable gameplay IDs.
7. **Availability:** a character without an unlock rule is available to everyone. To lock it behind achievements, add an unlock rule (see [Add a character or starting-world unlock rule](#add-a-character-or-starting-world-unlock-rule)). Rules match the stable `id`, never the catalog index or the display name.

The selection screen builds one card per catalog entry automatically. The portrait comes from the `portraits` array on the `CharacterSelect` root node in [`scenes/ui/menus/character_select.tscn`](scenes/ui/menus/character_select.tscn), indexed by catalog ID. If that slot is empty, it falls back to `CharacterDefinition.portrait`. If both are empty, the frame stays empty. No portraits are assigned yet, and putting an image in `assets/` does not make it appear on its own.

## Weapons and abilities

Weapons: [`data/weapons/*.tres`](data/weapons) ([`WeaponDefinition`](scripts/definitions/weapon_definition.gd)). **Numeric variants need no code.** Duplicate `pistol.tres`, `shotgun.tres` or `saber.tres`, change the values, and point a character's `weapon` at the new file.

**The Desert Reaper's Scythe.** It replaces the old saber placeholder and keeps the stable character ID `desert_reaper`, catalog index 1, the melee pipeline and all eight Reaper upgrades plus Dune Mastery. The file keeps its historical path **`data/weapons/saber.tres`**, so no scene, catalog or save reference changes; only its content is the Scythe. Tuning (small, deliberate): reach **2.8 → 3.0 m**, cap **4.4 → 4.6 m** so all five *Long Reach* ranks stay effective (max 4.5 m). Arc 120° (*Wide Sweep* to 195°), interval 0.65 s, damage 2, bleed, Whirlwind and Sand Step are unchanged. The Reaper stays the slow close-range sweeper next to the precise Gunslinger and the bursty Scattergunner. The model is built in code (`model_kind = SCYTHE`: wooden shaft, metal collar, curved blade). Its swing rotates from +arc/2 to −arc/2 around the hands in `swing_seconds` (0.18 s). The ground sector, with a bright rim at the reach, shows exactly the reach and arc of the one hit test ([`MeleeArc`](scripts/upgrades/melee_arc.gd)). Wide bosses still add their surface bonus: Dune Abomination +0.65 m, Thirsting Saint +0.45 m. The swing plays the new `scythe_swing` sound; `saber_swing` remains in the SoundBank for compatibility.

- `attack_style`: `PROJECTILE` uses the Cadence, Damage and Projectiles groups. `MELEE_ARC` uses the Melee group: `melee_reach`, `arc_degrees`, bleed and whirlwind.
- Every `max_*` / `min_*` field is a **cap** that upgrades can't pass. [`WeaponStats`](scripts/upgrades/weapon_stats.gd) also applies absolute `HARD_*` limits.
- `spread_mode`: `FAN_STEP` widens the fan as projectiles are added (pistol). `FIXED_TOTAL` keeps the total angle and fills it in (shotgun).
- `share_damage_across_projectiles`: when true, the modified weapon damage is one volley budget divided across the final capped projectile count. Enabled for the pistol, disabled for independent shotgun pellets. Upgrade previews and emitted bullets use the same fractional per-projectile damage.
- The presentation fields build a code model: `model_kind` BOX (`model_size`/`model_color` block) or SCYTHE (shaft length = `model_size.z`). `swing_seconds` is the melee swing duration. The sound fields take SoundBank IDs (see [Audio](#audio)).

A **genuinely new attack behavior**, such as a ground nova or a beam, needs code. You would need to:
- add an enum value to `WeaponDefinition.AttackStyle`;
- add a branch in `Player._perform_attack()` ([`scripts/player/player.gd`](scripts/player/player.gd)) that emits a request signal, as `shot_requested` and `melee_requested` do;
- connect and resolve it in [`CombatController`](scripts/combat/combat_controller.gd), as `spawn_bullet` and `perform_melee` do.

Also extend `WeaponStats._apply_modifiers()`: it currently treats every non-`PROJECTILE` style as melee. If the new behavior needs new numbers, add them to `AttackPayload`. Arbitrary new skills can't be added through data alone.

## Upgrades

Upgrades: [`data/upgrades/*.tres`](data/upgrades) ([`UpgradeDefinition`](scripts/definitions/upgrade_definition.gd)), listed in [`scripts/upgrades/upgrade_catalog.gd`](scripts/upgrades/upgrade_catalog.gd).

Edit an existing card's `.tres` to tune it; keep its stable `id`. To add a card:

1. Duplicate a similar file and give it a **new unique `id`**. Treat the `id` like a database key and never rename it later.
2. Set the fields:
   - `display_name`, `description`.
   - `category`: `OFFENSE`, `UTILITY` or `MASTERY`.
   - `character_tags`: exact `CharacterDefinition.id` values, or `*` for every character.
   - `max_rank`: **5** for numeric upgrades, **3** for strong mechanical ones, 1 for a binary unlock, **0** for uncapped Mastery.
   - `weight`: relative chance of being drawn.
   - `prerequisites`: `{ "other_id": min_rank }`.
3. In `rank_values`, map each stat key to an array with **exactly `max_rank` entries**. Each entry is the upgrade's **total** contribution at that rank, not the step added on top of the previous rank.
4. **Append** a `preload(...)` line to `UpgradeCatalog.DEFINITIONS`. Appending keeps the existing draw order stable.

Example for the `dust_ranger` character above, Quickdraw-style:

```ini
[gd_resource type="Resource" script_class="UpgradeDefinition" format=3]

[ext_resource type="Script" path="res://scripts/definitions/upgrade_definition.gd" id="1_upgrade"]

[resource]
script = ExtResource("1_upgrade")
id = &"steady_trigger"
display_name = "STEADY TRIGGER"
description = "Shorter pause between shots."
category = 0
character_tags = PackedStringArray("dust_ranger")
max_rank = 5
weight = 1.0
rank_values = {
"interval_mult": PackedFloat32Array(0.92, 0.85, 0.78, 0.72, 0.66)
}
```

Valid stat keys are the entries of `WeaponStats.STAT_RULES`. Each key also has a rule for combining several upgrades. Some examples:

| Key | Combine rule | Meaning |
|---|---|---|
| `interval_mult` / `damage_mult` | multiply | attack interval / damage factor |
| `extra_projectiles`, `crit_chance`, `reach_add` | add | extra pellets, crit chance (0–1), melee radius |
| `pierce_keep` | max | damage kept per pierce |
| `whirlwind_every`, `dash_cooldown` | smallest value above zero | every Nth swing becomes a whirlwind / dash cooldown in seconds |

**Things to know about offers**
- A rank is offered only if it **changes at least one final stat after the weapon caps**. For example, `crit_chance` on a weapon with `max_crit_chance = 0` is never offered.
- An offer has up to 3 **distinct**, weighted cards and includes at least one OFFENSE card when one is eligible. The offer is frozen until you make a valid choice. Late in a run you may see fewer cards.
- **Five-skill builds (every mode and character).** A run selects at most **five** distinct finite skills (`UpgradeState.MAX_SELECTED_SKILLS`); every finite card counts, including Sand Step and Dune Sight. Further ranks of a selected skill take no slot. Once five are selected, only their ranks are offered, and a sixth skill is refused at the `apply()` boundary as well (`build_full`), so stale cards and crafted IDs cannot add one. Bonus levels, the second Cure slot and challenge XP are not skill picks.
- **MAX LEVEL.** When every selected skill is maxed, or *effectively* maxed (its next rank would change no final stat; shown as `[MAX]`), the HUD and the level-up card show `MAX LEVEL`. Character levels and XP keep counting.
- *Dune Mastery* (`max_rank 0`, `uncapped_stats`, `requires_exhausted_pool`) is the separate endless reward. It appears from the next level-up after the selected build is exhausted, not after the whole catalog, and it never takes a build slot. It stays uncapped with its unchanged `1 + 0.1 * sqrt(rank)` damage curve. Weapon caps can make a rank ineffective before its nominal maximum. If a later stat change gives such a rank an effect again, the rank is offered again and Mastery waits behind it; nothing is latched.
- **Timed Survival** excludes every card whose stats include `insight_rank` (Dune Sight) through `RunModePolicy`, not through ID checks.
- `UpgradeCatalog.validate()` returns a list of data mistakes: duplicate IDs, unknown stats, wrong array lengths, bad prerequisites. Nothing in the repo calls it automatically.

**A new stat** needs code. Add it to:
- `STAT_RULES`;
- a field and a line in `_apply_modifiers()`, plus a `DISPLAY` entry, all in `weapon_stats.gd`;
- if it belongs to an attack snapshot, a field and a copy in `AttackPayload.from_stats()`. Utility values used directly by Player do not need an attack-payload field.

It also needs a **consumer** in Player, a run controller, bullet or enemy code that actually uses the value. Only naming a property does nothing.

## Enemies

Enemies: [`data/enemies/*.tres`](data/enemies) ([`EnemyDefinition`](scripts/definitions/enemy_definition.gd)). Duplicate the `.tres` (e.g. `walker.tres`), not the scene.

For an existing enemy, edit that resource's Inspector fields. To introduce a new variant:

1. Give it a unique `id` and set the stats: `movement_speed`, `max_health`, `radius`, `height`, `color`. Keep `height` above about 1.0, because bullets fly at Y = 0.9.
2. Set the rewards: `xp_reward` (dropped as a Mutation Shard on a real kill; 0 = no shard), and `cure_drop_chance` (default 0, so no drops).
3. Set the director fields: `spawn_cost` and `max_alive` (0 = only the global cap). Leave `is_boss` false for ordinary enemies; set it true for boss assets, which require BossDirector setup. Add sound IDs if you want sounds.
4. Add it to the spawn stages ([`EnemySpawnStage`](scripts/definitions/enemy_spawn_stage.gd)) of **both** maps. Each map is edited separately:
   - [`data/maps/desert_dunes.tres`](data/maps/desert_dunes.tres): the surface, through the `map` export on the Arena node.
   - [`data/maps/sunken_cistern.tres`](data/maps/sunken_cistern.tres): through [`data/areas/cistern.tres`](data/areas/cistern.tres).
5. In each stage, `enemies` and `weights` are parallel arrays. A missing weight counts as 1.0.
   - Only the **latest** stage whose `start_time` is at or before the current time is active. So add the enemy to every later stage too, or it disappears when the next stage starts.
   - Weights only set the **mix**. How often enemies arrive comes from the director's points budget ([`data/run/standard_director_rules.tres`](data/run/standard_director_rules.tres)) and each enemy's `spawn_cost`.

The debug arena's manual spawn list scans `data/enemies/` automatically, so you can test a new file right away. The regular director schedule requires a map-stage reference; scripted boss, rescue and trial spawns use their own configuration.

**Special behavior.** Make an inherited scene of `scenes/enemies/enemy.tscn`, as in [`scenes/enemies/jackal.tscn`](scenes/enemies/jackal.tscn), whose root script `extends "res://scripts/enemies/enemy.gd"`. Override the hooks:
- `_behavior_velocity`, `_after_move`, `_build_body_visual`, `_base_glow`, `_on_death`, `_is_despawn_exempt`, `get_hit_radius_bonus`.

Then assign the scene to `EnemyDefinition.scene`.
- Only a real death emits `defeated`, which drops the kill's XP as a Mutation Shard, rolls drops and spawns `death_hazard`. Distance cleanup frees the enemy silently (no shard, no XP).
- Reusable modules: `death_hazard` ([`HazardDefinition`](scripts/definitions/hazard_definition.gd)) works for any enemy. `charge_attack` is only read by [`jackal_enemy.gd`](scripts/enemies/jackal_enemy.gd). `special_attack` ([`SpecialistAttack`](scripts/definitions/specialist_attack.gd) subclasses) is read by the matching specialist script (see [Combat and Identity](#combat-and-identity)).
- **Untargetable phases** follow one policy: while `can_take_damage()` is false, `enemy.gd` rejects hits, new bleed and knockback, and **suspends** existing bleed (stacks keep their remaining ticks; nothing is dropped or saved up). Bullets skip such a body without spending pierce, ricochets and the Scythe ignore it.

**Cistern trial waves** are hard-coded in `WAVES` in [`scripts/challenges/cistern_challenge.gd`](scripts/challenges/cistern_challenge.gd). The trial is an authored `RunEncounter`: the `Encounters/CisternTrial` node in [`scenes/run/arena.tscn`](scenes/run/arena.tscn), with `area_id = cistern`. The Arena itself has no cistern code (see [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md)). Each recipe `id` is the **file name** under `data/enemies/`. The waves don't read map stages, so edit them separately.

Keep recipe filenames valid when renaming enemy assets. The trial validates the entire plan on arrival and rechecks upcoming enemies. Missing/wrong-type files, boss recipes or invalid counts abort the trial without its reward, restore ordinary arrivals and unlock Return. Partial wave cleanup grants no kill XP. Details appear as `configuration_error` in the debug snapshot. Fix the data and start/reset a fresh run to retry; an aborted trial stays aborted for the current run. During a valid trial, normal arrivals are suspended until completion, so changing a map stage does not change its waves.

Bosses must go through BossDirector. Both the debug list and direct spawn commands use `EnemyDefinition.is_boss`; the active `BossDefinition.enemy` also protects legacy untagged boss data. Filenames no longer decide enemy roles.

**Boss.** The boss is configured in several places:
- [`data/bosses/dune_abomination.tres`](data/bosses/dune_abomination.tres) ([`BossDefinition`](scripts/definitions/boss_definition.gd)) holds the movement settings, stage scaling, music and `patterns`.
- The patterns are [`BossAttackPattern`](scripts/definitions/boss_attack_pattern.gd) entries with kinds CHARGE and SLAM. A new kind needs a branch in [`scripts/enemies/dune_abomination.gd`](scripts/enemies/dune_abomination.gd).
- The boss references its own `EnemyDefinition`, [`data/enemies/dune_abomination.tres`](data/enemies/dune_abomination.tres), with `is_boss = true`.
- The schedule is in [`data/run/standard_boss_rules.tres`](data/run/standard_boss_rules.tres) ([`BossEventRules`](scripts/definitions/boss_event_rules.gd)).
- The BossDirector node in `arena.tscn` has a single `boss_definition`.

## Combat and Identity

Two ordinary specialist enemies for the desert surface and one optional identity encounter. Details, rules and rejected alternatives: [`docs/COMBAT_AND_IDENTITY.md`](docs/COMBAT_AND_IDENTITY.md).

### Carrion Vulture

An infected scavenger bird. It circles out of reach, marks a landing zone, dives, and then sits dazed on the ground.

| Phase | What you see | Hittable | Harmful |
|---|---|---|---|
| Approach / circle | Bird high above its dark ground shadow | No | No |
| Warning (1.1 s) | Hovers; a faint lane from the shadow and an orange circle fill. A screech plays once | No | No |
| Dive (about 0.6 s) | Drops along the lane; the shadow slides and shrinks | No | No |
| Strike (0.18 s) | Lands on the marked point | Yes | Only inside the circle (1.6 m + 0.2 m) |
| Recovery (1.9 s) | On the ground, wings spread, gold glow | **Yes** | No |
| Lift-off (0.5 s) | Rises again, then circles; next dive after a 3.2 s cooldown | No | No |

The landing point is fixed when the warning starts: the player's position then, at most 9 m away. It never follows you, and pause, menus and travel freeze every timer. A dive starts only after 0.4 s on screen, within 11 m, and with a free attack slot (one vulture dives at a time). Its body never pushes or infects you; only the landing hurts, through the normal contact rules (2 s immunity, Sand Step, cures first). Recovery fits about four Pistol shots, two Shotgun blasts or two Scythe swings at base cadence. Health 4, XP 4, spawn cost 4, at most 2 alive.

**Airborne invulnerability is honest.** Only the bird model rises (3 m); its collision capsule stays on the ground inside the shared Y = 0.9 weapon plane. While it is airborne, `can_take_damage()` is false, so shots pass through it to targets behind, bleed pauses and knockback is ignored.

### Burrowing Scorpion

An armoured scorpion that tunnels to where you stood.

| Phase | What you see | Hittable | Harmful |
|---|---|---|---|
| Surface | Walks towards you | Yes | Body contact, like any zombie |
| Burrow (0.5 s) | Sinks; the yellow strike circle appears **at once** where you stood | No | No |
| Tunnel (up to about 1.4 s) | A sand mound travels to the circle, leaving a dust trail | No | No |
| Warning (1.0 s) | The mound trembles under the filling circle; a rumble plays | No | No |
| Emerge (0.4 s) | Rises out of the sand | Yes | **No** |
| Windup (0.45 s) | Tail cocked, chitin rattle | Yes | No |
| Strike (0.2 s) | Sting | Yes | Only inside the circle (1.7 m + 0.2 m) |
| Recovery (1.8 s) | Tail down, gold glow; next burrow after 4 s | Yes | No |

It digs in only between 3.5 m and 11 m from you, after 0.5 s on screen, with a free attack slot. The buried part is hard-bounded (`max_hidden_seconds`); if that bound were ever reached, it surfaces in place and skips its strike. It can never stay hidden or hold up the run. Health 5, knockback resistance 0.3, XP 4, spawn cost 3.5, at most 3 alive.

**Shared attack budget.** At most two committed specialist attacks (warning to strike) run at once in a run, and at most one per type up to its `max_concurrent` (vulture 1, scorpion 2). The budget belongs to the run's `SpawnDirector`. Slots are released when the attack ends, on death, and on any despawn, travel clean-up or teardown.

**Spawn tuning (surface only; the cistern pool and the scripted trial waves are unchanged).** Weights were *moved* from existing enemies, so every stage still sums to 1 and income, live cap and density are untouched:

| Stage | Burrowing Scorpion | Carrion Vulture | Reduced |
|---|---|---|---|
| 2:00 | 0.06 | none | Tank 0.14→0.13, Jackal 0.15→0.14, Runner 0.26→0.24, Walker 0.45→0.43 |
| 2:45 | 0.06 | 0.05 | Bloated 0.11→0.10, Tank 0.12→0.11, Jackal 0.15→0.13, Runner 0.24→0.22, Walker 0.38→0.33 |
| 4:00+ | 0.07 | 0.06 | Bloated 0.15→0.14, Tank 0.14→0.13, Jackal 0.19→0.16, Runner 0.22→0.19, Walker 0.30→0.25 |

So the scorpion joins before the 4:00 Survival boss, and the vulture joins at 2:45.

### The Forgotten Shelter

A rare, optional place on the desert surface. No Insight is needed. One seeded roll per run decides whether it exists (45 %) and when it appears (70–200 s of active play, delayed while a boss warning, fight, due boss or due Survival win owns the moment). It stands 11–15 m from you, at least 7 m from portals, boss markers, the oasis and Insight sites. A toast and a label announce it. Walk within 3 m and press **Interact**.

- **One place, one choice, two presentations.** The card follows your *actual* identity at that moment. You are Human until you really choose a mutation, so an undecided mutation choice still reads as Human. As a Human you read human remnants (a cold lantern, a child's drawing) and can **Light the lantern and rest**. After mutating you sense an organic trail and can **Follow the scent**. With Dune Sight 1+ the card adds a flavour line only.
- **Reward (equal power budget).** Human: *Kept Lantern*. Mutated: *Hunter's Scent*. Both give **+12 % walk speed for 45 s** through the existing blessing rules (one blessing at a time; another blessing is replaced, and the card says so first). This is deliberately conservative: a little stronger and longer than the oasis's Swift Sands (+10 %, 30 s), never permanent, and no Cure.
- **Once per run, shared by both identities.** Leave costs nothing and you may come back. Accept reserves the single completion first, then grants the blessing, then commits the milestone. If your identity changes while the card is open, the stale offer is refused and the card redraws for your new identity. Repeated clicks, replayed signals, area re-entry and mutating later never pay twice.
- **Safety.** No damage, no waves, no escort. The card refuses (with the reason) during a boss warning or fight, while a scheduled boss is due, or when a Survival win is due. Travel, results and other menus cannot coexist with it. Pause never ages its timers. Leaving the surface hides it without resetting it. It never holds back the scheduled boss.

**Debug (debug arena).** *Combat → Specialists: attack at next legal moment* skips only cooldowns and circling delays (on-screen, range and budget gates still apply). Spawn `carrion_vulture.tres` / `burrowing_scorpion.tres` from the enemy list. *World → Reveal shelter now* and *Visit shelter* use the real placement, blockers, card and claim. Inspect shows `specialists` (state, targetability, slot, strike centre, bleed), `specialist_budget` and the `ForgottenShelter` encounter snapshot. Fixture runs are tainted and leased, so nothing counts.

### Add another specialist enemy

1. Write a script that `extends "res://scripts/enemies/specialist_enemy.gd"`. Give it one state enum, a `_set_state()` boundary and the policy answers `is_targetable()`, `is_striking()`, `is_body_harmful()` (optionally `accepts_knockback()`). The base derives `can_take_damage()`, `can_infect()` and `is_touching_player()` from these. Snapshot `strike_center` when the warning starts and call `show_marker()` / `update_marker()` / `flash_marker()`. Call `reserve_attack_slot()` last in the start gate and `release_attack_slot()` when the attack ends. Override `_default_attack()` to return your module type.
2. Add a `SpecialistAttack` subclass in `scripts/definitions/` for its tunables, clamped in `_sanitize_into()`.
3. Make an inherited scene of `scenes/enemies/enemy.tscn` with your script, then a `data/enemies/<id>.tres` with `scene`, `special_attack`, `spawn_cost`, `max_alive`, sounds and stats (`height` ≥ 1.0).
4. Move weight into map stages (keep each stage's sum) of the areas where it is readable.
5. Add sound recipes to `SoundBank.SFX` (shared enemy groups for voices/hits/deaths, `specialist_tell` / `specialist_attack` for cues).
6. Translate `display_name` in all catalogs. Add a kill achievement if you like (see below).

### Add another identity encounter

1. Create `data/encounters/<id>.tres` ([`IdentityEncounterDefinition`](scripts/definitions/identity_encounter_definition.gd)): texts per identity, two `BlessingDefinition`s with **equal** numbers, appearance window/chance, placement distances and a `milestone_id`.
2. Add a node with [`identity_encounter.gd`](scripts/challenges/identity_encounter.gd) under `Encounters` in `scenes/run/arena.tscn` (append it after the existing ones), set `area_id` and `definition`.
3. Add the milestone id to `ProgressMetrics.MILESTONES` (subject required). Restrict its subjects in `MILESTONE_SUBJECTS`, list it in `MILESTONE_ONCE_PER_RUN` (one shared reward per run), and map it in `apply_milestone()` to a counter (and optionally an identity set) in `KINDS`.
4. Put every text in `en.po`, `de.po` and `pl.po` (including upper-case blessing titles).

For a different kind of paused choice, write your own `EncounterModal` subclass and return it from `RunEncounter.get_modal()`. The Arena registers it generically (flow state `ENCOUNTER`), and you open it with `context.request_modal`.

### Achievements for new content

- **Kill goals for an enemy:** add a COUNTER constant to `ProgressMetrics.KINDS` and one `ProgressMetrics.ENEMY_KILL_METRICS` entry (`&"<enemy id>": &"<metric>"`). Then add an achievement `.tres` on that metric. Genuine kills are tallied per run by stable `EnemyDefinition.id` (`ProgressRun.record_kill`, called by the Arena's kill pipeline) and committed only with an eligible finished result. Despawns never count, and the total `enemies_defeated` is never doubled.
- **Encounter goals:** a milestone as above; a set metric with `goal = 2` gives "both identities" achievements.

## Mutations and Human identity

After the first infection actually cured by a ground Cure or the oasis, the
run pauses for a once-per-run choice. A carried Cure preventing infection
does not trigger this menu. Choose one mutation or **Remain Human**; declining
also consumes the offer. Healing never removes a mutation. Restart starts Human.

| Choice | Benefit | Cost |
|---|---|---|
| Infected Arm | +25% weapon hit damage | -10% walking speed |
| Mutated Legs | +20% walking speed | Further infected hits cost 7s instead of 5s |
| Fevered Body | +20% attack rate, respecting weapon caps | New infection timers x0.8, minimum 5s |
| Remain Human | Keep normal stats | No further mutation offer this run |

These are permanent run modifiers, separate from temporary oasis blessings.
Walking modifiers do not affect Sand Step. Attack payloads keep their original
snapshot; Arm damage also feeds damage-derived effects such as bleed. Fever
is disabled when its attack-rate benefit would have no effect at the cap.
Pending XP choices follow the mutation choice without a gameplay frame between
menus. Existing pause, audio ducking, Survival victory and result priority apply.

Edit [`data/mutations/`](data/mutations/) resources using
[`MutationDefinition`](scripts/definitions/mutation_definition.gd). Register additional
definitions in `MutationState.DEFINITIONS`; the current menu has four slots for
the three mutations plus Human, so extend its layout if adding another choice.
[`MutationState`](scripts/run/mutation_state.gd) owns the stable decision;
future encounter conditions should query `is_human()` or `get_id()`, rather than
temporary infection. The HUD shows identity below the character name.

To test in the debug arena: set Cures to 0, simulate infection, then clear it.
The real mutation menu opens. Inspect includes its decision; Reset clears it.
Mutations are preserved by area travel and RunState snapshots (version 3+).
Version 1/2 snapshots remain supported and restore without a mutation.

## Insight discoveries

**Dune Sight** is now enabled as a shared, three-rank utility upgrade in normal
random offers. Offensive-option guarantees and all existing rank caps remain.
The run can still be completed without taking it.

| Stage | Reveals | Reward |
|---|---|---|
| 1 | Fading tracks and a ghostly silhouette | A short Human/mutated-flavored hint; no combat or loot |
| 2 | Memory Cache | 25% of the current level requirement as XP, once per area |
| 3 | Echo Shrine | One bonus level with a normal upgrade choice, once per run across all areas |
| 3 | Mirrored Oasis (surface only) | An **optional** boss summon, the Thirsting Saint (see below). Victory: a reward chest with one bonus level + one Cure, once per run |

Approach within **3 m** and press **Interact** (E / A / Cross by default) to examine a cache/shrine. A paused,
quietened menu shows the exact reward and offers **Accept the memory** or
**Leave undisturbed**. Leaving consumes nothing; returning later creates a new
offer token. A cache freezes its XP amount when opened (rounded up, capped at
the standard 10,000 XP grant limit); its card shows the actual amount. The shrine
fills exactly one XP bar even at late Endless levels above that cap.

Claims use stable IDs in `RunState.insight`; duplicates, revisits and area swaps
cannot repeat rewards. Caches have separate surface/cistern IDs; both shrines
share one global ID. No Cure, infection reset or permanent stat bonus is added.
Human/mutated text differs, while rewards stay equal. Boss events and unfinished
cistern trials block interaction. Existing victory/result priority, same-frame
kill XP and queued upgrade choices remain intact. The Echo Shrine is unchanged
by the optional boss: it stays a separate reward site.

Sites are placed safely near the player when their tier is first unlocked in
an area and stay fixed for that run. Only the current area's sites have nodes;
there are at most four. No site has collision, AI or damage. There are no new
map-wide arrows or vision-obscuring screen effects. Early visuals are code-built
placeholders intended for later art replacement.

**Content data:** [`data/insight/`](data/insight/) contains the three
[`InsightDiscoveryDefinition`](scripts/definitions/insight_discovery_definition.gd)
resources. Edit tier, area availability, global/per-area claim scope, flavor
text and reward kind there. Append new definitions to
`InsightDiscoveryField.DEFINITIONS`; use new stable IDs and keep IDs unchanged
when renaming display text. A `visual_scene` can replace the fallback meshes,
but must be a **cosmetic Node3D**, without collisions, hazards, AI or reward code.

**Rules/services:** [`InsightState`](scripts/run/insight_state.gd) owns stages,
capabilities (`traces`, `memories`, `veiled_encounters`) and the 256-entry ledger.
Unknown gates fail closed. `try_discover()` only records an ID; future callers
must award nothing when it returns false, including when the ledger is full.
[`InsightDiscoveryModel`](scripts/insight/insight_discovery_model.gd) validates
frozen offer tokens, proximity, area, rank, identity, terminal state and ledger
capacity before granting a reward.
[`DiscoveryController`](scripts/insight/discovery_controller.gd) owns the
discovery modal, Interact input and the menu; the Arena owns the run flow,
pause and audio entry effects.
[`InsightDiscoveryField`](scripts/insight/insight_discovery_field.gd) owns current
visuals and remembered positions. It does not own reward claims.

[`InsightVisibility`](scripts/insight/insight_visibility.gd) remains reusable:

```gdscript
branch.bind(arena.run_state.insight, arena.run_state.mutations)
```

Configure `required_rank`, `required_identity` (`any`/`human`/`mutated`) and
optional `hide_after_discovery`. It reacts to model signals and reconnects on
re-entry. Call `refresh()` after editing its requirements at runtime.
**Visibility never disables physics or rewards**; future gameplay must validate
access separately. The current content uses cosmetic branches only.

Travel preserves the live ledger and site positions. Restart/fixture Reset
clear both. RunState snapshot version 4 already includes claim IDs and Insight;
versions 1-3 remain supported with no Insight. Positions and a paused offer are
live arena state, not a disk-save format. No full save system is added.

**Debug:** in World, set Insight stage 0-3, then use **Visit memory cache** or
**Visit echo shrine**. These move to an existing unlocked site and run the real
proximity/offer pipeline; they cannot bypass a boss, trial or previous claim.
Inspect includes site positions, claim ledger and pending offer. Reset clears
all three. The earlier visibility probes remain noninteractive developer
samples. New retro reveal/open/claim cues use the existing bounded audio pool.

## Optional boss: the Thirsting Saint

**Playing.** With Dune Sight rank 3, a **Mirrored Oasis** appears on the desert
surface (never in the cistern): a still pool with a kneeling reflection. Walk
within 3 m and press **Interact** (E / A). The run pauses and offers **Summon the Thirsting
Saint** or **Leave the water still**. Leaving changes nothing; you can come back.
Nothing ever forces this fight, and refusing it has no penalty.

After **Summon**, the same marked arrival warning as the normal boss appears
(3.5 s banner, ground marker, edge arrow), then the Saint rises at least 9 m away.
It has two attacks, and each one shows a harmless cyan **reflection** first,
followed by the real telegraph:

| Attack | Early tell (harmless) | Real telegraph | Hurt |
|---|---|---|---|
| Mirror Lunge | A reflection kneels at the lane's end (0.6 s) | Orange lane (0.9 s) | The body sprinting along the committed lane |
| Weeping Pools | Reflections rise on you and beside you (0.7 s) | Blue circles fill (1.2 s) | The circles, briefly. Stepping back (away from the Saint) always escapes |

The reflections can't hurt you and can't be hit. Hits use the normal infection
rules: the 2 s immunity, Sand Step protection and cures-first order. The Saint
attacks only after it has been on screen for a moment. If you run far away, it
sinks and rises near you again after a new marked warning. Portals stay sealed
during the fight, as with any boss.

**Reward**: one genuine kill leaves a **reward chest** holding **one bonus
level** (the normal three-card upgrade choice) and **one Cure**, paid when you
open it. The victory milestone/achievement is recorded at the kill itself.
Carried cure capacity stays 1.
Its kill gives no XP of its own and counts neither as "the" boss nor toward
Survival. The scheduled Dune Abomination is still required. The encounter
happens **at most once per run**. A summon that cannot spawn (broken data)
aborts after 10 s of active play, and a Saint lost without a kill gives nothing.

**Exclusivity.** The fight belongs to the same `BossDirector` as scheduled
bosses, so the two never overlap. Summon is refused while a boss warning or
fight is active, while a scheduled boss is due, while an unfinished cistern
trial runs, and when a Survival win is due. The card shows the reason, and
Leave always works. A scheduled boss that becomes due during the optional
fight waits and starts right after it. Slots, stages and Survival timing aren't
consumed or reset.

**Editing data.**
- [`data/insight/thirsting_saint.tres`](data/insight/thirsting_saint.tres): the
  site. It uses `reward_kind = "summon"`, `visual_kind = "mirror"`, rank 3,
  surface only and a global claim. A summon must be `global_claim`.
- [`data/bosses/thirsting_saint.tres`](data/bosses/thirsting_saint.tres): the
  `BossDefinition` (name, movement, warnings, music, `optional_health_scale_cap`)
  and its two `BossAttackPattern`s. `reflection_seconds`/`reflection_sound` set
  the early tell. `VOLLEY` (`kind = 2`) places `pulse_count` discs (at most 4)
  of `pulse_hazard`, at `pulse_ring_radius` from the player's position.
- [`data/enemies/thirsting_saint.tres`](data/enemies/thirsting_saint.tres): the
  body (`is_boss = true`, health 150, radius 0.9). Keep `xp_reward 0` and
  `cure_drop_chance 0`, because the reward comes from the ledger commit.
- [`data/hazards/saint_pool.tres`](data/hazards/saint_pool.tres): the pool disc.
- The boss behaviour is in
  [`scripts/enemies/thirsting_saint.gd`](scripts/enemies/thirsting_saint.gd). It
  extends the Dune Abomination's tested state machine and adds a small
  REFLECTION -> STRIKE tell stage.

The Insight ledger records `insight.thirsting_saint` when you summon (this
hides the mirror) and `insight.thirsting_saint.victory` when the reward is paid.
Both are in RunState snapshots. One ledger slot is reserved at summon, so the
victory can always be recorded. Summon needs room for two entries.

**Debug (World tab).** Set Insight stage 3, then use:
- *Visit mirrored oasis*: opens the real Summon/Leave modal.
- *Summon Saint*: visits, then submits the real Summon.
- *Saint: next legal attack = …*: picks the next attack. The on-screen and
  range gates still apply.
- *Defeat current boss*: a real kill with the real reward.
- *Lose Saint without a kill*: removes the actor. Status becomes LOST, with no
  reward.
- *Reset encounter*: a fresh seeded fixture run. A ledger entry is never edited.

Inspect shows `optional_boss` (source ledger id, status, waiting regular boss,
reservation, counters) and `optional_rewards`.

**Audio.** The fight plays the original loop **"Mirage Litany"**
(`thirsting_saint`), rendered in code and appended last to
`SoundBank.MUSIC_CUES`, with `saint_*` cues for warning, reflection, both
telegraphs and attacks, pool burst, hit, death, emerge and burrow. These share
the existing boss voice groups and throttles. Music/SFX volumes, pause and
upgrade ducking, area music restoration after the fight and result-music
priority work as for the normal boss.

## Meta progression

**Playing.** Open **Progress** on the title screen or in the pause menu. The **Achievements** tab lists every achievement with its exact rule, `value / goal` progress and any achievement it still needs. The **Content** tab lists each character and starting world: available from the start, unlocked, or locked with its requirements. A short notice in the top-right corner announces a newly earned achievement; it never takes focus or pauses anything. Today every character and the Desert Dunes are available from the start, and nothing gives a permanent stat bonus.

**What counts.** A run counts when it reaches its result screen (victory or defeat). Restart, Back to Title and quitting mid-run never add run statistics. Kills of specific enemies (Carrion Vultures, Burrowing Scorpions) count the same way: genuine deaths, committed at the result screen. Three verified milestones count at once and stay counted even if you then leave the run: clearing the cistern trial, defeating the summoned Thirsting Saint (its real reward commit), and accepting the Forgotten Shelter's blessing (with the identity you had). Survival wins count only when the real rule is met (5:00 survived **and** the Dune Abomination slain); Endless has no victory. Runs started from the debug arena never count. Ordinary F5/F6 play in the editor does count.

**Owner and files.** The [`GameProgress`](scripts/progression/progression_service.gd) autoload owns the profile in `user://profiles/local/profile.json` (versioned JSON with a backup copy and recovery). Gameplay only reports facts. [`docs/META_PROGRESSION.md`](docs/META_PROGRESSION.md) documents the schema, recovery cases, commit rules, leases and limits.

| Shipped achievement | Rule |
|---|---|
| First Steps | Reach the result screen of any run, win or lose. Leaving through Restart or the title screen does not count. |
| Dune Survivor | Win a Survive 5 Min run: survive 5:00 and slay the Dune Abomination. |
| Abomination Slayer | Slay the Dune Abomination in any mode. The kill counts when that run reaches its result screen. |
| Into the Depths | Clear all waves of the cistern trial in the Sunken Cistern. |
| Mirror Breaker | Summon the Thirsting Saint at the Mirrored Oasis and defeat it. |
| Seasoned Survivors | Win Survive 5 Min runs with 2 different characters. |
| Full Roster | Win Survive 5 Min runs with 3 different characters (after Seasoned Survivors). |
| Sand Sweeper | Defeat 1000 zombies in total. Kills count when their run reaches its result screen. |
| Restless Dead | Reach the result screen of 10 runs, win or lose. |
| Long Night | Survive 10:00 in a single Endless run. The time counts when the run reaches its result screen. |
| Grounded | Defeat 25 Carrion Vultures in total. Kills count when their run reaches its result screen. |
| Dug Out | Defeat 25 Burrowing Scorpions in total. Kills count when their run reaches its result screen. |
| Someone Was Here | Accept the blessing of the Forgotten Shelter, a rare place on the desert surface. |
| Two Ways Home | Accept the Forgotten Shelter's blessing once as a Human and once after mutating, in separate runs (after Someone Was Here). |

### Add an achievement

Achievements are data. A new achievement on an **existing metric** needs no code.

1. **Pick a metric** from the supported list (`ProgressMetrics.KINDS` in [`scripts/progression/achievements/progress_metrics.gd`](scripts/progression/achievements/progress_metrics.gd)):

   | Metric | Kind | Changes when |
   |---|---|---|
   | `runs_completed` | counter | a run reaches its result screen |
   | `enemies_defeated` | counter | run end: that run's kills |
   | `scheduled_bosses_defeated` | counter | run end: scheduled boss kills |
   | `survival_victories` | counter | run end: a verified Survival win |
   | `survival_victory_characters` | set of character ids | run end: verified Survival win |
   | `completed_run_characters` | set of character ids | run end: any finished run |
   | `endless_best_seconds` | best | run end: longest Endless run in whole seconds |
   | `cistern_trials_cleared` | counter | immediately: verified trial clear |
   | `optional_boss_victories` | counter | immediately: verified optional boss reward |
   | `optional_bosses_defeated` | set of boss ids | immediately: same (`thirsting_saint`) |
   | `carrion_vultures_defeated` | counter | run end: genuine Carrion Vulture kills of that run |
   | `burrowing_scorpions_defeated` | counter | run end: genuine Burrowing Scorpion kills of that run |
   | `forgotten_shelter_completions` | counter | immediately: verified Forgotten Shelter reward |
   | `forgotten_shelter_identities` | set of identities | immediately: same (`human`, `mutated`) |

   A counter or best reaches `goal`. A set counts distinct entries, or, with a `subject`, counts 1 when that entry is present (then `goal` must be 1).
2. **Create the resource** `data/progression/achievements/reaper_survivor.tres` (FileSystem dock: duplicate an existing achievement and edit it in the Inspector, or write it as text):

   ```ini
   [gd_resource type="Resource" script_class="AchievementDefinition" format=3]

   [ext_resource type="Script" path="res://scripts/progression/achievements/achievement_definition.gd" id="1_achievement"]

   [resource]
   script = ExtResource("1_achievement")
   id = &"reaper_survivor"
   display_name = "Harvest Moon"
   description = "Win a Survive 5 Min run as the Desert Reaper."
   metric = &"survival_victory_characters"
   subject = &"desert_reaper"
   goal = 1
   prerequisites = Array[StringName]([&"survival_victory"])
   platform_api_name = "ACH_HARVEST_MOON"
   ```

   - `id`: a new stable lowercase id. It is the key in every player profile: never rename or reuse it once released. To retire an achievement, remove it from the catalog; profiles keep the old id untouched.
   - `description`: state the **exact** rule the player must meet.
   - `prerequisites`: optional achievement ids that must be earned first (no cycles).
   - `platform_api_name`: optional UPPER_SNAKE_CASE name for a future storefront schema (for example a Steam API name). It is metadata only: no network call is made, and a published name must never be renamed. Leave it empty for local-only achievements.
3. **Register it**: open [`data/progression/progression_catalog.tres`](data/progression/progression_catalog.tres) and append the file to the **Achievements** array (Inspector: add an element, drag the `.tres` in). In text form that is one `[ext_resource ...]` line plus one `ExtResource("...")` entry at the end of `achievements = Array[ExtResource("2_achievement")]([...])`. Array order is the display and evaluation order.
4. **Translate**: add the `display_name` and `description` as `msgid`/`msgstr` pairs (no `msgctxt`, msgstr = msgid) to [`localization/en.po`](localization/en.po), and translations with the same `msgid` to `de.po` and `pl.po`. Keep any `{placeholder}` unchanged. The catalog coverage check fails if a data text is missing from `en.po`, and the language check fails if `de.po`/`pl.po` miss an entry.
5. **Test** it in a suite (pure models, no files written):

   ```gdscript
   var catalog := load("res://data/progression/progression_catalog.tres") as ProgressionCatalog
   check(catalog.validate([&"gunslinger", &"scattergunner", &"desert_reaper"]).is_empty(), "catalog is valid")
   var profile := ProfileData.create(ProfileOwner.local_owner())
   ProgressMetrics.apply_run_result(profile, {"character_id": &"desert_reaper", "mode": &"survival",
   	"victory": true, "survival_requirement_met": true, "elapsed": 300.0, "kills": 90, "bosses_defeated": 1})
   var grants := ProgressionRules.evaluate(profile, catalog)
   check(grants.achievements.has(&"reaper_survivor"), "the new achievement is earned by its rule")
   ```

   Then run `tests/regression/progression_profiles.gd` (it validates the shipped catalog) and `tests/validation/presentation_validation.gd` (catalog coverage).
6. **Check the UI**: F5, open **Progress**: the new row shows `Progress: 0 / 1` and its rule. Earn it in an ordinary run (the debug arena never counts); the notice appears once and the row turns to **Earned**. An existing profile that already meets the rule earns it quietly on the next start.

**Automatic:** evaluation, idempotent grants across reloads, the Progress row, the notice, saving, debug-run exclusion and the optional platform mirror. **Needs code:** a brand-new metric (an entry in `ProgressMetrics.KINDS` plus how a fact changes it) or a brand-new fact. A kill counter for another enemy is the smallest case: one `KINDS` entry plus one `ENEMY_KILL_METRICS` entry (see [Achievements for new content](#achievements-for-new-content)). New counters and sets are additive: old profiles load unchanged, with no schema migration. A new verified milestone is reported by its owner: a `RunEncounter` calls `commit_milestone(&"<id>")` right after its own once-only reward reservation (as `CisternChallenge` does), the id is added to `ProgressMetrics.MILESTONES`, and `ProgressMetrics.apply_milestone` maps it to a metric. Never report a milestone from a debug command, a failed or aborted outcome, or a status change.

### Add a character or starting-world unlock rule

Unlock rules lock **selectable content** behind achievements. They are enforced at the selection and run-start boundaries: Character Select disables the card, refuses Play and replaces a remembered locked choice; the Arena's start gate replaces a locked character or starting world before the run begins. Only the explicit debug fixture can bypass a lock, and that run then counts for nothing.

**Lock a character** (the character must already exist; see [Add or edit a character](#add-or-edit-a-character)):

1. Create `data/progression/unlocks/character_dust_ranger.tres`:

   ```ini
   [gd_resource type="Resource" script_class="UnlockDefinition" format=3]

   [ext_resource type="Script" path="res://scripts/progression/unlocks/unlock_definition.gd" id="1_unlock"]

   [resource]
   script = ExtResource("1_unlock")
   id = &"character.dust_ranger"
   target_kind = 0
   target_id = &"dust_ranger"
   default_available = false
   required_achievements = Array[StringName]([&"survival_victory"])
   ```

   - `target_kind`: `0` = CHARACTER (`target_id` is the `CharacterDefinition.id`), `1` = STARTING_MAP (`target_id` is a `MapDefinition.id`).
   - `default_available = true` with no requirements means available from the start (the shipped rules in `data/progression/unlocks/` are like that). A locked rule needs at least one existing achievement; once all are earned, the unlock is recorded under `id` and never revoked.
   - `id`: stable, `character.<id>` or `starting_map.<id>` by convention; never reuse it.
2. **Register it**: append it to the **Unlocks** array of [`data/progression/progression_catalog.tres`](data/progression/progression_catalog.tres) (one rule per target).
3. **Translations**: none needed. The Content row uses the character's own `display_name` and the requirement names come from the achievements.
4. **Check the UI**: on a fresh profile the Character Select card is disabled and reads "Locked. Requires: Dune Survivor"; **Progress > Content** shows the same. After earning the requirement in an ordinary run, the card becomes selectable.

**Lock a starting world.** A starting world is a map a run can **begin** in. Today the only one is the Desert Dunes (`data/maps/desert_dunes.tres`, `id = &"desert_dunes"`), the Arena's home map. The Sunken Cistern map (`id = &"sunken_cistern"`) is an area reached by quicksand during a run, not a starting world; never add it to `starting_maps` or lock it (the validator refuses that), or the Cistern route could break. `MapDefinition.id` is also different from `AreaDefinition.id` (`surface`, `cistern`).

1. Give the new map a stable `id` in its `MapDefinition`, and append it to the **Starting Maps** array of the catalog.
2. Add an `UnlockDefinition` with `target_kind = 1` and `target_id` = that map id, then register it as above.
3. A run can start in it only through an arena whose `map` export is that `MapDefinition`. A starting-world selection screen does not exist yet; that is separate future work. The start gate already falls back to the first available starting world when a locked one is requested.

**Test example** (test-only future content, never listed by the real menus):

```gdscript
var catalog := ProgressionCatalog.new()
catalog.achievements = (load("res://data/progression/progression_catalog.tres") as ProgressionCatalog).achievements.duplicate()
var rule := UnlockDefinition.new()
rule.id = &"character.dust_ranger"
rule.target_kind = UnlockDefinition.TargetKind.CHARACTER
rule.target_id = &"dust_ranger"
rule.default_available = false
rule.required_achievements.append(&"survival_victory")
var rules: Array[UnlockDefinition] = [rule]
catalog.unlocks = rules
var profile := ProfileData.create(ProfileOwner.local_owner())
check(not UnlockPolicy.is_available(catalog, profile, UnlockDefinition.TargetKind.CHARACTER, &"dust_ranger"), "locked")
ProgressMetrics.apply_run_result(profile, {"character_id": &"gunslinger", "mode": &"survival", "victory": true,
	"survival_requirement_met": true, "elapsed": 300.0, "kills": 50, "bosses_defeated": 1})
ProgressionRules.evaluate(profile, catalog)
check(profile.has_unlock(&"character.dust_ranger"), "unlocked once by the real rule")
```

To exercise real scenes with a lock, hold a lease with a test catalog before creating any scene: `root.get_node("GameProgress").begin_debug_lease({"catalog": catalog})` (see `tests/regression/progression_wiring.gd`).

**Automatic:** the card lock, Play refusal, safe fallback, run-start gate, Progress row and requirement text. **Needs real content:** the character itself (definition, catalog append, art) or the starting world (map, area wiring, a way to choose it).

### Debug and tests

Test suites and the debug arena hold `GameProgress.begin_debug_lease()`: a temporary in-memory profile replaces the real one until `end_debug_lease()`, and nothing reaches `user://profiles/`. Notices are off under a lease unless it passes `{"notifications": true}`. See [`tests/README.md`](tests/README.md).

## Debug arena

**How to start it:**
- In the editor, open [`scenes/debug/debug_arena.tscn`](scenes/debug/debug_arena.tscn) and press **F6** (Run Current Scene).
- Or from the command line: `godot --path . -- --debug-arena`. This is honored only in debug builds and only once per process. The Title screen forwards to the fixture.

**What resets:**
- *Reset fixture* applies the Fixture fields and rebuilds a fresh arena.
- The default seeds are fixed (101, 202 …), so runs are repeatable. Set a seed to 0 to make it random. The combat crit/proc stream is derived from the upgrade seed.
- Every reset starts with both **Godmode switches** ("no new damage", "no fatal infection") **OFF** and **normal enemy spawning OFF**.

**Tabs:**

| Tab | Use it for |
|---|---|
| Fixture | Character, mode, area, seeds, start clock, slow motion (0.1–1.0×), *Clock +10 s / +60 s* |
| Combat | Godmode, normal spawning, spawn 1–12 enemies off-screen or at the next floor click (including the two specialists), specialists attack at the next legal moment, boss events (start, relocate, defeat), grant XP or the next level, apply a specific upgrade rank |
| World | Set cures, drop normal/boss/rescue cures, simulate or clear infection, set the countdown and episode counter, oasis and blessings, defeat the current cistern wave, discover/open/travel quicksand, force a failed area load, Insight sites and the optional Thirsting Saint (visit/summon/attack choice/defeat/lose/reset), the Forgotten Shelter (reveal now, visit) |
| Inspect | Read-only JSON snapshot of the live models (5 Hz) |

**Things to know:**
- Commands go through the real game systems. *Grant XP* is a direct debug grant (not a Mutation Shard) and opens the real upgrade modal, and all caps still apply. Spawned enemies that you kill drop real shards. Most commands need active play and are refused while a menu is open.
- Hovering the panel/top bar blocks firing and dashing. A focused panel control also blocks movement, so typing or keyboard navigation does not move the character. Click the game world to release GUI focus.
- Clock jumps advance **only the run clocks**, in 0.1 s steps. They are not a full physics simulation, and they stop at boss warnings, menus and results.
- Leaving the fixture restores the previous mode/character, time scale and audio levels. Audio, language and input settings are never saved while the fixture runs. Input and language changes made inside the fixture are reverted on exit, through the leases of `GameInput` and `GameLocale`. Inspect also shows the input device state and the locale.
- Fixture runs never count for meta progression: every fixture run is tainted (no statistics, achievements, unlocks or platform requests), and the fixture additionally holds a `GameProgress` lease, so the real profile is untouched. A locked character chosen in the fixture is allowed there (debug bypass) for the same reason.
- Mouse-only blocks (the panel and the top bar) do not block stick aim.
- Release builds never construct it: the code checks `OS.is_debug_build()` at runtime. The committed Windows preset also excludes `scenes/debug/*` and `scripts/debug/*` (see [Windows export](#windows-export)).

**Manual smoke test for new content:** F6 the fixture, pick the character, spawn the enemy or apply the upgrade rank, and watch the Inspect tab and the Output panel for errors.

## Audio

All sound is **synthesized in code**. There are no audio files.
- [`scripts/audio/sound_bank.gd`](scripts/audio/sound_bank.gd) holds every SFX recipe (the `SFX` dictionary) and the music compositions. [`retro_synth.gd`](scripts/audio/retro_synth.gd) renders them, and the `GameAudio` autoload plays them.
- Resources refer to sounds by ID: weapon `attack_sound`, enemy `spawn_sound` and `death_sound`, boss cues. To add an SFX, copy an `SFX` entry under a new ID and reference that ID. An unknown ID plays nothing and logs a warning once.
- Music comes from `MapDefinition.music_cue` (`desert_combat`, `cistern_depths`). A non-empty `AreaDefinition.music_cue` overrides it, and `BossDefinition.music_cue` plays during fights (`boss_battle`; the optional Thirsting Saint uses `thirsting_saint`).
- Valid music cues are listed in `SoundBank.MUSIC_CUES`. A brand-new track needs a composition, a branch in `render_music()`, and its exact sample-frame length in `get_music_loop_frames()`. Append its cue to the list to preserve the existing background-prefetch priority.
- Combat and Identity adds `vulture_*`, `scorpion_*` and `shelter_*` cues. Voices, hits and deaths share the existing enemy groups; warnings use a small `specialist_tell` group (weapon priority, so a crowd never drops a warning); attack events use `specialist_attack`; the Shelter uses its own one-voice groups. Each event plays one cue, never a per-frame loop.
- Route playback through `GameAudio`, rather than creating another music owner. SFX recipes define `volume_db`, voice groups and throttling; follow a similar existing entry to avoid overlapping enemy sounds. After editing recipes, stop and relaunch the game (F8, then F5/F6) to rebuild the cached audio; in-game Restart keeps the autoload alive. Title-screen Options changes the live Music/SFX bus volumes.

## Windows export

[`export_presets.cfg`](export_presets.cfg) contains one portable **Windows Desktop** preset. It has no local paths, no signing identity and no secrets, so set the output path in the Export dialog. It exports all resources (including the progression catalog, achievement and unlock resources under `data/progression/` and the Progress screen) and always includes `localization/*.po` and `localization/*.json`. It **excludes** `tests/*`, `docs/*`, `scenes/debug/*` and `scripts/debug/*`. Player profiles live in `user://` and are never part of an export. Because of these exclusions, the `--debug-arena` route cannot work in an export made from this preset; run the debug arena from the editor (F6). Matching export templates for the exact engine version (4.7.2 here) must be installed in the editor. Opening the Export dialog may add default option keys; that is expected. The coordinator exported the resource pack and tested all three characters from it (19 checks). The standalone Windows EXE export was blocked by missing 4.7.2 templates; that export remains unverified. The preset does not claim Steam Deck compatibility.

Command line (after installing templates): `godot --headless --path . --export-release "Windows Desktop" <output.exe>`.

## Git and team practice

- `.gitignore` excludes `.godot/` (the editor cache), `/android/`, `/tests/output/` and the local reports in `docs/`. Only `docs/ARCHITECTURE.md`, `docs/META_PROGRESSION.md`, `docs/COMBAT_AND_IDENTITY.md`, `docs/STEAM_INTEGRATION_PLAN.md` and `docs/ENGINE_UPGRADE_DECISION.md` are versioned. Never commit generated screenshots or profile fixtures (they stay in `tests/output/`).
- **Do commit:** `.tscn`, `.tres`, `.gd` **with their `.gd.uid` files**, `.gdshader.uid`, `*.import` metadata (e.g. `icon.svg.import`, `*.png.import`), `localization/*.po` and `export_presets.cfg`. **Don't commit** `.godot/` or exported builds.
- Move and rename files **inside the Godot FileSystem dock** so references and UIDs stay valid.
- After tuning a resource, start a fresh run or reset the debug fixture; existing actors and cached weapon stats may still contain their previous snapshots.
- Line endings are normalized to LF by `.gitattributes`.
- Keep commits small, with Conventional Commit messages and code comments in English. For example: `feat(enemies): add sand wraith`, `fix(upgrades): correct long_reach ranks`, `docs: update README`.
- **Tests:** headless and visual suites live in [`tests/`](tests/README.md); there is no CI yet. Import first (`godot --headless --path . --editor --import --quit`), then run, for example, `godot --headless --path . --audio-driver Dummy --script res://tests/regression/core_regression.gd`. Every entry point, its expected summary line and the strict-warning procedure are listed in [`tests/README.md`](tests/README.md). Then do the manual F6 smoke test above.
- Presentation smoke tests: run with `-- --pseudo-locale` to find untranslated or clipped text. Try the game at 640×480, with a controller (connect, disconnect mid-run, a second controller) and with keyboard/mouse.
- New player-facing text must be in `localization/en.po`. When English text changes, change the msgid in the code/resource **and** in every catalog; existing translations of the old text no longer match until updated.

## Current limitations

- The Gunslinger has sprite art; the Desert Reaper and the Scattergunner still use capsule placeholders with code-built weapons (Scythe, box). Portrait frames are empty and the UI is a prototype. Desert textures are already included. Aseprite Wizard is installed but no shipped content currently needs Aseprite source-file imports.
- Meta progression is local and offline: one profile (`local`), achievements, unlock rules and the Progress screen. There is no in-progress run save or resume, no profile selector or reset button, and no starting-world selection screen (the Desert Dunes is the only starting world). Run statistics need the result screen. See the limits in [`docs/META_PROGRESSION.md`](docs/META_PROGRESSION.md).
- **Steam:** there is no Steamworks integration, AppID or SDK. Local progression already works without it; `scripts/platform/` contains only a platform-neutral seam with an offline default, and achievement data carries optional API names for later. [`docs/STEAM_INTEGRATION_PLAN.md`](docs/STEAM_INTEGRATION_PLAN.md) is the researched plan for the adapter and lists its prerequisites.
- **Controllers:** behaviour was validated with simulated input events only. No physical Xbox, PlayStation, Nintendo, Steam Deck or generic controller, no Steam Input configuration and no hotplug on real hardware have been tested. This is not a Steam Deck Verified claim. Automatic prompt detection has the limits described in [Controllers and input](#controllers-and-input). There is no Steam SDK integration; Steam action-origin glyphs are not read.
- **Localization:** English, German and Polish ship; the two new translations await native proofreading. Other language rows are disabled TODO placeholders. The pseudo locale is a developer tool, not a language. Number formats are not localized. Font coverage for non-Latin scripts depends on the OS fallback or a replacement font.
- **Export:** the coordinator exported the resource pack and passed a 19-check packaged smoke test. The final standalone Windows EXE is deliberately deferred until the user feedback, fixes and remaining assets are integrated; matching Godot 4.7.2 export templates will be required.
- The game has two areas, one scheduled boss and one optional Insight boss (the Thirsting Saint). Cistern trial recipes and the debug area choices are still defined in code; debug character choices come from the character catalog.
- Insight tracks, memory caches, the Echo Shrine and the optional Thirsting Saint are implemented. The Forgotten Shelter is the first identity-specific encounter; its reward is identical for both identities by design. The Saint's, the specialists' and the Shelter's visuals are code-built placeholders.
- The Carrion Vulture and Burrowing Scorpion are surface-only; the Sunken Cistern pool and the cistern trial waves are unchanged. The Forgotten Shelter is placed once per run near the player and stays put. In the endless desert you may leave it far behind (there is no edge arrow for it). An oasis or Insight site that appears *later* may be placed near it. When two interaction prompts overlap, a reward chest is opened first, then the Insight site is examined, then the Shelter; one press acts on exactly one of them.
- Reward chests reuse the Memory Cache placeholder model (amber tint) and the existing world prompt; there is no final chest artwork yet. A cistern chest left unopened stays below when you return (the return portal and a toast warn first). The Timed Survival finale chest is collected in the SECURED reward phase (see [Timed Survival events and finale](#timed-survival-events-and-finale)).
- Mutation Shards use a small procedural pixel texture per value tier (four shapes), not final hand-painted art. Their 1.75 m pickup radius and the merge/cap tuning are an initial, conservative choice ahead of the next balance pass; there is no pickup-radius upgrade.
- Timed Survival events reuse existing enemies, sounds and code-built placeholder markers (the obelisk is a dark prism inside a purple ring); there is no final event art. The desert's random cacti may still appear inside an obelisk circle after the ground tiles recycle; the circle stays usable. The finish/skip hold reuses the dash binding because no new input action was added.

### Planned languages and proofreading

The display order and English planning names live in `localization/languages.json`. Availability comes from actual registered catalogs, never from that metadata. Registering a complete PO for a planned locale enables its existing row automatically. The Windows export preset includes both PO catalogs and this JSON registry.

Current TODO entries cover French, Spanish (Spain and Latin America), Italian, Portuguese (Brazil and Portugal), Russian, Ukrainian, Czech, Dutch, Turkish, Chinese (Simplified and Traditional), Japanese, Korean and Arabic. These entries cannot be selected or saved until real translations exist. Complex scripts require font, shaping and layout review before activation.

To proofread, edit only `msgstr` in `localization/de.po` or `localization/pl.po`. Keep `msgid`, `msgctxt`, named placeholders and stable internal IDs unchanged. Project and controller-brand names intentionally retain their original names. Changes apply through Godot's normal resource reload; reopen or change the language to refresh the display. English developer documentation and debug text remain intentionally untranslated.

### Discovery and cistern readability

Fading Tracks and Memory Caches are surface-only. The Echo Shrine keeps its existing area permissions. Nearby usable discovery sites show the live interaction glyph, including drawn controller symbols; blocked sites show the reason instead. Reveal notices direct players to the site without spelling out controller button names. Cosmetic cistern water draws before transparent player billboards, while retaining ordinary depth testing against walls.

The shipped live cap is **240 enemies in both areas** (`DirectorRules.SHIPPED_MAX_LIVE_ENEMIES`), including bosses and rescue carriers: the Overworld SpawnDirector default and the Cistern's top pressure tier. The 300 Overworld candidate failed native rendered profiling, so the user-authorized 240 fallback ships; 300 remains only as an explicit research value (`CANDIDATE_MAX_LIVE_ENEMIES`). A 500-actor technical guard exists only for isolated research harnesses; no gameplay mode, default or data file reaches 300 or 500 (data is clamped to 240). Spawn income and enemy health scale independently. Future surface horde events require a separately authored event budget.

The Progress screen lists earned achievements first, with a gold completion card, a checkmark and a full progress bar. Unfinished achievements retain their counters and show a partial bar. Live refresh preserves the focused achievement when ordering changes.

### Pixel ground shadows

Player characters, enemies and bosses use the shared two-band, nearest-filtered ground-shadow texture from `scripts/presentation/pixel_shadows.gd`. The surface Sun retains lighting but does not cast soft realtime shadows; cactus artwork keeps its baked pixel shadow. Oasis decoration and the Forgotten Shelter use matching ground shadows. Vulture shadows retain their altitude-dependent size/opacity; buried scorpions and hidden bosses hide their body shadows. These are cosmetic ground-contact shadows, not physically projected silhouettes, and they add no collision or infection sources. Ground shadows draw above cosmetic water and below actor sprites with normal depth testing.

### Gunslinger balance pass

The starting pistol fires every **0.45 s** (previously 0.20 s), with **18 m** straight-flight range (previously 64 m). Bullet speed stays 32 m/s; lifetime is 0.5625 s. Quickdraw 5 gives 0.27 s, with a 0.25 s floor for combined rate effects. Long Barrel was later replaced by Hot Barrel (see "Character balance pass"); ordinary shots keep 32 m/s and 18 m. Ricochet keeps its existing bounded hop/lifetime rules; 27 m remains the data straight-flight cap, not a new total chain-distance cap.

Split Shot changes coverage, not the primary volley damage budget: 1 damage is shared as 3 x 1/3, 5 x 1/5 or 7 x 1/7. Heavy Rounds and Mastery increase the budget before division; critical hits, Execution and existing chain rules operate on each fractional hit afterwards. A split bullet is never rounded up to 1 damage. Lower damage per target is intentional; a split fan can require multiple hits to defeat a basic zombie. Scythe tuning is unchanged. The later Shotgun volley-sharing policy is documented below. These values are the first feedback-driven tuning pass and need player feedback before further adjustments.

### Character balance pass

Stable upgrade IDs are kept (no save/test migration); only names, data and descriptions changed.

- **Hot Barrel** (`long_barrel`, Gunslinger, 3 ranks): every 12/10/8 valid trigger pulls fire ONE hot salvo with twice the total damage (Split Shot still shares it across its projectiles) and twice the bullet speed (32 -> 64 m/s, bounded to 2x the ordinary cap and the 64 m/s hard limit) over the same 18 m range. Only real, enabled, unpaused attacks count; projectiles, ricochets and Double Blast never do. The HUD shows the counter and READY; hot shots have a fire trail and a deeper report. Ordinary shots no longer gain speed or range.
- **Pierce then Ricochet**: unchanged order (every pierce first). A bullet that really redirected gets a gold ring and a gold trail (a hot shot keeps its fire trail; a crit keeps its orange core).
- **Heavy Impact** (`stopping_power`, Scattergunner, 3 ranks): knockback 4/6.5/9 as before; a pellet-shoved survivor hurts the FIRST enemy body it slams into for 50/75/100% of a reference pellet (the salvo budget after damage upgrades / 5 base pellets: 1.0 normally, 1.6 with Extra Pellets 3). Per trigger (including Double Blast): at most 3 impacts, once per source, once per target. No recursion, knockback or procs from impact damage.
- **Soul Harvest** (`heavy_slash`, Desert Reaper, 3 ranks): every 8/6/4 scythe kills (direct or the scythe's own bleed) give +25% walking speed for 1.5 active seconds (refresh, not stack; total walk multiplier capped at 1.5 with blessings; dash unaffected). Heavy Slash's knockback bonus is gone; the scythe keeps knockback 6.
- **Sand Step**: the Desert Reaper owns it from the start (3.2 s, 4.5 m, no skill slot). The card improves it to 3.0/2.4/1.8 s and 4.5/5.0/5.5 m and takes a slot when chosen.
- **Bleeding Edge**: a bleeding kill splits its remaining scythe bleed among the 1/2/3 nearest enemies within 3 m (conserved, same tick times; inherited bleed never spreads or counts as a scythe kill). Processing is bounded: 32 pending requests, 2 sources and 6 transfers per physics step.


### Cistern Challenge and escalating swarms

Only Fast Zombies (Runners) and Scarabs inhabit the Cistern. The trial has
three waves: 20 Scarabs + 12 Runners; 20 Scarabs + 6 Runners; 22 Scarabs +
2 Runners + 1 elite Runner. Total: 62 Scarabs / 21 Runners / 83 enemies.
Ordinary pre-clear Cistern scheduling is suspended by the trial; the map's
fallback spawn pool and even its rescue carrier use Runners only. Surface
spawns retain their existing variety with the shipped 240 live cap.

Scarab base stats: 3 HP, 4.8 m/s, 20% knockback resistance, 3 XP, 0.4% cure
roll under normal economy gates. It weaves laterally while pursuing, is
always vulnerable and infectious on contact, and uses the common pixel shadow.

After clearing the trial, remaining underground refills the Runner/Scarab
population every 7 active seconds TO 30, 60, 120 and 240 (exactly four tiers),
then back to 240 every 7 seconds. Each refill queues only the gap to its tier,
so lost actors are replaced and a full room queues nothing; live plus pending
actors (including a Runner rescue carrier) never exceed the reached tier.
Types alternate and at most eight actors spawn per frame. Existing boss events
suspend pressure. Pause, upgrade modals and travel freeze it; returning to the
surface restores the normal 240 cap/schedule. After returning to the surface,
the quicksand disappears for the rest of the run, preventing a second visit;
travel clears pending spawns. No extra completion rewards.

Trial completion leaves one reward chest beside you holding a bonus level, a
Cure and a second carried-Cure slot for this run, all paid when you open it
(the slot first, so a full 1/1 pouch still stores the Cure). The clear
milestone/achievement, the unlocked Return and the post-clear pressure start
immediately; the chest stays available while the pressure runs. The slot
survives travel/snapshots and resets for a new run/Restart; it does not refill
the pouch or modify base rules.

### Mutation Shards

Enemy-kill XP is collected, not instant. `scripts/shards/` holds the
run-owned ledger (`MutationShardModel`), the controller
(`MutationShardController`, composed right after the cures) and the original
procedural pixel art (`MutationShardArt`).

- **Drop:** a genuine kill (the enemy's `defeated` signal, accepted by the
  Arena's kill pipeline) drops its actual, director-scaled XP
  (`Enemy.get_xp_reward()`: elites and time scaling included) as one shard at
  the death position, on the floor of the current area. Zero-XP kills (the
  optional boss) drop nothing. Distance cleanup, cap replacement, crowd
  thinning, travel clean-up, secured retirement and replayed callbacks never
  drop or pay anything. Kill counters, Cure drops, boss bookkeeping, chests
  and achievements stay on the kill.
- **Pickup:** automatic within **1.75 m** (horizontal) of your feet: the shard
  brightens and flies into you in 0.28 s, then its XP is added. No button,
  click or new binding; no magnet upgrade. One soft pickup tick per frame at
  most, throttled again by its sound group.
- **Look:** four nearest-filtered pixel silhouettes by value, so value reads
  from shape and size: sliver (1-3 XP), shard (4-14), cluster (15-59), mass
  (60+, e.g. bosses or merged crowds). Infected violet tissue/crystal, never
  Cure green. Drawn as one MultiMesh per tier plus one shadow MultiMesh: no
  node, light, physics body or tween per shard.
- **Merging and bounds:** a drop within 1.2 m of a shard adds its XP to it. At
  most 160 shards exist per area; further drops are added exactly to the
  nearest shard (or the area's oldest). XP is never lost, never expires and
  is never granted for dropping.
- **Large values:** a big shard is paid through `RunState.add_xp` in chunks of
  at most 10,000 XP, at most 16 chunks per frame; every queued level opens
  the normal upgrade choice.
- **Freeze:** pause, every choice, travel and results freeze attraction and
  collection; no XP arrives behind a modal. After a result nothing is
  collected (a lost run leaves its shards on the ground).
- **Areas:** shards belong to the area they fell in and are hidden and
  uncollectable elsewhere. Entering the Cistern keeps surface shards where
  they are. When a successful return leaves the Cistern for good (cleared
  trial, home portal retired), its remaining shards are carried next to you
  during the fade and swept into you once play resumes. A failed or rejected
  travel changes nothing.
- **Timed finale:** see [Timed Survival events and finale](#timed-survival-events-and-finale).

### Reward chests

`scripts/rewards/` holds a run-owned chest ledger (`RewardChestModel`) and its
controller (`RewardChestController`, composed last under `Controllers`).

| Producer | Recorded at the defeat/clear | Paid when the chest opens |
|---|---|---|
| Scheduled boss (Dune Abomination) | kill, kill XP (dropped as its Mutation Shard), boss counter, schedule, achievement | its guaranteed Cure (formerly dropped on the ground) |
| Optional Thirsting Saint | kill, ledger completion, milestone/achievement | one bonus level + one Cure |
| Cistern trial | clear, milestone/achievement, Return unlock, pressure | second Cure slot (run only), one bonus level, one Cure |
| Timed Survival finale (Dune Abomination) | kill, kill XP (its shard, swept into you), boss counter, achievement, the secured victory (committed once) | its guaranteed Cure, in the SECURED reward phase |
| Timed Survival Cursed Obelisk guardians | each genuine guardian kill (ordinary kill + its shard) | one bonus level + one Cure |

Chest bonus levels are paid directly by the chest (`RunState.grant_bonus_level`);
they are not enemy XP and never become shards.

- **Opening:** press Interact within 2.6 m; the world prompt shows the live
  glyph of your binding and family. One press opens one chest (the nearest;
  ties go to the oldest) and never also triggers an Insight site or the
  Forgotten Shelter. Opening is impossible while paused, in a menu, during
  travel or after the result; it works in normal play and in the Timed
  Survival SECURED reward phase.
- **Cures** follow the normal pickup rule: infected heals, room stores,
  healthy with a full pouch leaves the Cure as a normal ground pickup (the
  toast says "full"). Bonus levels open the normal upgrade choice, including
  Dune Mastery once five skills are maxed.
- **Placement** is bounded (one chest and at most 12 candidate spots per
  frame) and every placed chest is safe: inside the room, on the floor, clear
  of cacti/walls, not on you and never within reach of the portal ring. It
  first keeps its distance from other event spaces; if that fails it looks
  right around you without that cosmetic spacing. If no safe spot exists
  (e.g. you stand in a tight spot or in the portal), the reward stays
  reserved, is counted in the HUD and is placed after you move (retries wait
  1 s of play). Several pending chests take turns. Chests have no collision,
  belong to their area and travel with the run; Restart clears them.
- **Overflow:** at most 12 unopened chests exist per area. Further rewards
  are added exactly to the oldest unopened chest of that area (levels, Cures
  per source and the slot); nothing is clamped or dropped. One interaction
  pays at most one bonus level, one Cure and the slot; every shipped reward
  (boss Cure, Saint level + Cure, Cistern slot + level + Cure) is one
  interaction. A chest that still holds more says so and is opened again.
- **Once only:** a completion reserves its reward under a unique key; each
  payout is taken out of the chest before any effect, so duplicate kills,
  input spam, deferred calls, travel, menus or the result never pay twice or
  lose what is still owed.

Extra Pellets shares a growing Shotgun volley budget: ranks 0/1/2/3 have
5/7/9/11 pellets and 5/6/7/8 total base damage respectively. Per-pellet damage
is 1, 6/7, 7/9 and 8/11 before Mastery/mutations. Fractional hits are retained;
individual upgraded pellets may require multiple hits against a 1-HP zombie.
Double Blast keeps the snapshotted per-pellet damage with fewer pellets.
Every Shotgun volley, including Double Blast, gets a settings-aware 90 ms
controller pulse; pellets and pump sounds do not add pulses.

Quicksand discovery uses active surface time: no chance before 90 seconds,
then one roll every 30 seconds at 10%, 15%, 20%, ... capped at 40% per roll.
There is no forced/pity spawn. Discovery RNG is separate from placement RNG.
A successful roll retries unsafe placement without another probability roll.
A retired entrance cannot be recreated, even by the deterministic debug hook;
a fresh run gets a fresh discovery model. Failed travel does not retire it.

### Timed Survival events and finale

*Survive 5 Min* has its own authored timeline (`scripts/timed/`, data in
`data/run/standard_timed_events.tres`) and a real finale. All times are active
play seconds; pause, menus and choices freeze every event. Endless is
unchanged and has none of this. Timed still has no Cistern, oasis, Insight
sites/Dune Sight, Saint summon or Forgotten Shelter.

| Time | Event | Rules |
|---|---|---|
| 0-90 s | warm-up | ordinary arrivals at the Timed 2x pacing clock |
| 90 s | **Runner ring** | 2 s warning (shriek, a ground ring around you, banner) while ordinary arrivals pause; then 18 weak Runners (1 HP, base XP) emerge on a closed 11 m ring in three batches of six within about 0.3 s and close in. Every character breaks out by killing one or two Runners with a normal hit and walking through; no dash is needed. Slots inside obstacles, on other enemies or beyond the live cap are skipped, never moved closer. |
| 150 s | **Cursed Obelisk** (optional) | A marked circle about 12 m away (edge arrow "OBELISK"). Stand inside for 12 continuous seconds (leaving resets the charge) to summon three guardian elites (two Tanks, one Infected Jackal). Defeating all three for real leaves ONE reward chest: one bonus level + one Cure (Dune Mastery for a maxed build). Standing alone pays nothing; ordinary kills never count; a guardian that vanishes without a kill is replaced at most three times. Ignoring it changes nothing else; an uncharged obelisk sinks when the finale starts. |
| 225 s | **Carrion Vulture wave** | 2.5 s warning, then four subwaves of two Vultures every 6 s, never more than six Vultures alive (ordinary ones included). Ordinary income is halved for 30 s. Each bird keeps its normal marked dive, and the run's shared attack budget still allows only one Vulture dive at a time. |
| 300 s | **Finale** | The Dune Abomination's normal arrival warning starts exactly at 5:00. The timer alone never wins: the clock keeps running (OVERTIME) until the boss is genuinely killed. A boss that disappears without a kill returns after a 5 s warning. |

**Secured victory.** The finale kill secures the win at once (a new run-flow
state, SECURED): every enemy freezes and then crumbles away (no kills, XP or
drops), nothing can hurt you any more, the infection clock stops and no
enemy spawns. You can still walk. Every Mutation Shard still on the ground
(the boss's own included) is swept into you within about 1.4 s. The boss's
guaranteed Cure lies in a reward chest nearby. Open it with Interact; its
Cure, the swept shard XP and any queued level-up or identity choice resolve
first, then the victory result appears once. To finish without the chest (or
while it is still being placed) hold the Sand Step/dash button for one
second; the panel shows its live glyph (Space, LT, L2 or your remapped key).
The hold skips only the shard animation: their XP and its upgrade choices
still come, and the run then ends by itself. Interact never finishes the run. The pause menu still
works; the win is recorded once at the end of the finale frame, so Restart
from the reward phase keeps it.


### Immediate local achievements

Genuine enemy and specialist kills, scheduled boss kills and whole active
Endless seconds update Progress during the run. Eligible threshold crossings
award and notify immediately, with one deferred profile save for a same-frame
burst. Ordinary statistics checkpoint every two real seconds; abandoning the
run, results and clean exit flush pending accepted progress. Save failures keep
progress in memory for retry. A crash before a statistics checkpoint can lose
those last unawarded statistics; earned grants request the next-frame save.

Death, Title and Restart retain earned achievements and accepted runtime facts.
Run-completion and verified Survival-victory achievements still require their
actual result conditions. Duplicate enemy identities, stale runs and late
callbacks cannot replay XP, counters, notices or rewards. Debug fixtures/bypasses
are excluded; facts earned before later debug taint remain earned. Existing
profiles need no schema migration. Stable locally saved achievement IDs remain
the boundary for later Steam synchronization; no Steam SDK is introduced here.

Scarabs now move at 4.8 m/s (Runner: 3.5), with a stronger alternating weave
at 5 radians/s and per-spawn seeded phase. After the Cistern trial, hidden
pressure refills every 7 active seconds to 30/60/120/240 and then 240, with at
most eight arrivals per frame; live plus queued actors never exceed the reached
tier. Overworld live cap is the shipped 240 (300 failed native profiling), with
its income curve and per-tick spawn rate unchanged.
The completion banner briefly confirms the unlocked return, then disappears.
It never exposes the next swarm timer or population limit.
