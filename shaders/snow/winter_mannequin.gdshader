shader_type spatial;

uniform sampler2D snow_normal : hint_normal, filter_linear_mipmap_anisotropic;
uniform float ground_y = 0.0;
uniform float snow_depth = 0.075;

float hash31(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float noise3(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(mix(hash31(i), hash31(i + vec3(1, 0, 0)), f.x),
			mix(hash31(i + vec3(0, 1, 0)), hash31(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash31(i + vec3(0, 0, 1)), hash31(i + vec3(1, 0, 1)), f.x),
			mix(hash31(i + vec3(0, 1, 1)), hash31(i + vec3(1, 1, 1)), f.x), f.y),
		f.z);
}

void fragment() {
	vec3 world_pos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 world_n = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);

	float rel_y = world_pos.y - ground_y;
	float fabric = noise3(world_pos * 28.0) * 0.6 + noise3(world_pos * 64.0) * 0.4;
	float armor_panel = smoothstep(0.35, 0.65, world_n.y * 0.5 + 0.5);

	vec3 suit = mix(vec3(0.13, 0.15, 0.18), vec3(0.19, 0.21, 0.25), armor_panel * 0.65 + fabric * 0.35);
	vec3 boot = vec3(0.075, 0.085, 0.10) * (0.90 + 0.20 * fabric);
	float is_boot = 1.0 - smoothstep(0.22, 0.30, rel_y);
	vec3 base_col = mix(suit, boot, is_boot);

	// Granular snow caking onto boots/ankles in deep snow + subtle shoulder/head frost
	float cake_n = noise3(world_pos * 22.0) * 0.65 + noise3(world_pos * 48.0) * 0.35;
	float boot_snow = (1.0 - smoothstep(snow_depth - 0.03, snow_depth + 0.06, rel_y + cake_n * 0.07));
	boot_snow *= (0.35 + 0.45 * cake_n);
	float shoulder_frost = smoothstep(0.58, 0.94, world_n.y) * smoothstep(0.50, 0.85, rel_y) * smoothstep(0.38, 0.78, cake_n) * 0.42;
	float snow_mask = clamp(max(boot_snow, shoulder_frost), 0.0, 1.0);

	vec3 snow_albedo = vec3(0.93, 0.96, 1.0) * (0.92 + 0.08 * cake_n);
	ALBEDO = mix(base_col, snow_albedo, snow_mask);

	vec2 sn_uv = world_pos.xz / 0.55 + vec2(world_pos.y * 0.7, 0.0);
	NORMAL_MAP = texture(snow_normal, sn_uv).rgb;
	NORMAL_MAP_DEPTH = mix(0.20, 1.45, snow_mask);

	ROUGHNESS = mix(mix(0.76, 0.62, is_boot), 0.82, snow_mask);
	SPECULAR = mix(0.35, 0.50, snow_mask);
}
