shader_type spatial;

uniform sampler2D albedo_tex : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D rough_tex : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D metal_tex : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D snow_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D snow_normal : hint_normal, filter_linear_mipmap_anisotropic;

uniform vec3 albedo_tint : source_color = vec3(1.0);
uniform float desaturate = 0.0;
uniform float rough_mul = 1.0;
uniform float rough_add = 0.0;
uniform float metal_mul = 1.0;
uniform float normal_depth = 1.0;
uniform float snow_amount = 0.85;
uniform float snow_slope_min = 0.42;
uniform float mud_height = 0.24;
uniform float mud_strength = 0.58;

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

	vec3 base_col = texture(albedo_tex, UV).rgb * albedo_tint;
	float luma = dot(base_col, vec3(0.299, 0.587, 0.114));
	base_col = mix(base_col, vec3(luma), desaturate);

	// Subtle world-space weathering grime variation so duplicate props never look identical
	float grime = 0.86 + 0.24 * noise2(wpos.xz * 2.7 + vec2(wpos.y * 3.1, 0.0));
	base_col *= grime;

	vec3 base_nrm = texture(normal_tex, UV).rgb;
	float base_rough = clamp(texture(rough_tex, UV).g * rough_mul + rough_add, 0.12, 0.98);
	float base_metal = clamp(texture(metal_tex, UV).b * metal_mul, 0.0, 1.0);

	// Damp mud/grime splash near ground contact
	float dirt_n = noise2(wpos.xz * 4.5 + vec2(wpos.y * 3.2, 1.7));
	float mud_m = (1.0 - smoothstep(0.01, mud_height, wpos.y + (dirt_n - 0.5) * 0.08)) * mud_strength;
	vec3 mud_col = vec3(0.058, 0.045, 0.032);

	// World-space up-facing snow accumulation with organic wind-drifted edges
	float sn_n = noise2(wpos.xz * 2.8 + vec2(wpos.y * 1.4, 0.0)) * 0.62 + noise2(wpos.xz * 9.5) * 0.38;
	float snow_m = smoothstep(snow_slope_min, snow_slope_min + 0.30, wn.y + (sn_n - 0.42) * 0.28)
		* mix(0.58, 1.0, smoothstep(0.14, 0.68, sn_n)) * snow_amount;
	vec2 suv = wpos.xz * 0.95;
	vec3 s_col = texture(snow_albedo, suv).rgb * vec3(0.76, 0.80, 0.86);
	vec3 s_nrm = texture(snow_normal, suv).rgb;

	vec3 col = mix(base_col, mud_col, mud_m);
	col = mix(col, s_col, snow_m);

	ALBEDO = col;
	METALLIC = base_metal * (1.0 - max(mud_m, snow_m));
	ROUGHNESS = mix(mix(base_rough, 0.32, mud_m), 0.84, snow_m);
	SPECULAR = mix(0.42, 0.36, snow_m);
	NORMAL_MAP = normalize(mix(base_nrm * 2.0 - 1.0, s_nrm * 2.0 - 1.0, snow_m)) * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = mix(normal_depth, 0.85, snow_m);
}
