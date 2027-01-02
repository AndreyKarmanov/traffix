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

const MARGIN := 2.5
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
var _bulb_glow: Dictionary = {} # node_id * 256 + arm_index -> Vector3(red, amber, green) smooth LED glow
var _wait_ring_cd: Dictionary = {} # car.id -> seconds until next expanding notification ring
var _active_arms_buf: Array = [] # reused scratch buffer for active incoming arms
var _font: Font
var _clock := 0.0
var _steam_timer := 0.0
var last_process_ms := 0.0
var last_draw_ms := 0.0


static func _glow_key(node_id: int, arm_index: int) -> int:
	return node_id * 256 + arm_index


static func _is_active_in_arm(arm) -> bool:
	return arm.one_way != 1 and not arm.is_median and arm.in_lane != null and not arm.in_lane.one_way_closed and not arm.in_lane.is_median_bridge


func debug_stats() -> Dictionary:
	return {
		"ground_cars": _cars.last_ground_count,
		"bridge_cars": _cars.last_bridge_count,
		"parking_anims": _cars.parking_count(),
		"bevel_cache": _cars.bevel_cache_size(),
		"particles": _particles.active_count(),
		"road_rebuilds": _env.road_rebuild_count,
		"building_rebuilds": _env.building_rebuild_count,
		"scenery_rebuilds": _env.scenery_rebuild_count,
		"road_rebuild_ms": _env.last_road_rebuild_ms,
		"process_ms": last_process_ms,
		"draw_ms": last_draw_ms,
		"ppu": _cam.ppu,
	}

const MINT := Color("34b87a")
const CORAL := Color("e05a4f")
const GOLD := Color("e8a838")
const DIAL_BG := Color("2f3540")
const DIAL_RIM := Color("f2efe6")

enum SignalStyle { CLASSIC, COMPASS, GATES, CURB_RAILS, SHAPE_PODS, SHIELD_RING, GANTRIES }
const SIGNAL_STYLE_NAMES := [
	"Classic 3-Bulb",
	"Center Compass",
	"Boom Gates",
	"Curb Rails",
	"Shape Pods",
	"Shield Ring",
	"Light Gantries",
]

var signal_style: int = SignalStyle.GATES


func _ready() -> void:
	_font = load("res://assets/fonts/NotoSans-Bold.ttf")
	if _font == null:
		_font = ThemeDB.fallback_font


