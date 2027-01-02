extends RefCounted
## Traffix v2 test suite: blinkers, combo/mastery scoring, dynamic clearance,
## active-assist card pool, curved lanes, organic CityExpander (max 4 nodes),
## on-map pickups, delivery-driven building upgrades, curses, and Bargain Drafts.

const Tuning = preload("res://sim/tuning.gd")
const World = preload("res://sim/world.gd")
const Run = preload("res://sim/run.gd")
const House = preload("res://sim/house.gd")
const CityExpander = preload("res://sim/city_expander.gd")
const CityGrid = preload("res://sim/city_grid.gd")
const MapBuilder = preload("res://sim/map_builder.gd")
const TrafficLight = preload("res://sim/traffic_light.gd")
const EnvironmentRenderer = preload("res://render/environment.gd")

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
		a.eq(CityExpander.tappable_count(w), 2, "starts with 2 tappable intersections")
		a.eq(w.houses.size(), 6, "starts with 6 buildings across starter seed %d" % seed_val)
		var net0 := {"intersections": w.intersections, "lanes": w.lanes, "houses": w.houses}
		a.eq(MapBuilder.validate(net0), [], "starter seed %d validates" % seed_val)
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_val + 100
		for step in 5:
			if not CityExpander.can_expand(w):
				break
			var res := CityExpander.expand(w, rng)
			a.is_true(res.ok, "expand succeeds seed %d step %d" % [seed_val, step])
		a.is_true(CityExpander.tappable_count(w) <= CityExpander.MAX_TAPPABLE, "capped at %d tappable intersections" % CityExpander.MAX_TAPPABLE)
		a.is_true(CityExpander.tappable_count(w) >= 4, "town grew organically seed %d (got %d)" % [seed_val, CityExpander.tappable_count(w)])
		var net_end := {"intersections": w.intersections, "lanes": w.lanes, "houses": w.houses}
		a.eq(MapBuilder.validate(net_end), [], "expanded seed %d validates" % seed_val)
		for n in w.intersections:
			for arm in n.arms:
				a.is_true(CityGrid.is_8way_dir(arm.dir, 1.5), "expanded seed %d node %s arm %d stays 8-way" % [seed_val, n.name, arm.index])
		for h in w.houses:
			var info: Dictionary = w._routes_from(h.lane)
			a.is_true(w._exits.any(func(ex): return info.dist.has(ex.id)), "house %d reaches exit" % h.id)
			var hc: Vector2 = w.house_center(h)
			for r in w.roads:
				a.is_true(w._dist_to_road(hc, r) > w.tuning.box_size * 0.5 + 0.5, "house %d clear of road %d" % [h.id, r.index])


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


func test_smooth_park_split_has_zero_fake_nodes_and_c2_continuity() -> void:
	var m := CityExpander.initial_map(0) # Motif 0: 2-light Park & Pond Split Spine
	var w = World.new(Tuning.load_default(), 0, m)
	w.spawning_enabled = false
	var net := {"intersections": w.intersections, "lanes": w.lanes, "houses": w.houses}
	a.eq(MapBuilder.validate(net), [], "Park Split starter validates cleanly")
	a.eq(w.intersections.size(), 2, "ZERO fake split nodes created for Park Split!")
	a.eq(CityExpander.tappable_count(w), 2, "2 tappable lights")
	a.is_true(not w.park_features.is_empty(), "auto-collected park feature inside split island")
	var split_r: Dictionary = w.roads[0]
	a.is_true(not split_r.get("splits", []).is_empty(), "spine boulevard has circular-arc split envelope")
	var ab = split_r.lane_ab
	var ba = split_r.lane_ba
	var mid_si: Dictionary = split_r.split_islands[0]
	var mid_gap: float = ab.point_at(float(mid_si.s_ab)).distance_to(ba.point_at(float(mid_si.s_ba)))
	var start_gap: float = ab.point_at(0.0).distance_to(ba.point_at(ba.length))
	a.is_true(mid_gap > start_gap + 5.0, "lanes smoothly widen around park island (mid=%.1f start=%.1f)" % [mid_gap, start_gap])
	# Verify both directions flow cleanly around the park island
	var cs = w.new_car([ab])
	cs.s = 2.0
	ab.insert_car(cs)
	var cn = w.new_car([ba])
	cn.s = 2.0
	ba.insert_car(cn)
	_run(w, 18.0)
	a.is_true(cs.done and cn.done, "bidirectional traffic flowed cleanly around circular-arc park split")


