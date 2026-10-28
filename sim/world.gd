extends RefCounted
## The whole simulation: a network of intersections joined by roads, with cars
## routed through it. Pure data, fixed timestep, seeded RNG. Rendering code
## only reads from this.
##
## Trips:
##   MORNING: house -> outside exit
##   EVENING: outside entry -> house
##   NORMAL:  outside entry -> outside exit

const Tuning = preload("res://sim/tuning.gd")
const Car = preload("res://sim/car.gd")
const House = preload("res://sim/house.gd")
const MapBuilder = preload("res://sim/map_builder.gd")
const Geo = preload("res://sim/geo.gd")
const Ctl = preload("res://sim/intersection.gd").Ctl

enum Phase { MORNING, NORMAL, EVENING }

const STEP := 1.0 / 60.0
const HISTORY_STEP := 2.0
const HAZARD_TAP_RADIUS := 8.0
const DEFAULT_MAP := "res://data/maps/cross.json"

var tuning
var rng := RandomNumberGenerator.new()
var phase := Phase.NORMAL
var spawning_enabled := true

var map_name := ""
var intersections: Array = []
var lanes: Array = []
var roads: Array = []
var houses: Array = []

var time := 0.0
var lives := 0
var overflowed := false
var exploded_count := 0
var arrived_count := 0 # cars that reached a house
var exited_count := 0 # cars that reached the outside
var delivery_count := 0 # truck stops made at houses

var flow := false # continuous traffic whose pace ramps up with time
var stats := {"light_changes": 0, "completed": 0, "total_wait": 0.0, "crashes": 0, "roadworks": 0, "cleared": 0, "cards_played": 0, "houses_built": 0, "pickups": 0, "peak_cars": 0, "roads_built": 0, "ambulances": 0, "worn_out": 0, "close_calls": 0}
var history: Array = [] # [time, cars on map, completed] sampled every HISTORY_STEP
var events: Array = [] # {type, ...}; cleared by drain_events()

var _entries: Array = []
var _exits: Array = []
var _next_car_id := 1
var _spawn_timer := 0.0
var _hazard_timer := 0.0
var _emergency_timer := 0.0
var _history_timer := 0.0
var _ambulances: Array = [] # ambulances still on their way
var _requests: Dictionary = {} # spawn point key -> Array of pending Cars
var _accumulator := 0.0
var _route_cache: Dictionary = {} # lane id -> {dist, prev}


func _init(p_tuning = null, seed_value: int = 1, map = null) -> void:
	tuning = p_tuning if p_tuning != null else Tuning.new()
	rng.seed = seed_value
	lives = tuning.lives
	if map == null:
		map = MapBuilder.load_file(DEFAULT_MAP)
	map_name = str(map.get("name", ""))
	var net: Dictionary = MapBuilder.build(map, tuning)
	intersections = net.intersections
	lanes = net.lanes
	roads = net.roads
	houses = net.houses
	_entries = lanes.filter(func(l): return l.is_entry())
	_exits = lanes.filter(func(l): return l.is_exit())
	_hazard_timer = tuning.hazard_start
	_emergency_timer = tuning.emergency_start
	if map.has("scatter_houses"):
		scatter_houses(int(map.scatter_houses))


func is_game_over() -> bool:
	return lives <= 0 or overflowed


func tap_light(node_id: int = 0) -> void:
	var n = intersections[node_id]
	if n.control == Ctl.LIGHT and n.is_tappable():
		n.tap()
		stats.light_changes += 1


## The tappable intersection nearest to `p` within `max_dist`, or -1.
func nearest_tappable(p: Vector2, max_dist: float = 15.0) -> int:
	var best := -1
	var best_d := max_dist
	for n in intersections:
		var d: float = n.pos.distance_to(p)
		if n.is_tappable() and d <= best_d:
			best = n.id
			best_d = d
	return best


func set_phase(p: int) -> void:
	phase = p


func drain_events() -> Array:
	var e := events
	events = []
	return e


## Advance by real elapsed time using fixed steps.
func advance(real_dt: float) -> void:
	_accumulator += real_dt
	while _accumulator >= STEP:
		_accumulator -= STEP
		tick(STEP)


func tick(dt: float) -> void:
	if is_game_over():
		return
	time += dt
	for n in intersections:
		n.tick(dt)
	for n in intersections:
		_update_box(n, dt)
	for lane in lanes:
		_update_lane(lane, dt)
	_update_spawning(dt)
	_check_explosions()
	_update_hazards(dt)
	_update_emergencies(dt)
	_update_ambulances(dt)
	_sample(dt)


func all_cars() -> Array:
	var result: Array = []
	for lane in lanes:
		result.append_array(lane.cars)
	for n in intersections:
		result.append_array(n.box_cars)
	return result


func car_count() -> int:
	return all_cars().size()


func pending_count() -> int:
	var n := 0
	for k in _requests:
		n += _requests[k].size()
	return n


# --- Cars and routing -----------------------------------------------------

