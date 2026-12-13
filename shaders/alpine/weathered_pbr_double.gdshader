shader_type spatial;
render_mode cull_disabled;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D rough_tex : hint_roughness_gray, filter_linear_mipmap_anisotropic;
uniform vec3 tint : source_color = vec3(0.88, 0.90, 0.92);
uniform vec2 uv_scale = vec2(2.0, 1.5);
uniform float normal_depth = 1.4;
uniform float metallic_val = 0.62;
uniform float frost_amount = 0.45;

float hash21(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

float noise2(vec2 x) {
	vec2 i = floor(x);
	vec2 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash21(i), hash21(i + vec2(1.0, 0.0)), f.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), f.x), f.y);
}

void fragment() {
	vec3 wpos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vec2 uv_use = UV * uv_scale;

	vec3 tex_col = texture(albedo_tex, uv_use).rgb * tint;
	vec3 tex_nrm = texture(normal_tex, uv_use).rgb;
	float tex_rough = clamp(texture(rough_tex, uv_use).r, 0.18, 0.92);

	float snow_n = noise2(wpos.xz * 2.1) * 0.6 + noise2(wpos.xz * 7.5) * 0.4;
	float frost = (FRONT_FACING ? 1.0 : 0.0) * smoothstep(0.45, 0.85, wn.y) * smoothstep(0.32, 0.72, snow_n) * frost_amount;
	vec3 snow_col = vec3(0.76, 0.80, 0.86);

	ALBEDO = mix(tex_col, snow_col, frost);
	METALLIC = metallic_val * (1.0 - frost);
	ROUGHNESS = mix(tex_rough, 0.80, frost);
	NORMAL_MAP = tex_nrm;
	NORMAL_MAP_DEPTH = mix(normal_depth, 0.35, frost);
}
