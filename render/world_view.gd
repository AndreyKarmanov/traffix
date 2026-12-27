extends Node2D
## Reactive Cozy Daylight Miniature renderer for Traffix v2.
## Reads sim state only; forwards events to Particles, CameraRig, and Sfx.
## Features upright miniature 3-bulb corner traffic lights, muted village roofs,
## curved roads, active-assist upgrade markers, and persistent on-map pickups.

const Geometry = preload("res://render/geometry.gd")
const Geo = preload("res://sim/geo.gd")
const TrafficLight = preload("res://sim/traffic_light.gd")
const CameraRig = preload("res://render/camera_rig.gd")
const EnvironmentRenderer = preload("res://render/environment.gd")
const CarRenderer = preload("res://render/car_renderer.gd")
const Particles = preload("res://render/particles.gd")

const MARGIN := 3.0
const INK := Color("2b2f38")

var world:
	set(value):
		world = value
		_particles.clear()
		_cars.clear()
		_bulb_glow.clear()
		_wait_ring_cd.clear()
		if world != null:
			_env.populate_scenery(world, world.rng.seed)
			_compute_bounds(true)

var sfx = null
var ui = null
var wave := 1
var pickups: Array = [] # read-only copy/reference from run.pickups
var show_first_tap_hint := false
var view_rect := Rect2(0, 0, 0, 0)
var build_spots: Array = []
var build_links: Array = []
var build_link_hover := -1
var build_preview := {}
var highlight: Dictionary = {}

var _cam := CameraRig.new()
var _env := EnvironmentRenderer.new()
var _cars := CarRenderer.new()
var _particles := Particles.new()
var _bulb_glow: Dictionary = {} # "node:arm" -> Vector3(red, amber, green) smooth LED glow
var _wait_ring_cd: Dictionary = {} # car.id -> seconds until next expanding notification ring
var _font: Font
var _clock := 0.0
var _steam_timer := 0.0

const MINT := Color("34b87a")
const CORAL := Color("e05a4f")
const GOLD := Color("e8a838")
const DIAL_BG := Color("2f3540")
const DIAL_RIM := Color("f2efe6")


func _ready() -> void:
	_font = load("res://assets/fonts/NotoSans-Bold.ttf")
	if _font == null:
		_font = ThemeDB.fallback_font


func _compute_bounds(snap: bool = false) -> void:
	if world == null or world.intersections.is_empty():
		return
	# Tighter intersection-focused framing: frame tappable junctions, interior connecting roads/loops,
	# and Parking Lots; let outer exit stubs and far houses bleed freely off-screen so lights stay big!
	var tappables: Array = world.intersections.filter(func(n): return n.is_tappable())
	var seed_pos: Vector2 = tappables[0].pos if not tappables.is_empty() else world.intersections[0].pos
	var rect := Rect2(seed_pos, Vector2.ZERO)
	for n in tappables:
		rect = rect.expand(n.pos + Vector2(-13.5, -13.5)).expand(n.pos + Vector2(13.5, 13.5))
	for r in world.roads:
		if r.b != null:
			for l in r.get("lanes", [r.lane_ab]):
				if l == null or l.one_way_closed:
					continue
				if l.path != null:
					for pt in l.path.points:
						rect = rect.expand(pt + Vector2(-4.0, -4.0)).expand(pt + Vector2(4.0, 4.0))
				else:
					rect = rect.expand(l.start).expand(l.end)
	for h in world.houses:
		if h.is_parking_lot():
			var hc := Geometry.house_center(h, world.tuning)
			rect = rect.expand(hc + Vector2(-6.0, -6.0)).expand(hc + Vector2(6.0, 6.0))
	for pf in world.park_features:
		var fp: Vector2 = pf.pos
		var fr: float = maxf(float(pf.get("rx", 3.0)), float(pf.get("ry", 3.0))) + 3.0
		rect = rect.expand(fp + Vector2(-fr, -fr)).expand(fp + Vector2(fr, fr))
	var c := rect.get_center()
	var w := maxf(rect.size.x, 42.0)
	var h := maxf(rect.size.y, 54.0)
	rect = Rect2(c - Vector2(w, h) * 0.5, Vector2(w, h)).grow(MARGIN)
	if snap:
		_cam.snap_to(rect)
	else:
		_cam.set_target(rect)