func test_island_courtyard_dual_side_drive_through() -> void:
	var m := CityExpander.initial_map(1) # Motif 1: Island Courtyard Boulevard
	var w = World.new(Tuning.load_default(), 1, m)
	w.spawning_enabled = false
	var net := {"intersections": w.intersections, "lanes": w.lanes, "houses": w.houses}
	a.eq(MapBuilder.validate(net), [], "Island Courtyard starter validates cleanly")
	var islands: Array = w.houses.filter(func(h): return h.is_island)
	a.eq(islands.size(), 1, "starter has 1 Island Courtyard building")
	var lot = islands[0]
	a.is_true(lot.is_parking_lot(), "Island Courtyard is a Parking Lot")
	a.is_true(lot.home_lane != lot.lane, "enters on one split flank and exits on the opposite flank!")
	a.eq(lot.alt_lane, lot.home_lane, "stores arrival flank as alt_lane fallback")
	var c1 = w.new_car([lot.home_lane], null, lot)
	c1.color_idx = 3
	w._arrive_home(c1)
	a.eq(lot.parked.size(), 1, "car parked inside Island Courtyard")
	a.is_true(w.tap_parking_lot(w.house_center(lot)), "manual tap releases Island Courtyard")
	var exited_ev: Array = w.drain_events().filter(func(e): return e.type == "lot_car_exited" and e.house_id == lot.id)
	a.eq(exited_ev.size(), 1, "car exited Island Courtyard")
	a.eq(int(exited_ev[0].get("exit_lane_id", -1)), lot.lane.id, "drive-through exited onto opposite flank lane")


func test_divided_boulevard_crossing_single_tap_and_median_clearance() -> void:
	var m := CityExpander.initial_map(2) # Motif 2: Divided Boulevard Crossing
	var w = World.new(Tuning.from_dict({"red_light_limit": 1000.0, "clearance_time": 0.1}), 2, m)
	w.spawning_enabled = false
	var net := {"intersections": w.intersections, "lanes": w.lanes, "houses": w.houses}
	a.eq(MapBuilder.validate(net), [], "Divided Boulevard starter validates cleanly")
	a.eq(CityExpander.tappable_count(w), 2, "linked divided crossing (1) + cross junction (1) = 2 tappable lights!")
	var primary = w.intersections[0]
	var secondary = w.intersections[1]
	a.eq(primary.linked_partner, secondary, "primary linked to secondary")
	a.eq(secondary.linked_partner, primary, "secondary linked to primary")
	a.is_true(secondary.is_link_secondary, "secondary flagged as secondary")
	# 1 tap on secondary flips BOTH halves together!
	var t_before: int = primary.light.target
	w.tap_light(secondary.id)
	a.is_true(primary.light.target != t_before, "tapping secondary flipped primary")
	a.eq(primary.light.target, secondary.light.target, "both linked halves share target phase")
	# Place a car inside a median bridge lane and verify BOTH halves hold red until median empties
	var m_lane = primary.median_lanes[0]
	var mc = w.new_car([m_lane, secondary.arms[1].out_lane if secondary.arms[1].out_lane != null else m_lane])
	mc.s = 2.0
	mc.speed = 0.0
	mc.pace = 0.0
	m_lane.insert_car(mc)
	_run(w, 0.35)
	a.eq(primary.light.state, TrafficLight.State.CLEARING, "primary holds CLEARING while median occupied")
	a.eq(secondary.light.state, TrafficLight.State.CLEARING, "secondary holds CLEARING while median occupied")
	m_lane.cars.clear()
	w.tick(World.STEP)
	a.eq(primary.light.state, TrafficLight.State.GREEN, "primary clears to GREEN once median empty")
	a.eq(secondary.light.state, TrafficLight.State.GREEN, "secondary clears to GREEN on the exact same tick")
	# Mirror intersection upgrade across both linked halves
	a.is_true(not w.can_apply("patience", secondary.id), "secondary cannot be targeted directly")
	a.is_true(w.apply_card("patience", primary.id), "patience applied to primary")
	a.is_true(secondary.patience > 0.0, "patience mirrored onto secondary half")


