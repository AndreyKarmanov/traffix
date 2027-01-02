extends Node2D
## Traffix v2 mobile-first UI:
## Live title screen, safe-area inset HUD with combo pill & wave progress,
## thumb-friendly 1-of-3 Bargain Draft overlay, tap-or-drag placement with Back button,
## Pause/Settings menu, upgraded Game Over screen, and true multi-touch input.

const Run = preload("res://sim/run.gd")
const UiStyles = preload("res://render/ui_styles.gd")

enum UiStyle { BASELINE, MOTORWAY_DIAL, FLOATING_ISLANDS, INK_TYPOGRAPHIC, TICKER_RIBBON, THUMB_DOCK }
const UI_STYLE_NAMES := [
	"Current Dark Bars",
	"Motorway Clock",
	"Paper Capsules",
	"Swiss Transit Ink",
	"Slim Paper Strip",
	"Thumb Deck",
]

const HEADER_H := 72.0
const BAR_H := 42.0
const INK := Color("2f3540")
const CREAM := Color("faf7f0")
const GOLD := Color("e8a838")
const CORAL := Color("e05a4f")
const MINT := Color("34b87a")

var run
var view
var main
var sfx
var _font_bold: Font
var _font_med: Font
var _safe_top := 0.0
var _safe_bottom := 0.0
var _hover := -1
var _targets: Array = []
var _links: Array = []
var _kind := ""
var _clock := 0.0
var _over_clock := 0.0
var _score_shown := 0
var _bump := 0.0
var _best := 0
var _new_best := false
var _prev_state := Run.State.TITLE
var _active_touch := -1 # finger index used for placement aim
var _draft_rects: Array = []
var _play_btn := Rect2()
var _pause_btn := Rect2()
var _back_btn := Rect2()
var _later_btn := Rect2()
var _pause_btns: Dictionary = {}
var _retry_btn := Rect2()
var _debug_open := false
var _debug_close_btn := Rect2()
const DEBUG_HIST_CAP := 120
var _dbg_ft_ms := PackedFloat32Array()
var _dbg_head := 0
var _dbg_count := 0
var _dbg_sample_accum := 0.0
var _shared_sb := StyleBoxFlat.new()
var _shared_stripe_sb := StyleBoxFlat.new()
var _last_ui_sig := 0
var _ui_dirty := true
var ui_style: int = UiStyle.FLOATING_ISLANDS
var _toast_msg := ""
var _toast_col := MINT
var _toast_timer := 0.0
var _toast_elapsed := 0.0
var _draft_fade := 0.0
var _placing_fade := 0.0


func toggle_debug() -> void:
	_debug_open = not _debug_open
	if _debug_open and _dbg_ft_ms.size() != DEBUG_HIST_CAP:
		_dbg_ft_ms.resize(DEBUG_HIST_CAP)
		_dbg_ft_ms.fill(16.67)
		_dbg_head = 0
		_dbg_count = 0
		_dbg_sample_accum = 0.0
	_ui_dirty = true
	queue_redraw()


func set_ui_style(style: int) -> void:
	ui_style = clampi(style, 0, UI_STYLE_NAMES.size() - 1)
	_layout()
	_ui_dirty = true
	queue_redraw()


func snap_ui_state() -> void:
	_bump = 0.0
	_toast_timer = 0.0
	_clock = 0.0
	if run != null:
		_score_shown = run.world.score()
	_layout()
	_ui_dirty = true
	queue_redraw()


func show_toast(msg: String, col: Color = MINT) -> void:
	_toast_msg = msg
	_toast_col = col
	_toast_timer = 2.6
	_toast_elapsed = 0.0
	_ui_dirty = true
	queue_redraw()


func setup(p_run, p_view, p_main, best := 0, p_sfx = null) -> void:
	run = p_run
	view = p_view
	main = p_main
	sfx = p_sfx
	_best = best
	_new_best = false
	_over_clock = 0.0
	_score_shown = 0
	_draft_fade = 0.0
	_placing_fade = 0.0
	_prev_state = run.state
	_clear_placing()
	_layout()


func _ready() -> void:
	_font_bold = load("res://assets/fonts/NotoSans-Bold.ttf")
	_font_med = load("res://assets/fonts/NotoSans-Medium.ttf")
	if _font_bold == null:
		_font_bold = ThemeDB.fallback_font
	if _font_med == null:
		_font_med = ThemeDB.fallback_font
	get_viewport().size_changed.connect(_layout)


func _size() -> Vector2:
	return get_viewport_rect().size


func _layout() -> void:
	if view == null:
		return
	var s := _size()
	_safe_top = 0.0
	_safe_bottom = 0.0
	if OS.has_feature("mobile"):
		var win_size := Vector2(DisplayServer.window_get_size())
		var safe := DisplayServer.get_display_safe_area()
		if win_size.y > 0.0 and safe.size.y > 0:
			var scale_y := s.y / win_size.y
			_safe_top = clampf(safe.position.y * scale_y, 0.0, 64.0)
			_safe_bottom = clampf((win_size.y - safe.end.y) * scale_y, 0.0, 48.0)
	var top := HEADER_H + _safe_top
	var bot := BAR_H + _safe_bottom
	if run != null and run.state == Run.State.TITLE:
		view.view_rect = Rect2(0, 0, s.x, s.y)
	elif ui_style == UiStyle.BASELINE:
		view.view_rect = Rect2(0, top, s.x, maxf(100.0, s.y - top - bot))
	elif ui_style == UiStyle.TICKER_RIBBON:
		var r_top: float = 46.0 + _safe_top
		var r_bot: float = _safe_bottom
		view.view_rect = Rect2(0, r_top, s.x, maxf(100.0, s.y - r_top - r_bot))
	elif ui_style == UiStyle.THUMB_DOCK:
		var t_top: float = _safe_top + 64.0
		var t_bot: float = _safe_bottom + 72.0
		view.view_rect = Rect2(0, t_top, s.x, maxf(100.0, s.y - t_top - t_bot))
	else:
		var m_top: float = _safe_top + 64.0
		var m_bot: float = _safe_bottom + 24.0
		view.view_rect = Rect2(0, m_top, s.x, maxf(100.0, s.y - m_top - m_bot))
	_ui_dirty = true


