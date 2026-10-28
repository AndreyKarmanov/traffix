extends Node2D
## Draws sim state. Reads only; never changes the simulation.

const Geometry = preload("res://render/geometry.gd")
const Geo = preload("res://sim/geo.gd")
const TrafficLight = preload("res://sim/traffic_light.gd")

const EXPLOSION_TIME := 0.5
const MARGIN := 9.0
const HOUSE_SCALE := 1.3

const INK := Color("2b2f38") # outline for everything the player acts on
const GRASS := Color("e6eddc")
const ASPHALT := Color("fbfbf8")
const EDGE := Color("cfd3cf")
const ROAD_SHADOW := Color(0.2, 0.25, 0.2, 0.12)
const CAR_COLORS := [Color("f0525f"), Color("ffae1a"), Color("22b8a8"), Color("3d7bf0"), Color("9a5cf0"), Color("ff7a45"), Color("45c45a")]
const CENTER_LINE := Color("d3d6d0")
const WALLS := Color("d9e2cd")
const ROOFS := [Color("d9694f"), Color("4f8fd0"), Color("9a78d0"), Color("e0a23a"), Color("4fae8a")]
const POPUP_TIME := 0.9

var world:
	set(value):
		world = value
		_compute_bounds()

var _effects: Array = [] # {pos, age}
var _popups: Array = [] # {pos, text, col, age}
var _font: Font
var view_rect := Rect2(0, 0, 0, 0): # screen area the map must fit in; empty = whole viewport
	set(value):
		view_rect = value
var build_spots: Array = [] # world positions of free house spots, shown while building
var build_links: Array = [] # road candidates shown while building a road
var build_link_hover := -1
var build_preview := {} # {pos, ok, lane, s} where a new house would go
var highlight: Dictionary = {} # {kind: "intersection"|"road"|"house", ids: Array, hover: int}
var _clock := 0.0
var _bounds := Rect2()
var _ppu := 1.0
var _offset := Vector2.ZERO


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_font = ThemeDB.fallback_font


func _compute_bounds() -> void:
	if world == null:
		return
	var pts: Array = []
	for n in world.intersections:
		pts.append(n.pos)
	for r in world.roads:
		pts.append(r.p_b)
	var rect := Rect2(pts[0], Vector2.ZERO)
	for p in pts:
		rect = rect.expand(p)
	_bounds = rect.grow(MARGIN)


func _update_layout() -> Vector2:
	var size := get_viewport_rect().size
	var area := view_rect if view_rect.size.x > 0.0 else Rect2(Vector2.ZERO, size)
	_ppu = minf(area.size.x / _bounds.size.x, area.size.y / _bounds.size.y)
	_offset = area.get_center() - _bounds.get_center() * _ppu
	return size


## World position of a card target.
func target_pos(kind: String, id: int) -> Vector2:
	match kind:
		"intersection":
			return world.intersections[id].pos
		"house":
			return Geometry.house_center(world.houses[id], world.tuning)
		"road":
			var r = world.roads[id]
			return (r.p_a + r.p_b) / 2.0
	return Vector2.ZERO


## Nearest valid target of a kind to a screen point, or -1.
func pick_target(kind: String, ids: Array, screen_pos: Vector2) -> int:
	var wp := screen_to_world(screen_pos)
	var best := -1
	var best_d := 1e9
	for id in ids:
		var d: float
		if kind == "road":
			var r = world.roads[id]
			d = _dist_to_segment(wp, r.p_a, r.p_b) * 1.6
		else:
			d = wp.distance_to(target_pos(kind, id))
			if kind == "house":
				d *= 0.8
		if d < best_d:
			best_d = d
			best = id
	return best if best_d < 14.0 else -1


func _dist_to_segment(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 0.0001), 0.0, 1.0)
	return p.distance_to(a + ab * t)


func to_screen(p: Vector2) -> Vector2:
	return p * _ppu + _offset


func screen_to_world(p: Vector2) -> Vector2:
	_update_layout()
	return (p - _offset) / _ppu