func target_pos(kind: String, id: int) -> Vector2:
	match kind:
		"intersection":
			return world.intersections[id].link_center()
		"house":
			return Geometry.house_center(world.houses[id], world.tuning)
		"road":
			var r = world.roads[id]
			if r.has("center_path"):
				if r.b == null and float(r.get("offscreen_tail", 0.0)) > 0.0:
					return r.center_path.pose(float(r.get("expand_s", r.center_path.length)) * 0.45).pos
				return r.center_path.pose(r.center_path.length * 0.5).pos
			return (r.p_a + r.p_b) / 2.0
	return Vector2.ZERO


func pick_target(kind: String, ids: Array, screen_pos: Vector2) -> int:
	var wp := screen_to_world(screen_pos)
	var best := -1
	var best_d := 1e9
	for id in ids:
		var d: float
		if kind == "road":
			var r = world.roads[id]
			d = world._dist_to_road(wp, r) * 1.5
		else:
			d = wp.distance_to(target_pos(kind, id))
			if kind == "house":
				d *= 0.8
		if d < best_d:
			best_d = d
			best = id
	return best if best_d < 16.0 else -1


func to_screen(p: Vector2) -> Vector2:
	return _cam.to_screen(p)


func screen_to_world(p: Vector2) -> Vector2:
	return _cam.screen_to_world(p)


