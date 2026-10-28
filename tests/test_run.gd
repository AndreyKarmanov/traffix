extends RefCounted
## Car kinds, trucks, rounds, the card upgrades and the roguelike run loop.
## Arm indices on the crossroads: N=0, E=1, S=2, W=3.

const Tuning = preload("res://sim/tuning.gd")
const World = preload("res://sim/world.gd")
const Run = preload("res://sim/run.gd")
const MapBuilder = preload("res://sim/map_builder.gd")
const Ctl = preload("res://sim/intersection.gd").Ctl

const N := 0
const E := 1
const S := 2
const W := 3
const CROSS := "res://data/maps/cross.json"
const TOWN := "res://data/maps/town.json"

var a


func _world(overrides: Dictionary = {}, map_path := CROSS, seed_value := 7):
	var w = World.new(Tuning.from_dict(overrides), seed_value, MapBuilder.load_file(map_path))
	w.spawning_enabled = false
	return w


func _in_lane(w, arm: int):
	return w.intersections[0].arms[arm].in_lane


func _out_lane(w, arm: int):
	return w.intersections[0].arms[arm].out_lane


func _put(w, from_arm: int, to_arm: int, s := 0.0):
	var route := [_in_lane(w, from_arm), _out_lane(w, to_arm)]
	var car = w.new_car(route)
	car.s = s
	route[0].insert_car(car)
	return car


func _run(w, seconds: float) -> void:
	for i in int(seconds / World.STEP):
		w.tick(World.STEP)


func _run_until(w, cond: Callable, max_seconds: float) -> float:
	var t := 0.0
	while t < max_seconds and not cond.call():
		w.tick(World.STEP)
		t += World.STEP
	return t


func _auto(w, interval := 3.0) -> void:
	for n in w.intersections:
		n.auto_interval = interval


func _line(w) -> float:
	return _in_lane(w, N).length


# --- Car kinds --------------------------------------------------------------

func test_car_kinds_set_speed_and_length() -> void:
	var w = _world({"car_types": [{"id": "slow", "weight": 1, "speed": 0.5, "length": 1.0}], "spawn_interval": 1.0})
	w.spawning_enabled = true
	_run(w, 2.5)
	var cars: Array = w.all_cars()
	a.is_true(cars.size() > 0)
	for c in cars:
		a.eq(c.type_id, "slow")
		a.near(c.speed, w.tuning.car_speed * 0.5)


func test_kinds_are_mixed_by_weight() -> void:
	var w = _world({"car_types": Tuning.load_default().car_types, "spawn_interval": 0.5, "red_light_limit": 1000.0, "max_backlog": 100})
	w.spawning_enabled = true
	var seen := {}
	for i in 60 * 60:
		w.tick(World.STEP)
		for c in w.all_cars():
			seen[c.type_id] = true
		if i % 600 == 0:
			w.tap_light()
	a.is_true(seen.has("car") and seen.has("fast") and seen.has("slow") and seen.has("truck"), "all kinds appear: %s" % str(seen.keys()))


func test_fast_car_queues_behind_slow_car() -> void:
	var w = _world()
	w.tap_light() # N/S red
	_run(w, 1.0)
	var slow = _put(w, N, S, 6.0)
	slow.speed = w.tuning.car_speed * 0.5
	var fast = _put(w, N, S, 0.0)
	fast.speed = w.tuning.car_speed * 1.5
	_run(w, 8.0)
	var lane = _in_lane(w, N)
	a.eq(lane.cars.size(), 2)
	a.eq(lane.cars[0], slow)
	a.is_true(slow.s - fast.s >= slow.gap_behind - 0.001, "no overlap")
	a.near(slow.s, _line(w), 0.001, "front car at the stop line")


func test_trucks_keep_a_longer_gap() -> void:
	var w = _world()
	w.tap_light()
	_run(w, 1.0)
	var truck = _put(w, N, S, 12.0)
	w._apply_type(truck, {"id": "truck", "speed": 1.0, "length": 1.5})
	var car = _put(w, N, S, 0.0)
	_run(w, 6.0)
	a.near(truck.gap_behind, w.tuning.car_spacing + 0.5 * w.tuning.car_length, 0.001)
	a.is_true(truck.s - car.s >= truck.gap_behind - 0.001, "gap behind a truck")


