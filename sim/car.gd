extends RefCounted
## A car and its trip. `s` is the position of the car's front bumper.
## The route is the list of lanes it will drive; the trip starts at an outside
## entry or a house and ends at an outside exit or a house.

const Geo = preload("res://sim/geo.gd")

enum Place { LANE, BOX }

var id := 0
var color_idx := -1
var place := Place.LANE
var lane = null
var s := 0.0

var route: Array = []
var route_idx := 0

# Set while crossing an intersection.
var node = null
var from_arm := 0
var to_arm := 0
var movement = null

var origin_house = null # House or null (= outside edge)
var origin_stall := -1 # Parking lot stall index (0..capacity-1) when exiting a parking lot
var dest_house = null # House or null (= outside edge)

var wait_time := 0.0 # continuous time spent stopped
var release_wait := 0.0 # wait_time preserved across the stop_offset launch gap into the box
var stopped := false
var pace := 0.0 # current speed; builds up towards `speed` after a stop
var prev_pace := 0.0 # previous tick speed for squash/stretch telemetry
var launch_delay := 0.0 # brief domino reaction ripple before moving behind a departing leader
var braking := false # true when stopped or decelerating noticeably
var spawn_age := 0.0 # seconds since placed on map (for driveway pull-out animation)
var prev_pos := Vector2.ZERO # previous tick body centre for 120Hz interpolation
var prev_heading := Vector2.RIGHT
var cur_pos := Vector2.ZERO # current tick body centre for 120Hz interpolation
var cur_heading := Vector2.RIGHT
var has_pose := false

var type_id := "car"
var speed := 6.0 # own cruising speed
var length := 3.4
var gap_behind := 4.0 # front-to-front distance a follower must keep
var burst := false # part of an early-risers group; exempt from backlog overflow
var delivery := false # visits houses (dest_house) then leaves
var dwell := 0.0 # time left stopped at a delivery house
var deliveries := 0
var total_wait := 0.0 # seconds spent stopped over the whole trip
var urgent := false # an ambulance: must arrive before its deadline, goes first at stop signs
var done := false # completed its trip or exploded
var deadline := 0.0 # seconds an ambulance has left
var deadline_max := 1.0
var crashed := false
var crash_hp := 0 # taps left to clear a crash
var convoy_id := 0 # non-zero for VIP motorcade cars
var visited_lot := false # true after departing a parking lot (prevents infinite lot-to-lot loops)
var honk_cooldown := 0.0 # countdown before emitting next impatience honk


func next_lane():
	return route[route_idx + 1] if route_idx + 1 < route.size() else null


func is_on_last_lane() -> bool:
	return route_idx == route.size() - 1


## Upcoming or current turn direction: -1 left, 0 straight, +1 right.
func turn_intent() -> int:
	if place == Place.BOX:
		if node == null or from_arm < 0 or to_arm < 0 or from_arm >= node.arms.size() or to_arm >= node.arms.size():
			return 0
		return _arm_turn(node, from_arm, to_arm)
	if is_on_last_lane():
		if dest_house != null and lane != null:
			var dist: float = dest_house.home_s - s
			if delivery:
				if dist >= 0.0 and dist <= 12.0:
					return 1 if lane.loading_bay else -1
			elif dist >= 0.0 and dist <= 14.0:
				return 1 if dest_house.home_lane == dest_house.lane else -1 # right blinker on narrow one-way curb, else left
		return 0
	if lane == null or lane.to_node == null:
		return 0
	if lane.length - s > 18.0:
		return 0
	var nxt = next_lane()
	if nxt == null or nxt.from_arm < 0 or lane.to_arm < 0:
		return 0
	return _arm_turn(lane.to_node, lane.to_arm, nxt.from_arm)


static func _arm_turn(n, f_arm: int, t_arm: int) -> int:
	var h0: Vector2 = -n.arms[f_arm].dir
	var h1: Vector2 = n.arms[t_arm].dir
	var side: float = h1.dot(Geo.right_of(h0))
	if side > 0.35:
		return 1
	if side < -0.35:
		return -1
	return 0
