extends RefCounted
## Pure deterministic 8-way grid authority and exact constant-radius circular-arc
## spline builders for Traffix.
##
## Canonical 8 directions (45 deg multiples) follow clockwise screen order (y down):
##   0: N  (0, -1)    1: NE (1, -1)    2: E  (1, 0)    3: SE (1, 1)
##   4: S  (0,  1)    5: SW (-1, 1)    6: W (-1, 0)    7: NW (-1, -1)

const Geo = preload("res://sim/geo.gd")
const Path = preload("res://sim/path.gd")

const CELL := 7.0
const DIRS: Array[Vector2i] = [
	Vector2i(0, -1),
	Vector2i(1, -1),
	Vector2i(1, 0),
	Vector2i(1, 1),
	Vector2i(0, 1),
	Vector2i(-1, 1),
	Vector2i(-1, 0),
	Vector2i(-1, -1),
]

var cells: Dictionary = {} # Vector2i -> String ("node", "road", "park", "building")
var diag_edges: Dictionary = {} # Vector2i (box min corner) -> int (1 = '/', -1 = '\', 2 = both)


static func cell_to_world(c: Vector2i) -> Vector2:
	return Vector2(float(c.x), float(c.y)) * CELL


static func world_to_cell(p: Vector2) -> Vector2i:
	return Vector2i(int(round(p.x / CELL)), int(round(p.y / CELL)))


static func dir_vec(idx: int) -> Vector2:
	var d: Vector2i = DIRS[posmod(idx, 8)]
	return Vector2(float(d.x), float(d.y)).normalized()


static func dir_angle_deg(idx: int) -> float:
	return rad_to_deg(dir_vec(idx).angle())


static func snap_dir_idx(v: Vector2) -> int:
	if v.length_squared() < 0.00001:
		return 2
	var u: Vector2 = v.normalized()
	var best_idx: int = 0
	var best_dot: float = -2.0
	for i in 8:
		var dv: Vector2 = dir_vec(i)
		var dot_v: float = u.dot(dv)
		if dot_v > best_dot:
			best_dot = dot_v
			best_idx = i
	return best_idx


static func snap_dir(v: Vector2) -> Vector2:
	return dir_vec(snap_dir_idx(v))


static func is_8way_dir(v: Vector2, tol_deg: float = 1.5) -> bool:
	if v.length_squared() < 0.00001:
		return false
	var u: Vector2 = v.normalized()
	var min_dot: float = cos(deg_to_rad(tol_deg))
	for i in 8:
		if u.dot(dir_vec(i)) >= min_dot:
			return true
	return false


static func from_world(world):
	var g = load("res://sim/city_grid.gd").new()
	for n in world.intersections:
		var c: Vector2i = world_to_cell(n.pos)
		g.cells[c] = "node"
	for r in world.roads:
		var pts: PackedVector2Array
		if r.has("center_path") and r.center_path != null:
			var cp = r.center_path
			var es: float = float(r.get("expand_s", cp.length))
			var samples: int = maxi(4, int(ceil(es / (CELL * 0.45))))
			pts = PackedVector2Array()
			for i in samples + 1:
				var s: float = es * float(i) / float(samples)
				pts.append(cp.pose(s).pos)
		else:
			pts = PackedVector2Array([r.p_a, r.p_b])
		var prev_c := Vector2i(999999, 999999)
		for p in pts:
			var c: Vector2i = world_to_cell(p)
			if not g.cells.has(c):
				g.cells[c] = "road"
			if prev_c.x != 999999 and prev_c != c:
				g._mark_diag_step(prev_c, c)
			prev_c = c
	for h in world.houses:
		var hc: Vector2 = world.house_center(h)
		var c: Vector2i = world_to_cell(hc)
		if not g.cells.has(c):
			g.cells[c] = "building"
	for pf in world.park_features:
		var pc: Vector2i = world_to_cell(pf.pos)
		if not g.cells.has(pc):
			g.cells[pc] = "park"
	return g


func is_cell_free(c: Vector2i) -> bool:
	return not cells.has(c)


