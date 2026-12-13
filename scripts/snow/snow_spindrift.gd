# Wind-driven low ground spindrift snow-mist ribbons skimming across the forest road.
class_name SnowSpindrift
extends Node3D

@export var wind: Node
@export var ribbon_count := 120
@export var box_half_size := 12.0
@export var height_range := Vector2(0.07, 0.30)
@export var opacity := 0.22

var _multi: MultiMeshInstance3D
var _mat: ShaderMaterial
var _noise_tex: ImageTexture
var _drift_offset := Vector2.ZERO
var _last_dir := Vector3(0.34, 0.0, 0.94)


func _ready() -> void:
	if DisplayServer.get_name() == "headless":
		set_process(false)
		return
	_noise_tex = _make_wisp_noise_texture()
	_mat = _build_material(_noise_tex)
	_multi = _build_multimesh(_mat)
	add_child(_multi)


func _process(delta: float) -> void:
	if _multi == null or _mat == null:
		return
	var vp := get_viewport()
	var cam := vp.get_camera_3d() if vp != null else null
	var cam_xz := Vector2(cam.global_position.x, cam.global_position.z) if cam != null else Vector2.ZERO
	_multi.global_position = Vector3(cam_xz.x, 0.0, cam_xz.y)

	var strength: float = wind.strength if (wind != null and "strength" in wind) else 0.34
	var wdir: Vector3 = wind.direction if (wind != null and "direction" in wind and wind.direction.length_squared() > 1e-4) else _last_dir
	wdir = Vector3(wdir.x, 0.0, wdir.z).normalized()
	_last_dir = wdir
	var top_spd: float = wind.top_speed if (wind != null and "top_speed" in wind) else 6.5
	var speed := top_spd * (0.28 + 0.92 * strength)
	_drift_offset += Vector2(wdir.x, wdir.z) * speed * delta

	_mat.set_shader_parameter("cam_xz", cam_xz)
	_mat.set_shader_parameter("drift_offset", _drift_offset)
	_mat.set_shader_parameter("wind_dir", wdir)
	_mat.set_shader_parameter("wind_strength", strength)
	_mat.set_shader_parameter("opacity", opacity)


func _build_multimesh(mat: ShaderMaterial) -> MultiMeshInstance3D:
	var mesh := _build_ribbon_mesh()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = ribbon_count

	var rng := RandomNumberGenerator.new()
	rng.seed = 409
	for i in ribbon_count:
		var bx := rng.randf_range(-box_half_size, box_half_size)
		var bz := rng.randf_range(-box_half_size, box_half_size)
		var by := lerpf(height_range.x, height_range.y, pow(rng.randf(), 1.15))
		var length := rng.randf_range(2.0, 4.0)
		var width := rng.randf_range(0.22, 0.42)
		var speed_mult := rng.randf_range(0.75, 1.35)
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3(bx, by, bz)))
		mm.set_instance_custom_data(i, Color(rng.randf(), length, width, speed_mult))

	var inst := MultiMeshInstance3D.new()
	inst.name = "Ribbons"
	inst.multimesh = mm
	inst.material_override = mat
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pad := box_half_size + 4.5
	inst.custom_aabb = AABB(Vector3(-pad, -0.5, -pad), Vector3(pad * 2.0, 2.5, pad * 2.0))
	inst.top_level = true
	return inst


static func _build_ribbon_mesh() -> ArrayMesh:
	const SEGMENTS := 7
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in SEGMENTS + 1:
		var u := float(i) / float(SEGMENTS)
		var x := u - 0.5
		st.set_uv(Vector2(u, 0.0))
		st.add_vertex(Vector3(x, 0.0, -0.5))
		st.set_uv(Vector2(u, 1.0))
		st.add_vertex(Vector3(x, 0.0, 0.5))
	for i in SEGMENTS:
		var b := i * 2
		st.add_index(b)
		st.add_index(b + 2)
		st.add_index(b + 1)
		st.add_index(b + 1)
		st.add_index(b + 2)
		st.add_index(b + 3)
	st.generate_normals()
	return st.commit()


static func _make_wisp_noise_texture() -> ImageTexture:
	var noise := FastNoiseLite.new()
	noise.seed = 409
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 3
	noise.frequency = 0.032
	var img := noise.get_seamless_image(256, 256)
	return ImageTexture.create_from_image(img)


func _build_material(noise_tex: ImageTexture) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled;

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D depth_tex : hint_depth_texture, filter_linear;

uniform vec2 cam_xz = vec2(0.0);
uniform vec2 drift_offset = vec2(0.0);
uniform vec3 wind_dir = vec3(0.34, 0.0, 0.94);
uniform float wind_strength = 0.34;
uniform float box_half = 12.0;
uniform float opacity = 0.22;

varying float v_seed;
varying vec2 v_rel;
varying vec3 v_world;

