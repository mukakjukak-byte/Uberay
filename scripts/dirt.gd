class_name DirtSystem
extends Node3D
## Десятки тысяч частиц грязи и упавших товаров на MultiMesh.
## Крошки разбиты на чанки 4x4 м (для отсечения и дешёвых обновлений),
## предметы — по одному MultiMesh на вид.

const CHUNK := 4.0
const CELL := 1.0
const CRUMB_HEADROOM := 700
const ITEM_HEADROOM := 260

# 0 — крошки, остальное — упавшие товары
const KIND_NAMES := ["Крошки", "Помидор", "Банан", "Банка", "Пакет молока", "Хлопья", "Бутылка", "Арбуз", "Тыква"]
const KIND_LEVEL := [1, 1, 1, 2, 2, 3, 3, 4, 4]
const KIND_UNITS := [1, 3, 3, 5, 6, 10, 10, 25, 25]
const KIND_RADIUS := [0.03, 0.06, 0.08, 0.08, 0.1, 0.18, 0.16, 0.22, 0.17]
const ITEM_WEIGHTS := [0, 26, 14, 20, 14, 9, 8, 5, 4]

const DUST := ["#7a6650", "#93806a", "#6e6a66", "#8a8076", "#a8916f", "#5c5046", "#a39b8f", "#6b5d4f", "#b59a72"]
const BITS := ["#e23b2e", "#f4c430", "#3fa34d", "#ff8a1f", "#2f7de1", "#ffffff", "#c2185b", "#8bc34a", "#ffd180"]
const KIND_COLORS := [
	[],
	["#e53935", "#c62828", "#ff7043", "#7cb342"],
	["#fdd835", "#ffeb3b", "#f9a825"],
	["#d32f2f", "#1976d2", "#c0ca33", "#eeeeee", "#ff6f00"],
	["#f5f5f5", "#bbdefb", "#fff9c4"],
	["#fb8c00", "#e53935", "#1e88e5", "#43a047"],
	["#43a047", "#81d4fa", "#ef6c00", "#c62828"],
	["#2e7d32", "#33691e"],
	["#ef6c00", "#f57c00"],
]

var store: Store
var rng := RandomNumberGenerator.new()

# батчи: {mmi, mm, free: Array[int], hw: int, dirty: bool}
var batches: Array = []
var item_batch := PackedInt32Array()
var chunks_x := 0
var chunks_z := 0

# частицы
var cap := 0
var px := PackedFloat32Array()
var pz := PackedFloat32Array()
var prot := PackedFloat32Array()
var psx := PackedFloat32Array()
var psy := PackedFloat32Array()
var psz := PackedFloat32Array()
var pt := PackedFloat32Array()
var ptspd := PackedFloat32Array()
var px0 := PackedFloat32Array()
var pz0 := PackedFloat32Array()
var pkind := PackedByteArray()
var pstate := PackedByteArray()   # 0 свободно, 1 лежит, 2 летит в робота
var psucker := PackedByteArray()
var pbatch := PackedInt32Array()
var pinst := PackedInt32Array()
var pid_free := PackedInt32Array()
var pid_free_n := 0

var sucking := PackedInt32Array()

# сетка 1 м
var gw := 0
var gh := 0
var cells: Array = []
var cell_count := PackedInt32Array()

var remaining := 0
var total := 0

var crumb_mesh: ArrayMesh
var item_meshes: Array = []
var crumb_mat: StandardMaterial3D
var item_mat: StandardMaterial3D

var clusters: Array = []  # [Vector2 центр, sigma, вес]
var _initbuf := PackedFloat32Array()  # общий буфер всех батчей при генерации
var _init_size := 0

const _ZERO_BASIS := Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)


func setup(p_store: Store) -> void:
	store = p_store
	chunks_x = int(ceil((Store.MAX_X - Store.MIN_X) / CHUNK))
	chunks_z = int(ceil((Store.MAX_Z - Store.MIN_Z) / CHUNK))
	gw = int(ceil((Store.MAX_X - Store.MIN_X) / CELL))
	gh = int(ceil((Store.MAX_Z - Store.MIN_Z) / CELL))
	_make_meshes()