# --- Delivery trucks -----------------------------------------------------------

func _truck_world(chance: float, map_path := CROSS):
	var w = _world({"car_types": [{"id": "truck", "weight": 1, "speed": 1.0, "length": 1.5, "delivery": true}], "truck_continue_chance": chance, "red_light_limit": 1000.0}, map_path)
	_auto(w)
	w._request_spawn()
	return w


func test_truck_visits_a_house_then_leaves() -> void:
	var w = _truck_world(0.0)
	_run_until(w, func(): return w.exited_count == 1, 120.0)
	a.eq(w.delivery_count, 1)
	a.eq(w.exited_count, 1)
	a.eq(w.car_count(), 0)


func test_truck_stops_at_the_house_and_is_not_impatient() -> void:
	var w = _truck_world(0.0)
	_run_until(w, func(): return w.delivery_count == 1, 60.0)
	var truck = w.all_cars()[0]
	a.is_true(truck.dwell > 0.0 and truck.stopped)
	var s0: float = truck.s
	_run(w, 0.5)
	a.eq(truck.s, s0, "does not move while unloading")
	a.eq(truck.wait_time, 0.0)


func test_truck_can_keep_visiting_houses() -> void:
	var w = _truck_world(1.0, TOWN)
	_run(w, 120.0)
	a.is_true(w.delivery_count >= 2, "visited %d houses" % w.delivery_count)
	a.eq(w.lives, w.tuning.lives)


func test_truck_blocks_the_lane_while_unloading() -> void:
	var w = _truck_world(0.0)
	_run_until(w, func(): return w.delivery_count == 1, 60.0)
	var truck = w.all_cars()[0]
	var behind = w.new_car([truck.lane])
	behind.s = truck.s - 9.0
	truck.lane.insert_car(behind)
	behind.route = [truck.lane]
	_run(w, 0.4)
	a.is_true(behind.s <= truck.s - truck.gap_behind + 0.001, "queued behind the truck")


# --- Controls -------------------------------------------------------------------

func test_upgrade_rules() -> void:
	var w = _world({}, TOWN)
	var bend = null
	for n in w.intersections:
		if n.arms.size() == 2:
			bend = n
	a.is_true(bend != null)
	a.is_true(not w.can_apply("stop_sign", bend.id), "a bend is not a junction")
	a.is_true(w.can_apply("stop_sign", 0))
	a.is_true(w.apply_card("stop_sign", 0))
	a.is_true(not w.can_apply("roundabout", 0), "one control per junction")
	a.is_true(not w.can_apply("timer_light", 0))
	a.is_true(not w.apply_card("stop_sign", 0))
	a.is_true(not w.can_apply("stop_sign", 999))
	a.is_true(w.can_apply("fast_road", 0))
	a.is_true(w.apply_card("fast_road", 0))
	a.is_true(not w.can_apply("fast_road", 0))
	w.lives = w.tuning.extra_life_cap
	a.is_true(not w.can_apply("extra_life", 0), "life cap")
	w.lives = 1
	a.is_true(w.apply_card("extra_life", 0))
	a.eq(w.lives, 2)


func test_stop_sign_lets_one_car_through_at_a_time() -> void:
	var w = _world({"red_light_limit": 1000.0})
	a.is_true(w.apply_card("stop_sign", 0))
	a.is_true(not w.intersections[0].is_tappable(), "nothing to tap")
	a.eq(w.nearest_tappable(w.intersections[0].pos), -1)
	var cars: Array = []
	for pair in [[N, S], [S, N], [E, W], [W, E]]:
		cars.append(_put(w, pair[0], pair[1], _line(w) - 0.1))
	_run(w, 0.2)
	a.eq(w.intersections[0].box_cars.size(), 0, "everyone stops first")
	var worst := 0
	var ticks := 0
	while w.exited_count < 4 and ticks < 60 * 40:
		w.tick(World.STEP)
		ticks += 1
		worst = maxi(worst, w.intersections[0].box_cars.size())
	a.eq(w.exited_count, 4)
	a.eq(worst, 1, "never two cars in the box")


