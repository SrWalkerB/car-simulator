@tool
class_name OpenWorldTerrain
extends Node3D
## Gera o mundo aberto: relevo low-poly (flat shading + cores por vértice),
## estrada de cascalho em circuito com muretas/cercas/placas, áreas planas
## com estações de teste de suspensão, vegetação e grama com vento.
## Roda também no editor para você ver o mapa.
##
## Layout (o carro nasce em 0,0 olhando para -Z, já na estrada):
##   Norte  (0, -90)     lombadas em sequência (a estrada passa por cima)
##   Leste  (100, 0)     skidpad: círculo pintado para drift
##   Oeste  (-100, 0)    salto "mesa"
##   Sudoeste (-90, 110) curva inclinada (banked)
##   Nordeste (100,-100) degraus/meio-fio e lombadas de um lado só
##   Sudeste (105, 115)  morro íngreme

@export var size := 400.0
@export var cell_size := 2.0
@export var hill_height := 11.0
@export var bump_height := 1.0
@export var noise_seed := 7

@export_group("Estrada")
@export var road_half_width := 4.2
## Faixa plana além da borda da estrada (onde ficam muretas/cercas).
@export var road_flat_margin := 2.2
## Transição suave entre a estrada e o relevo.
@export var road_shoulder := 5.0

@export_group("Vegetação")
@export var pine_count := 460
@export var broadleaf_count := 220
@export var bush_count := 300
@export var rock_count := 170
@export var grass_chunk_size := 40.0
@export var grass_per_chunk := 450
@export var grass_view_distance := 95.0

@export var regenerate := false:
	set(value):
		if value and is_inside_tree():
			_generate()

const GRASS := Color(0.50, 0.66, 0.30)
const GRASS_DRY := Color(0.70, 0.70, 0.40)
const GRASS_DARK := Color(0.37, 0.53, 0.25)
const DIRT := Color(0.56, 0.46, 0.33)
const ROCK := Color(0.55, 0.53, 0.50)
const GRAVEL := Color(0.80, 0.74, 0.62)
const VERGE := Color(0.67, 0.64, 0.47)
const PAINT := Color(0.93, 0.93, 0.88)

## Áreas planas: centro (x, z), raio.
const PADS := [
	{"pos": Vector2(0, 0), "r": 42.0},
	{"pos": Vector2(0, -90), "r": 34.0},
	{"pos": Vector2(100, 0), "r": 46.0},
	{"pos": Vector2(-100, 0), "r": 56.0},
	{"pos": Vector2(-90, 110), "r": 56.0},
	{"pos": Vector2(100, -100), "r": 40.0},
]
const STEEP_HILL := {"pos": Vector2(105, 115), "height": 18.0, "sigma": 17.0}
const BANKED_CENTER := Vector2(-90, 110)

## Pontos de controle do circuito (spline Catmull-Rom fechada), em (x, z).
const ROAD_CONTROL := [
	Vector2(0, 30), Vector2(0, -60), Vector2(0, -125), Vector2(35, -158),
	Vector2(110, -162), Vector2(158, -120), Vector2(162, -40), Vector2(156, 40),
	Vector2(150, 100), Vector2(122, 152), Vector2(60, 160), Vector2(22, 122),
	Vector2(12, 72),
]

var _noise_large := FastNoiseLite.new()
var _noise_small := FastNoiseLite.new()
var _noise_color := FastNoiseLite.new()
var _generated: Node3D

# Grade de alturas final e distância até a estrada (por vértice da grade).
var _n := 0
var _half := 0.0
var _heights := PackedFloat32Array()
var _road_d := PackedFloat32Array()
var _road_h := PackedFloat32Array()

# Amostras do centro da estrada (~1 m entre elas).
var road_points: Array[Vector3] = []
var road_tangents: Array[Vector3] = []
var road_lengths := PackedFloat32Array()


func _ready() -> void:
	_generate()


