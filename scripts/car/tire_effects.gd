class_name TireEffects
extends Node3D
## Poeira (GPUParticles3D por roda) e marcas de pneu (SkidMarks compartilhado).
## Lê o estado de cada CarWheel depois da física do carro.
##
## A poeira é uma nuvem contínua: muitas partículas pequenas e bem
## transparentes, iluminadas pela cena, com borda suave onde tocam o chão.
## Saem para trás/para cima em relação ao movimento e vão abrindo.

@export_group("Poeira")
@export var dust_color := Color(0.84, 0.77, 0.64)
## Opacidade de cada partícula (a nuvem é a soma de muitas).
@export_range(0.0, 1.0) var dust_opacity := 0.3
## Poeira só por andar rápido no chão solto (sem derrapar).
@export var dust_from_speed := 0.35
@export var dust_speed_reference := 22.0
@export var dust_lifetime := 1.7
@export var dust_particles_per_wheel := 140

@export_group("Marcas")
## Marca fraquinha deixada só por rodar no cascalho.
@export var rolling_mark := 0.12
@export var mark_spacing := 0.3

var car: Car
var _dust: Array[GPUParticles3D] = []
var _last_mark: Array = []       # Vector3 ou null por roda
var _skid_marks: SkidMarks


func _ready() -> void:
	car = get_parent() as Car
	# O _ready do carro (que monta a lista de rodas) roda depois do nosso.
	_setup.call_deferred()


func _setup() -> void:
	_skid_marks = SkidMarks.new()
	_skid_marks.name = "SkidMarks"
	car.get_parent().add_child.call_deferred(_skid_marks)

	var dust_material := _make_dust_material()
	var dust_mesh := _make_dust_mesh()
	for i in car.wheels.size():
		var p := GPUParticles3D.new()
		p.name = "Dust%d" % i
		p.top_level = true
		p.local_coords = false
		p.amount = dust_particles_per_wheel
		p.lifetime = dust_lifetime
		p.randomness = 0.4
		p.emitting = false
		p.draw_order = GPUParticles3D.DRAW_ORDER_VIEW_DEPTH
		p.process_material = dust_material
		p.draw_pass_1 = dust_mesh
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		p.visibility_aabb = AABB(Vector3(-30, -5, -30), Vector3(60, 20, 60))
		p.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		add_child(p)
		_dust.append(p)
		_last_mark.append(null)
	car.was_reset.connect(_on_reset)


func _on_reset() -> void:
	for i in _last_mark.size():
		_last_mark[i] = null


func _physics_process(_delta: float) -> void:
	if _dust.is_empty() or _skid_marks == null or not _skid_marks.is_inside_tree():
		return
	var vel := car.linear_velocity
	var flat := Vector3(vel.x, 0.0, vel.z)
	var speed := flat.length()
	# Emissor orientado pelo movimento: -Z = para onde o carro vai,
	# então a direção (0, sobe, +Z) joga a poeira para trás.
	var basis_ := Basis.IDENTITY
	if speed > 0.5:
		basis_ = Basis.looking_at(flat / speed, Vector3.UP)

	for i in car.wheels.size():
		var w := car.wheels[i]
		var dust := _dust[i]
		if not w.grounded or w.surface_loose <= 0.01:
			dust.emitting = false
			_last_mark[i] = null
			continue

		# ---- Poeira ----
		var from_speed := clampf((speed - 4.0) / dust_speed_reference, 0.0, 1.0) * dust_from_speed
		var intensity := clampf(maxf(from_speed, w.skid) * w.surface_loose, 0.0, 1.0)
		dust.global_transform = Transform3D(basis_, w.contact_point + Vector3.UP * 0.22)
		dust.amount_ratio = intensity
		dust.emitting = intensity > 0.05

		# ---- Marcas ----
		var mark := maxf(w.skid, rolling_mark if speed > 4.0 else 0.0) * w.surface_loose
		if mark < 0.05:
			_last_mark[i] = null
			continue
		var p := w.contact_point
		if _last_mark[i] == null:
			_last_mark[i] = p
			continue
		var last: Vector3 = _last_mark[i]
		if last.distance_to(p) >= mark_spacing:
			if last.distance_to(p) < 3.0:  # ignora teleporte
				_skid_marks.add_segment(last, p, w.contact_normal, mark)
			_last_mark[i] = p


func _make_dust_material() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	m.emission_box_extents = Vector3(0.18, 0.04, 0.2)
	m.direction = Vector3(0.0, 0.45, 1.0)  # para cima e para trás
	m.spread = 28.0
	m.initial_velocity_min = 1.0
	m.initial_velocity_max = 3.6
	m.inherit_velocity_ratio = 0.12
	m.gravity = Vector3(0, 0.12, 0)
	m.damping_min = 2.0
	m.damping_max = 4.0
	m.angle_min = -180.0
	m.angle_max = 180.0
	m.angular_velocity_min = -25.0
	m.angular_velocity_max = 25.0
	m.scale_min = 0.6
	m.scale_max = 1.2

	# Nasce pequena e abre bastante ao longo da vida.
	var scale_curve := Curve.new()
	scale_curve.max_value = 4.0
	scale_curve.add_point(Vector2(0.0, 0.5))
	scale_curve.add_point(Vector2(0.3, 1.6))
	scale_curve.add_point(Vector2(1.0, 3.4))
	var scale_tex := CurveTexture.new()
	scale_tex.curve = scale_curve
	m.scale_curve = scale_tex

	# Entra rápido, some devagar.
	var c := dust_color
	var ramp := Gradient.new()
	ramp.set_color(0, Color(c.r, c.g, c.b, 0.0))
	ramp.set_color(1, Color(c.r, c.g, c.b, 0.0))
	ramp.add_point(0.08, Color(c.r, c.g, c.b, dust_opacity))
	ramp.add_point(0.45, Color(c.r * 1.05, c.g * 1.05, c.b * 1.05, dust_opacity * 0.6))
	var ramp_tex := GradientTexture1D.new()
	ramp_tex.gradient = ramp
	m.color_ramp = ramp_tex
	return m


## Textura de "nuvenzinha": queda radial suave com ruído, sem borda dura.
func _puff_texture() -> ImageTexture:
	var size := 64
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var noise := FastNoiseLite.new()
	noise.seed = 11
	noise.frequency = 0.09
	for y in size:
		for x in size:
			var d := Vector2(x + 0.5 - size * 0.5, y + 0.5 - size * 0.5).length() / (size * 0.5)
			var fall := pow(clampf(1.0 - d, 0.0, 1.0), 1.6)
			var n := noise.get_noise_2d(x, y) * 0.5 + 0.5
			var a := clampf(fall * (0.55 + 0.6 * n), 0.0, 1.0)
			img.set_pixel(x, y, Color(1, 1, 1, a))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _make_dust_mesh() -> QuadMesh:
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.albedo_texture = _puff_texture()
	# Sem iluminação: billboard virado para a câmera ficaria escuro contra o
	# sol (parecendo fumaça). A cor já é a do cascalho iluminado.
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	# Borda suave onde a partícula encontra o chão (sem corte reto).
	mat.proximity_fade_enabled = true
	mat.proximity_fade_distance = 0.35

	var q := QuadMesh.new()
	q.size = Vector2(1.25, 1.25)
	q.material = mat
	return q
