extends RefCounted
## Cozy Daylight Miniature environment renderer (Lane-First "Split & Snap"):
## Unified single-lane painter ribbons compiled into two cached ArrayMeshes:
##   _ground_road_mesh — shadows, curbs, asphalt, snapped centerlines, split
##                       chevrons, Express white shoulders, yield triangles, crosswalks
##   _bridge_road_mesh — cast shadow over ground cars, concrete parapet rails,
##                       abutment caps, bridge deck asphalt, deck markings
## Also draws curated park_features (ponds, groves, plazas), dual-sided Island
## Courtyard buildings, and village houses (Lv1/Lv2/Lv3 Hub).

const Geo = preload("res://sim/geo.gd")
const Geometry = preload("res://render/geometry.gd")
const CarRenderer = preload("res://render/car_renderer.gd")
const RoadGeometry = preload("res://sim/road_geometry.gd")
const House = preload("res://sim/house.gd")
const Ctl = preload("res://sim/intersection.gd").Ctl

const GRASS := Color("dfe8d3")
const GRASS_PATCH := Color("d4e0c4")
const CURB := Color("ebe7dc")
const CURB_SHADOW := Color(0.14, 0.18, 0.14, 0.18)
const ASPHALT := Color("515763")
const ASPHALT_BRIDGE := Color("5a616e")
const ASPHALT_EXPRESS := Color("373d47") # fresh dark highway tarmac for Express Lanes
const ASPHALT_DARK := Color("454b56")
const BRIDGE_SHADOW := Color(0.08, 0.11, 0.14, 0.28)
const BRIDGE_RAIL := Color("8f96a2")
const BRIDGE_DECK_RIM := Color("e6e4dc")
const LANE_LINE := Color(0.95, 0.94, 0.9, 0.52)
const LANE_LINE_EXPRESS := Color(0.96, 0.97, 0.99, 0.72)
const ARROW_COL := Color(0.96, 0.94, 0.84, 0.72)
const POND := Color("88c5d9")
const POND_RIM := Color("c6dfb9")
const WALLS := Color("f4f1e8")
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
var _plazas: Array = [] # {pos, r}
var _patches: Array = [] # {pos, r}
var _road_anim: Dictionary = {} # road_index -> progress 0..1
var _ground_road_mesh: ArrayMesh = null
var _bridge_road_mesh: ArrayMesh = null
var _road_cache_key := ""


func populate_scenery(world, seed_val: int = 1) -> void:
	_trees.clear()
	_ponds.clear()
	_plazas.clear()
	_patches.clear()
	_ground_road_mesh = null
	_bridge_road_mesh = null
	_road_cache_key = ""
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val * 31337 + 17
	var bounds := _world_bounds(world).grow(65.0)
	for i in 18:
		_patches.append({
			"pos": Vector2(rng.randf_range(bounds.position.x, bounds.end.x), rng.randf_range(bounds.position.y, bounds.end.y)),
			"r": rng.randf_range(12.0, 28.0),
		})
	# Populate curated park features inside split medians & divided boulevard islands
	for pf in world.park_features:
		var ip: Vector2 = pf.pos
		var idir: Vector2 = pf.get("dir", Vector2(0.0, 1.0))
		if idir.length_squared() < 0.0001:
			idir = Vector2(0.0, 1.0)
		else:
			idir = idir.normalized()
		var irgt: Vector2 = Geo.right_of(idir)
		var rx: float = float(pf.get("rx", 3.2))
		var ry: float = float(pf.get("ry", 4.5))
		var style: String = str(pf.get("style", "pond"))
		var r_fit: float = maxf(1.6, minf(rx, ry) * 0.72)
		match style:
			"grove":
				_trees.append({"pos": ip, "r": clampf(r_fit * 0.62, 1.25, 2.0), "shade": 0.35})
				_trees.append({"pos": ip + idir * maxf(1.8, ry * 0.72), "r": clampf(r_fit * 0.48, 1.05, 1.55), "shade": 0.65})
				_trees.append({"pos": ip - idir * maxf(1.8, ry * 0.72), "r": clampf(r_fit * 0.46, 1.05, 1.50), "shade": 0.20})
				if rx >= 3.2:
					_trees.append({"pos": ip + irgt * (rx * 0.36) + idir * 0.5, "r": 1.08, "shade": 0.52})
					_trees.append({"pos": ip - irgt * (rx * 0.36) - idir * 0.5, "r": 1.04, "shade": 0.42})
			"plaza":
				_plazas.append({"pos": ip, "r": clampf(r_fit * 0.92, 2.1, 3.8)})
				_ponds.append({"pos": ip, "r": clampf(r_fit * 0.42, 1.0, 1.75), "angle": 0.0})
				_trees.append({"pos": ip + idir * maxf(2.4, ry * 0.85), "r": 1.15, "shade": 0.32})
				_trees.append({"pos": ip - idir * maxf(2.4, ry * 0.85), "r": 1.15, "shade": 0.58})
			_: # "pond"
				_ponds.append({"pos": ip, "r": clampf(r_fit * 0.86, 1.75, 3.4), "angle": 0.4})
				_trees.append({"pos": ip - idir * maxf(2.5, ry * 0.86), "r": 1.24, "shade": 0.25})
				_trees.append({"pos": ip + idir * maxf(2.5, ry * 0.86), "r": 1.18, "shade": 0.58})

	for i in 3:
		for attempt in 20:
			var p := Vector2(rng.randf_range(bounds.position.x + 8, bounds.end.x - 8), rng.randf_range(bounds.position.y + 8, bounds.end.y - 8))
			var r := rng.randf_range(6.5, 10.5)
			if _scenery_clear(world, p, r + 5.5):
				_ponds.append({"pos": p, "r": r, "angle": rng.randf() * TAU})
				break
	for i in 95:
		var p := Vector2(rng.randf_range(bounds.position.x, bounds.end.x), rng.randf_range(bounds.position.y, bounds.end.y))
		var r := rng.randf_range(1.6, 2.9)
		if _scenery_clear(world, p, r + 4.2):
			_trees.append({"pos": p, "r": r, "shade": rng.randf()})


