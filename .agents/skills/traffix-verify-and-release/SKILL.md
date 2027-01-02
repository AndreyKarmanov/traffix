---
name: traffix-verify-and-release
description: >-
  Runs the full Traffix verification, visual showcase inspection, git push, and
  signed Android GitHub Release workflow. Use when verifying changes, checking
  rendered screenshots, or publishing a new Traffix release.
---

# Traffix Verify and Release

Follow these steps in order before declaring a Traffix milestone complete or publishing a release.

## 1. Headless Tests & Render Compile Check

Run both the test suite and a headless main-scene load so render-script parse errors (which `run_tests.gd` does not load) are caught immediately:

```bash
godot --headless --script res://tests/run_tests.gd && godot --headless --quit --path . res://render/main.tscn
```

- Confirm **all tests pass** (exit code `0`) and there are **zero** `SCRIPT ERROR`, `Parse Error`, or `Compile Error` lines.
- For physics or traffic changes, verify `test_pileup_never_phases_on_rapid_light_flips`, `test_express_lane_brakes_smoothly_without_instant_snap`, and `test_yellow_commitment_glides_through_clearing_safely` pass.

## 2. Visual Showcase Render & Inspection

Render all 6 showcase scenes under Xvfb:

```bash
xvfb-run -a godot --path . res://tests/render_showcase.tscn
```

- Confirm exit code `0`, zero script errors, and all 6 `SAVED .../build/showcase/*.png` lines.
- Showcase staging notes when editing `tests/render_showcase.gd`:
  - Call `_run.world.drain_events()` on settled stages before `view._env.update(2.0)` so newly expanded roads do not restart frame-1 growth animations inside `_process()`.
  - Spawn synthetic showcase particles (e.g., waiting rings) *after* assigning `view.world = _run.world`, because the setter calls `_particles.clear()`.
  - Call `_run.mark_first_tap()` on stages meant to show unobstructed intersection markings.
- Inspect the rendered PNGs in `build/showcase/` with `read_file` and verify:
  - Cached road mesh has no seams or missing triangles; outer roads bleed cleanly off-screen.
  - Crosswalks do not overlap dashed centerlines; Slip Lane arrows sit centered inside curved incoming lanes.
  - Upright 3-bulb signal heads do not overlap on tight narrow/two-way corners; stencils do not sit under light heads.
  - Express Lanes show dark tarmac + static white shoulders; scenic loops show static arrows and wide (`>= 58°`) junction angles.
  - Partial Parking Lots are calm (no idle pulsing ring); full lots show the amber countdown ring; pickups show a single soft halo.

## 3. Clean Commit & Standalone Push

```bash
git status --short && git diff --stat
```

- Verify only intended source/data/test files are modified (no `/tmp` leftovers, `.secrets/`, or stray APKs).
- Stage explicit paths, commit with a concise milestone message, and run `git push origin main` as its **own standalone command**.

## 4. Publish Signed Android GitHub Release

```bash
./scripts/publish-release.sh --notes "<concise release notes>"
```

- Never print or inspect `.secrets/signing.env` or `.secrets/release.keystore`.
- Wait for completion and report the **GitHub Release URL**, **tag**, **APK filename & size**, **V3 signature verification status**, and **SHA-256**.
- If push or release fails, report the exact error and stop rather than bypassing checks.