func _generate() -> void:
	if _generated:
		_generated.queue_free()
	_generated = Node3D.new()
	_generated.name = "Generated"
	add_child(_generated)

	_noise_large.seed = noise_seed
	_noise_large.frequency = 0.006
	_noise_large.fractal_octaves = 3
	_noise_small.seed = noise_seed + 1
	_noise_small.frequency = 0.05
	_noise_color.seed = noise_seed + 2
	_noise_color.frequency = 0.018
	_noise_color.fractal_octaves = 2

	_build_heightfield()
	_build_terrain_mesh()
	_build_road_mesh()
	_build_washboard(Vector2(0, -90))
	_build_jump(Vector2(-100, 0))
	_build_banked_curve(Vector2(-90, 110))
	_build_curbs_and_side_bumps(Vector2(100, -100))

	var decor := WorldDecor.new(self, _generated, noise_seed)
	decor.build_road_borders()
	decor.build_vegetation()
	decor.build_grass()


# ------------------------------------------------------------------ consultas

func pad_weight(x: float, z: float) -> float:
	var w := 0.0
	for pad in PADS:
		var p: Vector2 = pad["pos"]
		var r: float = pad["r"]
		var d := Vector2(x, z).distance_to(p)
		w = maxf(w, 1.0 - smoothstep(r * 0.65, r, d))
	return w


## Altura final do terreno (bilinear na grade).
func sample_height(x: float, z: float) -> float:
	var fx := clampf((x + _half) / cell_size, 0.0, float(_n) - 0.001)
	var fz := clampf((z + _half) / cell_size, 0.0, float(_n) - 0.001)
	var ix := int(fx)
	var iz := int(fz)
	var tx := fx - ix
	var tz := fz - iz
	var g := iz * (_n + 1) + ix
	var top := lerpf(_heights[g], _heights[g + 1], tx)
	var bottom := lerpf(_heights[g + _n + 1], _heights[g + _n + 2], tx)
	return lerpf(top, bottom, tz)


## Distância horizontal até o centro da estrada (grande = longe).
func road_distance(x: float, z: float) -> float:
	var fx := clampf((x + _half) / cell_size, 0.0, float(_n) - 0.001)
	var fz := clampf((z + _half) / cell_size, 0.0, float(_n) - 0.001)
	var ix := int(fx)
	var iz := int(fz)
	var tx := fx - ix
	var tz := fz - iz
	var g := iz * (_n + 1) + ix
	var top := lerpf(_road_d[g], _road_d[g + 1], tx)
	var bottom := lerpf(_road_d[g + _n + 1], _road_d[g + _n + 2], tx)
	return lerpf(top, bottom, tz)


## Superfície no ponto: (grip, solto 0..1, cascalho 0..1). Usado pelas rodas.
func surface_at(p: Vector3) -> Vector3:
	var gravel := smoothstep(0.35, 0.7, pad_weight(p.x, p.z))
	gravel = maxf(gravel, 1.0 - smoothstep(road_half_width + 0.5, road_half_width + 2.0, road_distance(p.x, p.z)))
	return Vector3(lerpf(0.74, 0.85, gravel), lerpf(0.3, 1.0, gravel), gravel)


# ------------------------------------------------------------------ relevo

func _base_height(x: float, z: float) -> float:
	var h := _noise_large.get_noise_2d(x, z) * hill_height
	h += _noise_small.get_noise_2d(x, z) * bump_height
	var hp: Vector2 = STEEP_HILL["pos"]
	var sigma: float = STEEP_HILL["sigma"]
	var d2 := Vector2(x, z).distance_squared_to(hp)
	h += float(STEEP_HILL["height"]) * exp(-d2 / (2.0 * sigma * sigma))
	h = lerpf(h, 0.0, pad_weight(x, z))
	# Borda do mundo: colinas irregulares (não um paredão) contêm o carro.
	var edge := maxf(absf(x), absf(z)) / _half
	var wobble := _noise_large.get_noise_2d(x * 2.3 + 500.0, z * 2.3) * 0.06
	var e := smoothstep(0.78, 1.02, edge + wobble)
	h += e * (20.0 + _noise_large.get_noise_2d(x * 1.7, z * 1.7 + 300.0) * 10.0)
	return h


