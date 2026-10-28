extends Node2D
## Header, drop pickups, placement prompts and the game-over screen. Reads the run and tells it what the player tapped.

const Run = preload("res://sim/run.gd")

const HEADER_H := 64.0
const BAR_H := 70.0

var run
var view
var main
var _font: Font
var _hover := -1
var _targets: Array = []
var _links: Array = []
var _kind := ""
var _clock := 0.0
var _over_clock := 0.0
var _score_shown := 0
var _bump := 0.0
var _best := 0
var _new_best := false
var _prev_state := Run.State.PLAYING


func setup(p_run, p_view, p_main, best := 0) -> void:
	run = p_run
	view = p_view
	main = p_main
	_best = best
	_new_best = false
	_over_clock = 0.0
	_score_shown = 0
	_prev_state = Run.State.PLAYING
	_clear_placing()
	_layout()


func _ready() -> void:
	_font = ThemeDB.fallback_font
	get_viewport().size_changed.connect(_layout)


func _size() -> Vector2:
	return get_viewport_rect().size


func _layout() -> void:
	if view == null:
		return
	var s := _size()
	view.view_rect = Rect2(0, HEADER_H, s.x, s.y - HEADER_H - BAR_H)


func _clear_placing() -> void:
	_hover = -1
	_targets = []
	_links = []
	_kind = ""
	view.highlight = {}
	view.build_spots = []
	view.build_preview = {}
	view.build_links = []
	view.build_link_hover = -1


func _process(delta: float) -> void:
	_clock += delta
	_bump = maxf(_bump - delta * 4.0, 0.0)
	if run != null:
		var score: int = run.world.score()
		if score != _score_shown:
			_score_shown = score
			_bump = 1.0
		if run.state == Run.State.OVER:
			_over_clock += delta
			if score > _best and not _new_best:
				_new_best = _best > 0
		if run.state == Run.State.PLACING and _prev_state != Run.State.PLACING:
			_begin_placing()
		elif run.state != Run.State.PLACING and _prev_state == Run.State.PLACING:
			_clear_placing()
		_prev_state = run.state
	queue_redraw()


func _in_play_area(pos: Vector2) -> bool:
	return pos.y > HEADER_H and pos.y < _size().y - BAR_H


# --- Input --------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if run == null:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_press(event.position)
		else:
			_release(event.position)
	elif event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		if run.state == Run.State.PLACING:
			_aim(event.position)


func _press(pos: Vector2) -> void:
	match run.state:
		Run.State.OVER:
			if _over_clock > 1.0:
				main.new_game()
		Run.State.PLACING:
			_aim(pos)
		_:
			if not _in_play_area(pos):
				return
			var wp: Vector2 = view.screen_to_world(pos)
			if run.collect_near(wp):
				return
			if run.world.tap_hazard(wp):
				return
			var id: int = run.world.nearest_tappable(wp)
			if id >= 0:
				run.world.tap_light(id)


func _release(pos: Vector2) -> void:
	if run.state != Run.State.PLACING:
		return
	_aim(pos)
	match _kind:
		"spot":
			if run.place_at(view.screen_to_world(pos)):
				_clear_placing()
		"link":
			if _hover >= 0 and run.place_link(_links[_hover]):
				_clear_placing()
		_:
			if _hover >= 0 and run.place_target(_hover):
				_clear_placing()


func _begin_placing() -> void:
	_clear_placing()
	var def: Dictionary = run.card_def(run.placing)
	_kind = def.target
	match _kind:
		"spot":
			var spots: Array = []
			for r in run.world.roads:
				var steps := int(r.p_a.distance_to(r.p_b) / 5.0)
				for k in range(1, steps):
					for side in [1.0, -1.0]:
						var p: Vector2 = r.p_a.lerp(r.p_b, float(k) / steps) + Vector2(-r.dir.y, r.dir.x) * side * run.world.tuning.house_offset()
						var spot: Dictionary = run.world.house_spot(p)
						if not spot.is_empty():
							spots.append(spot.lane.point_at(spot.s) + Vector2(-spot.lane.heading.y, spot.lane.heading.x) * run.world.tuning.house_offset())
			view.build_spots = spots
		"link":
			_links = run.world.road_candidates()
			view.build_links = _links
		_:
			_targets = run.valid_targets(run.placing)
			view.highlight = {"kind": _kind, "ids": _targets, "hover": -1}


