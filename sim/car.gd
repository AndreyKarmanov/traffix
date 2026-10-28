extends RefCounted
## A car and its trip. `s` is the position of the car's front bumper.
## The route is the list of lanes it will drive; the trip starts at an outside
## entry or a house and ends at an outside exit or a house.

enum Place { LANE, BOX }

var id := 0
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
var dest_house = null # House or null (= outside edge)

var wait_time := 0.0 # continuous time spent stopped
var stopped := false


func next_lane():
	return route[route_idx + 1] if route_idx + 1 < route.size() else null


func is_on_last_lane() -> bool:
	return route_idx == route.size() - 1