func _build_heightfield() -> void:
	_n = int(size / cell_size)
	_half = size * 0.5
	var count := (_n + 1) * (_n + 1)
	_heights.resize(count)
	_road_d.resize(count)
	_road_h.resize(count)
	for iz in _n + 1:
		for ix in _n + 1:
			var g := iz * (_n + 1) + ix
			_heights[g] = _base_height(-_half + ix * cell_size, -_half + iz * cell_size)
			_road_d[g] = 1.0e6
			_road_h[g] = 0.0

	_build_road_path()

	# "Carimba" a estrada na grade: distância mínima e altura da estrada.
	var flat := road_half_width + road_flat_margin
	var reach := flat + road_shoulder + 6.0
	var r_cells := int(ceil(reach / cell_size))
	for p in road_points:
		var cx := int(round((p.x + _half) / cell_size))
		var cz := int(round((p.z + _half) / cell_size))
		for dz in range(-r_cells, r_cells + 1):
			var iz := cz + dz
			if iz < 0 or iz > _n:
				continue
			for dx in range(-r_cells, r_cells + 1):
				var ix := cx + dx
				if ix < 0 or ix > _n:
					continue
				var d := Vector2(-_half + ix * cell_size - p.x, -_half + iz * cell_size - p.z).length()
				var g := iz * (_n + 1) + ix
				if d < _road_d[g]:
					_road_d[g] = d
					_road_h[g] = p.y

	for g in count:
		var d := _road_d[g]
		if d < flat + road_shoulder:
			var w := 1.0 - smoothstep(flat, flat + road_shoulder, d)
			_heights[g] = lerpf(_heights[g], _road_h[g], w)


func _build_road_path() -> void:
	road_points.clear()
	road_tangents.clear()
	road_lengths = PackedFloat32Array()
	var m := ROAD_CONTROL.size()
	var pts: Array[Vector2] = []
	for i in m:
		var p0: Vector2 = ROAD_CONTROL[(i - 1 + m) % m]
		var p1: Vector2 = ROAD_CONTROL[i]
		var p2: Vector2 = ROAD_CONTROL[(i + 1) % m]
		var p3: Vector2 = ROAD_CONTROL[(i + 2) % m]
		var steps := maxi(2, int(p1.distance_to(p2)))
		for k in steps:
			pts.append(_catmull(p0, p1, p2, p3, float(k) / steps))

	# Altura da estrada = relevo suavizado ao longo do caminho.
	var hs := PackedFloat32Array()
	hs.resize(pts.size())
	for i in pts.size():
		hs[i] = sample_height(pts[i].x, pts[i].y)
	for _k in 4:
		hs = _smooth_loop(hs, 10)

	var total := 0.0
	var count := pts.size()
	for i in count:
		var a := pts[i]
		var nxt := pts[(i + 1) % count]
		var prv := pts[(i - 1 + count) % count]
		var t := (nxt - prv).normalized()
		road_points.append(Vector3(a.x, hs[i], a.y))
		road_tangents.append(Vector3(t.x, 0.0, t.y))
		road_lengths.append(total)
		total += a.distance_to(nxt)


func _catmull(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, t: float) -> Vector2:
	var t2 := t * t
	var t3 := t2 * t
	return 0.5 * ((2.0 * p1) + (p2 - p0) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 + (3.0 * p1 - p0 - 3.0 * p2 + p3) * t3)


