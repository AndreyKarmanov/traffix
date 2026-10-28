extends Node2D
## Owns the sim, feeds it real time and player input. No game rules here.

const World = preload("res://sim/world.gd")
const Tuning = preload("res://sim/tuning.gd")
const MapBuilder = preload("res://sim/map_builder.gd")

const MAPS := ["res://data/maps/cross.json", "res://data/maps/town.json"]

var world
var _seed := 1
var _map_idx := 0
var _phase := World.Phase.NORMAL


func _ready() -> void:
	_new_game()


func _new_game() -> void:
	_seed += 1
	world = World.new(Tuning.load_default(), _seed, MapBuilder.load_file(MAPS[_map_idx]))
	world.set_phase(_phase)
	$WorldView.world = world


func _process(delta: float) -> void:
	world.advance(minf(delta, 0.1))


func _tap_near(screen_pos: Vector2) -> void:
	var id: int = world.nearest_tappable($WorldView.screen_to_world(screen_pos))
	if id >= 0:
		world.tap_light(id)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_SPACE:
				_tap_near(get_viewport().get_mouse_position())
			KEY_1, KEY_2, KEY_3:
				_phase = event.keycode - KEY_1
				world.set_phase(_phase)
			KEY_R:
				_new_game()
			KEY_M:
				_map_idx = (_map_idx + 1) % MAPS.size()
				_new_game()
		return
	var tap_pos := Vector2.ZERO
	var tapped := false
	if event is InputEventMouseButton and event.pressed:
		tap_pos = event.position
		tapped = true
	elif event is InputEventScreenTouch and event.pressed:
		tap_pos = event.position
		tapped = true
	if tapped:
		if world.is_game_over():
			_new_game()
		else:
			_tap_near(tap_pos)
