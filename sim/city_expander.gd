extends RefCounted
## Organic curved city expansion for Traffix v2.
## Starts with 1 varied non-grid junction (curved cross, skewed cross, or Y-fork),
## and extends outer stub roads into up to MAX_NODES = 4 organic intersections with
## gently curving avenues.

const Intersection = preload("res://sim/intersection.gd")
const MapBuilder = preload("res://sim/map_builder.gd")
const Lane = preload("res://sim/lane.gd")
const House = preload("res://sim/house.gd")
const Geo = preload("res://sim/geo.gd")

const MAX_NODES := 4
const STUB_LEN := 27.0
const EXPAND_X_LIMIT := 38.0
const EXPAND_Y_LIMIT := 84.0
const MIN_ARM_ANGLE := deg_to_rad(65.0)


static func initial_map(seed_value: int = 1) -> Dictionary:
	var variant := posmod(seed_value, 3)
	match variant:
		0: # Gently curving 4-way S-avenue
			return {
				"name": "Meadow Curve %d" % seed_value,
				"nodes": [{"id": "A", "pos": [0.0, 0.0]}],
				"roads": [
					{"a": "A", "angle": -90, "length": 30.0, "bend": 20.0},
					{"a": "A", "angle": 0, "length": 26.0, "bend": -14.0},
					{"a": "A", "angle": 90, "length": 30.0, "bend": 20.0},
					{"a": "A", "angle": 180, "length": 26.0, "bend": -14.0},
				],
				"houses": [
					{"road": 0, "lane": "ba", "at": 13.0, "residents": 20},
					{"road": 1, "lane": "ba", "at": 11.5, "residents": 20},
					{"road": 2, "lane": "ba", "at": 13.0, "residents": 20},
					{"road": 3, "lane": "ba", "at": 11.5, "residents": 20},
				],
			}
		1: # Skewed angled crossroads with two sweeping curves
			return {
				"name": "Briar Bend %d" % seed_value,
				"nodes": [{"id": "A", "pos": [0.0, 0.0]}],
				"roads": [
					{"a": "A", "angle": -100, "length": 30.0, "bend": 22.0},
					{"a": "A", "angle": -8, "length": 26.0, "bend": 0.0},
					{"a": "A", "angle": 82, "length": 30.0, "bend": -22.0},
					{"a": "A", "angle": 174, "length": 26.0, "bend": 0.0},
				],
				"houses": [
					{"road": 0, "lane": "ba", "at": 13.0, "residents": 20},
					{"road": 1, "lane": "ba", "at": 11.5, "residents": 20},
					{"road": 2, "lane": "ba", "at": 13.0, "residents": 20},
					{"road": 3, "lane": "ba", "at": 11.5, "residents": 20},
				],
			}
		_: # Sweeping 3-way Y-fork
			return {
				"name": "Willow Fork %d" % seed_value,
				"nodes": [{"id": "A", "pos": [0.0, 0.0]}],
				"roads": [
					{"a": "A", "angle": -90, "length": 32.0, "bend": -20.0},
					{"a": "A", "angle": 32, "length": 31.0, "bend": 22.0},
					{"a": "A", "angle": 152, "length": 31.0, "bend": -20.0},
				],
				"houses": [
					{"road": 0, "lane": "ba", "at": 13.0, "residents": 20},
					{"road": 0, "lane": "ab", "at": 16.0, "residents": 20},
					{"road": 1, "lane": "ba", "at": 13.0, "residents": 20},
					{"road": 2, "lane": "ba", "at": 13.0, "residents": 20},
				],
			}


static func can_expand(world) -> bool:
	if world.intersections.size() >= MAX_NODES:
		return false
	return not _expandable_stubs(world).is_empty()


static func _expandable_stubs(world) -> Array:
	var out: Array = []
	for r in world.roads:
		if r.b != null or r.a == null:
			continue
		var p: Vector2 = r.p_b
		if absf(p.x) > EXPAND_X_LIMIT or absf(p.y) > EXPAND_Y_LIMIT:
			continue
		var clear := true
		for n in world.intersections:
			if n.pos.distance_to(p) < 20.0:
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
			out.append(r)
	return out