func _process(delta: float) -> void:
	if world == null:
		return
	var area := view_rect if view_rect.size.x > 0.0 else Rect2(Vector2.ZERO, get_viewport_rect().size)
	_cam.update(delta, area)
	_env.update(delta)
	_particles.update(delta)
	_cars.update(delta)
	_clock += delta
	# Smooth 3-bulb LED crossfades
	var fade_k := 1.0 - exp(-18.0 * delta)
	for n in world.intersections:
		if n.control != 0 or not n.is_tappable():
			continue
		var clearing: bool = n.light.state == TrafficLight.State.CLEARING
		for arm in n.arms:
			if arm.one_way == 1 or arm.is_median:
				continue
			var key := "%d:%d" % [n.id, arm.index]
			var is_g: bool = n.light.is_green(arm.index)
			var is_a: bool = clearing and n.light.phases[n.light.current].has(arm.index)
			var tgt := Vector3(0.0 if (is_g or is_a) else 1.0, 1.0 if is_a else 0.0, 1.0 if is_g else 0.0)
			if not _bulb_glow.has(key):
				_bulb_glow[key] = tgt
			else:
				_bulb_glow[key] = (_bulb_glow[key] as Vector3).lerp(tgt, fade_k)

	# Expanding waiting-car notification rings starting at ~70% patience (zero temp array allocs!)
	for lane in world.lanes:
		var bonus: float = lane.to_node.patience if lane.to_node != null else 0.0
		var lim: float = maxf(world.wait_limit(bonus), 0.1)
		for car in lane.cars:
			if car.stopped and not car.urgent and not car.delivery and not car.crashed:
				var ratio: float = car.wait_time / lim
				if ratio >= 0.70:
					var cd := float(_wait_ring_cd.get(car.id, 0.0)) - delta
					if cd <= 0.0:
						var is_crit := ratio >= 0.85
						_particles.spawn_wait_ring(Geometry.car_pose(car, world.tuning).pos, CORAL if is_crit else GOLD, is_crit)
						cd = 0.72 if is_crit else 1.15
					_wait_ring_cd[car.id] = cd
				elif _wait_ring_cd.has(car.id):
					_wait_ring_cd.erase(car.id)
			elif _wait_ring_cd.has(car.id):
				_wait_ring_cd.erase(car.id)

	# Gentle impatience steam puffs from long-waiting cars (direct loop, zero alloc!)
	_steam_timer -= delta
	if _steam_timer <= 0.0:
		_steam_timer = 0.28
		for lane in world.lanes:
			var bonus: float = lane.to_node.patience if lane.to_node != null else 0.0
			var thresh: float = world.wait_limit(bonus) * 0.72
			for car in lane.cars:
				if car.stopped and not car.urgent and not car.delivery and car.wait_time > thresh:
					_particles.spawn_steam(Geometry.car_pose(car, world.tuning).pos + Vector2(0, -1.2))

	for e in world.drain_events():
		match e.type:
			"light_tapped":
				_particles.spawn_tap_ripple(e.at, Color(DIAL_RIM, 0.75))
				if sfx != null:
					sfx.play_tap()
			"exploded":
				var pos: Vector2 = e.at if e.has("at") else (Geometry.car_pose(e.car, world.tuning).pos if e.get("car") != null else Vector2.ZERO)
				_particles.spawn_explosion(pos)
				_cam.add_trauma(0.42)
				_cam.add_hit_stop(0.03)
				if sfx != null:
					sfx.play_explosion()
			"exited":
				pass
			"arrived":
				var ev: Dictionary = e
				var stall_idx: int = int(e.get("stall", -1))
				if stall_idx >= 0 and e.has("house_id"):
					var hid: int = int(e.get("house_id", -1))
					if hid >= 0 and hid < world.houses.size():
						ev = e.duplicate()
						ev["stall_pos"] = Geometry.parking_stall_pos(world.houses[hid], stall_idx, world.tuning)
				_cars.spawn_parking_car(ev)
			"flow_pass":
				var c: int = int(e.get("combo", 1))
				if sfx != null:
					sfx.play_chime(c)
			"delivered":
				_particles.spawn_popup(Geometry.house_center(world.houses[e.house_id], world.tuning), "+3", Color("5ba8d9"), 0.9, 0.85)
				if sfx != null:
					sfx.play_chime(3)
			"house_upgraded":
				var lbl := "Hub!" if int(e.get("level", 2)) >= 3 else "Lv 2!"
				_particles.spawn_sparks(e.at, GOLD, 12)
				_particles.spawn_popup(e.at, lbl, GOLD, 1.15, 1.1)
				if sfx != null:
					sfx.play_flush()
			"lot_full":
				_particles.spawn_tap_ripple(e.at, GOLD)
				if sfx != null:
					sfx.play_chime(4)
			"lot_released":
				_particles.spawn_sparks(e.at, MINT, 10)
				_particles.spawn_popup(e.at, "+%d" % int(e.get("count", 1)), MINT, 1.0, 0.95)
				if sfx != null:
					sfx.play_flush()
			"pickup_spawned":
				_particles.spawn_sparks(e.pos, GOLD, 10)
				_particles.spawn_tap_ripple(e.pos, GOLD)
				if ui != null:
					ui.show_toast("Upgrade dropped!", GOLD)
				if sfx != null:
					sfx.play_chime(5)
			"close_call":
				var pts: int = int(e.get("points", 3))
				_particles.spawn_sparks(e.at, GOLD, 9)
				_particles.spawn_popup(e.at, "+%d" % pts, GOLD, 1.0, 1.0)
				_cam.add_trauma(0.12)
				if sfx != null:
					sfx.play_clutch()
			"queue_flush":
				var pts: int = int(e.get("points", 4))
				_particles.spawn_sparks(e.at, MINT, 11)
				_particles.spawn_popup(e.at, "Flush +%d" % pts, MINT, 1.05, 1.05)
				_cam.add_trauma(0.14)
				if sfx != null:
					sfx.play_flush()
			"motorcade_saved":
				var pts: int = int(e.get("points", 15))
				_particles.spawn_sparks(e.at, GOLD, 16)
				_particles.spawn_popup(e.at, "VIP +%d" % pts, GOLD, 1.2, 1.2)
				if sfx != null:
					sfx.play_flush()
			"honk":
				_particles.spawn_honk_wave(e.at)
				if sfx != null:
					sfx.play_honk()
			"city_expanded":
				_compute_bounds(false)
				_env.prune_scenery(world)
				_env.animate_new_roads(e.get("new_road_indices", []))
				_particles.spawn_expand_burst(e.pos)
				if ui != null:
					var pkind: String = str(e.get("pathway_kind", "junction"))
					var msg := "Town grew!"
					match pkind:
						"bypass":
							msg = "New bypass!"
						"bridge":
							msg = "New overpass!"
						"courtyard":
							msg = "New courtyard!"
						"park_split":
							msg = "New parkway!"
					ui.show_toast(msg, MINT)
				_cam.add_trauma(0.12)
				if sfx != null:
					sfx.play_expand()
			"wave_complete":
				if sfx != null:
					sfx.play_flush()
			"road_built":
				_compute_bounds(false)
				_env.prune_scenery(world)
				if sfx != null:
					sfx.play_card_place()
			"card_applied":
				if sfx != null:
					sfx.play_card_place()
			"curse_applied":
				var cid: String = str(e.get("curse", ""))
				if ui != null:
					var cname := cid.replace("_", " ").capitalize()
					ui.show_toast("Curse: %s" % cname, CORAL)
			"ambulance":
				if ui != null:
					ui.show_toast("Ambulance!", Color("4895ef"))
				if sfx != null:
					sfx.play_ambulance()
			"ambulance_saved":
				_particles.spawn_sparks(e.at, Color("e88484"), 10)
				_particles.spawn_popup(e.at, "Saved +5", Color("f29a9a"), 1.05, 1.0)
				if sfx != null:
					sfx.play_clutch()
			"convoy_spawned":
				if ui != null:
					ui.show_toast("VIP Rush!", GOLD)
			"surge_warning":
				_particles.spawn_tap_ripple(e.at, Color("e8925a"))
	queue_redraw()


