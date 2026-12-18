extends Node3D
## Робо-Уборщик: Супермаркет — главный цикл игры.

const SAVE_PATH := "user://save.json"

const UPG := {
	"speed": {"name": "Скорость", "max": 10, "base": 100.0, "mult": 1.6, "desc": "Робот ездит быстрее"},
	"radius": {"name": "Радиус всасывания", "max": 10, "base": 120.0, "mult": 1.65, "desc": "Шире полоса уборки"},
	"bin": {"name": "Объём бака", "max": 10, "base": 80.0, "mult": 1.6, "desc": "Реже ездить на базу"},
	"power": {"name": "Мощность", "max": 3, "costs": [800, 4000, 12000], "desc": "Всасывает крупные предметы"},
	"helpers": {"name": "Робот-помощник", "max": 3, "costs": [2000, 8000, 25000], "desc": "Сам ищет и убирает грязь"},
}
const POWER_NAMES := ["", "крошки, фрукты", "+ банки, пакеты", "+ коробки, бутылки", "+ арбузы, тыквы"]

var font: Font
var store: Store
var dirt: DirtSystem
var hud: Hud
var sfx: Sfx
var cam: Camera3D

var player := Sucker.new()
var player_model: RobotModel
var helpers: Array = []
var suckers: Array = []
var arrow: Node3D
var arrow_mat: StandardMaterial3D
var dock_beacon: MeshInstance3D
var dock_beacon_mat: StandardMaterial3D

# сохранение
var coins := 0
var day := 1
var levels := {"speed": 0, "radius": 0, "bin": 0, "power": 0, "helpers": 0}
var sound_on := true
var cam_far := false
var has_save := false

# состояние
var playing := false
var cam_yaw := PI
var cam_dist := 2.4
var move_speed := 1.7
var vel := 0.0
var turbo_t := 0.0
var turbo_cd := 0.0
const TURBO_TIME := 3.0
const TURBO_CD := 9.0
var day_time := 0.0
var spill_t := 45.0
var save_t := 0.0
var hint_t := 0.0
var blocked_toast_t := 0.0
var full_was := false
var nearest_t := 0.0
var nearest_target := Vector2.INF
var day_done := false
var collect_pop_acc := 0
var perf_us := 0
var dock_cd := 0.0

# ввод
var joy_id := -999
var joy_origin := Vector2.ZERO
var joy_vec := Vector2.ZERO
var keys_vec := Vector2.ZERO
const JOY_R := 95.0


func _ready() -> void:
	randomize()
	font = _load_font()
	_setup_env()

	store = Store.new()
	add_child(store)
	store.build(font)

	dirt = DirtSystem.new()
	add_child(dirt)
	dirt.setup(store)

	sfx = Sfx.new()
	add_child(sfx)

	player_model = RobotModel.new()
	player_model.build(0.4, Color("#f7f8fa"), Color("#29d3ff"), true)
	add_child(player_model)
	player.body_r = 0.4
	player.on_collect = _on_player_collect
	suckers = [player]

	_make_arrow()
	_make_beacon()

	cam = Camera3D.new()
	cam.fov = 68
	cam.near = 0.05
	cam.far = 80
	add_child(cam)
	cam.make_current()

	hud = Hud.new()
	add_child(hud)
	hud.build(font)
	hud.minimap.store = store
	hud.minimap.dirt = dirt
	hud.minimap.player = player
	hud.start_pressed.connect(_on_start)
	hud.buy_pressed.connect(_on_buy)
	hud.next_day_pressed.connect(_on_next_day)
	hud.sound_toggled.connect(_on_sound_toggle)
	hud.reset_pressed.connect(_on_reset)

	_load()
	sfx.enabled = sound_on
	_apply_upgrades()
	_new_day(false)
	_update_camera(1.0, true)
	hud.show_start(has_save, day)
	if "--autotest" in OS.get_cmdline_user_args():
		_autotest()


