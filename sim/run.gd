extends RefCounted
## A roguelike run: endless traffic that speeds up, with cards that drop onto the
## map and must be picked up. Owns the World; the renderer and input call into this.

const World = preload("res://sim/world.gd")
const Tuning = preload("res://sim/tuning.gd")

enum State { PLAYING, PLACING, OVER }

const CARDS_PATH := "res://data/cards.json"
const RUN_PATH := "res://data/run.json"

var world
var rng := RandomNumberGenerator.new()
var state := State.PLAYING
var pickups: Array = [] # {card, pos, age, ttl} lying on the map
var placing := "" # card waiting for the player to choose where it goes (the game is paused meanwhile)
var cards: Array = []
var settings: Dictionary = {}
var given: Dictionary = {} # card id -> copies handed out (hand, map or played)
var _next_drop := 0


func _init(p_tuning = null, seed_value: int = 1, map = null, p_cards = null, p_settings = null) -> void:
	rng.seed = seed_value
	var tuning = p_tuning if p_tuning != null else Tuning.load_default()
	world = World.new(tuning, seed_value, map)
	world.flow = true
	cards = p_cards if p_cards != null else _load_list(CARDS_PATH, "cards")
	settings = p_settings if p_settings != null else _load_dict(RUN_PATH)
	_next_drop = int(settings.get("first_drop", 4))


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


## How many copies of a card the run has earned so far: a start amount plus one per `per_cars` cars.
func allowed(id: String) -> int:
	var def := card_def(id)
	return int(def.get("start", 1)) + int(world.stats.completed / maxf(float(def.get("per_cars", 25)), 1.0))


func supply_left(id: String) -> int:
	return allowed(id) - int(given.get(id, 0))


func advance(dt: float) -> void:
	if state != State.PLAYING:
		return
	world.advance(dt)
	if world.is_game_over():
		state = State.OVER
		return
	for p in pickups:
		p.age += dt
	var kept: Array = []
	for p in pickups:
		if p.age >= p.ttl:
			given[p.card] -= 1 # the copy goes back into the supply
			world.events.append({"type": "pickup_expired", "at": p.pos})
		else:
			kept.append(p)
	pickups = kept
	if world.stats.completed >= _next_drop and pickups.size() < int(settings.get("max_pickups", 3)):
		if _spawn_pickup():
			_next_drop = world.stats.completed + rng.randi_range(int(settings.get("drop_gap_min", 5)), int(settings.get("drop_gap_max", 9)))


## A card id drawn by weight from those still in supply (and usable somewhere).
func _pick_card() -> String:
	var pool: Array = cards.filter(func(c): return supply_left(c.id) > 0 and _usable(c))
	if pool.is_empty():
		return ""
	var total := 0.0
	for c in pool:
		total += float(c.get("weight", 1))
	var r := rng.randf() * total
	for c in pool:
		r -= float(c.get("weight", 1))
		if r < 0.0:
			return c.id
	return pool[0].id


func _usable(def: Dictionary) -> bool:
	if def.target == "spot":
		return world.can_build_random_house()
	if def.target == "link":
		return not world.road_candidates().is_empty()
	return def.target == "none" or not valid_targets(def.id).is_empty()


func _spawn_pickup() -> bool:
	var id := _pick_card()
	if id == "":
		return false
	var pos := _random_spot()
	if pos == Vector2.INF:
		return false
	given[id] = given.get(id, 0) + 1
	pickups.append({"card": id, "pos": pos, "age": 0.0, "ttl": float(settings.get("pickup_ttl", 22.0))})
	world.events.append({"type": "pickup_dropped", "at": pos})
	return true


## A free patch of grass beside a road, away from houses, roads and other pickups.
func _random_spot() -> Vector2:
	var box: float = world.tuning.box_size
	for attempt in 40:
		var r = world.roads[rng.randi() % world.roads.size()]
		var side := 1.0 if rng.randf() < 0.5 else -1.0
		var base: Vector2 = r.p_a.lerp(r.p_b, rng.randf_range(0.2, 0.8))
		var p: Vector2 = base + Vector2(-r.dir.y, r.dir.x) * side * rng.randf_range(box + 1.5, box + 5.0)
		var ok := true
		for h in world.houses:
			ok = ok and world.house_center(h).distance_to(p) > 7.0
		for q in pickups:
			ok = ok and q.pos.distance_to(p) > 9.0
		for other in world.roads:
			ok = ok and World._dist_to_segment(p, other.p_a, other.p_b) > box / 2.0 + 2.5
		for n in world.intersections:
			ok = ok and n.pos.distance_to(p) > n.half * 2.0 + 3.0
		if ok:
			return p
	return Vector2.INF


## Pick up the pickup nearest to `p`. A card that needs a target pauses the game
## until the player chooses where it goes; the rest apply at once.
func collect_near(p: Vector2) -> bool:
	if state != State.PLAYING:
		return false
	var best := -1
	var best_d: float = float(settings.get("pickup_radius", 9.0))
	for i in pickups.size():
		var d: float = pickups[i].pos.distance_to(p)
		if d <= best_d:
			best = i
			best_d = d
	if best < 0:
		return false
	var id: String = pickups[best].card
	var def := card_def(id)
	pickups.remove_at(best)
	world.stats.pickups += 1
	if not _usable(def):
		given[id] -= 1 # nowhere to use it any more: back into the supply
		return true
	if def.target == "spot":
		world.build_random_house()
		world.stats.cards_played += 1
	elif def.target == "none":
		world.apply_card(id, 0)
		world.stats.cards_played += 1
	else:
		placing = id
		state = State.PLACING
	return true


func _finish_placing() -> void:
	placing = ""
	state = State.PLAYING
	world.stats.cards_played += 1


## Put the house being built at `p`. False if there is no room there.
func place_at(p: Vector2) -> bool:
	if state != State.PLACING or card_def(placing).get("target", "") != "spot" or not world.build_house(p):
		return false
	_finish_placing()
	return true


## Apply the pending card to an intersection, road or house.
func place_target(target: int) -> bool:
	if state != State.PLACING or not world.apply_card(placing, target):
		return false
	_finish_placing()
	return true


## Build the pending road: one of `world.road_candidates()`.
func place_link(candidate: Dictionary) -> bool:
	if state != State.PLACING or card_def(placing).get("target", "") != "link" or not world.build_candidate(candidate):
		return false
	_finish_placing()
	return true


## Every target id the card could be dropped on right now.
func valid_targets(card_id: String) -> Array:
	var def := card_def(card_id)
	if def.is_empty():
		return []
	var ids: Array = []
	match def.target:
		"intersection":
			ids = world.intersections.map(func(n): return n.id)
		"road":
			ids = world.roads.map(func(r): return r.index)
		"house":
			ids = world.houses.map(func(h): return h.id)
		"none":
			ids = [0]
	return ids.filter(func(t): return world.can_apply(card_id, t))