func _compute_bounds(snap: bool = false) -> void:
	if world == null or world.intersections.is_empty():
		return
	# Tighter intersection-focused framing: frame tappable junctions, interior connecting roads/loops,
	# and Parking Lots; let outer exit stubs and far houses bleed freely off-screen so lights stay big!
	var seed_pos: Vector2 = world.intersections[0].pos
	var has_tappable: bool = false
	var rect := Rect2(seed_pos, Vector2.ZERO)
	for n in world.intersections:
		if n.is_tappable():
			if not has_tappable:
				seed_pos = n.pos
				rect = Rect2(seed_pos, Vector2.ZERO)
				has_tappable = true
			rect = rect.expand(n.pos + Vector2(-10.5, -10.5)).expand(n.pos + Vector2(10.5, 10.5))
	for r in world.roads:
		if r.b != null:
			for l in r.get("lanes", [r.lane_ab]):
				if l == null or l.one_way_closed:
					continue
				if l.path != null:
					for pt in l.path.points:
						rect = rect.expand(pt + Vector2(-3.2, -3.2)).expand(pt + Vector2(3.2, 3.2))
				else:
					rect = rect.expand(l.start).expand(l.end)
	for h in world.houses:
		if h.is_parking_lot():
			var hc := Geometry.house_center(h, world.tuning)
			rect = rect.expand(hc + Vector2(-4.8, -4.8)).expand(hc + Vector2(4.8, 4.8))
	for pf in world.park_features:
		var fp: Vector2 = pf.pos
		var fr: float = maxf(float(pf.get("rx", 2.5)), float(pf.get("ry", 2.5))) + 2.4
		rect = rect.expand(fp + Vector2(-fr, -fr)).expand(fp + Vector2(fr, fr))
	var c := rect.get_center()
	var w := maxf(rect.size.x, 50.0)
	var h := maxf(rect.size.y, 78.0)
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
	var proc_t0: int = Time.get_ticks_usec()
	var area := view_rect if view_rect.size.x > 0.0 else Rect2(Vector2.ZERO, get_viewport_rect().size)
	_cam.update(delta, area)
	_env.update(delta)
	_particles.update(delta)
	_cars.update(delta)
	_clock += delta
	# Smooth 3-bulb LED crossfades (integer keys, zero string allocs)
	var fade_k: float = 1.0 - exp(-18.0 * delta)
	for n in world.intersections:
		if n.control != 0 or not n.is_tappable():
			continue
		var clearing: bool = n.light.state == TrafficLight.State.CLEARING
		for arm in n.arms:
			if arm.one_way == 1 or arm.is_median:
				continue
			var key: int = _glow_key(n.id, arm.index)
			var is_g: bool = n.light.is_green(arm.index)
			var is_a: bool = clearing and n.light.phases[n.light.current].has(arm.index)
			var tgt := Vector3(0.0 if (is_g or is_a) else 1.0, 1.0 if is_a else 0.0, 1.0 if is_g else 0.0)
			if not _bulb_glow.has(key):
				_bulb_glow[key] = tgt
			else:
				_bulb_glow[key] = (_bulb_glow[key] as Vector3).lerp(tgt, fade_k)

	# Single combined pass for waiting-car notification rings (70%+) and steam puffs (72%+)
	_steam_timer -= delta
	var do_steam: bool = _steam_timer <= 0.0
	if do_steam:
		_steam_timer = 0.28
	for lane in world.lanes:
		if lane.cars.is_empty():
			continue
		var bonus: float = lane.to_node.patience if lane.to_node != null else 0.0
		var lim: float = maxf(world.wait_limit(bonus), 0.1)
		var ring_thresh: float = lim * 0.70
		var steam_thresh: float = lim * 0.72
		for car in lane.cars:
			if car.stopped and not car.urgent and not car.delivery and not car.crashed:
				if car.wait_time >= ring_thresh:
					var cpos: Vector2 = car.cur_pos if car.has_pose else Geometry.car_pose(car, world.tuning).pos
					var cd: float = float(_wait_ring_cd.get(car.id, 0.0)) - delta
					if cd <= 0.0:
						var is_crit: bool = car.wait_time >= lim * 0.85
						_particles.spawn_wait_ring(cpos, CORAL if is_crit else GOLD, is_crit)
						cd = 0.72 if is_crit else 1.15
					_wait_ring_cd[car.id] = cd
					if do_steam and car.wait_time > steam_thresh:
						_particles.spawn_steam(cpos + Vector2(0, -1.2))
				elif _wait_ring_cd.has(car.id):
					_wait_ring_cd.erase(car.id)
			elif _wait_ring_cd.has(car.id):
				_wait_ring_cd.erase(car.id)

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
	last_process_ms = float(Time.get_ticks_usec() - proc_t0) / 1000.0
	queue_redraw()


func _draw() -> void:
	if world == null:
		return
	var draw_t0: int = Time.get_ticks_usec()
	_env.ensure_meshes(world)
	var screen_rect := Rect2(Vector2.ZERO, get_viewport_rect().size)
	_env.draw_ground(self, screen_rect, world, _cam.offset, _cam.ppu, wave)
	_env.draw_trees(self, _clock)
	_env.draw_ground_roads(self, world, _clock)
	_particles.draw_scorches(self)
	_env.draw_houses(self, world, _clock, _cam.offset, _cam.ppu, _cars)
	for n in world.intersections:
		_draw_controls(n)
	# Upgrade road markings + under-car signal cues
	for n in world.intersections:
		_draw_upgrade_markings(n)
		_draw_signal_under(n)
	# Ground-level vehicles (slide cleanly underneath bridges!)
	_cars.draw_ground_cars(self, world, _clock, _cam.offset, _cam.ppu)
	# Elevated bridge decks, cast shadows, and parapet rails
	_env.draw_bridge_roads(self, world)
	# Elevated vehicles riding cleanly ON TOP of bridges
	_cars.draw_bridge_cars(self, world, _clock, _cam.offset, _cam.ppu)
	# Over-car traffic signal representations (never occluded by car pile-ups!)
	for n in world.intersections:
		_draw_signal_over(n)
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
	last_draw_ms = float(Time.get_ticks_usec() - draw_t0) / 1000.0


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


## Snap smooth LED glow dictionary directly to current sim state (useful for deterministic captures).
func snap_signal_glow() -> void:
	_bulb_glow.clear()
	if world == null:
		return
	for n in world.intersections:
		if n.control != 0 or not n.is_tappable():
			continue
		var clearing: bool = n.light.state == TrafficLight.State.CLEARING
		for arm in n.arms:
			if arm.one_way == 1 or arm.is_median:
				continue
			var key: int = _glow_key(n.id, arm.index)
			var is_g: bool = n.light.is_green(arm.index)
			var is_a: bool = clearing and n.light.phases[n.light.current].has(arm.index)
			_bulb_glow[key] = Vector3(0.0 if (is_g or is_a) else 1.0, 1.0 if is_a else 0.0, 1.0 if is_g else 0.0)