## Отладка: автоматический проезд и скриншоты (запуск с `-- --autotest`).
func _autotest() -> void:
	var dir := "user://shots"
	DirAccess.make_dir_recursive_absolute(dir)
	await get_tree().create_timer(0.5).timeout
	await _shot(dir + "/0_start.png")
	_on_start()
	await get_tree().create_timer(0.3).timeout
	await _shot(dir + "/1_begin.png")
	joy_vec = Vector2(0.15, -1.0)
	await get_tree().create_timer(4.0).timeout
	await _shot(dir + "/2_driving.png")
	joy_vec = Vector2(1.0, -0.2)
	await get_tree().create_timer(2.0).timeout
	joy_vec = Vector2(0.0, -1.0)
	await get_tree().create_timer(3.0).timeout
	await _shot(dir + "/3_more.png")
	print("remaining=", dirt.remaining, " bin=", player.bin, " fps=", Engine.get_frames_per_second(), " max_dirt_update_us=", perf_us)
	cam_far = true
	await get_tree().create_timer(1.5).timeout
	await _shot(dir + "/4_far.png")
	coins = 50000
	_open_shop()
	await get_tree().create_timer(0.4).timeout
	await _shot(dir + "/5_shop.png")
	for i in 3:
		_on_buy("helpers")
		_on_buy("power")
	for i in 5:
		_on_buy("radius")
		_on_buy("bin")
	hud.close_modal()
	perf_us = 0
	joy_vec = Vector2(-0.6, 1.0)
	await get_tree().create_timer(5.0).timeout
	await _shot(dir + "/6_helpers.png")
	print("remaining=", dirt.remaining, " bin=", player.bin, " coins=", coins, " max_dirt_update_us=", perf_us)
	player.x = store.dock_pos.x
	player.z = store.dock_pos.y - 0.3
	joy_vec = Vector2.ZERO
	cam_far = false
	await get_tree().create_timer(0.5).timeout
	await _shot(dir + "/7_dock.png")
	print("after dock bin=", player.bin, " coins=", coins)
	get_tree().quit()


func _shot(path: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(path)
	print("shot ", ProjectSettings.globalize_path(path))


func _load_font() -> Font:
	var f: FontFile = load("res://fonts/russo_latin.woff2")
	var cyr: FontFile = load("res://fonts/russo_cyrillic.woff2")
	if f and cyr:
		f.fallbacks = [cyr]
	return f


func _setup_env() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("#4d5259")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("#fff6ea")
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.05
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-62, 28, 0)
	sun.light_energy = 0.95
	sun.light_color = Color("#fffaf0")
	sun.shadow_enabled = false
	add_child(sun)
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-40, 200, 0)
	fill.light_energy = 0.3
	add_child(fill)


func _make_arrow() -> void:
	arrow = Node3D.new()
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 0.13
	cone.height = 0.3
	cone.radial_segments = 12
	var mi := MeshInstance3D.new()
	mi.mesh = cone
	mi.rotation.x = PI / 2
	mi.position.z = 0.75
	arrow_mat = StandardMaterial3D.new()
	arrow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	arrow_mat.albedo_color = Color("#2bd96b")
	mi.material_override = arrow_mat
	arrow.add_child(mi)
	arrow.visible = false
	add_child(arrow)


func _make_beacon() -> void:
	dock_beacon = MeshInstance3D.new()
	dock_beacon.mesh = RobotModel._ring_mesh(0.55, 0.62, 48)
	dock_beacon_mat = StandardMaterial3D.new()
	dock_beacon_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dock_beacon_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dock_beacon_mat.albedo_color = Color(0.17, 0.85, 0.42, 0.8)
	dock_beacon_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	dock_beacon.material_override = dock_beacon_mat
	dock_beacon.position = Vector3(store.dock_pos.x, 0.012, store.dock_pos.y)
	add_child(dock_beacon)


# ================================================================ save / upgrades

