class_name Store
extends Node3D
## Процедурно строит супермаркет: пол, стены, стеллажи с товарами,
## холодильники, овощные прилавки, кассы и базу робота.
## Хранит препятствия (AABB) для столкновений и сетку навигации для помощников.

const MIN_X := -16.0
const MAX_X := 16.0
const MIN_Z := -12.0
const MAX_Z := 12.0
const WALL_H := 4.0

const MASK_RES := 0.25          # шаг сетки «свободного пола» для генерации грязи
const NAV_CELL := 0.5           # шаг сетки навигации помощников

var font: Font

# Препятствия — параллельные массивы (быстро в GDScript)
var ob_minx := PackedFloat32Array()
var ob_maxx := PackedFloat32Array()
var ob_minz := PackedFloat32Array()
var ob_maxz := PackedFloat32Array()
var ob_h := PackedFloat32Array()

var dock_pos := Vector2(-13.0, 11.0)   # точка стоянки робота (x, z)
var dock_heading := PI                 # робот на базе смотрит в -Z
const DOCK_CLEAR := 1.6

var departments: Array = []            # [{name, rect: Rect2 (x, z, w, h)}]

var free_mask := PackedByteArray()     # 1 = на полу можно лежать мусору
var mask_w := 0
var mask_h := 0

var astar: AStarGrid2D
var nav_w := 0
var nav_h := 0

var _mats := {}
var _rng := RandomNumberGenerator.new()

# Товары: ключ стиля -> массив Transform3D
var _prod_boxes := {}       # style index -> Array[Transform3D]
var _prod_cans: Array = []  # [Transform3D, Color]
var _prod_bottles: Array = []
var _fruit: Array = []      # [Transform3D, Color]
var _label_mats: Array = []

const LEVELS := [0.12, 0.55, 0.98, 1.41]


func build(p_font: Font) -> void:
	font = p_font
	_rng.seed = 20261218
	_make_label_materials()
	_build_room()
	_build_fridges()
	_build_wall_shelves()
	for cx in [-11.5, -8.0, -4.5]:
		_gondola(cx, -7.5, 5.0)
	for c in [Vector2(3.6, -7.2), Vector2(8.8, -7.2), Vector2(3.6, -2.2), Vector2(8.8, -2.2)]:
		_produce_table(c)
	for cx in [4.0, 7.5, 11.0]:
		_checkout(cx)
	_pillar(-1.6, -0.5)
	_pillar(13.6, 1.0)
	_build_dock()
	_build_signs()
	_flush_products()
	_build_masks()
	departments = [
		{"name": "НАПИТКИ", "rect": Rect2(-15.0, -10.5, 3.0, 18.0)},
		{"name": "БАКАЛЕЯ", "rect": Rect2(-12.0, -7.0, 7.6, 11.8)},
		{"name": "МОЛОЧНЫЙ ОТДЕЛ", "rect": Rect2(-15.0, -10.9, 15.0, 2.8)},
		{"name": "ФРУКТЫ И ОВОЩИ", "rect": Rect2(1.0, -10.6, 12.5, 10.5)},
		{"name": "ВЫПЕЧКА", "rect": Rect2(12.0, -10.5, 3.0, 13.0)},
		{"name": "КАССЫ", "rect": Rect2(2.5, 3.0, 11.5, 7.5)},
		{"name": "ГЛАВНЫЙ ПРОХОД", "rect": Rect2(-11.0, 5.4, 12.0, 4.8)},
	]


# ---------------------------------------------------------------- helpers

func mat(color: Color, rough := 0.8, unshaded := false) -> StandardMaterial3D:
	var key := "%s_%.2f_%s" % [color.to_html(), rough, unshaded]
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	if unshaded:
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mats[key] = m
	return m


func box(x0: float, x1: float, y0: float, y1: float, z0: float, z1: float, m: Material) -> MeshInstance3D:
	var bm := BoxMesh.new()
	bm.size = Vector3(x1 - x0, y1 - y0, z1 - z0)
	var mi := MeshInstance3D.new()
	mi.mesh = bm
	mi.material_override = m
	mi.position = Vector3((x0 + x1) * 0.5, (y0 + y1) * 0.5, (z0 + z1) * 0.5)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi


