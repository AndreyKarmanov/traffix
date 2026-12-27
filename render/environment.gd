extends RefCounted
## Cozy Daylight Miniature environment renderer:
## Warm meadow patches, seeded trees & ponds, curved & straight raised sidewalks/curbs,
## slate asphalt, zebra crosswalks, one-way arrows, express lane accents, loading bays,
## historic plazas, green-wave/crossed-wire links, muted village houses (Lv1/Lv2/Lv3 Hub).

const Geo = preload("res://sim/geo.gd")
const Geometry = preload("res://render/geometry.gd")
const CarRenderer = preload("res://render/car_renderer.gd")

const GRASS := Color("dfe8d3")
const GRASS_PATCH := Color("d4e0c4")
const CURB := Color("ebe7dc")
const CURB_SHADOW := Color(0.14, 0.18, 0.14, 0.18)
const ASPHALT := Color("515763")
const ASPHALT_EXPRESS := Color("373d47") # fresh dark highway tarmac for Express Lanes
const ASPHALT_DARK := Color("454b56")
const LANE_LINE := Color(0.95, 0.94, 0.9, 0.52)
const LANE_LINE_EXPRESS := Color(0.96, 0.97, 0.99, 0.72)
const CURB_NARROW := Color("efe9db")
const POND := Color("88c5d9")
const POND_RIM := Color("c6dfb9")
const WALLS := Color("f4f1e8")
# Muted cozy-village architectural roof tones so bright cars pop cleanly against houses
const ROOFS := [
	Color("b8735b"), # muted terracotta
	Color("76818e"), # weathered slate
	Color("9e8268"), # warm timber
	Color("c4a882"), # sandstone
	Color("7f9482"), # muted sage
]
const INK := Color("2b2f38")
const HOUSE_SCALE := 1.32

var _trees: Array = [] # {pos, r, shade}
var _ponds: Array = [] # {pos, r, angle}
var _patches: Array = [] # {pos, r}
var _road_anim: Dictionary = {} # road_index -> progress 0..1
var _road_mesh: ArrayMesh = null
var _road_cache_key := ""


func populate_scenery(world, seed_val: int = 1) -> void:
	_trees.clear()
	_ponds.clear()
	_patches.clear()
	_road_mesh = null
	_road_cache_key = ""
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val * 31337 + 17
	var bounds := _world_bounds(world).grow(65.0)
	for i in 18:
		_patches.append({
			"pos": Vector2(rng.randf_range(bounds.position.x, bounds.end.x), rng.randf_range(bounds.position.y, bounds.end.y)),
			"r": rng.randf_range(12.0, 28.0),
		})
	for i in 3:
		for attempt in 20:
			var p := Vector2(rng.randf_range(bounds.position.x + 8, bounds.end.x - 8), rng.randf_range(bounds.position.y + 8, bounds.end.y - 8))
			var r := rng.randf_range(6.5, 10.5)
			if _scenery_clear(world, p, r + 5.5):
				_ponds.append({"pos": p, "r": r, "angle": rng.randf() * TAU})
				break
	# Add cozy pond + neatly tucked north/south trees inside Park-Split couplet islands
	for isl in world.park_islands:
		var ip: Vector2 = isl.pos
		var ir: float = float(isl.get("r", 3.8))
		_ponds.append({"pos": ip, "r": ir * 0.68, "angle": 0.4})
		_trees.append({"pos": ip + Vector2(0.0, -ir * 1.18), "r": 1.28, "shade": 0.25})
		_trees.append({"pos": ip + Vector2(0.0, ir * 1.18), "r": 1.22, "shade": 0.58})
	for i in 95:
		var p := Vector2(rng.randf_range(bounds.position.x, bounds.end.x), rng.randf_range(bounds.position.y, bounds.end.y))
		var r := rng.randf_range(1.6, 2.9)
		if _scenery_clear(world, p, r + 4.2):
			_trees.append({"pos": p, "r": r, "shade": rng.randf()})


func prune_scenery(world) -> void:
	_trees = _trees.filter(func(t): return _scenery_clear(world, t.pos, t.r + 3.8))
	_ponds = _ponds.filter(func(pd): return _scenery_clear(world, pd.pos, pd.r + 4.8))


func animate_new_roads(indices: Array) -> void:
	for idx in indices:
		_road_anim[idx] = 0.0


func update(dt: float) -> void:
	var done: Array = []
	for k in _road_anim:
		_road_anim[k] = minf(1.0, float(_road_anim[k]) + dt * 1.7)
		if _road_anim[k] >= 1.0:
			done.append(k)
	for k in done:
		_road_anim.erase(k)


func _world_bounds(world) -> Rect2:
	var rect := Rect2(world.intersections[0].pos, Vector2.ZERO)
	for n in world.intersections:
		rect = rect.expand(n.pos)
	for r in world.roads:
		if r.has("center_pts"):
			for pt in r.center_pts:
				rect = rect.expand(pt)
		else:
			rect = rect.expand(r.p_b)
	return rect


func _scenery_clear(world, p: Vector2, pad: float) -> bool:
	for r in world.roads:
		if world._dist_to_road(p, r) < world.tuning.box_size * 0.65 + pad:
			return false
	for n in world.intersections:
		if n.pos.distance_to(p) < n.half * 1.5 + pad:
			return false
	for h in world.houses:
		if Geometry.house_center(h, world.tuning).distance_to(p) < 4.5 + pad:
			return false
	for pd in _ponds:
		if pd.pos.distance_to(p) < pd.r + pad:
			return false
	return true


func draw_ground(ci: CanvasItem, screen_rect: Rect2, world, offset: Vector2, ppu: float, wave: int) -> void:
	var warmth := clampf((wave - 1) * 0.06, 0.0, 0.32)
	var bg := GRASS.lerp(Color("e8dfb9"), warmth)
	var patch_col := GRASS_PATCH.lerp(Color("dfd4a8"), warmth)
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	ci.draw_rect(screen_rect, bg)
	ci.draw_set_transform(offset, 0.0, Vector2(ppu, ppu))
	for pa in _patches:
		ci.draw_circle(pa.pos, pa.r, patch_col)
	for pd in _ponds:
		ci.draw_circle(pd.pos, pd.r + 1.0, POND_RIM)
		ci.draw_circle(pd.pos, pd.r, POND)
		ci.draw_arc(pd.pos + Vector2(-pd.r * 0.2, -pd.r * 0.2), pd.r * 0.55, 0.2, 1.5, 16, Color(1, 1, 1, 0.35), 0.35)