func _draw() -> void:
	if world == null:
		return
	var screen_rect := Rect2(Vector2.ZERO, get_viewport_rect().size)
	_env.draw_ground(self, screen_rect, world, _cam.offset, _cam.ppu, wave)
	_env.draw_trees(self, _clock)
	_env.draw_ground_roads(self, world, _clock)
	_particles.draw_scorches(self)
	_env.draw_houses(self, world, _clock, _cam.offset, _cam.ppu, _cars)
	for n in world.intersections:
		_draw_controls(n)
	# Stop bars + active-assist upgrade cues under cars
	for n in world.intersections:
		_draw_signal_bars(n)
	# Ground-level vehicles (slide cleanly underneath bridges!)
	_cars.draw_ground_cars(self, world, _clock, _cam.offset, _cam.ppu)
	# Elevated bridge decks, cast shadows, and parapet rails
	_env.draw_bridge_roads(self, world)
	# Elevated vehicles riding cleanly ON TOP of bridges
	_cars.draw_bridge_cars(self, world, _clock, _cam.offset, _cam.ppu)
	# Upright miniature 3-bulb corner traffic lights drawn crisp above road edges
	for n in world.intersections:
		_draw_signal_fixtures(n)
	# Persistent on-map upgrade pickups
	_draw_pickups()
	if show_first_tap_hint and not world.intersections.is_empty():
		var hnode = world.intersections[0]
		var pulse := 0.5 + 0.5 * sin(_clock * 3.8)
		if hnode.linked_partner != null:
			var hc: Vector2 = hnode.link_center()
			draw_arc(hc, hnode.pos.distance_to(hnode.linked_partner.pos) * 0.5 + 4.4 + pulse * 0.8, 0.0, TAU, 44, Color(GOLD, 0.55 + 0.3 * pulse), 0.55)
		else:
			draw_arc(hnode.pos, 4.4 + pulse * 0.9, 0.0, TAU, 36, Color(GOLD, 0.55 + 0.3 * pulse), 0.55)
	_draw_highlights()
	_draw_build()
	_particles.draw_particles(self)
	_particles.draw_popups(self, _font, _cam.offset, _cam.ppu, INK)
	draw_set_transform_matrix(Transform2D.IDENTITY)


func _draw_controls(n) -> void:
	match n.control:
		1: # 4-Way Stop
			var r: float = n.half * 0.58
			var pts := PackedVector2Array()
			var outer := PackedVector2Array()
			for i in 8:
				pts.append(n.pos + Vector2.from_angle(PI / 8.0 + TAU * i / 8.0) * r)
				outer.append(n.pos + Vector2.from_angle(PI / 8.0 + TAU * i / 8.0) * (r + 0.38))
			draw_colored_polygon(outer, INK)
			draw_colored_polygon(pts, Color("e23d3d"))
			pts.append(pts[0])
			draw_polyline(pts, Color.WHITE, 0.24)
			_draw_node_wait(n)
		2: # Roundabout
			draw_arc(n.pos, n.ring_radius(), 0.0, TAU, 36, Color(1, 1, 1, 0.55), 0.3)
			draw_circle(n.pos, n.ring_radius() * 0.58 + 0.3, Color("ebe7dc"))
			draw_circle(n.pos, n.ring_radius() * 0.58, Color("6fa863"))
			draw_circle(n.pos + Vector2(-0.35, -0.35), n.ring_radius() * 0.28, Color("8cc77a"))
			_draw_node_wait(n)


func _draw_node_wait(n) -> void:
	var worst := 0.0
	for arm in n.arms:
		var lane = arm.in_lane
		if lane != null and not lane.cars.is_empty():
			worst = maxf(worst, lane.cars[0].wait_time)
	if worst > 0.7:
		_wait_ring(n.pos, n.half * 0.58 + 1.1 if n.control == 1 else n.ring_radius() * 0.58 + 1.1, worst)