func _process(delta: float) -> void:
	if world == null:
		return
	for e in world.drain_events():
		match e.type:
			"exploded":
				_effects.append({"pos": Geometry.car_pose(e.car, world.tuning).pos, "age": 0.0})
			"exited", "arrived":
				_popups.append({"pos": e.at, "text": "+1", "col": Color("ffffff"), "age": 0.0})
			"delivered":
				_popups.append({"pos": Geometry.house_center(world.houses[e.house_id], world.tuning), "text": "+3", "col": Color("5cc8ff"), "age": 0.0})
			"cleared":
				_popups.append({"pos": e.at, "text": "CLEAR!", "col": Color("6dea7e"), "age": 0.0})
			"crash", "roadworks":
				_popups.append({"pos": e.at, "text": "TAP!", "col": Color("ffb040"), "age": 0.0})
			"road_built":
				_compute_bounds()
			"ambulance":
				_popups.append({"pos": Vector2(_bounds.get_center()), "text": "AMBULANCE!", "col": Color("ff5a5a"), "age": 0.0})
			"close_call":
				_popups.append({"pos": e.at, "text": "CLOSE CALL!", "col": Color("ffd21e"), "age": 0.0})
			"worn_out":
				_popups.append({"pos": e.at, "text": "WORN OUT", "col": Color("ffb040"), "age": 0.0})
			"ambulance_saved":
				_popups.append({"pos": e.at, "text": "+5", "col": Color("ff8a8a"), "age": 0.0})
			"house_built":
				_popups.append({"pos": Geometry.house_center(world.houses[e.house_id], world.tuning), "text": "NEW HOME", "col": Color("ffffff"), "age": 0.0})
	_clock += delta
	for fx in _effects:
		fx.age += delta
	_effects = _effects.filter(func(fx): return fx.age < EXPLOSION_TIME)
	for pop in _popups:
		pop.age += delta
	_popups = _popups.filter(func(pop): return pop.age < POPUP_TIME)
	queue_redraw()


func _draw() -> void:
	if world == null:
		return
	var size := _update_layout()
	draw_rect(Rect2(Vector2.ZERO, size), GRASS)
	draw_set_transform(_offset, 0.0, Vector2(_ppu, _ppu))

	_draw_roads()
	for h in world.houses:
		_draw_house(h)
	_draw_upgrades()
	for n in world.intersections:
		_draw_controls(n)
	for car in world.all_cars():
		_draw_car(car)
	for n in world.intersections:
		_draw_signals(n)
	_draw_highlights()
	_draw_build()
	for fx in _effects:
		var k: float = fx.age / EXPLOSION_TIME
		draw_circle(fx.pos, 0.8 + 2.5 * k, Color(1.0, 0.55, 0.1, 1.0 - k))
		draw_circle(fx.pos, 0.4 + 1.2 * k, Color(1.0, 0.9, 0.4, 1.0 - k))

	for pop in _popups:
		_popup(pop)
	draw_set_transform_matrix(Transform2D.IDENTITY)


func _draw_roads() -> void:
	var box: float = world.tuning.box_size
	var half := box / 2.0
	for r in world.roads:
		draw_line(r.p_a + Vector2(0.0, 0.45), r.p_b + Vector2(0.0, 0.45), ROAD_SHADOW, box + 0.4)
	for n in world.intersections:
		draw_circle(n.pos + Vector2(0.0, 0.45), half * 1.2 + 0.2, ROAD_SHADOW)
	for r in world.roads:
		draw_line(r.p_a, r.p_b, ASPHALT, box)
	for n in world.intersections:
		draw_circle(n.pos, half * 1.2, ASPHALT)
	for r in world.roads:
		var side0: Vector2 = Geo.right_of(r.dir) * (half - 0.2)
		var e0: Vector2 = r.p_a + r.dir * half if r.a != null else r.p_a
		var e1: Vector2 = r.p_b - r.dir * half if r.b != null else r.p_b
		draw_line(e0 + side0, e1 + side0, EDGE, 0.25)
		draw_line(e0 - side0, e1 - side0, EDGE, 0.25)
	for r in world.roads:
		var d: Vector2 = r.dir
		var from: Vector2 = r.p_a + d * half if r.a != null else r.p_a
		var to: Vector2 = r.p_b - d * half if r.b != null else r.p_b
		var dist := 0.0
		var total := from.distance_to(to)
		var center_col := Color("7fd08f") if r.lane_ab.speed_mult > 1.0 else CENTER_LINE
		while dist < total:
			draw_line(from + d * dist, from + d * minf(dist + 1.4, total), center_col, 0.45)
			dist += 2.8
		if r.b == null: # the edge of the map
			var side := Geo.right_of(d) * half
			draw_line(r.p_b - side, r.p_b + side, Color("e08a2a"), 0.6)