func _make_meshes() -> void:
	# крошка — неровная низкая пирамидка
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var apex := Vector3(0.003, 0.016, -0.002)
	var base := [Vector3(-0.03, 0.002, -0.012), Vector3(-0.008, 0.002, -0.03), Vector3(0.026, 0.002, -0.022), Vector3(0.032, 0.002, 0.012), Vector3(0.006, 0.002, 0.03), Vector3(-0.024, 0.002, 0.022)]
	for i in base.size():
		var a: Vector3 = base[i]
		var b: Vector3 = base[(i + 1) % base.size()]
		st.add_vertex(a)
		st.add_vertex(apex)
		st.add_vertex(b)
	st.generate_normals()
	crumb_mesh = st.commit()

	item_meshes.resize(KIND_NAMES.size())
	item_meshes[0] = crumb_mesh
	var rot_z := Basis(Vector3.FORWARD, PI / 2)
	# 1 помидор/яблоко
	item_meshes[1] = _baked(_sphere(0.055, 10, 6), Transform3D(Basis(), Vector3(0, 0.05, 0)))
	# 2 банан
	var cap_m := CapsuleMesh.new()
	cap_m.radius = 0.024
	cap_m.height = 0.17
	cap_m.radial_segments = 8
	cap_m.rings = 2
	item_meshes[2] = _baked(cap_m, Transform3D(rot_z * Basis.from_scale(Vector3(1, 1, 0.85)), Vector3(0, 0.022, 0)))
	# 3 банка
	item_meshes[3] = _baked(_cyl(0.045, 0.045, 0.13, 10), Transform3D(rot_z, Vector3(0, 0.045, 0)))
	# 4 пакет молока
	item_meshes[4] = _baked(_box(Vector3(0.2, 0.09, 0.09)), Transform3D(Basis(), Vector3(0, 0.045, 0)))
	# 5 коробка хлопьев
	item_meshes[5] = _baked(_box(Vector3(0.24, 0.07, 0.32)), Transform3D(Basis(), Vector3(0, 0.035, 0)))
	# 6 бутылка
	item_meshes[6] = _baked(_cyl(0.025, 0.05, 0.3, 8), Transform3D(rot_z, Vector3(0, 0.05, 0)))
	# 7 арбуз
	item_meshes[7] = _baked(_sphere(0.17, 14, 8), Transform3D(Basis.from_scale(Vector3(1.3, 1, 1)), Vector3(0, 0.16, 0)))
	# 8 тыква
	item_meshes[8] = _baked(_sphere(0.16, 12, 7), Transform3D(Basis.from_scale(Vector3(1, 0.75, 1)), Vector3(0, 0.115, 0)))

	crumb_mat = StandardMaterial3D.new()
	crumb_mat.vertex_color_use_as_albedo = true
	crumb_mat.vertex_color_is_srgb = true
	crumb_mat.roughness = 1.0
	crumb_mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	item_mat = StandardMaterial3D.new()
	item_mat.vertex_color_use_as_albedo = true
	item_mat.vertex_color_is_srgb = true
	item_mat.roughness = 0.5


func _sphere(r: float, seg: int, rings: int) -> SphereMesh:
	var s := SphereMesh.new()
	s.radius = r
	s.height = r * 2
	s.radial_segments = seg
	s.rings = rings
	return s


func _cyl(tr: float, br: float, h: float, seg: int) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.top_radius = tr
	c.bottom_radius = br
	c.height = h
	c.radial_segments = seg
	c.rings = 1
	return c


func _box(size: Vector3) -> BoxMesh:
	var b := BoxMesh.new()
	b.size = size
	return b


func _baked(m: PrimitiveMesh, xf: Transform3D) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.append_from(m, 0, xf)
	return st.commit()


# ---------------------------------------------------------------- generation

func clear_all() -> void:
	for b in batches:
		b.mmi.queue_free()
	batches.clear()
	sucking.clear()
	remaining = 0