func _road_polyline(r: Dictionary, prog: float) -> PackedVector2Array:
	var pts: PackedVector2Array = r.get("center_pts", PackedVector2Array([r.p_a, r.p_b]))
	if prog >= 0.999 or pts.size() < 2:
		return pts
	if r.has("center_path"):
		var cp = r.center_path
		var max_s: float = cp.length * clampf(prog, 0.0, 1.0)
		var out := PackedVector2Array([cp.points[0]])
		for i in range(1, cp.points.size()):
			var cs: float = float(cp.cum[i])
			if cs <= max_s:
				out.append(cp.points[i])
			else:
				var prev_s: float = float(cp.cum[i - 1])
				var t := (max_s - prev_s) / maxf(cs - prev_s, 0.0001)
				out.append(cp.points[i - 1].lerp(cp.points[i], t))
				break
		if out.size() < 2:
			out.append(cp.pose(max_s).pos)
		return out
	return PackedVector2Array([r.p_a, r.p_a.lerp(r.p_b, prog)])


func _shift_poly(pts: PackedVector2Array, shift: Vector2) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(pts.size())
	for i in pts.size():
		out[i] = pts[i] + shift
	return out


func _draw_road_ribbon(ci: CanvasItem, pts: PackedVector2Array, width: float, col: Color, cap_start: bool, cap_end: bool, shift: Vector2 = Vector2.ZERO) -> void:
	if pts.size() < 2:
		return
	var hw := width * 0.5
	var left := PackedVector2Array()
	var right := PackedVector2Array()
	var n := pts.size()
	for i in n:
		var t := Vector2.ZERO
		if i > 0:
			t += (pts[i] - pts[i - 1]).normalized()
		if i < n - 1:
			t += (pts[i + 1] - pts[i]).normalized()
		if t.length_squared() < 0.0001:
			t = (pts[1] - pts[0]).normalized()
		else:
			t = t.normalized()
		var rgt := Geo.right_of(t)
		var p := pts[i] + shift
		left.append(p - rgt * hw)
		right.append(p + rgt * hw)
	for i in range(n - 1):
		var a := left[i]
		var b := right[i]
		var c := right[i + 1]
		var d := left[i + 1]
		if absf((b - a).cross(c - a)) > 0.001:
			ci.draw_colored_polygon(PackedVector2Array([a, b, c]), col)
		if absf((c - a).cross(d - a)) > 0.001:
			ci.draw_colored_polygon(PackedVector2Array([a, c, d]), col)
	if cap_start:
		ci.draw_circle(pts[0] + shift, hw, col)
	if cap_end:
		ci.draw_circle(pts[n - 1] + shift, hw, col)


func _with_visual_bleed(r: Dictionary, pts: PackedVector2Array, prog: float) -> PackedVector2Array:
	if prog < 0.999 or r.b != null or float(r.get("offscreen_tail", 0.0)) <= 0.0 or pts.size() < 2:
		return pts
	var out := pts.duplicate()
	var last_p: Vector2 = pts[pts.size() - 1]
	var prev_p: Vector2 = pts[pts.size() - 2]
	var d := (last_p - prev_p).normalized()
	if d.length_squared() > 0.0001:
		out.append(last_p + d * 110.0)
	return out


func _road_key(world) -> String:
	var parts := PackedStringArray([str(world.roads.size()), str(world.intersections.size()), str(world.tuning.box_size)])
	for r in world.roads:
		parts.append("%d%d%d%d" % [
			1 if r.b != null else 0,
			1 if r.lane_ab.speed_mult > 1.0 else 0,
			1 if r.lane_ba.one_way_closed else 0,
			1 if bool(r.get("narrow", false)) else 0,
		])
	for n in world.intersections:
		parts.append("%d%d" % [n.arms.size(), 1 if n.historic else 0])
	return "|".join(parts)


func _append_tri(verts: PackedVector2Array, cols: PackedColorArray, a: Vector2, b: Vector2, c: Vector2, col: Color) -> void:
	verts.append(a)
	verts.append(b)
	verts.append(c)
	cols.append(col)
	cols.append(col)
	cols.append(col)


func _append_disc(verts: PackedVector2Array, cols: PackedColorArray, c: Vector2, r: float, segs: int, col: Color) -> void:
	for i in segs:
		var a0 := TAU * float(i) / float(segs)
		var a1 := TAU * float(i + 1) / float(segs)
		_append_tri(verts, cols, c, c + Vector2.from_angle(a0) * r, c + Vector2.from_angle(a1) * r, col)


func _append_line_quad(verts: PackedVector2Array, cols: PackedColorArray, p0: Vector2, p1: Vector2, width: float, col: Color) -> void:
	var d := p1 - p0
	if d.length_squared() < 0.00001:
		return
	var rgt := Geo.right_of(d.normalized()) * (width * 0.5)
	var a := p0 - rgt
	var b := p0 + rgt
	var c := p1 + rgt
	var e := p1 - rgt
	_append_tri(verts, cols, a, b, c, col)
	_append_tri(verts, cols, a, c, e, col)