func _draw_house(h) -> void:
	_draw_house_at(Geometry.house_center(h, world.tuning), h.lane.heading, ROOFS[h.id % ROOFS.size()], 1.0)
	if h.burst:
		var pulse := 0.5 + 0.5 * sin(_clock * 6.0)
		draw_arc(Geometry.house_center(h, world.tuning), 3.8, 0.0, TAU, 28, Color(1.0, 0.8, 0.2, 0.5 + 0.5 * pulse), 0.45)


## A flat, simple house: roof colour, pale rim, and a door facing the road.
func _draw_house_at(c: Vector2, t: Vector2, roof: Color, alpha: float) -> void:
	var frame := Transform2D(t * HOUSE_SCALE, Geo.right_of(t) * HOUSE_SCALE, c)
	var base := Transform2D(Vector2(_ppu, 0), Vector2(0, _ppu), _offset)
	draw_set_transform_matrix(base * frame)
	roof = roof.lerp(GRASS, 0.55)
	roof.a = alpha
	draw_rect(Rect2(-0.8, -3.2, 1.6, 1.4), Color(0.8, 0.78, 0.7, alpha))
	draw_rect(Rect2(-2.2, -2.2, 4.4, 4.4), Color(WALLS.r, WALLS.g, WALLS.b, alpha))
	draw_rect(Rect2(-1.7, -1.7, 3.4, 3.4), roof)
	draw_rect(Rect2(-0.45, -2.2, 0.9, 0.7), Color(0.35, 0.22, 0.12, alpha))
	draw_set_transform(_offset, 0.0, Vector2(_ppu, _ppu))


func _draw_car(car) -> void:
	var pose := Geometry.car_pose(car, world.tuning)
	var len: float = car.length * 1.6
	var sz: Vector2
	if car.urgent:
		sz = _draw_ambulance(car, pose, len * 1.1)
	elif car.delivery:
		sz = _draw_truck(car, pose, len)
	else:
		sz = _draw_body(car, pose, len)
	if car.crashed:
		_draw_crash(car, pose.pos)
		return
	if car.urgent:
		var k: float = 1.0 - clampf(car.deadline / car.deadline_max, 0.0, 1.0)
		_timer_ring(pose.pos + Vector2(0, -sz.y / 2.0 - 2.2), 1.7, k, Color("3d8bff").lerp(Color("ff3030"), k))


func _is_front(car) -> bool:
	return car.place == 0 and car.lane != null and not car.lane.cars.is_empty() and car.lane.cars[0] == car


## A countdown ring: fills up as `k` goes 0 to 1, pulsing once it is nearly full.
func _timer_ring(c: Vector2, r: float, k: float, col: Color) -> void:
	var pulse := 1.0 + (0.12 * sin(_clock * 14.0) if k > 0.7 else 0.0)
	draw_circle(c, r * pulse + 0.3, INK)
	draw_circle(c, r * pulse, Color.WHITE)
	draw_arc(c, r * 0.6 * pulse, -PI / 2.0, -PI / 2.0 + TAU * maxf(k, 0.06), 24, col, r * 0.55)


