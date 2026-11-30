class_name Car
extends RigidBody3D
## Carro com suspensão por raycast (ver CarWheel).
##
## Este script lê a entrada, simula motor/câmbio/direção, manda cada roda
## calcular suas forças e aplica estabilizadores, arrasto e controle no ar.
## Também anima a "molinha visual" da carroceria (só visual).

signal impact(strength: float)  ## pouso forte ou batida (0..1+)
signal was_reset

@export var player_controlled := true

@export_group("Motor")
@export var max_torque := 260.0
@export var idle_rpm := 900.0
@export var redline_rpm := 7200.0
@export var gear_ratios: Array[float] = [3.3, 2.15, 1.55, 1.18, 0.94]
@export var reverse_ratio := 3.2
@export var final_drive := 4.1
@export var shift_time := 0.18
## Divisão de tração: 0 = traseira, 1 = dianteira, 0.4 = integral 40/60.
@export_range(0.0, 1.0) var front_drive_share := 0.4

@export_group("Freios")
@export var brake_force := 11000.0
@export_range(0.0, 1.0) var brake_front_bias := 0.6
@export var handbrake_force := 6000.0
## Multiplicador do grip traseiro com freio de mão puxado.
@export var handbrake_rear_grip := 0.4

@export_group("Direção")
@export var max_steer_deg := 32.0
## Fração do esterço que sobra em alta velocidade.
@export var high_speed_steer := 0.45
## Contra-esterço automático no drift: com o volante solto, as rodas da
## frente apontam para onde o carro está indo (segura o drift sem rodar).
@export_range(0.0, 1.0) var countersteer_assist := 0.75
@export var max_countersteer_deg := 42.0
## Estabilizador de drift: acima deste ângulo de deriva, um torque puxa o
## carro de volta para a direção do movimento (segura o drift sem rodar).
@export var drift_hold_angle_deg := 28.0
@export_range(0.0, 2.0) var drift_stability := 0.7
@export var steer_speed_reference := 40.0
@export var steer_rate := 5.0
@export var steer_return_rate := 8.0

@export_group("Estabilidade")
@export var anti_roll_front := 12000.0
@export var anti_roll_rear := 8000.0
@export var aero_drag := 1.1
@export var downforce := 1.2
@export var center_of_mass_offset := Vector3(0.0, -0.05, 0.0)
## Inércia (kg·m²) em pitch (x), yaw (y) e roll (z). Yaw alto = o carro
## demora a começar a girar e depois carrega o giro: sensação de peso.
@export var custom_inertia := Vector3(1700.0, 2400.0, 520.0)
@export var air_control_torque := 2500.0
@export var air_angular_damping := 600.0

@export_group("Molinha visual da carroceria")
## Inclinação extra só visual. 0 = só a física real.
@export var body_roll_amount := 0.02
@export var body_pitch_amount := 0.012
@export var body_spring := 55.0
@export var body_damping := 7.0
@export var body_max_angle_deg := 9.0

@export_group("Modelo")
## .glb com objetos Body, Wheel_FL, Wheel_FR, Wheel_RL, Wheel_RR.
## As rodas são movidas para dentro dos nós Spin de cada CarWheel.
@export var model_scene: PackedScene

@onready var visual_body: Node3D = $Visual/Body

# --- Telemetria (lida por câmera/debug) ---
var wheels: Array[CarWheel] = []
var throttle := 0.0
var brake := 0.0
var steer_input := 0.0
var handbrake := false
var gear := 1          ## -1 = ré, 1..n = marchas
var rpm := 900.0
var speed := 0.0       ## m/s, sinal = frente/ré
var grounded_count := 0
var local_acceleration := Vector3.ZERO

var _shift_timer := 0.0
var _wheel_rpm := 0.0
var _spawn_transform: Transform3D
var _reset_requested := false
var _reset_transform: Transform3D
var _prev_velocity := Vector3.ZERO
var _prev_grounded := 4
var _air_time := 0.0
var _min_vertical_speed := 0.0
var _body_angle := Vector2.ZERO   # x = pitch, y = roll
var _body_angle_vel := Vector2.ZERO
var _raw_accel := 0.0
var _raw_brake := 0.0
var _raw_steer := 0.0


func _ready() -> void:
	can_sleep = false
	continuous_cd = true
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = center_of_mass_offset
	inertia = custom_inertia
	_spawn_transform = global_transform

	for child in $Wheels.get_children():
		if child is CarWheel:
			var w := child as CarWheel
			w.car = self
			wheels.append(w)
	_update_drive_shares()
	_bind_model()