func _append_ribbon_tris(verts: PackedVector2Array, cols: PackedColorArray, pts: PackedVector2Array, width: float, col: Color, cap_start: bool, cap_end: bool, shift: Vector2 = Vector2.ZERO) -> void:
	if pts.size() < 2:
		return
	var hw := width * 0.5
	var n := pts.size()
	var left := PackedVector2Array()
	var right := PackedVector2Array()
	left.resize(n)
	right.resize(n)
	for i in n:
		var t := Vector2.ZERO
		if i > 0:
			t += (pts[i] - pts[i - 1]).normalized()
		if i < n - 1:
			t += (pts[i + 1] - pts[i]).normalized()
		if t.length_squared() < 0.0001:
			t = (pts[1] - pts[0]).normalized()
		else:
			t = t.normalized()
		var rgt := Geo.right_of(t) * hw
		var p := pts[i] + shift
		left[i] = p - rgt
		right[i] = p + rgt
	for i in range(n - 1):
		var a := left[i]
		var b := right[i]
		var c := right[i + 1]
		var d := left[i + 1]
		if absf((b - a).cross(c - a)) > 0.001:
			_append_tri(verts, cols, a, b, c, col)
		if absf((c - a).cross(d - a)) > 0.001:
			_append_tri(verts, cols, a, c, d, col)
	if cap_start:
		_append_disc(verts, cols, pts[0] + shift, hw, 12, col)
	if cap_end:
		_append_disc(verts, cols, pts[n - 1] + shift, hw, 12, col)


func _rebuild_road_mesh(world) -> void:
	var box: float = world.tuning.box_size
	var half := box / 2.0
	var curb_w := box + 2.2
	var sh := Vector2(0.4, 0.65)
	var verts := PackedVector2Array()
	var cols := PackedColorArray()

	# 1. Ground shadow under curbs
	for r in world.roads:
		var prog := float(_road_anim.get(r.index, 1.0))
		var pts := _with_visual_bleed(r, _road_polyline(r, prog), prog)
		var is_narrow: bool = bool(r.get("narrow", false))
		var r_box: float = box * 0.56 if is_narrow else box
		var r_curb: float = (r_box + 1.7) if is_narrow else curb_w
		_append_ribbon_tris(verts, cols, pts, r_curb + 0.3, CURB_SHADOW, r.a != null, r.b != null, sh)
	for n in world.intersections:
		var nr: float = half * (1.28 if n.is_tappable() else 1.02)
		_append_disc(verts, cols, n.pos + sh, nr + 0.6, 20, CURB_SHADOW)

	# 2. Raised sidewalks / curbs
	for r in world.roads:
		var prog := float(_road_anim.get(r.index, 1.0))
		var pts := _with_visual_bleed(r, _road_polyline(r, prog), prog)
		var is_narrow: bool = bool(r.get("narrow", false))
		var r_box: float = box * 0.56 if is_narrow else box
		var r_curb: float = (r_box + 1.7) if is_narrow else curb_w
		_append_ribbon_tris(verts, cols, pts, r_curb, CURB_NARROW if is_narrow else CURB, r.a != null, r.b != null)
	for n in world.intersections:
		var col := Color("e6c8a8") if n.historic else CURB
		var nr: float = half * (1.28 if n.is_tappable() else 1.02)
		_append_disc(verts, cols, n.pos, nr + 0.5, 22, col)

	# 3. Asphalt surface (fresh dark highway tarmac for Express Lanes, standard slate otherwise)
	for r in world.roads:
		var prog := float(_road_anim.get(r.index, 1.0))
		var pts := _with_visual_bleed(r, _road_polyline(r, prog), prog)
		var is_narrow: bool = bool(r.get("narrow", false))
		var is_express: bool = r.lane_ab.speed_mult > 1.0
		var r_box: float = box * 0.56 if is_narrow else box
		_append_ribbon_tris(verts, cols, pts, r_box, ASPHALT_EXPRESS if is_express else ASPHALT, r.a != null, r.b != null)
		# Static solid white shoulder lines on Express Lanes (zero scrolling animation!)
		if is_express and r.has("center_path"):
			var cp = r.center_path
			var max_s: float = cp.length * prog
			var s_lo := (half + 1.2) if r.a != null else 0.0
			var s_hi := max_s - ((half + 1.2) if (r.b != null and prog >= 0.99) else 0.0)
			if s_hi > s_lo + 0.5:
				var off: float = r_box * 0.43
				var steps := 24
				var prev_l := Vector2.ZERO
				var prev_r := Vector2.ZERO
				var has_prev := false
				for i in steps + 1:
					var s := lerpf(s_lo, s_hi, float(i) / float(steps))
					var pose: Dictionary = cp.pose(s)
					var rgt: Vector2 = Geo.right_of(pose.heading) * off
					var lp: Vector2 = pose.pos - rgt
					var rp: Vector2 = pose.pos + rgt
					if has_prev:
						_append_line_quad(verts, cols, prev_l, lp, 0.24, LANE_LINE_EXPRESS)
						_append_line_quad(verts, cols, prev_r, rp, 0.24, LANE_LINE_EXPRESS)
					prev_l = lp
					prev_r = rp
					has_prev = true
				# Seamless white shoulders along offscreen road bleed
				if r.b == null and prog >= 0.999 and float(r.get("offscreen_tail", 0.0)) > 0.0 and cp.points.size() >= 2:
					var lp_end: Vector2 = cp.points[cp.points.size() - 1]
					var pp_end: Vector2 = cp.points[cp.points.size() - 2]
					var td := (lp_end - pp_end).normalized()
					var rgt_end := Geo.right_of(td) * off
					_append_line_quad(verts, cols, prev_l, lp_end + td * 108.0 - rgt_end, 0.24, LANE_LINE_EXPRESS)
					_append_line_quad(verts, cols, prev_r, lp_end + td * 108.0 + rgt_end, 0.24, LANE_LINE_EXPRESS)
	for n in world.intersections:
		var ncol := Color("6e5d52") if n.historic else ASPHALT
		var nr: float = half * (1.24 if n.is_tappable() else 0.92)
		_append_disc(verts, cols, n.pos, nr, 22, ncol)
		if n.historic:
			for i in 24:
				var a0 := TAU * float(i) / 24.0
				var a1 := TAU * float(i + 1) / 24.0
				_append_line_quad(verts, cols, n.pos + Vector2.from_angle(a0) * nr, n.pos + Vector2.from_angle(a1) * nr, 0.42, Color("d49b6a"))

	# 4. Static lane markings & static directional arrows (zero animated scrolling!)
	for r in world.roads:
		var prog := float(_road_anim.get(r.index, 1.0))
		var is_narrow: bool = bool(r.get("narrow", false))
		var is_express: bool = r.lane_ab.speed_mult > 1.0
		var dash_col := LANE_LINE_EXPRESS if is_express else LANE_LINE
		var pad_a: float = (half + 3.0) if (r.a != null and r.a.is_tappable()) else ((half + 1.1) if r.a != null else 0.0)
		var pad_b: float = (half + 3.0) if (r.b != null and r.b.is_tappable()) else ((half + 1.1) if r.b != null else 0.0)
		if r.has("center_path"):
			var cp = r.center_path
			var s_from: float = pad_a
			var s_to: float = cp.length * prog - (pad_b if (r.b != null and prog >= 0.99) else 0.0)
			if s_to > s_from + 0.5:
				if is_narrow:
					_append_narrow_arrows_static(verts, cols, cp, s_from, s_to)
				elif r.lane_ba.one_way_closed:
					_append_one_way_arrows_static(verts, cols, cp, s_from, s_to)
				else:
					var dist := s_from
					while dist < s_to:
						var p0: Vector2 = cp.pose(dist).pos
						var p1: Vector2 = cp.pose(minf(dist + 1.7, s_to)).pos
						_append_line_quad(verts, cols, p0, p1, 0.28, dash_col)
						dist += 3.2
					if r.b == null and prog >= 0.999 and float(r.get("offscreen_tail", 0.0)) > 0.0 and cp.points.size() >= 2:
						var lp: Vector2 = cp.points[cp.points.size() - 1]
						var pp: Vector2 = cp.points[cp.points.size() - 2]
						var td := (lp - pp).normalized()
						var ext := maxf(0.0, dist - s_to)
						while ext < 108.0:
							_append_line_quad(verts, cols, lp + td * ext, lp + td * minf(ext + 1.7, 108.0), 0.28, dash_col)
							ext += 3.2
		else:
			var d: Vector2 = r.dir
			var p_b: Vector2 = r.p_a.lerp(r.p_b, prog)
			var from: Vector2 = r.p_a + d * pad_a if r.a != null else r.p_a
			var to: Vector2 = p_b - d * pad_b if r.b != null else p_b
			var total := from.distance_to(to)
			if r.lane_ba.one_way_closed:
				var side := Geo.right_of(d)
				var dist := 2.4
				while dist < total - 1.5:
					var c: Vector2 = from + d * dist
					var acol := Color(0.95, 0.94, 0.88, 0.72)
					_append_line_quad(verts, cols, c - d * 0.9 - side * 1.15, c + d * 0.7, 0.34, acol)
					_append_line_quad(verts, cols, c - d * 0.9 + side * 1.15, c + d * 0.7, 0.34, acol)
					dist += 6.2
			else:
				var dist := 0.0
				while dist < total:
					_append_line_quad(verts, cols, from + d * dist, from + d * minf(dist + 1.7, total), 0.28, dash_col)
					dist += 3.2

	# 5. Zebra crosswalks on tappable intersections only (3 stripes on narrow, 5 on full two-way)
	for n in world.intersections:
		if not n.is_tappable() or n.arms.size() < 3:
			continue
		for arm in n.arms:
			if arm.one_way == 1:
				continue
			var along: Vector2 = arm.dir
			var across: Vector2 = Geo.right_of(along)
			var base: Vector2 = n.pos + along * (n.half + 1.85)
			var lo := -1 if arm.one_way != 0 else -2
			var hi := 2 if arm.one_way != 0 else 3
			for k in range(lo, hi):
				var p: Vector2 = base + across * (k * 1.1)
				_append_line_quad(verts, cols, p - along * 0.44, p + along * 0.44, 0.42, Color(1, 1, 1, 0.62))

	var mesh := ArrayMesh.new()
	if verts.size() >= 3:
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = verts
		arr[Mesh.ARRAY_COLOR] = cols
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	_road_mesh = mesh