## A little top-down car: shadow, coloured body, windscreens, lights.
func _draw_body(car, pose: Dictionary, len: float) -> Vector2:
	var h: Vector2 = pose.heading
	var frame := Transform2D(h, Geo.right_of(h), pose.pos)
	var w := len * 0.58
	var col: Color = CAR_COLORS[car.id % CAR_COLORS.size()]
	var braking: bool = car.stopped or car.speed < 0.5
	var hl := len / 2.0
	var hw := w / 2.0
	var cut := 0.45
	draw_set_transform_matrix(Transform2D(Vector2(_ppu, 0), Vector2(0, _ppu), _offset + Vector2(0.0, 0.3 * _ppu)) * frame)
	draw_colored_polygon(_bevel(hl, hw, cut), Color(0, 0, 0, 0.18))
	draw_set_transform_matrix(Transform2D(Vector2(_ppu, 0), Vector2(0, _ppu), _offset) * frame)
	draw_colored_polygon(_bevel(hl, hw, cut), col.darkened(0.25))
	draw_colored_polygon(_bevel(hl - 0.15, hw - 0.15, cut), col)
	draw_rect(Rect2(hl * 0.05, -hw + 0.4, hl * 0.42, w - 0.8), Color(0.16, 0.2, 0.28))
	draw_rect(Rect2(-hl * 0.55, -hw + 0.45, hl * 0.28, w - 0.9), Color(0.16, 0.2, 0.28))
	draw_rect(Rect2(-hl * 0.25, -hw + 0.3, hl * 0.3, w - 0.6), col.lightened(0.18))
	for sd in [-1.0, 1.0]:
		draw_rect(Rect2(hl - 0.3, sd * (hw - 0.5) - 0.2, 0.3, 0.4), Color("fff3b0"))
		draw_rect(Rect2(-hl, sd * (hw - 0.5) - 0.25, 0.35, 0.5), Color("ff2020") if braking else Color("7a1010"))
		if braking:
			draw_circle(Vector2(-hl - 0.2, sd * (hw - 0.5)), 0.55, Color(1, 0.1, 0.1, 0.35))
	draw_set_transform(_offset, 0.0, Vector2(_ppu, _ppu))
	return Vector2(len, len) * 0.7


func _bevel(hl: float, hw: float, c: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(-hl + c, -hw), Vector2(hl - c, -hw), Vector2(hl, -hw + c), Vector2(hl, hw - c), Vector2(hl - c, hw), Vector2(-hl + c, hw), Vector2(-hl, hw - c), Vector2(-hl, -hw + c)])


## An ambulance: white van with a red cross and flashing lights.
func _draw_ambulance(car, pose: Dictionary, len: float) -> Vector2:
	var h: Vector2 = pose.heading
	var frame := Transform2D(h, Geo.right_of(h), pose.pos)
	var base := Transform2D(Vector2(_ppu, 0), Vector2(0, _ppu), _offset)
	var w := len * 0.5
	var flash: bool = fmod(_clock, 0.4) < 0.2
	draw_circle(pose.pos, 3.6, Color(1.0, 0.25, 0.25, 0.28) if flash else Color(0.25, 0.5, 1.0, 0.28))
	draw_set_transform_matrix(base * frame)
	draw_rect(Rect2(-len / 2.0 - 0.3, -w / 2.0 - 0.3, len + 0.6, w + 0.6), Color("ff4a4a") if flash else Color("4a8aff"))
	draw_rect(Rect2(-len / 2.0, -w / 2.0, len, w), Color("e53935"))
	draw_rect(Rect2(-0.2, -w * 0.34, 0.4, w * 0.68), Color.WHITE)
	draw_rect(Rect2(-w * 0.34 - 0.2, -0.2, w * 0.68 , 0.4), Color.WHITE)
	draw_rect(Rect2(len * 0.3, -w / 2.0 + 0.1, len * 0.15, w - 0.2), Color("9fd3ee"))
	draw_set_transform(_offset, 0.0, Vector2(_ppu, _ppu))
	return Vector2(len, len) * 0.7


