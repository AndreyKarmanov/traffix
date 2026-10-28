extends RefCounted
## Network building, conflicts, routing and long-run invariants on the town map.

const Tuning = preload("res://sim/tuning.gd")
const World = preload("res://sim/world.gd")
const Car = preload("res://sim/car.gd")
const MapBuilder = preload("res://sim/map_builder.gd")

const CROSS := "res://data/maps/cross.json"
const TOWN := "res://data/maps/town.json"

var a


func _world(path: String, overrides: Dictionary = {}, seed_value := 3):
	var w = World.new(Tuning.from_dict(overrides), seed_value, MapBuilder.load_file(path))
	w.spawning_enabled = false
	return w


func _node(w, name: String):
	for n in w.intersections:
		if n.name == name:
			return n
	return null


func _tap_all(w, tick_index: int, every_ticks: int) -> void:
	for n in w.intersections:
		if (tick_index + n.id * 37) % every_ticks == 0:
			n.light.tap()


# --- Building --------------------------------------------------------------

func test_maps_validate() -> void:
	for path in [CROSS, TOWN]:
		var w = _world(path)
		var net := {"intersections": w.intersections, "lanes": w.lanes, "houses": w.houses}
		var problems := MapBuilder.validate(net)
		a.eq(problems, [], path)


func test_town_has_varied_intersections() -> void:
	var w = _world(TOWN)
	var degrees := {}
	for n in w.intersections:
		degrees[n.name] = n.arms.size()
	a.eq(degrees, {"A": 4, "B": 4, "C": 3, "D": 4, "F": 3, "H": 2})
	a.eq(_node(w, "C").light.phases.size(), 2, "Y junction: never more than two phases")
	a.eq(_node(w, "F").light.phases.size(), 2, "T junction: through road + stem")
	a.is_true(not _node(w, "H").light.is_tappable(), "a bend needs no light")
	a.is_true(_node(w, "A").light.is_tappable())


func test_cross_phases_pair_opposite_arms() -> void:
	var w = _world(CROSS)
	a.eq(w.intersections[0].light.phases, [[0, 2], [1, 3]])


func test_lanes_are_paired_and_linked() -> void:
	var w = _world(TOWN)
	for lane in w.lanes:
		a.eq(lane.opposite.opposite, lane)
		a.is_true(lane.length > 0.0)
		if lane.to_node != null:
			a.eq(lane.to_node.arms[lane.to_arm].in_lane, lane)
		if lane.from_node != null:
			a.eq(lane.from_node.arms[lane.from_arm].out_lane, lane)


func test_box_paths_join_the_lanes() -> void:
	for path in [CROSS, TOWN]:
		var w = _world(path)
		for n in w.intersections:
			for fa in n.arms:
				for ta in n.arms:
					if fa == ta:
						continue
					var m = n.movement(fa.index, ta.index)
					var start: Vector2 = m.pose(0.0).pos
					var end: Vector2 = m.pose(m.length).pos
					a.near(start.distance_to(fa.in_lane.end), 0.0, 0.001, "%s %d->%d start" % [n.name, fa.index, ta.index])
					a.near(end.distance_to(ta.out_lane.start), 0.0, 0.001, "%s %d->%d end" % [n.name, fa.index, ta.index])
					a.is_true(m.length > 1.0, "path has length")


func test_conflicts_on_a_four_way() -> void:
	var n = _world(CROSS).intersections[0]
	var N := 0
	var E := 1
	var S := 2
	var W := 3
	a.is_true(n.conflicts(N, E, S, N), "left vs opposing straight")
	a.is_true(n.conflicts(N, E, S, E), "left vs opposing right merge")
	a.is_true(n.conflicts(N, S, E, W), "cross traffic")
	a.is_true(n.conflicts(N, S, S, W), "straight vs opposing left")
	a.is_true(not n.conflicts(N, S, S, N), "opposing straights")
	a.is_true(not n.conflicts(N, S, N, W), "same lane")
	a.is_true(not n.conflicts(N, E, S, W), "opposing lefts pass each other")
	a.is_true(not n.conflicts(N, S, S, E), "straight vs opposing right")


func test_conflicts_on_a_t_junction() -> void:
	var c = _node(_world(TOWN), "C")
	# arms sorted clockwise: N (to A), E (to D), SW (to H)
	a.eq(c.arms.size(), 3)
	a.is_true(c.conflicts(0, 2, 1, 2), "merge into the same lane")
	a.is_true(not c.conflicts(0, 1, 1, 0), "opposite-ish straight-throughs")
	a.is_true(c.conflicts(0, 1, 2, 0) or c.conflicts(0, 1, 2, 1), "stem crosses the through road")


# --- Routing ---------------------------------------------------------------