func _wait_ring(c: Vector2, r: float, wait: float) -> void:
	var k: float = clampf(wait / maxf(world.wait_limit(), 0.1), 0.0, 1.0)
	var pulse := 1.0 + (0.12 * sin(_clock * 14.0) if k > 0.7 else 0.0)
	draw_arc(c, r * pulse, 0.0, TAU, 28, INK, 1.15)
	draw_arc(c, r * pulse, -PI / 2.0, -PI / 2.0 + TAU * maxf(k, 0.06), 28, Color("ffc21a").lerp(Color("ff2a2a"), k), 0.68)


## Tinted stop bars across every incoming lane + real-world painted upgrade road markings.
func _draw_signal_bars(n) -> void:
	if n.control != 0 or n.construction > 0 or not n.is_tappable():
		return
	var light = n.light
	var clearing: bool = light.state == TrafficLight.State.CLEARING

	# Quick Junction: painted yellow diagonal box-junction hatch ("Don't Block the Box")
	if n.box_speed_mult > 1.0:
		var bh: float = n.half * 0.62
		var bcol := Color(GOLD, 0.72)
		var tl: Vector2 = n.pos + Vector2(-bh, -bh)
		var tr: Vector2 = n.pos + Vector2(bh, -bh)
		var br: Vector2 = n.pos + Vector2(bh, bh)
		var bl: Vector2 = n.pos + Vector2(-bh, bh)
		draw_rect(Rect2(tl, Vector2(bh * 2.0, bh * 2.0)), Color(GOLD, 0.14))
		draw_line(tl, tr, bcol, 0.28)
		draw_line(tr, br, bcol, 0.28)
		draw_line(br, bl, bcol, 0.28)
		draw_line(bl, tl, bcol, 0.28)
		draw_line(tl, br, bcol, 0.24)
		draw_line(tr, bl, bcol, 0.24)

	# Calm Drivers: sky-blue painted curb corner highlights + flat NE corner clock-dial stencil
	if n.patience > 0.0 and not n.is_link_secondary:
		var pcol := Color("5c9ead")
		for k in 4:
			var a0 := k * (PI * 0.5) + 0.16
			draw_arc(n.pos, n.half * 1.16, a0, a0 + 0.78, 8, Color(pcol, 0.78), 0.36)
		var cp: Vector2 = n.pos + Vector2(n.half + 3.2, -n.half - 3.6)
		draw_circle(cp, 1.25, Color(pcol, 0.94))
		draw_arc(cp, 0.80, 0.0, TAU, 16, Color.WHITE, 0.22)
		draw_line(cp, cp + Vector2(0.0, -0.52), Color.WHITE, 0.22)
		draw_line(cp, cp + Vector2(0.40, 0.0), Color.WHITE, 0.22)

	# Siren Preempt: flat painted blue-and-white medical cross (+) stencil on intersection asphalt
	if n.siren_override:
		var sc: Vector2 = n.pos
		draw_circle(sc, 1.48, Color("3d8bff", 0.92))
		draw_arc(sc, 1.48, 0.0, TAU, 20, Color(1, 1, 1, 0.85), 0.16)
		draw_rect(Rect2(sc.x - 0.28, sc.y - 0.86, 0.56, 1.72), Color.WHITE)
		draw_rect(Rect2(sc.x - 0.86, sc.y - 0.28, 1.72, 0.56), Color.WHITE)

	# All-red clearing indicator in the center when waiting for box cars to exit
	if clearing:
		var pulse := 0.55 + 0.45 * sin(_clock * 14.0)
		draw_circle(n.pos, n.half * 0.32, Color(GOLD, 0.35 + 0.25 * pulse))

	for arm in n.arms:
		if arm.one_way == 1 or arm.is_median or arm.in_lane == null or arm.in_lane.one_way_closed or arm.in_lane.is_median_bridge:
			continue
		var is_green: bool = light.is_green(arm.index)
		var is_amber: bool = clearing and light.phases[light.current].has(arm.index)
		var col := MINT if is_green else (GOLD if is_amber else CORAL)
		var side: Vector2 = Geo.right_of(-arm.dir)
		var bar_half: float = n.lane_width * (0.48 if arm.one_way != 0 else 0.44)
		var a: Vector2 = arm.in_point + side * bar_half
		var b: Vector2 = arm.in_point - side * bar_half
		draw_line(a, b, col, 0.66 if not is_green else 0.5)

		# Slip Lane (right_on_red): sampled dead-center on the actual incoming lane (follows curves!)
		if n.right_on_red and arm.one_way == 0 and arm.in_lane != null and arm.in_lane.length >= 4.0:
			var in_l = arm.in_lane
			var p_tail: Dictionary = in_l.pose_at(maxf(0.0, in_l.length - 6.4))
			var p_mid: Dictionary = in_l.pose_at(maxf(0.2, in_l.length - 4.7))
			var p_tip: Dictionary = in_l.pose_at(maxf(0.5, in_l.length - 3.4))
			var fwd: Vector2 = p_tip.heading
			var rt_mid: Vector2 = Geo.right_of(p_mid.heading)
			var p_rt: Vector2 = p_mid.pos + rt_mid * 1.10 + p_mid.heading * 0.45
			var acol := Color(0.95, 1.0, 0.96, 0.88)
			draw_line(p_tail.pos, p_mid.pos, acol, 0.30)
			draw_line(p_mid.pos, p_tip.pos, acol, 0.30)
			# Straight arrow head aligned to lane heading
			var tip_r: Vector2 = Geo.right_of(fwd)
			draw_line(p_tip.pos, p_tip.pos - fwd * 0.62 - tip_r * 0.42, acol, 0.26)
			draw_line(p_tip.pos, p_tip.pos - fwd * 0.62 + tip_r * 0.42, acol, 0.26)
			# Right-turn branch arrow
			draw_line(p_mid.pos, p_rt, MINT.lightened(0.18), 0.30)
			var rd: Vector2 = (p_rt - p_mid.pos).normalized()
			var rn: Vector2 = Geo.right_of(rd)
			draw_line(p_rt, p_rt - rd * 0.52 + rn * 0.36, MINT.lightened(0.18), 0.24)
			draw_line(p_rt, p_rt - rd * 0.52 - rn * 0.36, MINT.lightened(0.18), 0.24)