func test_zipper_merge_alternates_fairly_without_starvation() -> void:
	var m := CityExpander.initial_map(3) # Motif 3: Free-Flow Bypass Starter with Ctl.MERGE
	var w = World.new(Tuning.from_dict({"red_light_limit": 1000.0}), 3, m)
	w.spawning_enabled = false
	var merge_nodes: Array = w.intersections.filter(func(n): return n.control == 3)
	a.eq(merge_nodes.size(), 1, "starter has 1 zipper merge node")
	var mn = merge_nodes[0]
	var in_arms: Array = mn.arms.filter(func(arm): return arm.one_way == -1)
	var out_l = mn.arms.filter(func(arm): return arm.one_way == 1)[0].out_lane
	a.eq(in_arms.size(), 2, "merge node has 2 incoming 1-way arms")
	var l0 = in_arms[0].in_lane
	var l1 = in_arms[1].in_lane
	# Queue 3 cars on EACH arm at the merge line
	for k in 3:
		var c0 = w.new_car([l0, out_l])
		c0.s = l0.length - float(k) * 5.0
		l0.insert_car(c0)
		var c1 = w.new_car([l1, out_l])
		c1.s = l1.length - float(k) * 5.0
		l1.insert_car(c1)
	var order: Array = []
	for step in 720:
		var prev_last: int = mn.last_merged_arm
		w.tick(World.STEP)
		if mn.last_merged_arm != prev_last:
			order.append(mn.last_merged_arm)
	a.eq(order.size(), 6, "all 6 queued cars merged cleanly")
	for i in range(1, order.size()):
		a.is_true(order[i] != order[i - 1], "zipper merge alternated strictly 1-for-1 (order=%s)" % str(order))


func test_overpass_bridge_spans_isolate_elevation_without_conflict() -> void:
	var m := CityExpander.initial_map(7) # Motif 3, seed/4 odd -> Overpass Bridge starter
	var w = World.new(Tuning.from_dict({"red_light_limit": 1000.0}), 7, m)
	w.spawning_enabled = false
	var net := {"intersections": w.intersections, "lanes": w.lanes, "houses": w.houses}
	a.eq(MapBuilder.validate(net), [], "Overpass Bridge starter validates cleanly")
	var bridge_lanes: Array = w.lanes.filter(func(l): return l.has_bridge())
	a.eq(bridge_lanes.size(), 1, "starter includes 1 elevated overpass bridge lane")
	var bl = bridge_lanes[0]
	var sp: Dictionary = bl.bridge_spans[0]
	a.is_true(bl.is_elevated_at((float(sp.s0) + float(sp.s1)) * 0.5), "midpoint of span reports elevated")
	a.is_true(not bl.is_elevated_at(1.0), "approach sits at ground level")
	# Send a car across the overpass bridge and verify it finishes without stopping
	var bc = w.new_car([bl])
	bc.s = 1.0
	bc.pace = bc.speed
	bl.insert_car(bc)
	_run(w, 12.0)
	a.is_true(bc.done, "elevated car completed overpass trip")
	a.near(bc.total_wait, 0.0, 0.1, "elevated car sailed over cross-street without stopping")


