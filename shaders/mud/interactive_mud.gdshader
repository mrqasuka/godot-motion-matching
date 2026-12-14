shader_type spatial;

// Concentric LOD level: 2 = HeroPatch, 1 = MidPatch, 0 = Outer ForestGround
uniform int patch_level = 2;

// Trail buffer (top-down XZ -> UV: +X -> +u, +Z -> +v)
uniform sampler2D trail_tex : hint_default_black, filter_linear, repeat_disable;
uniform vec2 trail_center = vec2(0.0);
uniform float trail_world_size = 20.0;
uniform float hero_world_size = 5.0;
uniform float trail_texel_size = 0.0009765625;

// 64-step GPU Footprint Ring-Buffer + high-res 512x256 baked sole heightmaps
uniform sampler2D fp_data_tex : filter_nearest, repeat_disable;
uniform int fp_count = 0;
uniform sampler2D boot_sole_l : hint_default_black, filter_linear, repeat_disable;
uniform sampler2D boot_sole_r : hint_default_black, filter_linear, repeat_disable;
uniform vec2 boot_print_size = vec2(0.32, 0.155);

// 2D Wave-Equation Ripple buffer (R = current height centered at 0.5)
uniform sampler2D ripple_tex : hint_default_black, filter_linear, repeat_disable;
uniform vec2 ripple_center = vec2(0.0);
uniform float ripple_world_size = 12.0;
uniform float ripple_texel_size = 0.001953125;

// Forest mud heightfield (R = terrain height, G = grass/shade mask 0..1) over base_rect
uniform sampler2D base_height : hint_default_black, filter_linear, repeat_disable;
uniform vec4 base_rect = vec4(0.0, 0.0, 0.0, 0.0);
uniform float road_half_width = 3.5;

// CC0 PolyHaven brown_mud_02 PBR maps
uniform sampler2D mud_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D mud_normal : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D mud_rough : hint_roughness_gray, filter_linear_mipmap_anisotropic;
uniform sampler2D mud_disp : hint_default_white, filter_linear_mipmap_anisotropic;
uniform float mud_tile = 1.45;

// Mud relief, deformation, and puddle water parameters
uniform float water_level = 0.046;
uniform float disp_amplitude = 0.024;
uniform float mound_amplitude = 0.020;
uniform float lump_amplitude = 0.015;
uniform float crust_strength = 0.012;
uniform float trench_depth = 0.055;
uniform float track_floor = 0.002;
uniform float rim_height = 0.028;
uniform float rim_power = 0.65;
uniform float rim_chunkiness = 0.85;
uniform float normal_strength = 2.6;
uniform float ripple_normal_strength = 4.6;
uniform vec3 sun_dir = vec3(0.5, 0.3, 0.8);

varying vec3 v_world_pos;
varying float v_canopy;
varying float v_base_depth;
varying float v_mud_y;

float hash21(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

float value_noise(vec2 x) {
	vec2 i = floor(x);
	vec2 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash21(i), hash21(i + vec2(1.0, 0.0)), f.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), f.x), f.y);
}

#include "res://shaders/snow/footprint_pom.gdshaderinc"

float ridged_noise(vec2 x) {
	return 1.0 - abs(value_noise(x) * 2.0 - 1.0);
}

float clod_crust(vec2 p) {
	float c1 = value_noise(p * 10.5);
	float c2 = ridged_noise(p * 22.0 + vec2(4.2, 9.7));
	return clamp(c1 * 0.65 + c2 * 0.50 - 0.08, 0.28, 1.48);
}

vec2 world_to_trail_uv(vec2 world_xz) {
	return (world_xz - trail_center) / trail_world_size + vec2(0.5);
}

float edge_fade(vec2 uv) {
	vec2 d = abs(uv - vec2(0.5));
	return 1.0 - smoothstep(0.41, 0.485, max(d.x, d.y));
}

float hero_fade(vec2 world_xz) {
	vec2 d = abs(world_xz - trail_center) / hero_world_size;
	return 1.0 - smoothstep(0.36, 0.48, max(d.x, d.y));
}

float ripple_fade(vec2 ruv) {
	vec2 d = abs(ruv - vec2(0.5));
	return 1.0 - smoothstep(0.40, 0.48, max(d.x, d.y));
}

