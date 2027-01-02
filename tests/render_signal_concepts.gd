extends Node2D
## Signal Concept Stress-Test & Dev Gallery Showcase Renderer.
## Renders all 7 SignalStyle representations on two exact frozen scenes:
##   1. Busy Dev Intersection Gallery (gallery_0_classic.png .. gallery_6_gantries.png)
##   2. Close-Up 6-Intersection Archetype Stress Sheet (closeup_0_classic.png .. closeup_6_gantries.png)
## And stitches two side-by-side comparison contact sheets:
##   - sheet_gallery_all.png
##   - sheet_closeup_all.png
## Run: xvfb-run -a godot --path . res://tests/render_signal_concepts.tscn

const Run = preload("res://sim/run.gd")
const World = preload("res://sim/world.gd")
const Tuning = preload("res://sim/tuning.gd")
const CityExpander = preload("res://sim/city_expander.gd")
const CityGrid = preload("res://sim/city_grid.gd")
const MapBuilder = preload("res://sim/map_builder.gd")
const Car = preload("res://sim/car.gd")
const TrafficLight = preload("res://sim/traffic_light.gd")
const Geometry = preload("res://render/geometry.gd")
const WorldView = preload("res://render/world_view.gd")
const UiView = preload("res://render/ui_view.gd")

const OUT_DIR := "res://build/signal_concepts"
const CELL := CityGrid.CELL

const STYLE_SLUGS := [
	"0_classic",
	"1_compass",
	"2_gates",
	"3_curb_rails",
	"4_shape_pods",
	"5_shield_ring",
	"6_gantries",
]

class BannerOverlay:
	extends Node2D
	var text := ""
	var subtext := ""
	var font: Font
	func _draw() -> void:
		if text == "":
			return
		var bar_h: float = 56.0
		var sz: Vector2 = get_viewport_rect().size
		draw_rect(Rect2(0.0, 0.0, sz.x, bar_h), Color("232832"))
		draw_rect(Rect2(0.0, bar_h - 3.0, sz.x, 3.0), Color("e8a838"))
		draw_string(font, Vector2(16.0, 29.0), text, HORIZONTAL_ALIGNMENT_LEFT, sz.x - 32.0, 22, Color("faf7f0"))
		if subtext != "":
			draw_string(font, Vector2(16.0, 47.0), subtext, HORIZONTAL_ALIGNMENT_LEFT, sz.x - 32.0, 12, Color("c4cbd6"))

var view
var ui
var banner: BannerOverlay
var _font: Font
var _run
var _closeup_world
var _scene_idx := 0 # 0 = gallery, 1 = closeup
var _style_idx := 0
var _wait_frames := 0
var _gallery_images: Array = []
var _closeup_images: Array = []


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	_font = load("res://assets/fonts/NotoSans-Bold.ttf")
	if _font == null:
		_font = ThemeDB.fallback_font
	view = WorldView.new()
	add_child(view)
	ui = UiView.new()
	ui.visible = false
	add_child(ui)
	view.ui = ui
	banner = BannerOverlay.new()
	banner.font = _font
	banner.z_index = 100
	add_child(banner)

	_prepare_gallery_scene()
	_apply_scene(0, 0)


func _c(gx: int, gy: int) -> Array:
	return [float(gx) * CELL, float(gy) * CELL]


func _inject_queue(world, lane, count: int, stop_pad: float, start_color: int) -> void:
	if lane == null or lane.one_way_closed or lane.length < 4.5:
		return
	var spacing: float = world.tuning.car_spacing
	var stop_s: float = world.stop_line_s(lane)
	for i in count:
		var s: float = stop_s - stop_pad - float(i) * spacing
		if s < 0.8:
			break
		# Avoid overlapping any existing car on the lane
		var clear := true
		for existing in lane.cars:
			if absf(existing.s - s) < spacing * 0.85:
				clear = false
				break
		if not clear:
			continue
		var car = world.new_car([lane])
		car.s = s
		car.pace = 0.0
		car.prev_pace = 0.0
		car.stopped = true
		car.braking = true
		car.color_idx = (start_color + i) % 7
		car.wait_time = 2.0 + float(i) * 0.6
		var pose: Dictionary = Geometry.car_pose(car, world.tuning)
		car.prev_pos = pose.pos
		car.cur_pos = pose.pos
		car.prev_heading = pose.heading
		car.cur_heading = pose.heading
		car.has_pose = true
		lane.insert_car(car)


