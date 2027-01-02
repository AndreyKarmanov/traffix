extends Node
## Zero-dependency procedural audio synthesizer & mobile haptics manager.
## Generates crisp AudioStreamWAV clips once at startup for instant latency.

const SAMPLE_RATE := 22050
const SETTINGS_PATH := "user://settings.json"
const BGM_PATH := "res://assets/audio/bgm_jazz.ogg"
const BGM_VOLUME_DB := -14.0
const PENTATONIC := [523.25, 587.33, 659.25, 783.99, 880.0, 1046.5, 1174.66, 1318.5]

var muted := false
var haptics_enabled := true

var _players: Array = []
var _bgm_player: AudioStreamPlayer = null
var _next_player := 0
var _streams: Dictionary = {}
var _tap_flip := false
var _honk_cooldown := 0.0


func _ready() -> void:
	_load_settings()
	for i in 8:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_players.append(p)
	_build_streams()
	_setup_bgm()


func _process(delta: float) -> void:
	_honk_cooldown = maxf(0.0, _honk_cooldown - delta)


func toggle_mute() -> void:
	muted = not muted
	_save_settings()
	_sync_bgm()


func _setup_bgm() -> void:
	_bgm_player = AudioStreamPlayer.new()
	_bgm_player.volume_db = BGM_VOLUME_DB
	add_child(_bgm_player)
	if ResourceLoader.exists(BGM_PATH):
		var res: Resource = load(BGM_PATH)
		if res is AudioStream:
			if res is AudioStreamOggVorbis:
				(res as AudioStreamOggVorbis).loop = true
			_bgm_player.stream = res as AudioStream
			_sync_bgm()


func _sync_bgm() -> void:
	if _bgm_player == null or _bgm_player.stream == null:
		return
	if muted:
		if _bgm_player.playing:
			_bgm_player.stream_paused = true
	else:
		if _bgm_player.playing:
			_bgm_player.stream_paused = false
		else:
			_bgm_player.stream_paused = false
			_bgm_player.play()


func toggle_haptics() -> void:
	haptics_enabled = not haptics_enabled
	_save_settings()
	if haptics_enabled:
		haptic(15)


func _load_settings() -> void:
	var f := FileAccess.open(SETTINGS_PATH, FileAccess.READ)
	if f == null:
		return
	var parsed = JSON.parse_string(f.get_as_text())
	if parsed is Dictionary:
		muted = bool(parsed.get("muted", false))
		haptics_enabled = bool(parsed.get("haptics_enabled", true))


func _save_settings() -> void:
	var f := FileAccess.open(SETTINGS_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"muted": muted, "haptics_enabled": haptics_enabled}))


func _play(key: String, volume_db: float = -4.0) -> void:
	if muted or not _streams.has(key) or _players.is_empty():
		return
	var p: AudioStreamPlayer = _players[_next_player]
	_next_player = (_next_player + 1) % _players.size()
	p.stream = _streams[key]
	p.volume_db = volume_db
	p.play()


func haptic(ms: int) -> void:
	if haptics_enabled and OS.has_feature("mobile"):
		Input.vibrate_handheld(ms)


func play_tap() -> void:
	_tap_flip = not _tap_flip
	_play("tap_a" if _tap_flip else "tap_b", -5.0)
	haptic(12)


func play_chime(combo: int) -> void:
	var idx := clampi(combo - 1, 0, PENTATONIC.size() - 1)
	_play("chime_%d" % idx, -8.0)


func play_clutch() -> void:
	_play("clutch", -4.0)
	haptic(22)


func play_flush() -> void:
	_play("flush", -4.0)
	haptic(28)


func play_honk() -> void:
	if _honk_cooldown > 0.0:
		return
	_honk_cooldown = 0.9
	_play("honk", -14.0)


func play_ambulance() -> void:
	_play("ambulance", -7.0)


func play_explosion() -> void:
	_play("explosion", -1.5)
	haptic(85)


func play_expand() -> void:
	_play("expand", -4.0)
	haptic(30)


func play_card_pick() -> void:
	_play("card_pick", -6.0)
	haptic(14)


func play_card_place() -> void:
	_play("card_place", -3.5)
	haptic(26)


func play_gameover() -> void:
	_play("gameover", -5.0)
	haptic(60)


func _make_wav(samples: PackedFloat32Array) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in samples.size():
		var v := clampi(int(samples[i] * 32767.0), -32768, 32767)
		data.encode_s16(i * 2, v)
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.stereo = false
	wav.data = data
	return wav


