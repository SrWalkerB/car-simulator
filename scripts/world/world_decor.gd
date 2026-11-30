class_name WorldDecor
extends RefCounted
## Decoração do mundo, gerada a partir do terreno:
##  - muretas de pedra e cercas de madeira ao longo da estrada (com colisão)
##  - placas de curva (chevron) do lado de fora das curvas fechadas
##  - pinheiros, árvores de copa, arbustos e pedras (MultiMesh, flat shading)
##  - grama em blocos com vento (shader) e distância de visão limitada
## Tudo low-poly com cores por vértice/instância: poucos draw calls.

const GRASS_SHADER := preload("res://shaders/grass.gdshader")

var terrain: OpenWorldTerrain
var parent: Node3D
var rng := RandomNumberGenerator.new()
var _forest := FastNoiseLite.new()


func _init(p_terrain: OpenWorldTerrain, p_parent: Node3D, seed_value: int) -> void:
	terrain = p_terrain
	parent = p_parent
	rng.seed = seed_value * 31 + 5
	_forest.seed = seed_value + 9
	_forest.frequency = 0.011


# =================================================================== bordas da estrada

func build_road_borders() -> void:
	var boxes_xf: Array[Transform3D] = []
	var boxes_col: Array[Color] = []
	var body := StaticBody3D.new()
	body.name = "RoadBorders"
	body.set_meta("loose", 0.0)
	parent.add_child(body)
	var wall_shape := BoxShape3D.new()
	wall_shape.size = Vector3(2.5, 0.8, 0.62)
	var fence_shape := BoxShape3D.new()
	fence_shape.size = Vector3(2.5, 1.0, 0.16)

	var pts := terrain.road_points
	var lens := terrain.road_lengths
	var count := pts.size()
	var step := 2.4
	var offset := terrain.road_half_width + 1.8
	var i := 0
	while i < count - 1:
		var j := i
		while j < count - 1 and lens[j] - lens[i] < step:
			j += 1
		var kind := _border_kind(lens[i])
		if kind != "":
			for side: float in [-1.0, 1.0]:
				var ra := _right(i) * side * offset
				var rb := _right(j) * side * offset
				var a := pts[i] + ra
				var b := pts[j] + rb
				if terrain.pad_weight(a.x, a.z) > 0.01 or terrain.pad_weight(b.x, b.z) > 0.01:
					continue
				a.y = terrain.sample_height(a.x, a.z)
				b.y = terrain.sample_height(b.x, b.z)
				var frame := _frame(a, b)
				var length := a.distance_to(b)
				if kind == "wall":
					_wall_piece(frame, length, boxes_xf, boxes_col)
					_add_shape(body, wall_shape, frame, Vector3(length * 0.5, 0.32, 0.0))
				else:
					_fence_piece(frame, length, boxes_xf, boxes_col)
					_add_shape(body, fence_shape, frame, Vector3(length * 0.5, 0.5, 0.0))
		i = j

	var box := BoxMesh.new()
	box.size = Vector3.ONE
	_multimesh("BorderBoxes", box, boxes_xf, boxes_col, _vc_material(), true)
	_build_chevrons()


func _border_kind(s: float) -> String:
	var m := fmod(s, 380.0)
	if m < 160.0:
		return "wall"
	if m < 195.0:
		return ""
	if m < 345.0:
		return "fence"
	return ""


func _right(i: int) -> Vector3:
	var t := terrain.road_tangents[i]
	return Vector3(-t.z, 0.0, t.x)


## Base ortonormal: X ao longo de a->b (acompanha o declive), Y para cima.
func _frame(a: Vector3, b: Vector3) -> Transform3D:
	var fwd := (b - a).normalized()
	var side := fwd.cross(Vector3.UP).normalized()
	var up := side.cross(fwd)
	return Transform3D(Basis(fwd, up, side), a)


func _add_shape(body: StaticBody3D, shape: Shape3D, frame: Transform3D, local: Vector3) -> void:
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.transform = frame * Transform3D(Basis.IDENTITY, local)
	body.add_child(cs)


func _jitter_basis(size: Vector3, angle: float) -> Basis:
	var b := Basis.from_euler(Vector3(rng.randf_range(-angle, angle), rng.randf_range(-angle, angle), rng.randf_range(-angle, angle)))
	return b.scaled(size)


