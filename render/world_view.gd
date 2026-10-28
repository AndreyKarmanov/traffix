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

const GRASS := Color("5f9e4f")
const ASPHALT := Color("3a3d42")
const LINE := Color("e8e8e8")
const CENTER_LINE := Color("e0b030")
const WALLS := Color("f1e6cf")
const ROOFS := [Color("b5523b"), Color("4f7fb0"), Color("8a6bb0"), Color("c9923a"), Color("4e9a7a")]

var world:
	set(value):
		world = value
		_compute_bounds()

var _sprites: Dictionary = {}
var _effects: Array = [] # {pos, age}
var _sheet: Texture2D
var _font: Font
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
	_ppu = minf(size.x / _bounds.size.x, size.y / _bounds.size.y)
	_offset = size / 2.0 - _bounds.get_center() * _ppu
	return size


func to_screen(p: Vector2) -> Vector2:
	return p * _ppu + _offset


func screen_to_world(p: Vector2) -> Vector2:
	_update_layout()
	return (p - _offset) / _ppu


func _process(delta: float) -> void:
	if world == null:
		return
	for e in world.drain_events():
		if e.type == "exploded":
			_effects.append({"pos": Geometry.car_pose(e.car, world.tuning).pos, "age": 0.0})
	for fx in _effects:
		fx.age += delta
	_effects = _effects.filter(func(fx): return fx.age < EXPLOSION_TIME)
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
	for car in world.all_cars():
		_draw_car(car)
	for n in world.intersections:
		_draw_signals(n)
	for fx in _effects:
		var k: float = fx.age / EXPLOSION_TIME
		draw_circle(fx.pos, 0.8 + 2.5 * k, Color(1.0, 0.55, 0.1, 1.0 - k))
		draw_circle(fx.pos, 0.4 + 1.2 * k, Color(1.0, 0.9, 0.4, 1.0 - k))

	draw_set_transform_matrix(Transform2D.IDENTITY)
	_draw_labels()
	_draw_hud(size)


func _draw_roads() -> void:
	var box: float = world.tuning.box_size
	var half := box / 2.0
	for r in world.roads:
		draw_line(r.p_a, r.p_b, ASPHALT, box)
	for n in world.intersections:
		draw_circle(n.pos, half * 1.2, ASPHALT)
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
	for n in world.intersections:
		for arm in n.arms:
			var centre: Vector2 = n.pos + arm.dir * n.half
			draw_line(centre, arm.in_point + Geo.right_of(-arm.dir) * n.lane_width / 2.0, LINE, 0.3)


func _draw_house(h) -> void:
	var lane = h.lane
	var t: Vector2 = lane.heading
	var c: Vector2 = Geometry.house_center(h, world.tuning)
	# local frame: x along the road, y away from it; the road is toward -y
	var frame := Transform2D(t, Geo.right_of(t), c)
	var base := Transform2D(Vector2(_ppu, 0), Vector2(0, _ppu), _offset)
	draw_set_transform_matrix(base * frame)
	var roof: Color = ROOFS[h.id % ROOFS.size()]
	# driveway and path to the road
	draw_rect(Rect2(-0.7, -3.4, 1.4, 1.8), Color("9a9a94"))
	# shadow, walls, two-tone roof with a ridge, door
	draw_rect(Rect2(-1.9, -1.4, 4.2, 4.2), Color(0, 0, 0, 0.25))
	draw_rect(Rect2(-2.1, -2.0, 4.2, 4.0), WALLS)
	draw_rect(Rect2(-2.1, -2.0, 4.2, 2.0), roof)
	draw_rect(Rect2(-2.1, 0.0, 4.2, 2.0), roof.darkened(0.25))
	draw_line(Vector2(-2.1, 0.0), Vector2(2.1, 0.0), roof.lightened(0.3), 0.2)
	draw_rect(Rect2(-2.1, -2.0, 4.2, 4.0), Color(0.15, 0.1, 0.1), false, 0.2)
	draw_rect(Rect2(-0.5, -2.6, 1.0, 0.7), Color("6b4423"))
	draw_set_transform(_offset, 0.0, Vector2(_ppu, _ppu))