func test_live_lane_splice_migrates_active_cars_and_routes_cleanly() -> void:
	var m := CityExpander.initial_map(0)
	var w = World.new(Tuning.from_dict({"red_light_limit": 1000.0}), 0, m)
	w.spawning_enabled = false
	var r0: Dictionary = w.roads[0]
	var target_l = r0.lane_ab
	var c_before = w.new_car([target_l])
	c_before.s = 4.0
	target_l.insert_car(c_before)
	var c_mid = w.new_car([target_l])
	c_mid.s = target_l.length * 0.5
	target_l.insert_car(c_mid)
	var c_after = w.new_car([target_l])
	c_after.s = target_l.length - 4.0
	target_l.insert_car(c_after)
	var total_before: int = w.car_count()
	var res: Dictionary = w.splice_node_on_lane(target_l, target_l.length * 0.5, false)
	a.is_true(bool(res.get("ok", false)), "splice succeeded")
	a.eq(w.car_count(), total_before, "zero cars lost during live lane splice")
	for c in w.all_cars():
		a.is_true(c.route_idx >= 0 and c.route_idx < c.route.size(), "car route_idx valid after splice")
		if c.place == c.Place.LANE:
			a.eq(c.route[c.route_idx], c.lane, "car lane synced with route after splice")
	_run(w, 14.0)
	a.is_true(c_before.done and c_mid.done and c_after.done, "all migrated cars drove cleanly through spliced node to exit")


func test_curated_diorama_wave_growth_and_soak() -> void:
	var r = Run.new(Tuning.load_default(), 3)
	var growth_waves: Array = []
	var pathway_waves: Array = []
	for w_idx in 7:
		var taps_before: int = CityExpander.tappable_count(r.world)
		var feat_before: int = CityExpander.special_feature_count(r.world)
		r.world.stats.completed = r.wave_target
		r.advance(0.1)
		if CityExpander.tappable_count(r.world) > taps_before:
			growth_waves.append(r.wave)
		if CityExpander.special_feature_count(r.world) > feat_before:
			pathway_waves.append(r.wave)
		if r.state == Run.State.EXPANDING:
			r.advance(2.0)
	a.eq(growth_waves, [2, 4, 6], "new junctions added on even waves 2, 4, 6")
	a.is_true(CityExpander.tappable_count(r.world) <= CityExpander.MAX_TAPPABLE, "capped at %d tappable junctions" % CityExpander.MAX_TAPPABLE)
	a.is_true(CityExpander.special_feature_count(r.world) <= CityExpander.MAX_FEATURES, "special features capped for clean diorama rhythm")
	for n in r.world.intersections:
		if n.is_tappable():
			a.is_true(absf(n.pos.x) <= 26.0, "tappable node %d stays inside portrait corridor (x=%.1f)" % [n.id, n.pos.x])
	var net := {"intersections": r.world.intersections, "lanes": r.world.lanes, "houses": r.world.houses}
	a.eq(MapBuilder.validate(net), [], "curated expanded network validates")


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
	a.eq(lot.lot_state, House.LotState.EMPTY, "lot starts EMPTY")
	a.is_true(not lot.can_manual_release(), "empty lot cannot be released")
	# Park 1 car preserving color_idx -> FILLING
	var c1 = w.new_car([lot.home_lane], null, lot)
	c1.color_idx = 4
	w._arrive_home(c1)
	a.eq(lot.parked.size(), 1)
	a.eq(int(lot.parked[0].get("stall", -1)), 0, "first car assigned stall 0")
	a.eq(lot.lot_state, House.LotState.FILLING, "lot enters FILLING state")
	a.is_true(lot.can_manual_release(), "lot can be manually released with >= 1 car")
	a.is_true(w.tap_parking_lot(w.house_center(lot)), "manual tap releases lot")
	a.eq(lot.parked.size(), 0, "single car exits immediately on manual release")
	a.eq(lot.lot_state, House.LotState.EMPTY, "lot returns to EMPTY once drained")
	var exited_ev: Array = w.drain_events().filter(func(e): return e.type == "lot_car_exited" and e.house_id == lot.id)
	a.eq(exited_ev.size(), 1, "lot_car_exited emitted for immediate exit")
	a.eq(int(exited_ev[0].get("color_idx", -1)), 4, "car color preserved across parking & release")
	a.eq(int(exited_ev[0].get("stall", -1)), 0, "origin stall recorded on exit")
	var placed: Array = lot.lane.cars.filter(func(c): return c.origin_house == lot)
	a.eq(placed.size(), 1, "released car placed directly onto lot lane")
	a.eq(placed[0].color_idx, 4, "placed car color preserved")
	a.eq(placed[0].origin_stall, 0, "placed car origin_stall preserved")
	a.is_true(placed[0].visited_lot, "released car marked visited_lot")
	# Clear lane, fill lot to capacity -> verify FULL auto-burst countdown and FIFO drain
	lot.lane.cars.clear()
	w.drain_events()
	for k in lot.capacity:
		var ck = w.new_car([lot.home_lane], null, lot)
		ck.color_idx = 10 + k
		w._arrive_home(ck)
	a.eq(lot.lot_state, House.LotState.FULL, "lot enters FULL state at capacity")
	w.tick(World.STEP)
	a.is_true(lot.burst_timer > 0.0, "full lot starts auto-burst countdown")
	var saw_full := w.drain_events().any(func(e): return e.type == "lot_full" and e.house_id == lot.id)
	a.is_true(saw_full, "lot_full event emitted")
	# Advance past burst delay to enter RELEASING without finishing all cars yet
	_run(w, House.BURST_DELAY + 0.05)
	a.eq(lot.lot_state, House.LotState.RELEASING, "full lot transitions to RELEASING")
	a.is_true(lot.parked.size() > 0 and lot.parked.size() < lot.capacity, "auto-burst exits one-by-one")
	var saw_rel := w.drain_events().any(func(e): return e.type == "lot_released" and e.house_id == lot.id and not e.manual)
	a.is_true(saw_rel, "auto lot_released event emitted")
	# Advance long enough for all remaining cars to exit in FIFO order
	_run(w, float(lot.capacity) * (House.RELEASE_INTERVAL + 1.0))
	a.eq(lot.parked.size(), 0, "full lot drains completely after auto-burst")
	a.eq(lot.lot_state, House.LotState.EMPTY, "lot returns to EMPTY after auto-burst drain")