func test_stop_sign_serves_the_longest_waiting_car_first() -> void:
	var w = _world({"red_light_limit": 1000.0})
	w.apply_card("stop_sign", 0)
	var first = _put(w, E, W, _line(w) - 0.1)
	_run(w, 0.3)
	var second = _put(w, N, S, _line(w) - 0.1)
	_run_until(w, func(): return first.route_idx > 0, 20.0)
	a.is_true(first.route_idx > 0, "E went first")
	a.eq(second.route_idx, 0, "N waits its turn")


func test_roundabout_ring_geometry() -> void:
	var w = _world()
	a.is_true(w.apply_card("roundabout", 0))
	var n = w.intersections[0]
	a.eq(n.control, Ctl.ROUNDABOUT)
	var straight: Dictionary = n.movement(N, S).pass_dist
	a.is_true(straight.has(W) and not straight.has(E) and not straight.has(S), "N to S sweeps past W: %s" % str(straight.keys()))
	a.eq(n.movement(N, W).pass_dist.size(), 0, "a right turn passes nobody")
	var left: Dictionary = n.movement(N, E).pass_dist
	a.is_true(left.has(W) and left.has(S), "a left turn goes most of the way round")
	a.is_true(n.box_length(N, E) > n.box_length(N, S) and n.box_length(N, S) > n.box_length(N, W))


func test_roundabout_lets_opposite_straight_flows_run_together() -> void:
	var w = _world({"red_light_limit": 1000.0})
	w.apply_card("roundabout", 0)
	_put(w, N, S, _line(w) - 0.1)
	_put(w, S, N, _line(w) - 0.1)
	var both := false
	for i in 60 * 10:
		w.tick(World.STEP)
		if w.intersections[0].box_cars.size() == 2:
			both = true
	a.is_true(both, "two cars in the ring at once")
	a.eq(w.exited_count, 2)


func test_roundabout_yields_to_the_ring() -> void:
	var w = _world({"red_light_limit": 1000.0})
	w.apply_card("roundabout", 0)
	# E to W sweeps past the N entry, so a car from N must wait for it
	var ew = _put(w, E, W, _line(w) - 0.1)
	_run(w, 0.1)
	var ns = _put(w, N, S, _line(w) - 0.1)
	_run(w, 0.1)
	a.eq(ew.place, ew.Place.BOX)
	a.eq(ns.place, ns.Place.LANE, "N waits while E is going round")
	_run_until(w, func(): return w.exited_count == 2, 20.0)
	a.eq(w.exited_count, 2)


func test_roundabout_soak_on_the_town() -> void:
	var w = _world({"red_light_limit": 1000.0, "spawn_interval": 1.0, "max_backlog": 100, "wear_cars": {}}, TOWN, 5)
	w.spawning_enabled = true
	for id in [0, 1, 2]:
		w.apply_card("roundabout", id)
	_auto(w)
	for i in 60 * 120:
		w.tick(World.STEP)
	w.spawning_enabled = false
	_run_until(w, func(): return w.car_count() == 0 and w.pending_count() == 0, 120.0)
	a.eq(w.car_count(), 0, "traffic drains through roundabouts")
	a.eq(w.lives, w.tuning.lives)


func test_stop_sign_soak_on_the_town() -> void:
	var w = _world({"red_light_limit": 1000.0, "spawn_interval": 1.5, "max_backlog": 100, "wear_cars": {}}, TOWN, 6)
	w.spawning_enabled = true
	for id in [0, 1]:
		w.apply_card("stop_sign", id)
	_auto(w)
	for i in 60 * 120:
		w.tick(World.STEP)
		for n in w.intersections:
			if n.control == Ctl.STOP and n.box_cars.size() > 1:
				a.failures.append("two cars in stop-sign box")
				return
	w.spawning_enabled = false
	_run_until(w, func(): return w.car_count() == 0 and w.pending_count() == 0, 180.0)
	a.eq(w.car_count(), 0)


