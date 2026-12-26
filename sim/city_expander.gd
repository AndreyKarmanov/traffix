extends RefCounted
## Organic wavy curved city expansion for Traffix v2.
## Starts with 1 varied non-grid junction (Riverbend Boulevard, Hillside Y-Fork,
## Diagonal Crossroads, or Coastal T-Boulevard) with lengthy wavy roads extending
## seamlessly past the screen edges and multiple houses per road. Expands up to
## MAX_NODES = 4 organic intersections.

const Intersection = preload("res://sim/intersection.gd")
const MapBuilder = preload("res://sim/map_builder.gd")
const Path = preload("res://sim/path.gd")
const Lane = preload("res://sim/lane.gd")
const House = preload("res://sim/house.gd")
const Geo = preload("res://sim/geo.gd")

const MAX_NODES := 4
const STUB_LEN := 38.0
const OFFSCREEN_TAIL := 42.0
const EXPAND_X_LIMIT := 48.0
const EXPAND_Y_LIMIT := 104.0
const MIN_ARM_ANGLE := deg_to_rad(65.0)


static func initial_map(seed_value: int = 1) -> Dictionary:
	var variant := posmod(seed_value, 4)
	match variant:
		0: # Riverbend Boulevard: long wavy S-curve N-S avenue + sweeping cross street, 5 houses
			return {
				"name": "Riverbend %d" % seed_value,
				"nodes": [{"id": "A", "pos": [0.0, 0.0]}],
				"roads": [
					{"a": "A", "angle": -90, "length": 42.0, "bend": 14.0, "wave": 5.5, "offscreen_tail": OFFSCREEN_TAIL},
					{"a": "A", "angle": 0, "length": 38.0, "bend": -18.0, "wave": -3.5, "offscreen_tail": OFFSCREEN_TAIL},
					{"a": "A", "angle": 90, "length": 42.0, "bend": 14.0, "wave": -5.5, "offscreen_tail": OFFSCREEN_TAIL},
					{"a": "A", "angle": 180, "length": 38.0, "bend": -18.0, "wave": 3.5, "offscreen_tail": OFFSCREEN_TAIL},
				],
				"houses": [
					{"road": 0, "lane": "ba", "from_a": 13.0, "residents": 20},
					{"road": 0, "lane": "ab", "from_a": 24.0, "residents": 20},
					{"road": 1, "lane": "ba", "from_a": 16.0, "residents": 20},
					{"road": 2, "lane": "ba", "from_a": 15.0, "residents": 20},
					{"road": 3, "lane": "ba", "from_a": 15.0, "residents": 20},
				],
			}
		1: # Hillside Y-Fork: sweeping 3-way wavy avenues, 5 houses
			return {
				"name": "Hillside Fork %d" % seed_value,
				"nodes": [{"id": "A", "pos": [0.0, 0.0]}],
				"roads": [
					{"a": "A", "angle": -92, "length": 42.0, "bend": -20.0, "wave": 5.0, "offscreen_tail": OFFSCREEN_TAIL},
					{"a": "A", "angle": 28, "length": 42.0, "bend": 20.0, "wave": -5.0, "offscreen_tail": OFFSCREEN_TAIL},
					{"a": "A", "angle": 150, "length": 42.0, "bend": -18.0, "wave": 4.8, "offscreen_tail": OFFSCREEN_TAIL},
				],
				"houses": [
					{"road": 0, "lane": "ba", "from_a": 12.5, "residents": 20},
					{"road": 0, "lane": "ab", "from_a": 23.5, "residents": 20},
					{"road": 1, "lane": "ba", "from_a": 13.0, "residents": 20},
					{"road": 1, "lane": "ab", "from_a": 24.0, "residents": 20},
					{"road": 2, "lane": "ba", "from_a": 15.5, "residents": 20},
				],
			}
		2: # Diagonal Crossroads: rotated ~35 deg breaking the vertical/horizontal grid, 5 houses
			return {
				"name": "Briar Cross %d" % seed_value,
				"nodes": [{"id": "A", "pos": [0.0, 0.0]}],
				"roads": [
					{"a": "A", "angle": -55, "length": 40.0, "bend": 18.0, "wave": 4.5, "offscreen_tail": OFFSCREEN_TAIL},
					{"a": "A", "angle": 35, "length": 38.0, "bend": -16.0, "wave": -4.2, "offscreen_tail": OFFSCREEN_TAIL},
					{"a": "A", "angle": 125, "length": 42.0, "bend": 18.0, "wave": 4.5, "offscreen_tail": OFFSCREEN_TAIL},
					{"a": "A", "angle": 215, "length": 38.0, "bend": -14.0, "wave": -4.0, "offscreen_tail": OFFSCREEN_TAIL},
				],
				"houses": [
					{"road": 0, "lane": "ba", "from_a": 13.0, "residents": 20},
					{"road": 1, "lane": "ba", "from_a": 14.5, "residents": 20},
					{"road": 2, "lane": "ba", "from_a": 12.5, "residents": 20},
					{"road": 2, "lane": "ab", "from_a": 23.5, "residents": 20},
					{"road": 3, "lane": "ba", "from_a": 14.0, "residents": 20},
				],
			}
		_: # Coastal T-Boulevard: wavy main boulevard met by a scenic curved side-street, 5 houses
			return {
				"name": "Coastal Bend %d" % seed_value,
				"nodes": [{"id": "A", "pos": [0.0, 0.0]}],
				"roads": [
					{"a": "A", "angle": -86, "length": 42.0, "bend": 18.0, "wave": 5.6, "offscreen_tail": OFFSCREEN_TAIL},
					{"a": "A", "angle": 4, "length": 40.0, "bend": -22.0, "wave": 4.0, "offscreen_tail": OFFSCREEN_TAIL},
					{"a": "A", "angle": 94, "length": 42.0, "bend": -18.0, "wave": -5.6, "offscreen_tail": OFFSCREEN_TAIL},
				],
				"houses": [
					{"road": 0, "lane": "ba", "from_a": 12.5, "residents": 20},
					{"road": 0, "lane": "ab", "from_a": 24.0, "residents": 20},
					{"road": 1, "lane": "ba", "from_a": 14.0, "residents": 20},
					{"road": 2, "lane": "ba", "from_a": 12.5, "residents": 20},
					{"road": 2, "lane": "ab", "from_a": 24.0, "residents": 20},
				],
			}


