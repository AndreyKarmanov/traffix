extends RefCounted
## Single crossroads behaviour. Arm indices on the crossroads: N=0, E=1, S=2, W=3.

const Tuning = preload("res://sim/tuning.gd")
const World = preload("res://sim/world.gd")
const Car = preload("res://sim/car.gd")
const MapBuilder = preload("res://sim/map_builder.gd")
const TrafficLight = preload("res://sim/traffic_light.gd")

const N := 0
const E := 1
const S := 2
const W := 3
const CROSS := "res://data/maps/cross.json"

var a


func _world(overrides: Dictionary = {}):
	var w = World.new(Tuning.from_dict(overrides), 7, MapBuilder.load_file(CROSS))
	w.spawning_enabled = false
	return w


func _in_lane(w, arm: int):
	return w.intersections[0].arms[arm].in_lane


func _out_lane(w, arm: int):
	return w.intersections[0].arms[arm].out_lane


## Puts a car on the in-lane of `from_arm`, bound for the out-lane of `to_arm`.
func _put(w, from_arm: int, to_arm: int, s := 0.0):
	var route := [_in_lane(w, from_arm), _out_lane(w, to_arm)]
	var car = w.new_car(route)
	car.s = s
	route[0].insert_car(car)
	return car


func _stop_line(w) -> float:
	return w.stop_line_s(_in_lane(w, N))


func _run(w, seconds: float) -> void:
	for i in int(seconds / World.STEP):
		w.tick(World.STEP)


func _run_until(w, cond: Callable, max_seconds: float, cycle_light := false) -> float:
	var t := 0.0
	var n := 0
	while t < max_seconds and not cond.call():
		w.tick(World.STEP)
		t += World.STEP
		n += 1
		if cycle_light and n % 300 == 0:
			w.tap_light()
	return t


# --- Light -----------------------------------------------------------------

func test_light_tap_clears_then_switches() -> void:
	var l = TrafficLight.new(0.5, [[N, S], [E, W]])
	a.is_true(l.is_green(N) and l.is_green(S))
	a.is_true(not l.is_green(E))
	l.tap()
	a.is_true(not l.is_green(N) and not l.is_green(E), "all red while clearing")
	l.tick(0.3)
	a.is_true(not l.is_green(E))
	l.tick(0.3)
	a.is_true(l.is_green(E) and l.is_green(W) and not l.is_green(N))


func test_light_double_tap_restores() -> void:
	var l = TrafficLight.new(0.5, [[N, S], [E, W]])
	l.tap()
	l.tap()
	a.is_true(l.is_green(N))


func test_light_cycles_through_many_phases() -> void:
	var l = TrafficLight.new(0.1, [[0], [1], [2]])
	for expected in [1, 2, 0]:
		l.tap()
		l.tick(0.2)
		a.is_true(l.is_green(expected), "phase %d" % expected)


func test_single_phase_light_ignores_taps() -> void:
	var l = TrafficLight.new(0.5, [[0, 1]])
	a.is_true(not l.is_tappable())
	l.tap()
	a.is_true(l.is_green(0) and l.is_green(1))


# --- Driving ---------------------------------------------------------------

func test_car_drives_straight_through_at_constant_speed() -> void:
	var w = _world()
	var car = _put(w, N, S)
	var t := _run_until(w, func(): return w.exited_count == 1, 30.0)
	a.eq(w.exited_count, 1)
	a.eq(w.car_count(), 0)
	var expected: float = (_in_lane(w, N).length + _out_lane(w, S).length + w.intersections[0].box_length(N, S)) / w.tuning.car_speed
	a.near(t, expected, 0.1, "trip time")
	a.eq(car.lane, _out_lane(w, S))


func test_turn_paths_have_different_lengths() -> void:
	var w = _world()
	var n = w.intersections[0]
	a.is_true(n.box_length(N, W) < n.box_length(N, S), "right turn shorter than straight")
	a.is_true(n.box_length(N, E) > n.box_length(N, W), "left turn longer than right")


func test_car_exits_on_destination_arm() -> void:
	var w = _world()
	_put(w, N, E)
	_run_until(w, func(): return _out_lane(w, E).cars.size() > 0, 30.0)
	a.eq(_out_lane(w, E).cars.size(), 1)


func test_red_light_stops_car_at_stop_line() -> void:
	var w = _world()
	w.tap_light() # east/west green
	_run(w, 1.0)
	var car = _put(w, N, S)
	_run(w, 6.0)
	a.near(car.s, _stop_line(w), 0.001, "front stopped at stop line")
	a.is_true(car.stopped)
	a.is_true(car.wait_time > 0.0)


