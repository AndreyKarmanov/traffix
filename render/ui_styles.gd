extends RefCounted
## Minimalist Mini Motorways-inspired UI style renderer for Traffix v2.
## Draws 5 distinct paradigms across all 7 game states while keeping
## ui_view.gd's BASELINE style untouched and updating exact hit-test rects.

const Run = preload("res://sim/run.gd")

const GRASS := Color("e6ecdb")
const INK := Color("2b2f38")
const MUTED_INK := Color("5e6776")
const CREAM := Color("faf7f0")
const HAIRLINE := Color("2b2f38", 0.14)
const MINT := Color("34b87a")
const MINT_DARK := Color("228a58")
const GOLD := Color("e8a838")
const CORAL := Color("e05a4f")
const HEART := Color("e6556b")
const AMB_BLUE := Color("3d8bff")


# --- Main Dispatcher ----------------------------------------------------------

static func draw(ui, s: Vector2, style: int) -> void:
	var run = ui.run
	if run == null:
		return
	match run.state:
		Run.State.TITLE:
			_draw_title(ui, s, style)
		Run.State.OVER:
			_draw_over(ui, s, style)
		Run.State.PAUSED:
			if style != 5:
				_draw_hud(ui, s, style)
			_draw_pause(ui, s, style)
		Run.State.DRAFTING:
			if style != 5:
				_draw_hud(ui, s, style)
			_draw_draft(ui, s, style)
		Run.State.PLACING:
			if style != 4: # TICKER_RIBBON morphs its single top strip in-place
				_draw_hud(ui, s, style)
			_draw_placing(ui, s, style)
		_:
			_draw_hud(ui, s, style)
			if run.state == Run.State.EXPANDING:
				_draw_expand_pill(ui, s, style)
			elif ui._toast_timer > 0.0:
				_draw_toast(ui, s, style)


# --- Shared Data Helpers ------------------------------------------------------

static func _place_hint(kind: String) -> String:
	if kind == "intersection":
		return "Tap junction"
	elif kind == "road":
		return "Tap road"
	return "Tap + spot"


static func _format_time(t: float) -> String:
	var sec: int = maxi(int(t), 0)
	return "%d:%02d" % [sec / 60, sec % 60]


# --- Vector Primitive Helpers -------------------------------------------------

static func _shadow_rrect(ui, r: Rect2, radius: float, bg: Color, border_col: Color = Color(0, 0, 0, 0), border_w: float = 0.0, shadow_a: float = 0.14, shadow_off: float = 3.0) -> void:
	if shadow_a > 0.0:
		ui._rrect(Rect2(r.position + Vector2(0.0, shadow_off), r.size), Color(0.11, 0.14, 0.16, shadow_a), radius)
	ui._rrect(r, bg, radius, border_col, border_w)


static func _shadow_circle(ui, c: Vector2, rad: float, bg: Color, border_col: Color = Color(0, 0, 0, 0), border_w: float = 0.0, shadow_a: float = 0.15) -> void:
	if shadow_a > 0.0:
		ui.draw_circle(c + Vector2(0.0, 2.5), rad, Color(0.11, 0.14, 0.16, shadow_a))
	ui.draw_circle(c, rad, bg)
	if border_w > 0.0:
		ui.draw_arc(c, rad, 0.0, TAU, 32, border_col, border_w, true)


static func _halo_text_b(ui, t: String, pos: Vector2, width: float, size: int, col: Color, align: int = HORIZONTAL_ALIGNMENT_LEFT, halo: Color = GRASS) -> void:
	ui.draw_string_outline(ui._font_bold, pos, t, align, width, size, maxi(4, int(size * 0.14)), Color(halo, 0.96))
	ui.draw_string(ui._font_bold, pos, t, align, width, size, col)


static func _halo_text_m(ui, t: String, pos: Vector2, width: float, size: int, col: Color, align: int = HORIZONTAL_ALIGNMENT_LEFT, halo: Color = GRASS) -> void:
	ui.draw_string_outline(ui._font_med, pos, t, align, width, size, 3, Color(halo, 0.88))
	ui.draw_string(ui._font_med, pos, t, align, width, size, col)


static func _draw_hearts(ui, start: Vector2, step_x: float, r: float, lives: int, maxl: int, empty_col: Color, halo: bool = false) -> void:
	for i in maxl:
		var hc := Vector2(start.x + float(i) * step_x, start.y)
		if halo:
			ui._heart(hc, r + 2.2, Color(CREAM, 0.90))
		ui._heart(hc, r, HEART if i < lives else empty_col)


static func _draw_pause_bars(ui, c: Vector2, h: float, col: Color, w: float = 4.2, gap: float = 5.0) -> void:
	ui.draw_rect(Rect2(c.x - gap * 0.5 - w, c.y - h * 0.5, w, h), col)
	ui.draw_rect(Rect2(c.x + gap * 0.5, c.y - h * 0.5, w, h), col)


static func _draw_close_x(ui, c: Vector2, r: float, col: Color, thick: float = 2.6) -> void:
	ui.draw_line(c + Vector2(-r, -r), c + Vector2(r, r), col, thick, true)
	ui.draw_line(c + Vector2(r, -r), c + Vector2(-r, r), col, thick, true)


static func _draw_play_tri(ui, c: Vector2, r: float, col: Color) -> void:
	var pts := PackedVector2Array([
		c + Vector2(-r * 0.58, -r * 0.85),
		c + Vector2(r * 0.90, 0.0),
		c + Vector2(-r * 0.58, r * 0.85),
	])
	ui.draw_colored_polygon(pts, col)


static func _draw_triad(ui, c: Vector2, r: float, gap: float, pill: bool = false) -> void:
	if pill:
		var pw: float = gap * 2.0 + r * 3.8
		var ph: float = r * 3.0
		_shadow_rrect(ui, Rect2(c.x - pw * 0.5, c.y - ph * 0.5, pw, ph), ph * 0.5, INK, Color(0, 0, 0, 0), 0.0, 0.16, 2.0)
	ui.draw_circle(Vector2(c.x - gap, c.y), r, CORAL)
	ui.draw_circle(c, r, GOLD)
	ui.draw_circle(Vector2(c.x + gap, c.y), r, MINT)


static func _draw_tricolor_rule(ui, cx: float, y: float, w: float, h: float = 4.0) -> void:
	var seg: float = w / 3.0
	var x0: float = cx - w * 0.5
	ui.draw_rect(Rect2(x0, y, seg, h), CORAL)
	ui.draw_rect(Rect2(x0 + seg, y, seg, h), GOLD)
	ui.draw_rect(Rect2(x0 + seg * 2.0, y, seg, h), MINT)


static func _draw_car_glyph(ui, c: Vector2, sz: float, col: Color) -> void:
	# Minimal top-down capsule car icon matching Traffix vehicles
	ui._rrect(Rect2(c.x - sz * 0.62, c.y - sz * 0.92, sz * 1.24, sz * 1.84), col, sz * 0.48)
	ui._rrect(Rect2(c.x - sz * 0.40, c.y - sz * 0.36, sz * 0.80, sz * 0.64), CREAM, sz * 0.20)


static func _draw_med_cross(ui, c: Vector2, r: float, col: Color) -> void:
	var t: float = r * 0.58
	ui.draw_rect(Rect2(c.x - t * 0.5, c.y - r, t, r * 2.0), col)
	ui.draw_rect(Rect2(c.x - r, c.y - t * 0.5, r * 2.0, t), col)


static func _draw_wave_dial(ui, c: Vector2, r: float, wk: float, wave: int, bg: Color = CREAM, track_col: Color = Color("2b2f38", 0.14), arc_col: Color = GOLD, txt_col: Color = INK, shadow_a: float = 0.14) -> void:
	_shadow_circle(ui, c, r, bg, Color(0, 0, 0, 0), 0.0, shadow_a)
	var arc_r: float = r - 4.2
	ui.draw_arc(c, arc_r, 0.0, TAU, 36, track_col, 3.6, true)
	if wk > 0.01:
		var end_a: float = -PI * 0.5 + TAU * clampf(wk, 0.0, 1.0)
		ui.draw_arc(c, arc_r, -PI * 0.5, end_a, 36, arc_col, 3.8, true)
	var label: String = "W%d" % wave
	ui._text_b(label, Vector2(c.x - r, c.y + 4.5), r * 2.0, 12, txt_col, HORIZONTAL_ALIGNMENT_CENTER)


static func _draw_sound_icon(ui, c: Vector2, r: float, col: Color, muted: bool) -> void:
	var body := PackedVector2Array([
		c + Vector2(-r * 0.72, -r * 0.34),
		c + Vector2(-r * 0.25, -r * 0.34),
		c + Vector2(r * 0.28, -r * 0.78),
		c + Vector2(r * 0.28, r * 0.78),
		c + Vector2(-r * 0.25, r * 0.34),
		c + Vector2(-r * 0.72, r * 0.34),
	])
	ui.draw_colored_polygon(body, col)
	if muted:
		ui.draw_line(c + Vector2(r * 0.50, -r * 0.32), c + Vector2(r * 0.98, r * 0.32), CORAL, 2.4, true)
		ui.draw_line(c + Vector2(r * 0.98, -r * 0.32), c + Vector2(r * 0.50, r * 0.32), CORAL, 2.4, true)
	else:
		ui.draw_arc(c + Vector2(r * 0.30, 0.0), r * 0.36, -0.8, 0.8, 10, col, 2.0, true)
		ui.draw_arc(c + Vector2(r * 0.30, 0.0), r * 0.66, -0.8, 0.8, 12, col, 2.0, true)


static func _draw_haptics_icon(ui, c: Vector2, r: float, col: Color, off: bool) -> void:
	ui._rrect(Rect2(c.x - r * 0.36, c.y - r * 0.66, r * 0.72, r * 1.32), col, 2.5)
	ui._rrect(Rect2(c.x - r * 0.22, c.y - r * 0.46, r * 0.44, r * 0.84), CREAM, 1.0)
	if off:
		ui.draw_line(c + Vector2(-r * 0.65, -r * 0.55), c + Vector2(r * 0.65, r * 0.55), CORAL, 2.4, true)
	else:
		ui.draw_line(c + Vector2(-r * 0.65, -r * 0.35), c + Vector2(-r * 0.65, r * 0.35), col, 2.2, true)
		ui.draw_line(c + Vector2(r * 0.65, -r * 0.35), c + Vector2(r * 0.65, r * 0.35), col, 2.2, true)