func _wall_piece(frame: Transform3D, length: float, xfs: Array[Transform3D], cols: Array[Color]) -> void:
	# Mureta de pedra empilhada: 2 pedras embaixo, 3 em cima, desencontradas.
	var rows := [
		{"v": 0.12, "h": 0.42, "d": 0.62, "parts": [0.5, 0.5]},
		{"v": 0.5, "h": 0.34, "d": 0.52, "parts": [0.25, 0.5, 0.25]},
	]
	for row in rows:
		var u := 0.0
		var parts: Array = row["parts"]
		for frac in parts:
			var seg: float = length * float(frac)
			var size := Vector3(seg - 0.05, float(row["h"]), float(row["d"])) * Vector3(rng.randf_range(0.9, 1.04), rng.randf_range(0.85, 1.1), rng.randf_range(0.9, 1.08))
			var local := Transform3D(_jitter_basis(size, 0.05), Vector3(u + seg * 0.5, float(row["v"]), rng.randf_range(-0.03, 0.03)))
			xfs.append(frame * local)
			var g := rng.randf_range(0.5, 0.68)
			cols.append(Color(g, g * rng.randf_range(0.97, 1.01), g * rng.randf_range(0.93, 0.99)))
			u += seg


func _fence_piece(frame: Transform3D, length: float, xfs: Array[Transform3D], cols: Array[Color]) -> void:
	var wood := Color(0.52, 0.38, 0.25) * rng.randf_range(0.85, 1.1)
	wood.a = 1.0
	# poste
	xfs.append(frame * Transform3D(_jitter_basis(Vector3(0.14, 1.25, 0.14), 0.03), Vector3(0.0, 0.45, 0.0)))
	cols.append(wood.darkened(0.15))
	# duas travessas
	for v: float in [0.48, 0.88]:
		xfs.append(frame * Transform3D(_jitter_basis(Vector3(length + 0.08, 0.1, 0.05), 0.015), Vector3(length * 0.5, v, 0.05)))
		cols.append(wood)


func _build_chevrons() -> void:
	var pts := terrain.road_points
	var tans := terrain.road_tangents
	var lens := terrain.road_lengths
	var count := pts.size()
	var post_mesh := BoxMesh.new()
	post_mesh.size = Vector3(0.1, 1.3, 0.1)
	post_mesh.material = _flat_material(Color(0.35, 0.33, 0.3))
	var panel_mesh := BoxMesh.new()
	panel_mesh.size = Vector3(0.62, 0.62, 0.04)
	panel_mesh.material = _flat_material(Color(0.98, 0.8, 0.1))
	var bar_mesh := BoxMesh.new()
	bar_mesh.size = Vector3(0.36, 0.09, 0.02)
	bar_mesh.material = _flat_material(Color(0.08, 0.08, 0.08))

	var signs := Node3D.new()
	signs.name = "CurveSigns"
	parent.add_child(signs)
	var last_s := -100.0
	for i in count:
		var t_prev := tans[(i - 7 + count) % count]
		var t_next := tans[(i + 7) % count]
		var inward := t_next - t_prev
		var curvature := inward.length() / 14.0
		if curvature < 1.0 / 42.0 or lens[i] - last_s < 11.0:
			continue
		last_s = lens[i]
		var right := _right(i)
		var inside_right := right.dot(inward) > 0.0
		var outside := -right if inside_right else right
		var pos := pts[i] + outside * (terrain.road_half_width + 3.0)
		if terrain.pad_weight(pos.x, pos.z) > 0.01:
			continue
		pos.y = terrain.sample_height(pos.x, pos.z)
		# Placa virada para quem vem: X = direita do motorista, Z = -tangente.
		var t := tans[i]
		var basis := Basis(right, Vector3.UP, -t)
		var sign_node := Node3D.new()
		sign_node.transform = Transform3D(basis, pos)
		signs.add_child(sign_node)
		var post := MeshInstance3D.new()
		post.mesh = post_mesh
		post.position = Vector3(0, 0.65, -0.04)
		sign_node.add_child(post)
		var panel := MeshInstance3D.new()
		panel.mesh = panel_mesh
		panel.position = Vector3(0, 1.35, 0)
		sign_node.add_child(panel)
		# Seta ">" apontando para dentro da curva.
		var dir := 1.0 if inside_right else -1.0
		for k: float in [-1.0, 1.0]:
			var bar := MeshInstance3D.new()
			bar.mesh = bar_mesh
			bar.rotation = Vector3(0, 0, -k * dir * deg_to_rad(40.0))
			bar.position = Vector3(0.0, 1.35 + k * 0.1, 0.035)
			sign_node.add_child(bar)