void vertex() {
	float seed = INSTANCE_CUSTOM.r;
	float base_len = INSTANCE_CUSTOM.g;
	float base_wid = INSTANCE_CUSTOM.b;
	float speed_mult = INSTANCE_CUSTOM.a;
	v_seed = seed;

	vec3 inst_world = MODEL_MATRIX[3].xyz;
	vec2 base_xz = inst_world.xz - cam_xz;
	float extent = box_half * 2.0;
	vec2 rel = mod(base_xz + drift_offset * speed_mult - cam_xz + box_half, extent) - box_half;
	v_rel = rel;
	vec2 center_xz = cam_xz + rel;

	float u = UV.x;
	float v = UV.y - 0.5;
	float len = base_len * mix(0.70, 1.45, wind_strength);
	float wid = base_wid * mix(0.85, 1.20, wind_strength);

	vec3 wdir = normalize(vec3(wind_dir.x, 0.0, wind_dir.z));
	vec3 lateral = vec3(-wdir.z, 0.0, wdir.x);

	vec3 center_world = vec3(center_xz.x, inst_world.y, center_xz.y);
	vec3 to_cam = CAMERA_POSITION_WORLD - center_world;
	float cam_len = max(length(to_cam), 0.001);
	vec3 view_up = normalize(to_cam / cam_len + vec3(0.0, 0.45, 0.0));
	vec3 cross_dir = normalize(cross(wdir, view_up));

	float wave = (sin(u * 5.2 + TIME * 1.8 + seed * 31.0) * 0.28 + cos(u * 9.1 - TIME * 1.3 + seed * 13.0) * 0.12) * (0.45 + 0.55 * wind_strength);
	float lift = sin(u * 4.7 - TIME * 1.5 + seed * 19.0) * 0.065;
	vec3 world_v = center_world
		+ wdir * ((u - 0.5) * len)
		+ cross_dir * (v * wid)
		+ lateral * wave
		+ vec3(0.0, lift, 0.0);
	world_v.y = clamp(world_v.y, 0.05, 0.58);

	VERTEX = world_v - inst_world;
	NORMAL = normalize(mix(vec3(0.0, 1.0, 0.0), to_cam / cam_len, 0.25));
	v_world = world_v;
}

void fragment() {
	float long_env = smoothstep(0.0, 0.30, UV.x) * smoothstep(1.0, 0.55, UV.x);
	float cross_env = pow(sin(clamp(UV.y, 0.0, 1.0) * PI), 1.85);
	float scroll = 0.22 + 0.42 * wind_strength;
	float n1 = texture(noise_tex, vec2(UV.x * 0.72 - TIME * scroll + v_seed * 3.7, UV.y * 2.1 + v_seed * 7.1)).r;
	float n2 = texture(noise_tex, vec2(UV.x * 1.55 - TIME * scroll * 1.7 + v_seed * 11.3, UV.y * 3.8 - v_seed * 2.9)).r;
	float wisps = smoothstep(0.28, 0.66, n1 * 0.64 + n2 * 0.36);

	float wind_vis = mix(0.22, 1.0, pow(smoothstep(0.08, 0.78, wind_strength), 1.4));
	float cam_fade = smoothstep(1.8, 3.8, length(VERTEX));
	float edge_fade = 1.0 - smoothstep(box_half * 0.65, box_half * 0.96, length(v_rel));
	float road_boost = mix(0.45, 1.0, 1.0 - smoothstep(2.4, 6.8, abs(v_world.x)));

	float scene_ndc = texture(depth_tex, SCREEN_UV).x;
	float soft_ground = 1.0;
	if (scene_ndc > 0.0001) {
		vec4 scene_view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, scene_ndc, 1.0);
		if (abs(scene_view.w) > 0.00001) {
			float scene_depth = -scene_view.z / scene_view.w;
			float frag_depth = -VERTEX.z;
			soft_ground = clamp((scene_depth - frag_depth - 0.08) / 0.85, 0.0, 1.0);
		}
	}

	float alpha = long_env * cross_env * wisps * wind_vis * cam_fade * edge_fade * road_boost * soft_ground * opacity;
	if (alpha <= 0.002) {
		discard;
	}
	ALBEDO = vec3(0.84, 0.89, 0.96);
	ROUGHNESS = 0.98;
	SPECULAR = 0.0;
	BACKLIGHT = vec3(0.55, 0.60, 0.68);
	EMISSION = vec3(0.010, 0.012, 0.016) * (0.50 + 0.50 * wind_strength);
	ALPHA = clamp(alpha, 0.0, 0.22);
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = sh
	mat.set_shader_parameter("noise_tex", noise_tex)
	mat.set_shader_parameter("box_half", box_half_size)
	mat.set_shader_parameter("opacity", opacity)
	return mat
