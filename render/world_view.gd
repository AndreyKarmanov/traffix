extends Node2D
## Draws sim state. Reads only; never changes the simulation.

const Geometry = preload("res://render/geometry.gd")
const Geo = preload("res://sim/geo.gd")
const TrafficLight = preload("res://sim/traffic_light.gd")

const SHEET_SRC := preload("res://assets/Tilemap/tilemap.png")
const TILE_STRIDE := 17 # 16px tile + 1px gap
const SIDE_ROWS := [280, 348, 416] # green, gray, orange car sprites
const EXPLOSION_TIME := 0.5
const MARGIN := 9.0
const HOUSE_SCALE := 1.3

const GRASS := Color("86b86e")
const ASPHALT := Color("2c2f36")
const EDGE := Color(1, 1, 1, 0.35)
const CENTER_LINE := Color("f2c744")
const WALLS := Color("c2d3b0")
const ROOFS := [Color("d9694f"), Color("4f8fd0"), Color("9a78d0"), Color("e0a23a"), Color("4fae8a")]
const POPUP_TIME := 0.9

var world:
	set(value):
		world = value
		_compute_bounds()

var _sprites: Dictionary = {}
var _effects: Array = [] # {pos, age}
var _popups: Array = [] # {pos, text, col, age}
var _sheet: Texture2D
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
	_sheet = _bridge_tile_gaps(SHEET_SRC)


## Large sprites span several tiles; fill the 1px gaps between tiles so they draw seamlessly.
func _bridge_tile_gaps(tex: Texture2D) -> Texture2D:
	var img := tex.get_image()
	if img.is_compressed():
		img.decompress()
	var src := img.duplicate()
	for y in img.get_height():
		for x in img.get_width():
			var gx := x % TILE_STRIDE == TILE_STRIDE - 1
			var gy := y % TILE_STRIDE == TILE_STRIDE - 1
			if not (gx or gy):
				continue
			var a := Vector2i(x - 1, y) if gx else Vector2i(x, y - 1)
			var b := Vector2i(x + 1, y) if gx else Vector2i(x, y + 1)
			if a.x < 0 or a.y < 0 or b.x >= img.get_width() or b.y >= img.get_height():
				continue
			if src.get_pixelv(a).a > 0.5 and src.get_pixelv(b).a > 0.5:
				img.set_pixelv(Vector2i(x, y), src.get_pixelv(a))
	return ImageTexture.create_from_image(img)


func _atlas(r: Rect2) -> AtlasTexture:
	var t := AtlasTexture.new()
	t.atlas = _sheet
	t.region = r
	return t


## variant: 0..2 colour. kind: "side0" (faces left), "side1" (right), "back", "front".
func _car_texture(variant: int, kind: String) -> AtlasTexture:
	var key := "%d_%s" % [variant, kind]
	if not _sprites.has(key):
		var y: int = SIDE_ROWS[variant]
		match kind:
			"side0":
				_sprites[key] = _atlas(Rect2(534, y, 37, 24))
			"side1":
				_sprites[key] = _atlas(Rect2(583, y, 37, 24))
			"back":
				_sprites[key] = _atlas(Rect2(532, y + 28, 22, 29))
			_:
				_sprites[key] = _atlas(Rect2(566, y + 28, 22, 29))
	return _sprites[key]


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
				_popups.append({"pos": Geometry.house_center(world.houses[e.house_id], world.tuning), "text": "+3", "col": Color("7fdcff"), "age": 0.0})
			"cleared":
				_popups.append({"pos": e.at, "text": "CLEAR!", "col": Color("8cff9a"), "age": 0.0})
			"crash", "roadworks":
				_popups.append({"pos": e.at, "text": "TAP!", "col": Color("ffb040"), "age": 0.0})
			"road_built":
				_compute_bounds()
			"ambulance":
				_popups.append({"pos": Vector2(_bounds.get_center()), "text": "AMBULANCE!", "col": Color("ff5a5a"), "age": 0.0})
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
		while dist < total:
			draw_line(from + d * dist, from + d * minf(dist + 1.4, total), CENTER_LINE, 0.45)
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
	roof = roof.lerp(GRASS, 0.45)
	roof.a = alpha
	draw_rect(Rect2(-0.8, -3.2, 1.6, 1.4), Color(0.8, 0.78, 0.7, alpha))
	draw_rect(Rect2(-2.2, -2.2, 4.4, 4.4), Color(WALLS.r, WALLS.g, WALLS.b, alpha))
	draw_rect(Rect2(-1.7, -1.7, 3.4, 3.4), roof)
	draw_rect(Rect2(-0.45, -2.2, 0.9, 0.7), Color(0.35, 0.22, 0.12, alpha))
	draw_set_transform(_offset, 0.0, Vector2(_ppu, _ppu))


