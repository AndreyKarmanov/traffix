# Traffix Project Guidelines

## Design Direction & Core Principles

### 1. Minimal Clutter & Static Over Animated
- Convey permanent state through calm, distinct **static visuals** (road textures, painted asphalt markings, building silhouettes, subtle curb tints) rather than looping animations, scrolling chevrons, pulsing idle rings, or floating HUD clutter.
  - *Examples:* Express Lanes use fresh dark highway tarmac (`#373d47`) with solid white shoulders instead of scrolling chevrons; scenic one-way loops use static painted arrows; partially filled Parking Lots stay calm with a subtle teal curb tint (no glowing circle); upgrade pickups use a single soft halo.
- **Reserve motion and animated cues strictly for urgent or player-triggered moments** so the eye immediately catches what matters.
  - *Examples:* Silent intersections by default, replaced by expanding per-car waiting notification rings (warm amber at ~70–84%, coral-red double rings at 85%+); animated countdown ring only when a Parking Lot is full and about to auto-burst.

### 2. Tight Portrait Focus & Instant Readability
- Frame the camera tightly around the **playable core** (tappable intersections, interior connecting roads/loops, interactive buildings like Parking Lots) so lights stay large and easy to tap on mobile; let outer exit stubs and distant houses bleed freely off-screen.
- Keep mechanics **lean, self-explanatory, and non-overlapping** — prefer a small set of distinct, readable upgrades and buildings over sprawling pools or dense text.
  - *Examples:* 6 core pure upgrades with matching road-marking icons (no curses, no cluttered bottom chip bar); clear 3-building visual language (pitched-roof Houses, `P` stall Parking Lots, awning Shops & glass Offices).
- Keep road geometry and signage visually clean and unambiguous: wide readable junction angles (`>= 58°` on cubic scenic loops), crosswalks cleanly clear of dashed centerlines, lane-centered markings sampled from `in_lane.pose_at(...)` (never straight along `arm.dir`), and de-overlapped upright 3-bulb signal heads on tight corners.

### 3. Smooth, Jank-Free Motion & Physical Feel
- Prioritize **continuous, natural motion** over instant snaps, abrupt stops, or teleports.
  - *Examples:* Speed-aware smooth IDM-lite braking and ease-in launches with a subtle domino reaction ripple down stopped queues; continuous $C^1$ splines with two-axle vehicle tracking; distance-driven driveway pull-outs; smooth 3-bulb LED crossfades; realistic yellow commitment past the point of no return (with dynamic all-red clearance holding cross traffic).
- Treat **zero phasing and zero double-stepping** across `lane -> box -> exit_lane` boundaries as non-negotiable physics invariants.

### 4. Mobile-First Performance
- Protect sustained mobile frame rates by **caching and batching static geometry** and **avoiding per-tick/per-frame allocations**.
  - *Examples:* Batch static road shadows, curbs, tarmac, shoulders, dashes, static arrows, and crosswalks into a single cached `ArrayMesh` (`_road_mesh`, rebuilt only when topology, upgrades, historic flags, or growth animations change); reuse quantized bevel polygons (`_bevel_cache`); iterate `world.lanes` (`lane.cars`) and `world.intersections` (`n.box_cars`) directly instead of allocating `world.all_cars()` in hot loops; keep per-car physics lightweight $O(1)$ scalar math.

### 5. Modular, Maintainable Code Quality
- Keep **`sim/` strictly pure, deterministic, fixed-step data** (`World.STEP = 1.0 / 60.0`) and **`render/` strictly read-only**, communicating via events.
- Keep `World.route_between()` exact shortest-path and deterministic for core tests; keep probabilistic/scenic and congestion-aware routing in `World.choose_route()`.
- Build features (buildings, upgrades, map variants, curves) as clean, composable, data-driven pieces rather than tangled one-offs, and back new behaviors with focused headless tests (including physics/invariants, not just happy paths).

## Key Technical Guardrails (Godot 4.8, Physics & Release)
- **Strict GDScript typing:** Avoid `:=` on untyped `Dictionary` lookups, dynamic `RefCounted` properties, or untyped helper returns (Godot 4.8 fails to parse unresolved inference). Write explicit types (`var v: float = ...`).
- **Diagnostic scripts:** Godot cannot run `--headless -s /dev/stdin`. Use a temp file in `/tmp/<name>.gd` and delete it immediately after running.
- **Physics traps:**
  - Never apply throttle in the same tick as braking (`braked_this_tick` skips accel); scale braking lookahead and decel by `lane.speed_mult` / `box_speed_mult`.
  - Carry `leader_s`, `leader_gap`, and `leader_pace` continuously across `lane -> box -> exit_lane`; update `leader_*` before `continue` when a car enters a box; enforce same-arm tail clearance (`b.s < b.gap_behind`) in `_can_enter_box()`; guard box-exit double-stepping with `_just_exited_box`.
  - To check whether a building sits on a narrow one-way road, compare `dest_house.home_lane == dest_house.lane` (not `== lane`, which is always true during arrival on `home_lane`).
- **Cache invalidation:** Always reset `_road_mesh = null` and `_road_cache_key = ""` in `populate_scenery()` when switching worlds.
- **Security & release hygiene:** Never print, log, or commit `.secrets/`, tokens, or stray APKs. Always run `git push origin main` as its own standalone command separate from `./scripts/publish-release.sh`.