func test_parking_lot_fifo_exit_order_and_interval() -> void:
	var m := CityExpander.initial_map(1)
	var w = World.new(Tuning.load_default(), 1, m)
	w.spawning_enabled = false
	var lot = w.houses.filter(func(h): return h.is_parking_lot())[0]
	lot.capacity = 4
	lot.reset_lot()
	var colors: Array = [1, 4, 6]
	for idx in colors:
		var ck = w.new_car([lot.home_lane], null, lot)
		ck.color_idx = int(idx)
		w._arrive_home(ck)
	a.eq(lot.lot_state, House.LotState.FILLING, "lot FILLING with 3/4 cars")
	a.eq(int(lot.parked[0].stall), 0, "car 0 in stall 0")
	a.eq(int(lot.parked[1].stall), 1, "car 1 in stall 1")
	a.eq(int(lot.parked[2].stall), 2, "car 2 in stall 2")
	w.drain_events()
	a.is_true(w.tap_parking_lot(w.house_center(lot)), "manual tap starts RELEASING")
	a.eq(lot.lot_state, House.LotState.RELEASING, "lot is now RELEASING")
	a.is_true(not w.tap_parking_lot(w.house_center(lot)), "second tap ignored while RELEASING")
	a.eq(lot.parked.size(), 2, "only first car exited immediately")
	a.eq(int(lot.parked[0].stall), 1, "remaining car stays in stall 1")
	a.eq(int(lot.parked[1].stall), 2, "remaining car stays in stall 2")
	var exit_colors: Array = []
	var exit_stalls: Array = []
	var exit_times: Array = []
	var collect := func(t_now: float) -> void:
		for e in w.drain_events():
			if e.type == "lot_car_exited" and e.house_id == lot.id:
				exit_colors.append(int(e.color_idx))
				exit_stalls.append(int(e.stall))
				exit_times.append(t_now)
	collect.call(w.time)
	var steps := 0
	while lot.lot_state != House.LotState.EMPTY and steps < 360:
		w.tick(World.STEP)
		collect.call(w.time)
		steps += 1
	a.eq(lot.lot_state, House.LotState.EMPTY, "lot finishes draining to EMPTY")
	a.eq(exit_colors, colors, "cars exit in strict FIFO color order")
	a.eq(exit_stalls, [0, 1, 2], "cars exit in strict FIFO stall order")
	a.eq(exit_times.size(), 3, "three lot_car_exited events emitted")
	for i in range(1, exit_times.size()):
		var gap: float = float(exit_times[i]) - float(exit_times[i - 1])
		a.is_true(gap >= House.RELEASE_INTERVAL - World.STEP, "FIFO exits spaced by >= RELEASE_INTERVAL (%.3f)" % gap)