func _draw_car(car) -> void:
	var pose := Geometry.car_pose(car, world.tuning)
	var heading: Vector2 = pose.heading
	var len: float = car.length * 1.25
	var variant: int = car.id % SIDE_ROWS.size()
	var sz: Vector2
	var horiz := absf(heading.x) >= absf(heading.y)
	if car.urgent:
		sz = _draw_ambulance(car, pose, len * 1.15)
	elif car.delivery:
		sz = _draw_truck(car, pose, len)
	else:
		var tex: AtlasTexture
		if horiz:
			tex = _car_texture(variant, "side1" if heading.x > 0.0 else "side0")
			sz = Vector2(len, len * 24.0 / 37.0)
		else:
			tex = _car_texture(variant, "front" if heading.y > 0.0 else "back")
			sz = Vector2(len * 22.0 / 29.0, len)
		var tint := Color.WHITE
		if car.crashed:
			tint = Color(0.35, 0.35, 0.35)
		elif car.wait_time > 0.6:
			tint = Color.WHITE.lerp(Color(1.0, 0.25, 0.2), clampf(car.wait_time / world.tuning.red_light_limit, 0.0, 1.0))
		draw_texture_rect(tex, Rect2(pose.pos - sz / 2.0, sz), false, tint)
	if car.crashed:
		_draw_crash(car, pose.pos)
		return
	if car.wait_time > 0.6:
		var k: float = clampf(car.wait_time / (world.tuning.urgent_limit if car.urgent else world.tuning.red_light_limit), 0.0, 1.0)
		var col := Color.YELLOW.lerp(Color.RED, k)
		var c: Vector2 = pose.pos + Vector2(0, -sz.y / 2.0 - 1.3)
		draw_circle(c, 1.1, Color(0, 0, 0, 0.75))
		draw_arc(c, 0.75, -PI / 2.0, -PI / 2.0 + TAU * maxf(k, 0.05), 20, col, 0.45)
	if car.delivery and car.dest_house != null:
		var hc: Vector2 = Geometry.house_center(car.dest_house, world.tuning)
		var pulse := 0.5 + 0.5 * sin(_clock * 5.0)
		draw_arc(hc, 3.4 + 0.3 * pulse, 0.0, TAU, 28, Color(0.3, 0.8, 1.0, 0.9), 0.4)
	if car.dwell > 0.0:
		var frac: float = car.dwell / world.tuning.dwell_time
		draw_arc(pose.pos + Vector2(0, -2.2), 0.9, -PI / 2.0, -PI / 2.0 + TAU * frac, 16, Color(0.3, 0.8, 1.0), 0.4)


