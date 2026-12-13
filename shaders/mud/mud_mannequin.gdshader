shader_type spatial;

uniform sampler2D mud_normal : hint_normal, filter_linear_mipmap_anisotropic;
uniform float ground_y = 0.0;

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

	vec3 suit = mix(vec3(0.09, 0.105, 0.085), vec3(0.14, 0.155, 0.125), armor_panel * 0.65 + fabric * 0.35);
	vec3 boot = vec3(0.05, 0.05, 0.055) * (0.90 + 0.20 * fabric);
	float is_boot = 1.0 - smoothstep(0.22, 0.30, rel_y);
	vec3 base_col = mix(suit, boot, is_boot);

	// Glossy wet mud splatters on boots & lower shins
	float splat_n = noise3(world_pos * 24.0) * 0.65 + noise3(world_pos * 54.0) * 0.35;
	float mud_cake = (1.0 - smoothstep(0.02, 0.18, rel_y + splat_n * 0.09)) * (0.45 + 0.55 * splat_n);
	float mud_mask = clamp(mud_cake, 0.0, 1.0);

	vec3 mud_col = vec3(0.075, 0.055, 0.036) * (0.85 + 0.30 * splat_n);
	ALBEDO = mix(base_col, mud_col, mud_mask);

	vec2 mn_uv = world_pos.xz / 0.55 + vec2(world_pos.y * 0.7, 0.0);
	NORMAL_MAP = texture(mud_normal, mn_uv).rgb;
	NORMAL_MAP_DEPTH = mix(0.18, 1.30, mud_mask);

	ROUGHNESS = mix(mix(0.76, 0.52, is_boot), 0.16, mud_mask);
	SPECULAR = mix(0.35, 0.62, mud_mask);
}
