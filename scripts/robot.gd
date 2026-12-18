class_name RobotModel
extends Node3D
## Модель робота-пылесоса: корпус, лидар, бампер, крутящиеся щётки,
## мягкая тень и кольцо зоны всасывания.

var brushes: Array[Node3D] = []
var ring: MeshInstance3D
var ring_mat: StandardMaterial3D
var led_mat: StandardMaterial3D
var lidar: Node3D
var _spin := 0.0


static func _m(c: Color, rough := 0.4, unshaded := false) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	if unshaded:
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return m


func _cyl(r: float, h: float, y: float, m: Material, seg := 40) -> MeshInstance3D:
	var c := CylinderMesh.new()
	c.top_radius = r
	c.bottom_radius = r
	c.height = h
	c.radial_segments = seg
	c.rings = 1
	var mi := MeshInstance3D.new()
	mi.mesh = c
	mi.material_override = m
	mi.position.y = y
	add_child(mi)
	return mi


func build(r: float, body: Color, accent: Color, with_ring: bool) -> void:
	# тень
	var shadow := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(r * 2.8, r * 2.8)
	shadow.mesh = q
	shadow.rotation.x = -PI / 2
	shadow.position.y = 0.004
	var sm := StandardMaterial3D.new()
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sm.albedo_texture = _radial_tex()
	sm.albedo_color = Color(0, 0, 0, 0.55)
	sm.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	shadow.material_override = sm
	add_child(shadow)

	if with_ring:
		ring = MeshInstance3D.new()
		ring.mesh = _ring_mesh(0.9, 1.0, 64)
		ring_mat = StandardMaterial3D.new()
		ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		ring_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		ring_mat.albedo_color = Color(0.2, 0.75, 1.0, 0.45)
		ring_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		ring_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		ring.material_override = ring_mat
		ring.position.y = 0.006
		add_child(ring)

	var body_m := _m(body, 0.3)
	var dark := _m(Color("#2a2e33"), 0.5)
	_cyl(r, 0.085, 0.06, body_m)
	_cyl(r * 0.94, 0.006, 0.105, _m(body.lightened(0.06), 0.25))
	# декоративное кольцо на крышке
	var ring_top := MeshInstance3D.new()
	ring_top.mesh = _ring_mesh(r * 0.62, r * 0.65, 48)
	ring_top.material_override = _m(body.darkened(0.25), 0.5)
	ring_top.position.y = 0.109
	add_child(ring_top)
	# бампер (передняя половина)
	var bump := CylinderMesh.new()
	bump.top_radius = r * 1.01
	bump.bottom_radius = r * 1.01
	bump.height = 0.05
	bump.radial_segments = 40
	bump.rings = 1
	bump.cap_top = false
	bump.cap_bottom = false
	var bump_mi := MeshInstance3D.new()
	bump_mi.mesh = _half(bump)
	bump_mi.material_override = dark
	bump_mi.position.y = 0.05
	add_child(bump_mi)
	# лидар
	lidar = Node3D.new()
	lidar.position = Vector3(0, 0.105, r * 0.15)
	add_child(lidar)
	var l1 := _cyl(r * 0.24, 0.045, 0.022, _m(body.darkened(0.08), 0.3))
	l1.reparent(lidar, false)
	var l2 := _cyl(r * 0.25, 0.012, 0.05, dark)
	l2.reparent(lidar, false)
	# светодиод
	led_mat = _m(accent, 1.0, true)
	var led := _cyl(r * 0.06, 0.008, 0.11, led_mat, 16)
	led.position.z = -r * 0.45
	# щётки
	for sx in [-1.0, 1.0]:
		var b := Node3D.new()
		b.position = Vector3(sx * r * 0.62, 0.012, r * 0.62)
		add_child(b)
		for k in 3:
			var arm := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = Vector3(0.008, 0.004, r * 0.42)
			arm.mesh = bm
			arm.material_override = _m(Color("#d84315") if sx < 0 else Color("#455a64"), 0.8)
			arm.position = Vector3(0, 0, 0)
			var pivot := Node3D.new()
			pivot.rotation.y = k * TAU / 3.0
			b.add_child(pivot)
			pivot.add_child(arm)
			arm.position.z = r * 0.2
		brushes.append(b)


func set_ring_radius(rr: float) -> void:
	if ring:
		ring.scale = Vector3(rr, 1, rr)


func set_ring_color(c: Color) -> void:
	if ring_mat:
		ring_mat.albedo_color = c


func animate(dt: float, moving: float) -> void:
	_spin += dt * (14.0 + moving * 10.0)
	for i in brushes.size():
		brushes[i].rotation.y = _spin * (1.0 if i == 0 else -1.0)
	if lidar:
		lidar.rotation.y += dt * 6.0


static func _radial_tex() -> ImageTexture:
	var n := 64
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var d := Vector2(x - n / 2.0 + 0.5, y - n / 2.0 + 0.5).length() / (n / 2.0)
			var a := clampf(1.0 - d, 0.0, 1.0)
			a = a * a * (3.0 - 2.0 * a)
			img.set_pixel(x, y, Color(1, 1, 1, a))
	return ImageTexture.create_from_image(img)


static func _ring_mesh(r0: float, r1: float, seg: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_normal(Vector3.UP)
	for i in seg:
		var a0 := TAU * i / seg
		var a1 := TAU * (i + 1) / seg
		var p0 := Vector3(sin(a0) * r0, 0, cos(a0) * r0)
		var p1 := Vector3(sin(a0) * r1, 0, cos(a0) * r1)
		var p2 := Vector3(sin(a1) * r1, 0, cos(a1) * r1)
		var p3 := Vector3(sin(a1) * r0, 0, cos(a1) * r0)
		st.add_vertex(p0)
		st.add_vertex(p1)
		st.add_vertex(p2)
		st.add_vertex(p0)
		st.add_vertex(p2)
		st.add_vertex(p3)
	return st.commit()


## Оставляет только переднюю (+Z) половину бокового цилиндра.
static func _half(m: Mesh) -> ArrayMesh:
	var arrays := m.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for t in range(0, idx.size(), 3):
		var a := verts[idx[t]]
		var b := verts[idx[t + 1]]
		var c := verts[idx[t + 2]]
		if (a.z + b.z + c.z) / 3.0 < -0.02:
			continue
		for k in 3:
			st.set_normal(norms[idx[t + k]])
			st.add_vertex(verts[idx[t + k]])
	return st.commit()
