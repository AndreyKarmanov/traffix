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
const Path = preload("res://sim/path.gd")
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
var park_features: Array = [] # [{pos, dir, rx, ry, style}] landscaped split islands & plazas

var time := 0.0
var lives := 0
var overflowed := false
var exploded_count := 0
var arrived_count := 0 # cars that reached a house
var exited_count := 0 # cars that reached the outside
var delivery_count := 0 # truck stops made at houses

var flow := false # continuous traffic whose pace ramps up with time
var combo := 1
var best_combo := 1
var combo_timer := 0.0
var bonus_points := 0
var flushes := 0
var active_curses: Array = [] # list of curse ids applied this run
var green_wave_links: Array = [] # [{a, b, road}] tapping either flips the other after green_wave_delay
var crossed_wire_links: Array = [] # [{a, b}] tapping either flips BOTH immediately
var _pending_cascades: Array = [] # [{node, timer}] delayed green-wave flips
var turn_bias := false # Scenic Detour curse: prefer turning routes
var convoy_enabled := false
var surge_enabled := false
var _convoy_timer := 18.0
var _next_convoy_id := 1
var _convoy_progress: Dictionary = {} # convoy_id -> {alive, total, broken}
var _surge_timer := 16.0
var _surging_house = null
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
var _just_exited_box: Dictionary = {} # car ids that already stepped in _update_box this tick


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
	park_features = net.get("park_features", [])
	_entries = lanes.filter(func(l): return l.is_entry())
	_exits = lanes.filter(func(l): return l.is_exit())
	_hazard_timer = tuning.hazard_start
	_emergency_timer = tuning.emergency_start
	if map.has("scatter_houses"):
		scatter_houses(int(map.scatter_houses))


func is_game_over() -> bool:
	return lives <= 0 or overflowed


func tap_light(node_id: int = 0) -> void:
	if node_id < 0 or node_id >= intersections.size():
		return
	var n = intersections[node_id]
	if n.is_link_secondary and n.linked_partner != null:
		n = n.linked_partner
		node_id = n.id
	if n.control == Ctl.LIGHT and n.is_tappable():
		n.tap()
		if n.linked_partner != null and n.linked_partner.control == Ctl.LIGHT and n.linked_partner.is_tappable():
			n.linked_partner.tap()
		stats.light_changes += 1
		events.append({"type": "light_tapped", "node": node_id, "at": n.link_center(), "phase": n.light.target})
		# Crossed Wires curse: immediately flips paired junction(s)
		for link in crossed_wire_links:
			var other_id := -1
			if link.a == node_id:
				other_id = link.b
			elif link.b == node_id:
				other_id = link.a
			if other_id >= 0 and other_id < intersections.size():
				var other = intersections[other_id]
				if other.control == Ctl.LIGHT and other.is_tappable():
					other.tap()
					events.append({"type": "light_tapped", "node": other_id, "at": other.pos, "phase": other.light.target})
		# Green Wave upgrade: schedules a one-hop delayed flip on paired junction(s)
		for link in green_wave_links:
			var other_id := -1
			if link.a == node_id:
				other_id = link.b
			elif link.b == node_id:
				other_id = link.a
			if other_id >= 0 and other_id < intersections.size():
				_pending_cascades.append({"node": other_id, "timer": tuning.green_wave_delay})


## The tappable intersection nearest to `p` within `max_dist`, or -1.
## Secondary halves of linked divided-boulevard crossings resolve to the primary.
func nearest_tappable(p: Vector2, max_dist: float = 15.0) -> int:
	var best := -1
	var best_d := max_dist
	for n in intersections:
		if n.is_link_secondary:
			continue
		var d: float = n.pos.distance_to(p)
		if n.linked_partner != null:
			d = minf(d, minf(n.linked_partner.pos.distance_to(p), n.link_center().distance_to(p)))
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


func interp_alpha() -> float:
	return clampf(_accumulator / STEP, 0.0, 1.0)


func _compute_car_pose(car) -> Dictionary:
	var front: Dictionary
	var rear_pos: Vector2
	if car.place == Car.Place.BOX and car.movement != null:
		front = car.movement.pose(car.s)
		if car.s >= car.length:
			rear_pos = car.movement.pose(car.s - car.length).pos
		elif car.lane != null:
			rear_pos = car.lane.point_at(maxf(0.0, car.lane.length - (car.length - car.s)))
		else:
			rear_pos = front.pos - front.heading * car.length
	elif car.lane != null:
		front = car.lane.pose_at(car.s)
		if car.s >= car.length:
			rear_pos = car.lane.point_at(car.s - car.length)
		elif car.route_idx > 0 and car.lane.from_node != null:
			var prev_lane = car.route[car.route_idx - 1]
			var prev_mov = car.lane.from_node.movement(prev_lane.to_arm, car.lane.from_arm) if (prev_lane.to_arm >= 0 and car.lane.from_arm >= 0) else null
			var back_dist: float = car.length - car.s
			if prev_mov != null and back_dist <= prev_mov.length:
				rear_pos = prev_mov.pose(prev_mov.length - back_dist).pos
			elif prev_mov != null:
				rear_pos = prev_lane.point_at(maxf(0.0, prev_lane.length - (back_dist - prev_mov.length)))
			else:
				rear_pos = front.pos - front.heading * car.length
		else:
			rear_pos = front.pos - front.heading * car.length
	else:
		return {"pos": Vector2.ZERO, "heading": Vector2.RIGHT}
	var diff: Vector2 = front.pos - rear_pos
	var heading: Vector2 = diff.normalized() if diff.length_squared() > 0.0001 else front.heading
	return {"pos": (front.pos + rear_pos) * 0.5, "heading": heading}


func _snapshot_all_prev() -> void:
	for lane in lanes:
		for car in lane.cars:
			if not car.has_pose:
				var p := _compute_car_pose(car)
				car.prev_pos = p.pos
				car.prev_heading = p.heading
				car.cur_pos = p.pos
				car.cur_heading = p.heading
				car.has_pose = true
			else:
				car.prev_pos = car.cur_pos
				car.prev_heading = car.cur_heading
	for n in intersections:
		for car in n.box_cars:
			if not car.has_pose:
				var p := _compute_car_pose(car)
				car.prev_pos = p.pos
				car.prev_heading = p.heading
				car.cur_pos = p.pos
				car.cur_heading = p.heading
				car.has_pose = true
			else:
				car.prev_pos = car.cur_pos
				car.prev_heading = car.cur_heading


func _snapshot_all_cur() -> void:
	for lane in lanes:
		for car in lane.cars:
			var p := _compute_car_pose(car)
			if not car.has_pose:
				car.prev_pos = p.pos
				car.prev_heading = p.heading
				car.has_pose = true
			car.cur_pos = p.pos
			car.cur_heading = p.heading
	for n in intersections:
		for car in n.box_cars:
			var p := _compute_car_pose(car)
			if not car.has_pose:
				car.prev_pos = p.pos
				car.prev_heading = p.heading
				car.has_pose = true
			car.cur_pos = p.pos
			car.cur_heading = p.heading


func tick(dt: float) -> void:
	if is_game_over():
		return
	time += dt
	_snapshot_all_prev()
	if combo > 1:
		combo_timer -= dt
		if combo_timer <= 0.0:
			combo = maxi(1, combo - 1)
			combo_timer = 3.0
	_update_cascades(dt)
	_update_siren_overrides()
	# Pre-compute linked clearance so both halves of a divided crossing flip on the exact same tick
	var clear_map: Dictionary = {}
	for n in intersections:
		clear_map[n.id] = n.is_linked_clear()
	for n in intersections:
		var was_green: bool = n.light.state == 0
		n.tick(dt, bool(clear_map.get(n.id, true)))
		if not was_green and n.light.state == 0:
			n.green_phase_clears = 0
			n.green_phase_had_queue = _node_max_queue(n) >= 3
	_just_exited_box.clear()
	for n in intersections:
		_update_box(n, dt)
	for lane in lanes:
		_update_lane(lane, dt)
	_update_spawning(dt)
	_update_parking_lots(dt)
	_update_curses(dt)
	_check_explosions()
	_update_hazards(dt)
	_update_emergencies(dt)
	_update_ambulances(dt)
	_snapshot_all_cur()
	_sample(dt)


func _update_cascades(dt: float) -> void:
	if _pending_cascades.is_empty():
		return
	var kept: Array = []
	for p in _pending_cascades:
		p.timer -= dt
		if p.timer <= 0.0:
			var nid: int = p.node
			if nid >= 0 and nid < intersections.size():
				var n = intersections[nid]
				if n.control == Ctl.LIGHT and n.is_tappable():
					n.tap()
					events.append({"type": "light_tapped", "node": nid, "at": n.pos, "phase": n.light.target})
		else:
			kept.append(p)
	_pending_cascades = kept