## Update what the finger is over while choosing a place.
func _aim(pos: Vector2) -> void:
	match _kind:
		"spot":
			var wp: Vector2 = view.screen_to_world(pos)
			var spot: Dictionary = run.world.house_spot(wp) if _in_play_area(pos) else {}
			view.build_preview = {"pos": wp, "ok": not spot.is_empty(), "lane": spot.get("lane"), "s": spot.get("s", 0.0)}
		"link":
			_hover = -1
			var best := 60.0
			for i in _links.size():
				var d: float = view.to_screen(_links[i].mid).distance_to(pos)
				if d < best:
					best = d
					_hover = i
			view.build_link_hover = _hover
		_:
			_hover = view.pick_target(_kind, _targets, pos)
			view.highlight.hover = _hover


# --- Drawing --------------------------------------------------------------------

func _draw() -> void:
	if run == null:
		return
	var s := _size()
	_draw_pickups()
	_draw_header(s)
	_draw_bar(s)
	if run.state == Run.State.PLACING:
		_draw_prompt(s)
	if run.state == Run.State.OVER:
		_draw_game_over(s)


func _text(t: String, pos: Vector2, width: float, size: int, col: Color, align := HORIZONTAL_ALIGNMENT_LEFT) -> void:
	draw_string(_font, pos + Vector2(2, 2), t, align, width, size, Color(0, 0, 0, 0.6))
	draw_string(_font, pos, t, align, width, size, col)


func _draw_prompt(s: Vector2) -> void:
	var def: Dictionary = run.card_def(run.placing)
	var col := Color(def.color)
	draw_rect(Rect2(0, HEADER_H, s.x, 84), Color(0, 0, 0, 0.7))
	draw_circle(Vector2(46, HEADER_H + 42), 30, col)
	_card_icon(def, Vector2(46, HEADER_H + 42), 12.0)
	_text(def.name.to_upper(), Vector2(92, HEADER_H + 36), s.x - 100, 28, Color.WHITE)
	var hint := {"intersection": "Drag onto a glowing junction", "road": "Drag onto a glowing road", "house": "Drag onto a glowing house", "spot": "Drag beside a road, release to build", "link": "Tap a + to build that road"}
	_text(def.desc, Vector2(92, HEADER_H + 58), s.x - 100, 15, Color(1, 1, 1, 0.85))
	_text("Paused. " + hint.get(def.target, ""), Vector2(92, HEADER_H + 77), s.x - 100, 15, Color(1, 0.95, 0.5))


func _draw_pickups() -> void:
	for p in run.pickups:
		var def: Dictionary = run.card_def(p.card)
		var left: float = p.ttl - p.age
		if left < 5.0 and fmod(_clock, 0.4) < 0.2:
			continue
		var c: Vector2 = view.to_screen(p.pos) + Vector2(0, -3.0 * sin(_clock * 4.0 + p.pos.x))
		var col := Color(def.color)
		draw_circle(c + Vector2(0, 4), 30, Color(0, 0, 0, 0.3))
		draw_circle(c, 32, Color.WHITE)
		draw_circle(c, 28, col)
		draw_arc(c, 36, -PI / 2.0, -PI / 2.0 + TAU * clampf(left / p.ttl, 0.0, 1.0), 32, Color(1, 1, 1, 0.9), 4.0)
		_card_icon(def, c, 12.0)
		draw_string_outline(_font, c + Vector2(-60, 60), def.name, HORIZONTAL_ALIGNMENT_CENTER, 120, 17, 6, Color("2b2f38"))
		draw_string(_font, c + Vector2(-60, 60), def.name, HORIZONTAL_ALIGNMENT_CENTER, 120, 17, Color.WHITE)