func _arm_glow(n, arm) -> Vector3:
	var light = n.light
	var clearing: bool = light.state == TrafficLight.State.CLEARING
	var is_green: bool = light.is_green(arm.index)
	var is_amber: bool = clearing and light.phases[light.current].has(arm.index)
	var key: int = _glow_key(n.id, arm.index)
	var fallback := Vector3(0.0 if (is_green or is_amber) else 1.0, 1.0 if is_amber else 0.0, 1.0 if is_green else 0.0)
	return _bulb_glow.get(key, fallback) as Vector3


func _active_in_arms(n) -> Array:
	_active_arms_buf.clear()
	for arm in n.arms:
		if _is_active_in_arm(arm):
			_active_arms_buf.append(arm)
	return _active_arms_buf


## Real-world painted upgrade road markings (drawn under cars, independent of signal style).
func _draw_upgrade_markings(n) -> void:
	if n.control != 0 or n.construction > 0 or not n.is_tappable():
		return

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

	# Slip Lane (right_on_red): sampled dead-center on the actual incoming lane (follows curves!)
	if n.right_on_red:
		for arm in _active_in_arms(n):
			if arm.one_way == 0 and arm.in_lane != null and arm.in_lane.length >= 4.0:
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
				var tip_r: Vector2 = Geo.right_of(fwd)
				draw_line(p_tip.pos, p_tip.pos - fwd * 0.62 - tip_r * 0.42, acol, 0.26)
				draw_line(p_tip.pos, p_tip.pos - fwd * 0.62 + tip_r * 0.42, acol, 0.26)
				draw_line(p_mid.pos, p_rt, MINT.lightened(0.18), 0.30)
				var rd: Vector2 = (p_rt - p_mid.pos).normalized()
				var rn: Vector2 = Geo.right_of(rd)
				draw_line(p_rt, p_rt - rd * 0.52 + rn * 0.36, MINT.lightened(0.18), 0.24)
				draw_line(p_rt, p_rt - rd * 0.52 - rn * 0.36, MINT.lightened(0.18), 0.24)


## Under-car signal layer dispatched by signal_style.
func _draw_signal_under(n) -> void:
	if n.control != 0 or n.construction > 0 or not n.is_tappable():
		return
	match signal_style:
		SignalStyle.CLASSIC:
			_draw_signal_bars_classic(n)
		SignalStyle.CURB_RAILS:
			_draw_signal_under_curb_rails(n)
		SignalStyle.GANTRIES:
			_draw_signal_under_neutral(n)
			_draw_gantry_shadows(n)
		_:
			_draw_signal_under_neutral(n)


## Over-car signal layer dispatched by signal_style (never occluded by car pile-ups).
func _draw_signal_over(n) -> void:
	if n.control != 0 or n.construction > 0 or not n.is_tappable():
		return
	match signal_style:
		SignalStyle.CLASSIC:
			_draw_signal_fixtures_classic(n)
		SignalStyle.COMPASS:
			_draw_signal_compass(n)
		SignalStyle.GATES:
			_draw_signal_gates(n)
		SignalStyle.CURB_RAILS:
			if n.light.state == TrafficLight.State.CLEARING:
				var pulse := 0.55 + 0.45 * sin(_clock * 14.0)
				draw_circle(n.pos, n.half * 0.30, Color(GOLD, 0.35 + 0.28 * pulse))
		SignalStyle.SHAPE_PODS:
			_draw_signal_shape_pods(n)
		SignalStyle.SHIELD_RING:
			_draw_signal_shield_ring(n)
		SignalStyle.GANTRIES:
			_draw_signal_gantries(n)


func _draw_signal_under_neutral(n) -> void:
	var col := Color(1.0, 1.0, 1.0, 0.34)
	for arm in _active_in_arms(n):
		var stop_pt: Vector2 = arm.in_point + arm.dir * world.tuning.stop_offset
		var side: Vector2 = Geo.right_of(-arm.dir)
		if arm.in_lane != null:
			var stop_s: float = world.stop_line_s(arm.in_lane)
			var pose: Dictionary = arm.in_lane.pose_at(stop_s)
			stop_pt = pose.pos
			side = Geo.right_of(pose.heading)
		var bar_half: float = n.lane_width * (0.48 if arm.one_way != 0 else 0.44)
		draw_line(stop_pt + side * bar_half, stop_pt - side * bar_half, col, 0.22)