func _clear_placing() -> void:
	_hover = -1
	_targets = []
	_links = []
	_kind = ""
	if view != null:
		view.highlight = {}
		view.build_spots = []
		view.build_preview = {}
		view.build_links = []
		view.build_link_hover = -1


func _process(delta: float) -> void:
	_clock += delta
	var animating: bool = false
	if _bump > 0.0:
		_bump = maxf(_bump - delta * 4.5, 0.0)
		animating = true
	if _toast_timer > 0.0:
		_toast_elapsed += delta
		_toast_timer = maxf(_toast_timer - delta, 0.0)
		animating = true
	if _debug_open:
		if _dbg_ft_ms.size() != DEBUG_HIST_CAP:
			_dbg_ft_ms.resize(DEBUG_HIST_CAP)
			_dbg_ft_ms.fill(16.67)
		var ms: float = delta * 1000.0
		_dbg_ft_ms[_dbg_head] = ms
		_dbg_head = (_dbg_head + 1) % DEBUG_HIST_CAP
		_dbg_count = mini(_dbg_count + 1, DEBUG_HIST_CAP)
		_dbg_sample_accum += delta
		animating = true
	if run != null:
		var prev_df: float = _draft_fade
		if run.state == Run.State.DRAFTING:
			_draft_fade = move_toward(_draft_fade, 1.0, delta / 0.18)
		else:
			_draft_fade = move_toward(_draft_fade, 0.0, delta / 0.16)
		if _draft_fade != prev_df:
			animating = true
		var prev_pf: float = _placing_fade
		if run.state == Run.State.PLACING:
			_placing_fade = move_toward(_placing_fade, 1.0, delta / 0.16)
		else:
			_placing_fade = move_toward(_placing_fade, 0.0, delta / 0.14)
		if _placing_fade != prev_pf:
			animating = true
		var score: int = run.world.score()
		if score != _score_shown:
			_score_shown = score
			_bump = 1.0
			animating = true
		if run.state == Run.State.OVER:
			_over_clock += delta
			if score > _best and not _new_best:
				_new_best = _best > 0
			animating = true
		elif run.state == Run.State.TITLE:
			animating = true
		if run.state == Run.State.PLACING and _prev_state != Run.State.PLACING:
			_begin_placing()
			animating = true
		elif run.state != Run.State.PLACING and _prev_state == Run.State.PLACING:
			_clear_placing()
			animating = true
		if run.state != _prev_state:
			_prev_state = run.state
			_layout()
			animating = true
		if view != null:
			view.pickups = run.pickups
			view.show_first_tap_hint = (run.state == Run.State.PLAYING and not run._first_tap_done and run.wave == 1)
		if run.world.combo > 1 or not run.world._ambulances.is_empty():
			animating = true
		var sig: int = score * 31
		sig = (sig * 31) ^ int(run.state)
		sig = (sig * 31) ^ int(run.world.lives)
		sig = (sig * 31) ^ int(run.wave)
		sig = (sig * 31) ^ int(round(run.wave_progress() * 100.0))
		sig = (sig * 31) ^ int(run.world.combo)
		sig = (sig * 31) ^ int(_hover + 2)
		sig = (sig * 31) ^ (1 if run._first_tap_done else 0)
		sig = (sig * 31) ^ (2 if not run.pickups.is_empty() else 0)
		if sfx != null:
			sig = (sig * 31) ^ (4 if sfx.muted else 0)
			sig = (sig * 31) ^ (8 if sfx.haptics_enabled else 0)
		if sig != _last_ui_sig:
			_last_ui_sig = sig
			animating = true
	if _ui_dirty or animating:
		_ui_dirty = false
		queue_redraw()


# --- Input (True Multi-Touch + Desktop Mouse, zero double-firing) -------------

func _unhandled_input(event: InputEvent) -> void:
	if run == null:
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			if run.state == Run.State.PLACING:
				_active_touch = event.index
			_press(event.position)
		else:
			if event.index == _active_touch or run.state == Run.State.PLACING:
				_active_touch = -1
				_release(event.position)
	elif event is InputEventScreenDrag:
		if run.state == Run.State.PLACING and (event.index == _active_touch or _active_touch == -1):
			_aim(event.position)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_press(event.position)
		else:
			_release(event.position)
	elif event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		if run.state == Run.State.PLACING:
			_aim(event.position)