func test_right_on_red_lets_right_turns_go() -> void:
	var w = _world({"red_light_limit": 1000.0})
	w.tap_light() # E/W green, N/S red
	_run(w, 1.0)
	var turner = _put(w, N, W, _line(w) - 0.1)
	var straight = _put(w, S, N, _line(w) - 0.1)
	_run(w, 5.0)
	a.eq(turner.place, turner.Place.LANE, "no slip lane yet")
	a.eq(turner.route_idx, 0)
	a.is_true(w.apply_card("right_on_red", 0))
	_run(w, 3.0)
	a.eq(turner.route_idx, 1, "right turn went on red")
	a.eq(straight.route_idx, 0, "straight traffic still waits")


func test_timer_light_flips_itself() -> void:
	var w = _world()
	a.is_true(w.apply_card("timer_light", 0))
	var n = w.intersections[0]
	a.eq(n.light.target, 0)
	_run(w, w.tuning.auto_light_interval + 0.5)
	a.eq(n.light.target, 1)
	_run(w, w.tuning.auto_light_interval)
	a.eq(n.light.target, 0)


func test_tapping_resets_the_timer() -> void:
	var w = _world()
	w.apply_card("timer_light", 0)
	_run(w, w.tuning.auto_light_interval - 1.0)
	w.tap_light()
	_run(w, 2.0)
	a.eq(w.intersections[0].light.target, 1, "no extra flip right after a tap")


func test_fast_junction_crosses_quicker() -> void:
	var base = _world()
	_put(base, N, S)
	var t0 := _run_until(base, func(): return base.exited_count == 1, 30.0)
	var fast = _world()
	fast.apply_card("fast_intersection", 0)
	_put(fast, N, S)
	var t1 := _run_until(fast, func(): return fast.exited_count == 1, 30.0)
	a.is_true(t1 < t0 - 0.2, "faster: %.2f vs %.2f" % [t1, t0])


func test_fast_road_speeds_cars_up() -> void:
	var w = _world()
	var lane = _out_lane(w, N)
	var road: int = -1
	for r in w.roads:
		if r.lane_ab == lane or r.lane_ba == lane:
			road = r.index
	a.is_true(w.apply_card("fast_road", road))
	var car = w.new_car([lane])
	lane.insert_car(car)
	_run(w, 1.0)
	a.near(car.s, w.tuning.car_speed * w.tuning.fast_road_mult, 0.2)


func test_patience_delays_the_explosion() -> void:
	var w = _world({"red_light_limit": 2.0})
	w.tap_light()
	_run(w, 1.0)
	var car = _put(w, N, S, _line(w) - 0.1)
	a.is_true(w.apply_card("patience", 0))
	_run(w, 5.0)
	a.eq(w.lives, w.tuning.lives, "still waiting after the normal limit")
	_run(w, 3.0)
	a.eq(w.lives, w.tuning.lives - 1, "explodes after the bonus")


# --- Flow ---------------------------------------------------------------------

func _flow_world(overrides := {}, map_path := CROSS, seed_value := 4):
	var o := {"red_light_limit": 1000.0, "max_backlog": 100}
	o.merge(overrides, true)
	var w = _world(o, map_path, seed_value)
	w.spawning_enabled = true
	w.flow = true
	_auto(w)
	return w


func test_pace_speeds_up_with_lulls() -> void:
	var w = _flow_world()
	var early: float = w.spawn_interval()
	w.time = 200.0
	var late: float = w.spawn_interval()
	a.is_true(late < early, "later is busier")
	a.is_true(late >= w.tuning.flow_min_interval - 0.0001)
	w.time = w.tuning.lull_period * 3.0 - 1.0
	var lull: float = w.spawn_interval()
	w.time = w.tuning.lull_period * 3.0 - 20.0
	a.is_true(lull > w.spawn_interval() * 2.0, "a lull slows traffic")


func test_flow_mixes_directions_and_keeps_going() -> void:
	var w = _flow_world({"spawn_interval": 1.0, "flow_start_interval": 1.0, "flow_min_interval": 1.0, "emergency_start": 9999.0, "hazard_start": 9999.0}, TOWN, 5)
	_run(w, 120.0)
	a.is_true(w.arrived_count > 0 and w.exited_count > 0, "cars go both ways")
	a.eq(w.lives, w.tuning.lives)
	a.is_true(w.stats.completed == w.arrived_count + w.exited_count)
	a.is_true(w.history.size() > 30, "history is sampled")
	a.is_true(w.stats.total_wait >= 0.0)