func _draw_car(car) -> void:
	var pose := Geometry.car_pose(car, world.tuning)
	var heading: Vector2 = pose.heading
	var len: float = world.tuning.car_length
	var variant: int = car.id % SIDE_ROWS.size()
	var tex: AtlasTexture
	var sz: Vector2
	if absf(heading.x) >= absf(heading.y):
		tex = _car_texture(variant, "side1" if heading.x > 0.0 else "side0")
		sz = Vector2(len, len * 24.0 / 37.0)
	else:
		tex = _car_texture(variant, "front" if heading.y > 0.0 else "back")
		sz = Vector2(len * 22.0 / 29.0, len)
	var tint := Color.WHITE
	if car.wait_time > 1.0:
		tint = Color.WHITE.lerp(Color(1.0, 0.35, 0.3), clampf(car.wait_time / world.tuning.red_light_limit, 0.0, 1.0))
	draw_texture_rect(tex, Rect2(pose.pos - sz / 2.0, sz), false, tint)

	if car.wait_time > 1.0:
		var k: float = clampf(car.wait_time / world.tuning.red_light_limit, 0.0, 1.0)
		var col := Color.YELLOW.lerp(Color.RED, k)
		draw_arc(pose.pos + Vector2(0, -sz.y / 2.0 - 0.5), 0.7, -PI / 2.0, -PI / 2.0 + TAU * k, 16, col, 0.3)


func _draw_signals(n) -> void:
	var light = n.light
	if light.is_tappable():
		draw_arc(n.pos, n.half * 1.5, 0.0, TAU, 40, Color(1, 1, 1, 0.22), 0.2)
	for arm in n.arms:
		var p: Vector2 = arm.in_point + Geo.right_of(-arm.dir) * (n.lane_width / 2.0 + 0.6)
		var col := Color("e03a3a")
		if light.is_green(arm.index):
			col = Color("3fd34f")
		elif light.state == TrafficLight.State.CLEARING and light.phases[light.current].has(arm.index):
			col = Color("f0b020")
		draw_circle(p, 0.55, Color(0.1, 0.1, 0.1))
		draw_circle(p, 0.4, col)


func _draw_label(text: String, centre: Vector2, fill: Color) -> void:
	var w := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x + 12.0
	var rect := Rect2(centre - Vector2(w / 2.0, 10), Vector2(w, 20))
	draw_rect(rect, fill)
	draw_rect(rect, Color(0, 0, 0, 0.6), false, 1.0)
	draw_string(_font, rect.position + Vector2(6, 15), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color.WHITE)


func _draw_labels() -> void:
	for h in world.houses:
		var lane = h.lane
		var c: Vector2 = Geometry.house_center(h, world.tuning) + Geo.right_of(lane.heading) * 3.6
		var s := to_screen(c)
		_draw_label("%d home" % h.at_home, s, Color(0.12, 0.3, 0.14, 0.85))
		if h.away > 0:
			_draw_label("%d out" % h.away, s + Vector2(0, 22), Color(0.55, 0.3, 0.05, 0.9))


func _draw_hud(size: Vector2) -> void:
	var phase_names := ["MORNING", "NORMAL", "EVENING"]
	var text := "%s   Lives: %d   Phase: %s [1/2/3]   Cars: %d" % [world.map_name, world.lives, phase_names[world.phase], world.car_count()]
	draw_string(_font, Vector2(12, 24), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color.WHITE)
	draw_string(_font, Vector2(12, size.y - 12), "Click an intersection (or Space for the nearest to the mouse): change light    M: switch map    R: restart", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(1, 1, 1, 0.85))
	if world.is_game_over():
		draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.55))
		var msg := "BACKED UP!" if world.overflowed else "OUT OF LIVES"
		draw_string(_font, Vector2(0, size.y / 2.0), msg, HORIZONTAL_ALIGNMENT_CENTER, size.x, 48, Color.WHITE)
		draw_string(_font, Vector2(0, size.y / 2.0 + 36), "Click or press R to restart", HORIZONTAL_ALIGNMENT_CENTER, size.x, 20, Color.WHITE)
