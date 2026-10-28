extends Node2D
## Owns the run, feeds it real time. No game rules here.

const Run = preload("res://sim/run.gd")
const Tuning = preload("res://sim/tuning.gd")
const MapBuilder = preload("res://sim/map_builder.gd")

const MapGenerator = preload("res://sim/map_generator.gd")

# "" means a freshly generated random map
const MAPS := ["", "res://data/maps/town.json", "res://data/maps/cross.json"]

var run
var _seed := 1
var _map_idx := 0
var _best := 0
var _recorded := false

const BEST_PATH := "user://best.txt"


func _ready() -> void:
	var f := FileAccess.open(BEST_PATH, FileAccess.READ)
	if f != null:
		_best = int(f.get_as_text())
	new_game()


func new_game() -> void:
	_seed += 1
	var map: Dictionary = MapGenerator.generate(_seed * 7919) if MAPS[_map_idx] == "" else MapBuilder.load_file(MAPS[_map_idx])
	run = Run.new(Tuning.load_default(), _seed, map)
	$WorldView.world = run.world
	_recorded = false
	$Ui.setup(run, $WorldView, self, _best)


func _process(delta: float) -> void:
	run.advance(minf(delta, 0.1))
	if run.state == Run.State.OVER and not _recorded:
		_recorded = true
		if run.world.score() > _best:
			_best = run.world.score()
			var f := FileAccess.open(BEST_PATH, FileAccess.WRITE)
			if f != null:
				f.store_string(str(_best))


func _unhandled_key_input(event: InputEvent) -> void:
	if event.pressed and not event.echo:
		if event.keycode == KEY_R:
			new_game()
		elif event.keycode == KEY_M:
			_map_idx = (_map_idx + 1) % MAPS.size()
			new_game()
