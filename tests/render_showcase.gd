extends Node2D
## Visual showcase generator: renders 6 deterministic scenes to build/showcase/*.png
## verifying every Lane-First "Split & Snap" motif, rendering layer, and UI state.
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
		0: # Seed 0: Smooth C2 Park & Pond Split Boulevard (zero fake nodes, zero V-kink!)
			_run = Run.new(tuning, 0)
			_run.begin_play()
			_run.mark_first_tap()
			for h in _run.world.houses:
				if h.is_parking_lot():
					h.reset_lot()
					for k in mini(2, h.capacity):
						h.park_car({"color_idx": k + 1, "type_id": "car", "speed": 8.0, "length": 3.4})
			for i in 120:
				_run.advance(0.05)
			_run.world.drain_events()
		1: # Seed 1: Dual-side drive-through Island Courtyard + Express Lane + Slip Lane markings
			_run = Run.new(tuning, 1)
			_run.begin_play()
			_run.mark_first_tap()
			_run.world.apply_card("right_on_red", 0)
			_run.world.apply_card("fast_intersection", 0)
			_run.world.apply_card("patience", 0)
			_run.world.apply_card("siren_override", 0)
			_run.world.apply_card("fast_road", 2)
			for h in _run.world.houses:
				if h.is_parking_lot():
					h.reset_lot()
					for k in mini(2, h.capacity):
						h.park_car({"color_idx": k * 2 + 1, "type_id": "car", "speed": 8.0, "length": 3.4})
			for i in 120:
				_run.advance(0.05)
			_run.world.drain_events()
		2: # Seed 2: Divided Boulevard Crossing (1 linked light, 4 outer 3-bulb heads, landscaped medians!)
			_run = Run.new(tuning, 2)
			_run.begin_play()
			_run.mark_first_tap()
			for i in 130:
				_run.advance(0.05)
			_run.world.drain_events()
		3: # Seed 7: Free-Flow Bypass & Elevated Overpass Bridge with cast shadow & parapet rails!
			_run = Run.new(tuning, 7)
			_run.begin_play()
			_run.mark_first_tap()
			for i in 140:
				_run.advance(0.05)
			# Ensure a live car rides directly across the elevated bridge deck AND a ground car passes near!
			for l in _run.world.lanes:
				if l.has_bridge():
					var bc = _run.world.new_car([l])
					var sp: Dictionary = l.bridge_spans[0]
					bc.s = (float(sp.s0) + float(sp.s1)) * 0.52
					bc.color_idx = 1
					l.insert_car(bc)
			_run.world.drain_events()
		4: # Clean curse-free 6-card Upgrade Draft overlay
			_run = Run.new(tuning, 0)
			_run.begin_play()
			_run.wave = 3
			_run._spawn_pickup(false)
			_run.tap_pickup(_run.pickups[0].pos)
		5: # High combo HUD + pickup + waiting rings + FX
			_run = Run.new(tuning, 1)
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
			_run.world.events.append({"type": "close_call", "at": Vector2(0, -18), "points": 18, "combo": 6})
			_run.world.events.append({"type": "exploded", "at": Vector2(12, -18), "car": null})

	view.world = _run.world
	view.wave = _run.wave
	view.pickups = _run.pickups
	if idx == 5:
		view._particles.spawn_wait_ring(Vector2(-9.0, -18.0), Color("e8a838"), false)
		view._particles.spawn_wait_ring(Vector2(1.5, 4.0), Color("e05a4f"), true)
	view._env.update(2.0)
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
			"05_clean_upgrade_draft.png",
			"06_combo_and_fx.png",
		]
		var img := get_viewport().get_texture().get_image()
		var path := ProjectSettings.globalize_path(OUT_DIR + "/" + names[_stage])
		img.save_png(path)
		print("SAVED ", path)
		if _stage + 1 < names.size():
			_setup_stage(_stage + 1)
		else:
			get_tree().quit(0)