func _tone(dur: float, f0: float, f1: float, decay: float, shape: String = "sine", amp: float = 0.6) -> PackedFloat32Array:
	var n := int(dur * SAMPLE_RATE)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var phase := 0.0
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var k := t / dur
		var freq := lerpf(f0, f1, k)
		phase += TAU * freq / SAMPLE_RATE
		var env := exp(-t * decay) * minf(1.0, t / 0.004)
		var w := sin(phase)
		if shape == "tri":
			w = asin(sin(phase)) * (2.0 / PI)
		elif shape == "square":
			w = 0.45 if sin(phase) >= 0.0 else -0.45
		buf[i] = w * env * amp
	return buf


func _mix(a: PackedFloat32Array, b: PackedFloat32Array, offset_sec: float = 0.0) -> PackedFloat32Array:
	var off := int(offset_sec * SAMPLE_RATE)
	var out := PackedFloat32Array()
	out.resize(maxi(a.size(), b.size() + off))
	for i in a.size():
		out[i] += a[i]
	for i in b.size():
		out[i + off] += b[i]
	return out


func _build_streams() -> void:
	# Tactile mechanical relay click for lights
	_streams["tap_a"] = _make_wav(_mix(_tone(0.055, 620.0, 260.0, 58.0, "tri", 0.55), _tone(0.03, 180.0, 90.0, 75.0, "sine", 0.45)))
	_streams["tap_b"] = _make_wav(_mix(_tone(0.055, 740.0, 310.0, 58.0, "tri", 0.55), _tone(0.03, 210.0, 100.0, 75.0, "sine", 0.45)))

	# Warm pentatonic marimba combo chimes
	for i in PENTATONIC.size():
		var f: float = PENTATONIC[i]
		var s := _mix(_tone(0.24, f, f, 12.0, "sine", 0.48), _tone(0.14, f * 2.0, f * 2.0, 20.0, "sine", 0.16))
		_streams["chime_%d" % i] = _make_wav(s)

	# Clutch save sparkling harmonic ding
	_streams["clutch"] = _make_wav(_mix(_tone(0.32, 880.0, 880.0, 9.0, "sine", 0.42), _tone(0.36, 1318.5, 1318.5, 8.0, "sine", 0.34), 0.05))

	# Queue flush quick rising 3-note arpeggio
	var fl := _tone(0.16, 523.25, 523.25, 16.0, "tri", 0.4)
	fl = _mix(fl, _tone(0.16, 659.25, 659.25, 16.0, "tri", 0.4), 0.055)
	fl = _mix(fl, _tone(0.28, 783.99, 783.99, 10.0, "sine", 0.45), 0.11)
	_streams["flush"] = _make_wav(fl)

	# Soft dual-tone car horn
	var h := _mix(_tone(0.16, 420.0, 415.0, 6.0, "tri", 0.3), _tone(0.16, 528.0, 520.0, 6.0, "tri", 0.25))
	_streams["honk"] = _make_wav(h)

	# Gentle two-tone ambulance chirp
	var amb := _mix(_tone(0.18, 740.0, 740.0, 4.0, "sine", 0.32), _tone(0.22, 554.37, 554.37, 4.0, "sine", 0.32), 0.16)
	_streams["ambulance"] = _make_wav(amb)

	# Punchy noise boom + sub drop
	var n := int(0.48 * SAMPLE_RATE)
	var boom := PackedFloat32Array()
	boom.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	var lp := 0.0
	for i in n:
		var t := float(i) / SAMPLE_RATE
		var white := rng.randf_range(-1.0, 1.0)
		lp = lerpf(lp, white, 0.18)
		var sub := sin(TAU * lerpf(115.0, 34.0, t / 0.48) * t)
		var env := exp(-t * 6.5)
		boom[i] = clampf((lp * 0.65 + sub * 0.7) * env, -1.0, 1.0)
	_streams["explosion"] = _make_wav(boom)

	# City expansion uplifting chord swell
	var ex := _mix(_tone(0.55, 392.0, 392.0, 4.2, "sine", 0.32), _tone(0.55, 493.88, 493.88, 4.2, "sine", 0.26), 0.06)
	ex = _mix(ex, _tone(0.65, 587.33, 587.33, 3.8, "sine", 0.26), 0.12)
	_streams["expand"] = _make_wav(ex)

	# Card pick & place
	_streams["card_pick"] = _make_wav(_tone(0.08, 480.0, 720.0, 28.0, "sine", 0.45))
	_streams["card_place"] = _make_wav(_mix(_tone(0.14, 170.0, 95.0, 20.0, "sine", 0.55), _tone(0.22, 659.25, 659.25, 11.0, "sine", 0.38), 0.02))

	# Gentle descending game over motif
	var go := _mix(_tone(0.32, 440.0, 440.0, 6.0, "sine", 0.36), _tone(0.36, 392.0, 392.0, 5.5, "sine", 0.32), 0.16)
	go = _mix(go, _tone(0.5, 329.63, 329.63, 4.5, "sine", 0.36), 0.32)
	_streams["gameover"] = _make_wav(go)
