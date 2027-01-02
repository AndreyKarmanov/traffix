extends RefCounted
## Slim Flat Vector Environment Renderer (Mini Motorways-inspired, 8-Way Grid):
## Compiles all static roads into two cached ArrayMeshes:
##   _ground_road_mesh — soft shadow, subtle shoulder hairline, flat slate asphalt,
##                       concentric exact-tangent junction & 45-degree gore fillets,
##                       rounded split gore noses, faint dashed centerlines, compact
##                       one-way ticks, Express white shoulders, yield triangles, crosswalks
##   _bridge_road_mesh — cast shadow, crisp side rails, abutment caps, deck asphalt,
##                       and deck directional ticks
## Also draws flat vector ponds, plazas, trees, and slimmer grid-aligned buildings.

const Geo = preload("res://sim/geo.gd")
const Geometry = preload("res://render/geometry.gd")
const CarRenderer = preload("res://render/car_renderer.gd")
const RoadGeometry = preload("res://sim/road_geometry.gd")
const House = preload("res://sim/house.gd")
const Ctl = preload("res://sim/intersection.gd").Ctl

# Slim Mini Motorways-inspired flat vector palette
const GRASS := Color("e6ecdb")
const GRASS_PATCH := Color("dde5cf")
const ROAD_EDGE := Color("cfd6c4") # ultra-slim subtle hairline shoulder (no thick cream border)
const ROAD_SHADOW := Color(0.14, 0.18, 0.16, 0.14)
const ASPHALT := Color("464e5c")
const ASPHALT_BRIDGE := Color("555e6e")
const ASPHALT_EXPRESS := Color("303744")
const ASPHALT_DARK := Color("3d4452")
const BRIDGE_SHADOW := Color(0.08, 0.11, 0.14, 0.24)
const BRIDGE_RAIL := Color("c6ccd4")
const BRIDGE_DECK_RIM := Color("e4e8ec")
const LANE_LINE := Color(0.96, 0.96, 0.93, 0.34)
const LANE_LINE_EXPRESS := Color(0.96, 0.97, 0.99, 0.62)
const ARROW_COL := Color(0.96, 0.95, 0.90, 0.50)
const POND := Color("8ac6da")
const POND_RIM := Color("d1e1c4")
const WALLS := Color("f5f3ec")
const ROOFS := [
	Color("c27a61"), # muted terracotta
	Color("748292"), # slate blue-grey
	Color("a6886d"), # warm timber
	Color("c7ad87"), # sandstone
	Color("7f9784"), # muted sage
]
const INK := Color("2b2f38")
const HOUSE_SCALE := 1.04
const SHOP_SCALE := 1.06
const OFFICE_SCALE := 1.08
const LOT_SCALE := 0.94

var _trees: Array = [] # {pos, r, shade}
var _ponds: Array = [] # {pos, r, angle}
var _plazas: Array = [] # {pos, r}
var _patches: Array = [] # {pos, r}
var _road_anim: Dictionary = {} # road_index -> progress 0..1
var _ground_road_mesh: ArrayMesh = null
var _bridge_road_mesh: ArrayMesh = null
var _patch_mesh: ArrayMesh = null
var _scenery_mesh: ArrayMesh = null
var _building_mesh: ArrayMesh = null
var _road_cache_key := ""
var _road_cache_hash: int = 0
var _road_hash_valid: bool = false
var _building_cache_hash: int = 0
var _building_hash_valid: bool = false
var _road_checked_frame: int = -1
var _tmp_quad := PackedVector2Array()
var road_rebuild_count: int = 0
var building_rebuild_count: int = 0
var scenery_rebuild_count: int = 0
var last_road_rebuild_ms: float = 0.0


func _init() -> void:
	_tmp_quad.resize(4)


func populate_scenery(world, seed_val: int = 1) -> void:
	_trees.clear()
	_ponds.clear()
	_plazas.clear()
	_patches.clear()
	_ground_road_mesh = null
	_bridge_road_mesh = null
	_patch_mesh = null
	_scenery_mesh = null
	_building_mesh = null
	_road_cache_key = ""
	_road_cache_hash = 0
	_road_hash_valid = false
	_building_cache_hash = 0
	_building_hash_valid = false
	_road_checked_frame = -1
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val * 31337 + 17
	var bounds := _world_bounds(world).grow(55.0)
	for i in 16:
		_patches.append({
			"pos": Vector2(rng.randf_range(bounds.position.x, bounds.end.x), rng.randf_range(bounds.position.y, bounds.end.y)),
			"r": rng.randf_range(11.0, 24.0),
		})
	# Curated park features inside split medians & divided boulevard islands
	for pf in world.park_features:
		var ip: Vector2 = pf.pos
		var idir: Vector2 = pf.get("dir", Vector2(0.0, 1.0))
		if idir.length_squared() < 0.0001:
			idir = Vector2(0.0, 1.0)
		else:
			idir = idir.normalized()
		var irgt: Vector2 = Geo.right_of(idir)
		var rx: float = float(pf.get("rx", 2.8))
		var ry: float = float(pf.get("ry", 4.2))
		var style: String = str(pf.get("style", "pond"))
		var r_fit: float = maxf(1.4, minf(rx, ry) * 0.72)
		match style:
			"grove":
				_trees.append({"pos": ip, "r": clampf(r_fit * 0.62, 1.1, 1.75), "shade": 0.35})
				_trees.append({"pos": ip + idir * maxf(1.6, ry * 0.68), "r": clampf(r_fit * 0.46, 0.95, 1.38), "shade": 0.65})
				_trees.append({"pos": ip - idir * maxf(1.6, ry * 0.68), "r": clampf(r_fit * 0.44, 0.92, 1.32), "shade": 0.20})
				if rx >= 2.9:
					_trees.append({"pos": ip + irgt * (rx * 0.36) + idir * 0.4, "r": 0.92, "shade": 0.52})
					_trees.append({"pos": ip - irgt * (rx * 0.36) - idir * 0.4, "r": 0.90, "shade": 0.42})
			"plaza":
				_plazas.append({"pos": ip, "r": clampf(r_fit * 0.90, 1.8, 3.2)})
				_ponds.append({"pos": ip, "r": clampf(r_fit * 0.42, 0.85, 1.5), "angle": 0.0})
				_trees.append({"pos": ip + idir * maxf(2.1, ry * 0.82), "r": 1.0, "shade": 0.32})
				_trees.append({"pos": ip - idir * maxf(2.1, ry * 0.82), "r": 1.0, "shade": 0.58})
			_: # "pond"
				_ponds.append({"pos": ip, "r": clampf(r_fit * 0.82, 1.5, 2.8), "angle": 0.4})
				_trees.append({"pos": ip - idir * maxf(2.2, ry * 0.82), "r": 1.05, "shade": 0.25})
				_trees.append({"pos": ip + idir * maxf(2.2, ry * 0.82), "r": 1.0, "shade": 0.58})

	for i in 3:
		for attempt in 20:
			var p := Vector2(rng.randf_range(bounds.position.x + 8, bounds.end.x - 8), rng.randf_range(bounds.position.y + 8, bounds.end.y - 8))
			var r := rng.randf_range(5.2, 8.8)
			if _scenery_clear(world, p, r + 4.8):
				_ponds.append({"pos": p, "r": r, "angle": rng.randf() * TAU})
				break
	for i in 95:
		var p := Vector2(rng.randf_range(bounds.position.x, bounds.end.x), rng.randf_range(bounds.position.y, bounds.end.y))
		var r := rng.randf_range(1.25, 2.25)
		if _scenery_clear(world, p, r + 3.6):
			_trees.append({"pos": p, "r": r, "shade": rng.randf()})


func _prune_list(arr: Array, world, extra_pad: float) -> void:
	var i: int = arr.size() - 1
	while i >= 0:
		var item: Dictionary = arr[i]
		if not _scenery_clear(world, item.pos, float(item.r) + extra_pad):
			var last: int = arr.size() - 1
			if i != last:
				arr[i] = arr[last]
			arr.pop_back()
		i -= 1


func prune_scenery(world) -> void:
	_prune_list(_trees, world, 2.8)
	_prune_list(_ponds, world, 3.0)
	_prune_list(_plazas, world, 2.4)
	_scenery_mesh = null
	_building_mesh = null
	_building_hash_valid = false
	_road_checked_frame = -1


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
		if Geometry.house_center(h, world.tuning).distance_to(p) < 3.8 + pad:
			return false
	for pd in _ponds:
		if pd.pos.distance_to(p) < pd.r + pad:
			return false
	return true