func _press(pos: Vector2) -> void:
	if _debug_open and _debug_close_btn.has_point(pos):
		toggle_debug()
		return
	match run.state:
		Run.State.TITLE:
			if _play_btn.has_point(pos):
				if sfx != null:
					sfx.play_card_pick()
				main.start_from_title()
		Run.State.OVER:
			if _over_clock > 0.6 and (_retry_btn.has_point(pos) or pos.y > _size().y * 0.7):
				if sfx != null:
					sfx.play_card_pick()
				main.new_game(false)
		Run.State.PAUSED:
			if _pause_btns.get("resume", Rect2()).has_point(pos):
				run.resume()
			elif _pause_btns.get("sound", Rect2()).has_point(pos):
				if sfx != null:
					sfx.toggle_mute()
				_ui_dirty = true
			elif _pause_btns.get("haptics", Rect2()).has_point(pos):
				if sfx != null:
					sfx.toggle_haptics()
				_ui_dirty = true
			elif _pause_btns.get("debug", Rect2()).has_point(pos):
				if sfx != null:
					sfx.play_card_pick()
				toggle_debug()
			elif _pause_btns.get("restart", Rect2()).has_point(pos):
				main.new_game(false)
			elif _pause_btns.get("menu", Rect2()).has_point(pos):
				main.new_game(true)
		Run.State.DRAFTING:
			if run.can_dismiss_draft() and _later_btn.has_point(pos):
				if sfx != null:
					sfx.play_card_pick()
				run.dismiss_draft()
				return
			for i in _draft_rects.size():
				if _draft_rects[i].has_point(pos):
					if sfx != null:
						sfx.play_card_pick()
					run.choose_draft(i)
					return
		Run.State.PLACING:
			if _back_btn.has_point(pos):
				if sfx != null:
					sfx.play_card_pick()
				run.cancel_placing()
				return
			_aim(pos)
		Run.State.PLAYING, Run.State.EXPANDING:
			if _pause_btn.has_point(pos):
				run.pause()
				return
			var wp: Vector2 = view.screen_to_world(pos)
			if run.tap_pickup(wp):
				if sfx != null:
					sfx.play_card_pick()
				return
			if run.world.tap_hazard(wp):
				return
			var id: int = run.world.nearest_tappable(wp, 18.0)
			var lot_d := INF
			for h in run.world.houses:
				if h.can_manual_release():
					lot_d = minf(lot_d, run.world.house_center(h).distance_to(wp))
			var light_d := INF
			if id >= 0:
				var ln = run.world.intersections[id]
				light_d = ln.pos.distance_to(wp)
				if ln.linked_partner != null:
					light_d = minf(light_d, minf(ln.linked_partner.pos.distance_to(wp), ln.link_center().distance_to(wp)))
			if lot_d <= 10.5 and lot_d < light_d:
				if run.world.tap_parking_lot(wp, 10.5):
					if sfx != null:
						sfx.play_tap()
					return
			if id >= 0:
				run.mark_first_tap()
				run.world.tap_light(id)


func _release(pos: Vector2) -> void:
	if run.state != Run.State.PLACING:
		return
	if _back_btn.has_point(pos):
		return
	_aim(pos)
	match _kind:
		"link":
			if _hover >= 0 and run.place_link(_links[_hover]):
				_clear_placing()
		_:
			if _hover >= 0 and run.place_target(_hover):
				_clear_placing()


func _begin_placing() -> void:
	_clear_placing()
	var def: Dictionary = run.card_def(run.placing)
	_kind = def.get("target", "")
	if _kind == "link":
		_links = run.world.road_candidates()
		view.build_links = _links
	else:
		_targets = run.valid_targets(run.placing)
		view.highlight = {"kind": _kind, "ids": _targets, "hover": -1}


func _aim(pos: Vector2) -> void:
	if _kind == "link":
		_hover = -1
		var best := 68.0
		for i in _links.size():
			var d: float = view.to_screen(_links[i].mid).distance_to(pos)
			if d < best:
				best = d
				_hover = i
		view.build_link_hover = _hover
	else:
		_hover = view.pick_target(_kind, _targets, pos)
		view.highlight.hover = _hover


# --- Drawing ------------------------------------------------------------------

func _draw() -> void:
	if run == null:
		return
	var s := _size()
	if ui_style != UiStyle.BASELINE:
		UiStyles.draw(self, s, ui_style)
		if _debug_open:
			_draw_debug_overlay(s)
		return
	match run.state:
		Run.State.TITLE:
			_draw_title(s)
		Run.State.OVER:
			_draw_header(s)
			_draw_game_over(s)
		Run.State.PAUSED:
			_draw_header(s)
			_draw_bottom_bar(s)
			_draw_pause(s)
		Run.State.DRAFTING:
			_draw_header(s)
			_draw_bottom_bar(s)
			_draw_draft(s)
		Run.State.PLACING:
			_draw_header(s)
			_draw_placing_prompt(s)
		_:
			_draw_header(s)
			_draw_bottom_bar(s)
			if _draft_fade > 0.01:
				draw_rect(Rect2(Vector2.ZERO, s), Color(0.11, 0.13, 0.17, 0.78 * _draft_fade))
			if _toast_timer > 0.0:
				_draw_toast(s)
	if _debug_open:
		_draw_debug_overlay(s)


func _draw_toast(s: Vector2) -> void:
	var fade_in := clampf(_toast_elapsed / 0.22, 0.0, 1.0)
	var fade_out := clampf(_toast_timer / 0.45, 0.0, 1.0)
	var a := minf(fade_in, fade_out)
	var slide := (1.0 - fade_in) * -8.0
	var w := clampf(_toast_msg.length() * 9.5 + 36.0, 180.0, s.x - 48.0)
	var r := Rect2(s.x * 0.5 - w * 0.5, HEADER_H + _safe_top + 14.0 + slide, w, 36.0)
	_rrect(r, Color(INK, 0.88 * a), 18.0, Color(_toast_col, 0.9 * a), 1.5)
	_text_b(_toast_msg, Vector2(r.position.x, r.position.y + 24.0), r.size.x, 14, Color(1, 1, 1, a), HORIZONTAL_ALIGNMENT_CENTER)


func _rrect(r: Rect2, col: Color, radius: float = 14.0, border_col: Color = Color(0, 0, 0, 0), border_w: float = 0.0) -> void:
	var sb: StyleBoxFlat = _shared_sb
	sb.bg_color = col
	var rad: int = int(radius)
	sb.corner_radius_top_left = rad
	sb.corner_radius_top_right = rad
	sb.corner_radius_bottom_right = rad
	sb.corner_radius_bottom_left = rad
	if border_w > 0.0:
		var bw: int = maxi(1, int(border_w))
		sb.border_color = border_col
		sb.border_width_left = bw
		sb.border_width_top = bw
		sb.border_width_right = bw
		sb.border_width_bottom = bw
	else:
		sb.border_width_left = 0
		sb.border_width_top = 0
		sb.border_width_right = 0
		sb.border_width_bottom = 0
	draw_style_box(sb, r)


