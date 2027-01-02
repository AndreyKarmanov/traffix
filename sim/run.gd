extends RefCounted
## A Traffix v2 roguelike run: starts on 1 organic curved intersection, expands
## slowly (every 2nd wave, up to 4 intersections), and drops persistent on-map
## upgrade pickups at wave milestones so players choose when to pause and draft.

const World = preload("res://sim/world.gd")
const Tuning = preload("res://sim/tuning.gd")
const CityExpander = preload("res://sim/city_expander.gd")

enum State { TITLE, PLAYING, EXPANDING, DRAFTING, PLACING, PAUSED, OVER }

const CARDS_PATH := "res://data/cards.json"
const CURSES_PATH := "res://data/curses.json"
const RUN_PATH := "res://data/run.json"
const EXPAND_DURATION := 1.15
const BASE_WAVE_TARGET := 14

var world
var rng := RandomNumberGenerator.new()
var state := State.PLAYING
var wave := 1
var wave_target := BASE_WAVE_TARGET
var draft_offers: Array = [] # [{card, curse}]
var draft_is_bargain := false
var pending_offer: Dictionary = {} # currently being placed
var placing := "" # card id currently being placed
var cards: Array = []
var curses: Array = []
var settings: Dictionary = {}
var given: Dictionary = {} # card id -> copies drafted
var pickups: Array = [] # [{id, pos, bargain, age}] persistent on-map upgrade drops
var _active_pickup: Dictionary = {}
var _next_pickup_id := 1
var _expand_timer := 0.0
var _prev_state := State.PLAYING
var _next_drop := BASE_WAVE_TARGET
var _first_tap_done := false
var _title_auto_timer := 0.0


func _init(p_tuning = null, seed_value: int = 1, map = null, p_cards = null, p_settings = null, p_curses = null) -> void:
	rng.seed = seed_value
	var tuning = p_tuning if p_tuning != null else Tuning.load_default()
	var start_map = map if map != null else CityExpander.initial_map(seed_value)
	world = World.new(tuning, seed_value, start_map)
	world.flow = true
	cards = p_cards if p_cards != null else _load_list(CARDS_PATH, "cards")
	curses = p_curses if p_curses != null else _load_list(CURSES_PATH, "curses")
	settings = p_settings if p_settings != null else _load_dict(RUN_PATH)
	wave = 1
	wave_target = BASE_WAVE_TARGET
	_next_drop = wave_target


func start_in_title() -> void:
	state = State.TITLE
	_title_auto_timer = 3.5
	# Pre-warm 6 seconds of live demo traffic so cars are already cruising on frame 1
	for i in 60:
		world.advance(0.1)
	world.lives = world.tuning.lives
	world.overflowed = false
	world.drain_events()


func begin_play() -> void:
	state = State.PLAYING
	_first_tap_done = false
	world.spawning_enabled = true
	# Pre-warm extended off-screen maps so cars are already rolling into view on frame 1
	if world.time == 0.0 and world.roads.any(func(r): return float(r.get("offscreen_tail", 0.0)) > 0.0):
		for i in 32:
			world.advance(0.1)
		world.time = 0.0
		world.lives = world.tuning.lives
		world.overflowed = false
		world.stats.completed = 0
		world.arrived_count = 0
		world.exited_count = 0
		world.bonus_points = 0
		world.combo = 1
		world.combo_timer = 0.0
		world.drain_events()


func pause() -> void:
	if state == State.PLAYING or state == State.EXPANDING or state == State.DRAFTING or state == State.PLACING:
		_prev_state = state
		state = State.PAUSED


func resume() -> void:
	if state == State.PAUSED:
		state = _prev_state


func mark_first_tap() -> void:
	_first_tap_done = true