func _inject_box_car(world, node, from_arm: int, to_arm: int, frac: float, color_idx: int):
	if from_arm < 0 or from_arm >= node.arms.size() or to_arm < 0 or to_arm >= node.arms.size():
		return null
	var mov = node.movement(from_arm, to_arm)
	if mov == null:
		return null
	var out_lane = node.arms[to_arm].out_lane
	var in_lane = node.arms[from_arm].in_lane
	var r: Array = [out_lane] if out_lane != null else ([in_lane] if in_lane != null else [])
	var car = world.new_car(r)
	car.place = Car.Place.BOX
	car.node = node
	car.from_arm = from_arm
	car.to_arm = to_arm
	car.movement = mov
	car.s = clampf(frac, 0.15, 0.85) * mov.length
	car.pace = 1.0
	car.prev_pace = 1.0
	car.stopped = false
	car.braking = false
	car.color_idx = color_idx
	var pose: Dictionary = mov.pose(car.s)
	car.prev_pos = pose.pos
	car.cur_pos = pose.pos
	car.prev_heading = pose.heading
	car.cur_heading = pose.heading
	car.has_pose = true
	node.box_cars.append(car)
	return car


func _find_node(world, node_name: String):
	for n in world.intersections:
		if n.name == node_name:
			return n
	return null


func _prepare_gallery_scene() -> void:
	var tuning = Tuning.load_default()
	tuning.red_light_limit = 1000.0
	tuning.max_backlog = 100
	_run = Run.new(tuning, CityExpander.DEV_GALLERY_SEED)
	_run.begin_play()
	_run.mark_first_tap()
	for i in 120:
		_run.advance(0.05)

	var w = _run.world
	# Clear lanes slightly to ensure crisp deterministic queues without accidental overlaps
	for l in w.lanes:
		l.cars.clear()
	for n in w.intersections:
		n.box_cars.clear()

	# Apply right_on_red upgrade on PLUS so upgrade compatibility shows clearly
	var plus_n = _find_node(w, "PLUS")
	if plus_n != null:
		plus_n.right_on_red = true

	# Stack dense queues behind red lights & place moving cars in green boxes
	for n in w.intersections:
		if not n.is_tappable():
			continue
		var c_idx: int = int(n.id) * 2
		var placed_box := false
		for arm in n.arms:
			if arm.one_way == 1 or arm.is_median or arm.in_lane == null or arm.in_lane.one_way_closed:
				continue
			if n.light.is_green(arm.index):
				_inject_queue(w, arm.in_lane, 2, 1.8, c_idx + 1)
				if not placed_box:
					# Find an opposite/valid out arm
					for oa in n.arms:
						if oa != arm and oa.one_way != -1 and oa.out_lane != null:
							_inject_box_car(w, n, arm.index, oa.index, 0.48, c_idx)
							placed_box = true
							break
			else:
				var q_cnt := 4 if n.name == "PLUS" else (3 if n.name in ["X", "Y", "DN", "DS"] else 2)
				_inject_queue(w, arm.in_lane, q_cnt, 0.0, c_idx + arm.index)

	# Trigger active CLEARING amber state on T junction while a car is inside its box!
	var t_node = _find_node(w, "T")
	if t_node != null and t_node.is_tappable():
		t_node.light.state = TrafficLight.State.CLEARING
		t_node.light._timer = 0.4
		if t_node.box_cars.is_empty():
			var ga: int = int(t_node.light.phases[t_node.light.current][0])
			for oa in t_node.arms:
				if oa.index != ga and oa.one_way != -1:
					_inject_box_car(w, t_node, ga, oa.index, 0.52, 4)
					break

	# Add one car on the elevated overpass bridge
	for l in w.lanes:
		if l.has_bridge():
			var bc = w.new_car([l])
			var sp: Dictionary = l.bridge_spans[0]
			bc.s = (float(sp.s0) + float(sp.s1)) * 0.50
			bc.color_idx = 1
			var bp: Dictionary = l.pose_at(bc.s)
			bc.prev_pos = bp.pos
			bc.cur_pos = bp.pos
			bc.prev_heading = bp.heading
			bc.cur_heading = bp.heading
			bc.has_pose = true
			l.insert_car(bc)

	w.drain_events()


