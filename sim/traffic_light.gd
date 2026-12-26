extends RefCounted
## One light per intersection. A phase is a set of arm indices that are green
## together. Tapping advances to the next phase, with an all-red clearance gap.

enum State { GREEN, CLEARING }

var phases: Array = [[0]]
var state := State.GREEN
var current := 0 # phase that is (or was just) green
var target := 0
var clearance_time := 0.5
var _timer := 0.0


func _init(p_clearance_time: float = 0.5, p_phases: Array = [[0]], p_start: int = 0) -> void:
	clearance_time = p_clearance_time
	phases = p_phases
	current = p_start
	target = p_start


func is_green(arm: int) -> bool:
	return state == State.GREEN and phases[current].has(arm)


func is_tappable() -> bool:
	return phases.size() > 1


func tap() -> void:
	if not is_tappable():
		return
	target = (target + 1) % phases.size()
	if state == State.GREEN:
		if target != current:
			state = State.CLEARING
			_timer = clearance_time
	elif target == current:
		state = State.GREEN # tapped back before the switch completed


func tick(dt: float, box_empty: bool = true) -> void:
	if state != State.CLEARING:
		return
	_timer = maxf(0.0, _timer - dt)
	if _timer <= 0.0 and box_empty:
		current = target
		state = State.GREEN
