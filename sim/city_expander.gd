extends RefCounted
## Unified Lane-First "Split & Snap" procedural town generator and Curated
## Diorama wave expander for Traffix v2.5.
##
## Every seed opens with 1 tappable light and 1 signature pathway motif:
##   Motif 0 — Park & Pond Split Boulevard (C2 smooth split, zero fake nodes)
##   Motif 1 — Island Courtyard Boulevard (dual-side drive-through P-lot/shop)
##   Motif 2 — Divided Boulevard Crossing (1 linked light, outer heads only)
##   Motif 3 — Free-Flow Bypass / Overpass Starter (zipper merge + optional bridge)
##
## Even waves (2, 4, 6) grow a new staggered junction inside the portrait spine
## (up to MAX_TAPPABLE = 4). Odd waves (3, 5, 7) weave a zero-extra-light pathway
## (bypass ramp, overpass bridge, park split, or island courtyard) while keeping
## total special features <= MAX_FEATURES for clean miniature readability.

const Intersection = preload("res://sim/intersection.gd")
const MapBuilder = preload("res://sim/map_builder.gd")
const RoadGeometry = preload("res://sim/road_geometry.gd")
const Path = preload("res://sim/path.gd")
const Lane = preload("res://sim/lane.gd")
const House = preload("res://sim/house.gd")
const Geo = preload("res://sim/geo.gd")

const MAX_TAPPABLE := 4
const MAX_FEATURES := 4
const OFFSCREEN_TAIL := 42.0
const EXPAND_X_LIMIT := 24.0
const EXPAND_Y_LIMIT := 102.0
const MIN_ARM_ANGLE := deg_to_rad(65.0)
const DIVIDED_HALF_W := 7.4 # center-to-center half-width (total 14.8 -> median_bridge len ~8.4)


static func tappable_count(world) -> int:
	var count := 0
	for n in world.intersections:
		if n.is_tappable() and not n.is_link_secondary:
			count += 1
	return count


static func special_feature_count(world) -> int:
	var count := 0
	var seen_links: Dictionary = {}
	for n in world.intersections:
		if n.linked_partner != null and not n.is_link_secondary:
			if not seen_links.has(n.id):
				seen_links[n.id] = true
				count += 1
	for r in world.roads:
		var rlanes: Array = r.get("lanes", [])
		if not r.get("splits", []).is_empty():
			count += 1
		elif rlanes.any(func(l): return l != null and l.has_bridge()):
			count += 1
		elif bool(r.get("one_way", false)) and not bool(r.get("divided_part", false)):
			count += 1
	return count


static func initial_map(seed_value: int = 1) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value * 7919 + 101
	var motif: int = posmod(seed_value, 4)
	var lot_cap: int = 3 + posmod(seed_value, 3) # variable 3..5 stalls
	match motif:
		0:
			return _build_park_split_starter(seed_value, rng, lot_cap)
		1:
			return _build_island_courtyard_starter(seed_value, rng, lot_cap)
		2:
			return _build_divided_crossing_starter(seed_value, rng, lot_cap)
		_:
			return _build_bypass_starter(seed_value, rng, lot_cap)


static func _build_park_split_starter(seed_value: int, rng: RandomNumberGenerator, lot_cap: int) -> Dictionary:
	var jitter_e: float = rng.randf_range(-10.0, 10.0)
	var jitter_w: float = rng.randf_range(-10.0, 10.0)
	var wave_s: float = rng.randf_range(2.8, 4.4) * (1.0 if rng.randf() < 0.5 else -1.0)
	var bend_n: float = rng.randf_range(8.0, 15.0) * (1.0 if rng.randf() < 0.5 else -1.0)
	var bend_e: float = rng.randf_range(10.0, 17.0) * (1.0 if rng.randf() < 0.5 else -1.0)
	var bend_w: float = -bend_e
	var is_asym: bool = rng.randf() < 0.42
	var split_left: float = rng.randf_range(1.2, 2.2) if is_asym else rng.randf_range(4.8, 5.8)
	var split_right: float = rng.randf_range(7.2, 8.6) if is_asym else split_left
	var styles: Array = ["pond", "grove", "plaza"]
	var style: String = str(styles[posmod(seed_value / 4, styles.size())])
	var south_angle: float = 90.0 + rng.randf_range(-4.0, 4.0)
	var north_angle: float = -90.0 + rng.randf_range(-6.0, 6.0)
	return {
		"name": "Park Split %d" % seed_value,
		"nodes": [{"id": "A", "pos": [0.0, -16.0]}],
		"roads": [
			{"a": "A", "angle": north_angle, "length": 38.0, "bend": bend_n, "wave": wave_s, "offscreen_tail": OFFSCREEN_TAIL}, # 0: N stub
			{"a": "A", "angle": jitter_e, "length": 34.0, "bend": bend_e, "wave": -2.8, "offscreen_tail": OFFSCREEN_TAIL}, # 1: E stub
			{ # 2: S boulevard with smooth C2 park split (zero fake nodes!)
				"a": "A", "angle": south_angle, "length": 54.0, "bend": 0.0, "wave": 0.0, "offscreen_tail": OFFSCREEN_TAIL,
				"splits": [{
					"s0": 8.0,
					"s1": 41.0,
					"ramp": 10.5,
					"left": split_left,
					"right": split_right,
					"kind": "park",
					"style": style,
				}],
			},
			{"a": "A", "angle": 180.0 + jitter_w, "length": 34.0, "bend": bend_w, "wave": 2.8, "offscreen_tail": OFFSCREEN_TAIL}, # 3: W stub
		],
		"houses": [
			{"road": 0, "lane": "ba", "from_a": 13.5, "residents": 20, "kind": "house"},
			{"road": 0, "lane": "ab", "from_a": 24.5, "residents": 0, "kind": "shop"},
			{"road": 1, "lane": "ba", "from_a": 14.5, "residents": 0, "kind": "parking_lot", "capacity": lot_cap},
			{"road": 2, "lane": "ab", "from_a": 49.0, "residents": 20, "kind": "house"},
			{"road": 3, "lane": "ba", "from_a": 14.5, "residents": 0, "kind": "office"},
		],
	}