## A delivery truck: a long brown van with a cargo box, drawn along its heading.
func _draw_truck(car, pose: Dictionary, len: float) -> Vector2:
	var h: Vector2 = pose.heading
	var frame := Transform2D(h, Geo.right_of(h), pose.pos)
	var base := Transform2D(Vector2(_ppu, 0), Vector2(0, _ppu), _offset)
	var w := len * 0.42
	draw_set_transform_matrix(base * frame)
	draw_rect(Rect2(-len / 2.0, -w / 2.0, len * 0.68, w), Color("e8e4d8"))
	draw_rect(Rect2(-len / 2.0, -w / 2.0, len * 0.68, w), Color("2a2a2a"), false, 0.18)
	draw_rect(Rect2(len * 0.2, -w / 2.0 + 0.1, len * 0.3, w - 0.2), Color("c4742a"))
	draw_rect(Rect2(len * 0.36, -w / 2.0 + 0.3, len * 0.1, w - 0.6), Color("9fd3ee"))
	draw_set_transform(_offset, 0.0, Vector2(_ppu, _ppu))
	return Vector2(len, len) * 0.7


## Stop sign octagons, roundabout islands and small badges for the other upgrades.
func _draw_controls(n) -> void:
	if n.construction > 0:
		_draw_roadworks(n)
		return
	match n.control:
		1: # stop sign
			var r: float = n.half * 0.55
			var pts := PackedVector2Array()
			for i in 8:
				pts.append(n.pos + Vector2.from_angle(PI / 8.0 + TAU * i / 8.0) * r)
			var outer := PackedVector2Array()
			for i in 8:
				outer.append(n.pos + Vector2.from_angle(PI / 8.0 + TAU * i / 8.0) * (r + 0.35))
			draw_colored_polygon(outer, INK)
			draw_colored_polygon(pts, Color("e23d3d"))
			pts.append(pts[0])
			draw_polyline(pts, Color.WHITE, 0.25)
			_draw_node_wait(n)
		2: # roundabout
			draw_arc(n.pos, n.ring_radius(), 0.0, TAU, 36, CENTER_LINE, 0.35)
			draw_circle(n.pos, n.ring_radius() * 0.55 + 0.3, INK)
			draw_circle(n.pos, n.ring_radius() * 0.55, Color("8cc77a"))
			_draw_node_wait(n)


## A ring on a stop sign or roundabout once the longest-waiting car there has waited a while.
func _draw_node_wait(n) -> void:
	var worst := 0.0
	for arm in n.arms:
		var lane = arm.in_lane
		if lane != null and not lane.cars.is_empty():
			worst = maxf(worst, lane.cars[0].wait_time)
	if worst > 0.6:
		_wait_ring(n.pos, n.half * 0.55 + 1.0 if n.control == 1 else n.ring_radius() * 0.55 + 1.0, worst)


## An ink-backed ring that fills yellow to red as `wait` nears the explode limit.
func _wait_ring(c: Vector2, r: float, wait: float) -> void:
	var k: float = clampf(wait / world.wait_limit(), 0.0, 1.0)
	var pulse := 1.0 + (0.1 * sin(_clock * 14.0) if k > 0.7 else 0.0)
	draw_arc(c, r * pulse, 0.0, TAU, 28, INK, 1.2)
	draw_arc(c, r * pulse, -PI / 2.0, -PI / 2.0 + TAU * maxf(k, 0.05), 28, Color("ffc21a").lerp(Color("ff2a2a"), k), 0.7)


func _draw_wear(n) -> void:
	if n.wear_max <= 0 or n.construction > 0:
		return
	var k: float = float(n.wear) / n.wear_max
	if k > 0.3:
		return
	var col := Color(1, 1, 1, 0.9)
	if k < 0.25:
		col = Color("ff5040") if fmod(_clock, 0.5) < 0.3 else Color("ffb040")
	draw_arc(n.pos, n.half * 1.45, -PI / 2.0, -PI / 2.0 + TAU * k, 32, Color(0, 0, 0, 0.5), 1.1)
	draw_arc(n.pos, n.half * 1.45, -PI / 2.0, -PI / 2.0 + TAU * k, 32, col, 0.6)


func _draw_upgrades() -> void:
	for n in world.intersections:
		_draw_wear(n)