func _build_closeup_map() -> Dictionary:
	# Tight 2x3 portrait layout with 6 distinct intersection archetypes under heavy traffic:
	#   Row 1: [PLUS] Cardinal 4-way +     |  [X] 45-deg Diagonal X
	#   Row 2: [Y]    3-way Y (135/90/135) |  [MIX] 1-way x 2-way Mixed
	#   Row 3: [DN/DS] Linked Divided Blvd |  [T] Mid-Clearing + right_on_red T
	return {
		"name": "Signal Stress Sheet",
		"nodes": [
			{"id": "PLUS", "pos": _c(-2, -5)},
			{"id": "X", "pos": _c(2, -5)},
			{"id": "Y", "pos": _c(-2, 0)},
			{"id": "MIX", "pos": _c(2, 0)},
			{"id": "DN", "pos": _c(-2, 4), "linked_to": "DS", "link_role": "primary"},
			{"id": "DS", "pos": _c(-2, 6), "linked_to": "DN", "link_role": "secondary"},
			{"id": "T", "pos": _c(2, 5)},
		],
		"roads": [
			# PLUS (Cardinal 4-way +)
			{"a": "PLUS", "angle": -90.0, "length": 18.0, "bend": 0.0, "wave": 0.0},
			{"a": "PLUS", "angle": 90.0, "length": 18.0, "bend": 0.0, "wave": 0.0},
			{"a": "PLUS", "angle": 180.0, "length": 18.0, "bend": 0.0, "wave": 0.0},
			{"a": "PLUS", "angle": 0.0, "length": 15.0, "bend": 0.0, "wave": 0.0},
			# X (45-deg Diagonal X)
			{"a": "X", "angle": -135.0, "length": 16.0, "bend": 0.0, "wave": 0.0},
			{"a": "X", "angle": -45.0, "length": 18.0, "bend": 0.0, "wave": 0.0},
			{"a": "X", "angle": 135.0, "length": 16.0, "bend": 0.0, "wave": 0.0},
			{"a": "X", "angle": 45.0, "length": 18.0, "bend": 0.0, "wave": 0.0},
			# Y (3-way Y: N stem + SW/SE 135-deg branches)
			{"a": "Y", "angle": -90.0, "length": 16.0, "bend": 0.0, "wave": 0.0},
			{"a": "Y", "angle": 135.0, "length": 16.0, "bend": 0.0, "wave": 0.0},
			{"a": "Y", "angle": 45.0, "length": 16.0, "bend": 0.0, "wave": 0.0},
			# MIX (1-way eastbound crossing 2-way N-S)
			{"a": "MIX", "angle": -90.0, "length": 16.0, "bend": 0.0, "wave": 0.0},
			{"a": "MIX", "angle": 90.0, "length": 16.0, "bend": 0.0, "wave": 0.0},
			{"a": "MIX", "angle": 180.0, "length": 16.0, "bend": 0.0, "wave": 0.0, "one_way": true, "entry_only": true, "divided_part": true},
			{"a": "MIX", "angle": 0.0, "length": 16.0, "bend": 0.0, "wave": 0.0, "one_way": true, "exit_only": true, "divided_part": true},
			# DN + DS (Linked Divided Boulevard)
			{"a": "DN", "b": "DS", "median_bridge": true},
			{"a": "DN", "angle": -90.0, "length": 14.0, "bend": 0.0, "wave": 0.0},
			{"a": "DS", "angle": 90.0, "length": 14.0, "bend": 0.0, "wave": 0.0},
			{"a": "DN", "angle": 0.0, "length": 14.0, "bend": 0.0, "wave": 0.0, "one_way": true, "entry_only": true, "divided_part": true},
			{"a": "DN", "angle": 180.0, "length": 14.0, "bend": 0.0, "wave": 0.0, "one_way": true, "exit_only": true, "divided_part": true},
			{"a": "DS", "angle": 180.0, "length": 14.0, "bend": 0.0, "wave": 0.0, "one_way": true, "entry_only": true, "divided_part": true},
			{"a": "DS", "angle": 0.0, "length": 14.0, "bend": 0.0, "wave": 0.0, "one_way": true, "exit_only": true, "divided_part": true},
			# T (Cardinal T with mid-clearing amber + right_on_red)
			{"a": "T", "angle": -90.0, "length": 14.0, "bend": 0.0, "wave": 0.0},
			{"a": "T", "angle": 90.0, "length": 14.0, "bend": 0.0, "wave": 0.0},
			{"a": "T", "angle": 0.0, "length": 16.0, "bend": 0.0, "wave": 0.0},
		],
		"houses": [],
		"park_features": [],
	}