func _smooth_loop(values: PackedFloat32Array, radius: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var n := values.size()
	out.resize(n)
	for i in n:
		var acc := 0.0
		for k in range(-radius, radius + 1):
			acc += values[(i + k + n) % n]
		out[i] = acc / (2 * radius + 1)
	return out


# ------------------------------------------------------------------ malha do terreno

func _color_at(x: float, z: float, slope: float, height: float) -> Color:
	var n := _noise_color.get_noise_2d(x, z)
	var c := GRASS.lerp(GRASS_DRY, smoothstep(0.05, 0.55, n))
	c = c.lerp(GRASS_DARK, smoothstep(0.1, 0.6, -n))
	c = c.lerp(DIRT, smoothstep(0.32, 0.6, slope))
	c = c.lerp(ROCK, smoothstep(0.55, 0.85, slope) * smoothstep(4.0, 12.0, height))
	# Acostamento gasto ao lado da estrada.
	var d := road_distance(x, z)
	c = c.lerp(VERGE, (1.0 - smoothstep(road_half_width, road_half_width + 3.0, d)) * 0.8)
	c = c.lerp(GRAVEL, smoothstep(0.3, 0.8, pad_weight(x, z)))
	# Skidpad: anel pintado.
	if absf(Vector2(x, z).distance_to(Vector2(100, 0)) - 25.0) < 1.0:
		c = PAINT
	var v := _noise_small.get_noise_2d(x * 4.0, z * 4.0) * 0.035
	return Color(c.r + v, c.g + v, c.b + v)


func _build_terrain_mesh() -> void:
	var n := _n
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	verts.resize(n * n * 6)
	normals.resize(n * n * 6)
	colors.resize(n * n * 6)

	var i := 0
	for iz in n:
		for ix in n:
			var x0 := -_half + ix * cell_size
			var z0 := -_half + iz * cell_size
			var x1 := x0 + cell_size
			var z1 := z0 + cell_size
			var a := Vector3(x0, _heights[iz * (n + 1) + ix], z0)
			var b := Vector3(x1, _heights[iz * (n + 1) + ix + 1], z0)
			var c := Vector3(x0, _heights[(iz + 1) * (n + 1) + ix], z1)
			var d := Vector3(x1, _heights[(iz + 1) * (n + 1) + ix + 1], z1)
			# Alterna a diagonal para um visual low-poly mais orgânico.
			var tris: Array
			if (ix + iz) % 2 == 0:
				tris = [[a, b, c], [b, d, c]]
			else:
				tris = [[a, b, d], [a, d, c]]
			for tri in tris:
				var p0: Vector3 = tri[0]
				var p1: Vector3 = tri[1]
				var p2: Vector3 = tri[2]
				var normal := (p1 - p0).cross(p2 - p0).normalized()
				if normal.y < 0.0:
					normal = -normal
					var tmp := p1
					p1 = p2
					p2 = tmp
				var center := (p0 + p1 + p2) / 3.0
				var col := _color_at(center.x, center.z, 1.0 - normal.y * normal.y, center.y)
				# Godot usa ordem horária para a face da frente.
				verts[i] = p0
				verts[i + 1] = p2
				verts[i + 2] = p1
				for k in 3:
					normals[i + k] = normal
					colors[i + k] = col
				i += 3

	var body := StaticBody3D.new()
	body.name = "Ground"
	# As rodas perguntam a superfície (grama/cascalho) para este nó.
	body.set_meta("terrain", self)
	_generated.add_child(body)
	var mi := MeshInstance3D.new()
	mi.mesh = _array_mesh(verts, normals, colors)
	body.add_child(mi)
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(verts)
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)


func _array_mesh(verts: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 1.0
	mat.metallic_specular = 0.0
	mesh.surface_set_material(0, mat)
	return mesh


# ------------------------------------------------------------------ estrada

func _build_road_mesh() -> void:
	# Seção transversal: borda, sulco, centro, sulco, borda.
	var hw := road_half_width
	var offsets := [-hw, -1.65, -0.85, 0.85, 1.65, hw]
	var strip_colors := [
		Color(0.77, 0.71, 0.58), Color(0.63, 0.57, 0.46), Color(0.81, 0.75, 0.63),
		Color(0.63, 0.57, 0.46), Color(0.77, 0.71, 0.58)]
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var count := road_points.size()
	for i in count:
		var j := (i + 1) % count
		var pa := road_points[i]
		var pb := road_points[j]
		var ra := Vector3(-road_tangents[i].z, 0.0, road_tangents[i].x)
		var rb := Vector3(-road_tangents[j].z, 0.0, road_tangents[j].x)
		var shade := _noise_small.get_noise_2d(pa.x * 2.0, pa.z * 2.0) * 0.03
		for k in offsets.size() - 1:
			var o0: float = offsets[k]
			var o1: float = offsets[k + 1]
			var a0 := pa + ra * o0 + Vector3.UP * 0.05
			var a1 := pa + ra * o1 + Vector3.UP * 0.05
			var b0 := pb + rb * o0 + Vector3.UP * 0.05
			var b1 := pb + rb * o1 + Vector3.UP * 0.05
			var base: Color = strip_colors[k]
			var col := Color(base.r + shade, base.g + shade, base.b + shade)
			for tri in [[a0, a1, b0], [a1, b1, b0]]:
				var p0: Vector3 = tri[0]
				var p1: Vector3 = tri[1]
				var p2: Vector3 = tri[2]
				var normal := (p1 - p0).cross(p2 - p0).normalized()
				if normal.y < 0.0:
					normal = -normal
					var tmp := p1
					p1 = p2
					p2 = tmp
				verts.append(p0)
				verts.append(p2)
				verts.append(p1)
				for _k in 3:
					normals.append(normal)
					colors.append(col)

	var body := StaticBody3D.new()
	body.name = "Road"
	body.set_meta("grip", 0.85)
	body.set_meta("loose", 1.0)
	_generated.add_child(body)
	var mi := MeshInstance3D.new()
	mi.mesh = _array_mesh(verts, normals, colors)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(mi)
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(verts)
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)