vec2 base_at(vec2 world_xz) {
	if (base_rect.z <= 0.001 || base_rect.w <= 0.001) {
		return vec2(0.056, 0.0);
	}
	vec2 buv = clamp((world_xz - base_rect.xy) / base_rect.zw, vec2(0.0), vec2(1.0));
	return textureLod(base_height, buv, 0.0).rg;
}

float macro_mud_relief(vec2 p) {
	vec2 w_warp = vec2(value_noise(p * 0.4), value_noise(p * 0.4 + vec2(15.1, 9.3))) * 0.7;
	float rut = (value_noise(vec2(p.x * 0.85, p.y * 0.25) + w_warp) - 0.5) * 1.4 * mound_amplitude;
	float lumps = (value_noise(p * 1.3 + w_warp * 0.5) * 0.6 + value_noise(p * 2.9 + vec2(21.4, 7.2)) * 0.4 - 0.5) * 1.6 * lump_amplitude;
	return rut + lumps;
}

float hero_mud_detail(vec2 p) {
	float hf = hero_fade(p);
	if (hf <= 0.001) {
		return 0.0;
	}
	vec2 uv1 = p / mud_tile;
	vec2 uv2 = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * p / (mud_tile * 2.1);
	float d_photo = (textureLod(mud_disp, uv1, 0.0).r + textureLod(mud_disp, uv2, 0.0).r) * 0.5 - 0.5;
	float clay_pebbles = (ridged_noise(p * 6.5) - 0.45) * crust_strength;
	return (d_photo * disp_amplitude + clay_pebbles) * hf;
}

float trail_height_at_world(vec2 p, float base_h) {
	float raw_c = textureLod(trail_tex, clamp(world_to_trail_uv(p), vec2(0.0), vec2(1.0)), 0.0).b;
	float warp_damp = 1.0 - smoothstep(0.08, 0.55, raw_c) * 0.80;
	vec2 warp = (vec2(
		value_noise(p * 7.2 + vec2(11.3, 4.7)) - 0.5,
		value_noise(p * 7.2 + vec2(47.1, 29.4)) - 0.5
	) * 0.048 + vec2(
		value_noise(p * 18.0 + vec2(3.1, 8.9)) - 0.5,
		value_noise(p * 18.0 + vec2(19.2, 63.7)) - 0.5
	) * 0.018) * warp_damp;

	vec2 uv = world_to_trail_uv(p + warp);
	vec4 tr = textureLod(trail_tex, clamp(uv, vec2(0.0), vec2(1.0)), 0.0);
	float ef = edge_fade(uv);
	float trench = tr.r * ef;

	float rim_raw = pow(clamp(tr.g - tr.r * 0.72, 0.0, 1.0), rim_power) * ef;
	float above_water = smoothstep(-0.012, 0.010, base_h - water_level);
	float rim = rim_raw * mix(1.0, clod_crust(p), rim_chunkiness) * above_water;

	float squish = (value_noise(p * 16.0) - 0.5) * 0.010 * trench;
	float sunk = mix(base_h, max(min(base_h, track_floor), base_h - trench_depth) + squish, smoothstep(0.03, 0.78, trench));
	return (sunk - base_h) + rim * rim_height;
}

float sample_ripple(vec2 world_xz) {
	vec2 ruv = (world_xz - ripple_center) / ripple_world_size + vec2(0.5);
	float rf = ripple_fade(ruv);
	if (rf <= 0.001) {
		return 0.0;
	}
	return (textureLod(ripple_tex, clamp(ruv, vec2(0.0), vec2(1.0)), 0.0).r - 0.5) * 2.0 * rf;
}

