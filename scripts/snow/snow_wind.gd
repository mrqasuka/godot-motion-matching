# Shared winter wind: swells and gusts that drive spruce sway, snowfall streaks, and ground spindrift.
class_name SnowWind
extends Node

@export var heading_deg := 68.0
@export var wander_deg := 14.0
@export var calm := 0.34
@export var swell := 0.15
@export var gust_gap := Vector2(5.0, 12.0)
@export var gust_peak := Vector2(0.72, 1.0)
@export var gust_length := Vector2(2.5, 5.0)
@export var top_speed := 6.5
@export var wind_seed := 7

var strength := 0.34
var direction := Vector3.RIGHT
var materials: Array[ShaderMaterial] = []

var _rng := RandomNumberGenerator.new()
var _time := 0.0
var _next_gust := 3.0
var _gust_at := -100.0
var _gust_peak := 0.0
var _gust_length := 1.0


func _init() -> void:
	_rng.seed = wind_seed


func velocity() -> Vector3:
	return direction * strength * top_speed


func _process(delta: float) -> void:
	_time += delta
	if _time >= _next_gust:
		_gust_at = _time
		_gust_peak = _rng.randf_range(gust_peak.x, gust_peak.y)
		_gust_length = _rng.randf_range(gust_length.x, gust_length.y)
		_next_gust = _time + _gust_length + _rng.randf_range(gust_gap.x, gust_gap.y)
	var swells := sin(_time * TAU / 5.3) * 0.6 + sin(_time * TAU / 13.0 + 1.3) * 0.4
	var level := calm + swells * swell
	var into := (_time - _gust_at) / _gust_length
	if into >= 0.0 and into <= 1.0:
		var shape := smoothstep(0.0, 0.3, into) * (1.0 - smoothstep(0.3, 1.0, into))
		level = lerpf(level, _gust_peak, shape)
	strength = clampf(level, 0.0, 1.0)
	var heading := deg_to_rad(heading_deg + wander_deg * sin(_time * TAU / 17.0) + wander_deg * 0.5 * (strength - calm))
	direction = Vector3(cos(heading), 0.0, sin(heading))
	var packed := Vector4(direction.x, direction.z, strength, 0.0)
	for m in materials:
		m.set_shader_parameter("wind", packed)