## A car about to drive `route` (an Array of lanes). It is not placed anywhere yet.
func new_car(route: Array, origin_house = null, dest_house = null):
	var car = Car.new()
	car.id = _next_car_id
	_next_car_id += 1
	car.route = route
	car.lane = route[0]
	car.origin_house = origin_house
	car.dest_house = dest_house
	car.speed = tuning.car_speed
	car.pace = car.speed
	car.length = tuning.car_length
	car.gap_behind = tuning.car_spacing
	return car


func _pick_type() -> Dictionary:
	var types: Array = tuning.car_types
	if types.size() == 1:
		return types[0]
	var total := 0.0
	for t in types:
		total += float(t.weight)
	var r := rng.randf() * total
	for t in types:
		r -= float(t.weight)
		if r < 0.0:
			return t
	return types[0]


func _apply_type(car, kind: Dictionary) -> void:
	car.type_id = str(kind.id)
	car.speed = tuning.car_speed * float(kind.get("speed", 1.0))
	car.pace = car.speed
	car.length = tuning.car_length * float(kind.get("length", 1.0))
	car.gap_behind = tuning.car_spacing + car.length - tuning.car_length


## Cheapest-route search over lanes (no U-turns). Returns {dist, prev}.
func _routes_from(start) -> Dictionary:
	if _route_cache.has(start.id):
		return _route_cache[start.id]
	var dist := {start.id: 0.0}
	var prev := {}
	var open: Array = [start]
	var done := {}
	while not open.is_empty():
		var best = open[0]
		for l in open:
			if dist[l.id] < dist[best.id]:
				best = l
		open.erase(best)
		done[best.id] = true
		if best.is_exit():
			continue
		var node = best.to_node
		for arm in node.arms:
			if arm.index == best.to_arm:
				continue
			var nxt = arm.out_lane
			var cost: float = dist[best.id] + node.box_length(best.to_arm, arm.index) + nxt.length
			if not dist.has(nxt.id) or cost < dist[nxt.id] - 0.0001:
				dist[nxt.id] = cost
				prev[nxt.id] = best
				if not done.has(nxt.id) and not open.has(nxt):
					open.append(nxt)
	var result := {"dist": dist, "prev": prev}
	_route_cache[start.id] = result
	return result


func route_between(from_lane, to_lane) -> Array:
	var info: Dictionary = _routes_from(from_lane)
	if not info.dist.has(to_lane.id):
		return []
	var route: Array = [to_lane]
	var cur = to_lane
	while cur != from_lane:
		cur = info.prev[cur.id]
		route.push_front(cur)
	return route


func _pick(arr: Array):
	return arr[rng.randi() % arr.size()]


## Picks from the farthest third of `options`, ranked by `dist_of`, so trips cross more of the map.
func _pick_far(options: Array, dist_of: Callable):
	var sorted := options.duplicate()
	sorted.sort_custom(func(x, y): return dist_of.call(x) > dist_of.call(y))
	return _pick(sorted.slice(0, maxi(1, (sorted.size() + 2) / 3)))


## The cars for one spawn request: normally one, a whole group for early risers.
func _make_trips() -> Array:
	var ph: int = _flow_phase() if flow else phase
	var kind: Dictionary = _pick_type()
	if kind.get("delivery", false):
		var truck = _make_delivery_trip(kind)
		if truck != null:
			return [truck]
	var cars: Array = _make_trip(ph)
	if cars.is_empty() and flow and ph != Phase.NORMAL:
		cars = _make_trip(Phase.NORMAL)
	for c in cars:
		_apply_type(c, kind)
	return cars


## Which kind of trip the next request is: weighted by who is home and who is out.
func _flow_phase() -> int:
	if rng.randf() < tuning.through_share:
		return Phase.NORMAL
	var home := 0
	var out := 0
	for h in houses:
		home += h.at_home
		out += h.away
	if home + out == 0:
		return Phase.NORMAL
	return Phase.MORNING if rng.randf() * (home + out) < home else Phase.EVENING


func _make_trip(ph: int) -> Array:
	match ph:
		Phase.MORNING:
			var pool: Array = houses.filter(func(h): return h.at_home > 0)
			if pool.is_empty():
				return []
			var h = _pick(pool)
			var info: Dictionary = _routes_from(h.lane)
			var dests: Array = _exits.filter(func(l): return info.dist.has(l.id))
			if dests.is_empty():
				return []
			var far_exit = _pick_far(dests, func(l): return info.dist[l.id])
			var n: int = h.at_home if h.burst else 1
			h.burst = false
			var cars: Array = []
			for k in n:
				h.at_home -= 1
				var c = new_car(route_between(h.lane, far_exit), h, null)
				c.burst = n > 1
				cars.append(c)
			return cars
		Phase.EVENING:
			var pool: Array = houses.filter(func(h): return h.away > 0)
			if pool.is_empty():
				return []
			var h = _pick(pool)
			var origins: Array = _entries.filter(func(l): return _routes_from(l).dist.has(h.home_lane.id))
			if origins.is_empty():
				return []
			var entry = _pick_far(origins, func(l): return _routes_from(l).dist[h.home_lane.id])
			var n: int = h.away if h.burst else 1
			h.burst = false
			var cars: Array = []
			for k in n:
				h.away -= 1
				var c = new_car(route_between(entry, h.home_lane), null, h)
				c.burst = n > 1
				cars.append(c)
			return cars
	var origins: Array = _entries.filter(func(l): return not _reachable_exits(l).is_empty())
	if origins.is_empty():
		return []
	var entry = _pick(origins)
	var info2: Dictionary = _routes_from(entry)
	return [new_car(route_between(entry, _pick_far(_reachable_exits(entry), func(l): return info2.dist[l.id])))]


