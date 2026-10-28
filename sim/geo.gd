extends RefCounted
## Small vector helpers. Screen coordinates: x right, y down.


## The driver's right-hand side when travelling along `t`.
static func right_of(t: Vector2) -> Vector2:
	return Vector2(-t.y, t.x)
