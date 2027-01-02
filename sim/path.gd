extends RefCounted
## A polyline sampled from a curve, queried by distance travelled, with
## smooth interpolated unit tangents (exact analytical derivatives for Beziers)
## so turning cars never kink or snap headings.

var points := PackedVector2Array()
var tangents := PackedVector2Array()
var cum := PackedFloat64Array()
var length := 0.0
var pass_dist := {} # roundabouts: arm index -> distance at which the path passes that arm


static func from_bezier(p0: Vector2, c: Vector2, p1: Vector2, steps: int = 20):
	var path = load("res://sim/path.gd").new()
	var total := 0.0
	for i in steps + 1:
		var t := float(i) / float(steps)
		var pt := p0.lerp(c, t).lerp(c.lerp(p1, t), t)
		if i > 0:
			total += pt.distance_to(path.points[i - 1])
		path.points.append(pt)
		path.cum.append(total)
		var deriv := (c - p0).lerp(p1 - c, t)
		path.tangents.append(deriv.normalized() if deriv.length_squared() > 0.0001 else Vector2.ZERO)
	path.length = total
	path._fill_missing_tangents()
	return path


static func from_cubic_bezier(p0: Vector2, c1: Vector2, c2: Vector2, p1: Vector2, steps: int = 22):
	var path = load("res://sim/path.gd").new()
	var total := 0.0
	for i in steps + 1:
		var t := float(i) / float(steps)
		var u := 1.0 - t
		var pt := (u * u * u) * p0 + (3.0 * u * u * t) * c1 + (3.0 * u * t * t) * c2 + (t * t * t) * p1
		if i > 0:
			total += pt.distance_to(path.points[i - 1])
		path.points.append(pt)
		path.cum.append(total)
		var d := (3.0 * u * u) * (c1 - p0) + (6.0 * u * t) * (c2 - c1) + (3.0 * t * t) * (p1 - c2)
		path.tangents.append(d.normalized() if d.length_squared() > 0.0001 else Vector2.ZERO)
	path.length = total
	path._fill_missing_tangents()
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


## Pin exact unit tangents at s=0 and s=length (Vector2.ZERO leaves that end unchanged).
func set_end_tangents(t_start: Vector2, t_end: Vector2) -> void:
	if tangents.size() != points.size():
		_compute_tangents()
	if tangents.size() < 2:
		return
	if t_start.length_squared() > 0.0001:
		tangents[0] = t_start.normalized()
	if t_end.length_squared() > 0.0001:
		tangents[tangents.size() - 1] = t_end.normalized()


func _fill_missing_tangents() -> void:
	var n := points.size()
	if n < 2:
		return
	for i in n:
		if tangents[i].length_squared() < 0.0001:
			var a: Vector2 = points[maxi(0, i - 1)]
			var b: Vector2 = points[mini(n - 1, i + 1)]
			var d := b - a
			tangents[i] = d.normalized() if d.length_squared() > 0.0001 else Vector2.RIGHT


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


func _find_seg(s: float) -> int:
	var n: int = points.size()
	if n <= 2:
		return 1
	var lo: int = 1
	var hi: int = n - 1
	while lo < hi:
		var mid: int = (lo + hi) >> 1
		if cum[mid] < s:
			lo = mid + 1
		else:
			hi = mid
	return lo


## Zero-allocation position query along the path (clamped).
func point_at(s: float) -> Vector2:
	s = clampf(s, 0.0, length)
	var n: int = points.size()
	if n < 2:
		return points[0] if n == 1 else Vector2.ZERO
	var i: int = _find_seg(s)
	var seg: float = cum[i] - cum[i - 1]
	var k: float = 0.0 if seg <= 0.0 else (s - cum[i - 1]) / seg
	return points[i - 1].lerp(points[i], k)


## Zero-allocation unit heading query along the path (clamped).
func heading_at(s: float) -> Vector2:
	s = clampf(s, 0.0, length)
	var n: int = points.size()
	if n < 2:
		return Vector2.RIGHT
	var i: int = _find_seg(s)
	var seg: float = cum[i] - cum[i - 1]
	var k: float = 0.0 if seg <= 0.0 else (s - cum[i - 1]) / seg
	if tangents.size() == n:
		var blended: Vector2 = tangents[i - 1].lerp(tangents[i], k)
		if blended.length_squared() > 0.0001:
			return blended.normalized()
	return (points[i] - points[i - 1]).normalized()


## Returns {pos, heading} at distance s along the path (clamped).
func pose(s: float) -> Dictionary:
	s = clampf(s, 0.0, length)
	var n: int = points.size()
	if n < 2:
		return {"pos": points[0] if n == 1 else Vector2.ZERO, "heading": Vector2.RIGHT}
	var i: int = _find_seg(s)
	var seg: float = cum[i] - cum[i - 1]
	var k: float = 0.0 if seg <= 0.0 else (s - cum[i - 1]) / seg
	var a: Vector2 = points[i - 1]
	var b: Vector2 = points[i]
	var h: Vector2
	if tangents.size() == n:
		var blended: Vector2 = tangents[i - 1].lerp(tangents[i], k)
		h = blended.normalized() if blended.length_squared() > 0.0001 else (b - a).normalized()
	else:
		h = (b - a).normalized()
	return {"pos": a.lerp(b, k), "heading": h}
