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
var pace := 0.0 # current speed; builds up towards `speed` after a stop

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


func next_lane():
	return route[route_idx + 1] if route_idx + 1 < route.size() else null


func is_on_last_lane() -> bool:
	return route_idx == route.size() - 1
