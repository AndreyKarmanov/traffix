extends RefCounted
## Traffix v2 test suite: blinkers, combo/mastery scoring, dynamic clearance,
## active-assist card pool, curved lanes, organic CityExpander (max 4 nodes),
## on-map pickups, delivery-driven building upgrades, curses, and Bargain Drafts.

const Tuning = preload("res://sim/tuning.gd")
const World = preload("res://sim/world.gd")
const Run = preload("res://sim/run.gd")
const CityExpander = preload("res://sim/city_expander.gd")
const MapBuilder = preload("res://sim/map_builder.gd")
const TrafficLight = preload("res://sim/traffic_light.gd")

const N := 0
const E := 1
const S := 2
const W := 3
const CROSS := "res://data/maps/cross.json"
const TOWN := "res://data/maps/town.json"

var a


func _world(overrides: Dictionary = {}, map = null, seed_value := 11):
	var m = map if map != null else MapBuilder.load_file(CROSS)
	var w = World.new(Tuning.from_dict(overrides), seed_value, m)
	w.spawning_enabled = false
	return w


func _put(w, node_idx: int, from_arm: int, to_arm: int, s := 0.0):
	var in_l = w.intersections[node_idx].arms[from_arm].in_lane
	var out_l = w.intersections[node_idx].arms[to_arm].out_lane
	var c = w.new_car([in_l, out_l])
	c.s = s
	in_l.insert_car(c)
	return c


func _run(w, seconds: float) -> void:
	for i in int(seconds / World.STEP):
		w.tick(World.STEP)


# --- Blinkers & turn intent ---------------------------------------------------

func test_car_turn_intent_left_straight_right() -> void:
	var w = _world()
	var n = w.intersections[0]
	var straight = _put(w, 0, S, N, n.arms[S].in_lane.length - 5.0)
	var left = _put(w, 0, S, W, n.arms[S].in_lane.length - 6.0)
	var right = _put(w, 0, S, E, n.arms[S].in_lane.length - 7.0)
	a.eq(straight.turn_intent(), 0, "straight turn intent is 0")
	a.eq(left.turn_intent(), -1, "left turn intent is -1")
	a.eq(right.turn_intent(), 1, "right turn intent is +1")


func test_turn_intent_hidden_far_from_intersection() -> void:
	var w = _world()
	var far_car = _put(w, 0, S, E, 0.0)
	a.is_true(far_car.lane.length - far_car.s > 18.0)
	a.eq(far_car.turn_intent(), 0, "blinker off when far from junction")


# --- Combo & mastery scoring --------------------------------------------------

func test_flow_pass_builds_combo_and_explosion_resets() -> void:
	var w = _world({"red_light_limit": 2.0})
	_put(w, 0, N, S, w.intersections[0].arms[N].in_lane.length - 2.0)
	_run(w, 7.0)
	a.is_true(w.combo >= 2, "zero-stop car bumps combo")
	a.is_true(w.best_combo >= 2)
	# Force an explosion on a red arm
	w.tap_light(0)
	_run(w, 0.5)
	_put(w, 0, N, S, w.intersections[0].arms[N].in_lane.length)
	_run(w, 2.5)
	a.eq(w.combo, 1, "explosion resets combo to 1")


func test_close_call_awards_bonus_points() -> void:
	var w = _world({"red_light_limit": 8.0})
	w.tap_light(0) # N/S red
	_run(w, 0.5)
	var c = _put(w, 0, N, S, w.intersections[0].arms[N].in_lane.length)
	_run(w, 6.2) # > 70% of 8.0s
	a.is_true(c.wait_time > 5.6)
	w.tap_light(0) # flip back green -> clutch save!
	_run(w, 1.0)
	a.is_true(w.stats.close_calls >= 1, "close call recorded")
	a.is_true(w.bonus_points > 0, "clutch save awards bonus points")


func test_light_tap_emits_event() -> void:
	var w = _world()
	w.tap_light(0)
	var found := w.drain_events().any(func(e): return e.type == "light_tapped" and e.node == 0)
	a.is_true(found, "light_tapped event emitted")


# --- Dynamic all-red clearance ------------------------------------------------

func test_light_holds_red_until_box_clears() -> void:
	var w = _world({"red_light_limit": 1000.0, "clearance_time": 0.1, "car_speed": 2.0})
	var n = w.intersections[0]
	var c = _put(w, 0, N, S, n.arms[N].in_lane.length)
	c.speed = 2.0
	c.pace = 2.0
	w.tick(World.STEP)
	a.eq(n.box_cars.size(), 1, "car inside box")
	w.tap_light(0)
	a.eq(n.light.state, TrafficLight.State.CLEARING)
	_run(w, 0.4) # longer than clearance_time, but slow car is still inside box
	a.is_true(not n.box_cars.is_empty(), "slow car still clearing")
	a.eq(n.light.state, TrafficLight.State.CLEARING, "light holds red while box occupied")
	# Wait until box clears
	for i in 600:
		w.tick(World.STEP)
		if n.box_cars.is_empty():
			break
	a.is_true(n.box_cars.is_empty())
	w.tick(World.STEP) # next tick observes empty box and completes transition to GREEN
	a.eq(n.light.state, TrafficLight.State.GREEN, "light flips green once box is empty")
	a.is_true(n.light.is_green(E), "cross axis is now green")