## An ambulance: white van with a red cross and flashing lights.
func _draw_ambulance(car, pose: Dictionary, len: float) -> Vector2:
	var h: Vector2 = pose.heading
	var frame := Transform2D(h, Geo.right_of(h), pose.pos)
	var base := Transform2D(Vector2(_ppu, 0), Vector2(0, _ppu), _offset)
	var w := len * 0.5
	var flash: bool = fmod(_clock, 0.4) < 0.2
	draw_set_transform_matrix(base * frame)
	draw_rect(Rect2(-len / 2.0 - 0.3, -w / 2.0 - 0.3, len + 0.6, w + 0.6), Color("ff4a4a") if flash else Color("4a8aff"))
	draw_rect(Rect2(-len / 2.0, -w / 2.0, len, w), Color.WHITE)
	draw_rect(Rect2(-0.1, -w * 0.32, 0.2, w * 0.64), Color("e02020"))
	draw_rect(Rect2(-w * 0.32 - 0.1, -0.1, w * 0.64, 0.2), Color("e02020"))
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
			draw_colored_polygon(pts, Color("d03030"))
			pts.append(pts[0])
			draw_polyline(pts, Color.WHITE, 0.3)
		2: # roundabout
			draw_arc(n.pos, n.ring_radius(), 0.0, TAU, 36, Color(1, 1, 1, 0.35), 0.35)
			draw_circle(n.pos, n.ring_radius() * 0.55, Color("5f9e4f"))
			draw_arc(n.pos, n.ring_radius() * 0.55, 0.0, TAU, 24, Color("e8e8e8"), 0.3)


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
		if n.auto_interval > 0.0 and n.control == 0:
			_draw_timer_symbol(n)
		var badges: Array = []
		if n.right_on_red:
			badges.append(["turn", Color("3aa86b")])
		if n.box_speed_mult > 1.0:
			badges.append(["bolt", Color("d98b2a")])
		if n.patience > 0.0:
			badges.append(["glass", Color("2aa5b5")])
		for i in badges.size():
			var pos: Vector2 = n.pos + Vector2.from_angle(PI / 4.0 + i * PI / 2.0) * n.half * 2.6
			draw_circle(pos, 1.9, Color(0, 0, 0, 0.55))
			draw_circle(pos, 1.6, badges[i][1])
			_symbol(badges[i][0], pos, 0.95, Color.WHITE)
	for r in world.roads:
		for lane in [r.lane_ab, r.lane_ba]:
			if lane.speed_mult > 1.0:
				_draw_fast_lane(lane)


## Chevrons painted along a fast lane, pointing the way cars drive.
func _draw_fast_lane(lane) -> void:
	var h: Vector2 = lane.heading
	var side := Geo.right_of(h)
	var s := 6.0
	while s < lane.length - 4.0:
		var c: Vector2 = lane.point_at(s)
		for k in 2:
			var tip: Vector2 = c + h * (0.9 + k * 1.1)
			draw_polyline(PackedVector2Array([tip - h * 0.9 + side * 0.9, tip, tip - h * 0.9 - side * 0.9]), Color(1.0, 0.85, 0.2, 0.9), 0.35)
		s += 7.0


## A clock in the middle of the junction whose hand sweeps toward the next flip.
func _draw_timer_symbol(n) -> void:
	var k: float = clampf(n.auto_timer / n.auto_interval, 0.0, 1.0)
	var r: float = n.half * 0.5
	draw_circle(n.pos, r + 0.25, Color(0, 0, 0, 0.6))
	draw_circle(n.pos, r, Color("8a5bc9"))
	draw_arc(n.pos, r * 0.72, -PI / 2.0, -PI / 2.0 + TAU * k, 20, Color.WHITE, 0.3)
	draw_line(n.pos, n.pos + Vector2.from_angle(-PI / 2.0 + TAU * k) * r * 0.7, Color.WHITE, 0.3)


func _symbol(kind: String, c: Vector2, r: float, col: Color) -> void:
	match kind:
		"bolt":
			draw_colored_polygon(PackedVector2Array([c + Vector2(0.2, -r), c + Vector2(-0.6 * r, 0.15 * r), c + Vector2(0, 0.15 * r), c + Vector2(-0.2, r), c + Vector2(0.6 * r, -0.2 * r), c + Vector2(0, -0.2 * r)]), col)
		"glass":
			draw_colored_polygon(PackedVector2Array([c + Vector2(-0.7 * r, -r), c + Vector2(0.7 * r, -r), c]), col)
			draw_colored_polygon(PackedVector2Array([c + Vector2(-0.7 * r, r), c + Vector2(0.7 * r, r), c]), col)
		"turn":
			draw_polyline(PackedVector2Array([c + Vector2(-0.5 * r, r), c + Vector2(-0.5 * r, -0.2 * r), c + Vector2(0.3 * r, -0.2 * r)]), col, 0.35)
			draw_colored_polygon(PackedVector2Array([c + Vector2(0.2 * r, -0.8 * r), c + Vector2(r, -0.2 * r), c + Vector2(0.2 * r, 0.4 * r)]), col)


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