func _update_siren_overrides() -> void:
	for n in intersections:
		if not n.siren_override or n.control != Ctl.LIGHT or not n.is_tappable():
			continue
		for arm in n.arms:
			var lane = arm.in_lane
			if lane == null or lane.cars.is_empty():
				continue
			for car in lane.cars:
				if car.urgent and lane.length - car.s <= 16.0 and not n.light.phases[n.light.target].has(arm.index):
					tap_light(n.id)
					break


func _node_max_queue(n) -> int:
	var best := 0
	for arm in n.arms:
		if arm.in_lane != null and n.light.is_green(arm.index):
			var q := 0
			for c in arm.in_lane.cars:
				if c.wait_time > 0.3 or c.stopped:
					q += 1
			best = maxi(best, q)
	return best


func _bump_combo(amount: int = 1) -> void:
	combo = mini(tuning.combo_max, combo + amount)
	best_combo = maxi(best_combo, combo)
	combo_timer = tuning.combo_window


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
	car.color_idx = car.id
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
			if nxt == null or nxt.one_way_closed:
				continue
			var cost: float = dist[best.id] + node.box_length(best.to_arm, arm.index) + nxt.length
			if turn_bias and node.arms.size() >= 3:
				var h0: Vector2 = -node.arms[best.to_arm].dir
				var h1: Vector2 = node.arms[arm.index].dir
				if h1.dot(h0) > 0.6:
					cost += 16.0 # Scenic Detour favors turns over straight paths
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


## Probabilistic route picker with mild spawn-time congestion awareness so cars
## naturally explore alternate loops & side-streets when multiple paths exist.
func choose_route(from_lane, to_lane, allow_scenic: bool = true) -> Array:
	if from_lane == to_lane:
		return [from_lane]
	var is_scenic: bool = allow_scenic and rng.randf() < 0.38
	var dist := {from_lane.id: 0.0}
	var prev := {}
	var open: Array = [from_lane]
	var done := {}
	while not open.is_empty():
		var best = open[0]
		for l in open:
			if dist[l.id] < dist[best.id]:
				best = l
		open.erase(best)
		if best == to_lane:
			break
		done[best.id] = true
		if best.is_exit():
			continue
		var node = best.to_node
		for arm in node.arms:
			if arm.index == best.to_arm:
				continue
			var nxt = arm.out_lane
			if nxt == null or nxt.one_way_closed:
				continue
			var base_cost: float = node.box_length(best.to_arm, arm.index) + nxt.length
			if turn_bias and node.arms.size() >= 3:
				var h0: Vector2 = -node.arms[best.to_arm].dir
				var h1: Vector2 = node.arms[arm.index].dir
				if h1.dot(h0) > 0.6:
					base_cost += 16.0
			# Spawn-time congestion penalty pushes cars onto quieter alternate loops
			var queue_pen: float = float(nxt.cars.size()) * 7.5
			if not nxt.cars.is_empty() and nxt.cars[0].wait_time > 1.8:
				queue_pen += 10.0
			var factor := 1.0
			if allow_scenic:
				var is_solo: bool = nxt.is_one_way_solo()
				if is_scenic:
					factor = rng.randf_range(0.50, 1.75) * (0.80 if is_solo else 1.0)
				else:
					factor = rng.randf_range(0.92, 1.12)
			var cost: float = dist[best.id] + base_cost * factor + queue_pen
			if not dist.has(nxt.id) or cost < dist[nxt.id] - 0.0001:
				dist[nxt.id] = cost
				prev[nxt.id] = best
				if not done.has(nxt.id) and not open.has(nxt):
					open.append(nxt)
	if not dist.has(to_lane.id):
		return route_between(from_lane, to_lane)
	var route: Array = [to_lane]
	var cur = to_lane
	var guard := 0
	while cur != from_lane and guard < 64:
		guard += 1
		if not prev.has(cur.id):
			return route_between(from_lane, to_lane)
		cur = prev[cur.id]
		route.push_front(cur)
	return route if cur == from_lane else route_between(from_lane, to_lane)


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
		if h.kind == "house":
			home += h.at_home
			out += h.away
	if home + out == 0:
		return Phase.NORMAL
	return Phase.MORNING if rng.randf() * (home + out) < home else Phase.EVENING


func _house_weight(h) -> float:
	if h.is_hub or h.level >= 3:
		return 2.5
	if h.level == 2:
		return 1.7
	return 1.0


func _pick_house_weighted(pool: Array):
	var total := 0.0
	for h in pool:
		total += _house_weight(h)
	var r := rng.randf() * total
	for h in pool:
		r -= _house_weight(h)
		if r < 0.0:
			return h
	return pool[0]


func _has_city_buildings() -> bool:
	for h in houses:
		if h.kind != "house":
			return true
	return false


func _pick_city_dest(from_lane, allow_lots: bool, lot_chance: float, shop_chance: float):
	var info: Dictionary = _routes_from(from_lane)
	if allow_lots and rng.randf() < lot_chance:
		var lots: Array = houses.filter(func(h): return h.can_accept_parked() and info.dist.has(h.home_lane.id) and (h.home_lane != from_lane or h.home_s > 2.0))
		if not lots.is_empty():
			return _pick(lots)
	if rng.randf() < shop_chance:
		var shops: Array = houses.filter(func(h): return h.is_destination_only() and info.dist.has(h.home_lane.id) and (h.home_lane != from_lane or h.home_s > 2.0))
		if not shops.is_empty():
			return _pick(shops)
	return null


func _make_trip(ph: int) -> Array:
	var city_mix: bool = flow and _has_city_buildings()
	match ph:
		Phase.MORNING:
			var pool: Array = houses.filter(func(h): return h.can_spawn_commuter() and h.at_home > 0 and not h.lane.one_way_closed)
			if pool.is_empty():
				return []
			var h = _pick_house_weighted(pool)
			var info: Dictionary = _routes_from(h.lane)
			var n: int = h.at_home if h.burst else 1
			h.burst = false
			var city_dest = _pick_city_dest(h.lane, true, 0.45, 0.64) if (city_mix and n == 1) else null
			var dests: Array = _exits.filter(func(l): return info.dist.has(l.id))
			if city_dest == null and dests.is_empty():
				return []
			var far_exit = _pick_far(dests, func(l): return info.dist[l.id]) if not dests.is_empty() else null
			var cars: Array = []
			for k in n:
				h.at_home -= 1
				var c
				if city_dest != null:
					c = new_car(choose_route(h.lane, city_dest.home_lane), h, city_dest)
				else:
					c = new_car(choose_route(h.lane, far_exit), h, null)
				c.burst = n > 1
				cars.append(c)
			return cars
		Phase.EVENING:
			var pool: Array = houses.filter(func(h): return h.kind == "house" and h.away > 0 and not h.home_lane.one_way_closed)
			if pool.is_empty():
				return []
			var h = _pick_house_weighted(pool)
			var origins: Array = _entries.filter(func(l): return not l.one_way_closed and _routes_from(l).dist.has(h.home_lane.id))
			if origins.is_empty():
				return []
			var entry = _pick_far(origins, func(l): return _routes_from(l).dist[h.home_lane.id])
			var n: int = h.away if h.burst else 1
			h.burst = false
			var cars: Array = []
			for k in n:
				h.away -= 1
				var c = new_car(choose_route(entry, h.home_lane), null, h)
				c.burst = n > 1
				cars.append(c)
			return cars
	var origins: Array = _entries.filter(func(l): return not l.one_way_closed and not _reachable_exits(l).is_empty())
	if origins.is_empty():
		return []
	var freight_entries: Array = origins.filter(func(l): return l.freight_corridor)
	var entry = _pick(freight_entries) if not freight_entries.is_empty() and rng.randf() < 0.45 else _pick(origins)
	var city_dest2 = _pick_city_dest(entry, true, 0.38, 0.52) if city_mix else null
	var c
	if city_dest2 != null:
		c = new_car(choose_route(entry, city_dest2.home_lane), null, city_dest2)
	else:
		var info2: Dictionary = _routes_from(entry)
		c = new_car(choose_route(entry, _pick_far(_reachable_exits(entry), func(l): return info2.dist[l.id])))
	if entry.freight_corridor and rng.randf() < 0.65:
		_apply_type(c, {"id": "slow", "speed": 0.62, "length": 1.65})
	return [c]