# --- Active-assist upgrade pool -----------------------------------------------

func test_active_assist_cards_only() -> void:
	var r = Run.new(Tuning.load_default(), 3)
	var ids: Array = r.cards.map(func(c): return str(c.id))
	a.eq(ids.size(), 6, "trimmed to exact 6-card core pool")
	for banned in ["overpass", "roundabout", "stop_sign", "shortcut_road", "one_way", "loading_bay", "green_wave"]:
		a.is_true(not ids.has(banned), "%s removed from active pool" % banned)
	for kept in ["right_on_red", "fast_intersection", "fast_road", "patience", "siren_override", "extra_life"]:
		a.is_true(ids.has(kept), "%s present in active pool" % kept)
	for c in r.cards:
		a.is_true(str(c.desc).split(" ", false).size() <= 6, "card %s desc concise: %s" % [c.id, c.desc])


# --- Curved roads & organic city expansion ------------------------------------

func test_curved_lanes_and_organic_expansion() -> void:
	for seed_val in 10:
		var m := CityExpander.initial_map(seed_val)
		var w = World.new(Tuning.load_default(), seed_val, m)
		a.eq(CityExpander.tappable_count(w), 1, "starts with 1 tappable intersection")
		a.eq(w.houses.size(), 5, "starts with 5 houses across wavy roads")
		a.is_true(w.roads.any(func(r): return r.get("is_curved", false)), "starter seed %d has curved road" % seed_val)
		# Verify offscreen road tails on outer stubs and multiple houses sharing a road
		var houses_by_road := {}
		for r in w.roads:
			if r.b == null:
				a.is_true(float(r.get("offscreen_tail", 0.0)) > 0.0, "starter stub has offscreen tail")
				a.is_true(float(r.get("expand_s", 0.0)) < float(r.center_path.length) - 10.0, "expand_s sits well inside offscreen tail")
		for h in w.houses:
			for r in w.roads:
				if h.lane == r.lane_ab or h.lane == r.lane_ba:
					houses_by_road[r.index] = int(houses_by_road.get(r.index, 0)) + 1
					var vis: Vector2 = w._lane_visible_range(r, h.lane)
					a.is_true(h.lane_s >= vis.x - 0.5 and h.lane_s <= vis.y + 0.5, "house %d sits in visible road range" % h.id)
		var shared := false
		for k in houses_by_road:
			if int(houses_by_road[k]) >= 2:
				shared = true
		a.is_true(shared, "seed %d has multiple houses sharing a road" % seed_val)
		var net0 := {"intersections": w.intersections, "lanes": w.lanes, "houses": w.houses}
		a.eq(MapBuilder.validate(net0), [], "starter seed %d validates" % seed_val)
		# Verify curved lane pose & closest_s continuity
		for r in w.roads:
			if r.get("is_curved", false):
				var lane = r.lane_ab
				var p_start: Vector2 = lane.pose_at(0.0).pos
				var p_mid: Vector2 = lane.pose_at(lane.length * 0.5).pos
				var p_end: Vector2 = lane.pose_at(lane.length).pos
				a.near(lane.closest_s(p_start).s, 0.0, 0.5, "closest_s at start")
				a.near(lane.closest_s(p_mid).s, lane.length * 0.5, 0.8, "closest_s at midpoint")
				a.near(lane.closest_s(p_end).s, lane.length, 0.5, "closest_s at end")
				a.is_true(w._dist_to_segment(p_mid, p_start, p_end) > 0.4, "curved lane visibly bows away from chord")
		# Expand up to MAX_TAPPABLE = 4
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_val + 100
		for step in 5:
			if not CityExpander.can_expand(w):
				break
			var res := CityExpander.expand(w, rng)
			a.is_true(res.ok, "expand succeeds seed %d step %d" % [seed_val, step])
		a.is_true(CityExpander.tappable_count(w) <= 4, "capped at 4 tappable intersections")
		a.is_true(CityExpander.tappable_count(w) >= 3, "town grew organically seed %d" % seed_val)
		var net_end := {"intersections": w.intersections, "lanes": w.lanes, "houses": w.houses}
		a.eq(MapBuilder.validate(net_end), [], "expanded seed %d validates" % seed_val)
		for h in w.houses:
			var info: Dictionary = w._routes_from(h.lane)
			a.is_true(w._exits.any(func(ex): return info.dist.has(ex.id)), "house %d reaches exit" % h.id)
			var hc: Vector2 = w.house_center(h)
			for r in w.roads:
				a.is_true(w._dist_to_road(hc, r) > w.tuning.box_size * 0.5 + 1.0, "house %d clear of road %d" % [h.id, r.index])