func _draw_header(s: Vector2) -> void:
	draw_rect(Rect2(0, 0, s.x, HEADER_H), Color("22252b"))
	var score: int = run.world.score()
	var size := 34 + int(10.0 * _bump)
	_text(str(score), Vector2(16, 40), 200, size, Color("ffd84a") if _bump > 0.0 else Color.WHITE)
	var mins := int(run.world.time / 60.0)
	_text("%d:%02d" % [mins, int(run.world.time) % 60], Vector2(16, 58), 100, 14, Color(1, 1, 1, 0.6))
	var lives: int = run.world.lives
	var maxl: int = maxi(lives, run.world.tuning.lives)
	for i in maxl:
		var c := Vector2(s.x - 24.0 - i * 30.0, 32.0)
		_heart(c, 11.0, Color("e0457b") if i < lives else Color(1, 1, 1, 0.18))
	var amb = null
	for car in run.world._ambulances:
		if amb == null or car.deadline < amb.deadline:
			amb = car
	if amb != null:
		_draw_ambulance_timer(s, amb)
	elif run.world.active_hazards() > 0 and fmod(_clock, 0.6) < 0.4:
		_text("TAP THE HAZARD!", Vector2(0, 40), s.x, 20, Color("ffb040"), HORIZONTAL_ALIGNMENT_CENTER)