## A truck enters from outside and heads for a random house or shop/office (skips parking lots).
func _make_delivery_trip(kind: Dictionary):
	var origins: Array = _entries.filter(func(l): return not _reachable_houses(l, -1.0).filter(func(h): return not h.is_parking_lot()).is_empty())
	if origins.is_empty():
		return null
	var entry = _pick(origins)
	var targets: Array = _reachable_houses(entry, -1.0).filter(func(h): return not h.is_parking_lot())
	var h = _pick_house_weighted(targets)
	var car = new_car(choose_route(entry, h.home_lane), null, h)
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

func stop_line_s(lane) -> float:
	if lane == null:
		return 0.0
	if lane.to_node != null and lane.to_node.control == Ctl.LIGHT and lane.to_node.is_tappable() and not lane.is_median_bridge:
		return maxf(0.0, lane.length - tuning.stop_offset)
	return lane.length


func _set_stopped(car, moved: float, dt: float) -> void:
	car.stopped = moved < tuning.car_speed * dt * 0.25
	car.braking = car.stopped or car.pace < car.prev_pace - 0.05
	if car.stopped:
		car.wait_time += dt
		car.total_wait += dt
		car.release_wait = maxf(car.release_wait, car.wait_time)
	else:
		car.wait_time = 0.0
		if car.place == Car.Place.LANE and car.lane != null and car.lane.length - car.s > tuning.stop_offset + 2.0:
			car.release_wait = 0.0


func _is_yellow_committed(car, lane, node) -> bool:
	if node.control != Ctl.LIGHT or node.light.state != 1:
		return false
	if not node.light.phases[node.light.current].has(lane.to_arm):
		return false
	var stop_s: float = stop_line_s(lane)
	var dist: float = stop_s - car.s
	if dist <= 0.0:
		return true # nose already reached/crossed stop/gate line on green before flip
	var v_eff: float = car.pace * lane.speed_mult
	if v_eff <= 3.0:
		return false
	var stop_dist: float = (v_eff * v_eff) / maxf(2.0 * tuning.decel * 0.52, 0.1)
	return dist >= 0.0 and dist < stop_dist


func _update_lane(lane, dt: float) -> void:
	var kept: Array = []
	var leader_s := INF
	var leader_gap := 0.0
	var leader_pace := 0.0
	var bonus: float = lane.to_node.patience if lane.to_node != null else 0.0
	var lim: float = wait_limit(bonus)
	var spd_mult: float = maxf(lane.speed_mult, 0.1)
	var comfort_d: float = tuning.decel * 0.52
	var max_d: float = tuning.decel * 1.65

	# Cross-boundary tail tracking: detect the rear-most car inside the box on our arm
	var box_lead_s := INF
	var box_lead_gap := 0.0
	var box_lead_pace := 0.0
	if lane.to_node != null:
		var best_bs := INF
		for b in lane.to_node.box_cars:
			if b.from_arm == lane.to_arm and b.s < best_bs:
				best_bs = b.s
				box_lead_s = lane.length + b.s
				box_lead_gap = b.gap_behind
				box_lead_pace = b.pace * lane.to_node.box_speed_mult / spd_mult

	for car in lane.cars:
		if _just_exited_box.has(car.id):
			# Already stepped inside _update_box this tick; never double-step at exit crosswalk!
			kept.append(car)
			leader_s = car.s
			leader_gap = car.gap_behind
			leader_pace = car.pace
			continue
		car.spawn_age += dt
		car.prev_pace = car.pace
		if car.crashed:
			car.stopped = true
			car.braking = true
			car.wait_time = 0.0
			kept.append(car)
			leader_s = car.s
			leader_gap = car.gap_behind
			leader_pace = 0.0
			continue
		if car.dwell > 0.0:
			car.dwell -= dt
			car.stopped = true
			car.braking = true
			car.wait_time = 0.0
			if car.dwell <= 0.0 and not _plan_next_leg(car):
				continue
			kept.append(car)
			# Loading Bay upgrade: dwelling trucks pull off the road and do NOT block followers
			if not lane.loading_bay:
				leader_s = car.s
				leader_gap = car.gap_behind
				leader_pace = 0.0
			continue
		var limit := INF
		var must_brake := false
		var target_v := 0.0
		var can_enter_now := false
		if leader_s < INF:
			var eff_gap: float = leader_gap * (0.78 if lane.is_one_way_solo() else 1.0)
			limit = leader_s - eff_gap
			must_brake = true
			target_v = leader_pace
		elif not car.is_on_last_lane():
			can_enter_now = _can_enter_box(car, true)
			var stop_s: float = stop_line_s(lane)
			if not can_enter_now:
				limit = stop_s
				must_brake = true
				target_v = 0.0
			else:
				limit = lane.length
				if box_lead_s < INF and box_lead_s - box_lead_gap < limit:
					limit = box_lead_s - box_lead_gap
					must_brake = true
					target_v = box_lead_pace
		if car.dest_house != null and car.is_on_last_lane():
			if car.dest_house.home_s < limit:
				limit = car.dest_house.home_s
				must_brake = true
				target_v = 0.0 if car.delivery else car.speed * 0.40

		# Domino reaction ripple for stopped followers when the leader pulls away
		var holding_launch := false
		if car.stopped and leader_s < INF and leader_pace > 0.6 and (limit - car.s) > 0.25:
			if car.launch_delay <= 0.0 and car.wait_time > 0.25:
				car.launch_delay = 0.10
			if car.launch_delay > 0.0:
				car.launch_delay = maxf(0.0, car.launch_delay - dt)
				holding_launch = car.launch_delay > 0.0
		elif not car.stopped:
			car.launch_delay = 0.0

		# Dynamic speed-aware smooth braking (accounts for lane.speed_mult; never fights throttle!)
		var braked_this_tick := false
		if must_brake and limit < INF:
			var dist: float = limit - car.s
			var v_eff: float = car.pace * spd_mult
			var tv_eff: float = target_v * spd_mult
			var brake_look := maxf(8.0, (v_eff * v_eff) / maxf(2.0 * comfort_d, 0.1) + 3.0)
			if dist > 0.0 and dist < brake_look:
				var v_safe_eff := sqrt(maxf(0.0, tv_eff * tv_eff + 2.0 * comfort_d * dist))
				var v_safe := v_safe_eff / spd_mult
				if car.pace > v_safe:
					var req_d := maxf(comfort_d, (v_eff * v_eff - tv_eff * tv_eff) / maxf(2.0 * dist, 0.15))
					var use_d := clampf(req_d, comfort_d, max_d)
					car.pace = maxf(v_safe, car.pace - (use_d / spd_mult) * dt)
					braked_this_tick = true
				if dist <= 0.04 and v_safe < 0.8:
					car.pace = 0.0
					braked_this_tick = true

		# Smooth ease-in IDM-lite acceleration (only when not actively braking)
		if holding_launch:
			car.pace = 0.0
		elif not braked_this_tick:
			var launch_scale := lerpf(0.62, 1.0, clampf(car.pace / maxf(car.speed * 0.45, 0.1), 0.0, 1.0))
			car.pace = minf(car.speed, car.pace + tuning.accel * launch_scale * dt)

		var target: float = car.s + car.pace * lane.speed_mult * dt
		if leader_s == INF and not car.is_on_last_lane() and target >= lane.length and can_enter_now:
			var leftover: float = target - lane.length
			if box_lead_s < INF:
				leftover = minf(leftover, maxf(0.0, (box_lead_s - box_lead_gap) - lane.length))
			_enter_box(car, leftover)
			# Carry box-entered car as leader so trailing cars in this same tick never phase through!
			leader_s = lane.length + car.s
			leader_gap = car.gap_behind
			leader_pace = car.pace
			continue
		var new_s := maxf(car.s, minf(target, limit))
		if must_brake and limit < INF and (limit - new_s) <= 0.04 and car.pace < 0.8:
			new_s = maxf(new_s, limit)
			car.pace = 0.0
		if new_s < target:
			car.pace = minf(car.pace, (new_s - car.s) / (dt * lane.speed_mult))
		_set_stopped(car, new_s - car.s, dt)
		if car.stopped and not car.urgent and car.wait_time > lim * 0.65:
			car.honk_cooldown -= dt
			if car.honk_cooldown <= 0.0:
				car.honk_cooldown = rng.randf_range(1.8, 2.8)
				events.append({"type": "honk", "at": lane.point_at(new_s), "car_id": car.id})
		else:
			car.honk_cooldown = maxf(0.0, car.honk_cooldown - dt * 0.5)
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
		leader_pace = car.pace
	lane.cars = kept