func test_cubic_box_splines_have_c1_tangent_alignment() -> void:
	var w = _world({"red_light_limit": 1000.0}, MapBuilder.load_file(TOWN))
	for n in w.intersections:
		for fa in n.arms.size():
			for ta in n.arms.size():
				if fa == ta:
					continue
				var mov = n.movement(fa, ta)
				var h_start: Vector2 = mov.pose(0.0).heading
				var h_end: Vector2 = mov.pose(mov.length).heading
				a.near(h_start.distance_to(-n.arms[fa].dir), 0.0, 0.05, "entry tangent matches arm %d->%d" % [fa, ta])
				a.near(h_end.distance_to(n.arms[ta].dir), 0.0, 0.05, "exit tangent matches arm %d->%d" % [fa, ta])
	# Verify continuous two-axle pose across LANE -> BOX -> LANE on a tight left turn
	var cw = _world({"red_light_limit": 1000.0})
	var car = _put(cw, 0, S, W, cw.intersections[0].arms[S].in_lane.length - 4.0)
	car.pace = car.speed
	var max_step := 0.0
	for i in 180:
		cw.tick(World.STEP)
		if car.done:
			break
		if car.has_pose:
			max_step = maxf(max_step, car.prev_pos.distance_to(car.cur_pos))
	a.is_true(max_step < car.speed * World.STEP * 1.35, "two-axle pose smooth across lane->box->lane (max=%.3f)" % max_step)


func test_narrow_one_way_loop_and_park_split_couplet() -> void:
	var m := CityExpander.initial_map(1) # Variant 1: Park Split Boulevard
	var w = World.new(Tuning.load_default(), 1, m)
	w.spawning_enabled = false
	var net := {"intersections": w.intersections, "lanes": w.lanes, "houses": w.houses}
	a.eq(MapBuilder.validate(net), [], "Park Split starter validates cleanly")
	a.eq(CityExpander.tappable_count(w), 1, "only main 4-way has a light; split/merge forks are free-flowing")
	a.eq(w.park_islands.size(), 1, "includes decorative park island metadata")
	var narrow_roads: Array = w.roads.filter(func(r): return bool(r.get("narrow", false)))
	a.eq(narrow_roads.size(), 2, "two narrow one-way arcs wrap the park island")
	for nr in narrow_roads:
		a.is_true(nr.lane_ba.one_way_closed, "reverse lane closed on narrow one-way road")
		a.is_true(not w.can_apply("one_way", nr.index), "cannot apply one_way card to narrow road")
		a.is_true(not w.can_apply("loading_bay", nr.index), "cannot apply loading_bay to narrow road")
	# Send one car south through west arc and one car north through east arc simultaneously
	var north_in = w.roads[0].lane_ba
	var south_out = w.roads[6].lane_ab
	var south_in = w.roads[6].lane_ba
	var north_out = w.roads[0].lane_ab
	var r_s := w.route_between(north_in, south_out)
	var r_n := w.route_between(south_in, north_out)
	a.is_true(r_s.size() >= 3 and r_n.size() >= 3, "valid routes through both park-split arcs")
	var cs = w.new_car(r_s)
	cs.s = north_in.length - 1.0
	north_in.insert_car(cs)
	var cn = w.new_car(r_n)
	cn.s = south_in.length - 1.0
	south_in.insert_car(cn)
	_run(w, 25.0)
	a.is_true(cs.done and cn.done, "both cars flowed cleanly around the park-split island")


func test_portrait_corridor_and_alternating_loop_expansion() -> void:
	var r = Run.new(Tuning.load_default(), 3) # Coastal T-Boulevard
	var growth_waves: Array = []
	var loop_waves: Array = []
	for w_idx in 7:
		var taps_before: int = CityExpander.tappable_count(r.world)
		var narrow_before: int = r.world.roads.filter(func(rd): return bool(rd.get("narrow", false))).size()
		r.world.stats.completed = r.wave_target
		r.advance(0.1)
		if CityExpander.tappable_count(r.world) > taps_before:
			growth_waves.append(r.wave)
		if r.world.roads.filter(func(rd): return bool(rd.get("narrow", false))).size() > narrow_before:
			loop_waves.append(r.wave)
		if r.state == Run.State.EXPANDING:
			r.advance(2.0)
	a.eq(growth_waves, [2, 4, 6], "new junctions added on even waves 2, 4, 6")
	a.is_true(not loop_waves.is_empty(), "odd wave added a curved narrow one-way flank loop")
	a.eq(CityExpander.tappable_count(r.world), 4, "capped at 4 tappable junctions")
	for n in r.world.intersections:
		if n.is_tappable():
			a.is_true(absf(n.pos.x) <= 26.0, "tappable node %d stays inside portrait corridor (x=%.1f)" % [n.id, n.pos.x])
	var net := {"intersections": r.world.intersections, "lanes": r.world.lanes, "houses": r.world.houses}
	a.eq(MapBuilder.validate(net), [], "spine + loop expanded network validates")