func prune_scenery(world) -> void:
	_trees = _trees.filter(func(t): return _scenery_clear(world, t.pos, t.r + 3.2))
	_ponds = _ponds.filter(func(pd): return _scenery_clear(world, pd.pos, pd.r + 3.5))
	_plazas = _plazas.filter(func(pl): return _scenery_clear(world, pl.pos, pl.r + 2.8))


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
		for l in r.get("lanes", [r.lane_ab]):
			if l == null:
				continue
			if l.path != null:
				for pt in l.path.points:
					rect = rect.expand(pt)
			else:
				rect = rect.expand(l.start).expand(l.end)
	return rect


func _scenery_clear(world, p: Vector2, pad: float) -> bool:
	for r in world.roads:
		if world._dist_to_road(p, r) < world.tuning.box_size * 0.45 + pad:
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
	for pl in _plazas:
		ci.draw_circle(pl.pos + Vector2(0.25, 0.35), float(pl.r) + 0.4, Color(0.12, 0.14, 0.12, 0.14))
		ci.draw_circle(pl.pos, float(pl.r), Color("e7dfd0"))
		ci.draw_arc(pl.pos, float(pl.r) - 0.35, 0.0, TAU, 24, Color("d4c9b6"), 0.25)
	for pd in _ponds:
		ci.draw_circle(pd.pos, pd.r + 1.0, POND_RIM)
		ci.draw_circle(pd.pos, pd.r, POND)
		ci.draw_arc(pd.pos + Vector2(-pd.r * 0.2, -pd.r * 0.2), pd.r * 0.55, 0.2, 1.5, 16, Color(1, 1, 1, 0.35), 0.35)


func _road_key(world) -> String:
	var parts := PackedStringArray([str(world.roads.size()), str(world.intersections.size()), str(world.lanes.size()), str(world.tuning.box_size)])
	for r in world.roads:
		var r_spd := 0
		for l in r.get("lanes", [r.lane_ab]):
			if l != null and l.speed_mult > 1.0:
				r_spd = 1
				break
		var ba_closed := 1 if (r.lane_ba != null and r.lane_ba.one_way_closed) else 0
		parts.append("%d%d%d%d%d" % [
			1 if r.b != null else 0,
			r_spd,
			ba_closed,
			1 if bool(r.get("one_way", false)) else 0,
			r.get("splits", []).size(),
		])
	for l in world.lanes:
		parts.append("%d:%d" % [l.bridge_spans.size(), 1 if l.speed_mult > 1.0 else 0])
	for n in world.intersections:
		parts.append("%d%d%d" % [n.arms.size(), 1 if n.historic else 0, n.control])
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


## Sample a lane sub-range [s0, s1] into a smooth polyline.
func _sample_lane_range(lane, s0: float, s1: float, bleed_start: bool = false, bleed_end: bool = false, tuck_start: bool = false, tuck_end: bool = false) -> PackedVector2Array:
	var a: float = clampf(s0, 0.0, lane.length)
	var b: float = clampf(s1, 0.0, lane.length)
	if b <= a + 0.05:
		return PackedVector2Array()
	var steps: int = maxi(4, int(ceil((b - a) / 2.2)))
	var pts := PackedVector2Array()
	if tuck_start and lane.from_node != null:
		var h0: Vector2 = lane.heading_at(0.0)
		pts.append(lane.point_at(0.0) - h0 * 1.35)
	if bleed_start:
		var h_s: Vector2 = lane.heading_at(0.0)
		pts.append(lane.point_at(0.0) - h_s * 110.0)
	for i in steps + 1:
		var s: float = lerpf(a, b, float(i) / float(steps))
		pts.append(lane.point_at(s))
	if tuck_end and lane.to_node != null:
		var h1: Vector2 = lane.heading_at(lane.length)
		pts.append(lane.point_at(lane.length) + h1 * 1.35)
	if bleed_end:
		var h_e: Vector2 = lane.heading_at(lane.length)
		pts.append(lane.point_at(lane.length) + h_e * 110.0)
	return pts