func _append_arc_quads(verts: PackedVector2Array, cols: PackedColorArray, c: Vector2, r: float, a0: float, a1: float, segs: int, width: float, col: Color) -> void:
	if segs < 1 or r <= 0.02:
		return
	var prev: Vector2 = c + Vector2.from_angle(a0) * r
	for i in range(1, segs + 1):
		var ang: float = lerpf(a0, a1, float(i) / float(segs))
		var cur: Vector2 = c + Vector2.from_angle(ang) * r
		_append_line_quad(verts, cols, prev, cur, width, col)
		prev = cur


func _append_rect_xform(verts: PackedVector2Array, cols: PackedColorArray, x: float, y: float, w: float, h: float, origin: Vector2, ax: Vector2, ay: Vector2, col: Color) -> void:
	var x1: float = x + w
	var y1: float = y + h
	var a: Vector2 = origin + ax * x + ay * y
	var b: Vector2 = origin + ax * x1 + ay * y
	var c: Vector2 = origin + ax * x1 + ay * y1
	var d: Vector2 = origin + ax * x + ay * y1
	_append_tri(verts, cols, a, b, c, col)
	_append_tri(verts, cols, a, c, d, col)


func _rebuild_scenery_meshes() -> void:
	scenery_rebuild_count += 1
	var pv := PackedVector2Array()
	var pc := PackedColorArray()
	for pa in _patches:
		_append_disc(pv, pc, pa.pos, float(pa.r), 20, Color.WHITE)
	var pmesh := ArrayMesh.new()
	if pv.size() >= 3:
		var parr := []
		parr.resize(Mesh.ARRAY_MAX)
		parr[Mesh.ARRAY_VERTEX] = pv
		parr[Mesh.ARRAY_COLOR] = pc
		pmesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, parr)
	_patch_mesh = pmesh

	var sv := PackedVector2Array()
	var sc := PackedColorArray()
	for pl in _plazas:
		var pr: float = float(pl.r)
		_append_disc(sv, sc, (pl.pos as Vector2) + Vector2(0.18, 0.26), pr + 0.24, 24, Color(0.12, 0.14, 0.12, 0.10))
		_append_disc(sv, sc, pl.pos, pr, 24, Color("ece6d9"))
		_append_arc_quads(sv, sc, pl.pos, pr - 0.28, 0.0, TAU, 24, 0.18, Color("dad2c2"))
	for pd in _ponds:
		var dr: float = float(pd.r)
		var pp: Vector2 = pd.pos
		_append_disc(sv, sc, pp, dr + 0.65, 24, POND_RIM)
		_append_disc(sv, sc, pp, dr, 24, POND)
		_append_arc_quads(sv, sc, pp + Vector2(-dr * 0.2, -dr * 0.2), dr * 0.55, 0.25, 1.45, 16, 0.25, Color(1, 1, 1, 0.30))
	var smesh := ArrayMesh.new()
	if sv.size() >= 3:
		var sarr := []
		sarr.resize(Mesh.ARRAY_MAX)
		sarr[Mesh.ARRAY_VERTEX] = sv
		sarr[Mesh.ARRAY_COLOR] = sc
		smesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sarr)
	_scenery_mesh = smesh


func draw_ground(ci: CanvasItem, screen_rect: Rect2, world, offset: Vector2, ppu: float, wave: int) -> void:
	var warmth: float = clampf((wave - 1) * 0.05, 0.0, 0.25)
	var bg: Color = GRASS.lerp(Color("ece4c4"), warmth)
	var patch_col: Color = GRASS_PATCH.lerp(Color("e3dab6"), warmth)
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	ci.draw_rect(screen_rect, bg)
	ci.draw_set_transform(offset, 0.0, Vector2(ppu, ppu))
	if _patch_mesh == null or _scenery_mesh == null:
		_rebuild_scenery_meshes()
	if _patch_mesh != null:
		ci.draw_mesh(_patch_mesh, null, Transform2D.IDENTITY, patch_col)
	if _scenery_mesh != null:
		ci.draw_mesh(_scenery_mesh, null)


static func _mix_hash(h: int, v: int) -> int:
	return (h * 1099511628211) ^ (v + 0x9e3779b9)


func _road_hash(world) -> int:
	var h: int = 1469598103934665603
	h = _mix_hash(h, world.roads.size())
	h = _mix_hash(h, world.intersections.size())
	h = _mix_hash(h, world.lanes.size())
	h = _mix_hash(h, int(round(float(world.tuning.box_size) * 100.0)))
	for r in world.roads:
		var r_spd: int = 0
		for l in r.get("lanes", [r.lane_ab]):
			if l != null and l.speed_mult > 1.0:
				r_spd = 1
				break
		var ba_closed: int = 1 if (r.lane_ba != null and r.lane_ba.one_way_closed) else 0
		var flags: int = (1 if r.b != null else 0) | (r_spd << 1) | (ba_closed << 2) | ((1 if bool(r.get("one_way", false)) else 0) << 3) | (r.get("splits", []).size() << 4)
		h = _mix_hash(h, flags)
	for l in world.lanes:
		h = _mix_hash(h, (l.bridge_spans.size() << 1) | (1 if l.speed_mult > 1.0 else 0))
	for n in world.intersections:
		h = _mix_hash(h, (n.arms.size() << 3) | ((1 if n.historic else 0) << 2) | (int(n.control) & 3))
	return h


func _building_hash(world) -> int:
	var h: int = 1469598103934665603
	h = _mix_hash(h, world.houses.size())
	h = _mix_hash(h, int(round(float(world.tuning.box_size) * 100.0)))
	for hh in world.houses:
		var c: Vector2 = Geometry.house_center(hh, world.tuning)
		h = _mix_hash(h, hh.id)
		h = _mix_hash(h, int(hh.level) | ((1 if hh.is_hub else 0) << 4) | ((1 if hh.is_island else 0) << 5) | (int(hh.capacity) << 6) | (hh.kind.hash() << 10))
		h = _mix_hash(h, int(round(c.x * 10.0)) * 65537 + int(round(c.y * 10.0)))
	return h


func _append_tri(verts: PackedVector2Array, cols: PackedColorArray, a: Vector2, b: Vector2, c: Vector2, col: Color) -> void:
	if not is_finite(a.x) or not is_finite(a.y) or not is_finite(b.x) or not is_finite(b.y) or not is_finite(c.x) or not is_finite(c.y):
		return
	if absf((b - a).cross(c - a)) <= 0.0002:
		return
	verts.append(a)
	verts.append(b)
	verts.append(c)
	cols.append(col)
	cols.append(col)
	cols.append(col)


func _append_disc(verts: PackedVector2Array, cols: PackedColorArray, c: Vector2, r: float, segs: int, col: Color) -> void:
	if r <= 0.02:
		return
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
		_append_tri(verts, cols, a, b, c, col)
		_append_tri(verts, cols, a, c, d, col)
	if cap_start:
		_append_disc(verts, cols, pts[0] + shift, hw, 12, col)
	if cap_end:
		_append_disc(verts, cols, pts[n - 1] + shift, hw, 12, col)