func add_ob(x0: float, x1: float, z0: float, z1: float, h: float) -> void:
	ob_minx.append(x0)
	ob_maxx.append(x1)
	ob_minz.append(z0)
	ob_maxz.append(z1)
	ob_h.append(h)


func label3d(text: String, pos: Vector3, rot_y: float, size: int, color: Color, outline := 0, outline_color := Color.BLACK) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.font = font
	l.font_size = size
	l.pixel_size = 0.004
	l.modulate = color
	l.outline_size = outline
	l.outline_modulate = outline_color
	l.position = pos
	l.rotation.y = rot_y
	l.shaded = false
	l.double_sided = false
	add_child(l)
	return l


# ---------------------------------------------------------------- textures

func _floor_texture() -> ImageTexture:
	var n := 64
	var img := Image.create(n * 2, n * 2, false, Image.FORMAT_RGBA8)
	var r := RandomNumberGenerator.new()
	r.seed = 7
	for ty in 2:
		for tx in 2:
			var base := 0.86 + r.randf_range(-0.03, 0.03)
			for y in n:
				for x in n:
					var v := base + r.randf_range(-0.018, 0.018)
					var c := Color(v, v * 0.995, v * 0.985)
					if x < 2 or y < 2:
						c = Color(0.66, 0.65, 0.63)
					img.set_pixel(tx * n + x, ty * n + y, c)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _make_label_tex(bg: Color, accent: Color, variant: int) -> ImageTexture:
	# BoxMesh раскладывает UV как атлас 3x2 — рисуем одну и ту же этикетку 6 раз
	var w := 32
	var img := Image.create(w * 3, w * 2, false, Image.FORMAT_RGBA8)
	for fx in 3:
		for fy in 2:
			var ox := fx * w
			var oy := fy * w
			img.fill_rect(Rect2i(ox, oy, w, w), bg)
			match variant % 4:
				0:
					img.fill_rect(Rect2i(ox, oy + 11, w, 10), Color.WHITE)
					img.fill_rect(Rect2i(ox + 11, oy + 12, 10, 8), accent)
				1:
					for s in range(0, w, 8):
						img.fill_rect(Rect2i(ox, oy + s, w, 3), accent)
					img.fill_rect(Rect2i(ox + 8, oy + 10, 16, 12), Color.WHITE)
				2:
					img.fill_rect(Rect2i(ox, oy, w, 9), accent)
					img.fill_rect(Rect2i(ox + 6, oy + 14, 20, 12), Color(1, 1, 1, 1))
					img.fill_rect(Rect2i(ox + 10, oy + 17, 12, 6), bg.darkened(0.3))
				3:
					img.fill_rect(Rect2i(ox, oy + w - 10, w, 10), accent)
					img.fill_rect(Rect2i(ox + 4, oy + 4, 12, 12), Color.WHITE)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _make_label_materials() -> void:
	var defs := [
		[Color("#e53935"), Color("#ffd54f")], [Color("#1e88e5"), Color("#e3f2fd")],
		[Color("#43a047"), Color("#fff176")], [Color("#fb8c00"), Color("#4e342e")],
		[Color("#8e24aa"), Color("#f8bbd0")], [Color("#fdd835"), Color("#c62828")],
		[Color("#00897b"), Color("#ffffff")], [Color("#6d4c41"), Color("#ffcc80")],
		[Color("#f5f5f5"), Color("#1565c0")], [Color("#ffffff"), Color("#e53935")],
		[Color("#c62828"), Color("#ffffff")], [Color("#283593"), Color("#ffca28")],
	]
	for i in defs.size():
		var m := StandardMaterial3D.new()
		m.albedo_texture = _make_label_tex(defs[i][0], defs[i][1], i)
		m.roughness = 0.6
		_label_mats.append(m)
		_prod_boxes[i] = []


# ---------------------------------------------------------------- room

