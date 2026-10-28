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
const MapBuilder = preload("res://sim/map_builder.gd")

enum Phase { MORNING, NORMAL, EVENING }

const STEP := 1.0 / 60.0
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
var events: Array = [] # {type, ...}; cleared by drain_events()

var _entries: Array = []
var _exits: Array = []
var _next_car_id := 1
var _spawn_timer := 0.0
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


func is_game_over() -> bool:
	return lives <= 0 or overflowed


func tap_light(node_id: int = 0) -> void:
	intersections[node_id].light.tap()


## The tappable intersection nearest to `p` within `max_dist`, or -1.
func nearest_tappable(p: Vector2, max_dist: float = 15.0) -> int:
	var best := -1
	var best_d := max_dist
	for n in intersections:
		var d: float = n.pos.distance_to(p)
		if n.light.is_tappable() and d <= best_d:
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
		n.light.tick(dt)
	for n in intersections:
		_update_box(n, dt)
	for lane in lanes:
		_update_lane(lane, dt)
	_update_spawning(dt)
	_check_explosions()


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
	return car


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


func _make_trip():
	match phase:
		Phase.MORNING:
			var pool: Array = houses.filter(func(h): return h.at_home > 0)
			if pool.is_empty():
				return null
			var h = _pick(pool)
			var info: Dictionary = _routes_from(h.lane)
			var dests: Array = _exits.filter(func(l): return info.dist.has(l.id))
			if dests.is_empty():
				return null
			h.at_home -= 1
			return new_car(route_between(h.lane, _pick(dests)), h, null)
		Phase.EVENING:
			var pool: Array = houses.filter(func(h): return h.away > 0)
			if pool.is_empty():
				return null
			var h = _pick(pool)
			var origins: Array = _entries.filter(func(l): return _routes_from(l).dist.has(h.home_lane.id))
			if origins.is_empty():
				return null
			h.away -= 1
			return new_car(route_between(_pick(origins), h.home_lane), null, h)
	var origins: Array = _entries.filter(func(l): return not _reachable_exits(l).is_empty())
	if origins.is_empty():
		return null
	var entry = _pick(origins)
	return new_car(route_between(entry, _pick(_reachable_exits(entry))))


## Exits an entry lane can reach, excluding the exit of its own road.
func _reachable_exits(entry) -> Array:
	var info: Dictionary = _routes_from(entry)
	return _exits.filter(func(l): return info.dist.has(l.id) and l != entry.opposite)


# --- Movement -------------------------------------------------------------

func _set_stopped(car, moved: float, dt: float) -> void:
	car.stopped = moved < tuning.car_speed * dt * 0.5
	car.wait_time = car.wait_time + dt if car.stopped else 0.0


func _update_lane(lane, dt: float) -> void:
	var kept: Array = []
	var leader_s := INF
	for car in lane.cars:
		var limit := INF
		var target: float = car.s + tuning.car_speed * dt
		if not kept.is_empty():
			limit = leader_s - tuning.car_spacing
		elif not car.is_on_last_lane():
			limit = lane.length
			if target >= lane.length and _can_enter_box(car):
				_enter_box(car, target - lane.length)
				continue
		var new_s := maxf(car.s, minf(target, limit))
		_set_stopped(car, new_s - car.s, dt)
		car.s = new_s
		if car.is_on_last_lane():
			if car.dest_house != null:
				if new_s >= car.dest_house.home_s:
					_arrive_home(car)
					continue
			elif new_s >= lane.length:
				_exit_map(car)
				continue
		kept.append(car)
		leader_s = new_s
	lane.cars = kept


func _can_enter_box(car) -> bool:
	var lane = car.lane
	var node = lane.to_node
	var nxt = car.next_lane()
	if not node.light.is_green(lane.to_arm):
		return false
	if nxt.tail_s() < tuning.car_spacing:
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
	car.wait_time = 0.0
	node.box_cars.append(car)


func _update_box(node, dt: float) -> void:
	var kept: Array = []
	for car in node.box_cars:
		var len: float = car.movement.length
		var target: float = car.s + tuning.car_speed * dt
		if target >= len:
			var nxt = car.next_lane()
			if nxt.tail_s() >= tuning.car_spacing:
				car.place = Car.Place.LANE
				car.route_idx += 1
				car.lane = nxt
				car.s = minf(target - len, nxt.tail_s() - tuning.car_spacing)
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
	events.append({"type": "arrived", "car_id": car.id, "house_id": car.dest_house.id})


func _exit_map(car) -> void:
	exited_count += 1
	if car.origin_house != null:
		car.origin_house.away += 1
	events.append({"type": "exited", "car_id": car.id, "lane": car.lane.id})


# --- Spawning -------------------------------------------------------------

func _update_spawning(dt: float) -> void:
	if spawning_enabled:
		_spawn_timer += dt
		while _spawn_timer >= tuning.spawn_interval:
			_spawn_timer -= tuning.spawn_interval
			_request_spawn()
	for key in _requests:
		var queue: Array = _requests[key]
		if not queue.is_empty() and _try_place(queue[0]):
			queue.pop_front()
		if queue.size() > tuning.max_backlog and not overflowed:
			overflowed = true
			events.append({"type": "overflow", "spawn_point": key})


func _request_spawn() -> void:
	var car = _make_trip()
	if car == null:
		return
	var key: String = "h%d" % car.origin_house.id if car.origin_house != null else "e%d" % car.lane.id
	if not _requests.has(key):
		_requests[key] = []
	_requests[key].append(car)


func _try_place(car) -> bool:
	var lane = car.lane
	var at_s: float = car.origin_house.lane_s if car.origin_house != null else 0.0
	if not lane.has_room_at(at_s, tuning.car_spacing):
		return false
	car.place = Car.Place.LANE
	car.s = at_s
	lane.insert_car(car)
	events.append({"type": "spawned", "car_id": car.id, "lane": lane.id})
	return true


# --- Failure ---------------------------------------------------------------

func _check_explosions() -> void:
	for lane in lanes:
		lane.cars = _explode_over_limit(lane.cars)
	for n in intersections:
		n.box_cars = _explode_over_limit(n.box_cars)


func _explode_over_limit(cars: Array) -> Array:
	var kept: Array = []
	for car in cars:
		if car.wait_time > tuning.red_light_limit:
			lives -= 1
			exploded_count += 1
			events.append({"type": "exploded", "car_id": car.id, "car": car})
		else:
			kept.append(car)
	return kept
