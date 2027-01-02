extends RefCounted
## Pure geometry helpers for Traffix's Lane-First "Split & Snap" road system:
## C2 quintic smoothstep plateau splits, curved/wavy stubs, cubic Hermite bypass
## ramps, and bridge-span intersection solving.

const Geo = preload("res://sim/geo.gd")
const Path = preload("res://sim/path.gd")
const CityGrid = preload("res://sim/city_grid.gd")

const CURVE_STEPS := 48
const SPLIT_STEPS := 128


static func quintic_smoothstep(u: float) -> float:
	var t: float = clampf(u, 0.0, 1.0)
	return t * t * t * (10.0 + t * (-15.0 + 6.0 * t))


static func plateau_envelope(s: float, s0: float, s1: float, ramp: float) -> float:
	if s <= s0 or s >= s1:
		return 0.0
	var span: float = s1 - s0
	var eff_ramp: float = minf(maxf(ramp, 0.5), span * 0.48)
	if s < s0 + eff_ramp:
		var u: float = clampf((s - s0) / eff_ramp, 0.0, 1.0)
		return 0.5 - 0.5 * cos(PI * u)
	if s > s1 - eff_ramp:
		var u: float = clampf((s1 - s) / eff_ramp, 0.0, 1.0)
		return 0.5 - 0.5 * cos(PI * u)
	return 1.0


## Sum left/right lateral separation offsets across all split dicts at arc-length `s`.
## Uses exact C1 circular-arc 45-degree S-curves (`CityGrid.s_curve_plateau`).
## Returns Vector2(left_offset, right_offset) relative to the snapped centerline.
static func split_offsets_at(splits: Array, s: float) -> Vector2:
	var left_sum: float = 0.0
	var right_sum: float = 0.0
	for sp in splits:
		var s0: float = float(sp.get("s0", 0.0))
		var s1: float = float(sp.get("s1", 0.0))
		var ramp: float = float(sp.get("ramp", 9.0))
		var arc_r: float = float(sp.get("arc_radius", 6.2))
		var lv: float = float(sp.get("left", 0.0))
		var rv: float = float(sp.get("right", 0.0))
		if lv > 0.0:
			left_sum += CityGrid.s_curve_plateau(s, s0, s1, ramp, lv, arc_r)
		if rv > 0.0:
			right_sum += CityGrid.s_curve_plateau(s, s0, s1, ramp, rv, arc_r)
	return Vector2(left_sum, right_sum)


## Build a path through exact 8-way grid cell waypoints using constant-radius circular arcs.
static func make_grid_waypoints_path(cell_pts: Array, radius: float = 6.0):
	var world_pts: Array = []
	for cp in cell_pts:
		if cp is Vector2i:
			world_pts.append(CityGrid.cell_to_world(cp))
		elif cp is Array:
			world_pts.append(CityGrid.cell_to_world(Vector2i(int(cp[0]), int(cp[1]))))
		else:
			world_pts.append(cp)
	return CityGrid.build_arc_path(world_pts, radius, 0.65)


