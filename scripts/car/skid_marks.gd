class_name SkidMarks
extends MultiMeshInstance3D
## Marcas de pneu: um buffer circular de segmentos (quads) num MultiMesh.
## Um único draw call para todas as marcas do mapa; as mais antigas são
## sobrescritas quando o buffer enche.

@export var max_segments := 6000
@export var width := 0.2
@export var color := Color(0.22, 0.17, 0.12)

var _next := 0


func _ready() -> void:
	top_level = true
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 1.0
	mat.metallic_specular = 0.0
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	plane.material = mat

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = plane
	mm.instance_count = max_segments
	var hidden := Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO)
	for i in max_segments:
		mm.set_instance_transform(i, hidden)
		mm.set_instance_color(i, Color(0, 0, 0, 0))
	multimesh = mm
	custom_aabb = AABB(Vector3(-2000, -200, -2000), Vector3(4000, 400, 4000))


## Adiciona um segmento de marca de a até b, deitado sobre o chão.
func add_segment(a: Vector3, b: Vector3, normal: Vector3, intensity: float) -> void:
	var dir := b - a
	var length := dir.length()
	if length < 0.02:
		return
	var z := dir / length
	var x := normal.cross(z).normalized()
	var y := z.cross(x)
	var basis_ := Basis(x * width, y, z * (length + 0.04))
	var t := Transform3D(basis_, (a + b) * 0.5 + normal * 0.045)
	multimesh.set_instance_transform(_next, t)
	multimesh.set_instance_color(_next, Color(color.r, color.g, color.b, clampf(intensity, 0.0, 1.0) * 0.75))
	_next = (_next + 1) % max_segments