func generate(day: int) -> void:
	clear_all()
	_init_size = 0
	rng.randomize()
	var target := int((50000 + (day - 1) * 12000) * rng.randf_range(0.98, 1.03))
	var n_items := mini(6000, 2400 + (day - 1) * 400)
	var n_crumbs := target - n_items

	_make_clusters(80 + day * 6)
	var crumbs := _points(n_crumbs, 0.82)
	var items := _points(n_items, 0.8)

	# подсчёт по чанкам и видам
	var chunk_n := PackedInt32Array()
	chunk_n.resize(chunks_x * chunks_z)
	for i in range(0, crumbs.size(), 2):
		chunk_n[_chunk_of(crumbs[i], crumbs[i + 1])] += 1
	var item_kinds := PackedByteArray()
	item_kinds.resize(n_items)
	var kind_n := PackedInt32Array()
	kind_n.resize(KIND_NAMES.size())
	var wsum := 0
	for w in ITEM_WEIGHTS:
		wsum += w
	for i in n_items:
		var r := rng.randi() % wsum
		var k := 1
		while r >= ITEM_WEIGHTS[k]:
			r -= ITEM_WEIGHTS[k]
			k += 1
		item_kinds[i] = k
		kind_n[k] += 1

	# батчи
	var total_cap := 0
	for c in chunk_n.size():
		var cx := c % chunks_x
		var cz := c / chunks_x
		var center := Vector3(Store.MIN_X + (cx + 0.5) * CHUNK, 0.1, Store.MIN_Z + (cz + 0.5) * CHUNK)
		var bcap := chunk_n[c] + CRUMB_HEADROOM
		_new_batch(crumb_mesh, crumb_mat, bcap, AABB(center - Vector3(CHUNK * 0.5 + 0.3, 0.2, CHUNK * 0.5 + 0.3), Vector3(CHUNK + 0.6, 0.6, CHUNK + 0.6)))
		total_cap += bcap
	item_batch.resize(KIND_NAMES.size())
	var full_aabb := AABB(Vector3(Store.MIN_X, -0.2, Store.MIN_Z), Vector3(Store.MAX_X - Store.MIN_X, 1.0, Store.MAX_Z - Store.MIN_Z))
	for k in range(1, KIND_NAMES.size()):
		var bcap := kind_n[k] + ITEM_HEADROOM
		item_batch[k] = batches.size()
		_new_batch(item_meshes[k], item_mat, bcap, full_aabb)
		total_cap += bcap

	_alloc_particles(total_cap)
	_initbuf = PackedFloat32Array()
	_initbuf.resize(_init_size)   # нули = нулевой масштаб = невидимо

	for i in range(0, crumbs.size(), 2):
		_spawn(0, crumbs[i], crumbs[i + 1])
	for i in n_items:
		_spawn(item_kinds[i], items[i * 2], items[i * 2 + 1])
	_flush_initial()
	total = remaining


func _new_batch(mesh: Mesh, m: Material, bcap: int, aabb: AABB) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = bcap
	mm.visible_instance_count = 0
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = m
	mmi.custom_aabb = aabb
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)
	var free: Array[int] = []
	free.resize(bcap)
	for i in bcap:
		free[i] = bcap - 1 - i
	batches.append({"mmi": mmi, "mm": mm, "free": free, "hw": 0, "init": true, "off": _init_size, "cap": bcap})
	_init_size += bcap * 16


func _alloc_particles(n: int) -> void:
	cap = n
	# (Packed-массивы копируются при записи, поэтому каждый — явно)
	px.resize(n)
	pz.resize(n)
	prot.resize(n)
	psx.resize(n)
	psy.resize(n)
	psz.resize(n)
	pt.resize(n)
	ptspd.resize(n)
	px0.resize(n)
	pz0.resize(n)
	pkind.resize(n)
	pstate.resize(n)
	pstate.fill(0)
	psucker.resize(n)
	pbatch.resize(n)
	pinst.resize(n)
	pid_free.resize(n)
	for i in n:
		pid_free[i] = n - 1 - i
	pid_free_n = n
	cells.resize(gw * gh)
	for i in cells.size():
		cells[i] = []
	cell_count.resize(gw * gh)
	cell_count.fill(0)