## Instancia o modelo e encaixa cada roda no nó Spin da CarWheel certa.
## A posição da roda no modelo define onde fica a suspensão (x/z).
func _bind_model() -> void:
	if model_scene == null:
		return
	var model := model_scene.instantiate() as Node3D
	model.name = "Model"
	var placeholder := visual_body.get_node_or_null("Placeholder")
	if placeholder:
		placeholder.queue_free()
	visual_body.add_child(model)

	var names := {"Wheel_FL": "WheelFL", "Wheel_FR": "WheelFR", "Wheel_RL": "WheelRL", "Wheel_RR": "WheelRR"}
	for model_name in names:
		var part := model.find_child(model_name, true, false) as Node3D
		var wheel := $Wheels.get_node_or_null(names[model_name]) as CarWheel
		if part == null or wheel == null:
			push_warning("Modelo sem %s" % model_name)
			continue
		var center := part.position
		# Suspensão fica acima do centro da roda pelo comprimento estático da mola.
		var static_length := wheel.rest_length - mass * 9.8 * 0.25 / wheel.spring_stiffness
		wheel.position = Vector3(center.x, center.y + static_length, center.z)
		var old := wheel.spin.get_node_or_null("WheelMesh")
		if old:
			old.queue_free()
		part.get_parent().remove_child(part)
		wheel.spin.add_child(part)
		part.transform = Transform3D(part.transform.basis, Vector3.ZERO)

		# Pinça de freio: esterça com a roda, mas não gira.
		var caliper := model.find_child(model_name.replace("Wheel_", "Caliper_"), true, false) as Node3D
		if caliper:
			caliper.get_parent().remove_child(caliper)
			wheel.steer_pivot.add_child(caliper)
			caliper.transform = Transform3D(caliper.transform.basis, Vector3.ZERO)


func _update_drive_shares() -> void:
	for w in wheels:
		w.drive_share = (front_drive_share if w.is_front else 1.0 - front_drive_share) * 0.5


func _physics_process(delta: float) -> void:
	_read_input(delta)

	speed = linear_velocity.dot(-global_basis.z)
	_update_gearbox()

	# --- Entradas efetivas (em ré, os pedais se invertem) ---
	var throttle_amount := throttle
	var brake_amount := brake
	if gear == -1:
		throttle_amount = brake
		brake_amount = throttle

	# --- Direção: menos esterço em alta velocidade ---
	var speed_factor := clampf(absf(speed) / steer_speed_reference, 0.0, 1.0)
	var max_steer := deg_to_rad(max_steer_deg) * lerpf(1.0, high_speed_steer, speed_factor)
	var steer_angle := -steer_input * max_steer + _countersteer(speed_factor)

	# --- Motor ---
	var drive_total := _engine_force(throttle_amount, delta)
	var holding := throttle_amount < 0.05 and brake_amount < 0.05 and absf(speed) < 0.6

	_update_drive_shares()
	grounded_count = 0
	for w in wheels:
		w.steer_angle = steer_angle if w.is_front else 0.0
		var wheel_brake := brake_force * brake_amount * (brake_front_bias if w.is_front else 1.0 - brake_front_bias) * 0.5
		var wheel_handbrake := handbrake and not w.is_front
		if wheel_handbrake:
			wheel_brake = maxf(wheel_brake, handbrake_force * 0.5)
		if holding:
			wheel_brake = maxf(wheel_brake, 2500.0)  # freio de estacionamento automático
		var grip_mult := handbrake_rear_grip if wheel_handbrake else 1.0
		w.simulate(delta, drive_total * w.drive_share, wheel_brake, wheel_handbrake, grip_mult)
		if w.grounded:
			grounded_count += 1

	_apply_anti_roll()
	_apply_drift_stability()
	_apply_aero()
	_apply_air_control()
	_detect_impacts(delta)
	_update_body_visual(delta)

	if global_position.y < -60.0:
		reset_car(_spawn_transform)