func _draw_signal_bars_classic(n) -> void:
	var light = n.light
	var clearing: bool = light.state == TrafficLight.State.CLEARING
	if clearing:
		var pulse := 0.55 + 0.45 * sin(_clock * 14.0)
		draw_circle(n.pos, n.half * 0.32, Color(GOLD, 0.35 + 0.25 * pulse))
	for arm in _active_in_arms(n):
		var is_green: bool = light.is_green(arm.index)
		var is_amber: bool = clearing and light.phases[light.current].has(arm.index)
		var col := MINT if is_green else (GOLD if is_amber else CORAL)
		var side: Vector2 = Geo.right_of(-arm.dir)
		var bar_half: float = n.lane_width * (0.48 if arm.one_way != 0 else 0.44)
		var a: Vector2 = arm.in_point + side * bar_half
		var b: Vector2 = arm.in_point - side * bar_half
		draw_line(a, b, col, 0.50 if not is_green else 0.38)


## Curb Rails: glowing edge light strips running along the outside curbs of each approach.
## Zero corner fixtures and cars never cover the outer curb rails.
func _draw_signal_under_curb_rails(n) -> void:
	var light = n.light
	var clearing: bool = light.state == TrafficLight.State.CLEARING
	if clearing:
		var pulse := 0.55 + 0.45 * sin(_clock * 14.0)
		draw_circle(n.pos, n.half * 0.52, Color(GOLD, 0.16 + 0.16 * pulse))
	for arm in _active_in_arms(n):
		var in_l = arm.in_lane
		var glow: Vector3 = _arm_glow(n, arm)
		var is_green: bool = glow.z >= maxf(glow.x, glow.y)
		var is_amber: bool = glow.y > 0.25
		var col: Color = MINT if is_green else (GOLD if is_amber else CORAL)
		var rail_len: float = minf(5.2, maxf(1.6, in_l.length - 0.6))
		var s_end: float = in_l.length
		var s_start: float = maxf(0.0, s_end - rail_len)
		var step: float = 0.65
		var sides: Array = [1.0, -1.0] if arm.one_way != 0 else [1.0]
		var edge_off: float = n.lane_width * 0.5 + 0.16

		for sd in sides:
			var pts := PackedVector2Array()
			var s: float = maxf(0.0, s_end - minf(6.4, maxf(1.8, in_l.length - 0.6)))
			while s < s_end - 0.05:
				var pose: Dictionary = in_l.pose_at(s)
				var rgt: Vector2 = Geo.right_of(pose.heading)
				pts.append(pose.pos + rgt * (edge_off * float(sd)))
				s += step
			var p_end: Dictionary = in_l.pose_at(s_end)
			var r_end: Vector2 = Geo.right_of(p_end.heading)
			pts.append(p_end.pos + r_end * (edge_off * float(sd)))
			if pts.size() >= 2:
				if is_green:
					draw_polyline(pts, DIAL_BG, 0.56, true)
					draw_polyline(pts, col, 0.34, true)
				else:
					draw_polyline(pts, DIAL_BG, 0.72, true)
					draw_polyline(pts, col, 0.48, true)

		var side: Vector2 = Geo.right_of(-arm.dir)
		var bar_half: float = n.lane_width * (0.48 if arm.one_way != 0 else 0.44)
		if is_green:
			# Neutral hairline stop line + 2 crisp mint chevrons along open approach
			draw_line(arm.in_point + side * bar_half, arm.in_point - side * bar_half, Color(1.0, 1.0, 1.0, 0.24), 0.20)
			for off_d in [1.4, 3.0]:
				if in_l.length > off_d + 0.5:
					var cp: Dictionary = in_l.pose_at(in_l.length - off_d)
					var ch: Vector2 = cp.heading
					var cr: Vector2 = Geo.right_of(ch)
					var tip: Vector2 = cp.pos + ch * 0.42
					draw_line(tip - ch * 0.55 - cr * 0.52, tip, Color(MINT, 0.78), 0.24, true)
					draw_line(tip - ch * 0.55 + cr * 0.52, tip, Color(MINT, 0.78), 0.24, true)
		else:
			# Forward-shifted crisp solid coral/gold lip bar with subtle dark casing
			var lip: Vector2 = arm.in_point - arm.dir * 0.20
			draw_line(lip + side * bar_half, lip - side * bar_half, DIAL_BG, 0.68)
			draw_line(lip + side * bar_half, lip - side * bar_half, col, 0.44)


func _draw_gantry_shadows(n) -> void:
	var sh_off := Vector2(0.45, 0.65)
	for arm in _active_in_arms(n):
		var side: Vector2 = Geo.right_of(-arm.dir)
		var center: Vector2 = arm.in_point + arm.dir * 0.48 + sh_off
		var half_span: float = n.lane_width * (0.56 if arm.one_way != 0 else 0.52)
		draw_line(center - side * half_span, center + side * half_span, Color(0, 0, 0, 0.16), 0.72, true)


