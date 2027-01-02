extends Node2D
## All-Screens Minimalist UI Concept Stress-Test Renderer.
## Captures 7 deterministic frozen screens x 6 UI styles = 42 unobstructed PNGs
## plus a separate LabelAtlas pass so contact-sheet headers sit ABOVE each tile
## (never covering top HUD bars).
## Outputs to res://build/ui_concepts/:
##   - s<screen>_<style>.png (42 full 540x1140 captures)
##   - sheet_0_title.png .. sheet_6_gameover.png (7 per-screen 3x2 sheets)
##   - journey_0_baseline.png .. journey_5_thumb_dock.png (6 per-style 7-screen strips)
## Run: xvfb-run -a godot --path . res://tests/render_ui_concepts.tscn

const Run = preload("res://sim/run.gd")
const World = preload("res://sim/world.gd")
const Tuning = preload("res://sim/tuning.gd")
const Geometry = preload("res://render/geometry.gd")
const WorldView = preload("res://render/world_view.gd")
const UiView = preload("res://render/ui_view.gd")
const Sfx = preload("res://render/sfx.gd")

const OUT_DIR := "res://build/ui_concepts"

const SCREEN_SLUGS := [
	"0_title",
	"1_hud_calm",
	"2_hud_urgent",
	"3_draft",
	"4_placing",
	"5_pause",
	"6_gameover",
]

const SCREEN_TITLES := [
	"Title Screen",
	"HUD — Calm Gameplay",
	"HUD — Combo + Ambulance",
	"Upgrade Draft",
	"Placing Upgrade",
	"Pause Menu",
	"Game Over",
]

const STYLE_SLUGS := [
	"0_baseline",
	"1_motorway_dial",
	"2_floating_islands",
	"3_ink_typographic",
	"4_ticker_ribbon",
	"5_thumb_dock",
]

const LABEL_STRIP_W := 520
const LABEL_STRIP_H := 56


class LabelAtlas:
	extends Node2D
	var font: Font
	var style_names: Array = []
	var screen_titles: Array = []

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, get_viewport_rect().size), Color("181c23"))
		for i in style_names.size():
			var y: float = float(i) * float(LABEL_STRIP_H)
			draw_rect(Rect2(0.0, y, float(LABEL_STRIP_W), float(LABEL_STRIP_H)), Color("232832"))
			draw_rect(Rect2(0.0, y + float(LABEL_STRIP_H) - 3.0, float(LABEL_STRIP_W), 3.0), Color("e8a838"))
			var txt: String = "%d. %s" % [i + 1, str(style_names[i])]
			draw_string(font, Vector2(18.0, y + 36.0), txt, HORIZONTAL_ALIGNMENT_LEFT, float(LABEL_STRIP_W - 36), 24, Color("faf7f0"))
		for j in screen_titles.size():
			var y2: float = float(style_names.size() + j) * float(LABEL_STRIP_H)
			draw_rect(Rect2(0.0, y2, float(LABEL_STRIP_W), float(LABEL_STRIP_H)), Color("232832"))
			draw_rect(Rect2(0.0, y2 + float(LABEL_STRIP_H) - 3.0, float(LABEL_STRIP_W), 3.0), Color("34b87a"))
			var txt2: String = "%d. %s" % [j + 1, str(screen_titles[j])]
			draw_string(font, Vector2(18.0, y2 + 36.0), txt2, HORIZONTAL_ALIGNMENT_LEFT, float(LABEL_STRIP_W - 36), 24, Color("faf7f0"))


var view
var ui
var sfx
var atlas: LabelAtlas
var _font: Font
var _runs: Array = []
var _screen_idx := 0
var _style_idx := 0
var _wait_frames := 0
var _capturing_labels := false
var _frames: Array = [] # [screen_idx][style_idx] -> Image


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	_font = load("res://assets/fonts/NotoSans-Bold.ttf")
	if _font == null:
		_font = ThemeDB.fallback_font
	sfx = Sfx.new()
	sfx.muted = true # keep headless capture silent
	add_child(sfx)

	view = WorldView.new()
	add_child(view)
	ui = UiView.new()
	add_child(ui)
	view.ui = ui

	atlas = LabelAtlas.new()
	atlas.font = _font
	atlas.style_names = UiView.UI_STYLE_NAMES
	atlas.screen_titles = SCREEN_TITLES
	atlas.visible = false
	atlas.z_index = 200
	add_child(atlas)

	_frames.resize(SCREEN_SLUGS.size())
	for si in SCREEN_SLUGS.size():
		var row: Array = []
		row.resize(STYLE_SLUGS.size())
		_frames[si] = row

	_prepare_runs()
	_apply_cell(0, 0)