func _mark_diag_step(a: Vector2i, b: Vector2i) -> void:
	var dx: int = b.x - a.x
	var dy: int = b.y - a.y
	if absi(dx) == 1 and absi(dy) == 1:
		var box_min := Vector2i(mini(a.x, b.x), mini(a.y, b.y))
		var orient: int = 1 if (dx * dy < 0) else -1
		var prev: int = int(diag_edges.get(box_min, 0))
		if prev == 0:
			diag_edges[box_min] = orient
		elif prev != orient:
			diag_edges[box_min] = 2


func _has_diag_cross(a: Vector2i, b: Vector2i) -> bool:
	var dx: int = b.x - a.x
	var dy: int = b.y - a.y
	if absi(dx) == 1 and absi(dy) == 1:
		var box_min := Vector2i(mini(a.x, b.x), mini(a.y, b.y))
		var orient: int = 1 if (dx * dy < 0) else -1
		var prev: int = int(diag_edges.get(box_min, 0))
		return prev != 0 and prev != orient
	return false


func _step_cells(a: Vector2i, b: Vector2i) -> Array:
	var out: Array = []
	var dx: int = b.x - a.x
	var dy: int = b.y - a.y
	var steps: int = maxi(absi(dx), absi(dy))
	if steps == 0:
		return [a]
	var sx: float = float(dx) / float(steps)
	var sy: float = float(dy) / float(steps)
	for i in steps + 1:
		var cx: int = int(round(float(a.x) + sx * float(i)))
		var cy: int = int(round(float(a.y) + sy * float(i)))
		out.append(Vector2i(cx, cy))
	return out


func can_place_segment(a: Vector2i, b: Vector2i, skip_start: bool = true, skip_end: bool = false) -> bool:
	var seq: Array = _step_cells(a, b)
	for i in seq.size():
		if skip_start and i == 0:
			continue
		if skip_end and i == seq.size() - 1:
			continue
		var c: Vector2i = seq[i]
		if cells.has(c):
			return false
	for i in range(1, seq.size()):
		if _has_diag_cross(seq[i - 1], seq[i]):
			return false
	return true


func mark_segment(a: Vector2i, b: Vector2i, tag: String = "road") -> void:
	var seq: Array = _step_cells(a, b)
	for i in seq.size():
		var c: Vector2i = seq[i]
		if not cells.has(c) or tag == "node":
			cells[c] = tag
		if i > 0:
			_mark_diag_step(seq[i - 1], c)


