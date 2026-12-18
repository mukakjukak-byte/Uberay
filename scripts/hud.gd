class_name Hud
extends CanvasLayer
## Весь интерфейс строится кодом: счётчик грязи, бак, монеты, мини-карта,
## джойстик, круглые кнопки, всплывающие сообщения и окна.

signal start_pressed
signal buy_pressed(key: String)
signal next_day_pressed
signal sound_toggled
signal reset_pressed
signal panel_closed

const YELLOW := Color("#ffe03a")
const INK := Color("#24160a")

var font: Font
var root: Control
var counter_title: Label
var counter: Label
var bin_bar: BinBar
var coins_label: Label
var day_label: Label
var minimap: Minimap
var joy: Joy
var toast: Label
var warn: Label
var hint: Label
var btn_turbo: RoundBtn
var btn_shop: RoundBtn
var btn_cam: RoundBtn
var btn_menu: RoundBtn
var modal: Control = null
var shop_rows := {}
var shop_coins: Label

var _toast_t := 0.0
var _counter_pulse := 0.0
var _floaters: Array = []
var _shown_count := -1


# ================================================================ widgets

class BinBar extends Control:
	var frac := 0.0
	var text := ""
	var alarm := false
	var font: Font
	var _t := 0.0

	func _process(dt: float) -> void:
		_t += dt
		queue_redraw()

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		draw_style_box(_sb(Color(0, 0, 0, 0.55), 14), r)
		var fill := Color("#29c7ff")
		if frac > 0.8:
			fill = Color("#ff9d2e")
		if alarm:
			fill = Color("#ff3b30") if fmod(_t, 0.5) < 0.25 else Color("#ff8a80")
		var w := maxf(0.0, (size.x - 8) * clampf(frac, 0, 1))
		if w > 2:
			draw_style_box(_sb(fill, 10), Rect2(4, 4, w, size.y - 8))
		draw_string_outline(font, Vector2(0, size.y * 0.5 + 9), text, HORIZONTAL_ALIGNMENT_CENTER, size.x, 24, 6, Color(0, 0, 0, 0.8))
		draw_string(font, Vector2(0, size.y * 0.5 + 9), text, HORIZONTAL_ALIGNMENT_CENTER, size.x, 24, Color.WHITE)

	func _sb(c: Color, rad: int) -> StyleBoxFlat:
		var s := StyleBoxFlat.new()
		s.bg_color = c
		s.set_corner_radius_all(rad)
		return s


class RoundBtn extends Control:
	var label := ""
	var sub := ""
	var color := Color("#ffffff")
	var cooldown := 0.0   # 0..1, сколько осталось
	var active := false
	var font: Font
	var icon := ""        # turbo / shop / cam / menu
	var pressed_t := 0.0

	func _process(dt: float) -> void:
		pressed_t = maxf(0.0, pressed_t - dt)
		queue_redraw()

	func _draw() -> void:
		var c := size * 0.5
		var r := minf(size.x, size.y) * 0.5 - 2.0
		var k := 1.0 - pressed_t * 0.6
		r *= k
		draw_circle(c + Vector2(0, 5), r, Color(0, 0, 0, 0.35))
		draw_circle(c, r, Color("#1b1f24") if not active else color.darkened(0.2))
		draw_circle(c, r - 5, color if cooldown <= 0.0 else color.darkened(0.55))
		if cooldown > 0.0:
			draw_arc(c, r - 3, -PI / 2, -PI / 2 + TAU * (1.0 - cooldown), 40, Color.WHITE, 5, true)
		_draw_icon(c, r)
		if label != "":
			draw_string_outline(font, Vector2(-80, size.y + 26), label, HORIZONTAL_ALIGNMENT_CENTER, size.x + 160, 22, 6, Color(0, 0, 0, 0.85))
			draw_string(font, Vector2(-80, size.y + 26), label, HORIZONTAL_ALIGNMENT_CENTER, size.x + 160, 22, Color.WHITE)

	func _draw_icon(c: Vector2, r: float) -> void:
		var ink := Color("#1b1f24")
		match icon:
			"turbo":
				var pts := PackedVector2Array([c + Vector2(-r * 0.12, -r * 0.55), c + Vector2(r * 0.32, -r * 0.55), c + Vector2(r * 0.08, -r * 0.08), c + Vector2(r * 0.38, -r * 0.08), c + Vector2(-r * 0.25, r * 0.6), c + Vector2(-r * 0.05, r * 0.08), c + Vector2(-r * 0.35, r * 0.08)])
				draw_colored_polygon(pts, ink)
			"shop":
				# гаечный ключ-«стрелка вверх» = улучшения
				var pts2 := PackedVector2Array([c + Vector2(0, -r * 0.55), c + Vector2(r * 0.45, -r * 0.05), c + Vector2(r * 0.18, -r * 0.05), c + Vector2(r * 0.18, r * 0.5), c + Vector2(-r * 0.18, r * 0.5), c + Vector2(-r * 0.18, -r * 0.05), c + Vector2(-r * 0.45, -r * 0.05)])
				draw_colored_polygon(pts2, ink)
			"cam":
				draw_rect(Rect2(c.x - r * 0.45, c.y - r * 0.25, r * 0.9, r * 0.6), ink)
				draw_rect(Rect2(c.x - r * 0.18, c.y - r * 0.38, r * 0.36, r * 0.16), ink)
				draw_circle(c + Vector2(0, r * 0.05), r * 0.2, color)
				draw_circle(c + Vector2(0, r * 0.05), r * 0.11, ink)
			"menu":
				for i in 3:
					draw_rect(Rect2(c.x - r * 0.4, c.y - r * 0.35 + i * r * 0.3, r * 0.8, r * 0.14), ink)