static func _draw_restart_icon(ui, c: Vector2, r: float, col: Color) -> void:
	ui.draw_arc(c, r * 0.68, -2.4, 2.3, 20, col, 2.5, true)
	var tip: Vector2 = c + Vector2.from_angle(-2.4) * (r * 0.68)
	var arrow := PackedVector2Array([
		tip + Vector2(-2.0, -4.5),
		tip + Vector2(-3.0, 4.5),
		tip + Vector2(5.5, 1.5),
	])
	ui.draw_colored_polygon(arrow, col)


static func _draw_home_icon(ui, c: Vector2, r: float, col: Color) -> void:
	var roof := PackedVector2Array([
		c + Vector2(0.0, -r * 0.82),
		c + Vector2(r * 0.88, -r * 0.05),
		c + Vector2(-r * 0.88, -r * 0.05),
	])
	ui.draw_colored_polygon(roof, col)
	ui.draw_rect(Rect2(c.x - r * 0.56, c.y - r * 0.06, r * 1.12, r * 0.82), col)
	ui.draw_rect(Rect2(c.x - r * 0.16, c.y + r * 0.28, r * 0.32, r * 0.48), CREAM)


static func _draw_amb_pill(ui, cx: float, y: float, amb, clock: float, style: int) -> void:
	var k: float = clampf(amb.deadline / maxf(amb.deadline_max, 0.1), 0.0, 1.0)
	var late: bool = k < 0.32
	var secs: int = ceili(maxf(amb.deadline, 0.0))
	var acol: Color = AMB_BLUE if not late else (Color("ff3b30") if fmod(clock, 0.35) < 0.18 else Color("ff7a70"))
	if style == 3:
		# Hairline editorial ambulance indicator with soft meadow backing
		var hw: float = 112.0
		ui._rrect(Rect2(cx - hw * 0.5 - 6.0, y + 17.0, hw + 12.0, 9.5), Color(GRASS, 0.92), 4.5)
		ui.draw_rect(Rect2(cx - hw * 0.5, y + 20.0, hw, 3.5), Color(INK, 0.20))
		ui.draw_rect(Rect2(cx - hw * 0.5, y + 20.0, maxf(8.0, hw * k), 3.5), acol)
		_halo_text_b(ui, "+ %ds" % secs, Vector2(cx - 56.0, y + 15.0), 112.0, 12, acol, HORIZONTAL_ALIGNMENT_CENTER)
		return
	var pw: float = 104.0
	var ph: float = 28.0
	var r := Rect2(cx - pw * 0.5, y, pw, ph)
	_shadow_rrect(ui, r, ph * 0.5, CREAM, acol, 1.6, 0.16, 2.0)
	var fill_w: float = maxf(24.0, (pw - 4.0) * k)
	ui._rrect(Rect2(r.position.x + 2.0, r.position.y + 2.0, fill_w, ph - 4.0), Color(acol, 0.24), (ph - 4.0) * 0.5)
	_draw_med_cross(ui, Vector2(r.position.x + 17.0, r.position.y + ph * 0.5), 5.8, acol)
	ui._text_b("%ds" % secs, Vector2(r.position.x + 28.0, r.position.y + 19.0), pw - 36.0, 13, INK, HORIZONTAL_ALIGNMENT_CENTER)


static func _draw_light_sparkline(ui, r: Rect2, border: bool = true) -> void:
	if border:
		ui._rrect(r, Color(INK, 0.04), 12.0, HAIRLINE, 1.0)
	ui._text_m("TRAFFIC", r.position + Vector2(10.0, 18.0), 120.0, 10, MUTED_INK)
	var h: Array = ui.run.world.history
	if h.size() < 2:
		return
	var peak: float = 1.0
	for e in h:
		peak = maxf(peak, float(e[1]))
	var t_end: float = maxf(float(h.back()[0]), 0.1)
	var pts := PackedVector2Array()
	var x0: float = r.position.x + 8.0
	var y_bot: float = r.end.y - 6.0
	var plot_w: float = maxf(r.size.x - 16.0, 10.0)
	var plot_h: float = maxf(r.size.y - 30.0, 10.0)
	pts.append(Vector2(x0, y_bot))
	for e in h:
		var px: float = x0 + plot_w * float(e[0]) / t_end
		var py: float = y_bot - plot_h * float(e[1]) / peak
		pts.append(Vector2(px, py))
	pts.append(Vector2(r.end.x - 8.0, y_bot))
	ui.draw_colored_polygon(pts, Color(GOLD, 0.24))
	ui.draw_polyline(pts.slice(1, pts.size() - 1), GOLD, 2.5, true)
	ui._text_b("peak %d" % int(peak), Vector2(r.end.x - 84.0, r.position.y + 18.0), 74.0, 10, GOLD, HORIZONTAL_ALIGNMENT_RIGHT)