## The most urgent ambulance: a draining bar across the header.
func _draw_ambulance_timer(s: Vector2, car) -> void:
	var k: float = clampf(car.deadline / car.deadline_max, 0.0, 1.0)
	var r := Rect2(s.x / 2.0 - 90.0, 14.0, 180.0, 26.0)
	var late := k < 0.3
	var col := Color("3d8bff") if not late else (Color("ff3030") if fmod(_clock, 0.4) < 0.2 else Color("ff8a80"))
	draw_rect(r, Color(1, 1, 1, 0.12))
	draw_rect(Rect2(r.position, Vector2(r.size.x * k, r.size.y)), col)
	draw_rect(r, Color.WHITE, false, 2.0)
	_text("AMBULANCE  %ds" % ceili(maxf(car.deadline, 0.0)), Vector2(r.position.x, r.position.y + 20.0), r.size.x, 16, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	_text("get it there in time", Vector2(0, 62), s.x, 12, Color(1, 1, 1, 0.55), HORIZONTAL_ALIGNMENT_CENTER)


func _heart(c: Vector2, r: float, col: Color) -> void:
	draw_circle(c + Vector2(-r * 0.5, -r * 0.3), r * 0.55, col)
	draw_circle(c + Vector2(r * 0.5, -r * 0.3), r * 0.55, col)
	draw_colored_polygon(PackedVector2Array([c + Vector2(-r * 1.02, -r * 0.05), c + Vector2(r * 1.02, -r * 0.05), c + Vector2(0, r * 1.05)]), col)


func _draw_bar(s: Vector2) -> void:
	draw_rect(Rect2(0, s.y - BAR_H, s.x, BAR_H), Color("22252b"))
	draw_rect(Rect2(0, s.y - BAR_H, s.x, 3), Color("3b404a"))
	var left: int = maxi(run._next_drop - run.world.stats.completed, 0)
	var gap: float = float(run.settings.get("drop_gap_max", 9))
	var k: float = 1.0 - clampf(left / gap, 0.0, 1.0)
	var bar := Rect2(24, s.y - BAR_H + 38, s.x - 48, 14)
	draw_rect(bar, Color(1, 1, 1, 0.12))
	draw_rect(Rect2(bar.position, Vector2(bar.size.x * k, bar.size.y)), Color("ffd84a"))
	_text("Next upgrade in %d cars" % left, Vector2(0, s.y - BAR_H + 28), s.x, 17, Color(1, 1, 1, 0.8), HORIZONTAL_ALIGNMENT_CENTER)


func _draw_game_over(s: Vector2) -> void:
	var w: Dictionary = run.world.stats
	draw_rect(Rect2(Vector2.ZERO, s), Color(0.08, 0.09, 0.11, 0.97))
	var msg := "BACKED UP!" if run.world.overflowed else "OUT OF LIVES"
	_text(msg, Vector2(0, 70), s.x, 40, Color("ff6a6a"), HORIZONTAL_ALIGNMENT_CENTER)
	_text(str(run.world.score()), Vector2(0, 150), s.x, 76, Color("ffd84a"), HORIZONTAL_ALIGNMENT_CENTER)
	var sub := "points"
	if _new_best:
		sub = "NEW BEST!"
	elif _best > 0:
		sub = "points   (best %d)" % _best
	_text(sub, Vector2(0, 180), s.x, 20, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	var done: int = w.completed
	var avg: float = w.total_wait / maxf(done, 1)
	var t: int = int(run.world.time)
	var rows := [
		["Survived", "%d:%02d" % [t / 60, t % 60]],
		["Cars home safe", str(done)],
		["Truck deliveries", str(run.world.delivery_count)],
		["Average wait", "%.1fs" % avg],
		["Light changes", str(w.light_changes)],
		["Close calls", str(w.close_calls)],
		["Upgrades taken", str(w.cards_played)],
		["Houses and roads built", "%d / %d" % [w.houses_built, w.roads_built]],
		["Ambulances saved", str(w.ambulances)],
		["Hazards cleared", "%d / %d" % [w.cleared, w.crashes + w.roadworks]],
		["Cars exploded", str(run.world.exploded_count)],
	]
	var y := 226.0
	for row in rows:
		_text(row[0], Vector2(40, y), 300, 20, Color(1, 1, 1, 0.8))
		_text(row[1], Vector2(s.x - 240, y), 200, 22, Color.WHITE, HORIZONTAL_ALIGNMENT_RIGHT)
		y += 29.0
	_draw_graph(Rect2(30, y + 10, s.x - 60, 120))
	if _over_clock > 1.0:
		var pulse := 0.6 + 0.4 * sin(_clock * 4.0)
		_text("Tap to play again", Vector2(0, s.y - 40), s.x, 26, Color(1, 1, 1, pulse), HORIZONTAL_ALIGNMENT_CENTER)


## Cars on the road over time (filled), with the peak marked.
func _draw_graph(r: Rect2) -> void:
	draw_rect(r, Color(1, 1, 1, 0.07))
	_text("Traffic on the road", r.position + Vector2(8, 22), 300, 16, Color(1, 1, 1, 0.7))
	var h: Array = run.world.history
	if h.size() < 2:
		return
	var peak := 1.0
	for e in h:
		peak = maxf(peak, e[1])
	var t_end: float = h.back()[0]
	var pts := PackedVector2Array()
	pts.append(Vector2(r.position.x, r.end.y))
	for e in h:
		pts.append(Vector2(r.position.x + r.size.x * e[0] / t_end, r.end.y - (r.size.y - 30.0) * e[1] / peak))
	pts.append(Vector2(r.end.x, r.end.y))
	draw_colored_polygon(pts, Color(1.0, 0.7, 0.2, 0.35))
	var line := pts.slice(1, pts.size() - 1)
	draw_polyline(line, Color("ffb040"), 3.0)
	_text("peak %d" % int(peak), Vector2(r.end.x - 110, r.position.y + 22), 100, 16, Color("ffb040"), HORIZONTAL_ALIGNMENT_RIGHT)



func _text_center(t: String, r: Rect2, size: int, col: Color) -> void:
	draw_string(_font, Vector2(r.position.x, r.position.y + size), t, HORIZONTAL_ALIGNMENT_CENTER, r.size.x, size, col)


func _card_icon(def: Dictionary, c: Vector2, r: float) -> void:
	var w := Color.WHITE
	match def.id:
		"stop_sign":
			var pts := PackedVector2Array()
			for i in 8:
				pts.append(c + Vector2.from_angle(PI / 8.0 + TAU * i / 8.0) * r * 1.4)
			draw_colored_polygon(pts, w)
			draw_circle(c, r * 0.7, Color(0.8, 0.15, 0.15))
		"roundabout":
			draw_arc(c, r * 1.2, 0.0, TAU, 24, w, 4.0)
			draw_circle(c, r * 0.45, w)
		"right_on_red":
			draw_line(c + Vector2(-r, r), c + Vector2(-r, -r * 0.3), w, 5.0)
			draw_line(c + Vector2(-r, -r * 0.3), c + Vector2(r, -r * 0.3), w, 5.0)
			draw_colored_polygon(PackedVector2Array([c + Vector2(r * 0.6, -r), c + Vector2(r * 1.5, -r * 0.3), c + Vector2(r * 0.6, r * 0.4)]), w)
		"timer_light":
			draw_arc(c, r * 1.2, 0.0, TAU, 24, w, 4.0)
			draw_line(c, c + Vector2(0, -r), w, 4.0)
			draw_line(c, c + Vector2(r * 0.7, 0), w, 4.0)
		"fast_intersection", "fast_road":
			for k in 3:
				var y := (k - 1) * r * 0.8
				draw_line(c + Vector2(-r * 1.3, y), c + Vector2(r * 0.5 - absf(y) * 0.3, y), w, 4.0)
			draw_colored_polygon(PackedVector2Array([c + Vector2(r * 0.4, -r), c + Vector2(r * 1.5, 0), c + Vector2(r * 0.4, r)]), w)
		"patience":
			draw_line(c + Vector2(-r, -r), c + Vector2(r, -r), w, 4.0)
			draw_line(c + Vector2(-r, r), c + Vector2(r, r), w, 4.0)
			draw_colored_polygon(PackedVector2Array([c + Vector2(-r * 0.9, -r), c + Vector2(r * 0.9, -r), c + Vector2(0, 0)]), w)
			draw_colored_polygon(PackedVector2Array([c + Vector2(-r * 0.9, r), c + Vector2(r * 0.9, r), c + Vector2(0, 0)]), w)
		"new_house":
			draw_colored_polygon(PackedVector2Array([c + Vector2(-r * 1.2, -r * 0.1), c + Vector2(0, -r * 1.3), c + Vector2(r * 1.2, -r * 0.1)]), w)
			draw_rect(Rect2(c + Vector2(-r * 0.9, -r * 0.1), Vector2(r * 1.8, r * 1.2)), w)
			draw_rect(Rect2(c + Vector2(-r * 0.25, r * 0.35), Vector2(r * 0.5, r * 0.75)), Color(0, 0, 0, 0.35))
		"extra_life":
			var h := Vector2(c.x, c.y)
			draw_circle(h + Vector2(-r * 0.55, -r * 0.3), r * 0.65, w)
			draw_circle(h + Vector2(r * 0.55, -r * 0.3), r * 0.65, w)
			draw_colored_polygon(PackedVector2Array([h + Vector2(-r * 1.2, 0), h + Vector2(r * 1.2, 0), h + Vector2(0, r * 1.3)]), w)
		"new_road":
			draw_line(c + Vector2(-r * 1.3, r * 0.9), c + Vector2(r * 1.3, -r * 0.9), w, r * 0.9)
			draw_line(c + Vector2(-r * 1.0, r * 0.7), c + Vector2(r * 1.0, -r * 0.7), Color(0.2, 0.2, 0.2), 2.0)
