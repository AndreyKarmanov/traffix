extends RefCounted
## One direction of one road. s=0 at `start`, s=length at `end` (the stop line
## when the lane ends at an intersection). `cars` is ordered front first.
## A lane with no from_node is an entry from outside the map; with no to_node
## it is an exit to the outside.

var id := 0
var length := 0.0
var start := Vector2.ZERO
var end := Vector2.ZERO
var heading := Vector2.RIGHT
var from_node = null
var from_arm := -1
var to_node = null
var to_arm := -1
var opposite = null
var cars: Array = []
var speed_mult := 1.0


func setup(p_start: Vector2, p_end: Vector2) -> void:
	start = p_start
	end = p_end
	length = start.distance_to(end)
	heading = (end - start).normalized()


func is_entry() -> bool:
	return from_node == null


func is_exit() -> bool:
	return to_node == null


func point_at(s: float) -> Vector2:
	return start + heading * clampf(s, 0.0, length)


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
