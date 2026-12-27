extends RefCounted
## A roadside building beside a road:
##   kind == "house":       cottage that sends & receives commuters (Lv1 -> Lv2 -> Lv3 Hub)
##   kind == "parking_lot": variable 3-5 stall lot; fills up, manual release >= 1 car, auto-bursts when full
##   kind == "shop":        cafe/shop pure destination (cars arrive here, never spawn out)
##   kind == "office":      modern office pure destination (cars arrive here, never spawn out)

const BURST_DELAY := 3.0

var id := 0
var kind := "house"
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
var capacity := 4 # Parking lot stall count (3..5)
var parked: Array = [] # [{color_idx, type_id, speed, length}]
var burst_timer := 0.0 # Countdown once full before auto-burst


func _init(p_id: int, p_lane, p_lane_s: float, p_residents: int, p_kind: String = "house", p_capacity: int = 4) -> void:
	id = p_id
	kind = p_kind
	lane = p_lane
	lane_s = p_lane_s
	capacity = clampi(p_capacity, 3, 5)
	if p_lane.opposite == null or p_lane.opposite.one_way_closed:
		# Narrow one-way scenic road: cars pull off and re-enter the same lane on the right curb
		home_lane = p_lane
		home_s = p_lane_s
	else:
		home_lane = p_lane.opposite
		home_s = home_lane.closest_s(p_lane.point_at(p_lane_s)).s
	if is_destination_only() or is_parking_lot():
		residents = 0
		at_home = 0
	else:
		residents = p_residents
		at_home = p_residents


func is_parking_lot() -> bool:
	return kind == "parking_lot"


func is_destination_only() -> bool:
	return kind == "shop" or kind == "office"


func can_spawn_commuter() -> bool:
	return kind == "house"


func can_accept_parked() -> bool:
	return kind == "parking_lot" and parked.size() < capacity


func can_manual_release() -> bool:
	return kind == "parking_lot" and not parked.is_empty()