## A truck enters from outside and heads for a random house.
func _make_delivery_trip(kind: Dictionary):
	var origins: Array = _entries.filter(func(l): return not _reachable_houses(l, -1.0).is_empty())
	if origins.is_empty():
		return null
	var entry = _pick(origins)
	var h = _pick(_reachable_houses(entry, -1.0))
	var car = new_car(route_between(entry, h.home_lane), null, h)
	car.delivery = true
	_apply_type(car, kind)
	return car


## Houses whose arrival point is still ahead of `min_s` on, or reachable from, `from_lane`.
func _reachable_houses(from_lane, min_s: float) -> Array:
	var info: Dictionary = _routes_from(from_lane)
	return houses.filter(func(h): return info.dist.has(h.home_lane.id) and (h.home_lane != from_lane or h.home_s > min_s))


## Exits an entry lane can reach, excluding the exit of its own road.
func _reachable_exits(entry) -> Array:
	var info: Dictionary = _routes_from(entry)
	return _exits.filter(func(l): return info.dist.has(l.id) and l != entry.opposite)


# --- Movement -------------------------------------------------------------

func _set_stopped(car, moved: float, dt: float) -> void:
	car.stopped = moved < tuning.car_speed * dt * 0.25
	car.wait_time = car.wait_time + dt if car.stopped else 0.0
	if car.stopped:
		car.total_wait += dt


func _update_lane(lane, dt: float) -> void:
	var kept: Array = []
	var leader_s := INF
	var leader_gap := 0.0
	for car in lane.cars:
		if car.crashed:
			car.stopped = true
			car.wait_time = 0.0
			kept.append(car)
			leader_s = car.s
			leader_gap = car.gap_behind
			continue
		if car.dwell > 0.0:
			car.dwell -= dt
			car.stopped = true
			car.wait_time = 0.0
			if car.dwell <= 0.0 and not _plan_next_leg(car):
				continue
			kept.append(car)
			leader_s = car.s
			leader_gap = car.gap_behind
			continue
		var limit := INF
		car.pace = minf(car.speed, car.pace + tuning.accel * dt)
		var target: float = car.s + car.pace * lane.speed_mult * dt
		if not kept.is_empty():
			limit = leader_s - leader_gap
		elif not car.is_on_last_lane():
			limit = lane.length
			if target >= lane.length and _can_enter_box(car):
				_enter_box(car, target - lane.length)
				continue
		if car.delivery and car.dest_house != null and car.is_on_last_lane():
			limit = minf(limit, car.dest_house.home_s)
		var new_s := maxf(car.s, minf(target, limit))
		if new_s < target:
			car.pace = minf(car.pace, (new_s - car.s) / (dt * lane.speed_mult))
		_set_stopped(car, new_s - car.s, dt)
		car.s = new_s
		if car.is_on_last_lane():
			if car.dest_house != null:
				if new_s >= car.dest_house.home_s - 0.0001:
					if car.delivery:
						_begin_dwell(car)
					else:
						_arrive_home(car)
						continue
			elif new_s >= lane.length:
				_exit_map(car)
				continue
		kept.append(car)
		leader_s = new_s
		leader_gap = car.gap_behind
	lane.cars = kept


func _begin_dwell(car) -> void:
	car.dwell = tuning.dwell_time
	car.stopped = true
	car.wait_time = 0.0
	car.deliveries += 1
	delivery_count += 1
	events.append({"type": "delivered", "car_id": car.id, "house_id": car.dest_house.id})


## After a stop the truck visits one more house or heads for the exit. False if stuck.
func _plan_next_leg(car) -> bool:
	var lane = car.lane
	var options: Array = _reachable_houses(lane, car.s + 1.0).filter(func(h): return h != car.dest_house)
	if not options.is_empty() and rng.randf() < tuning.truck_continue_chance:
		var h = _pick(options)
		car.route.append_array(route_between(lane, h.home_lane).slice(1))
		car.dest_house = h
		return true
	var info: Dictionary = _routes_from(lane)
	var exits: Array = _exits.filter(func(l): return info.dist.has(l.id))
	if exits.is_empty():
		return false
	car.route.append_array(route_between(lane, _pick(exits)).slice(1))
	car.dest_house = null
	return true