class Joy extends Control:
	var base_pos := Vector2.ZERO
	var knob := Vector2.ZERO
	var shown := false

	func _draw() -> void:
		if not shown:
			return
		draw_circle(base_pos, 95, Color(1, 1, 1, 0.12))
		draw_arc(base_pos, 95, 0, TAU, 48, Color(1, 1, 1, 0.5), 4, true)
		draw_circle(base_pos + knob, 46, Color(1, 1, 1, 0.75))
		draw_circle(base_pos + knob, 36, Color("#29c7ff"))


class Minimap extends Control:
	var dirt: DirtSystem
	var store: Store
	var player: Sucker
	var helpers: Array = []
	var pings: Array = []   # [Vector2, t]
	var _t := 0.0
	var _img: Image
	var _tex: ImageTexture
	var _acc := 0.0

	func tick(dt: float) -> void:
		_t += dt
		_acc += dt
		for p in pings:
			p[1] -= dt
		pings = pings.filter(func(p): return p[1] > 0.0)
		if _acc > 0.35:
			_acc = 0.0
			_rebuild()
		queue_redraw()

	func _rebuild() -> void:
		if dirt == null or dirt.gw == 0 or dirt.cell_count.size() == 0:
			return
		if _img == null:
			_img = Image.create(dirt.gw, dirt.gh, false, Image.FORMAT_RGBA8)
		for j in dirt.gh:
			for i in dirt.gw:
				var n := dirt.cell_count[j * dirt.gw + i]
				var c := Color(0, 0, 0, 0)
				if n > 0:
					var a := clampf(0.25 + n / 160.0, 0.25, 1.0)
					c = Color(0.55 + a * 0.2, 0.42, 0.22, a)
				_img.set_pixel(i, j, c)
		if _tex == null:
			_tex = ImageTexture.create_from_image(_img)
		else:
			_tex.update(_img)

	func _w2m(x: float, z: float) -> Vector2:
		return Vector2((x - Store.MIN_X) / (Store.MAX_X - Store.MIN_X) * size.x, (z - Store.MIN_Z) / (Store.MAX_Z - Store.MIN_Z) * size.y)

	func _draw() -> void:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.08, 0.1, 0.12, 0.72)
		sb.set_corner_radius_all(12)
		sb.border_color = Color(1, 1, 1, 0.5)
		sb.set_border_width_all(2)
		draw_style_box(sb, Rect2(-6, -6, size.x + 12, size.y + 12))
		if store:
			for k in store.ob_minx.size():
				var a := _w2m(store.ob_minx[k], store.ob_minz[k])
				var b := _w2m(store.ob_maxx[k], store.ob_maxz[k])
				draw_rect(Rect2(a, b - a), Color(0.6, 0.65, 0.7, 0.55))
		if _tex:
			draw_texture_rect(_tex, Rect2(Vector2.ZERO, size), false)
		for p in pings:
			var pp := _w2m(p[0].x, p[0].y)
			var k := fmod(_t * 3.0, 1.0)
			draw_arc(pp, 6 + k * 16, 0, TAU, 24, Color(1, 0.2, 0.2, 1.0 - k), 3)
		if store:
			var d := _w2m(store.dock_pos.x, store.dock_pos.y)
			draw_rect(Rect2(d - Vector2(6, 6), Vector2(12, 12)), Color("#2bd96b"))
		for h in helpers:
			draw_circle(_w2m(h.x, h.z), 4, Color("#ff9d2e"))
		if player:
			var pp := _w2m(player.x, player.z)
			var f := Vector2(sin(player.heading), cos(player.heading))
			var r := Vector2(f.y, -f.x)
			draw_colored_polygon(PackedVector2Array([pp + f * 10, pp - f * 6 + r * 6, pp - f * 6 - r * 6]), Color.WHITE)