## Upright miniature 3-bulb traffic-light housings on the right shoulder of each incoming lane.
func _draw_signal_fixtures_classic(n) -> void:
	var light = n.light
	var clearing: bool = light.state == TrafficLight.State.CLEARING

	var fixtures: Array = []
	for arm in _active_in_arms(n):
		var glow: Vector3 = _arm_glow(n, arm)
		var side: Vector2 = Geo.right_of(-arm.dir)
		var sh_off: float = n.lane_width * (0.36 if arm.one_way != 0 else 0.5) + 1.08
		var hc: Vector2 = arm.in_point + side * sh_off + arm.dir * 1.56
		var mount: Vector2 = arm.in_point + side * (n.lane_width * (0.48 if arm.one_way != 0 else 0.44)) + arm.dir * 0.25
		fixtures.append({"hc": hc, "mount": mount, "glow": glow, "arm_dir": arm.dir})

	# Pairwise separation pass so tight narrow+two-way corners never stack upright 3-bulb heads
	var min_x := 1.95
	var min_y := 3.65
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
		draw_line(f.mount, f.hc, Color(DIAL_BG, 0.55), 0.34)
		_draw_traffic_light_head(f.hc, f.glow)
		if n.right_on_red:
			var rc: Vector2 = f.hc + Vector2(1.06, 1.06)
			draw_circle(rc, 0.44, DIAL_BG)
			draw_circle(rc, 0.30, Color("34d97c"))


## Center Compass: one unified rotary medallion at the center of each intersection.
## Linked divided boulevards share a single medallion at link_center().
func _draw_signal_compass(n) -> void:
	if n.is_link_secondary:
		return
	var is_linked: bool = (n.linked_partner != null)
	var c: Vector2 = n.link_center() if is_linked else n.pos
	var r: float = 2.02 if is_linked else 1.66
	var clearing: bool = n.light.state == TrafficLight.State.CLEARING

	if is_linked:
		draw_line(n.pos, n.linked_partner.pos, Color(DIAL_BG, 0.55), 0.48)
		draw_circle(n.pos, 0.52, Color(DIAL_BG, 0.72))
		draw_circle(n.linked_partner.pos, 0.52, Color(DIAL_BG, 0.72))

	# Drop shadow, cream rim, dark slate dial, subtle inner guide ring
	draw_circle(c + Vector2(0.24, 0.34), r + 0.24, Color(0, 0, 0, 0.22))
	draw_circle(c, r + 0.24, DIAL_RIM)
	draw_circle(c, r, DIAL_BG)
	draw_arc(c, r - 0.26, 0.0, TAU, 28, Color(1, 1, 1, 0.14), 0.14)

	var entries: Array = []
	for arm in n.arms:
		if _is_active_in_arm(arm):
			entries.append({"node": n, "arm": arm})
	if is_linked:
		for arm in n.linked_partner.arms:
			if _is_active_in_arm(arm):
				entries.append({"node": n.linked_partner, "arm": arm})

	var any_green := false
	var any_amber := false
	for e in entries:
		var en = e.node
		var arm = e.arm
		var glow: Vector3 = _arm_glow(en, arm)
		var d: Vector2 = arm.dir
		var ang: float = d.angle()
		if glow.x > 0.06:
			var rcol := Color(CORAL, clampf(glow.x, 0.0, 1.0))
			draw_arc(c, r - 0.14, ang - 0.40, ang + 0.40, 12, rcol, 0.50)
			draw_circle(c + d * (r + 0.04), 0.22, Color(CORAL, clampf(glow.x, 0.0, 1.0)))
		if glow.y > 0.06:
			any_amber = true
			var pulse := 0.78 + 0.22 * sin(_clock * 14.0)
			var acol := Color(GOLD, clampf(glow.y * pulse, 0.0, 1.0))
			var tip_a: Vector2 = c + d * (r - 0.28)
			draw_line(c, tip_a, acol, 0.56, true)
			draw_circle(tip_a, 0.28, acol)
		if glow.z > 0.06:
			any_green = true
			var gcol := Color(MINT, clampf(glow.z, 0.0, 1.0))
			var tip_g: Vector2 = c + d * (r - 0.24)
			draw_line(c, tip_g, gcol, 0.62, true)
			draw_circle(tip_g, 0.31, gcol)
			var rgt: Vector2 = Geo.right_of(d)
			var tri := PackedVector2Array([
				c + d * (r + 0.42),
				c + d * (r - 0.06) + rgt * 0.44,
				c + d * (r - 0.06) - rgt * 0.44,
			])
			draw_colored_polygon(tri, gcol)

	if clearing or any_amber:
		var pulse := 0.65 + 0.35 * sin(_clock * 14.0)
		draw_arc(c, r - 0.58, 0.0, TAU, 24, Color(GOLD, 0.65 * pulse), 0.22)
		draw_circle(c, 0.44, GOLD)
	elif any_green:
		draw_circle(c, 0.46, MINT)
	else:
		draw_circle(c, 0.38, DIAL_RIM)

	if n.right_on_red:
		var rc: Vector2 = c + Vector2(r * 0.82, -r * 0.82)
		draw_circle(rc, 0.50, DIAL_RIM)
		draw_circle(rc, 0.36, MINT)


