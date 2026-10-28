extends RefCounted
## Turns a map description (see data/maps/*.json) into intersections, lanes,
## roads and houses.
##
## Map format:
##   nodes:  [{id, pos: [x, y]}]
##   roads:  [{a, b}]                  road between two nodes, or
##           [{a, angle, length}]      road from node `a` out to the map edge
##                                     (angle in degrees, 0 = east, 90 = south)
##   houses: [{road, lane: "ab"|"ba", at, residents}]
##           `lane` is the lane the house's cars depart on, `at` the distance
##           along that lane from its start.

const Geo = preload("res://sim/geo.gd")
const Intersection = preload("res://sim/intersection.gd")
const Lane = preload("res://sim/lane.gd")
const House = preload("res://sim/house.gd")

const MIN_ARM_ANGLE := deg_to_rad(60.0)


static func load_file(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


## Returns {intersections, lanes, roads, houses}.
static func build(map: Dictionary, tuning) -> Dictionary:
	var nodes: Array = []
	var by_name := {}
	for i in map.nodes.size():
		var nd: Dictionary = map.nodes[i]
		var n = Intersection.new(i, str(nd.id), Vector2(nd.pos[0], nd.pos[1]))
		nodes.append(n)
		by_name[n.name] = n

	var road_defs: Array = map.roads
	var road_dirs: Array = []
	var incident := {} # node id -> [{road, dir}]
	for i in road_defs.size():
		var r: Dictionary = road_defs[i]
		var a = by_name[str(r.a)]
		var d: Vector2
		var b = null
		if r.has("b"):
			b = by_name[str(r.b)]
			d = (b.pos - a.pos).normalized()
		else:
			d = Vector2.from_angle(deg_to_rad(float(r.angle)))
		road_dirs.append(d)
		_add_incident(incident, a.id, i, d)
		if b != null:
			_add_incident(incident, b.id, i, -d)

	var arm_of := {} # "node:road" -> arm index
	for n in nodes:
		var list: Array = incident.get(n.id, [])
		list.sort_custom(func(x, y): return _arm_angle(x.dir) < _arm_angle(y.dir))
		for k in list.size():
			n.add_arm(list[k].dir)
			arm_of["%d:%d" % [n.id, list[k].road]] = k
		n.finalize(tuning.box_size, tuning.clearance_time)

	var lanes: Array = []
	var roads: Array = []
	var lw: float = tuning.box_size / 2.0
	for i in road_defs.size():
		var r: Dictionary = road_defs[i]
		var a = by_name[str(r.a)]
		var d: Vector2 = road_dirs[i]
		var arm_a = a.arms[arm_of["%d:%d" % [a.id, i]]]
		var ab
		var ba
		var b = null
		var p_b: Vector2
		if r.has("b"):
			b = by_name[str(r.b)]
			var arm_b = b.arms[arm_of["%d:%d" % [b.id, i]]]
			ab = _lane(lanes, arm_a.out_point, arm_b.in_point)
			ba = _lane(lanes, arm_b.out_point, arm_a.in_point)
			ab.to_node = b
			ab.to_arm = arm_b.index
			ba.from_node = b
			ba.from_arm = arm_b.index
			arm_b.in_lane = ab
			arm_b.out_lane = ba
			p_b = b.pos
		else:
			p_b = a.pos + d * float(r.length)
			ab = _lane(lanes, arm_a.out_point, p_b + Geo.right_of(d) * lw / 2.0)
			ba = _lane(lanes, p_b + Geo.right_of(-d) * lw / 2.0, arm_a.in_point)
		ab.from_node = a
		ab.from_arm = arm_a.index
		ba.to_node = a
		ba.to_arm = arm_a.index
		arm_a.out_lane = ab
		arm_a.in_lane = ba
		ab.opposite = ba
		ba.opposite = ab
		roads.append({"index": i, "a": a, "b": b, "p_a": a.pos, "p_b": p_b, "dir": d,
			"lane_ab": ab, "lane_ba": ba})

	var houses: Array = []
	for h in map.get("houses", []):
		var road: Dictionary = roads[int(h.road)]
		var lane = road.lane_ab if h.lane == "ab" else road.lane_ba
		var residents := int(h.get("residents", tuning.house_residents))
		houses.append(House.new(houses.size(), lane, float(h.at), residents))

	return {"intersections": nodes, "lanes": lanes, "roads": roads, "houses": houses}


## Human-readable problems with a built network; empty if it is sound.
static func validate(net: Dictionary) -> Array:
	var problems: Array = []
	for n in net.intersections:
		if n.arms.size() < 2:
			problems.append("intersection %s has fewer than 2 arms" % n.name)
		for i in n.arms.size():
			var a: Vector2 = n.arms[i].dir
			var b: Vector2 = n.arms[(i + 1) % n.arms.size()].dir
			if n.arms.size() > 1 and absf(a.angle_to(b)) < MIN_ARM_ANGLE:
				problems.append("intersection %s arms %d and %d are too close" % [n.name, i, (i + 1) % n.arms.size()])
	for lane in net.lanes:
		if lane.length < 8.0:
			problems.append("lane %d is too short (%.1f)" % [lane.id, lane.length])
	for h in net.houses:
		if h.lane_s < 3.0 or h.lane_s > h.lane.length - 3.0:
			problems.append("house %d is too close to a road end" % h.id)
	return problems


static func _arm_angle(dir: Vector2) -> float:
	var a := dir.angle()
	return PI if a < -PI + 0.0001 else a


static func _add_incident(incident: Dictionary, node_id: int, road: int, dir: Vector2) -> void:
	if not incident.has(node_id):
		incident[node_id] = []
	incident[node_id].append({"road": road, "dir": dir})


static func _lane(lanes: Array, start: Vector2, end: Vector2):
	var lane = Lane.new()
	lane.id = lanes.size()
	lane.setup(start, end)
	lanes.append(lane)
	return lane