# ================================================================ build

func build(p_font: Font) -> void:
	font = p_font
	layer = 10
	var theme := Theme.new()
	theme.default_font = font
	theme.default_font_size = 30
	root = Control.new()
	root.theme = theme
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	joy = Joy.new()
	joy.set_anchors_preset(Control.PRESET_FULL_RECT)
	joy.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(joy)

	# --- счётчик грязи
	var top := VBoxContainer.new()
	top.set_anchors_preset(Control.PRESET_CENTER_TOP)
	top.anchor_left = 0.0
	top.anchor_right = 1.0
	top.offset_top = 92
	top.add_theme_constant_override("separation", -18)
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(top)
	counter_title = _label("ОСТАЛОСЬ ГРЯЗИ", 44, Color.WHITE, 14)
	counter_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	top.add_child(counter_title)
	counter = _label("0", 118, YELLOW, 30)
	counter.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	counter.label_settings.shadow_color = Color(0, 0, 0, 0.45)
	counter.label_settings.shadow_offset = Vector2(0, 9)
	counter.label_settings.shadow_size = 2
	counter.pivot_offset = Vector2(360, 70)
	top.add_child(counter)

	bin_bar = BinBar.new()
	bin_bar.font = font
	bin_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bin_bar.set_anchors_preset(Control.PRESET_CENTER_TOP)
	bin_bar.offset_left = -170
	bin_bar.offset_right = 170
	bin_bar.offset_top = 300
	bin_bar.offset_bottom = 344
	root.add_child(bin_bar)

	# --- монеты и день
	var coin_box := HBoxContainer.new()
	coin_box.position = Vector2(22, 26)
	coin_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	coin_box.add_theme_constant_override("separation", 10)
	root.add_child(coin_box)
	var coin_icon := CoinIcon.new()
	coin_icon.custom_minimum_size = Vector2(46, 46)
	coin_box.add_child(coin_icon)
	coins_label = _label("0", 40, YELLOW, 10)
	coin_box.add_child(coins_label)
	day_label = _label("ДЕНЬ 1", 26, Color.WHITE, 8)
	day_label.position = Vector2(24, 78)
	root.add_child(day_label)

	# --- мини-карта
	minimap = Minimap.new()
	minimap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	minimap.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	minimap.offset_left = 28
	minimap.offset_right = 28 + 168
	minimap.offset_top = -40 - 126
	minimap.offset_bottom = -40
	root.add_child(minimap)

	# --- кнопки
	btn_turbo = _round_btn("turbo", "ТУРБО", Color("#ffe03a"), Vector2(-170, -330), 130)
	btn_shop = _round_btn("shop", "УЛУЧШИТЬ", Color("#2bd96b"), Vector2(-150, -170), 104)
	btn_cam = _round_btn("cam", "", Color("#ffffff"), Vector2(-120, -470), 76)
	btn_menu = _round_btn("menu", "", Color("#ffffff"), Vector2(22, 120), 64)
	btn_menu.set_anchors_preset(Control.PRESET_TOP_LEFT)
	btn_menu.position = Vector2(22, 120)

	# --- сообщения
	toast = _label("", 34, Color.WHITE, 10)
	toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	toast.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	toast.set_anchors_preset(Control.PRESET_CENTER)
	toast.anchor_left = 0.05
	toast.anchor_right = 0.95
	toast.offset_left = 0
	toast.offset_right = 0
	toast.offset_top = -170
	toast.modulate.a = 0.0
	toast.label_settings.shadow_color = Color(0, 0, 0, 0.5)
	toast.label_settings.shadow_size = 12
	toast.label_settings.shadow_offset = Vector2(0, 3)
	root.add_child(toast)

	warn = _label("", 40, Color("#ff5a4f"), 12)
	warn.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	warn.set_anchors_preset(Control.PRESET_CENTER_TOP)
	warn.anchor_left = 0.0
	warn.anchor_right = 1.0
	warn.offset_top = 352
	root.add_child(warn)

	hint = _label("Проведи пальцем по экрану,\nчтобы ехать", 34, Color.WHITE, 10)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	hint.anchor_left = 0.0
	hint.anchor_right = 1.0
	hint.offset_top = -330
	hint.visible = false
	root.add_child(hint)