func _text_b(t: String, pos: Vector2, width: float, size: int, col: Color, align := HORIZONTAL_ALIGNMENT_LEFT, shadow: bool = false) -> void:
	if shadow:
		draw_string(_font_bold, pos + Vector2(0, 2), t, align, width, size, Color(0, 0, 0, 0.38))
	draw_string(_font_bold, pos, t, align, width, size, col)


func _text_m(t: String, pos: Vector2, width: float, size: int, col: Color, align := HORIZONTAL_ALIGNMENT_LEFT) -> void:
	draw_string(_font_med, pos, t, align, width, size, col)


func _draw_title(s: Vector2) -> void:
	# Seamless edge-to-edge meadow: subtle soft pill/glow behind logo text instead of hard bars
	var cy := _safe_top + 86.0
	var cx := s.x * 0.5
	var glow := PackedColorArray([Color(0.12, 0.15, 0.18, 0.34), Color(0.12, 0.15, 0.18, 0.0)])
	for i in 12:
		var t0 := float(i) / 12.0
		var a := (1.0 - t0) * 0.22
		draw_rect(Rect2(0, t0 * 220.0 + (0.0 if i > 0 else 0.0), s.x, 220.0 / 12.0 + 1.0), Color(0.14, 0.17, 0.19, a))
	for i in 10:
		var t0 := float(i) / 10.0
		var a := t0 * 0.2
		var by := s.y - 190.0 - _safe_bottom + t0 * (190.0 + _safe_bottom)
		draw_rect(Rect2(0, by, s.x, 20.0), Color(0.14, 0.17, 0.19, a))
	var _unused_glow := glow

	# Traffic-light triad emblem
	_rrect(Rect2(cx - 56, cy - 20, 112, 40), INK, 20.0)
	draw_circle(Vector2(cx - 32, cy), 11, Color("ff4d4d"))
	draw_circle(Vector2(cx, cy), 11, Color("ffd23f"))
	draw_circle(Vector2(cx + 32, cy), 11, Color("3de060"))

	draw_string(_font_bold, Vector2(0, cy + 88), "TRAFFIX", HORIZONTAL_ALIGNMENT_CENTER, s.x, 66, Color(INK, 0.52))
	_text_b("TRAFFIX", Vector2(0, cy + 84), s.x, 66, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	_rrect(Rect2(cx - 134, cy + 96, 268, 30), Color(INK, 0.52), 15.0)
	_text_m("keep the little town flowing", Vector2(0, cy + 117), s.x, 16, Color(1, 1, 1, 0.96), HORIZONTAL_ALIGNMENT_CENTER)

	if _best > 0:
		var br := Rect2(cx - 88, s.y - 210 - _safe_bottom, 176, 38)
		_rrect(br, Color(INK, 0.85), 19.0)
		_text_b("BEST  %d" % _best, Vector2(br.position.x, br.position.y + 26), br.size.x, 18, GOLD, HORIZONTAL_ALIGNMENT_CENTER)

	var pw := minf(s.x - 84.0, 320.0)
	_play_btn = Rect2(cx - pw * 0.5, s.y - 148 - _safe_bottom, pw, 72)
	var pulse := 1.0 + 0.02 * sin(_clock * 4.0)
	var pr := _play_btn.grow((pulse - 1.0) * 24.0)
	_rrect(Rect2(pr.position + Vector2(0, 6), pr.size), Color("1e6e4b"), 36.0)
	_rrect(pr, MINT, 36.0)
	_text_b("PLAY", Vector2(pr.position.x, pr.position.y + 48), pr.size.x, 32, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)


func _draw_header(s: Vector2) -> void:
	var h := HEADER_H + _safe_top
	draw_rect(Rect2(0, 0, s.x, h), Color(INK, 0.95))
	var y0 := _safe_top

	# Score + animated combo badge
	var score: int = run.world.score()
	var sc_size := 34 + int(8.0 * _bump)
	_text_b(str(score), Vector2(18, y0 + 44), 140, sc_size, GOLD if _bump > 0.0 else Color.WHITE)
	if run.world.combo > 1:
		var ccol := GOLD if run.world.combo < 5 else CORAL
		var pill := Rect2(18, y0 + 50, 56, 20)
		_rrect(pill, ccol, 10.0)
		_text_b("x%d" % run.world.combo, Vector2(pill.position.x, pill.position.y + 15), pill.size.x, 13, INK, HORIZONTAL_ALIGNMENT_CENTER)
		var ck := clampf(run.world.combo_timer / maxf(run.world.tuning.combo_window, 0.1), 0.0, 1.0)
		draw_rect(Rect2(80, y0 + 58, 44 * ck, 4), ccol)
	else:
		_text_m("BEST %d" % maxi(_best, score), Vector2(18, y0 + 64), 120, 12, Color(1, 1, 1, 0.55))

	# Center: Ambulance urgent bar OR Wave progress bar
	var amb = null
	for car in run.world._ambulances:
		if amb == null or car.deadline < amb.deadline:
			amb = car
	var cx := s.x * 0.5
	if amb != null:
		var k := clampf(amb.deadline / maxf(amb.deadline_max, 0.1), 0.0, 1.0)
		var r := Rect2(cx - 82, y0 + 22, 164, 30)
		var late := k < 0.32
		var acol := Color("3d8bff") if not late else (Color("ff3b30") if fmod(_clock, 0.35) < 0.18 else Color("ff8a80"))
		_rrect(r, Color(1, 1, 1, 0.15), 15.0)
		_rrect(Rect2(r.position, Vector2(maxf(20.0, r.size.x * k), r.size.y)), acol, 15.0)
		_text_b("AMBULANCE %ds" % ceili(maxf(amb.deadline, 0.0)), Vector2(r.position.x, r.position.y + 20), r.size.x, 13, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	else:
		_text_b("WAVE %d" % run.wave, Vector2(cx - 80, y0 + 30), 160, 14, Color(1, 1, 1, 0.85), HORIZONTAL_ALIGNMENT_CENTER)
		var bar := Rect2(cx - 72, y0 + 38, 144, 12)
		_rrect(bar, Color(1, 1, 1, 0.16), 6.0)
		var wk: float = run.wave_progress()
		if wk > 0.02:
			_rrect(Rect2(bar.position, Vector2(maxf(12.0, bar.size.x * wk), bar.size.y)), GOLD, 6.0)
		_text_m("%d to next" % run.cars_to_next_wave(), Vector2(cx - 80, y0 + 66), 160, 12, Color(1, 1, 1, 0.55), HORIZONTAL_ALIGNMENT_CENTER)

	# Right: Pause button + Hearts
	_pause_btn = Rect2(s.x - 52, y0 + 18, 38, 38)
	_rrect(_pause_btn, Color(1, 1, 1, 0.12), 12.0)
	draw_rect(Rect2(_pause_btn.position + Vector2(12, 10), Vector2(4.5, 18)), Color.WHITE)
	draw_rect(Rect2(_pause_btn.position + Vector2(21.5, 10), Vector2(4.5, 18)), Color.WHITE)

	var lives: int = run.world.lives
	var maxl: int = maxi(lives, run.world.tuning.lives)
	for i in maxl:
		var hc := Vector2(s.x - 74 - i * 24, y0 + 38)
		_heart(hc, 8.5, Color("f04e7f") if i < lives else Color(1, 1, 1, 0.2))


func _draw_bottom_bar(s: Vector2) -> void:
	var h := BAR_H + _safe_bottom
	var y := s.y - h
	draw_rect(Rect2(0, y, s.x, h), Color(INK, 0.92))
	var has_ready_lot: bool = run.world.houses.any(func(hh): return hh.can_manual_release())
	if not run._first_tap_done and run.wave == 1:
		_text_m("Tap lights", Vector2(0, y + 27), s.x, 14, Color(1, 1, 1, 0.78), HORIZONTAL_ALIGNMENT_CENTER)
	elif not run.pickups.is_empty():
		_text_b("Tap + upgrade on map", Vector2(0, y + 27), s.x, 13, GOLD, HORIZONTAL_ALIGNMENT_CENTER)
	elif has_ready_lot:
		_text_m("Tap P lot to release cars", Vector2(0, y + 27), s.x, 13, Color(0.55, 0.92, 0.76, 0.92), HORIZONTAL_ALIGNMENT_CENTER)


func _draw_expand_banner(s: Vector2) -> void:
	var r := Rect2(s.x * 0.5 - 120, HEADER_H + _safe_top + 18, 240, 44)
	_rrect(r, Color(MINT, 0.95), 22.0)
	_text_b("TOWN GREW!", Vector2(r.position.x, r.position.y + 28), r.size.x, 17, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)


func _draw_draft(s: Vector2) -> void:
	var df: float = clampf(_draft_fade, 0.0, 1.0)
	draw_rect(Rect2(Vector2.ZERO, s), Color(0.11, 0.13, 0.17, 0.78 * df))
	var top_y := HEADER_H + _safe_top + 46.0
	_text_b("CHOOSE UPGRADE", Vector2(0, top_y), s.x, 28, Color(1, 1, 1, df), HORIZONTAL_ALIGNMENT_CENTER, true)

	_draft_rects.clear()
	var card_w := minf(s.x - 36.0, 460.0)
	var card_x := (s.x - card_w) * 0.5
	var n: int = run.draft_offers.size()
	var card_h := 118.0
	var gap := 16.0
	var total_h := n * card_h + (n - 1) * gap
	var bottom_reserve := 92.0 if run.can_dismiss_draft() else 40.0
	var start_y := maxf(top_y + 38.0, s.y - _safe_bottom - total_h - bottom_reserve)

	for i in n:
		var offer: Dictionary = run.draft_offers[i]
		var cdef: Dictionary = run.card_def(offer.card)
		var r := Rect2(card_x, start_y + (1.0 - df) * 14.0, card_w, card_h)
		start_y += card_h + gap
		_draft_rects.append(Rect2(card_x, start_y - (card_h + gap), card_w, card_h))

		# Card shadow + clean cream container + Mint left accent stripe
		_rrect(Rect2(r.position + Vector2(0, 6), r.size), Color(0, 0, 0, 0.36 * df), 20.0)
		_rrect(r, Color(CREAM, df), 20.0)
		var stripe: StyleBoxFlat = _shared_stripe_sb
		stripe.bg_color = Color(MINT, df)
		stripe.corner_radius_top_left = 20
		stripe.corner_radius_bottom_left = 20
		stripe.corner_radius_top_right = 0
		stripe.corner_radius_bottom_right = 0
		stripe.border_width_left = 0
		stripe.border_width_top = 0
		stripe.border_width_right = 0
		stripe.border_width_bottom = 0
		draw_style_box(stripe, Rect2(r.position.x, r.position.y, 10.0, r.size.y))

		var cy := r.position.y + r.size.y * 0.5
		var col := Color(cdef.get("color", "3a7fc9"))
		var ic := Vector2(r.position.x + 58.0, cy)
		draw_circle(ic, 31.0, Color(col, df))
		_card_icon(offer.card, ic, 12.5)

		var text_x := r.position.x + 104.0
		var text_w := r.size.x - 120.0
		_text_b(cdef.get("name", offer.card), Vector2(text_x, cy - 5.0), text_w, 22, Color(INK, df))
		_text_m(cdef.get("desc", ""), Vector2(text_x, cy + 21.0), text_w, 15, Color(Color("434a57"), df))

	if run.can_dismiss_draft():
		_later_btn = Rect2(s.x * 0.5 - 78.0, s.y - _safe_bottom - 66.0, 156.0, 44.0)
		_rrect(_later_btn, Color(1, 1, 1, 0.16 * df), 22.0, Color(1, 1, 1, 0.35 * df), 1.5)
		_text_b("LATER", Vector2(_later_btn.position.x, _later_btn.position.y + 28.0), _later_btn.size.x, 15, Color(1, 1, 1, df), HORIZONTAL_ALIGNMENT_CENTER)
	else:
		_later_btn = Rect2()


func _draw_placing_prompt(s: Vector2) -> void:
	var pf: float = clampf(_placing_fade, 0.0, 1.0)
	var def: Dictionary = run.card_def(run.placing)
	var col := Color(def.get("color", "3a7fc9"))
	var y := HEADER_H + _safe_top - (1.0 - pf) * 14.0
	draw_rect(Rect2(0, y, s.x, 84), Color(INK, 0.92 * pf))
	draw_circle(Vector2(42, y + 42), 26, Color(col, pf))
	_card_icon(run.placing, Vector2(42, y + 42), 10.5)
	_text_b(def.get("name", "").to_upper(), Vector2(82, y + 36), s.x - 180, 22, Color(1, 1, 1, pf))
	var hint := "Tap a glowing junction" if _kind == "intersection" else ("Tap a glowing road" if _kind == "road" else "Tap a + to build a road")
	_text_m(hint, Vector2(82, y + 60), s.x - 180, 15, Color(GOLD, pf))

	_back_btn = Rect2(s.x - 92, y + 22, 76, 40)
	_rrect(_back_btn, Color(1, 1, 1, 0.16 * pf), 12.0)
	_text_b("BACK", Vector2(_back_btn.position.x, _back_btn.position.y + 26), _back_btn.size.x, 15, Color(1, 1, 1, pf), HORIZONTAL_ALIGNMENT_CENTER)


func _draw_pause(s: Vector2) -> void:
	draw_rect(Rect2(Vector2.ZERO, s), Color(0.1, 0.12, 0.16, 0.78))
	var pw := minf(s.x - 80.0, 320.0)
	var px := (s.x - pw) * 0.5
	var py := s.y * 0.20
	_rrect(Rect2(px - 20, py - 24, pw + 40, 484), CREAM, 26.0)
	_text_b("PAUSED", Vector2(px, py + 24), pw, 32, INK, HORIZONTAL_ALIGNMENT_CENTER)
	var sound_txt := "SOUND: OFF" if (sfx != null and sfx.muted) else "SOUND: ON"
	var hap_txt := "HAPTICS: OFF" if (sfx != null and not sfx.haptics_enabled) else "HAPTICS: ON"
	var dbg_txt := "DEBUG: ON" if _debug_open else "DEBUG: OFF"
	var items := [
		["resume", "RESUME", MINT],
		["sound", sound_txt, Color("4895ef")],
		["haptics", hap_txt, Color("4895ef")],
		["debug", dbg_txt, Color("374151") if not _debug_open else GOLD],
		["restart", "RESTART RUN", Color("f08a24")],
		["menu", "MAIN MENU", Color("6b7280")],
	]
	_pause_btns.clear()
	for i in items.size():
		var r := Rect2(px, py + 58 + i * 64, pw, 50)
		_pause_btns[items[i][0]] = r
		_rrect(r, items[i][2], 14.0)
		_text_b(items[i][1], Vector2(r.position.x, r.position.y + 32), r.size.x, 18, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)


func _draw_game_over(s: Vector2) -> void:
	var w: Dictionary = run.world.stats
	draw_rect(Rect2(Vector2.ZERO, s), Color(0.11, 0.13, 0.17, 0.94))
	var y0 := _safe_top + 66.0
	var msg := "BACKED UP!" if run.world.overflowed else "OUT OF LIVES"
	_text_b(msg, Vector2(0, y0), s.x, 34, Color("ff6e6a"), HORIZONTAL_ALIGNMENT_CENTER)
	_text_b(str(run.world.score()), Vector2(0, y0 + 78), s.x, 76, GOLD, HORIZONTAL_ALIGNMENT_CENTER)
	var sub := "NEW BEST!" if _new_best else ("best %d" % _best if _best > 0 else "points")
	_text_m(sub, Vector2(0, y0 + 108), s.x, 19, Color(1, 1, 1, 0.85), HORIZONTAL_ALIGNMENT_CENTER)

	var t: int = int(run.world.time)
	var rows := [
		["Wave reached", str(run.wave)],
		["Survived", "%d:%02d" % [t / 60, t % 60]],
		["Cars safe", str(w.completed)],
		["Best combo", "x%d" % run.world.best_combo],
		["Clutch saves", str(w.close_calls)],
		["Queue flushes", str(run.world.flushes)],
		["Truck deliveries", str(run.world.delivery_count)],
		["Ambulances saved", str(w.ambulances)],
	]
	var y := y0 + 156.0
	for row in rows:
		_text_m(row[0], Vector2(44, y), 240, 19, Color(1, 1, 1, 0.78))
		_text_b(row[1], Vector2(s.x - 244, y), 200, 21, Color.WHITE, HORIZONTAL_ALIGNMENT_RIGHT)
		y += 33.0
	_draw_graph(Rect2(34, y + 18, s.x - 68, 128))

	var bw := minf(s.x - 84.0, 320.0)
	_retry_btn = Rect2(s.x * 0.5 - bw * 0.5, s.y - 118 - _safe_bottom, bw, 68)
	if _over_clock > 0.6:
		_rrect(Rect2(_retry_btn.position + Vector2(0, 5), _retry_btn.size), Color("1e6e4b"), 34.0)
		_rrect(_retry_btn, MINT, 34.0)
		_text_b("PLAY AGAIN", Vector2(_retry_btn.position.x, _retry_btn.position.y + 44), _retry_btn.size.x, 26, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)


func _draw_graph(r: Rect2) -> void:
	_rrect(r, Color(1, 1, 1, 0.08), 14.0)
	_text_m("Traffic on the road", r.position + Vector2(14, 24), 260, 14, Color(1, 1, 1, 0.7))
	var h: Array = run.world.history
	if h.size() < 2:
		return
	var peak := 1.0
	for e in h:
		peak = maxf(peak, e[1])
	var t_end: float = maxf(h.back()[0], 0.1)
	var pts := PackedVector2Array()
	pts.append(Vector2(r.position.x + 8, r.end.y - 6))
	for e in h:
		pts.append(Vector2(r.position.x + 8 + (r.size.x - 16) * e[0] / t_end, r.end.y - 6 - (r.size.y - 38.0) * e[1] / peak))
	pts.append(Vector2(r.end.x - 8, r.end.y - 6))
	draw_colored_polygon(pts, Color(1.0, 0.78, 0.25, 0.32))
	draw_polyline(pts.slice(1, pts.size() - 1), GOLD, 3.0)
	_text_b("peak %d" % int(peak), Vector2(r.end.x - 110, r.position.y + 24), 96, 14, GOLD, HORIZONTAL_ALIGNMENT_RIGHT)


func _heart(c: Vector2, r: float, col: Color) -> void:
	draw_circle(c + Vector2(-r * 0.5, -r * 0.3), r * 0.55, col)
	draw_circle(c + Vector2(r * 0.5, -r * 0.3), r * 0.55, col)
	draw_colored_polygon(PackedVector2Array([c + Vector2(-r * 1.02, -r * 0.05), c + Vector2(r * 1.02, -r * 0.05), c + Vector2(0, r * 1.05)]), col)


func _card_icon(id: String, c: Vector2, r: float) -> void:
	var w := Color.WHITE
	match id:
		"right_on_red":
			# Combined straight + right-turn lane arrow matching the painted asphalt marking
			var sx := c.x - r * 0.38
			draw_line(Vector2(sx, c.y + r * 0.95), Vector2(sx, c.y - r * 0.65), w, 3.8)
			draw_colored_polygon(PackedVector2Array([
				Vector2(sx, c.y - r * 1.15),
				Vector2(sx - r * 0.48, c.y - r * 0.42),
				Vector2(sx + r * 0.48, c.y - r * 0.42),
			]), w)
			draw_line(Vector2(sx, c.y + r * 0.22), Vector2(c.x + r * 0.62, c.y - r * 0.22), w, 3.6)
			draw_colored_polygon(PackedVector2Array([
				Vector2(c.x + r * 1.05, c.y - r * 0.48),
				Vector2(c.x + r * 0.26, c.y - r * 0.56),
				Vector2(c.x + r * 0.62, c.y + r * 0.16),
			]), w)
		"siren_override":
			# Flat medical cross (+) matching the intersection stencil
			draw_rect(Rect2(c + Vector2(-r * 0.28, -r * 1.0), Vector2(r * 0.56, r * 2.0)), w)
			draw_rect(Rect2(c + Vector2(-r * 1.0, -r * 0.28), Vector2(r * 2.0, r * 0.56)), w)
		"fast_road":
			# Double speed chevrons (») matching the lane markings
			for off in [-r * 0.45, r * 0.35]:
				draw_line(c + Vector2(off - r * 0.4, -r * 0.75), c + Vector2(off + r * 0.35, 0), w, 4.0)
				draw_line(c + Vector2(off - r * 0.4, r * 0.75), c + Vector2(off + r * 0.35, 0), w, 4.0)
		"fast_intersection":
			# Diagonal box-junction hatch (X in a square) matching the intersection marking
			var h := r * 0.88
			draw_rect(Rect2(c - Vector2(h, h), Vector2(h * 2.0, h * 2.0)), w, false, 3.2)
			draw_line(c + Vector2(-h, -h), c + Vector2(h, h), w, 3.0)
			draw_line(c + Vector2(h, -h), c + Vector2(-h, h), w, 3.0)
		"patience":
			# Clock dial matching the curb corner stencil
			draw_arc(c, r * 1.02, 0.0, TAU, 24, w, 3.4)
			draw_line(c, c + Vector2(0.0, -r * 0.65), w, 3.2)
			draw_line(c, c + Vector2(r * 0.50, 0.0), w, 3.2)
		"extra_life":
			_heart(c, r * 1.1, w)
		_:
			draw_line(c + Vector2(-r * 1.3, r * 0.9), c + Vector2(r * 1.3, -r * 0.9), w, r * 0.9)


func _draw_debug_overlay(s: Vector2) -> void:
	var cw: float = minf(s.x - 24.0, 320.0)
	var ch: float = 178.0
	var x0: float = 12.0
	var y0: float = _safe_top + (78.0 if ui_style == UiStyle.BASELINE else 64.0)
	var panel := Rect2(x0, y0, cw, ch)
	_rrect(panel, Color(0.11, 0.13, 0.17, 0.88), 14.0, Color(1.0, 1.0, 1.0, 0.16), 1.0)

	# Close button (top-right)
	_debug_close_btn = Rect2(panel.end.x - 30.0, panel.position.y + 4.0, 26.0, 26.0)
	var xc: Vector2 = _debug_close_btn.get_center()
	draw_line(xc + Vector2(-5.0, -5.0), xc + Vector2(5.0, 5.0), Color(1, 1, 1, 0.7), 2.0, true)
	draw_line(xc + Vector2(5.0, -5.0), xc + Vector2(-5.0, 5.0), Color(1, 1, 1, 0.7), 2.0, true)

	# Compute ring buffer stats (avg/max frame time, min FPS)
	var n: int = _dbg_count
	var sum_ms: float = 0.0
	var max_ms: float = 0.0
	var cur_ms: float = 16.67
	if n > 0 and _dbg_ft_ms.size() == DEBUG_HIST_CAP:
		var latest_idx: int = (_dbg_head - 1 + DEBUG_HIST_CAP) % DEBUG_HIST_CAP
		cur_ms = _dbg_ft_ms[latest_idx]
		for i in n:
			var idx: int = (_dbg_head - n + i + DEBUG_HIST_CAP) % DEBUG_HIST_CAP
			var v: float = _dbg_ft_ms[idx]
			sum_ms += v
			if v > max_ms:
				max_ms = v
	var avg_ms: float = (sum_ms / float(n)) if n > 0 else cur_ms
	var fps_cur: int = int(round(Engine.get_frames_per_second()))
	var fps_avg: int = int(round(1000.0 / maxf(avg_ms, 0.1)))
	var draw_calls: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	var prims: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
	var mem_mb: float = float(Performance.get_monitor(Performance.MEMORY_STATIC)) / 1048576.0

	var stats: Dictionary = view.debug_stats() if (view != null and view.has_method("debug_stats")) else {}
	var gc: int = int(stats.get("ground_cars", 0))
	var bc: int = int(stats.get("bridge_cars", 0))
	var pa: int = int(stats.get("parking_anims", 0))
	var ptc: int = int(stats.get("particles", 0))
	var rrb: int = int(stats.get("road_rebuilds", 0))
	var brb: int = int(stats.get("building_rebuilds", 0))
	var srb: int = int(stats.get("scenery_rebuilds", 0))
	var bvc: int = int(stats.get("bevel_cache", 0))
	var proc_ms: float = float(stats.get("process_ms", 0.0))
	var drw_ms: float = float(stats.get("draw_ms", 0.0))
	var ppu: float = float(stats.get("ppu", 0.0))

	var fps_col: Color = MINT if fps_cur >= 55 else (GOLD if fps_cur >= 30 else CORAL)
	_text_b("DEBUG  %d FPS" % fps_cur, Vector2(x0 + 10.0, y0 + 20.0), cw - 44.0, 13, fps_col)
	_text_m("avg %d  |  %.1fms  pk %.1fms" % [fps_avg, avg_ms, max_ms], Vector2(x0 + 10.0, y0 + 36.0), cw - 20.0, 10, Color(1, 1, 1, 0.85))
	_text_m("draws %d  prims %d  mem %.1fMB" % [draw_calls, prims, mem_mb], Vector2(x0 + 10.0, y0 + 50.0), cw - 20.0, 10, Color(1, 1, 1, 0.78))
	_text_m("wv proc %.2fms  draw %.2fms  ppu %.1f" % [proc_ms, drw_ms, ppu], Vector2(x0 + 10.0, y0 + 64.0), cw - 20.0, 10, Color(1, 1, 1, 0.78))

	var nodes_n: int = run.world.intersections.size() if run != null else 0
	var lanes_n: int = run.world.lanes.size() if run != null else 0
	var houses_n: int = run.world.houses.size() if run != null else 0
	_text_m("cars %d (br %d pk %d)  fx %d" % [gc + bc, bc, pa, ptc], Vector2(x0 + 10.0, y0 + 78.0), cw - 20.0, 10, Color(1, 1, 1, 0.72))
	_text_m("net %dn/%dl/%dh  rb r%d b%d s%d  bv %d" % [nodes_n, lanes_n, houses_n, rrb, brb, srb, bvc], Vector2(x0 + 10.0, y0 + 92.0), cw - 20.0, 10, Color(1, 1, 1, 0.72))

	# Running frame-time graph
	var gr := Rect2(x0 + 10.0, y0 + 100.0, cw - 20.0, 68.0)
	_rrect(gr, Color(0.06, 0.08, 0.11, 0.85), 8.0, Color(1, 1, 1, 0.10), 1.0)
	var scale_max: float = clampf(max_ms * 1.1, 40.0, 100.0)
	var y_60: float = gr.end.y - 4.0 - (gr.size.y - 8.0) * (16.67 / scale_max)
	var y_30: float = gr.end.y - 4.0 - (gr.size.y - 8.0) * (33.33 / scale_max)
	if y_60 >= gr.position.y + 4.0 and y_60 <= gr.end.y - 4.0:
		draw_line(Vector2(gr.position.x + 4.0, y_60), Vector2(gr.end.x - 4.0, y_60), Color(MINT, 0.40), 1.0)
	if y_30 >= gr.position.y + 4.0 and y_30 <= gr.end.y - 4.0:
		draw_line(Vector2(gr.position.x + 4.0, y_30), Vector2(gr.end.x - 4.0, y_30), Color(CORAL, 0.40), 1.0)

	if n >= 2 and _dbg_ft_ms.size() == DEBUG_HIST_CAP:
		var plot_w: float = gr.size.x - 8.0
		var plot_h: float = gr.size.y - 8.0
		var gx0: float = gr.position.x + 4.0
		var gy1: float = gr.end.y - 4.0
		var pts := PackedVector2Array()
		pts.resize(n + 2)
		pts[0] = Vector2(gx0, gy1)
		for i in n:
			var idx: int = (_dbg_head - n + i + DEBUG_HIST_CAP) % DEBUG_HIST_CAP
			var v: float = clampf(_dbg_ft_ms[idx], 0.0, scale_max)
			var px: float = gx0 + plot_w * float(i) / float(maxi(DEBUG_HIST_CAP - 1, 1))
			var py: float = gy1 - plot_h * (v / scale_max)
			pts[i + 1] = Vector2(px, py)
		var last_x: float = pts[n].x
		pts[n + 1] = Vector2(last_x, gy1)
		var line_col: Color = MINT if cur_ms < 19.0 else (GOLD if cur_ms < 33.4 else CORAL)
		draw_colored_polygon(pts, Color(line_col, 0.22))
		var line_pts := pts.slice(1, n + 1)
		draw_polyline(line_pts, line_col, 1.6, true)

	_text_m("33ms", Vector2(gr.end.x - 36.0, clampf(y_30 - 3.0, gr.position.y + 10.0, gr.end.y - 16.0)), 32.0, 9, Color(CORAL, 0.85), HORIZONTAL_ALIGNMENT_RIGHT)
	_text_m("16ms", Vector2(gr.end.x - 36.0, clampf(y_60 + 9.0, gr.position.y + 18.0, gr.end.y - 4.0)), 32.0, 9, Color(MINT, 0.85), HORIZONTAL_ALIGNMENT_RIGHT)