## Returns array of {"pts", "s0", "s1", "cap_s", "cap_e"} for ground or bridge segments of `lane`.
func _lane_visual_segments(r: Dictionary, lane, prog: float, bridge_only: bool) -> Array:
	var max_s: float = lane.length * clampf(prog, 0.0, 1.0)
	if max_s < 0.2:
		return []
	var has_offscreen: bool = (r.b == null and float(r.get("offscreen_tail", 0.0)) > 0.0 and prog >= 0.999)
	var bleed_s: bool = has_offscreen and lane.is_entry()
	var bleed_e: bool = has_offscreen and lane.is_exit()
	if not lane.has_bridge():
		if bridge_only:
			return []
		var pts := _sample_lane_range(lane, 0.0, max_s, bleed_s, bleed_e, true, prog >= 0.99)
		if pts.size() < 2:
			return []
		return [{"pts": pts, "s0": 0.0, "s1": max_s, "cap_s": lane.from_node != null, "cap_e": lane.to_node != null and prog >= 0.99}]

	var spans: Array = lane.bridge_spans.duplicate()
	spans.sort_custom(func(x, y): return float(x.s0) < float(y.s0))
	var out: Array = []
	if bridge_only:
		for sp in spans:
			var s0: float = minf(float(sp.s0), max_s)
			var s1: float = minf(float(sp.s1), max_s)
			if s1 > s0 + 0.3:
				var bpts := _sample_lane_range(lane, s0, s1)
				if bpts.size() >= 2:
					out.append({"pts": bpts, "s0": s0, "s1": s1, "cap_s": false, "cap_e": false})
	else:
		var cursor: float = 0.0
		for sp in spans:
			var bs0: float = float(sp.s0)
			var bs1: float = float(sp.s1)
			var seg_end: float = minf(max_s, bs0 + 0.6)
			if seg_end > cursor + 0.2:
				var gpts := _sample_lane_range(lane, cursor, seg_end, bleed_s and cursor <= 0.01, false, cursor <= 0.01, false)
				if gpts.size() >= 2:
					out.append({"pts": gpts, "s0": cursor, "s1": seg_end, "cap_s": cursor <= 0.01 and lane.from_node != null, "cap_e": false})
			cursor = maxf(cursor, bs1 - 0.6)
			if cursor >= max_s:
				break
		if max_s > cursor + 0.2:
			var tail_pts := _sample_lane_range(lane, cursor, max_s, false, bleed_e, false, prog >= 0.99)
			if tail_pts.size() >= 2:
				out.append({"pts": tail_pts, "s0": cursor, "s1": max_s, "cap_s": false, "cap_e": lane.to_node != null and prog >= 0.99})
	return out