## Ângulo extra que alinha as rodas da frente com a direção do movimento
## quando a traseira escapa. Só age além de uns poucos graus de deriva.
func _countersteer(_speed_factor: float) -> float:
	if grounded_count == 0 or countersteer_assist <= 0.0:
		return 0.0
	var v_local := global_basis.inverse() * linear_velocity
	if v_local.z > -3.0:  # parado ou de ré
		return 0.0
	var align := atan2(-v_local.x, -v_local.z)
	var dead := deg_to_rad(3.0)
	if absf(align) < dead:
		return 0.0
	align -= signf(align) * dead
	var fade := clampf((-v_local.z - 3.0) / 6.0, 0.0, 1.0)
	var limit := deg_to_rad(max_countersteer_deg)
	return clampf(align, -limit, limit) * countersteer_assist * fade


func _read_input(delta: float) -> void:
	if not player_controlled:
		return
	_raw_accel = Input.get_action_strength("accelerate")
	_raw_brake = Input.get_action_strength("brake")
	_raw_steer = Input.get_axis("steer_left", "steer_right")
	handbrake = Input.is_action_pressed("handbrake")
	if Input.is_action_just_pressed("reset_car"):
		reset_in_place()

	throttle = _raw_accel
	brake = _raw_brake
	# Volante suavizado: no teclado não pula de 0 para 1.
	var rate := steer_rate if absf(_raw_steer) > absf(steer_input) and signf(_raw_steer) == signf(steer_input) else steer_return_rate
	if absf(_raw_steer) > 0.01 and signf(_raw_steer) != signf(steer_input):
		rate = steer_return_rate
	steer_input = move_toward(steer_input, _raw_steer, rate * delta)


## Controle por script (testes automáticos / IA).
func set_controls(p_throttle: float, p_brake: float, p_steer: float, p_handbrake: bool) -> void:
	throttle = p_throttle
	brake = p_brake
	steer_input = p_steer
	handbrake = p_handbrake


func _update_gearbox() -> void:
	# Troca automática entre frente e ré quando quase parado.
	if gear > 0 and absf(speed) < 1.0 and brake > 0.1 and throttle < 0.1:
		gear = -1
	elif gear == -1 and speed > -1.0 and throttle > 0.1:
		gear = 1

	# Troca pelo giro "das rodas" (não pelo giro livre ao patinar),
	# senão o carro fica cortando giro em 1ª no meio do drift.
	if gear < 1 or _shift_timer > 0.0 or grounded_count < 3:
		return
	if _wheel_rpm > redline_rpm * 0.9 and gear < gear_ratios.size():
		gear += 1
		_shift_timer = shift_time
	elif _wheel_rpm < redline_rpm * 0.35 and gear > 1:
		gear -= 1
		_shift_timer = shift_time * 0.5


func _current_ratio() -> float:
	if gear == -1:
		return reverse_ratio
	return gear_ratios[clampi(gear - 1, 0, gear_ratios.size() - 1)]


func _engine_force(throttle_amount: float, delta: float) -> float:
	_shift_timer = maxf(_shift_timer - delta, 0.0)
	var ratio := _current_ratio() * final_drive

	# RPM a partir da velocidade média das rodas com tração.
	var wheel_speed := 0.0
	var count := 0
	var any_spin := false
	for w in wheels:
		if w.drive_share > 0.001:
			wheel_speed += absf(w.forward_speed) / w.radius
			count += 1
			any_spin = any_spin or w.wheelspin or not w.grounded
	if count > 0:
		wheel_speed /= count
	var target_rpm := wheel_speed * ratio * 60.0 / TAU
	# Velocidade do carro no chão (não da roda patinando) define a troca.
	_wheel_rpm = absf(speed) / (wheels[0].radius if wheels.size() > 0 else 0.33) * ratio * 60.0 / TAU
	if any_spin:
		# Patinando ou no ar: o motor sobe de giro livremente.
		target_rpm = maxf(target_rpm, lerpf(idle_rpm, redline_rpm, throttle_amount))
	rpm = lerpf(rpm, clampf(target_rpm, idle_rpm, redline_rpm + 200.0), 1.0 - exp(-12.0 * delta))

	if _shift_timer > 0.0 or rpm >= redline_rpm:
		return 0.0
	var r := rpm / redline_rpm
	var torque := max_torque * (0.55 + 0.9 * r - 0.6 * r * r)
	var radius := wheels[0].radius if wheels.size() > 0 else 0.33
	var dir := -1.0 if gear == -1 else 1.0
	return dir * torque * ratio / radius * throttle_amount


