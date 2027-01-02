extends RefCounted
## Pure mapping from sim state to 2D positions (sim units, y down).

const Geo = preload("res://sim/geo.gd")
const Car = preload("res://sim/car.gd")


## {pos, heading} of the car's front bumper.
static func front_pose(car) -> Dictionary:
	if car.place == Car.Place.BOX:
		return car.movement.pose(car.s)
	return car.lane.pose_at(car.s)


## {pos, heading} of the car's body centre. Sim `s` is the front bumper, so the
## body sits half a car length behind it; a car at a stop line stays behind it.
static func car_pose(car, _tuning) -> Dictionary:
	var pose := front_pose(car)
	pose.pos = pose.pos - pose.heading * car.length / 2.0
	return pose


## Centre of a building: island_pos for Island Courtyards, or right of departure lane.
## On standalone 1-way roads (lane == home_lane), tuck slightly closer to the curb.
static func house_center(house, tuning) -> Vector2:
	if house.is_island:
		return house.island_pos
	var lane = house.lane
	var pose: Dictionary = lane.pose_at(house.lane_s)
	return pose.pos + Geo.right_of(pose.heading) * tuning.house_offset()


## World centre of a parking lot stall (0..capacity-1), matching Environment._draw_parking_lot.
static func parking_stall_pos(house, stall_idx: int, tuning) -> Vector2:
	var t: Vector2
	var c: Vector2
	if house.is_island:
		t = house.island_dir
		c = house.island_pos
	else:
		var lane = house.lane
		var pose: Dictionary = lane.pose_at(house.lane_s)
		t = pose.heading
		c = house_center(house, tuning)
	var rgt: Vector2 = Geo.right_of(t)
	var cap: int = clampi(int(house.capacity), 3, 5)
	var lot_w: float = 1.65 * float(cap) + 0.9
	var lot_h: float = 4.6
	var hw: float = lot_w * 0.5
	var hh: float = lot_h * 0.5
	var stall_w: float = (lot_w - 0.6) / float(cap)
	var start_x: float = -hw + 0.3
	var idx: int = clampi(stall_idx, 0, cap - 1)
	var px: float = start_x + (float(idx) + 0.5) * stall_w
	var py: float = 0.0 if house.is_island else (hh - 1.48)
	return c + (t * px + rgt * py) * 0.94