# ------------------------------------------------------------------ helpers

func _material(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 1.0
	m.metallic_specular = 0.0
	return m


func _static(name_: String, mesh: Mesh, shape: Shape3D, xform: Transform3D, grip := 1.0) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = name_
	body.transform = xform
	body.set_meta("grip", grip)
	body.set_meta("loose", 0.25)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	body.add_child(mi)
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	_generated.add_child(body)
	return body


## Cunha: base em y=0, sobe de 0 (z=0) até `height` (z=-length).
func _wedge(length: float, width: float, height: float, color: Color) -> Array:
	var hw := width * 0.5
	var p := [
		Vector3(-hw, 0, 0), Vector3(hw, 0, 0),
		Vector3(-hw, 0, -length), Vector3(hw, 0, -length),
		Vector3(-hw, height, -length), Vector3(hw, height, -length),
	]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var faces := [
		[p[0], p[4], p[1]], [p[1], p[4], p[5]],  # rampa
		[p[2], p[3], p[4]], [p[3], p[5], p[4]],  # traseira
		[p[0], p[2], p[4]],                      # lado esquerdo
		[p[1], p[5], p[3]],                      # lado direito
	]
	for f in faces:
		var a: Vector3 = f[0]
		var b: Vector3 = f[1]
		var c: Vector3 = f[2]
		var nrm := (c - a).cross(b - a).normalized()
		st.set_normal(nrm)
		st.add_vertex(a)
		st.add_vertex(b)
		st.add_vertex(c)
	var mesh := st.commit()
	mesh.surface_set_material(0, _material(color))
	var shape := ConvexPolygonShape3D.new()
	shape.points = PackedVector3Array(p)
	return [mesh, shape]


# ------------------------------------------------------------------ estações

func _build_washboard(center: Vector2) -> void:
	# 18 lombadas baixas em sequência: testa o amortecimento.
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.4
	mesh.bottom_radius = 0.4
	mesh.height = 10.0
	mesh.radial_segments = 10
	mesh.material = _material(DIRT)
	var shape := CylinderShape3D.new()
	shape.radius = 0.4
	shape.height = 10.0
	var rot := Basis(Vector3.FORWARD, PI * 0.5)
	for k in 18:
		var z := center.y + 15.0 - k * 1.8
		_static("Washboard%d" % k, mesh, shape, Transform3D(rot, Vector3(center.x, -0.26, z)))


func _build_jump(center: Vector2) -> void:
	# Salto "mesa": rampa sobe para -X, plataforma plana, rampa de pouso desce.
	# Devagar você cai na mesa; rápido, pousa na descida. Sem parede no caminho.
	var height := 2.4
	var color := Color(0.62, 0.5, 0.36)
	var ramp := _wedge(12.0, 8.0, height, color)
	var takeoff_x := center.x + 30.0
	_static("JumpRamp", ramp[0], ramp[1],
		Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(takeoff_x, 0.0, center.y)))

	var table_len := 12.0
	var table := BoxMesh.new()
	table.size = Vector3(table_len, height, 8.0)
	table.material = _material(color.darkened(0.1))
	var table_shape := BoxShape3D.new()
	table_shape.size = table.size
	_static("JumpTable", table, table_shape,
		Transform3D(Basis.IDENTITY, Vector3(takeoff_x - 12.0 - table_len * 0.5, height * 0.5, center.y)))

	var landing := _wedge(22.0, 8.0, height, color)
	var landing_low_x := takeoff_x - 12.0 - table_len - 22.0
	_static("LandingRamp", landing[0], landing[1],
		Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3(landing_low_x, 0.0, center.y)))


