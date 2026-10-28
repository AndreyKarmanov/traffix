extends RefCounted

const Tuning = preload("res://sim/tuning.gd")
const World = preload("res://sim/world.gd")
const Car = preload("res://sim/car.gd")
const MapBuilder = preload("res://sim/map_builder.gd")
const Geometry = preload("res://render/geometry.gd")

var a


func _cross():
	return World.new(Tuning.new(), 1, MapBuilder.load_file("res://data/maps/cross.json"))


func _car_at(w, lane, s: float):
	var car = w.new_car([lane])
	car.s = s
	return car


func test_drives_on_the_right() -> void:
	var w = _cross()
	var n = w.intersections[0]
	# arms: N=0, E=1, S=2, W=3. Heading south on the N arm, the driver's right is west.
	var p: Vector2 = Geometry.front_pose(_car_at(w, n.arms[0].in_lane, 5.0)).pos
	a.is_true(p.x < 0.0 and p.y < 0.0, "N inbound on the west side")
	var q: Vector2 = Geometry.front_pose(_car_at(w, n.arms[0].out_lane, 5.0)).pos
	a.is_true(q.x > 0.0 and q.y < 0.0, "N outbound on the east side")
	var e: Vector2 = Geometry.front_pose(_car_at(w, n.arms[1].in_lane, 5.0)).pos
	a.is_true(e.y < 0.0 and e.x > 0.0, "E inbound on the north side")


func test_front_stops_at_the_stop_line_and_body_stays_behind() -> void:
	var w = _cross()
	var lane = w.intersections[0].arms[0].in_lane
	var car = _car_at(w, lane, lane.length)
	var front: Vector2 = Geometry.front_pose(car).pos
	a.near(front.y, -w.tuning.box_size / 2.0, 0.001, "front at the box edge")
	var body: Dictionary = Geometry.car_pose(car, w.tuning)
	a.near(body.pos.distance_to(front), w.tuning.car_length / 2.0, 0.001)
	a.is_true(body.pos.y < front.y, "body is on the approach side of the line")


func test_box_pose_follows_turn_headings() -> void:
	var w = _cross()
	var n = w.intersections[0]
	# N -> W is a right turn: starts heading south, ends heading west.
	var car = w.new_car([n.arms[0].in_lane, n.arms[3].out_lane])
	car.place = Car.Place.BOX
	car.movement = n.movement(0, 3)
	car.s = 0.0
	a.near(Geometry.front_pose(car).heading.distance_to(Vector2(0, 1)), 0.0, 0.05)
	car.s = car.movement.length
	a.near(Geometry.front_pose(car).heading.distance_to(Vector2(-1, 0)), 0.0, 0.05)


func test_houses_sit_off_the_road() -> void:
	var w = _cross()
	for h in w.houses:
		var c: Vector2 = Geometry.house_center(h, w.tuning)
		var lateral := minf(absf(c.x), absf(c.y))
		a.is_true(lateral > w.tuning.box_size / 2.0 + 2.5, "house clear of the road")


func test_houses_clear_the_road_on_diagonals() -> void:
	var w = World.new(Tuning.new(), 1, MapBuilder.load_file("res://data/maps/town.json"))
	for h in w.houses:
		var c: Vector2 = Geometry.house_center(h, w.tuning)
		for r in w.roads:
			var seg: Vector2 = r.p_b - r.p_a
			var t: float = clampf((c - r.p_a).dot(seg) / seg.length_squared(), 0.0, 1.0)
			var closest: Vector2 = r.p_a + seg * t
			var dist: float = c.distance_to(closest)
			# a house is never on any road's asphalt (road half-width = box/2)
			a.is_true(dist > w.tuning.box_size / 2.0 + 1.5, "house %d clear of road %d (%.1f)" % [h.id, r.index, dist])