## Build an 8-way circular-arc bypass ramp leaving `p_a` along `d_a` and arriving
## at `p_b` along `d_b`. Intersects the two rays for a clean single-corner arc when
## possible, otherwise uses a crisp two-bend dogleg.
static func make_8way_bypass_path(p_a: Vector2, d_a: Vector2, p_b: Vector2, d_b: Vector2, radius: float = 5.5) -> Dictionary:
	var ua: Vector2 = d_a.normalized()
	var ub: Vector2 = d_b.normalized()
	var det: float = ua.cross(ub)
	var world_pts: Array = [p_a]
	if absf(det) > 0.12:
		var t_hit: float = (p_b - p_a).cross(ub) / det
		var u_hit: float = (p_b - p_a).cross(ua) / det
		if t_hit > 3.5 and u_hit < -3.5:
			var corner: Vector2 = p_a + ua * t_hit
			world_pts.append(corner)
		else:
			var leg: float = clampf(p_a.distance_to(p_b) * 0.28, 4.0, 12.0)
			world_pts.append(p_a + ua * leg)
			world_pts.append(p_b - ub * leg)
	else:
		var leg2: float = clampf(p_a.distance_to(p_b) * 0.28, 4.0, 12.0)
		world_pts.append(p_a + ua * leg2)
		world_pts.append(p_b - ub * leg2)
	world_pts.append(p_b)
	var cp = CityGrid.build_arc_path(world_pts, radius, 0.65)
	var pts: PackedVector2Array = cp.points
	var ok: bool = pts.size() >= 3 and cp.length >= 10.0
	if ok:
		for i in range(1, pts.size() - 1):
			var v0: Vector2 = pts[i] - pts[i - 1]
			var v1: Vector2 = pts[i + 1] - pts[i]
			if v0.length_squared() < 0.00001 or v1.length_squared() < 0.00001:
				continue
			if v0.normalized().dot(v1.normalized()) < 0.50:
				ok = false
				break
	return {"ok": ok, "path": cp, "d_a": ua, "d_b_out": -ub}


## Build a smooth wavy/curved centerline Path leaving `origin` along `d0`.
static func make_stub_center_path(origin: Vector2, d0: Vector2, playable_len: float, bend_deg: float, wave_amp: float = 0.0, offscreen_tail: float = 0.0) -> Dictionary:
	var d_start: Vector2 = d0.normalized()
	var safe_wave: float = clampf(wave_amp, -playable_len * 0.14, playable_len * 0.14)
	var is_curved: bool = absf(bend_deg) > 0.5 or absf(safe_wave) > 0.2 or offscreen_tail > 0.5

	if not is_curved:
		var p_b_s: Vector2 = origin + d_start * playable_len
		var sp = Path.from_points([origin, p_b_s])
		return {
			"path": sp,
			"p_b": p_b_s,
			"end_dir": d_start,
			"expand_pos": p_b_s,
			"expand_s": sp.length,
			"offscreen_tail": 0.0,
			"is_curved": false,
		}

	var d_end: Vector2 = d_start.rotated(deg_to_rad(bend_deg)).normalized()
	# Clean 8-way circular-arc dogleg when wave_amp == 0
	if absf(safe_wave) <= 0.2 and absf(bend_deg) > 0.5:
		var knee: Vector2 = origin + d_start * (playable_len * 0.46)
		var expand_p: Vector2 = knee + d_end * (playable_len * 0.54)
		var dog_pts: Array = [origin, knee, expand_p]
		var play_cp = CityGrid.build_arc_path(dog_pts, 6.2, 0.70)
		var exp_s: float = float(play_cp.length)
		var full_pts: Array = dog_pts.duplicate()
		if offscreen_tail > 0.5:
			full_pts.append(expand_p + d_end * offscreen_tail)
		var full_cp = CityGrid.build_arc_path(full_pts, 6.2, 0.70)
		return {
			"path": full_cp,
			"p_b": full_pts[full_pts.size() - 1],
			"end_dir": d_end,
			"expand_pos": expand_p,
			"expand_s": exp_s,
			"offscreen_tail": offscreen_tail,
			"is_curved": true,
		}
	var ctrl: Vector2 = origin + d_start * (playable_len * 0.52)
	var expand_pos: Vector2 = (ctrl + d_end * (playable_len * 0.48)) if absf(bend_deg) > 0.5 else (origin + d_start * playable_len)

	var play_pts: Array = []
	var steps: int = 20
	for i in steps + 1:
		var t: float = float(i) / float(steps)
		var base_p: Vector2
		var base_t: Vector2
		if absf(bend_deg) > 0.5:
			base_p = origin.lerp(ctrl, t).lerp(ctrl.lerp(expand_pos, t), t)
			var raw_t: Vector2 = (ctrl - origin).lerp(expand_pos - ctrl, t)
			base_t = raw_t.normalized() if raw_t.length_squared() > 0.0001 else d_start
		else:
			base_p = origin.lerp(expand_pos, t)
			base_t = d_start
		if absf(safe_wave) > 0.2:
			var lat: float = safe_wave * sin(TAU * t) * sin(PI * t)
			base_p += Geo.right_of(base_t) * lat
		play_pts.append(base_p)

	var play_path = Path.from_points(play_pts)
	var expand_s: float = play_path.length
	var all_pts: Array = play_pts.duplicate()

	if offscreen_tail > 0.5:
		var tail_d1: Vector2 = d_end.rotated(deg_to_rad(bend_deg * 0.25)).normalized()
		var tail_ctrl: Vector2 = expand_pos + d_end * (offscreen_tail * 0.52)
		var tail_end: Vector2 = tail_ctrl + tail_d1 * (offscreen_tail * 0.48)
		var tail_steps: int = 10
		for i in range(1, tail_steps + 1):
			var t: float = float(i) / float(tail_steps)
			var tp: Vector2 = expand_pos.lerp(tail_ctrl, t).lerp(tail_ctrl.lerp(tail_end, t), t)
			all_pts.append(tp)

	var full_path = Path.from_points(all_pts)
	full_path.set_end_tangents(d_start, d_end if offscreen_tail <= 0.5 else Vector2.ZERO)
	return {
		"path": full_path,
		"p_b": all_pts[all_pts.size() - 1],
		"end_dir": d_end,
		"expand_pos": expand_pos,
		"expand_s": expand_s,
		"offscreen_tail": offscreen_tail,
		"is_curved": absf(bend_deg) > 0.5 or absf(safe_wave) > 0.2,
	}