func _prepare_closeup_scene() -> void:
	var tuning = Tuning.load_default()
	tuning.red_light_limit = 1000.0
	tuning.max_backlog = 100
	var m := _build_closeup_map()
	_closeup_world = World.new(tuning, 42, m)
	var errs: Array = MapBuilder.validate({"intersections": _closeup_world.intersections, "lanes": _closeup_world.lanes, "houses": _closeup_world.houses})
	if not errs.is_empty():
		push_warning("Closeup map validation warnings: %s" % str(errs))

	# 1. PLUS: 4-car red pile-up + green car crossing box
	var plus_n = _find_node(_closeup_world, "PLUS")
	if plus_n != null:
		for arm in plus_n.arms:
			if plus_n.light.is_green(arm.index):
				_inject_queue(_closeup_world, arm.in_lane, 2, 1.5, 1)
				for oa in plus_n.arms:
					if oa != arm and oa.dir.dot(-arm.dir) > 0.8:
						_inject_box_car(_closeup_world, plus_n, arm.index, oa.index, 0.45, 2)
						break
			else:
				_inject_queue(_closeup_world, arm.in_lane, 4, 0.0, 0)

	# 2. X: 3-car angled pile-up + green car crossing box
	var x_n = _find_node(_closeup_world, "X")
	if x_n != null:
		for arm in x_n.arms:
			if x_n.light.is_green(arm.index):
				_inject_queue(_closeup_world, arm.in_lane, 2, 1.4, 3)
				for oa in x_n.arms:
					if oa != arm and oa.dir.dot(-arm.dir) > 0.8:
						_inject_box_car(_closeup_world, x_n, arm.index, oa.index, 0.52, 4)
						break
			else:
				_inject_queue(_closeup_world, arm.in_lane, 3, 0.0, 5)

	# 3. Y: dense queues on stem & diagonal branch
	var y_n = _find_node(_closeup_world, "Y")
	if y_n != null:
		for arm in y_n.arms:
			if y_n.light.is_green(arm.index):
				_inject_queue(_closeup_world, arm.in_lane, 2, 1.5, 6)
			else:
				_inject_queue(_closeup_world, arm.in_lane, 3, 0.0, 1)

	# 4. MIX: 1-way eastbound crossing 2-way N-S
	var mix_n = _find_node(_closeup_world, "MIX")
	if mix_n != null:
		for arm in mix_n.arms:
			if arm.one_way == 1 or arm.in_lane == null:
				continue
			if mix_n.light.is_green(arm.index):
				_inject_queue(_closeup_world, arm.in_lane, 2, 1.4, 2)
				for oa in mix_n.arms:
					if oa != arm and oa.one_way != -1 and oa.dir.dot(-arm.dir) > 0.8:
						_inject_box_car(_closeup_world, mix_n, arm.index, oa.index, 0.42, 3)
						break
			else:
				_inject_queue(_closeup_world, arm.in_lane, 3, 0.0, 0)

	# 5. DN + DS: Linked Divided Boulevard
	for lname in ["DN", "DS"]:
		var dn = _find_node(_closeup_world, lname)
		if dn == null:
			continue
		for arm in dn.arms:
			if arm.one_way == 1 or arm.is_median or arm.in_lane == null or arm.in_lane.is_median_bridge:
				continue
			if dn.light.is_green(arm.index):
				_inject_queue(_closeup_world, arm.in_lane, 2, 1.5, 4)
			else:
				_inject_queue(_closeup_world, arm.in_lane, 3, 0.0, 5)

	# 6. T: Mid-Clearing AMBER + right_on_red + impatience ring on queued car
	var t_n = _find_node(_closeup_world, "T")
	if t_n != null:
		t_n.right_on_red = true
		t_n.light.state = TrafficLight.State.CLEARING
		t_n.light._timer = 0.4
		var green_arms: Array = t_n.light.phases[t_n.light.current]
		var box_done := false
		for arm in t_n.arms:
			if green_arms.has(arm.index):
				_inject_queue(_closeup_world, arm.in_lane, 2, 0.9, 1)
				if not box_done:
					for oa in t_n.arms:
						if oa != arm and oa.one_way != -1:
							_inject_box_car(_closeup_world, t_n, arm.index, oa.index, 0.50, 2)
							box_done = true
							break
			else:
				_inject_queue(_closeup_world, arm.in_lane, 3, 0.0, 0)
				if arm.in_lane != null and not arm.in_lane.cars.is_empty():
					arm.in_lane.cars[0].wait_time = _closeup_world.wait_limit() * 0.88


