# Engine upgrade decision: stay on Godot 4.7.2 for now

**Date:** 3 December 2026
**Decision:** Keep Godot **4.7.2-stable** (standard GDScript build) for `main`. Evaluate **4.8-stable** in an isolated copy once it is published, using the gates below. No native 4.8 tests have been run for this project yet.

## Why not now

| Fact (as of 3 Dec 2026) | Source |
|---|---|
| The newest 4.8 build is **4.8-rc1** (27 Nov, commit `7c97c29`). The archive lists no RC2 or stable. | [Download archive](https://godotengine.org/download/archive/), [RC1 article](https://godotengine.org/article/release-candidate-godot-4-8-rc-1/) |
| Issue **#125971** (a `null` argument reaching native methods as a stale object; reproduces in RC1, not in 4.7.2) became a release blocker on 1 Dec. Its fix, PR **#125986**, was merged into `master` **after** RC1. | [#125971](https://github.com/godotengine/godot/issues/125971), [#125986](https://github.com/godotengine/godot/pull/125986) |
| PR **#126014** (2 Dec) reverts PackedScene metadata support and the `format=5` scene header. The PR warns that scenes saved by 4.8 pre-releases with that header may become unreadable ("corrupted"). This only affects scenes saved by a 4.8 build; this project has never been saved by one. | [#126014](https://github.com/godotengine/godot/pull/126014), [#125351](https://github.com/godotengine/godot/pull/125351) |
| Godot's policy: pre-release builds are not intended for production; 4.7 remains fully supported. | [Release policy](https://docs.godotengine.org/en/stable/about/release_policy.html) |

**Inference (not verified by git ancestry):** because both PRs merged after RC1 was built and nothing newer was published, no released binary contains either change yet.

## Practical benefits of 4.8 for this project

All three were confirmed in the RC1 class reference; none has been tested here.

1. **Typed, reusable ray queries.** `intersect_ray_into()` with a reusable `PhysicsIntersectRayResult3D` avoids a Dictionary per bullet sweep (`scripts/bullet.gd`). The result object keeps its previous contents on a miss, so code must branch on the returned bool. ([PR #113970](https://github.com/godotengine/godot/pull/113970), [class docs](https://docs.godotengine.org/en/latest/classes/class_physicsintersectrayresult3d.html))
2. **Selective label fitting.** `Label`/`RichTextLabel` `resize_font_to_fit` with minimum/maximum font sizes, useful for a few tight labels with long German/Polish text (upgrade/oasis card descriptions, prompt-bar verbs, language rows). It does not apply to Button/CheckBox. Use a readable minimum size. ([PR #116791](https://github.com/godotengine/godot/pull/116791))
3. **Optional cosmetic `Trail3D`.** Possible dash streaks or tracers. Cosmetic only (the Scythe's hit-truthful sector stays a mesh), still receiving fixes, cost per node unmeasured. ([PR #117107](https://github.com/godotengine/godot/pull/117107))

## Already possible in 4.7.2 (no upgrade needed)

- Reusing one `PhysicsRayQueryParameters3D` per bullet instead of `create()` per sweep. Adopt only if profiling shows a measurable gain.
- Controller metadata used by prompt detection: `Input.get_joy_info()` (`steam_input_index`, `vendor_id`), plus `Input.ignore_joypad_on_unfocused_application`.
- PO catalogs with `msgctxt`, plural forms and `tr_n`, live locale switching, and the developer pseudo locale.
- Autowrap and layout work for long translations.
- Audio that keeps playing while paused (`GameAudio` already uses `PROCESS_MODE_ALWAYS`).

There is no Steam SDK bridge or Steam action-origin API in either version.

## Out of scope for now

No unrelated performance refactor, no change of the default renderer (Forward+/Direct3D 12 stays), and no gameplay redesign is planned because of this decision.

## Go/no-go gates for evaluating 4.8-stable

Run these in a **fresh copy of the committed project** (no `.godot/`), with a separate editor data folder, never pushed. Waiting for 4.8.1 is **not** automatic: use 4.8.0 if every gate passes, and fall back to the next patch release only if a gate fails.

1. **Build.** A published 4.8 stable build whose notes or source include #125986 and #126014. Exact standard (non-.NET) build with matching export templates.
2. **Import.** A headless import shows no new errors. The diff contains only expected changes (`config/features`, preset defaults): no `gd_scene format=5` headers and no mass rewrites.
3. **Behaviour.** `_validation` and `_coordinator_validation` report the same pass counts as on 4.7.2. Seeded bullet `hit_log` matches; boss rewards are not duplicated; frozen offers survive a locale switch.
4. **Presentation.** Screenshot comparison on Forward+/Direct3D 12 and Compatibility at 1280x720 and 640x480 for en, de, pl and the pseudo locale; HUD anchors unchanged (4.8 changes `set_size()` with grow directions, see [#125793](https://github.com/godotengine/godot/issues/125793)).
5. **Input.** Keyboard/mouse and controller switching, a second controller, disconnect pause and an unfocused window; real hardware where possible (Windows input handling changed in 4.8).
6. **Performance.** Same machine, scene and seed: no p95 frame-time or physics-time regression above roughly 5 % (threshold for the team to confirm).
7. **Export.** Windows export with the exact templates; the packaged smoke test passes; debug folders stay excluded.
8. **Plugin.** Aseprite Wizard enables without errors.

**Switching (only after every gate passes):** one dedicated commit (`chore: upgrade to Godot 4.8.x`) at an agreed sync point after pending art is pushed, with the README Setup and Export sections updated. After it, nobody opens the project in 4.7. Rollback is `git revert` plus deleting `.godot/`, never reopening 4.8-saved files in 4.7.