func _build_room() -> void:
	# пол
	var fm := StandardMaterial3D.new()
	fm.albedo_texture = _floor_texture()
	fm.uv1_scale = Vector3((MAX_X - MIN_X) / 1.3, (MAX_Z - MIN_Z) / 1.3, 1)
	fm.roughness = 0.35
	fm.metallic_specular = 0.6
	var pm := PlaneMesh.new()
	pm.size = Vector2(MAX_X - MIN_X, MAX_Z - MIN_Z)
	var floor_mi := MeshInstance3D.new()
	floor_mi.mesh = pm
	floor_mi.material_override = fm
	add_child(floor_mi)

	var wall := mat(Color("#efe6d2"), 0.9)
	var kick := mat(Color("#9aa0a6"), 0.7)
	var band := mat(Color("#f29a2e"), 0.8)
	var t := 0.2
	# стены (внутренние грани на границах комнаты)
	box(MIN_X, MAX_X, 0, WALL_H, MIN_Z - t, MIN_Z, wall)
	box(MIN_X, MAX_X, 0, WALL_H, MAX_Z, MAX_Z + t, wall)
	box(MIN_X - t, MIN_X, 0, WALL_H, MIN_Z, MAX_Z, wall)
	box(MAX_X, MAX_X + t, 0, WALL_H, MIN_Z, MAX_Z, wall)
	# плинтус
	box(MIN_X, MAX_X, 0, 0.15, MAX_Z - 0.03, MAX_Z, kick)
	box(MIN_X, MIN_X + 0.03, 0, 0.15, MIN_Z, MAX_Z, kick)
	box(MAX_X - 0.03, MAX_X, 0, 0.15, MIN_Z, MAX_Z, kick)
	# оранжевая полоса с вывесками
	box(MIN_X, MAX_X, 2.45, 3.25, MIN_Z, MIN_Z + 0.04, band)
	box(MIN_X, MAX_X, 2.45, 3.25, MAX_Z - 0.04, MAX_Z, band)
	box(MIN_X, MIN_X + 0.04, 2.45, 3.25, MIN_Z, MAX_Z, band)
	box(MAX_X - 0.04, MAX_X, 2.45, 3.25, MIN_Z, MAX_Z, band)
	# потолок и светильники
	box(MIN_X, MAX_X, WALL_H, WALL_H + 0.1, MIN_Z, MAX_Z, mat(Color("#4d5259"), 1.0))
	var lamp := mat(Color("#ffffff"), 1.0, true)
	var x := MIN_X + 3.0
	while x < MAX_X - 1.0:
		var z := MIN_Z + 2.5
		while z < MAX_Z - 1.0:
			box(x - 0.3, x + 0.3, WALL_H - 0.04, WALL_H, z - 1.2, z + 1.2, lamp)
			z += 4.5
		x += 4.0
	# входная группа (стеклянные двери со светом с улицы)
	box(5.5, 12.5, 0, 2.6, MAX_Z - 0.06, MAX_Z - 0.02, mat(Color("#cfe9ff"), 1.0, true))
	for dx in [5.5, 7.8, 10.2, 12.5]:
		box(dx - 0.06, dx + 0.06, 0, 2.6, MAX_Z - 0.1, MAX_Z, mat(Color("#5f6873"), 0.5))
	box(5.5, 12.5, 2.6, 2.7, MAX_Z - 0.1, MAX_Z, mat(Color("#5f6873"), 0.5))


func _build_fridges() -> void:
	var z0 := MIN_Z
	var zf := MIN_Z + 0.9
	var dark := mat(Color("#2b3036"), 0.5)
	var inner := mat(Color("#e9eef2"), 0.6)
	var metal := mat(Color("#b8c0c8"), 0.35)
	box(MIN_X, MAX_X, 0, 2.2, z0, z0 + 0.12, inner)
	box(MIN_X, MAX_X, 0, 0.15, z0, zf, dark)
	box(MIN_X, MAX_X, 2.0, 2.3, z0, zf + 0.1, dark)
	box(MIN_X, MAX_X, 2.02, 2.08, zf + 0.1, zf + 0.12, mat(Color("#dff4ff"), 1.0, true))
	var fl: Array = [0.15, 0.6, 1.05, 1.5]
	for y in fl:
		box(MIN_X, MAX_X, y - 0.02, y, z0, zf, metal)
	var x := MIN_X
	while x <= MAX_X + 0.01:
		box(x - 0.04, x + 0.04, 0, 2.0, z0, zf, dark)
		x += 2.666
	for y in fl:
		_row_x(zf, 1.0, MIN_X + 0.08, -0.1, y, 0.36, 0.55, [8, 9, 1, 8, 9, 6])
		_row_x_cans(zf, 0.1, MAX_X - 0.08, y, 0.36)
	add_ob(MIN_X, MAX_X, MIN_Z, zf + 0.12, 2.3)


