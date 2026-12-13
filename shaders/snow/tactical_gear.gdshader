shader_type spatial;

uniform int env_mode = 0; // 0 = Snow, 1 = Mud, 2 = Combined Alpine Snow+Mud
uniform int part_mode = 0; // 0 = Upper, 1 = Pants, 2 = Boots
uniform float ground_y = 0.0;
uniform float surface_depth = 0.075;
uniform float env_snow_coat = 0.25;
uniform float env_mud_coat = 0.65;
uniform sampler2D detail_normal : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D mud_detail_normal : hint_normal, filter_linear_mipmap_anisotropic;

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

	float ripstop = noise3(world_pos * 110.0) * 0.55 + noise3(world_pos * 230.0) * 0.45;
	float micro = noise3(world_pos * 28.0) * 0.65 + noise3(world_pos * 64.0) * 0.35;
	float cake_n = noise3(world_pos * 22.0) * 0.65 + noise3(world_pos * 52.0) * 0.35;
	float panel = smoothstep(0.32, 0.68, world_n.y * 0.5 + 0.5);

	vec3 base_col;
	float base_rough;
	float base_spec = 0.36;
	float part_id = UV2.x;

	if (part_mode == 2) {
		// Tactical combat boots: matte black rubber outsole, rich oiled combat leather, dark Cordura shaft, gunmetal laces
		vec3 rubber = vec3(0.015, 0.016, 0.018) * (0.90 + 0.18 * micro);
		vec3 leather = vec3(0.032, 0.028, 0.026) * (0.86 + 0.24 * micro + 0.08 * panel);
		vec3 nylon = vec3(0.046, 0.049, 0.054) * (0.88 + 0.22 * ripstop);
		vec3 lace = vec3(0.088, 0.084, 0.078);
		if (part_id < 0.20) {
			base_col = rubber;
			base_rough = 0.72;
			base_spec = 0.38;
		} else if (part_id < 0.48) {
			base_col = leather;
			base_rough = mix(0.36, 0.48, micro);
			base_spec = 0.52;
		} else if (part_id < 0.78) {
			base_col = nylon;
			base_rough = mix(0.62, 0.76, ripstop);
			base_spec = 0.32;
		} else {
			base_col = lace;
			base_rough = 0.45;
			base_spec = 0.55;
		}
	} else if (part_mode == 1) {
		// Fitted tactical cargo pants + reinforced Cordura knee pads/flaps + waist belt
		vec3 snow_pants = mix(vec3(0.058, 0.068, 0.085), vec3(0.084, 0.098, 0.120), panel * 0.40 + ripstop * 0.22);
		vec3 mud_pants = mix(vec3(0.072, 0.080, 0.048), vec3(0.102, 0.114, 0.068), panel * 0.40 + ripstop * 0.22);
		vec3 pad_col = vec3(0.032, 0.035, 0.039) * (0.90 + 0.18 * micro);
		vec3 belt_col = vec3(0.022, 0.023, 0.026);
		if (part_id >= 0.70) {
			base_col = belt_col;
			base_rough = 0.50;
			base_spec = 0.45;
		} else if (part_id >= 0.32) {
			base_col = pad_col;
			base_rough = 0.64;
			base_spec = 0.35;
		} else {
			base_col = (env_mode == 1) ? mud_pants : snow_pants;
			base_col *= (0.90 + 0.18 * micro);
			base_rough = 0.88;
			base_spec = 0.20;
		}
	} else {
		// Upper mannequin winter/field suit
		vec3 snow_upper = mix(vec3(0.13, 0.15, 0.185), vec3(0.19, 0.21, 0.25), panel * 0.65 + micro * 0.35);
		vec3 mud_upper = mix(vec3(0.10, 0.115, 0.09), vec3(0.155, 0.17, 0.135), panel * 0.65 + micro * 0.35);
		base_col = (env_mode == 1) ? mud_upper : ((env_mode == 2) ? mix(snow_upper, mud_upper, 0.55) : snow_upper);
		base_rough = 0.76;
	}

	vec2 dn_uv = world_pos.xz / 0.55 + vec2(world_pos.y * 0.7, 0.0);
	NORMAL_MAP = texture(detail_normal, dn_uv).rgb;

	if (env_mode == 2) {
		float mud_zone = (part_mode == 2) ? (surface_depth + 0.078) : ((part_mode == 1) ? (surface_depth + 0.135) : 0.0);
		float mud_raw = (part_mode == 0) ? 0.0 : (1.0 - smoothstep(0.015, mud_zone, rel_y + cake_n * 0.07)) * (0.42 + 0.55 * cake_n);
		float mud_mask = clamp(mud_raw * (part_mode == 2 ? 0.85 : 0.55) * env_mud_coat, 0.0, 1.0);
		float boot_frost = (part_mode == 2) ? (1.0 - smoothstep(0.02, surface_depth + 0.055, rel_y + cake_n * 0.06)) * (0.35 + 0.45 * cake_n) : 0.0;
		float cuff_frost = (part_mode == 1) ? (1.0 - smoothstep(0.16, 0.30, rel_y + cake_n * 0.08)) * (0.18 + 0.30 * cake_n) : 0.0;
		float shoulder_frost = (part_mode == 0) ? smoothstep(0.60, 0.94, world_n.y) * smoothstep(0.50, 0.85, rel_y) * smoothstep(0.42, 0.78, cake_n) * 0.34 : 0.0;
		float snow_mask = clamp(max(max(boot_frost, cuff_frost), shoulder_frost) * env_snow_coat, 0.0, 1.0) * (1.0 - mud_mask * 0.75);

		vec3 mud_col = vec3(0.052, 0.036, 0.022) * (0.85 + 0.30 * cake_n);
		vec3 snow_col = vec3(0.92, 0.95, 0.99) * (0.92 + 0.08 * cake_n);
		vec3 out_col = mix(base_col, mud_col, mud_mask);
		out_col = mix(out_col, snow_col, snow_mask);
		float out_rough = mix(mix(base_rough, 0.16, mud_mask), 0.82, snow_mask);
		float out_spec = mix(mix(base_spec, 0.64, mud_mask), 0.48, snow_mask);
		float out_depth = mix(mix(part_mode == 1 ? 0.22 : 0.18, 1.15, mud_mask), 1.20, snow_mask);
		NORMAL_MAP = mix(NORMAL_MAP, texture(mud_detail_normal, dn_uv).rgb, mud_mask);
		ALBEDO = out_col;
		ROUGHNESS = out_rough;
		SPECULAR = out_spec;
		NORMAL_MAP_DEPTH = out_depth;
	} else if (env_mode == 1) {
		// Wet mud splatters rising on lower boots and cargo cuffs
		float mud_zone = (part_mode == 2) ? (surface_depth + 0.075) : ((part_mode == 1) ? (surface_depth + 0.13) : 0.0);
		float mud_coat = (part_mode == 0) ? 0.0 : (1.0 - smoothstep(0.015, mud_zone, rel_y + cake_n * 0.07)) * (0.40 + 0.55 * cake_n);
		float mud_mask = clamp(mud_coat * (part_mode == 2 ? 0.82 : 0.50), 0.0, 1.0);
		vec3 mud_col = vec3(0.055, 0.038, 0.024) * (0.85 + 0.30 * cake_n);
		ALBEDO = mix(base_col, mud_col, mud_mask);
		ROUGHNESS = mix(base_rough, 0.16, mud_mask);
		SPECULAR = mix(base_spec, 0.64, mud_mask);
		NORMAL_MAP_DEPTH = mix(part_mode == 1 ? 0.22 : 0.18, 1.15, mud_mask);
	} else {
		// Snow dusted along lower boot welt/toe & light cuff/shoulder frost
		float boot_frost = (part_mode == 2) ? (1.0 - smoothstep(0.01, surface_depth + 0.045, rel_y + cake_n * 0.06)) * (0.32 + 0.42 * cake_n) : 0.0;
		float cuff_frost = (part_mode == 1) ? (1.0 - smoothstep(0.16, 0.29, rel_y + cake_n * 0.08)) * (0.16 + 0.28 * cake_n) : 0.0;
		float shoulder_frost = (part_mode == 0) ? smoothstep(0.60, 0.94, world_n.y) * smoothstep(0.50, 0.85, rel_y) * smoothstep(0.42, 0.78, cake_n) * 0.36 : 0.0;
		float snow_mask = clamp(max(max(boot_frost, cuff_frost), shoulder_frost), 0.0, 1.0);
		vec3 snow_col = vec3(0.92, 0.95, 0.99) * (0.92 + 0.08 * cake_n);
		ALBEDO = mix(base_col, snow_col, snow_mask);
		ROUGHNESS = mix(base_rough, 0.82, snow_mask);
		SPECULAR = mix(base_spec, 0.48, snow_mask);
		NORMAL_MAP_DEPTH = mix(part_mode == 1 ? 0.22 : 0.18, 1.20, snow_mask);
	}
}
