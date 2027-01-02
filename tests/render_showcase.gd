extends Node2D
## Visual showcase generator: renders 6 deterministic 8-way grid & flat vector
## scenes to build/showcase/*.png verifying every starter motif, rounded junction
## & gore fillet, slimmed proportions, expanded 5-intersection grid city, and HUD.
## Run: xvfb-run -a godot --path . res://tests/render_showcase.tscn

const Run = preload("res://sim/run.gd")
const World = preload("res://sim/world.gd")
const Tuning = preload("res://sim/tuning.gd")
const CityExpander = preload("res://sim/city_expander.gd")
const WorldView = preload("res://render/world_view.gd")
const UiView = preload("res://render/ui_view.gd")

const OUT_DIR := "res://build/showcase"

var view
var ui
var _stage := 0
var _frames := 0
var _run


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	view = WorldView.new()
	add_child(view)
	ui = UiView.new()
	add_child(ui)
	view.ui = ui
	_setup_stage(0)


func _setup_stage(idx: int) -> void:
	_stage = idx
	_frames = 0
	var tuning = Tuning.load_default()
	tuning.red_light_limit = 1000.0
	tuning.max_backlog = 100
	match idx:
		0: # Seed 0: 2-light 8-way Park & Pond Split Spine
			_run = Run.new(tuning, 0)
			_run.begin_play()
			_run.mark_first_tap()
			for h in _run.world.houses:
				if h.is_parking_lot():
					h.reset_lot()
					for k in mini(2, h.capacity):
						h.park_car({"color_idx": k + 1, "type_id": "car", "speed": 7.4, "length": 2.8})
			for i in 120:
				_run.advance(0.05)
			_run.world.drain_events()
		1: # Seed 1: 2-light Island Courtyard + Slip/Quick/Calm/Siren/Express upgrades
			_run = Run.new(tuning, 1)
			_run.begin_play()
			_run.mark_first_tap()
			_run.world.apply_card("right_on_red", 0)
			_run.world.apply_card("fast_intersection", 0)
			_run.world.apply_card("patience", 0)
			_run.world.apply_card("siren_override", 1)
			_run.world.apply_card("fast_road", 2)
			for h in _run.world.houses:
				if h.is_parking_lot():
					h.reset_lot()
					for k in mini(2, h.capacity):
						h.park_car({"color_idx": k * 2 + 1, "type_id": "car", "speed": 7.4, "length": 2.8})
			for i in 120:
				_run.advance(0.05)
			_run.world.drain_events()
		2: # Seed 2: 2-light Divided Boulevard Crossing + Cross Junction
			_run = Run.new(tuning, 2)
			_run.begin_play()
			_run.mark_first_tap()
			for i in 130:
				_run.advance(0.05)
			_run.world.drain_events()
		3: # Seed 7: 2-light 8-way Elevated 90-deg Overpass Bridge
			_run = Run.new(tuning, 7)
			_run.begin_play()
			_run.mark_first_tap()
			for i in 140:
				_run.advance(0.05)
			for l in _run.world.lanes:
				if l.has_bridge():
					var bc = _run.world.new_car([l])
					var sp: Dictionary = l.bridge_spans[0]
					bc.s = (float(sp.s0) + float(sp.s1)) * 0.50
					bc.color_idx = 1
					l.insert_car(bc)
			_run.world.drain_events()
		4: # Wave 6 expanded 5-intersection structured 8-way grid city (seed 3 with 45-deg bypass!)
			_run = Run.new(tuning, 3)
			_run.begin_play()
			_run.mark_first_tap()
			for _w in 5:
				_run.world.stats.completed = _run.wave_target
				_run.advance(0.1)
				if _run.state == Run.State.EXPANDING:
					_run.advance(2.0)
			for i in 100:
				_run.advance(0.05)
			_run.world.drain_events()
		5: # Seed 4: 45-deg Diagonal Park Split + combo HUD + pickup + waiting rings + FX
			_run = Run.new(tuning, 4)
			_run.begin_play()
			_run.mark_first_tap()
			_run.world.combo = 6
			_run.world.combo_timer = 5.0
			_run.world.stats.completed = 42
			_run.world.bonus_points = 55
			_run._spawn_pickup(false)
			for p in _run.pickups:
				p.age = 1.0
			for i in 120:
				_run.world.tick(World.STEP)
			_run.world.events.append({"type": "close_call", "at": Vector2(0, -14), "points": 18, "combo": 6})
			_run.world.events.append({"type": "exploded", "at": Vector2(12, -14), "car": null})
		6: # Dev Gallery: ALL 8-way intersection types in one map
			_run = Run.new(tuning, CityExpander.DEV_GALLERY_SEED)
			_run.begin_play()
			_run.mark_first_tap()
			for i in 140:
				_run.advance(0.05)
			for l in _run.world.lanes:
				if l.has_bridge():
					var bc = _run.world.new_car([l])
					var sp: Dictionary = l.bridge_spans[0]
					bc.s = (float(sp.s0) + float(sp.s1)) * 0.50
					bc.color_idx = 1
					l.insert_car(bc)
			_run.world.drain_events()

	view.world = _run.world
	view.wave = _run.wave
	view.pickups = _run.pickups
	if idx == 5:
		view._particles.spawn_wait_ring(Vector2(-10.0, -12.0), Color("e8a838"), false)
		view._particles.spawn_wait_ring(Vector2(10.0, 12.0), Color("e05a4f"), true)
	view._env.update(2.0)
	if ui != null and "_toast_timer" in ui:
		ui._toast_timer = 0.0
	ui.setup(_run, view, self, 120, null)
	view.show_first_tap_hint = false


func _process(_delta: float) -> void:
	_frames += 1
	if _frames == 8:
		var names := [
			"01_park_split_boulevard.png",
			"02_island_courtyard_and_markings.png",
			"03_divided_boulevard_crossing.png",
			"04_bypass_and_overpass_bridge.png",
			"05_expanded_grid_city.png",
			"06_combo_and_fx.png",
			"07_intersection_gallery.png",
		]
		var img := get_viewport().get_texture().get_image()
		var path := ProjectSettings.globalize_path(OUT_DIR + "/" + names[_stage])
		img.save_png(path)
		print("SAVED ", path)
		if _stage + 1 < names.size():
			_setup_stage(_stage + 1)
		else:
			get_tree().quit(0)
