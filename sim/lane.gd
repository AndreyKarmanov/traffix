extends RefCounted
## One direction of one road. s=0 at `start`, s=length at `end` (the stop line
## when the lane ends at an intersection). `cars` is ordered front first.
## A lane with no from_node is an entry from outside the map; with no to_node
## it is an exit to the outside. Supports both straight segments and smooth
## arc-length parameterized curved Paths.

const Path = preload("res://sim/path.gd")

var id := 0
var length := 0.0
var start := Vector2.ZERO
var end := Vector2.ZERO
var heading := Vector2.RIGHT
var path = null # Optional Path for curved lanes
var from_node = null
var from_arm := -1
var to_node = null
var to_arm := -1
var opposite = null
var cars: Array = []
var speed_mult := 1.0
var loading_bay := false # delivery trucks pull off the road and don't block traffic
var one_way_closed := false # opposing direction disabled by a one-way avenue
var freight_corridor := false # entry lane spawns heavy rigs frequently
var corridor_id := -1 # owning corridor index in world.roads
var is_standalone := false # true for genuine 1-way lanes with opposite == null
var is_median_bridge := false # internal median lane joining linked divided-crossing halves
var bridge_spans: Array = [] # [{"s0": float, "s1": float}] elevated overpass spans


func setup(p_start: Vector2, p_end: Vector2) -> void:
	path = null
	start = p_start
	end = p_end
	length = start.distance_to(end)
	heading = (end - start).normalized() if length > 0.0001 else Vector2.RIGHT


func setup_path(p_path) -> void:
	path = p_path
	length = path.length
	if path.points.size() >= 2:
		start = path.points[0]
		end = path.points[path.points.size() - 1]
		var diff := end - start
		heading = diff.normalized() if diff.length_squared() > 0.0001 else path.pose(0.0).heading
	else:
		start = Vector2.ZERO
		end = Vector2.ZERO
		heading = Vector2.RIGHT


func is_entry() -> bool:
	return from_node == null


func is_exit() -> bool:
	return to_node == null


func has_bridge() -> bool:
	return not bridge_spans.is_empty()


func is_elevated_at(s: float) -> bool:
	for sp in bridge_spans:
		if s >= float(sp.s0) and s <= float(sp.s1):
			return true
	return false


func is_one_way_solo() -> bool:
	return is_standalone or opposite == null or opposite.one_way_closed


func point_at(s: float) -> Vector2:
	if path != null:
		return path.pose(s).pos
	return start + heading * clampf(s, 0.0, length)


func heading_at(s: float) -> Vector2:
	if path != null:
		return path.pose(s).heading
	return heading


func pose_at(s: float) -> Dictionary:
	if path != null:
		return path.pose(s)
	return {"pos": point_at(s), "heading": heading}


## Returns {s, dist, pos, heading} of the closest point along this lane to `p`.
func closest_s(p: Vector2) -> Dictionary:
	if path == null or path.points.size() < 2:
		var ab := end - start
		var t := clampf((p - start).dot(ab) / maxf(ab.length_squared(), 0.0001), 0.0, 1.0)
		var pos := start + ab * t
		return {"s": t * length, "dist": p.distance_to(pos), "pos": pos, "heading": heading}
	var best_d := INF
	var best_s := 0.0
	var best_pos: Vector2 = path.points[0]
	for i in range(1, path.points.size()):
		var a: Vector2 = path.points[i - 1]
		var b: Vector2 = path.points[i]
		var ab: Vector2 = b - a
		var t: float = clampf((p - a).dot(ab) / maxf(ab.length_squared(), 0.0001), 0.0, 1.0)
		var pos: Vector2 = a + ab * t
		var d: float = p.distance_to(pos)
		if d < best_d:
			best_d = d
			best_pos = pos
			best_s = lerpf(float(path.cum[i - 1]), float(path.cum[i]), t)
	return {"s": best_s, "dist": best_d, "pos": best_pos, "heading": heading_at(best_s)}


func insert_car(car) -> void:
	var i := 0
	while i < cars.size() and cars[i].s > car.s:
		i += 1
	cars.insert(i, car)


## True if a car at `at_s`, needing `gap` behind itself, fits among the cars here.
func has_room_at(at_s: float, gap: float) -> bool:
	for c in cars:
		if c.s >= at_s:
			if c.s - at_s < c.gap_behind:
				return false
		elif at_s - c.s < gap:
			return false
	return true


func tail_s() -> float:
	return INF if cars.is_empty() else cars.back().s


## Where the front of a car joining at the start of this lane may be at most.
func tail_room() -> float:
	return INF if cars.is_empty() else cars.back().s - cars.back().gap_behind