func _append_narrow_arrows_static(verts: PackedVector2Array, cols: PackedColorArray, cp, s_from: float, s_to: float) -> void:
	var col := Color(0.96, 0.94, 0.84, 0.72)
	var span := s_to - s_from
	var count := maxi(1, int(span / 6.8))
	for i in count:
		var dist := s_from + span * (float(i) + 0.5) / float(count)
		var pose: Dictionary = cp.pose(dist)
		var d: Vector2 = pose.heading
		var side := Geo.right_of(d)
		var c: Vector2 = pose.pos
		_append_line_quad(verts, cols, c - d * 0.70 - side * 0.82, c + d * 0.55, 0.32, col)
		_append_line_quad(verts, cols, c - d * 0.70 + side * 0.82, c + d * 0.55, 0.32, col)


func _append_one_way_arrows_static(verts: PackedVector2Array, cols: PackedColorArray, cp, s_from: float, s_to: float) -> void:
	var col := Color(0.96, 0.94, 0.84, 0.72)
	var span := s_to - s_from
	var count := maxi(1, int(span / 7.2))
	for i in count:
		var dist := s_from + span * (float(i) + 0.5) / float(count)
		var pose: Dictionary = cp.pose(dist)
		var d: Vector2 = pose.heading
		var side := Geo.right_of(d)
		var c: Vector2 = pose.pos
		_append_line_quad(verts, cols, c - d * 0.85 - side * 1.15, c + d * 0.65, 0.34, col)
		_append_line_quad(verts, cols, c - d * 0.85 + side * 1.15, c + d * 0.65, 0.34, col)