func _build_wall_shelves() -> void:
	var frame := mat(Color("#d5d9df"), 0.6)
	var board := mat(Color("#bfc5cc"), 0.5)
	var base := mat(Color("#8b939c"), 0.7)
	# левая стена — напитки
	var xf := MIN_X + 0.8
	var za := MIN_Z + 1.0
	var zb := 8.5
	box(MIN_X, xf, 0, 0.12, za, zb, base)
	box(MIN_X, MIN_X + 0.08, 0, 1.9, za, zb, frame)
	for y in LEVELS:
		box(MIN_X, xf, y - 0.03, y, za, zb, board)
		_row_z_bottles(xf, -1.0, za + 0.05, zb - 0.05, y, 0.36)
	box(MIN_X, xf, 1.9, 1.95, za, zb, frame)
	add_ob(MIN_X, xf, za, zb, 1.95)
	# правая стена — выпечка
	var xr := MAX_X - 0.8
	za = MIN_Z + 1.0
	zb = 3.6
	box(xr, MAX_X, 0, 0.12, za, zb, base)
	box(MAX_X - 0.08, MAX_X, 0, 1.9, za, zb, frame)
	for y in LEVELS:
		box(xr, MAX_X, y - 0.03, y, za, zb, board)
		_row_z(xr, 1.0, za + 0.05, zb - 0.05, y, 0.34, 0.6, [3, 7, 5, 3, 7])
	box(xr, MAX_X, 1.9, 1.95, za, zb, frame)
	add_ob(xr, MAX_X, za, zb, 1.95)


func _gondola(cx: float, z0: float, z1: float) -> void:
	var h := 1.85
	var frame := mat(Color("#d5d9df"), 0.6)
	var board := mat(Color("#bfc5cc"), 0.5)
	box(cx - 0.5, cx + 0.5, 0, 0.12, z0, z1, mat(Color("#8b939c"), 0.7))
	box(cx - 0.04, cx + 0.04, 0.12, h, z0, z1, frame)
	for y in LEVELS:
		box(cx - 0.5, cx + 0.5, y - 0.03, y, z0, z1, board)
		box(cx - 0.515, cx - 0.5, y - 0.07, y, z0, z1, mat(Color("#fff7cc"), 0.8))
		box(cx + 0.5, cx + 0.515, y - 0.07, y, z0, z1, mat(Color("#fff7cc"), 0.8))
	box(cx - 0.5, cx + 0.5, h, h + 0.05, z0, z1, frame)
	box(cx - 0.5, cx + 0.5, 0, h + 0.05, z0 - 0.05, z0, frame)
	box(cx - 0.5, cx + 0.5, 0, h + 0.05, z1, z1 + 0.05, frame)
	for y in LEVELS:
		_row_z(cx - 0.5, -1.0, z0 + 0.03, z1 - 0.03, y, 0.36, 0.44, [0, 1, 2, 3, 4, 5, 10, 11])
		_row_z(cx + 0.5, 1.0, z0 + 0.03, z1 - 0.03, y, 0.36, 0.44, [6, 7, 0, 2, 4, 11, 10, 5])
	add_ob(cx - 0.52, cx + 0.52, z0 - 0.05, z1 + 0.05, h + 0.05)


func _row_z(face_x: float, side: float, z0: float, z1: float, y: float, maxh: float, depth: float, styles: Array) -> void:
	# side: направление «наружу» по X. Товары уходят внутрь полки.
	var s := z0
	var style: int = styles[_rng.randi() % styles.size()]
	var run := 0
	var w := 0.2
	var h := 0.25
	while true:
		if run <= 0:
			style = styles[_rng.randi() % styles.size()]
			run = _rng.randi_range(3, 7)
			w = _rng.randf_range(0.14, 0.28)
			h = _rng.randf_range(0.18, maxh)
		if s + w > z1:
			break
		run -= 1
		var d := depth * _rng.randf_range(0.85, 1.0)
		var b := Basis.from_scale(Vector3(d, h, w * 0.94))
		var p := Vector3(face_x - side * (d * 0.5 + 0.01), y + h * 0.5, s + w * 0.5)
		_prod_boxes[style].append(Transform3D(b, p))
		s += w