func _can_enter_box(car) -> bool:
	var lane = car.lane
	var node = lane.to_node
	var nxt = car.next_lane()
	if nxt.tail_room() < 0.0 or node.construction > 0:
		return false
	match node.control:
		Ctl.STOP:
			if not node.box_cars.is_empty() or car.wait_time < tuning.stop_pause:
				return false
			# longest-waiting car at the line goes first
			for arm in node.arms:
				var other = arm.in_lane
				if other == lane or other.cars.is_empty():
					continue
				var head = other.cars[0]
				var hw: float = head.wait_time + (100.0 if head.urgent else 0.0)
				var cw: float = car.wait_time + (100.0 if car.urgent else 0.0)
				if head.s >= other.length - 0.6 and (hw > cw + 0.05 or (absf(hw - cw) <= 0.05 and arm.index < lane.to_arm)):
					return false
			return true
		Ctl.ROUNDABOUT:
			for b in node.box_cars:
				if node.ring_blocked(lane.to_arm, b, tuning.car_spacing):
					return false
			return true
	if not node.light.is_green(lane.to_arm):
		var turn_ok: bool = node.right_on_red and node.is_right_turn(lane.to_arm, nxt.from_arm) and car.wait_time >= tuning.stop_pause
		if not turn_ok:
			return false
	for b in node.box_cars:
		if node.conflicts(lane.to_arm, nxt.from_arm, b.from_arm, b.to_arm):
			return false
	return true


func _enter_box(car, leftover: float) -> void:
	var lane = car.lane
	var node = lane.to_node
	car.place = Car.Place.BOX
	car.node = node
	car.from_arm = lane.to_arm
	car.to_arm = car.next_lane().from_arm
	car.movement = node.movement(car.from_arm, car.to_arm)
	car.s = leftover
	car.stopped = false
	if not car.urgent and car.wait_time > tuning.close_call_share * wait_limit(node.patience):
		stats.close_calls += 1
		events.append({"type": "close_call", "at": node.pos})
	car.wait_time = 0.0
	node.box_cars.append(car)
	if node.wear > 0:
		node.wear -= 1
		if node.wear == 0:
			node.wear_out(tuning.box_size, tuning.clearance_time)
			stats.worn_out += 1
			_route_cache.clear()
			events.append({"type": "worn_out", "node": node.id, "at": node.pos})


func _update_box(node, dt: float) -> void:
	var kept: Array = []
	for car in node.box_cars:
		var len: float = car.movement.length
		car.pace = minf(car.speed, car.pace + tuning.accel * dt)
		var target: float = car.s + car.pace * node.box_speed_mult * dt
		var lead = null
		for k in range(kept.size() - 1, -1, -1):
			if kept[k].from_arm == car.from_arm:
				lead = kept[k]
				break
		if lead != null:
			var capped := maxf(car.s, minf(target, lead.s - lead.gap_behind))
			if capped < target:
				car.pace = minf(car.pace, (capped - car.s) / (dt * node.box_speed_mult))
			target = capped
		if target >= len:
			var nxt = car.next_lane()
			if nxt.tail_room() >= 0.0:
				car.place = Car.Place.LANE
				car.route_idx += 1
				car.lane = nxt
				car.s = minf(target - len, nxt.tail_room())
				car.stopped = false
				car.wait_time = 0.0
				nxt.cars.append(car) # box cars are always behind existing ones
				continue
			target = len
		_set_stopped(car, target - car.s, dt)
		car.s = target
		kept.append(car)
	node.box_cars = kept


func _arrive_home(car) -> void:
	car.dest_house.at_home += 1
	arrived_count += 1
	_completed(car)
	events.append({"type": "arrived", "car_id": car.id, "house_id": car.dest_house.id, "at": car.lane.point_at(car.s)})


func _completed(car) -> void:
	car.done = true
	stats.completed += 1
	stats.total_wait += car.total_wait
	if car.urgent:
		stats.ambulances += 1
		events.append({"type": "ambulance_saved", "at": car.lane.point_at(car.s)})


func _exit_map(car) -> void:
	exited_count += 1
	if car.origin_house != null:
		car.origin_house.away += 1
	_completed(car)
	events.append({"type": "exited", "car_id": car.id, "lane": car.lane.id, "at": car.lane.point_at(car.lane.length)})


# --- Spawning -------------------------------------------------------------

## Seconds between spawn requests right now: speeds up over time, with periodic lulls.
func spawn_interval() -> float:
	if not flow:
		return tuning.spawn_interval
	var k: float = exp(-time / tuning.flow_ramp)
	var interval: float = tuning.flow_min_interval + (tuning.flow_start_interval - tuning.flow_min_interval) * k
	interval /= 1.0 + maxf(0.0, time - tuning.late_start) / tuning.late_ramp
	if time > tuning.lull_period and fmod(time, tuning.lull_period) > tuning.lull_period - tuning.lull_length:
		interval *= tuning.lull_mult
	return interval


func _update_spawning(dt: float) -> void:
	if spawning_enabled:
		_spawn_timer += dt
		var interval := spawn_interval()
		while _spawn_timer >= interval:
			_spawn_timer -= interval
			_request_spawn()
	for key in _requests:
		var queue: Array = _requests[key]
		if not queue.is_empty() and _try_place(queue[0]):
			queue.pop_front()
		if _backlog(queue) > tuning.max_backlog and not overflowed:
			overflowed = true
			events.append({"type": "overflow", "spawn_point": key})


