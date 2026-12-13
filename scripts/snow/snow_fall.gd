# Dual-layer wind-driven snowfall wrapping continuously around the active camera.
class_name SnowFall
extends GPUParticles3D

const PARTICLE_SHADER := preload("res://shaders/snow/snowfall.gdshader")
const FLAKE_SHADER := preload("res://shaders/snow/snowflake.gdshader")

@export var flakes := 8000
@export var reach := Vector3(13.0, 6.5, 13.0)
@export var ground_flakes := 2000
@export var ground_reach := Vector3(10.0, 0.35, 10.0)
@export var ground_show := Vector2(0.35, 0.80)

var wind: Node
var ground_layer: GPUParticles3D
var _process_mat: ShaderMaterial
var _ground_process: ShaderMaterial
var _ground_flake: ShaderMaterial


func _ready() -> void:
	_process_mat = _setup(self, flakes, reach, 0.9, 1.0, 0.5, Vector2(0.55, 1.35), 0.032, 0.82)
	ground_layer = GPUParticles3D.new()
	ground_layer.name = "GroundSnow"
	add_child(ground_layer)
	ground_layer.top_level = true
	_ground_process = _setup(ground_layer, ground_flakes, ground_reach, 0.05, 1.4, 0.6, Vector2(0.5, 1.0), 0.028, 0.55)
	_ground_flake = (ground_layer.draw_pass_1 as QuadMesh).material


func _setup(p: GPUParticles3D, count: int, box: Vector3, fall: float, drift: float, swirl: float, scale: Vector2,
		size: float, alpha: float) -> ShaderMaterial:
	p.amount = count
	p.lifetime = 600.0
	p.explosiveness = 1.0
	p.preprocess = 0.0
	p.fixed_fps = 0
	p.local_coords = false
	p.visibility_aabb = AABB(-box * 1.6, box * 3.2)
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var m := ShaderMaterial.new()
	m.shader = PARTICLE_SHADER
	m.set_shader_parameter("reach", box)
	m.set_shader_parameter("fall", fall)
	m.set_shader_parameter("drift", drift)
	m.set_shader_parameter("swirl", swirl)
	m.set_shader_parameter("flake_scale", scale)
	p.process_material = m
	var quad := QuadMesh.new()
	quad.size = Vector2(size, size)
	var look := ShaderMaterial.new()
	look.shader = FLAKE_SHADER
	look.set_shader_parameter("flake", Color(0.92, 0.95, 0.98, alpha))
	quad.material = look
	p.draw_pass_1 = quad
	return m


func _process(_delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		global_position = cam.global_position
		ground_layer.global_position = Vector3(cam.global_position.x, ground_reach.y + 0.05, cam.global_position.z)
	var air: Vector3 = wind.velocity() if (wind != null and wind.has_method("velocity")) else Vector3(1.5, 0.0, 1.2)
	_process_mat.set_shader_parameter("wind_velocity", air)
	_ground_process.set_shader_parameter("wind_velocity", air)
	var strength: float = wind.strength if (wind != null and "strength" in wind) else 0.4
	var shown := smoothstep(ground_show.x, ground_show.y, strength)
	_ground_flake.set_shader_parameter("opacity", shown)
	ground_layer.visible = shown > 0.0