func _row_x(face_z: float, side: float, x0: float, x1: float, y: float, maxh: float, depth: float, styles: Array) -> void:
	var s := x0
	var style: int = styles[0]
	var run := 0
	var w := 0.2
	var h := 0.25
	while true:
		if run <= 0:
			style = styles[_rng.randi() % styles.size()]
			run = _rng.randi_range(3, 8)
			w = _rng.randf_range(0.12, 0.22)
			h = _rng.randf_range(0.16, maxh)
		if s + w > x1:
			break
		run -= 1
		var b := Basis.from_scale(Vector3(w * 0.92, h, depth))
		var p := Vector3(s + w * 0.5, y + h * 0.5, face_z - side * (depth * 0.5 + 0.02))
		_prod_boxes[style].append(Transform3D(b, p))
		s += w


const CAN_COLORS := ["#d32f2f", "#1976d2", "#c0ca33", "#ff6f00", "#7b1fa2", "#eeeeee", "#00838f", "#212121"]

func _row_x_cans(face_z: float, x0: float, x1: float, y: float, maxh: float) -> void:
	var s := x0
	var col := Color.WHITE
	var run := 0
	var r := 0.05
	var h := 0.15
	while true:
		if run <= 0:
			col = Color(CAN_COLORS[_rng.randi() % CAN_COLORS.size()])
			run = _rng.randi_range(4, 10)
			r = _rng.randf_range(0.04, 0.065)
			h = _rng.randf_range(0.12, maxh)
		if s + r * 2 > x1:
			break
		run -= 1
		for k in 3:
			var b := Basis.from_scale(Vector3(r * 2, h, r * 2))
			var p := Vector3(s + r, y + h * 0.5, face_z - 0.08 - k * (r * 2 + 0.02))
			_prod_cans.append([Transform3D(b, p), col])
		s += r * 2 + 0.01


func _row_z_bottles(face_x: float, side: float, z0: float, z1: float, y: float, maxh: float) -> void:
	var s := z0
	var col := Color.WHITE
	var run := 0
	var r := 0.05
	var h := 0.3
	var bottle_cols := ["#43a047", "#81d4fa", "#ef6c00", "#c62828", "#ffee58", "#5d4037", "#e1f5fe"]
	while true:
		if run <= 0:
			col = Color(bottle_cols[_rng.randi() % bottle_cols.size()])
			run = _rng.randi_range(4, 10)
			r = _rng.randf_range(0.04, 0.06)
			h = _rng.randf_range(0.24, maxh)
		if s + r * 2 > z1:
			break
		run -= 1
		for k in 3:
			var b := Basis.from_scale(Vector3(r * 2, h, r * 2))
			var p := Vector3(face_x - side * (0.08 + k * (r * 2 + 0.03)), y + h * 0.5, s + r)
			_prod_bottles.append([Transform3D(b, p), col])
		s += r * 2 + 0.012


func _produce_table(c: Vector2) -> void:
	var hw := 1.9
	var hd := 1.2
	var wood := mat(Color("#9b7652"), 0.9)
	var crate := mat(Color("#c99a62"), 0.9)
	box(c.x - hw, c.x + hw, 0, 0.72, c.y - hd, c.y + hd, wood)
	box(c.x - hw - 0.03, c.x + hw + 0.03, 0.0, 0.1, c.y - hd - 0.03, c.y + hd + 0.03, mat(Color("#6d5038"), 0.9))
	var fruits := [
		[Color("#c62828"), 0.07], [Color("#7cb342"), 0.07], [Color("#fb8c00"), 0.075],
		[Color("#fdd835"), 0.06], [Color("#e53935"), 0.065], [Color("#5e35b1"), 0.075],
		[Color("#9ccc65"), 0.11], [Color("#b08850"), 0.06], [Color("#2e7d32"), 0.09],
	]
	var cw := (hw * 2) / 3.0
	var cd := (hd * 2) / 2.0
	for ix in 3:
		for iz in 2:
			var x0 := c.x - hw + ix * cw
			var z0 := c.y - hd + iz * cd
			box(x0 + 0.04, x0 + cw - 0.04, 0.72, 0.9, z0 + 0.04, z0 + cd - 0.04, crate)
			var f: Array = fruits[_rng.randi() % fruits.size()]
			var fr: float = f[1]
			var nx := int((cw - 0.12) / (fr * 2.1))
			var nz := int((cd - 0.12) / (fr * 2.1))
			for layer in 2:
				var off := fr * layer
				for i in nx - layer:
					for j in nz - layer:
						var p := Vector3(x0 + 0.08 + fr + off + i * fr * 2.1, 0.86 + fr * (0.8 + layer * 1.4), z0 + 0.08 + fr + off + j * fr * 2.1)
						var col: Color = f[0]
						col = col.lightened(_rng.randf_range(-0.08, 0.1))
						var sc := fr * 2 * _rng.randf_range(0.9, 1.1)
						_fruit.append([Transform3D(Basis.from_scale(Vector3(sc, sc, sc)), p), col])
	add_ob(c.x - hw - 0.03, c.x + hw + 0.03, c.y - hd - 0.03, c.y + hd + 0.03, 0.95)