func draw_roads(ci: CanvasItem, world, clock: float) -> void:
	var key := _road_key(world)
	if _road_mesh == null or key != _road_cache_key or not _road_anim.is_empty():
		_rebuild_road_mesh(world)
		_road_cache_key = key
	if _road_mesh != null:
		ci.draw_mesh(_road_mesh, null)

	var box: float = world.tuning.box_size
	var half := box / 2.0

	# Dynamic-only overlays (rare): stub caps, freight cues, loading bays, link conduits
	for r in world.roads:
		var prog := float(_road_anim.get(r.index, 1.0))
		if not bool(r.get("narrow", false)) and r.lane_ab.loading_bay:
			_draw_loading_bays(ci, world, r)
		if r.b == null and prog >= 0.99:
			var is_extended: bool = float(r.get("offscreen_tail", 0.0)) > 0.0
			var is_freight: bool = r.lane_ba.freight_corridor
			if not is_extended:
				var ed: Vector2 = r.get("end_dir", r.dir)
				var side := Geo.right_of(ed) * (half + 0.45)
				var edge_col := Color("f08a24") if is_freight else Color("d8ddd0")
				ci.draw_line(r.p_b - side, r.p_b + side, edge_col, 0.65)
				if is_freight:
					var pulse := 0.65 + 0.35 * sin(clock * 5.0)
					ci.draw_line(r.p_b - ed * 2.4 - side * 0.5, r.p_b - ed * 0.8, Color("ffaa33", pulse), 0.5)
					ci.draw_line(r.p_b - ed * 2.4 + side * 0.5, r.p_b - ed * 0.8, Color("ffaa33", pulse), 0.5)
			elif is_freight and r.has("center_path"):
				var pulse := 0.65 + 0.35 * sin(clock * 5.0)
				var es: float = float(r.get("expand_s", r.center_path.length))
				for frac in [0.68, 0.50]:
					var pose: Dictionary = r.center_path.pose(es * frac)
					var inward: Vector2 = -pose.heading
					var side := Geo.right_of(inward) * (half * 0.52)
					ci.draw_line(pose.pos - inward * 1.1 - side, pose.pos + inward * 0.9, Color("ffaa33", pulse), 0.52)
					ci.draw_line(pose.pos - inward * 1.1 + side, pose.pos + inward * 0.9, Color("ffaa33", pulse), 0.52)

	for gw in world.green_wave_links:
		var a: Vector2 = world.intersections[gw.a].pos
		var b: Vector2 = world.intersections[gw.b].pos
		var col := Color(0.2, 0.9, 0.55, 0.45 + 0.25 * sin(clock * 4.0))
		ci.draw_line(a, b, col, 0.55)
	for cw in world.crossed_wire_links:
		var a: Vector2 = world.intersections[cw.a].pos
		var b: Vector2 = world.intersections[cw.b].pos
		var col := Color(0.95, 0.35, 0.25, 0.5 + 0.3 * sin(clock * 6.0))
		ci.draw_line(a, b, col, 0.6)


func _draw_express_accents(ci: CanvasItem, r: Dictionary, box: float, prog: float, clock: float) -> void:
	if not r.has("center_path"):
		return
	var cp = r.center_path
	var max_s: float = cp.length * prog
	var off: float = box * 0.44
	var col := Color(0.16, 0.72, 0.66, 0.72 + 0.18 * sin(clock * 4.5))
	var left_pts := PackedVector2Array()
	var right_pts := PackedVector2Array()
	var steps := 22
	for i in steps + 1:
		var s := lerpf(3.4, maxf(3.4, max_s - (3.4 if r.b != null else 0.4)), float(i) / float(steps))
		var pose: Dictionary = cp.pose(s)
		var rgt: Vector2 = Geo.right_of(pose.heading)
		left_pts.append(pose.pos - rgt * off)
		right_pts.append(pose.pos + rgt * off)
	if left_pts.size() >= 2:
		ci.draw_polyline(left_pts, col, 0.34, true)
		ci.draw_polyline(right_pts, col, 0.34, true)
	# Painted double speed chevrons (») along each active lane
	var s_lo := 8.5
	var s_hi := max_s - (8.5 if r.b != null else 2.0)
	if s_hi <= s_lo + 1.0:
		return
	var is_narrow: bool = bool(r.get("narrow", false))
	var chev_col := Color(0.32, 0.90, 0.80, 0.62)
	var dist := s_lo + fmod(clock * 5.0, 7.5)
	var lane_off := 0.0 if is_narrow else box * 0.25
	while dist < s_hi:
		var pose: Dictionary = cp.pose(dist)
		var d: Vector2 = pose.heading
		var side: Vector2 = Geo.right_of(d)
		# Forward lane (ab) double chevron
		for c_off in [-0.55, 0.55]:
			var c: Vector2 = pose.pos + side * lane_off + d * c_off
			ci.draw_line(c - d * 0.42 - side * 0.55, c + d * 0.34, chev_col, 0.24)
			ci.draw_line(c - d * 0.42 + side * 0.55, c + d * 0.34, chev_col, 0.24)
		# Return lane (ba) double chevron on full two-way roads
		if not is_narrow and not r.lane_ba.one_way_closed:
			for c_off in [-0.55, 0.55]:
				var cb: Vector2 = pose.pos - side * lane_off - d * c_off
				ci.draw_line(cb + d * 0.42 - side * 0.55, cb - d * 0.34, chev_col, 0.24)
				ci.draw_line(cb + d * 0.42 + side * 0.55, cb - d * 0.34, chev_col, 0.24)
		dist += 7.5


func _draw_one_way_arrows(ci: CanvasItem, from: Vector2, to: Vector2, d: Vector2, clock: float) -> void:
	var total := from.distance_to(to)
	var side := Geo.right_of(d)
	var shift := fmod(clock * 4.0, 5.5)
	var dist := shift
	while dist < total - 1.5:
		var c: Vector2 = from + d * dist
		var col := Color(1.0, 0.82, 0.28, 0.72)
		ci.draw_line(c - d * 0.9 - side * 1.2, c + d * 0.7, col, 0.36)
		ci.draw_line(c - d * 0.9 + side * 1.2, c + d * 0.7, col, 0.36)
		dist += 5.5


