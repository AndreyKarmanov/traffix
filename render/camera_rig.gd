extends RefCounted
## Smooth spring-damped camera framing + trauma-based screen shake & hit-stop.

var ppu := 1.0
var offset := Vector2.ZERO
var _cur_bounds := Rect2()
var _target_bounds := Rect2()
var _initialized := false
var _trauma := 0.0
var _shake_time := 0.0
var hit_stop := 0.0
var _rng := RandomNumberGenerator.new()


func _init() -> void:
	_rng.seed = 42


func snap_to(bounds: Rect2) -> void:
	_target_bounds = bounds
	_cur_bounds = bounds
	_initialized = true


func set_target(bounds: Rect2) -> void:
	_target_bounds = bounds
	if not _initialized:
		_cur_bounds = bounds
		_initialized = true


func add_trauma(amount: float) -> void:
	_trauma = minf(1.0, _trauma + amount)


func add_hit_stop(duration: float) -> void:
	hit_stop = maxf(hit_stop, duration)


func update(dt: float, view_rect: Rect2) -> void:
	if not _initialized:
		return
	if hit_stop > 0.0:
		hit_stop = maxf(0.0, hit_stop - dt)
	var k := 1.0 - exp(-5.2 * dt)
	_cur_bounds = Rect2(
		_cur_bounds.position.lerp(_target_bounds.position, k),
		_cur_bounds.size.lerp(_target_bounds.size, k)
	)
	_trauma = maxf(0.0, _trauma - dt * 2.4)
	_shake_time += dt * 42.0
	var sx := 0.0
	var sy := 0.0
	if _trauma > 0.0:
		var mag := _trauma * _trauma * 16.0
		sx = sin(_shake_time * 1.13) * mag + _rng.randf_range(-0.35, 0.35) * mag
		sy = cos(_shake_time * 1.37) * mag + _rng.randf_range(-0.35, 0.35) * mag
	var safe_w := maxf(_cur_bounds.size.x, 1.0)
	var safe_h := maxf(_cur_bounds.size.y, 1.0)
	ppu = minf(view_rect.size.x / safe_w, view_rect.size.y / safe_h)
	offset = view_rect.get_center() - _cur_bounds.get_center() * ppu + Vector2(sx, sy)


func to_screen(world_pos: Vector2) -> Vector2:
	return world_pos * ppu + offset


func screen_to_world(screen_pos: Vector2) -> Vector2:
	return (screen_pos - offset) / maxf(ppu, 0.0001)