class CoinIcon extends Control:
	func _draw() -> void:
		var c := size * 0.5
		var r := size.x * 0.5
		draw_circle(c + Vector2(0, 3), r, Color("#b8860b"))
		draw_circle(c, r, Color("#ffd23a"))
		draw_circle(c, r * 0.72, Color("#ffe680"))
		draw_rect(Rect2(c.x - r * 0.12, c.y - r * 0.45, r * 0.24, r * 0.9), Color("#d4a017"))


func _label(text: String, size: int, color: Color, outline: int) -> Label:
	var l := Label.new()
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ls := LabelSettings.new()
	ls.font = font
	ls.font_size = size
	ls.font_color = color
	ls.outline_size = outline
	ls.outline_color = INK
	l.label_settings = ls
	return l


func _round_btn(icon: String, text: String, color: Color, offset: Vector2, d: float) -> RoundBtn:
	var b := RoundBtn.new()
	b.font = font
	b.icon = icon
	b.label = text
	b.color = color
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	b.offset_left = offset.x
	b.offset_top = offset.y
	b.offset_right = offset.x + d
	b.offset_bottom = offset.y + d
	root.add_child(b)
	return b


# ================================================================ runtime

static func fmt(n: int) -> String:
	var s := str(absi(n))
	var out := ""
	var c := 0
	for i in range(s.length() - 1, -1, -1):
		out = s[i] + out
		c += 1
		if c % 3 == 0 and i > 0:
			out = "." + out
	return ("-" if n < 0 else "") + out


func set_counter(n: int) -> void:
	if n == _shown_count:
		return
	if _shown_count >= 0 and n < _shown_count:
		_counter_pulse = minf(_counter_pulse + 0.25, 1.0)
	_shown_count = n
	counter.text = fmt(n)


func show_toast(text: String, color := Color.WHITE, dur := 2.6) -> void:
	toast.text = text
	toast.label_settings.font_color = color
	_toast_t = dur


func float_text(text: String, color: Color, at: Vector2, size := 44) -> void:
	var l := _label(text, size, color, 10)
	l.position = at
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.size = Vector2(300, 60)
	l.position.x -= 150
	root.add_child(l)
	_floaters.append([l, 1.3])


func tick(dt: float) -> void:
	minimap.tick(dt)
	_counter_pulse = maxf(0.0, _counter_pulse - dt * 3.0)
	var s := 1.0 + _counter_pulse * 0.12
	counter.scale = Vector2(s, s)
	if _toast_t > 0.0:
		_toast_t -= dt
		toast.modulate.a = clampf(_toast_t * 3.0, 0.0, 1.0)
	for f in _floaters:
		f[1] -= dt
		var l: Label = f[0]
		l.position.y -= dt * 70.0
		l.modulate.a = clampf(f[1] * 2.0, 0.0, 1.0)
		if f[1] <= 0.0:
			l.queue_free()
	_floaters = _floaters.filter(func(f): return f[1] > 0.0)
	if warn.text != "":
		warn.modulate.a = 0.55 + 0.45 * sin(Time.get_ticks_msec() / 120.0)


