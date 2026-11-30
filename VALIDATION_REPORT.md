# Undead Dunes - coordinator validation

Implemented by Claude Code **claude-opus-5-5**, effort **high**, in a fresh
non-persistent session. The worker could edit files but its Bash/MSYS launcher
could not start Godot. The coordinating assistant subsequently executed the
following checks directly with **Godot 4.7.2** on the user's machine.

| Suite | Checks | Result |
| --- | ---: | --- |
| Script, scene, data and sound-ID consistency | 75 | Passed |
| Generated WAVs, mixer limits, pause and music lifecycle | 213 | Passed |
| Integrated gameplay and audio event paths | 45 | Passed |
| Independent character/weapon/spawn regressions | 75 | Passed |
| Simplified character-card UI | 12 | Passed |
| Independent synthesis/buffer checks | 84 | Passed |

These are overlapping checks across several suites, not a count of unique
features. The production scripts and Resources compile/load without errors.

## Audio evidence

- 20 SFX plus one original 16-second, 8-bar title loop at 120 BPM.
- Mono 22.05 kHz signed PCM16; valid RIFF/WAVE exports; nonempty RMS energy.
- One-shot endpoints are silent; finite samples remain within the configured
  peaks (SFX 0.8, music 0.6). The measured title-loop seam delta was zero.
- Independent complete synthesis took approximately 0.6 seconds on this PC.
- SFX streams are cached. Music is prepared on a background worker; playback
  uses a single music player and a bounded 16-voice SFX pool.
- Enemy-voice throttling, group caps, stealing and paused UI playback passed.
- A five-pellet shotgun trigger produces one blast, followed by one pump cue
  inside its cooldown. The pump freezes with pause and cannot outlive the run.
- Title-to-selection music remains continuous; arena transitions fade it out.

## Gameplay and UI evidence

The three characters, nine upgrade formulas/caps, mode and character persistence,
restart reset, Survival victory, actual ray hits, shotgun range, saber sector/
knockback, and all twelve off-screen jittered spawn positions passed regression
checks. Weighted enemy stages match the original 60/120-second mixture.

Cards now display Easy/Medium/Hard in Pistol/Shotgun/Sabre order, retain only their
name and strength/weakness lines, and use empty framed artwork placeholders.
Scene-level portrait overrides and CharacterDefinition.portrait support future
artwork without a script edit. Keyboard focus follows the scrollable narrow view.

Jean-Luc's three translated enemy comments remain verbatim in enemy.gd.

## Coordinator fixes after review

- A real Quit-button test with music playing exposed pending audio playback
  references at immediate engine shutdown. Quit now disables duplicate actions,
  plays a brief closing cue, fades music and gives the mixer a short flush period.
  The repeated real-Quit test exits cleanly without the playback-leak warning.
- Headless gameplay harnesses also stop playback and allow a short mixer flush
  before destroying their MainLoop. Those teardown warnings were active WAV
  playback references, not growing data-Resource or UI-await leaks.
- The architecture topology is documented with Mermaid for rendered Markdown.

## Limits

Audio was validated technically, not subjectively auditioned. Musical balance and
sound preferences should be evaluated during the team's first listening/playtest.
No volume-options UI, map-selection UI, new attack mechanic beyond projectile/
melee sector, or new enemy behavior beyond chasing has been claimed. Extension
paths and further audio suggestions are in ARCHITECTURE_REVIEW.md and the worker
report. No Git commit, push or external publication was performed.