func _apply_scene(scene_idx: int, style_idx: int) -> void:
	_scene_idx = scene_idx
	_style_idx = style_idx
	_wait_frames = 0
	var s_name: String = WorldView.SIGNAL_STYLE_NAMES[style_idx]
	view.view_rect = Rect2(0.0, 56.0, get_viewport_rect().size.x, get_viewport_rect().size.y - 56.0)
	if scene_idx == 0:
		view.world = _run.world
		view.wave = 1
		banner.text = "%d. %s" % [style_idx + 1, s_name]
		banner.subtext = "Dev Intersection Gallery  |  Dense Queues + Active Clearing (T) + right_on_red (PLUS)"
	else:
		view.world = _closeup_world
		view.wave = 1
		# Tight zoom around the 6-intersection stress grid
		var tight := Rect2(Vector2(-32.0, -54.0), Vector2(64.0, 114.0))
		view._cam.snap_to(tight)
		banner.text = "%d. %s" % [style_idx + 1, s_name]
		banner.subtext = "Archetype Stress Sheet  |  + / 45° X / Y / 1w×2w / Divided Blvd / Clearing T"
	view.signal_style = style_idx
	view.snap_signal_glow()
	view.show_first_tap_hint = false
	view._env.update(2.0)
	if scene_idx == 1:
		view._particles.clear()
		var t_n = _find_node(_closeup_world, "T")
		if t_n != null:
			for arm in t_n.arms:
				if arm.in_lane != null and not arm.in_lane.cars.is_empty() and arm.in_lane.cars[0].wait_time > 5.0:
					view._particles.spawn_wait_ring(arm.in_lane.cars[0].cur_pos, Color("e8a838"), false)
	banner.queue_redraw()
	view.queue_redraw()


func _stitch_sheet(images: Array, out_name: String) -> void:
	if images.is_empty():
		return
	var cols := 4
	var rows := 2
	var src: Image = images[0]
	var tw: int = int(src.get_width() * 0.5)
	var th: int = int(src.get_height() * 0.5)
	var pad := 16
	var sheet_w: int = cols * tw + (cols + 1) * pad
	var sheet_h: int = rows * th + (rows + 1) * pad
	var sheet := Image.create_empty(sheet_w, sheet_h, false, src.get_format())
	sheet.fill(Color("1c2028"))
	for i in images.size():
		var img: Image = images[i].duplicate()
		img.convert(sheet.get_format())
		img.resize(tw, th, Image.INTERPOLATE_LANCZOS)
		var c: int = i % cols
		var r: int = i / cols
		var dx: int = pad + c * (tw + pad)
		var dy: int = pad + r * (th + pad)
		sheet.blit_rect(img, Rect2i(0, 0, tw, th), Vector2i(dx, dy))
	var path := ProjectSettings.globalize_path(OUT_DIR + "/" + out_name)
	sheet.save_png(path)
	print("SAVED SHEET ", path)


func _process(_delta: float) -> void:
	_wait_frames += 1
	if _wait_frames == 6:
		var img: Image = get_viewport().get_texture().get_image()
		var prefix := "gallery_" if _scene_idx == 0 else "closeup_"
		var fname: String = prefix + str(STYLE_SLUGS[_style_idx]) + ".png"
		var path := ProjectSettings.globalize_path(OUT_DIR + "/" + fname)
		img.save_png(path)
		print("SAVED ", path)
		if _scene_idx == 0:
			_gallery_images.append(img)
		else:
			_closeup_images.append(img)

		if _style_idx + 1 < STYLE_SLUGS.size():
			_apply_scene(_scene_idx, _style_idx + 1)
		elif _scene_idx == 0:
			_prepare_closeup_scene()
			_apply_scene(1, 0)
		else:
			_stitch_sheet(_gallery_images, "sheet_gallery_all.png")
			_stitch_sheet(_closeup_images, "sheet_closeup_all.png")
			get_tree().quit(0)