func _checkout(cx: float) -> void:
	var z0 := 5.0
	var z1 := 8.2
	box(cx - 0.4, cx + 0.4, 0, 0.88, z0, z1, mat(Color("#4a525c"), 0.6))
	box(cx - 0.36, cx + 0.36, 0.88, 0.92, z0 + 0.1, z1 - 1.1, mat(Color("#1d1f22"), 0.4))
	box(cx - 0.4, cx + 0.4, 0.88, 0.9, z1 - 1.0, z1, mat(Color("#c9ced4"), 0.4))
	box(cx - 0.18, cx + 0.18, 0.9, 1.15, z1 - 0.7, z1 - 0.35, mat(Color("#2f343a"), 0.5))
	box(cx - 0.16, cx + 0.16, 1.15, 1.38, z1 - 0.55, z1 - 0.5, mat(Color("#7fdcff"), 1.0, true))
	box(cx - 0.03, cx + 0.03, 0.9, 2.2, z0 + 0.1, z0 + 0.16, mat(Color("#5f6873"), 0.5))
	var lbl := label3d(str(int((cx + 1.0) / 3.5)), Vector3(cx, 2.35, z0 + 0.13), 0, 120, Color.WHITE, 16, Color("#1565c0"))
	lbl.double_sided = true
	add_ob(cx - 0.42, cx + 0.42, z0, z1, 1.2)


func _pillar(x: float, z: float) -> void:
	box(x - 0.3, x + 0.3, 0, WALL_H, z - 0.3, z + 0.3, mat(Color("#e8e1d3"), 0.9))
	box(x - 0.31, x + 0.31, 0, 0.6, z - 0.31, z + 0.31, mat(Color("#f29a2e"), 0.8))
	add_ob(x - 0.31, x + 0.31, z - 0.31, z + 0.31, WALL_H)


func _build_dock() -> void:
	var dx := dock_pos.x
	var z1 := MAX_Z
	# площадка
	box(dx - 0.6, dx + 0.6, 0.0, 0.006, dock_pos.y - 0.75, z1, mat(Color("#3d434a"), 0.6))
	box(dx - 0.6, dx + 0.6, 0.0, 0.008, dock_pos.y - 0.79, dock_pos.y - 0.75, mat(Color("#2bd96b"), 1.0, true))
	# станция
	box(dx - 0.32, dx + 0.32, 0.0, 0.48, z1 - 0.36, z1, mat(Color("#f4f6f8"), 0.35))
	box(dx - 0.3, dx + 0.3, 0.05, 0.3, z1 - 0.38, z1 - 0.36, mat(Color("#2f3338"), 0.4))
	box(dx - 0.06, dx + 0.06, 0.36, 0.42, z1 - 0.38, z1 - 0.36, mat(Color("#2bd96b"), 1.0, true))
	var l := label3d("БАЗА", Vector3(dx, 0.012, dock_pos.y - 0.45), 0, 64, Color("#2bd96b"))
	l.rotation = Vector3(-PI / 2, PI, 0)
	add_ob(dx - 0.33, dx + 0.33, z1 - 0.38, z1, 0.5)


