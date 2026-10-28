extends RefCounted
## A house beside a road. Its cars depart on `lane` at `lane_s` and come home
## on the opposite lane, stopping at `home_s`.

var id := 0
var lane = null
var lane_s := 0.0
var home_lane = null
var home_s := 0.0
var residents := 0
var at_home := 0
var burst := false # early risers: next departure sends everyone at once
var away := 0 # cars that left in the morning and have reached the outside


func _init(p_id: int, p_lane, p_lane_s: float, p_residents: int) -> void:
	id = p_id
	lane = p_lane
	lane_s = p_lane_s
	home_lane = p_lane.opposite
	home_s = home_lane.length - p_lane_s
	residents = p_residents
	at_home = p_residents
