extends RefCounted
## Turns a map description (see data/maps/*.json) into intersections, lanes,
## roads and houses. Supports straight roads, smooth Bezier curves, wavy
## S-curve avenues, narrow half-width one-way arcs, park-split couplets, and
## seamless off-screen road tails.

const Geo = preload("res://sim/geo.gd")
const Path = preload("res://sim/path.gd")
const Intersection = preload("res://sim/intersection.gd")
const Lane = preload("res://sim/lane.gd")
const House = preload("res://sim/house.gd")

const MIN_ARM_ANGLE := deg_to_rad(60.0)
const CURVE_STEPS := 28


static func load_file(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


## Build a smooth wavy/curved centerline Path leaving `origin` along `d0`.
static func make_stub_center_path(origin: Vector2, d0: Vector2, playable_len: float, bend_deg: float, wave_amp: float = 0.0, offscreen_tail: float = 0.0) -> Dictionary:
	var d_start := d0.normalized()
	var safe_wave := clampf(wave_amp, -playable_len * 0.14, playable_len * 0.14)
	var is_curved := absf(bend_deg) > 0.5 or absf(safe_wave) > 0.2 or offscreen_tail > 0.5

	if not is_curved:
		var p_b_s := origin + d_start * playable_len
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

	var d_end := d_start.rotated(deg_to_rad(bend_deg)).normalized()
	var ctrl := origin + d_start * (playable_len * 0.52)
	var expand_pos := (ctrl + d_end * (playable_len * 0.48)) if absf(bend_deg) > 0.5 else (origin + d_start * playable_len)

	var play_pts: Array = []
	var steps := 20
	for i in steps + 1:
		var t := float(i) / float(steps)
		var base_p: Vector2
		var base_t: Vector2
		if absf(bend_deg) > 0.5:
			base_p = origin.lerp(ctrl, t).lerp(ctrl.lerp(expand_pos, t), t)
			var raw_t := (ctrl - origin).lerp(expand_pos - ctrl, t)
			base_t = raw_t.normalized() if raw_t.length_squared() > 0.0001 else d_start
		else:
			base_p = origin.lerp(expand_pos, t)
			base_t = d_start
		if absf(safe_wave) > 0.2:
			var lat := safe_wave * sin(TAU * t) * sin(PI * t)
			base_p += Geo.right_of(base_t) * lat
		play_pts.append(base_p)

	var play_path = Path.from_points(play_pts)
	var expand_s: float = play_path.length
	var all_pts: Array = play_pts.duplicate()

	if offscreen_tail > 0.5:
		var tail_d1 := d_end.rotated(deg_to_rad(bend_deg * 0.25)).normalized()
		var tail_ctrl := expand_pos + d_end * (offscreen_tail * 0.52)
		var tail_end := tail_ctrl + tail_d1 * (offscreen_tail * 0.48)
		var tail_steps := 10
		for i in range(1, tail_steps + 1):
			var t := float(i) / float(tail_steps)
			var tp := expand_pos.lerp(tail_ctrl, t).lerp(tail_ctrl.lerp(tail_end, t), t)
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
	var chord := p_b - p_a
	var d_chord := chord.normalized() if chord.length_squared() > 0.0001 else Vector2.RIGHT
	var ctrl := (p_a + p_b) * 0.5 + Geo.right_of(d_chord) * bow
	var cp = Path.from_bezier(p_a, ctrl, p_b, steps)
	var d_a := (ctrl - p_a).normalized()
	var d_b := (ctrl - p_b).normalized() # outward direction from node b toward curve
	return {"path": cp, "ctrl": ctrl, "d_a": d_a, "d_b": d_b}


## Build a bold sweeping cubic Bezier scenic loop connecting `p_a` -> `p_b` with
## explicit open-flank arm tangents (`d_a`, `d_b` outward from nodes a & b) and
## an optional C1-preserving S-wave meander in the middle.
static func make_scenic_loop_path(p_a: Vector2, p_b: Vector2, d_a: Vector2, d_b: Vector2, handle_a: float, handle_b: float, wave_amp: float = 0.0, steps: int = 28) -> Dictionary:
	var ua := d_a.normalized()
	var ub := d_b.normalized()
	var c1 := p_a + ua * handle_a
	var c2 := p_b + ub * handle_b
	var pts: Array = []
	for i in steps + 1:
		var t := float(i) / float(steps)
		var it := 1.0 - t
		var p := it * it * it * p_a + 3.0 * it * it * t * c1 + 3.0 * it * t * t * c2 + t * t * t * p_b
		var tang := 3.0 * it * it * (c1 - p_a) + 6.0 * it * t * (c2 - c1) + 3.0 * t * t * (p_b - c2)
		var td := tang.normalized() if tang.length_squared() > 0.0001 else (p_b - p_a).normalized()
		if absf(wave_amp) > 0.05:
			var env := sin(PI * t)
			p += Geo.right_of(td) * (wave_amp * sin(TAU * t) * env * env)
		pts.append(p)
	var cp = Path.from_points(pts)
	cp.set_end_tangents(ua, -ub)
	return {"path": cp, "d_a": ua, "d_b": ub}


## Resample existing `ab` and `ba` lanes parallel to `center_path`, snapped cleanly to arm endpoints
## with exact C1 endpoint tangents matching the intersection arms.
static func resample_curved_lanes(ab, ba, center_path, arm_a, arm_b, lw: float, half_a: float, half_b: float) -> void:
	var s_start: float = half_a
	var s_end: float = float(center_path.length) - (half_b if arm_b != null else 0.0)
	if s_end <= s_start + 0.5:
		s_end = s_start + 0.5
	var ab_pts: Array = []
	var ba_pts: Array = []
	for i in CURVE_STEPS + 1:
		var s := lerpf(s_start, s_end, float(i) / float(CURVE_STEPS))
		var pose: Dictionary = center_path.pose(s)
		var rgt: Vector2 = Geo.right_of(pose.heading)
		ab_pts.append(pose.pos + rgt * (lw / 2.0))
		ba_pts.push_front(pose.pos - rgt * (lw / 2.0))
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


## Build a centered half-width one-way lane along `center_path` from `arm_a` to `arm_b`.
## `ba` is kept non-null and permanently closed (`one_way_closed = true`).
static func build_narrow_lane(ab, ba, center_path, arm_a, arm_b, half_a: float, half_b: float) -> void:
	var s_start: float = half_a
	var s_end: float = float(center_path.length) - half_b
	if s_end <= s_start + 0.5:
		s_end = s_start + 0.5
	var ab_pts: Array = []
	var ba_pts: Array = []
	for i in CURVE_STEPS + 1:
		var s := lerpf(s_start, s_end, float(i) / float(CURVE_STEPS))
		var pt: Vector2 = center_path.pose(s).pos
		ab_pts.append(pt)
		ba_pts.push_front(pt)
	ab_pts[0] = arm_a.out_point
	ab_pts[ab_pts.size() - 1] = arm_b.in_point
	ba_pts[0] = arm_b.out_point
	ba_pts[ba_pts.size() - 1] = arm_a.in_point
	var ab_path = Path.from_points(ab_pts)
	var ba_path = Path.from_points(ba_pts)
	ab_path.set_end_tangents(arm_a.dir, -arm_b.dir)
	ba_path.set_end_tangents(arm_b.dir, -arm_a.dir)
	ab.setup_path(ab_path)
	ba.setup_path(ba_path)
	ba.one_way_closed = true


## Returns {intersections, lanes, roads, houses, park_islands}.
static func build(map: Dictionary, tuning) -> Dictionary:
	var nodes: Array = []
	var by_name := {}
	for i in map.nodes.size():
		var nd: Dictionary = map.nodes[i]
		var n = Intersection.new(i, str(nd.id), Vector2(nd.pos[0], nd.pos[1]))
		nodes.append(n)
		by_name[n.name] = n

	var road_defs: Array = map.roads
	var road_dirs: Array = []
	var road_meta: Array = []
	var incident := {} # node id -> [{road, dir, one_way}]
	for i in road_defs.size():
		var r: Dictionary = road_defs[i]
		var a = by_name[str(r.a)]
		var b = null
		var d: Vector2
		var d_end_out: Vector2 = Vector2.ZERO
		var bow := float(r.get("bow", 0.0))
		var narrow := bool(r.get("narrow", false))
		var bow_info := {}
		if r.has("b"):
			b = by_name[str(r.b)]
			if absf(bow) > 0.2:
				bow_info = make_bow_path(a.pos, b.pos, bow, 24)
				d = bow_info.d_a
				d_end_out = bow_info.d_b
			else:
				d = (b.pos - a.pos).normalized()
				d_end_out = -d
		else:
			d = Vector2.from_angle(deg_to_rad(float(r.angle)))
		road_dirs.append(d)
		road_meta.append({"bow_info": bow_info, "narrow": narrow, "bow": bow})
		var ow_a := 1 if (narrow and b != null) else 0
		var ow_b := -1 if (narrow and b != null) else 0
		_add_incident(incident, a.id, i, d, ow_a)
		if b != null:
			_add_incident(incident, b.id, i, d_end_out, ow_b)

	var arm_of := {} # "node:road" -> arm index
	for n in nodes:
		var list: Array = incident.get(n.id, [])
		list.sort_custom(func(x, y): return _arm_angle(x.dir) < _arm_angle(y.dir))
		for k in list.size():
			n.add_arm(list[k].dir, int(list[k].one_way))
			arm_of["%d:%d" % [n.id, list[k].road]] = k
		n.finalize(tuning.box_size, tuning.clearance_time)

	var lanes: Array = []
	var roads: Array = []
	var lw: float = tuning.box_size / 2.0
	for i in road_defs.size():
		var r: Dictionary = road_defs[i]
		var meta: Dictionary = road_meta[i]
		var narrow: bool = bool(meta.narrow)
		var bow_info: Dictionary = meta.bow_info
		var a = by_name[str(r.a)]
		var d: Vector2 = road_dirs[i]
		var arm_a = a.arms[arm_of["%d:%d" % [a.id, i]]]
		var ab
		var ba
		var b = null
		var p_b: Vector2
		var end_dir: Vector2 = d
		var expand_pos: Vector2
		var expand_s: float
		var offscreen_tail := 0.0
		var is_curved := false
		var center_path
		if r.has("b"):
			b = by_name[str(r.b)]
			var arm_b = b.arms[arm_of["%d:%d" % [b.id, i]]]
			p_b = b.pos
			expand_pos = p_b
			if not bow_info.is_empty():
				center_path = bow_info.path
				is_curved = true
				end_dir = -bow_info.d_b
			else:
				center_path = Path.from_points([a.pos, p_b])
			expand_s = float(center_path.length)
			if narrow:
				ab = Lane.new()
				ab.id = lanes.size()
				lanes.append(ab)
				ba = Lane.new()
				ba.id = lanes.size()
				lanes.append(ba)
				build_narrow_lane(ab, ba, center_path, arm_a, arm_b, a.half, b.half)
			elif is_curved:
				ab = Lane.new()
				ab.id = lanes.size()
				lanes.append(ab)
				ba = Lane.new()
				ba.id = lanes.size()
				lanes.append(ba)
				resample_curved_lanes(ab, ba, center_path, arm_a, arm_b, lw, a.half, b.half)
			else:
				ab = _lane(lanes, arm_a.out_point, arm_b.in_point)
				ba = _lane(lanes, arm_b.out_point, arm_a.in_point)
			ab.to_node = b
			ab.to_arm = arm_b.index
			ba.from_node = b
			ba.from_arm = arm_b.index
			arm_b.in_lane = ab
			arm_b.out_lane = ba
		else:
			var bend := float(r.get("bend", 0.0))
			var wave := float(r.get("wave", 0.0))
			offscreen_tail = float(r.get("offscreen_tail", 0.0))
			var info := make_stub_center_path(a.pos, d, float(r.length), bend, wave, offscreen_tail)
			center_path = info.path
			p_b = info.p_b
			end_dir = info.end_dir
			expand_pos = info.expand_pos
			expand_s = float(info.expand_s)
			is_curved = bool(info.is_curved)
			if is_curved or offscreen_tail > 0.5:
				ab = Lane.new()
				ab.id = lanes.size()
				lanes.append(ab)
				ba = Lane.new()
				ba.id = lanes.size()
				lanes.append(ba)
				resample_curved_lanes(ab, ba, center_path, arm_a, null, lw, a.half, 0.0)
			else:
				ab = _lane(lanes, arm_a.out_point, p_b + Geo.right_of(d) * lw / 2.0)
				ba = _lane(lanes, p_b + Geo.right_of(-d) * lw / 2.0, arm_a.in_point)
		ab.from_node = a
		ab.from_arm = arm_a.index
		ba.to_node = a
		ba.to_arm = arm_a.index
		arm_a.out_lane = ab
		arm_a.in_lane = ba
		ab.opposite = ba
		ba.opposite = ab
		roads.append({
			"index": i,
			"a": a,
			"b": b,
			"p_a": a.pos,
			"p_b": p_b,
			"dir": d,
			"end_dir": end_dir,
			"expand_pos": expand_pos,
			"expand_s": expand_s,
			"offscreen_tail": offscreen_tail,
			"is_curved": is_curved,
			"narrow": narrow,
			"center_path": center_path,
			"center_pts": center_path.points,
			"lane_ab": ab,
			"lane_ba": ba,
		})

	var houses: Array = []
	for h in map.get("houses", []):
		var road: Dictionary = roads[int(h.road)]
		var lane = road.lane_ab if h.lane == "ab" else road.lane_ba
		var at_s: float
		if h.has("from_a"):
			var offset_a: float = float(h.from_a) - float(road.a.half)
			if h.lane == "ab":
				at_s = clampf(offset_a, 4.0, lane.length - 4.0)
			else:
				at_s = clampf(lane.length - offset_a, 4.0, lane.length - 4.0)
		else:
			at_s = float(h.at)
		var residents := int(h.get("residents", tuning.house_residents))
		var kind: String = str(h.get("kind", "house"))
		var cap: int = int(h.get("capacity", 4))
		houses.append(House.new(houses.size(), lane, at_s, residents, kind, cap))

	var islands: Array = []
	for isl in map.get("park_islands", []):
		var pp: Array = isl.get("pos", [0.0, 0.0])
		islands.append({"pos": Vector2(float(pp[0]), float(pp[1])), "r": float(isl.get("r", 4.2))})

	return {"intersections": nodes, "lanes": lanes, "roads": roads, "houses": houses, "park_islands": islands}


## Human-readable problems with a built network; empty if it is sound.
static func validate(net: Dictionary) -> Array:
	var problems: Array = []
	for n in net.intersections:
		if n.arms.size() < 2:
			problems.append("intersection %s has fewer than 2 arms" % n.name)
		for i in n.arms.size():
			var aa = n.arms[i]
			var ab = n.arms[(i + 1) % n.arms.size()]
			var min_ang: float = deg_to_rad(28.0) if (aa.one_way != 0 or ab.one_way != 0) else MIN_ARM_ANGLE
			if n.arms.size() > 1 and absf(aa.dir.angle_to(ab.dir)) < min_ang:
				problems.append("intersection %s arms %d and %d are too close" % [n.name, i, (i + 1) % n.arms.size()])
	for lane in net.lanes:
		if not lane.one_way_closed and lane.length < 8.0:
			problems.append("lane %d is too short (%.1f)" % [lane.id, lane.length])
	for h in net.houses:
		if h.lane_s < 3.0 or h.lane_s > h.lane.length - 3.0:
			problems.append("house %d is too close to a road end" % h.id)
	return problems


static func _arm_angle(dir: Vector2) -> float:
	return Geo.arm_angle(dir)


static func _add_incident(incident: Dictionary, node_id: int, road: int, dir: Vector2, one_way: int = 0) -> void:
	if not incident.has(node_id):
		incident[node_id] = []
	incident[node_id].append({"road": road, "dir": dir, "one_way": one_way})


static func _lane(lanes: Array, start: Vector2, end: Vector2):
	var lane = Lane.new()
	lane.id = lanes.size()
	lane.setup(start, end)
	lanes.append(lane)
	return lane
