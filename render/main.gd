extends Node2D
## Owns the Traffix v2 run, procedural SFX, and feeds fixed delta to the sim.

const Run = preload("res://sim/run.gd")
const Tuning = preload("res://sim/tuning.gd")
const CityExpander = preload("res://sim/city_expander.gd")
const Sfx = preload("res://render/sfx.gd")

var run
var sfx
var _seed := 1
var _best := 0
var _recorded := false

const BEST_PATH := "user://best.txt"


func _next_random_seed() -> int:
	var candidate: int = randi_range(1, 999999)
	while candidate == _seed:
		candidate = randi_range(1, 999999)
	return candidate


func _ready() -> void:
	randomize()
	_seed = _next_random_seed()
	sfx = Sfx.new()
	add_child(sfx)
	var f := FileAccess.open(BEST_PATH, FileAccess.READ)
	if f != null:
		_best = int(f.get_as_text())
	$WorldView.sfx = sfx
	$WorldView.ui = $Ui
	new_game(true)


func new_game(start_at_title: bool = false) -> void:
	_seed = _next_random_seed()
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


func start_dev_gallery() -> void:
	_seed = CityExpander.DEV_GALLERY_SEED
	run = Run.new(Tuning.load_default(), _seed)
	run.begin_play()
	$WorldView.world = run.world
	$WorldView.wave = run.wave
	_recorded = false
	$Ui.setup(run, $WorldView, self, _best, sfx)
	if $Ui.has_method("show_toast"):
		$Ui.show_toast("Dev Gallery: All Intersections", Color("e8a838"))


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
		elif event.keycode == KEY_G:
			start_dev_gallery()
		elif event.keycode == KEY_U:
			var ui_styles: int = $Ui.UI_STYLE_NAMES.size()
			$Ui.set_ui_style((int($Ui.ui_style) + 1) % ui_styles)
			if $Ui.has_method("show_toast"):
				$Ui.show_toast("UI: %s" % $Ui.UI_STYLE_NAMES[$Ui.ui_style], Color("e8a838"))
		elif event.shift_pressed and event.keycode >= KEY_1 and event.keycode <= KEY_6:
			var uidx: int = int(event.keycode - KEY_1)
			$Ui.set_ui_style(uidx)
			if $Ui.has_method("show_toast"):
				$Ui.show_toast("UI: %s" % $Ui.UI_STYLE_NAMES[uidx], Color("e8a838"))
		elif event.keycode == KEY_L:
			var styles: int = $WorldView.SIGNAL_STYLE_NAMES.size()
			$WorldView.signal_style = ($WorldView.signal_style + 1) % styles
			if $Ui.has_method("show_toast"):
				$Ui.show_toast("Lights: %s" % $WorldView.SIGNAL_STYLE_NAMES[$WorldView.signal_style], Color("e8a838"))
		elif event.keycode >= KEY_1 and event.keycode <= KEY_7:
			var idx: int = int(event.keycode - KEY_1)
			$WorldView.signal_style = idx
			if $Ui.has_method("show_toast"):
				$Ui.show_toast("Lights: %s" % $WorldView.SIGNAL_STYLE_NAMES[idx], Color("e8a838"))
		elif event.keycode == KEY_F3:
			if $Ui.has_method("toggle_debug"):
				$Ui.toggle_debug()
		elif event.keycode == KEY_ESCAPE or event.keycode == KEY_P:
			if run.state == Run.State.PLAYING:
				run.pause()
			elif run.state == Run.State.PAUSED:
				run.resume()
			elif run.state == Run.State.PLACING:
				run.cancel_placing()