func _load() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var f := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if f == null:
		return
	var d = JSON.parse_string(f.get_as_text())
	if typeof(d) != TYPE_DICTIONARY:
		return
	coins = int(d.get("coins", 0))
	day = maxi(1, int(d.get("day", 1)))
	sound_on = bool(d.get("sound", true))
	cam_far = bool(d.get("cam_far", false))
	var lv: Dictionary = d.get("levels", {})
	for k in levels.keys():
		levels[k] = clampi(int(lv.get(k, 0)), 0, UPG[k].max)
	has_save = true


func _save() -> void:
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify({"coins": coins, "day": day, "levels": levels, "sound": sound_on, "cam_far": cam_far}))


func cost_of(key: String, lv: int) -> int:
	var d: Dictionary = UPG[key]
	if d.has("costs"):
		return d.costs[mini(lv, d.costs.size() - 1)]
	return int(round(d.base * pow(d.mult, lv) / 10.0) * 10.0)


func value_text(key: String, lv: int) -> String:
	match key:
		"speed": return "%.1f м/с" % _speed_of(lv)
		"radius": return "%.2f м" % _radius_of(lv)
		"bin": return Hud.fmt(_bin_of(lv))
		"power": return "ур. %d (%s)" % [lv + 1, POWER_NAMES[lv + 1]]
		"helpers": return "%d шт." % lv
	return ""


func _speed_of(lv: int) -> float:
	return 1.7 + 0.24 * lv


func _radius_of(lv: int) -> float:
	return 0.45 + 0.12 * lv


func _bin_of(lv: int) -> int:
	return int(600 * pow(1.55, lv))


func _apply_upgrades() -> void:
	move_speed = _speed_of(levels.speed)
	player.radius = _radius_of(levels.radius)
	player.cap = _bin_of(levels.bin)
	player.power = 1 + levels.power
	player_model.set_ring_radius(player.radius)
	while helpers.size() < levels.helpers:
		_add_helper()
	hud.minimap.helpers = helpers


func _add_helper() -> void:
	var h := Sucker.new()
	h.body_r = 0.3
	h.radius = 0.42
	h.power = 2
	h.cap = INF
	h.speed = 1.35
	var p := store.dock_pos + Vector2(randf_range(-1.5, 1.5), -1.5)
	p = store.collide(p, h.body_r)
	h.x = p.x
	h.z = p.y
	h.heading = PI
	var m := RobotModel.new()
	m.build(0.3, Color("#30353b"), Color("#ff9d2e"), false)
	add_child(m)
	h.model = m
	h.on_collect = func(_k: int, u: int):
		coins += u
	helpers.append(h)
	suckers.append(h)


# ================================================================ flow

func _new_day(reset_player := true) -> void:
	var t0 := Time.get_ticks_msec()
	dirt.generate(day)
	print("day %d generated: %d dirt in %d ms" % [day, dirt.remaining, Time.get_ticks_msec() - t0])
	day_time = 0.0
	day_done = false
	spill_t = randf_range(35.0, 55.0)
	if reset_player or player.x == 0.0:
		player.x = store.dock_pos.x
		player.z = store.dock_pos.y - 1.6
		player.heading = PI
		cam_yaw = PI
	player.bin = 0
	player.pending = 0
	hud.day_label.text = "ДЕНЬ %d" % day
	hud.set_counter(dirt.remaining)


func _on_start() -> void:
	hud.close_modal(false)
	playing = true
	sfx.start_hum()
	hint_t = 6.0
	hud.hint.visible = true
	hud.show_toast("Смена началась! Убери %s грязи" % Hud.fmt(dirt.remaining), Color.WHITE, 3.0)


func _on_next_day() -> void:
	hud.close_modal(false)
	day += 1
	_new_day(true)
	_save()
	playing = true
	hud.show_toast("ДЕНЬ %d: %s грязи!" % [day, Hud.fmt(dirt.remaining)], Hud.YELLOW, 3.0)