## Exact tangent circular-arc corner & 45-degree gore fillet junction silhouette.
## Generates one clean closed fan polygon per intersection covering ALL adjacent
## arm pairs so curbs/edges wrap smoothly with zero V-notches or protruding discs.
func _append_junction_silhouette(verts: PackedVector2Array, cols: PackedColorArray, n, lw: float, w_asphalt: float, border_extra: float, col: Color, shift: Vector2 = Vector2.ZERO) -> void:
	var arm_count: int = n.arms.size()
	if arm_count < 2:
		return
	var w_pass: float = w_asphalt + border_extra * 2.0
	var hw_two: float = lw * 0.5 + w_pass * 0.5
	var hw_one: float = w_pass * 0.5
	var hw_two_asp: float = lw * 0.5 + w_asphalt * 0.5
	var hw_one_asp: float = w_asphalt * 0.5

	var perim := PackedVector2Array()
	for i in arm_count:
		var arm_a = n.arms[i]
		var arm_b = n.arms[(i + 1) % arm_count]
		var da: Vector2 = arm_a.dir
		var db: Vector2 = arm_b.dir
		var ra: Vector2 = Geo.right_of(da)
		var rb: Vector2 = Geo.right_of(db)
		var hwa: float = hw_two if arm_a.one_way == 0 else hw_one
		var hwb: float = hw_two if arm_b.one_way == 0 else hw_one
		var hwa_asp: float = hw_two_asp if arm_a.one_way == 0 else hw_one_asp
		var hwb_asp: float = hw_two_asp if arm_b.one_way == 0 else hw_one_asp
		var pa: Vector2 = n.pos + ra * hwa
		var pb: Vector2 = n.pos - rb * hwb
		var reach_a: float = float(n.half) + 0.35
		var reach_b: float = float(n.half) + 0.35
		var lane_a = arm_a.out_lane if arm_a.out_lane != null else arm_a.in_lane
		var lane_b = arm_b.out_lane if arm_b.out_lane != null else arm_b.in_lane
		if lane_a != null and lane_a.length > 0.0:
			reach_a = minf(reach_a + 3.0, float(n.half) + lane_a.length * 0.45)
		if lane_b != null and lane_b.length > 0.0:
			reach_b = minf(reach_b + 3.0, float(n.half) + lane_b.length * 0.45)

		var phi: float = fposmod(Geo.arm_angle(db) - Geo.arm_angle(da), TAU)
		if phi > 0.25 and phi < PI - 0.10:
			var det: float = da.cross(db)
			if absf(det) > 0.05:
				# Compute asphalt fillet center once so shadow/edge/asphalt arcs are strictly concentric!
				var pa_asp: Vector2 = n.pos + ra * hwa_asp
				var pb_asp: Vector2 = n.pos - rb * hwb_asp
				var t_asp: float = (pb_asp - pa_asp).cross(db) / det
				var u_asp: float = (pb_asp - pa_asp).cross(da) / det
				var v_asp: Vector2 = pa_asp + da * t_asp
				var r_base: float = 2.05 if phi >= 1.35 else (1.55 if phi >= 0.95 else 0.95)
				var tan_half: float = maxf(tan(phi * 0.5), 0.05)
				var d_tan: float = r_base / tan_half
				var max_dtan_a: float = maxf(0.15, (float(n.half) + (lane_a.length * 0.42 if lane_a != null else 3.0)) - t_asp)
				var max_dtan_b: float = maxf(0.15, (float(n.half) + (lane_b.length * 0.42 if lane_b != null else 3.0)) - u_asp)
				d_tan = clampf(d_tan, 0.15, minf(max_dtan_a, max_dtan_b))
				var r_asp: float = maxf(0.28, d_tan * tan_half)
				var ta_asp: Vector2 = v_asp + da * d_tan
				var center: Vector2 = ta_asp + ra * r_asp
				var r_pass: float = maxf(0.16, r_asp - border_extra)
				var ta_pass: Vector2 = center - ra * r_pass
				var tb_pass: Vector2 = center + rb * r_pass
				var ang0: float = (ta_pass - center).angle()
				var ang1: float = (tb_pass - center).angle()
				var sweep: float = fposmod(ang0 - ang1, TAU)
				var steps: int = 10
				# Arm A base point inside box, fillet arc A -> B, Arm B base point
				perim.append(pa + da * maxf(0.0, t_asp - 0.1))
				for s_i in steps + 1:
					var frac: float = float(s_i) / float(steps)
					var ang: float = ang0 - sweep * frac
					perim.append(center + Vector2.from_angle(ang) * r_pass)
				perim.append(pb + db * maxf(0.0, u_asp - 0.1))
				continue
		# Flat or reflex side (e.g. back of a T-junction or wide bend)
		var base_ra: float = float(n.half) + 0.18
		var base_rb: float = float(n.half) + 0.18
		perim.append(pa + da * base_ra)
		if phi > PI + 0.15:
			# Subtle smooth convex arc around outer bend back
			var a_mid0: float = (pa - n.pos).angle()
			var a_mid1: float = (pb - n.pos).angle()
			var sw: float = fposmod(a_mid1 - a_mid0, TAU)
			var r_out: float = maxf(hwa, hwb)
			for s_i in range(1, 6):
				var ang: float = a_mid0 + sw * (float(s_i) / 6.0)
				perim.append(n.pos + Vector2.from_angle(ang) * r_out)
		perim.append(pb + db * base_rb)

	var c: Vector2 = n.pos + shift
	var pc: int = perim.size()
	if pc < 3:
		return
	for k in pc:
		_append_tri(verts, cols, c, perim[k] + shift, perim[(k + 1) % pc] + shift, col)


## Fill the narrow acute wedge between opposing split lanes up to a smooth
## concave U-shaped grass cove (zero outward pill bump into the park island!).
func _append_split_gore_fillets(verts: PackedVector2Array, cols: PackedColorArray, r: Dictionary, lw: float, w_asphalt: float, border_extra: float, col: Color, shift: Vector2 = Vector2.ZERO) -> void:
	var splits: Array = r.get("splits", [])
	var cp = r.get("center_path", null)
	if splits.is_empty() or cp == null:
		return
	var w_pass: float = w_asphalt + border_extra * 2.0
	var hw_pass: float = w_pass * 0.5
	var r_cove_asp: float = 0.85
	# Inner edge separation gap = (lw + sep.x + sep.y) - w_asphalt
	var target_c2c: float = w_asphalt + r_cove_asp * 2.0
	for sp in splits:
		var s0: float = float(sp.get("s0", 0.0))
		var s1: float = float(sp.get("s1", 0.0))
		var ramp: float = float(sp.get("ramp", 8.8))
		var span: float = s1 - s0
		if span < 6.0:
			continue
		var eff_ramp: float = minf(ramp, span * 0.48)
		for is_start in [true, false]:
			var s_anchor: float = s0 if is_start else s1
			var s_nose: float = s_anchor
			var step_dir: float = 0.2 if is_start else -0.2
			var found := false
			for k in int(ceil(eff_ramp / 0.2)):
				var probe_s: float = s_anchor + step_dir * float(k)
				var sep: Vector2 = RoadGeometry.split_offsets_at(splits, probe_s)
				if lw + sep.x + sep.y >= target_c2c:
					s_nose = probe_s
					found = true
					break
			if not found:
				continue
			# Fill the solid wedge from s_anchor to s_nose between the two lane centerlines
			# (outer edges are already drawn by lane ribbons; inner wedge becomes seamless asphalt/edge/shadow)
			var wedge_steps: int = 8
			for i in wedge_steps:
				var sa: float = lerpf(s_anchor, s_nose, float(i) / float(wedge_steps))
				var sb: float = lerpf(s_anchor, s_nose, float(i + 1) / float(wedge_steps))
				var pa: Dictionary = cp.pose(sa)
				var pb: Dictionary = cp.pose(sb)
				var ra: Vector2 = Geo.right_of(pa.heading)
				var rb: Vector2 = Geo.right_of(pb.heading)
				var seqa: Vector2 = RoadGeometry.split_offsets_at(splits, sa)
				var seqb: Vector2 = RoadGeometry.split_offsets_at(splits, sb)
				var a_l: Vector2 = pa.pos - ra * (lw * 0.5 + seqa.x) + shift
				var a_r: Vector2 = pa.pos + ra * (lw * 0.5 + seqa.y) + shift
				var b_l: Vector2 = pb.pos - rb * (lw * 0.5 + seqb.x) + shift
				var b_r: Vector2 = pb.pos + rb * (lw * 0.5 + seqb.y) + shift
				_append_tri(verts, cols, a_l, a_r, b_r, col)
				_append_tri(verts, cols, a_l, b_r, b_l, col)
			# Smooth concave U-cove spandrels curving gently into both inner lane edges
			var pn: Dictionary = cp.pose(s_nose)
			var fwd: Vector2 = pn.heading * (1.0 if is_start else -1.0)
			var rn: Vector2 = Geo.right_of(pn.heading)
			var sep_n: Vector2 = RoadGeometry.split_offsets_at(splits, s_nose)
			var c_l: Vector2 = pn.pos - rn * (lw * 0.5 + sep_n.x)
			var c_r: Vector2 = pn.pos + rn * (lw * 0.5 + sep_n.y)
			var m_n: Vector2 = (c_l + c_r) * 0.5
			var half_inner: float = maxf(0.18, r_cove_asp - border_extra)
			var c_cut: Vector2 = m_n + fwd * half_inner
			var p_l_in: Vector2 = c_l + rn * hw_pass
			var p_r_in: Vector2 = c_r - rn * hw_pass
			# Anchor line slightly back toward s_anchor so zero hairline seam appears
			var back_mid: Vector2 = m_n - fwd * 0.45 + shift
			var arc_steps: int = 8
			for s_i in arc_steps:
				var t0: float = float(s_i) / float(arc_steps)
				var t1: float = float(s_i + 1) / float(arc_steps)
				# Semicircle bowing TOWARD back_mid (away from the grass island)
				var q0: Vector2 = m_n + (p_l_in - m_n) * cos(PI * t0) - fwd * (half_inner * sin(PI * t0)) + shift
				var q1: Vector2 = m_n + (p_l_in - m_n) * cos(PI * t1) - fwd * (half_inner * sin(PI * t1)) + shift
				_append_tri(verts, cols, back_mid, q0, q1, col)
			# Connect cove flanks smoothly to lane centers (eliminates thin side gaps)
			var q_left: Vector2 = p_l_in + shift
			var q_right: Vector2 = p_r_in + shift
			_append_tri(verts, cols, c_l + shift, q_left, back_mid, col)
			_append_tri(verts, cols, c_r + shift, back_mid, q_right, col)
			_append_tri(verts, cols, m_n - fwd * 0.45 + shift, c_cut + shift - fwd * (half_inner * 2.0), q_left, col)
			_append_tri(verts, cols, m_n - fwd * 0.45 + shift, q_right, c_cut + shift - fwd * (half_inner * 2.0), col)