func _build_banked_curve(center: Vector2) -> void:
	# Meia-volta inclinada: borda interna no chão, externa alta.
	var inner := 22.0
	var outer := 34.0
	var bank_height := 5.5
	var segments := 48
	var radial := 6
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var faces := PackedVector3Array()

	var grid := []
	for s in segments + 1:
		var t := float(s) / segments
		var ang := t * PI
		# As pontas ficam planas para dar pra entrar e sair da curva.
		var taper := smoothstep(0.0, 0.3, t) * smoothstep(1.0, 0.7, t)
		var row := []
		for r in radial + 1:
			var u := float(r) / radial
			var rad := lerpf(inner, outer, u)
			var y := u * bank_height * taper + 0.05
			row.append(Vector3(center.x + cos(ang) * rad, y, center.y + sin(ang) * rad))
		# Base do muro externo.
		var last: Vector3 = row[radial]
		row.append(Vector3(last.x, -0.5, last.z))
		grid.append(row)

	for s in segments:
		for r in radial + 1:
			var a: Vector3 = grid[s][r]
			var b: Vector3 = grid[s + 1][r]
			var c: Vector3 = grid[s][r + 1]
			var d: Vector3 = grid[s + 1][r + 1]
			for tri in [[a, c, b], [b, c, d]]:
				var p0: Vector3 = tri[0]
				var p1: Vector3 = tri[1]
				var p2: Vector3 = tri[2]
				var nrm := (p2 - p0).cross(p1 - p0).normalized()
				if nrm.y < -0.01 and r < radial:
					# garante que a pista aponta para cima
					var tmp := p1
					p1 = p2
					p2 = tmp
					nrm = -nrm
				st.set_normal(nrm)
				st.add_vertex(p0)
				st.add_vertex(p1)
				st.add_vertex(p2)
				faces.append(p0)
				faces.append(p1)
				faces.append(p2)

	var mesh := st.commit()
	var mat := _material(Color(0.66, 0.6, 0.5))
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.surface_set_material(0, mat)
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	shape.backface_collision = true
	_static("BankedCurve", mesh, shape, Transform3D.IDENTITY)


func _build_curbs_and_side_bumps(center: Vector2) -> void:
	# Faixa A (x-8): degraus de altura crescente atravessando a faixa.
	var heights := [0.08, 0.14, 0.2, 0.28]
	for k in heights.size():
		var h: float = heights[k]
		var mesh := BoxMesh.new()
		mesh.size = Vector3(8.0, h, 1.2)
		mesh.material = _material(Color(0.85, 0.85, 0.82) if k % 2 == 0 else Color(0.8, 0.25, 0.2))
		var shape := BoxShape3D.new()
		shape.size = mesh.size
		var pos := Vector3(center.x - 8.0, h * 0.5, center.y + 16.0 - k * 10.0)
		_static("Curb%d" % k, mesh, shape, Transform3D(Basis.IDENTITY, pos))

	# Faixa B (x+8): lombadas só de um lado, alternando esquerda/direita.
	var bump := CylinderMesh.new()
	bump.top_radius = 0.55
	bump.bottom_radius = 0.55
	bump.height = 2.4
	bump.radial_segments = 10
	bump.material = _material(DIRT)
	var bump_shape := CylinderShape3D.new()
	bump_shape.radius = 0.55
	bump_shape.height = 2.4
	var rot := Basis(Vector3.FORWARD, PI * 0.5)
	for k in 6:
		var side := -1.0 if k % 2 == 0 else 1.0
		var pos := Vector3(center.x + 8.0 + side * 1.4, -0.3, center.y + 18.0 - k * 7.0)
		_static("SideBump%d" % k, bump, bump_shape, Transform3D(rot, pos))


