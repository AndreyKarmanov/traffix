extends Node2D
## Visual showcase generator: renders 6 deterministic scenes to build/showcase/*.png
## so every Traffix v2.2 visual & geometric change can be verified side-by-side.
## Run: godot --path . res://tests/render_showcase.tscn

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
		0: # Park Split Boulevard: twin half-width curving one-way lanes wrapping a pond/park island!
			_run = Run.new(tuning, 1)
			_run.begin_play()
			for i in 120:
				_run.advance(0.05)
		1: # Riverbend Boulevard: C1 wavy S-curves, clean crosswalks, car turning into driveway
			_run = Run.new(tuning, 0)
			_run.begin_play()
			for i in 110:
				_run.advance(0.05)
			var h = _run.world.houses[0]
			var arriving = _run.world.new_car([h.home_lane], null, h)
			arriving.s = maxf(0.0, h.home_s - 0.15)
			arriving.pace = arriving.speed * 0.4
			h.home_lane.insert_car(arriving)
		2: # Portrait staggered spine expanded with curved narrow one-way flank loops + upgrades
			_run = Run.new(tuning, 3) # Coastal T-Boulevard
			_run.begin_play()
			var rng := RandomNumberGenerator.new()
			rng.seed = 42
			CityExpander.expand(_run.world, rng)
			CityExpander.expand_loop(_run.world, rng)
			CityExpander.expand(_run.world, rng)
			CityExpander.expand_loop(_run.world, rng)
			_run.world.apply_card("right_on_red", 0)
			_run.world.apply_card("siren_override", 1)
			_run.world.apply_card("fast_intersection", 0)
			_run.world.apply_card("patience", 1)
			_run.world.apply_card("fast_road", 0)
			if _run.world.houses.size() >= 3:
				_run.world.houses[0].deliveries = 1
				_run.world.houses[1].level = 2
				_run.world.houses[1].deliveries = 3
				_run.world.houses[2].level = 3
				_run.world.houses[2].is_hub = true
			for i in 240:
				_run.world.tick(World.STEP)
			_run.world.drain_events() # showcase shows settled spine & flank loops
		3: # Coastal T-Boulevard with flank loop, pickups & curses
			_run = Run.new(tuning, 3)
			_run.begin_play()
			var rng := RandomNumberGenerator.new()
			rng.seed = 99
			CityExpander.expand(_run.world, rng)
			CityExpander.expand_loop(_run.world, rng)
			_run.world.apply_curse("grand_opening")
			_run.world.apply_curse("crossed_wires")
			_run.world.apply_curse("historic_square")
			_run.world.apply_curse("freight_corridor")
			_run.world.apply_curse("vip_convoy")
			_run.world._spawn_convoy()
			_run._spawn_pickup(false)
			_run._spawn_pickup(true)
			for p in _run.pickups:
				p.age = 1.0
			for i in 220:
				_run.world.tick(World.STEP)
			_run.world.drain_events() # showcase shows settled loop, pickups & curses
		4: # New two-tone split Bargain Draft UI with LATER button
			_run = Run.new(tuning, 1)
			_run.begin_play()
			_run.wave = 3
			_run._spawn_pickup(true)
			_run.tap_pickup(_run.pickups[0].pos)
		5: # High combo HUD + pickup + sparks + explosion
			_run = Run.new(tuning, 1)
			_run.begin_play()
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
	view._env.update(2.0) # finish road growth animations so off-screen tails are visible
	ui.setup(_run, view, self, 120, null)
	view.show_first_tap_hint = false


func _process(_delta: float) -> void:
	_frames += 1
	if _frames == 8:
		var names := [
			"01_park_split_boulevard.png",
			"02_riverbend_curved_start.png",
			"03_portrait_spine_with_loops.png",
			"04_pickups_and_curses.png",
			"05_split_bargain_draft.png",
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
