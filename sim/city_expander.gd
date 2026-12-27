extends RefCounted
## Organic portrait-friendly wavy city expansion for Traffix v2.2.
## Starts with 1 varied non-grid layout (Riverbend Boulevard, Park Split Boulevard,
## Hillside Y-Fork, or Coastal T-Boulevard) inside a tight portrait corridor.
## Even waves add a vertically-staggered junction (up to MAX_TAPPABLE = 4);
## odd waves (3, 5) weave curved half-width one-way flank loops between existing
## junctions with zero camera zoom-out!

const Intersection = preload("res://sim/intersection.gd")
const MapBuilder = preload("res://sim/map_builder.gd")
const Path = preload("res://sim/path.gd")
const Lane = preload("res://sim/lane.gd")
const House = preload("res://sim/house.gd")
const Geo = preload("res://sim/geo.gd")

const MAX_TAPPABLE := 4
const STUB_LEN := 38.0
const OFFSCREEN_TAIL := 42.0
const EXPAND_X_LIMIT := 24.0
const EXPAND_Y_LIMIT := 102.0
const LOOP_MAX_ABS_X := 46.0
const LOOP_SWEEPS := [26.0, 32.0, 38.0, 22.0]
const LOOP_WAVES := [5.5, -5.5, 4.0, -4.0, 0.0]
const MIN_ARM_ANGLE := deg_to_rad(65.0)


static func tappable_count(world) -> int:
	var count := 0
	for n in world.intersections:
		if n.is_tappable():
			count += 1
	return count