## Build a C1-continuous polyline path where every interior corner is replaced
## by an exact constant-radius circular arc tangent to both adjacent legs.
static func build_arc_path(world_pts: Array, radius: float = 6.0, seg_len: float = 0.65):
	var cleaned: Array = []
	for p_raw in world_pts:
		var p: Vector2 = p_raw
		if cleaned.is_empty() or (cleaned.back() as Vector2).distance_to(p) > 0.01:
			cleaned.append(p)
	if cleaned.size() < 2:
		return Path.from_points(cleaned if not cleaned.is_empty() else [Vector2.ZERO, Vector2.RIGHT])
	if cleaned.size() == 2:
		var p0: Vector2 = cleaned[0]
		var p1: Vector2 = cleaned[1]
		var leg_len: float = p0.distance_to(p1)
		var sub: int = maxi(1, int(ceil(leg_len / 2.0)))
		var line_pts: Array = []
		for k in sub + 1:
			line_pts.append(p0.lerp(p1, float(k) / float(sub)))
		var sp = Path.from_points(line_pts)
		var ud: Vector2 = (p1 - p0).normalized()
		sp.set_end_tangents(ud, ud)
		return sp

	var n: int = cleaned.size()
	var out_pts: Array = []
	var out_tans: Array = []
	var leg_starts: Array = []
	var leg_ends: Array = []
	leg_starts.resize(n)
	leg_ends.resize(n)
	leg_starts[0] = cleaned[0]
	leg_ends[0] = cleaned[0]
	leg_starts[n - 1] = cleaned[n - 1]
	leg_ends[n - 1] = cleaned[n - 1]

	var arcs: Dictionary = {} # vertex index -> {a, b, center, ang0, sweep, steps}
	for i in range(1, n - 1):
		var prev_p: Vector2 = cleaned[i - 1]
		var cur_p: Vector2 = cleaned[i]
		var next_p: Vector2 = cleaned[i + 1]
		var v_in: Vector2 = cur_p - prev_p
		var v_out: Vector2 = next_p - cur_p
		var len_in: float = v_in.length()
		var len_out: float = v_out.length()
		if len_in < 0.05 or len_out < 0.05:
			leg_starts[i] = cur_p
			leg_ends[i] = cur_p
			continue
		var u_in: Vector2 = v_in / len_in
		var u_out: Vector2 = v_out / len_out
		var dot_v: float = clampf(u_in.dot(u_out), -1.0, 1.0)
		var theta: float = acos(dot_v)
		if theta < 0.02 or theta > PI - 0.05:
			leg_starts[i] = cur_p
			leg_ends[i] = cur_p
			continue
		var half_tan: float = maxf(tan(theta * 0.5), 0.0001)
		var max_t: float = minf(len_in * 0.46, len_out * 0.46)
		var t_dist: float = minf(radius * half_tan, max_t)
		var r_eff: float = t_dist / half_tan
		var a_pt: Vector2 = cur_p - u_in * t_dist
		var b_pt: Vector2 = cur_p + u_out * t_dist
		var turn_sign: float = 1.0 if u_in.cross(u_out) > 0.0 else -1.0
		var center: Vector2 = a_pt + Geo.right_of(u_in) * (turn_sign * r_eff)
		var ang0: float = (a_pt - center).angle()
		var sweep: float = turn_sign * theta
		var arc_len: float = r_eff * theta
		var steps: int = maxi(6, int(ceil(arc_len / maxf(seg_len, 0.25))))
		leg_starts[i] = a_pt
		leg_ends[i] = b_pt
		arcs[i] = {
			"a": a_pt,
			"b": b_pt,
			"center": center,
			"r": r_eff,
			"ang0": ang0,
			"sweep": sweep,
			"steps": steps,
		}

	for i in range(n - 1):
		var ls: Vector2 = leg_ends[i]
		var le: Vector2 = leg_starts[i + 1]
		var leg_d: Vector2 = le - ls
		var leg_l: float = leg_d.length()
		var leg_u: Vector2 = (leg_d / leg_l) if leg_l > 0.0001 else ((cleaned[i + 1] - cleaned[i]).normalized())
		if leg_l > 0.01:
			var sub: int = maxi(1, int(ceil(leg_l / 2.0)))
			for k in sub + 1:
				if not out_pts.is_empty() and k == 0:
					continue
				out_pts.append(ls.lerp(le, float(k) / float(sub)))
				out_tans.append(leg_u)
		elif out_pts.is_empty():
			out_pts.append(ls)
			out_tans.append(leg_u)
		if arcs.has(i + 1):
			var ar: Dictionary = arcs[i + 1]
			var steps: int = int(ar.steps)
			var center: Vector2 = ar.center
			var r_eff: float = float(ar.r)
			var ang0: float = float(ar.ang0)
			var sweep: float = float(ar.sweep)
			var sign_s: float = 1.0 if sweep >= 0.0 else -1.0
			for s_idx in range(1, steps + 1):
				var frac: float = float(s_idx) / float(steps)
				var ang: float = ang0 + sweep * frac
				var pt: Vector2 = center + Vector2.from_angle(ang) * r_eff
				var rad_v := Vector2.from_angle(ang)
				var tang: Vector2 = Vector2(-rad_v.y * sign_s, rad_v.x * sign_s)
				out_pts.append(pt)
				out_tans.append(tang)

	var path = Path.from_points(out_pts)
	if out_tans.size() == out_pts.size():
		path.tangents.resize(out_tans.size())
		for idx in out_tans.size():
			path.tangents[idx] = out_tans[idx]
	var t_start: Vector2 = (cleaned[1] - cleaned[0]).normalized()
	var t_end: Vector2 = (cleaned[n - 1] - cleaned[n - 2]).normalized()
	path.set_end_tangents(t_start, t_end)
	return path