func test_route_follows_the_shortest_path() -> void:
	var w = _world(TOWN)
	var entry = w.roads[5].lane_ba # A, from the north edge
	var exit = w.roads[7].lane_ab # B, to the north edge
	var route: Array = w.route_between(entry, exit)
	a.eq(route, [entry, w.roads[0].lane_ab, exit])


func test_routes_are_contiguous_and_never_u_turn() -> void:
	var w = _world(TOWN)
	var routes := 0
	for entry in w.lanes.filter(func(l): return l.is_entry()):
		for exit in w.lanes.filter(func(l): return l.is_exit()):
			var route: Array = w.route_between(entry, exit)
			if route.is_empty():
				continue
			routes += 1
			for i in route.size() - 1:
				var cur = route[i]
				var nxt = route[i + 1]
				a.eq(nxt.from_node, cur.to_node, "joined")
				a.is_true(nxt.from_arm != cur.to_arm, "no u-turn")
	a.is_true(routes > 40, "most entries reach most exits")


func test_every_house_is_reachable_from_the_outside_and_back() -> void:
	var w = _world(TOWN)
	for h in w.houses:
		var out_ok := false
		for exit in w.lanes.filter(func(l): return l.is_exit()):
			out_ok = out_ok or not w.route_between(h.lane, exit).is_empty()
		a.is_true(out_ok, "house %d can leave" % h.id)
		var in_ok := false
		for entry in w.lanes.filter(func(l): return l.is_entry()):
			in_ok = in_ok or not w.route_between(entry, h.home_lane).is_empty()
		a.is_true(in_ok, "house %d can be reached" % h.id)


func test_nearest_tappable_skips_bends() -> void:
	var w = _world(TOWN)
	var h = _node(w, "H")
	var id: int = w.nearest_tappable(h.pos, 10.0)
	a.eq(id, -1, "no tappable light near the bend")
	a.eq(w.nearest_tappable(_node(w, "B").pos + Vector2(2, 2)), _node(w, "B").id)


# --- Soak ------------------------------------------------------------------

func _check_invariants(w, label: String) -> bool:
	for lane in w.lanes:
		for i in range(1, lane.cars.size()):
			if lane.cars[i - 1].s - lane.cars[i].s < w.tuning.car_spacing - 0.01:
				a.is_true(false, "%s: spacing broken on lane %d" % [label, lane.id])
				return false
		for c in lane.cars:
			if c.s > lane.length + 0.01 or c.s < -0.01:
				a.is_true(false, "%s: car off lane %d at s=%f" % [label, lane.id, c.s])
				return false
	for n in w.intersections:
		for i in n.box_cars.size():
			for j in range(i + 1, n.box_cars.size()):
				var p = n.box_cars[i]
				var q = n.box_cars[j]
				if n.conflicts(p.from_arm, p.to_arm, q.from_arm, q.to_arm):
					a.is_true(false, "%s: conflicting cars share box %s" % [label, n.name])
					return false
	return true


func test_town_soak_keeps_invariants() -> void:
	var w = _world(TOWN, {"red_light_limit": 1000.0, "spawn_interval": 1.0, "max_backlog": 100}, 11)
	w.spawning_enabled = true
	for step in int(240.0 / World.STEP):
		w.tick(World.STEP)
		_tap_all(w, step, 200)
		if step % 6 == 0 and not _check_invariants(w, "step %d" % step):
			return
	a.is_true(w.exited_count > 40, "traffic flows (exited %d)" % w.exited_count)


func test_town_full_day_everyone_gets_home() -> void:
	var w = _world(TOWN, {"red_light_limit": 1000.0, "max_backlog": 100}, 5)
	var total := 0
	for h in w.houses:
		total += h.at_home
	w.spawning_enabled = true
	w.set_phase(World.Phase.MORNING)
	var step := 0
	while w.exited_count < total and step < int(900.0 / World.STEP):
		w.tick(World.STEP)
		_tap_all(w, step, 200)
		step += 1
	a.eq(w.exited_count, total, "all left")
	w.set_phase(World.Phase.EVENING)
	step = 0
	while w.arrived_count < total and step < int(900.0 / World.STEP):
		w.tick(World.STEP)
		_tap_all(w, step, 200)
		step += 1
	a.eq(w.arrived_count, total, "all returned")
	for h in w.houses:
		a.eq(h.at_home, h.residents)
	a.eq(w.car_count(), 0)
	a.eq(w.lives, 3)


func test_town_is_deterministic() -> void:
	var results: Array = []
	for i in 2:
		var w = _world(TOWN, {"red_light_limit": 1000.0, "spawn_interval": 1.0, "max_backlog": 100}, 21)
		w.spawning_enabled = true
		for step in int(60.0 / World.STEP):
			w.tick(World.STEP)
			_tap_all(w, step, 200)
		results.append([w.exited_count, w.all_cars().map(func(c): return [c.id, c.lane.id, snappedf(c.s, 0.0001)])])
	a.eq(results[0], results[1])