func test_parking_lot_waits_for_clear_lane_while_releasing() -> void:
	var m := CityExpander.initial_map(1)
	var w = World.new(Tuning.load_default(), 1, m)
	w.spawning_enabled = false
	var lot = w.houses.filter(func(h): return h.is_parking_lot())[0]
	lot.capacity = 4
	lot.reset_lot()
	for idx in [2, 5]:
		var ck = w.new_car([lot.home_lane], null, lot)
		ck.color_idx = int(idx)
		w._arrive_home(ck)
	# Park a stopped blocker car right beside the parking lot driveway (and alt flank if Island Courtyard)
	var blocker = w.new_car([lot.lane], null, null)
	blocker.s = lot.lane_s
	blocker.pace = 0.0
	blocker.speed = 0.0
	blocker.crashed = true
	blocker.crash_hp = 2
	lot.lane.insert_car(blocker)
	var blocker2 = null
	if lot.is_island and lot.alt_lane != null and lot.alt_lane != lot.lane:
		blocker2 = w.new_car([lot.alt_lane], null, null)
		blocker2.s = lot.alt_s
		blocker2.pace = 0.0
		blocker2.speed = 0.0
		blocker2.crashed = true
		blocker2.crash_hp = 2
		lot.alt_lane.insert_car(blocker2)
	a.is_true(w.tap_parking_lot(w.house_center(lot)), "release accepted while lane blocked")
	a.eq(lot.lot_state, House.LotState.RELEASING, "lot enters RELEASING while waiting for lane")
	a.eq(lot.parked.size(), 2, "both cars stay parked in lot while lane blocked")
	_run(w, 1.5)
	a.eq(lot.parked.size(), 2, "cars remain parked while blocker stays at driveway")
	# Remove blocker and verify cars resume FIFO exit
	lot.lane.cars.erase(blocker)
	if blocker2 != null:
		lot.alt_lane.cars.erase(blocker2)
	_run(w, 1.5)
	a.eq(lot.parked.size(), 0, "cars drain once lane clears")
	a.eq(lot.lot_state, House.LotState.EMPTY, "lot returns to EMPTY after lane clears")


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
		a.eq(homes.size(), 3, "seed %d has 3 houses" % seed_val)
		for d in shops + offices:
			a.eq(d.at_home, 0, "destination building starts with 0 residents")
			a.is_true(not d.can_spawn_commuter(), "shop/office never spawns commuters")
			var before_pts: int = w.bonus_points
			var visitor = w.new_car([d.home_lane], null, d)
			w._arrive_home(visitor)
			a.eq(d.at_home, 0, "arriving at shop/office does not fill at_home")
			a.is_true(w.bonus_points > before_pts, "arriving at shop/office awards bonus point")


func test_scenic_loops_replaced_note() -> void:
	var m := CityExpander.initial_map(3)
	var w = World.new(Tuning.load_default(), 3, m)
	a.is_true(w.roads.any(func(r): return bool(r.get("one_way", false))), "bypass starter contains standalone 1-way ramp")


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
	a.eq(CityExpander.tappable_count(r.world), CityExpander.MAX_TAPPABLE, "capped at %d tappable intersections" % CityExpander.MAX_TAPPABLE)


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
	a.is_true(CityExpander.tappable_count(r.world) >= 2 and CityExpander.tappable_count(r.world) <= CityExpander.MAX_TAPPABLE, "town expanded within cap during soak")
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
	var stop_s: float = w.stop_line_s(lane)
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
			first_brake_dist = stop_s - car.s
		prev_p = car.pace
		a.is_true(car.s <= stop_s + 0.001, "express car never overshoots stop line")
		if car.stopped and car.pace == 0.0:
			break
	a.is_true(first_brake_dist > 7.0, "express car begins braking early (dist=%.2f)" % first_brake_dist)
	a.is_true(max_drop < car.speed * 0.15, "no single-frame instant snap stop (max_drop=%.2f)" % max_drop)
	a.near(car.s, stop_s, 0.08, "stopped cleanly at exact line")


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