func _make_clusters(n: int) -> void:
	clusters.clear()
	var tries := 0
	while clusters.size() < n and tries < n * 50:
		tries += 1
		var p := Vector2.ZERO
		if rng.randf() < 0.65 and store.ob_minx.size() > 0:
			# рядом с полкой — туда товары и падают
			var k := rng.randi() % store.ob_minx.size()
			var side := rng.randi() % 4
			var off := rng.randf_range(0.3, 1.0)
			match side:
				0: p = Vector2(store.ob_minx[k] - off, rng.randf_range(store.ob_minz[k], store.ob_maxz[k]))
				1: p = Vector2(store.ob_maxx[k] + off, rng.randf_range(store.ob_minz[k], store.ob_maxz[k]))
				2: p = Vector2(rng.randf_range(store.ob_minx[k], store.ob_maxx[k]), store.ob_minz[k] - off)
				3: p = Vector2(rng.randf_range(store.ob_minx[k], store.ob_maxx[k]), store.ob_maxz[k] + off)
		else:
			p = Vector2(rng.randf_range(Store.MIN_X, Store.MAX_X), rng.randf_range(Store.MIN_Z, Store.MAX_Z))
		if store.is_free(p.x, p.y):
			clusters.append([p, rng.randf_range(0.25, 1.1), rng.randf_range(0.3, 1.0)])


func _gauss() -> float:
	return sqrt(-2.0 * log(maxf(rng.randf(), 1e-6))) * cos(TAU * rng.randf())