## Build a bowed quadratic Bezier centerline connecting `p_a` to `p_b` with lateral offset `bow`.
static func make_bow_path(p_a: Vector2, p_b: Vector2, bow: float, steps: int = 24) -> Dictionary:
	var chord: Vector2 = p_b - p_a
	var d_chord: Vector2 = chord.normalized() if chord.length_squared() > 0.0001 else Vector2.RIGHT
	var ctrl: Vector2 = (p_a + p_b) * 0.5 + Geo.right_of(d_chord) * bow
	var cp = Path.from_bezier(p_a, ctrl, p_b, steps)
	var d_a: Vector2 = (ctrl - p_a).normalized()
	var d_b: Vector2 = (ctrl - p_b).normalized() # outward from node b toward curve
	return {"path": cp, "ctrl": ctrl, "d_a": d_a, "d_b": d_b}


## Build a smooth cubic Hermite/Bezier bypass curve from (p_a, d_a) arriving along d_b at p_b.
## Validates no sharp self-folding kinks (min consecutive segment dot >= 0.40).
static func make_bypass_path(p_a: Vector2, d_a: Vector2, p_b: Vector2, d_b: Vector2, handle_a: float, handle_b: float, steps: int = 28) -> Dictionary:
	var ua: Vector2 = d_a.normalized()
	var ub: Vector2 = d_b.normalized()
	var c1: Vector2 = p_a + ua * handle_a
	var c2: Vector2 = p_b - ub * handle_b
	var cp = Path.from_cubic_bezier(p_a, c1, c2, p_b, steps)
	var pts: PackedVector2Array = cp.points
	var ok: bool = pts.size() >= 3 and cp.length >= 10.0
	if ok:
		for i in range(1, pts.size() - 1):
			var v0: Vector2 = pts[i] - pts[i - 1]
			var v1: Vector2 = pts[i + 1] - pts[i]
			if v0.length_squared() < 0.00001 or v1.length_squared() < 0.00001:
				continue
			if v0.normalized().dot(v1.normalized()) < 0.40:
				ok = false
				break
	return {"ok": ok, "path": cp, "d_a": ua, "d_b_out": -ub}