func _draw_highlights() -> void:
	if highlight.is_empty():
		return
	var kind: String = highlight.kind
	var pulse := 0.5 + 0.5 * sin(_clock * 7.0)
	for id in highlight.ids:
		var hot: bool = id == highlight.get("hover", -1)
		var col := Color(1, 0.95, 0.3, 0.55 + 0.4 * pulse) if not hot else Color(0.4, 1, 0.5, 1.0)
		var w := 0.5 if not hot else 0.9
		match kind:
			"intersection":
				draw_arc(world.intersections[id].pos, world.intersections[id].half * 1.9, 0.0, TAU, 32, col, w)
			"house":
				draw_arc(target_pos(kind, id), 4.2, 0.0, TAU, 32, col, w)
			"road":
				var r = world.roads[id]
				draw_line(r.p_a, r.p_b, Color(col.r, col.g, col.b, 0.35 if not hot else 0.6), world.tuning.box_size + 1.2)


func _warning(c: Vector2, r: float, fill: Color) -> void:
	var pulse := 0.5 + 0.5 * sin(_clock * 8.0)
	var rr := r * (1.0 + 0.08 * pulse)
	var tri := func(k: float) -> PackedVector2Array:
		return PackedVector2Array([c + Vector2(0, -rr * k), c + Vector2(rr * 1.05 * k, rr * 0.8 * k), c + Vector2(-rr * 1.05 * k, rr * 0.8 * k)])
	draw_colored_polygon(tri.call(1.25), INK)
	draw_colored_polygon(tri.call(1.0), fill)
	draw_line(c + Vector2(0, -rr * 0.3), c + Vector2(0, rr * 0.2), INK, rr * 0.22)
	draw_circle(c + Vector2(0, rr * 0.5), rr * 0.12, INK)


func _pips(c: Vector2, n: int) -> void:
	for i in n:
		draw_circle(c + Vector2((i - (n - 1) / 2.0) * 1.2, 0), 0.65, INK)
		draw_circle(c + Vector2((i - (n - 1) / 2.0) * 1.2, 0), 0.4, Color.WHITE)


func _draw_crash(car, pos: Vector2) -> void:
	for k in 3:
		var drift: float = fmod(_clock * 1.2 + k * 0.33, 1.0)
		draw_circle(pos + Vector2(0.3 * k - 0.3, -1.0 - 3.0 * drift), 0.8 + drift, Color(0.2, 0.2, 0.2, 0.5 * (1.0 - drift)))
	var c := pos + Vector2(0, -3.6)
	var pulse := 0.5 + 0.5 * sin(_clock * 8.0)
	_warning(c + Vector2(0, -0.8), 2.4, Color("ef3b3b"))
	_pips(c + Vector2(0, 3.2), car.crash_hp)


func _draw_roadworks(n) -> void:
	var r: float = n.half * 1.4
	draw_circle(n.pos, r + 0.35, INK)
	draw_circle(n.pos, r, Color("ffa51e"))
	for k in 8:
		draw_arc(n.pos, r * 0.85, k * TAU / 8.0, k * TAU / 8.0 + TAU / 16.0, 8, Color.WHITE, r * 0.3)
	draw_arc(n.pos, r, 0.0, TAU, 28, INK, 0.35)
	_warning(n.pos + Vector2(0, -0.2), r * 0.62, Color("ffd21e"))
	_pips(n.pos + Vector2(0, r + 2.0), n.construction)


func _popup(pop: Dictionary) -> void:
	var k: float = pop.age / POPUP_TIME
	var pos: Vector2 = pop.pos + Vector2(0, -2.0 - 4.0 * k)
	var col: Color = pop.col
	col.a = 1.0 - k * k
	var size := int(2.6 * _ppu)
	var p: Vector2 = _offset + pos * _ppu
	draw_set_transform(p, 0.0, Vector2.ONE)
	draw_string_outline(_font, Vector2(-100, 0), pop.text, HORIZONTAL_ALIGNMENT_CENTER, 200, size, int(size * 0.22), Color(INK, col.a))
	draw_string(_font, Vector2(-100, 0), pop.text, HORIZONTAL_ALIGNMENT_CENTER, 200, size, col)
	draw_set_transform(_offset, 0.0, Vector2(_ppu, _ppu))


