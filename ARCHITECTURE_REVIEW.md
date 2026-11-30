# Undead Dunes — Architecture & Extensibility Review

Scope: how new **abilities/weapons, characters, enemies and maps** can be added to the
Godot 4.7 project, which risks existed, what was changed in this pass, and what is still
future work. The goal was small, readable improvements for a university project, not a
framework.

---

## 1. Current architecture (after this pass)

```mermaid
flowchart TD
  Title["Title screen"] --> Selection["Character selection"]
  Selection --> Arena["Arena: current run"]
  Arena --> Upgrade["Paused upgrade choice"]
  Upgrade --> Arena
  Arena --> Result["Victory or defeat"]
  Result --> Arena
  Result --> Title
```

RunSession persists mode and character choices. GameAudio owns the shared music
player, SFX pool and audio caches. The Arena owns elapsed time, enemies, projectiles,
upgrade milestones and results; each Player owns its weapon ranks and cooldowns.

## 2. Strengths worth keeping

- **Clear ownership.** Arena owns run statistics, Player owns ranks/cooldowns, RunSession
  stores only two choices. Restart = scene reload, which resets everything by construction.
- **Requests via signals.** Player emits `shot_requested` / `melee_requested`; the arena
  creates bullets/effects in world space. Weapons never parent projectiles to the player.
- **Duck-typed damage.** Bullets call `take_hit()` / `can_take_damage()` on whatever they
  hit, so destructible props or new enemy scripts work without touching `bullet.gd`.
- **Pause model.** Gameplay is pausable; modals use Process Mode *Always*; deferred calls
  move pause/scene changes out of physics callbacks. Guards (`run_finished`,
  `upgrade_pending`, `is_dead`, `selection_submitted`) prevent double outcomes.
- **Viewport-relative spawning** with bounded difficulty and an enemy cap.
- **Teaching-quality comments** throughout; the new code follows the same style.

## 3. Risks found and their status

| # | Risk (before this pass) | Status |
|---|---|---|
| R1 | `player.gd` branched on `character_id == SCATTERGUNNER/REAPER` for mesh size, spread, interval multiplier/floor and projectile caps. Every new character meant editing several branches. | **Fixed.** All values moved to `WeaponDefinition`. Player has no character-specific branch left. |
| R2 | Character select used three hand-placed card nodes and `get_child(index)`, plus a hardcoded `DISPLAY_ORDER`/`CARD_TITLES` pair (newest snapshot). A 4th character needed scene + script edits in sync. | **Fixed.** Cards are instantiated per catalog entry; `menu_order` and `card_title` are definition fields. The user's `portraits` Inspector override is kept. |
| R3 | `clampi(RunSession.selected_character, 0, 2)` hardcoded the character count. | **Fixed.** Uses `CharacterCatalog.count()`. |
| R4 | Enemy variants were a `Kind` enum + `match` inside `enemy.gd`. | **Fixed.** `EnemyDefinition` resources; `enemy.gd` reads data and falls back to Walker. Jean-Luc's three comments are preserved verbatim. |
| R5 | The 60/120 s enemy mixture was an `if` chain in `arena.gd`. | **Fixed.** `MapDefinition.spawn_stages` (`EnemySpawnStage`: start time, enemies, weights). The shipped data reproduces the old probabilities exactly (validated roll-by-roll in `validation/validate_gameplay.gd`). |
| R6 | `arena.gd` is the coordinator for spawning, upgrades, melee resolution and results. It is still readable (~350 lines) but every new run feature lands there. | **Open (watch).** When the next responsibility arrives (e.g. bosses, pickups), extract a `SpawnDirector` node first; it owns the timer, marker choice and map mixture. |
| R7 | Upgrades are three fixed slots (`Player.Upgrade` enum, three buttons in `upgrade_menu.tscn`). New upgrade *kinds* (pierce, lifesteal) need Player + menu edits. | **Open.** Names and per-rank values are data now; a new kind is still code. Path: an `UpgradeDefinition` resource list per weapon, and a menu that builds buttons from it (like the character cards now do). |
| R8 | Attack behaviour is a closed enum (`PROJECTILE`, `MELEE_ARC`). | **Partly addressed.** Numeric variants need no code. A genuinely new behaviour needs one enum value, one branch in `Player._perform_attack()` and one resolver in the arena (documented below). |
| R9 | Map content (ground tiles, light, spawn markers) lives inside `arena.tscn`; the title/HUD say "Survive 5 Minutes" while the duration is an Arena export. No map selection exists. | **Open.** `MapDefinition` holds the rules (mixture, music cue); visuals still require an inherited arena scene. See §4.4. |
| R10 | Collision layers are magic numbers (`1 \| 4` in `bullet.gd`, masks in scenes). | **Open (low).** Name the layers in *Project Settings → Layer Names → 3D Physics* (1 Environment, 2 Player, 3 Enemies) so the Inspector shows names. |
| R11 | Enemy *behaviour* (not just stats) is shared: all enemies chase in a straight line. | **Open.** A ranged/charging enemy = a script extending `enemy.gd` (override `_physics_process`) referenced by an alternative enemy scene; add a `scene: PackedScene` field to `EnemyDefinition` when the first one is made. |
| R12 | No automated checks in the repository. | **Partly addressed.** Disposable headless suites in `validation/` (static load, audio, gameplay). Not wired into CI. |
| R13 | Bullets fly on the plane Y = 0.9; an enemy shorter than ~1.0 would be unhittable. | **Documented** in `EnemyDefinition`. |
| R14 | `RunSession.selected_character` is a catalog index; inserting a new entry in the middle would shift the remembered choice. | **Documented**: append to `CharacterCatalog.DEFINITIONS`; reorder the *menu* with `menu_order` instead. |

