extends RefCounted
## Physics, smooth braking, visual spacing, 120Hz interpolation, dynamic all-red
## clearance, and combined active-assist upgrades+curses soak tests.

const Tuning = preload("res://sim/tuning.gd")
const World = preload("res://sim/world.gd")
const MapBuilder = preload("res://sim/map_builder.gd")
const TrafficLight = preload("res://sim/traffic_light.gd")

const N := 0
const E := 1
const S := 2
const W := 3
const CROSS := "res://data/maps/cross.json"
const TOWN := "res://data/maps/town.json"

var a


func _world(overrides: Dictionary = {}, map_path := CROSS, seed_value := 13):
	var w = World.new(Tuning.from_dict(overrides), seed_value, MapBuilder.load_file(map_path))
	w.spawning_enabled = false
	return w


func _put(w, node_idx: int, from_arm: int, to_arm: int, s := 0.0):
	var in_l = w.intersections[node_idx].arms[from_arm].in_lane
	var out_l = w.intersections[node_idx].arms[to_arm].out_lane
	var c = w.new_car([in_l, out_l])
	c.s = s
	in_l.insert_car(c)
	return c


func _run(w, seconds: float) -> void:
	for i in int(seconds / World.STEP):
		w.tick(World.STEP)


func test_smooth_braking_stops_at_exact_line_without_overshoot() -> void:
	var w = _world({"red_light_limit": 1000.0, "decel": 20.0})
	w.tap_light(0) # N/S red
	_run(w, 0.5)
	var lane = w.intersections[0].arms[N].in_lane
	var stop_s: float = w.stop_line_s(lane)
	var car = _put(w, 0, N, S, 0.0)
	car.pace = car.speed
	var saw_braking_while_moving := false
	var prev_pace: float = car.pace
	for i in 600:
		w.tick(World.STEP)
		if car.pace > 0.5 and car.pace < prev_pace - 0.05 and car.braking:
			saw_braking_while_moving = true
		prev_pace = car.pace
		a.is_true(car.s <= stop_s + 0.001, "never overshoots stop line")
	a.is_true(saw_braking_while_moving, "braked smoothly before coming to a stop")
	a.near(car.s, stop_s, 0.05, "stopped cleanly at exact stop line")
	a.eq(car.pace, 0.0, "pace reached exact zero")


func test_queued_cars_never_overlap_visually() -> void:
	var w = _world({"red_light_limit": 1000.0, "car_spacing": 4.6, "car_length": 3.4})
	w.tap_light(0)
	_run(w, 0.5)
	var lane = w.intersections[0].arms[N].in_lane
	for i in 4:
		var c = _put(w, 0, N, S, i * 1.2)
		if i == 1:
			w._apply_type(c, {"id": "truck", "speed": 0.72, "length": 1.5})
	_run(w, 8.0)
	a.eq(lane.cars.size(), 4)
	for i in range(lane.cars.size() - 1):
		var front = lane.cars[i]
		var back = lane.cars[i + 1]
		var visual_len: float = front.length * 0.96
		a.is_true(front.s - back.s > visual_len + 0.4, "clear visual gap between queued cars %d and %d" % [i, i + 1])


func test_substep_interpolation_alpha_and_pose_continuity() -> void:
	var w = _world({"red_light_limit": 1000.0})
	var car = _put(w, 0, S, W, 10.0) # smooth left turn across box
	car.pace = car.speed
	w.advance(World.STEP * 0.4)
	var alpha: float = w.interp_alpha()
	a.is_true(alpha >= 0.0 and alpha < 1.0, "interp_alpha stays in [0, 1)")
	var max_step := 0.0
	for i in 220:
		w.tick(World.STEP)
		if car.done:
			break
		if car.has_pose:
			var d: float = car.prev_pos.distance_to(car.cur_pos)
			max_step = maxf(max_step, d)
	a.is_true(max_step < car.speed * World.STEP * 2.5, "pose remained continuous across lane->box->lane (max_step=%.3f)" % max_step)


func test_dynamic_all_red_blocks_slip_lane_while_clearing() -> void:
	var w = _world({"red_light_limit": 1000.0, "car_speed": 2.0, "clearance_time": 0.1})
	a.is_true(w.apply_card("right_on_red", 0))
	var n = w.intersections[0]
	var slow_car = _put(w, 0, N, S, n.arms[N].in_lane.length)
	slow_car.speed = 2.0
	slow_car.pace = 2.0
	w.tick(World.STEP)
	a.eq(slow_car.place, slow_car.Place.BOX, "slow car entered box")
	# Flip light while box is occupied
	w.tap_light(0)
	a.eq(n.light.state, TrafficLight.State.CLEARING)
	var slip_car = _put(w, 0, E, N, n.arms[E].in_lane.length)
	slip_car.wait_time = 2.0
	_run(w, 0.35)
	a.eq(n.light.state, TrafficLight.State.CLEARING, "light stays CLEARING while car is inside")
	a.eq(slip_car.place, slip_car.Place.LANE, "slip lane held back during all-red clearance")


func test_all_upgrades_and_curses_together_soak() -> void:
	var w = _world({"red_light_limit": 1000.0, "max_backlog": 100, "flow_start_interval": 1.0, "flow_min_interval": 1.0}, TOWN, 42)
	w.flow = true
	w.spawning_enabled = true
	a.is_true(w.apply_card("right_on_red", 0))
	a.is_true(w.apply_card("siren_override", 1))
	a.is_true(w.apply_card("fast_intersection", 2))
	a.is_true(w.apply_card("patience", 3))
	a.is_true(w.apply_card("loading_bay", 0))
	a.is_true(w.apply_card("fast_road", 1))
	a.is_true(w.apply_curse("grand_opening"))
	w.apply_curse("vip_convoy")
	w.apply_curse("freight_corridor")
	for step in int(60.0 / World.STEP):
		if step % 180 == 0:
			for n in w.intersections:
				if n.is_tappable():
					w.tap_light(n.id)
		w.tick(World.STEP)
	for c in w.all_cars():
		a.is_true(is_finite(c.s) and c.s >= 0.0, "valid car position during combined soak")
	a.is_true(w.stats.completed >= 10, "traffic kept flowing with all active-assist upgrades and curses")
