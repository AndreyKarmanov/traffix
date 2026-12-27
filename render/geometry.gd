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


## Centre of a building, beside the road on the right of its departure lane.
## On narrow one-way roads (lane == home_lane), tuck slightly closer to the curb.
static func house_center(house, tuning) -> Vector2:
	var lane = house.lane
	var pose: Dictionary = lane.pose_at(house.lane_s)
	var off: float = tuning.house_offset() - (tuning.box_size * 0.14 if house.home_lane == house.lane else 0.0)
	return pose.pos + Geo.right_of(pose.heading) * off
