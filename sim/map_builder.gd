extends RefCounted
## Turns a map description (see data/maps/*.json or procedural Lane-First specs)
## into intersections, first-class directed lanes, corridors, buildings, and
## park features. Supports straight roads, curved/wavy avenues, C2 smooth
## mid-corridor splits, standalone 1-way ramps/carriageways, elevated bridge
## spans, linked divided-boulevard crossings, and dual-side island courtyards.

const Geo = preload("res://sim/geo.gd")
const Path = preload("res://sim/path.gd")
const CityGrid = preload("res://sim/city_grid.gd")
const RoadGeometry = preload("res://sim/road_geometry.gd")
const Intersection = preload("res://sim/intersection.gd")
const Lane = preload("res://sim/lane.gd")
const House = preload("res://sim/house.gd")

const MIN_ARM_ANGLE := deg_to_rad(60.0)


static func load_file(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


## Forwarded to RoadGeometry for backwards compatibility.
static func make_stub_center_path(origin: Vector2, d0: Vector2, playable_len: float, bend_deg: float, wave_amp: float = 0.0, offscreen_tail: float = 0.0) -> Dictionary:
	return RoadGeometry.make_stub_center_path(origin, d0, playable_len, bend_deg, wave_amp, offscreen_tail)


static func make_bow_path(p_a: Vector2, p_b: Vector2, bow: float, steps: int = 24) -> Dictionary:
	return RoadGeometry.make_bow_path(p_a, p_b, bow, steps)


static func resample_curved_lanes(ab, ba, center_path, arm_a, arm_b, lw: float, half_a: float, half_b: float, splits: Array = []) -> Array:
	return RoadGeometry.build_corridor_lanes(ab, ba, center_path, arm_a, arm_b, lw, half_a, half_b, splits)


## Returns {intersections, lanes, roads, houses, park_features}.
static func build(map: Dictionary, tuning) -> Dictionary:
	var nodes: Array = []
	var by_name: Dictionary = {}
	var node_defs: Array = map.nodes
	for i in node_defs.size():
		var nd: Dictionary = node_defs[i]
		var n = Intersection.new(i, str(nd.id), Vector2(float(nd.pos[0]), float(nd.pos[1])))
		if str(nd.get("control", "")) == "merge":
			n.force_control = Intersection.Ctl.MERGE
		nodes.append(n)
		by_name[n.name] = n

	# Link divided-boulevard crossing partners before finalize()
	for i in node_defs.size():
		var nd: Dictionary = node_defs[i]
		if nd.has("linked_to"):
			var partner_name: String = str(nd.linked_to)
			if by_name.has(partner_name):
				nodes[i].linked_partner = by_name[partner_name]
				nodes[i].is_link_secondary = str(nd.get("link_role", "primary")) == "secondary"

	var road_defs: Array = map.roads
	var road_dirs: Array = []
	var road_meta: Array = []
	var incident: Dictionary = {} # node id -> [{road, dir, one_way, is_median}]
	for i in road_defs.size():
		var r: Dictionary = road_defs[i]
		var a = by_name[str(r.a)]
		var b = null
		var d: Vector2 = Vector2.RIGHT
		var d_end_out: Vector2 = Vector2.ZERO
		var bow: float = float(r.get("bow", 0.0))
		var one_way: bool = bool(r.get("one_way", false))
		var entry_only: bool = bool(r.get("entry_only", false))
		var exit_only: bool = bool(r.get("exit_only", false))
		var divided_part: bool = bool(r.get("divided_part", false))
		var median_bridge: bool = bool(r.get("median_bridge", false))
		var custom_path = null
		var bow_info: Dictionary = {}
		var is_cubic: bool = false

		if r.has("b"):
			b = by_name[str(r.b)]
			if r.has("waypoints"):
				var arc_r: float = float(r.get("arc_radius", 5.8))
				custom_path = RoadGeometry.make_grid_waypoints_path(r.waypoints, arc_r)
				d = custom_path.pose(0.0).heading
				d_end_out = -custom_path.pose(custom_path.length).heading
			elif r.has("world_waypoints"):
				var wpts_arr: Array = []
				for wpt in r.world_waypoints:
					wpts_arr.append(Vector2(float(wpt[0]), float(wpt[1])))
				var w_arc_r: float = float(r.get("arc_radius", 5.8))
				custom_path = CityGrid.build_arc_path(wpts_arr, w_arc_r, 0.65)
				d = custom_path.pose(0.0).heading
				d_end_out = -custom_path.pose(custom_path.length).heading
			elif r.has("points"):
				var pts_arr: Array = []
				for pt in r.points:
					pts_arr.append(Vector2(float(pt[0]), float(pt[1])))
				custom_path = Path.from_points(pts_arr)
				d = custom_path.pose(0.0).heading
				d_end_out = -custom_path.pose(custom_path.length).heading
			elif r.has("cubic"):
				var cu: Dictionary = r.cubic
				var da: Vector2 = Vector2(float(cu.d_a[0]), float(cu.d_a[1])).normalized()
				var db: Vector2 = Vector2(float(cu.d_b[0]), float(cu.d_b[1])).normalized()
				var ha: float = float(cu.get("ha", 18.0))
				var hb: float = float(cu.get("hb", 18.0))
				var bp: Dictionary = RoadGeometry.make_bypass_path(a.pos, da, b.pos, db, ha, hb, 28)
				custom_path = bp.path
				d = bp.d_a
				d_end_out = bp.d_b_out
				is_cubic = true
			elif absf(bow) > 0.2:
				bow_info = RoadGeometry.make_bow_path(a.pos, b.pos, bow, 24)
				d = bow_info.d_a
				d_end_out = bow_info.d_b
			else:
				d = (b.pos - a.pos).normalized()
				d_end_out = -d
		else:
			d = Vector2.from_angle(deg_to_rad(float(r.angle)))

		road_dirs.append(d)
		road_meta.append({
			"bow_info": bow_info,
			"custom_path": custom_path,
			"is_cubic": is_cubic,
			"one_way": one_way,
			"entry_only": entry_only,
			"exit_only": exit_only,
			"divided_part": divided_part,
			"median_bridge": median_bridge,
		})
		var ow_a: int = 0
		var ow_b: int = 0
		if one_way:
			if b != null:
				ow_a = 1
				ow_b = -1
			elif entry_only:
				ow_a = -1
			else:
				ow_a = 1
		_add_incident(incident, a.id, i, d, ow_a, median_bridge)
		if b != null:
			_add_incident(incident, b.id, i, d_end_out, ow_b, median_bridge)

	var arm_of: Dictionary = {} # "node:road" -> arm index
	for n in nodes:
		var list: Array = incident.get(n.id, [])
		list.sort_custom(func(x, y): return _arm_angle(x.dir) < _arm_angle(y.dir))
		for k in list.size():
			n.add_arm(list[k].dir, int(list[k].one_way), bool(list[k].is_median))
			arm_of["%d:%d" % [n.id, list[k].road]] = k
		n.finalize(tuning.box_size, tuning.clearance_time)

	var lanes: Array = []
	var roads: Array = []
	var park_features: Array = []
	var lw: float = tuning.box_size / 2.0

	for i in road_defs.size():
		var r: Dictionary = road_defs[i]
		var meta: Dictionary = road_meta[i]
		var one_way: bool = bool(meta.one_way)
		var entry_only: bool = bool(meta.entry_only)
		var median_bridge: bool = bool(meta.median_bridge)
		var splits: Array = r.get("splits", [])
		var bow_info: Dictionary = meta.bow_info
		var custom_path = meta.custom_path
		var a = by_name[str(r.a)]
		var d: Vector2 = road_dirs[i]
		var arm_a = a.arms[arm_of["%d:%d" % [a.id, i]]]
		var ab = null
		var ba = null
		var b = null
		var p_b: Vector2 = Vector2.ZERO
		var end_dir: Vector2 = d
		var expand_pos: Vector2 = Vector2.ZERO
		var expand_s: float = 0.0
		var offscreen_tail: float = 0.0
		var is_curved: bool = false
		var center_path = null
		var split_islands: Array = []

		if r.has("b"):
			b = by_name[str(r.b)]
			var arm_b = b.arms[arm_of["%d:%d" % [b.id, i]]]
			p_b = b.pos
			expand_pos = p_b
			if custom_path != null:
				center_path = custom_path
				is_curved = true
				end_dir = custom_path.pose(custom_path.length).heading
			elif not bow_info.is_empty():
				center_path = bow_info.path
				is_curved = true
				end_dir = -bow_info.d_b
			else:
				center_path = Path.from_points([a.pos, p_b])
			expand_s = float(center_path.length)
			if one_way:
				ab = Lane.new()
				ab.id = lanes.size()
				ab.corridor_id = i
				ab.is_standalone = true
				lanes.append(ab)
				RoadGeometry.build_single_lane(ab, center_path, arm_a, arm_b, a.half, b.half)
				ab.from_node = a
				ab.from_arm = arm_a.index
				ab.to_node = b
				ab.to_arm = arm_b.index
				arm_a.out_lane = ab
				arm_b.in_lane = ab
			else:
				if is_curved or not splits.is_empty():
					ab = Lane.new()
					ab.id = lanes.size()
					ab.corridor_id = i
					lanes.append(ab)
					ba = Lane.new()
					ba.id = lanes.size()
					ba.corridor_id = i
					lanes.append(ba)
					split_islands = RoadGeometry.build_corridor_lanes(ab, ba, center_path, arm_a, arm_b, lw, a.half, b.half, splits)
				else:
					ab = _lane(lanes, arm_a.out_point, arm_b.in_point)
					ba = _lane(lanes, arm_b.out_point, arm_a.in_point)
					ab.corridor_id = i
					ba.corridor_id = i
				ab.from_node = a
				ab.from_arm = arm_a.index
				ab.to_node = b
				ab.to_arm = arm_b.index
				ba.from_node = b
				ba.from_arm = arm_b.index
				ba.to_node = a
				ba.to_arm = arm_a.index
				ab.opposite = ba
				ba.opposite = ab
				arm_a.out_lane = ab
				arm_a.in_lane = ba
				arm_b.in_lane = ab
				arm_b.out_lane = ba
				if median_bridge:
					ab.is_median_bridge = true
					ba.is_median_bridge = true
					a.median_lanes.append(ab)
					a.median_lanes.append(ba)
					b.median_lanes.append(ab)
					b.median_lanes.append(ba)
		else:
			var bend: float = float(r.get("bend", 0.0))
			var wave: float = float(r.get("wave", 0.0))
			offscreen_tail = float(r.get("offscreen_tail", 0.0))
			var info: Dictionary = RoadGeometry.make_stub_center_path(a.pos, d, float(r.length), bend, wave, offscreen_tail)
			center_path = info.path
			p_b = info.p_b
			end_dir = info.end_dir
			expand_pos = info.expand_pos
			expand_s = float(info.expand_s)
			is_curved = bool(info.is_curved)
			if one_way:
				ab = Lane.new()
				ab.id = lanes.size()
				ab.corridor_id = i
				ab.is_standalone = true
				lanes.append(ab)
				if entry_only:
					# Inbound 1-way stub: traffic travels FROM outer p_b INTO arm_a.in_point
					var rev_pts: Array = []
					for k in range(center_path.points.size() - 1, -1, -1):
						rev_pts.append(center_path.points[k])
					var rev_cp = Path.from_points(rev_pts)
					rev_cp.set_end_tangents(-end_dir, -d)
					RoadGeometry.build_single_lane(ab, rev_cp, null, arm_a, 0.0, a.half)
					ab.from_node = null
					ab.to_node = a
					ab.to_arm = arm_a.index
					arm_a.in_lane = ab
				else:
					RoadGeometry.build_single_lane(ab, center_path, arm_a, null, a.half, 0.0)
					ab.from_node = a
					ab.from_arm = arm_a.index
					ab.to_node = null
					arm_a.out_lane = ab
			else:
				if is_curved or offscreen_tail > 0.5 or not splits.is_empty():
					ab = Lane.new()
					ab.id = lanes.size()
					ab.corridor_id = i
					lanes.append(ab)
					ba = Lane.new()
					ba.id = lanes.size()
					ba.corridor_id = i
					lanes.append(ba)
					split_islands = RoadGeometry.build_corridor_lanes(ab, ba, center_path, arm_a, null, lw, a.half, 0.0, splits)
				else:
					ab = _lane(lanes, arm_a.out_point, p_b + Geo.right_of(d) * lw / 2.0)
					ba = _lane(lanes, p_b + Geo.right_of(-d) * lw / 2.0, arm_a.in_point)
					ab.corridor_id = i
					ba.corridor_id = i
				ab.from_node = a
				ab.from_arm = arm_a.index
				ba.to_node = a
				ba.to_arm = arm_a.index
				arm_a.out_lane = ab
				arm_a.in_lane = ba
				ab.opposite = ba
				ba.opposite = ab

		if r.has("bridge_spans") and ab != null:
			var bspans: Array = r.bridge_spans
			for sp in bspans:
				var bs0: float = float(sp.get("s0", 0.0))
				var bs1: float = float(sp.get("s1", 0.0))
				ab.bridge_spans.append({"s0": clampf(bs0, 0.0, ab.length), "s1": clampf(bs1, 0.0, ab.length)})
				if ba != null:
					var rs0: float = clampf(ba.length - bs1, 0.0, ba.length)
					var rs1: float = clampf(ba.length - bs0, 0.0, ba.length)
					ba.bridge_spans.append({"s0": rs0, "s1": rs1})

		var r_lanes: Array = [ab] if ba == null else [ab, ba]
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
			"one_way": one_way,
			"entry_only": entry_only,
			"divided_part": bool(meta.divided_part),
			"median_bridge": median_bridge,
			"splits": splits,
			"split_islands": split_islands,
			"center_path": center_path,
			"center_pts": center_path.points,
			"lane_ab": ab,
			"lane_ba": ba,
			"lanes": r_lanes,
		})

		for isl in split_islands:
			if str(isl.kind) == "park":
				park_features.append({
					"pos": isl.pos,
					"dir": isl.dir,
					"rx": float(isl.rx),
					"ry": float(isl.ry),
					"style": str(isl.style),
				})

	var houses: Array = []
	for h in map.get("houses", []):
		var kind: String = str(h.get("kind", "house"))
		var cap: int = int(h.get("capacity", 4))
		var residents: int = int(h.get("residents", tuning.house_residents))
		if bool(h.get("is_island", false)):
			var hr_idx: int = int(h.get("home_road", h.get("road", 0)))
			var er_idx: int = int(h.get("exit_road", hr_idx))
			var h_road: Dictionary = roads[hr_idx]
			var e_road: Dictionary = roads[er_idx]
			var h_lane = h_road.lane_ab if str(h.get("home_lane", "ab")) == "ab" else h_road.lane_ba
			var e_lane = e_road.lane_ab if str(h.get("exit_lane", "ba")) == "ab" else e_road.lane_ba
			var ip_arr: Array = h.get("island_pos", [0.0, 0.0])
			var id_arr: Array = h.get("island_dir", [1.0, 0.0])
			var ip: Vector2 = Vector2(float(ip_arr[0]), float(ip_arr[1]))
			var idir: Vector2 = Vector2(float(id_arr[0]), float(id_arr[1]))
			if h.has("use_split_island"):
				var sr: Dictionary = roads[int(h.use_split_island)]
				var sis: Array = sr.get("split_islands", [])
				if not sis.is_empty():
					var si: Dictionary = sis[0]
					ip = si.pos
					idir = si.dir
			var h_s: float = clampf(float(h_lane.closest_s(ip).s), 4.0, maxf(4.0, h_lane.length - 4.0))
			var e_s: float = clampf(float(e_lane.closest_s(ip).s), 4.0, maxf(4.0, e_lane.length - 4.0))
			var isl_info: Dictionary = {
				"pos": ip,
				"dir": idir,
				"home_lane": h_lane,
				"home_s": h_s,
				"exit_lane": e_lane,
				"exit_s": e_s,
			}
			houses.append(House.new(houses.size(), e_lane, e_s, residents, kind, cap, isl_info))
		else:
			var road: Dictionary = roads[int(h.road)]
			var lane = road.lane_ab if str(h.lane) == "ab" else road.lane_ba
			if lane == null:
				lane = road.lane_ab
			var at_s: float
			if h.has("from_a"):
				var offset_a: float = float(h.from_a) - float(road.a.half)
				if str(h.lane) == "ab":
					at_s = clampf(offset_a, 4.0, maxf(4.0, lane.length - 4.0))
				else:
					at_s = clampf(lane.length - offset_a, 4.0, maxf(4.0, lane.length - 4.0))
			else:
				at_s = float(h.at)
			houses.append(House.new(houses.size(), lane, at_s, residents, kind, cap))

	for pf in map.get("park_features", []):
		var pp: Array = pf.get("pos", [0.0, 0.0])
		var pd: Array = pf.get("dir", [0.0, 1.0])
		park_features.append({
			"pos": Vector2(float(pp[0]), float(pp[1])),
			"dir": Vector2(float(pd[0]), float(pd[1])).normalized(),
			"rx": float(pf.get("rx", pf.get("r", 3.6))),
			"ry": float(pf.get("ry", pf.get("r", 3.6))),
			"style": str(pf.get("style", "pond")),
		})
	for isl in map.get("park_islands", []):
		var pp: Array = isl.get("pos", [0.0, 0.0])
		var r_val: float = float(isl.get("r", 4.2))
		park_features.append({
			"pos": Vector2(float(pp[0]), float(pp[1])),
			"dir": Vector2(0.0, 1.0),
			"rx": r_val,
			"ry": r_val,
			"style": "pond",
		})

	return {"intersections": nodes, "lanes": lanes, "roads": roads, "houses": houses, "park_features": park_features}