## Sample a lane sub-range [s0, s1] densely enough for silky circular-arc curves.
func _sample_lane_range(lane, s0: float, s1: float, bleed_start: bool = false, bleed_end: bool = false, tuck_start: bool = false, tuck_end: bool = false) -> PackedVector2Array:
	var a: float = clampf(s0, 0.0, lane.length)
	var b: float = clampf(s1, 0.0, lane.length)
	if b <= a + 0.05:
		return PackedVector2Array()
	var is_curved_lane: bool = (lane.path != null and lane.path.points.size() > 2)
	var steps: int = maxi(8, int(ceil((b - a) / 0.72))) if is_curved_lane else maxi(2, int(ceil((b - a) / 4.0)))
	var pts := PackedVector2Array()
	if tuck_start and lane.from_node != null:
		var h0: Vector2 = lane.heading_at(0.0)
		pts.append(lane.point_at(0.0) - h0 * 1.15)
	if bleed_start:
		var h_s: Vector2 = lane.heading_at(0.0)
		pts.append(lane.point_at(0.0) - h_s * 110.0)
	for i in steps + 1:
		var s: float = lerpf(a, b, float(i) / float(steps))
		pts.append(lane.point_at(s))
	if tuck_end and lane.to_node != null:
		var h1: Vector2 = lane.heading_at(lane.length)
		pts.append(lane.point_at(lane.length) + h1 * 1.15)
	if bleed_end:
		var h_e: Vector2 = lane.heading_at(lane.length)
		pts.append(lane.point_at(lane.length) + h_e * 110.0)
	return pts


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
		var ts: bool = lane.from_node != null
		var te: bool = prog >= 0.99 and lane.to_node != null
		var pts := _sample_lane_range(lane, 0.0, max_s, bleed_s, bleed_e, ts, te)
		if pts.size() < 2:
			return []
		return [{"pts": pts, "s0": 0.0, "s1": max_s, "cap_s": ts, "cap_e": te}]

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
			var seg_end: float = minf(max_s, bs0 + 0.5)
			if seg_end > cursor + 0.2:
				var gpts := _sample_lane_range(lane, cursor, seg_end, bleed_s and cursor <= 0.01, false, cursor <= 0.01, false)
				if gpts.size() >= 2:
					out.append({"pts": gpts, "s0": cursor, "s1": seg_end, "cap_s": cursor <= 0.01 and lane.from_node != null, "cap_e": false})
			cursor = maxf(cursor, bs1 - 0.5)
			if cursor >= max_s:
				break
		if max_s > cursor + 0.2:
			var te_b: bool = prog >= 0.99 and lane.to_node != null
			var tail_pts := _sample_lane_range(lane, cursor, max_s, false, bleed_e, false, te_b)
			if tail_pts.size() >= 2:
				out.append({"pts": tail_pts, "s0": cursor, "s1": max_s, "cap_s": false, "cap_e": te_b})
	return out