func _rebuild_road_meshes(world) -> void:
	var box: float = world.tuning.box_size
	var half: float = box * 0.5
	var lw: float = box * 0.5
	var w_asphalt: float = lw + 0.32 # 3.52 -> seamless overlap erases inner curb seam when snapped!
	var w_curb: float = w_asphalt + 2.15 # 5.60
	var w_shadow: float = w_curb + 0.35 # 5.95
	var sh := Vector2(0.4, 0.65)

	var gv := PackedVector2Array()
	var gc := PackedColorArray()
	var bv := PackedVector2Array()
	var bc := PackedColorArray()

	# Gather lane visual segments per corridor once
	var ground_segs: Array = [] # {road, lane, seg, prog}
	var bridge_segs: Array = []
	for r in world.roads:
		var prog := float(_road_anim.get(r.index, 1.0))
		for l in r.get("lanes", [r.lane_ab]):
			if l == null or l.one_way_closed:
				continue
			for gseg in _lane_visual_segments(r, l, prog, false):
				ground_segs.append({"road": r, "lane": l, "seg": gseg, "prog": prog})
			for bseg in _lane_visual_segments(r, l, prog, true):
				bridge_segs.append({"road": r, "lane": l, "seg": bseg, "prog": prog})

	# === GROUND MESH ===
	# G1. Ground shadows
	for item in ground_segs:
		var s: Dictionary = item.seg
		_append_ribbon_tris(gv, gc, s.pts, w_shadow, CURB_SHADOW, bool(s.cap_s), bool(s.cap_e), sh)
	for n in world.intersections:
		var nr: float = half * (1.28 if n.is_tappable() else (0.90 if n.is_free_fork() else 1.02))
		_append_disc(gv, gc, n.pos + sh, nr + 0.6, 20, CURB_SHADOW)

	# G2. Raised cream curbs (inner seam automatically erased by G3 asphalt where snapped!)
	for item in ground_segs:
		var s: Dictionary = item.seg
		_append_ribbon_tris(gv, gc, s.pts, w_curb, CURB, bool(s.cap_s), bool(s.cap_e))
	for n in world.intersections:
		var col := Color("e6c8a8") if n.historic else CURB
		var nr: float = half * (1.28 if n.is_tappable() else (0.90 if n.is_free_fork() else 1.02))
		_append_disc(gv, gc, n.pos, nr + 0.5, 22, col)

	# G3. Ground asphalt surface
	for item in ground_segs:
		var l = item.lane
		var s: Dictionary = item.seg
		var acol: Color = ASPHALT_EXPRESS if l.speed_mult > 1.0 else ASPHALT
		_append_ribbon_tris(gv, gc, s.pts, w_asphalt, acol, bool(s.cap_s), bool(s.cap_e))
	for n in world.intersections:
		var ncol := Color("6e5d52") if n.historic else ASPHALT
		var nr: float = half * (1.24 if n.is_tappable() else (0.86 if n.is_free_fork() else 0.92))
		_append_disc(gv, gc, n.pos, nr, 22, ncol)
		if n.historic:
			for i in 24:
				var a0 := TAU * float(i) / 24.0
				var a1 := TAU * float(i + 1) / 24.0
				_append_line_quad(gv, gc, n.pos + Vector2.from_angle(a0) * nr, n.pos + Vector2.from_angle(a1) * nr, 0.42, Color("d49b6a"))

	# G4. Static ground lane markings (snapped dashed centerline, split/1-way chevrons, Express shoulders)
	for r in world.roads:
		var prog := float(_road_anim.get(r.index, 1.0))
		var ab = r.lane_ab
		var ba = r.lane_ba
		var splits: Array = r.get("splits", [])
		var is_express: bool = (ab != null and ab.speed_mult > 1.0)
		var dash_col: Color = LANE_LINE_EXPRESS if is_express else LANE_LINE
		var is_solo: bool = (ba == null or ba.one_way_closed)
		var pad_a: float = (half + 3.0) if (r.a != null and r.a.is_tappable()) else ((half + 1.0) if r.a != null else 0.0)
		var pad_b: float = (half + 3.0) if (r.b != null and r.b.is_tappable()) else ((half + 1.0) if r.b != null else 0.0)

		if is_solo:
			if ab != null:
				_append_lane_chevrons_ground(gv, gc, ab, 2.2, ab.length * prog - 2.0, ARROW_COL)
				if is_express:
					_append_lane_shoulders(gv, gc, ab, w_asphalt * 0.42, true, true, 1.2, ab.length * prog - 1.2, r.b == null and prog >= 0.999 and float(r.get("offscreen_tail", 0.0)) > 0.0, ab.is_entry(), ab.is_exit())
		elif r.has("center_path") and not bool(r.get("median_bridge", false)):
			var cp = r.center_path
			var s_from: float = pad_a
			var s_to: float = float(cp.length) * prog - (pad_b if (r.b != null and prog >= 0.99) else 0.0)
			if s_to > s_from + 0.5:
				var dist: float = s_from
				while dist < s_to:
					var sep: Vector2 = RoadGeometry.split_offsets_at(splits, dist) if not splits.is_empty() else Vector2.ZERO
					if sep.x + sep.y <= 0.15:
						var p0: Vector2 = cp.pose(dist).pos
						var p1: Vector2 = cp.pose(minf(dist + 1.7, s_to)).pos
						_append_line_quad(gv, gc, p0, p1, 0.28, dash_col)
					dist += 3.2
				# Offscreen bleed centerline dashes
				if r.b == null and prog >= 0.999 and float(r.get("offscreen_tail", 0.0)) > 0.0 and cp.points.size() >= 2:
					var lp: Vector2 = cp.points[cp.points.size() - 1]
					var pp: Vector2 = cp.points[cp.points.size() - 2]
					var td := (lp - pp).normalized()
					var ext := maxf(0.0, dist - s_to)
					while ext < 108.0:
						_append_line_quad(gv, gc, lp + td * ext, lp + td * minf(ext + 1.7, 108.0), 0.28, dash_col)
						ext += 3.2
			# Static chevrons along split portions of both opposing carriageways
			if not splits.is_empty():
				_append_split_chevrons(gv, gc, ab, cp, splits, ARROW_COL, true)
				_append_split_chevrons(gv, gc, ba, cp, splits, ARROW_COL, false)
			# Express lane static white shoulders on both lanes
			if is_express:
				var has_tail: bool = (r.b == null and prog >= 0.999 and float(r.get("offscreen_tail", 0.0)) > 0.0)
				_append_lane_shoulders(gv, gc, ab, w_asphalt * 0.42, not splits.is_empty(), true, 1.4, ab.length * prog - 1.4, has_tail, false, ab.is_exit())
				_append_lane_shoulders(gv, gc, ba, w_asphalt * 0.42, not splits.is_empty(), true, 1.4, ba.length * prog - 1.4, has_tail, ba.is_entry(), false)

	# Static painted yield triangles on secondary ramp arm of every Ctl.MERGE zipper merge
	for n in world.intersections:
		if n.control == Ctl.MERGE and n.yield_arm >= 0 and n.yield_arm < n.arms.size():
			var yarm = n.arms[n.yield_arm]
			var in_dir: Vector2 = -yarm.dir # travel direction entering merge
			var side: Vector2 = Geo.right_of(in_dir)
			var base: Vector2 = yarm.in_point - in_dir * 0.85
			for k in [-1, 0, 1]:
				var tc: Vector2 = base + side * (float(k) * 0.88)
				var tip: Vector2 = tc + in_dir * 0.56
				var bl: Vector2 = tc - in_dir * 0.32 - side * 0.32
				var br: Vector2 = tc - in_dir * 0.32 + side * 0.32
				_append_tri(gv, gc, tip, bl, br, Color(1.0, 1.0, 1.0, 0.78))

	# G5. Zebra crosswalks on outer tappable light arms only (skip median arms & out-only arms)
	for n in world.intersections:
		if not n.is_tappable() or n.arms.size() < 3:
			continue
		for arm in n.arms:
			if arm.one_way == 1 or arm.is_median:
				continue
			var along: Vector2 = arm.dir
			var across: Vector2 = Geo.right_of(along)
			var base: Vector2 = n.pos + along * (n.half + 1.85)
			var lo := -1 if arm.one_way != 0 else -2
			var hi := 2 if arm.one_way != 0 else 3
			for k in range(lo, hi):
				var p: Vector2 = base + across * (k * 1.1)
				_append_line_quad(gv, gc, p - along * 0.44, p + along * 0.44, 0.42, Color(1, 1, 1, 0.62))

	# === BRIDGE MESH ===
	var b_sh := Vector2(1.25, 1.85)
	# B1. Deep cast shadow falling over underlying ground roads & cars
	for item in bridge_segs:
		var s: Dictionary = item.seg
		_append_ribbon_tris(bv, bc, s.pts, w_asphalt + 1.65, BRIDGE_SHADOW, false, false, b_sh)
	# B2. Concrete parapet / guardrails + abutment caps
	for item in bridge_segs:
		var s: Dictionary = item.seg
		_append_ribbon_tris(bv, bc, s.pts, w_asphalt + 1.55, BRIDGE_RAIL, false, false)
		_append_ribbon_tris(bv, bc, s.pts, w_asphalt + 1.10, BRIDGE_DECK_RIM, false, false)
		var pts: PackedVector2Array = s.pts
		if pts.size() >= 2:
			var d0 := (pts[1] - pts[0]).normalized()
			var r0 := Geo.right_of(d0) * (w_asphalt * 0.5 + 0.68)
			_append_line_quad(bv, bc, pts[0] - r0, pts[0] + r0, 0.72, Color("c4c8cf"))
			var npts := pts.size()
			var d1 := (pts[npts - 1] - pts[npts - 2]).normalized()
			var r1 := Geo.right_of(d1) * (w_asphalt * 0.5 + 0.68)
			_append_line_quad(bv, bc, pts[npts - 1] - r1, pts[npts - 1] + r1, 0.72, Color("c4c8cf"))
	# B3. Bridge deck asphalt
	for item in bridge_segs:
		var l = item.lane
		var s: Dictionary = item.seg
		var bcol: Color = ASPHALT_EXPRESS if l.speed_mult > 1.0 else ASPHALT_BRIDGE
		_append_ribbon_tris(bv, bc, s.pts, w_asphalt, bcol, false, false)
	# B4. Bridge deck static markings
	for item in bridge_segs:
		var l = item.lane
		var s: Dictionary = item.seg
		var s0: float = float(s.s0)
		var s1: float = float(s.s1)
		_append_chevrons_in_range(bv, bc, l, s0 + 1.6, s1 - 1.6, ARROW_COL)

	var gmesh := ArrayMesh.new()
	if gv.size() >= 3:
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = gv
		arr[Mesh.ARRAY_COLOR] = gc
		gmesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	_ground_road_mesh = gmesh

	var bmesh := ArrayMesh.new()
	if bv.size() >= 3:
		var barr := []
		barr.resize(Mesh.ARRAY_MAX)
		barr[Mesh.ARRAY_VERTEX] = bv
		barr[Mesh.ARRAY_COLOR] = bc
		bmesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, barr)
	_bridge_road_mesh = bmesh