## Boom Gates: physical striped railroad-style crossing barriers across red approaches
## that fold back smoothly onto the right shoulder when green.
func _draw_signal_gates(n) -> void:
	for arm in _active_in_arms(n):
		var glow: Vector3 = _arm_glow(n, arm)
		var in_dir: Vector2 = -arm.dir
		var side: Vector2 = Geo.right_of(in_dir)
		var lane_w: float = n.lane_width * (0.96 if arm.one_way != 0 else 0.88)
		var pivot: Vector2 = arm.in_point + side * (lane_w * 0.5 + 0.38) + in_dir * 0.22
		var closed: float = clampf(glow.x + glow.y * 0.55, 0.0, 1.0)
		var swing: float = (1.0 - closed) * deg_to_rad(80.0)
		# Determine rotation sign so gate folds back toward -in_dir (out of the box, along shoulder)
		var b_pos: Vector2 = (-side).rotated(swing)
		var b_neg: Vector2 = (-side).rotated(-swing)
		var boom_dir: Vector2 = b_pos if b_pos.dot(-in_dir) >= b_neg.dot(-in_dir) else b_neg
		var boom_len: float = lerpf(lane_w * 0.44, lane_w + 0.30, closed)
		var tip: Vector2 = pivot + boom_dir * boom_len

		var stripe_col: Color = GOLD if (glow.y > 0.25 and glow.y >= glow.x) else Color("ff3b3b")
		var bar_alpha: float = lerpf(0.55, 1.0, closed)

		# Soft drop shadow + bold dark casing so gate visually floats above car bumpers
		draw_line(pivot + Vector2(0.18, 0.26), tip + Vector2(0.18, 0.26), Color(0, 0, 0, 0.28), 0.80, true)
		draw_line(pivot, tip, Color(DIAL_BG, bar_alpha), 0.78, true)

		# 4 alternating crisp stripes along boom arm
		var segs := 4
		for i in segs:
			var t0: float = float(i) / float(segs)
			var t1: float = float(i + 1) / float(segs)
			var p0: Vector2 = pivot.lerp(tip, t0)
			var p1: Vector2 = pivot.lerp(tip, t1)
			var sc: Color = stripe_col if (i % 2 == 0) else Color.WHITE
			draw_line(p0, p1, Color(sc, bar_alpha), 0.44, true)

		if closed > 0.25:
			draw_circle(tip, 0.32, DIAL_BG)
			draw_circle(tip, 0.22, stripe_col)

		# Curb bollard housing at pivot with bright top status LED
		var led_col: Color = MINT if glow.z >= maxf(glow.x, glow.y) else (GOLD if glow.y >= glow.x else Color("ff3b3b"))
		draw_circle(pivot + Vector2(0.14, 0.20), 0.64, Color(0, 0, 0, 0.24))
		draw_circle(pivot, 0.62, DIAL_RIM)
		draw_circle(pivot, 0.48, DIAL_BG)
		draw_circle(pivot, 0.29, led_col)