# --- Hazards --------------------------------------------------------------------

func test_a_crash_blocks_the_lane_until_tapped_clear() -> void:
	var w = _world({"red_light_limit": 1000.0})
	w.flow = true
	_auto(w)
	var lane = _in_lane(w, N)
	var front = _put(w, N, S, 12.0)
	var back = _put(w, N, S, 0.0)
	front.crashed = true
	front.crash_hp = 2
	_run(w, 4.0)
	a.near(front.s, 12.0, 0.001, "crashed car stays put")
	a.is_true(back.s <= 12.0 - front.gap_behind + 0.01, "queues behind it")
	a.is_true(w.tap_hazard(lane.point_at(12.0) + Vector2(1, 0)))
	a.is_true(lane.cars.has(front), "one tap is not enough")
	a.is_true(w.tap_hazard(lane.point_at(12.0)))
	a.is_true(not lane.cars.has(front))
	a.eq(w.stats.cleared, 1)
	_run(w, 5.0)
	a.is_true(back.s > 12.0 or back.route_idx > 0, "traffic flows again")
	a.is_true(not w.tap_hazard(Vector2(500, 500)), "nothing to tap far away")


func test_a_crashed_car_does_not_explode() -> void:
	var w = _world({"red_light_limit": 2.0})
	var c = _put(w, N, S, 12.0)
	c.crashed = true
	c.crash_hp = 2
	_run(w, 10.0)
	a.eq(w.lives, w.tuning.lives)


func test_roadworks_close_the_junction_until_cleared() -> void:
	var w = _world({"red_light_limit": 1000.0})
	var n = w.intersections[0]
	n.construction = 3
	var car = _put(w, N, S, _line(w) - 0.1)
	_run(w, 6.0)
	a.eq(car.route_idx, 0, "held at the line")
	for i in 3:
		a.is_true(w.tap_hazard(n.pos))
	a.eq(n.construction, 0)
	_run(w, 8.0)
	a.is_true(car.route_idx > 0 or w.exited_count == 1, "crosses once open")


func test_hazards_appear_over_time_in_flow() -> void:
	var w = _flow_world({"hazard_start": 5.0, "hazard_min_gap": 3.0, "hazard_max_gap": 4.0, "max_hazards": 5, "spawn_interval": 1.0, "flow_start_interval": 1.0}, TOWN, 8)
	_run(w, 90.0)
	a.is_true(w.stats.crashes + w.stats.roadworks > 0, "something went wrong on the roads")


# --- Building -------------------------------------------------------------------------

func test_house_spot_needs_room_beside_a_road() -> void:
	var w = _world({}, TOWN)
	var road = w.roads[1]
	var mid: Vector2 = (road.p_a + road.p_b) / 2.0
	var side: Vector2 = Vector2(-road.dir.y, road.dir.x)
	var spot: Dictionary = {}
	for k in [1.0, -1.0]:
		spot = w.house_spot(mid + side * k * w.tuning.house_offset() + road.dir * 4.0)
		if not spot.is_empty():
			break
	a.is_true(not spot.is_empty(), "a free stretch of road takes a house")
	a.is_true(w.house_spot(Vector2(900, 900)).is_empty(), "nothing out in the grass")
	var near: Vector2 = w.house_center(w.houses[0]) + Vector2(0.5, 0)
	var snapped: Dictionary = w.house_spot(near)
	if not snapped.is_empty():
		var c: Vector2 = snapped.lane.point_at(snapped.s) + Vector2(-snapped.lane.heading.y, snapped.lane.heading.x) * w.tuning.house_offset()
		for h in w.houses:
			a.is_true(w.house_center(h).distance_to(c) >= 7.0, "a snapped house never overlaps another")