func _backlog(queue: Array) -> int:
	var n := 0
	for c in queue:
		if not c.burst:
			n += 1
	return n


func _request_spawn() -> void:
	var cars: Array = _make_trips()
	if cars.is_empty():
		return
	var first = cars[0]
	var key: String = "h%d" % first.origin_house.id if first.origin_house != null else "e%d" % first.lane.id
	if not _requests.has(key):
		_requests[key] = []
	_requests[key].append_array(cars)


func _try_place(car) -> bool:
	var lane = car.lane
	var at_s: float = car.origin_house.lane_s if car.origin_house != null else 0.0
	if not lane.has_room_at(at_s, car.gap_behind):
		return false
	car.place = Car.Place.LANE
	car.s = at_s
	car.pace = car.speed if car.origin_house == null else 0.0
	lane.insert_car(car)
	events.append({"type": "spawned", "car_id": car.id, "lane": lane.id})
	return true


# --- Upgrades ----------------------------------------------------------------

func can_apply(effect: String, target: int) -> bool:
	if effect == "extra_life":
		return lives < tuning.extra_life_cap
	if effect == "fast_road":
		return target >= 0 and target < roads.size() and roads[target].lane_ab.speed_mult == 1.0
	if target < 0 or target >= intersections.size():
		return false
	var n = intersections[target]
	match effect:
		"stop_sign", "roundabout":
			return n.can_change_control()
		"right_on_red":
			return n.control == Ctl.LIGHT and n.arms.size() >= 3 and not n.right_on_red
		"timer_light":
			return n.control == Ctl.LIGHT and n.light.is_tappable() and n.auto_interval == 0.0
		"fast_intersection":
			return n.box_speed_mult == 1.0
		"patience":
			return n.patience == 0.0
	return false


func apply_card(effect: String, target: int) -> bool:
	if not can_apply(effect, target):
		return false
	match effect:
		"extra_life":
			lives += 1
		"fast_road":
			for l in [roads[target].lane_ab, roads[target].lane_ba]:
				l.speed_mult = tuning.fast_road_mult
		"stop_sign":
			_automate(intersections[target], Ctl.STOP, effect)
		"roundabout":
			_automate(intersections[target], Ctl.ROUNDABOUT, effect)
			_route_cache.clear()
		"right_on_red":
			intersections[target].right_on_red = true
		"timer_light":
			intersections[target].auto_interval = tuning.auto_light_interval
			intersections[target].wear = int(tuning.wear_cars.get(effect, 0))
			intersections[target].wear_max = intersections[target].wear
		"fast_intersection":
			intersections[target].box_speed_mult = tuning.box_boost
			_route_cache.clear()
		"patience":
			intersections[target].patience = tuning.patience_bonus
	events.append({"type": "card_applied", "effect": effect, "target": target})
	return true


func _automate(n, control: int, effect: String) -> void:
	n.set_control(control)
	n.auto_interval = 0.0
	n.wear = int(tuning.wear_cars.get(effect, 0))
	n.wear_max = n.wear


# --- Hazards -------------------------------------------------------------------

func active_hazards() -> int:
	var n := 0
	for lane in lanes:
		for car in lane.cars:
			if car.crashed:
				n += 1
	for node in intersections:
		if node.construction > 0:
			n += 1
	return n


func _update_hazards(dt: float) -> void:
	if not flow:
		return
	_hazard_timer -= dt
	if _hazard_timer > 0.0:
		return
	var ramp: float = exp(-time / (tuning.flow_ramp * 2.0))
	_hazard_timer = tuning.hazard_min_gap + (tuning.hazard_max_gap - tuning.hazard_min_gap) * ramp * rng.randf_range(0.6, 1.0)
	if active_hazards() >= tuning.max_hazards + int(time / tuning.hazard_ramp):
		return
	if rng.randf() < 0.6:
		_start_crash()
	else:
		_start_roadworks()


func _start_crash() -> void:
	var options: Array = []
	for lane in lanes:
		if lane.cars.any(func(c): return c.crashed):
			continue
		for car in lane.cars:
			if car.dwell <= 0.0 and not car.urgent and not car.stopped and car.s >= 10.0 and car.s <= lane.length - 10.0:
				options.append(car)
	if options.is_empty():
		return
	var car = _pick(options)
	car.crashed = true
	car.crash_hp = tuning.crash_taps
	stats.crashes += 1
	events.append({"type": "crash", "car_id": car.id, "at": car.lane.point_at(car.s)})


func _start_roadworks() -> void:
	var options: Array = intersections.filter(func(n): return n.construction == 0 and n.box_cars.is_empty() and n.arms.size() >= 3)
	if options.is_empty():
		return
	# automated junctions are the favourite target, so they never stay hands-off
	var weighted: Array = []
	for o in options:
		weighted.append(o)
		if o.control != Ctl.LIGHT or o.auto_interval > 0.0:
			weighted.append_array([o, o])
	var n = _pick(weighted)
	n.construction = tuning.construction_taps
	stats.roadworks += 1
	events.append({"type": "roadworks", "node": n.id, "at": n.pos})


