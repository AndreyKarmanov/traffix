extends RefCounted
## A polyline sampled from a curve, queried by distance travelled.

var points := PackedVector2Array()
var cum := PackedFloat64Array()
var length := 0.0


static func from_bezier(p0: Vector2, c: Vector2, p1: Vector2, steps: int = 20):
	var path = load("res://sim/path.gd").new()
	var total := 0.0
	for i in steps + 1:
		var t := float(i) / steps
		var pt := p0.lerp(c, t).lerp(c.lerp(p1, t), t)
		if i > 0:
			total += pt.distance_to(path.points[i - 1])
		path.points.append(pt)
		path.cum.append(total)
	path.length = total
	return path


## Returns {pos, heading} at distance s along the path (clamped).
func pose(s: float) -> Dictionary:
	s = clampf(s, 0.0, length)
	var i := 1
	while i < points.size() - 1 and cum[i] < s:
		i += 1
	var seg := cum[i] - cum[i - 1]
	var k := 0.0 if seg <= 0.0 else (s - cum[i - 1]) / seg
	var a := points[i - 1]
	var b := points[i]
	return {"pos": a.lerp(b, k), "heading": (b - a).normalized()}
