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
var _bevel_cache: Dictionary = {} # quantized (hl, hw) -> PackedVector2Array


func clear() -> void:
	_vis_squash.clear()
	_parking_cars.clear()


func update(dt: float) -> void:
	if _parking_cars.is_empty():
		return
	var kept: Array = []
	for p in _parking_cars:
		p.age += dt
		if p.age < PARK_DURATION:
			kept.append(p)
	_parking_cars = kept


func spawn_parking_car(e: Dictionary) -> void:
	var heading: Vector2 = e.get("heading", Vector2.RIGHT)
	if heading.length_squared() < 0.0001:
		heading = Vector2.RIGHT
	else:
		heading = heading.normalized()
	var length: float = float(e.get("length", 3.4))
	var at: Vector2 = e.get("at", Vector2.ZERO)
	var stall: int = int(e.get("stall", -1))
	var house_pos: Vector2 = e.get("stall_pos", e.get("house_pos", at))
	var p0: Vector2 = at - heading * (length * 0.5)
	_parking_cars.append({
		"id": int(e.get("car_id", 0)),
		"color_idx": int(e.get("color_idx", e.get("car_id", 0))),
		"house_id": int(e.get("house_id", -1)),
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


func is_stall_entering(house_id: int, stall: int) -> bool:
	for p in _parking_cars:
		if int(p.get("house_id", -1)) == house_id and int(p.get("stall", -1)) == stall:
			return true
	return false


static func is_car_elevated(car) -> bool:
	return car.place == Car.Place.LANE and car.lane != null and car.lane.is_elevated_at(car.s - car.length * 0.5)


func draw_cars(ci: CanvasItem, world, clock: float, offset: Vector2, ppu: float) -> void:
	draw_ground_cars(ci, world, clock, offset, ppu)
	draw_bridge_cars(ci, world, clock, offset, ppu)


func draw_ground_cars(ci: CanvasItem, world, clock: float, offset: Vector2, ppu: float) -> void:
	var alpha: float = world.interp_alpha()
	var seen_count := 0
	for lane in world.lanes:
		for car in lane.cars:
			seen_count += 1
			if not is_car_elevated(car):
				_draw_one(ci, car, world, clock, offset, ppu, alpha)
	for n in world.intersections:
		for car in n.box_cars:
			seen_count += 1
			_draw_one(ci, car, world, clock, offset, ppu, alpha)
	for p in _parking_cars:
		_draw_parking_one(ci, p, clock, offset, ppu)
	if _vis_squash.size() > seen_count + 40:
		_vis_squash.clear()


func draw_bridge_cars(ci: CanvasItem, world, clock: float, offset: Vector2, ppu: float) -> void:
	var alpha: float = world.interp_alpha()
	for lane in world.lanes:
		if not lane.has_bridge():
			continue
		for car in lane.cars:
			if is_car_elevated(car):
				_draw_one(ci, car, world, clock, offset, ppu, alpha)


func _draw_parking_one(ci: CanvasItem, p: Dictionary, clock: float, offset: Vector2, ppu: float) -> void:
	var t := clampf(float(p.age) / PARK_DURATION, 0.0, 1.0)
	var e := t * t * (3.0 - 2.0 * t)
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
	var len: float = float(p.length) * 0.96
	var w: float = float(p.length) * 0.64
	var hl := len / 2.0
	var hw := w / 2.0

	var frame := Transform2D(h * scale_k, rgt * scale_k, pos)
	var base := Transform2D(Vector2(ppu, 0), Vector2(0, ppu), offset)

	# Ground shadow
	var sh_off := Vector2(0.28, 0.42)
	ci.draw_set_transform_matrix(Transform2D(Vector2(ppu, 0), Vector2(0, ppu), offset + sh_off * ppu) * frame)
	ci.draw_colored_polygon(_bevel(hl, hw, 0.38), Color(0, 0, 0, 0.24 * fade))

	ci.draw_set_transform_matrix(base * frame)

	var cidx := int(p.get("color_idx", p.id))
	var col: Color = CAR_COLORS[posmod(cidx, CAR_COLORS.size())]
	if p.type_id == "fast":
		col = Color("ff4d6d")
	elif p.type_id == "convoy":
		col = Color("f6c945")
	col.a = fade
	_draw_passenger_body(ci, hl, hw, w, col, p.type_id == "fast", int(p.convoy_id) > 0, fade)

	# Headlights
	for sd in [-1.0, 1.0]:
		ci.draw_rect(Rect2(hl - 0.22, sd * (hw - 0.34) - 0.16, 0.25, 0.32), Color(1.0, 0.96, 0.76, fade))
	# Brake lights glow softly while turning in
	for sd in [-1.0, 1.0]:
		ci.draw_rect(Rect2(-hl - 0.03, sd * (hw - 0.36) - 0.18, 0.26, 0.36), Color(1.0, 0.16, 0.16, fade))
	# Flashing left blinker through the driveway turn
	if fmod(clock, 0.44) < 0.24:
		var side_y := -hw + 0.12
		ci.draw_circle(Vector2(hl - 0.2, side_y), 0.42, Color(1.0, 0.78, 0.1, 0.5 * fade))
		ci.draw_circle(Vector2(hl - 0.2, side_y), 0.22, Color(1.0, 0.82, 0.25, fade))
		ci.draw_circle(Vector2(-hl + 0.2, side_y), 0.34, Color(1.0, 0.78, 0.1, 0.42 * fade))
		ci.draw_circle(Vector2(-hl + 0.2, side_y), 0.18, Color(1.0, 0.82, 0.25, fade))

	ci.draw_set_transform(offset, 0.0, Vector2(ppu, ppu))


func _draw_one(ci: CanvasItem, car, world, clock: float, offset: Vector2, ppu: float, alpha: float) -> void:
	var pos: Vector2
	var h: Vector2
	if car.has_pose:
		pos = car.prev_pos.lerp(car.cur_pos, alpha)
		h = Vector2.from_angle(lerp_angle(car.prev_heading.angle(), car.cur_heading.angle(), alpha))
	else:
		var pose := Geometry.car_pose(car, world.tuning)
		pos = pose.pos
		h = pose.heading
	var rgt: Vector2 = Geo.right_of(h)
	var extra_scale := 1.0
	var body_alpha := 1.0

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
			var start_pose: Dictionary = car.lane.pose_at(orig_s)
			var join_pose: Dictionary = car.lane.pose_at(minf(car.lane.length, orig_s + eff_pull))
			var off: float = world.tuning.house_offset() - (world.tuning.box_size * 0.14 if car.origin_house.home_lane == car.origin_house.lane else 0.0)
			var p0: Vector2 = Geometry.parking_stall_pos(car.origin_house, car.origin_stall, world.tuning)
			var side_sign: float = -1.0 if car.origin_house.is_island else 1.0
			var cp: Vector2 = start_pose.pos + Geo.right_of(start_pose.heading) * (off * 0.18 * side_sign) + start_pose.heading * 0.8
			var p2: Vector2 = join_pose.pos - join_pose.heading * (car.length * 0.5)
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
			var u := clampf(travel / PULL_OUT_DIST, 0.0, 1.0)
			var start_pose: Dictionary = car.lane.pose_at(car.origin_house.lane_s)
			var join_pose: Dictionary = car.lane.pose_at(minf(car.lane.length, car.origin_house.lane_s + PULL_OUT_DIST))
			var off: float = world.tuning.house_offset() - (world.tuning.box_size * 0.14 if car.origin_house.home_lane == car.origin_house.lane else 0.0)
			var p0: Vector2 = start_pose.pos + Geo.right_of(start_pose.heading) * (off * 0.85)
			var cp: Vector2 = start_pose.pos + start_pose.heading * 1.4
			var p2: Vector2 = join_pose.pos - join_pose.heading * (car.length * 0.5)
			pos = p0.lerp(cp, u).lerp(cp.lerp(p2, u), u)
			var tang := (cp - p0).lerp(p2 - cp, u)
			if tang.length_squared() > 0.0001:
				h = tang.normalized()
			rgt = Geo.right_of(h)
			if u < 0.18:
				var ft := clampf(u / 0.18, 0.0, 1.0)
				extra_scale = lerpf(0.84, 1.0, ft)
				body_alpha = lerpf(0.58, 1.0, ft)
	# Subtle pre-arrival lean into the turn just before reaching a building
	elif not car.delivery and car.dest_house != null and car.is_on_last_lane() and car.place == Car.Place.LANE:
		var dist: float = car.dest_house.home_s - car.s
		if dist >= 0.0 and dist < 2.4:
			var pre_t := 1.0 - dist / 2.4
			var lean_sign := 1.0 if car.dest_house.home_lane == car.dest_house.lane else -1.0
			h = h.rotated(lean_sign * 0.32 * pre_t * pre_t)
			rgt = Geo.right_of(h)

	# Loading bay pull-aside offset when a truck is dwelling on a loading_bay lane
	if car.delivery and car.dwell > 0.0 and car.lane != null and car.lane.loading_bay:
		pos += rgt * (world.tuning.box_size * 0.36)

	# Smooth damped squash & stretch telemetry from acceleration/braking
	var accel: float = (car.pace - car.prev_pace) * 60.0
	var target_sx := 1.0
	if car.braking:
		target_sx = 0.95
	elif accel > 1.8:
		target_sx = 1.04
	var cur_sx := float(_vis_squash.get(car.id, 1.0))
	cur_sx = lerpf(cur_sx, target_sx, 0.25)
	_vis_squash[car.id] = cur_sx
	var sy := 1.0 / sqrt(cur_sx)

	# Impatience ratio for expressive rumble/jitter/glow
	var bonus: float = car.lane.to_node.patience if (car.place == Car.Place.LANE and car.lane != null and car.lane.to_node != null) else 0.0
	var imp := clampf(car.wait_time / maxf(world.wait_limit(bonus), 0.1), 0.0, 1.0) if (car.stopped and not car.urgent and not car.delivery) else 0.0
	if imp > 0.55:
		var amp := lerpf(0.03, 0.11, clampf((imp - 0.55) / 0.45, 0.0, 1.0))
		pos += rgt * sin(clock * 18.0 + car.id * 1.7) * amp
		if imp > 0.78:
			pos += Vector2(0, -absf(sin(clock * 6.0 + car.id)) * 0.18)

	# Chunky toy proportions strictly shorter than car_spacing so queued bumpers never overlap
	var len: float = car.length * 0.96
	var w: float = car.length * (0.56 if car.delivery else 0.64)
	if car.urgent:
		len *= 1.06
		w *= 0.96

	var hl := len / 2.0
	var hw := w / 2.0
	var turn: int = car.turn_intent()
	var blink_on: bool = turn != 0 and fmod(clock, 0.58) < 0.30

	var frame := Transform2D(h * (cur_sx * extra_scale), rgt * (sy * extra_scale), pos)
	var base := Transform2D(Vector2(ppu, 0), Vector2(0, ppu), offset)

	# Ground shadow
	var sh_off := Vector2(0.28, 0.42)
	ci.draw_set_transform_matrix(Transform2D(Vector2(ppu, 0), Vector2(0, ppu), offset + sh_off * ppu) * frame)
	ci.draw_colored_polygon(_bevel(hl, hw, 0.38), Color(0, 0, 0, 0.25 * body_alpha))

	# Soft ambulance siren halo on asphalt
	if car.urgent:
		var flash: bool = fmod(clock, 0.32) < 0.16
		ci.draw_set_transform(offset, 0.0, Vector2(ppu, ppu))
		ci.draw_circle(pos, 3.8, Color(1.0, 0.25, 0.25, 0.26) if flash else Color(0.22, 0.52, 1.0, 0.26))

	ci.draw_set_transform_matrix(base * frame)

	# Subtle warm headlight cones when moving
	if not car.stopped:
		var cone := PackedVector2Array([
			Vector2(hl, -hw + 0.28), Vector2(hl + 1.9, -hw - 0.42),
			Vector2(hl + 1.9, hw + 0.42), Vector2(hl, hw - 0.28),
		])
		ci.draw_colored_polygon(cone, Color(1.0, 0.96, 0.78, 0.14 * body_alpha))

	if car.urgent:
		_draw_ambulance_body(ci, hl, hw, w, clock)
	elif car.delivery:
		_draw_truck_body(ci, hl, hw, w)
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
		_draw_passenger_body(ci, hl, hw, w, col, car.type_id == "fast", car.convoy_id > 0, body_alpha)

	# Headlights
	for sd in [-1.0, 1.0]:
		ci.draw_rect(Rect2(hl - 0.22, sd * (hw - 0.34) - 0.16, 0.25, 0.32), Color(1.0, 0.96, 0.76, body_alpha))

	# Brake lights + subtle red glow
	var brake_col := Color(1.0, 0.16, 0.16, body_alpha) if car.braking else Color(0.43, 0.07, 0.07, body_alpha)
	for sd in [-1.0, 1.0]:
		ci.draw_rect(Rect2(-hl - 0.03, sd * (hw - 0.36) - 0.18, 0.26, 0.36), brake_col)
		if car.braking:
			ci.draw_circle(Vector2(-hl - 0.18, sd * (hw - 0.36)), 0.44, Color(1.0, 0.15, 0.15, 0.38 * body_alpha))

	# Flashing amber turn signals (blinkers)
	if blink_on:
		var side_y := hw - 0.12 if turn > 0 else -hw + 0.12
		ci.draw_circle(Vector2(hl - 0.2, side_y), 0.42, Color(1.0, 0.78, 0.1, 0.5 * body_alpha))
		ci.draw_circle(Vector2(hl - 0.2, side_y), 0.22, Color(1.0, 0.82, 0.25, body_alpha))
		ci.draw_circle(Vector2(-hl + 0.2, side_y), 0.34, Color(1.0, 0.78, 0.1, 0.42 * body_alpha))
		ci.draw_circle(Vector2(-hl + 0.2, side_y), 0.18, Color(1.0, 0.82, 0.25, body_alpha))

	ci.draw_set_transform(offset, 0.0, Vector2(ppu, ppu))

	if car.urgent:
		var k: float = 1.0 - clampf(car.deadline / maxf(car.deadline_max, 0.1), 0.0, 1.0)
		_draw_mini_ring(ci, pos + Vector2(0, -2.7), 1.45, k, Color("3d8bff").lerp(Color("ff3030"), k), clock)
	elif car.crashed:
		ci.draw_circle(pos + Vector2(0, -2.4), 1.35, Color("ef3b3b"))


func _draw_passenger_body(ci: CanvasItem, hl: float, hw: float, w: float, col: Color, is_fast: bool, is_convoy: bool, alpha: float = 1.0) -> void:
	var dark := col.darkened(0.28)
	dark.a = alpha
	var roof := col.lightened(0.22)
	roof.a = alpha
	ci.draw_colored_polygon(_bevel(hl, hw, 0.4), dark)
	ci.draw_colored_polygon(_bevel(hl - 0.12, hw - 0.12, 0.36), col)
	ci.draw_rect(Rect2(hl * 0.08, -hw + 0.28, hl * 0.44, w - 0.56), Color(0.16, 0.22, 0.3, alpha))
	ci.draw_rect(Rect2(-hl * 0.58, -hw + 0.34, hl * 0.28, w - 0.68), Color(0.16, 0.22, 0.3, alpha))
	ci.draw_rect(Rect2(-hl * 0.28, -hw + 0.24, hl * 0.38, w - 0.48), roof)
	if is_fast:
		ci.draw_rect(Rect2(-hl + 0.16, -0.18, hl * 1.85, 0.36), Color(1, 1, 1, 0.85 * alpha))
		ci.draw_rect(Rect2(-hl + 0.04, -hw + 0.1, 0.26, w - 0.2), Color(INK.r, INK.g, INK.b, alpha))
	if is_convoy:
		ci.draw_circle(Vector2(hl * 0.62, 0.0), 0.32, Color(0.12, 0.14, 0.19, alpha))
		ci.draw_circle(Vector2(hl * 0.62, 0.0), 0.18, Color(1.0, 0.85, 0.29, alpha))


func _draw_truck_body(ci: CanvasItem, hl: float, hw: float, w: float) -> void:
	var len := hl * 2.0
	ci.draw_rect(Rect2(-hl, -hw, len * 0.68, w), Color("ece8dc"))
	ci.draw_rect(Rect2(-hl, -hw, len * 0.68, w), Color("a8a292"), false, 0.16)
	ci.draw_rect(Rect2(-hl + 0.28, -hw + 0.28, len * 0.46, w - 0.56), Color("f7f4ec"))
	ci.draw_rect(Rect2(len * 0.2, -hw + 0.1, len * 0.3, w - 0.2), Color("c97b32"))
	ci.draw_rect(Rect2(len * 0.35, -hw + 0.24, len * 0.1, w - 0.48), Color("9fd3ee"))


func _draw_ambulance_body(ci: CanvasItem, hl: float, hw: float, w: float, clock: float) -> void:
	var len := hl * 2.0
	var flash: bool = fmod(clock, 0.32) < 0.16
	ci.draw_colored_polygon(_bevel(hl, hw, 0.36), Color("d5dce4"))
	ci.draw_colored_polygon(_bevel(hl - 0.1, hw - 0.1, 0.32), Color("fbfbfd"))
	ci.draw_rect(Rect2(-0.2, -w * 0.28, 0.4, w * 0.56), Color("e53935"))
	ci.draw_rect(Rect2(-w * 0.28, -0.2, w * 0.56, 0.4), Color("e53935"))
	ci.draw_rect(Rect2(len * 0.28, -hw + 0.2, len * 0.14, w - 0.4), Color("5b8fa8"))
	ci.draw_rect(Rect2(len * 0.15, -hw + 0.2, 0.32, hw - 0.24), Color("ff3030") if flash else Color("661515"))
	ci.draw_rect(Rect2(len * 0.15, 0.04, 0.32, hw - 0.24), Color("2979ff") if not flash else Color("102a5c"))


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