func test_probabilistic_routing_uses_alternate_loops_and_avoids_queues() -> void:
	var m := {
		"nodes": [
			{"id": "A", "pos": [0.0, -18.0]},
			{"id": "B", "pos": [0.0, 18.0]},
		],
		"roads": [
			{"a": "A", "angle": -90, "length": 24.0}, # 0: entry north
			{"a": "A", "b": "B"}, # 1: direct main road
			{"a": "A", "b": "B", "bow": 15.0, "narrow": true}, # 2: west curved narrow loop
			{"a": "B", "angle": 90, "length": 24.0}, # 3: exit south
		],
		"houses": [],
	}
	var w = World.new(Tuning.load_default(), 7, m)
	w.spawning_enabled = false
	var start_l = w.roads[0].lane_ba
	var exit_l = w.roads[3].lane_ab
	var main_l = w.roads[1].lane_ab
	var loop_l = w.roads[2].lane_ab
	var main_hits := 0
	var loop_hits := 0
	for i in 60:
		var rt := w.choose_route(start_l, exit_l)
		if rt.has(main_l):
			main_hits += 1
		elif rt.has(loop_l):
			loop_hits += 1
	a.is_true(main_hits > 0 and loop_hits > 0, "choose_route uses both main (%d) and loop (%d)" % [main_hits, loop_hits])
	# Now heavily queue main road and verify cars spill onto the loop
	for k in 5:
		var qc = w.new_car([main_l, exit_l])
		qc.s = main_l.length - float(k) * 4.0
		qc.wait_time = 3.0
		main_l.insert_car(qc)
	var loop_when_busy := 0
	for i in 30:
		var rt := w.choose_route(start_l, exit_l)
		if rt.has(loop_l):
			loop_when_busy += 1
	a.is_true(loop_when_busy >= 25, "congested main road pushes traffic onto loop (%d/30)" % loop_when_busy)


func test_house_arrival_emits_driveway_turn_telemetry_and_blinker() -> void:
	var w = _world({"red_light_limit": 1000.0})
	var h = w.houses[0]
	var car = w.new_car([h.home_lane], null, h)
	car.s = maxf(0.0, h.home_s - 8.0)
	car.pace = car.speed
	h.home_lane.insert_car(car)
	a.eq(car.turn_intent(), -1, "flashes left blinker when approaching house")
	var saw_decel := false
	var arrived_ev := {}
	for i in 180:
		var prev_p: float = car.pace
		w.tick(World.STEP)
		if car.pace < prev_p - 0.05 and not car.done:
			saw_decel = true
		for e in w.drain_events():
			if e.type == "arrived" and e.car_id == car.id:
				arrived_ev = e
		if car.done:
			break
	a.is_true(car.done, "car arrived at house")
	a.is_true(saw_decel, "car decelerated smoothly before turning into driveway")
	for key in ["at", "heading", "house_pos", "length", "type_id", "convoy_id"]:
		a.is_true(arrived_ev.has(key), "arrived event includes %s" % key)


func test_expanding_stub_preserves_cars_in_offscreen_tail() -> void:
	var m := CityExpander.initial_map(0)
	var w = World.new(Tuning.load_default(), 0, m)
	w.spawning_enabled = false
	# Place one outbound car past expand_s and one inbound car inside the offscreen tail
	var r0: Dictionary = w.roads[0]
	var es: float = float(r0.expand_s)
	var out_car = w.new_car([r0.lane_ab])
	out_car.s = minf(r0.lane_ab.length - 2.0, es + 8.0)
	r0.lane_ab.insert_car(out_car)
	var in_car = w.new_car([r0.lane_ba])
	in_car.s = 8.0
	r0.lane_ba.insert_car(in_car)
	var before_count: int = w.car_count()
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	var res := CityExpander.expand(w, rng)
	a.is_true(res.ok, "expansion succeeded")
	a.eq(w.car_count(), before_count, "no cars lost during offscreen tail trim")
	for c in w.all_cars():
		a.is_true(c.lane != null, "migrated car has valid lane")
		a.is_true(is_finite(c.s) and c.s >= 0.0 and c.s <= c.lane.length + 0.01, "migrated car s in bounds")
		a.is_true(c.route_idx >= 0 and c.route_idx < c.route.size() and c.route[c.route_idx] == c.lane, "route index synced with lane")


# --- Delivery-driven building upgrades ----------------------------------------

func test_deliveries_upgrade_house_levels() -> void:
	var w = _world({"deliveries_per_upgrade": 2, "dwell_time": 0.1})
	var h = w.houses[0]
	a.eq(h.level, 1)
	a.is_true(not h.is_hub)
	var before_pts: int = w.bonus_points
	for k in 2:
		var t = w.new_car([h.home_lane], null, h)
		t.delivery = true
		w._begin_dwell(t)
	a.eq(h.level, 2, "2 deliveries upgrade house to Lv2")
	a.is_true(not h.is_hub)
	a.is_true(w.bonus_points > before_pts, "upgrade awards bonus points")
	for k in 2:
		var t = w.new_car([h.home_lane], null, h)
		t.delivery = true
		w._begin_dwell(t)
	a.eq(h.level, 3, "4 deliveries upgrade house to Lv3 Hub")
	a.is_true(h.is_hub, "Lv3 house becomes Town Hub")