## Upright miniature 3-bulb traffic-light housings on the right shoulder of each incoming lane.
func _draw_signal_fixtures(n) -> void:
	if n.control != 0 or n.construction > 0 or not n.is_tappable():
		return
	var light = n.light
	var clearing: bool = light.state == TrafficLight.State.CLEARING

	var fixtures: Array = []
	for arm in n.arms:
		if arm.one_way == 1 or arm.is_median or arm.in_lane == null or arm.in_lane.one_way_closed or arm.in_lane.is_median_bridge:
			continue
		var is_green: bool = light.is_green(arm.index)
		var is_amber: bool = clearing and light.phases[light.current].has(arm.index)
		var key := "%d:%d" % [n.id, arm.index]
		var glow: Vector3 = _bulb_glow.get(key, Vector3(0.0 if (is_green or is_amber) else 1.0, 1.0 if is_amber else 0.0, 1.0 if is_green else 0.0))
		var side: Vector2 = Geo.right_of(-arm.dir)
		var sh_off: float = n.lane_width * (0.36 if arm.one_way != 0 else 0.5) + 1.38
		var hc: Vector2 = arm.in_point + side * sh_off + arm.dir * 1.92
		var mount: Vector2 = arm.in_point + side * (n.lane_width * (0.48 if arm.one_way != 0 else 0.44)) + arm.dir * 0.35
		fixtures.append({"hc": hc, "mount": mount, "glow": glow, "arm_dir": arm.dir})

	# Pairwise separation pass so tight narrow+two-way corners never stack upright 3-bulb heads
	var min_x := 2.4
	var min_y := 4.55
	for _pass in 4:
		var moved := false
		for i in fixtures.size():
			for j in range(i + 1, fixtures.size()):
				var a: Dictionary = fixtures[i]
				var b: Dictionary = fixtures[j]
				var d: Vector2 = b.hc - a.hc
				if absf(d.x) < min_x and absf(d.y) < min_y:
					if d.length_squared() < 0.001:
						d = Vector2(0.0, 1.0)
					var ox: float = min_x - absf(d.x)
					var oy: float = min_y - absf(d.y)
					var push: Vector2
					if ox <= oy:
						push = Vector2((1.0 if d.x >= 0.0 else -1.0) * ox * 0.52, 0.0)
					else:
						push = Vector2(0.0, (1.0 if d.y >= 0.0 else -1.0) * oy * 0.52)
					a.hc = a.hc - push
					b.hc = b.hc + push
					moved = true
		if not moved:
			break

	for f in fixtures:
		# Subtle dark curb mounting arm tying the signal head to its stop line shoulder
		draw_line(f.mount, f.hc, Color(DIAL_BG, 0.55), 0.34)
		_draw_traffic_light_head(f.hc, f.glow)
		if n.right_on_red:
			# Tiny glowing green right-turn indicator badge on lower-right side of housing
			var rc: Vector2 = f.hc + Vector2(1.06, 1.06)
			draw_circle(rc, 0.44, DIAL_BG)
			draw_circle(rc, 0.30, Color("34d97c"))


