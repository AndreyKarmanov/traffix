extends RefCounted
## Lively procedural vehicle renderer with 120Hz sub-step interpolation:
## Zero bumper overlap (chunky toy proportions < car_spacing), smooth damped
## squash/stretch, flashing amber blinkers, headlight cones, clear driveway
## pull-out & turn-in parking animations, impatience jitter, ambulance halos,
## VIP badges, and loading-bay pull-aside.

const Geo = preload("res://sim/geo.gd")
const Geometry = preload("res://render/geometry.gd")
const Car = preload("res://sim/car.gd")

const CAR_COLORS := [
	Color("f25f5c"), # coral red
	Color("ffb703"), # sunny amber
	Color("2a9d8f"), # seafoam teal
	Color("4895ef"), # sky blue
	Color("9b72cf"), # lavender
	Color("fb8500"), # tangerine
	Color("52b788"), # meadow green
]
const INK := Color("2b2f38")
const PARK_DURATION := 0.60
const PULL_OUT_DIST := 5.4

var _vis_squash: Dictionary = {} # car.id -> smoothed sx
var _parking_cars: Array = [] # active driveway turn-in animations
var _entering_stalls: Dictionary = {} # house_id * 16 + stall -> count
var _bevel_cache: Dictionary = {} # quantized (hl, hw) -> PackedVector2Array
var _bridge_cars_buf: Array = [] # elevated cars collected during ground pass
var _bridge_buf_valid := false
var _tmp_quad := PackedVector2Array()
var _tmp_oct := PackedVector2Array()
var last_ground_count := 0
var last_bridge_count := 0


func _init() -> void:
	_tmp_quad.resize(4)
	_tmp_oct.resize(8)


func clear() -> void:
	_vis_squash.clear()
	_parking_cars.clear()
	_entering_stalls.clear()
	_bridge_cars_buf.clear()
	_bridge_buf_valid = false
	last_ground_count = 0
	last_bridge_count = 0


func parking_count() -> int:
	return _parking_cars.size()


func bevel_cache_size() -> int:
	return _bevel_cache.size()


static func _stall_key(house_id: int, stall: int) -> int:
	return house_id * 16 + stall


func update(dt: float) -> void:
	if _parking_cars.is_empty():
		return
	var i: int = _parking_cars.size() - 1
	while i >= 0:
		var p: Dictionary = _parking_cars[i]
		var age: float = float(p.age) + dt
		if age >= PARK_DURATION:
			var stall: int = int(p.get("stall", -1))
			if stall >= 0:
				var skey: int = _stall_key(int(p.get("house_id", -1)), stall)
				var cnt: int = int(_entering_stalls.get(skey, 0)) - 1
				if cnt <= 0:
					_entering_stalls.erase(skey)
				else:
					_entering_stalls[skey] = cnt
			var last: int = _parking_cars.size() - 1
			if i != last:
				_parking_cars[i] = _parking_cars[last]
			_parking_cars.pop_back()
		else:
			p.age = age
		i -= 1


func spawn_parking_car(e: Dictionary) -> void:
	var heading: Vector2 = e.get("heading", Vector2.RIGHT)
	if heading.length_squared() < 0.0001:
		heading = Vector2.RIGHT
	else:
		heading = heading.normalized()
	var length: float = float(e.get("length", 3.4))
	var at: Vector2 = e.get("at", Vector2.ZERO)
	var house_id: int = int(e.get("house_id", -1))
	var stall: int = int(e.get("stall", -1))
	var house_pos: Vector2 = e.get("stall_pos", e.get("house_pos", at))
	var p0: Vector2 = at - heading * (length * 0.5)
	_parking_cars.append({
		"id": int(e.get("car_id", 0)),
		"color_idx": int(e.get("color_idx", e.get("car_id", 0))),
		"house_id": house_id,
		"stall": stall,
		"is_lot": stall >= 0,
		"p0": p0,
		"c": p0 + heading * 2.6,
		"p2": house_pos,
		"length": length,
		"type_id": str(e.get("type_id", "car")),
		"convoy_id": int(e.get("convoy_id", 0)),
		"age": 0.0,
	})
	if stall >= 0:
		var skey: int = _stall_key(house_id, stall)
		_entering_stalls[skey] = int(_entering_stalls.get(skey, 0)) + 1