void vertex() {
	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float macro_y = macro_mud_relief(world.xz);
	float mud_y = 0.0;

	if (patch_level >= 1) {
		vec2 b = base_at(world.xz);
		v_canopy = b.g;
		float base_h = b.r + macro_y + (patch_level == 2 ? hero_mud_detail(world.xz) : 0.0);
		v_base_depth = base_h;
		mud_y = base_h + trail_height_at_world(world.xz, base_h);
	} else {
		float has_b = step(0.001, base_rect.z) * step(0.001, base_rect.w);
		vec2 b = base_at(world.xz);
		v_canopy = mix(COLOR.r, b.g, has_b);
		mud_y = mix(VERTEX.y, b.r, has_b) + macro_y;
		v_base_depth = mud_y;
	}

	v_mud_y = mud_y;
	float rip_h = sample_ripple(world.xz);
	float underwater = step(mud_y, water_level + 0.002);
	float is_bank_v = smoothstep(water_level - 0.010, water_level + 0.002, v_base_depth);
	float water_y = water_level + rip_h * 0.009 * underwater;
	float surf_y = mix(max(mud_y, water_y), mud_y, is_bank_v * step(mud_y, v_base_depth - 0.003));

	if (patch_level == 1) {
		vec2 hrel = abs(world.xz - trail_center);
		float hm = max(hrel.x, hrel.y);
		float half_h = hero_world_size * 0.5;
		if (hm < half_h - 0.45) {
			surf_y -= 1.0;
		} else if (hm < half_h - 0.02) {
			surf_y -= 0.005 * (1.0 - smoothstep(half_h - 0.45, half_h - 0.02, hm));
		}
	} else if (patch_level == 0) {
		vec2 rel = abs(world.xz - trail_center);
		float m = max(rel.x, rel.y);
		float half_t = trail_world_size * 0.5;
		if (m < half_t - 0.95) {
			surf_y -= 1.0;
		} else if (m < half_t - 0.05) {
			surf_y -= 0.008 * (1.0 - smoothstep(half_t - 0.95, half_t - 0.05, m));
		}
	}

	VERTEX.y = surf_y;
	world.y = surf_y;
	v_world_pos = world;
}