static func _load_dict(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


static func _load_list(path: String, key: String) -> Array:
	return _load_dict(path).get(key, [])


func card_def(id: String) -> Dictionary:
	for c in cards:
		if c.id == id:
			return c
	return {}


func curse_def(id: String) -> Dictionary:
	for c in curses:
		if c.id == id:
			return c
	return {}


func allowed(id: String) -> int:
	var def := card_def(id)
	return int(def.get("start", 1)) + int(world.stats.completed / maxf(float(def.get("per_cars", 35)), 1.0))


func supply_left(id: String) -> int:
	return allowed(id) - int(given.get(id, 0))


func max_pickups() -> int:
	return int(settings.get("max_pickups", 2))


func pickup_radius() -> float:
	return float(settings.get("pickup_radius", 8.5))


func can_dismiss_draft() -> bool:
	return state == State.DRAFTING and not _active_pickup.is_empty()


func advance(dt: float) -> void:
	match state:
		State.TITLE:
			_title_auto_timer -= dt
			if _title_auto_timer <= 0.0:
				_title_auto_timer = 4.2
				if not world.intersections.is_empty():
					world.intersections[0].light.tap()
			world.advance(dt)
			if world.is_game_over():
				world.lives = world.tuning.lives
				world.overflowed = false
		State.EXPANDING:
			for p in pickups:
				p.age += dt
			world.spawning_enabled = false
			world.advance(dt)
			_expand_timer -= dt
			if _expand_timer <= 0.0:
				world.spawning_enabled = true
				state = State.PLAYING
		State.PLAYING:
			for p in pickups:
				p.age += dt
			world.advance(dt)
			if world.is_game_over():
				state = State.OVER
				return
			if world.stats.completed >= wave_target:
				_trigger_wave_complete()
		_:
			return


func _trigger_wave_complete() -> void:
	world.events.append({"type": "wave_complete", "wave": wave})
	var cleared_wave := wave
	wave += 1
	wave_target += BASE_WAVE_TARGET + wave * 5
	_next_drop = wave_target
	# Drop a pure upgrade pickup on the map (persistent until tapped; cap max_pickups)
	_spawn_pickup(false)
	var next_wave := cleared_wave + 1
	# Even waves (2, 4, 6): add a vertically-staggered junction (up to 4 tappable)
	if next_wave % 2 == 0 and CityExpander.can_expand(world):
		world.spawning_enabled = false
		var res := CityExpander.expand(world, rng)
		if res.get("ok", false):
			state = State.EXPANDING
			_expand_timer = EXPAND_DURATION
			return
	# Odd waves >= 3 (3, 5, 7): weave a zero-extra-light pathway (bypass, overpass bridge, park split, or courtyard!)
	elif next_wave % 2 == 1 and next_wave >= 3 and CityExpander.can_expand_pathway(world):
		world.spawning_enabled = false
		var pres := CityExpander.expand_pathway(world, rng)
		if pres.get("ok", false):
			state = State.EXPANDING
			_expand_timer = EXPAND_DURATION
			return
	world.spawning_enabled = true


func _spawn_pickup(is_bargain: bool) -> bool:
	if pickups.size() >= max_pickups():
		return false
	var pos := _find_pickup_spot()
	var id := _next_pickup_id
	_next_pickup_id += 1
	var p := {"id": id, "pos": pos, "bargain": is_bargain, "age": 0.0}
	pickups.append(p)
	world.events.append({"type": "pickup_spawned", "id": id, "pos": pos, "bargain": is_bargain})
	return true


func _find_pickup_spot() -> Vector2:
	var tappables: Array = world.intersections.filter(func(n): return n.is_tappable())
	var seed_pos: Vector2 = tappables[0].pos if not tappables.is_empty() else world.intersections[0].pos
	var bounds := Rect2(seed_pos, Vector2.ZERO)
	for n in tappables:
		bounds = bounds.expand(n.pos + Vector2(-11.0, -11.0)).expand(n.pos + Vector2(11.0, 11.0))
	for r in world.roads:
		if r.b != null:
			for l in r.get("lanes", [r.lane_ab]):
				if l == null or l.one_way_closed:
					continue
				if l.path != null:
					for pt in l.path.points:
						bounds = bounds.expand(pt)
				else:
					bounds = bounds.expand(l.start).expand(l.end)
	for h in world.houses:
		if h.is_parking_lot():
			var hc: Vector2 = world.house_center(h)
			bounds = bounds.expand(hc + Vector2(-5.0, -5.0)).expand(hc + Vector2(5.0, 5.0))
	# Keep pickups well inside the tighter intersection-focused camera framing bounds
	bounds = bounds.grow(-2.5)
	if bounds.size.x < 22.0 or bounds.size.y < 22.0:
		bounds = Rect2(seed_pos - Vector2(18.0, 22.0), Vector2(36.0, 44.0))
	for attempt in 80:
		var cand := Vector2(
			rng.randf_range(bounds.position.x, bounds.end.x),
			rng.randf_range(bounds.position.y, bounds.end.y)
		)
		if _pickup_spot_clear(cand):
			return cand
	# Fallback well inside the town meadow near the first intersection
	var center: Vector2 = bounds.get_center()
	for r_probe in [12.0, 16.0, 20.0, 24.0]:
		for k in 12:
			var ang: float = TAU * float(k) / 12.0
			var fallback: Vector2 = center + Vector2.from_angle(ang) * float(r_probe)
			if _pickup_spot_clear(fallback):
				return fallback
	return center + Vector2(18.0, -18.0)


func _pickup_spot_clear(p: Vector2) -> bool:
	for r in world.roads:
		if world._dist_to_road(p, r) < world.tuning.box_size + 5.5:
			return false
	for n in world.intersections:
		if n.pos.distance_to(p) < n.half * 2.5 + 4.0:
			return false
	for h in world.houses:
		if world.house_center(h).distance_to(p) < 7.5:
			return false
	for existing in pickups:
		if existing.pos.distance_to(p) < 12.0:
			return false
	return true


## Tap an on-map upgrade pickup near `world_pos`. Opens Bargain Draft immediately.
func tap_pickup(world_pos: Vector2) -> bool:
	if state != State.PLAYING and state != State.EXPANDING:
		return false
	var best_idx := -1
	var best_d := pickup_radius()
	for i in pickups.size():
		var d: float = pickups[i].pos.distance_to(world_pos)
		if d <= best_d:
			best_d = d
			best_idx = i
	if best_idx < 0:
		return false
	var picked: Dictionary = pickups[best_idx]
	pickups.remove_at(best_idx)
	_active_pickup = picked
	world.stats.pickups += 1
	world.spawning_enabled = false
	_open_draft(false)
	return true


func _open_draft(_is_bargain = null) -> void:
	draft_is_bargain = false
	draft_offers = _build_draft(false)
	if draft_offers.is_empty():
		_active_pickup = {}
		world.spawning_enabled = true
		state = State.PLAYING
		return
	state = State.DRAFTING


## Put the active pickup back onto the map and resume playing.
func dismiss_draft() -> void:
	if state != State.DRAFTING:
		return
	if not _active_pickup.is_empty():
		pickups.append(_active_pickup)
		_active_pickup = {}
	draft_offers = []
	draft_is_bargain = false
	pending_offer = {}
	placing = ""
	world.spawning_enabled = true
	state = State.PLAYING


func _build_draft(is_bargain: bool = false) -> Array:
	var pool: Array = cards.filter(func(c): return _usable(c) and (c.id != "extra_life" or world.lives < world.tuning.lives))
	if pool.is_empty():
		return []
	var chosen_cards: Array = []
	var remaining := pool.duplicate()
	while chosen_cards.size() < 3 and not remaining.is_empty():
		var picked: Dictionary = _weighted_pick(remaining)
		chosen_cards.append(picked)
		remaining.erase(picked)

	# Pure upgrade drafts (no curses)
	var offers: Array = []
	for i in chosen_cards.size():
		var c: Dictionary = chosen_cards[i]
		offers.append({"card": str(c.id), "curse": ""})
	return offers


func _weighted_pick(pool: Array) -> Dictionary:
	var total := 0.0
	for c in pool:
		total += float(c.get("weight", 1))
	var r := rng.randf() * total
	for c in pool:
		r -= float(c.get("weight", 1))
		if r < 0.0:
			return c
	return pool[0]


func _shuffle(arr: Array) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var t = arr[i]
		arr[i] = arr[j]
		arr[j] = t


func _usable(def: Dictionary) -> bool:
	if def.target == "spot":
		return world.can_build_random_house()
	if def.target == "link":
		return not world.road_candidates().is_empty()
	return def.target == "none" or not valid_targets(def.id).is_empty()


## Player picked one of the 3 draft offers.
func choose_draft(index: int) -> bool:
	if state != State.DRAFTING or index < 0 or index >= draft_offers.size():
		return false
	var offer: Dictionary = draft_offers[index]
	var def := card_def(offer.card)
	if def.is_empty():
		return false
	if def.target == "none":
		world.apply_card(offer.card, 0)
		given[offer.card] = given.get(offer.card, 0) + 1
		if offer.curse != "":
			world.apply_curse(offer.curse)
		world.stats.cards_played += 1
		draft_offers = []
		draft_is_bargain = false
		_active_pickup = {}
		pending_offer = {}
		placing = ""
		world.spawning_enabled = true
		state = State.PLAYING
		return true
	pending_offer = offer
	placing = offer.card
	state = State.PLACING
	return true


## Back out of placement to pick a different card from the draft.
func cancel_placing() -> void:
	if state != State.PLACING:
		return
	pending_offer = {}
	placing = ""
	state = State.DRAFTING


func _finish_placing() -> void:
	given[placing] = given.get(placing, 0) + 1
	var curse_id: String = pending_offer.get("curse", "")
	if curse_id != "":
		world.apply_curse(curse_id)
	placing = ""
	pending_offer = {}
	_active_pickup = {}
	draft_offers = []
	draft_is_bargain = false
	world.stats.cards_played += 1
	world.spawning_enabled = true
	state = State.PLAYING


func place_at(p: Vector2) -> bool:
	if state != State.PLACING or card_def(placing).get("target", "") != "spot" or not world.build_house(p):
		return false
	_finish_placing()
	return true


func place_target(target: int) -> bool:
	if state != State.PLACING or not world.apply_card(placing, target):
		return false
	_finish_placing()
	return true


func place_link(candidate: Dictionary) -> bool:
	if state != State.PLACING or card_def(placing).get("target", "") != "link" or not world.build_candidate(candidate):
		return false
	_finish_placing()
	return true


func valid_targets(card_id: String) -> Array:
	var def := card_def(card_id)
	if def.is_empty():
		return []
	var ids: Array = []
	match def.target:
		"intersection":
			ids = world.intersections.filter(func(n): return not n.is_link_secondary).map(func(n): return n.id)
		"road":
			ids = world.roads.filter(func(r): return not bool(r.get("median_bridge", false))).map(func(r): return r.index)
		"house":
			ids = world.houses.map(func(h): return h.id)
		"none":
			ids = [0]
	return ids.filter(func(t): return world.can_apply(card_id, t))


## Progress 0..1 toward the next wave expansion/pickup.
func wave_progress() -> float:
	var prev_target := 0
	if wave > 1:
		var t := BASE_WAVE_TARGET
		for w in range(2, wave):
			t += BASE_WAVE_TARGET + w * 5
		prev_target = t
	var span := maxf(float(wave_target - prev_target), 1.0)
	return clampf(float(world.stats.completed - prev_target) / span, 0.0, 1.0)


func cars_to_next_wave() -> int:
	return maxi(wave_target - int(world.stats.completed), 0)