## Offset `ab` and `ba` lanes along `center_path` with optional C2 split envelopes.
## Pins exact arm endpoints and C1 tangents. Returns computed island metadata dicts.
static func build_corridor_lanes(ab, ba, center_path, arm_a, arm_b, lw: float, half_a: float, half_b: float, splits: Array = []) -> Array:
	var s_start: float = half_a
	var s_end: float = float(center_path.length) - (half_b if arm_b != null else 0.0)
	if s_end <= s_start + 0.5:
		s_end = s_start + 0.5
	var steps: int = SPLIT_STEPS if not splits.is_empty() else CURVE_STEPS
	var ab_pts: Array = []
	var ba_pts: Array = []
	for i in steps + 1:
		var s: float = lerpf(s_start, s_end, float(i) / float(steps))
		var pose: Dictionary = center_path.pose(s)
		var rgt: Vector2 = Geo.right_of(pose.heading)
		var sep: Vector2 = split_offsets_at(splits, s) if not splits.is_empty() else Vector2.ZERO
		ab_pts.append(pose.pos + rgt * (lw * 0.5 + sep.y))
		ba_pts.push_front(pose.pos - rgt * (lw * 0.5 + sep.x))
	ab_pts[0] = arm_a.out_point
	ba_pts[ba_pts.size() - 1] = arm_a.in_point
	if arm_b != null:
		ab_pts[ab_pts.size() - 1] = arm_b.in_point
		ba_pts[0] = arm_b.out_point
	var ab_path = Path.from_points(ab_pts)
	var ba_path = Path.from_points(ba_pts)
	ab_path.set_end_tangents(arm_a.dir, -arm_b.dir if arm_b != null else Vector2.ZERO)
	ba_path.set_end_tangents(arm_b.dir if arm_b != null else Vector2.ZERO, -arm_a.dir)
	ab.setup_path(ab_path)
	ba.setup_path(ba_path)

	var islands: Array = []
	for sp in splits:
		var s0: float = float(sp.get("s0", 0.0))
		var s1: float = float(sp.get("s1", 0.0))
		var s_mid: float = (s0 + s1) * 0.5
		var mid_pose: Dictionary = center_path.pose(s_mid)
		var left_v: float = float(sp.get("left", 0.0))
		var right_v: float = float(sp.get("right", 0.0))
		var island_pos: Vector2 = mid_pose.pos + Geo.right_of(mid_pose.heading) * ((right_v - left_v) * 0.5)
		var clear_width: float = lw + left_v + right_v - 4.7
		var s_ab: float = float(ab.closest_s(island_pos).s)
		var s_ba: float = float(ba.closest_s(island_pos).s)
		islands.append({
			"pos": island_pos,
			"dir": mid_pose.heading,
			"rx": maxf(1.2, clear_width * 0.5),
			"ry": maxf(2.5, (s1 - s0) * 0.28),
			"kind": str(sp.get("kind", "park")),
			"style": str(sp.get("style", "pond")),
			"s_ab": s_ab,
			"s_ba": s_ba,
			"s0": s0,
			"s1": s1,
		})
	return islands


## Build a standalone 1-way `lane` along `center_path` trimmed to `arm_a` and/or `arm_b`.
static func build_single_lane(lane, center_path, arm_a, arm_b, half_a: float, half_b: float) -> void:
	var s_start: float = half_a if arm_a != null else 0.0
	var s_end: float = float(center_path.length) - (half_b if arm_b != null else 0.0)
	if s_end <= s_start + 0.5:
		s_end = s_start + 0.5
	var pts: Array = []
	for i in CURVE_STEPS + 1:
		var s: float = lerpf(s_start, s_end, float(i) / float(CURVE_STEPS))
		pts.append(center_path.pose(s).pos)
	if arm_a != null:
		pts[0] = arm_a.out_point
	if arm_b != null:
		pts[pts.size() - 1] = arm_b.in_point
	var lp = Path.from_points(pts)
	var t_start: Vector2 = arm_a.dir if arm_a != null else Vector2.ZERO
	var t_end: Vector2 = -arm_b.dir if arm_b != null else Vector2.ZERO
	lp.set_end_tangents(t_start, t_end)
	lane.setup_path(lp)