func _begin_dwell(car) -> void:
	car.dwell = tuning.dwell_time
	car.stopped = true
	car.wait_time = 0.0
	car.deliveries += 1
	delivery_count += 1
	var h = car.dest_house
	events.append({"type": "delivered", "car_id": car.id, "house_id": h.id})
	if h != null and h.kind == "house":
		h.deliveries += 1
		var per_upg: int = maxi(1, int(tuning.deliveries_per_upgrade))
		if h.level < 3 and h.deliveries >= h.level * per_upg:
			h.level += 1
			if h.level >= 3:
				h.is_hub = true
			h.at_home += 6
			bonus_points += 5
			events.append({"type": "house_upgraded", "house_id": h.id, "level": h.level, "at": house_center(h)})


## After a stop the truck visits one more house/shop/office or heads for the exit. False if stuck.
func _plan_next_leg(car) -> bool:
	var lane = car.lane
	var options: Array = _reachable_houses(lane, car.s + 1.0).filter(func(h): return h != car.dest_house and not h.is_parking_lot())
	if not options.is_empty() and rng.randf() < tuning.truck_continue_chance:
		var h = _pick(options)
		car.route.append_array(choose_route(lane, h.home_lane).slice(1))
		car.dest_house = h
		return true
	var info: Dictionary = _routes_from(lane)
	var exits: Array = _exits.filter(func(l): return info.dist.has(l.id))
	if exits.is_empty():
		return false
	car.route.append_array(choose_route(lane, _pick(exits)).slice(1))
	car.dest_house = null
	return true


func _can_enter_box(car, allow_yellow: bool = false) -> bool:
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
		Ctl.MERGE:
			for b in node.box_cars:
				if b.from_arm == lane.to_arm:
					if b.s < b.gap_behind:
						return false
				else:
					return false
			# Free-flow zipper alternation when both incoming arms have ready cars
			for arm in node.arms:
				if arm.index == lane.to_arm or arm.in_lane == null or arm.in_lane.cars.is_empty():
					continue
				var other = arm.in_lane
				var head = other.cars[0]
				if head.s >= other.length - 1.5 and not head.crashed:
					if head.urgent and not car.urgent:
						return false
					if car.urgent and not head.urgent:
						continue
					if node.last_merged_arm == lane.to_arm:
						return false
					if node.last_merged_arm == -1:
						if head.wait_time > car.wait_time + 0.05 or (absf(head.wait_time - car.wait_time) <= 0.05 and arm.index < lane.to_arm):
							return false
			return true
	# Cars already inside a linked median lane always clear out (ignoring red lights)
	if not lane.is_median_bridge and not node.light.is_green(lane.to_arm):
		var yellow_ok: bool = allow_yellow and _is_yellow_committed(car, lane, node)
		# Hold stopped Slip Lane right-turners while the intersection is CLEARING.
		var turn_ok: bool = node.right_on_red and node.light.state == 0 and node.is_right_turn(lane.to_arm, nxt.from_arm) and maxf(car.wait_time, car.release_wait) >= tuning.stop_pause
		if not yellow_ok and not turn_ok:
			return false
	# Anti-median-jam guard: don't enter a busy median lane unless its exit lane has room
	if nxt.is_median_bridge and not nxt.cars.is_empty() and car.route_idx + 2 < car.route.size():
		var beyond = car.route[car.route_idx + 2]
		if beyond != null and beyond.tail_room() < 0.0:
			return false
	for b in node.box_cars:
		if b.from_arm == lane.to_arm and b.s < b.gap_behind:
			return false # enforce same-arm tail spacing inside the box (anti-phasing!)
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
	var effective_wait: float = maxf(car.wait_time, car.release_wait)
	var was_waiting: bool = effective_wait > 0.3
	if node.historic:
		bonus_points += 1
	if not car.urgent and effective_wait > tuning.close_call_share * wait_limit(node.patience):
		stats.close_calls += 1
		_bump_combo(1)
		var pts: int = 3 * combo
		bonus_points += pts
		events.append({"type": "close_call", "at": node.pos, "points": pts, "combo": combo})
	if was_waiting and node.control == Ctl.LIGHT and node.light.is_green(car.from_arm):
		node.green_phase_clears += 1
		if node.green_phase_had_queue and node.green_phase_clears >= 3 and lane.cars.size() <= 1:
			node.green_phase_had_queue = false
			flushes += 1
			_bump_combo(1)
			var fpts: int = 4 * combo
			bonus_points += fpts
			events.append({"type": "queue_flush", "at": node.pos, "count": node.green_phase_clears, "points": fpts, "combo": combo})
	car.wait_time = 0.0
	car.release_wait = 0.0
	if node.control == Ctl.MERGE:
		node.last_merged_arm = car.from_arm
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
	var box_mult: float = maxf(node.box_speed_mult, 0.1)
	var comfort_d: float = tuning.decel * 0.52
	var max_d: float = tuning.decel * 1.65
	for car in node.box_cars:
		car.spawn_age += dt
		car.prev_pace = car.pace
		var len: float = car.movement.length
		var lead = null
		for k in range(kept.size() - 1, -1, -1):
			if kept[k].from_arm == car.from_arm:
				lead = kept[k]
				break
		var limit := INF
		var tv := 0.0
		if lead != null:
			limit = lead.s - lead.gap_behind
			tv = lead.pace
		# Cross-boundary tail tracking into exit lane so exiting cars slow smoothly behind queues
		var nxt = car.next_lane()
		if nxt != null and not nxt.cars.is_empty():
			var tail_car = nxt.cars.back()
			var exit_lim: float = len + (tail_car.s - tail_car.gap_behind)
			if exit_lim < limit:
				limit = exit_lim
				tv = tail_car.pace * nxt.speed_mult / box_mult
		var braked_box := false
		if limit < INF:
			var dist: float = limit - car.s
			var v_eff: float = car.pace * box_mult
			var tv_eff: float = tv * box_mult
			var brake_look := maxf(8.0, (v_eff * v_eff) / maxf(2.0 * comfort_d, 0.1) + 3.0)
			if dist > 0.0 and dist < brake_look:
				var v_safe_eff := sqrt(maxf(0.0, tv_eff * tv_eff + 2.0 * comfort_d * dist))
				var v_safe := v_safe_eff / box_mult
				if car.pace > v_safe:
					var req_d := maxf(comfort_d, (v_eff * v_eff - tv_eff * tv_eff) / maxf(2.0 * dist, 0.15))
					var use_d := clampf(req_d, comfort_d, max_d)
					car.pace = maxf(v_safe, car.pace - (use_d / box_mult) * dt)
					braked_box = true
		if not braked_box:
			var launch_scale := lerpf(0.62, 1.0, clampf(car.pace / maxf(car.speed * 0.45, 0.1), 0.0, 1.0))
			car.pace = minf(car.speed, car.pace + tuning.accel * launch_scale * dt)
		var target: float = car.s + car.pace * node.box_speed_mult * dt
		if limit < INF:
			var capped := maxf(car.s, minf(target, limit))
			if capped < target:
				car.pace = minf(car.pace, (capped - car.s) / (dt * box_mult))
			target = capped
		if target >= len:
			if nxt.tail_room() >= 0.0:
				car.place = Car.Place.LANE
				car.route_idx += 1
				car.lane = nxt
				car.s = minf(target - len, nxt.tail_room())
				car.stopped = false
				car.wait_time = 0.0
				_just_exited_box[car.id] = true
				nxt.cars.append(car) # box cars are always behind existing ones
				continue
			target = len
		_set_stopped(car, target - car.s, dt)
		car.s = target
		kept.append(car)
	node.box_cars = kept


func _arrive_home(car) -> void:
	var h = car.dest_house
	var stall_idx := -1
	if h.is_parking_lot():
		stall_idx = h.park_car({
			"color_idx": car.color_idx if car.color_idx >= 0 else car.id,
			"type_id": car.type_id,
			"speed": car.speed,
			"length": car.length,
		})
		arrived_count += 1
		_completed(car)
	elif h.is_destination_only():
		arrived_count += 1
		bonus_points += 1
		_completed(car)
	else:
		h.at_home += 1
		arrived_count += 1
		if h.level == 2:
			bonus_points += 1
		elif h.level >= 3 or h.is_hub:
			bonus_points += 2
		_completed(car)
	events.append({
		"type": "arrived",
		"car_id": car.id,
		"color_idx": car.color_idx if car.color_idx >= 0 else car.id,
		"house_id": h.id,
		"stall": stall_idx,
		"at": car.lane.point_at(car.s),
		"heading": car.lane.heading_at(car.s),
		"house_pos": house_center(h),
		"length": car.length,
		"type_id": car.type_id,
		"convoy_id": car.convoy_id,
	})