# --- 8-Way Grid Circular Arcs & Smooth Fillet Mesh Tests ----------------------

func test_city_grid_8way_circular_arcs_have_no_kinks() -> void:
	var wpts: Array = [
		CityGrid.cell_to_world(Vector2i(0, -4)),
		CityGrid.cell_to_world(Vector2i(2, -2)),
		CityGrid.cell_to_world(Vector2i(2, 0)),
		CityGrid.cell_to_world(Vector2i(0, 2)),
	]
	var cp = CityGrid.build_arc_path(wpts, 5.5, 0.65)
	a.is_true(cp.points.size() >= 20, "arc path densely sampled (%d pts)" % cp.points.size())
	for i in range(1, cp.points.size() - 1):
		var v0: Vector2 = (cp.points[i] - cp.points[i - 1]).normalized()
		var v1: Vector2 = (cp.points[i + 1] - cp.points[i]).normalized()
		a.is_true(v0.dot(v1) >= 0.96, "smooth circular arc segment dot=%.3f at idx %d" % [v0.dot(v1), i])
	# Verify S-curve split endpoints are exactly C1 horizontal
	var dy_start: float = CityGrid.s_curve_offset(0.1, 4.5, 8.8, 6.0)
	var dy_end: float = 4.5 - CityGrid.s_curve_offset(8.7, 4.5, 8.8, 6.0)
	a.is_true(dy_start < 0.05 and dy_end < 0.05, "S-curve enters and exits tangent (%.4f, %.4f)" % [dy_start, dy_end])


func test_grid_junction_fillets_render_without_degenerate_geometry() -> void:
	var env := EnvironmentRenderer.new()
	for seed_val in [0, 1, 2, 3, 4, 5, 6, 7]:
		var m := CityExpander.initial_map(seed_val)
		var w = World.new(Tuning.load_default(), seed_val, m)
		env.populate_scenery(w, seed_val)
		env._rebuild_road_meshes(w)
		a.is_true(env._ground_road_mesh != null and env._ground_road_mesh.get_surface_count() == 1, "seed %d ground mesh built" % seed_val)
		var arr: Array = env._ground_road_mesh.surface_get_arrays(0)
		var verts: PackedVector2Array = arr[Mesh.ARRAY_VERTEX]
		a.is_true(verts.size() >= 300 and verts.size() % 3 == 0, "seed %d ground verts valid (%d)" % [seed_val, verts.size()])
		for v in verts:
			a.is_true(is_finite(v.x) and is_finite(v.y), "seed %d finite vertex" % seed_val)
		if seed_val == 7:
			a.is_true(env._bridge_road_mesh != null and env._bridge_road_mesh.get_surface_count() == 1, "overpass seed 7 bridge mesh built")
	# Also verify expanded Wave 6 city mesh builds cleanly
	var r = Run.new(Tuning.load_default(), 3)
	for _k in 5:
		r.world.stats.completed = r.wave_target
		r.advance(0.1)
		if r.state == Run.State.EXPANDING:
			r.advance(2.0)
	env.populate_scenery(r.world, 3)
	env._rebuild_road_meshes(r.world)
	a.is_true(env._ground_road_mesh != null and env._ground_road_mesh.get_surface_count() == 1, "expanded city ground mesh built")


