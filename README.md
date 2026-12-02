# Undead Dunes

A **Bullet Heaven** (survivor-like) game made as a university team project in Godot 4. You fight waves of desert zombies on an endless sand plain. The world is top-down 3D: the player and enemies are `CharacterBody3D` nodes on the X/Z plane, viewed from a tilted camera.

- **Modes:** *Endless* with recurring boss events, and *Survive 5 Min*. In Survive 5 Min you win only when at least 300 s have passed **and** the Dune Abomination is dead. Its event is scheduled for 4:00; a live cistern wave can delay it until the intermission. If it is still alive at 5:00, the run goes into overtime.
- **Characters**, in menu order: Gunslinger (Pistol, Easy), Scattergunner (Shotgun, Medium), Desert Reaper (Sabre, Hard).
- **Infection instead of HP:** the first zombie hit starts a 30 s countdown. Each later infection in the same run starts 3 s shorter, down to 5 s. Another hit while infected removes 5 s. Every accepted hit gives 2 s of immunity. You can carry **1 Cure**. A carried Cure is used automatically by the hit that would infect you. Picking one up while infected heals you at once.
- **Progression:** kills give XP immediately. Each level up offers a choice of up to 3 upgrade cards.
- **Quicksand and Sunken Cistern:** after 90 s on the surface, a quicksand portal appears. Stand in its ring to sink into a closed cistern room. The Return is sealed until you clear a 3-wave trial. Clearing it once per run grants one bonus level (a real upgrade choice) and a guaranteed Cure.
- **Also in the game:** rescue carriers (a marked Tank that always drops a Cure if you are infected with none in hand), rare oases with a gift choice, elites, and the Bloated Zombie's infectious death puddles.

## Contents

