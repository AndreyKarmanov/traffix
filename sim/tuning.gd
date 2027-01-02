extends RefCounted
## Tuning values. Defaults here are overridden by data/tuning.json or a dictionary.

const PATH := "res://data/tuning.json"

var car_speed := 6.0
var car_length := 3.4
var car_spacing := 5.2 # min distance between car fronts in one lane
var box_size := 6.0 # intersection box width; roads are this wide, lanes half
var stop_offset := 0.90 # distance before intersection box edge where cars stop behind a light/gate
var accel := 14.0 # speed units per second a car gains pulling away
var decel := 20.0 # speed units per second squared for smooth kinematic braking
var patience_decay := 0.4 # share of red_light_limit lost by the late game
var patience_ramp := 300.0 # seconds to reach it
var close_call_share := 0.7 # a car released after waiting this much of its limit is a close call
var spawn_interval := 2.0
var red_light_limit := 8.0
var clearance_time := 0.25 # all-red time between greens
var lives := 3
var max_backlog := 4 # waiting spawn requests per spawn point before overflow
var house_residents := 20 # default when a map doesn't say
var deliveries_per_upgrade := 2 # truck deliveries per house level-up (Lv1 -> Lv2 -> Lv3 Hub)
var dwell_time := 1.6 # a delivery truck's stop at a house
var truck_continue_chance := 0.5 # chance a truck visits one more house
var stop_pause := 0.4 # a stop sign makes cars wait this long
var extra_life_cap := 5
var auto_light_interval := 6.0 # timer-light upgrade
var box_boost := 1.7 # fast-intersection upgrade: box speed multiplier
var patience_bonus := 5.0 # patience upgrade: extra seconds before exploding
var fast_road_mult := 1.5
var flow_start_interval := 2.0 # seconds between spawns at the start of a run
var flow_min_interval := 0.6
var late_start := 200.0 # after this many seconds the pace keeps climbing past the minimum
var late_ramp := 250.0
var flow_ramp := 110.0 # seconds for the pace to close ~63% of the gap to the minimum
var lull_period := 55.0
var lull_length := 7.0
var lull_mult := 4.0 # spawn interval multiplier during a lull
var through_share := 0.15 # share of traffic that just passes through
var hazard_start := 40.0
var hazard_min_gap := 12.0
var hazard_max_gap := 30.0
var max_hazards := 2
var hazard_ramp := 90.0 # seconds per extra simultaneous hazard
var emergency_start := 60.0
var emergency_gap := 40.0 # seconds between ambulances at first
var emergency_min_gap := 18.0
var ambulance_slack := 12.0 # seconds on top of the driving time before an ambulance is lost
var ambulance_margin := 1.5 # multiplies the driving time
var wear_cars := {"stop_sign": 36, "roundabout": 60, "timer_light": 36}
var road_min_length := 18.0
var road_max_length := 70.0
var stub_length := 30.0
var crash_taps := 2
var construction_taps := 3
var hazards_enabled := false # v2 disables RNG crash/roadworks tap-spam by default
var combo_window := 6.0
var combo_max := 8
var green_wave_delay := 1.1
var convoy_interval := 32.0
var surge_interval := 28.0
## Car kinds picked by weight: speed multiplies car_speed, length multiplies car_length.
## A "delivery" kind visits houses before leaving.
var car_types: Array = [{"id": "car", "weight": 1, "speed": 1.0, "length": 1.0}]


## Distance from a road's centre line to a house centre.
func house_offset() -> float:
	return box_size / 4.0 + 3.4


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