# --- Rule-bending upgrades ----------------------------------------------------

func test_green_wave_cascades_flip_with_delay() -> void:
	var w = _world({"green_wave_delay": 0.5}, MapBuilder.load_file(TOWN))
	var road_idx := 0
	a.is_true(w.apply_card("green_wave", road_idx))
	var r = w.roads[road_idx]
	var b_id: int = r.b.id
	var b_before: int = w.intersections[b_id].light.target
	w.tap_light(r.a.id)
	a.eq(w.intersections[b_id].light.target, b_before, "paired junction waits for delay")
	_run(w, 0.7)
	a.is_true(w.intersections[b_id].light.target != b_before, "paired junction flipped after delay")


func test_loading_bay_lets_followers_pass_dwelling_truck() -> void:
	var w = _world({"dwell_time": 10.0}, MapBuilder.load_file(TOWN))
	var h = w.houses[0]
	var lane = h.home_lane
	var r_idx := -1
	for r in w.roads:
		if r.lane_ab == lane or r.lane_ba == lane:
			r_idx = r.index
			break
	a.is_true(r_idx >= 0)
	a.is_true(w.apply_card("loading_bay", r_idx))
	var truck = w.new_car([lane], null, h)
	truck.delivery = true
	truck.s = h.home_s
	truck.dwell = 5.0
	lane.insert_car(truck)
	var car = w.new_car([lane], null, null)
	car.s = maxf(0.0, h.home_s - 6.0)
	lane.insert_car(car)
	_run(w, 1.5)
	a.is_true(car.s > truck.s or car.done, "follower smoothly passed dwelling truck in loading bay")


func test_siren_override_flips_light_for_ambulance() -> void:
	var w = _world()
	a.is_true(w.apply_card("siren_override", 0))
	w.tap_light(0) # N/S red
	_run(w, 0.5)
	var n = w.intersections[0]
	a.is_true(not n.light.is_green(N))
	var amb = _put(w, 0, N, S, n.arms[N].in_lane.length - 8.0)
	amb.urgent = true
	amb.deadline = 20.0
	amb.deadline_max = 20.0
	_run(w, 0.6)
	a.is_true(n.light.is_green(N), "siren override turned light green for ambulance")


# --- Curses -------------------------------------------------------------------

func test_crossed_wires_flips_both_simultaneously() -> void:
	var w = _world({}, MapBuilder.load_file(TOWN))
	a.is_true(w.apply_curse("crossed_wires"))
	a.eq(w.crossed_wire_links.size(), 1)
	var link: Dictionary = w.crossed_wire_links[0]
	var b_before: int = w.intersections[link.b].light.target
	w.tap_light(link.a)
	a.is_true(w.intersections[link.b].light.target != b_before, "crossed wires flipped paired junction immediately")


func test_historic_square_blocks_all_upgrades() -> void:
	var w = _world()
	a.is_true(w.apply_curse("historic_square"))
	var n = w.intersections[0]
	a.is_true(n.historic)
	for eff in ["right_on_red", "siren_override", "fast_intersection", "patience", "roundabout", "stop_sign"]:
		a.is_true(not w.can_apply(eff, 0), "historic plaza blocks %s" % eff)


func test_grand_opening_and_freight_and_convoy_curses() -> void:
	var w = _world({"red_light_limit": 1000.0}, MapBuilder.load_file(TOWN))
	w.flow = true
	a.is_true(w.apply_curse("grand_opening"))
	a.is_true(w.houses.any(func(h): return h.is_hub and h.level == 3), "grand opening creates a Lv3 town hub")
	a.is_true(w.apply_curse("freight_corridor"))
	a.is_true(w._entries.any(func(l): return l.freight_corridor), "freight corridor marks an entry lane")
	a.is_true(w.apply_curse("vip_convoy"))
	w._spawn_convoy()
	_run(w, 2.5)
	a.is_true(w.pending_count() > 0 or w.all_cars().any(func(c): return c.convoy_id > 0), "convoy spawned")
	a.is_true(w.apply_curse("shift_change"))
	a.is_true(w.surge_enabled, "shift change enabled")


# --- Pickups, slower expansion & Bargain Draft state machine ------------------