func _warning(c: Vector2, r: float) -> void:
	var pulse := 0.5 + 0.5 * sin(_clock * 8.0)
	draw_circle(c, r * (1.15 + 0.12 * pulse), Color(0, 0, 0, 0.55))
	draw_colored_polygon(PackedVector2Array([c + Vector2(0, -r), c + Vector2(r * 1.05, r * 0.8), c + Vector2(-r * 1.05, r * 0.8)]), Color("ffb020") if pulse > 0.5 else Color("ff7a20"))
	draw_line(c + Vector2(0, -r * 0.35), c + Vector2(0, r * 0.2), Color(0.1, 0.1, 0.1), r * 0.22)
	draw_circle(c + Vector2(0, r * 0.52), r * 0.12, Color(0.1, 0.1, 0.1))


func _pips(c: Vector2, n: int) -> void:
	for i in n:
		draw_circle(c + Vector2((i - (n - 1) / 2.0) * 1.1, 0), 0.4, Color.WHITE)
		draw_arc(c + Vector2((i - (n - 1) / 2.0) * 1.1, 0), 0.45, 0.0, TAU, 8, Color(0, 0, 0, 0.7), 0.15)


func _draw_crash(car, pos: Vector2) -> void:
	for k in 3:
		var drift: float = fmod(_clock * 1.2 + k * 0.33, 1.0)
		draw_circle(pos + Vector2(0.3 * k - 0.3, -1.0 - 3.0 * drift), 0.8 + drift, Color(0.2, 0.2, 0.2, 0.5 * (1.0 - drift)))
	var c := pos + Vector2(0, -3.6)
	var pulse := 0.5 + 0.5 * sin(_clock * 8.0)
	draw_arc(pos, 3.2 + pulse, 0.0, TAU, 28, Color(1, 0.3, 0.2, 0.9), 0.6)
	_warning(c + Vector2(0, -0.8), 2.4)
	_pips(c + Vector2(0, 3.2), car.crash_hp)


func _draw_roadworks(n) -> void:
	var r: float = n.half * 1.6
	var pulse := 0.5 + 0.5 * sin(_clock * 8.0)
	draw_arc(n.pos, r + 0.8 + pulse, 0.0, TAU, 32, Color(1, 0.3, 0.2, 0.9), 0.6)
	draw_circle(n.pos, r, Color("ff9a1e"))
	for k in range(-3, 4):
		var o: float = k * r * 0.5
		draw_line(n.pos + Vector2(o - r * 0.5, r), n.pos + Vector2(o + r * 0.5, -r), Color(1, 1, 1, 0.9), 0.55)
	draw_arc(n.pos, r, 0.0, TAU, 28, Color(0.1, 0.1, 0.1), 0.4)
	draw_circle(n.pos, r * 0.62, Color(0.1, 0.1, 0.1, 0.8))
	_warning(n.pos + Vector2(0, -0.2), r * 0.5)
	_pips(n.pos + Vector2(0, r + 2.0), n.construction)


func _popup(pop: Dictionary) -> void:
	var k: float = pop.age / POPUP_TIME
	var pos: Vector2 = pop.pos + Vector2(0, -2.0 - 4.0 * k)
	var col: Color = pop.col
	col.a = 1.0 - k * k
	var size := int(2.6 * _ppu)
	var p: Vector2 = _offset + pos * _ppu
	draw_set_transform(p, 0.0, Vector2.ONE)
	draw_string(_font, Vector2(-100, 0) + Vector2(1.5, 1.5), pop.text, HORIZONTAL_ALIGNMENT_CENTER, 200, size, Color(0, 0, 0, col.a * 0.6))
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
		draw_line(a, b, Color(0, 0, 0, 0.55), 1.3)
		draw_line(a, b, col, 0.9)
		# a big lamp beside the road
		var p: Vector2 = arm.in_point + side * (n.lane_width / 2.0 + 1.5) + along * 0.5
		draw_circle(p, 1.25, Color(0.08, 0.08, 0.08))
		draw_circle(p, 0.95, col)
		if col == Color("3fd34f"):
			draw_arc(p, 1.25, 0.0, TAU, 20, Color(0.7, 1, 0.7, 0.7), 0.2)