func _update_parking_lots(dt: float) -> void:
	for h in houses:
		if not h.is_parking_lot():
			continue
		h.sync_lot_state()
		match h.lot_state:
			House.LotState.EMPTY, House.LotState.FILLING:
				h.burst_timer = 0.0
				h.release_cooldown = 0.0
			House.LotState.FULL:
				if h.burst_timer <= 0.0:
					h.burst_timer = House.BURST_DELAY
					events.append({"type": "lot_full", "house_id": h.id, "at": house_center(h)})
				else:
					h.burst_timer -= dt
					if h.burst_timer <= 0.0:
						release_parking_lot(h.id, false)
			House.LotState.RELEASING:
				if h.parked.is_empty():
					h.lot_state = House.LotState.EMPTY
					h.release_cooldown = 0.0
					continue
				if h.release_cooldown > 0.0:
					h.release_cooldown = maxf(0.0, h.release_cooldown - dt)
				if h.release_cooldown <= 0.0:
					_try_release_next_from_lot(h)


func tap_parking_lot(p: Vector2, max_dist: float = 10.5) -> bool:
	var best_id := -1
	var best_d := max_dist
	for h in houses:
		if h.can_manual_release():
			var d: float = house_center(h).distance_to(p)
			if d <= best_d:
				best_d = d
				best_id = h.id
	if best_id < 0:
		return false
	return release_parking_lot(best_id, true)


func release_parking_lot(house_id: int, manual: bool = true) -> bool:
	if house_id < 0 or house_id >= houses.size():
		return false
	var h = houses[house_id]
	if not h.can_manual_release():
		return false
	var queued_count: int = h.parked.size()
	if not h.start_release(manual):
		return false
	events.append({"type": "lot_released", "house_id": h.id, "at": house_center(h), "count": queued_count, "manual": manual})
	_try_release_next_from_lot(h)
	return true


func _pick_lot_exit_plan(h, exit_lane = null, exit_s: float = -1.0) -> Dictionary:
	var use_lane = exit_lane if exit_lane != null else h.lane
	var use_s: float = exit_s if exit_s >= 0.0 else h.lane_s
	var info: Dictionary = _routes_from(use_lane)
	var exits: Array = _exits.filter(func(l): return info.dist.has(l.id))
	var shops: Array = houses.filter(func(d): return d.is_destination_only() and info.dist.has(d.home_lane.id) and (d.home_lane != use_lane or d.home_s > use_s + 2.0))
	var homes: Array = houses.filter(func(d): return d.kind == "house" and info.dist.has(d.home_lane.id) and (d.home_lane != use_lane or d.home_s > use_s + 2.0))
	var dest_h = null
	var route: Array = []
	var roll := rng.randf()
	if roll < 0.55 and not shops.is_empty():
		dest_h = _pick(shops)
		route = choose_route(use_lane, dest_h.home_lane)
	elif roll < 0.80 and not homes.is_empty():
		dest_h = _pick(homes)
		route = choose_route(use_lane, dest_h.home_lane)
	elif not exits.is_empty():
		route = choose_route(use_lane, _pick_far(exits, func(l): return info.dist[l.id]))
	elif not shops.is_empty():
		dest_h = _pick(shops)
		route = choose_route(use_lane, dest_h.home_lane)
	elif not homes.is_empty():
		dest_h = _pick(homes)
		route = choose_route(use_lane, dest_h.home_lane)
	return {"dest_house": dest_h, "route": route}


func _try_release_next_from_lot(h) -> bool:
	if h.parked.is_empty():
		h.lot_state = House.LotState.EMPTY
		h.release_cooldown = 0.0
		return false
	var entry: Dictionary = h.parked[0]
	var c_len: float = float(entry.get("length", tuning.car_length))
	var gap_behind: float = tuning.car_spacing + c_len - tuning.car_length
	# Island Courtyards prefer drive-through release onto h.lane, falling back to h.alt_lane
	var try_lanes: Array = [{"lane": h.lane, "s": h.lane_s}]
	if h.is_island and h.alt_lane != null and h.alt_lane != h.lane:
		try_lanes.append({"lane": h.alt_lane, "s": h.alt_s})
	var chosen_lane = null
	var chosen_s: float = 0.0
	var plan: Dictionary = {}
	for opt in try_lanes:
		var cand_l = opt.lane
		var cand_s: float = float(opt.s)
		if cand_l == null or cand_l.one_way_closed:
			continue
		if not cand_l.has_room_at(cand_s, gap_behind):
			continue
		var cand_plan: Dictionary = _pick_lot_exit_plan(h, cand_l, cand_s)
		if not cand_plan.route.is_empty():
			chosen_lane = cand_l
			chosen_s = cand_s
			plan = cand_plan
			break
	if chosen_lane == null:
		return false
	var route: Array = plan.route
	var c = new_car(route, h, plan.dest_house)
	c.color_idx = int(entry.get("color_idx", c.id))
	c.type_id = str(entry.get("type_id", "car"))
	c.speed = float(entry.get("speed", tuning.car_speed))
	c.pace = 0.0
	c.length = c_len
	c.gap_behind = gap_behind
	c.visited_lot = true
	c.burst = true
	c.origin_stall = int(entry.get("stall", 0))
	if not _try_place(c):
		return false
	h.pop_next_parked()
	if h.lot_state == House.LotState.RELEASING:
		h.release_cooldown = House.RELEASE_INTERVAL
	events.append({
		"type": "lot_car_exited",
		"house_id": h.id,
		"car_id": c.id,
		"color_idx": c.color_idx,
		"stall": c.origin_stall,
		"remaining": h.parked.size(),
		"exit_lane_id": chosen_lane.id,
	})
	return true


func _completed(car) -> void:
	car.done = true
	stats.completed += 1
	stats.total_wait += car.total_wait
	var pos: Vector2 = car.lane.point_at(car.s) if car.lane != null else Vector2.ZERO
	if car.urgent:
		stats.ambulances += 1
		_bump_combo(1)
		events.append({"type": "ambulance_saved", "at": pos, "combo": combo})
	elif car.total_wait < 0.25 and not car.delivery:
		_bump_combo(1)
		events.append({"type": "flow_pass", "at": pos, "combo": combo})
	if car.convoy_id > 0 and _convoy_progress.has(car.convoy_id):
		var cp: Dictionary = _convoy_progress[car.convoy_id]
		cp.alive += 1
		if cp.alive >= cp.total and not cp.broken:
			_bump_combo(2)
			var cpts: int = 15 * combo
			bonus_points += cpts
			events.append({"type": "motorcade_saved", "at": pos, "points": cpts, "combo": combo})
			_convoy_progress.erase(car.convoy_id)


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
	var at_s: float = 0.0
	if car.origin_house != null:
		if car.origin_house.is_island and lane == car.origin_house.alt_lane and lane != car.origin_house.lane:
			at_s = car.origin_house.alt_s
		else:
			at_s = car.origin_house.lane_s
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
		if target < 0 or target >= roads.size():
			return false
		var r: Dictionary = roads[target]
		if bool(r.get("median_bridge", false)):
			return false
		var rlanes: Array = r.get("lanes", [r.lane_ab])
		return rlanes.any(func(l): return l != null and not l.one_way_closed and l.speed_mult == 1.0)
	if effect == "loading_bay":
		if target < 0 or target >= roads.size():
			return false
		var r: Dictionary = roads[target]
		if bool(r.get("one_way", false)) or bool(r.get("median_bridge", false)) or r.lane_ba == null:
			return false
		return not r.lane_ab.loading_bay
	if effect == "green_wave":
		if target < 0 or target >= roads.size():
			return false
		var r: Dictionary = roads[target]
		if r.a == null or r.b == null:
			return false
		if r.a.control != Ctl.LIGHT or r.b.control != Ctl.LIGHT:
			return false
		return not _pair_linked(r.a.id, r.b.id)
	if effect == "one_way":
		if target < 0 or target >= roads.size():
			return false
		var r: Dictionary = roads[target]
		if r.a == null or r.b == null or bool(r.get("one_way", false)) or bool(r.get("median_bridge", false)) or r.lane_ba == null:
			return false
		if r.lane_ab.one_way_closed or r.lane_ba.one_way_closed:
			return false
		# Connectivity guard: closing ba (keeping ab open) must keep all entries/exits and houses usable
		return _one_way_safe(r.lane_ba)
	if target < 0 or target >= intersections.size():
		return false
	var n = intersections[target]
	if n.historic or n.is_link_secondary:
		return false # Historic Plaza blocks all intersection upgrades; linked pairs target primary only
	match effect:
		"stop_sign", "roundabout":
			return n.can_change_control() and n.linked_partner == null
		"siren_override":
			return n.control == Ctl.LIGHT and n.light.is_tappable() and not n.siren_override
		"right_on_red":
			return n.control == Ctl.LIGHT and n.arms.size() >= 3 and n.light.is_tappable() and not n.right_on_red
		"timer_light":
			return n.control == Ctl.LIGHT and n.light.is_tappable() and n.auto_interval == 0.0
		"fast_intersection":
			return n.light.is_tappable() and n.box_speed_mult == 1.0
		"patience":
			return n.light.is_tappable() and n.patience == 0.0
	return false