func is_stall_entering(house_id: int, stall: int) -> bool:
	return _entering_stalls.has(_stall_key(house_id, stall))


static func is_car_elevated(car) -> bool:
	return car.place == Car.Place.LANE and car.lane != null and car.lane.is_elevated_at(car.s - car.length * 0.5)


func draw_cars(ci: CanvasItem, world, clock: float, offset: Vector2, ppu: float) -> void:
	draw_ground_cars(ci, world, clock, offset, ppu)
	draw_bridge_cars(ci, world, clock, offset, ppu)


func draw_ground_cars(ci: CanvasItem, world, clock: float, offset: Vector2, ppu: float) -> void:
	var alpha: float = world.interp_alpha()
	var seen_count: int = 0
	var ground_count: int = 0
	_bridge_cars_buf.clear()
	for lane in world.lanes:
		var has_br: bool = lane.has_bridge()
		for car in lane.cars:
			seen_count += 1
			if has_br and is_car_elevated(car):
				_bridge_cars_buf.append(car)
			else:
				ground_count += 1
				_draw_one(ci, car, world, clock, alpha)
	for n in world.intersections:
		for car in n.box_cars:
			seen_count += 1
			ground_count += 1
			_draw_one(ci, car, world, clock, alpha)
	for p in _parking_cars:
		_draw_parking_one(ci, p, clock)
	_bridge_buf_valid = true
	last_ground_count = ground_count
	last_bridge_count = _bridge_cars_buf.size()
	if _vis_squash.size() > seen_count + 40:
		_vis_squash.clear()


func draw_bridge_cars(ci: CanvasItem, world, clock: float, offset: Vector2, ppu: float) -> void:
	var alpha: float = world.interp_alpha()
	if _bridge_buf_valid:
		_bridge_buf_valid = false
		for car in _bridge_cars_buf:
			_draw_one(ci, car, world, clock, alpha)
		return
	var bridge_count: int = 0
	for lane in world.lanes:
		if not lane.has_bridge():
			continue
		for car in lane.cars:
			if is_car_elevated(car):
				bridge_count += 1
				_draw_one(ci, car, world, clock, alpha)
	last_bridge_count = bridge_count


func _draw_bevel_xform(ci: CanvasItem, hl: float, hw: float, c: float, origin: Vector2, ax: Vector2, ay: Vector2, col: Color) -> void:
	var local: PackedVector2Array = _bevel(hl, hw, c)
	for i in 8:
		var lp: Vector2 = local[i]
		_tmp_oct[i] = origin + ax * lp.x + ay * lp.y
	ci.draw_colored_polygon(_tmp_oct, col)


func _draw_rect_xform(ci: CanvasItem, x: float, y: float, w: float, h: float, origin: Vector2, ax: Vector2, ay: Vector2, col: Color) -> void:
	var x1: float = x + w
	var y1: float = y + h
	_tmp_quad[0] = origin + ax * x + ay * y
	_tmp_quad[1] = origin + ax * x1 + ay * y
	_tmp_quad[2] = origin + ax * x1 + ay * y1
	_tmp_quad[3] = origin + ax * x + ay * y1
	ci.draw_colored_polygon(_tmp_quad, col)