func test_a_built_house_sends_cars() -> void:
	var w = _flow_world({}, TOWN, 3)
	var before: int = w.houses.size()
	var placed := false
	for road in w.roads:
		for k in [1.0, -1.0]:
			var side: Vector2 = Vector2(-road.dir.y, road.dir.x) * k * w.tuning.house_offset()
			for t in [0.3, 0.5, 0.7]:
				if not placed:
					placed = w.build_house(road.p_a.lerp(road.p_b, t) + side)
	a.is_true(placed)
	a.eq(w.houses.size(), before + 1)
	var h = w.houses.back()
	a.eq(h.at_home, w.tuning.house_residents)
	a.is_true(h.home_lane == h.lane.opposite)


# --- Run: pickups and supply ---------------------------------------------------------

func _run_object(settings := {}):
	var s := {"max_pickups": 3, "pickup_ttl": 5.0, "first_drop": 1, "drop_gap_min": 2, "drop_gap_max": 3, "pickup_radius": 9.0}
	s.merge(settings, true)
	return Run.new(Tuning.from_dict({"red_light_limit": 1000.0, "max_backlog": 100, "flow_start_interval": 1.0, "flow_min_interval": 1.0}), 3, MapBuilder.load_file(TOWN), null, s)


func test_run_starts_in_flow_with_nothing_held() -> void:
	var r = _run_object()
	a.is_true(r.world.flow)
	a.eq(r.state, Run.State.PLAYING)
	a.is_true(r.pickups.is_empty())


func test_cards_drop_on_the_map_and_are_used_when_collected() -> void:
	var r = _run_object()
	var t := 0.0
	while r.pickups.is_empty() and t < 200.0:
		r.advance(0.1)
		t += 0.1
	a.is_true(not r.pickups.is_empty(), "something dropped")
	var p = r.pickups[0]
	a.is_true(r._usable(r.card_def(p.card)), "only usable cards drop")
	var target: String = r.card_def(p.card).target
	a.is_true(r.collect_near(p.pos + Vector2(1, 0)))
	a.eq(r.state, Run.State.PLAYING if target == "none" else Run.State.PLACING)
	a.is_true(not r.collect_near(Vector2(900, 900)))


func test_a_card_applies_to_the_chosen_target() -> void:
	var r = _run_object()
	r.pickups.append({"card": "stop_sign", "pos": Vector2(0, 0), "age": 0.0, "ttl": 99.0})
	a.is_true(r.collect_near(Vector2(0, 0)))
	a.eq(r.state, Run.State.PLACING)
	r.advance(1.0)
	a.eq(r.world.time, 0.0, "paused while choosing")
	var n: int = r.valid_targets("stop_sign")[0]
	a.is_true(not r.place_target(999))
	a.is_true(r.place_target(n))
	a.eq(r.state, Run.State.PLAYING)
	a.eq(r.world.intersections[n].control, r.world.Ctl.STOP)
	a.eq(r.world.stats.cards_played, 1)


func test_instant_cards_apply_on_pickup() -> void:
	var r = _run_object()
	r.world.lives = 1
	r.pickups.append({"card": "extra_life", "pos": Vector2(0, 0), "age": 0.0, "ttl": 99.0})
	a.is_true(r.collect_near(Vector2(0, 0)))
	a.eq(r.world.lives, 2)
	a.eq(r.state, Run.State.PLAYING)


func test_uncollected_cards_expire_and_return_to_supply() -> void:
	var r = _run_object({"max_pickups": 1, "pickup_ttl": 1.0})
	var t := 0.0
	while r.pickups.is_empty() and t < 200.0:
		r.advance(0.1)
		t += 0.1
	var id: String = r.pickups[0].card
	var given: int = r.given[id]
	for i in 30:
		r.advance(0.1)
	a.is_true(r.pickups.is_empty() or r.pickups[0].card != id or r.pickups[0].age < 1.0)
	a.is_true(r.given[id] <= given, "an expired copy is not lost from the supply")


func test_supply_grows_with_cars_completed() -> void:
	var r = _run_object()
	var before: int = r.allowed("roundabout")
	r.world.stats.completed = 200
	a.is_true(r.allowed("roundabout") > before)
	a.is_true(r.allowed("extra_life") > 0 and _supply_zero_at_start())


func _supply_zero_at_start() -> bool:
	return _run_object().allowed("extra_life") == 0


