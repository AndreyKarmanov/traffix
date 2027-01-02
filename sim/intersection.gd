extends RefCounted
## A node of the road network where any number of roads (arms) meet.
## Arms are sorted clockwise. Around the box perimeter the lane endpoints run
## in_0, out_0, in_1, out_1, ... which lets conflicts be decided by chord crossing.
## Supports half-width narrow one-way arms (`one_way`: 0=two-way, +1=out-only, -1=in-only).

const Geo = preload("res://sim/geo.gd")
const Path = preload("res://sim/path.gd")
const TrafficLight = preload("res://sim/traffic_light.gd")


enum Ctl { LIGHT, STOP, ROUNDABOUT, MERGE }


class Arm:
	extends RefCounted
	var index := 0
	var dir := Vector2.ZERO # outward from the intersection centre
	var one_way := 0 # 0 = two-way, +1 = 1-way outbound-only, -1 = 1-way inbound-only
	var is_median := false # true on internal median arms of a linked divided boulevard crossing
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
var last_merged_arm := -1 # zipper alternation memory for Ctl.MERGE
var yield_arm := -1 # secondary ramp arm on Ctl.MERGE (draws yield triangles)
var linked_partner = null # paired Intersection for divided boulevard crossings
var is_link_secondary := false # true on second half so pair acts as 1 light
var median_lanes: Array = [] # internal median lanes cleared before linked phase flips
var force_control := -1 # optional explicit control override (e.g. Ctl.MERGE)

var _movements := {}


func _init(p_id: int, p_name: String, p_pos: Vector2) -> void:
	id = p_id
	name = p_name
	pos = p_pos


func add_arm(dir: Vector2, p_one_way: int = 0, p_is_median: bool = false) -> void:
	var arm := Arm.new()
	arm.index = arms.size()
	arm.dir = dir.normalized() if dir.length_squared() > 0.0001 else Vector2.RIGHT
	arm.one_way = p_one_way
	arm.is_median = p_is_median
	arms.append(arm)


## Add an arm in clockwise order after the node is finalized (a new road).
## Returns {arm, map} where map sends each old arm index to its new index.
func insert_arm(dir: Vector2, box_size: float, clearance_time: float, p_one_way: int = 0, p_is_median: bool = false) -> Dictionary:
	var old := {}
	for arm in arms:
		old[arm] = arm.index
	var fresh := Arm.new()
	fresh.dir = dir.normalized() if dir.length_squared() > 0.0001 else Vector2.RIGHT
	fresh.one_way = p_one_way
	fresh.is_median = p_is_median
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
	var in_arms: Array = []
	var out_arms: Array = []
	var all_ow: bool = arms.size() == 3
	for arm in arms:
		if arm.one_way == 0:
			all_ow = false
		if arm.one_way != 1 and not arm.is_median:
			in_arms.append(arm.index)
		if arm.one_way != -1:
			out_arms.append(arm.index)
	var pure_fork: bool = all_ow and (in_arms.size() == 1 or out_arms.size() == 1)
	if pure_fork:
		var min_ang: float = PI
		for i in arms.size():
			var a_i: Vector2 = arms[i].dir
			var a_j: Vector2 = arms[(i + 1) % arms.size()].dir
			min_ang = minf(min_ang, absf(a_i.angle_to(a_j)))
		half = box_size * (0.54 if min_ang < deg_to_rad(60.0) else 0.38)
	else:
		half = box_size * 0.5
	lane_width = box_size / 2.0
	for arm in arms:
		if arm.one_way != 0:
			# Standalone 1-way carriageway meets the intersection centered on its arm axis
			arm.in_point = pos + arm.dir * half
			arm.out_point = pos + arm.dir * half
		else:
			arm.in_point = pos + arm.dir * half + Geo.right_of(-arm.dir) * lane_width / 2.0
			arm.out_point = pos + arm.dir * half + Geo.right_of(arm.dir) * lane_width / 2.0
	_movements.clear()
	for a in arms:
		for b in arms:
			if a != b:
				_movements[a.index * 16 + b.index] = _make_path(a, b)
	yield_arm = -1
	var is_merge: bool = (all_ow and in_arms.size() == 2 and out_arms.size() == 1) or force_control == Ctl.MERGE
	if is_merge and in_arms.size() >= 2 and not out_arms.is_empty():
		control = Ctl.MERGE
		var out_dir: Vector2 = arms[int(out_arms[0])].dir
		var worst_dot: float = 2.0
		for ia in in_arms:
			var d: float = (-arms[int(ia)].dir).dot(out_dir)
			if d < worst_dot:
				worst_dot = d
				yield_arm = int(ia)
		light = TrafficLight.new(clearance_time, [in_arms])
	else:
		if control == Ctl.MERGE:
			control = Ctl.LIGHT
		light = TrafficLight.new(clearance_time, _build_phases())


