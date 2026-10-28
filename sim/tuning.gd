extends RefCounted
## Tuning values. Defaults here are overridden by data/tuning.json or a dictionary.

const PATH := "res://data/tuning.json"

var car_speed := 6.0
var car_length := 2.6
var car_spacing := 3.0 # min distance between car fronts in one lane
var box_size := 6.0 # intersection box width; roads are this wide, lanes half
var spawn_interval := 2.0
var red_light_limit := 8.0
var clearance_time := 0.5 # all-red time between greens
var lives := 3
var max_backlog := 4 # waiting spawn requests per spawn point before overflow
var house_residents := 20 # default when a map doesn't say


static func from_dict(d: Dictionary):
	var t = load("res://sim/tuning.gd").new()
	for key in d:
		if key in t:
			t.set(key, d[key])
	return t


static func load_default():
	var f := FileAccess.open(PATH, FileAccess.READ)
	if f == null:
		return from_dict({})
	var parsed = JSON.parse_string(f.get_as_text())
	return from_dict(parsed if parsed is Dictionary else {})
