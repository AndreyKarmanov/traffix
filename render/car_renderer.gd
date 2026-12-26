extends RefCounted
## Lively procedural vehicle renderer with 120Hz sub-step interpolation:
## Zero bumper overlap (chunky toy proportions < car_spacing), smooth damped
## squash/stretch, flashing amber blinkers, headlight cones, driveway pull-out
## ease, impatience jitter, ambulance halos, VIP badges, and loading-bay pull-aside.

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

var _vis_squash: Dictionary = {} # car.id -> smoothed sx


func draw_cars(ci: CanvasItem, world, clock: float, offset: Vector2, ppu: float) -> void:
	var alpha: float = world.interp_alpha()
	var seen := {}
	for car in world.all_cars():
		seen[car.id] = true
		_draw_one(ci, car, world, clock, offset, ppu, alpha)
	if _vis_squash.size() > seen.size() + 30:
		for k in _vis_squash.keys():
			if not seen.has(k):
				_vis_squash.erase(k)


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

	# Smooth driveway pull-out ease when departing from a house
	if car.origin_house != null and car.spawn_age < 0.45 and car.place == Car.Place.LANE:
		var t := clampf(car.spawn_age / 0.45, 0.0, 1.0)
		var ease_k := 1.0 - pow(1.0 - t, 3.0)
		pos += rgt * world.tuning.house_offset() * 0.55 * (1.0 - ease_k)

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

	var frame := Transform2D(h * cur_sx, rgt * sy, pos)
	var base := Transform2D(Vector2(ppu, 0), Vector2(0, ppu), offset)

	# Ground shadow
	var sh_off := Vector2(0.28, 0.42)
	ci.draw_set_transform_matrix(Transform2D(Vector2(ppu, 0), Vector2(0, ppu), offset + sh_off * ppu) * frame)
	ci.draw_colored_polygon(_bevel(hl, hw, 0.38), Color(0, 0, 0, 0.25))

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
		ci.draw_colored_polygon(cone, Color(1.0, 0.96, 0.78, 0.14))

	if car.urgent:
		_draw_ambulance_body(ci, hl, hw, w, clock)
	elif car.delivery:
		_draw_truck_body(ci, hl, hw, w)
	else:
		var col: Color = CAR_COLORS[car.id % CAR_COLORS.size()]
		if car.type_id == "fast":
			col = Color("ff4d6d")
		elif car.type_id == "convoy":
			col = Color("f6c945")
		elif imp > 0.65:
			col = col.lerp(Color("e05a4f"), (imp - 0.65) * 1.2)
		_draw_passenger_body(ci, hl, hw, w, col, car.type_id == "fast", car.convoy_id > 0)

	# Headlights
	for sd in [-1.0, 1.0]:
		ci.draw_rect(Rect2(hl - 0.22, sd * (hw - 0.34) - 0.16, 0.25, 0.32), Color("fff6c2"))

	# Brake lights + subtle red glow
	var brake_col := Color("ff2a2a") if car.braking else Color("6e1212")
	for sd in [-1.0, 1.0]:
		ci.draw_rect(Rect2(-hl - 0.03, sd * (hw - 0.36) - 0.18, 0.26, 0.36), brake_col)
		if car.braking:
			ci.draw_circle(Vector2(-hl - 0.18, sd * (hw - 0.36)), 0.44, Color(1.0, 0.15, 0.15, 0.38))

	# Flashing amber turn signals (blinkers)
	if blink_on:
		var side_y := hw - 0.12 if turn > 0 else -hw + 0.12
		ci.draw_circle(Vector2(hl - 0.2, side_y), 0.42, Color(1.0, 0.78, 0.1, 0.5))
		ci.draw_circle(Vector2(hl - 0.2, side_y), 0.22, Color("ffd23f"))
		ci.draw_circle(Vector2(-hl + 0.2, side_y), 0.34, Color(1.0, 0.78, 0.1, 0.42))
		ci.draw_circle(Vector2(-hl + 0.2, side_y), 0.18, Color("ffd23f"))

	ci.draw_set_transform(offset, 0.0, Vector2(ppu, ppu))

	if car.urgent:
		var k: float = 1.0 - clampf(car.deadline / maxf(car.deadline_max, 0.1), 0.0, 1.0)
		_draw_mini_ring(ci, pos + Vector2(0, -2.7), 1.45, k, Color("3d8bff").lerp(Color("ff3030"), k), clock)
	elif car.crashed:
		ci.draw_circle(pos + Vector2(0, -2.4), 1.35, Color("ef3b3b"))


func _draw_passenger_body(ci: CanvasItem, hl: float, hw: float, w: float, col: Color, is_fast: bool, is_convoy: bool) -> void:
	ci.draw_colored_polygon(_bevel(hl, hw, 0.4), col.darkened(0.28))
	ci.draw_colored_polygon(_bevel(hl - 0.12, hw - 0.12, 0.36), col)
	ci.draw_rect(Rect2(hl * 0.08, -hw + 0.28, hl * 0.44, w - 0.56), Color(0.16, 0.22, 0.3))
	ci.draw_rect(Rect2(-hl * 0.58, -hw + 0.34, hl * 0.28, w - 0.68), Color(0.16, 0.22, 0.3))
	ci.draw_rect(Rect2(-hl * 0.28, -hw + 0.24, hl * 0.38, w - 0.48), col.lightened(0.22))
	if is_fast:
		ci.draw_rect(Rect2(-hl + 0.16, -0.18, hl * 1.85, 0.36), Color(1, 1, 1, 0.85))
		ci.draw_rect(Rect2(-hl + 0.04, -hw + 0.1, 0.26, w - 0.2), INK)
	if is_convoy:
		ci.draw_circle(Vector2(hl * 0.62, 0.0), 0.32, Color("1f2430"))
		ci.draw_circle(Vector2(hl * 0.62, 0.0), 0.18, Color("ffd84a"))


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
	return PackedVector2Array([
		Vector2(-hl + c, -hw), Vector2(hl - c, -hw),
		Vector2(hl, -hw + c), Vector2(hl, hw - c),
		Vector2(hl - c, hw), Vector2(-hl + c, hw),
		Vector2(-hl, hw - c), Vector2(-hl, -hw + c),
	])