## Shape Pods: colorblind-friendly circular shoulder badges with bold white geometric glyphs.
func _draw_signal_shape_pods(n) -> void:
	var pods: Array = []
	for arm in _active_in_arms(n):
		var glow: Vector3 = _arm_glow(n, arm)
		var side: Vector2 = Geo.right_of(-arm.dir)
		var sh_off: float = n.lane_width * (0.36 if arm.one_way != 0 else 0.5) + 1.25
		var c: Vector2 = arm.in_point + side * sh_off + arm.dir * 1.45
		var mount: Vector2 = arm.in_point + side * (n.lane_width * (0.48 if arm.one_way != 0 else 0.44)) + arm.dir * 0.22
		pods.append({"c": c, "mount": mount, "glow": glow, "in_dir": -arm.dir})

	# Pairwise circular separation so diagonal/Y/mixed badges never overlap
	var min_dist := 2.65
	for _pass in 4:
		var moved := false
		for i in pods.size():
			for j in range(i + 1, pods.size()):
				var a: Dictionary = pods[i]
				var b: Dictionary = pods[j]
				var d: Vector2 = b.c - a.c
				var dist: float = d.length()
				if dist < min_dist:
					var dir: Vector2 = Vector2(0.0, 1.0) if dist < 0.001 else d / dist
					var push: Vector2 = dir * ((min_dist - dist) * 0.52)
					a.c = a.c - push
					b.c = b.c + push
					moved = true
		if not moved:
			break

	var r := 0.98
	for p in pods:
		var c: Vector2 = p.c
		var glow: Vector3 = p.glow
		var in_dir: Vector2 = p.in_dir
		draw_line(p.mount, c, Color(DIAL_BG, 0.55), 0.28)
		draw_circle(c + Vector2(0.14, 0.20), r + 0.14, Color(0, 0, 0, 0.20))
		draw_circle(c, r + 0.16, DIAL_RIM)
		draw_circle(c, r + 0.05, DIAL_BG)
		var disc_col: Color = CORAL.lerp(GOLD, clampf(glow.y, 0.0, 1.0)).lerp(MINT, clampf(glow.z, 0.0, 1.0))
		draw_circle(c, r - 0.06, disc_col)

		if glow.y >= maxf(glow.x, glow.z):
			# Amber: crisp white diamond
			var d_r := 0.48
			var dia := PackedVector2Array([
				c + Vector2(0.0, -d_r),
				c + Vector2(d_r, 0.0),
				c + Vector2(0.0, d_r),
				c + Vector2(-d_r, 0.0),
			])
			draw_colored_polygon(dia, Color.WHITE)
		elif glow.z >= glow.x:
			# Green: bold white chevron pointing INTO the box
			var rgt: Vector2 = Geo.right_of(in_dir)
			var tip: Vector2 = c + in_dir * 0.40
			draw_line(c - in_dir * 0.18 - rgt * 0.42, tip, Color.WHITE, 0.26, true)
			draw_line(c - in_dir * 0.18 + rgt * 0.42, tip, Color.WHITE, 0.26, true)
		else:
			# Red: always-horizontal "Do Not Enter" bar (recognized instantly from any road angle!)
			draw_line(c + Vector2(-0.50, 0.0), c + Vector2(0.50, 0.0), Color.WHITE, 0.32, true)

		if n.right_on_red:
			var rc: Vector2 = c + Vector2(r * 0.78, r * 0.78)
			draw_circle(rc, 0.36, DIAL_BG)
			draw_circle(rc, 0.24, MINT)


## Shield Ring: circular perimeter wall around the junction box where red arms are sealed
## with a thick coral barrier and green arms open into a clean portal with inward mint ticks.
func _draw_signal_shield_ring(n) -> void:
	var r: float = n.half * 0.92
	if n.linked_partner != null and not n.is_link_secondary:
		var m_dir: Vector2 = (n.linked_partner.pos - n.pos).normalized()
		var m_rgt: Vector2 = Geo.right_of(m_dir)
		for sd in [-1.0, 1.0]:
			draw_line(n.pos + m_rgt * (float(sd) * n.lane_width * 0.62), n.linked_partner.pos + m_rgt * (float(sd) * n.lane_width * 0.62), Color(DIAL_BG, 0.32), 0.26)

	draw_arc(n.pos, r, 0.0, TAU, 40, Color(DIAL_BG, 0.34), 0.26)

	var clearing: bool = n.light.state == TrafficLight.State.CLEARING
	if clearing:
		var pulse := 0.55 + 0.45 * sin(_clock * 14.0)
		draw_arc(n.pos, n.half * 0.52, 0.0, TAU, 24, Color(GOLD, 0.45 + 0.35 * pulse), 0.32)

	for arm in _active_in_arms(n):
		var glow: Vector3 = _arm_glow(n, arm)
		var entry_ang: float = (arm.in_point - n.pos).angle()
		var span: float = 0.46 if arm.one_way != 0 else 0.36
		if glow.x > 0.06:
			var a_col := Color(CORAL, clampf(glow.x, 0.0, 1.0))
			draw_arc(n.pos, r, entry_ang - span, entry_ang + span, 14, Color(DIAL_BG, clampf(glow.x, 0.0, 1.0)), 1.08)
			draw_arc(n.pos, r, entry_ang - span, entry_ang + span, 14, a_col, 0.72)
		if glow.y > 0.06:
			var pulse := 0.72 + 0.28 * sin(_clock * 14.0)
			var y_col := Color(GOLD, clampf(glow.y * pulse, 0.0, 1.0))
			draw_arc(n.pos, r, entry_ang - span, entry_ang + span, 14, Color(DIAL_BG, clampf(glow.y, 0.0, 1.0)), 1.02)
			draw_arc(n.pos, r, entry_ang - span, entry_ang + span, 14, y_col, 0.66)
		if glow.z > 0.06:
			var g_col := Color(MINT, clampf(glow.z, 0.0, 1.0))
			draw_arc(n.pos, r, entry_ang - span, entry_ang + span, 12, Color(g_col, 0.26), 0.42)
			for sgn in [-1.0, 1.0]:
				var ea: float = entry_ang + span * float(sgn)
				var pt: Vector2 = n.pos + Vector2.from_angle(ea) * r
				var inward: Vector2 = -Vector2.from_angle(ea)
				var tang: Vector2 = Geo.right_of(inward)
				draw_line(pt, pt + inward * 0.74 - tang * (0.28 * float(sgn)), g_col, 0.34, true)