func _draw_pill(c: Vector2, hw: float, cap_y: float, col: Color) -> void:
	draw_rect(Rect2(c.x - hw, c.y - cap_y, hw * 2.0, cap_y * 2.0), col)
	draw_circle(Vector2(c.x, c.y - cap_y), hw, col)
	draw_circle(Vector2(c.x, c.y + cap_y), hw, col)


func _draw_traffic_light_head(c: Vector2, glow: Vector3) -> void:
	var hw := 0.84
	var cap_y := 1.12
	# Soft drop shadow (crisp pill)
	_draw_pill(c + Vector2(0.24, 0.3), hw, cap_y, Color(0, 0, 0, 0.24))
	# Rounded dark housing with crisp cream rim
	_draw_pill(c, hw + 0.18, cap_y, DIAL_RIM)
	_draw_pill(c, hw, cap_y, DIAL_BG)
	# 3 stacked bulbs: Red (top), Amber (mid), Green (bottom) with smooth LED crossfades
	var red_pos := c + Vector2(0, -1.06)
	var amb_pos := c
	var grn_pos := c + Vector2(0, 1.06)

	var red_on := Color("ff4747")
	var amb_on := Color("ffc933")
	var grn_on := Color("34d97c")
	var red_off := Color("4f2929")
	var amb_off := Color("524426")
	var grn_off := Color("234a35")

	if glow.x > 0.04:
		draw_circle(red_pos, 0.84, Color(red_on, 0.32 * glow.x))
	if glow.y > 0.04:
		draw_circle(amb_pos, 0.84, Color(amb_on, 0.36 * glow.y))
	if glow.z > 0.04:
		draw_circle(grn_pos, 0.84, Color(grn_on, 0.34 * glow.z))

	draw_circle(red_pos, 0.45, red_off.lerp(red_on, glow.x))
	draw_circle(amb_pos, 0.45, amb_off.lerp(amb_on, glow.y))
	draw_circle(grn_pos, 0.45, grn_off.lerp(grn_on, glow.z))


## Calm urgency feedback drawn above cars: silent by default until a car waits > 30% of its limit.
func _draw_signal_urgency(n) -> void:
	if n.control != 0 or n.construction > 0 or not n.is_tappable():
		return
	var worst := 0.0
	for arm in n.arms:
		var lane = arm.in_lane
		if lane != null and not lane.cars.is_empty():
			worst = maxf(worst, lane.cars[0].wait_time)
	var k: float = clampf(worst / maxf(world.wait_limit(n.patience), 0.1), 0.0, 1.0)
	if k > 0.30:
		var breathe := 1.0 + (0.06 * sin(_clock * 11.0) if k > 0.72 else 0.0)
		var col := GOLD.lerp(CORAL, clampf((k - 0.30) / 0.70, 0.0, 1.0))
		draw_arc(n.pos, n.half * 0.92 * breathe, -PI / 2.0, -PI / 2.0 + TAU * k, 32, col, 0.52)
	# Small calm cream queue pill beside any closed arm with 2+ waiting cars
	for arm in n.arms:
		var lane = arm.in_lane
		if lane == null or lane.cars.size() < 2:
			continue
		var queued := 0
		for c in lane.cars:
			if c.wait_time > 1.2:
				queued += 1
		if queued >= 2:
			var side: Vector2 = Geo.right_of(-arm.dir)
			var p: Vector2 = arm.in_point + side * (n.lane_width / 2.0 + 1.85) - arm.dir * 0.5
			draw_circle(p, 1.15, DIAL_RIM)
			var size := maxi(10, int(1.55 * _cam.ppu))
			draw_set_transform(_cam.offset + p * _cam.ppu, 0.0, Vector2.ONE)
			draw_string(_font, Vector2(-40, size * 0.36), str(queued), HORIZONTAL_ALIGNMENT_CENTER, 80, size, DIAL_BG)
			draw_set_transform(_cam.offset, 0.0, Vector2(_cam.ppu, _cam.ppu))


