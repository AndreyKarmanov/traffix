extends Node2D
## Visual showcase generator: renders 6 deterministic scenes to build/showcase/*.png
## verifying every Traffix v2.3 visual, framing, building, and road-marking change.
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
		0: # Park Split Boulevard: tighter framing + Parking Lot + Shop + Office + pond/park couplet
			_run = Run.new(tuning, 1)
			_run.begin_play()
			for h in _run.world.houses:
				if h.is_parking_lot():
					for k in mini(2, h.capacity):
						h.parked.append({"color_idx": k + 1, "type_id": "car", "speed": 8.0, "length": 3.4})
			for i in 120:
				_run.advance(0.05)
		1: # Riverbend Boulevard: ALL 5 real-world road markings (dark highway Express Lane + lane-centered Slip Lane arrow!)
			_run = Run.new(tuning, 0)
			_run.begin_play()
			_run.mark_first_tap()
			_run.world.apply_card("right_on_red", 0)
			_run.world.apply_card("fast_intersection", 0)
			_run.world.apply_card("patience", 0)
			_run.world.apply_card("siren_override", 0)
			_run.world.apply_card("fast_road", 0)
			_run.world.apply_card("fast_road", 1)
			for i in 110:
				_run.advance(0.05)
		2: # Portrait staggered spine with bold sweeping >= 58° cubic scenic loops & scenic Parking Lot
			_run = Run.new(tuning, 3) # Coastal T-Boulevard
			_run.begin_play()
			_run.mark_first_tap()
			var rng := RandomNumberGenerator.new()
			rng.seed = 42
			CityExpander.expand(_run.world, rng)
			CityExpander.expand_loop(_run.world, rng)
			CityExpander.expand(_run.world, rng)
			CityExpander.expand_loop(_run.world, rng)
			_run.world.apply_card("right_on_red", 0)
			_run.world.apply_card("fast_intersection", 1)
			_run.world.apply_card("siren_override", 1)
			_run.world.apply_card("fast_road", 0)
			for h in _run.world.houses:
				if h.is_parking_lot():
					for k in mini(3, h.capacity):
						h.parked.append({"color_idx": k * 2, "type_id": "car", "speed": 8.0, "length": 3.4})
			for i in 220:
				_run.world.tick(World.STEP)
			_run.world.drain_events()
		3: # Full Parking Lot pulsing amber countdown + Shop + Office showcase
			_run = Run.new(tuning, 1)
			_run.begin_play()
			_run.mark_first_tap()
			_run.world.apply_card("right_on_red", 0)
			_run.world.apply_card("patience", 0)
			_run._spawn_pickup(false)
			for p in _run.pickups:
				p.age = 1.0
			for i in 120:
				_run.world.tick(World.STEP)
			for h in _run.world.houses:
				if h.is_parking_lot():
					h.capacity = 5
					h.parked.clear()
					for k in 5:
						h.parked.append({"color_idx": k, "type_id": "car", "speed": 8.0, "length": 3.4})
					h.burst_timer = 1.6
			_run.world.drain_events()
		4: # Clean curse-free Upgrade Draft overlay with road-marking icons
			_run = Run.new(tuning, 0)
			_run.begin_play()
			_run.wave = 3
			_run._spawn_pickup(false)
			_run.tap_pickup(_run.pickups[0].pos)
		5: # High combo HUD + pickup + sparks + explosion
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
			_run.world.events.append({"type": "close_call", "at": Vector2(0, -16), "points": 18, "combo": 6})
			_run.world.events.append({"type": "exploded", "at": Vector2(12, -16), "car": null})

	view.world = _run.world
	view.wave = _run.wave
	view.pickups = _run.pickups
	if idx == 5:
		view._particles.spawn_wait_ring(Vector2(-9.0, -16.0), Color("e8a838"), false)
		view._particles.spawn_wait_ring(Vector2(1.5, 4.0), Color("e05a4f"), true)
	view._env.update(2.0) # finish road growth animations so settled layout is visible
	ui.setup(_run, view, self, 120, null)
	view.show_first_tap_hint = false


func _process(_delta: float) -> void:
	_frames += 1
	if _frames == 8:
		var names := [
			"01_park_split_boulevard.png",
			"02_road_markings_showcase.png",
			"03_portrait_spine_with_loops.png",
			"04_parking_lot_shop_office.png",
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