func _on_buy(key: String) -> void:
	var lv: int = levels[key]
	if lv >= UPG[key].max:
		return
	var c := cost_of(key, lv)
	if coins < c:
		sfx.play("error")
		return
	coins -= c
	levels[key] = lv + 1
	_apply_upgrades()
	sfx.play("buy")
	_save()
	hud.refresh_shop(UPG, levels, coins, cost_of, value_text)


func _on_sound_toggle() -> void:
	sound_on = not sound_on
	sfx.enabled = sound_on
	_save()


func _on_reset() -> void:
	coins = 0
	day = 1
	for k in levels.keys():
		levels[k] = 0
	for h in helpers:
		h.model.queue_free()
	helpers.clear()
	suckers = [player]
	_apply_upgrades()
	_save()
	hud.close_modal(false)
	_new_day(true)
	hud.show_toast("Прогресс сброшен", Color.WHITE)


func _open_shop() -> void:
	hud.show_shop(UPG, levels, coins, cost_of, value_text)


# ================================================================ input

func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed:
			_press(t.index, t.position)
		elif t.index == joy_id:
			_release()
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		if d.index == joy_id:
			_drag(d.position)
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.device == InputEvent.DEVICE_ID_EMULATION or mb.button_index != MOUSE_BUTTON_LEFT:
			return
		if mb.pressed:
			_press(-1, mb.position)
		elif joy_id == -1:
			_release()
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if mm.device != InputEvent.DEVICE_ID_EMULATION and joy_id == -1:
			_drag(mm.position)
	elif event is InputEventKey and event.pressed and not event.echo:
		match (event as InputEventKey).keycode:
			KEY_SPACE: _turbo()
			KEY_U: if playing and hud.modal == null: _open_shop()
			KEY_C: cam_far = not cam_far


func _press(idx: int, pos: Vector2) -> void:
	if not playing:
		return
	var h := hud.hit(pos)
	match h:
		"modal":
			return
		"turbo":
			_turbo()
			return
		"shop":
			_open_shop()
			_release()
			return
		"cam":
			cam_far = not cam_far
			_save()
			return
		"menu":
			hud.show_menu(sound_on)
			_release()
			return
	if joy_id == -999:
		joy_id = idx
		joy_origin = pos
		joy_vec = Vector2.ZERO
		hud.joy.shown = true
		hud.joy.base_pos = pos
		hud.joy.knob = Vector2.ZERO
		hud.joy.queue_redraw()


func _drag(pos: Vector2) -> void:
	var d := pos - joy_origin
	if d.length() > JOY_R:
		# база «едет» за пальцем — удобно на телефоне
		joy_origin = pos - d.normalized() * JOY_R
		d = pos - joy_origin
	joy_vec = d / JOY_R
	hud.joy.base_pos = joy_origin
	hud.joy.knob = d
	hud.joy.queue_redraw()


func _release() -> void:
	joy_id = -999
	joy_vec = Vector2.ZERO
	hud.joy.shown = false
	hud.joy.queue_redraw()


func _turbo() -> void:
	if not playing or turbo_cd > 0.0:
		return
	turbo_t = TURBO_TIME
	turbo_cd = TURBO_CD
	sfx.play("buy", 1.4, -4.0)


# ================================================================ loop