func test_pickups_spawn_on_wave_and_trigger_draft_on_tap() -> void:
	var r = Run.new(Tuning.load_default(), 7)
	a.eq(r.state, Run.State.PLAYING)
	a.eq(r.wave, 1)
	a.is_true(r.pickups.is_empty())
	# Complete wave 1 -> wave 2 expands town AND drops 1 pickup (no forced draft!)
	r.world.stats.completed = r.wave_target
	r.advance(0.1)
	a.eq(r.state, Run.State.EXPANDING)
	a.eq(r.pickups.size(), 1, "wave completion dropped a pickup")
	a.eq(r.pickups[0].bargain, false, "wave 2 pickup is pure upgrade")
	r.advance(2.0)
	a.eq(r.state, Run.State.PLAYING, "resumes play after expansion without interrupting")
	# Pickups persist without expiring
	r.advance(10.0)
	a.eq(r.pickups.size(), 1, "pickup persists until tapped")
	# Tap pickup -> opens DRAFTING
	var ppos: Vector2 = r.pickups[0].pos
	a.is_true(r.tap_pickup(ppos))
	a.eq(r.state, Run.State.DRAFTING)
	a.eq(r.pickups.size(), 0)
	a.is_true(r.can_dismiss_draft())
	# Cancel draft via LATER -> returns pickup to map
	r.dismiss_draft()
	a.eq(r.state, Run.State.PLAYING)
	a.eq(r.pickups.size(), 1)
	# Re-open, choose card, cancel_placing, place
	a.is_true(r.tap_pickup(r.pickups[0].pos))
	a.is_true(r.choose_draft(0))
	if r.state == Run.State.PLACING:
		r.cancel_placing()
		a.eq(r.state, Run.State.DRAFTING)
		r.choose_draft(0)
		var def: Dictionary = r.card_def(r.placing)
		if def.target == "link":
			var cands: Array = r.world.road_candidates()
			if not cands.is_empty():
				r.place_link(cands[0])
		else:
			var tgts: Array = r.valid_targets(r.placing)
			if not tgts.is_empty():
				r.place_target(tgts[0])
	a.eq(r.state, Run.State.PLAYING)
	# Wave 2 complete -> wave 3 (odd wave: weaves loop instead of adding new junction, drops pure upgrade pickup!)
	var taps_before: int = CityExpander.tappable_count(r.world)
	r.world.stats.completed = r.wave_target
	r.advance(0.1)
	if r.state == Run.State.EXPANDING:
		r.advance(2.0)
	a.eq(r.wave, 3)
	a.eq(CityExpander.tappable_count(r.world), taps_before, "odd wave 3 does not add a tappable junction")
	a.eq(r.pickups.size(), 1)
	a.eq(r.pickups[0].bargain, false, "wave 3 pickup is a pure upgrade (curses removed)")
	a.is_true(r.tap_pickup(r.pickups[0].pos))
	a.is_true(r.draft_offers.all(func(o): return o.curse == ""), "wave 3 draft has zero curses")
	# Cap at max_pickups = 2
	r.dismiss_draft()
	a.is_true(r._spawn_pickup(false))
	a.eq(r.pickups.size(), 2)
	a.is_true(not r._spawn_pickup(false), "respects max_pickups cap of 2")


func test_parking_lot_fills_manual_release_and_full_auto_burst() -> void:
	var m := CityExpander.initial_map(1) # Park Split Boulevard
	var w = World.new(Tuning.load_default(), 1, m)
	w.spawning_enabled = false
	var lots: Array = w.houses.filter(func(h): return h.is_parking_lot())
	a.eq(lots.size(), 1, "starter has 1 parking lot")
	var lot = lots[0]
	a.is_true(lot.capacity >= 3 and lot.capacity <= 5, "variable parking lot capacity 3..5 (%d)" % lot.capacity)
	a.is_true(not lot.can_manual_release(), "empty lot cannot be released")
	# Park 1 car preserving color_idx
	var c1 = w.new_car([lot.home_lane], null, lot)
	c1.color_idx = 4
	w._arrive_home(c1)
	a.eq(lot.parked.size(), 1)
	a.is_true(lot.can_manual_release(), "lot can be manually released with >= 1 car")
	a.is_true(w.tap_parking_lot(w.house_center(lot)), "manual tap releases lot")
	a.eq(lot.parked.size(), 0, "lot cleared after manual release")
	var q: Array = w._requests.get("h%d" % lot.id, [])
	a.eq(q.size(), 1, "released car queued onto lane")
	a.eq(q[0].color_idx, 4, "car color preserved across parking & release")
	a.is_true(q[0].visited_lot, "released car marked visited_lot")
	# Fill lot to capacity -> verify auto-burst countdown and trigger
	for k in lot.capacity:
		var ck = w.new_car([lot.home_lane], null, lot)
		w._arrive_home(ck)
	w.tick(World.STEP)
	a.is_true(lot.burst_timer > 0.0, "full lot starts auto-burst countdown")
	var saw_full := w.drain_events().any(func(e): return e.type == "lot_full" and e.house_id == lot.id)
	a.is_true(saw_full, "lot_full event emitted")
	_run(w, 3.2)
	a.eq(lot.parked.size(), 0, "full lot auto-bursts after countdown")
	var saw_rel := w.drain_events().any(func(e): return e.type == "lot_released" and e.house_id == lot.id and not e.manual)
	a.is_true(saw_rel, "auto lot_released event emitted")