func _rebuild_road_meshes(world) -> void:
	var box: float = world.tuning.box_size
	var half: float = box * 0.5
	var lw: float = box * 0.5
	var w_asphalt: float = lw + 0.18 # slight overlap erases interior seam when 2-way lanes touch
	var edge_extra: float = 0.16 # ultra-slim hairline shoulder per side
	var sh_extra: float = 0.28 # soft shadow fringe
	var w_edge: float = w_asphalt + edge_extra * 2.0
	var w_shadow: float = w_asphalt + sh_extra * 2.0
	var sh := Vector2(0.28, 0.42)

	var gv := PackedVector2Array()
	var gc := PackedColorArray()
	var bv := PackedVector2Array()
	var bc := PackedColorArray()

	var ground_segs: Array = []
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

	# Pre-collect swept cubic movement ribbons for pure 1-way forks/merges
	var fork_ribbons: Array = []
	for n in world.intersections:
		if not n.is_free_fork():
			continue
		for fa in n.arms:
			if fa.one_way == 1 or fa.is_median:
				continue
			for ta in n.arms:
				if ta == fa or ta.one_way == -1:
					continue
				var mov = n.movement(fa.index, ta.index)
				if mov != null and mov.points.size() >= 2:
					fork_ribbons.append(mov.points)

	# === GROUND MESH ===
	# G1. Soft drop shadows
	for item in ground_segs:
		var s: Dictionary = item.seg
		_append_ribbon_tris(gv, gc, s.pts, w_shadow, ROAD_SHADOW, bool(s.cap_s), bool(s.cap_e), sh)
	for fpts in fork_ribbons:
		_append_ribbon_tris(gv, gc, fpts, w_shadow, ROAD_SHADOW, true, true, sh)
	for r in world.roads:
		if not r.get("splits", []).is_empty():
			_append_split_gore_fillets(gv, gc, r, lw, w_asphalt, sh_extra, ROAD_SHADOW, sh)
	for n in world.intersections:
		_append_junction_silhouette(gv, gc, n, lw, w_asphalt, sh_extra, ROAD_SHADOW, sh)

	# G2. Subtle slim shoulder hairline
	for item in ground_segs:
		var s: Dictionary = item.seg
		_append_ribbon_tris(gv, gc, s.pts, w_edge, ROAD_EDGE, bool(s.cap_s), bool(s.cap_e))
	for fpts in fork_ribbons:
		_append_ribbon_tris(gv, gc, fpts, w_edge, ROAD_EDGE, true, true)
	for r in world.roads:
		if not r.get("splits", []).is_empty():
			_append_split_gore_fillets(gv, gc, r, lw, w_asphalt, edge_extra, ROAD_EDGE)
	for n in world.intersections:
		var edge_col: Color = Color("e0c2a2") if n.historic else ROAD_EDGE
		_append_junction_silhouette(gv, gc, n, lw, w_asphalt, edge_extra, edge_col)

	# G3. Flat slate asphalt surface
	for item in ground_segs:
		var l = item.lane
		var s: Dictionary = item.seg
		var acol: Color = ASPHALT_EXPRESS if l.speed_mult > 1.0 else ASPHALT
		_append_ribbon_tris(gv, gc, s.pts, w_asphalt, acol, bool(s.cap_s), bool(s.cap_e))
	for fpts in fork_ribbons:
		_append_ribbon_tris(gv, gc, fpts, w_asphalt, ASPHALT, true, true)
	for r in world.roads:
		if not r.get("splits", []).is_empty():
			_append_split_gore_fillets(gv, gc, r, lw, w_asphalt, 0.0, ASPHALT)
	for n in world.intersections:
		var ncol: Color = Color("6e5d52") if n.historic else ASPHALT
		_append_junction_silhouette(gv, gc, n, lw, w_asphalt, 0.0, ncol)
		if n.historic:
			var hr: float = half * 1.08
			for i in 24:
				var a0 := TAU * float(i) / 24.0
				var a1 := TAU * float(i + 1) / 24.0
				_append_line_quad(gv, gc, n.pos + Vector2.from_angle(a0) * hr, n.pos + Vector2.from_angle(a1) * hr, 0.34, Color("d49b6a"))

	# G4. Subtle flat vector lane markings
	for r in world.roads:
		var prog := float(_road_anim.get(r.index, 1.0))
		var ab = r.lane_ab
		var ba = r.lane_ba
		var splits: Array = r.get("splits", [])
		var is_express: bool = (ab != null and ab.speed_mult > 1.0)
		var dash_col: Color = LANE_LINE_EXPRESS if is_express else LANE_LINE
		var is_solo: bool = (ba == null or ba.one_way_closed)
		var pad_a: float = (half + 3.2) if (r.a != null and r.a.is_tappable()) else ((half + 1.4) if r.a != null else 0.0)
		var pad_b: float = (half + 3.2) if (r.b != null and r.b.is_tappable()) else ((half + 1.4) if r.b != null else 0.0)

		if is_solo:
			if ab != null:
				var ch_start: float = 4.0 if (ab.from_node != null and ab.from_node.is_tappable()) else 2.2
				var ch_end_pad: float = 4.6 if (ab.to_node != null and ab.to_node.is_tappable()) else (3.4 if (ab.to_node != null and ab.to_node.control == Ctl.MERGE) else 2.0)
				_append_lane_chevrons_ground(gv, gc, ab, ch_start, ab.length * prog - ch_end_pad, ARROW_COL)
				if is_express:
					_append_lane_shoulders(gv, gc, ab, w_asphalt * 0.42, true, true, 1.0, ab.length * prog - 1.0, r.b == null and prog >= 0.999 and float(r.get("offscreen_tail", 0.0)) > 0.0, ab.is_entry(), ab.is_exit())
		elif r.has("center_path") and not bool(r.get("median_bridge", false)):
			var cp = r.center_path
			var s_from: float = pad_a
			var s_to: float = float(cp.length) * prog - (pad_b if (r.b != null and prog >= 0.99) else 0.0)
			if s_to > s_from + 0.5:
				var dist: float = s_from
				while dist < s_to:
					var sep: Vector2 = RoadGeometry.split_offsets_at(splits, dist) if not splits.is_empty() else Vector2.ZERO
					if sep.x + sep.y <= 0.12:
						var p0: Vector2 = cp.pose(dist).pos
						var p1: Vector2 = cp.pose(minf(dist + 1.45, s_to)).pos
						_append_line_quad(gv, gc, p0, p1, 0.18, dash_col)
					dist += 3.2
				if r.b == null and prog >= 0.999 and float(r.get("offscreen_tail", 0.0)) > 0.0 and cp.points.size() >= 2:
					var lp: Vector2 = cp.points[cp.points.size() - 1]
					var pp: Vector2 = cp.points[cp.points.size() - 2]
					var td := (lp - pp).normalized()
					var ext := maxf(0.0, dist - s_to)
					while ext < 108.0:
						_append_line_quad(gv, gc, lp + td * ext, lp + td * minf(ext + 1.45, 108.0), 0.18, dash_col)
						ext += 3.2
			if not splits.is_empty():
				_append_split_chevrons(gv, gc, ab, cp, splits, ARROW_COL, true)
				_append_split_chevrons(gv, gc, ba, cp, splits, ARROW_COL, false)
			if is_express:
				var has_tail: bool = (r.b == null and prog >= 0.999 and float(r.get("offscreen_tail", 0.0)) > 0.0)
				_append_lane_shoulders(gv, gc, ab, w_asphalt * 0.42, not splits.is_empty(), true, 1.2, ab.length * prog - 1.2, has_tail, false, ab.is_exit())
				_append_lane_shoulders(gv, gc, ba, w_asphalt * 0.42, not splits.is_empty(), true, 1.2, ba.length * prog - 1.2, has_tail, ba.is_entry(), false)

	# Static painted yield triangles on secondary ramp arm of Ctl.MERGE zipper merges
	for n in world.intersections:
		if n.control == Ctl.MERGE and n.yield_arm >= 0 and n.yield_arm < n.arms.size():
			var yarm = n.arms[n.yield_arm]
			var in_dir: Vector2 = -yarm.dir
			var side: Vector2 = Geo.right_of(in_dir)
			var base: Vector2 = yarm.in_point - in_dir * 0.72
			for k in [-1, 0, 1]:
				var tc: Vector2 = base + side * (float(k) * 0.72)
				var tip: Vector2 = tc + in_dir * 0.46
				var bl: Vector2 = tc - in_dir * 0.26 - side * 0.26
				var br: Vector2 = tc - in_dir * 0.26 + side * 0.26
				_append_tri(gv, gc, tip, bl, br, Color(1.0, 1.0, 1.0, 0.72))

	# G5. Compact clean crosswalks on outer tappable light arms only
	for n in world.intersections:
		if not n.is_tappable() or n.arms.size() < 3:
			continue
		for arm in n.arms:
			if arm.one_way == 1 or arm.is_median:
				continue
			var along: Vector2 = arm.dir
			var across: Vector2 = Geo.right_of(along)
			var base: Vector2 = n.pos + along * (n.half + 1.48)
			var lo := -1 if arm.one_way != 0 else -2
			var hi := 2 if arm.one_way != 0 else 3
			for k in range(lo, hi):
				var p: Vector2 = base + across * (float(k) * 0.88)
				_append_line_quad(gv, gc, p - along * 0.36, p + along * 0.36, 0.30, Color(1, 1, 1, 0.46))

	# === BRIDGE MESH ===
	var b_sh := Vector2(1.05, 1.55)
	for item in bridge_segs:
		var s: Dictionary = item.seg
		_append_ribbon_tris(bv, bc, s.pts, w_asphalt + 1.25, BRIDGE_SHADOW, false, false, b_sh)
	for item in bridge_segs:
		var s: Dictionary = item.seg
		_append_ribbon_tris(bv, bc, s.pts, w_asphalt + 1.15, BRIDGE_RAIL, false, false)
		_append_ribbon_tris(bv, bc, s.pts, w_asphalt + 0.76, BRIDGE_DECK_RIM, false, false)
		var pts: PackedVector2Array = s.pts
		if pts.size() >= 2:
			var d0 := (pts[1] - pts[0]).normalized()
			var r0 := Geo.right_of(d0) * (w_asphalt * 0.5 + 0.48)
			_append_line_quad(bv, bc, pts[0] - r0, pts[0] + r0, 0.52, Color("b8bec8"))
			var npts := pts.size()
			var d1 := (pts[npts - 1] - pts[npts - 2]).normalized()
			var r1 := Geo.right_of(d1) * (w_asphalt * 0.5 + 0.48)
			_append_line_quad(bv, bc, pts[npts - 1] - r1, pts[npts - 1] + r1, 0.52, Color("b8bec8"))
	for item in bridge_segs:
		var l = item.lane
		var s: Dictionary = item.seg
		var bcol: Color = ASPHALT_EXPRESS if l.speed_mult > 1.0 else ASPHALT_BRIDGE
		_append_ribbon_tris(bv, bc, s.pts, w_asphalt, bcol, false, false)
	for item in bridge_segs:
		var l = item.lane
		var s: Dictionary = item.seg
		var s0: float = float(s.s0)
		var s1: float = float(s.s1)
		_append_chevrons_in_range(bv, bc, l, s0 + 1.4, s1 - 1.4, ARROW_COL)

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
	var dist: float = s_from
	while dist < s_to:
		if not lane.is_elevated_at(dist) and not lane.is_elevated_at(dist - 1.8) and not lane.is_elevated_at(dist + 1.8):
			var pose: Dictionary = lane.pose_at(dist)
			var d: Vector2 = pose.heading
			var side: Vector2 = Geo.right_of(d)
			var c: Vector2 = pose.pos
			_append_line_quad(verts, cols, c - d * 0.45 - side * 0.50, c + d * 0.38, 0.20, col)
			_append_line_quad(verts, cols, c - d * 0.45 + side * 0.50, c + d * 0.38, 0.20, col)
		dist += 8.2


func _append_chevrons_in_range(verts: PackedVector2Array, cols: PackedColorArray, lane, s_from: float, s_to: float, col: Color) -> void:
	if s_to <= s_from + 1.0:
		return
	var span: float = s_to - s_from
	var count: int = maxi(1, int(span / 7.2))
	for i in count:
		var dist: float = s_from + span * (float(i) + 0.5) / float(count)
		var pose: Dictionary = lane.pose_at(dist)
		var d: Vector2 = pose.heading
		var side: Vector2 = Geo.right_of(d)
		var c: Vector2 = pose.pos
		_append_line_quad(verts, cols, c - d * 0.45 - side * 0.50, c + d * 0.38, 0.20, col)
		_append_line_quad(verts, cols, c - d * 0.45 + side * 0.50, c + d * 0.38, 0.20, col)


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
		var count: int = maxi(2, int((ls1 - ls0) / 8.0))
		for i in count:
			var s: float = lerpf(ls0, ls1, (float(i) + 0.5) / float(count))
			var cs: float = s if is_ab else (total - s)
			var sep: Vector2 = RoadGeometry.split_offsets_at(splits, cs)
			if sep.x + sep.y < 1.8:
				continue
			var pose: Dictionary = lane.pose_at(clampf(s, 1.5, lane.length - 1.5))
			var d: Vector2 = pose.heading
			var side: Vector2 = Geo.right_of(d)
			var c: Vector2 = pose.pos
			_append_line_quad(verts, cols, c - d * 0.45 - side * 0.50, c + d * 0.38, 0.20, col)
			_append_line_quad(verts, cols, c - d * 0.45 + side * 0.50, c + d * 0.38, 0.20, col)