func _process(dt: float) -> void:
	dt = minf(dt, 0.05)
	hud.tick(dt)
	player_model.animate(dt, absf(vel))
	_animate_beacon(dt)
	if hud.modal != null:
		if joy_id != -999:
			_release()
		sfx.set_hum(0.0, 1.0)
		_update_camera(dt)
		return
	if not playing:
		_update_camera(dt)
		return

	day_time += dt
	turbo_t = maxf(0.0, turbo_t - dt)
	turbo_cd = maxf(0.0, turbo_cd - dt)
	hud.btn_turbo.cooldown = turbo_cd / TURBO_CD if turbo_t <= 0.0 else 0.0
	hud.btn_turbo.active = turbo_t > 0.0

	_move_player(dt)
	_update_helpers(dt)
	collect_pop_acc = 0
	var t0 := Time.get_ticks_usec()
	dirt.update(dt, suckers)
	perf_us = maxi(perf_us, Time.get_ticks_usec() - t0)
	_check_dock()
	_update_feedback(dt)
	_spills(dt)
	_update_camera(dt)

	hud.set_counter(dirt.remaining)
	hud.coins_label.text = Hud.fmt(coins)
	var shown_bin := player.bin + player.pending
	hud.bin_bar.frac = shown_bin / player.cap
	hud.bin_bar.text = "БАК  %s / %s" % [Hud.fmt(int(shown_bin)), Hud.fmt(int(player.cap))]
	hud.bin_bar.alarm = player.full

	save_t += dt
	if save_t > 10.0:
		save_t = 0.0
		_save()

	if not day_done and dirt.remaining <= 0 and dirt.sucking.is_empty():
		_finish_day()


func _input_dir() -> Vector2:
	keys_vec = Vector2(
		Input.get_axis("ui_left", "ui_right") + (1.0 if Input.is_key_pressed(KEY_D) else 0.0) - (1.0 if Input.is_key_pressed(KEY_A) else 0.0),
		Input.get_axis("ui_up", "ui_down") + (1.0 if Input.is_key_pressed(KEY_S) else 0.0) - (1.0 if Input.is_key_pressed(KEY_W) else 0.0))
	var v := joy_vec
	if keys_vec.length() > 0.1:
		v = keys_vec.limit_length(1.0)
	if v.length() < 0.12:
		return Vector2.ZERO
	return v.limit_length(1.0)


func _move_player(dt: float) -> void:
	var inp := _input_dir()
	var mag := inp.length()
	var spd := move_speed * (1.8 if turbo_t > 0.0 else 1.0)
	if player.full:
		spd *= 0.85
	if mag > 0.0:
		if hint_t > 0.0:
			hint_t = minf(hint_t, 0.8)
		# направление относительно камеры
		var f := Vector2(sin(cam_yaw), cos(cam_yaw))
		var r := Vector2(-cos(cam_yaw), sin(cam_yaw))
		var d := f * (-inp.y) + r * inp.x
		var target := atan2(d.x, d.y)
		var diff := wrapf(target - player.heading, -PI, PI)
		var turn := 9.0 * dt
		player.heading += clampf(diff, -turn, turn)
		var fwd := maxf(0.0, cos(diff))
		vel = lerpf(vel, spd * mag * (0.25 + 0.75 * fwd), clampf(dt * 8.0, 0, 1))
		# камера плавно заходит за спину, когда едем вперёд
		var cdiff := wrapf(player.heading - cam_yaw, -PI, PI)
		if absf(cdiff) < 1.2 and inp.y < 0.35:
			cam_yaw += cdiff * clampf(dt * 1.6 * mag, 0, 1)
	else:
		vel = lerpf(vel, 0.0, clampf(dt * 10.0, 0, 1))
	var p := Vector2(player.x, player.z) + Vector2(sin(player.heading), cos(player.heading)) * vel * dt
	p = store.collide(p, player.body_r)
	player.x = p.x
	player.z = p.y
	player_model.position = Vector3(player.x, 0, player.z)
	player_model.rotation.y = player.heading
	var hum_level := 0.45 + absf(vel) / maxf(spd, 0.1) * 0.55
	sfx.set_hum(hum_level, 1.0 + (0.25 if turbo_t > 0.0 else 0.0) + absf(vel) * 0.04)
	if hint_t > 0.0:
		hint_t -= dt
		hud.hint.modulate.a = clampf(hint_t, 0, 1)
		hud.hint.visible = hint_t > 0.0