[Setup](#setup) · [Controls](#controls) · [Project layout](#project-layout) · [Add or edit a character](#add-or-edit-a-character) · [Weapons and abilities](#weapons-and-abilities) · [Upgrades](#upgrades) · [Enemies](#enemies) · [Debug arena](#debug-arena) · [Audio](#audio) · [Git and team practice](#git-and-team-practice) · [Current limitations](#current-limitations)

## Setup

1. `git clone https://github.com/foxssin/coil-project-team-10.git`
2. Install **Godot 4.7.x, the standard build (GDScript, not .NET)**. The project was tested locally with 4.7.2.
3. In the Project Manager, choose **Import** and pick `project.godot`. The first import takes a while. Wait until the progress bar at the bottom finishes before running anything.
4. Press **F5** to run the main scene, [`scenes/title_screen.tscn`](scenes/title_screen.tscn).

Notes:
- **Rendering:** the project uses the default Forward+ renderer (Direct3D 12 on Windows) and Jolt Physics, which is built into Godot. No extra install is needed. If your GPU has trouble, try starting with `--rendering-method gl_compatibility` on the command line. That has worked locally as a fallback and doesn't change the project. Don't commit a renderer change to `project.godot` without agreeing on it with the team.
- **Aseprite Wizard** (`addons/AsepriteWizard`, v9.8.0) is bundled and enabled. It is an optional pipeline for editing assets. You only need the Aseprite executable (set its path in the plugin settings) when you import or export `.aseprite` files. Running the game doesn't need it.

Terminal examples below assume the Godot executable is available as `godot` on your PATH. Otherwise use its full path; in PowerShell, put `&` before a quoted executable path. Run commands from the repository root.

## Controls

| Action | Input |
|---|---|
| Move | WASD or arrow keys |
| Aim | Mouse (crosshair cursor) |
| Attack | **Hold** left mouse button. Attacks repeat at the weapon's interval toward the cursor |
| Sand Step dash | Space. Only works after the Desert Reaper has taken the *Sand Step* upgrade |
| Pause (Continue / Restart / Title) | Esc during play. Esc also closes the title-screen Options. Use the buttons to resolve upgrade, oasis, mutation and discovery choices |
| Examine Insight discovery | E within 3 m of a revealed cache or shrine |
| Menus | Mouse, or arrow keys + Enter |

Input actions (`move_*`, `shoot`, `dash`) are defined in [`project.godot`](project.godot) under *Project Settings → Input Map*.

## Project layout

| Path | Contents |
|---|---|
| [`project.godot`](project.godot) | Engine settings, input map, autoloads `RunSession` and `GameAudio` |
| `scenes/` | Title, character select, [`arena.tscn`](scenes/arena.tscn) (one run), `areas/` visuals, `enemies/` variant scenes, `debug/` |
| `scripts/` | All GDScript. `data/` holds the Resource classes (`*Definition`, `*Rules`). Logic lives in `upgrades/`, `director/`, `boss/`, `areas/`, `challenges/`, `audio/`, `debug/` and others |
| `data/` | Tuning resources (`.tres`): `characters/`, `weapons/`, `upgrades/`, `enemies/`, `bosses/`, `hazards/`, `maps/`, `areas/`, `blessings/`, `run/` |
| `assets/` | Tiles, shaders, UI crosshair |
| `addons/AsepriteWizard/` | Third-party editor plugin (keep its LICENSE) |

**Ownership and persistence rules**
- Everything in `data/` is **shared and read-only at runtime**. Godot caches each `.tres` once, so never modify a loaded definition from code. Changing values in the Inspector is fine.
- Per-run state lives in objects that the [`Arena`](scripts/arena.gd) creates fresh for each run: weapon ranks in `UpgradeState`, level, XP, cures and infection in `RunState`, plus several other models. Restart or going back to Title throws them all away. Area travel keeps the **same** Arena; the `AreaController` only swaps the visual scene inside `Areas/AreaRoot`.
- The `RunSession` autoload holds the selected mode, character index and a one-shot debug-entry flag, in memory.
- The game saves music/SFX preferences from Title → Options to `user://audio_settings.cfg`. There is no save game or meta progression; engine caches and logs are separate from player progress.

## Add or edit a character

Characters: [`data/characters/*.tres`](data/characters) ([`CharacterDefinition`](scripts/data/character_definition.gd)), listed in [`scripts/character_catalog.gd`](scripts/character_catalog.gd).

To edit an existing character, open its `.tres` in the FileSystem dock and change its Inspector fields. To add one:

1. In the FileSystem dock, duplicate an existing file, for example `gunslinger.tres` → `dust_ranger.tres`.
2. In the Inspector, set:
   - `id`: a new, stable `StringName`, for example `dust_ranger`. Upgrades refer to this.
   - `display_name`, `card_title`: two lines, for example `Dust Ranger\nRifle (Medium)`.
   - `style_text`: the strength and weakness lines.
   - `body_color`, `menu_order`, `weapon`.
3. **Append** a `preload(...)` line to the end of `CharacterCatalog.DEFINITIONS`. Never insert in the middle or reorder. The array index is the gameplay ID stored in `RunSession.selected_character` (0 Gunslinger, 1 Desert Reaper, 2 Scattergunner).
4. On-screen order comes from `menu_order` (`get_menu_order()` currently returns `[0, 2, 1]`); ties retain catalog order.
5. Give the character upgrades (see [Upgrades](#upgrades)). Cards are filtered by character `id`, not by weapon. A new character with no tagged cards only gets the shared *Dune Mastery* card.
6. **Debug fixture:** its character dropdown uses the same catalog, card titles and `menu_order` automatically. Appending a character needs no extra debug-UI entry; dropdown positions remain separate from stable gameplay IDs.

The selection screen builds one card per catalog entry automatically. The portrait comes from the `portraits` array on the `CharacterSelect` root node in [`scenes/character_select.tscn`](scenes/character_select.tscn), indexed by catalog ID. If that slot is empty, it falls back to `CharacterDefinition.portrait`. If both are empty, the frame stays empty. No portraits are assigned yet, and putting an image in `assets/` does not make it appear on its own.

## Weapons and abilities

Weapons: [`data/weapons/*.tres`](data/weapons) ([`WeaponDefinition`](scripts/data/weapon_definition.gd)). **Numeric variants need no code.** Duplicate `pistol.tres`, `shotgun.tres` or `saber.tres`, change the values, and point a character's `weapon` at the new file.

- `attack_style`: `PROJECTILE` uses the Cadence, Damage and Projectiles groups. `MELEE_ARC` uses the Melee group: `melee_reach`, `arc_degrees`, bleed and whirlwind.
- Every `max_*` / `min_*` field is a **cap** that upgrades can't pass. [`WeaponStats`](scripts/upgrades/weapon_stats.gd) also applies absolute `HARD_*` limits.
- `spread_mode`: `FAN_STEP` widens the fan as projectiles are added (pistol). `FIXED_TOTAL` keeps the total angle and fills it in (shotgun).
- The presentation fields (`model_size`, `model_color`) build a placeholder box. The sound fields take SoundBank IDs (see [Audio](#audio)).

A **genuinely new attack behavior**, such as a ground nova or a beam, needs code. You would need to:
- add an enum value to `WeaponDefinition.AttackStyle`;
- add a branch in `Player._perform_attack()` ([`scripts/player.gd`](scripts/player.gd)) that emits a request signal, as `shot_requested` and `melee_requested` do;
- connect and resolve it in `arena.gd`, as `_spawn_bullet` and `_perform_melee` do.

Also extend `WeaponStats._apply_modifiers()`: it currently treats every non-`PROJECTILE` style as melee. If the new behavior needs new numbers, add them to `AttackPayload`. Arbitrary new skills can't be added through data alone.

## Upgrades

Upgrades: [`data/upgrades/*.tres`](data/upgrades) ([`UpgradeDefinition`](scripts/data/upgrade_definition.gd)), listed in [`scripts/upgrades/upgrade_catalog.gd`](scripts/upgrades/upgrade_catalog.gd).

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

[ext_resource type="Script" path="res://scripts/data/upgrade_definition.gd" id="1_upgrade"]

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
- *Dune Mastery* (`max_rank 0`, `uncapped_stats`, `requires_exhausted_pool`) appears after no finite card has an eligible, effective rank left; weapon caps can make a rank ineffective before its nominal maximum.
- `UpgradeCatalog.validate()` returns a list of data mistakes: duplicate IDs, unknown stats, wrong array lengths, bad prerequisites. Nothing in the repo calls it automatically.

**A new stat** needs code. Add it to:
- `STAT_RULES`;
- a field and a line in `_apply_modifiers()`, plus a `DISPLAY` entry, all in `weapon_stats.gd`;
- if it belongs to an attack snapshot, a field and a copy in `AttackPayload.from_stats()`. Utility values used directly by Player do not need an attack-payload field.

It also needs a **consumer** in Player, Arena, bullet or enemy code that actually uses the value. Only naming a property does nothing.

## Enemies

Enemies: [`data/enemies/*.tres`](data/enemies) ([`EnemyDefinition`](scripts/data/enemy_definition.gd)). Duplicate the `.tres` (e.g. `walker.tres`), not the scene.

For an existing enemy, edit that resource's Inspector fields. To introduce a new variant:

1. Give it a unique `id` and set the stats: `movement_speed`, `max_health`, `radius`, `height`, `color`. Keep `height` above about 1.0, because bullets fly at Y = 0.9.
2. Set the rewards: `xp_reward`, and `cure_drop_chance` (default 0, so no drops).
3. Set the director fields: `spawn_cost` and `max_alive` (0 = only the global cap). Leave `is_boss` false for ordinary enemies; set it true for boss assets, which require BossDirector setup. Add sound IDs if you want sounds.
4. Add it to the spawn stages ([`EnemySpawnStage`](scripts/data/enemy_spawn_stage.gd)) of **both** maps. Each map is edited separately:
   - [`data/maps/desert_dunes.tres`](data/maps/desert_dunes.tres): the surface, through the `map` export on the Arena node.
   - [`data/maps/sunken_cistern.tres`](data/maps/sunken_cistern.tres): through [`data/areas/cistern.tres`](data/areas/cistern.tres).
5. In each stage, `enemies` and `weights` are parallel arrays. A missing weight counts as 1.0.
   - Only the **latest** stage whose `start_time` is at or before the current time is active. So add the enemy to every later stage too, or it disappears when the next stage starts.
   - Weights only set the **mix**. How often enemies arrive comes from the director's points budget ([`data/run/standard_director_rules.tres`](data/run/standard_director_rules.tres)) and each enemy's `spawn_cost`.

The debug arena's manual spawn list scans `data/enemies/` automatically, so you can test a new file right away. The regular director schedule requires a map-stage reference; scripted boss, rescue and trial spawns use their own configuration.

**Special behavior.** Make an inherited scene of `scenes/enemy.tscn`, as in [`scenes/enemies/jackal.tscn`](scenes/enemies/jackal.tscn), whose root script `extends "res://scripts/enemy.gd"`. Override the hooks:
- `_behavior_velocity`, `_after_move`, `_build_body_visual`, `_base_glow`, `_on_death`, `_is_despawn_exempt`, `get_hit_radius_bonus`.

Then assign the scene to `EnemyDefinition.scene`.
- Only a real death emits `defeated`, which grants XP and drops and spawns `death_hazard`. Distance cleanup frees the enemy silently.
- Reusable modules: `death_hazard` ([`HazardDefinition`](scripts/data/hazard_definition.gd)) works for any enemy. `charge_attack` is only read by [`jackal_enemy.gd`](scripts/enemies/jackal_enemy.gd).

**Cistern trial waves** are hard-coded in `WAVES` in [`scripts/challenges/cistern_challenge.gd`](scripts/challenges/cistern_challenge.gd). Each recipe `id` is the **file name** under `data/enemies/`. The waves don't read map stages, so edit them separately.

Keep recipe filenames valid when renaming enemy assets. The trial validates the entire plan on arrival and rechecks upcoming enemies. Missing/wrong-type files, boss recipes or invalid counts abort the trial without its reward, restore ordinary arrivals and unlock Return. Partial wave cleanup grants no kill XP. Details appear as `configuration_error` in the debug snapshot. Fix the data and start/reset a fresh run to retry; an aborted trial stays aborted for the current run. During a valid trial, normal arrivals are suspended until completion, so changing a map stage does not change its waves.

Bosses must go through BossDirector. Both the debug list and direct spawn commands use `EnemyDefinition.is_boss`; the active `BossDefinition.enemy` also protects legacy untagged boss data. Filenames no longer decide enemy roles.

**Boss.** The boss is configured in several places:
- [`data/bosses/dune_abomination.tres`](data/bosses/dune_abomination.tres) ([`BossDefinition`](scripts/data/boss_definition.gd)) holds the movement settings, stage scaling, music and `patterns`.
- The patterns are [`BossAttackPattern`](scripts/data/boss_attack_pattern.gd) entries with kinds CHARGE and SLAM. A new kind needs a branch in [`scripts/enemies/dune_abomination.gd`](scripts/enemies/dune_abomination.gd).
- The boss references its own `EnemyDefinition`, [`data/enemies/dune_abomination.tres`](data/enemies/dune_abomination.tres), with `is_boss = true`.
- The schedule is in [`data/run/standard_boss_rules.tres`](data/run/standard_boss_rules.tres) ([`BossEventRules`](scripts/data/boss_event_rules.gd)).
- The BossDirector node in `arena.tscn` has a single `boss_definition`.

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
[`MutationDefinition`](scripts/data/mutation_definition.gd). Register additional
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
| 3 | Mirrored Oasis (surface only) | An **optional** boss summon, the Thirsting Saint (see below). Victory: one bonus level + one Cure on the ground, once per run |

Approach within **3 m** and press **E** to examine a cache/shrine. A paused,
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
[`InsightDiscoveryDefinition`](scripts/data/insight_discovery_definition.gd)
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
capacity before granting a reward. Arena owns flow, pause and audio.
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
within 3 m and press **E**. The run pauses and offers **Summon the Thirsting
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

**Reward**: one genuine kill grants **one bonus level** (the normal three-card
upgrade choice) and **one Cure on the ground**. Carried cure capacity stays 1.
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
| Combat | Godmode, normal spawning, spawn 1–12 enemies off-screen or at the next floor click, boss events (start, relocate, defeat), grant XP or the next level, apply a specific upgrade rank |
| World | Set cures, drop normal/boss/rescue cures, simulate or clear infection, set the countdown and episode counter, oasis and blessings, defeat the current cistern wave, discover/open/travel quicksand, force a failed area load, Insight sites and the optional Thirsting Saint (visit/summon/attack choice/defeat/lose/reset) |
| Inspect | Read-only JSON snapshot of the live models (5 Hz) |

**Things to know:**
- Commands go through the real game systems. *Grant XP* opens the real upgrade modal, and all caps still apply. Most commands need active play and are refused while a menu is open.
- Hovering the panel/top bar blocks firing and dashing. A focused panel control also blocks movement, so typing or keyboard navigation does not move the character. Click the game world to release GUI focus.
- Clock jumps advance **only the run clocks**, in 0.1 s steps. They are not a full physics simulation, and they stop at boss warnings, menus and results.
- Leaving the fixture restores the previous mode/character, time scale and audio levels. Audio settings are never saved while the fixture runs.
- Release builds never construct it: the code checks `OS.is_debug_build()` at runtime. For an export, also consider exclude filters for `scenes/debug/*` and `scripts/debug/*`. No export preset is committed, and an export with those filters hasn't been tested.

**Manual smoke test for new content:** F6 the fixture, pick the character, spawn the enemy or apply the upgrade rank, and watch the Inspect tab and the Output panel for errors.

## Audio

All sound is **synthesized in code**. There are no audio files.
- [`scripts/audio/sound_bank.gd`](scripts/audio/sound_bank.gd) holds every SFX recipe (the `SFX` dictionary) and the music compositions. [`retro_synth.gd`](scripts/audio/retro_synth.gd) renders them, and the `GameAudio` autoload plays them.
- Resources refer to sounds by ID: weapon `attack_sound`, enemy `spawn_sound` and `death_sound`, boss cues. To add an SFX, copy an `SFX` entry under a new ID and reference that ID. An unknown ID plays nothing and logs a warning once.
- Music comes from `MapDefinition.music_cue` (`desert_combat`, `cistern_depths`). A non-empty `AreaDefinition.music_cue` overrides it, and `BossDefinition.music_cue` plays during fights (`boss_battle`; the optional Thirsting Saint uses `thirsting_saint`).
- Valid music cues are listed in `SoundBank.MUSIC_CUES`. A brand-new track needs a composition, a branch in `render_music()`, and its exact sample-frame length in `get_music_loop_frames()`. Append its cue to the list to preserve the existing background-prefetch priority.
- Route playback through `GameAudio`, rather than creating another music owner. SFX recipes define `volume_db`, voice groups and throttling; follow a similar existing entry to avoid overlapping enemy sounds. After editing recipes, stop and relaunch the game (F8, then F5/F6) to rebuild the cached audio; in-game Restart keeps the autoload alive. Title-screen Options changes the live Music/SFX bus volumes.

## Git and team practice

- `.gitignore` excludes `.godot/` (the editor cache), `/android/` and `/docs/`. Local docs aren't part of a clean clone.
- **Do commit:** `.tscn`, `.tres`, `.gd` **with their `.gd.uid` files**, `.gdshader.uid` and `*.import` metadata (e.g. `icon.svg.import`, `*.png.import`). **Don't commit** `.godot/`.
- Move and rename files **inside the Godot FileSystem dock** so references and UIDs stay valid.
- After tuning a resource, start a fresh run or reset the debug fixture; existing actors and cached weapon stats may still contain their previous snapshots.
- Line endings are normalized to LF by `.gitattributes`.
- Keep commits small, with Conventional Commit messages and code comments in English. For example: `feat(enemies): add sand wraith`, `fix(upgrades): correct long_reach ranks`, `docs: update README`.
- There is **no automated test suite or CI** in this repo. As a quick import/parse smoke check, run `godot --headless --path . --editor --import --quit` and inspect the errors. This is not exhaustive runtime validation, especially for dynamically loaded scenes/scripts. Then do the manual F6 smoke test above.

## Current limitations

- Characters and weapons still use capsule/box placeholders, portrait frames are empty, and the UI is a prototype. Desert textures are already included. Aseprite Wizard is installed but no shipped content currently needs Aseprite source-file imports.
- There is no save game or meta progression. Only the volume settings persist.
- The game has two areas, one scheduled boss and one optional Insight boss (the Thirsting Saint). Cistern trial recipes and the debug area choices are still defined in code; debug character choices come from the character catalog.
- Insight tracks, memory caches, the Echo Shrine and the optional Thirsting Saint are implemented. Human/mutated flavor exists, but identity-specific gameplay encounters remain future work. The Saint's visuals are code-built placeholders.