## Tap on a crash or roadworks near `p`. True if one was hit (and one step closer to cleared).
func tap_hazard(p: Vector2) -> bool:
	var best = null
	var best_d := HAZARD_TAP_RADIUS
	for lane in lanes:
		for car in lane.cars:
			if car.crashed:
				var d: float = lane.point_at(car.s).distance_to(p)
				if d <= best_d:
					best = car
					best_d = d
	for n in intersections:
		if n.construction > 0:
			var d: float = n.pos.distance_to(p) - 3.0
			if d <= best_d:
				best = n
				best_d = d
	if best == null:
		return false
	if best is Car:
		best.crash_hp -= 1
		if best.crash_hp <= 0:
			_clear_crash(best)
	else:
		best.construction -= 1
		if best.construction <= 0:
			stats.cleared += 1
			events.append({"type": "cleared", "at": best.pos})
	return true


func _clear_crash(car) -> void:
	car.lane.cars.erase(car)
	if car.origin_house != null:
		car.origin_house.away += 1
	elif car.dest_house != null and not car.delivery:
		car.dest_house.at_home += 1
	stats.cleared += 1
	events.append({"type": "cleared", "at": car.lane.point_at(car.s)})


func _sample(dt: float) -> void:
	_history_timer += dt
	if _history_timer < HISTORY_STEP:
		return
	_history_timer -= HISTORY_STEP
	var cars := car_count()
	stats.peak_cars = maxi(stats.peak_cars, cars)
	history.append([time, cars, stats.completed])


# --- Building -----------------------------------------------------------------------

## Where a new house dropped at `p` would go: {lane, s}, or {} if there is no room.
func house_spot(p: Vector2) -> Dictionary:
	var best := {}
	var best_d := 16.0
	var offset: float = tuning.house_offset()
	for r in roads:
		for lane in [r.lane_ab, r.lane_ba]:
			var s0: float = (p - lane.start).dot(lane.heading)
			var normal := Vector2(-lane.heading.y, lane.heading.x)
			# snap to the nearest free spot along the lane, so aim doesn't need to be exact
			for delta in [0.0, 1.0, -1.0, 2.0, -2.0, 3.0, -3.0, 4.0, -4.0, 6.0, -6.0, 8.0, -8.0, 10.0, -10.0]:
				var s: float = s0 + delta
				if s < 6.0 or s > lane.length - 6.0:
					continue
				var d: float = (lane.point_at(s) + normal * offset).distance_to(p)
				if d >= best_d:
					continue
				if _house_fits(r, lane, s):
					best = {"lane": lane, "s": s}
					best_d = d
					break
	return best


## Fill the map with `count` houses at random spots beside the roads.
func scatter_houses(count: int) -> void:
	var tries := 0
	while houses.size() < count and tries < count * 60 and not roads.is_empty():
		tries += 1
		_add_random_house()


## A new house at a random free spot beside a road. False if the map is full.
func _add_random_house() -> bool:
	var r: Dictionary = roads[rng.randi() % roads.size()]
	var side := 1.0 if rng.randf() < 0.5 else -1.0
	var p: Vector2 = r.p_a.lerp(r.p_b, rng.randf_range(0.1, 0.9))
	p += Vector2(-r.dir.y, r.dir.x) * side * tuning.house_offset()
	var spot := house_spot(p)
	if spot.is_empty():
		return false
	houses.append(House.new(houses.size(), spot.lane, spot.s, tuning.house_residents))
	return true


func can_build_random_house() -> bool:
	for i in 60:
		var r: Dictionary = roads[rng.randi() % roads.size()]
		var p: Vector2 = r.p_a.lerp(r.p_b, rng.randf_range(0.1, 0.9)) + Vector2(-r.dir.y, r.dir.x) * tuning.house_offset() * (1.0 if i % 2 == 0 else -1.0)
		if not house_spot(p).is_empty():
			return true
	return false


## The "new house" card: a house appears somewhere free.
func build_random_house() -> bool:
	for i in 80:
		if _add_random_house():
			stats.houses_built += 1
			events.append({"type": "house_built", "house_id": houses.size() - 1})
			return true
	return false


func _house_fits(road: Dictionary, lane, s: float) -> bool:
	var c: Vector2 = lane.point_at(s) + Vector2(-lane.heading.y, lane.heading.x) * tuning.house_offset()
	for h in houses:
		if house_center(h).distance_to(c) < 7.0:
			return false
	for r in roads:
		if r != road and _dist_to_segment(c, r.p_a, r.p_b) < tuning.box_size / 2.0 + 3.2:
			return false
	for n in intersections:
		if n.pos.distance_to(c) < n.half * 2.0 + 3.5:
			return false
	return true


func house_center(h) -> Vector2:
	return h.lane.point_at(h.lane_s) + Vector2(-h.lane.heading.y, h.lane.heading.x) * tuning.house_offset()


## Points for the stats screen and the header: cars completed plus a bonus per delivery.
func score() -> int:
	return stats.completed + delivery_count * 3 + stats.ambulances * 5 + (stats.houses_built + stats.roads_built) * 5


