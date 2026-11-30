class_name CarWheel
extends Node3D
## Uma roda: suspensão por raycast + modelo de pneu.
##
## Este nó fica no ponto de fixação da suspensão (preso no chassi).
## A física NÃO usa a malha: um raio desce deste ponto até o chão e as
## forças de mola, amortecedor e pneu são aplicadas no chassi (RigidBody3D)
## no ponto de contato. A malha só mostra o resultado:
##   SteerPivot -> sobe/desce com a mola e esterça (eixo Y)
##   Spin       -> gira a roda (eixo X)

@export var is_front := true
@export var is_left := true

@export_group("Suspensão")
@export var radius := 0.33
## Curso total da mola (comprimento em repouso, sem carga).
@export var rest_length := 0.45
@export var spring_stiffness := 28000.0
@export var damping_compression := 2600.0
@export var damping_rebound := 3600.0
## Batente: força extra quando a roda chega no fim do curso.
@export var bump_stop_stiffness := 120000.0

@export_group("Pneu")
@export var grip := 1.0
## Ângulo de deriva (graus) em que o pneu atinge o grip máximo.
@export var peak_slip_angle_deg := 8.0
## Grip que sobra quando o pneu está derrapando de lado (0..1).
@export var slide_grip := 0.68
## Quanto a força longitudinal (acelerar/frear) "rouba" grip lateral.
@export_range(0.0, 1.0) var combined_slip_coupling := 0.85
@export var rolling_resistance := 40.0
## Limita a carga usada no grip (evita grip absurdo em pousos).
@export var max_load_factor := 2.5

@onready var steer_pivot: Node3D = $SteerPivot
@onready var spin: Node3D = $SteerPivot/Spin

var car: RigidBody3D

# --- Estado (lido pelo carro, câmera e debug) ---
var steer_angle := 0.0
var drive_share := 0.25
var grounded := false
var spring_length := 0.0
var compression := 0.0          ## 0 = esticada, 1 = totalmente comprimida
var compression_velocity := 0.0 ## m/s, positivo = comprimindo
var tire_load := 0.0            ## N
var contact_point := Vector3.ZERO
var contact_normal := Vector3.UP
var surface_grip := 1.0
var surface_loose := 1.0        ## 0 = asfalto limpo, 1 = cascalho/terra (poeira, marcas)
var skid := 0.0                 ## 0..1 quanto o pneu está arrastando
var forward_speed := 0.0        ## m/s no sentido da roda
var lateral_speed := 0.0        ## m/s de lado (deriva)
var slip_amount := 0.0          ## 0..1+ quanto do grip está sendo usado
var is_sliding := false
var wheelspin := false
var suspension_force := 0.0
var tire_force := Vector3.ZERO  ## força do pneu (global) do último tick
var spin_speed := 0.0           ## rad/s (visual)

var _prev_spring_length := 0.0
var _visual_length := 0.0


func _ready() -> void:
	spring_length = rest_length
	_prev_spring_length = rest_length
	_visual_length = rest_length


## Massa "estática" sobre esta roda, para os cálculos de freio.
func _mass_share() -> float:
	return car.mass * 0.25


