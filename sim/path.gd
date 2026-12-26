extends RefCounted
## A polyline sampled from a curve, queried by distance travelled, with
## smooth interpolated unit tangents so turning cars never snap headings.

var points := PackedVector2Array()
var tangents := PackedVector2Array()
var cum := PackedFloat64Array()
var length := 0.0
var pass_dist := {} # roundabouts: arm index -> distance at which the path passes that arm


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
	path._compute_tangents()
	return path


static func from_points(pts: Array):
	var path = load("res://sim/path.gd").new()
	var total := 0.0
	for i in pts.size():
		if i > 0:
			total += pts[i].distance_to(pts[i - 1])
		path.points.append(pts[i])
		path.cum.append(total)
	path.length = total
	path._compute_tangents()
	return path


func _compute_tangents() -> void:
	tangents.clear()
	var n := points.size()
	if n < 2:
		return
	tangents.resize(n)
	for i in n:
		var prev_d := Vector2.ZERO
		var next_d := Vector2.ZERO
		if i > 0:
			prev_d = (points[i] - points[i - 1]).normalized()
		if i < n - 1:
			next_d = (points[i + 1] - points[i]).normalized()
		var avg := prev_d + next_d
		if avg.length_squared() < 0.0001:
			avg = next_d if i < n - 1 else prev_d
		tangents[i] = avg.normalized()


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
	var h: Vector2
	if tangents.size() == points.size():
		h = tangents[i - 1].lerp(tangents[i], k).normalized()
	else:
		h = (b - a).normalized()
	return {"pos": a.lerp(b, k), "heading": h}
