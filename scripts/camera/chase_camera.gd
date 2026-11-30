class_name ChaseCamera
extends Camera3D
## Câmera de perseguição com todos os efeitos de "sensação":
## atraso com mola, olhar para a velocidade, altura suavizada, FOV dinâmico,
## tremor por trauma, vibração de superfície, roll no drift, olhar para trás,
## órbita com mouse/analógico e colisão com o terreno.

@export var target_path: NodePath

@export_group("Perseguição")
@export var follow_rate := 11.0          ## quão rápido a posição alcança o alvo
@export var yaw_follow_rate := 5.0
@export var height_follow_rate := 4.0    ## altura suavizada: lombadas ficam no carro
@export var velocity_look_weight := 0.8  ## 0 = olha só pra frente do carro
@export var distance_per_speed := 0.035  ## afasta em alta velocidade
@export var look_ahead := 3.0

@export_group("FOV")
@export var fov_min := 68.0
@export var fov_max := 86.0
@export var fov_speed_reference := 45.0

@export_group("Tremor")
@export var shake_max_angle_deg := 2.5
@export var shake_max_offset := 0.15
@export var trauma_decay := 1.6
@export var surface_vibration := 0.08

@export_group("Drift")
@export var drift_roll_deg := 4.0

@export_group("Órbita")
@export var mouse_sensitivity := 0.005
@export var stick_sensitivity := 2.5
@export var orbit_return_delay := 1.5

const MODES := [
	{"name": "Perto", "distance": 6.2, "height": 1.8, "look_height": 0.9},
	{"name": "Longe", "distance": 8.5, "height": 2.9, "look_height": 1.2},
	{"name": "Capô", "hood": true},
]

var car: Car
var mode := 0
var trauma := 0.0

var _pos := Vector3.ZERO
var _yaw := 0.0
var _smooth_y := 0.0
var _roll := 0.0
var _orbit_yaw := 0.0
var _orbit_pitch := 0.0
var _orbit_idle := 99.0
var _time := 0.0
var _noise := FastNoiseLite.new()


func _ready() -> void:
	top_level = true
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	car = get_node(target_path) as Car
	car.impact.connect(add_trauma)
	car.was_reset.connect(snap)
	_noise.frequency = 2.0
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	fov = fov_min
	snap()


func add_trauma(amount: float) -> void:
	trauma = minf(trauma + amount, 1.0)


## Posiciona a câmera direto atrás do carro, sem suavização.
func snap() -> void:
	var t := car.global_transform
	var fwd := -t.basis.z
	_yaw = atan2(-fwd.x, -fwd.z)
	_smooth_y = t.origin.y
	_orbit_yaw = 0.0
	_orbit_pitch = 0.0
	_pos = _desired_position(t.origin, 0.0)


## Trava a órbita num ângulo fixo (usado para gravar prints de outros ângulos).
func hold_orbit(yaw: float, pitch: float) -> void:
	_orbit_yaw = yaw
	_orbit_pitch = pitch
	_orbit_idle = -INF


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		var motion := event as InputEventMouseMotion
		_orbit(motion.relative.x * mouse_sensitivity, motion.relative.y * mouse_sensitivity)


func _orbit(dx: float, dy: float) -> void:
	_orbit_yaw -= dx
	_orbit_pitch = clampf(_orbit_pitch + dy, -0.25, 1.0)
	_orbit_idle = 0.0


func _process(delta: float) -> void:
	_time += delta
	if Input.is_action_just_pressed("camera_cycle"):
		mode = (mode + 1) % MODES.size()
		snap()

	# Órbita pelo analógico direito.
	var stick := Vector2(Input.get_joy_axis(0, JOY_AXIS_RIGHT_X), Input.get_joy_axis(0, JOY_AXIS_RIGHT_Y))
	if stick.length() > 0.2:
		_orbit(stick.x * stick_sensitivity * delta, stick.y * stick_sensitivity * delta)

	# Depois de um tempo sem mexer, a órbita volta sozinha.
	_orbit_idle += delta
	if _orbit_idle > orbit_return_delay:
		var k := 1.0 - exp(-3.0 * delta)
		_orbit_yaw = lerp_angle(_orbit_yaw, 0.0, k)
		_orbit_pitch = lerpf(_orbit_pitch, 0.0, k)

	var t := car.get_global_transform_interpolated()
	var vel := car.linear_velocity
	var flat_vel := Vector3(vel.x, 0.0, vel.z)
	var flat_speed := flat_vel.length()
	var fwd := -t.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length() > 0.01 else Vector3.FORWARD

	var m: Dictionary = MODES[mode]
	if m.get("hood", false):
		_process_hood(t, flat_speed, delta)
	else:
		_process_chase(t, fwd, flat_vel, flat_speed, delta)

	_apply_fov(flat_speed, delta)
	_apply_shake(flat_speed, delta)