func _append_lane_shoulders(verts: PackedVector2Array, cols: PackedColorArray, lane, off: float, draw_left: bool, draw_right: bool, s_lo: float, s_hi: float, bleed: bool, bleed_start: bool, bleed_end: bool) -> void:
	if lane == null or s_hi <= s_lo + 0.5:
		return
	var steps: int = 36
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
				_append_line_quad(verts, cols, prev_l, lp, 0.18, LANE_LINE_EXPRESS)
			if draw_right:
				_append_line_quad(verts, cols, prev_r, rp, 0.18, LANE_LINE_EXPRESS)
		prev_l = lp
		prev_r = rp
		has_prev = true
	if bleed and bleed_end:
		var p_end: Vector2 = lane.point_at(lane.length)
		var h_end: Vector2 = lane.heading_at(lane.length)
		var r_end: Vector2 = Geo.right_of(h_end) * off
		if draw_left:
			_append_line_quad(verts, cols, prev_l, p_end + h_end * 108.0 - r_end, 0.18, LANE_LINE_EXPRESS)
		if draw_right:
			_append_line_quad(verts, cols, prev_r, p_end + h_end * 108.0 + r_end, 0.18, LANE_LINE_EXPRESS)
	if bleed and bleed_start:
		var p0: Vector2 = lane.point_at(0.0)
		var h0: Vector2 = lane.heading_at(0.0)
		var r0: Vector2 = Geo.right_of(h0) * off
		var p_far: Vector2 = p0 - h0 * 108.0
		if draw_left:
			_append_line_quad(verts, cols, p_far - r0, p0 - r0, 0.18, LANE_LINE_EXPRESS)
		if draw_right:
			_append_line_quad(verts, cols, p_far + r0, p0 + r0, 0.18, LANE_LINE_EXPRESS)


func ensure_meshes(world) -> void:
	var frame: int = Engine.get_frames_drawn()
	if _ground_road_mesh != null and _bridge_road_mesh != null and _road_checked_frame == frame:
		return
	_road_checked_frame = frame
	var h: int = _road_hash(world)
	if _ground_road_mesh == null or _bridge_road_mesh == null or not _road_hash_valid or h != _road_cache_hash or not _road_anim.is_empty():
		var t0: int = Time.get_ticks_usec()
		_rebuild_road_meshes(world)
		last_road_rebuild_ms = float(Time.get_ticks_usec() - t0) / 1000.0
		road_rebuild_count += 1
		_road_cache_hash = h
		_road_hash_valid = true


func _ensure_meshes(world) -> void:
	ensure_meshes(world)


func draw_roads(ci: CanvasItem, world, clock: float) -> void:
	draw_ground_roads(ci, world, clock)


func draw_ground_roads(ci: CanvasItem, world, clock: float) -> void:
	_ensure_meshes(world)
	if _ground_road_mesh != null:
		ci.draw_mesh(_ground_road_mesh, null)

	var box: float = world.tuning.box_size
	var half: float = box * 0.5
	for r in world.roads:
		var prog := float(_road_anim.get(r.index, 1.0))
		if not bool(r.get("one_way", false)) and r.lane_ab.loading_bay:
			_draw_loading_bays(ci, world, r)
		if r.b == null and prog >= 0.99:
			var is_extended: bool = float(r.get("offscreen_tail", 0.0)) > 0.0
			var is_freight: bool = r.lane_ba != null and r.lane_ba.freight_corridor
			if not is_extended:
				var ed: Vector2 = r.get("end_dir", r.dir)
				var side := Geo.right_of(ed) * (half + 0.32)
				var edge_col := Color("f08a24") if is_freight else Color("d8ddd0")
				ci.draw_line(r.p_b - side, r.p_b + side, edge_col, 0.55)
			elif is_freight and r.has("center_path"):
				var pulse := 0.65 + 0.35 * sin(clock * 5.0)
				var es: float = float(r.get("expand_s", r.center_path.length))
				for frac in [0.68, 0.50]:
					var pose: Dictionary = r.center_path.pose(es * frac)
					var inward: Vector2 = -pose.heading
					var side := Geo.right_of(inward) * (half * 0.52)
					ci.draw_line(pose.pos - inward * 1.0 - side, pose.pos + inward * 0.8, Color("ffaa33", pulse), 0.44)
					ci.draw_line(pose.pos - inward * 1.0 + side, pose.pos + inward * 0.8, Color("ffaa33", pulse), 0.44)

	for gw in world.green_wave_links:
		var a: Vector2 = world.intersections[gw.a].pos
		var b: Vector2 = world.intersections[gw.b].pos
		var col := Color(0.2, 0.9, 0.55, 0.45 + 0.25 * sin(clock * 4.0))
		ci.draw_line(a, b, col, 0.45)
	for cw in world.crossed_wire_links:
		var a: Vector2 = world.intersections[cw.a].pos
		var b: Vector2 = world.intersections[cw.b].pos
		var col := Color(0.95, 0.35, 0.25, 0.5 + 0.3 * sin(clock * 6.0))
		ci.draw_line(a, b, col, 0.5)


func draw_bridge_roads(ci: CanvasItem, world) -> void:
	_ensure_meshes(world)
	if _bridge_road_mesh != null:
		ci.draw_mesh(_bridge_road_mesh, null)


func _draw_loading_bays(ci: CanvasItem, world, r: Dictionary) -> void:
	for h in world.houses:
		if h.lane == r.lane_ab or h.lane == r.lane_ba:
			var bay_p: Vector2 = h.lane.point_at(h.lane_s) + Geo.right_of(h.lane.heading_at(h.lane_s)) * (world.tuning.box_size * 0.48)
			ci.draw_circle(bay_p, 1.9, ASPHALT_DARK)
			ci.draw_arc(bay_p, 1.9, 0.0, TAU, 16, Color("d4a84f"), 0.18)


func draw_trees(ci: CanvasItem, clock: float) -> void:
	for t in _trees:
		var sway := Vector2(sin(clock * 1.4 + t.pos.x * 0.3) * 0.08, 0.0)
		var base := Color("76ac6a").lerp(Color("548f52"), t.shade)
		var top := base.lightened(0.14)
		ci.draw_circle(t.pos + Vector2(0.35, 0.48), t.r * 1.02, Color(0.12, 0.18, 0.12, 0.13))
		ci.draw_circle(t.pos + sway, t.r, base)
		ci.draw_circle(t.pos + sway + Vector2(-t.r * 0.18, -t.r * 0.20), t.r * 0.58, top)


func _ensure_building_mesh(world) -> void:
	var h: int = _building_hash(world)
	if _building_mesh == null or not _building_hash_valid or h != _building_cache_hash:
		_rebuild_building_mesh(world)
		_building_cache_hash = h
		_building_hash_valid = true


func _rebuild_building_mesh(world) -> void:
	building_rebuild_count += 1
	var verts := PackedVector2Array()
	var cols := PackedColorArray()
	for h in world.houses:
		var c: Vector2 = Geometry.house_center(h, world.tuning)
		var heading: Vector2 = h.island_dir if h.is_island else h.lane.heading_at(h.lane_s)
		if h.is_parking_lot():
			_bake_parking_lot(verts, cols, c, heading, h)
		elif h.kind == "shop":
			_bake_shop_building(verts, cols, c, heading)
		elif h.kind == "office":
			_bake_office_building(verts, cols, c, heading)
		elif h.is_hub or h.level >= 3:
			_bake_hub(verts, cols, c, heading)
		elif h.level == 2:
			_bake_shop_lv2(verts, cols, c, heading)
		else:
			_bake_house_at(verts, cols, c, heading, ROOFS[h.id % ROOFS.size()])
	var mesh := ArrayMesh.new()
	if verts.size() >= 3:
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = verts
		arr[Mesh.ARRAY_COLOR] = cols
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	_building_mesh = mesh


