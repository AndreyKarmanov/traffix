extends RefCounted
## Small vector helpers. Screen coordinates: x right, y down.


## Angle of an arm direction in (-PI, PI], used to keep arms in clockwise order.
static func arm_angle(dir: Vector2) -> float:
	var a := dir.angle()
	return PI if a < -PI + 0.0001 else a


## The driver's right-hand side when travelling along `t`.
static func right_of(t: Vector2) -> Vector2:
	return Vector2(-t.y, t.x)