func _make_expanded_city(seed_val: int, expansions: int, score_bonus: int, completed: int, wave_num: int):
	var tuning = Tuning.load_default()
	tuning.red_light_limit = 1000.0
	tuning.max_backlog = 100
	var r = Run.new(tuning, seed_val)
	r.begin_play()
	r.mark_first_tap()
	for _w in expansions:
		r.world.stats.completed = r.wave_target
		r.advance(0.1)
		if r.state == Run.State.EXPANDING:
			r.advance(2.0)
	for i in 90:
		r.advance(0.05)
	r.wave = wave_num
	r.world.stats.completed = completed
	r.world.bonus_points = score_bonus
	r.world.combo = 1
	r.world.combo_timer = 0.0
	r.world.delivery_count = 0
	r.world.stats.ambulances = 0
	r.world.stats.houses_built = 0
	r.world.stats.roads_built = 0
	# Put 2 cars in the first parking lot for visual richness
	for h in r.world.houses:
		if h.is_parking_lot():
			h.reset_lot()
			for k in mini(2, h.capacity):
				h.park_car({"color_idx": k * 2 + 1, "type_id": "car", "speed": 7.4, "length": 2.8})
			break
	r.world.drain_events()
	return r


func _inject_ambulance(world) -> void:
	for lane in world.lanes:
		if lane.one_way_closed or lane.length < 10.0:
			continue
		var car = world.new_car([lane])
		car.urgent = true
		car.type_id = "ambulance"
		car.deadline = 8.4
		car.deadline_max = 26.0
		car.s = lane.length * 0.45
		var pose: Dictionary = Geometry.car_pose(car, world.tuning)
		car.prev_pos = pose.pos
		car.cur_pos = pose.pos
		car.prev_heading = pose.heading
		car.cur_heading = pose.heading
		car.has_pose = true
		lane.insert_car(car)
		world._ambulances.append(car)
		return


func _prepare_runs() -> void:
	_runs.resize(SCREEN_SLUGS.size())

	# 0: Title screen (seed 1 live meadow)
	var t0 = Tuning.load_default()
	var r0 = Run.new(t0, 1)
	r0.start_in_title()
	_runs[0] = r0

	# 1: Calm HUD (Wave 4 expanded city, score 142, ~62% wave progress, 1 pickup)
	var r1 = _make_expanded_city(3, 3, 28, 114, 4)
	r1.wave_target = 132
	r1.pickups.clear()
	r1._spawn_pickup(false)
	for p in r1.pickups:
		p.age = 1.0
	_runs[1] = r1

	# 2: Urgent HUD (Combo x5, 2 lives, active ambulance, waiting ring)
	var r2 = _make_expanded_city(3, 3, 62, 118, 4)
	r2.wave_target = 132
	r2.world.combo = 5
	r2.world.combo_timer = 4.2
	r2.world.lives = 2
	_inject_ambulance(r2.world)
	_runs[2] = r2

	# 3: Upgrade Draft (fixed 3 clean offers + dismissible LATER)
	var r3 = _make_expanded_city(3, 2, 24, 62, 3)
	r3._active_pickup = {"id": 99, "pos": Vector2(0, 0), "bargain": false, "age": 1.0}
	r3.draft_offers = [
		{"card": "fast_intersection", "curse": ""},
		{"card": "right_on_red", "curse": ""},
		{"card": "patience", "curse": ""},
	]
	r3.state = Run.State.DRAFTING
	_runs[3] = r3

	# 4: Placing Upgrade (right_on_red glowing targets)
	var r4 = _make_expanded_city(3, 2, 24, 62, 3)
	r4.pending_offer = {"card": "right_on_red", "curse": ""}
	r4.placing = "right_on_red"
	r4.state = Run.State.PLACING
	_runs[4] = r4

	# 5: Pause Menu over expanded city
	var r5 = _make_expanded_city(3, 3, 28, 114, 4)
	r5.wave_target = 132
	r5.pause()
	_runs[5] = r5

	# 6: Game Over (NEW BEST! score = 264 > 248, 25-point history curve)
	var r6 = _make_expanded_city(3, 3, 32, 184, 5)
	r6.world.lives = 0
	r6.world.overflowed = false
	r6.world.time = 218.0
	r6.world.best_combo = 7
	r6.world.stats.close_calls = 9
	r6.world.flushes = 4
	r6.world.delivery_count = 11
	r6.world.stats.ambulances = 3
	r6.world.history.clear()
	for i in 25:
		var t: float = float(i) / 24.0 * 218.0
		var load_val: float = 3.0 + sin(float(i) * 0.45) * 4.5 + float(i) * 0.62
		r6.world.history.append([t, maxf(1.0, load_val), int(float(i) * 7.6)])
	r6.state = Run.State.OVER
	_runs[6] = r6