func is_tappable() -> bool:
	return control == Ctl.LIGHT and light.is_tappable()


func is_free_fork() -> bool:
	return control == Ctl.MERGE or (control == Ctl.LIGHT and not light.is_tappable())


func is_linked_clear() -> bool:
	if not box_cars.is_empty():
		return false
	if linked_partner != null:
		if not linked_partner.box_cars.is_empty():
			return false
		for ml in median_lanes:
			if not ml.cars.is_empty():
				return false
	return true


func link_center() -> Vector2:
	return (pos + linked_partner.pos) * 0.5 if linked_partner != null else pos


## Stop signs and roundabouts need a real tappable junction, and replace the light.
func can_change_control() -> bool:
	return control == Ctl.LIGHT and arms.size() >= 3 and is_tappable() and not historic


func set_control(c: int) -> void:
	control = c
	if c == Ctl.ROUNDABOUT:
		for a in arms:
			for b in arms:
				if a != b:
					_movements[a.index * 16 + b.index] = _make_ring_path(a, b)


func tick(dt: float, clear_ok: bool = true) -> void:
	light.tick(dt, clear_ok and box_cars.is_empty())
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
	path.set_end_tangents(-a.dir, b.dir)
	var lead: float = a.in_point.distance_to(ring_in)
	for x in arms:
		if x == a:
			continue
		var off := fposmod(((x.in_point - pos).angle() - ang_in) * ring_step, TAU)
		if off < delta - 0.0001:
			path.pass_dist[x.index] = lead + r * off
	return path


## Smooth C1 cubic Bezier turn path matching exact arm entry/exit tangents.
func _make_path(a, b):
	var p0: Vector2 = a.in_point
	var p1: Vector2 = b.out_point
	var h0: Vector2 = -a.dir
	var h1: Vector2 = b.dir
	var dist := p0.distance_to(p1)
	var handle := clampf(dist * 0.42, half * 0.42, half * 1.15)
	var c1 := p0 + h0 * handle
	var c2 := p1 - h1 * handle
	return Path.from_cubic_bezier(p0, c1, c2, p1, 22)


## Only arms with incoming traffic participate in phases. Non-conflicting forks
## (such as split diverges) get a single free-flowing phase with zero light!
## Linked divided-boulevard crossings exclude internal median arms and keep
## Phase 0 = boulevard 1-way arms, Phase 1 = outer cross-street arms.
func _build_phases() -> Array:
	var in_arms: Array = []
	var out_arms: Array = []
	for arm in arms:
		if arm.one_way != 1 and not arm.is_median:
			in_arms.append(arm.index)
		if arm.one_way != -1:
			out_arms.append(arm.index)
	if in_arms.is_empty():
		return [[0]]
	if linked_partner != null:
		var blvd: Array = []
		var cross: Array = []
		for idx in in_arms:
			var a = arms[int(idx)]
			if a.one_way == -1:
				blvd.append(idx)
			else:
				cross.append(idx)
		if not blvd.is_empty() and not cross.is_empty():
			return [blvd, cross]
	if in_arms.size() == 1:
		return [in_arms]
	# If zero valid movement pairs across distinct incoming arms conflict, no signal is needed!
	var any_conflict := false
	for i in in_arms.size():
		if any_conflict:
			break
		var ia: int = in_arms[i]
		for j in range(i + 1, in_arms.size()):
			var ib: int = in_arms[j]
			for oa in out_arms:
				if oa == ia:
					continue
				for ob in out_arms:
					if ob == ib:
						continue
					if conflicts(ia, oa, ib, ob):
						any_conflict = true
						break
				if any_conflict:
					break
			if any_conflict:
				break
	if not any_conflict:
		return [in_arms]
	# Two phases: the two most opposite incoming arms together, remaining incoming arms together
	var best: Array = [in_arms[0], in_arms[1]]
	var best_dot := 2.0
	for i in in_arms.size():
		for j in range(i + 1, in_arms.size()):
			var ia: int = in_arms[i]
			var ib: int = in_arms[j]
			var d: float = arms[ia].dir.dot(arms[ib].dir)
			if d < best_dot - 0.001:
				best_dot = d
				best = [ia, ib]
	var rest: Array = []
	for idx in in_arms:
		if idx != best[0] and idx != best[1]:
			rest.append(idx)
	if rest.is_empty():
		return [best]
	return [best, rest]