## Какая круглая кнопка под точкой (или "").
func hit(pos: Vector2) -> String:
	if modal != null:
		return "modal"
	for b in [btn_turbo, btn_shop, btn_cam, btn_menu]:
		var rb: RoundBtn = b
		var c := rb.get_global_rect().get_center()
		if pos.distance_to(c) < rb.size.x * 0.5 + 18:
			rb.pressed_t = 0.25
			return rb.icon
	return ""


# ================================================================ modals

func _panel(title: String) -> VBoxContainer:
	close_modal(false)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(dim)
	modal = dim
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#fff8ec")
	sb.set_corner_radius_all(34)
	sb.border_color = Color("#f29a2e")
	sb.set_border_width_all(8)
	sb.content_margin_left = 24
	sb.content_margin_right = 24
	sb.content_margin_top = 30
	sb.content_margin_bottom = 34
	sb.shadow_color = Color(0, 0, 0, 0.4)
	sb.shadow_size = 18
	panel.add_theme_stylebox_override("panel", sb)
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.anchor_left = 0.04
	panel.anchor_right = 0.96
	panel.offset_left = 0
	panel.offset_right = 0
	panel.anchor_top = 0.5
	panel.anchor_bottom = 0.5
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	dim.add_child(panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 18)
	panel.add_child(v)
	var t := _label(title, 48, YELLOW, 14)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(t)
	return v


func _text(v: Container, text: String, size := 30, color := INK) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var ls := LabelSettings.new()
	ls.font = font
	ls.font_size = size
	ls.font_color = color
	l.label_settings = ls
	v.add_child(l)
	return l