func _points(n: int, cluster_frac: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(n * 2)
	var wsum := 0.0
	for c in clusters:
		wsum += c[2]
	var i := 0
	var guard := 0
	while i < n and guard < n * 20:
		guard += 1
		var x: float
		var z: float
		if rng.randf() < cluster_frac and clusters.size() > 0:
			var r := rng.randf() * wsum
			var c: Array = clusters[0]
			for cc in clusters:
				r -= cc[2]
				if r <= 0:
					c = cc
					break
			var cen: Vector2 = c[0]
			var sg: float = c[1]
			x = cen.x + _gauss() * sg
			z = cen.y + _gauss() * sg
		else:
			x = rng.randf_range(Store.MIN_X, Store.MAX_X)
			z = rng.randf_range(Store.MIN_Z, Store.MAX_Z)
		if store.is_free(x, z):
			out[i * 2] = x
			out[i * 2 + 1] = z
			i += 1
	out.resize(i * 2)
	return out


func _chunk_of(x: float, z: float) -> int:
	var cx := clampi(int((x - Store.MIN_X) / CHUNK), 0, chunks_x - 1)
	var cz := clampi(int((z - Store.MIN_Z) / CHUNK), 0, chunks_z - 1)
	return cz * chunks_x + cx


func _cell_of(x: float, z: float) -> int:
	var cx := clampi(int((x - Store.MIN_X) / CELL), 0, gw - 1)
	var cz := clampi(int((z - Store.MIN_Z) / CELL), 0, gh - 1)
	return cz * gw + cx


func _spawn(kind: int, x: float, z: float) -> int:
	var bi: int = _chunk_of(x, z) if kind == 0 else item_batch[kind]
	var B: Dictionary = batches[bi]
	var free: Array[int] = B.free
	if free.is_empty() or pid_free_n == 0:
		return -1
	var inst: int = free.pop_back()
	pid_free_n -= 1
	var id := pid_free[pid_free_n]
	px[id] = x
	pz[id] = z
	prot[id] = rng.randf() * TAU
	if kind == 0:
		var s := rng.randf_range(0.9, 2.2)
		if rng.randf() < 0.1:
			s *= 1.7
		psx[id] = s * rng.randf_range(0.7, 1.3)
		psy[id] = s * rng.randf_range(0.6, 1.2)
		psz[id] = s * rng.randf_range(0.7, 1.3)
	else:
		var s2 := rng.randf_range(0.85, 1.15)
		psx[id] = s2
		psy[id] = s2
		psz[id] = s2
	pkind[id] = kind
	pstate[id] = 1
	pbatch[id] = bi
	pinst[id] = inst
	if inst >= B.hw:
		B.hw = inst + 1
	var col: Color
	if kind == 0:
		if rng.randf() < 0.72:
			col = Color(DUST[rng.randi() % DUST.size()])
		else:
			col = Color(BITS[rng.randi() % BITS.size()])
	else:
		var cl: Array = KIND_COLORS[kind]
		col = Color(cl[rng.randi() % cl.size()])
	if B.init:
		var o: int = B.off + inst * 16
		var c := cos(prot[id])
		var sn := sin(prot[id])
		_initbuf[o] = c * psx[id]
		_initbuf[o + 1] = 0.0
		_initbuf[o + 2] = sn * psz[id]
		_initbuf[o + 3] = x
		_initbuf[o + 4] = 0.0
		_initbuf[o + 5] = psy[id]
		_initbuf[o + 6] = 0.0
		_initbuf[o + 7] = 0.0
		_initbuf[o + 8] = -sn * psx[id]
		_initbuf[o + 9] = 0.0
		_initbuf[o + 10] = c * psz[id]
		_initbuf[o + 11] = z
		_initbuf[o + 12] = col.r
		_initbuf[o + 13] = col.g
		_initbuf[o + 14] = col.b
		_initbuf[o + 15] = 1.0
	else:
		var mm: MultiMesh = B.mm
		if mm.visible_instance_count < B.hw:
			mm.visible_instance_count = B.hw
		mm.set_instance_transform(inst, _xf(id, x, 0.0, z, 1.0, 0.0))
		mm.set_instance_color(inst, col)
	var cell := _cell_of(x, z)
	cells[cell].append(id)
	cell_count[cell] += 1
	remaining += 1
	return id


func _flush_initial() -> void:
	for B in batches:
		var mm: MultiMesh = B.mm
		var off: int = B.off
		mm.buffer = _initbuf.slice(off, off + int(B.cap) * 16)
		mm.visible_instance_count = B.hw
		B.init = false
	_initbuf = PackedFloat32Array()


func _xf(id: int, x: float, y: float, z: float, k: float, extra_rot: float) -> Transform3D:
	var b := Basis(Vector3.UP, prot[id] + extra_rot) * Basis.from_scale(Vector3(psx[id] * k, psy[id] * k, psz[id] * k))
	return Transform3D(b, Vector3(x, y, z))


# ---------------------------------------------------------------- spills

## Кто-то уронил товары: новая куча грязи. Возвращает, сколько добавилось.
func spill(center: Vector2, n_crumbs: int, n_items: int) -> int:
	var added := 0
	var sg := rng.randf_range(0.5, 1.2)
	var wsum := 0
	for w in ITEM_WEIGHTS:
		wsum += w
	for i in n_crumbs + n_items:
		var tries := 0
		while tries < 6:
			tries += 1
			var x := center.x + _gauss() * sg
			var z := center.y + _gauss() * sg
			if not store.is_free(x, z):
				continue
			var kind := 0
			if i >= n_crumbs:
				var r := rng.randi() % wsum
				kind = 1
				while r >= ITEM_WEIGHTS[kind]:
					r -= ITEM_WEIGHTS[kind]
					kind += 1
			if _spawn(kind, x, z) >= 0:
				added += 1
			break
	total += added
	return added


# ---------------------------------------------------------------- update

func update(dt: float, suckers: Array) -> void:
	for si in suckers.size():
		var s: Sucker = suckers[si]
		s.blocked_level = 0
		s.full = false
		if s.active:
			_scan(s, si)
	_animate(dt, suckers)


func _scan(s: Sucker, si: int) -> void:
	var reach := s.radius + 0.25
	var c0x := clampi(int((s.x - reach - Store.MIN_X) / CELL), 0, gw - 1)
	var c1x := clampi(int((s.x + reach - Store.MIN_X) / CELL), 0, gw - 1)
	var c0z := clampi(int((s.z - reach - Store.MIN_Z) / CELL), 0, gh - 1)
	var c1z := clampi(int((s.z + reach - Store.MIN_Z) / CELL), 0, gh - 1)
	var r := s.radius
	for cz in range(c0z, c1z + 1):
		for cx in range(c0x, c1x + 1):
			var ci := cz * gw + cx
			if cell_count[ci] == 0:
				continue
			var list: Array = cells[ci]
			var write := 0
			for li in list.size():
				var id: int = list[li]
				var st := pstate[id]
				if st != 1:
					continue  # выбрасываем из списка
				# частица могла переродиться в другой клетке
				if _cell_of(px[id], pz[id]) != ci:
					continue
				list[write] = id
				write += 1
				var dx := px[id] - s.x
				var dz := pz[id] - s.z
				var kind := pkind[id]
				var rr: float = r + KIND_RADIUS[kind] * 0.6
				if dx * dx + dz * dz > rr * rr:
					continue
				if KIND_LEVEL[kind] > s.power:
					s.blocked_level = maxi(s.blocked_level, KIND_LEVEL[kind])
					continue
				var u: int = KIND_UNITS[kind]
				if s.space_left() < u:
					s.full = true
					continue
				s.pending += u
				pstate[id] = 2
				pt[id] = 0.0
				ptspd[id] = 1.0 / (0.16 + sqrt(dx * dx + dz * dz) * 0.3)
				px0[id] = px[id]
				pz0[id] = pz[id]
				psucker[id] = si
				cell_count[ci] -= 1
				sucking.append(id)
			list.resize(write)


func _animate(dt: float, suckers: Array) -> void:
	var i := sucking.size() - 1
	while i >= 0:
		var id := sucking[i]
		var s: Sucker = suckers[psucker[id]] if psucker[id] < suckers.size() else null
		var t := pt[id] + dt * ptspd[id]
		var B: Dictionary = batches[pbatch[id]]
		var mm: MultiMesh = B.mm
		if t >= 1.0 or s == null:
			pstate[id] = 0
			mm.set_instance_transform(pinst[id], Transform3D(_ZERO_BASIS, Vector3.ZERO))
			(B.free as Array[int]).append(pinst[id])
			pid_free[pid_free_n] = id
			pid_free_n += 1
			remaining -= 1
			if s != null:
				var kind := pkind[id]
				var u: int = KIND_UNITS[kind]
				s.pending -= u
				s.bin += u
				if s.on_collect.is_valid():
					s.on_collect.call(kind, u)
			sucking[i] = sucking[sucking.size() - 1]
			sucking.resize(sucking.size() - 1)
			i -= 1
			continue
		pt[id] = t
		var e := t * t
		var x := px0[id] + (s.x - px0[id]) * e
		var z := pz0[id] + (s.z - pz0[id]) * e
		px[id] = x
		pz[id] = z
		var y := sin(t * PI) * 0.09
		mm.set_instance_transform(pinst[id], _xf(id, x, y, z, 1.0 - e * 0.85, t * 9.0))
		i -= 1


# ---------------------------------------------------------------- queries

## Центр ближайшей клетки с грязью (или Vector2.INF).
func nearest_dirt(x: float, z: float) -> Vector2:
	var best := INF
	var bp := Vector2.INF
	for ci in cell_count.size():
		if cell_count[ci] <= 0:
			continue
		var c := Vector2(Store.MIN_X + (ci % gw + 0.5) * CELL, Store.MIN_Z + (ci / gw + 0.5) * CELL)
		var d := c.distance_squared_to(Vector2(x, z))
		if d < best:
			best = d
			bp = c
	return bp


## Хорошая цель для помощника: много грязи и недалеко.
func best_target(x: float, z: float, avoid: Vector2) -> Vector2:
	var best := -1.0
	var bp := Vector2.INF
	for k in 60:
		var ci := rng.randi() % cell_count.size()
		var n := cell_count[ci]
		if n <= 0:
			continue
		var c := Vector2(Store.MIN_X + (ci % gw + 0.5) * CELL, Store.MIN_Z + (ci / gw + 0.5) * CELL)
		var score := float(mini(n, 400)) / (2.0 + c.distance_to(Vector2(x, z))) - (3.0 if c.distance_to(avoid) < 3.0 else 0.0)
		if score > best:
			best = score
			bp = c
	if bp == Vector2.INF:
		bp = nearest_dirt(x, z)
	return bp