func test_shops_and_offices_receive_cars_without_spawning() -> void:
	for seed_val in 4:
		var m := CityExpander.initial_map(seed_val)
		var w = World.new(Tuning.load_default(), seed_val, m)
		var shops: Array = w.houses.filter(func(h): return h.kind == "shop")
		var offices: Array = w.houses.filter(func(h): return h.kind == "office")
		var lots: Array = w.houses.filter(func(h): return h.is_parking_lot())
		var homes: Array = w.houses.filter(func(h): return h.kind == "house")
		a.eq(shops.size(), 1, "seed %d has 1 shop" % seed_val)
		a.eq(offices.size(), 1, "seed %d has 1 office" % seed_val)
		a.eq(lots.size(), 1, "seed %d has 1 parking lot" % seed_val)
		a.eq(homes.size(), 2, "seed %d has 2 houses" % seed_val)
		for d in shops + offices:
			a.eq(d.at_home, 0, "destination building starts with 0 residents")
			a.is_true(not d.can_spawn_commuter(), "shop/office never spawns commuters")
			var before_pts: int = w.bonus_points
			var visitor = w.new_car([d.home_lane], null, d)
			w._arrive_home(visitor)
			a.eq(d.at_home, 0, "arriving at shop/office does not fill at_home")
			a.is_true(w.bonus_points > before_pts, "arriving at shop/office awards bonus point")


func test_scenic_loops_enforce_wide_entry_angles_and_curviness() -> void:
	var r = Run.new(Tuning.load_default(), 3)
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	a.is_true(CityExpander.expand(r.world, rng).ok)
	a.is_true(CityExpander.expand_loop(r.world, rng).ok)
	var loops: Array = r.world.roads.filter(func(rd): return bool(rd.get("narrow", false)))
	a.is_true(not loops.is_empty(), "scenic loop created")
	for n in r.world.intersections:
		for i in n.arms.size():
			for j in range(i + 1, n.arms.size()):
				var ai = n.arms[i]
				var aj = n.arms[j]
				if ai.one_way != 0 or aj.one_way != 0:
					var deg := rad_to_deg(absf(ai.dir.angle_to(aj.dir)))
					a.is_true(deg >= 55.0, "scenic loop arm angle %.1f° >= 55° at node %d" % [deg, n.id])
	for lr in loops:
		var cp = lr.center_path
		var p0: Vector2 = cp.pose(0.0).pos
		var p1: Vector2 = cp.pose(cp.length).pos
		var max_bow := 0.0
		for i in 15:
			var pm: Vector2 = cp.pose(cp.length * float(i) / 14.0).pos
			max_bow = maxf(max_bow, r.world._dist_to_segment(pm, p0, p1))
		a.is_true(max_bow > 8.0, "scenic loop bows boldly away from chord (max_bow=%.1f)" % max_bow)


func test_slower_expansion_caps_at_4_nodes() -> void:
	var r = Run.new(Tuning.load_default(), 15)
	var growth_waves: Array = []
	for w in 8:
		var taps_before: int = CityExpander.tappable_count(r.world)
		r.world.stats.completed = r.wave_target
		r.advance(0.1)
		if CityExpander.tappable_count(r.world) > taps_before:
			growth_waves.append(r.wave)
		if r.state == Run.State.EXPANDING:
			r.advance(2.0)
	a.eq(growth_waves, [2, 4, 6], "expands only on waves 2, 4, 6")
	a.eq(CityExpander.tappable_count(r.world), 4, "capped at 4 tappable intersections")


func test_one_way_connectivity_guard() -> void:
	var w = _world({}, MapBuilder.load_file(TOWN))
	w.houses.clear()
	var found := false
	for r in w.roads:
		if w.can_apply("one_way", r.index):
			a.is_true(w.apply_card("one_way", r.index))
			a.is_true(r.lane_ba.one_way_closed, "opposing lane closed")
			found = true
			break
	a.is_true(found, "found a safe internal road for one-way")
	for e in w._entries:
		if not e.one_way_closed:
			a.is_true(not w._reachable_exits(e).is_empty(), "entry still reaches an exit")


func test_multi_wave_soak_run() -> void:
	var r = Run.new(Tuning.from_dict({"red_light_limit": 1000.0, "max_backlog": 100, "flow_start_interval": 0.9, "flow_min_interval": 0.9}), 19)
	for step in 1800: # 180 simulated seconds at 0.1s
		if r.state == Run.State.PLAYING and not r.pickups.is_empty() and step % 120 == 0:
			r.tap_pickup(r.pickups[0].pos)
		if r.state == Run.State.DRAFTING:
			if r.choose_draft(0) and r.state == Run.State.PLACING:
				var def: Dictionary = r.card_def(r.placing)
				if def.target == "link":
					var cands: Array = r.world.road_candidates()
					if not cands.is_empty():
						r.place_link(cands[0])
					else:
						r.cancel_placing()
				else:
					var tgts: Array = r.valid_targets(r.placing)
					if not tgts.is_empty():
						r.place_target(tgts[0])
					else:
						r.cancel_placing()
		if step % 35 == 0 and r.state == Run.State.PLAYING:
			for n in r.world.intersections:
				if n.is_tappable():
					r.world.tap_light(n.id)
		r.advance(0.1)
	a.is_true(r.wave >= 2, "progressed across waves during soak")
	a.is_true(r.world.intersections.size() >= 2 and r.world.intersections.size() <= 4, "town expanded within cap during soak")
	a.is_true(r.world.stats.completed >= 18, "cars completed cleanly")


