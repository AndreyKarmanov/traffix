extends RefCounted
## A roadside building beside a road:
##   kind == "house":       cottage that sends & receives commuters (Lv1 -> Lv2 -> Lv3 Hub)
##   kind == "parking_lot": variable 3-5 stall lot; fills up, manual release >= 1 car, auto-bursts when full
##   kind == "shop":        cafe/shop pure destination (cars arrive here, never spawn out)
##   kind == "office":      modern office pure destination (cars arrive here, never spawn out)

const BURST_DELAY := 3.0
const RELEASE_INTERVAL := 0.65

enum LotState { EMPTY, FILLING, FULL, RELEASING }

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
var parked: Array = [] # FIFO queue: [{color_idx, type_id, speed, length, stall}]
var burst_timer := 0.0 # Countdown once full before auto-burst
var lot_state: int = LotState.EMPTY
var release_cooldown := 0.0
var release_manual := false
var is_island := false # dual-side drive-through Island Courtyard inside a split median
var island_pos := Vector2.ZERO
var island_dir := Vector2.RIGHT
var alt_lane = null # opposite flanking lane for Island Courtyard fallback exit
var alt_s := 0.0


func _init(p_id: int, p_lane, p_lane_s: float, p_residents: int, p_kind: String = "house", p_capacity: int = 4, p_island: Dictionary = {}) -> void:
	id = p_id
	kind = p_kind
	capacity = clampi(p_capacity, 3, 5)
	if not p_island.is_empty():
		is_island = true
		island_pos = p_island.get("pos", Vector2.ZERO)
		var idir: Vector2 = p_island.get("dir", Vector2.RIGHT)
		island_dir = idir.normalized() if idir.length_squared() > 0.0001 else Vector2.RIGHT
		home_lane = p_island.get("home_lane", p_lane)
		home_s = float(p_island.get("home_s", p_lane_s))
		lane = p_island.get("exit_lane", p_lane)
		lane_s = float(p_island.get("exit_s", p_lane_s))
		alt_lane = home_lane
		alt_s = home_s
	else:
		lane = p_lane
		lane_s = p_lane_s
		if p_lane.is_one_way_solo():
			# Standalone 1-way road: cars pull off and re-enter the same lane on the right curb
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


func is_lot_releasing() -> bool:
	return kind == "parking_lot" and lot_state == LotState.RELEASING


func can_accept_parked() -> bool:
	return kind == "parking_lot" and (lot_state == LotState.EMPTY or lot_state == LotState.FILLING) and parked.size() < capacity


func can_manual_release() -> bool:
	return kind == "parking_lot" and (lot_state == LotState.FILLING or lot_state == LotState.FULL) and not parked.is_empty()


func reset_lot() -> void:
	parked.clear()
	lot_state = LotState.EMPTY
	burst_timer = 0.0
	release_cooldown = 0.0
	release_manual = false


func next_free_stall() -> int:
	var used: Dictionary = {}
	for entry in parked:
		var s: int = int(entry.get("stall", -1))
		if s >= 0:
			used[s] = true
	for idx in capacity:
		if not used.has(idx):
			return idx
	return -1


func park_car(entry: Dictionary) -> int:
	if kind != "parking_lot" or parked.size() >= capacity:
		return -1
	var stall_idx: int = int(entry.get("stall", -1))
	var occupied := false
	if stall_idx >= 0 and stall_idx < capacity:
		for existing in parked:
			if int(existing.get("stall", -1)) == stall_idx:
				occupied = true
				break
	if stall_idx < 0 or stall_idx >= capacity or occupied:
		stall_idx = next_free_stall()
	if stall_idx < 0:
		return -1
	var item: Dictionary = entry.duplicate()
	item["stall"] = stall_idx
	parked.append(item)
	if lot_state != LotState.RELEASING:
		if parked.size() >= capacity:
			lot_state = LotState.FULL
		else:
			lot_state = LotState.FILLING
	return stall_idx


func start_release(manual: bool) -> bool:
	if not can_manual_release():
		return false
	lot_state = LotState.RELEASING
	burst_timer = 0.0
	release_cooldown = 0.0
	release_manual = manual
	return true


func pop_next_parked() -> Dictionary:
	if parked.is_empty():
		lot_state = LotState.EMPTY
		release_cooldown = 0.0
		return {}
	var item: Dictionary = parked.pop_front()
	if parked.is_empty():
		lot_state = LotState.EMPTY
		burst_timer = 0.0
		release_cooldown = 0.0
		release_manual = false
	return item


func sync_lot_state() -> void:
	if parked.is_empty():
		lot_state = LotState.EMPTY
		burst_timer = 0.0
		release_cooldown = 0.0
	elif lot_state == LotState.RELEASING:
		return
	elif parked.size() >= capacity:
		lot_state = LotState.FULL
	else:
		lot_state = LotState.FILLING
		burst_timer = 0.0
