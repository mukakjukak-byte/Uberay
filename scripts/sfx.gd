class_name Sfx
extends Node
## Все звуки синтезируются в коде — никаких файлов.

const RATE := 22050

var enabled := true
var hum: AudioStreamPlayer
var _pool: Array[AudioStreamPlayer] = []
var _streams := {}
var _last := {}
var _hum_vol := 0.0
var _hum_pitch := 1.0


func _ready() -> void:
	_streams["pop"] = _wav(_gen_pop(0.045, 900.0, 300.0))
	_streams["thunk"] = _wav(_gen_pop(0.12, 260.0, 90.0))
	_streams["coin"] = _wav(_gen_coin())
	_streams["spill"] = _wav(_gen_spill())
	_streams["buy"] = _wav(_gen_arp([523.0, 659.0, 784.0, 1046.0], 0.07))
	_streams["win"] = _wav(_gen_arp([523.0, 659.0, 784.0, 1046.0, 784.0, 1046.0, 1318.0], 0.11))
	_streams["error"] = _wav(_gen_buzz())
	_streams["full"] = _wav(_gen_arp([660.0, 440.0], 0.12))
	hum = AudioStreamPlayer.new()
	hum.stream = _wav(_gen_hum(), true)
	hum.volume_db = -60.0
	add_child(hum)
	for i in 12:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_pool.append(p)


func start_hum() -> void:
	if not hum.playing:
		hum.play()


func set_hum(level: float, pitch: float) -> void:
	_hum_vol = level
	_hum_pitch = pitch


func _process(dt: float) -> void:
	if hum == null:
		return
	var target := -60.0 if (not enabled or _hum_vol <= 0.01) else lerpf(-26.0, -12.0, clampf(_hum_vol, 0, 1))
	hum.volume_db = lerpf(hum.volume_db, target, clampf(dt * 6.0, 0, 1))
	hum.pitch_scale = lerpf(hum.pitch_scale, _hum_pitch, clampf(dt * 4.0, 0, 1))


func play(name: String, pitch := 1.0, vol_db := 0.0, min_gap := 0.0) -> void:
	if not enabled or not _streams.has(name):
		return
	var now := Time.get_ticks_msec() / 1000.0
	if min_gap > 0.0 and now - float(_last.get(name, -10.0)) < min_gap:
		return
	_last[name] = now
	var p: AudioStreamPlayer = null
	for q in _pool:
		if not q.playing:
			p = q
			break
	if p == null:
		p = _pool[randi() % _pool.size()]
	p.stream = _streams[name]
	p.pitch_scale = pitch
	p.volume_db = vol_db
	p.play()


# ---------------------------------------------------------------- synthesis

func _wav(s: PackedFloat32Array, loop := false) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(s.size() * 2)
	for i in s.size():
		data.encode_s16(i * 2, int(clampf(s[i], -1.0, 1.0) * 32000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = data
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = s.size()
	return w


func _gen_pop(dur: float, f0: float, f1: float) -> PackedFloat32Array:
	var n := int(dur * RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var ph := 0.0
	for i in n:
		var t := float(i) / n
		var f := lerpf(f0, f1, t)
		ph += TAU * f / RATE
		s[i] = sin(ph) * pow(1.0 - t, 2.0) * 0.7
	return s


func _gen_coin() -> PackedFloat32Array:
	var n := int(0.32 * RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	for i in n:
		var t := float(i) / RATE
		var f := 988.0 if t < 0.08 else 1319.0
		var env := exp(-t * (30.0 if t < 0.08 else 9.0))
		if t >= 0.08:
			env = exp(-(t - 0.08) * 9.0)
		s[i] = (1.0 if fmod(t * f, 1.0) < 0.5 else -1.0) * env * 0.22
	return s


func _gen_spill() -> PackedFloat32Array:
	var n := int(0.6 * RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var lp := 0.0
	for i in n:
		var t := float(i) / n
		var noise := randf() * 2.0 - 1.0
		lp += (noise - lp) * lerpf(0.5, 0.05, t)
		var crash := sin(TAU * 90.0 * i / RATE) * exp(-t * 18.0)
		s[i] = (lp * 0.9 + crash * 0.6) * pow(1.0 - t, 1.5)
	return s


func _gen_arp(notes: Array, step: float) -> PackedFloat32Array:
	var n := int((notes.size() * step + 0.25) * RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	for i in n:
		var t := float(i) / RATE
		var k := mini(int(t / step), notes.size() - 1)
		var lt := t - k * step
		var f: float = notes[k]
		var env := exp(-lt * 7.0)
		s[i] = (sin(TAU * f * t) * 0.6 + sin(TAU * f * 2.0 * t) * 0.15) * env * 0.35
	return s


func _gen_buzz() -> PackedFloat32Array:
	var n := int(0.25 * RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	for i in n:
		var t := float(i) / RATE
		s[i] = (1.0 if fmod(t * 110.0, 1.0) < 0.5 else -1.0) * 0.15 * (1.0 - float(i) / n)
	return s


func _gen_hum() -> PackedFloat32Array:
	# 1 секунда: шум воздуха + гул мотора (целые частоты — бесшовная петля)
	var n := RATE
	var s := PackedFloat32Array()
	s.resize(n)
	var lp := 0.0
	var lp2 := 0.0
	for i in n:
		var t := float(i) / RATE
		var noise := randf() * 2.0 - 1.0
		lp += (noise - lp) * 0.25
		lp2 += (lp - lp2) * 0.5
		var motor := sin(TAU * 140.0 * t) * 0.25 + sin(TAU * 280.0 * t) * 0.12 + sin(TAU * 420.0 * t) * 0.05
		s[i] = lp2 * 0.9 + motor * 0.5
	# сглаживаем стык петли
	var fade := 600
	for i in fade:
		var a := float(i) / fade
		s[n - fade + i] = lerpf(s[n - fade + i], s[i], a)
	return s
