extends RefCounted
## A node of the road network where any number of roads (arms) meet.
## Arms are sorted clockwise. Around the box perimeter the lane endpoints run
## in_0, out_0, in_1, out_1, ... which lets conflicts be decided by chord crossing.

const Geo = preload("res://sim/geo.gd")
const Path = preload("res://sim/path.gd")
const TrafficLight = preload("res://sim/traffic_light.gd")


enum Ctl { LIGHT, STOP, ROUNDABOUT }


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
var control := Ctl.LIGHT
var right_on_red := false
var auto_interval := 0.0 # >0: the light switches itself this often
var auto_timer := 0.0
var box_speed_mult := 1.0
var patience := 0.0 # extra seconds cars may wait here before exploding
var construction := 0 # taps left to clear roadworks; 0 = open
var wear := 0 # cars until an automatic control wears out; 0 = permanent or none
var wear_max := 0
var ring_step := -1 # roundabout travel: -1 = decreasing angle (counter-clockwise on screen)
var half := 3.0
var lane_width := 3.0
var siren_override := false # ambulances automatically trigger green on approach
var historic := false # Historic Plaza curse: no upgrades here, 2x score on crossing
var green_phase_clears := 0 # waiting cars cleared during current green phase
var green_phase_had_queue := false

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


## Add an arm in clockwise order after the node is finalized (a new road).
## Returns {arm, map} where map sends each old arm index to its new index.
func insert_arm(dir: Vector2, box_size: float, clearance_time: float) -> Dictionary:
	var old := {}
	for arm in arms:
		old[arm] = arm.index
	var fresh := Arm.new()
	fresh.dir = dir
	arms.append(fresh)
	arms.sort_custom(func(x, y): return Geo.arm_angle(x.dir) < Geo.arm_angle(y.dir))
	for i in arms.size():
		arms[i].index = i
	var mapping := {}
	for arm in old:
		mapping[old[arm]] = arm.index
	finalize(box_size, clearance_time)
	if control == Ctl.ROUNDABOUT:
		set_control(Ctl.ROUNDABOUT)
	return {"arm": fresh, "map": mapping}


## Back to a plain light (an automatic control wore out).
func wear_out(box_size: float, clearance_time: float) -> void:
	control = Ctl.LIGHT
	auto_interval = 0.0
	auto_timer = 0.0
	wear = 0
	wear_max = 0
	finalize(box_size, clearance_time)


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


func is_tappable() -> bool:
	return control == Ctl.LIGHT and light.is_tappable()


## Stop signs and roundabouts need a real junction, and replace the light.
func can_change_control() -> bool:
	return control == Ctl.LIGHT and arms.size() >= 3 and not historic


func set_control(c: int) -> void:
	control = c
	if c == Ctl.ROUNDABOUT:
		for a in arms:
			for b in arms:
				if a != b:
					_movements[a.index * 16 + b.index] = _make_ring_path(a, b)


func tick(dt: float) -> void:
	light.tick(dt, box_cars.is_empty())
	if control == Ctl.LIGHT and auto_interval > 0.0 and light.is_tappable():
		auto_timer += dt
		if auto_timer >= auto_interval:
			auto_timer = 0.0
			light.tap()


func tap() -> void:
	auto_timer = 0.0
	light.tap()


## A turn of roughly 90 degrees or more towards the driver's right.
func is_right_turn(from_arm: int, to_arm: int) -> bool:
	var h0: Vector2 = -arms[from_arm].dir
	return arms[to_arm].dir.dot(Geo.right_of(h0)) > 0.4


func ring_radius() -> float:
	return half * 0.8


## Roundabout: whether a car `b` already in the box still blocks entry from `from_arm`.
func ring_blocked(from_arm: int, b, gap: float) -> bool:
	if b.from_arm == from_arm:
		return false
	var pd: Dictionary = b.movement.pass_dist
	return pd.has(from_arm) and b.s < pd[from_arm] + gap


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
	return fposmod(x - a, m) < fposmod(b - a, m)


func _make_ring_path(a, b):
	var r := ring_radius()
	var ang_in: float = (a.in_point - pos).angle()
	var ang_out: float = (b.out_point - pos).angle()
	var ring_in := pos + Vector2.from_angle(ang_in) * r
	var ring_out := pos + Vector2.from_angle(ang_out) * r
	var delta := fposmod((ang_out - ang_in) * ring_step, TAU)
	var pts: Array = [a.in_point, ring_in]
	var n := maxi(2, int(ceil(delta / 0.2)))
	for i in range(1, n):
		pts.append(pos + Vector2.from_angle(ang_in + ring_step * delta * i / n) * r)
	pts.append(ring_out)
	pts.append(b.out_point)
	var path = Path.from_points(pts)
	var lead: float = a.in_point.distance_to(ring_in)
	for x in arms:
		if x == a:
			continue
		var off := fposmod(((x.in_point - pos).angle() - ang_in) * ring_step, TAU)
		if off < delta - 0.0001:
			path.pass_dist[x.index] = lead + r * off
	return path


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