func test_car_explodes_after_red_limit_and_costs_a_life() -> void:
	var w = _world()
	w.tap_light()
	_run(w, 1.0)
	_put(w, N, S, _stop_line(w))
	_run(w, 7.5)
	a.eq(w.lives, 3, "still alive before limit")
	_run(w, 1.0)
	a.eq(w.lives, 2)
	a.eq(w.exploded_count, 1)
	a.eq(w.car_count(), 0)
	var types := w.drain_events().map(func(e): return e.type)
	a.is_true(types.has("exploded"))


func test_green_before_limit_saves_car() -> void:
	var w = _world()
	w.tap_light()
	_run(w, 1.0)
	var car = _put(w, N, S, _stop_line(w))
	_run(w, 5.0)
	w.tap_light()
	_run(w, 3.0)
	a.eq(w.lives, 3)
	a.is_true(car.lane != _in_lane(w, N), "car went through")
	a.near(car.wait_time, 0.0, 0.001)


func test_queue_keeps_spacing() -> void:
	var w = _world()
	w.tap_light()
	_run(w, 1.0)
	for i in 5:
		_put(w, N, S, i * 3.0)
	_run(w, 6.0)
	var cars: Array = _in_lane(w, N).cars
	a.eq(cars.size(), 5)
	for i in range(1, cars.size()):
		a.is_true(cars[i - 1].s - cars[i].s >= w.tuning.car_spacing - 0.001, "spacing %d" % i)
	a.is_true(cars[0].s <= _stop_line(w) + 0.001)


func test_queue_discharges_on_green() -> void:
	var w = _world({"red_light_limit": 100.0})
	w.tap_light()
	_run(w, 1.0)
	for i in 4:
		_put(w, N, S, i * 3.0)
	_run(w, 8.0)
	w.tap_light()
	_run_until(w, func(): return w.exited_count == 4, 30.0)
	a.eq(w.exited_count, 4)


func test_perpendicular_cars_never_share_the_box() -> void:
	var w = _world({"red_light_limit": 100.0})
	for i in 4:
		_put(w, N, S, i * 3.0)
		_put(w, E, W, i * 3.0)
	for i in int(60.0 / World.STEP):
		w.tick(World.STEP)
		if i % 300 == 299:
			w.tap_light()
		var arms := {}
		for c in w.intersections[0].box_cars:
			arms[c.from_arm % 2] = true
		if arms.size() > 1:
			a.is_true(false, "box has both axes at tick %d" % i)
			return
	a.eq(w.exited_count, 8)


func test_left_turn_yields_to_opposing_straight() -> void:
	var w = _world()
	var opposing = _put(w, N, S, _in_lane(w, N).length)
	var left = _put(w, S, W, _in_lane(w, S).length)
	w.tick(World.STEP)
	a.eq(opposing.place, Car.Place.BOX)
	a.eq(left.place, Car.Place.LANE, "left waits")
	_run_until(w, func(): return left.place != Car.Place.LANE or left.lane != _in_lane(w, S), 5.0)
	a.is_true(left.lane != _in_lane(w, S) or left.place == Car.Place.BOX, "left goes after opposing clears")


func test_opposing_straights_go_together() -> void:
	var w = _world()
	var c1 = _put(w, S, N, _in_lane(w, S).length)
	var c2 = _put(w, N, S, _in_lane(w, N).length)
	w.tick(World.STEP)
	a.eq(c1.place, Car.Place.BOX)
	a.eq(c2.place, Car.Place.BOX)


func test_blocked_exit_holds_cars_back() -> void:
	var w = _world({"red_light_limit": 100.0})
	var stuck = w.new_car([_out_lane(w, S)])
	stuck.s = 0.5
	_out_lane(w, S).insert_car(stuck)
	var car = _put(w, N, S, _stop_line(w))
	w.tick(World.STEP)
	a.eq(car.place, Car.Place.LANE, "won't enter a full outbound lane")


# --- Houses and the outside -------------------------------------------------

func test_morning_cars_leave_houses_for_the_edge() -> void:
	var w = _world()
	for h in w.houses:
		h.at_home = 2
	w.spawning_enabled = true
	w.set_phase(World.Phase.MORNING)
	_run(w, 2.1)
	w.spawning_enabled = false
	a.eq(w.pending_count() + w.car_count(), 1)
	var car = w.all_cars()[0]
	a.is_true(car.origin_house != null)
	a.eq(car.dest_house, null)
	a.eq(car.origin_house.at_home, 1)
	a.eq(car.route[0], car.origin_house.lane, "leaves on its house's lane")
	a.is_true(car.route.back().is_exit())
	_run_until(w, func(): return w.exited_count == 1, 40.0, true)
	a.eq(w.exited_count, 1)
	a.eq(car.origin_house.away, 1)


func test_house_car_spawns_at_house_position() -> void:
	var w = _world()
	w.set_phase(World.Phase.MORNING)
	w._request_spawn()
	_run(w, World.STEP)
	var car = w.all_cars()[0]
	a.near(car.s, car.origin_house.lane_s, 0.001)