func _draw_build() -> void:
	for i in build_links.size():
		var c: Dictionary = build_links[i]
		var a: Vector2 = world.intersections[c.a].pos
		var hot: bool = i == build_link_hover
		var pulse := 0.5 + 0.5 * sin(_clock * 5.0)
		var col := Color(0.4, 1, 0.5, 0.9) if hot else Color(1, 0.95, 0.4, 0.35 + 0.3 * pulse)
		var end: Vector2 = world.intersections[c.b].pos if c.kind == "link" else a + Vector2.from_angle(deg_to_rad(c.angle)) * world.tuning.stub_length
		draw_line(a, end, Color(col.r, col.g, col.b, col.a * 0.6), world.tuning.box_size * (0.9 if hot else 0.6))
		draw_circle(c.mid, 2.6, Color(0, 0, 0, 0.6))
		draw_circle(c.mid, 2.2, col)
		draw_line(c.mid + Vector2(-1.1, 0), c.mid + Vector2(1.1, 0), Color(0.1, 0.1, 0.1), 0.5)
		draw_line(c.mid + Vector2(0, -1.1), c.mid + Vector2(0, 1.1), Color(0.1, 0.1, 0.1), 0.5)
	for p in build_spots:
		draw_circle(p, 1.0, Color(1, 1, 0.5, 0.35 + 0.25 * sin(_clock * 5.0)))
	if build_preview.is_empty():
		return
	if build_preview.ok:
		var lane = build_preview.lane
		var c: Vector2 = lane.point_at(build_preview.s) + Geo.right_of(lane.heading) * world.tuning.house_offset()
		_draw_house_at(c, lane.heading, Color("ffffff"), 0.8)
		draw_arc(c, 4.2, 0.0, TAU, 28, Color(0.4, 1, 0.5), 0.5)
	else:
		var c: Vector2 = build_preview.pos
		draw_arc(c, 2.5, 0.0, TAU, 20, Color(1, 0.3, 0.3), 0.5)
		draw_line(c + Vector2(-1.5, -1.5), c + Vector2(1.5, 1.5), Color(1, 0.3, 0.3), 0.5)
		draw_line(c + Vector2(-1.5, 1.5), c + Vector2(1.5, -1.5), Color(1, 0.3, 0.3), 0.5)


func _draw_signals(n) -> void:
	if n.control != 0 or n.construction > 0:
		return
	var light = n.light
	for arm in n.arms:
		var col := Color("e03a3a")
		if light.is_green(arm.index):
			col = Color("3fd34f")
		elif light.state == TrafficLight.State.CLEARING and light.phases[light.current].has(arm.index):
			col = Color("f0b020")
		var side: Vector2 = Geo.right_of(-arm.dir)
		var along: Vector2 = -arm.dir
		# a thick coloured bar across the lane at the stop line
		var a: Vector2 = arm.in_point + side * n.lane_width / 2.0
		var b: Vector2 = arm.in_point - side * n.lane_width / 2.0
		draw_line(a, b, INK, 1.3)
		draw_line(a, b, col, 0.8)
		# a big lamp beside the road
		var p: Vector2 = arm.in_point + side * (n.lane_width / 2.0 + 1.5) + along * 0.5
		draw_circle(p, 1.3, INK)
		draw_circle(p, 0.95, col)
		_draw_queue(arm, p, col)


## Around a red lamp: how long its front car has waited, and how many cars are queued.
func _draw_queue(arm, lamp: Vector2, col: Color) -> void:
	var lane = arm.in_lane
	if lane == null or lane.cars.is_empty() or lane.cars[0].wait_time <= 0.6:
		return
	_wait_ring(lamp, 2.1, lane.cars[0].wait_time)
	var queued := 0
	for c in lane.cars:
		if c.wait_time > 0.6:
			queued += 1
	if queued > 1:
		var size := int(1.7 * _ppu)
		draw_set_transform(_offset + lamp * _ppu, 0.0, Vector2.ONE)
		draw_string_outline(_font, Vector2(-50, size * 0.36), str(queued), HORIZONTAL_ALIGNMENT_CENTER, 100, size, int(size * 0.25), INK)
		draw_string(_font, Vector2(-50, size * 0.36), str(queued), HORIZONTAL_ALIGNMENT_CENTER, 100, size, Color.WHITE)
		draw_set_transform(_offset, 0.0, Vector2(_ppu, _ppu))
