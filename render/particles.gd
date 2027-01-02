extends RefCounted
## Lightweight world-space particle, ripple, shockwave & scorch-mark renderer.

var _particles: Array = [] # {pos, vel, age, life, size, col, shape}
var _rings: Array = [] # {pos, age, life, r0, r1, w, col}
var _scorches: Array = [] # {pos, age, life, r}
var _popups: Array = [] # {pos, text, col, age, life, scale}
var _rng := RandomNumberGenerator.new()


func _init() -> void:
	_rng.seed = 777


func clear() -> void:
	_particles.clear()
	_rings.clear()
	_scorches.clear()
	_popups.clear()


func spawn_tap_ripple(pos: Vector2, col: Color = Color("ffffff")) -> void:
	_rings.append({"pos": pos, "age": 0.0, "life": 0.38, "r0": 2.4, "r1": 7.6, "w": 0.6, "col": col})


func spawn_sparks(pos: Vector2, col: Color, count: int = 10) -> void:
	for i in count:
		var ang := _rng.randf() * TAU
		var spd := _rng.randf_range(5.0, 14.0)
		_particles.append({
			"pos": pos,
			"vel": Vector2.from_angle(ang) * spd,
			"age": 0.0,
			"life": _rng.randf_range(0.32, 0.58),
			"size": _rng.randf_range(0.35, 0.72),
			"col": col,
			"shape": "sq",
		})


func spawn_steam(pos: Vector2) -> void:
	_particles.append({
		"pos": pos + Vector2(_rng.randf_range(-0.6, 0.6), _rng.randf_range(-0.4, 0.4)),
		"vel": Vector2(_rng.randf_range(-1.2, 1.2), -3.2),
		"age": 0.0,
		"life": 0.55,
		"size": _rng.randf_range(0.5, 0.9),
		"col": Color(0.96, 0.96, 0.98, 0.8),
		"shape": "circle",
	})


func spawn_honk_wave(pos: Vector2) -> void:
	_rings.append({"pos": pos + Vector2(0, -1.8), "age": 0.0, "life": 0.45, "r0": 1.0, "r1": 4.2, "w": 0.35, "col": Color("ffd23f")})


func spawn_wait_ring(pos: Vector2, col: Color, urgent_double: bool = false) -> void:
	_rings.append({
		"pos": pos,
		"age": 0.0,
		"life": 0.68 if urgent_double else 0.80,
		"r0": 1.6,
		"r1": 7.4 if urgent_double else 6.0,
		"w": 0.60 if urgent_double else 0.46,
		"col": col,
	})
	if urgent_double:
		_rings.append({
			"pos": pos,
			"age": -0.14,
			"life": 0.60,
			"r0": 1.1,
			"r1": 5.6,
			"w": 0.42,
			"col": col,
		})


func spawn_explosion(pos: Vector2) -> void:
	_scorches.append({"pos": pos, "age": 0.0, "life": 10.0, "r": 2.9})
	_rings.append({"pos": pos, "age": 0.0, "life": 0.55, "r0": 1.0, "r1": 7.6, "w": 0.65, "col": Color("e8834a")})
	_rings.append({"pos": pos, "age": 0.0, "life": 0.28, "r0": 0.7, "r1": 4.2, "w": 1.0, "col": Color("fff4d6")})
	for i in 12:
		var ang := _rng.randf() * TAU
		var spd := _rng.randf_range(4.5, 13.0)
		var col := Color("e8834a") if i % 3 == 0 else (Color("f2c14e") if i % 3 == 1 else Color("5c626e"))
		_particles.append({
			"pos": pos,
			"vel": Vector2.from_angle(ang) * spd,
			"age": 0.0,
			"life": _rng.randf_range(0.38, 0.72),
			"size": _rng.randf_range(0.45, 0.95),
			"col": col,
			"shape": "circle",
		})
	for i in 7:
		var ang := _rng.randf() * TAU
		_particles.append({
			"pos": pos + Vector2.from_angle(ang) * 0.6,
			"vel": Vector2.from_angle(ang) * _rng.randf_range(1.2, 3.5) + Vector2(0, -2.0),
			"age": 0.0,
			"life": _rng.randf_range(0.65, 1.15),
			"size": _rng.randf_range(1.0, 1.9),
			"col": Color(0.55, 0.57, 0.62, 0.52),
			"shape": "circle",
		})