func _update_helpers(dt: float) -> void:
	for h in helpers:
		var hs: Sucker = h
		hs.retarget_t -= dt
		var pos := Vector2(hs.x, hs.z)
		if hs.retarget_t <= 0.0 or hs.path_i >= hs.path.size():
			hs.retarget_t = randf_range(5.0, 8.0)
			var tgt := dirt.best_target(hs.x, hs.z, Vector2(player.x, player.z))
			if tgt == Vector2.INF:
				hs.path = PackedVector2Array()
			else:
				hs.path = store.find_path(pos, tgt)
				hs.path_i = 0
		var moving := 0.0
		if hs.path_i < hs.path.size():
			var wp := hs.path[hs.path_i]
			var to := wp - pos
			if to.length() < 0.3:
				hs.path_i += 1
			else:
				var target := atan2(to.x, to.y)
				var diff := wrapf(target - hs.heading, -PI, PI)
				hs.heading += clampf(diff, -6.0 * dt, 6.0 * dt)
				var v := hs.speed * maxf(0.2, cos(diff))
				pos += Vector2(sin(hs.heading), cos(hs.heading)) * v * dt
				moving = 1.0
		# не наезжаем на игрока
		var pp := Vector2(player.x, player.z)
		var dd := pos - pp
		var minr := hs.body_r + player.body_r
		if dd.length() < minr and dd.length() > 0.001:
			pos = pp + dd.normalized() * minr
		pos = store.collide(pos, hs.body_r)
		# застряли?
		hs.stuck_t += dt
		if hs.stuck_t > 1.5:
			if pos.distance_to(hs.last_pos) < 0.2 and moving > 0.0:
				hs.retarget_t = 0.0
			hs.stuck_t = 0.0
			hs.last_pos = pos
		hs.x = pos.x
		hs.z = pos.y
		hs.model.position = Vector3(hs.x, 0, hs.z)
		hs.model.rotation.y = hs.heading
		(hs.model as RobotModel).animate(dt, moving)


func _on_player_collect(kind: int, units: int) -> void:
	collect_pop_acc += 1
	if kind == 0:
		if collect_pop_acc <= 2:
			sfx.play("pop", randf_range(0.8, 1.6), -10.0, 0.025)
	else:
		sfx.play("thunk", randf_range(0.8, 1.3) * (1.4 if units < 8 else 0.8), -4.0, 0.05)


func _check_dock() -> void:
	var d := Vector2(player.x, player.z).distance_to(store.dock_pos)
	dock_cd = maxf(0.0, dock_cd - get_process_delta_time())
	if d < 0.8 and player.bin >= 1.0 and dock_cd <= 0.0:
		dock_cd = 1.5
		var amount := int(player.bin)
		coins += amount
		player.bin = 0.0
		sfx.play("coin")
		hud.float_text("+%s" % Hud.fmt(amount), Hud.YELLOW, Vector2(get_viewport().get_visible_rect().size.x * 0.5, 420), 56)
		hud.show_toast("Бак выгружен! +%s монет" % Hud.fmt(amount), Hud.YELLOW, 1.8)
		_save()


func _update_feedback(dt: float) -> void:
	# бак полон
	if player.full and not full_was:
		sfx.play("full")
		hud.show_toast("БАК ПОЛОН! Езжай на зелёную базу", Color("#ff8a80"), 2.5)
	full_was = player.full
	hud.warn.text = "БАК ПОЛОН!" if player.full else ""
	player_model.set_ring_color(Color(1.0, 0.25, 0.2, 0.5) if player.full else (Color(1.0, 0.85, 0.2, 0.5) if turbo_t > 0.0 else Color(0.2, 0.75, 1.0, 0.45)))
	# предмет слишком большой
	blocked_toast_t -= dt
	if player.blocked_level > player.power and blocked_toast_t <= 0.0 and not player.full:
		blocked_toast_t = 4.0
		hud.show_toast("Слишком крупно! Нужна мощность %d — купи в «Улучшить»" % player.blocked_level, Color("#ffd180"), 2.5)
		sfx.play("error", 1.0, -8.0)
	# стрелка: к базе или к остаткам грязи
	nearest_t -= dt
	var target := Vector2.INF
	if player.full:
		target = store.dock_pos
		arrow_mat.albedo_color = Color("#2bd96b")
	elif dirt.remaining > 0 and dirt.remaining < 400:
		if nearest_t <= 0.0:
			nearest_t = 0.5
			nearest_target = dirt.nearest_dirt(player.x, player.z)
		target = nearest_target
		arrow_mat.albedo_color = Color("#ffe03a")
	if target != Vector2.INF and Vector2(player.x, player.z).distance_to(target) > 1.2:
		arrow.visible = true
		var to := target - Vector2(player.x, player.z)
		arrow.position = Vector3(player.x, 0.35 + sin(Time.get_ticks_msec() / 150.0) * 0.04, player.z)
		arrow.rotation.y = atan2(to.x, to.y)
	else:
		arrow.visible = false