static func _build_island_courtyard_starter(seed_value: int, rng: RandomNumberGenerator, lot_cap: int) -> Dictionary:
	var jitter_e: float = rng.randf_range(-9.0, 9.0)
	var jitter_w: float = rng.randf_range(-9.0, 9.0)
	var bend_n: float = rng.randf_range(8.0, 14.0) * (1.0 if rng.randf() < 0.5 else -1.0)
	var wave_n: float = rng.randf_range(2.6, 4.2) * (1.0 if rng.randf() < 0.5 else -1.0)
	var courtyard_cap: int = clampi(lot_cap, 3, 4)
	return {
		"name": "Courtyard %d" % seed_value,
		"nodes": [{"id": "A", "pos": [0.0, -18.0]}],
		"roads": [
			{"a": "A", "angle": -90.0 + rng.randf_range(-5.0, 5.0), "length": 38.0, "bend": bend_n, "wave": wave_n, "offscreen_tail": OFFSCREEN_TAIL}, # 0: N
			{"a": "A", "angle": jitter_e, "length": 34.0, "bend": -13.0, "wave": -2.8, "offscreen_tail": OFFSCREEN_TAIL}, # 1: E
			{ # 2: S boulevard widening around a dual-side drive-through Island Courtyard!
				"a": "A", "angle": 90.0, "length": 58.0, "bend": 0.0, "wave": 0.0, "offscreen_tail": OFFSCREEN_TAIL,
				"splits": [{
					"s0": 7.5,
					"s1": 46.5,
					"ramp": 11.5,
					"left": 5.8,
					"right": 5.8,
					"kind": "courtyard",
					"style": "courtyard",
				}],
			},
			{"a": "A", "angle": 180.0 + jitter_w, "length": 34.0, "bend": 13.0, "wave": 2.8, "offscreen_tail": OFFSCREEN_TAIL}, # 3: W
		],
		"houses": [
			{"road": 0, "lane": "ba", "from_a": 13.5, "residents": 20, "kind": "house"},
			{"road": 0, "lane": "ab", "from_a": 24.5, "residents": 0, "kind": "shop"},
			{
				"is_island": true,
				"use_split_island": 2,
				"home_road": 2,
				"home_lane": "ab",
				"exit_road": 2,
				"exit_lane": "ba",
				"kind": "parking_lot",
				"capacity": courtyard_cap,
				"residents": 0,
			},
			{"road": 1, "lane": "ba", "from_a": 14.5, "residents": 20, "kind": "house"},
			{"road": 3, "lane": "ba", "from_a": 14.5, "residents": 0, "kind": "office"},
		],
	}


static func _build_divided_crossing_starter(seed_value: int, rng: RandomNumberGenerator, lot_cap: int) -> Dictionary:
	var wave_x: float = rng.randf_range(2.2, 3.8) * (1.0 if rng.randf() < 0.5 else -1.0)
	var bend_x: float = rng.randf_range(8.0, 14.0) * (1.0 if rng.randf() < 0.5 else -1.0)
	var hw: float = DIVIDED_HALF_W
	var merge_y: float = 28.0
	var styles: Array = ["pond", "grove", "plaza"]
	var north_style: String = str(styles[posmod(seed_value, styles.size())])
	var south_style: String = str(styles[posmod(seed_value + 1, styles.size())])
	return {
		"name": "Divided Blvd %d" % seed_value,
		"nodes": [
			{"id": "W", "pos": [-hw, 0.0], "linked_to": "E", "link_role": "primary"},
			{"id": "E", "pos": [hw, 0.0], "linked_to": "W", "link_role": "secondary"},
		],
		"roads": [
			{"a": "W", "b": "E", "median_bridge": true}, # 0: internal median connector (len = 8.4)
			{"a": "W", "angle": 180.0, "length": 34.0, "bend": -bend_x, "wave": wave_x, "offscreen_tail": OFFSCREEN_TAIL}, # 1: W cross stub
			{"a": "E", "angle": 0.0, "length": 34.0, "bend": bend_x, "wave": -wave_x, "offscreen_tail": OFFSCREEN_TAIL}, # 2: E cross stub
			# West carriageway: southbound (entry from N -> exit to S)
			{"a": "W", "angle": -90.0, "length": 38.0, "bend": 0.0, "wave": 0.0, "offscreen_tail": OFFSCREEN_TAIL, "one_way": true, "entry_only": true, "divided_part": true}, # 3: NW in
			{"a": "W", "angle": 90.0, "length": 38.0, "bend": 0.0, "wave": 0.0, "offscreen_tail": OFFSCREEN_TAIL, "one_way": true, "exit_only": true, "divided_part": true}, # 4: SW out
			# East carriageway: northbound (entry from S -> exit to N)
			{"a": "E", "angle": -90.0, "length": 38.0, "bend": 0.0, "wave": 0.0, "offscreen_tail": OFFSCREEN_TAIL, "one_way": true, "exit_only": true, "divided_part": true}, # 5: NE out
			{"a": "E", "angle": 90.0, "length": 38.0, "bend": 0.0, "wave": 0.0, "offscreen_tail": OFFSCREEN_TAIL, "one_way": true, "entry_only": true, "divided_part": true}, # 6: SE in
		],
		"houses": [
			{"road": 1, "lane": "ba", "from_a": 13.5, "residents": 20, "kind": "house"},
			{"road": 1, "lane": "ab", "from_a": 24.0, "residents": 0, "kind": "shop"},
			{"road": 2, "lane": "ba", "from_a": 14.5, "residents": 0, "kind": "parking_lot", "capacity": lot_cap},
			{"road": 2, "lane": "ab", "from_a": 25.0, "residents": 20, "kind": "house"},
			{"road": 5, "lane": "ab", "from_a": 16.0, "residents": 0, "kind": "office"},
		],
		"park_features": [
			{"pos": [0.0, -merge_y * 0.62], "dir": [0.0, 1.0], "rx": 3.4, "ry": 7.0, "style": north_style},
			{"pos": [0.0, merge_y * 0.62], "dir": [0.0, 1.0], "rx": 3.4, "ry": 7.0, "style": south_style},
		],
	}