# =================================================================== vegetação

func build_vegetation() -> void:
	var pine := _pine_mesh()
	var broad := _broadleaf_mesh()
	var bush := _bush_mesh()
	var rock := _rock_mesh()

	var trees_body := StaticBody3D.new()
	trees_body.name = "TreeColliders"
	trees_body.set_meta("loose", 0.0)
	parent.add_child(trees_body)
	var trunk_shape := CylinderShape3D.new()
	trunk_shape.radius = 0.3
	trunk_shape.height = 4.0

	var pine_xf: Array[Transform3D] = []
	var pine_col: Array[Color] = []
	for k in terrain.pine_count:
		var p := _find_spot(terrain.road_half_width + 6.0, true)
		if not p.is_finite():
			continue
		var s := rng.randf_range(0.8, 1.6)
		pine_xf.append(Transform3D(Basis.from_scale(Vector3(s, s * rng.randf_range(0.9, 1.25), s)).rotated(Vector3.UP, rng.randf() * TAU), p))
		pine_col.append(_tint(0.12))
		_add_trunk(trees_body, trunk_shape, p)
	_multimesh("Pines", pine, pine_xf, pine_col, _vc_material(), true)

	var broad_xf: Array[Transform3D] = []
	var broad_col: Array[Color] = []
	for k in terrain.broadleaf_count:
		var p := _find_spot(terrain.road_half_width + 6.0, true)
		if not p.is_finite():
			continue
		var s := rng.randf_range(0.85, 1.4)
		broad_xf.append(Transform3D(Basis.from_scale(Vector3(s, s * rng.randf_range(0.9, 1.2), s)).rotated(Vector3.UP, rng.randf() * TAU), p))
		broad_col.append(_tint(0.14))
		_add_trunk(trees_body, trunk_shape, p)
	_multimesh("Broadleaves", broad, broad_xf, broad_col, _vc_material(), true)

	var bush_xf: Array[Transform3D] = []
	var bush_col: Array[Color] = []
	for k in terrain.bush_count:
		var p := _find_spot(terrain.road_half_width + 3.0, true)
		if not p.is_finite():
			continue
		var s := rng.randf_range(0.6, 1.3)
		bush_xf.append(Transform3D(Basis.from_scale(Vector3(s, s * 0.8, s)).rotated(Vector3.UP, rng.randf() * TAU), p))
		bush_col.append(_tint(0.15))
	_multimesh("Bushes", bush, bush_xf, bush_col, _vc_material(), true)

	var rocks_body := StaticBody3D.new()
	rocks_body.name = "RockColliders"
	rocks_body.set_meta("loose", 0.0)
	parent.add_child(rocks_body)
	var rock_xf: Array[Transform3D] = []
	var rock_col: Array[Color] = []
	for k in terrain.rock_count:
		var p := _find_spot(terrain.road_half_width + 2.5, false)
		if not p.is_finite():
			continue
		var s := rng.randf_range(0.25, 1.0) * rng.randf_range(0.6, 1.6)
		var basis := Basis.from_euler(Vector3(rng.randf_range(-0.3, 0.3), rng.randf() * TAU, rng.randf_range(-0.3, 0.3))).scaled(Vector3(s * rng.randf_range(0.9, 1.4), s * rng.randf_range(0.5, 0.9), s))
		rock_xf.append(Transform3D(basis, p + Vector3.UP * s * 0.15))
		var g := rng.randf_range(0.8, 1.1)
		rock_col.append(Color(g, g, g * rng.randf_range(0.95, 1.02)))
		if s > 0.7:
			var sphere := SphereShape3D.new()
			sphere.radius = s * 0.75
			var cs := CollisionShape3D.new()
			cs.shape = sphere
			cs.position = p
			rocks_body.add_child(cs)
	_multimesh("Rocks", rock, rock_xf, rock_col, _vc_material(), true)


func _add_trunk(body: StaticBody3D, shape: Shape3D, p: Vector3) -> void:
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.position = p + Vector3.UP * 2.0
	body.add_child(cs)


func _tint(amount: float) -> Color:
	var v := rng.randf_range(-amount, amount)
	return Color(1.0 + v + rng.randf_range(-0.04, 0.04), 1.0 + v, 1.0 + v * 0.6 + rng.randf_range(-0.04, 0.04))