func _append_lane_chevrons_ground(verts: PackedVector2Array, cols: PackedColorArray, lane, s_from: float, s_to: float, col: Color) -> void:
	if s_to <= s_from + 1.0:
		return
	var dist: float = s_from + 2.0
	while dist < s_to:
		if not lane.is_elevated_at(dist) and not lane.is_elevated_at(dist - 2.2) and not lane.is_elevated_at(dist + 2.2):
			var pose: Dictionary = lane.pose_at(dist)
			var d: Vector2 = pose.heading
			var side: Vector2 = Geo.right_of(d)
			var c: Vector2 = pose.pos
			_append_line_quad(verts, cols, c - d * 0.65 - side * 0.78, c + d * 0.55, 0.30, col)
			_append_line_quad(verts, cols, c - d * 0.65 + side * 0.78, c + d * 0.55, 0.30, col)
		dist += 7.0


func _append_chevrons_in_range(verts: PackedVector2Array, cols: PackedColorArray, lane, s_from: float, s_to: float, col: Color) -> void:
	if s_to <= s_from + 1.0:
		return
	var span: float = s_to - s_from
	var count: int = maxi(1, int(span / 6.8))
	for i in count:
		var dist: float = s_from + span * (float(i) + 0.5) / float(count)
		var pose: Dictionary = lane.pose_at(dist)
		var d: Vector2 = pose.heading
		var side: Vector2 = Geo.right_of(d)
		var c: Vector2 = pose.pos
		_append_line_quad(verts, cols, c - d * 0.65 - side * 0.78, c + d * 0.55, 0.30, col)
		_append_line_quad(verts, cols, c - d * 0.65 + side * 0.78, c + d * 0.55, 0.30, col)