func _apply_anti_roll() -> void:
	for front in [true, false]:
		var left: CarWheel = null
		var right: CarWheel = null
		for w in wheels:
			if w.is_front == front:
				if w.is_left:
					left = w
				else:
					right = w
		if left == null or right == null:
			continue
		var stiffness := anti_roll_front if front else anti_roll_rear
		var diff := (right.spring_length - left.spring_length) * stiffness
		var up := global_basis.y
		if left.grounded:
			apply_force(up * diff, left.global_position - global_position)
		if right.grounded:
			apply_force(-up * diff, right.global_position - global_position)


func _apply_drift_stability() -> void:
	if grounded_count < 2 or drift_stability <= 0.0:
		return
	var v_local := global_basis.inverse() * linear_velocity
	if v_local.z > -4.0:
		return
	# Deriva: positiva quando o carro anda "de lado" para a direita.
	var slip := atan2(v_local.x, -v_local.z)
	var excess := absf(slip) - deg_to_rad(drift_hold_angle_deg)
	if excess <= 0.0:
		return
	# Gira o carro em direção ao vetor velocidade (direita = yaw negativo).
	var yaw_torque := -signf(slip) * excess * 14000.0 * drift_stability
	apply_torque(global_basis.y * yaw_torque)


func _apply_aero() -> void:
	var v := linear_velocity
	apply_central_force(-v * v.length() * aero_drag)
	if grounded_count > 0:
		apply_central_force(-global_basis.y * v.length_squared() * downforce)


func _apply_air_control() -> void:
	if grounded_count > 0:
		return
	# No ar o volante gira o carro (yaw) e um amortecimento leve segura
	# rotações exageradas. Acelerador NÃO empina o carro.
	var torque := global_basis.y * -steer_input * air_control_torque * 0.6
	apply_torque(torque)
	apply_torque(-angular_velocity * air_angular_damping)


func _detect_impacts(delta: float) -> void:
	# Batidas: mudança brusca de velocidade em um único tick.
	var dv := (linear_velocity - _prev_velocity).length()
	if dv > 2.5:
		impact.emit(clampf(dv / 12.0, 0.0, 1.0))

	# Pousos: estava no ar e voltou ao chão caindo rápido.
	if grounded_count == 0:
		_air_time += delta
		_min_vertical_speed = minf(_min_vertical_speed, linear_velocity.y)
	else:
		if _prev_grounded == 0 and _air_time > 0.15 and _min_vertical_speed < -3.0:
			impact.emit(clampf(-_min_vertical_speed / 14.0, 0.0, 1.0))
		_air_time = 0.0
		_min_vertical_speed = 0.0

	# Aceleração local suavizada (para a molinha visual e a câmera).
	var acc := (linear_velocity - _prev_velocity) / delta
	acc = acc.limit_length(40.0)
	local_acceleration = local_acceleration.lerp(global_basis.inverse() * acc, 1.0 - exp(-8.0 * delta))
	_prev_velocity = linear_velocity
	_prev_grounded = grounded_count


func _update_body_visual(delta: float) -> void:
	var max_angle := deg_to_rad(body_max_angle_deg)
	var target := Vector2(
		-local_acceleration.z * body_pitch_amount,  # acelerando = bico sobe
		local_acceleration.x * body_roll_amount)    # curva = tomba para fora
	if grounded_count == 0:
		target = Vector2.ZERO
	target = target.clamp(Vector2(-max_angle, -max_angle), Vector2(max_angle, max_angle))
	_body_angle_vel += ((target - _body_angle) * body_spring - _body_angle_vel * body_damping) * delta
	_body_angle += _body_angle_vel * delta
	visual_body.rotation = Vector3(_body_angle.x, 0.0, _body_angle.y)


## Coloca o carro de pé onde ele está (botão de reset).
func reset_in_place() -> void:
	var forward := -global_basis.z
	forward.y = 0.0
	if forward.length() < 0.1:
		forward = Vector3.FORWARD
	var t := Transform3D(Basis.looking_at(forward.normalized(), Vector3.UP), global_position + Vector3.UP * 1.5)
	reset_car(t)


func reset_car(t: Transform3D) -> void:
	_reset_transform = t
	_reset_requested = true


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if not _reset_requested:
		return
	_reset_requested = false
	state.transform = _reset_transform
	state.linear_velocity = Vector3.ZERO
	state.angular_velocity = Vector3.ZERO
	_prev_velocity = Vector3.ZERO
	local_acceleration = Vector3.ZERO
	gear = 1
	reset_physics_interpolation.call_deferred()
	was_reset.emit.call_deferred()


func get_speed_kmh() -> float:
	return absf(speed) * 3.6