static func _build_bypass_starter(seed_value: int, rng: RandomNumberGenerator, lot_cap: int) -> Dictionary:
	var use_bridge: bool = posmod(seed_value / 4, 2) == 1
	if use_bridge:
		return _build_overpass_starter_fixed(seed_value, rng, lot_cap)
	var flip: float = 1.0 if rng.randf() < 0.5 else -1.0
	var wave_n: float = rng.randf_range(2.2, 3.8) * flip
	var sign_x: float = -1.0 if posmod(seed_value / 8, 2) == 1 else 1.0
	# Ground Free-Flow Bypass Ramp: sweeps wide on East/West flank from North entry (D) to East/West exit (M)
	var d_x: float = 0.0
	var d_y: float = -26.0
	var m_x: float = 24.0 * sign_x
	var m_y: float = 0.0
	var e_ang: float = 0.0 if sign_x > 0.0 else 180.0
	var w_ang: float = 180.0 if sign_x > 0.0 else 0.0
	var m_end_dir_x: float = 1.0 if sign_x > 0.0 else -1.0
	return {
		"name": "Bypass %d" % seed_value,
		"nodes": [
			{"id": "A", "pos": [0.0, 0.0]},
			{"id": "D", "pos": [d_x, d_y]},
			{"id": "M", "pos": [m_x, m_y], "control": "merge"},
		],
		"roads": [
			{"a": "D", "angle": -90.0, "length": 24.0, "bend": 8.0 * flip, "wave": wave_n, "offscreen_tail": OFFSCREEN_TAIL, "one_way": true, "entry_only": true, "divided_part": true}, # 0: N entry into D
			{"a": "D", "b": "A", "one_way": true, "divided_part": true}, # 1: D -> A southbound
			{"a": "A", "b": "M", "one_way": true, "divided_part": true}, # 2: A -> M east/west
			{"a": "M", "angle": e_ang, "length": 28.0, "bend": -10.0 * flip, "wave": 2.4, "offscreen_tail": OFFSCREEN_TAIL, "one_way": true, "exit_only": true, "divided_part": true}, # 3: M exit
			{ # 4: sweeping free-flow bypass ramp D -> M
				"a": "D",
				"b": "M",
				"one_way": true,
				"cubic": {"d_a": [sign_x * 0.72, 0.69], "d_b": [m_end_dir_x * 0.62, 0.78], "ha": 18.0, "hb": 18.0},
			},
			{"a": "A", "angle": 90.0, "length": 36.0, "bend": -10.0 * flip, "wave": -2.8, "offscreen_tail": OFFSCREEN_TAIL}, # 5: S stub
			{"a": "A", "angle": w_ang, "length": 34.0, "bend": 12.0 * flip, "wave": 2.4, "offscreen_tail": OFFSCREEN_TAIL}, # 6: opposite horizontal stub
		],
		"houses": [
			{"road": 5, "lane": "ba", "from_a": 13.5, "residents": 20, "kind": "house"},
			{"road": 5, "lane": "ab", "from_a": 24.5, "residents": 0, "kind": "shop"},
			{"road": 6, "lane": "ba", "from_a": 14.5, "residents": 0, "kind": "parking_lot", "capacity": lot_cap},
			{"road": 6, "lane": "ab", "from_a": 25.0, "residents": 20, "kind": "house"},
			{"road": 3, "lane": "ab", "from_a": 13.5, "residents": 0, "kind": "office"},
		],
	}


static func _build_overpass_starter_fixed(seed_value: int, rng: RandomNumberGenerator, lot_cap: int) -> Dictionary:
	var flip: float = 1.0 if rng.randf() < 0.5 else -1.0
	var bx: float = 19.0 * flip
	var ramp_pts: Array = []
	for i in 25:
		var t: float = float(i) / 24.0
		var u: float = 1.0 - t
		var p0 := Vector2(0.0, -28.0)
		var c1 := Vector2(bx * 1.15, -18.0)
		var c2 := Vector2(bx * 1.15, 18.0)
		var p3 := Vector2(0.0, 28.0)
		var pt: Vector2 = (u * u * u) * p0 + (3.0 * u * u * t) * c1 + (3.0 * u * t * t) * c2 + (t * t * t) * p3
		ramp_pts.append([pt.x, pt.y])
	var cp = Path.from_points(ramp_pts.map(func(a): return Vector2(a[0], a[1])))
	var half_len: float = cp.length * 0.5
	var open_r: int = 5 if flip > 0.0 else 4
	var br_r: int = 4 if flip > 0.0 else 5
	return {
		"name": "Overpass %d" % seed_value,
		"nodes": [
			{"id": "A", "pos": [0.0, 0.0]},
			{"id": "D", "pos": [0.0, -28.0]},
			{"id": "M", "pos": [0.0, 28.0], "control": "merge"},
		],
		"roads": [
			{"a": "D", "angle": -90.0, "length": 24.0, "bend": 8.0 * flip, "wave": 2.4, "offscreen_tail": OFFSCREEN_TAIL, "one_way": true, "entry_only": true, "divided_part": true}, # 0: N entry
			{"a": "D", "b": "A", "one_way": true, "divided_part": true}, # 1: D -> A southbound
			{"a": "A", "b": "M", "one_way": true, "divided_part": true}, # 2: A -> M southbound
			{"a": "M", "angle": 90.0, "length": 24.0, "bend": 0.0, "wave": 0.0, "offscreen_tail": OFFSCREEN_TAIL, "one_way": true, "exit_only": true, "divided_part": true}, # 3: S exit
			{"a": "A", "angle": 0.0, "length": 38.0, "bend": 0.0, "wave": 0.0, "offscreen_tail": OFFSCREEN_TAIL}, # 4: E ground street
			{"a": "A", "angle": 180.0, "length": 38.0, "bend": 0.0, "wave": 0.0, "offscreen_tail": OFFSCREEN_TAIL}, # 5: W ground street
			{ # 6: Elevated 1-way Overpass Bridge arching cleanly over the cross-street!
				"a": "D",
				"b": "M",
				"one_way": true,
				"points": ramp_pts,
				"bridge_spans": [{"s0": maxf(4.0, half_len - 10.5), "s1": minf(cp.length - 4.0, half_len + 10.5)}],
			},
		],
		"houses": [
			{"road": br_r, "lane": "ba", "from_a": 29.0, "residents": 20, "kind": "house"},
			{"road": br_r, "lane": "ab", "from_a": 29.0, "residents": 0, "kind": "shop"},
			{"road": open_r, "lane": "ba", "from_a": 14.5, "residents": 0, "kind": "parking_lot", "capacity": lot_cap},
			{"road": open_r, "lane": "ab", "from_a": 25.0, "residents": 20, "kind": "house"},
			{"road": 3, "lane": "ab", "from_a": 12.5, "residents": 0, "kind": "office"},
		],
	}