static func can_expand(world) -> bool:
	if world.intersections.size() >= MAX_NODES:
		return false
	return not _expandable_stubs(world).is_empty()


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
	var out: Array = []
	for r in world.roads:
		if r.b != null or r.a == null:
			continue
		var p: Vector2 = _expand_point(r)
		if absf(p.x) > EXPAND_X_LIMIT or absf(p.y) > EXPAND_Y_LIMIT:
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
			out.append(r)
	return out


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


## Extend one outer stub road at its playable `expand_pos` into a brand-new intersection
## with wavy curved off-screen stubs and multiple visible houses per road.
static func expand(world, rng: RandomNumberGenerator) -> Dictionary:
	var stubs := _expandable_stubs(world)
	if world.intersections.size() >= MAX_NODES or stubs.is_empty():
		return {"ok": false}
	# Prefer vertical-ish expansion first so the town grows tall for portrait phones
	var ordered := stubs.duplicate()
	for i in range(ordered.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp = ordered[i]
		ordered[i] = ordered[j]
		ordered[j] = tmp
	if world.intersections.size() <= 2:
		ordered.sort_custom(func(x, y): return absf(_expand_dir(x).y) > absf(_expand_dir(y).y))

	var r: Dictionary = {}
	var kept_specs: Array = []
	for cand in ordered:
		var cand_pos: Vector2 = _expand_point(cand)
		var end_dir: Vector2 = _expand_dir(cand)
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
			var play_len := rng.randf_range(35.0, 43.0)
			var bend := 0.0
			if rng.randf() < 0.78:
				var bmag := rng.randf_range(12.0, 24.0)
				bend = bmag if rng.randf() < 0.5 else -bmag
			var wave := 0.0
			if rng.randf() < 0.72:
				var wmag := rng.randf_range(3.2, 5.4)
				wave = wmag if rng.randf() < 0.5 else -wmag
			var spec := _try_stub_spec(world, cand, cand_pos, d, play_len, bend, wave)
			if spec.is_empty():
				spec = _try_stub_spec(world, cand, cand_pos, d, play_len, bend * 0.5, 0.0)
			if spec.is_empty():
				spec = _try_stub_spec(world, cand, cand_pos, d, 30.0, 0.0, 0.0)
			if not spec.is_empty():
				valid_specs.append(spec)
				chosen_dirs.append(d)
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

	# Add 2-3 new visible houses along the newly created stubs (allowing multiple per road)
	var added_houses := 0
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


static func _try_stub_spec(world, skip_road: Dictionary, origin: Vector2, dir: Vector2, play_len: float, bend_deg: float, wave_amp: float) -> Dictionary:
	var info := MapBuilder.make_stub_center_path(origin, dir, play_len, bend_deg, wave_amp, OFFSCREEN_TAIL)
	# Check clearance only for the playable stretch (off-screen tails run past the viewport)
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