func _draw_narrow_arrows_path(ci: CanvasItem, cp, s_from: float, s_to: float, clock: float) -> void:
	var shift := fmod(clock * 4.6, 5.2)
	var dist := s_from + shift
	var col := Color(1.0, 0.90, 0.52, 0.78)
	while dist < s_to - 1.0:
		var pose: Dictionary = cp.pose(dist)
		var d: Vector2 = pose.heading
		var side := Geo.right_of(d)
		var c: Vector2 = pose.pos
		ci.draw_line(c - d * 0.75 - side * 0.85, c + d * 0.6, col, 0.34)
		ci.draw_line(c - d * 0.75 + side * 0.85, c + d * 0.6, col, 0.34)
		dist += 5.2


func _draw_one_way_arrows_path(ci: CanvasItem, cp, s_from: float, s_to: float, clock: float) -> void:
	var shift := fmod(clock * 4.0, 5.5)
	var dist := s_from + shift
	var col := Color(1.0, 0.82, 0.28, 0.72)
	while dist < s_to - 1.5:
		var pose: Dictionary = cp.pose(dist)
		var d: Vector2 = pose.heading
		var side := Geo.right_of(d)
		var c: Vector2 = pose.pos
		ci.draw_line(c - d * 0.9 - side * 1.2, c + d * 0.7, col, 0.36)
		ci.draw_line(c - d * 0.9 + side * 1.2, c + d * 0.7, col, 0.36)
		dist += 5.5


func _draw_loading_bays(ci: CanvasItem, world, r: Dictionary) -> void:
	for h in world.houses:
		if h.lane == r.lane_ab or h.lane == r.lane_ba:
			var pose: Dictionary = h.lane.pose_at(h.lane_s)
			var bay_p: Vector2 = pose.pos + Geo.right_of(pose.heading) * (world.tuning.box_size * 0.48)
			ci.draw_circle(bay_p, 2.3, ASPHALT_DARK)
			ci.draw_arc(bay_p, 2.3, 0.0, TAU, 16, Color("d4a84f"), 0.22)


func draw_trees(ci: CanvasItem, clock: float) -> void:
	for t in _trees:
		var sway := Vector2(sin(clock * 1.4 + t.pos.x * 0.3) * 0.12, 0.0)
		var base := Color("6fa863").lerp(Color("4e8a4c"), t.shade)
		var top := base.lightened(0.16)
		ci.draw_circle(t.pos + Vector2(0.55, 0.7), t.r * 1.05, Color(0.12, 0.18, 0.12, 0.18))
		ci.draw_circle(t.pos + sway, t.r, base)
		ci.draw_circle(t.pos + sway + Vector2(-t.r * 0.2, -t.r * 0.22), t.r * 0.62, top)


func draw_houses(ci: CanvasItem, world, clock: float, offset: Vector2, ppu: float) -> void:
	for h in world.houses:
		var pose: Dictionary = h.lane.pose_at(h.lane_s)
		var c := Geometry.house_center(h, world.tuning)
		var heading: Vector2 = pose.heading
		if h.is_parking_lot():
			_draw_parking_lot(ci, c, heading, h, clock, offset, ppu)
		elif h.kind == "shop":
			_draw_shop_building(ci, c, heading, offset, ppu)
		elif h.kind == "office":
			_draw_office_building(ci, c, heading, offset, ppu)
		elif h.is_hub or h.level >= 3:
			_draw_hub(ci, c, heading, clock, offset, ppu)
		elif h.level == 2:
			_draw_shop_lv2(ci, c, heading, h, offset, ppu, world.tuning.deliveries_per_upgrade)
		else:
			_draw_house_at(ci, c, heading, ROOFS[h.id % ROOFS.size()], h, offset, ppu, world.tuning.deliveries_per_upgrade)
		if h.burst or h.surge_timer > 0.0:
			var pulse := 0.5 + 0.5 * sin(clock * 8.0)
			var k := 1.0 - clampf(h.surge_timer / 5.0, 0.0, 1.0)
			ci.draw_arc(c, 4.3, -PI / 2.0, -PI / 2.0 + TAU * maxf(k, 0.15), 24, Color(1.0, 0.52, 0.2, 0.65 + 0.35 * pulse), 0.55)