## Persistent bobbing upgrade tokens dropped on the meadow for players to tap when ready.
func _draw_pickups() -> void:
	for p in pickups:
		var age := float(p.get("age", 0.0))
		var bob := sin(_clock * 3.6 + float(p.get("id", 0)) * 1.3) * 0.55
		var pos: Vector2 = p.pos + Vector2(0, bob)
		var bargain: bool = bool(p.get("bargain", false))
		var rim_col := CORAL if bargain else MINT
		var pop := clampf(age / 0.25, 0.25, 1.0)
		var r := 3.0 * pop
		# Ground shadow stays on meadow
		draw_circle(p.pos + Vector2(0.25, 0.8), 2.5 * pop, Color(0, 0, 0, 0.2))
		# Single clean soft halo (no distracting pulsing double rings)
		draw_circle(pos, r + 1.05, Color(GOLD, 0.22))
		# Outer rim + cream disc
		draw_circle(pos, r + 0.38, INK)
		draw_circle(pos, r, rim_col)
		draw_circle(pos, r - 0.52, Color("faf7f0"))
		# Crisp gold plus / upgrade emblem
		var arm_l := 1.25 * pop
		draw_line(pos + Vector2(-arm_l, 0), pos + Vector2(arm_l, 0), GOLD.darkened(0.08), 0.62, true)
		draw_line(pos + Vector2(0, -arm_l), pos + Vector2(0, arm_l), GOLD.darkened(0.08), 0.62, true)
		if bargain:
			# Small warning dot at top-right showing it carries a Curse trade-off
			var dot := pos + Vector2(r * 0.72, -r * 0.72)
			draw_circle(dot, 0.92 * pop, INK)
			draw_circle(dot, 0.64 * pop, CORAL)


func _draw_highlights() -> void:
	if highlight.is_empty():
		return
	var kind: String = highlight.kind
	var pulse := 0.5 + 0.5 * sin(_clock * 7.0)
	for id in highlight.ids:
		var hot: bool = id == highlight.get("hover", -1)
		var col := Color(1, 0.95, 0.35, 0.65 + 0.35 * pulse) if not hot else Color(0.35, 1.0, 0.52, 1.0)
		var w := 0.65 if not hot else 1.1
		match kind:
			"intersection":
				var hn = world.intersections[id]
				if hn.linked_partner != null:
					draw_arc(hn.link_center(), hn.pos.distance_to(hn.linked_partner.pos) * 0.5 + hn.half * 2.0, 0.0, TAU, 44, col, w)
				else:
					draw_arc(hn.pos, hn.half * 2.15, 0.0, TAU, 36, col, w)
			"house":
				draw_arc(target_pos(kind, id), 4.4, 0.0, TAU, 32, col, w)
			"road":
				var r = world.roads[id]
				for l in r.get("lanes", [r.lane_ab]):
					if l == null or l.one_way_closed:
						continue
					var lpts: PackedVector2Array = l.path.points if l.path != null else PackedVector2Array([l.start, l.end])
					draw_polyline(lpts, Color(col.r, col.g, col.b, 0.42 if not hot else 0.7), world.tuning.box_size * 0.5 + 1.8, true)


func _draw_build() -> void:
	for i in build_links.size():
		var c: Dictionary = build_links[i]
		var a: Vector2 = world.intersections[c.a].pos
		var hot: bool = i == build_link_hover
		var pulse := 0.5 + 0.5 * sin(_clock * 5.0)
		var col := Color(0.35, 1.0, 0.55, 0.95) if hot else Color(1.0, 0.94, 0.4, 0.42 + 0.3 * pulse)
		if c.kind == "loop" and c.has("pts"):
			draw_polyline(c.pts, Color(col.r, col.g, col.b, col.a * 0.62), world.tuning.box_size * (0.56 if hot else 0.42), true)
		else:
			var end: Vector2 = world.intersections[c.b].pos if c.kind == "link" else a + Vector2.from_angle(deg_to_rad(c.angle)) * world.tuning.stub_length
			draw_line(a, end, Color(col.r, col.g, col.b, col.a * 0.58), world.tuning.box_size * (0.9 if hot else 0.6))
		draw_circle(c.mid, 2.9, INK)
		draw_circle(c.mid, 2.4, col)
		draw_line(c.mid + Vector2(-1.15, 0), c.mid + Vector2(1.15, 0), INK, 0.55)
		draw_line(c.mid + Vector2(0, -1.15), c.mid + Vector2(0, 1.15), INK, 0.55)
