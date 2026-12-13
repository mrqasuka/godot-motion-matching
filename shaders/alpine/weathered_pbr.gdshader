shader_type spatial;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D rough_tex : hint_roughness_gray, filter_linear_mipmap_anisotropic;
uniform sampler2D snow_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D snow_normal : hint_normal, filter_linear_mipmap_anisotropic;
uniform vec3 tint : source_color = vec3(1.0);
uniform vec2 uv_scale = vec2(1.0);
uniform bool uv_rotate_90 = false;
uniform float normal_depth = 1.25;
uniform float metallic_val = 0.0;
uniform float rough_mul = 1.0;
uniform float spec_val = 0.32;
uniform float frost_amount = 0.38;
uniform float frost_min_y = 0.35;
uniform float mud_height = 0.28;
uniform float mud_strength = 0.65;
uniform bool use_vertex_color = true;
uniform bool use_triplanar = false;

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

	vec2 uv_use = UV;
	if (use_triplanar) {
		uv_use = abs(wn.y) > 0.65 ? wpos.xz : (abs(wn.x) > 0.65 ? wpos.zy : wpos.xy);
	}
	if (uv_rotate_90) {
		uv_use = vec2(uv_use.y, uv_use.x);
	}
	uv_use *= uv_scale;

	vec3 tex_col = texture(albedo_tex, uv_use).rgb * tint;
	if (use_vertex_color) {
		tex_col *= COLOR.rgb;
	}
	vec3 tex_nrm = texture(normal_tex, uv_use).rgb;
	float tex_rough = clamp(texture(rough_tex, uv_use).r * rough_mul, 0.12, 0.98);

	float dirt_n = noise2(wpos.xz * 3.8 + vec2(wpos.y * 2.4, 0.0));
	float mud_m = (1.0 - smoothstep(0.02, mud_height, wpos.y + (dirt_n - 0.5) * 0.10)) * mud_strength;
	vec3 mud_col = vec3(0.055, 0.042, 0.028);

	// Textured natural snow settled onto upward surfaces (replaces smooth white frosting)
	float snow_n = noise2(wpos.xz * 3.2) * 0.55 + noise2(wpos.xz * 10.5) * 0.45;
	float frost = smoothstep(0.52, 0.84, wn.y + (snow_n - 0.45) * 0.22)
		* smoothstep(frost_min_y - 0.14, frost_min_y + 0.14, wpos.y)
		* smoothstep(0.24, 0.68, snow_n) * frost_amount;
	vec2 suv = wpos.xz * 0.85;
	vec3 snow_col = texture(snow_albedo, suv).rgb * vec3(0.76, 0.80, 0.86);
	vec3 snow_nrm = texture(snow_normal, suv).rgb;

	vec3 col = mix(tex_col, mud_col, mud_m);
	col = mix(col, snow_col, frost);

	ALBEDO = col;
	METALLIC = metallic_val * (1.0 - max(mud_m, frost));
	ROUGHNESS = mix(mix(tex_rough, 0.34, mud_m), 0.86, frost);
	SPECULAR = mix(spec_val, 0.34, frost);
	NORMAL_MAP = normalize(mix(tex_nrm * 2.0 - 1.0, snow_nrm * 2.0 - 1.0, frost)) * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = mix(normal_depth, 0.85, frost);
}