func _append_split_chevrons(verts: PackedVector2Array, cols: PackedColorArray, lane, cp, splits: Array, col: Color, is_ab: bool) -> void:
	if lane == null or cp == null:
		return
	for sp in splits:
		var s0: float = float(sp.get("s0", 0.0)) + 2.5
		var s1: float = float(sp.get("s1", 0.0)) - 2.5
		if s1 <= s0 + 1.0:
			continue
		var total: float = float(cp.length)
		var ls0: float = s0 if is_ab else (total - s1)
		var ls1: float = s1 if is_ab else (total - s0)
		var count: int = maxi(2, int((ls1 - ls0) / 7.5))
		for i in count:
			var s: float = lerpf(ls0, ls1, (float(i) + 0.5) / float(count))
			var cs: float = s if is_ab else (total - s)
			var sep: Vector2 = RoadGeometry.split_offsets_at(splits, cs)
			if sep.x + sep.y < 1.2:
				continue
			var pose: Dictionary = lane.pose_at(clampf(s, 1.5, lane.length - 1.5))
			var d: Vector2 = pose.heading
			var side: Vector2 = Geo.right_of(d)
			var c: Vector2 = pose.pos
			_append_line_quad(verts, cols, c - d * 0.65 - side * 0.76, c + d * 0.55, 0.30, col)
			_append_line_quad(verts, cols, c - d * 0.65 + side * 0.76, c + d * 0.55, 0.30, col)


func _append_lane_shoulders(verts: PackedVector2Array, cols: PackedColorArray, lane, off: float, draw_left: bool, draw_right: bool, s_lo: float, s_hi: float, bleed: bool, bleed_start: bool, bleed_end: bool) -> void:
	if lane == null or s_hi <= s_lo + 0.5:
		return
	var steps: int = 24
	var prev_l := Vector2.ZERO
	var prev_r := Vector2.ZERO
	var has_prev := false
	for i in steps + 1:
		var s: float = lerpf(s_lo, s_hi, float(i) / float(steps))
		var pose: Dictionary = lane.pose_at(s)
		var rgt: Vector2 = Geo.right_of(pose.heading) * off
		var lp: Vector2 = pose.pos - rgt
		var rp: Vector2 = pose.pos + rgt
		if has_prev and not lane.is_elevated_at(s):
			if draw_left:
				_append_line_quad(verts, cols, prev_l, lp, 0.24, LANE_LINE_EXPRESS)
			if draw_right:
				_append_line_quad(verts, cols, prev_r, rp, 0.24, LANE_LINE_EXPRESS)
		prev_l = lp
		prev_r = rp
		has_prev = true
	if bleed and bleed_end:
		var p_end: Vector2 = lane.point_at(lane.length)
		var h_end: Vector2 = lane.heading_at(lane.length)
		var r_end: Vector2 = Geo.right_of(h_end) * off
		if draw_left:
			_append_line_quad(verts, cols, prev_l, p_end + h_end * 108.0 - r_end, 0.24, LANE_LINE_EXPRESS)
		if draw_right:
			_append_line_quad(verts, cols, prev_r, p_end + h_end * 108.0 + r_end, 0.24, LANE_LINE_EXPRESS)
	if bleed and bleed_start:
		var p0: Vector2 = lane.point_at(0.0)
		var h0: Vector2 = lane.heading_at(0.0)
		var r0: Vector2 = Geo.right_of(h0) * off
		var p_far: Vector2 = p0 - h0 * 108.0
		if draw_left:
			_append_line_quad(verts, cols, p_far - r0, p0 - r0, 0.24, LANE_LINE_EXPRESS)
		if draw_right:
			_append_line_quad(verts, cols, p_far + r0, p0 + r0, 0.24, LANE_LINE_EXPRESS)


func _ensure_meshes(world) -> void:
	var key := _road_key(world)
	if _ground_road_mesh == null or _bridge_road_mesh == null or key != _road_cache_key or not _road_anim.is_empty():
		_rebuild_road_meshes(world)
		_road_cache_key = key


func draw_roads(ci: CanvasItem, world, clock: float) -> void:
	draw_ground_roads(ci, world, clock)


func draw_ground_roads(ci: CanvasItem, world, clock: float) -> void:
	_ensure_meshes(world)
	if _ground_road_mesh != null:
		ci.draw_mesh(_ground_road_mesh, null)

	var box: float = world.tuning.box_size
	var half: float = box * 0.5
	# Dynamic-only overlays: stub caps, freight cues, loading bays, link conduits
	for r in world.roads:
		var prog := float(_road_anim.get(r.index, 1.0))
		if not bool(r.get("one_way", false)) and r.lane_ab.loading_bay:
			_draw_loading_bays(ci, world, r)
		if r.b == null and prog >= 0.99:
			var is_extended: bool = float(r.get("offscreen_tail", 0.0)) > 0.0
			var is_freight: bool = r.lane_ba != null and r.lane_ba.freight_corridor
			if not is_extended:
				var ed: Vector2 = r.get("end_dir", r.dir)
				var side := Geo.right_of(ed) * (half + 0.45)
				var edge_col := Color("f08a24") if is_freight else Color("d8ddd0")
				ci.draw_line(r.p_b - side, r.p_b + side, edge_col, 0.65)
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