## Light Gantries: sleek overhead crossbar spanning each incoming lane above cars.
func _draw_signal_gantries(n) -> void:
	var lift := Vector2(0.0, -0.34)
	for arm in _active_in_arms(n):
		var glow: Vector3 = _arm_glow(n, arm)
		var side: Vector2 = Geo.right_of(-arm.dir)
		var center: Vector2 = arm.in_point + arm.dir * 0.12
		var half_span: float = n.lane_width * (0.58 if arm.one_way != 0 else 0.54)
		var p_l: Vector2 = center - side * half_span
		var p_r: Vector2 = center + side * half_span
		var b_l: Vector2 = p_l + lift
		var b_r: Vector2 = p_r + lift
		var led_l: Vector2 = center + lift - side * (half_span * 0.80)
		var led_r: Vector2 = center + lift + side * (half_span * 0.80)

		# Curb stanchions
		for sp in [p_l, p_r]:
			draw_circle(sp, 0.42, DIAL_RIM)
			draw_circle(sp, 0.28, DIAL_BG)

		# Crisp overhead light-rimmed beam (reads cleanly above both asphalt & cars)
		draw_line(b_l, b_r, DIAL_RIM, 1.08, true)
		draw_line(b_l, b_r, DIAL_BG, 0.82, true)

		var led_col: Color = MINT if glow.z >= maxf(glow.x, glow.y) else (GOLD if glow.y >= glow.x else Color("ff4747"))
		draw_line(led_l, led_r, led_col, 0.54, true)

		if glow.z >= maxf(glow.x, glow.y):
			var mid: Vector2 = center + lift
			var in_dir: Vector2 = -arm.dir
			var rgt: Vector2 = Geo.right_of(in_dir)
			var tip: Vector2 = mid + in_dir * 0.28
			draw_line(mid - in_dir * 0.18 - rgt * 0.36, tip, Color.WHITE, 0.24, true)
			draw_line(mid - in_dir * 0.18 + rgt * 0.36, tip, Color.WHITE, 0.24, true)
		elif glow.x >= maxf(glow.y, glow.z):
			var mid_r: Vector2 = center + lift
			draw_line(mid_r - side * 0.46, mid_r + side * 0.46, Color.WHITE, 0.22, true)

		if n.right_on_red:
			var rc: Vector2 = b_r + Vector2(0.20, 0.0)
			draw_circle(rc, 0.38, DIAL_BG)
			draw_circle(rc, 0.24, MINT)


func _draw_pill(c: Vector2, hw: float, cap_y: float, col: Color) -> void:
	draw_rect(Rect2(c.x - hw, c.y - cap_y, hw * 2.0, cap_y * 2.0), col)
	draw_circle(Vector2(c.x, c.y - cap_y), hw, col)
	draw_circle(Vector2(c.x, c.y + cap_y), hw, col)


func _draw_traffic_light_head(c: Vector2, glow: Vector3) -> void:
	var hw := 0.66
	var cap_y := 0.90
	# Soft drop shadow (crisp pill)
	_draw_pill(c + Vector2(0.18, 0.24), hw, cap_y, Color(0, 0, 0, 0.18))
	# Rounded dark housing with subtle slim rim
	_draw_pill(c, hw + 0.13, cap_y, DIAL_RIM)
	_draw_pill(c, hw, cap_y, DIAL_BG)
	# 3 stacked bulbs: Red (top), Amber (mid), Green (bottom) with smooth LED crossfades
	var red_pos := c + Vector2(0, -0.84)
	var amb_pos := c
	var grn_pos := c + Vector2(0, 0.84)

	var red_on := Color("ff4747")
	var amb_on := Color("ffc933")
	var grn_on := Color("34d97c")
	var red_off := Color("4f2929")
	var amb_off := Color("524426")
	var grn_off := Color("234a35")

	if glow.x > 0.04:
		draw_circle(red_pos, 0.66, Color(red_on, 0.28 * glow.x))
	if glow.y > 0.04:
		draw_circle(amb_pos, 0.66, Color(amb_on, 0.32 * glow.y))
	if glow.z > 0.04:
		draw_circle(grn_pos, 0.66, Color(grn_on, 0.30 * glow.z))

	draw_circle(red_pos, 0.36, red_off.lerp(red_on, glow.x))
	draw_circle(amb_pos, 0.36, amb_off.lerp(amb_on, glow.y))
	draw_circle(grn_pos, 0.36, grn_off.lerp(grn_on, glow.z))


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