## Solve elevated bridge intervals along `lane_path` where it crosses ground lanes.
## Rejects shallow grazing crossings (< 46°), crossings near nodes, or ground overlaps.
static func compute_bridge_spans(lane_path, ground_lanes: Array, nodes: Array, box_size: float, pad_before: float = 5.5, pad_after: float = 5.5, skip_nodes: Array = [], skip_lanes: Array = []) -> Dictionary:
	var pts: PackedVector2Array = lane_path.points
	if pts.size() < 2:
		return {"ok": false, "spans": []}
	var min_sin: float = sin(deg_to_rad(42.0))
	var raw_spans: Array = []

	for gl in ground_lanes:
		if gl == null or gl.one_way_closed or skip_lanes.has(gl):
			continue
		var gpts: PackedVector2Array = gl.path.points if gl.path != null else PackedVector2Array([gl.start, gl.end])
		if gpts.size() < 2:
			continue
		for i in range(1, pts.size()):
			var p0: Vector2 = pts[i - 1]
			var p1: Vector2 = pts[i]
			var seg_p: Vector2 = p1 - p0
			var seg_len_sq: float = seg_p.length_squared()
			if seg_len_sq < 0.00001:
				continue
			var u: Vector2 = seg_p / sqrt(seg_len_sq)
			for j in range(1, gpts.size()):
				var q0: Vector2 = gpts[j - 1]
				var q1: Vector2 = gpts[j]
				var seg_q: Vector2 = q1 - q0
				var qlen_sq: float = seg_q.length_squared()
				if qlen_sq < 0.00001:
					continue
				# Skip crossings inside the ground lane's bridge span if any
				if gl.has_bridge():
					var q_s: float = float(gl.path.cum[j - 1]) if gl.path != null else 0.0
					if gl.is_elevated_at(q_s):
						continue
				var hit = Geometry2D.segment_intersects_segment(p0, p1, q0, q1)
				if hit == null:
					continue
				var hit_pt: Vector2 = hit
				var v: Vector2 = seg_q / sqrt(qlen_sq)
				if absf(u.cross(v)) < min_sin:
					return {"ok": false, "spans": []}
				for n in nodes:
					if hit_pt.distance_to(n.pos) < box_size * 1.45:
						return {"ok": false, "spans": []}
				var t_hit: float = clampf((hit_pt - p0).dot(seg_p) / seg_len_sq, 0.0, 1.0)
				var s_hit: float = lerpf(float(lane_path.cum[i - 1]), float(lane_path.cum[i]), t_hit)
				raw_spans.append({
					"s0": maxf(2.0, s_hit - pad_before),
					"s1": minf(float(lane_path.length) - 2.0, s_hit + pad_after),
				})

	raw_spans.sort_custom(func(x, y): return float(x.s0) < float(y.s0))
	var spans: Array = []
	for sp in raw_spans:
		if spans.is_empty() or float(sp.s0) > float(spans.back().s1) + 2.5:
			spans.append({"s0": float(sp.s0), "s1": float(sp.s1)})
		else:
			spans.back().s1 = maxf(float(spans.back().s1), float(sp.s1))

	# Verify non-bridged portions stay clear of ground lanes and non-skipped nodes
	var total_len: float = float(lane_path.length)
	var sample_count: int = maxi(8, int(total_len / 2.2))
	for k in range(1, sample_count):
		var s: float = total_len * float(k) / float(sample_count)
		var elevated: bool = false
		for sp in spans:
			if s >= float(sp.s0) and s <= float(sp.s1):
				elevated = true
				break
		if elevated:
			continue
		var pt: Vector2 = lane_path.pose(s).pos
		for n in nodes:
			if skip_nodes.has(n):
				continue
			if pt.distance_to(n.pos) < box_size * 1.35:
				return {"ok": false, "spans": []}
		if s < 4.5 or s > total_len - 4.5:
			continue
		for gl in ground_lanes:
			if gl == null or gl.one_way_closed or skip_lanes.has(gl):
				continue
			var d_info: Dictionary = gl.closest_s(pt)
			if float(d_info.dist) < box_size * 0.85:
				return {"ok": false, "spans": []}

	return {"ok": true, "spans": spans}
