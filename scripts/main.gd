extends Node3D
## Cena principal: registra os controles e, opcionalmente, roda um teste
## automático de direção (usado para validar a física sem jogar).
##
## Teste automático: godot --path . -- --autotest=drive   (ou =jump, =bumps)

@onready var car: Car = $Car

var _autotest := ""
var _t := 0.0
var _next_print := 0.0


func _enter_tree() -> void:
	_setup_input()


func _ready() -> void:
	var cam := $ChaseCamera as ChaseCamera
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--autotest"):
			_autotest = arg.get_slice("=", 1) if "=" in arg else "drive"
		elif arg == "--clean":
			# Sem painel de telemetria (para gravar prints).
			var overlay := $DebugOverlay
			overlay.set("show_debug", false)
			overlay.call("_apply_visibility")
		elif arg.begins_with("--orbit="):
			# Câmera travada num ângulo em volta do carro, em graus.
			cam.hold_orbit.call_deferred(deg_to_rad(arg.get_slice("=", 1).to_float()), 0.12)
	if _autotest != "":
		car.player_controlled = false
		match _autotest:
			"jump":
				car.global_transform = Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(-20, 1.0, 0))
			"bumps":
				car.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.0, -55))
			"drift":
				car.global_transform = Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3(65, 1.0, 0))
			"bank":
				car.global_transform = Transform3D(Basis(Vector3.UP, PI), Vector3(-62, 1.0, 92))
		car.reset_physics_interpolation()
		cam.snap()
		print("[autotest] modo=", _autotest)


func _physics_process(delta: float) -> void:
	if _autotest == "":
		return
	_t += delta
	var throttle := 0.0
	var brake := 0.0
	var steer := 0.0
	var handbrake := false
	match _autotest:
		"drive":
			if _t > 1.0 and _t < 6.0:
				throttle = 1.0
			elif _t < 8.0 and _t >= 6.0:
				throttle = 0.7
				steer = 0.6
			elif _t < 9.0 and _t >= 8.0:
				throttle = 0.6
				steer = 1.0
				handbrake = true
			elif _t < 11.0 and _t >= 9.0:
				brake = 1.0
		"drift":
			# Reta, puxa freio de mão em curva e segura com acelerador e volante solto.
			if _t > 0.5:
				throttle = 1.0
			if _t > 4.5 and _t < 5.2:
				steer = 1.0
			if _t > 4.7 and _t < 5.1:
				handbrake = true
			if _t >= 5.2 and _t < 8.0:
				steer = 0.3
			if _t >= 8.0:
				throttle = 0.4
		"jump", "bumps":
			if _t > 0.5 and _t < 7.0:
				throttle = 1.0
			elif _t >= 7.0:
				brake = 1.0
		"bank":
			if _t > 0.5:
				throttle = 0.6
			if _t > 3.0:
				steer = 0.35
		"road":
			# Segue a estrada mirando um ponto ~14 m à frente (pure pursuit).
			var terrain := $Terrain as OpenWorldTerrain
			var pts := terrain.road_points
			var best := 0
			var best_d := INF
			for k in range(0, pts.size(), 2):
				var dd := car.global_position.distance_squared_to(pts[k])
				if dd < best_d:
					best_d = dd
					best = k
			var target := pts[(best + 14) % pts.size()]
			var to_target := car.global_basis.inverse() * (target - car.global_position)
			var ang := atan2(to_target.x, -to_target.z)
			steer = clampf(ang * 2.2, -1.0, 1.0)
			throttle = 0.9 if absf(ang) < 0.35 else 0.55
			if _t < 0.5:
				throttle = 0.0
	car.set_controls(throttle, brake, steer, handbrake)

	if _t >= _next_print:
		_next_print += 0.5
		var comp := PackedStringArray()
		for w in car.wheels:
			comp.append("%3d%%" % roundi(w.compression * 100.0))
		var rot := car.global_basis.get_euler()
		var v_local := car.global_basis.inverse() * car.linear_velocity
		var slip := rad_to_deg(atan2(v_local.x, -v_local.z)) if v_local.length() > 2.0 else 0.0
		print("[autotest] fps=%d" % Engine.get_frames_per_second())
		print("[autotest] t=%4.1f pos=(%6.1f %5.2f %6.1f) v=%5.1fkm/h g=%s rpm=%4d chao=%d mola=%s roll=%5.1f deriva=%6.1f yaw/s=%6.1f" % [
			_t, car.global_position.x, car.global_position.y, car.global_position.z,
			car.get_speed_kmh(), str(car.gear), roundi(car.rpm), car.grounded_count, " ".join(comp),
			rad_to_deg(rot.z), slip, rad_to_deg(car.angular_velocity.y)])
	if _t > (24.0 if _autotest == "road" else 12.0):
		get_tree().quit()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_F11:
		var fs := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if fs else DisplayServer.WINDOW_MODE_FULLSCREEN)


# ------------------------------------------------------------------ controles

func _setup_input() -> void:
	_action("accelerate", [_key(KEY_W), _key(KEY_UP), _axis(JOY_AXIS_TRIGGER_RIGHT, 1.0)])
	_action("brake", [_key(KEY_S), _key(KEY_DOWN), _axis(JOY_AXIS_TRIGGER_LEFT, 1.0)])
	_action("steer_left", [_key(KEY_A), _key(KEY_LEFT), _axis(JOY_AXIS_LEFT_X, -1.0)])
	_action("steer_right", [_key(KEY_D), _key(KEY_RIGHT), _axis(JOY_AXIS_LEFT_X, 1.0)])
	_action("handbrake", [_key(KEY_SPACE), _button(JOY_BUTTON_A)])
	_action("reset_car", [_key(KEY_R), _button(JOY_BUTTON_Y)])
	_action("camera_cycle", [_key(KEY_C), _button(JOY_BUTTON_RIGHT_SHOULDER)])
	_action("look_back", [_key(KEY_Q), _button(JOY_BUTTON_LEFT_SHOULDER)])
	_action("debug_toggle", [_key(KEY_F1), _button(JOY_BUTTON_BACK)])


func _action(action_name: StringName, events: Array) -> void:
	if not InputMap.has_action(action_name):
		InputMap.add_action(action_name, 0.15)
	for e in events:
		InputMap.action_add_event(action_name, e)


func _key(code: Key) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = code
	return e


func _axis(axis: JoyAxis, value: float) -> InputEventJoypadMotion:
	var e := InputEventJoypadMotion.new()
	e.axis = axis
	e.axis_value = value
	return e


func _button(index: JoyButton) -> InputEventJoypadButton:
	var e := InputEventJoypadButton.new()
	e.button_index = index
	return e