static func initial_map(seed_value: int = 1) -> Dictionary:
	var variant := posmod(seed_value, 4)
	var lot_cap := 3 + posmod(seed_value, 3) # variable 3, 4, or 5 stalls
	match variant:
		0: # Riverbend Boulevard: portrait wavy S-curve 4-way avenue, 2 houses + parking lot + shop + office
			return {
				"name": "Riverbend %d" % seed_value,
				"nodes": [{"id": "A", "pos": [0.0, 0.0]}],
				"roads": [
					{"a": "A", "angle": -90, "length": 42.0, "bend": 12.0, "wave": 5.2, "offscreen_tail": OFFSCREEN_TAIL},
					{"a": "A", "angle": 0, "length": 36.0, "bend": -16.0, "wave": -3.2, "offscreen_tail": OFFSCREEN_TAIL},
					{"a": "A", "angle": 90, "length": 42.0, "bend": 12.0, "wave": -5.2, "offscreen_tail": OFFSCREEN_TAIL},
					{"a": "A", "angle": 180, "length": 36.0, "bend": -16.0, "wave": 3.2, "offscreen_tail": OFFSCREEN_TAIL},
				],
				"houses": [
					{"road": 0, "lane": "ba", "from_a": 13.0, "residents": 20, "kind": "house"},
					{"road": 0, "lane": "ab", "from_a": 24.0, "residents": 0, "kind": "shop"},
					{"road": 1, "lane": "ba", "from_a": 14.0, "residents": 0, "kind": "parking_lot", "capacity": lot_cap},
					{"road": 2, "lane": "ba", "from_a": 15.0, "residents": 20, "kind": "house"},
					{"road": 3, "lane": "ba", "from_a": 14.0, "residents": 0, "kind": "office"},
				],
			}
		1: # Park Split Boulevard: main 4-way + free-flowing twin narrow one-way arcs around a pond/park!
			return {
				"name": "Park Split %d" % seed_value,
				"nodes": [
					{"id": "A", "pos": [0.0, -16.0]},
					{"id": "S1", "pos": [0.0, 10.0]},
					{"id": "S2", "pos": [0.0, 40.0]},
				],
				"roads": [
					{"a": "A", "angle": -90, "length": 38.0, "bend": -10.0, "wave": 4.2, "offscreen_tail": OFFSCREEN_TAIL}, # 0: N stub
					{"a": "A", "angle": 0, "length": 34.0, "bend": 14.0, "wave": -2.8, "offscreen_tail": OFFSCREEN_TAIL}, # 1: E stub
					{"a": "A", "angle": 180, "length": 34.0, "bend": -14.0, "wave": 2.8, "offscreen_tail": OFFSCREEN_TAIL}, # 2: W stub
					{"a": "A", "b": "S1"}, # 3: connector A <-> S1
					{"a": "S1", "b": "S2", "bow": 12.5, "narrow": true}, # 4: West southbound one-way arc
					{"a": "S2", "b": "S1", "bow": 12.5, "narrow": true}, # 5: East northbound one-way arc
					{"a": "S2", "angle": 90, "length": 38.0, "bend": 10.0, "wave": -4.2, "offscreen_tail": OFFSCREEN_TAIL}, # 6: S stub
				],
				"houses": [
					{"road": 0, "lane": "ba", "from_a": 12.5, "residents": 20, "kind": "house"},
					{"road": 0, "lane": "ab", "from_a": 23.0, "residents": 0, "kind": "shop"},
					{"road": 3, "lane": "ba", "from_a": 13.0, "residents": 0, "kind": "parking_lot", "capacity": lot_cap},
					{"road": 2, "lane": "ba", "from_a": 14.0, "residents": 0, "kind": "office"},
					{"road": 6, "lane": "ba", "from_a": 14.0, "residents": 20, "kind": "house"},
				],
				"park_islands": [
					{"pos": [0.0, 25.0], "r": 3.8},
				],
			}
		2: # Hillside Y-Fork: sweeping 3-way wavy avenues, 2 houses + parking lot + shop + office
			return {
				"name": "Hillside Fork %d" % seed_value,
				"nodes": [{"id": "A", "pos": [0.0, 0.0]}],
				"roads": [
					{"a": "A", "angle": -92, "length": 42.0, "bend": -16.0, "wave": 4.8, "offscreen_tail": OFFSCREEN_TAIL},
					{"a": "A", "angle": 28, "length": 40.0, "bend": 18.0, "wave": -4.5, "offscreen_tail": OFFSCREEN_TAIL},
					{"a": "A", "angle": 150, "length": 40.0, "bend": -18.0, "wave": 4.5, "offscreen_tail": OFFSCREEN_TAIL},
				],
				"houses": [
					{"road": 0, "lane": "ba", "from_a": 12.5, "residents": 20, "kind": "house"},
					{"road": 0, "lane": "ab", "from_a": 23.5, "residents": 0, "kind": "shop"},
					{"road": 1, "lane": "ba", "from_a": 13.5, "residents": 0, "kind": "parking_lot", "capacity": lot_cap},
					{"road": 1, "lane": "ab", "from_a": 24.0, "residents": 20, "kind": "house"},
					{"road": 2, "lane": "ba", "from_a": 14.0, "residents": 0, "kind": "office"},
				],
			}
		_: # Coastal T-Boulevard: tall wavy vertical boulevard + curved side street, 2 houses + parking lot + shop + office
			return {
				"name": "Coastal Bend %d" % seed_value,
				"nodes": [{"id": "A", "pos": [0.0, 0.0]}],
				"roads": [
					{"a": "A", "angle": -86, "length": 42.0, "bend": 14.0, "wave": 5.2, "offscreen_tail": OFFSCREEN_TAIL},
					{"a": "A", "angle": 4, "length": 38.0, "bend": -18.0, "wave": 3.8, "offscreen_tail": OFFSCREEN_TAIL},
					{"a": "A", "angle": 94, "length": 42.0, "bend": -14.0, "wave": -5.2, "offscreen_tail": OFFSCREEN_TAIL},
				],
				"houses": [
					{"road": 0, "lane": "ba", "from_a": 12.5, "residents": 20, "kind": "house"},
					{"road": 0, "lane": "ab", "from_a": 24.0, "residents": 0, "kind": "shop"},
					{"road": 1, "lane": "ba", "from_a": 13.5, "residents": 0, "kind": "parking_lot", "capacity": lot_cap},
					{"road": 2, "lane": "ba", "from_a": 12.5, "residents": 20, "kind": "house"},
					{"road": 2, "lane": "ab", "from_a": 24.0, "residents": 0, "kind": "office"},
				],
			}


static func can_expand(world) -> bool:
	if tappable_count(world) >= MAX_TAPPABLE:
		return false
	return not _expandable_stubs(world).is_empty()