## Extend one outer stub road into a brand-new intersection with organic curved stubs & houses.
static func expand(world, rng: RandomNumberGenerator) -> Dictionary:
	var stubs := _expandable_stubs(world)
	if world.intersections.size() >= MAX_NODES or stubs.is_empty():
		return {"ok": false}
	# Prefer vertical-ish expansion first so the town stays portrait-friendly
	var ordered := stubs.duplicate()
	for i in range(ordered.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp = ordered[i]
		ordered[i] = ordered[j]
		ordered[j] = tmp
	if world.intersections.size() <= 2:
		ordered.sort_custom(func(x, y): return absf(x.get("end_dir", x.dir).y) > absf(y.get("end_dir", y.dir).y))

	var r: Dictionary = {}
	var kept_specs: Array = [] # [{dir, bend, info}]
	for cand in ordered:
		var cand_pos: Vector2 = cand.p_b
		var end_dir: Vector2 = cand.get("end_dir", cand.dir)
		var back_dir := -end_dir
		var base_offsets := [0.0, 90.0, -90.0]
		var valid_specs: Array = []
		var chosen_dirs: Array = [back_dir]
		for off_deg in base_offsets:
			var jitter := rng.randf_range(-20.0, 20.0)
			var d: Vector2 = end_dir.rotated(deg_to_rad(off_deg + jitter)).normalized()
			var ok_arm := true
			for existing in chosen_dirs:
				if absf(existing.angle_to(d)) < MIN_ARM_ANGLE:
					ok_arm = false
					break
			if not ok_arm:
				continue
			# Try curved stub first (60% chance), fall back to straight if curve collides
			var bend := 0.0
			if rng.randf() < 0.65:
				var mag := rng.randf_range(16.0, 26.0)
				bend = mag if rng.randf() < 0.5 else -mag
			var spec := _try_stub_spec(world, cand, cand_pos, d, bend)
			if spec.is_empty() and bend != 0.0:
				spec = _try_stub_spec(world, cand, cand_pos, d, 0.0)
			if not spec.is_empty():
				valid_specs.append(spec)
				chosen_dirs.append(d)
		if valid_specs.size() >= 2:
			r = cand
			kept_specs = valid_specs
			break
	if r.is_empty():
		return {"ok": false}

	var new_pos: Vector2 = r.p_b
	var r_end_dir: Vector2 = r.get("end_dir", r.dir)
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

	# Snapshot existing house world positions on stub r before trimming
	var affected_houses: Array = []
	for h in world.houses:
		if h.lane == r.lane_ab or h.lane == r.lane_ba:
			affected_houses.append({"house": h, "pos": h.lane.point_at(h.lane_s)})

	# Connect the converted stub road r to new_node
	var back_arm = new_node.arms[back_arm_idx]
	var lw: float = world.tuning.box_size / 2.0
	r.b = new_node
	var ab = r.lane_ab
	var ba = r.lane_ba
	ab.to_node = new_node
	ab.to_arm = back_arm.index
	ba.from_node = new_node
	ba.from_arm = back_arm.index
	if r.get("is_curved", false):
		var arm_a = r.a.arms[ab.from_arm]
		MapBuilder.resample_curved_lanes(ab, ba, r.center_path, arm_a, back_arm, lw, r.a.half, new_node.half)
	else:
		ab.setup(ab.start, back_arm.in_point)
		ba.setup(back_arm.out_point, ba.end)
	back_arm.in_lane = ab
	back_arm.out_lane = ba
	world._exits.erase(ab)
	world._entries.erase(ba)

	# Keep any cars and houses on r valid after trimming
	for c in ab.cars:
		c.s = clampf(c.s, 0.0, ab.length - 0.1)
	for c in ba.cars:
		c.s = clampf(c.s, 0.0, ba.length - 0.1)
	for entry in affected_houses:
		var h = entry.house
		var best: Dictionary = h.lane.closest_s(entry.pos)
		h.lane_s = clampf(best.s, 4.0, maxf(4.0, h.lane.length - 4.0))
		h.home_s = h.home_lane.closest_s(h.lane.point_at(h.lane_s)).s

	# Add the new (possibly curved) stub roads leaving new_node
	var new_road_indices: Array = []
	var new_exits: Array = []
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
		if info.is_curved:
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
			"is_curved": info.is_curved,
			"center_path": cp,
			"center_pts": cp.points,
			"lane_ab": nab,
			"lane_ba": nba,
		})
		world._entries.append(nba)
		world._exits.append(nab)
		new_exits.append(nab)
		new_road_indices.append(ridx)

	# Reroute cars already on ab (or queued to end on ab) onto one of the new exits
	for c in ab.cars:
		if c.is_on_last_lane() and c.dest_house == null and not new_exits.is_empty():
			c.route.append(new_exits[rng.randi() % new_exits.size()])
	for key in world._requests:
		for c in world._requests[key]:
			if c.route.back() == ab and c.dest_house == null and not new_exits.is_empty():
				c.route.append(new_exits[rng.randi() % new_exits.size()])

	# Scatter 2 new houses beside the newly created stub roads
	var added_houses := 0
	for ridx in new_road_indices:
		if added_houses >= 2:
			break
		var nr: Dictionary = world.roads[ridx]
		var lane = nr.lane_ba if rng.randf() < 0.5 else nr.lane_ab
		var s: float = lane.length * 0.5
		var pose: Dictionary = lane.pose_at(s)
		var p: Vector2 = pose.pos + Geo.right_of(pose.heading) * world.tuning.house_offset()
		var spot: Dictionary = world.house_spot(p)
		if not spot.is_empty():
			world.houses.append(House.new(world.houses.size(), spot.lane, spot.s, world.tuning.house_residents))
			added_houses += 1

	world._route_cache.clear()
	world.events.append({
		"type": "city_expanded",
		"node_id": new_node.id,
		"pos": new_node.pos,
		"new_road_indices": new_road_indices,
	})
	return {"ok": true, "node": new_node, "new_road_indices": new_road_indices}


static func _try_stub_spec(world, skip_road: Dictionary, origin: Vector2, dir: Vector2, bend_deg: float) -> Dictionary:
	var info := MapBuilder.make_stub_center_path(origin, dir, STUB_LEN, bend_deg)
	var pts: PackedVector2Array = info.path.points
	for n in world.intersections:
		if world._dist_to_polyline(n.pos, pts) < world.tuning.box_size * 1.8:
			return {}
	for other in world.roads:
		if other == skip_road:
			continue
		var other_pts: PackedVector2Array = other.get("center_pts", PackedVector2Array([other.p_a, other.p_b]))
		if world._polyline_gap(pts, other_pts) < world.tuning.box_size * 1.35:
			return {}
	return {"dir": dir, "bend": bend_deg, "info": info}