void fragment() {
	vec2 p = v_world_pos.xz;
	float canopy = v_canopy;
	float dh_dx = 0.0;
	float dh_dz = 0.0;

	if (base_rect.z > 0.001 && base_rect.w > 0.001) {
		vec2 bh_step = vec2(0.25, 0.0);
		dh_dx += (base_at(p + bh_step.xy).r - base_at(p - bh_step.xy).r) / (2.0 * bh_step.x);
		dh_dz += (base_at(p + bh_step.yx).r - base_at(p - bh_step.yx).r) / (2.0 * bh_step.x);
		canopy = base_at(p).g;
	}

	float macro_eps = (patch_level == 2) ? 0.032 : 0.08;
	dh_dx += (macro_mud_relief(p + vec2(macro_eps, 0.0)) - macro_mud_relief(p - vec2(macro_eps, 0.0))) / (2.0 * macro_eps);
	dh_dz += (macro_mud_relief(p + vec2(0.0, macro_eps)) - macro_mud_relief(p - vec2(0.0, macro_eps))) / (2.0 * macro_eps);

	float trench = 0.0;
	float rim = 0.0;
	float raw_compaction = 0.0;
	vec4 fp_res = vec4(0.0, 0.0, 1.0, 0.0);
	vec2 fp_slope = vec2(0.0);
	vec3 v_world = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);

	if (patch_level >= 1) {
		if (patch_level == 2) {
			float he = 0.025;
			dh_dx += (hero_mud_detail(p + vec2(he, 0.0)) - hero_mud_detail(p - vec2(he, 0.0))) / (2.0 * he);
			dh_dz += (hero_mud_detail(p + vec2(0.0, he)) - hero_mud_detail(p - vec2(0.0, he))) / (2.0 * he);
		}
		vec2 uv = world_to_trail_uv(p);
		float ef = edge_fade(uv);
		if (ef > 0.001) {
			vec4 tr = texture(trail_tex, uv);
			float tr_active = max(tr.r, max(tr.g, tr.b));
			if (tr_active > 0.002) {
				trench = tr.r * ef;
				float rim_raw = pow(clamp(tr.g - tr.r * 0.72, 0.0, 1.0), rim_power) * ef;
				float above_water = smoothstep(-0.012, 0.010, v_base_depth - water_level);
				rim = rim_raw * mix(1.0, clod_crust(p), rim_chunkiness) * above_water;
				raw_compaction = tr.b * ef;

				float step_w = 1.15 * trail_world_size * trail_texel_size;
				float h_c = trail_height_at_world(p, v_base_depth);
				float h_x1 = trail_height_at_world(p + vec2(step_w, 0.0), v_base_depth);
				float h_z1 = trail_height_at_world(p + vec2(0.0, step_w), v_base_depth);
				dh_dx += ((h_x1 - h_c) / step_w) * normal_strength;
				dh_dz += ((h_z1 - h_c) / step_w) * normal_strength;

				if (fp_count > 0) {
					fp_res = eval_footprints_pom(p, v_world, sun_dir, fp_slope);
					dh_dx += fp_slope.x * 2.15;
					dh_dz += fp_slope.y * 2.15;
				}
			}
		}
	}

	vec3 n_mud_world = normalize(vec3(-dh_dx, 1.0, -dh_dz));

	// Dual-scale PolyHaven brown_mud_02 textures + triplanar projection on steep print walls
	vec2 uv1 = p / mud_tile;
	vec2 uv2 = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * p / (mud_tile * 2.15);
	vec3 mud_col = mix(texture(mud_albedo, uv1).rgb, texture(mud_albedo, uv2).rgb, 0.42);
	vec3 mud_nrm = normalize(texture(mud_normal, uv1).rgb * 2.0 - 1.0 + texture(mud_normal, uv2).rgb * 2.0 - 1.0) * 0.5 + 0.5;
	float mud_r = mix(texture(mud_rough, uv1).r, texture(mud_rough, uv2).r, 0.42);

	float steep = smoothstep(0.22, 0.72, 1.0 - n_mud_world.y);
	if (steep > 0.01) {
		vec2 uv_x = vec2(v_world_pos.z, v_world_pos.y) / 0.65;
		vec2 uv_z = vec2(v_world_pos.x, v_world_pos.y) / 0.65;
		vec2 nw = abs(n_mud_world.xz);
		nw = nw / max(nw.x + nw.y, 0.0001);
		vec3 w_col = texture(mud_albedo, uv_x).rgb * nw.x + texture(mud_albedo, uv_z).rgb * nw.y;
		vec3 w_nrm = texture(mud_normal, uv_x).rgb * nw.x + texture(mud_normal, uv_z).rgb * nw.y;
		mud_col = mix(mud_col, w_col, steep);
		mud_nrm = mix(mud_nrm, w_nrm, steep);
	}

	// Puddle mask + capillary wet mud shoreline (prevent damp-bank footprints from flooding like mirrors unless terrain itself is a puddle)
	float bank_fp = clamp(max(fp_res.x, raw_compaction * 0.75) * smoothstep(water_level - 0.010, water_level + 0.002, v_base_depth), 0.0, 1.0);
	float water_depth = water_level - mix(v_mud_y, v_base_depth, bank_fp);
	float is_water = smoothstep(-0.0015, 0.0035, water_depth);
	float wet_shore = 1.0 - smoothstep(0.0, 0.055, max(0.0, -water_depth));
	float track = smoothstep(0.06, 0.68, max(trench, raw_compaction * 0.75)) * 0.92;
	float rim_mask = clamp(rim * 1.4, 0.0, 1.0);
	float wetness = clamp(max(wet_shore, track * 0.90), 0.0, 1.0);

	// Darker glossy compressed mud in tracks & shorelines, matted velvety moss/turf under grassy banks
	float turf = clamp((canopy - 0.16) * 1.35, 0.0, 1.0) * (1.0 - wet_shore) * (1.0 - track * 0.75);
	vec3 turf_col = mix(vec3(0.055, 0.068, 0.022), vec3(0.105, 0.110, 0.042), value_noise(p * 14.0));
	vec3 mud_lit = mud_col * mix(1.05, 0.36, wetness) * mix(1.0, 0.72, track * 0.6);
	mud_lit = mix(mud_lit, mud_col * 1.08, rim_mask * (1.0 - wet_shore) * 0.35);
	mud_lit = mix(mud_lit, turf_col, turf * 0.68);

	float mud_rough_final = clamp(mix(mix(0.84, mud_r, 0.65), 0.14, wetness), 0.12, 0.95);
	mud_rough_final = mix(mud_rough_final, 0.90, turf * 0.80);
	float mud_spec = mix(0.35, 0.62, wetness) * (1.0 - turf * 0.45);
	float mud_ao = 1.0 - track * 0.35 - canopy * 0.25;

	float sole_mask = fp_res.x;
	float sole_lug = fp_res.y;
	float sole_vis = fp_res.z;
	float lug_press = sole_mask * smoothstep(0.42, 0.92, sole_lug);
	float deep_pool = sole_mask * smoothstep(0.75, 0.96, sole_lug);
	mud_lit = mix(mud_lit, mud_col * 0.22, lug_press * 0.65);
	mud_lit *= mix(0.44, 1.0, sole_vis);
	mud_rough_final = mix(mud_rough_final, 0.06, lug_press * 0.85);
	mud_rough_final = mix(mud_rough_final, 0.032, deep_pool * 0.75);
	mud_spec = mix(mud_spec, 0.74, lug_press);
	mud_ao -= sole_mask * (0.12 + 0.24 * sole_lug);

	// Water seepage pooling strictly deep inside depressed wet mud boot cavities
	float fp_pool = smoothstep(0.46, 0.84, trench * (0.72 + 0.28 * value_noise(p * 18.0))) * (1.0 - rim_mask) * (0.50 + 0.50 * wetness);
	fp_pool = max(fp_pool, deep_pool * 0.80);
	float w_mask = max(is_water, fp_pool * 0.78);

	// 2D Wave-Equation Ripple Normal (skipped on dry pixels for GPU savings)
	vec3 n_water_world = vec3(0.0, 1.0, 0.0);
	if (is_water > 0.01) {
		float step_r = 1.4 * ripple_world_size * ripple_texel_size;
		float rx1 = sample_ripple(p + vec2(step_r, 0.0));
		float rx0 = sample_ripple(p - vec2(step_r, 0.0));
		float rz1 = sample_ripple(p + vec2(0.0, step_r));
		float rz0 = sample_ripple(p - vec2(0.0, step_r));
		float breeze_x = cos(p.x * 11.0 + TIME * 1.4) * sin(p.y * 8.0 - TIME * 1.1) * 0.004;
		float breeze_z = sin(p.y * 10.0 - TIME * 1.2) * cos(p.x * 9.0 + TIME * 1.5) * 0.004;
		float r_dx = ((rx1 - rx0) / (2.0 * step_r)) * ripple_normal_strength * 0.042 + breeze_x;
		float r_dz = ((rz1 - rz0) / (2.0 * step_r)) * ripple_normal_strength * 0.042 + breeze_z;
		n_water_world = normalize(vec3(-r_dx, 1.0, -r_dz));
	} else if (fp_pool > 0.05) {
		float sx = (value_noise(p * 34.0 + vec2(0.2, 0.0)) - value_noise(p * 34.0)) * 0.12;
		float sz = (value_noise(p * 34.0 + vec2(0.0, 0.2)) - value_noise(p * 34.0)) * 0.12;
		n_water_world = normalize(vec3(-sx, 1.0, -sz));
	}

	vec3 water_col = mix(mud_lit * 0.56, vec3(0.028, 0.022, 0.016), smoothstep(0.0, 0.035, max(water_depth, fp_pool * 0.022)));

	vec3 final_n_world = normalize(mix(n_mud_world, n_water_world, w_mask));
	NORMAL = normalize((VIEW_MATRIX * vec4(final_n_world, 0.0)).xyz);
	NORMAL_MAP = mud_nrm;
	NORMAL_MAP_DEPTH = mix(1.45 - wetness * 0.45, 0.04, w_mask);

	ALBEDO = mix(mud_lit, water_col, w_mask);
	ROUGHNESS = mix(mud_rough_final, mix(0.052, 0.016, is_water), w_mask);
	SPECULAR = mix(mud_spec, 0.68, w_mask);
	CLEARCOAT = clamp(max(wetness * (1.0 - turf * 0.85) * 0.36, w_mask * 0.92), 0.0, 1.0);
	CLEARCOAT_ROUGHNESS = mix(0.22, 0.035, w_mask);
	AO = mix(mud_ao, 1.0, w_mask);
}