static func _draw_wrapped_center(ui, font: Font, text: String, cx: float, y: float, max_w: float, size: int, line_h: float, col: Color) -> void:
	var words: PackedStringArray = text.split(" ")
	var lines: Array = []
	var cur: String = ""
	for w in words:
		var test: String = w if cur == "" else (cur + " " + w)
		var tw: float = font.get_string_size(test, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		if tw > max_w and cur != "":
			lines.append(cur)
			cur = w
		else:
			cur = test
	if cur != "":
		lines.append(cur)
	for i in lines.size():
		ui.draw_string(font, Vector2(cx - max_w * 0.5, y + float(i) * line_h), str(lines[i]), HORIZONTAL_ALIGNMENT_CENTER, max_w, size, col)


static func _draw_expand_pill(ui, s: Vector2, style: int) -> void:
	var top_y: float = ui._safe_top + (58.0 if style == 4 else (76.0 if style == 5 else 68.0))
	var r := Rect2(s.x * 0.5 - 92.0, top_y, 184.0, 34.0)
	_shadow_rrect(ui, r, 17.0, MINT, Color(0, 0, 0, 0), 0.0, 0.18, 2.0)
	ui._text_b("TOWN GREW", Vector2(r.position.x, r.position.y + 22.0), r.size.x, 14, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)


static func _draw_toast(ui, s: Vector2, style: int) -> void:
	var a: float = clampf(ui._toast_timer / 0.45, 0.0, 1.0)
	var w: float = clampf(ui._toast_msg.length() * 9.0 + 34.0, 150.0, s.x - 48.0)
	var top_y: float = ui._safe_top + (58.0 if style == 4 else 68.0)
	var r := Rect2(s.x * 0.5 - w * 0.5, top_y, w, 32.0)
	var bg := Color(CREAM, 0.94 * a)
	var bc := Color(ui._toast_col, 0.90 * a)
	ui._rrect(r, bg, 16.0, bc, 1.5)
	ui._text_b(ui._toast_msg, Vector2(r.position.x, r.position.y + 21.0), r.size.x, 13, Color(INK, a), HORIZONTAL_ALIGNMENT_CENTER)


static func _draw_first_hint(ui, s: Vector2, y: float, label: String, col: Color = INK) -> void:
	var w: float = clampf(label.length() * 8.2 + 34.0, 124.0, s.x - 64.0)
	var r := Rect2(s.x * 0.5 - w * 0.5, y, w, 30.0)
	_shadow_rrect(ui, r, 15.0, Color(CREAM, 0.92), HAIRLINE, 1.0, 0.12, 2.0)
	ui._text_m(label, Vector2(r.position.x, r.position.y + 20.0), r.size.x, 13, col, HORIZONTAL_ALIGNMENT_CENTER)


# --- TITLE SCREENS ------------------------------------------------------------

static func _draw_title(ui, s: Vector2, style: int) -> void:
	var cx: float = s.x * 0.5
	var top: float = ui._safe_top
	var bot: float = ui._safe_bottom
	var pw: float = minf(s.x - 108.0, 268.0)
	var ph: float = 64.0
	var play_bg: Color = INK if style == 3 else MINT
	var play_shadow: Color = Color(0.10, 0.12, 0.15, 0.28) if style == 3 else Color(0.12, 0.44, 0.29, 0.36)

	match style:
		1: # MOTORWAY_DIAL
			_draw_triad(ui, Vector2(cx, top + 92.0), 8.0, 24.0, true)
			_halo_text_b(ui, "TRAFFIX", Vector2(0.0, top + 174.0), s.x, 62, INK, HORIZONTAL_ALIGNMENT_CENTER)
			if ui._best > 0:
				var br := Rect2(cx - 68.0, s.y - bot - 182.0, 136.0, 34.0)
				_shadow_rrect(ui, br, 17.0, CREAM, HAIRLINE, 1.0, 0.12, 2.0)
				ui._text_b("BEST  %d" % ui._best, Vector2(br.position.x, br.position.y + 23.0), br.size.x, 14, MUTED_INK, HORIZONTAL_ALIGNMENT_CENTER)
			ui._play_btn = Rect2(cx - pw * 0.5, s.y - bot - 130.0, pw, ph)
			_draw_play_pill(ui, ui._play_btn, play_bg, play_shadow, true)

		2: # FLOATING_ISLANDS
			var cw: float = minf(s.x - 68.0, 340.0)
			var card := Rect2(cx - cw * 0.5, top + 76.0, cw, 152.0)
			_shadow_rrect(ui, card, 28.0, Color(CREAM, 0.96), HAIRLINE, 1.0, 0.16, 4.0)
			_draw_triad(ui, Vector2(cx, card.position.y + 34.0), 7.5, 22.0, false)
			ui._text_b("TRAFFIX", Vector2(card.position.x, card.position.y + 104.0), card.size.x, 54, INK, HORIZONTAL_ALIGNMENT_CENTER)
			ui._text_m("keep the little town flowing", Vector2(card.position.x, card.position.y + 132.0), card.size.x, 14, MUTED_INK, HORIZONTAL_ALIGNMENT_CENTER)
			if ui._best > 0:
				var br := Rect2(cx - 68.0, s.y - bot - 182.0, 136.0, 34.0)
				_shadow_rrect(ui, br, 17.0, CREAM, HAIRLINE, 1.0, 0.14, 2.0)
				ui._text_b("BEST  %d" % ui._best, Vector2(br.position.x, br.position.y + 23.0), br.size.x, 14, INK, HORIZONTAL_ALIGNMENT_CENTER)
			ui._play_btn = Rect2(cx - pw * 0.5, s.y - bot - 130.0, pw, ph)
			_draw_play_pill(ui, ui._play_btn, play_bg, play_shadow, true)

		3: # INK_TYPOGRAPHIC
			_halo_text_b(ui, "TRAFFIX", Vector2(0.0, top + 160.0), s.x, 66, INK, HORIZONTAL_ALIGNMENT_CENTER)
			_draw_tricolor_rule(ui, cx, top + 174.0, 196.0, 5.0)
			if ui._best > 0:
				_halo_text_b(ui, "BEST   %d" % ui._best, Vector2(0.0, s.y - bot - 158.0), s.x, 15, INK, HORIZONTAL_ALIGNMENT_CENTER)
			ui._play_btn = Rect2(cx - pw * 0.5, s.y - bot - 130.0, pw, ph)
			_draw_play_pill(ui, ui._play_btn, play_bg, play_shadow, true)

		4: # TICKER_RIBBON
			var strip_h: float = 46.0 + top
			ui.draw_rect(Rect2(0.0, 0.0, s.x, strip_h), Color(CREAM, 0.94))
			ui.draw_rect(Rect2(0.0, strip_h - 1.5, s.x, 1.5), HAIRLINE)
			_draw_triad(ui, Vector2(46.0, top + 23.0), 6.0, 18.0, false)
			if ui._best > 0:
				ui._text_b("BEST  %d" % ui._best, Vector2(s.x - 160.0, top + 28.0), 142.0, 14, MUTED_INK, HORIZONTAL_ALIGNMENT_RIGHT)
			_halo_text_b(ui, "TRAFFIX", Vector2(0.0, strip_h + 96.0), s.x, 58, INK, HORIZONTAL_ALIGNMENT_CENTER)
			ui._play_btn = Rect2(cx - pw * 0.5, s.y - bot - 120.0, pw, ph)
			_draw_play_pill(ui, ui._play_btn, play_bg, play_shadow, true)

		5: # THUMB_DOCK
			_draw_triad(ui, Vector2(cx, top + 90.0), 7.5, 22.0, false)
			_halo_text_b(ui, "TRAFFIX", Vector2(0.0, top + 162.0), s.x, 58, INK, HORIZONTAL_ALIGNMENT_CENTER)
			var dw: float = minf(s.x - 40.0, 380.0)
			var deck := Rect2(cx - dw * 0.5, s.y - bot - 138.0, dw, 110.0)
			_shadow_rrect(ui, deck, 28.0, Color(CREAM, 0.95), HAIRLINE, 1.0, 0.16, 4.0)
			if ui._best > 0:
				ui._text_b("BEST  %d" % ui._best, Vector2(deck.position.x, deck.position.y + 26.0), deck.size.x, 13, MUTED_INK, HORIZONTAL_ALIGNMENT_CENTER)
				ui._play_btn = Rect2(deck.position.x + 18.0, deck.position.y + 38.0, deck.size.x - 36.0, 56.0)
			else:
				ui._play_btn = Rect2(deck.position.x + 18.0, deck.position.y + 27.0, deck.size.x - 36.0, 56.0)
			_draw_play_pill(ui, ui._play_btn, MINT, play_shadow, true)


static func _draw_play_pill(ui, r: Rect2, bg: Color, shadow_col: Color, with_icon: bool) -> void:
	var pulse: float = 1.0 + 0.014 * sin(ui._clock * 3.8)
	var pr: Rect2 = r.grow((pulse - 1.0) * 18.0)
	ui._rrect(Rect2(pr.position + Vector2(0.0, 4.0), pr.size), shadow_col, pr.size.y * 0.5)
	ui._rrect(pr, bg, pr.size.y * 0.5)
	var cx: float = pr.get_center().x
	var cy: float = pr.get_center().y
	if with_icon:
		_draw_play_tri(ui, Vector2(cx - 46.0, cy), 10.0, Color.WHITE)
		ui._text_b("PLAY", Vector2(pr.position.x + 16.0, cy + 9.5), pr.size.x - 16.0, 26, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	else:
		ui._text_b("PLAY", Vector2(pr.position.x, cy + 9.5), pr.size.x, 26, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)


# --- PLAYING HUD --------------------------------------------------------------

static func _draw_hud(ui, s: Vector2, style: int) -> void:
	var wld = ui.run.world
	var score: int = wld.score()
	var combo: int = wld.combo
	var ck: float = clampf(wld.combo_timer / maxf(wld.tuning.combo_window, 0.1), 0.0, 1.0)
	var lives: int = wld.lives
	var maxl: int = maxi(lives, wld.tuning.lives)
	var wk: float = ui.run.wave_progress()
	var wave: int = ui.run.wave
	var amb = null
	for car in wld._ambulances:
		if amb == null or car.deadline < amb.deadline:
			amb = car
	var cx: float = s.x * 0.5
	var top: float = ui._safe_top
	var bot: float = ui._safe_bottom
	var sc_col: Color = GOLD if ui._bump > 0.0 else INK

	match style:
		1: # MOTORWAY_DIAL
			# Top-left: circular cream Pause + crisp hearts
			ui._pause_btn = Rect2(14.0, top + 14.0, 38.0, 38.0)
			_shadow_circle(ui, ui._pause_btn.get_center(), 19.0, Color(CREAM, 0.94), HAIRLINE, 1.0, 0.14)
			_draw_pause_bars(ui, ui._pause_btn.get_center(), 14.0, INK, 3.8, 4.5)
			_draw_hearts(ui, Vector2(70.0, top + 33.0), 21.0, 7.6, lives, maxl, Color(INK, 0.22), true)

			# Top-right: bold score + circular Wave Clock Dial
			var dial_c := Vector2(s.x - 36.0, top + 34.0)
			_draw_wave_dial(ui, dial_c, 22.0, wk, wave)
			var sc_size: int = 34 + int(6.0 * ui._bump)
			_halo_text_b(ui, str(score), Vector2(s.x - 208.0, top + 45.0), 140.0, sc_size, sc_col, HORIZONTAL_ALIGNMENT_RIGHT)
			if combo > 1:
				var ccol: Color = GOLD if combo < 5 else CORAL
				var pill := Rect2(s.x - 114.0, top + 52.0, 48.0, 20.0)
				_shadow_rrect(ui, pill, 10.0, ccol, Color(0, 0, 0, 0), 0.0, 0.14, 1.5)
				ui._text_b("x%d" % combo, Vector2(pill.position.x, pill.position.y + 15.0), pill.size.x, 12, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
				ui.draw_rect(Rect2(s.x - 160.0, top + 60.0, 40.0 * ck, 3.5), ccol)
			if amb != null:
				_draw_amb_pill(ui, cx, top + 19.0, amb, ui._clock, style)
			if ui.run.state == Run.State.PLAYING and not ui.run._first_tap_done and wave == 1:
				_draw_first_hint(ui, s, s.y - bot - 54.0, "Tap lights to direct traffic")

		2: # FLOATING_ISLANDS
			# Top-left warm cream capsule: score + inline combo + wave tag + inset progress hairline
			var left_w: float = 132.0 if combo <= 1 else 182.0
			var lcap := Rect2(14.0, top + 12.0, left_w, 46.0)
			_shadow_rrect(ui, lcap, 23.0, Color(CREAM, 0.96), HAIRLINE, 1.0, 0.14, 2.5)
			var sc_size2: int = 28 + int(5.0 * ui._bump)
			ui._text_b(str(score), Vector2(lcap.position.x + 16.0, lcap.position.y + 30.0), 82.0, sc_size2, sc_col)
			if combo > 1:
				var ccol2: Color = GOLD if combo < 5 else CORAL
				var cpill := Rect2(lcap.position.x + 84.0, lcap.position.y + 12.0, 44.0, 20.0)
				ui._rrect(cpill, ccol2, 10.0)
				ui._text_b("x%d" % combo, Vector2(cpill.position.x, cpill.position.y + 14.5), cpill.size.x, 12, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
				ui.draw_rect(Rect2(lcap.position.x + 86.0, lcap.position.y + 35.0, 40.0 * ck, 2.5), ccol2)
			ui._text_b("W%d" % wave, Vector2(lcap.end.x - 42.0, lcap.position.y + 27.0), 30.0, 12, MUTED_INK, HORIZONTAL_ALIGNMENT_RIGHT)
			# Inset bottom wave progress hairline
			var bar_x: float = lcap.position.x + 20.0
			var bar_w: float = lcap.size.x - 40.0
			ui.draw_rect(Rect2(bar_x, lcap.end.y - 6.0, bar_w, 3.0), Color(INK, 0.10))
			if wk > 0.01:
				ui.draw_rect(Rect2(bar_x, lcap.end.y - 6.0, maxf(6.0, bar_w * wk), 3.0), GOLD)

			# Top-right unified capsule: hearts + divider + pause
			var rw: float = float(maxi(maxl, 3)) * 22.0 + 54.0
			var rcap := Rect2(s.x - 14.0 - rw, top + 12.0, rw, 46.0)
			_shadow_rrect(ui, rcap, 23.0, Color(CREAM, 0.96), HAIRLINE, 1.0, 0.14, 2.5)
			_draw_hearts(ui, Vector2(rcap.position.x + 21.0, rcap.get_center().y), 21.0, 7.2, lives, maxl, Color(INK, 0.16), false)
			var div_x: float = rcap.end.x - 44.0
			ui.draw_line(Vector2(div_x, rcap.position.y + 12.0), Vector2(div_x, rcap.end.y - 12.0), HAIRLINE, 1.2)
			ui._pause_btn = Rect2(div_x, rcap.position.y, 44.0, 46.0)
			_draw_pause_bars(ui, ui._pause_btn.get_center(), 14.0, INK, 3.8, 4.5)

			if amb != null:
				_draw_amb_pill(ui, cx, top + 64.0 if left_w > 150.0 else top + 21.0, amb, ui._clock, style)
			if ui.run.state == Run.State.PLAYING and not ui.run._first_tap_done and wave == 1:
				_draw_first_hint(ui, s, s.y - bot - 54.0, "Tap lights to direct traffic")

		3: # INK_TYPOGRAPHIC
			# Zero containers! Direct typography with soft meadow halo
			var sc_size3: int = 38 + int(7.0 * ui._bump)
			_halo_text_b(ui, str(score), Vector2(18.0, top + 46.0), 140.0, sc_size3, sc_col)
			if combo > 1:
				var ccol3: Color = GOLD if combo < 5 else CORAL
				_halo_text_b(ui, "x%d" % combo, Vector2(18.0, top + 66.0), 60.0, 14, ccol3)
				ui.draw_rect(Rect2(58.0, top + 60.0, 42.0 * ck, 3.0), ccol3)

			if amb != null:
				_draw_amb_pill(ui, cx, top + 18.0, amb, ui._clock, style)
			else:
				_halo_text_b(ui, "W%d" % wave, Vector2(cx - 40.0, top + 28.0), 80.0, 12, INK, HORIZONTAL_ALIGNMENT_CENTER)
				ui._rrect(Rect2(cx - 58.0, top + 33.0, 116.0, 9.0), Color(GRASS, 0.92), 4.5)
				ui.draw_rect(Rect2(cx - 52.0, top + 36.0, 104.0, 3.0), Color(INK, 0.20))
				if wk > 0.01:
					ui.draw_rect(Rect2(cx - 52.0, top + 36.0, maxf(6.0, 104.0 * wk), 3.0), GOLD)

			ui._pause_btn = Rect2(s.x - 52.0, top + 12.0, 44.0, 44.0)
			_draw_pause_bars(ui, ui._pause_btn.get_center(), 16.0, INK, 4.0, 5.5)
			var h_start: float = s.x - 66.0 - float(maxl - 1) * 20.0
			_draw_hearts(ui, Vector2(h_start, top + 34.0), 20.0, 7.2, lives, maxl, Color(INK, 0.22), true)
			if ui.run.state == Run.State.PLAYING and not ui.run._first_tap_done and wave == 1:
				_halo_text_m(ui, "Tap lights", Vector2(0.0, s.y - bot - 26.0), s.x, 14, MUTED_INK, HORIZONTAL_ALIGNMENT_CENTER)

		4: # TICKER_RIBBON
			var strip_h: float = 46.0 + top
			ui.draw_rect(Rect2(0.0, 0.0, s.x, strip_h), Color(CREAM, 0.94))
			ui.draw_rect(Rect2(0.0, strip_h - 3.0, s.x, 3.0), Color(INK, 0.08))
			if wk > 0.01:
				ui.draw_rect(Rect2(0.0, strip_h - 3.0, s.x * wk, 3.0), GOLD)

			var sc_size4: int = 26 + int(5.0 * ui._bump)
			ui._text_b(str(score), Vector2(16.0, top + 32.0), 90.0, sc_size4, sc_col)
			if combo > 1:
				var ccol4: Color = GOLD if combo < 5 else CORAL
				var cpill4 := Rect2(86.0, top + 13.0, 42.0, 20.0)
				ui._rrect(cpill4, ccol4, 10.0)
				ui._text_b("x%d" % combo, Vector2(cpill4.position.x, cpill4.position.y + 14.5), cpill4.size.x, 11, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
				ui.draw_rect(Rect2(134.0, top + 21.0, 32.0 * ck, 3.0), ccol4)

			if amb != null:
				_draw_amb_pill(ui, cx, top + 9.0, amb, ui._clock, style)
			else:
				var wpill := Rect2(cx - 26.0, top + 12.0, 52.0, 22.0)
				ui._rrect(wpill, Color(INK, 0.07), 11.0)
				ui._text_b("W%d" % wave, Vector2(wpill.position.x, wpill.position.y + 15.5), wpill.size.x, 12, MUTED_INK, HORIZONTAL_ALIGNMENT_CENTER)

			ui._pause_btn = Rect2(s.x - 46.0, top + 2.0, 40.0, 40.0)
			_draw_pause_bars(ui, ui._pause_btn.get_center(), 14.0, INK, 3.6, 4.5)
			var h_start4: float = s.x - 62.0 - float(maxl - 1) * 20.0
			_draw_hearts(ui, Vector2(h_start4, top + 22.0), 20.0, 6.8, lives, maxl, Color(INK, 0.16), false)
			if ui.run.state == Run.State.PLAYING and not ui.run._first_tap_done and wave == 1:
				_draw_first_hint(ui, s, s.y - bot - 54.0, "Tap lights to direct traffic")

		5: # THUMB_DOCK
			# Both top corners 100% empty! Centered score + mini wave dial pill
			var pill_w: float = 132.0 if combo <= 1 else 184.0
			var top_pill := Rect2(cx - pill_w * 0.5, top + 14.0, pill_w, 48.0)
			_shadow_rrect(ui, top_pill, 24.0, Color(CREAM, 0.96), HAIRLINE, 1.0, 0.14, 2.5)
			_draw_wave_dial(ui, Vector2(top_pill.position.x + 25.0, top_pill.get_center().y), 17.5, wk, wave, Color(INK, 0.04), Color(INK, 0.12), GOLD, MUTED_INK, 0.0)
			var sc_size5: int = 28 + int(5.0 * ui._bump)
			ui._text_b(str(score), Vector2(top_pill.position.x + 50.0, top_pill.position.y + 33.0), 74.0, sc_size5, sc_col, HORIZONTAL_ALIGNMENT_LEFT)
			if combo > 1:
				var ccol5: Color = GOLD if combo < 5 else CORAL
				var cpill5 := Rect2(top_pill.end.x - 56.0, top_pill.position.y + 13.0, 44.0, 20.0)
				ui._rrect(cpill5, ccol5, 10.0)
				ui._text_b("x%d" % combo, Vector2(cpill5.position.x, cpill5.position.y + 14.5), cpill5.size.x, 12, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
				ui.draw_rect(Rect2(top_pill.end.x - 54.0, top_pill.position.y + 36.0, 40.0 * ck, 2.5), ccol5)

			if amb != null:
				_draw_amb_pill(ui, cx, top_pill.end.y + 8.0, amb, ui._clock, style)

			# Bottom thumb corners: hearts left, circular pause right
			var h_w: float = float(maxi(maxl, 3)) * 21.0 + 24.0
			var hpill := Rect2(14.0, s.y - bot - 58.0, h_w, 44.0)
			_shadow_rrect(ui, hpill, 22.0, Color(CREAM, 0.95), HAIRLINE, 1.0, 0.14, 2.5)
			_draw_hearts(ui, Vector2(hpill.position.x + 22.0, hpill.get_center().y), 21.0, 7.2, lives, maxl, Color(INK, 0.16), false)

			ui._pause_btn = Rect2(s.x - 60.0, s.y - bot - 60.0, 46.0, 46.0)
			_shadow_circle(ui, ui._pause_btn.get_center(), 23.0, Color(CREAM, 0.95), HAIRLINE, 1.0, 0.14)
			_draw_pause_bars(ui, ui._pause_btn.get_center(), 15.0, INK, 4.0, 4.8)

			if ui.run.state == Run.State.PLAYING and not ui.run._first_tap_done and wave == 1:
				_draw_first_hint(ui, s, s.y - bot - 102.0, "Tap lights")


# --- DRAFTING SCREENS ---------------------------------------------------------

static func _draw_draft(ui, s: Vector2, style: int) -> void:
	ui._draft_rects.clear()
	var n: int = ui.run.draft_offers.size()
	var cx: float = s.x * 0.5
	var top: float = ui._safe_top
	var bot: float = ui._safe_bottom
	var can_later: bool = ui.run.can_dismiss_draft()

	match style:
		1: # MOTORWAY_DIAL — Light daylight meadow wash + flat cream vector cards
			ui.draw_rect(Rect2(Vector2.ZERO, s), Color(GRASS, 0.78))
			var head_y: float = top + 128.0
			ui._text_b("CHOOSE UPGRADE", Vector2(0.0, head_y), s.x, 26, INK, HORIZONTAL_ALIGNMENT_CENTER)
			var card_w: float = minf(s.x - 40.0, 440.0)
			var card_h: float = 104.0
			var gap: float = 14.0
			var start_y: float = head_y + 42.0
			for i in n:
				var offer: Dictionary = ui.run.draft_offers[i]
				var cdef: Dictionary = ui.run.card_def(offer.card)
				var r := Rect2(cx - card_w * 0.5, start_y, card_w, card_h)
				start_y += card_h + gap
				ui._draft_rects.append(r)
				_shadow_rrect(ui, r, 20.0, CREAM, HAIRLINE, 1.0, 0.12, 3.0)
				var col := Color(cdef.get("color", "3a7fc9"))
				var ic := Vector2(r.position.x + 52.0, r.get_center().y)
				ui.draw_circle(ic, 28.0, col)
				ui._card_icon(offer.card, ic, 11.5)
				ui._text_b(str(cdef.get("name", offer.card)), Vector2(r.position.x + 96.0, r.get_center().y - 4.0), r.size.x - 114.0, 20, INK)
				ui._text_m(str(cdef.get("desc", "")), Vector2(r.position.x + 96.0, r.get_center().y + 20.0), r.size.x - 114.0, 14, MUTED_INK)
			_draw_later_btn(ui, cx, s.y - bot - 84.0, can_later, false)

		2: # FLOATING_ISLANDS — Medium slate scrim + lower-thumb cream cards
			ui.draw_rect(Rect2(Vector2.ZERO, s), Color("1e232c", 0.50))
			var card_w2: float = minf(s.x - 36.0, 440.0)
			var card_h2: float = 102.0
			var gap2: float = 12.0
			var total_h2: float = float(n) * card_h2 + float(maxi(n - 1, 0)) * gap2
			var start_y2: float = s.y - bot - total_h2 - (96.0 if can_later else 44.0)
			var hdr2 := Rect2(cx - 110.0, start_y2 - 50.0, 220.0, 34.0)
			ui._rrect(hdr2, Color(INK, 0.62), 17.0)
			ui._text_b("CHOOSE UPGRADE", Vector2(hdr2.position.x, hdr2.position.y + 22.0), hdr2.size.x, 14, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
			for i in n:
				var offer2: Dictionary = ui.run.draft_offers[i]
				var cdef2: Dictionary = ui.run.card_def(offer2.card)
				var r2 := Rect2(cx - card_w2 * 0.5, start_y2, card_w2, card_h2)
				start_y2 += card_h2 + gap2
				ui._draft_rects.append(r2)
				_shadow_rrect(ui, r2, 22.0, CREAM, Color(0, 0, 0, 0), 0.0, 0.24, 4.0)
				var col2 := Color(cdef2.get("color", "3a7fc9"))
				var ic2 := Vector2(r2.position.x + 50.0, r2.get_center().y)
				ui.draw_circle(ic2, 27.0, col2)
				ui._card_icon(offer2.card, ic2, 11.0)
				ui._text_b(str(cdef2.get("name", offer2.card)), Vector2(r2.position.x + 92.0, r2.get_center().y - 4.0), r2.size.x - 108.0, 20, INK)
				ui._text_m(str(cdef2.get("desc", "")), Vector2(r2.position.x + 92.0, r2.get_center().y + 19.0), r2.size.x - 108.0, 14, MUTED_INK)
			_draw_later_btn(ui, cx, s.y - bot - 68.0, can_later, true)

		3: # INK_TYPOGRAPHIC — Frosted paper sheet, zero card boxes, hairline rows
			ui.draw_rect(Rect2(Vector2.ZERO, s), Color("f5f6f0", 0.91))
			var hy3: float = top + 148.0
			ui._text_b("UPGRADE", Vector2(36.0, hy3), s.x - 72.0, 32, INK)
			_draw_tricolor_rule(ui, 36.0 + 48.0, hy3 + 12.0, 96.0, 4.0)
			var ry3: float = hy3 + 44.0
			var row_h3: float = 104.0
			for i in n:
				var offer3: Dictionary = ui.run.draft_offers[i]
				var cdef3: Dictionary = ui.run.card_def(offer3.card)
				var r3 := Rect2(28.0, ry3, s.x - 56.0, row_h3)
				ry3 += row_h3
				ui._draft_rects.append(r3)
				ui.draw_line(Vector2(r3.position.x, r3.position.y), Vector2(r3.end.x, r3.position.y), HAIRLINE, 1.2)
				var col3 := Color(cdef3.get("color", "3a7fc9"))
				var ic3 := Vector2(r3.position.x + 36.0, r3.get_center().y)
				ui.draw_circle(ic3, 26.0, col3)
				ui._card_icon(offer3.card, ic3, 10.5)
				ui._text_b(str(cdef3.get("name", offer3.card)), Vector2(r3.position.x + 78.0, r3.get_center().y - 4.0), r3.size.x - 110.0, 22, INK)
				ui._text_m(str(cdef3.get("desc", "")), Vector2(r3.position.x + 78.0, r3.get_center().y + 20.0), r3.size.x - 110.0, 14, MUTED_INK)
				# Minimal right chevron
				var ch := Vector2(r3.end.x - 18.0, r3.get_center().y)
				ui.draw_line(ch + Vector2(-5.0, -7.0), ch + Vector2(3.0, 0.0), MUTED_INK, 2.2, true)
				ui.draw_line(ch + Vector2(-5.0, 7.0), ch + Vector2(3.0, 0.0), MUTED_INK, 2.2, true)
			ui.draw_line(Vector2(28.0, ry3), Vector2(s.x - 28.0, ry3), HAIRLINE, 1.2)
			if can_later:
				ui._later_btn = Rect2(cx - 72.0, s.y - bot - 88.0, 144.0, 42.0)
				ui._rrect(ui._later_btn, Color(0, 0, 0, 0), 21.0, INK, 1.5)
				ui._text_b("LATER", Vector2(ui._later_btn.position.x, ui._later_btn.position.y + 26.0), ui._later_btn.size.x, 14, INK, HORIZONTAL_ALIGNMENT_CENTER)
			else:
				ui._later_btn = Rect2()

		4: # TICKER_RIBBON — Map-preserving bottom-sheet drawer
			ui.draw_rect(Rect2(0.0, 46.0 + top, s.x, s.y - 46.0 - top), Color("1e232c", 0.28))
			var row_h4: float = 82.0
			var gap4: float = 10.0
			var sheet_h: float = 80.0 + float(n) * row_h4 + float(maxi(n - 1, 0)) * gap4 + bot + 22.0
			var sheet := Rect2(0.0, s.y - sheet_h, s.x, sheet_h + 24.0)
			_shadow_rrect(ui, sheet, 26.0, CREAM, Color(0, 0, 0, 0), 0.0, 0.18, -3.0)
			ui._rrect(Rect2(cx - 22.0, sheet.position.y + 10.0, 44.0, 4.0), Color(INK, 0.18), 2.0)
			ui._text_b("CHOOSE UPGRADE", Vector2(22.0, sheet.position.y + 46.0), s.x - 130.0, 18, INK)
			if can_later:
				ui._later_btn = Rect2(s.x - 98.0, sheet.position.y + 24.0, 78.0, 32.0)
				ui._rrect(ui._later_btn, Color(INK, 0.08), 16.0)
				ui._text_b("LATER", Vector2(ui._later_btn.position.x, ui._later_btn.position.y + 21.0), ui._later_btn.size.x, 12, MUTED_INK, HORIZONTAL_ALIGNMENT_CENTER)
			else:
				ui._later_btn = Rect2()
			var sy4: float = sheet.position.y + 68.0
			for i in n:
				var offer4: Dictionary = ui.run.draft_offers[i]
				var cdef4: Dictionary = ui.run.card_def(offer4.card)
				var r4 := Rect2(18.0, sy4, s.x - 36.0, row_h4)
				sy4 += row_h4 + gap4
				ui._draft_rects.append(r4)
				ui._rrect(r4, Color.WHITE, 16.0, HAIRLINE, 1.0)
				var col4 := Color(cdef4.get("color", "3a7fc9"))
				var ic4 := Vector2(r4.position.x + 40.0, r4.get_center().y)
				ui.draw_circle(ic4, 24.0, col4)
				ui._card_icon(offer4.card, ic4, 10.0)
				ui._text_b(str(cdef4.get("name", offer4.card)), Vector2(r4.position.x + 78.0, r4.get_center().y - 3.0), r4.size.x - 96.0, 18, INK)
				ui._text_m(str(cdef4.get("desc", "")), Vector2(r4.position.x + 78.0, r4.get_center().y + 18.0), r4.size.x - 96.0, 13, MUTED_INK)

		5: # THUMB_DOCK — Horizontal 3-column Mini Motorways upgrade deck at bottom!
			ui.draw_rect(Rect2(Vector2.ZERO, s), Color("1e232c", 0.28))
			var pad_x: float = 16.0
			var gap5: float = 10.0
			var cnt: int = maxi(n, 1)
			var cw5: float = (s.x - pad_x * 2.0 - gap5 * float(cnt - 1)) / float(cnt)
			var ch5: float = 192.0
			var base_y5: float = s.y - bot - ch5 - (82.0 if can_later else 30.0)
			var title_pill := Rect2(cx - 104.0, base_y5 - 48.0, 208.0, 32.0)
			_shadow_rrect(ui, title_pill, 16.0, Color(CREAM, 0.96), HAIRLINE, 1.0, 0.14, 2.0)
			ui._text_b("CHOOSE UPGRADE", Vector2(title_pill.position.x, title_pill.position.y + 21.0), title_pill.size.x, 13, INK, HORIZONTAL_ALIGNMENT_CENTER)
			for i in n:
				var offer5: Dictionary = ui.run.draft_offers[i]
				var cdef5: Dictionary = ui.run.card_def(offer5.card)
				var rx: float = pad_x + float(i) * (cw5 + gap5)
				var r5 := Rect2(rx, base_y5, cw5, ch5)
				ui._draft_rects.append(r5)
				_shadow_rrect(ui, r5, 22.0, CREAM, HAIRLINE, 1.0, 0.18, 4.0)
				var col5 := Color(cdef5.get("color", "3a7fc9"))
				var ic5 := Vector2(r5.get_center().x, r5.position.y + 54.0)
				ui.draw_circle(ic5, 29.0, col5)
				ui._card_icon(offer5.card, ic5, 11.5)
				_draw_wrapped_center(ui, ui._font_bold, str(cdef5.get("name", offer5.card)), r5.get_center().x, r5.position.y + 110.0, r5.size.x - 14.0, 15, 18.0, INK)
				_draw_wrapped_center(ui, ui._font_med, str(cdef5.get("desc", "")), r5.get_center().x, r5.position.y + 148.0, r5.size.x - 16.0, 12, 15.0, MUTED_INK)
			_draw_later_btn(ui, cx, s.y - bot - 54.0, can_later, false)


static func _draw_later_btn(ui, cx: float, y: float, visible: bool, dark_bg: bool) -> void:
	if not visible:
		ui._later_btn = Rect2()
		return
	ui._later_btn = Rect2(cx - 66.0, y, 132.0, 38.0)
	if dark_bg:
		ui._rrect(ui._later_btn, Color(1, 1, 1, 0.18), 19.0, Color(1, 1, 1, 0.42), 1.2)
		ui._text_b("LATER", Vector2(ui._later_btn.position.x, ui._later_btn.position.y + 24.0), ui._later_btn.size.x, 13, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	else:
		_shadow_rrect(ui, ui._later_btn, 19.0, CREAM, HAIRLINE, 1.0, 0.12, 2.0)
		ui._text_b("LATER", Vector2(ui._later_btn.position.x, ui._later_btn.position.y + 24.0), ui._later_btn.size.x, 13, MUTED_INK, HORIZONTAL_ALIGNMENT_CENTER)


# --- PLACING SCREENS ----------------------------------------------------------

static func _draw_placing(ui, s: Vector2, style: int) -> void:
	var def: Dictionary = ui.run.card_def(ui.run.placing)
	var col := Color(def.get("color", "3a7fc9"))
	var name_txt: String = str(def.get("name", ""))
	var hint_txt: String = _place_hint(ui._kind)
	var top: float = ui._safe_top
	var bot: float = ui._safe_bottom
	var cx: float = s.x * 0.5

	match style:
		1, 2: # Compact floating cream top pill
			var pw: float = minf(s.x - 36.0, 356.0)
			var py: float = top + 68.0
			var r := Rect2(cx - pw * 0.5, py, pw, 52.0)
			_shadow_rrect(ui, r, 26.0, Color(CREAM, 0.96), HAIRLINE, 1.0, 0.16, 3.0)
			var ic := Vector2(r.position.x + 28.0, r.get_center().y)
			ui.draw_circle(ic, 17.0, col)
			ui._card_icon(ui.run.placing, ic, 7.2)
			ui._text_b(name_txt, Vector2(r.position.x + 56.0, r.position.y + 24.0), r.size.x - 114.0, 15, INK)
			ui._text_m(hint_txt, Vector2(r.position.x + 56.0, r.position.y + 42.0), r.size.x - 114.0, 12, MUTED_INK)
			ui._back_btn = Rect2(r.end.x - 48.0, r.position.y + 4.0, 44.0, 44.0)
			ui.draw_circle(ui._back_btn.get_center(), 16.0, Color(INK, 0.08))
			_draw_close_x(ui, ui._back_btn.get_center(), 5.5, INK, 2.2)

		3: # Zero bar — crisp text caption + outlined close circle
			_halo_text_b(ui, "%s · %s" % [name_txt.to_upper(), hint_txt], Vector2(18.0, top + 84.0), s.x - 84.0, 14, INK)
			ui._back_btn = Rect2(s.x - 56.0, top + 58.0, 42.0, 42.0)
			_shadow_circle(ui, ui._back_btn.get_center(), 17.0, Color(CREAM, 0.90), INK, 1.5, 0.10)
			_draw_close_x(ui, ui._back_btn.get_center(), 5.5, INK, 2.2)

		4: # TICKER_RIBBON — top strip morphs in-place (zero double bars!)
			var strip_h: float = 46.0 + top
			ui.draw_rect(Rect2(0.0, 0.0, s.x, strip_h), Color(CREAM, 0.96))
			ui.draw_rect(Rect2(0.0, strip_h - 2.0, s.x, 2.0), col)
			var ic4 := Vector2(28.0, top + 23.0)
			ui.draw_circle(ic4, 14.0, col)
			ui._card_icon(ui.run.placing, ic4, 6.0)
			ui._text_b("%s · %s" % [name_txt, hint_txt], Vector2(52.0, top + 28.0), s.x - 140.0, 14, INK)
			ui._back_btn = Rect2(s.x - 80.0, top + 8.0, 66.0, 30.0)
			ui._rrect(ui._back_btn, Color(INK, 0.09), 15.0)
			ui._text_b("BACK", Vector2(ui._back_btn.position.x, ui._back_btn.position.y + 20.0), ui._back_btn.size.x, 12, INK, HORIZONTAL_ALIGNMENT_CENTER)

		5: # THUMB_DOCK — floating bottom thumb bar
			var pw5: float = minf(s.x - 32.0, 376.0)
			var r5 := Rect2(cx - pw5 * 0.5, s.y - bot - 122.0, pw5, 52.0)
			_shadow_rrect(ui, r5, 26.0, Color(CREAM, 0.96), HAIRLINE, 1.0, 0.18, 3.0)
			var ic5 := Vector2(r5.position.x + 28.0, r5.get_center().y)
			ui.draw_circle(ic5, 17.0, col)
			ui._card_icon(ui.run.placing, ic5, 7.2)
			ui._text_b(name_txt, Vector2(r5.position.x + 56.0, r5.position.y + 24.0), r5.size.x - 114.0, 15, INK)
			ui._text_m(hint_txt, Vector2(r5.position.x + 56.0, r5.position.y + 42.0), r5.size.x - 114.0, 12, MUTED_INK)
			ui._back_btn = Rect2(r5.end.x - 48.0, r5.position.y + 4.0, 44.0, 44.0)
			ui.draw_circle(ui._back_btn.get_center(), 16.0, Color(INK, 0.08))
			_draw_close_x(ui, ui._back_btn.get_center(), 5.5, INK, 2.2)


# --- PAUSE SCREENS ------------------------------------------------------------

static func _draw_pause(ui, s: Vector2, style: int) -> void:
	ui._pause_btns.clear()
	var cx: float = s.x * 0.5
	var bot: float = ui._safe_bottom
	var muted: bool = ui.sfx != null and ui.sfx.muted
	var no_hap: bool = ui.sfx != null and not ui.sfx.haptics_enabled
	var dbg_on: bool = ui._debug_open

	match style:
		1: # MOTORWAY_DIAL — daylight wash + centered cream card
			ui.draw_rect(Rect2(Vector2.ZERO, s), Color(GRASS, 0.68))
			var cw: float = minf(s.x - 76.0, 320.0)
			var card := Rect2(cx - cw * 0.5, s.y * 0.25, cw, 362.0)
			_shadow_rrect(ui, card, 26.0, CREAM, HAIRLINE, 1.0, 0.16, 5.0)
			ui._text_b("PAUSED", Vector2(card.position.x, card.position.y + 48.0), card.size.x, 28, INK, HORIZONTAL_ALIGNMENT_CENTER)
			var res := Rect2(card.position.x + 24.0, card.position.y + 72.0, card.size.x - 48.0, 54.0)
			ui._pause_btns["resume"] = res
			ui._rrect(res, MINT, 27.0)
			ui._text_b("RESUME", Vector2(res.position.x, res.position.y + 34.0), res.size.x, 18, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
			var tw: float = (card.size.x - 60.0) * 0.5
			var sbtn := Rect2(card.position.x + 24.0, card.position.y + 144.0, tw, 52.0)
			var hbtn := Rect2(sbtn.end.x + 12.0, card.position.y + 144.0, tw, 52.0)
			ui._pause_btns["sound"] = sbtn
			ui._pause_btns["haptics"] = hbtn
			ui._rrect(sbtn, Color(INK, 0.06 if not muted else 0.03), 16.0, HAIRLINE if muted else Color(MINT, 0.5), 1.4)
			ui._rrect(hbtn, Color(INK, 0.06 if not no_hap else 0.03), 16.0, HAIRLINE if no_hap else Color(MINT, 0.5), 1.4)
			_draw_sound_icon(ui, Vector2(sbtn.position.x + 26.0, sbtn.get_center().y), 9.0, MUTED_INK if muted else INK, muted)
			ui._text_b("OFF" if muted else "ON", Vector2(sbtn.position.x + 42.0, sbtn.get_center().y + 5.0), sbtn.size.x - 50.0, 13, MUTED_INK if muted else INK, HORIZONTAL_ALIGNMENT_CENTER)
			_draw_haptics_icon(ui, Vector2(hbtn.position.x + 26.0, hbtn.get_center().y), 9.0, MUTED_INK if no_hap else INK, no_hap)
			ui._text_b("OFF" if no_hap else "ON", Vector2(hbtn.position.x + 42.0, hbtn.get_center().y + 5.0), hbtn.size.x - 50.0, 13, MUTED_INK if no_hap else INK, HORIZONTAL_ALIGNMENT_CENTER)
			var dbg := Rect2(card.position.x + 24.0, card.position.y + 212.0, card.size.x - 48.0, 38.0)
			ui._pause_btns["debug"] = dbg
			ui._rrect(dbg, Color(GOLD, 0.18) if dbg_on else Color(INK, 0.05), 19.0, Color(GOLD, 0.8) if dbg_on else HAIRLINE, 1.3)
			ui._text_b("DEBUG: %s" % ("ON" if dbg_on else "OFF"), Vector2(dbg.position.x, dbg.position.y + 24.0), dbg.size.x, 13, INK, HORIZONTAL_ALIGNMENT_CENTER)
			var rst := Rect2(card.position.x + 24.0, card.position.y + 260.0, card.size.x - 48.0, 38.0)
			var mnu := Rect2(card.position.x + 24.0, card.position.y + 306.0, card.size.x - 48.0, 38.0)
			ui._pause_btns["restart"] = rst
			ui._pause_btns["menu"] = mnu
			ui._rrect(rst, Color(0, 0, 0, 0), 19.0, HAIRLINE, 1.3)
			ui._rrect(mnu, Color(0, 0, 0, 0), 19.0, HAIRLINE, 1.3)
			ui._text_b("RESTART", Vector2(rst.position.x, rst.position.y + 24.0), rst.size.x, 14, INK, HORIZONTAL_ALIGNMENT_CENTER)
			ui._text_b("MAIN MENU", Vector2(mnu.position.x, mnu.position.y + 24.0), mnu.size.x, 14, MUTED_INK, HORIZONTAL_ALIGNMENT_CENTER)

		2: # FLOATING_ISLANDS — medium scrim + circular icon toggles
			ui.draw_rect(Rect2(Vector2.ZERO, s), Color("1e232c", 0.50))
			var cw2: float = minf(s.x - 76.0, 320.0)
			var card2 := Rect2(cx - cw2 * 0.5, s.y * 0.25, cw2, 360.0)
			_shadow_rrect(ui, card2, 28.0, CREAM, Color(0, 0, 0, 0), 0.0, 0.24, 6.0)
			ui._text_b("PAUSED", Vector2(card2.position.x, card2.position.y + 46.0), card2.size.x, 26, INK, HORIZONTAL_ALIGNMENT_CENTER)
			var res2 := Rect2(card2.position.x + 24.0, card2.position.y + 68.0, card2.size.x - 48.0, 52.0)
			ui._pause_btns["resume"] = res2
			ui._rrect(res2, MINT, 26.0)
			ui._text_b("RESUME", Vector2(res2.position.x, res2.position.y + 33.0), res2.size.x, 18, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
			var s_c := Vector2(cx - 48.0, card2.position.y + 168.0)
			var h_c := Vector2(cx + 48.0, card2.position.y + 168.0)
			ui._pause_btns["sound"] = Rect2(s_c - Vector2(30.0, 30.0), Vector2(60.0, 72.0))
			ui._pause_btns["haptics"] = Rect2(h_c - Vector2(30.0, 30.0), Vector2(60.0, 72.0))
			ui.draw_circle(s_c, 26.0, Color(INK, 0.08 if not muted else 0.04))
			_draw_sound_icon(ui, s_c, 11.0, MUTED_INK if muted else INK, muted)
			ui._text_m("SOUND" if not muted else "MUTED", Vector2(s_c.x - 36.0, s_c.y + 42.0), 72.0, 10, MUTED_INK, HORIZONTAL_ALIGNMENT_CENTER)
			ui.draw_circle(h_c, 26.0, Color(INK, 0.08 if not no_hap else 0.04))
			_draw_haptics_icon(ui, h_c, 11.0, MUTED_INK if no_hap else INK, no_hap)
			ui._text_m("HAPTICS", Vector2(h_c.x - 36.0, h_c.y + 42.0), 72.0, 10, MUTED_INK, HORIZONTAL_ALIGNMENT_CENTER)
			var dbg2 := Rect2(card2.position.x + 24.0, card2.position.y + 236.0, card2.size.x - 48.0, 38.0)
			ui._pause_btns["debug"] = dbg2
			ui._rrect(dbg2, Color(GOLD, 0.22) if dbg_on else Color(INK, 0.06), 19.0, Color(GOLD, 0.85) if dbg_on else HAIRLINE, 1.2)
			ui._text_b("DEBUG STATS: %s" % ("ON" if dbg_on else "OFF"), Vector2(dbg2.position.x, dbg2.position.y + 24.0), dbg2.size.x, 12, INK, HORIZONTAL_ALIGNMENT_CENTER)
			var bw2: float = (card2.size.x - 60.0) * 0.5
			var rst2 := Rect2(card2.position.x + 24.0, card2.position.y + 286.0, bw2, 44.0)
			var mnu2 := Rect2(rst2.end.x + 12.0, card2.position.y + 286.0, bw2, 44.0)
			ui._pause_btns["restart"] = rst2
			ui._pause_btns["menu"] = mnu2
			ui._rrect(rst2, Color(INK, 0.07), 22.0)
			ui._rrect(mnu2, Color(INK, 0.07), 22.0)
			ui._text_b("RESTART", Vector2(rst2.position.x, rst2.position.y + 27.0), rst2.size.x, 13, INK, HORIZONTAL_ALIGNMENT_CENTER)
			ui._text_b("MENU", Vector2(mnu2.position.x, mnu2.position.y + 27.0), mnu2.size.x, 13, MUTED_INK, HORIZONTAL_ALIGNMENT_CENTER)

		3: # INK_TYPOGRAPHIC — Swiss cardless vertical list on frosted paper
			ui.draw_rect(Rect2(Vector2.ZERO, s), Color("f5f6f0", 0.89))
			var py3: float = s.y * 0.22
			ui._text_b("PAUSED", Vector2(0.0, py3), s.x, 38, INK, HORIZONTAL_ALIGNMENT_CENTER)
			_draw_tricolor_rule(ui, cx, py3 + 14.0, 128.0, 4.0)
			var rw3: float = minf(s.x - 96.0, 268.0)
			var res3 := Rect2(cx - rw3 * 0.5, py3 + 52.0, rw3, 56.0)
			ui._pause_btns["resume"] = res3
			ui._rrect(res3, INK, 28.0)
			ui._text_b("RESUME", Vector2(res3.position.x, res3.position.y + 35.0), res3.size.x, 18, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
			var list_y: float = py3 + 138.0
			var rows3: Array = [
				["sound", "SOUND", "OFF" if muted else "ON"],
				["haptics", "HAPTICS", "OFF" if no_hap else "ON"],
				["debug", "DEBUG", "ON" if dbg_on else "OFF"],
				["restart", "RESTART", ""],
				["menu", "MAIN MENU", ""],
			]
			for i in rows3.size():
				var row: Array = rows3[i]
				var rr := Rect2(cx - rw3 * 0.5, list_y + float(i) * 56.0, rw3, 46.0)
				ui._pause_btns[row[0]] = rr
				ui.draw_line(Vector2(rr.position.x, rr.end.y), Vector2(rr.end.x, rr.end.y), HAIRLINE, 1.2)
				if str(row[2]) != "":
					ui._text_b(str(row[1]), Vector2(rr.position.x, rr.position.y + 29.0), 160.0, 16, INK)
					ui._text_b(str(row[2]), Vector2(rr.end.x - 90.0, rr.position.y + 29.0), 90.0, 16, MUTED_INK if str(row[2]) == "OFF" else MINT, HORIZONTAL_ALIGNMENT_RIGHT)
				else:
					ui._text_b(str(row[1]), Vector2(rr.position.x, rr.position.y + 29.0), rr.size.x, 16, INK if str(row[0]) == "restart" else MUTED_INK, HORIZONTAL_ALIGNMENT_CENTER)

		4: # TICKER_RIBBON — bottom-sheet drawer leaving upper city visible
			ui.draw_rect(Rect2(Vector2.ZERO, s), Color("1e232c", 0.30))
			var sh: float = 340.0 + bot
			var sheet := Rect2(0.0, s.y - sh, s.x, sh + 24.0)
			_shadow_rrect(ui, sheet, 26.0, CREAM, Color(0, 0, 0, 0), 0.0, 0.18, -3.0)
			ui._rrect(Rect2(cx - 22.0, sheet.position.y + 10.0, 44.0, 4.0), Color(INK, 0.18), 2.0)
			ui._text_b("PAUSED", Vector2(24.0, sheet.position.y + 50.0), s.x - 48.0, 22, INK)
			var res4 := Rect2(24.0, sheet.position.y + 68.0, s.x - 48.0, 52.0)
			ui._pause_btns["resume"] = res4
			ui._rrect(res4, MINT, 26.0)
			ui._text_b("RESUME", Vector2(res4.position.x, res4.position.y + 33.0), res4.size.x, 17, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
			var tw4: float = (s.x - 60.0) * 0.5
			var s4 := Rect2(24.0, sheet.position.y + 136.0, tw4, 46.0)
			var h4 := Rect2(s4.end.x + 12.0, sheet.position.y + 136.0, tw4, 46.0)
			ui._pause_btns["sound"] = s4
			ui._pause_btns["haptics"] = h4
			ui._rrect(s4, Color(INK, 0.06), 14.0)
			ui._rrect(h4, Color(INK, 0.06), 14.0)
			ui._text_b("SOUND: %s" % ("OFF" if muted else "ON"), Vector2(s4.position.x, s4.position.y + 29.0), s4.size.x, 13, MUTED_INK if muted else INK, HORIZONTAL_ALIGNMENT_CENTER)
			ui._text_b("HAPTICS: %s" % ("OFF" if no_hap else "ON"), Vector2(h4.position.x, h4.position.y + 29.0), h4.size.x, 13, MUTED_INK if no_hap else INK, HORIZONTAL_ALIGNMENT_CENTER)
			var dbg4 := Rect2(24.0, sheet.position.y + 196.0, s.x - 48.0, 42.0)
			ui._pause_btns["debug"] = dbg4
			ui._rrect(dbg4, Color(GOLD, 0.22) if dbg_on else Color(INK, 0.06), 14.0, Color(GOLD, 0.85) if dbg_on else HAIRLINE, 1.2)
			ui._text_b("DEBUG STATS: %s" % ("ON" if dbg_on else "OFF"), Vector2(dbg4.position.x, dbg4.position.y + 26.0), dbg4.size.x, 13, INK, HORIZONTAL_ALIGNMENT_CENTER)
			var rst4 := Rect2(24.0, sheet.position.y + 250.0, tw4, 46.0)
			var mnu4 := Rect2(rst4.end.x + 12.0, sheet.position.y + 250.0, tw4, 46.0)
			ui._pause_btns["restart"] = rst4
			ui._pause_btns["menu"] = mnu4
			ui._rrect(rst4, Color(0, 0, 0, 0), 14.0, HAIRLINE, 1.3)
			ui._rrect(mnu4, Color(0, 0, 0, 0), 14.0, HAIRLINE, 1.3)
			ui._text_b("RESTART", Vector2(rst4.position.x, rst4.position.y + 29.0), rst4.size.x, 13, INK, HORIZONTAL_ALIGNMENT_CENTER)
			ui._text_b("MENU", Vector2(mnu4.position.x, mnu4.position.y + 29.0), mnu4.size.x, 13, MUTED_INK, HORIZONTAL_ALIGNMENT_CENTER)

		5: # THUMB_DOCK — floating bottom thumb deck with circular icon buttons
			ui.draw_rect(Rect2(Vector2.ZERO, s), Color("1e232c", 0.34))
			var dw5: float = minf(s.x - 32.0, 404.0)
			var deck5 := Rect2(cx - dw5 * 0.5, s.y - bot - 266.0, dw5, 240.0)
			_shadow_rrect(ui, deck5, 28.0, CREAM, HAIRLINE, 1.0, 0.20, 4.0)
			var res5 := Rect2(deck5.position.x + 18.0, deck5.position.y + 18.0, deck5.size.x - 36.0, 56.0)
			ui._pause_btns["resume"] = res5
			ui._rrect(res5, MINT, 28.0)
			_draw_play_tri(ui, Vector2(cx - 56.0, res5.get_center().y), 9.0, Color.WHITE)
			ui._text_b("RESUME", Vector2(res5.position.x + 14.0, res5.position.y + 35.0), res5.size.x - 14.0, 19, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
			var dbg5 := Rect2(deck5.position.x + 18.0, deck5.position.y + 84.0, deck5.size.x - 36.0, 34.0)
			ui._pause_btns["debug"] = dbg5
			ui._rrect(dbg5, Color(GOLD, 0.22) if dbg_on else Color(INK, 0.06), 17.0, Color(GOLD, 0.85) if dbg_on else HAIRLINE, 1.2)
			ui._text_b("DEBUG: %s" % ("ON" if dbg_on else "OFF"), Vector2(dbg5.position.x, dbg5.position.y + 22.0), dbg5.size.x, 12, INK, HORIZONTAL_ALIGNMENT_CENTER)
			var step5: float = (deck5.size.x - 36.0) / 4.0
			var row_cy: float = deck5.position.y + 162.0
			var icons5: Array = [
				["sound", "SOUND"],
				["haptics", "HAPTICS"],
				["restart", "RETRY"],
				["menu", "MENU"],
			]
			for i in 4:
				var ic5 := Vector2(deck5.position.x + 18.0 + step5 * (float(i) + 0.5), row_cy)
				ui._pause_btns[icons5[i][0]] = Rect2(ic5 - Vector2(32.0, 32.0), Vector2(64.0, 74.0))
				ui.draw_circle(ic5, 26.0, Color(INK, 0.08))
				match i:
					0:
						_draw_sound_icon(ui, ic5, 10.5, MUTED_INK if muted else INK, muted)
					1:
						_draw_haptics_icon(ui, ic5, 10.5, MUTED_INK if no_hap else INK, no_hap)
					2:
						_draw_restart_icon(ui, ic5, 11.0, INK)
					3:
						_draw_home_icon(ui, ic5, 10.5, MUTED_INK)
				ui._text_m(str(icons5[i][1]), Vector2(ic5.x - 34.0, ic5.y + 44.0), 68.0, 10, MUTED_INK, HORIZONTAL_ALIGNMENT_CENTER)


# --- GAME OVER SCREENS --------------------------------------------------------

static func _draw_over(ui, s: Vector2, style: int) -> void:
	var w: Dictionary = ui.run.world.stats
	var score: int = ui.run.world.score()
	var msg: String = "BACKED UP" if ui.run.world.overflowed else "OUT OF LIVES"
	var wave_s: String = str(ui.run.wave)
	var time_s: String = _format_time(ui.run.world.time)
	var cars_s: String = str(w.completed)
	var combo_s: String = "x%d" % ui.run.world.best_combo
	var cx: float = s.x * 0.5
	var top: float = ui._safe_top
	var bot: float = ui._safe_bottom
	var show_btn: bool = ui._over_clock > 0.6

	match style:
		1: # MOTORWAY_DIAL — daylight wash + centered Data Art card
			ui.draw_rect(Rect2(Vector2.ZERO, s), Color(GRASS, 0.80))
			var cw: float = minf(s.x - 44.0, 396.0)
			var card := Rect2(cx - cw * 0.5, maxf(top + 76.0, s.y * 0.16), cw, 504.0)
			_shadow_rrect(ui, card, 28.0, CREAM, HAIRLINE, 1.0, 0.16, 5.0)
			ui._text_b(msg, Vector2(card.position.x, card.position.y + 42.0), card.size.x, 14, CORAL, HORIZONTAL_ALIGNMENT_CENTER)
			ui._text_b(str(score), Vector2(card.position.x, card.position.y + 124.0), card.size.x, 78, INK, HORIZONTAL_ALIGNMENT_CENTER)
			_draw_best_badge(ui, cx, card.position.y + 138.0, ui._new_best, ui._best)
			# 3-column stat bar
			var sy: float = card.position.y + 210.0
			ui.draw_line(Vector2(card.position.x + 28.0, sy - 22.0), Vector2(card.end.x - 28.0, sy - 22.0), HAIRLINE, 1.0)
			var cols: Array = [["WAVE", wave_s], ["TIME", time_s], ["CARS", cars_s]]
			var col_w: float = (card.size.x - 40.0) / 3.0
			for i in 3:
				var col_x: float = card.position.x + 20.0 + float(i) * col_w
				ui._text_b(str(cols[i][1]), Vector2(col_x, sy + 12.0), col_w, 26, INK, HORIZONTAL_ALIGNMENT_CENTER)
				ui._text_m(str(cols[i][0]), Vector2(col_x, sy + 32.0), col_w, 11, MUTED_INK, HORIZONTAL_ALIGNMENT_CENTER)
			ui.draw_line(Vector2(card.position.x + 28.0, sy + 48.0), Vector2(card.end.x - 28.0, sy + 48.0), HAIRLINE, 1.0)
			_draw_light_sparkline(ui, Rect2(card.position.x + 24.0, sy + 68.0, card.size.x - 48.0, 110.0), true)
			ui._retry_btn = Rect2(card.position.x + 28.0, card.end.y - 84.0, card.size.x - 56.0, 60.0)
			if show_btn:
				_draw_retry_pill(ui, ui._retry_btn, MINT, Color(0.12, 0.44, 0.29, 0.30))

		2: # FLOATING_ISLANDS — soft slate scrim + elevated card + 2x2 stat tiles
			ui.draw_rect(Rect2(Vector2.ZERO, s), Color("1e232c", 0.66))
			var cw2: float = minf(s.x - 44.0, 396.0)
			var card2 := Rect2(cx - cw2 * 0.5, maxf(top + 64.0, s.y * 0.14), cw2, 540.0)
			_shadow_rrect(ui, card2, 28.0, CREAM, Color(0, 0, 0, 0), 0.0, 0.28, 6.0)
			ui._text_b(msg, Vector2(card2.position.x, card2.position.y + 42.0), card2.size.x, 14, CORAL, HORIZONTAL_ALIGNMENT_CENTER)
			ui._text_b(str(score), Vector2(card2.position.x, card2.position.y + 122.0), card2.size.x, 76, INK, HORIZONTAL_ALIGNMENT_CENTER)
			_draw_best_badge(ui, cx, card2.position.y + 134.0, ui._new_best, ui._best)
			var tiles: Array = [["WAVE", wave_s], ["TIME", time_s], ["CARS SAFE", cars_s], ["BEST COMBO", combo_s]]
			var tw2: float = (card2.size.x - 60.0) * 0.5
			var th2: float = 64.0
			for i in 4:
				var tx: float = card2.position.x + 24.0 + float(i % 2) * (tw2 + 12.0)
				var ty: float = card2.position.y + 184.0 + float(i / 2) * (th2 + 10.0)
				var tr := Rect2(tx, ty, tw2, th2)
				ui._rrect(tr, Color(INK, 0.05), 14.0)
				ui._text_b(str(tiles[i][1]), Vector2(tr.position.x + 12.0, tr.position.y + 34.0), tr.size.x - 24.0, 22, INK, HORIZONTAL_ALIGNMENT_CENTER)
				ui._text_m(str(tiles[i][0]), Vector2(tr.position.x + 12.0, tr.position.y + 52.0), tr.size.x - 24.0, 10, MUTED_INK, HORIZONTAL_ALIGNMENT_CENTER)
			_draw_light_sparkline(ui, Rect2(card2.position.x + 24.0, card2.position.y + 338.0, card2.size.x - 48.0, 96.0), true)
			ui._retry_btn = Rect2(card2.position.x + 28.0, card2.end.y - 82.0, card2.size.x - 56.0, 58.0)
			if show_btn:
				_draw_retry_pill(ui, ui._retry_btn, MINT, Color(0.12, 0.44, 0.29, 0.30))

		3: # INK_TYPOGRAPHIC — editorial frosted paper summary
			ui.draw_rect(Rect2(Vector2.ZERO, s), Color("f5f6f0", 0.93))
			var y0: float = top + 128.0
			ui._text_b(msg, Vector2(0.0, y0), s.x, 14, CORAL, HORIZONTAL_ALIGNMENT_CENTER)
			ui._text_b(str(score), Vector2(0.0, y0 + 88.0), s.x, 88, INK, HORIZONTAL_ALIGNMENT_CENTER)
			_draw_best_badge(ui, cx, y0 + 102.0, ui._new_best, ui._best)
			_draw_tricolor_rule(ui, cx, y0 + 156.0, s.x - 84.0, 4.0)
			var cols3: Array = [["WAVE", wave_s], ["TIME", time_s], ["CARS", cars_s]]
			var cw3: float = (s.x - 72.0) / 3.0
			for i in 3:
				var cx3: float = 36.0 + float(i) * cw3
				ui._text_b(str(cols3[i][1]), Vector2(cx3, y0 + 214.0), cw3, 30, INK, HORIZONTAL_ALIGNMENT_CENTER)
				ui._text_m(str(cols3[i][0]), Vector2(cx3, y0 + 236.0), cw3, 11, MUTED_INK, HORIZONTAL_ALIGNMENT_CENTER)
			_draw_light_sparkline(ui, Rect2(36.0, y0 + 272.0, s.x - 72.0, 142.0), false)
			var bw3: float = minf(s.x - 88.0, 300.0)
			ui._retry_btn = Rect2(cx - bw3 * 0.5, s.y - bot - 118.0, bw3, 62.0)
			if show_btn:
				_draw_retry_pill(ui, ui._retry_btn, INK, Color(0.10, 0.12, 0.15, 0.25))

		4: # TICKER_RIBBON — lower-60% receipt sheet (top 40% shows final city!)
			ui.draw_rect(Rect2(Vector2.ZERO, s), Color("1e232c", 0.26))
			var sh4: float = minf(s.y * 0.62, 560.0) + bot
			var sheet4 := Rect2(0.0, s.y - sh4, s.x, sh4 + 24.0)
			_shadow_rrect(ui, sheet4, 28.0, CREAM, Color(0, 0, 0, 0), 0.0, 0.20, -4.0)
			ui._rrect(Rect2(cx - 22.0, sheet4.position.y + 10.0, 44.0, 4.0), Color(INK, 0.18), 2.0)
			ui._text_b(msg, Vector2(0.0, sheet4.position.y + 44.0), s.x, 13, CORAL, HORIZONTAL_ALIGNMENT_CENTER)
			ui._text_b(str(score), Vector2(0.0, sheet4.position.y + 114.0), s.x, 70, INK, HORIZONTAL_ALIGNMENT_CENTER)
			_draw_best_badge(ui, cx, sheet4.position.y + 126.0, ui._new_best, ui._best)
			var chips4: Array = [["WAVE", wave_s], ["TIME", time_s], ["CARS", cars_s], ["COMBO", combo_s]]
			var chip_w: float = (s.x - 48.0 - 24.0) / 4.0
			for i in 4:
				var cr := Rect2(24.0 + float(i) * (chip_w + 8.0), sheet4.position.y + 178.0, chip_w, 56.0)
				ui._rrect(cr, Color(INK, 0.05), 14.0)
				ui._text_b(str(chips4[i][1]), Vector2(cr.position.x, cr.position.y + 29.0), cr.size.x, 18, INK, HORIZONTAL_ALIGNMENT_CENTER)
				ui._text_m(str(chips4[i][0]), Vector2(cr.position.x, cr.position.y + 46.0), cr.size.x, 9, MUTED_INK, HORIZONTAL_ALIGNMENT_CENTER)
			_draw_light_sparkline(ui, Rect2(24.0, sheet4.position.y + 252.0, s.x - 48.0, 108.0), true)
			ui._retry_btn = Rect2(28.0, s.y - bot - 88.0, s.x - 56.0, 60.0)
			if show_btn:
				_draw_retry_pill(ui, ui._retry_btn, MINT, Color(0.12, 0.44, 0.29, 0.30))

		5: # THUMB_DOCK — lower-half floating summary deck over visible city
			ui.draw_rect(Rect2(Vector2.ZERO, s), Color("1e232c", 0.34))
			var dw5: float = minf(s.x - 32.0, 412.0)
			var dh5: float = 416.0
			var deck5 := Rect2(cx - dw5 * 0.5, s.y - bot - dh5 - 24.0, dw5, dh5)
			_shadow_rrect(ui, deck5, 28.0, CREAM, HAIRLINE, 1.0, 0.22, 5.0)
			ui._text_b(msg, Vector2(deck5.position.x, deck5.position.y + 34.0), deck5.size.x, 12, CORAL, HORIZONTAL_ALIGNMENT_CENTER)
			ui._text_b(str(score), Vector2(deck5.position.x, deck5.position.y + 98.0), deck5.size.x, 66, INK, HORIZONTAL_ALIGNMENT_CENTER)
			_draw_best_badge(ui, cx, deck5.position.y + 108.0, ui._new_best, ui._best)
			var chips5: Array = [["WAVE", wave_s], ["TIME", time_s], ["CARS", cars_s]]
			var cw5: float = (deck5.size.x - 48.0 - 16.0) / 3.0
			for i in 3:
				var cr5 := Rect2(deck5.position.x + 24.0 + float(i) * (cw5 + 8.0), deck5.position.y + 154.0, cw5, 54.0)
				ui._rrect(cr5, Color(INK, 0.05), 14.0)
				ui._text_b(str(chips5[i][1]), Vector2(cr5.position.x, cr5.position.y + 28.0), cr5.size.x, 18, INK, HORIZONTAL_ALIGNMENT_CENTER)
				ui._text_m(str(chips5[i][0]), Vector2(cr5.position.x, cr5.position.y + 45.0), cr5.size.x, 9, MUTED_INK, HORIZONTAL_ALIGNMENT_CENTER)
			_draw_light_sparkline(ui, Rect2(deck5.position.x + 24.0, deck5.position.y + 224.0, deck5.size.x - 48.0, 92.0), true)
			ui._retry_btn = Rect2(deck5.position.x + 20.0, deck5.end.y - 78.0, deck5.size.x - 40.0, 58.0)
			if show_btn:
				_draw_retry_pill(ui, ui._retry_btn, MINT, Color(0.12, 0.44, 0.29, 0.30))


static func _draw_best_badge(ui, cx: float, y: float, is_new_best: bool, best: int) -> void:
	if is_new_best:
		var br := Rect2(cx - 58.0, y, 116.0, 26.0)
		ui._rrect(br, GOLD, 13.0)
		ui._text_b("NEW BEST!", Vector2(br.position.x, br.position.y + 18.0), br.size.x, 12, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	elif best > 0:
		ui._text_m("BEST %d" % best, Vector2(cx - 80.0, y + 18.0), 160.0, 13, MUTED_INK, HORIZONTAL_ALIGNMENT_CENTER)


static func _draw_retry_pill(ui, r: Rect2, bg: Color, shadow_col: Color) -> void:
	ui._rrect(Rect2(r.position + Vector2(0.0, 4.0), r.size), shadow_col, r.size.y * 0.5)
	ui._rrect(r, bg, r.size.y * 0.5)
	ui._text_b("PLAY AGAIN", Vector2(r.position.x, r.get_center().y + 8.0), r.size.x, 22, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