static func _dist_to_segment(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 0.0001), 0.0, 1.0)
	return p.distance_to(a + ab * t)


func build_house(p: Vector2) -> bool:
	var spot := house_spot(p)
	if spot.is_empty():
		return false
	houses.append(House.new(houses.size(), spot.lane, spot.s, tuning.house_residents))
	stats.houses_built += 1
	events.append({"type": "house_built", "house_id": houses.size() - 1})
	return true


# --- Emergencies -----------------------------------------------------------

func _update_emergencies(dt: float) -> void:
	if not flow:
		return
	_emergency_timer -= dt
	if _emergency_timer > 0.0:
		return
	var ramp: float = exp(-time / (tuning.flow_ramp * 2.0))
	_emergency_timer = tuning.emergency_min_gap + (tuning.emergency_gap - tuning.emergency_min_gap) * ramp
	_spawn_ambulance()


func _update_ambulances(dt: float) -> void:
	var live: Array = []
	for car in _ambulances:
		if car.done:
			continue
		car.deadline -= dt
		if car.deadline <= 0.0 and _is_queued(car):
			_drop_queued(car)
			car.done = true
			lives -= 1
			exploded_count += 1
			events.append({"type": "exploded", "car_id": car.id, "car": car})
			continue
		live.append(car)
	_ambulances = live


func _is_queued(car) -> bool:
	for key in _requests:
		if _requests[key].has(car):
			return true
	return false


func _drop_queued(car) -> void:
	for key in _requests:
		_requests[key].erase(car)


func _spawn_ambulance() -> void:
	var origins: Array = _entries.filter(func(l): return not _reachable_exits(l).is_empty())
	if origins.is_empty():
		return
	var entry = _pick(origins)
	var info: Dictionary = _routes_from(entry)
	var dest = _pick_far(_reachable_exits(entry), func(l): return info.dist[l.id])
	var car = new_car(route_between(entry, dest))
	car.urgent = true
	car.type_id = "ambulance"
	car.speed = tuning.car_speed * 1.3
	car.deadline = info.dist[dest.id] / car.speed * tuning.ambulance_margin + tuning.ambulance_slack
	car.deadline_max = car.deadline
	_ambulances.append(car)
	var key := "e%d" % entry.id
	if not _requests.has(key):
		_requests[key] = []
	_requests[key].push_front(car)
	events.append({"type": "ambulance", "car_id": car.id})


# --- Road building ---------------------------------------------------------

## Roads the player could build: links joining two junctions, and stubs that run
## off one junction to a new edge of the map. Each is {kind, a, b | angle, mid}.
func road_candidates() -> Array:
	var out: Array = []
	for i in intersections.size():
		for j in range(i + 1, intersections.size()):
			if _link_fits(intersections[i], intersections[j]):
				out.append({"kind": "link", "a": i, "b": j, "mid": (intersections[i].pos + intersections[j].pos) / 2.0})
	var area := _road_area()
	for n in intersections:
		if n.arms.size() >= 4:
			continue
		for k in 8:
			var angle := k * 45.0
			var d := Vector2.from_angle(deg_to_rad(angle))
			var end: Vector2 = n.pos + d * tuning.stub_length
			if area.has_point(end) and _stub_fits(n, d, end):
				out.append({"kind": "stub", "a": n.id, "angle": angle, "mid": n.pos + d * tuning.stub_length * 0.7})
	var links: Array = out.filter(func(c): return c.kind == "link")
	return links if not links.is_empty() else out


func _road_area() -> Rect2:
	var area := Rect2(intersections[0].pos, Vector2.ZERO)
	for r in roads:
		area = area.expand(r.p_a).expand(r.p_b)
	return area.grow(tuning.stub_length * 0.6)


func _arms_clear(a, d: Vector2) -> bool:
	for arm in a.arms:
		if absf(arm.dir.angle_to(d)) < deg_to_rad(65.0):
			return false
	return a.arms.size() < 4


## Whether a straight road p0..p1 stays clear of other roads, junctions and houses.
func _path_clear(p0: Vector2, p1: Vector2, ends: Array) -> bool:
	var clear: float = tuning.box_size + 1.0
	for r in roads:
		if ends.has(r.a) or (r.b != null and ends.has(r.b)):
			continue
		if _segment_gap(p0, p1, r.p_a, r.p_b) < clear:
			return false
	for n in intersections:
		if not ends.has(n) and _dist_to_segment(n.pos, p0, p1) < tuning.box_size * 1.5:
			return false
	for h in houses:
		if _dist_to_segment(house_center(h), p0, p1) < 6.5:
			return false
	return true


func _link_fits(a, b) -> bool:
	var len: float = a.pos.distance_to(b.pos)
	if len < tuning.road_min_length or len > tuning.road_max_length:
		return false
	var d: Vector2 = (b.pos - a.pos).normalized()
	if not _arms_clear(a, d) or not _arms_clear(b, -d):
		return false
	for r in roads:
		if (r.a == a and r.b == b) or (r.a == b and r.b == a):
			return false
	return _path_clear(a.pos, b.pos, [a, b])