# Override bridge branch cleanly inside _build_bypass_starter
static func can_expand(world) -> bool:
	if tappable_count(world) >= MAX_TAPPABLE:
		return false
	return not _expandable_stubs(world).is_empty()


static func can_expand_pathway(world) -> bool:
	if special_feature_count(world) >= MAX_FEATURES:
		return false
	return not _find_bypass_spec(world).is_empty() or not _find_split_corridor_spec(world).is_empty()


static func _expand_point(r: Dictionary) -> Vector2:
	return r.get("expand_pos", r.p_b)


static func _expand_s(r: Dictionary) -> float:
	if r.has("expand_s"):
		return float(r.expand_s)
	if r.has("center_path"):
		return float(r.center_path.length)
	return r.p_a.distance_to(r.p_b)


static func _expand_dir(r: Dictionary) -> Vector2:
	if r.has("center_path"):
		var es := _expand_s(r)
		var h: Vector2 = r.center_path.pose(es).heading
		if h.length_squared() > 0.0001:
			return h.normalized()
	return r.get("end_dir", r.dir)


static func _expandable_stubs(world) -> Array:
	var strict: Array = []
	var wide: Array = []
	for r in world.roads:
		if r.b != null or r.a == null or bool(r.get("one_way", false)) or bool(r.get("median_bridge", false)) or r.lane_ba == null:
			continue
		var p: Vector2 = _expand_point(r)
		if absf(p.y) > EXPAND_Y_LIMIT or absf(p.x) > 58.0:
			continue
		var clear := true
		for n in world.intersections:
			if n.pos.distance_to(p) < 22.0:
				clear = false
				break
		if not clear:
			continue
		for other in world.roads:
			if other == r:
				continue
			if world._dist_to_road(p, other) < world.tuning.box_size * 2.0:
				clear = false
				break
		if clear:
			wide.append(r)
			if absf(p.x) <= EXPAND_X_LIMIT:
				strict.append(r)
	return strict if not strict.is_empty() else wide


static func _playable_pts(r: Dictionary) -> PackedVector2Array:
	if not r.has("center_path"):
		return r.get("center_pts", PackedVector2Array([r.p_a, r.p_b]))
	var cp = r.center_path
	var es := _expand_s(r)
	if es >= float(cp.length) - 0.1:
		return cp.points
	var pts := PackedVector2Array()
	for i in 17:
		pts.append(cp.pose(es * float(i) / 16.0).pos)
	return pts


static func _trim_center_path(cp, max_s: float):
	var pts: Array = []
	var steps := 24
	for i in steps + 1:
		pts.append(cp.pose(max_s * float(i) / float(steps)).pos)
	return Path.from_points(pts)


static func _parking_lot_count(world) -> int:
	var count := 0
	for h in world.houses:
		if h.is_parking_lot():
			count += 1
	return count


static func _find_bypass_spec(world) -> Dictionary:
	var tappables: Array = world.intersections.filter(func(n): return n.is_tappable() and n.linked_partner == null)
	for n in tappables:
		for in_arm in n.arms:
			var in_l = in_arm.in_lane
			if in_l == null or in_l.one_way_closed or in_l.has_bridge() or in_l.is_median_bridge or in_l.length < 24.0:
				continue
			for out_arm in n.arms:
				if out_arm == in_arm:
					continue
				var out_l = out_arm.out_lane
				if out_l == null or out_l.one_way_closed or out_l.has_bridge() or out_l.is_median_bridge or out_l.length < 24.0:
					continue
				# Only create smooth right-turn or left-turn bypasses (skip near-straight U-shape)
				var turn_dot: float = (-in_arm.dir).dot(out_arm.dir)
				if absf(turn_dot) > 0.72:
					continue
				var s_div: float = clampf(in_l.length - 17.0, 9.5, in_l.length - 10.5)
				var s_mrg: float = clampf(17.0, 10.5, out_l.length - 9.5)
				var p_div: Vector2 = in_l.point_at(s_div)
				var h_div: Vector2 = in_l.heading_at(s_div)
				var p_mrg: Vector2 = out_l.point_at(s_mrg)
				var h_mrg: Vector2 = out_l.heading_at(s_mrg)
				var chord: float = p_div.distance_to(p_mrg)
				if chord < 16.0 or chord > 48.0:
					continue
				var bp: Dictionary = RoadGeometry.make_bypass_path(p_div, h_div, p_mrg, h_mrg, chord * 0.48, chord * 0.48, 24)
				if not bool(bp.ok):
					continue
				var br: Dictionary = RoadGeometry.compute_bridge_spans(bp.path, world.lanes, world.intersections, world.tuning.box_size, 5.5, 5.5, [n], [in_l, out_l])
				if not bool(br.ok):
					continue
				# Keep ramp clear of buildings
				var clear_h := true
				for h in world.houses:
					if world._dist_to_polyline(world.house_center(h), bp.path.points) < 5.5:
						clear_h = false
						break
				if not clear_h:
					continue
				return {
					"node": n,
					"in_lane": in_l,
					"out_lane": out_l,
					"s_div": s_div,
					"s_mrg": s_mrg,
					"bp": bp,
					"bridge_spans": br.spans,
				}
	return {}