## Ponto aleatório fora da estrada/estações. Árvores se agrupam em bosques
## (ruído) e há mais delas perto da estrada, como num corredor de rali.
func _find_spot(min_road: float, clustered: bool) -> Vector3:
	var lim := terrain.size * 0.5 * 0.93
	for attempt in 40:
		var x := rng.randf_range(-lim, lim)
		var z := rng.randf_range(-lim, lim)
		if terrain.pad_weight(x, z) > 0.02:
			continue
		if Vector2(x, z).distance_to(OpenWorldTerrain.BANKED_CENTER) < 62.0:
			continue
		var d := terrain.road_distance(x, z)
		if d < min_road:
			continue
		if clustered:
			var f := _forest.get_noise_2d(x, z)
			var chance := smoothstep(-0.2, 0.45, f) + (0.35 if d < 28.0 else 0.0)
			if rng.randf() > chance:
				continue
		return Vector3(x, terrain.sample_height(x, z), z)
	return Vector3(INF, INF, INF)


# =================================================================== grama

func build_grass() -> void:
	var tuft := _tuft_mesh()
	var mat := ShaderMaterial.new()
	mat.shader = GRASS_SHADER
	var chunk := terrain.grass_chunk_size
	var lim := terrain.size * 0.5 * 0.88
	var cells := int(ceil(lim * 2.0 / chunk))
	var root := Node3D.new()
	root.name = "Grass"
	parent.add_child(root)
	for cz in cells:
		for cx in cells:
			var x0 := -lim + cx * chunk
			var z0 := -lim + cz * chunk
			var xfs: Array[Transform3D] = []
			var cols: Array[Color] = []
			for k in terrain.grass_per_chunk:
				var x := x0 + rng.randf() * chunk
				var z := z0 + rng.randf() * chunk
				if terrain.road_distance(x, z) < terrain.road_half_width + 0.7:
					continue
				if terrain.pad_weight(x, z) > 0.12:
					continue
				var y := terrain.sample_height(x, z)
				var s := rng.randf_range(0.7, 1.35)
				var flower := rng.randf() < 0.05
				if flower:
					s *= 0.7
				xfs.append(Transform3D(Basis.from_scale(Vector3(s, s * rng.randf_range(0.8, 1.3), s)).rotated(Vector3.UP, rng.randf() * TAU), Vector3(x, y - 0.03, z)))
				if flower:
					cols.append(Color(1.0, 1.0, 0.95) if rng.randf() < 0.6 else Color(1.0, 0.85, 0.35))
				else:
					var g := rng.randf_range(0.85, 1.15)
					cols.append(Color(0.55 * g + rng.randf_range(0.0, 0.12), 0.7 * g, 0.32 * g))
			if xfs.is_empty():
				continue
			var mmi := _multimesh("Chunk", tuft, xfs, cols, mat, false, root)
			mmi.visibility_range_end = terrain.grass_view_distance
			mmi.visibility_range_end_margin = 10.0


# =================================================================== malhas

func _vc_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = true
	m.roughness = 1.0
	m.metallic_specular = 0.0
	return m