func spawn_expand_burst(pos: Vector2) -> void:
	_rings.append({"pos": pos, "age": 0.0, "life": 0.8, "r0": 2.0, "r1": 16.0, "w": 0.8, "col": Color("6dea7e")})
	spawn_sparks(pos, Color("ffd84a"), 14)


func spawn_popup(pos: Vector2, text: String, col: Color, scale: float = 1.0, life: float = 0.95) -> void:
	_popups.append({"pos": pos, "text": text, "col": col, "age": 0.0, "life": life, "scale": scale})


func active_count() -> int:
	return _particles.size() + _rings.size() + _scorches.size() + _popups.size()


func update(dt: float) -> void:
	if not _particles.is_empty():
		var damp: float = exp(-3.5 * dt)
		var i: int = _particles.size() - 1
		while i >= 0:
			var p: Dictionary = _particles[i]
			var age: float = float(p.age) + dt
			if age >= float(p.life):
				var last: int = _particles.size() - 1
				if i != last:
					_particles[i] = _particles[last]
				_particles.pop_back()
			else:
				p.age = age
				var vel: Vector2 = p.vel
				p.pos = (p.pos as Vector2) + vel * dt
				p.vel = vel * damp
			i -= 1
	if not _rings.is_empty():
		_tick_and_compact(_rings, dt)
	if not _scorches.is_empty():
		_tick_and_compact(_scorches, dt)
	if not _popups.is_empty():
		_tick_and_compact(_popups, dt)


static func _tick_and_compact(arr: Array, dt: float) -> void:
	var i: int = arr.size() - 1
	while i >= 0:
		var item: Dictionary = arr[i]
		var age: float = float(item.age) + dt
		if age >= float(item.life):
			var last: int = arr.size() - 1
			if i != last:
				arr[i] = arr[last]
			arr.pop_back()
		else:
			item.age = age
		i -= 1


func draw_scorches(ci: CanvasItem) -> void:
	for sc in _scorches:
		var k: float = sc.age / sc.life
		var a := 0.42 * (1.0 - k * k)
		ci.draw_circle(sc.pos, sc.r, Color(0.12, 0.12, 0.14, a))
		ci.draw_circle(sc.pos, sc.r * 0.55, Color(0.08, 0.07, 0.08, a * 1.2))


func draw_particles(ci: CanvasItem) -> void:
	for r in _rings:
		if r.age < 0.0:
			continue
		var k: float = r.age / r.life
		var rad: float = lerpf(r.r0, r.r1, 1.0 - pow(1.0 - k, 2.5))
		var col: Color = r.col
		col.a *= 1.0 - k
		ci.draw_arc(r.pos, rad, 0.0, TAU, 32, col, r.w * (1.0 - k * 0.5))
	for p in _particles:
		var k: float = p.age / p.life
		var col: Color = p.col
		col.a *= 1.0 - k * k
		var sz: float = p.size * (1.0 - 0.35 * k)
		if p.shape == "circle":
			ci.draw_circle(p.pos, sz * (1.0 + 0.5 * k), col)
		else:
			ci.draw_rect(Rect2(p.pos - Vector2(sz, sz) * 0.5, Vector2(sz, sz)), col)


func draw_popups(ci: CanvasItem, font: Font, offset: Vector2, ppu: float, ink: Color) -> void:
	for pop in _popups:
		var k: float = pop.age / pop.life
		var pos: Vector2 = pop.pos + Vector2(0, -2.5 - 5.2 * (1.0 - pow(1.0 - k, 2.0)))
		var col: Color = pop.col
		col.a = 1.0 - k * k
		var bounce := 1.0 + (0.28 * sin(minf(k * 6.0, 1.0) * PI) if k < 0.25 else 0.0)
		var size := maxi(10, int(2.6 * pop.scale * bounce * ppu))
		var p: Vector2 = offset + pos * ppu
		ci.draw_set_transform(p, 0.0, Vector2.ONE)
		ci.draw_string_outline(font, Vector2(-130, 0), pop.text, HORIZONTAL_ALIGNMENT_CENTER, 260, size, maxi(2, int(size * 0.22)), Color(ink, col.a))
		ci.draw_string(font, Vector2(-130, 0), pop.text, HORIZONTAL_ALIGNMENT_CENTER, 260, size, col)
	ci.draw_set_transform(offset, 0.0, Vector2(ppu, ppu))
