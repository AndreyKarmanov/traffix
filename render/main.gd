extends Node2D
## Owns the Traffix v2 run, procedural SFX, and feeds fixed delta to the sim.

const Run = preload("res://sim/run.gd")
const Tuning = preload("res://sim/tuning.gd")
const Sfx = preload("res://render/sfx.gd")

var run
var sfx
var _seed := 1
var _best := 0
var _recorded := false

const BEST_PATH := "user://best.txt"


func _ready() -> void:
	sfx = Sfx.new()
	add_child(sfx)
	var f := FileAccess.open(BEST_PATH, FileAccess.READ)
	if f != null:
		_best = int(f.get_as_text())
	$WorldView.sfx = sfx
	$WorldView.ui = $Ui
	new_game(true)


func new_game(start_at_title: bool = false) -> void:
	_seed += 1
	run = Run.new(Tuning.load_default(), _seed)
	if start_at_title:
		run.start_in_title()
	else:
		run.begin_play()
	$WorldView.world = run.world
	$WorldView.wave = run.wave
	_recorded = false
	$Ui.setup(run, $WorldView, self, _best, sfx)


func start_from_title() -> void:
	new_game(false)


func _process(delta: float) -> void:
	run.advance(minf(delta, 0.1))
	$WorldView.wave = run.wave
	if run.state == Run.State.OVER and not _recorded:
		_recorded = true
		sfx.play_gameover()
		if run.world.score() > _best:
			_best = run.world.score()
			var f := FileAccess.open(BEST_PATH, FileAccess.WRITE)
			if f != null:
				f.store_string(str(_best))


func _unhandled_key_input(event: InputEvent) -> void:
	if event.pressed and not event.echo:
		if event.keycode == KEY_R:
			new_game(false)
		elif event.keycode == KEY_ESCAPE or event.keycode == KEY_P:
			if run.state == Run.State.PLAYING:
				run.pause()
			elif run.state == Run.State.PAUSED:
				run.resume()
			elif run.state == Run.State.PLACING:
				run.cancel_placing()