func _button(v: Container, text: String, color: Color, cb: Callable, size := 40) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 96)
	b.add_theme_font_size_override("font_size", size)
	b.add_theme_color_override("font_color", Color.WHITE)
	b.add_theme_color_override("font_pressed_color", Color.WHITE)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.6))
	b.add_theme_constant_override("outline_size", 8)
	b.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.35))
	for st in ["normal", "hover", "pressed", "disabled", "focus"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = color if st != "pressed" else color.darkened(0.2)
		if st == "disabled":
			sb.bg_color = Color("#b0b6bd")
		if st == "focus":
			sb.bg_color = Color(0, 0, 0, 0)
			sb.draw_center = false
		sb.set_corner_radius_all(24)
		sb.border_width_bottom = 8
		sb.border_color = color.darkened(0.35) if st != "disabled" else Color("#8a9096")
		b.add_theme_stylebox_override(st, sb)
	b.pressed.connect(cb)
	v.add_child(b)
	return b


func close_modal(emit := true) -> void:
	if modal != null:
		modal.queue_free()
		modal = null
		shop_rows.clear()
		if emit:
			panel_closed.emit()


func show_start(has_save: bool, day: int) -> void:
	var v := _panel("РОБО-УБОРЩИК\nСУПЕРМАРКЕТ")
	_text(v, "Ночная смена в «Чистомаркете». Покупатели оставили горы мусора — собери всё до последней крошки!", 30)
	_text(v, "• Води пальцем по экрану — робот едет\n• Бак полон? Вернись на зелёную БАЗУ\n• Монеты трать на улучшения", 26, Color("#5a4632"))
	_button(v, ("ПРОДОЛЖИТЬ: ДЕНЬ %d" % day) if has_save else "НАЧАТЬ СМЕНУ", Color("#2bb24c"), func(): start_pressed.emit())


func show_menu(sound_on: bool) -> void:
	var v := _panel("ПАУЗА")
	_button(v, "ПРОДОЛЖИТЬ", Color("#2bb24c"), func(): close_modal())
	_button(v, "ЗВУК: " + ("ВКЛ" if sound_on else "ВЫКЛ"), Color("#1e88e5"), func():
		sound_toggled.emit()
		close_modal())
	_button(v, "СБРОСИТЬ ПРОГРЕСС", Color("#e53935"), func(): reset_pressed.emit(), 30)


func show_day_end(day: int, collected: int, secs: float, bonus: int) -> void:
	var v := _panel("МАГАЗИН ЧИСТЫЙ!")
	_text(v, "День %d завершён" % day, 38)
	_text(v, "Убрано: %s\nВремя: %d:%02d\nБонус: +%s монет" % [fmt(collected), int(secs) / 60, int(secs) % 60, fmt(bonus)], 32, Color("#5a4632"))
	_text(v, "Завтра покупателей будет больше…", 26, Color("#8a7660"))
	_button(v, "СЛЕДУЮЩИЙ ДЕНЬ", Color("#2bb24c"), func(): next_day_pressed.emit())


func show_shop(defs: Dictionary, levels: Dictionary, coins: int, cost_fn: Callable, value_fn: Callable) -> void:
	var v := _panel("УЛУЧШЕНИЯ")
	shop_coins = _text(v, "Монеты: " + fmt(coins), 34, Color("#b8860b"))
	for key in defs.keys():
		var d: Dictionary = defs[key]
		var row := PanelContainer.new()
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color("#f3e6d0")
		sb.set_corner_radius_all(20)
		sb.content_margin_left = 18
		sb.content_margin_right = 14
		sb.content_margin_top = 10
		sb.content_margin_bottom = 10
		row.add_theme_stylebox_override("panel", sb)
		v.add_child(row)
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 12)
		row.add_child(h)
		var info := VBoxContainer.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info.add_theme_constant_override("separation", 0)
		h.add_child(info)
		var name_l := Label.new()
		var ls := LabelSettings.new()
		ls.font = font
		ls.font_size = 26
		ls.font_color = INK
		name_l.label_settings = ls
		name_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		name_l.custom_minimum_size.x = 120
		info.add_child(name_l)
		var desc_l := Label.new()
		var ls2 := LabelSettings.new()
		ls2.font = font
		ls2.font_size = 21
		ls2.font_color = Color("#7a6650")
		desc_l.label_settings = ls2
		desc_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		desc_l.custom_minimum_size.x = 120
		info.add_child(desc_l)
		var b := Button.new()
		b.custom_minimum_size = Vector2(160, 84)
		b.add_theme_font_size_override("font_size", 28)
		for st in ["normal", "hover", "pressed", "disabled", "focus"]:
			var bs := StyleBoxFlat.new()
			bs.bg_color = Color("#2bb24c") if st != "disabled" else Color("#b0b6bd")
			if st == "pressed":
				bs.bg_color = Color("#1f8a3a")
			if st == "focus":
				bs.draw_center = false
			bs.set_corner_radius_all(18)
			bs.border_width_bottom = 6
			bs.border_color = Color("#1a6b2e") if st != "disabled" else Color("#8a9096")
			b.add_theme_stylebox_override(st, bs)
		b.add_theme_color_override("font_color", Color.WHITE)
		b.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.8))
		var k: String = key
		b.pressed.connect(func(): buy_pressed.emit(k))
		h.add_child(b)
		shop_rows[key] = {"name": name_l, "desc": desc_l, "btn": b}
	_button(v, "ЗАКРЫТЬ", Color("#1e88e5"), func(): close_modal())
	refresh_shop(defs, levels, coins, cost_fn, value_fn)


func refresh_shop(defs: Dictionary, levels: Dictionary, coins: int, cost_fn: Callable, value_fn: Callable) -> void:
	if shop_rows.is_empty():
		return
	shop_coins.text = "Монеты: " + fmt(coins)
	for key in shop_rows.keys():
		var d: Dictionary = defs[key]
		var lv: int = levels[key]
		var r: Dictionary = shop_rows[key]
		r.name.text = "%s  [%d/%d]" % [d.name, lv, d.max]
		r.desc.text = "%s\nСейчас: %s" % [d.desc, value_fn.call(key, lv)]
		var b: Button = r.btn
		if lv >= d.max:
			b.text = "МАКС"
			b.disabled = true
		else:
			var c: int = cost_fn.call(key, lv)
			b.text = fmt(c)
			b.disabled = coins < c