func _process_chase(t: Transform3D, fwd: Vector3, flat_vel: Vector3, flat_speed: float, delta: float) -> void:
	var m: Dictionary = MODES[mode]

	# Olha para onde o carro VAI (velocidade), não só para a frente dele.
	var look_dir := fwd
	var slip_angle := 0.0
	if flat_speed > 2.0:
		var vel_dir := flat_vel / flat_speed
		if vel_dir.dot(fwd) > -0.2:
			var w := clampf((flat_speed - 2.0) / 8.0, 0.0, 1.0) * velocity_look_weight
			look_dir = fwd.lerp(vel_dir, w).normalized()
			slip_angle = fwd.signed_angle_to(vel_dir, Vector3.UP)

	var desired_yaw := atan2(-look_dir.x, -look_dir.z)
	if Input.is_action_pressed("look_back"):
		desired_yaw += PI
		_yaw = desired_yaw  # olhar para trás é instantâneo
	else:
		_yaw = lerp_angle(_yaw, desired_yaw, 1.0 - exp(-yaw_follow_rate * delta))

	_smooth_y = lerpf(_smooth_y, t.origin.y, 1.0 - exp(-height_follow_rate * delta))
	var focus := Vector3(t.origin.x, _smooth_y, t.origin.z)

	var desired := _desired_position(focus, flat_speed)
	_pos = _pos.lerp(desired, 1.0 - exp(-follow_rate * delta))

	var yaw := _yaw + _orbit_yaw
	var cam_forward := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var look_target: Vector3 = focus + Vector3.UP * float(m["look_height"]) + cam_forward * look_ahead

	# Colisão: não atravessa morros entre o carro e a câmera.
	var cam_pos := _pos
	var from := focus + Vector3.UP * 1.0
	var query := PhysicsRayQueryParameters3D.create(from, cam_pos, 1, [car.get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		var hit_pos: Vector3 = hit["position"]
		var hit_normal: Vector3 = hit["normal"]
		cam_pos = hit_pos + hit_normal * 0.3

	look_at_from_position(cam_pos, look_target, Vector3.UP)

	# Roll leve para o lado do drift.
	var target_roll := clampf(-slip_angle * 0.25, -1.0, 1.0) * deg_to_rad(drift_roll_deg)
	_roll = lerpf(_roll, target_roll, 1.0 - exp(-4.0 * delta))
	rotate_object_local(Vector3.FORWARD, _roll)


func _desired_position(focus: Vector3, flat_speed: float) -> Vector3:
	var m: Dictionary = MODES[mode]
	if m.get("hood", false):
		return focus
	var distance: float = float(m["distance"]) + flat_speed * distance_per_speed
	var height: float = m["height"]
	var yaw := _yaw + _orbit_yaw
	var back := Vector3(sin(yaw), 0.0, cos(yaw))
	return focus + back * distance * cos(_orbit_pitch) + Vector3.UP * (height + distance * sin(_orbit_pitch))


func _process_hood(t: Transform3D, _flat_speed: float, _delta: float) -> void:
	var cam_t := t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.95, -0.4))
	if Input.is_action_pressed("look_back"):
		cam_t.basis = cam_t.basis.rotated(cam_t.basis.y.normalized(), PI)
	global_transform = cam_t
	_pos = cam_t.origin


func _apply_fov(flat_speed: float, delta: float) -> void:
	var target := lerpf(fov_min, fov_max, clampf(flat_speed / fov_speed_reference, 0.0, 1.0))
	fov = lerpf(fov, target, 1.0 - exp(-3.0 * delta))


func _apply_shake(flat_speed: float, delta: float) -> void:
	trauma = maxf(trauma - trauma_decay * delta, 0.0)
	var shake := trauma * trauma

	# Vibração contínua bem leve quando está no chão, proporcional à velocidade.
	if car.grounded_count > 0:
		shake += surface_vibration * clampf(flat_speed / 40.0, 0.0, 1.0)

	if shake <= 0.0001:
		return
	var a := deg_to_rad(shake_max_angle_deg) * shake
	var tt := _time * 20.0
	rotate_object_local(Vector3.RIGHT, a * _noise.get_noise_2d(tt, 0.0))
	rotate_object_local(Vector3.UP, a * _noise.get_noise_2d(tt, 100.0))
	rotate_object_local(Vector3.FORWARD, a * _noise.get_noise_2d(tt, 200.0))
	translate_object_local(Vector3(
		_noise.get_noise_2d(tt, 300.0),
		_noise.get_noise_2d(tt, 400.0),
		0.0) * shake_max_offset * shake)