func simulate(delta: float, drive_force: float, brake_force: float, handbrake: bool, grip_multiplier: float) -> void:
	var up := car.global_basis.y
	var origin := global_position
	var ray_length := rest_length + radius

	var query := PhysicsRayQueryParameters3D.create(origin, origin - up * ray_length, car.collision_mask, [car.get_rid()])
	var hit := car.get_world_3d().direct_space_state.intersect_ray(query)

	_prev_spring_length = spring_length

	if hit.is_empty():
		_simulate_airborne(delta, drive_force, handbrake)
		return

	grounded = true
	contact_point = hit["position"]
	contact_normal = hit["normal"]
	var collider: Object = hit["collider"]
	surface_grip = 1.0
	surface_loose = 1.0
	if collider:
		if collider.has_meta("terrain"):
			# Terreno: grama ou cascalho depende do ponto (estrada/áreas planas).
			var terrain: Object = collider.get_meta("terrain")
			var s: Vector3 = terrain.call("surface_at", hit["position"])
			surface_grip = s.x
			surface_loose = s.y
		else:
			if collider.has_meta("grip"):
				surface_grip = float(collider.get_meta("grip"))
			if collider.has_meta("loose"):
				surface_loose = float(collider.get_meta("loose"))

	# ---------------- Suspensão (mola + amortecedor) ----------------
	var distance := origin.distance_to(contact_point)
	spring_length = clampf(distance - radius, 0.0, rest_length)
	compression = 1.0 - spring_length / rest_length
	compression_velocity = (_prev_spring_length - spring_length) / delta

	var damper := damping_compression if compression_velocity > 0.0 else damping_rebound
	var force := spring_stiffness * (rest_length - spring_length) + damper * compression_velocity
	if distance < radius:
		# A roda "afundou" além do fim do curso: batente.
		force += bump_stop_stiffness * (radius - distance)
	force = maxf(force, 0.0)
	suspension_force = force
	tire_load = force

	var offset := contact_point - car.global_position
	car.apply_force(up * force, offset)

	# ---------------- Pneu ----------------
	var n := contact_normal
	var forward := -steer_pivot.global_basis.z
	forward = (forward - n * forward.dot(n)).normalized()
	var right := forward.cross(n)

	var point_velocity := car.linear_velocity + car.angular_velocity.cross(offset)
	forward_speed = point_velocity.dot(forward)
	lateral_speed = point_velocity.dot(right)

	var static_load := car.mass * 9.8 * 0.25
	var effective_load := minf(tire_load, static_load * max_load_factor)
	var max_force := grip * surface_grip * grip_multiplier * effective_load

	# Lateral: curva de grip sobe até o pico e cai um pouco ao derrapar.
	var slip_peak := maxf(0.8, absf(forward_speed) * tan(deg_to_rad(peak_slip_angle_deg)))
	var x := absf(lateral_speed) / slip_peak
	var lateral_coeff: float
	if x < 1.0:
		lateral_coeff = x * (2.0 - x)
	else:
		lateral_coeff = lerpf(1.0, slide_grip, clampf((x - 1.0) / 2.0, 0.0, 1.0))
	var f_lat := -signf(lateral_speed) * lateral_coeff * max_force

	# Longitudinal: motor, freio, resistência de rolagem.
	var f_long := drive_force - forward_speed * rolling_resistance
	if brake_force > 0.0:
		# Nunca inverte o sentido: no máximo para a roda neste tick.
		var stop_force := absf(forward_speed) * _mass_share() / delta
		f_long -= signf(forward_speed) * minf(brake_force, stop_force)

	# Círculo de atrito (simplificado): acelerar/frear consome grip lateral.
	wheelspin = false
	if absf(f_long) > max_force:
		wheelspin = absf(drive_force) > max_force and not handbrake
		f_long = signf(f_long) * max_force
	var used_long := absf(f_long) * combined_slip_coupling
	var lat_limit := sqrt(maxf(max_force * max_force - used_long * used_long, 0.0))
	f_lat = clampf(f_lat, -lat_limit, lat_limit)

	slip_amount = x
	is_sliding = x > 1.2 or (handbrake and not is_front and absf(forward_speed) > 2.0)

	# Intensidade de "arrasto" do pneu (0..1): usada para poeira e marcas.
	var locked := brake_force > 0.0 and absf(f_long) >= max_force * 0.98 and absf(forward_speed) > 2.0
	skid = clampf((x - 0.7) / 1.3, 0.0, 1.0)
	if wheelspin:
		skid = maxf(skid, 0.8)
	if locked or (handbrake and not is_front and absf(forward_speed) > 2.0):
		skid = maxf(skid, 0.9)

	tire_force = forward * f_long + right * f_lat
	car.apply_force(tire_force, offset)

	# ---------------- Visual ----------------
	var target_spin := forward_speed / radius
	if handbrake and not is_front:
		target_spin = 0.0
	elif wheelspin:
		target_spin += signf(drive_force) * 25.0
	spin_speed = lerpf(spin_speed, target_spin, 1.0 - exp(-20.0 * delta))
	_update_visual(delta)


func _simulate_airborne(delta: float, drive_force: float, handbrake: bool) -> void:
	grounded = false
	spring_length = rest_length
	compression = 0.0
	compression_velocity = 0.0
	tire_load = 0.0
	suspension_force = 0.0
	tire_force = Vector3.ZERO
	lateral_speed = 0.0
	slip_amount = 0.0
	is_sliding = false
	wheelspin = false
	skid = 0.0
	# Roda no ar: gira solta com o acelerador, freia com o freio de mão.
	var target := spin_speed
	if handbrake and not is_front:
		target = 0.0
	elif absf(drive_force) > 10.0:
		target = signf(drive_force) * 60.0
	spin_speed = move_toward(spin_speed, target, 40.0 * delta)
	_update_visual(delta)


func _update_visual(delta: float) -> void:
	# No ar a roda desce suavemente até o fim do curso.
	if grounded:
		_visual_length = spring_length
	else:
		_visual_length = move_toward(_visual_length, rest_length, 3.0 * delta)
	steer_pivot.position = Vector3(0.0, -_visual_length, 0.0)
	steer_pivot.rotation = Vector3(0.0, steer_angle, 0.0)
	spin.rotation.x = wrapf(spin.rotation.x - spin_speed * delta, -PI, PI)


## Posição global do centro da roda (para efeitos e debug).
func get_wheel_center() -> Vector3:
	return global_position - car.global_basis.y * spring_length