# --- v2.4: Anti-phasing, Express Lane smooth braking & yellow commitment ------

func test_pileup_never_phases_on_rapid_light_flips() -> void:
	var w = _world({"red_light_limit": 1000.0, "car_spacing": 4.6, "car_length": 3.4, "clearance_time": 0.15})
	w.tap_light(0) # N/S red
	_run(w, 0.5)
	var lane = w.intersections[0].arms[N].in_lane
	var cur_s: float = lane.length
	for i in 5:
		var c = _put(w, 0, N, S, cur_s)
		if i == 1:
			w._apply_type(c, {"id": "truck", "speed": 0.72, "length": 1.5})
		elif i == 3:
			w._apply_type(c, {"id": "fast", "speed": 1.45, "length": 1.0})
		cur_s -= c.gap_behind + 0.5
	_run(w, 2.0)
	a.eq(lane.cars.size(), 5, "all 5 cars queued behind red light")
	# Rapidly flip light while pile-up discharges across lane -> box -> next_lane
	for step in 480:
		if step == 0 or step == 50 or step == 105 or step == 155 or step == 210 or step == 260:
			w.tap_light(0)
		w.tick(World.STEP)
		for l in w.lanes:
			for i in range(l.cars.size() - 1):
				var front = l.cars[i]
				var back = l.cars[i + 1]
				var min_gap: float = front.length * 0.92
				a.is_true(front.s - back.s >= min_gap, "lane %d cars %d/%d never phase (gap=%.2f < %.2f)" % [l.id, front.id, back.id, front.s - back.s, min_gap])
		var bc: Array = w.intersections[0].box_cars
		for i in bc.size():
			for j in range(i + 1, bc.size()):
				if bc[i].from_arm == bc[j].from_arm:
					var f_c = bc[i] if bc[i].s >= bc[j].s else bc[j]
					var b_c = bc[j] if bc[i].s >= bc[j].s else bc[i]
					a.is_true(f_c.s - b_c.s >= f_c.length * 0.92, "same-arm box cars never phase (gap=%.2f)" % (f_c.s - b_c.s))


func test_express_lane_brakes_smoothly_without_instant_snap() -> void:
	var w = _world({"red_light_limit": 1000.0, "decel": 20.0})
	a.is_true(w.apply_card("fast_road", 0)) # N road = 1.5x Express Lane
	w.tap_light(0) # N/S red
	_run(w, 0.5)
	var lane = w.intersections[0].arms[N].in_lane
	var car = _put(w, 0, N, S, 0.0)
	car.speed = w.tuning.car_speed * 1.45
	car.pace = car.speed
	var first_brake_dist := -1.0
	var max_drop := 0.0
	var prev_p: float = car.pace
	for i in 400:
		w.tick(World.STEP)
		var drop: float = prev_p - car.pace
		if drop > max_drop:
			max_drop = drop
		if first_brake_dist < 0.0 and car.pace < car.speed - 0.1:
			first_brake_dist = lane.length - car.s
		prev_p = car.pace
		a.is_true(car.s <= lane.length + 0.001, "express car never overshoots stop line")
		if car.stopped and car.pace == 0.0:
			break
	a.is_true(first_brake_dist > 7.0, "express car begins braking early (dist=%.2f)" % first_brake_dist)
	a.is_true(max_drop < car.speed * 0.15, "no single-frame instant snap stop (max_drop=%.2f)" % max_drop)
	a.near(car.s, lane.length, 0.08, "stopped cleanly at exact line")


func test_yellow_commitment_glides_through_clearing_safely() -> void:
	var w = _world({"red_light_limit": 1000.0, "clearance_time": 0.45, "decel": 20.0})
	var n = w.intersections[0]
	var lane = n.arms[N].in_lane
	var car = _put(w, 0, N, S, lane.length - 1.6)
	car.pace = car.speed
	# Put a waiting cross-traffic car on the East arm
	var cross_car = _put(w, 0, E, W, n.arms[E].in_lane.length)
	cross_car.wait_time = 2.0
	# Flip light to CLEARING (amber on N/S) while car is past point of no return
	w.tap_light(0)
	a.eq(n.light.state, TrafficLight.State.CLEARING)
	var entered_box := false
	for i in 40:
		w.tick(World.STEP)
		if car.place == car.Place.BOX:
			entered_box = true
			a.eq(cross_car.place, cross_car.Place.LANE, "cross car held back while committed car clears")
			break
	a.is_true(entered_box, "committed car past point of no return glided through yellow")