func _flat_material(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 1.0
	m.metallic_specular = 0.0
	return m


func _multimesh(name: String, mesh: Mesh, xfs: Array[Transform3D], cols: Array[Color], mat: Material, shadows: bool, into: Node3D = null) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = xfs.size()
	for k in xfs.size():
		mm.set_instance_transform(k, xfs[k])
		mm.set_instance_color(k, cols[k])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = name
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	(into if into else parent).add_child(mmi)
	return mmi


## Junta primitivas numa malha só, com flat shading (normal por face),
## cor por vértice e "amassado" opcional para quebrar a regularidade.
class FlatMesh:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()

	func add(prim: PrimitiveMesh, xform: Transform3D, color: Color, jitter := 0.0, seed_value := 0) -> void:
		var arr := prim.get_mesh_arrays()
		var pv: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var moved := {}
		var noise := RandomNumberGenerator.new()
		for t in range(0, idx.size(), 3):
			var tri: Array[Vector3] = []
			for k in 3:
				var v := pv[idx[t + k]]
				if jitter > 0.0:
					var key := Vector3i(roundi(v.x * 1000.0), roundi(v.y * 1000.0), roundi(v.z * 1000.0))
					if not moved.has(key):
						noise.seed = hash(key) + seed_value
						moved[key] = Vector3(noise.randf_range(-1, 1), noise.randf_range(-1, 1), noise.randf_range(-1, 1)) * jitter
					v += moved[key]
				tri.append(xform * v)
			var a := tri[0]
			var b := tri[1]
			var c := tri[2]
			var n := (c - a).cross(b - a)
			if n.length_squared() < 1e-10:
				continue
			n = n.normalized()
			var center := (a + b + c) / 3.0
			if n.dot(center - xform.origin) < 0.0:
				var tmp := b
				b = c
				c = tmp
				n = -n
			verts.append_array(PackedVector3Array([a, b, c]))
			normals.append_array(PackedVector3Array([n, n, n]))
			colors.append_array(PackedColorArray([color, color, color]))

	func commit() -> ArrayMesh:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		return mesh


func _cyl(top: float, bottom: float, height: float, segments: int) -> CylinderMesh:
	var m := CylinderMesh.new()
	m.top_radius = top
	m.bottom_radius = bottom
	m.height = height
	m.radial_segments = segments
	m.rings = 0
	return m


func _sphere(radius: float, segments: int, rings: int) -> SphereMesh:
	var m := SphereMesh.new()
	m.radius = radius
	m.height = radius * 2.0
	m.radial_segments = segments
	m.rings = rings
	return m


func _at(y: float, x := 0.0, z := 0.0) -> Transform3D:
	return Transform3D(Basis.IDENTITY, Vector3(x, y, z))


func _pine_mesh() -> ArrayMesh:
	var f := FlatMesh.new()
	f.add(_cyl(0.12, 0.2, 1.6, 6), _at(0.7), Color(0.42, 0.3, 0.2))
	var tiers := [[1.75, 2.3, 1.95, Color(0.22, 0.43, 0.3)], [1.35, 2.1, 3.15, Color(0.25, 0.47, 0.32)], [0.95, 1.9, 4.25, Color(0.28, 0.51, 0.35)]]
	var s := 1
	for tier in tiers:
		f.add(_cyl(0.0, float(tier[0]), float(tier[1]), 7), _at(float(tier[2])), tier[3], 0.09, s)
		s += 1
	return f.commit()


func _broadleaf_mesh() -> ArrayMesh:
	var f := FlatMesh.new()
	f.add(_cyl(0.13, 0.22, 3.0, 6), _at(1.4), Color(0.5, 0.42, 0.33))
	var green := Color(0.42, 0.6, 0.3)
	f.add(_sphere(1.45, 7, 4), _at(3.6), green, 0.16, 1)
	f.add(_sphere(1.0, 6, 4), _at(3.1, 0.95, 0.3), green.darkened(0.06), 0.12, 2)
	f.add(_sphere(1.05, 6, 4), _at(3.2, -0.85, -0.45), green.lightened(0.05), 0.12, 3)
	f.add(_sphere(0.85, 6, 3), _at(4.5, 0.15, 0.2), green.lightened(0.1), 0.1, 4)
	return f.commit()


func _bush_mesh() -> ArrayMesh:
	var f := FlatMesh.new()
	var green := Color(0.33, 0.5, 0.25)
	f.add(_sphere(0.75, 6, 3), _at(0.35), green, 0.1, 1)
	f.add(_sphere(0.55, 6, 3), _at(0.3, 0.6, 0.2), green.lightened(0.06), 0.08, 2)
	f.add(_sphere(0.5, 6, 3), _at(0.28, -0.5, -0.3), green.darkened(0.05), 0.08, 3)
	return f.commit()


func _rock_mesh() -> ArrayMesh:
	var f := FlatMesh.new()
	f.add(_sphere(1.0, 7, 4), _at(0.0), Color(0.56, 0.55, 0.52), 0.2, 7)
	return f.commit()


func _tuft_mesh() -> ArrayMesh:
	# 5 lâminas finas em leque; base escura, ponta clara.
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var r := RandomNumberGenerator.new()
	r.seed = 3
	for k in 5:
		var ang := TAU * k / 5.0 + r.randf_range(-0.3, 0.3)
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var side := Vector3(-dir.z, 0.0, dir.x) * 0.035
		var base := dir * 0.04
		var h := r.randf_range(0.28, 0.45)
		var tip := dir * r.randf_range(0.08, 0.16) + Vector3.UP * h
		verts.append_array(PackedVector3Array([base - side, tip, base + side]))
		for _i in 3:
			normals.append(Vector3.UP)
		colors.append_array(PackedColorArray([Color(0.55, 0.55, 0.55), Color(1, 1, 1), Color(0.55, 0.55, 0.55)]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