func _apply_cell(screen_idx: int, style_idx: int) -> void:
	_screen_idx = screen_idx
	_style_idx = style_idx
	_wait_frames = 0
	var r = _runs[screen_idx]
	view.world = r.world
	view.wave = r.wave
	view.pickups = r.pickups
	view.show_first_tap_hint = false
	view.snap_signal_glow()
	view._env.update(2.0)
	if screen_idx == 2:
		view._particles.clear()
		view._particles.spawn_wait_ring(Vector2(-8.0, -14.0), Color("e8a838"), false)
		view._particles.spawn_wait_ring(Vector2(10.0, 14.0), Color("e05a4f"), true)
	else:
		view._particles.clear()

	ui.ui_style = style_idx
	ui.setup(r, view, self, 248, sfx)
	if screen_idx == 4:
		ui._begin_placing()
	elif screen_idx == 6:
		ui._over_clock = 1.2
		ui._new_best = true
	ui.snap_ui_state()
	# Snap camera to final view_rect immediately
	var area: Rect2 = ui.view.view_rect if ui.view.view_rect.size.x > 0.0 else Rect2(Vector2.ZERO, get_viewport_rect().size)
	view._compute_bounds(true)
	view._cam.update(0.016, area)
	view.queue_redraw()
	ui.queue_redraw()


func _stitch_screen_sheet(screen_idx: int, atlas_img: Image) -> void:
	var cols := 3
	var rows := 2
	var sample: Image = _frames[screen_idx][0]
	var tw: int = int(sample.get_width() * 0.5)
	var th: int = int(sample.get_height() * 0.5)
	var lbl_h := 32
	var pad := 16
	var sheet_w: int = cols * tw + (cols + 1) * pad
	var sheet_h: int = rows * (th + lbl_h) + (rows + 1) * pad
	var sheet := Image.create_empty(sheet_w, sheet_h, false, sample.get_format())
	sheet.fill(Color("181c23"))
	var vs: Vector2 = get_viewport_rect().size
	var ax: float = float(atlas_img.get_width()) / maxf(vs.x, 1.0)
	var ay: float = float(atlas_img.get_height()) / maxf(vs.y, 1.0)
	var sw: int = mini(int(round(float(LABEL_STRIP_W) * ax)), atlas_img.get_width())
	var sh: int = int(round(float(LABEL_STRIP_H) * ay))

	for i in STYLE_SLUGS.size():
		var img: Image = _frames[screen_idx][i].duplicate()
		img.convert(sheet.get_format())
		img.resize(tw, th, Image.INTERPOLATE_LANCZOS)
		var sy0: int = int(round(float(i * LABEL_STRIP_H) * ay))
		var lbl: Image = atlas_img.get_region(Rect2i(0, sy0, sw, sh))
		lbl.convert(sheet.get_format())
		lbl.resize(tw, lbl_h, Image.INTERPOLATE_LANCZOS)
		var c: int = i % cols
		var r: int = i / cols
		var dx: int = pad + c * (tw + pad)
		var dy: int = pad + r * (th + lbl_h + pad)
		sheet.blit_rect(lbl, Rect2i(0, 0, tw, lbl_h), Vector2i(dx, dy))
		sheet.blit_rect(img, Rect2i(0, 0, tw, th), Vector2i(dx, dy + lbl_h))

	var path := ProjectSettings.globalize_path(OUT_DIR + "/sheet_" + str(SCREEN_SLUGS[screen_idx]) + ".png")
	sheet.save_png(path)
	print("SAVED SHEET ", path)


