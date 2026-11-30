class_name DebugOverlay
extends CanvasLayer
## HUD mínimo (velocidade + marcha) sempre visível e, com F1, telemetria
## completa + linhas no mundo (raio da suspensão e força de cada pneu).

@export var car_path: NodePath
@export var show_debug := true

var car: Car
var _hud: Label
var _info: Label
var _lines: MeshInstance3D
var _mesh := ImmediateMesh.new()


func _ready() -> void:
	car = get_node(car_path) as Car

	_hud = Label.new()
	_hud.anchor_left = 1.0
	_hud.anchor_right = 1.0
	_hud.anchor_top = 1.0
	_hud.anchor_bottom = 1.0
	_hud.offset_left = -260
	_hud.offset_top = -110
	_hud.offset_right = -24
	_hud.offset_bottom = -20
	_hud.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_hud.add_theme_font_size_override("font_size", 40)
	_hud.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	_hud.add_theme_constant_override("outline_size", 8)
	add_child(_hud)

	var panel := PanelContainer.new()
	panel.position = Vector2(16, 16)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0, 0, 0, 0.55)
	style.set_content_margin_all(10)
	style.set_corner_radius_all(6)
	panel.add_theme_stylebox_override("panel", style)
	add_child(panel)
	_info = Label.new()
	_info.add_theme_font_size_override("font_size", 15)
	panel.add_child(_info)

	_lines = MeshInstance3D.new()
	_lines.mesh = _mesh
	_lines.top_level = true
	_lines.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.no_depth_test = true
	_lines.material_override = mat
	car.add_child.call_deferred(_lines)

	_apply_visibility()


func _apply_visibility() -> void:
	_info.get_parent().visible = show_debug
	_lines.visible = show_debug


func _process(_delta: float) -> void:
	if Input.is_action_just_pressed("debug_toggle"):
		show_debug = not show_debug
		_apply_visibility()

	var gear_text := "R" if car.gear == -1 else str(car.gear)
	_hud.text = "%d km/h\nmarcha %s" % [roundi(car.get_speed_kmh()), gear_text]

	if not show_debug:
		return
	_update_text()
	_update_lines()


func _bar(value: float, width := 12) -> String:
	var filled := clampi(roundi(value * width), 0, width)
	return "[" + "#".repeat(filled) + "-".repeat(width - filled) + "]"


func _update_text() -> void:
	var t := PackedStringArray()
	t.append("F1 debug · WASD/setas dirigir · Espaço freio de mão · R reset")
	t.append("C câmera · Q olhar trás · botão direito do mouse orbita")
	t.append("")
	t.append("Velocidade  %6.1f km/h   RPM %5d   marcha %s" % [car.get_speed_kmh(), roundi(car.rpm), "R" if car.gear == -1 else str(car.gear)])
	t.append("Acelerador  %s  %.2f" % [_bar(car.throttle), car.throttle])
	t.append("Freio       %s  %.2f" % [_bar(car.brake), car.brake])
	t.append("Volante     %+.2f   freio de mão %s" % [car.steer_input, "SIM" if car.handbrake else "não"])
	t.append("Rodas no chão %d/4   FPS %d" % [car.grounded_count, Engine.get_frames_per_second()])
	t.append("")
	t.append("Roda  mola (compressão)   carga N   deriva m/s  estado")
	var names := {"FL": [true, true], "FR": [true, false], "RL": [false, true], "RR": [false, false]}
	for key in ["FL", "FR", "RL", "RR"]:
		for w in car.wheels:
			if w.is_front == names[key][0] and w.is_left == names[key][1]:
				var state := "ar"
				if w.grounded:
					state = "derrapando" if w.is_sliding else ("patinando" if w.wheelspin else "ok")
				t.append("%s    %s %3d%%   %6d   %+6.2f    %s" % [key, _bar(w.compression, 10), roundi(w.compression * 100.0), roundi(w.tire_load), w.lateral_speed, state])
	_info.text = "\n".join(t)


func _update_lines() -> void:
	_mesh.clear_surfaces()
	_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for w in car.wheels:
		var top := w.global_position
		var center := w.get_wheel_center()
		# Mola: verde no chão, vermelho no ar.
		_mesh.surface_set_color(Color(0.2, 1.0, 0.3) if w.grounded else Color(1.0, 0.25, 0.2))
		_mesh.surface_add_vertex(top)
		_mesh.surface_set_color(Color(0.2, 1.0, 0.3) if w.grounded else Color(1.0, 0.25, 0.2))
		_mesh.surface_add_vertex(center)
		if w.grounded:
			# Força do pneu (amarelo) e da suspensão (azul).
			_mesh.surface_set_color(Color(1.0, 0.9, 0.1))
			_mesh.surface_add_vertex(w.contact_point)
			_mesh.surface_set_color(Color(1.0, 0.9, 0.1))
			_mesh.surface_add_vertex(w.contact_point + w.tire_force / 4000.0)
			_mesh.surface_set_color(Color(0.3, 0.6, 1.0))
			_mesh.surface_add_vertex(w.contact_point)
			_mesh.surface_set_color(Color(0.3, 0.6, 1.0))
			_mesh.surface_add_vertex(w.contact_point + car.global_basis.y * w.suspension_force / 6000.0)
	_mesh.surface_end()