static func _find_split_corridor_spec(world) -> Dictionary:
	for r in world.roads:
		if r.b == null or r.a == null or bool(r.get("one_way", false)) or bool(r.get("median_bridge", false)):
			continue
		if not r.get("splits", []).is_empty() or r.lane_ba == null:
			continue
		if r.lane_ab.has_bridge() or r.lane_ba.has_bridge():
			continue
		var cp = r.center_path
		if cp == null or float(cp.length) < 34.0:
			continue
		# Require zero houses beside this corridor so splitting never swallows a driveway
		var has_house := false
		for h in world.houses:
			if h.lane == r.lane_ab or h.lane == r.lane_ba or h.home_lane == r.lane_ab or h.home_lane == r.lane_ba:
				has_house = true
				break
		if has_house:
			continue
		var s_mid: float = float(cp.length) * 0.5
		var mid_pose: Dictionary = cp.pose(s_mid)
		var rgt: Vector2 = Geo.right_of(mid_pose.heading)
		var clear_sides := true
		for side in [-1.0, 1.0]:
			var probe: Vector2 = mid_pose.pos + rgt * side * 7.2
			for other in world.roads:
				if other != r and world._dist_to_road(probe, other) < world.tuning.box_size * 1.15:
					clear_sides = false
					break
			for h in world.houses:
				if world.house_center(h).distance_to(probe) < 6.8:
					clear_sides = false
					break
		if clear_sides:
			return {"road": r}
	return {}


## Odd-wave enrichment: adds a zero-extra-light Free-Flow Bypass Ramp,
## Overpass Bridge, Park Split, or Island Courtyard!
static func expand_pathway(world, rng: RandomNumberGenerator) -> Dictionary:
	if special_feature_count(world) >= MAX_FEATURES:
		return {"ok": false}
	var try_bypass_first: bool = rng.randf() < 0.62
	var order: Array = ["bypass", "split"] if try_bypass_first else ["split", "bypass"]
	for kind in order:
		if kind == "bypass":
			var bspec: Dictionary = _find_bypass_spec(world)
			if not bspec.is_empty():
				return _apply_bypass_pathway(world, bspec)
		else:
			var sspec: Dictionary = _find_split_corridor_spec(world)
			if not sspec.is_empty():
				return _apply_split_pathway(world, sspec.road, rng)
	return {"ok": false}


static func _apply_bypass_pathway(world, spec: Dictionary) -> Dictionary:
	var in_l = spec.in_lane
	var out_l = spec.out_lane
	var s_div: float = float(spec.s_div)
	var s_mrg: float = float(spec.s_mrg)
	var bp: Dictionary = spec.bp
	var bspans: Array = spec.bridge_spans

	var div_res: Dictionary = world.splice_node_on_lane(in_l, s_div, false)
	if not bool(div_res.get("ok", false)):
		return {"ok": false}
	var mrg_res: Dictionary = world.splice_node_on_lane(out_l, s_mrg, true)
	if not bool(mrg_res.get("ok", false)):
		return {"ok": false}
	var d_node = div_res.node
	var m_node = mrg_res.node
	var arm_d = world._add_arm(d_node, bp.d_a, 1)
	var arm_m = world._add_arm(m_node, bp.d_b_out, -1)

	var ramp = Lane.new()
	ramp.id = world.lanes.size()
	ramp.is_standalone = true
	ramp.corridor_id = world.roads.size()
	world.lanes.append(ramp)
	RoadGeometry.build_single_lane(ramp, bp.path, arm_d, arm_m, d_node.half, m_node.half)
	ramp.from_node = d_node
	ramp.from_arm = arm_d.index
	ramp.to_node = m_node
	ramp.to_arm = arm_m.index
	arm_d.out_lane = ramp
	arm_m.in_lane = ramp
	for sp in bspans:
		ramp.bridge_spans.append({"s0": clampf(float(sp.s0), 0.0, ramp.length), "s1": clampf(float(sp.s1), 0.0, ramp.length)})

	var ridx: int = world.roads.size()
	world.roads.append({
		"index": ridx,
		"a": d_node,
		"b": m_node,
		"p_a": d_node.pos,
		"p_b": m_node.pos,
		"dir": bp.d_a,
		"end_dir": -bp.d_b_out,
		"expand_pos": m_node.pos,
		"expand_s": float(bp.path.length),
		"offscreen_tail": 0.0,
		"is_curved": true,
		"one_way": true,
		"median_bridge": false,
		"splits": [],
		"split_islands": [],
		"center_path": bp.path,
		"center_pts": bp.path.points,
		"lane_ab": ramp,
		"lane_ba": null,
		"lanes": [ramp],
	})
	world._route_cache.clear()
	var pkind: String = "bridge" if not bspans.is_empty() else "bypass"
	var mid: Vector2 = ramp.point_at(ramp.length * 0.5)
	world.events.append({
		"type": "city_expanded",
		"pathway_kind": pkind,
		"node_id": d_node.id,
		"pos": mid,
		"new_road_indices": [ridx],
	})
	return {"ok": true, "pathway_kind": pkind, "new_road_indices": [ridx]}