func test_supply_caps_how_many_cards_can_drop() -> void:
	var r = _run_object({"pickup_ttl": 1000.0, "max_pickups": 50})
	var spawned := 0
	for i in 200:
		if r._spawn_pickup():
			spawned += 1
	var supply := 0
	for c in r.cards:
		supply += r.allowed(c.id)
	a.is_true(spawned <= supply, "never more than the run has earned")
	a.is_true(spawned > 0)


func test_house_card_builds_a_house_by_itself() -> void:
	var r = _run_object()
	r.pickups.append({"card": "new_house", "pos": Vector2(0, 0), "age": 0.0, "ttl": 99.0})
	var before: int = r.world.houses.size()
	a.is_true(r.collect_near(Vector2(0, 0)))
	a.eq(r.state, Run.State.PLAYING, "no placing step, nothing to get stuck on")
	a.eq(r.world.houses.size(), before + 1)
	a.eq(r.world.stats.houses_built, 1)


func test_target_card_pauses_until_placed() -> void:
	var r = _run_object()
	r.pickups.append({"card": "stop_sign", "pos": Vector2(0, 0), "age": 0.0, "ttl": 99.0})
	a.is_true(r.collect_near(Vector2(0, 0)))
	a.eq(r.state, Run.State.PLACING)
	var t0: float = r.world.time
	r.advance(1.0)
	a.eq(r.world.time, t0, "paused while placing")


func test_run_ends_when_the_game_is_lost() -> void:
	var r = Run.new(Tuning.from_dict({"red_light_limit": 1.0, "lives": 1, "flow_start_interval": 0.5, "flow_min_interval": 0.5}), 3, MapBuilder.load_file(CROSS))
	var t := 0.0
	while r.state == Run.State.PLAYING and t < 120.0:
		r.advance(0.1)
		t += 0.1
	a.eq(r.state, Run.State.OVER)


func test_card_data_is_complete() -> void:
	var r = _run_object()
	a.is_true(r.cards.size() >= 9 and not r.cards.any(func(c): return c.id == "early_risers"))
	for c in r.cards:
		for key in ["id", "name", "desc", "target", "weight", "color", "start", "per_cars"]:
			a.is_true(c.has(key), "%s has %s" % [c.get("id", "?"), key])
		if c.target in ["intersection", "road", "house", "link"]:
			a.is_true(r._usable(c), "%s has somewhere to go" % c.id)


# --- Wear, ambulances, roads -------------------------------------------------------

func test_automation_wears_out_after_enough_cars() -> void:
	var w = _world({"red_light_limit": 1000.0, "wear_cars": {"roundabout": 3, "stop_sign": 3, "timer_light": 3}}, TOWN)
	var n = w.intersections[0]
	a.is_true(w.apply_card("roundabout", 0))
	a.eq(n.wear, 3)
	for i in 3:
		var lane = n.arms[0].in_lane
		var car = w.new_car([lane, n.arms[1].out_lane])
		w._try_place(car)
		car.s = lane.length - 0.1
		w._enter_box(car, 0.0)
	a.eq(n.control, w.Ctl.LIGHT, "back to a light")
	a.eq(n.wear, 0)
	a.eq(w.stats.worn_out, 1)
	a.is_true(w.can_apply("roundabout", 0), "can be upgraded again")


func test_ambulances_have_a_total_deadline() -> void:
	var w = _world({"red_light_limit": 1000.0}, CROSS)
	w._spawn_ambulance()
	a.is_true(w.pending_count() == 1)
	var car = w._requests.values().filter(func(q): return not q.is_empty())[0][0]
	a.is_true(car.urgent and car.deadline > 0.0 and car.deadline == car.deadline_max)
	car.place = car.Place.LANE
	car.lane.insert_car(car)
	var lives: int = w.lives
	car.wait_time = 50.0
	w._check_explosions()
	a.eq(w.lives, lives, "waiting alone does not kill an ambulance")
	car.deadline = 0.0
	w._check_explosions()
	a.eq(w.lives, lives - 1, "ambulance ran out of time")
	a.is_true(car.done)