func _draw_parking_one(ci: CanvasItem, p: Dictionary, clock: float) -> void:
	var t: float = clampf(float(p.age) / PARK_DURATION, 0.0, 1.0)
	var e: float = t * t * (3.0 - 2.0 * t)
	var p0: Vector2 = p.p0
	var c: Vector2 = p.c
	var p2: Vector2 = p.p2
	var pos: Vector2 = p0.lerp(c, e).lerp(c.lerp(p2, e), e)
	var tang: Vector2 = (c - p0).lerp(p2 - c, e)
	var h: Vector2 = tang.normalized() if tang.length_squared() > 0.0001 else (p2 - p0).normalized()
	var rgt: Vector2 = Geo.right_of(h)

	var is_lot: bool = bool(p.get("is_lot", false))
	var scale_k: float = lerpf(1.0, 0.68, e) if is_lot else lerpf(1.0, 0.80, t)
	var fade: float = 1.0 if (is_lot or t < 0.72) else clampf(1.0 - (t - 0.72) / 0.28, 0.0, 1.0)
	var length: float = float(p.length) * 0.94
	var w: float = float(p.length) * 0.62
	var hl: float = length * 0.5
	var hw: float = w * 0.5

	var ax: Vector2 = h * scale_k
	var ay: Vector2 = rgt * scale_k

	# Ground shadow (world space, zero transform switch)
	_draw_bevel_xform(ci, hl, hw, 0.38, pos + Vector2(0.20, 0.30), ax, ay, Color(0, 0, 0, 0.16 * fade))

	var cidx: int = int(p.get("color_idx", p.id))
	var col: Color = CAR_COLORS[posmod(cidx, CAR_COLORS.size())]
	var type_id: String = str(p.type_id)
	if type_id == "fast":
		col = Color("ff4d6d")
	elif type_id == "convoy":
		col = Color("f6c945")
	col.a = fade
	_draw_passenger_body(ci, hl, hw, w, col, type_id == "fast", int(p.convoy_id) > 0, pos, ax, ay, fade)

	# Headlights
	var hl_col := Color(1.0, 0.96, 0.76, fade)
	var br_col := Color(1.0, 0.16, 0.16, fade)
	for sd in [-1.0, 1.0]:
		var sdf: float = float(sd)
		_draw_rect_xform(ci, hl - 0.22, sdf * (hw - 0.34) - 0.16, 0.25, 0.32, pos, ax, ay, hl_col)
		_draw_rect_xform(ci, -hl - 0.03, sdf * (hw - 0.36) - 0.18, 0.26, 0.36, pos, ax, ay, br_col)
	# Flashing left blinker through the driveway turn
	if fmod(clock, 0.44) < 0.24:
		var side_y: float = -hw + 0.12
		var f_pt: Vector2 = pos + ax * (hl - 0.2) + ay * side_y
		var r_pt: Vector2 = pos + ax * (-hl + 0.2) + ay * side_y
		ci.draw_circle(f_pt, 0.42 * scale_k, Color(1.0, 0.78, 0.1, 0.5 * fade))
		ci.draw_circle(f_pt, 0.22 * scale_k, Color(1.0, 0.82, 0.25, fade))
		ci.draw_circle(r_pt, 0.34 * scale_k, Color(1.0, 0.78, 0.1, 0.42 * fade))
		ci.draw_circle(r_pt, 0.18 * scale_k, Color(1.0, 0.82, 0.25, fade))