func _draw_parking_lot(ci: CanvasItem, c: Vector2, t: Vector2, h, clock: float, offset: Vector2, ppu: float) -> void:
	var cap: int = clampi(int(h.capacity), 3, 5)
	var lot_w: float = 1.65 * float(cap) + 0.9
	var lot_h: float = 4.6
	var frame := Transform2D(t * 1.15, Geo.right_of(t) * 1.15, c)
	var base := Transform2D(Vector2(ppu, 0), Vector2(0, ppu), offset)

	# Countdown amber ring ONLY when FULL auto-burst is imminent (calm partial idle state!)
	if h.burst_timer > 0.0:
		var pulse := 0.5 + 0.5 * sin(clock * 12.0)
		var k := 1.0 - clampf(h.burst_timer / 3.0, 0.0, 1.0)
		ci.draw_arc(c, lot_w * 0.68, -PI / 2.0, -PI / 2.0 + TAU * maxf(k, 0.08), 28, Color("ffbe33", 0.72 + 0.28 * pulse), 0.58)

	ci.draw_set_transform_matrix(base * frame)
	# Driveway apron + blue 'P' entrance stencil
	ci.draw_rect(Rect2(-1.35, -3.55, 2.7, 1.55), Color("d5d3ca"))
	ci.draw_circle(Vector2(0.0, -2.8), 0.68, Color("2e77c9"))
	# Crisp miniature 'P' glyph drawn geometrically
	ci.draw_line(Vector2(-0.22, -2.42), Vector2(-0.22, -3.16), Color.WHITE, 0.18)
	ci.draw_arc(Vector2(0.02, -2.96), 0.22, -PI * 0.5, PI * 0.5, 10, Color.WHITE, 0.16)
	ci.draw_line(Vector2(-0.22, -3.16), Vector2(0.02, -3.16), Color.WHITE, 0.16)
	ci.draw_line(Vector2(-0.22, -2.74), Vector2(0.02, -2.74), Color.WHITE, 0.16)

	# Drop shadow + raised cream curb + slate asphalt lot
	var hw := lot_w * 0.5
	var hh := lot_h * 0.5
	ci.draw_rect(Rect2(-hw + 0.25, -hh + 0.32, lot_w, lot_h), Color(0.12, 0.15, 0.14, 0.22))
	var rim_col := Color("34b87a") if h.can_manual_release() and h.burst_timer <= 0.0 else (Color("f0a830") if h.burst_timer > 0.0 else Color("ebe7dc"))
	ci.draw_rect(Rect2(-hw - 0.28, -hh - 0.28, lot_w + 0.56, lot_h + 0.56), rim_col)
	ci.draw_rect(Rect2(-hw, -hh, lot_w, lot_h), Color("4c525e"))

	# Painted white stalls (variable 3-5)
	var stall_w: float = (lot_w - 0.6) / float(cap)
	var start_x: float = -hw + 0.3
	for k in cap + 1:
		var sx: float = start_x + k * stall_w
		ci.draw_line(Vector2(sx, -hh + 1.55), Vector2(sx, hh - 0.22), Color(1, 1, 1, 0.62), 0.12)
	ci.draw_line(Vector2(start_x, hh - 0.22), Vector2(start_x + cap * stall_w, hh - 0.22), Color(1, 1, 1, 0.35), 0.10)

	# Draw miniature parked cars matching the exact colors of arrived vehicles
	for i in mini(h.parked.size(), cap):
		var p: Dictionary = h.parked[i]
		var px: float = start_x + (float(i) + 0.5) * stall_w
		var py: float = hh - 1.48
		var cidx := int(p.get("color_idx", i))
		var col: Color = CarRenderer.CAR_COLORS[posmod(cidx, CarRenderer.CAR_COLORS.size())]
		if str(p.get("type_id", "car")) == "fast":
			col = Color("ff4d6d")
		elif str(p.get("type_id", "car")) == "convoy":
			col = Color("f6c945")
		ci.draw_rect(Rect2(px - 0.56, py - 0.92, 1.12, 1.84), col.darkened(0.28))
		ci.draw_rect(Rect2(px - 0.46, py - 0.80, 0.92, 1.60), col)
		ci.draw_rect(Rect2(px - 0.34, py - 0.52, 0.68, 0.38), Color("2b384c"))
		ci.draw_rect(Rect2(px - 0.34, py + 0.24, 0.68, 0.26), Color("2b384c"))
		ci.draw_rect(Rect2(px - 0.36, py - 0.16, 0.72, 0.42), col.lightened(0.22))

	ci.draw_set_transform(offset, 0.0, Vector2(ppu, ppu))


func _draw_shop_building(ci: CanvasItem, c: Vector2, t: Vector2, offset: Vector2, ppu: float) -> void:
	var frame := Transform2D(t * 1.32, Geo.right_of(t) * 1.32, c)
	var base := Transform2D(Vector2(ppu, 0), Vector2(0, ppu), offset)
	ci.draw_set_transform_matrix(base * frame)
	# Warm patio apron
	ci.draw_rect(Rect2(-1.8, -3.55, 3.6, 1.7), Color("e7dfd0"))
	# Outdoor cafe patio umbrellas (distinct Shop/Cafe cue!)
	for ux in [-1.15, 1.15]:
		var up := Vector2(ux, -2.75)
		ci.draw_circle(up + Vector2(0.12, 0.16), 0.56, Color(0.12, 0.14, 0.16, 0.18))
		ci.draw_circle(up, 0.54, Color("e66756") if ux < 0.0 else Color("f2b749"))
		ci.draw_circle(up, 0.16, Color("fff8ee"))
	# Drop shadow + warm walls + cozy terracotta-cream flat roof
	ci.draw_rect(Rect2(-2.1, -1.75, 4.9, 4.7), Color(0.12, 0.14, 0.16, 0.22))
	ci.draw_rect(Rect2(-2.45, -2.15, 4.9, 4.35), Color("faf4e8"))
	ci.draw_rect(Rect2(-2.1, -1.8, 4.2, 3.65), Color("c47858"))
	# Striped cream/coral cafe awning facing road
	for k in 5:
		var acol := Color("fff8ee") if k % 2 == 0 else Color("d15447")
		ci.draw_rect(Rect2(-2.2 + k * 0.88, -2.32, 0.88, 0.72), acol)
	# Warm roof skylight
	ci.draw_rect(Rect2(-0.8, -0.35, 1.6, 1.25), Color("f2d08b"))
	ci.draw_set_transform(offset, 0.0, Vector2(ppu, ppu))


func _draw_office_building(ci: CanvasItem, c: Vector2, t: Vector2, offset: Vector2, ppu: float) -> void:
	var frame := Transform2D(t * 1.36, Geo.right_of(t) * 1.36, c)
	var base := Transform2D(Vector2(ppu, 0), Vector2(0, ppu), offset)
	ci.draw_set_transform_matrix(base * frame)
	# Clean paved courtyard + entrance canopy + green planters
	ci.draw_rect(Rect2(-2.0, -3.55, 4.0, 1.65), Color("d8dde2"))
	ci.draw_rect(Rect2(-0.9, -2.75, 1.8, 0.72), Color("53697a"))
	for px in [-1.55, 1.55]:
		ci.draw_rect(Rect2(px - 0.34, -3.15, 0.68, 0.68), Color("ece8df"))
		ci.draw_circle(Vector2(px, -2.81), 0.28, Color("6ca364"))
	# Drop shadow + modern concrete trim + slate-blue glass roof
	ci.draw_rect(Rect2(-2.15, -1.7, 4.95, 4.85), Color(0.10, 0.14, 0.18, 0.24))
	ci.draw_rect(Rect2(-2.45, -2.15, 4.9, 4.55), Color("e5eaee"))
	ci.draw_rect(Rect2(-2.1, -1.8, 4.2, 3.85), Color("4f7088"))
	# Architectural glass skylight panels with crisp diagonal reflection sheen
	for kx in 2:
		for ky in 2:
			ci.draw_rect(Rect2(-1.75 + kx * 1.82, -1.45 + ky * 1.65, 1.62, 1.42), Color("7da7c4"))
	ci.draw_line(Vector2(-1.75, 0.6), Vector2(0.85, -1.45), Color(1, 1, 1, 0.32), 0.36)
	ci.draw_line(Vector2(-0.35, 1.6), Vector2(1.75, -0.15), Color(1, 1, 1, 0.24), 0.26)
	ci.draw_set_transform(offset, 0.0, Vector2(ppu, ppu))