func test_late_ambulance_is_lost() -> void:
	var w = _world({"red_light_limit": 1000.0}, CROSS)
	w._spawn_ambulance()
	var car = w._ambulances[0]
	car.deadline = 0.05
	var lives: int = w.lives
	w.tick(0.1)
	w.tick(0.1)
	a.eq(w.lives, lives - 1)
	a.eq(w.pending_count(), 0)
	a.eq(w.car_count(), 0)


func test_ambulances_arrive_over_time() -> void:
	var w = _world({"red_light_limit": 1000.0, "emergency_start": 5.0, "emergency_gap": 5.0, "emergency_min_gap": 5.0}, TOWN)
	w.flow = true
	_run(w, 40.0)
	var seen := 0
	for e in w.drain_events():
		if e.type == "ambulance":
			seen += 1
	a.is_true(seen >= 2, "ambulances keep coming")


func test_roadworks_prefer_automated_junctions() -> void:
	var w = _world({"red_light_limit": 1000.0}, TOWN)
	w.apply_card("stop_sign", 0)
	var hits := 0
	for i in 200:
		for n in w.intersections:
			n.construction = 0
		w._start_roadworks()
		for n in w.intersections:
			if n.construction > 0 and n.id == 0:
				hits += 1
	var junctions: int = w.intersections.filter(func(n): return n.arms.size() >= 3).size()
	a.is_true(hits > 200.0 / junctions * 1.5, "stop-sign junction is hit more often (%d)" % hits)


func test_road_candidates_and_building() -> void:
	var w = _world({"red_light_limit": 1000.0}, TOWN)
	var cands: Array = w.road_candidates()
	a.is_true(not cands.is_empty(), "the town has room for a road")
	var roads_before: int = w.roads.size()
	var lanes_before: int = w.lanes.size()
	var c = cands[0]
	a.is_true(w.build_candidate(c))
	a.eq(w.roads.size(), roads_before + 1)
	a.eq(w.lanes.size(), lanes_before + 2)
	a.is_true(not w.build_candidate(c), "the same road cannot be built twice")
	var net := {"intersections": w.intersections, "lanes": w.lanes, "houses": w.houses}
	a.eq(MapBuilder.validate(net), [], "network is still sound")
	for lane in w.lanes:
		if lane.to_node != null:
			a.is_true(lane.to_node.arms[lane.to_arm].in_lane == lane, "arm bookkeeping lane %d" % lane.id)
		if lane.from_node != null:
			a.is_true(lane.from_node.arms[lane.from_arm].out_lane == lane)


func test_building_a_road_mid_traffic_keeps_cars_flowing() -> void:
	var w = _world({"red_light_limit": 1000.0, "max_backlog": 100, "flow_start_interval": 0.8, "flow_min_interval": 0.8, "hazard_start": 9999.0, "emergency_start": 9999.0, "wear_cars": {}}, TOWN)
	w.flow = true
	_auto(w)
	_run(w, 40.0)
	var built := 0
	for k in 3:
		var cands: Array = w.road_candidates()
		if cands.is_empty():
			break
		var c = cands[k % cands.size()]
		if w.build_candidate(c):
			built += 1
		_auto(w)
		_run(w, 20.0)
	a.is_true(built >= 1)
	w.spawning_enabled = false
	_run(w, 200.0)
	a.eq(w.car_count(), 0, "everything drains after the map changed")
	a.eq(w.exploded_count, 0)


func test_stub_roads_add_an_entry_and_an_exit() -> void:
	var w = _world({"red_light_limit": 1000.0, "wear_cars": {}}, TOWN)
	var stub = null
	for c in w.road_candidates():
		if c.kind == "stub":
			stub = c
	a.is_true(stub != null, "a stub is possible")
	var entries: int = w._entries.size()
	var exits: int = w._exits.size()
	a.is_true(w.build_candidate(stub))
	a.eq(w._entries.size(), entries + 1)
	a.eq(w._exits.size(), exits + 1)
	var new_entry = w._entries.back()
	a.is_true(not w._reachable_exits(new_entry).is_empty(), "traffic can leave through it")
	var info: Dictionary = w._routes_from(w.lanes[0])
	a.is_true(info.dist.has(w._exits.back().id), "and reach it")