## 4. How to extend (step by step)

### 4.1 Add a character
1. FileSystem dock → duplicate `data/characters/gunslinger.tres` → e.g. `data/characters/nomad.tres`.
2. In the Inspector set `id`, `display_name`, `card_title` (two lines, e.g. `Nomad\nBow (Medium)`),
   `menu_order`, `body_color`, `style_text`, optional `portrait`, and assign a `weapon`.
3. Append it in `scripts/character_catalog.gd`:
   ```gdscript
   const DEFINITIONS := [
       preload("res://data/characters/gunslinger.tres"),
       preload("res://data/characters/desert_reaper.tres"),
       preload("res://data/characters/scattergunner.tres"),
       preload("res://data/characters/nomad.tres"),   # new: index 3
   ]
   ```
The selection screen creates the card automatically (the grid wraps after three columns),
and Player, HUD and upgrade names follow from the data.

### 4.2 Add a weapon / ability
**Numeric variant (no code):** duplicate `data/weapons/pistol.tres`, then tune
`base_interval`, `damage`, `projectiles`, `spread_mode`/`spread_degrees`,
`projectile_lifetime` (range = 32 units/s × lifetime), `upgrade_names`, `model_size/color`,
`attack_sound`, optional `follow_up_sound` (+ `follow_up_delay_fraction`).
Example: a "Burst Rifle" = `projectiles 3`, `spread_mode FIXED_TOTAL`, `spread_degrees 8`,
`base_interval 0.45`, `attack_sound &"gun_shot"`.

**New attack behaviour (small code change)** — example "nova" that damages all enemies
within a radius:
1. `scripts/data/weapon_definition.gd`: `enum AttackStyle { PROJECTILE, MELEE_ARC, NOVA }`
   (+ any new exported fields, e.g. `nova_radius`).
2. `scripts/player.gd`: add a signal `nova_requested(origin, damage, radius)` and a
   `WeaponDefinition.AttackStyle.NOVA:` branch in `_perform_attack()` that emits it.
   The single `GameAudio.play_sfx(weapon.attack_sound)` line already covers the sound.
3. `scripts/arena.gd`: connect the signal in `_ready()` and resolve it like
   `_perform_melee()` (guard with `run_finished or upgrade_pending`).
4. Create `data/weapons/nova.tres` with `attack_style = 2`.

### 4.3 Add an enemy variant
1. Duplicate `data/enemies/walker.tres` → `data/enemies/brute.tres`; set speed, health,
   radius, height (keep > 1.0), color and the three sound IDs.
2. Open `data/maps/desert_dunes.tres`, expand a spawn stage (or add a new
   `EnemySpawnStage` with a later `start_time`), add the enemy to `enemies` and a matching
   entry to `weights`. Weights are relative (they need not sum to 1).
No script changes. Different *behaviour* is R11 above.

### 4.4 Add a map
Today (rules only): create `data/maps/<name>.tres` (`MapDefinition`) with its own spawn
stages and optional `music_cue`, then make an **inherited scene** of `scenes/arena.tscn`
(Scene → New Inherited Scene), replace the ground/light children for the new look, and
assign the new MapDefinition to the root's `map` property. Point a menu or
`change_scene_to_file()` at that scene.

Future work (not implemented): `RunSession.selected_map`, a map list like the character
catalog, a map-select screen, and moving `survival_duration` plus the ground scene into
`MapDefinition` so one arena scene can load any map.

### 4.5 Add a sound
Copy an entry in `scripts/audio/sound_bank.gd` `SFX`, give it a new `&"id"`, adjust its
layers and playback fields (group, max_voices, min_interval, priority), and reference the
ID from a definition resource or `GameAudio.play_sfx(&"id")`. It is rendered and cached at
startup automatically.

## 5. Deliberately not done
- No generic ability/component framework, event bus or ECS: three weapons and three enemies
  do not justify it, and the existing signal design is easy for students to follow.
- No rewrite of spawning, upgrades, results or UI flow; only the hardcoded branches were
  replaced by data.
- No Options/volume menu (the Options button remains unconnected, as before).