func draw_bridge_roads(ci: CanvasItem, world) -> void:
	_ensure_meshes(world)
	if _bridge_road_mesh != null:
		ci.draw_mesh(_bridge_road_mesh, null)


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


func draw_houses(ci: CanvasItem, world, clock: float, offset: Vector2, ppu: float, cars = null) -> void:
	for h in world.houses:
		var c := Geometry.house_center(h, world.tuning)
		var heading: Vector2 = h.island_dir if h.is_island else h.lane.pose_at(h.lane_s).heading
		if h.is_parking_lot():
			_draw_parking_lot(ci, c, heading, h, clock, offset, ppu, cars)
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


func _draw_parking_lot(ci: CanvasItem, c: Vector2, t: Vector2, h, clock: float, offset: Vector2, ppu: float, cars = null) -> void:
	var cap: int = clampi(int(h.capacity), 3, 5)
	var lot_w: float = 1.65 * float(cap) + 0.9
	var lot_h: float = 4.6
	var frame := Transform2D(t * 1.15, Geo.right_of(t) * 1.15, c)
	var base := Transform2D(Vector2(ppu, 0), Vector2(0, ppu), offset)

	if h.burst_timer > 0.0:
		var pulse := 0.5 + 0.5 * sin(clock * 12.0)
		var k := 1.0 - clampf(h.burst_timer / 3.0, 0.0, 1.0)
		ci.draw_arc(c, lot_w * 0.68, -PI / 2.0, -PI / 2.0 + TAU * maxf(k, 0.08), 28, Color("ffbe33", 0.72 + 0.28 * pulse), 0.58)

	ci.draw_set_transform_matrix(base * frame)
	# Entry driveway apron + blue 'P' badge (dual-side drive-through aprons kiss both split curbs!)
	if h.is_island:
		ci.draw_rect(Rect2(-1.35, -4.10, 2.7, 2.10), Color("d5d3ca"))
		ci.draw_rect(Rect2(-1.35, 2.0, 2.7, 2.10), Color("d5d3ca"))
		for sy in [-2.85, 2.85]:
			ci.draw_circle(Vector2(0.0, sy), 0.68, Color("2e77c9"))
			ci.draw_line(Vector2(-0.22, sy + 0.38), Vector2(-0.22, sy - 0.36), Color.WHITE, 0.18)
			ci.draw_arc(Vector2(0.02, sy - 0.16), 0.22, -PI * 0.5, PI * 0.5, 10, Color.WHITE, 0.16)
			ci.draw_line(Vector2(-0.22, sy - 0.36), Vector2(0.02, sy - 0.36), Color.WHITE, 0.16)
			ci.draw_line(Vector2(-0.22, sy + 0.06), Vector2(0.02, sy + 0.06), Color.WHITE, 0.16)
	else:
		ci.draw_rect(Rect2(-1.35, -3.55, 2.7, 1.55), Color("d5d3ca"))
		ci.draw_circle(Vector2(0.0, -2.8), 0.68, Color("2e77c9"))
		ci.draw_line(Vector2(-0.22, -2.42), Vector2(-0.22, -3.16), Color.WHITE, 0.18)
		ci.draw_arc(Vector2(0.02, -2.96), 0.22, -PI * 0.5, PI * 0.5, 10, Color.WHITE, 0.16)
		ci.draw_line(Vector2(-0.22, -3.16), Vector2(0.02, -3.16), Color.WHITE, 0.16)
		ci.draw_line(Vector2(-0.22, -2.74), Vector2(0.02, -2.74), Color.WHITE, 0.16)

	var hw := lot_w * 0.5
	var hh := lot_h * 0.5
	ci.draw_rect(Rect2(-hw + 0.25, -hh + 0.32, lot_w, lot_h), Color(0.12, 0.15, 0.14, 0.22))
	var rim_col := Color("ebe7dc")
	if h.lot_state == House.LotState.FULL or h.burst_timer > 0.0:
		rim_col = Color("f0a830")
	elif h.lot_state == House.LotState.RELEASING:
		rim_col = Color("48b8d0")
	elif h.lot_state == House.LotState.FILLING or h.can_manual_release():
		rim_col = Color("34b87a")
	ci.draw_rect(Rect2(-hw - 0.28, -hh - 0.28, lot_w + 0.56, lot_h + 0.56), rim_col)
	ci.draw_rect(Rect2(-hw, -hh, lot_w, lot_h), Color("4c525e"))

	var stall_w: float = (lot_w - 0.6) / float(cap)
	var start_x: float = -hw + 0.3
	var stall_y0: float = -hh + 0.9 if h.is_island else -hh + 1.55
	var stall_y1: float = hh - 0.9 if h.is_island else hh - 0.22
	for k in cap + 1:
		var sx: float = start_x + k * stall_w
		ci.draw_line(Vector2(sx, stall_y0), Vector2(sx, stall_y1), Color(1, 1, 1, 0.62), 0.12)
	ci.draw_line(Vector2(start_x, stall_y1), Vector2(start_x + cap * stall_w, stall_y1), Color(1, 1, 1, 0.35), 0.10)

	for i in mini(h.parked.size(), cap):
		var p: Dictionary = h.parked[i]
		var stall_idx: int = clampi(int(p.get("stall", i)), 0, cap - 1)
		if cars != null and cars.is_stall_entering(h.id, stall_idx):
			continue
		var px: float = start_x + (float(stall_idx) + 0.5) * stall_w
		var py: float = 0.0 if h.is_island else (hh - 1.48)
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
	ci.draw_rect(Rect2(-1.8, -3.15, 3.6, 1.3), Color("e7dfd0"))
	for ux in [-1.15, 1.15]:
		var up := Vector2(ux, -2.55)
		ci.draw_circle(up + Vector2(0.12, 0.16), 0.56, Color(0.12, 0.14, 0.16, 0.18))
		ci.draw_circle(up, 0.54, Color("e66756") if ux < 0.0 else Color("f2b749"))
		ci.draw_circle(up, 0.16, Color("fff8ee"))
	ci.draw_rect(Rect2(-2.1, -1.75, 4.9, 4.7), Color(0.12, 0.14, 0.16, 0.22))
	ci.draw_rect(Rect2(-2.45, -2.15, 4.9, 4.35), Color("faf4e8"))
	ci.draw_rect(Rect2(-2.1, -1.8, 4.2, 3.65), Color("c47858"))
	for k in 5:
		var acol := Color("fff8ee") if k % 2 == 0 else Color("d15447")
		ci.draw_rect(Rect2(-2.2 + k * 0.88, -2.32, 0.88, 0.72), acol)
	ci.draw_rect(Rect2(-0.8, -0.35, 1.6, 1.25), Color("f2d08b"))
	ci.draw_set_transform(offset, 0.0, Vector2(ppu, ppu))


