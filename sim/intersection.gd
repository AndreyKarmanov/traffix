extends RefCounted
## A node of the road network where any number of roads (arms) meet.
## Arms are sorted clockwise. Around the box perimeter the lane endpoints run
## in_0, out_0, in_1, out_1, ... which lets conflicts be decided by chord crossing.

const Geo = preload("res://sim/geo.gd")
const Path = preload("res://sim/path.gd")
const TrafficLight = preload("res://sim/traffic_light.gd")


class Arm:
	extends RefCounted
	var index := 0
	var dir := Vector2.ZERO # outward from the intersection centre
	var in_point := Vector2.ZERO # where the arriving lane meets the box
	var out_point := Vector2.ZERO # where the leaving lane starts
	var in_lane = null
	var out_lane = null


var id := 0
var name := ""
var pos := Vector2.ZERO
var arms: Array = []
var box_cars: Array = []
var light
var half := 3.0
var lane_width := 3.0

var _movements := {}


func _init(p_id: int, p_name: String, p_pos: Vector2) -> void:
	id = p_id
	name = p_name
	pos = p_pos


func add_arm(dir: Vector2) -> void:
	var arm := Arm.new()
	arm.index = arms.size()
	arm.dir = dir
	arms.append(arm)


## Call once all arms are added.
func finalize(box_size: float, clearance_time: float) -> void:
	half = box_size / 2.0
	lane_width = box_size / 2.0
	for arm in arms:
		arm.in_point = pos + arm.dir * half + Geo.right_of(-arm.dir) * lane_width / 2.0
		arm.out_point = pos + arm.dir * half + Geo.right_of(arm.dir) * lane_width / 2.0
	for a in arms:
		for b in arms:
			if a != b:
				_movements[a.index * 16 + b.index] = _make_path(a, b)
	light = TrafficLight.new(clearance_time, _build_phases())


func movement(from_arm: int, to_arm: int):
	return _movements[from_arm * 16 + to_arm]


func box_length(from_arm: int, to_arm: int) -> float:
	return movement(from_arm, to_arm).length


## Whether two movements cannot safely be in the box at the same time.
func conflicts(from_a: int, to_a: int, from_b: int, to_b: int) -> bool:
	if from_a == from_b:
		return false # same lane, single file
	if to_a == to_b:
		return true # merge
	var p := from_a * 2
	var q := to_a * 2 + 1
	var r := from_b * 2
	var s := to_b * 2 + 1
	return _between(r, p, q) != _between(s, p, q)


func _between(x: int, a: int, b: int) -> bool:
	var m := arms.size() * 2
	return posmod(x - a, m) < posmod(b - a, m)


func _make_path(a, b):
	var p0: Vector2 = a.in_point
	var p1: Vector2 = b.out_point
	var h0: Vector2 = -a.dir
	var h1: Vector2 = b.dir
	var c := (p0 + p1) / 2.0
	var cr := h0.cross(h1)
	if absf(cr) > 0.05:
		var t := (p1 - p0).cross(h1) / cr
		if t > 0.0 and t < half * 4.0:
			c = p0 + h0 * t
	return Path.from_bezier(p0, c, p1)


## Arms roughly opposite each other share a phase; everything else goes alone.
## A node with two or fewer arms has no conflicts and needs no light.
func _build_phases() -> Array:
	if arms.size() <= 2:
		var all: Array = []
		for arm in arms:
			all.append(arm.index)
		return [all]
	# at most two phases: the two most opposite arms together, everyone else together
	var best := [0, 1]
	var best_dot := 2.0
	for i in arms.size():
		for j in range(i + 1, arms.size()):
			var d: float = arms[i].dir.dot(arms[j].dir)
			if d < best_dot - 0.001:
				best_dot = d
				best = [i, j]
	var rest: Array = []
	for i in arms.size():
		if i != best[0] and i != best[1]:
			rest.append(i)
	return [best, rest]