static func _apply_split_pathway(world, r: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var cp = r.center_path
	var total_len: float = float(cp.length)
	var use_courtyard: bool = _parking_lot_count(world) < 2 and total_len >= 40.0 and rng.randf() < 0.5
	var pad: float = 8.0
	var sp_w: float = 7.4 if use_courtyard else rng.randf_range(4.8, 5.8)
	var styles: Array = ["pond", "grove", "plaza"]
	var style: String = "courtyard" if use_courtyard else str(styles[rng.randi() % styles.size()])
	var split_def: Dictionary = {
		"s0": pad,
		"s1": total_len - pad,
		"ramp": 8.0,
		"left": sp_w,
		"right": sp_w,
		"kind": "courtyard" if use_courtyard else "park",
		"style": style,
	}
	var ab = r.lane_ab
	var ba = r.lane_ba
	var old_ab_len: float = maxf(ab.length, 0.1)
	var old_ba_len: float = maxf(ba.length, 0.1)
	var arm_a = r.a.arms[ab.from_arm]
	var arm_b = r.b.arms[ab.to_arm]
	var lw: float = world.tuning.box_size * 0.5
	var islands: Array = RoadGeometry.build_corridor_lanes(ab, ba, cp, arm_a, arm_b, lw, r.a.half, r.b.half, [split_def])
	r.splits = [split_def]
	r.split_islands = islands
	# Smoothly re-project any active cars by normalized arc length
	for c in ab.cars:
		c.s = clampf(c.s / old_ab_len * ab.length, 0.0, ab.length)
	for c in ba.cars:
		c.s = clampf(c.s / old_ba_len * ba.length, 0.0, ba.length)
	var pkind: String = "park_split"
	var mid_pos: Vector2 = cp.pose(total_len * 0.5).pos
	if not islands.is_empty():
		var si: Dictionary = islands[0]
		mid_pos = si.pos
		if use_courtyard:
			pkind = "courtyard"
			var cap: int = rng.randi_range(3, 5)
			var isl_info: Dictionary = {
				"pos": si.pos,
				"dir": si.dir,
				"home_lane": ab,
				"home_s": clampf(float(si.s_ab), 4.0, maxf(4.0, ab.length - 4.0)),
				"exit_lane": ba,
				"exit_s": clampf(float(si.s_ba), 4.0, maxf(4.0, ba.length - 4.0)),
			}
			world.houses.append(House.new(world.houses.size(), ba, float(isl_info.exit_s), 0, "parking_lot", cap, isl_info))
		else:
			world.park_features.append({
				"pos": si.pos,
				"dir": si.dir,
				"rx": float(si.rx),
				"ry": float(si.ry),
				"style": style,
			})
	world._route_cache.clear()
	world.events.append({
		"type": "city_expanded",
		"pathway_kind": pkind,
		"node_id": r.a.id,
		"pos": mid_pos,
		"new_road_indices": [r.index],
	})
	return {"ok": true, "pathway_kind": pkind, "new_road_indices": [r.index]}


## Extend one outer stub road inside the portrait spine into a new staggered intersection.
static func expand(world, rng: RandomNumberGenerator) -> Dictionary:
	var stubs := _expandable_stubs(world)
	if tappable_count(world) >= MAX_TAPPABLE or stubs.is_empty():
		return {"ok": false}
	var ordered := stubs.duplicate()
	for i in range(ordered.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp = ordered[i]
		ordered[i] = ordered[j]
		ordered[j] = tmp
	ordered.sort_custom(func(x, y):
		var vx: float = absf(_expand_dir(x).y)
		var vy: float = absf(_expand_dir(y).y)
		return vx > vy
	)

	var r: Dictionary = {}
	var kept_specs: Array = []
	for cand in ordered:
		var cand_pos: Vector2 = _expand_point(cand)
		var end_dir: Vector2 = _expand_dir(cand)
		var back_dir := -end_dir
		var side_order: Array = [90.0, -90.0] if rng.randf() < 0.5 else [-90.0, 90.0]
		if cand.a != null and cand.a.arms.size() >= 3:
			var sum_lat := 0.0
			for arm in cand.a.arms:
				sum_lat += arm.dir.dot(Geo.right_of(end_dir))
			if absf(sum_lat) > 0.2:
				side_order = [90.0, -90.0] if sum_lat > 0.0 else [-90.0, 90.0]
		var base_offsets: Array = [0.0, side_order[0]]
		var valid_specs: Array = []
		var chosen_dirs: Array = [back_dir]
		for off_deg in base_offsets:
			var jitter := rng.randf_range(-16.0, 16.0)
			var d: Vector2 = end_dir.rotated(deg_to_rad(off_deg + jitter)).normalized()
			var ok_arm := true
			for existing in chosen_dirs:
				if absf(existing.angle_to(d)) < MIN_ARM_ANGLE:
					ok_arm = false
					break
			if not ok_arm:
				continue
			var play_len := rng.randf_range(34.0, 42.0)
			var bend := 0.0
			if rng.randf() < 0.78:
				var bmag := rng.randf_range(10.0, 20.0)
				bend = bmag if rng.randf() < 0.5 else -bmag
			if absf(off_deg) < 1.0 and absf(cand_pos.x + d.x * play_len) > EXPAND_X_LIMIT:
				bend = -signf(cand_pos.x + d.x * play_len) * 14.0
			var wave := 0.0
			if rng.randf() < 0.72:
				var wmag := rng.randf_range(3.0, 5.2)
				wave = wmag if rng.randf() < 0.5 else -wmag
			var spec := _try_stub_spec(world, cand, cand_pos, d, play_len, bend, wave)
			if spec.is_empty():
				spec = _try_stub_spec(world, cand, cand_pos, d, play_len, bend * 0.5, 0.0)
			if spec.is_empty():
				spec = _try_stub_spec(world, cand, cand_pos, d, 30.0, 0.0, 0.0)
			if not spec.is_empty():
				valid_specs.append(spec)
				chosen_dirs.append(d)
		if valid_specs.size() < 2:
			var alt_d: Vector2 = end_dir.rotated(deg_to_rad(side_order[1])).normalized()
			if chosen_dirs.all(func(ex): return absf(ex.angle_to(alt_d)) >= MIN_ARM_ANGLE):
				var alt_spec := _try_stub_spec(world, cand, cand_pos, alt_d, 34.0, 0.0, 0.0)
				if not alt_spec.is_empty():
					valid_specs.append(alt_spec)
		if valid_specs.size() < 2:
			for fallback_ang in [120.0, -120.0, 75.0, -75.0, 105.0, -105.0]:
				var fb_d: Vector2 = end_dir.rotated(deg_to_rad(fallback_ang)).normalized()
				if chosen_dirs.all(func(ex): return absf(ex.angle_to(fb_d)) >= MIN_ARM_ANGLE):
					var fb_spec := _try_stub_spec(world, cand, cand_pos, fb_d, 30.0, 0.0, 0.0)
					if not fb_spec.is_empty():
						valid_specs.append(fb_spec)
						chosen_dirs.append(fb_d)
						if valid_specs.size() >= 2:
							break
		if valid_specs.size() >= 2:
			r = cand
			kept_specs = valid_specs
			break
	if r.is_empty():
		return {"ok": false}

	var new_pos: Vector2 = _expand_point(r)
	var r_end_dir: Vector2 = _expand_dir(r)
	var r_expand_s: float = _expand_s(r)
	var back_dir: Vector2 = -r_end_dir

	var new_id: int = world.intersections.size()
	var new_node = Intersection.new(new_id, "n%d" % new_id, new_pos)
	var all_dirs: Array = [back_dir]
	for sp in kept_specs:
		all_dirs.append(sp.dir)
	all_dirs.sort_custom(func(x, y): return Geo.arm_angle(x) < Geo.arm_angle(y))
	var back_arm_idx := -1
	for i in all_dirs.size():
		new_node.add_arm(all_dirs[i])
		if all_dirs[i].distance_to(back_dir) < 0.01:
			back_arm_idx = i
	new_node.finalize(world.tuning.box_size, world.tuning.clearance_time)
	world.intersections.append(new_node)

	var affected_houses: Array = []
	for h in world.houses:
		if h.lane == r.lane_ab or h.lane == r.lane_ba:
			affected_houses.append({"house": h, "pos": h.lane.point_at(h.lane_s)})
	var ab = r.lane_ab
	var ba = r.lane_ba
	var old_ba_len: float = ba.length
	var old_ab_cars: Array = ab.cars.duplicate()
	var old_ba_cars: Array = ba.cars.duplicate()

	var back_arm = new_node.arms[back_arm_idx]
	var lw: float = world.tuning.box_size / 2.0
	var trimmed_cp = _trim_center_path(r.center_path, r_expand_s) if r.has("center_path") else Path.from_points([r.p_a, new_pos])
	r.b = new_node
	r.p_b = new_pos
	r.end_dir = r_end_dir
	r.expand_pos = new_pos
	r.expand_s = float(trimmed_cp.length)
	r.offscreen_tail = 0.0
	r.center_path = trimmed_cp
	r.center_pts = trimmed_cp.points
	ab.to_node = new_node
	ab.to_arm = back_arm.index
	ba.from_node = new_node
	ba.from_arm = back_arm.index
	var arm_a = r.a.arms[ab.from_arm]
	var existing_splits: Array = r.get("splits", [])
	if r.get("is_curved", false) or not existing_splits.is_empty():
		RoadGeometry.build_corridor_lanes(ab, ba, trimmed_cp, arm_a, back_arm, lw, r.a.half, new_node.half, existing_splits)
	else:
		ab.setup(ab.start, back_arm.in_point)
		ba.setup(back_arm.out_point, ba.end)
	back_arm.in_lane = ab
	back_arm.out_lane = ba
	world._exits.erase(ab)
	world._entries.erase(ba)

	var new_road_indices: Array = []
	var new_exits: Array = []
	var new_entries: Array = []
	for arm in new_node.arms:
		if arm.index == back_arm_idx:
			continue
		var matched_spec: Dictionary = {}
		for sp in kept_specs:
			if sp.dir.distance_to(arm.dir) < 0.02:
				matched_spec = sp
				break
		if matched_spec.is_empty():
			continue
		var d: Vector2 = arm.dir
		var info: Dictionary = matched_spec.info
		var cp = info.path
		var end: Vector2 = info.p_b
		var ridx: int = world.roads.size()
		var nab
		var nba
		if info.is_curved or float(info.offscreen_tail) > 0.5:
			nab = Lane.new()
			nab.id = world.lanes.size()
			nab.corridor_id = ridx
			world.lanes.append(nab)
			nba = Lane.new()
			nba.id = world.lanes.size()
			nba.corridor_id = ridx
			world.lanes.append(nba)
			RoadGeometry.build_corridor_lanes(nab, nba, cp, arm, null, lw, new_node.half, 0.0)
		else:
			nab = MapBuilder._lane(world.lanes, arm.out_point, end + Geo.right_of(d) * lw / 2.0)
			nba = MapBuilder._lane(world.lanes, end + Geo.right_of(-d) * lw / 2.0, arm.in_point)
			nab.corridor_id = ridx
			nba.corridor_id = ridx
		nab.from_node = new_node
		nab.from_arm = arm.index
		nba.to_node = new_node
		nba.to_arm = arm.index
		nab.opposite = nba
		nba.opposite = nab
		arm.out_lane = nab
		arm.in_lane = nba
		world.roads.append({
			"index": ridx,
			"a": new_node,
			"b": null,
			"p_a": new_pos,
			"p_b": end,
			"dir": d,
			"end_dir": info.end_dir,
			"expand_pos": info.expand_pos,
			"expand_s": float(info.expand_s),
			"offscreen_tail": float(info.offscreen_tail),
			"is_curved": bool(info.is_curved),
			"one_way": false,
			"median_bridge": false,
			"splits": [],
			"split_islands": [],
			"center_path": cp,
			"center_pts": cp.points,
			"lane_ab": nab,
			"lane_ba": nba,
			"lanes": [nab, nba],
		})
		world._entries.append(nba)
		world._exits.append(nab)
		new_exits.append(nab)
		new_entries.append(nba)
		new_road_indices.append(ridx)

	var cont_exit = new_exits[0] if not new_exits.is_empty() else null
	var cont_entry = new_entries[0] if not new_entries.is_empty() else null
	var best_dot := -2.0
	for k in new_exits.size():
		var nr: Dictionary = world.roads[new_road_indices[k]]
		var dot_v: float = nr.dir.dot(r_end_dir)
		if dot_v > best_dot:
			best_dot = dot_v
			cont_exit = new_exits[k]
			cont_entry = new_entries[k]

	ab.cars.clear()
	for c in old_ab_cars:
		if c.s <= ab.length - 0.1 or cont_exit == null:
			c.s = clampf(c.s, 0.0, maxf(0.0, ab.length - 0.1))
			ab.insert_car(c)
			if c.is_on_last_lane() and c.dest_house == null and cont_exit != null:
				c.route.append(cont_exit)
		else:
			var overflow_s: float = c.s - ab.length
			c.route.append(cont_exit)
			c.route_idx = c.route.size() - 1
			c.lane = cont_exit
			c.s = clampf(overflow_s, 0.0, maxf(0.0, cont_exit.length - 0.5))
			cont_exit.insert_car(c)

	var trim_ba: float = maxf(0.0, old_ba_len - ba.length)
	ba.cars.clear()
	for c in old_ba_cars:
		if c.s >= trim_ba or cont_entry == null:
			c.s = clampf(c.s - trim_ba, 0.0, maxf(0.0, ba.length - 0.1))
			ba.insert_car(c)
		else:
			var dist_past: float = trim_ba - c.s
			c.route.insert(c.route_idx, cont_entry)
			c.lane = cont_entry
			c.s = clampf(cont_entry.length - dist_past, 0.0, maxf(0.0, cont_entry.length - 0.5))
			cont_entry.insert_car(c)

	for key in world._requests:
		for c in world._requests[key]:
			if c.route.back() == ab and c.dest_house == null and cont_exit != null:
				c.route.append(cont_exit)

	for entry in affected_houses:
		var h = entry.house
		var best: Dictionary = h.lane.closest_s(entry.pos)
		h.lane_s = clampf(best.s, 4.0, maxf(4.0, h.lane.length - 4.0))
		h.home_s = h.home_lane.closest_s(h.lane.point_at(h.lane_s)).s

	var added_houses := 0
	var lot_count := _parking_lot_count(world)
	for ridx in new_road_indices:
		var nr: Dictionary = world.roads[ridx]
		var target_on_road := 2 if added_houses == 0 else 1
		for slot in target_on_road:
			if added_houses >= 3:
				break
			var lane = nr.lane_ba if (slot % 2 == 0) else nr.lane_ab
			var vis: Vector2 = world._lane_visible_range(nr, lane)
			var frac := 0.36 if slot == 0 else 0.72
			var s := lerpf(vis.x, vis.y, frac)
			var pose: Dictionary = lane.pose_at(s)
			var p: Vector2 = pose.pos + Geo.right_of(pose.heading) * world.tuning.house_offset()
			var spot: Dictionary = world.house_spot(p)
			if not spot.is_empty():
				var bkind := "house"
				var bcap := 4
				var bres: int = world.tuning.house_residents
				if added_houses == 1 and lot_count < 2:
					bkind = "parking_lot"
					bcap = rng.randi_range(3, 5)
					bres = 0
					lot_count += 1
				elif added_houses == 2:
					bkind = "shop" if rng.randf() < 0.5 else "office"
					bres = 0
				world.houses.append(House.new(world.houses.size(), spot.lane, spot.s, bres, bkind, bcap))
				added_houses += 1

	world._route_cache.clear()
	world.events.append({
		"type": "city_expanded",
		"pathway_kind": "junction",
		"node_id": new_node.id,
		"pos": new_node.pos,
		"new_road_indices": new_road_indices,
	})
	return {"ok": true, "node": new_node, "new_road_indices": new_road_indices}


static func _try_stub_spec(world, skip_road: Dictionary, origin: Vector2, dir: Vector2, play_len: float, bend_deg: float, wave_amp: float) -> Dictionary:
	var info := RoadGeometry.make_stub_center_path(origin, dir, play_len, bend_deg, wave_amp, OFFSCREEN_TAIL)
	var play_pts := PackedVector2Array()
	var es := float(info.expand_s)
	for i in 17:
		play_pts.append(info.path.pose(es * float(i) / 16.0).pos)
	for n in world.intersections:
		if world._dist_to_polyline(n.pos, play_pts) < world.tuning.box_size * 1.8:
			return {}
	for other in world.roads:
		if other == skip_road:
			continue
		var other_pts := _playable_pts(other)
		if world._polyline_gap(play_pts, other_pts) < world.tuning.box_size * 1.35:
			return {}
	return {"dir": dir, "bend": bend_deg, "wave": wave_amp, "info": info}