func _draw_one(ci: CanvasItem, car, world, clock: float, alpha: float) -> void:
	var pos: Vector2
	var h: Vector2
	if car.has_pose:
		pos = car.prev_pos.lerp(car.cur_pos, alpha)
		h = Vector2.from_angle(lerp_angle(car.prev_heading.angle(), car.cur_heading.angle(), alpha))
	else:
		var pose: Dictionary = Geometry.car_pose(car, world.tuning)
		pos = pose.pos
		h = pose.heading
	var rgt: Vector2 = Geo.right_of(h)
	var extra_scale: float = 1.0
	var body_alpha: float = 1.0

	# Distance-driven quadratic Bezier driveway pull-out (never slides sideways while stopped)
	var on_lot_lane: bool = false
	var orig_s: float = 0.0
	if car.origin_house != null and car.origin_house.is_parking_lot() and car.origin_stall >= 0 and car.place == Car.Place.LANE:
		if car.lane == car.origin_house.lane:
			on_lot_lane = true
			orig_s = car.origin_house.lane_s
		elif car.origin_house.is_island and car.lane == car.origin_house.alt_lane:
			on_lot_lane = true
			orig_s = car.origin_house.alt_s
	if on_lot_lane:
		var travel: float = car.s - orig_s
		var eff_pull: float = minf(6.4, maxf(1.5, car.lane.length - orig_s - 0.5))
		if travel >= 0.0 and travel < eff_pull:
			var u: float = clampf(travel / eff_pull, 0.0, 1.0)
			var start_pos: Vector2 = car.lane.point_at(orig_s)
			var start_h: Vector2 = car.lane.heading_at(orig_s)
			var join_s: float = minf(car.lane.length, orig_s + eff_pull)
			var join_pos: Vector2 = car.lane.point_at(join_s)
			var join_h: Vector2 = car.lane.heading_at(join_s)
			var off: float = world.tuning.house_offset() - (world.tuning.box_size * 0.14 if car.origin_house.home_lane == car.origin_house.lane else 0.0)
			var p0: Vector2 = Geometry.parking_stall_pos(car.origin_house, car.origin_stall, world.tuning)
			var side_sign: float = -1.0 if car.origin_house.is_island else 1.0
			var cp: Vector2 = start_pos + Geo.right_of(start_h) * (off * 0.18 * side_sign) + start_h * 0.8
			var p2: Vector2 = join_pos - join_h * (car.length * 0.5)
			pos = p0.lerp(cp, u).lerp(cp.lerp(p2, u), u)
			var tang: Vector2 = (cp - p0).lerp(p2 - cp, u)
			if tang.length_squared() > 0.0001:
				h = tang.normalized()
			rgt = Geo.right_of(h)
			extra_scale = lerpf(0.68, 1.0, clampf(u / 0.25, 0.0, 1.0))
			body_alpha = 1.0
	elif car.origin_house != null and car.place == Car.Place.LANE and car.lane == car.origin_house.lane:
		var travel: float = car.s - car.origin_house.lane_s
		if travel >= 0.0 and travel < PULL_OUT_DIST:
			var u: float = clampf(travel / PULL_OUT_DIST, 0.0, 1.0)
			var start_pos: Vector2 = car.lane.point_at(car.origin_house.lane_s)
			var start_h: Vector2 = car.lane.heading_at(car.origin_house.lane_s)
			var join_s: float = minf(car.lane.length, car.origin_house.lane_s + PULL_OUT_DIST)
			var join_pos: Vector2 = car.lane.point_at(join_s)
			var join_h: Vector2 = car.lane.heading_at(join_s)
			var off: float = world.tuning.house_offset() - (world.tuning.box_size * 0.14 if car.origin_house.home_lane == car.origin_house.lane else 0.0)
			var p0: Vector2 = start_pos + Geo.right_of(start_h) * (off * 0.85)
			var cp: Vector2 = start_pos + start_h * 1.4
			var p2: Vector2 = join_pos - join_h * (car.length * 0.5)
			pos = p0.lerp(cp, u).lerp(cp.lerp(p2, u), u)
			var tang: Vector2 = (cp - p0).lerp(p2 - cp, u)
			if tang.length_squared() > 0.0001:
				h = tang.normalized()
			rgt = Geo.right_of(h)
			if u < 0.18:
				var ft: float = clampf(u / 0.18, 0.0, 1.0)
				extra_scale = lerpf(0.84, 1.0, ft)
				body_alpha = lerpf(0.58, 1.0, ft)
	# Subtle pre-arrival lean into the turn just before reaching a building
	elif not car.delivery and car.dest_house != null and car.is_on_last_lane() and car.place == Car.Place.LANE:
		var dist: float = car.dest_house.home_s - car.s
		if dist >= 0.0 and dist < 2.4:
			var pre_t: float = 1.0 - dist / 2.4
			var lean_sign: float = 1.0 if car.dest_house.home_lane == car.dest_house.lane else -1.0
			h = h.rotated(lean_sign * 0.32 * pre_t * pre_t)
			rgt = Geo.right_of(h)

	# Loading bay pull-aside offset when a truck is dwelling on a loading_bay lane
	if car.delivery and car.dwell > 0.0 and car.lane != null and car.lane.loading_bay:
		pos += rgt * (world.tuning.box_size * 0.36)

	# Smooth damped squash & stretch telemetry from acceleration/braking
	var accel: float = (car.pace - car.prev_pace) * 60.0
	var target_sx: float = 1.0
	if car.braking:
		target_sx = 0.95
	elif accel > 1.8:
		target_sx = 1.04
	var cur_sx: float = float(_vis_squash.get(car.id, 1.0))
	cur_sx = lerpf(cur_sx, target_sx, 0.25)
	_vis_squash[car.id] = cur_sx
	var sy: float = 1.0 / sqrt(cur_sx)

	# Impatience ratio for expressive rumble/jitter/glow
	var bonus: float = car.lane.to_node.patience if (car.place == Car.Place.LANE and car.lane != null and car.lane.to_node != null) else 0.0
	var imp: float = clampf(car.wait_time / maxf(world.wait_limit(bonus), 0.1), 0.0, 1.0) if (car.stopped and not car.urgent and not car.delivery) else 0.0
	if imp > 0.55:
		var amp: float = lerpf(0.03, 0.11, clampf((imp - 0.55) / 0.45, 0.0, 1.0))
		pos += rgt * sin(clock * 18.0 + float(car.id) * 1.7) * amp
		if imp > 0.78:
			pos += Vector2(0, -absf(sin(clock * 6.0 + float(car.id))) * 0.18)

	# Sleek flat vector proportions strictly shorter than car_spacing
	var length: float = car.length * 0.94
	var w: float = car.length * (0.54 if car.delivery else 0.60)
	if car.urgent:
		length *= 1.06
		w *= 0.96

	var hl: float = length * 0.5
	var hw: float = w * 0.5
	var turn: int = car.turn_intent()
	var blink_on: bool = turn != 0 and fmod(clock, 0.58) < 0.30

	var ax: Vector2 = h * (cur_sx * extra_scale)
	var ay: Vector2 = rgt * (sy * extra_scale)

	# Ground shadow (world space, zero transform switch)
	_draw_bevel_xform(ci, hl, hw, 0.38, pos + Vector2(0.20, 0.30), ax, ay, Color(0, 0, 0, 0.16 * body_alpha))

	# Soft ambulance siren halo on asphalt
	if car.urgent:
		var flash: bool = fmod(clock, 0.32) < 0.16
		ci.draw_circle(pos, 3.8, Color(1.0, 0.25, 0.25, 0.26) if flash else Color(0.22, 0.52, 1.0, 0.26))

	# Subtle warm headlight cones when moving
	if not car.stopped:
		_tmp_quad[0] = pos + ax * hl + ay * (-hw + 0.28)
		_tmp_quad[1] = pos + ax * (hl + 1.9) + ay * (-hw - 0.42)
		_tmp_quad[2] = pos + ax * (hl + 1.9) + ay * (hw + 0.42)
		_tmp_quad[3] = pos + ax * hl + ay * (hw - 0.28)
		ci.draw_colored_polygon(_tmp_quad, Color(1.0, 0.96, 0.78, 0.14 * body_alpha))

	if car.urgent:
		_draw_ambulance_body(ci, hl, hw, w, clock, pos, ax, ay)
	elif car.delivery:
		_draw_truck_body(ci, hl, hw, w, pos, ax, ay)
	else:
		var cidx: int = car.color_idx if car.color_idx >= 0 else car.id
		var col: Color = CAR_COLORS[posmod(cidx, CAR_COLORS.size())]
		if car.type_id == "fast":
			col = Color("ff4d6d")
		elif car.type_id == "convoy":
			col = Color("f6c945")
		elif imp > 0.65:
			col = col.lerp(Color("e05a4f"), (imp - 0.65) * 1.2)
		col.a = body_alpha
		_draw_passenger_body(ci, hl, hw, w, col, car.type_id == "fast", car.convoy_id > 0, pos, ax, ay, body_alpha)

	# Headlights & brake lights
	var hl_col := Color(1.0, 0.96, 0.76, body_alpha)
	var brake_col := Color(1.0, 0.16, 0.16, body_alpha) if car.braking else Color(0.43, 0.07, 0.07, body_alpha)
	var glow_col := Color(1.0, 0.15, 0.15, 0.38 * body_alpha)
	for sd in [-1.0, 1.0]:
		var sdf: float = float(sd)
		_draw_rect_xform(ci, hl - 0.22, sdf * (hw - 0.34) - 0.16, 0.25, 0.32, pos, ax, ay, hl_col)
		_draw_rect_xform(ci, -hl - 0.03, sdf * (hw - 0.36) - 0.18, 0.26, 0.36, pos, ax, ay, brake_col)
		if car.braking:
			ci.draw_circle(pos + ax * (-hl - 0.18) + ay * (sdf * (hw - 0.36)), 0.44 * extra_scale, glow_col)

	# Flashing amber turn signals (blinkers)
	if blink_on:
		var side_y: float = hw - 0.12 if turn > 0 else -hw + 0.12
		var f_pt: Vector2 = pos + ax * (hl - 0.2) + ay * side_y
		var r_pt: Vector2 = pos + ax * (-hl + 0.2) + ay * side_y
		ci.draw_circle(f_pt, 0.42 * extra_scale, Color(1.0, 0.78, 0.1, 0.5 * body_alpha))
		ci.draw_circle(f_pt, 0.22 * extra_scale, Color(1.0, 0.82, 0.25, body_alpha))
		ci.draw_circle(r_pt, 0.34 * extra_scale, Color(1.0, 0.78, 0.1, 0.42 * body_alpha))
		ci.draw_circle(r_pt, 0.18 * extra_scale, Color(1.0, 0.82, 0.25, body_alpha))

	if car.urgent:
		var k: float = 1.0 - clampf(car.deadline / maxf(car.deadline_max, 0.1), 0.0, 1.0)
		_draw_mini_ring(ci, pos + Vector2(0, -2.7), 1.45, k, Color("3d8bff").lerp(Color("ff3030"), k), clock)
	elif car.crashed:
		ci.draw_circle(pos + Vector2(0, -2.4), 1.35, Color("ef3b3b"))