func _bake_p_badge(verts: PackedVector2Array, cols: PackedColorArray, origin: Vector2, ax: Vector2, ay: Vector2, sy: float) -> void:
	var center: Vector2 = origin + ay * sy
	_append_disc(verts, cols, center, 0.64 * LOT_SCALE, 14, Color("2e77c9"))
	var p0: Vector2 = origin + ax * -0.20 + ay * (sy + 0.34)
	var p1: Vector2 = origin + ax * -0.20 + ay * (sy - 0.34)
	var p2: Vector2 = origin + ax * 0.02 + ay * (sy - 0.34)
	var p3: Vector2 = origin + ax * 0.02 + ay * (sy + 0.06)
	var p4: Vector2 = origin + ax * -0.20 + ay * (sy + 0.06)
	_append_line_quad(verts, cols, p0, p1, 0.16 * LOT_SCALE, Color.WHITE)
	_append_line_quad(verts, cols, p1, p2, 0.15 * LOT_SCALE, Color.WHITE)
	_append_line_quad(verts, cols, p4, p3, 0.15 * LOT_SCALE, Color.WHITE)
	var arc_c: Vector2 = origin + ax * 0.02 + ay * (sy - 0.14)
	var r_arc: float = 0.20
	var segs: int = 8
	var prev: Vector2 = arc_c + ax * (cos(-PI * 0.5) * r_arc) + ay * (sin(-PI * 0.5) * r_arc)
	for i in range(1, segs + 1):
		var ang: float = lerpf(-PI * 0.5, PI * 0.5, float(i) / float(segs))
		var cur: Vector2 = arc_c + ax * (cos(ang) * r_arc) + ay * (sin(ang) * r_arc)
		_append_line_quad(verts, cols, prev, cur, 0.15 * LOT_SCALE, Color.WHITE)
		prev = cur


func _bake_parking_lot(verts: PackedVector2Array, cols: PackedColorArray, c: Vector2, t: Vector2, h) -> void:
	var cap: int = clampi(int(h.capacity), 3, 5)
	var lot_w: float = 1.65 * float(cap) + 0.9
	var lot_h: float = 4.6
	var ax: Vector2 = t * LOT_SCALE
	var ay: Vector2 = Geo.right_of(t) * LOT_SCALE

	if h.is_island:
		_append_rect_xform(verts, cols, -1.25, -4.15, 2.5, 2.1, c, ax, ay, Color("d5d8ce"))
		_append_rect_xform(verts, cols, -1.25, 2.05, 2.5, 2.1, c, ax, ay, Color("d5d8ce"))
		_bake_p_badge(verts, cols, c, ax, ay, -3.08)
		_bake_p_badge(verts, cols, c, ax, ay, 3.08)
	else:
		_append_rect_xform(verts, cols, -1.25, -3.75, 2.5, 1.75, c, ax, ay, Color("d5d8ce"))
		_bake_p_badge(verts, cols, c, ax, ay, -3.05)

	var hw: float = lot_w * 0.5
	var hh: float = lot_h * 0.5
	_append_rect_xform(verts, cols, -hw + 0.22, -hh + 0.28, lot_w, lot_h, c, ax, ay, Color(0.12, 0.15, 0.14, 0.16))
	_append_rect_xform(verts, cols, -hw - 0.24, -hh - 0.24, lot_w + 0.48, lot_h + 0.48, c, ax, ay, Color("cfd6c4"))
	_append_rect_xform(verts, cols, -hw, -hh, lot_w, lot_h, c, ax, ay, Color("464e5c"))

	var stall_w: float = (lot_w - 0.6) / float(cap)
	var start_x: float = -hw + 0.3
	var stall_y0: float = -hh + 0.85 if h.is_island else -hh + 1.45
	var stall_y1: float = hh - 0.85 if h.is_island else hh - 0.25
	var line_col := Color(1, 1, 1, 0.48)
	for k in cap + 1:
		var sx: float = start_x + float(k) * stall_w
		_append_line_quad(verts, cols, c + ax * sx + ay * stall_y0, c + ax * sx + ay * stall_y1, 0.11 * LOT_SCALE, line_col)
	_append_line_quad(verts, cols, c + ax * start_x + ay * stall_y1, c + ax * (start_x + float(cap) * stall_w) + ay * stall_y1, 0.09 * LOT_SCALE, Color(1, 1, 1, 0.28))


func _bake_shop_building(verts: PackedVector2Array, cols: PackedColorArray, c: Vector2, t: Vector2) -> void:
	var ax: Vector2 = t * SHOP_SCALE
	var ay: Vector2 = Geo.right_of(t) * SHOP_SCALE
	_append_rect_xform(verts, cols, -1.6, -3.1, 3.2, 1.2, c, ax, ay, Color("e5e0d4"))
	_append_rect_xform(verts, cols, -1.95, -1.75, 4.4, 4.35, c, ax, ay, Color(0.12, 0.14, 0.16, 0.14))
	_append_rect_xform(verts, cols, -2.2, -2.05, 4.4, 4.15, c, ax, ay, Color("faf7f0"))
	_append_rect_xform(verts, cols, -1.95, -1.8, 3.9, 3.65, c, ax, ay, Color("c47858"))
	for k in 5:
		var acol: Color = Color("faf7f0") if k % 2 == 0 else Color("d15447")
		_append_rect_xform(verts, cols, -1.95 + float(k) * 0.78, -2.18, 0.78, 0.64, c, ax, ay, acol)
	_append_rect_xform(verts, cols, -0.68, -0.25, 1.36, 1.1, c, ax, ay, Color("f2d08b"))


func _bake_office_building(verts: PackedVector2Array, cols: PackedColorArray, c: Vector2, t: Vector2) -> void:
	var ax: Vector2 = t * OFFICE_SCALE
	var ay: Vector2 = Geo.right_of(t) * OFFICE_SCALE
	_append_rect_xform(verts, cols, -1.6, -3.0, 3.2, 1.1, c, ax, ay, Color("d8dde2"))
	_append_rect_xform(verts, cols, -0.75, -2.48, 1.5, 0.56, c, ax, ay, Color("53697a"))
	_append_rect_xform(verts, cols, -1.95, -1.7, 4.45, 4.5, c, ax, ay, Color(0.10, 0.14, 0.18, 0.16))
	_append_rect_xform(verts, cols, -2.2, -2.05, 4.4, 4.25, c, ax, ay, Color("e8edf1"))
	_append_rect_xform(verts, cols, -1.95, -1.8, 3.9, 3.75, c, ax, ay, Color("4d6e86"))
	for kx in 2:
		for ky in 2:
			_append_rect_xform(verts, cols, -1.65 + float(kx) * 1.72, -1.50 + float(ky) * 1.62, 1.54, 1.40, c, ax, ay, Color("7da8c6"))
	_append_line_quad(verts, cols, c + ax * -1.6 + ay * 0.55, c + ax * 0.8 + ay * -1.45, 0.30 * OFFICE_SCALE, Color(1, 1, 1, 0.28))


func _bake_house_at(verts: PackedVector2Array, cols: PackedColorArray, c: Vector2, t: Vector2, roof: Color) -> void:
	var ax: Vector2 = t * HOUSE_SCALE
	var ay: Vector2 = Geo.right_of(t) * HOUSE_SCALE
	_append_rect_xform(verts, cols, -0.75, -3.55, 1.5, 1.7, c, ax, ay, Color(0.80, 0.80, 0.74))
	_append_rect_xform(verts, cols, -1.82, -1.65, 4.15, 4.15, c, ax, ay, Color(0.12, 0.16, 0.12, 0.14))
	_append_rect_xform(verts, cols, -2.05, -2.05, 4.1, 4.1, c, ax, ay, WALLS)
	_append_rect_xform(verts, cols, -1.82, -1.82, 3.64, 1.82, c, ax, ay, roof.lightened(0.08))
	_append_rect_xform(verts, cols, -1.82, 0.0, 3.64, 1.82, c, ax, ay, roof.darkened(0.12))
	_append_line_quad(verts, cols, c + ax * -1.82, c + ax * 1.82, 0.18 * HOUSE_SCALE, Color(1, 1, 1, 0.26))


func _bake_shop_lv2(verts: PackedVector2Array, cols: PackedColorArray, c: Vector2, t: Vector2) -> void:
	var ax: Vector2 = t * 1.10
	var ay: Vector2 = Geo.right_of(t) * 1.10
	_append_rect_xform(verts, cols, -0.9, -3.55, 1.8, 1.7, c, ax, ay, Color("dedad0"))
	_append_rect_xform(verts, cols, -1.95, -1.65, 4.4, 4.25, c, ax, ay, Color(0.12, 0.14, 0.16, 0.16))
	_append_rect_xform(verts, cols, -2.2, -2.05, 4.4, 4.1, c, ax, ay, Color("f7f3ea"))
	_append_rect_xform(verts, cols, -1.95, -1.8, 3.9, 3.6, c, ax, ay, Color("a8744f"))
	for k in 4:
		var acol: Color = Color("f8f2e4") if k % 2 == 0 else Color("8c5c3a")
		_append_rect_xform(verts, cols, -1.95 + float(k) * 0.975, -2.1, 0.975, 0.54, c, ax, ay, acol)
	_append_rect_xform(verts, cols, -0.65, -0.45, 1.3, 1.1, c, ax, ay, Color("9fc4d4"))