func _build_signs() -> void:
	var brown := Color("#3a2410")
	var y := 2.85
	label3d("МОЛОЧНЫЙ ОТДЕЛ", Vector3(-8.0, y, MIN_Z + 0.06), 0, 150, brown)
	label3d("ФРУКТЫ И ОВОЩИ", Vector3(7.5, y, MIN_Z + 0.06), 0, 150, brown)
	box(-2.0, 1.2, 2.5, 3.2, MIN_Z + 0.04, MIN_Z + 0.08, mat(Color("#ffffff"), 0.6))
	label3d("ЧИСТОМАРКЕТ", Vector3(-0.4, y, MIN_Z + 0.1), 0, 110, Color("#1565c0"))
	label3d("НАПИТКИ", Vector3(MIN_X + 0.06, y, -2.0), PI / 2, 150, brown)
	label3d("ВЫПЕЧКА", Vector3(MAX_X - 0.06, y, -4.0), -PI / 2, 150, brown)
	label3d("КАССЫ", Vector3(0.0, y, MAX_Z - 0.06), PI, 150, brown)
	label3d("ВХОД", Vector3(9.0, 2.2, MAX_Z - 0.1), PI, 110, Color("#1565c0"))
	# таблички рядов
	var aisles := [[-13.6, "НАПИТКИ"], [-9.75, "КРУПЫ"], [-6.25, "СЛАДОСТИ"], [-2.8, "КОНСЕРВЫ"]]
	for a in aisles:
		var ax: float = a[0]
		box(ax - 0.7, ax + 0.7, 2.6, 2.95, -1.02, -0.98, mat(Color("#1565c0"), 0.6))
		for zz in [-0.97, -1.03]:
			var l := label3d(a[1], Vector3(ax, 2.775, zz), 0.0 if zz > -1.0 else PI, 56, Color.WHITE)
			l.double_sided = false
		box(ax - 0.01, ax + 0.01, 2.95, WALL_H, -1.01, -0.99, mat(Color("#5f6873"), 0.5))


func _flush_products() -> void:
	var bm := BoxMesh.new()
	bm.size = Vector3.ONE
	for style in _prod_boxes.keys():
		var list: Array = _prod_boxes[style]
		if list.is_empty():
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = bm
		mm.instance_count = list.size()
		for i in list.size():
			mm.set_instance_transform(i, list[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.material_override = _label_mats[style]
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mmi)
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.5
	cyl.bottom_radius = 0.5
	cyl.height = 1.0
	cyl.radial_segments = 10
	cyl.rings = 1
	_flush_colored(cyl, _prod_cans, 0.35)
	var bottle := CylinderMesh.new()
	bottle.top_radius = 0.22
	bottle.bottom_radius = 0.5
	bottle.height = 1.0
	bottle.radial_segments = 8
	bottle.rings = 1
	_flush_colored(bottle, _prod_bottles, 0.2)
	var sph := SphereMesh.new()
	sph.radius = 0.5
	sph.height = 1.0
	sph.radial_segments = 8
	sph.rings = 5
	_flush_colored(sph, _fruit, 0.6)


func _flush_colored(mesh: Mesh, list: Array, rough: float) -> void:
	if list.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = list.size()
	for i in list.size():
		mm.set_instance_transform(i, list[i][0])
		mm.set_instance_color(i, list[i][1])
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = true
	m.roughness = rough
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = m
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)


# ---------------------------------------------------------------- queries

func _build_masks() -> void:
	mask_w = int((MAX_X - MIN_X) / MASK_RES)
	mask_h = int((MAX_Z - MIN_Z) / MASK_RES)
	free_mask.resize(mask_w * mask_h)
	for j in mask_h:
		for i in mask_w:
			var x := MIN_X + (i + 0.5) * MASK_RES
			var z := MIN_Z + (j + 0.5) * MASK_RES
			var ok := 1
			if x < MIN_X + 0.15 or x > MAX_X - 0.15 or z < MIN_Z + 0.15 or z > MAX_Z - 0.15:
				ok = 0
			elif _hits_obstacle(x, z, 0.1):
				ok = 0
			elif Vector2(x, z).distance_to(dock_pos) < DOCK_CLEAR:
				ok = 0
			free_mask[j * mask_w + i] = ok
	# навигация помощников
	nav_w = int((MAX_X - MIN_X) / NAV_CELL)
	nav_h = int((MAX_Z - MIN_Z) / NAV_CELL)
	astar = AStarGrid2D.new()
	astar.region = Rect2i(0, 0, nav_w, nav_h)
	astar.cell_size = Vector2.ONE
	astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	astar.update()
	for j in nav_h:
		for i in nav_w:
			var x := MIN_X + (i + 0.5) * NAV_CELL
			var z := MIN_Z + (j + 0.5) * NAV_CELL
			var blocked := x < MIN_X + 0.35 or x > MAX_X - 0.35 or z < MIN_Z + 0.35 or z > MAX_Z - 0.35 or _hits_obstacle(x, z, 0.36)
			astar.set_point_solid(Vector2i(i, j), blocked)