func _stub_fits(a, d: Vector2, end: Vector2) -> bool:
	return _arms_clear(a, d) and _path_clear(a.pos, end, [a])


## Smallest distance between two segments (0 if they cross).
static func _segment_gap(a: Vector2, b: Vector2, c: Vector2, d: Vector2) -> float:
	if Geometry2D.segment_intersects_segment(a, b, c, d) != null:
		return 0.0
	return minf(minf(_dist_to_segment(a, c, d), _dist_to_segment(b, c, d)), minf(_dist_to_segment(c, a, b), _dist_to_segment(d, a, b)))


func build_candidate(c: Dictionary) -> bool:
	if c.get("kind", "") == "stub":
		return build_stub(int(c.a), float(c.angle))
	return build_road(int(c.a), int(c.get("b", -1)))


## Insert an arm into `node` for direction `d`, keeping every lane and car's arm index valid.
func _add_arm(node, d: Vector2):
	var r: Dictionary = node.insert_arm(d, tuning.box_size, tuning.clearance_time)
	var mapping: Dictionary = r.map
	for lane in lanes:
		if lane.to_node == node:
			lane.to_arm = mapping[lane.to_arm]
		if lane.from_node == node:
			lane.from_arm = mapping[lane.from_arm]
	for car in node.box_cars:
		car.from_arm = mapping[car.from_arm]
		car.to_arm = mapping[car.to_arm]
		car.movement = node.movement(car.from_arm, car.to_arm)
	return r.arm


func build_road(a_id: int, b_id: int) -> bool:
	if a_id == b_id or a_id < 0 or b_id < 0 or a_id >= intersections.size() or b_id >= intersections.size():
		return false
	var a = intersections[a_id]
	var b = intersections[b_id]
	if not _link_fits(a, b):
		return false
	var d: Vector2 = (b.pos - a.pos).normalized()
	var arm_a = _add_arm(a, d)
	var arm_b = _add_arm(b, -d)
	var ab = MapBuilder._lane(lanes, arm_a.out_point, arm_b.in_point)
	var ba = MapBuilder._lane(lanes, arm_b.out_point, arm_a.in_point)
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
	arm_b.out_lane = ba
	arm_b.in_lane = ab
	_register_road(a, b, a.pos, b.pos, d, ab, ba)
	events.append({"type": "road_built", "a": a_id, "b": b_id})
	return true


## A new road from junction `a_id` out to a fresh edge of the map: more entries and exits.
func build_stub(a_id: int, angle_deg: float) -> bool:
	if a_id < 0 or a_id >= intersections.size():
		return false
	var a = intersections[a_id]
	var d := Vector2.from_angle(deg_to_rad(angle_deg))
	var end: Vector2 = a.pos + d * tuning.stub_length
	if not _road_area().has_point(end) or not _stub_fits(a, d, end):
		return false
	var arm_a = _add_arm(a, d)
	var lw: float = tuning.box_size / 2.0
	var ab = MapBuilder._lane(lanes, arm_a.out_point, end + Geo.right_of(d) * lw / 2.0)
	var ba = MapBuilder._lane(lanes, end + Geo.right_of(-d) * lw / 2.0, arm_a.in_point)
	ab.from_node = a
	ab.from_arm = arm_a.index
	ba.to_node = a
	ba.to_arm = arm_a.index
	ab.opposite = ba
	ba.opposite = ab
	arm_a.out_lane = ab
	arm_a.in_lane = ba
	_register_road(a, null, a.pos, end, d, ab, ba)
	_entries.append(ba)
	_exits.append(ab)
	events.append({"type": "road_built", "a": a_id, "b": -1})
	return true


func _register_road(a, b, p_a: Vector2, p_b: Vector2, d: Vector2, ab, ba) -> void:
	roads.append({"index": roads.size(), "a": a, "b": b, "p_a": p_a, "p_b": p_b, "dir": d, "lane_ab": ab, "lane_ba": ba})
	_route_cache.clear()
	stats.roads_built += 1


# --- Failure ---------------------------------------------------------------

func _check_explosions() -> void:
	for lane in lanes:
		var bonus: float = lane.to_node.patience if lane.to_node != null else 0.0
		lane.cars = _explode_over_limit(lane.cars, bonus)
	for n in intersections:
		n.box_cars = _explode_over_limit(n.box_cars, n.patience)


## Seconds a car may wait; shrinks as the run goes on.
func wait_limit(bonus: float = 0.0) -> float:
	var k := clampf(time / tuning.patience_ramp, 0.0, 1.0)
	return tuning.red_light_limit * (1.0 - tuning.patience_decay * k) + bonus


func _explode_over_limit(cars: Array, bonus: float) -> Array:
	var kept: Array = []
	for car in cars:
		var limit: float = wait_limit(bonus)
		if (car.urgent and car.deadline <= 0.0) or (not car.urgent and car.wait_time > limit):
			lives -= 1
			exploded_count += 1
			car.done = true
			events.append({"type": "exploded", "car_id": car.id, "car": car})
		else:
			kept.append(car)
	return kept