func _draw_passenger_body(ci: CanvasItem, hl: float, hw: float, w: float, col: Color, is_fast: bool, is_convoy: bool, origin: Vector2, ax: Vector2, ay: Vector2, alpha: float = 1.0) -> void:
	var roof := col.lightened(0.20)
	roof.a = alpha
	var glass := Color(0.16, 0.22, 0.30, 0.92 * alpha)
	_draw_bevel_xform(ci, hl, hw, 0.38, origin, ax, ay, col)
	_draw_rect_xform(ci, hl * 0.10, -hw + 0.24, hl * 0.42, w - 0.48, origin, ax, ay, glass)
	_draw_rect_xform(ci, -hl * 0.56, -hw + 0.28, hl * 0.26, w - 0.56, origin, ax, ay, glass)
	_draw_rect_xform(ci, -hl * 0.28, -hw + 0.20, hl * 0.38, w - 0.40, origin, ax, ay, roof)
	if is_fast:
		_draw_rect_xform(ci, -hl + 0.14, -0.15, hl * 1.85, 0.30, origin, ax, ay, Color(1, 1, 1, 0.85 * alpha))
		_draw_rect_xform(ci, -hl + 0.04, -hw + 0.08, 0.22, w - 0.16, origin, ax, ay, Color(INK.r, INK.g, INK.b, alpha))
	if is_convoy:
		var badge_pt: Vector2 = origin + ax * (hl * 0.62)
		var sc: float = ax.length()
		ci.draw_circle(badge_pt, 0.28 * sc, Color(0.12, 0.14, 0.19, alpha))
		ci.draw_circle(badge_pt, 0.16 * sc, Color(1.0, 0.85, 0.29, alpha))