func _pair_linked(a_id: int, b_id: int) -> bool:
	for l in green_wave_links:
		if (l.a == a_id and l.b == b_id) or (l.a == b_id and l.b == a_id):
			return true
	for l in crossed_wire_links:
		if (l.a == a_id and l.b == b_id) or (l.a == b_id and l.b == a_id):
			return true
	return false


func _one_way_safe(closed_lane) -> bool:
	if closed_lane.cars.size() > 0:
		return false
	for h in houses:
		if h.lane == closed_lane or h.home_lane == closed_lane:
			return false
	closed_lane.one_way_closed = true
	_route_cache.clear()
	var ok := true
	var usable_exits := 0
	for e in _entries:
		if not e.one_way_closed and not _reachable_exits(e).is_empty():
			usable_exits += 1
	if usable_exits == 0:
		ok = false
	for h in houses:
		if not ok:
			break
		var info := _routes_from(h.lane)
		if not _exits.any(func(ex): return info.dist.has(ex.id)):
			ok = false
		if not _entries.any(func(en): return not en.one_way_closed and _routes_from(en).dist.has(h.home_lane.id)):
			ok = false
	closed_lane.one_way_closed = false
	_route_cache.clear()
	return ok


func apply_card(effect: String, target: int) -> bool:
	if not can_apply(effect, target):
		return false
	match effect:
		"extra_life":
			lives += 1
		"fast_road":
			var rlanes: Array = roads[target].get("lanes", [roads[target].lane_ab])
			for l in rlanes:
				if l != null:
					l.speed_mult = tuning.fast_road_mult
		"loading_bay":
			for l in roads[target].get("lanes", [roads[target].lane_ab]):
				if l != null:
					l.loading_bay = true
		"green_wave":
			var r = roads[target]
			green_wave_links.append({"a": r.a.id, "b": r.b.id, "road": target})
		"one_way":
			roads[target].lane_ba.one_way_closed = true
			_route_cache.clear()
		"siren_override":
			var n = intersections[target]
			n.siren_override = true
			if n.linked_partner != null:
				n.linked_partner.siren_override = true
		"stop_sign":
			_automate(intersections[target], Ctl.STOP, effect)
		"roundabout":
			_automate(intersections[target], Ctl.ROUNDABOUT, effect)
			_route_cache.clear()
		"right_on_red":
			var n = intersections[target]
			n.right_on_red = true
			if n.linked_partner != null:
				n.linked_partner.right_on_red = true
		"timer_light":
			intersections[target].auto_interval = tuning.auto_light_interval
			intersections[target].wear = int(tuning.wear_cars.get(effect, 0))
			intersections[target].wear_max = intersections[target].wear
		"fast_intersection":
			var n = intersections[target]
			n.box_speed_mult = tuning.box_boost
			if n.linked_partner != null:
				n.linked_partner.box_speed_mult = tuning.box_boost
			_route_cache.clear()
		"patience":
			var n = intersections[target]
			n.patience = tuning.patience_bonus
			if n.linked_partner != null:
				n.linked_partner.patience = tuning.patience_bonus
	events.append({"type": "card_applied", "effect": effect, "target": target})
	return true


func _automate(n, control: int, effect: String) -> void:
	n.set_control(control)
	n.auto_interval = 0.0
	n.wear = int(tuning.wear_cars.get(effect, 0))
	n.wear_max = n.wear


# --- Curses / City Mandates ---------------------------------------------------

func can_apply_curse(curse_id: String) -> bool:
	match curse_id:
		"grand_opening":
			return houses.any(func(h): return not h.is_hub)
		"crossed_wires":
			return roads.any(func(r): return r.a != null and r.b != null and r.a.control == Ctl.LIGHT and r.b.control == Ctl.LIGHT and not _pair_linked(r.a.id, r.b.id))
		"vip_convoy":
			return not convoy_enabled
		"freight_corridor":
			return _entries.any(func(e): return not e.one_way_closed and not e.freight_corridor)
		"scenic_detour":
			return not turn_bias
		"historic_square":
			return intersections.any(func(n): return not n.historic and n.arms.size() >= 3)
		"shift_change":
			return not surge_enabled
		"city_detour":
			return roads.any(func(r): return r.a != null and r.b != null and r.lane_ba != null and not r.lane_ab.one_way_closed and not r.lane_ba.one_way_closed and _one_way_safe(r.lane_ba))
	return false


func apply_curse(curse_id: String) -> bool:
	if not can_apply_curse(curse_id):
		return false
	var target_pos := Vector2.ZERO
	match curse_id:
		"grand_opening":
			var pool: Array = houses.filter(func(h): return not h.is_hub)
			var h = _pick(pool)
			h.level = 3
			h.is_hub = true
			h.at_home += 6
			target_pos = house_center(h)
		"crossed_wires":
			var pool: Array = roads.filter(func(r): return r.a != null and r.b != null and r.a.control == Ctl.LIGHT and r.b.control == Ctl.LIGHT and not _pair_linked(r.a.id, r.b.id))
			var r = _pick(pool)
			crossed_wire_links.append({"a": r.a.id, "b": r.b.id})
			target_pos = (r.p_a + r.p_b) / 2.0
		"vip_convoy":
			convoy_enabled = true
			_convoy_timer = 14.0
		"freight_corridor":
			var pool: Array = _entries.filter(func(e): return not e.one_way_closed and not e.freight_corridor)
			var lane = _pick(pool)
			lane.freight_corridor = true
			target_pos = lane.start
		"scenic_detour":
			turn_bias = true
			_route_cache.clear()
		"historic_square":
			var pool: Array = intersections.filter(func(n): return not n.historic and n.arms.size() >= 3)
			var n = _pick(pool)
			if n.control != Ctl.LIGHT:
				n.wear_out(tuning.box_size, tuning.clearance_time)
			n.historic = true
			target_pos = n.pos
		"shift_change":
			surge_enabled = true
			_surge_timer = 12.0
		"city_detour":
			var pool: Array = roads.filter(func(r): return r.a != null and r.b != null and r.lane_ba != null and not r.lane_ab.one_way_closed and not r.lane_ba.one_way_closed and _one_way_safe(r.lane_ba))
			var r = _pick(pool)
			r.lane_ba.one_way_closed = true
			_route_cache.clear()
			target_pos = (r.p_a + r.p_b) / 2.0
	if not active_curses.has(curse_id):
		active_curses.append(curse_id)
	events.append({"type": "curse_applied", "curse": curse_id, "at": target_pos})
	return true


func _update_curses(dt: float) -> void:
	if not flow or not spawning_enabled:
		return
	if convoy_enabled:
		_convoy_timer -= dt
		if _convoy_timer <= 0.0:
			_convoy_timer = tuning.convoy_interval
			_spawn_convoy()
	if surge_enabled:
		if _surging_house != null:
			_surging_house.surge_timer -= dt
			if _surging_house.surge_timer <= 0.0:
				_trigger_house_surge(_surging_house)
				_surging_house = null
		else:
			_surge_timer -= dt
			if _surge_timer <= 0.0:
				_surge_timer = tuning.surge_interval
				var pool: Array = houses.filter(func(h): return not h.lane.one_way_closed and h.at_home >= 3)
				if not pool.is_empty():
					_surging_house = _pick(pool)
					_surging_house.surge_timer = 5.0
					events.append({"type": "surge_warning", "at": house_center(_surging_house), "house_id": _surging_house.id})


func _spawn_convoy() -> void:
	var origins: Array = _entries.filter(func(l): return not l.one_way_closed and not _reachable_exits(l).is_empty())
	if origins.is_empty():
		return
	var entry = _pick(origins)
	var info := _routes_from(entry)
	var dest = _pick_far(_reachable_exits(entry), func(l): return info.dist[l.id])
	var cid := _next_convoy_id
	_next_convoy_id += 1
	_convoy_progress[cid] = {"alive": 0, "total": 4, "broken": false}
	var key := "e%d" % entry.id
	if not _requests.has(key):
		_requests[key] = []
	var shared_route: Array = choose_route(entry, dest)
	for k in 4:
		var c = new_car(shared_route.duplicate())
		c.convoy_id = cid
		c.burst = true
		c.type_id = "convoy"
		_requests[key].append(c)
	events.append({"type": "convoy_spawned", "at": entry.start, "convoy_id": cid})


