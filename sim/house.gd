extends RefCounted
## A house beside a road. Its cars depart on `lane` at `lane_s` and come home
## on the opposite lane, stopping at `home_s`.
## Buildings upgrade through levels as delivery trucks stop at them:
##   Level 1: Cottage
##   Level 2: Shop / Cafe
##   Level 3: Town Hub (also flagged via `is_hub`)

var id := 0
var lane = null
var lane_s := 0.0
var home_lane = null
var home_s := 0.0
var residents := 0
var at_home := 0
var burst := false # early risers: next departure sends everyone at once
var away := 0 # cars that left in the morning and have reached the outside
var level := 1 # 1 = Cottage, 2 = Shop/Cafe, 3 = Town Hub
var deliveries := 0 # total truck deliveries received
var is_hub := false # true at Level 3 (or via Grand Opening curse)
var surge_timer := 0.0 # Shift Change curse: countdown ring before commuter burst


func _init(p_id: int, p_lane, p_lane_s: float, p_residents: int) -> void:
	id = p_id
	lane = p_lane
	lane_s = p_lane_s
	home_lane = p_lane.opposite
	home_s = home_lane.closest_s(lane.point_at(p_lane_s)).s
	residents = p_residents
	at_home = p_residents