## Human-readable problems with a built network; empty if it is sound.
static func validate(net: Dictionary) -> Array:
	var problems: Array = []
	for n in net.intersections:
		if n.arms.size() < 2:
			problems.append("intersection %s has fewer than 2 arms" % n.name)
		for i in n.arms.size():
			var aa = n.arms[i]
			var ab = n.arms[(i + 1) % n.arms.size()]
			var min_ang: float = MIN_ARM_ANGLE
			if n.is_free_fork():
				min_ang = deg_to_rad(24.0)
			elif aa.one_way != 0 or ab.one_way != 0:
				min_ang = deg_to_rad(43.0)
			if n.arms.size() > 1 and absf(aa.dir.angle_to(ab.dir)) < min_ang:
				problems.append("intersection %s arms %d and %d are too close (%.1f deg)" % [n.name, i, (i + 1) % n.arms.size(), rad_to_deg(absf(aa.dir.angle_to(ab.dir)))])
		if n.linked_partner != null:
			if n.linked_partner.linked_partner != n:
				problems.append("intersection %s link partner mismatch" % n.name)
			if n.light.phases.size() != 2:
				problems.append("linked intersection %s expected 2 phases, got %d" % [n.name, n.light.phases.size()])
			if n.median_lanes.is_empty():
				problems.append("linked intersection %s has no median lanes" % n.name)
	for lane in net.lanes:
		if not lane.one_way_closed and lane.length < 8.0:
			problems.append("lane %d is too short (%.1f)" % [lane.id, lane.length])
	for h in net.houses:
		if h.lane_s < 3.0 or h.lane_s > h.lane.length - 3.0:
			problems.append("house %d exit s=%.1f out of bounds (len=%.1f)" % [h.id, h.lane_s, h.lane.length])
		if h.home_s < 3.0 or h.home_s > h.home_lane.length - 3.0:
			problems.append("house %d home s=%.1f out of bounds (len=%.1f)" % [h.id, h.home_s, h.home_lane.length])
	return problems


static func _arm_angle(dir: Vector2) -> float:
	return Geo.arm_angle(dir)


static func _add_incident(incident: Dictionary, node_id: int, road: int, dir: Vector2, one_way: int = 0, is_median: bool = false) -> void:
	if not incident.has(node_id):
		incident[node_id] = []
	incident[node_id].append({"road": road, "dir": dir, "one_way": one_way, "is_median": is_median})


static func _lane(lanes: Array, start: Vector2, end: Vector2):
	var lane = Lane.new()
	lane.id = lanes.size()
	lane.setup(start, end)
	lanes.append(lane)
	return lane