func _bake_hub(verts: PackedVector2Array, cols: PackedColorArray, c: Vector2, t: Vector2) -> void:
	var ax: Vector2 = t * 1.16
	var ay: Vector2 = Geo.right_of(t) * 1.16
	_append_rect_xform(verts, cols, -0.9, -3.4, 1.8, 1.5, c, ax, ay, Color("d8d4ca"))
	_append_rect_xform(verts, cols, -2.05, -1.7, 4.7, 4.5, c, ax, ay, Color(0.12, 0.14, 0.16, 0.18))
	_append_rect_xform(verts, cols, -2.35, -2.15, 4.7, 4.3, c, ax, ay, Color("faf6ee"))
	_append_rect_xform(verts, cols, -2.05, -1.85, 4.1, 3.7, c, ax, ay, Color("c96a42"))
	for k in 5:
		var acol: Color = Color("fff8ee") if k % 2 == 0 else Color("a84336")
		_append_rect_xform(verts, cols, -2.05 + float(k) * 0.82, -2.15, 0.82, 0.60, c, ax, ay, acol)
	_append_rect_xform(verts, cols, -0.85, -0.45, 1.7, 1.35, c, ax, ay, Color("8cc8e0"))


func _draw_rect_xform(ci: CanvasItem, x: float, y: float, w: float, h: float, origin: Vector2, ax: Vector2, ay: Vector2, col: Color) -> void:
	var x1: float = x + w
	var y1: float = y + h
	_tmp_quad[0] = origin + ax * x + ay * y
	_tmp_quad[1] = origin + ax * x1 + ay * y
	_tmp_quad[2] = origin + ax * x1 + ay * y1
	_tmp_quad[3] = origin + ax * x + ay * y1
	ci.draw_colored_polygon(_tmp_quad, col)


func draw_houses(ci: CanvasItem, world, clock: float, _offset: Vector2, _ppu: float, cars = null) -> void:
	_ensure_building_mesh(world)
	# Under-building animated halos (hub glow & parking lot countdown ring)
	for h in world.houses:
		if h.is_parking_lot():
			if h.burst_timer > 0.0:
				var c_lot: Vector2 = Geometry.house_center(h, world.tuning)
				var cap_lot: int = clampi(int(h.capacity), 3, 5)
				var lot_w: float = 1.65 * float(cap_lot) + 0.9
				var pulse_l: float = 0.5 + 0.5 * sin(clock * 12.0)
				var k_l: float = 1.0 - clampf(h.burst_timer / 3.0, 0.0, 1.0)
				ci.draw_arc(c_lot, lot_w * 0.60, -PI / 2.0, -PI / 2.0 + TAU * maxf(k_l, 0.08), 28, Color("ffbe33", 0.72 + 0.28 * pulse_l), 0.50)
		elif h.is_hub or h.level >= 3:
			var c_hub: Vector2 = Geometry.house_center(h, world.tuning)
			var pulse_h: float = 0.5 + 0.5 * sin(clock * 4.5)
			ci.draw_circle(c_hub, 4.2, Color(1.0, 0.55, 0.22, 0.14 + 0.10 * pulse_h))

	# Single batched static draw call for every building body on the map
	if _building_mesh != null:
		ci.draw_mesh(_building_mesh, null)

	# Dynamic over-building details (parked cars, lot rim tint, delivery pips, surge rings)
	var per_upg: int = int(world.tuning.deliveries_per_upgrade)
	for h in world.houses:
		if h.is_parking_lot():
			_draw_parking_lot_dynamic(ci, h, world, cars)
		elif h.deliveries > 0 and per_upg > 0 and h.kind != "shop" and h.kind != "office" and not h.is_hub and h.level < 3:
			var c: Vector2 = Geometry.house_center(h, world.tuning)
			var t: Vector2 = h.island_dir if h.is_island else h.lane.heading_at(h.lane_s)
			var sc: float = 1.10 if h.level == 2 else HOUSE_SCALE
			var ax: Vector2 = t * sc
			var ay: Vector2 = Geo.right_of(t) * sc
			if h.level == 2:
				var need: int = maxi(1, per_upg)
				var have: int = clampi(h.deliveries - per_upg, 0, need)
				for k in need:
					var px: float = (float(k) - float(need - 1) * 0.5) * 0.85
					var pip_col: Color = Color("ffd23f") if k < have else Color(0.2, 0.22, 0.26, 0.30)
					ci.draw_circle(c + ax * px + ay * 1.2, 0.26 * sc, pip_col)
			else:
				var prog: int = mini(h.deliveries, per_upg)
				for k in per_upg:
					var px: float = (float(k) - float(per_upg - 1) * 0.5) * 0.85
					var pip_col: Color = Color("e8a838") if k < prog else Color(0.2, 0.22, 0.26, 0.28)
					ci.draw_circle(c + ax * px + ay * 1.15, 0.26 * sc, pip_col)
		if h.burst or h.surge_timer > 0.0:
			var c_s: Vector2 = Geometry.house_center(h, world.tuning)
			var pulse: float = 0.5 + 0.5 * sin(clock * 8.0)
			var k: float = 1.0 - clampf(h.surge_timer / 5.0, 0.0, 1.0)
			ci.draw_arc(c_s, 3.6, -PI / 2.0, -PI / 2.0 + TAU * maxf(k, 0.15), 24, Color(1.0, 0.52, 0.2, 0.65 + 0.35 * pulse), 0.48)


func _draw_parking_lot_dynamic(ci: CanvasItem, h, world, cars = null) -> void:
	var has_rim: bool = h.lot_state == House.LotState.FULL or h.burst_timer > 0.0 or h.lot_state == House.LotState.RELEASING or h.lot_state == House.LotState.FILLING or h.can_manual_release()
	if not has_rim and h.parked.is_empty():
		return
	var c: Vector2 = Geometry.house_center(h, world.tuning)
	var t: Vector2 = h.island_dir if h.is_island else h.lane.heading_at(h.lane_s)
	var ax: Vector2 = t * LOT_SCALE
	var ay: Vector2 = Geo.right_of(t) * LOT_SCALE
	var cap: int = clampi(int(h.capacity), 3, 5)
	var lot_w: float = 1.65 * float(cap) + 0.9
	var lot_h: float = 4.6
	var hw: float = lot_w * 0.5
	var hh: float = lot_h * 0.5
	if has_rim:
		var rim_col := Color("34b87a")
		if h.lot_state == House.LotState.FULL or h.burst_timer > 0.0:
			rim_col = Color("f0a830")
		elif h.lot_state == House.LotState.RELEASING:
			rim_col = Color("48b8d0")
		var b: float = 0.24
		_draw_rect_xform(ci, -hw - b, -hh - b, lot_w + b * 2.0, b, c, ax, ay, rim_col)
		_draw_rect_xform(ci, -hw - b, hh, lot_w + b * 2.0, b, c, ax, ay, rim_col)
		_draw_rect_xform(ci, -hw - b, -hh, b, lot_h, c, ax, ay, rim_col)
		_draw_rect_xform(ci, hw, -hh, b, lot_h, c, ax, ay, rim_col)
	if h.parked.is_empty():
		return
	var stall_w: float = (lot_w - 0.6) / float(cap)
	var start_x: float = -hw + 0.3
	var glass_col := Color("283444")
	for i in mini(h.parked.size(), cap):
		var p: Dictionary = h.parked[i]
		var stall_idx: int = clampi(int(p.get("stall", i)), 0, cap - 1)
		if cars != null and cars.is_stall_entering(h.id, stall_idx):
			continue
		var px: float = start_x + (float(stall_idx) + 0.5) * stall_w
		var py: float = 0.0 if h.is_island else (hh - 1.48)
		var cidx: int = int(p.get("color_idx", i))
		var col: Color = CarRenderer.CAR_COLORS[posmod(cidx, CarRenderer.CAR_COLORS.size())]
		var type_id: String = str(p.get("type_id", "car"))
		if type_id == "fast":
			col = Color("ff4d6d")
		elif type_id == "convoy":
			col = Color("f6c945")
		_draw_rect_xform(ci, px - 0.44, py - 0.78, 0.88, 1.56, c, ax, ay, col)
		_draw_rect_xform(ci, px - 0.32, py - 0.48, 0.64, 0.34, c, ax, ay, glass_col)
		_draw_rect_xform(ci, px - 0.32, py + 0.24, 0.64, 0.22, c, ax, ay, glass_col)
		_draw_rect_xform(ci, px - 0.34, py - 0.14, 0.68, 0.38, c, ax, ay, col.lightened(0.22))