func _draw_house_at(ci: CanvasItem, c: Vector2, t: Vector2, roof: Color, h, offset: Vector2, ppu: float, per_upg: int) -> void:
	var frame := Transform2D(t * HOUSE_SCALE, Geo.right_of(t) * HOUSE_SCALE, c)
	var base := Transform2D(Vector2(ppu, 0), Vector2(0, ppu), offset)
	ci.draw_set_transform_matrix(base * frame)
	# Driveway apron joining cleanly into road curb
	ci.draw_rect(Rect2(-1.1, -3.7, 2.2, 1.9), Color(0.84, 0.82, 0.76))
	ci.draw_rect(Rect2(-0.82, -3.7, 1.64, 1.8), Color(0.75, 0.73, 0.67))
	# Drop shadow
	ci.draw_rect(Rect2(-1.9, -1.7, 4.5, 4.5), Color(0.12, 0.16, 0.12, 0.2))
	# Walls + muted dual-tone pitched roof
	ci.draw_rect(Rect2(-2.2, -2.2, 4.4, 4.4), WALLS)
	ci.draw_rect(Rect2(-1.85, -1.85, 3.7, 1.85), roof.lightened(0.08))
	ci.draw_rect(Rect2(-1.85, 0.0, 3.7, 1.85), roof.darkened(0.14))
	# Ridge line + little chimney
	ci.draw_line(Vector2(-1.85, 0.0), Vector2(1.85, 0.0), Color(1, 1, 1, 0.28), 0.22)
	ci.draw_rect(Rect2(0.7, -1.2, 0.65, 0.65), Color(0.92, 0.9, 0.86))
	# Tiny door facing road
	ci.draw_rect(Rect2(-0.4, -2.25, 0.8, 0.6), Color(0.32, 0.22, 0.16))
	# Subtle delivery progress pips toward Lv2
	if h.deliveries > 0 and per_upg > 0:
		var prog := mini(h.deliveries, per_upg)
		for k in per_upg:
			var px := (k - (per_upg - 1) * 0.5) * 0.9
			var pip_col := Color("e8a838") if k < prog else Color(0.2, 0.22, 0.26, 0.3)
			ci.draw_circle(Vector2(px, 1.2), 0.28, pip_col)
	ci.draw_set_transform(offset, 0.0, Vector2(ppu, ppu))


func _draw_shop_lv2(ci: CanvasItem, c: Vector2, t: Vector2, h, offset: Vector2, ppu: float, per_upg: int) -> void:
	var frame := Transform2D(t * 1.38, Geo.right_of(t) * 1.38, c)
	var base := Transform2D(Vector2(ppu, 0), Vector2(0, ppu), offset)
	ci.draw_set_transform_matrix(base * frame)
	ci.draw_rect(Rect2(-1.18, -3.7, 2.36, 1.9), Color("dfd9cf"))
	ci.draw_rect(Rect2(-0.9, -3.7, 1.8, 1.8), Color("cfcac0"))
	ci.draw_rect(Rect2(-2.05, -1.75, 4.75, 4.6), Color(0.12, 0.14, 0.16, 0.22))
	ci.draw_rect(Rect2(-2.4, -2.2, 4.8, 4.4), Color("f7f3ea"))
	ci.draw_rect(Rect2(-2.05, -1.85, 4.1, 3.7), Color("a8744f"))
	# Warm cream/timber awning along road side
	for k in 4:
		var acol := Color("f8f2e4") if k % 2 == 0 else Color("8c5c3a")
		ci.draw_rect(Rect2(-2.05 + k * 1.025, -2.2, 1.025, 0.58), acol)
	# Small skylight
	ci.draw_rect(Rect2(-0.7, -0.5, 1.4, 1.2), Color("9fc4d4"))
	# Delivery pips toward Lv3 Hub
	var need := maxi(1, per_upg)
	var have := clampi(h.deliveries - per_upg, 0, need)
	for k in need:
		var px := (k - (need - 1) * 0.5) * 0.9
		var pip_col := Color("ffd23f") if k < have else Color(0.2, 0.22, 0.26, 0.32)
		ci.draw_circle(Vector2(px, 1.25), 0.28, pip_col)
	ci.draw_set_transform(offset, 0.0, Vector2(ppu, ppu))


func _draw_hub(ci: CanvasItem, c: Vector2, t: Vector2, clock: float, offset: Vector2, ppu: float) -> void:
	var frame := Transform2D(t * 1.45, Geo.right_of(t) * 1.45, c)
	var base := Transform2D(Vector2(ppu, 0), Vector2(0, ppu), offset)
	var pulse := 0.5 + 0.5 * sin(clock * 4.5)
	ci.draw_circle(c, 5.1, Color(1.0, 0.55, 0.22, 0.16 + 0.12 * pulse))
	ci.draw_set_transform_matrix(base * frame)
	ci.draw_rect(Rect2(-1.0, -3.5, 2.0, 1.6), Color("d8d4ca"))
	ci.draw_rect(Rect2(-2.2, -1.8, 5.1, 4.9), Color(0.12, 0.14, 0.16, 0.25))
	ci.draw_rect(Rect2(-2.6, -2.3, 5.2, 4.6), Color("faf6ee"))
	ci.draw_rect(Rect2(-2.2, -1.9, 4.4, 3.8), Color("c96a42"))
	# Striped awning along front edge
	for k in 5:
		var acol := Color("fff8ee") if k % 2 == 0 else Color("a84336")
		ci.draw_rect(Rect2(-2.2 + k * 0.88, -2.3, 0.88, 0.65), acol)
	# Rooftop skylight
	ci.draw_rect(Rect2(-0.9, -0.5, 1.8, 1.5), Color("8cc8e0"))
	ci.draw_set_transform(offset, 0.0, Vector2(ppu, ppu))