func _stitch_style_journey(style_idx: int, atlas_img: Image) -> void:
	var cols: int = SCREEN_SLUGS.size()
	var sample: Image = _frames[0][style_idx]
	var tw: int = int(sample.get_width() * 0.4)
	var th: int = int(sample.get_height() * 0.4)
	var lbl_h := 28
	var pad := 12
	var sheet_w: int = cols * tw + (cols + 1) * pad
	var sheet_h: int = th + lbl_h + pad * 2
	var sheet := Image.create_empty(sheet_w, sheet_h, false, sample.get_format())
	sheet.fill(Color("181c23"))
	var vs: Vector2 = get_viewport_rect().size
	var ax: float = float(atlas_img.get_width()) / maxf(vs.x, 1.0)
	var ay: float = float(atlas_img.get_height()) / maxf(vs.y, 1.0)
	var sw: int = mini(int(round(float(LABEL_STRIP_W) * ax)), atlas_img.get_width())
	var sh: int = int(round(float(LABEL_STRIP_H) * ay))

	for j in cols:
		var img: Image = _frames[j][style_idx].duplicate()
		img.convert(sheet.get_format())
		img.resize(tw, th, Image.INTERPOLATE_LANCZOS)
		var lbl_y: int = int(round(float((STYLE_SLUGS.size() + j) * LABEL_STRIP_H) * ay))
		var lbl: Image = atlas_img.get_region(Rect2i(0, lbl_y, sw, sh))
		lbl.convert(sheet.get_format())
		lbl.resize(tw, lbl_h, Image.INTERPOLATE_LANCZOS)
		var dx: int = pad + j * (tw + pad)
		var dy: int = pad
		sheet.blit_rect(lbl, Rect2i(0, 0, tw, lbl_h), Vector2i(dx, dy))
		sheet.blit_rect(img, Rect2i(0, 0, tw, th), Vector2i(dx, dy + lbl_h))

	var path := ProjectSettings.globalize_path(OUT_DIR + "/journey_" + str(STYLE_SLUGS[style_idx]) + ".png")
	sheet.save_png(path)
	print("SAVED JOURNEY ", path)


func _process(_delta: float) -> void:
	_wait_frames += 1
	if _capturing_labels:
		if _wait_frames == 4:
			var atlas_img: Image = get_viewport().get_texture().get_image()
			for si in SCREEN_SLUGS.size():
				_stitch_screen_sheet(si, atlas_img)
			for st in STYLE_SLUGS.size():
				_stitch_style_journey(st, atlas_img)
			get_tree().quit(0)
		return

	if _wait_frames == 4:
		var img: Image = get_viewport().get_texture().get_image()
		var fname: String = "s%s_%s.png" % [str(SCREEN_SLUGS[_screen_idx]), str(STYLE_SLUGS[_style_idx])]
		var path := ProjectSettings.globalize_path(OUT_DIR + "/" + fname)
		img.save_png(path)
		_frames[_screen_idx][_style_idx] = img

		if _style_idx + 1 < STYLE_SLUGS.size():
			_apply_cell(_screen_idx, _style_idx + 1)
		elif _screen_idx + 1 < SCREEN_SLUGS.size():
			_apply_cell(_screen_idx + 1, 0)
		else:
			print("CAPTURED ALL 42 UI FRAMES — rendering label atlas")
			_capturing_labels = true
			_wait_frames = 0
			view.visible = false
			ui.visible = false
			atlas.visible = true
			atlas.queue_redraw()