static func can_expand_loop(world) -> bool:
	return not _find_loop_spec(world).is_empty()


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
		if r.b != null or r.a == null or r.get("narrow", false):
			continue
		var p: Vector2 = _expand_point(r)
		if absf(p.y) > EXPAND_Y_LIMIT or absf(p.x) > 48.0:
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


static func _find_loop_spec(world) -> Dictionary:
	var nodes: Array = world.intersections.filter(func(n): return n.is_tappable() and n.arms.size() < 4)
	if nodes.size() < 2:
		return {}
	nodes.sort_custom(func(x, y): return x.pos.y < y.pos.y)
	for i in nodes.size():
		for j in range(i + 1, nodes.size()):
			var na = nodes[i]
			var nb = nodes[j]
			for pair in [[na, nb], [nb, na]]:
				for side in [1.0, -1.0]:
					for sweep in LOOP_SWEEPS:
						for wave in LOOP_WAVES:
							var spec: Dictionary = world._scenic_loop_spec(pair[0], pair[1], side, sweep, wave, LOOP_MAX_ABS_X)
							if not spec.is_empty():
								return spec
	return {}


static func _parking_lot_count(world) -> int:
	var count := 0
	for h in world.houses:
		if h.is_parking_lot():
			count += 1
	return count


## Weave a bold sweeping cubic S-curve one-way flank loop (>= 58° clean junction angles)
## between two existing tappable junctions, optionally hosting a scenic Parking Lot midway!
static func expand_loop(world, rng: RandomNumberGenerator) -> Dictionary:
	var cands: Array = []
	var nodes: Array = world.intersections.filter(func(n): return n.is_tappable() and n.arms.size() < 4)
	if nodes.size() < 2:
		return {"ok": false}
	for i in nodes.size():
		for j in range(i + 1, nodes.size()):
			var na = nodes[i]
			var nb = nodes[j]
			for pair in [[na, nb], [nb, na]]:
				for side in [1.0, -1.0]:
					var found_for_side := false
					for sweep in LOOP_SWEEPS:
						for wave in LOOP_WAVES:
							var spec: Dictionary = world._scenic_loop_spec(pair[0], pair[1], side, sweep, wave, LOOP_MAX_ABS_X)
							if not spec.is_empty():
								cands.append(spec)
								found_for_side = true
								break
						if found_for_side:
							break
	if cands.is_empty():
		return {"ok": false}
	var pick: Dictionary = cands[rng.randi() % cands.size()]
	var ok: bool = world.build_scenic_one_way_loop(pick)
	if not ok:
		return {"ok": false}
	var new_r: Dictionary = world.roads.back()
	var mid: Vector2 = new_r.center_path.pose(new_r.center_path.length * 0.5).pos
	# Optionally host a scenic 3-5 stall Parking Lot midway along the new narrow loop
	var placed_lot := false
	if _parking_lot_count(world) < 3:
		var ab = new_r.lane_ab
		for frac in [0.5, 0.42, 0.58]:
			var s: float = ab.length * frac
			if s >= 5.0 and s <= ab.length - 5.0 and world._house_fits(new_r, ab, s):
				var cap := rng.randi_range(3, 5)
				world.houses.append(House.new(world.houses.size(), ab, s, 0, "parking_lot", cap))
				placed_lot = true
				break
	if not placed_lot:
		world._add_random_house()
	world.events.append({
		"type": "city_expanded",
		"loop": true,
		"node_id": int(pick.a),
		"pos": mid,
		"new_road_indices": [new_r.index],
	})
	return {"ok": true, "loop": true, "new_road_indices": [new_r.index]}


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
	# Strongly prefer vertical-ish stubs so the town stays a tall thumb-friendly S-spine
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
		# Keep expanded junctions 3-way T/Y forks aligned to the same flank as the parent junction
		# so the opposite flank stays continuously open for wide (>= 58°) scenic horseshoe loops!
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
			# Keep vertical continuation stubs close to center spine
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
		# If 3-way stub attempt failed on one side, try the opposite flank
		if valid_specs.size() < 2:
			var alt_d: Vector2 = end_dir.rotated(deg_to_rad(side_order[1])).normalized()
			if chosen_dirs.all(func(ex): return absf(ex.angle_to(alt_d)) >= MIN_ARM_ANGLE):
				var alt_spec := _try_stub_spec(world, cand, cand_pos, alt_d, 34.0, 0.0, 0.0)
				if not alt_spec.is_empty():
					valid_specs.append(alt_spec)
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

	# Build and finalize the new intersection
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

	# Snapshot existing house positions and lane lengths before trimming the off-screen tail
	var affected_houses: Array = []
	for h in world.houses:
		if h.lane == r.lane_ab or h.lane == r.lane_ba:
			affected_houses.append({"house": h, "pos": h.lane.point_at(h.lane_s)})
	var ab = r.lane_ab
	var ba = r.lane_ba
	var old_ba_len: float = ba.length
	var old_ab_cars: Array = ab.cars.duplicate()
	var old_ba_cars: Array = ba.cars.duplicate()

	# Trim road r's centerline cleanly to new_pos and connect to new_node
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
	if r.get("is_curved", false):
		var arm_a = r.a.arms[ab.from_arm]
		MapBuilder.resample_curved_lanes(ab, ba, trimmed_cp, arm_a, back_arm, lw, r.a.half, new_node.half)
	else:
		ab.setup(ab.start, back_arm.in_point)
		ba.setup(back_arm.out_point, ba.end)
	back_arm.in_lane = ab
	back_arm.out_lane = ba
	world._exits.erase(ab)
	world._entries.erase(ba)

	# Add the new wavy off-screen stub roads leaving new_node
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
		var nab
		var nba
		if info.is_curved or float(info.offscreen_tail) > 0.5:
			nab = Lane.new()
			nab.id = world.lanes.size()
			world.lanes.append(nab)
			nba = Lane.new()
			nba.id = world.lanes.size()
			world.lanes.append(nba)
			MapBuilder.resample_curved_lanes(nab, nba, cp, arm, null, lw, new_node.half, 0.0)
		else:
			nab = MapBuilder._lane(world.lanes, arm.out_point, end + Geo.right_of(d) * lw / 2.0)
			nba = MapBuilder._lane(world.lanes, end + Geo.right_of(-d) * lw / 2.0, arm.in_point)
		nab.from_node = new_node
		nab.from_arm = arm.index
		nba.to_node = new_node
		nba.to_arm = arm.index
		nab.opposite = nba
		nba.opposite = nab
		arm.out_lane = nab
		arm.in_lane = nba
		var ridx: int = world.roads.size()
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
			"narrow": false,
			"center_path": cp,
			"center_pts": cp.points,
			"lane_ab": nab,
			"lane_ba": nba,
		})
		world._entries.append(nba)
		world._exits.append(nab)
		new_exits.append(nab)
		new_entries.append(nba)
		new_road_indices.append(ridx)

	# Pick the straightest continuing stub for seamless off-screen car migration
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

	# Migrate cars cleanly out of the trimmed off-screen tail on both ab and ba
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

	# Keep queued spawn requests on ab valid by extending them onto a new exit
	for key in world._requests:
		for c in world._requests[key]:
			if c.route.back() == ab and c.dest_house == null and cont_exit != null:
				c.route.append(cont_exit)

	# Re-project existing houses on r after trimming
	for entry in affected_houses:
		var h = entry.house
		var best: Dictionary = h.lane.closest_s(entry.pos)
		h.lane_s = clampf(best.s, 4.0, maxf(4.0, h.lane.length - 4.0))
		h.home_s = h.home_lane.closest_s(h.lane.point_at(h.lane_s)).s

	# Add 2-3 new visible buildings along the newly created stubs (mix of houses, shops/offices, parking lots)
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
		"loop": false,
		"node_id": new_node.id,
		"pos": new_node.pos,
		"new_road_indices": new_road_indices,
	})
	return {"ok": true, "node": new_node, "new_road_indices": new_road_indices}


static func _try_stub_spec(world, skip_road: Dictionary, origin: Vector2, dir: Vector2, play_len: float, bend_deg: float, wave_amp: float) -> Dictionary:
	var info := MapBuilder.make_stub_center_path(origin, dir, play_len, bend_deg, wave_amp, OFFSCREEN_TAIL)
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