func _draw_office_building(ci: CanvasItem, c: Vector2, t: Vector2, offset: Vector2, ppu: float) -> void:
	var frame := Transform2D(t * 1.36, Geo.right_of(t) * 1.36, c)
	var base := Transform2D(Vector2(ppu, 0), Vector2(0, ppu), offset)
	ci.draw_set_transform_matrix(base * frame)
	ci.draw_rect(Rect2(-2.0, -3.05, 4.0, 1.15), Color("d8dde2"))
	ci.draw_rect(Rect2(-0.9, -2.52, 1.8, 0.62), Color("53697a"))
	for px in [-1.55, 1.55]:
		ci.draw_rect(Rect2(px - 0.32, -2.85, 0.64, 0.64), Color("ece8df"))
		ci.draw_circle(Vector2(px, -2.53), 0.26, Color("6ca364"))
	ci.draw_rect(Rect2(-2.15, -1.7, 4.95, 4.85), Color(0.10, 0.14, 0.18, 0.24))
	ci.draw_rect(Rect2(-2.45, -2.15, 4.9, 4.55), Color("e5eaee"))
	ci.draw_rect(Rect2(-2.1, -1.8, 4.2, 3.85), Color("4f7088"))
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
	ci.draw_rect(Rect2(-1.1, -3.7, 2.2, 1.9), Color(0.84, 0.82, 0.76))
	ci.draw_rect(Rect2(-0.82, -3.7, 1.64, 1.8), Color(0.75, 0.73, 0.67))
	ci.draw_rect(Rect2(-1.9, -1.7, 4.5, 4.5), Color(0.12, 0.16, 0.12, 0.2))
	ci.draw_rect(Rect2(-2.2, -2.2, 4.4, 4.4), WALLS)
	ci.draw_rect(Rect2(-1.85, -1.85, 3.7, 1.85), roof.lightened(0.08))
	ci.draw_rect(Rect2(-1.85, 0.0, 3.7, 1.85), roof.darkened(0.14))
	ci.draw_line(Vector2(-1.85, 0.0), Vector2(1.85, 0.0), Color(1, 1, 1, 0.28), 0.22)
	ci.draw_rect(Rect2(0.7, -1.2, 0.65, 0.65), Color(0.92, 0.9, 0.86))
	ci.draw_rect(Rect2(-0.4, -2.25, 0.8, 0.6), Color(0.32, 0.22, 0.16))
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
	for k in 4:
		var acol := Color("f8f2e4") if k % 2 == 0 else Color("8c5c3a")
		ci.draw_rect(Rect2(-2.05 + k * 1.025, -2.2, 1.025, 0.58), acol)
	ci.draw_rect(Rect2(-0.7, -0.5, 1.4, 1.2), Color("9fc4d4"))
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
	for k in 5:
		var acol := Color("fff8ee") if k % 2 == 0 else Color("a84336")
		ci.draw_rect(Rect2(-2.2 + k * 0.88, -2.3, 0.88, 0.65), acol)
	ci.draw_rect(Rect2(-0.9, -0.5, 1.8, 1.5), Color("8cc8e0"))
	ci.draw_set_transform(offset, 0.0, Vector2(ppu, ppu))