func _animate_beacon(dt: float) -> void:
	var k := fmod(Time.get_ticks_msec() / 1000.0, 1.2) / 1.2
	var s := 0.8 + k * 0.8
	dock_beacon.scale = Vector3(s, 1, s)
	var base_a := 1.0 if player.full else 0.55
	dock_beacon_mat.albedo_color.a = (1.0 - k) * base_a


func _spills(dt: float) -> void:
	spill_t -= dt
	if spill_t > 0.0 or dirt.remaining <= 0:
		return
	spill_t = randf_range(40.0, 75.0)
	var dep: Dictionary = store.departments[randi() % store.departments.size()]
	var r: Rect2 = dep.rect
	var c := Vector2.ZERO
	for i in 20:
		c = Vector2(randf_range(r.position.x, r.end.x), randf_range(r.position.y, r.end.y))
		if store.is_free(c.x, c.y):
			break
	var mult := 1.0 + (day - 1) * 0.25
	var added := dirt.spill(c, int(randf_range(350, 1100) * mult), int(randf_range(8, 30) * mult))
	if added > 0:
		sfx.play("spill")
		hud.show_toast("Покупатель всё уронил!\n%s: +%s грязи" % [dep.name, Hud.fmt(added)], Color("#ff8a80"), 3.2)
		hud.float_text("+%s" % Hud.fmt(added), Color("#ff5a4f"), Vector2(get_viewport().get_visible_rect().size.x * 0.5 + 170, 200), 40)
		hud.minimap.pings.append([c, 6.0])


func _finish_day() -> void:
	day_done = true
	playing = false
	var bonus := 500 * day
	coins += bonus + int(player.bin)
	player.bin = 0
	sfx.play("win")
	_save()
	hud.show_day_end(day, dirt.total, day_time, bonus)


func _update_camera(dt: float, snap := false) -> void:
	var dist := 4.4 if cam_far else 2.3
	cam_dist = dist if snap else lerpf(cam_dist, dist, clampf(dt * 4.0, 0, 1))
	var k := (cam_dist - 2.3) / (4.4 - 2.3)
	var height := lerpf(1.2, 3.3, k)
	var ahead := lerpf(1.7, 0.9, k)
	var f := Vector3(sin(cam_yaw), 0, cos(cam_yaw))
	var target := Vector3(player.x, 0.15, player.z)
	var want := target - f * cam_dist + Vector3(0, height, 0)
	var clear := store.camera_clear(target + Vector3(0, height * 0.6, 0), want)
	var pos := target.lerp(want, clear)
	# у стены поднимаем камеру, чтобы робот не заслонял весь экран
	pos.y = minf(maxf(pos.y, 0.5) + (1.0 - clear) * 1.6, 3.6)
	if snap:
		cam.position = pos
	else:
		cam.position = cam.position.lerp(pos, clampf(dt * 10.0, 0, 1))
	cam.look_at(target + f * ahead + Vector3(0, 0.05, 0), Vector3.UP)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		if store != null:
			_save()