func _trigger_house_surge(h) -> void:
	var info := _routes_from(h.lane)
	var dests: Array = _exits.filter(func(l): return info.dist.has(l.id))
	if dests.is_empty():
		return
	var key := "h%d" % h.id
	if not _requests.has(key):
		_requests[key] = []
	var count := mini(3, h.at_home)
	for k in count:
		h.at_home -= 1
		var c = new_car(choose_route(h.lane, _pick_far(dests, func(l): return info.dist[l.id])), h, null)
		c.burst = true
		_requests[key].append(c)
	events.append({"type": "surge_burst", "at": house_center(h), "count": count})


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
	if not flow or not tuning.hazards_enabled:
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

## Visible s-range [min_s, max_s] for placing houses so they never sit in offscreen road tails.
func _lane_visible_range(r: Dictionary, lane) -> Vector2:
	if r.b == null and float(r.get("offscreen_tail", 0.0)) > 0.0:
		var vis_span: float = maxf(14.0, float(r.get("expand_s", lane.length)) - float(r.a.half))
		if lane == r.lane_ab and not bool(r.get("entry_only", false)):
			return Vector2(6.0, maxf(6.0, minf(lane.length - 6.0, vis_span - 4.0)))
		return Vector2(minf(lane.length - 6.0, maxf(6.0, lane.length - vis_span + 4.0)), lane.length - 6.0)
	return Vector2(6.0, maxf(6.0, lane.length - 6.0))


## Where a new house dropped at `p` would go: {lane, s}, or {} if there is no room.
func house_spot(p: Vector2) -> Dictionary:
	var best := {}
	var best_d := 16.0
	var offset: float = tuning.house_offset()
	for r in roads:
		if bool(r.get("one_way", false)) or bool(r.get("median_bridge", false)):
			continue
		for lane in r.get("lanes", [r.lane_ab]):
			if lane == null or lane.one_way_closed:
				continue
			var vis := _lane_visible_range(r, lane)
			var s0: float = lane.closest_s(p).s
			# snap to the nearest free spot along the lane, so aim doesn't need to be exact
			for delta in [0.0, 1.0, -1.0, 2.0, -2.0, 3.0, -3.0, 4.0, -4.0, 6.0, -6.0, 8.0, -8.0, 10.0, -10.0]:
				var s: float = s0 + delta
				if s < vis.x or s > vis.y:
					continue
				var pose: Dictionary = lane.pose_at(s)
				var normal: Vector2 = Geo.right_of(pose.heading)
				var d: float = (pose.pos + normal * offset).distance_to(p)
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
	var pool: Array = roads.filter(func(r): return not bool(r.get("one_way", false)) and not bool(r.get("median_bridge", false)) and r.lane_ba != null)
	if pool.is_empty():
		return false
	var r: Dictionary = pool[rng.randi() % pool.size()]
	var lane = r.lane_ab if rng.randf() < 0.5 else r.lane_ba
	var vis := _lane_visible_range(r, lane)
	if vis.y - vis.x < 2.0:
		return false
	var s := rng.randf_range(vis.x, vis.y)
	var pose: Dictionary = lane.pose_at(s)
	var p: Vector2 = pose.pos + Geo.right_of(pose.heading) * tuning.house_offset()
	var spot := house_spot(p)
	if spot.is_empty():
		return false
	houses.append(House.new(houses.size(), spot.lane, spot.s, tuning.house_residents))
	return true


func can_build_random_house() -> bool:
	var pool: Array = roads.filter(func(r): return not bool(r.get("one_way", false)) and not bool(r.get("median_bridge", false)) and r.lane_ba != null)
	if pool.is_empty():
		return false
	for i in 60:
		var r: Dictionary = pool[rng.randi() % pool.size()]
		var lane = r.lane_ab if i % 2 == 0 else r.lane_ba
		var vis := _lane_visible_range(r, lane)
		if vis.y - vis.x < 2.0:
			continue
		var s := rng.randf_range(vis.x, vis.y)
		var pose: Dictionary = lane.pose_at(s)
		var p: Vector2 = pose.pos + Geo.right_of(pose.heading) * tuning.house_offset()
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
	var pose: Dictionary = lane.pose_at(s)
	var c: Vector2 = pose.pos + Geo.right_of(pose.heading) * tuning.house_offset()
	for h in houses:
		if house_center(h).distance_to(c) < 7.0:
			return false
	for r in roads:
		if r != road and _dist_to_road(c, r) < tuning.box_size * 0.5 + 3.2:
			return false
	for n in intersections:
		if n.pos.distance_to(c) < n.half * 2.0 + 3.5:
			return false
	return true


func house_center(h) -> Vector2:
	if h.is_island:
		return h.island_pos
	var pose: Dictionary = h.lane.pose_at(h.lane_s)
	return pose.pos + Geo.right_of(pose.heading) * tuning.house_offset()


## Points for the stats screen and the header: cars completed plus mastery bonuses.
func score() -> int:
	return stats.completed + delivery_count * 3 + stats.ambulances * 5 + (stats.houses_built + stats.roads_built) * 5 + bonus_points


static func _dist_to_segment(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 0.0001), 0.0, 1.0)
	return p.distance_to(a + ab * t)


static func _dist_to_polyline(p: Vector2, pts: PackedVector2Array) -> float:
	if pts.is_empty():
		return INF
	if pts.size() == 1:
		return p.distance_to(pts[0])
	var best := INF
	for i in range(1, pts.size()):
		best = minf(best, _dist_to_segment(p, pts[i - 1], pts[i]))
	return best


static func _lane_pts(lane) -> PackedVector2Array:
	if lane.path != null and lane.path.points.size() >= 2:
		return lane.path.points
	return PackedVector2Array([lane.start, lane.end])


static func _dist_to_lane(p: Vector2, lane) -> float:
	return _dist_to_polyline(p, _lane_pts(lane))


## Lane-accurate minimum distance from `p` to any active lane of corridor `r`.
## Inside wide split medians, open island space correctly reads as clear!
static func _dist_to_road(p: Vector2, r: Dictionary) -> float:
	var rlanes: Array = r.get("lanes", [])
	if not rlanes.is_empty():
		var best := INF
		for l in rlanes:
			if l != null and not l.one_way_closed:
				best = minf(best, _dist_to_lane(p, l))
		if best < INF:
			return best
	if r.has("center_pts") and r.center_pts.size() >= 2:
		return _dist_to_polyline(p, r.center_pts)
	return _dist_to_segment(p, r.p_a, r.p_b)


func _dist_to_ground_lanes(p: Vector2, skip_lanes: Array = []) -> float:
	var best := INF
	for l in lanes:
		if l == null or l.one_way_closed or skip_lanes.has(l):
			continue
		if not l.has_bridge():
			best = minf(best, _dist_to_lane(p, l))
		else:
			var pts: PackedVector2Array = _lane_pts(l)
			for i in range(1, pts.size()):
				var s_mid: float = (float(l.path.cum[i - 1]) + float(l.path.cum[i])) * 0.5
				if not l.is_elevated_at(s_mid):
					best = minf(best, _dist_to_segment(p, pts[i - 1], pts[i]))
	return best


static func _polyline_gap(pts_a: PackedVector2Array, pts_b: PackedVector2Array) -> float:
	var best := INF
	for i in range(1, pts_a.size()):
		for j in range(1, pts_b.size()):
			var g := _segment_gap(pts_a[i - 1], pts_a[i], pts_b[j - 1], pts_b[j])
			if g == 0.0:
				return 0.0
			best = minf(best, g)
	return best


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
	var car = new_car(choose_route(entry, dest, false))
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


func _arms_clear(a, d: Vector2, min_deg: float = 65.0) -> bool:
	for arm in a.arms:
		if absf(arm.dir.angle_to(d)) < deg_to_rad(min_deg):
			return false
	return a.arms.size() < 4


