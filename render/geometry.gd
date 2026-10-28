extends RefCounted
## Pure mapping from sim state to 2D positions (sim units, y down).

const Geo = preload("res://sim/geo.gd")
const Car = preload("res://sim/car.gd")


## {pos, heading} of the car's front bumper.
static func front_pose(car) -> Dictionary:
	if car.place == Car.Place.BOX:
		return car.movement.pose(car.s)
	return {"pos": car.lane.point_at(car.s), "heading": car.lane.heading}


## {pos, heading} of the car's body centre. Sim `s` is the front bumper, so the
## body sits half a car length behind it; a car at a stop line stays behind it.
static func car_pose(car, tuning) -> Dictionary:
	var pose := front_pose(car)
	pose.pos = pose.pos - pose.heading * tuning.car_length / 2.0
	return pose


## Centre of a house, beside the road on the right of its departure lane.
static func house_center(house, tuning) -> Vector2:
	var lane = house.lane
	return lane.point_at(house.lane_s) + Geo.right_of(lane.heading) * (tuning.box_size / 4.0 + 3.0)