func test_evening_cars_return_from_edge_to_their_house() -> void:
	var w = _world()
	var h = w.houses[W]
	h.at_home = 0
	h.away = 1
	w.set_phase(World.Phase.EVENING)
	w.spawning_enabled = true
	_run(w, 2.1)
	w.spawning_enabled = false
	a.eq(h.away, 0)
	var car = w.all_cars()[0]
	a.eq(car.dest_house, h)
	a.is_true(car.route[0].is_entry())
	a.eq(car.route.back(), h.home_lane)
	_run_until(w, func(): return w.arrived_count == 1, 40.0, true)
	a.eq(w.arrived_count, 1)
	a.eq(h.at_home, 1)
	a.eq(w.car_count(), 0)
	a.eq(w.exited_count, 0, "stops at the house, not the map edge")


func test_evening_only_spawns_cars_that_left() -> void:
	var w = _world()
	w.set_phase(World.Phase.EVENING)
	w.spawning_enabled = true
	_run(w, 10.0)
	a.eq(w.car_count() + w.pending_count(), 0)


func test_full_day_everyone_gets_home() -> void:
	var w = _world({"red_light_limit": 1000.0})
	for h in w.houses:
		h.at_home = 3
	var total := 12
	w.spawning_enabled = true
	w.set_phase(World.Phase.MORNING)
	_run_until(w, func(): return w.exited_count >= total, 200.0, true)
	a.eq(w.exited_count, total, "all left")
	for h in w.houses:
		a.eq(h.away, 3)
		a.eq(h.at_home, 0)
	w.set_phase(World.Phase.EVENING)
	_run_until(w, func(): return w.arrived_count >= total, 200.0, true)
	a.eq(w.arrived_count, total, "all returned")
	for h in w.houses:
		a.eq(h.at_home, 3)
		a.eq(h.away, 0)
	a.eq(w.car_count(), 0)
	a.eq(w.lives, 3)


# --- Spawning / failure ----------------------------------------------------

func test_normal_spawns_every_interval_edge_to_edge() -> void:
	var w = _world()
	w.spawning_enabled = true
	_run(w, 6.1)
	a.eq(w.car_count() + w.exited_count + w.pending_count(), 3)
	for c in w.all_cars():
		a.eq(c.origin_house, null)
		a.eq(c.dest_house, null)


func test_spawn_waits_when_entrance_is_occupied() -> void:
	var w = _world({"red_light_limit": 100.0})
	w.tap_light()
	_run(w, 1.0)
	var lane = _in_lane(w, N)
	_put(w, N, S, 0.5)
	var car = w.new_car([lane, _out_lane(w, S)])
	w._requests["e%d" % lane.id] = [car]
	w._update_spawning(World.STEP)
	a.eq(lane.cars.size(), 1, "blocked")
	_run(w, 1.0)
	a.eq(lane.cars.size(), 2, "placed once clear")


func test_backlog_overflow_ends_round() -> void:
	var w = _world({"red_light_limit": 1000.0, "max_backlog": 2, "spawn_interval": 0.5})
	w.spawning_enabled = true
	w.tap_light()
	_run(w, 200.0)
	a.is_true(w.overflowed)
	a.is_true(w.is_game_over())


func test_game_over_when_out_of_lives() -> void:
	var w = _world({"lives": 1})
	w.tap_light()
	_run(w, 1.0)
	_put(w, N, S, _stop_line(w))
	_run(w, 10.0)
	a.eq(w.lives, 0)
	a.is_true(w.is_game_over())
	var t: float = w.time
	w.tick(World.STEP)
	a.eq(w.time, t, "frozen after game over")


func test_same_seed_is_deterministic() -> void:
	var results: Array = []
	for i in 2:
		var w = World.new(Tuning.from_dict({"red_light_limit": 1000.0}), 42, MapBuilder.load_file(CROSS))
		w.set_phase(World.Phase.MORNING)
		for step in int(60.0 / World.STEP):
			w.tick(World.STEP)
			if step % 300 == 0:
				w.tap_light()
		results.append([w.exited_count, w.car_count(), w.pending_count(), w.intersections[0].light.current,
			w.all_cars().map(func(c): return [c.id, c.lane.id, snappedf(c.s, 0.0001)])])
	a.eq(results[0], results[1])


func test_advance_uses_fixed_steps() -> void:
	var w = _world()
	w.advance(0.5)
	a.near(w.time, 0.5, World.STEP)


func test_tuning_loads_from_json() -> void:
	var t = Tuning.load_default()
	a.near(t.car_speed, 7.4)
	a.near(t.red_light_limit, 7.5)
	a.near(t.spawn_interval, 2.5)
