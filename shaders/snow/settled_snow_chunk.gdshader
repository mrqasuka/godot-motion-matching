shader_type spatial;

uniform sampler2D trail_tex : hint_default_black, filter_linear, repeat_disable;
uniform vec2 trail_center = vec2(0.0);
uniform float trail_world_size = 20.0;
uniform float trail_texel_size = 0.0009765625;

uniform sampler2D base_height : hint_default_black, filter_linear, repeat_disable;
uniform vec4 base_rect = vec4(0.0, 0.0, 0.0, 0.0);

uniform float mound_amplitude = 0.032;
uniform float lump_amplitude = 0.022;
uniform float crust_strength = 0.016;
uniform float trench_depth = 0.14;
uniform float track_floor = 0.002;
uniform float rim_height = 0.048;
uniform float rim_power = 0.65;
uniform float rim_chunkiness = 0.92;

uniform vec3 snow_color : source_color = vec3(0.95, 0.97, 1.0);
uniform vec3 trodden_color : source_color = vec3(0.55, 0.66, 0.84);
uniform sampler2D snow_normal : hint_normal, filter_linear_mipmap_anisotropic;

varying float v_trench;

float hash21(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

vec2 hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}

float value_noise(vec2 x) {
	vec2 i = floor(x);
	vec2 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash21(i), hash21(i + vec2(1.0, 0.0)), f.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), f.x), f.y);
}

float ridged_noise(vec2 x) {
	return 1.0 - abs(value_noise(x) * 2.0 - 1.0);
}

float voronoi_crust(vec2 x) {
	vec2 n = floor(x);
	vec2 f = fract(x);
	float d1 = 8.0;
	float d2 = 8.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 g = vec2(float(i), float(j));
			vec2 o = hash22(n + g);
			vec2 r = g + (0.15 + 0.70 * o) - f;
			float d = dot(r, r);
			if (d < d1) {
				d2 = d1;
				d1 = d;
			} else if (d < d2) {
				d2 = d;
			}
		}
	}
	return clamp(sqrt(d2) - sqrt(d1), 0.0, 1.0);
}

float clod_crust(vec2 p) {
	float c1 = value_noise(p * 11.5);
	float c2 = ridged_noise(p * 24.0 + vec2(4.2, 9.7));
	return clamp(c1 * 0.65 + c2 * 0.55 - 0.10, 0.25, 1.55);
}

vec2 world_to_trail_uv(vec2 world_xz) {
	return (world_xz - trail_center) / trail_world_size + vec2(0.5);
}

float edge_fade(vec2 uv) {
	vec2 d = abs(uv - vec2(0.5));
	float m = max(d.x, d.y);
	return 1.0 - smoothstep(0.41, 0.485, m);
}

vec2 base_at(vec2 world_xz) {
	if (base_rect.z <= 0.001 || base_rect.w <= 0.001) {
		return vec2(0.075, 0.0);
	}
	vec2 buv = clamp((world_xz - base_rect.xy) / base_rect.zw, vec2(0.0), vec2(1.0));
	return textureLod(base_height, buv, 0.0).rg;
}

float macro_snow_relief(vec2 p) {
	vec2 w_warp = vec2(value_noise(p * 0.35), value_noise(p * 0.35 + vec2(17.3, 8.1))) * 0.85;
	vec2 q_sast = vec2(p.x * 0.34 + p.y * 0.14, p.y * 0.52 - p.x * 0.11) + w_warp;
	float ridge = pow(clamp(ridged_noise(q_sast), 0.0, 1.0), 1.35);
	float sastrugi = (ridge * 0.68 + value_noise(q_sast * 1.4) * 0.32 - 0.50) * 1.75 * mound_amplitude;

	float med = (value_noise(p * 1.05 + w_warp * 0.5) * 0.62 + value_noise(p * 2.35 + vec2(31.7, 14.2)) * 0.38 - 0.5) * 2.0 * lump_amplitude;
	float slab = (voronoi_crust(p * 1.45 + w_warp * 0.4) - 0.35) * crust_strength * 0.75;
	return sastrugi + med + slab;
}

float trail_height_at_world(vec2 p, float base_h, out float out_trench) {
	vec2 warp = vec2(
		value_noise(p * 6.8 + vec2(11.3, 4.7)) - 0.5,
		value_noise(p * 6.8 + vec2(47.1, 29.4)) - 0.5
	) * 0.065 + vec2(
		value_noise(p * 17.5 + vec2(3.1, 8.9)) - 0.5,
		value_noise(p * 17.5 + vec2(19.2, 63.7)) - 0.5
	) * 0.026;

	vec2 uv = world_to_trail_uv(p + warp);
	vec4 tr = textureLod(trail_tex, clamp(uv, vec2(0.0), vec2(1.0)), 0.0);
	float ef = edge_fade(uv);
	float trench = tr.r * ef;
	out_trench = trench;

	float rim_raw = pow(clamp(tr.g - tr.r * 0.72, 0.0, 1.0), rim_power) * ef;
	float rim = rim_raw * mix(1.0, clod_crust(p), rim_chunkiness);

	float crumb = (value_noise(p * 21.0) - 0.5) * 0.016 * trench;
	float sunk = mix(base_h, max(min(base_h, track_floor), base_h - trench_depth) + crumb, smoothstep(0.03, 0.78, trench));
	return (sunk - base_h) + rim * rim_height;
}

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	v_trench = 0.0;
	if (origin.y > -10.0) {
		float base_h = base_at(origin.xz).r + macro_snow_relief(origin.xz);
		float tr_val = 0.0;
		float live_y = base_h + trail_height_at_world(origin.xz, base_h, tr_val);
		v_trench = tr_val;
		vec3 world_v = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
		world_v.y += live_y;
		VERTEX = (inverse(MODEL_MATRIX) * vec4(world_v, 1.0)).xyz;
	}
}

void fragment() {
	float in_hole = smoothstep(0.08, 0.65, v_trench);
	ALBEDO = mix(snow_color, trodden_color, in_hole * 0.40);
	NORMAL_MAP = texture(snow_normal, UV).rgb;
	NORMAL_MAP_DEPTH = 1.2;
	ROUGHNESS = mix(0.80, 0.64, in_hole);
	SPECULAR = 0.45;
}