func _draw_truck_body(ci: CanvasItem, hl: float, hw: float, w: float, origin: Vector2, ax: Vector2, ay: Vector2) -> void:
	var length: float = hl * 2.0
	_draw_rect_xform(ci, -hl, -hw, length * 0.68, w, origin, ax, ay, Color("edeae0"))
	_draw_rect_xform(ci, -hl + 0.22, -hw + 0.22, length * 0.46, w - 0.44, origin, ax, ay, Color("f8f6ef"))
	_draw_rect_xform(ci, length * 0.2, -hw + 0.08, length * 0.3, w - 0.16, origin, ax, ay, Color("d18137"))
	_draw_rect_xform(ci, length * 0.35, -hw + 0.20, length * 0.1, w - 0.40, origin, ax, ay, Color("9fd3ee"))


func _draw_ambulance_body(ci: CanvasItem, hl: float, hw: float, w: float, clock: float, origin: Vector2, ax: Vector2, ay: Vector2) -> void:
	var length: float = hl * 2.0
	var flash: bool = fmod(clock, 0.32) < 0.16
	_draw_bevel_xform(ci, hl, hw, 0.34, origin, ax, ay, Color("fbfbfd"))
	_draw_rect_xform(ci, -0.18, -w * 0.26, 0.36, w * 0.52, origin, ax, ay, Color("e53935"))
	_draw_rect_xform(ci, -w * 0.26, -0.18, w * 0.52, 0.36, origin, ax, ay, Color("e53935"))
	_draw_rect_xform(ci, length * 0.28, -hw + 0.18, length * 0.14, w - 0.36, origin, ax, ay, Color("5b8fa8"))
	_draw_rect_xform(ci, length * 0.15, -hw + 0.18, 0.28, hw - 0.20, origin, ax, ay, Color("ff3030") if flash else Color("661515"))
	_draw_rect_xform(ci, length * 0.15, 0.02, 0.28, hw - 0.20, origin, ax, ay, Color("2979ff") if not flash else Color("102a5c"))


func _draw_mini_ring(ci: CanvasItem, c: Vector2, r: float, k: float, col: Color, clock: float) -> void:
	var pulse := 1.0 + (0.14 * sin(clock * 14.0) if k > 0.7 else 0.0)
	ci.draw_circle(c, r * pulse + 0.28, INK)
	ci.draw_circle(c, r * pulse, Color.WHITE)
	ci.draw_arc(c, r * 0.6 * pulse, -PI / 2.0, -PI / 2.0 + TAU * maxf(k, 0.06), 20, col, r * 0.48)


func _bevel(hl: float, hw: float, c: float) -> PackedVector2Array:
	var key := (int(round(hl * 20.0)) * 10000) + (int(round(hw * 20.0)) * 10) + int(round(c * 10.0))
	if _bevel_cache.has(key):
		return _bevel_cache[key]
	var poly := PackedVector2Array([
		Vector2(-hl + c, -hw), Vector2(hl - c, -hw),
		Vector2(hl, -hw + c), Vector2(hl, hw - c),
		Vector2(hl - c, hw), Vector2(-hl + c, hw),
		Vector2(-hl, hw - c), Vector2(-hl, -hw + c),
	])
	if _bevel_cache.size() < 64:
		_bevel_cache[key] = poly
	return poly