func test_dev_gallery_covers_all_intersection_types() -> void:
	var m: Dictionary = CityExpander.initial_map(CityExpander.DEV_GALLERY_SEED)
	var w = World.new(Tuning.load_default(), CityExpander.DEV_GALLERY_SEED, m)
	var net := {"intersections": w.intersections, "lanes": w.lanes, "houses": w.houses}
	a.eq(MapBuilder.validate(net), [], "dev gallery validates cleanly")
	for n in w.intersections:
		for arm in n.arms:
			a.is_true(CityGrid.is_8way_dir(arm.dir, 1.5), "gallery node %s arm %d is 8-way" % [n.name, arm.index])
	var by_name: Dictionary = {}
	for n in w.intersections:
		by_name[n.name] = n
	for req in ["DN", "DS", "Y", "X", "PLUS", "T", "D", "M"]:
		a.is_true(by_name.has(req), "gallery contains node %s" % req)
	a.eq(by_name["DN"].linked_partner, by_name["DS"], "linked divided boulevard crossing present")
	a.eq(by_name["Y"].arms.size(), 3, "2-way Y junction has 3 arms")
	a.eq(by_name["X"].arms.size(), 4, "45-deg X junction has 4 arms")
	a.eq(by_name["PLUS"].arms.size(), 4, "cardinal + junction has 4 arms")
	a.eq(by_name["T"].arms.size(), 3, "cardinal T junction has 3 arms")
	a.eq(by_name["M"].control, 3, "Ctl.MERGE zipper merge present")
	a.is_true(w.roads.any(func(r): return not r.get("splits", []).is_empty()), "park split boulevard present")
	var bridge_lanes: Array = w.lanes.filter(func(l): return l.has_bridge())
	a.eq(bridge_lanes.size(), 1, "overpass bridge present")
	var env := EnvironmentRenderer.new()
	env.populate_scenery(w, CityExpander.DEV_GALLERY_SEED)
	env._rebuild_road_meshes(w)
	a.is_true(env._ground_road_mesh != null and env._ground_road_mesh.get_surface_count() == 1, "gallery ground mesh built")
	a.is_true(env._bridge_road_mesh != null and env._bridge_road_mesh.get_surface_count() == 1, "gallery bridge mesh built")
	# Simulate live traffic across all gallery intersections
	w.spawning_enabled = true
	w.flow = true
	w.tuning.red_light_limit = 1000.0
	w.tuning.max_backlog = 100
	for n in w.intersections:
		if n.is_tappable() and not n.is_link_secondary:
			n.auto_interval = 2.8
	for _i in 450:
		w.tick(0.1)
	a.is_true(w.stats.completed > 0, "gallery moves cars cleanly (completed=%d)" % w.stats.completed)


func test_cars_stop_clear_of_boom_gate_offset() -> void:
	var w = _world({"red_light_limit": 8.0, "close_call_share": 0.7, "stop_offset": 0.9, "clearance_time": 0.1, "stop_pause": 0.4})
	w.tap_light(0) # N/S red
	_run(w, 0.5)
	var n = w.intersections[0]
	var lane = n.arms[N].in_lane
	var stop_s: float = w.stop_line_s(lane)
	a.near(stop_s, lane.length - 0.9, 0.001, "stop line is set back behind gate")

	# 1. Car approaching red stops cleanly behind boom gate at stop_s
	var car = _put(w, 0, N, S, 0.0)
	_run(w, 6.0)
	a.near(car.s, stop_s, 0.05, "car stopped clear of boom gate")
	a.is_true(car.s < lane.length - 0.8, "front bumper clearly behind box edge")

	# 2. Wait past close_call threshold, flip green -> car enters box and earns close_call
	car.wait_time = w.wait_limit(n.patience) * 0.80
	car.release_wait = car.wait_time
	w.tap_light(0) # N/S green
	_run(w, 1.5)
	a.is_true(w.stats.close_calls >= 1, "close_call awarded across stop_offset launch gap")

	# 3. Right-on-red slip lane car pauses at stop_s and launches smoothly without re-stopping
	var rw = _world({"red_light_limit": 100.0, "stop_offset": 0.9, "clearance_time": 0.1, "stop_pause": 0.4})
	rw.intersections[0].right_on_red = true
	rw.tap_light(0) # N/S red
	_run(rw, 0.5)
	var rlane = rw.intersections[0].arms[N].in_lane
	var rstop: float = rw.stop_line_s(rlane)
	var rcar = _put(rw, 0, N, W, rstop)
	_run(rw, 1.8)
	a.is_true(rcar.place == rcar.Place.BOX or rcar.lane != rlane, "right-on-red car cleared stop_offset gap into box")