## Exact C1 circular-arc S-curve lateral displacement from 0.0 to `total_shift`
## across longitudinal span `u` in [0, ramp_len]. Uses a 45-degree diagonal middle
## segment when `total_shift` exceeds two 45-degree circular arcs of `arc_radius`,
## otherwise computes the exact smaller tangent arc angle fitting `ramp_len`.
static func s_curve_offset(u: float, total_shift: float, ramp_len: float, arc_radius: float = 6.2) -> float:
	if ramp_len <= 0.001 or total_shift <= 0.0001:
		return 0.0 if u <= 0.0 else total_shift
	if u <= 0.0:
		return 0.0
	if u >= ramp_len:
		return total_shift

	var max_alpha: float = PI * 0.25 # crisp 45 deg diagonal max slope
	var r: float = maxf(arc_radius, 0.5)
	var cos_45: float = cos(max_alpha)
	var sin_45: float = sin(max_alpha)
	var two_arc_dy_45: float = 2.0 * r * (1.0 - cos_45)
	var alpha: float
	var diag_dy: float
	var diag_dx: float

	if total_shift >= two_arc_dy_45:
		alpha = max_alpha
		diag_dy = total_shift - two_arc_dy_45
		diag_dx = diag_dy # tan(45 deg) == 1.0
		var need_x: float = 2.0 * r * sin_45 + diag_dx
		if need_x > ramp_len:
			# Scale down radius first so 45 deg diagonal stays clean, else fall back to pure double-arc
			var avail_for_arcs: float = ramp_len - total_shift # since diag_dx = total_shift - 2*r*(1-cos)
			var denom: float = 2.0 * (sin_45 - (1.0 - cos_45))
			var r_fit: float = avail_for_arcs / maxf(denom, 0.0001)
			if r_fit >= 1.2:
				r = r_fit
				diag_dy = maxf(0.0, total_shift - 2.0 * r * (1.0 - cos_45))
				diag_dx = diag_dy
			else:
				# Pure symmetric double circular arc fitting exact (ramp_len, total_shift)
				alpha = clampf(2.0 * atan2(total_shift, ramp_len), 0.01, PI * 0.45)
				r = total_shift / maxf(2.0 * (1.0 - cos(alpha)), 0.0001)
				diag_dy = 0.0
				diag_dx = 0.0
	else:
		# Shallow S-curve: pure double circular arc with tangent angle <= 45 deg
		alpha = clampf(acos(clampf(1.0 - total_shift / (2.0 * r), -1.0, 1.0)), 0.01, max_alpha)
		var need_x_s: float = 2.0 * r * sin(alpha)
		if need_x_s > ramp_len:
			alpha = clampf(2.0 * atan2(total_shift, ramp_len), 0.01, PI * 0.45)
			r = total_shift / maxf(2.0 * (1.0 - cos(alpha)), 0.0001)
		diag_dy = 0.0
		diag_dx = 0.0

	var arc_dx: float = r * sin(alpha)
	var arc_dy: float = r * (1.0 - cos(alpha))
	var actual_span: float = 2.0 * arc_dx + diag_dx
	# Center inside [0, ramp_len] when arcs+diagonal are shorter than ramp_len
	var pad: float = maxf(0.0, (ramp_len - actual_span) * 0.5)
	var x: float = u - pad
	if x <= 0.0:
		return 0.0
	if x >= actual_span:
		return total_shift
	if x < arc_dx:
		return r - sqrt(maxf(0.0, r * r - x * x))
	if x <= arc_dx + diag_dx:
		var m: float = tan(alpha)
		return arc_dy + (x - arc_dx) * m
	var xr: float = actual_span - x
	return total_shift - (r - sqrt(maxf(0.0, r * r - xr * xr)))


## Plateau envelope using exact C1 circular-arc 45-degree S-curve ramps on both ends.
static func s_curve_plateau(s: float, s0: float, s1: float, ramp: float, shift: float, arc_radius: float = 6.2) -> float:
	if s <= s0 or s >= s1 or shift <= 0.0001:
		return 0.0
	var span: float = s1 - s0
	var eff_ramp: float = minf(maxf(ramp, 2.0), span * 0.48)
	if s < s0 + eff_ramp:
		return s_curve_offset(s - s0, shift, eff_ramp, arc_radius)
	if s > s1 - eff_ramp:
		return s_curve_offset(s1 - s, shift, eff_ramp, arc_radius)
	return shift