func _hits_obstacle(x: float, z: float, m: float) -> bool:
	for k in ob_minx.size():
		if x > ob_minx[k] - m and x < ob_maxx[k] + m and z > ob_minz[k] - m and z < ob_maxz[k] + m:
			return true
	return false


func is_free(x: float, z: float) -> bool:
	var i := int((x - MIN_X) / MASK_RES)
	var j := int((z - MIN_Z) / MASK_RES)
	if i < 0 or j < 0 or i >= mask_w or j >= mask_h:
		return false
	return free_mask[j * mask_w + i] == 1


## Выталкивает круг радиуса r из препятствий и стен.
func collide(p: Vector2, r: float) -> Vector2:
	for it in 2:
		for k in ob_minx.size():
			var qx := clampf(p.x, ob_minx[k], ob_maxx[k])
			var qz := clampf(p.y, ob_minz[k], ob_maxz[k])
			var dx := p.x - qx
			var dz := p.y - qz
			var d2 := dx * dx + dz * dz
			if d2 < r * r:
				if d2 > 0.000001:
					var d := sqrt(d2)
					p.x = qx + dx / d * r
					p.y = qz + dz / d * r
				else:
					# центр внутри — выталкиваем по наименьшей оси
					var pen := [p.x - ob_minx[k], ob_maxx[k] - p.x, p.y - ob_minz[k], ob_maxz[k] - p.y]
					var mi := 0
					for t in 4:
						if pen[t] < pen[mi]:
							mi = t
					match mi:
						0: p.x = ob_minx[k] - r
						1: p.x = ob_maxx[k] + r
						2: p.y = ob_minz[k] - r
						3: p.y = ob_maxz[k] + r
	p.x = clampf(p.x, MIN_X + r, MAX_X - r)
	p.y = clampf(p.y, MIN_Z + r, MAX_Z - r)
	return p


## Насколько можно отодвинуть камеру от цели (0..1), чтобы не уйти в стеллаж.
func camera_clear(from: Vector3, to: Vector3) -> float:
	var steps := 12
	for s in range(1, steps + 1):
		var t := float(s) / steps
		var p := from.lerp(to, t)
		if p.x < MIN_X + 0.1 or p.x > MAX_X - 0.1 or p.z < MIN_Z + 0.1 or p.z > MAX_Z - 0.1:
			return maxf(0.2, t - 1.0 / steps)
		for k in ob_minx.size():
			if p.y < ob_h[k] + 0.15 and p.x > ob_minx[k] - 0.1 and p.x < ob_maxx[k] + 0.1 and p.z > ob_minz[k] - 0.1 and p.z < ob_maxz[k] + 0.1:
				return maxf(0.2, t - 1.0 / steps)
	return 1.0


func world_to_nav(p: Vector2) -> Vector2i:
	return Vector2i(clampi(int((p.x - MIN_X) / NAV_CELL), 0, nav_w - 1), clampi(int((p.y - MIN_Z) / NAV_CELL), 0, nav_h - 1))


func nav_to_world(c: Vector2i) -> Vector2:
	return Vector2(MIN_X + (c.x + 0.5) * NAV_CELL, MIN_Z + (c.y + 0.5) * NAV_CELL)


func nearest_walkable(c: Vector2i) -> Vector2i:
	if not astar.is_point_solid(c):
		return c
	for rad in range(1, 6):
		for dx in range(-rad, rad + 1):
			for dz in range(-rad, rad + 1):
				var n := Vector2i(c.x + dx, c.y + dz)
				if astar.region.has_point(n) and not astar.is_point_solid(n):
					return n
	return c


func find_path(a: Vector2, b: Vector2) -> PackedVector2Array:
	var ca := nearest_walkable(world_to_nav(a))
	var cb := nearest_walkable(world_to_nav(b))
	var ids := astar.get_id_path(ca, cb)
	var out := PackedVector2Array()
	for c in ids:
		out.append(nav_to_world(c))
	return out