## Live lane splicing: splits `target_lane` cleanly at arc-length `s_cut` by
## inserting a new 1-way fork/merge node, migrating all active cars, routes,
## queued requests, and roadside buildings with zero lost cars or phasing.
func splice_node_on_lane(target_lane, s_cut: float, is_merge: bool = false) -> Dictionary:
	if target_lane == null or target_lane.is_median_bridge or target_lane.has_bridge():
		return {"ok": false}
	var old_len: float = target_lane.length
	if s_cut < 9.5 or s_cut > old_len - 9.5:
		return {"ok": false}
	var IntersectionScript = load("res://sim/intersection.gd")
	var LaneScript = load("res://sim/lane.gd")
	var cut_pose: Dictionary = target_lane.pose_at(s_cut)
	var node = IntersectionScript.new(intersections.size(), "f%d" % intersections.size(), cut_pose.pos)
	if is_merge:
		node.force_control = Ctl.MERGE
	node.add_arm(-cut_pose.heading, -1) # inbound from lane_before
	node.add_arm(cut_pose.heading, 1) # outbound to lane_after
	node.finalize(tuning.box_size, tuning.clearance_time)
	# Keep splice node compact (pure 1-way fork radius) even before the 3rd ramp arm attaches
	node.half = tuning.box_size * 0.34
	node.arms[0].in_point = node.pos + node.arms[0].dir * node.half
	node.arms[0].out_point = node.arms[0].in_point
	node.arms[1].in_point = node.pos + node.arms[1].dir * node.half
	node.arms[1].out_point = node.arms[1].in_point
	node._movements[0 * 16 + 1] = node._make_path(node.arms[0], node.arms[1])
	node._movements[1 * 16 + 0] = node._make_path(node.arms[1], node.arms[0])
	intersections.append(node)

	var in_arm = node.arms[0]
	var out_arm = node.arms[1]
	var cut_s0: float = maxf(0.5, s_cut - node.half)
	var cut_s1: float = minf(old_len - 0.5, s_cut + node.half)

	# Build trimmed path for lane_before (0..cut_s0) and lane_after (cut_s1..old_len)
	var before_pts: Array = []
	var steps_b: int = 16
	for i in steps_b + 1:
		before_pts.append(target_lane.pose_at(cut_s0 * float(i) / float(steps_b)).pos)
	before_pts[steps_b] = in_arm.in_point
	var before_path = Path.from_points(before_pts)
	before_path.set_end_tangents(target_lane.heading_at(0.0), -in_arm.dir)

	var after_pts: Array = []
	var steps_a: int = 16
	for i in steps_a + 1:
		after_pts.append(target_lane.pose_at(lerpf(cut_s1, old_len, float(i) / float(steps_a))).pos)
	after_pts[0] = out_arm.out_point
	var after_path = Path.from_points(after_pts)
	after_path.set_end_tangents(out_arm.dir, target_lane.heading_at(old_len))

	# Reuse target_lane as lane_before; allocate lane_after
	var old_to_node = target_lane.to_node
	var old_to_arm: int = target_lane.to_arm
	var old_cars: Array = target_lane.cars.duplicate()
	var old_corridor: int = target_lane.corridor_id
	var old_speed_mult: float = target_lane.speed_mult
	var was_exit: bool = target_lane.is_exit()

	var lane_after = LaneScript.new()
	lane_after.id = lanes.size()
	lane_after.corridor_id = old_corridor
	lane_after.is_standalone = true
	lane_after.speed_mult = old_speed_mult
	lane_after.setup_path(after_path)
	lane_after.from_node = node
	lane_after.from_arm = out_arm.index
	lane_after.to_node = old_to_node
	lane_after.to_arm = old_to_arm
	lanes.append(lane_after)

	target_lane.setup_path(before_path)
	target_lane.to_node = node
	target_lane.to_arm = in_arm.index
	in_arm.in_lane = target_lane
	out_arm.out_lane = lane_after
	if old_to_node != null and old_to_arm >= 0 and old_to_arm < old_to_node.arms.size():
		old_to_node.arms[old_to_arm].in_lane = lane_after
	if was_exit:
		_exits.erase(target_lane)
		_exits.append(lane_after)
	if old_corridor >= 0 and old_corridor < roads.size():
		roads[old_corridor].lanes.append(lane_after)

	# Migrate cars on target_lane across lane_before / box / lane_after
	target_lane.cars.clear()
	for c in old_cars:
		var idx: int = c.route.find(target_lane)
		if idx >= 0:
			c.route.insert(idx + 1, lane_after)
		if c.s < cut_s0:
			c.s = clampf(c.s, 0.0, target_lane.length)
			target_lane.insert_car(c)
		elif c.s <= cut_s1:
			c.place = Car.Place.BOX
			c.node = node
			c.from_arm = in_arm.index
			c.to_arm = out_arm.index
			c.movement = node.movement(in_arm.index, out_arm.index)
			c.s = clampf(c.s - cut_s0, 0.0, c.movement.length)
			node.box_cars.append(c)
		else:
			c.route_idx += 1
			c.lane = lane_after
			c.s = clampf(c.s - cut_s1, 0.0, lane_after.length)
			lane_after.insert_car(c)

	# Update routes for any other cars referencing target_lane
	for l in lanes:
		if l == target_lane or l == lane_after:
			continue
		for c in l.cars:
			var idx: int = c.route.find(target_lane)
			if idx >= 0:
				c.route.insert(idx + 1, lane_after)
				if idx < c.route_idx:
					c.route_idx += 1
	for n in intersections:
		if n == node:
			continue
		for c in n.box_cars:
			var idx: int = c.route.find(target_lane)
			if idx >= 0:
				c.route.insert(idx + 1, lane_after)
				if idx < c.route_idx:
					c.route_idx += 1
	for key in _requests:
		for c in _requests[key]:
			var idx: int = c.route.find(target_lane)
			if idx >= 0:
				c.route.insert(idx + 1, lane_after)

	# Re-project any houses referencing target_lane
	for h in houses:
		if h.lane == target_lane and h.lane_s > cut_s0:
			h.lane = lane_after
			h.lane_s = clampf(h.lane_s - cut_s1, 3.5, maxf(3.5, lane_after.length - 3.5))
		elif h.lane == target_lane:
			h.lane_s = clampf(h.lane_s, 3.5, maxf(3.5, target_lane.length - 3.5))
		if h.home_lane == target_lane and h.home_s > cut_s0:
			h.home_lane = lane_after
			h.home_s = clampf(h.home_s - cut_s1, 3.5, maxf(3.5, lane_after.length - 3.5))
		elif h.home_lane == target_lane:
			h.home_s = clampf(h.home_s, 3.5, maxf(3.5, target_lane.length - 3.5))
		if h.alt_lane == target_lane and h.alt_s > cut_s0:
			h.alt_lane = lane_after
			h.alt_s = clampf(h.alt_s - cut_s1, 3.5, maxf(3.5, lane_after.length - 3.5))
		elif h.alt_lane == target_lane:
			h.alt_s = clampf(h.alt_s, 3.5, maxf(3.5, target_lane.length - 3.5))

	_route_cache.clear()
	return {"ok": true, "node": node, "before": target_lane, "after": lane_after}


## Whether a straight road p0..p1 stays clear of other roads, junctions and houses.
func _path_clear(p0: Vector2, p1: Vector2, ends: Array) -> bool:
	var clear: float = tuning.box_size + 1.0
	var seg := PackedVector2Array([p0, p1])
	for r in roads:
		if ends.has(r.a) or (r.b != null and ends.has(r.b)):
			continue
		var rpts: PackedVector2Array = r.get("center_pts", PackedVector2Array([r.p_a, r.p_b]))
		if _polyline_gap(seg, rpts) < clear:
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
	var kind: String = str(c.get("kind", ""))
	if kind == "stub":
		return build_stub(int(c.a), float(c.angle))
	return build_road(int(c.a), int(c.get("b", -1)))


## Insert an arm into `node` for direction `d`, keeping every lane and car's arm index valid.
func _add_arm(node, d: Vector2, p_one_way: int = 0):
	var r: Dictionary = node.insert_arm(d, tuning.box_size, tuning.clearance_time, p_one_way)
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
	var cp = Path.from_points([p_a, p_b])
	var ridx: int = roads.size()
	ab.corridor_id = ridx
	if ba != null:
		ba.corridor_id = ridx
	roads.append({
		"index": ridx,
		"a": a,
		"b": b,
		"p_a": p_a,
		"p_b": p_b,
		"dir": d,
		"end_dir": d,
		"expand_pos": p_b,
		"expand_s": float(cp.length),
		"offscreen_tail": 0.0,
		"is_curved": false,
		"one_way": ba == null,
		"median_bridge": false,
		"splits": [],
		"split_islands": [],
		"center_path": cp,
		"center_pts": cp.points,
		"lane_ab": ab,
		"lane_ba": ba,
		"lanes": [ab] if ba == null else [ab, ba],
	})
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
			combo = 1
			combo_timer = 0.0
			if car.convoy_id > 0 and _convoy_progress.has(car.convoy_id):
				_convoy_progress[car.convoy_id].broken = true
			var epos: Vector2 = car.lane.point_at(car.s) if car.lane != null else (car.node.pos if car.node != null else Vector2.ZERO)
			events.append({"type": "exploded", "car_id": car.id, "car": car, "at": epos})
		else:
			kept.append(car)
	return kept
