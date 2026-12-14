shader_type spatial;

// Concentric LOD level: 2 = HeroPatch (~1.25cm), 1 = MidPatch (~7.8cm), 0 = CoarseGround (0.5m)
uniform int patch_level = 2;

// Player-following trail buffer (top-down XZ -> UV: +X -> +u, +Z -> +v)
uniform sampler2D trail_tex : hint_default_black, filter_linear, repeat_disable;
uniform vec2 trail_center = vec2(0.0);
uniform float trail_world_size = 20.0;
uniform float hero_world_size = 5.5;
uniform float trail_texel_size = 0.00048828125;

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

// World-space terrain heightfield & splat map
// base_height: R = macro height, G = canopy shade, B = puddle allow, A = rut zone
// splat_map:   R = snow, G = mud/wetness, B = grass clump density, A = packed timber/gravel
uniform sampler2D base_height : hint_default_black, filter_linear, repeat_disable;
uniform vec4 base_rect = vec4(-76.0, -76.0, 152.0, 152.0);
uniform sampler2D splat_map : hint_default_black, filter_linear, repeat_disable;
uniform vec4 splat_rect = vec4(-76.0, -76.0, 152.0, 152.0);
uniform float road_half_width = 3.15;

// Analytical road & spur polylines for infinite-res tire ruts
uniform vec2 road_pts[10];
uniform vec2 spur_pts[4];
uniform vec2 creek_pts[5];

// PBR Textures: Snow, Mud, Dirty Slush, Bark/Woodchips
uniform sampler2D snow_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D snow_normal : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D snow_rough : hint_roughness_gray, filter_linear_mipmap_anisotropic;
uniform sampler2D snow_disp : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D dirty_snow_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic;

uniform sampler2D mud_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D mud_normal : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D mud_rough : hint_roughness_gray, filter_linear_mipmap_anisotropic;
uniform sampler2D mud_disp : hint_default_white, filter_linear_mipmap_anisotropic;

uniform sampler2D bark_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D bark_normal : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D bark_rough : hint_roughness_gray, filter_linear_mipmap_anisotropic;

uniform float snow_tile = 1.15;
uniform float mud_tile = 1.45;

// Relief, deformation & shading parameters
uniform float water_level = 0.044;
uniform float disp_amplitude = 0.025;
uniform float mound_amplitude = 0.026;
uniform float lump_amplitude = 0.018;
uniform float crust_strength = 0.015;
uniform float trench_depth = 0.058;
uniform float track_floor = 0.002;
uniform float rim_height = 0.018;
uniform float rim_power = 0.78;
uniform float rim_chunkiness = 0.42;
uniform float normal_strength = 1.68;
uniform float ripple_normal_strength = 4.6;

uniform vec3 sun_dir = vec3(0.45, 0.28, -0.85);
uniform vec3 snow_color : source_color = vec3(0.97, 0.98, 1.0);
uniform vec3 trodden_color : source_color = vec3(0.75, 0.84, 0.96);
uniform vec3 shaded_color : source_color = vec3(0.62, 0.74, 0.92);
uniform vec3 rim_color : source_color = vec3(1.0, 0.995, 0.99);
uniform float sparkle_strength = 1.05;
uniform float sss_strength = 0.45;

varying vec3 v_world_pos;
varying float v_canopy;
varying float v_base_depth;
varying float v_surf_y_raw;
varying vec3 v_rut_info; // xy = analytical rut slope (dh_dx, dh_dz), z = rut_mask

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

#include "res://shaders/snow/footprint_pom.gdshaderinc"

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
	float c1 = value_noise(p * 11.2);
	float c2 = ridged_noise(p * 23.0 + vec2(4.2, 9.7));
	return clamp(c1 * 0.65 + c2 * 0.52 - 0.09, 0.26, 1.52);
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

vec4 base_at(vec2 world_xz) {
	if (base_rect.z <= 0.001 || base_rect.w <= 0.001) {
		return vec4(0.090, 0.0, 0.0, 0.0);
	}
	vec2 buv = clamp((world_xz - base_rect.xy) / base_rect.zw, vec2(0.0), vec2(1.0));
	return textureLod(base_height, buv, 0.0);
}

vec4 splat_at(vec2 world_xz) {
	if (splat_rect.z <= 0.001 || splat_rect.w <= 0.001) {
		return vec4(1.0, 0.0, 0.0, 0.0);
	}
	vec2 suv = clamp((world_xz - splat_rect.xy) / splat_rect.zw, vec2(0.0), vec2(1.0));
	return textureLod(splat_map, suv, 0.0);
}

// Evaluates closest distance, signed lateral offset, and cumulative arc length along main road & spur polylines
vec3 road_polyline_dist(vec2 p) {
	float best_d = 1e6;
	float best_s = 0.0;
	float best_along = 0.0;
	float acc_len = 0.0;
	for (int i = 0; i < 9; i++) {
		vec2 a = road_pts[i];
		vec2 b = road_pts[i + 1];
		vec2 ab = b - a;
		float len2 = dot(ab, ab);
		float seg_len = sqrt(max(len2, 1e-6));
		float t = clamp(dot(p - a, ab) / max(len2, 1e-6), 0.0, 1.0);
		vec2 q = a + ab * t;
		vec2 diff = p - q;
		float d = length(diff);
		if (d < best_d) {
			best_d = d;
			vec2 tang = ab / max(seg_len, 1e-4);
			vec2 perp = vec2(-tang.y, tang.x);
			best_s = dot(diff, perp);
			best_along = acc_len + t * seg_len;
		}
		acc_len += seg_len;
	}
	return vec3(best_d, best_s, best_along);
}

vec3 spur_polyline_dist(vec2 p) {
	float best_d = 1e6;
	float best_s = 0.0;
	float best_along = 0.0;
	float acc_len = 0.0;
	for (int i = 0; i < 3; i++) {
		vec2 a = spur_pts[i];
		vec2 b = spur_pts[i + 1];
		vec2 ab = b - a;
		float len2 = dot(ab, ab);
		float seg_len = sqrt(max(len2, 1e-6));
		float t = clamp(dot(p - a, ab) / max(len2, 1e-6), 0.0, 1.0);
		vec2 q = a + ab * t;
		vec2 diff = p - q;
		float d = length(diff);
		if (d < best_d) {
			best_d = d;
			vec2 tang = ab / max(seg_len, 1e-4);
			vec2 perp = vec2(-tang.y, tang.x);
			best_s = dot(diff, perp);
			best_along = acc_len + t * seg_len;
		}
		acc_len += seg_len;
	}
	return vec3(best_d, best_s, best_along);
}

float analytical_rut_height(vec2 p, float mud_w, float gravel_w, out float out_rut_mask) {
	out_rut_mask = 0.0;
	if (mud_w <= 0.02) {
		return 0.0;
	}
	vec3 rd = road_polyline_dist(p);
	vec3 sd = spur_polyline_dist(p);

	float wobble = 0.11 * sin(p.x * 0.52 + p.y * 0.39) + 0.06 * cos(p.y * 0.85 - p.x * 0.33);
	float r_lat = abs(rd.y + wobble);
	float rut_main = exp(-pow((r_lat - 1.04) / 0.30, 2.0));
	float rut_inner = exp(-pow((r_lat - 0.62) / 0.21, 2.0)) * 0.42;
	float rut_center_berm = exp(-pow(r_lat / 0.44, 2.0)) * 0.85;
	float rut_ridge = exp(-pow((r_lat - 1.48) / 0.28, 2.0)) * 0.65;
	float road_fade = 1.0 - smoothstep(2.3, 3.5, rd.x);

	float s_lat = abs(sd.y + wobble * 0.7);
	float spur_rut = exp(-pow((s_lat - 0.92) / 0.26, 2.0)) * (1.0 - smoothstep(1.9, 2.8, sd.x)) * 0.85;
	float spur_berm = exp(-pow(s_lat / 0.40, 2.0)) * (1.0 - smoothstep(1.8, 2.6, sd.x)) * 0.45;

	// Tangent-aligned transverse tire-lug ribs (strictly suppressed near/below water_level so puddles never zebra-stripe)
	float road_rut_w = rut_main * road_fade;
	float along = (road_rut_w >= spur_rut) ? rd.z : sd.z;
	float tire_lug = sin(along * 15.5 + sin(p.x * 2.4 + p.y * 2.1) * 0.65) * 0.5 + 0.5;
	float pool_n = 0.5 + 0.32 * sin(p.x * 0.31 + p.y * 0.24) * cos(p.x * 0.23 - p.y * 0.29) + 0.18 * sin(p.x * 0.67 - p.y * 0.52);
	float pool_wave = smoothstep(0.38, 0.72, pool_n);
	float rut_dip = max(max(rut_main, rut_inner) * road_fade, spur_rut) * (0.008 + 0.044 * pool_wave);
	float squeeze_up = (rut_ridge * 0.026 + rut_center_berm * 0.028) * road_fade + spur_berm * 0.016;
	float approx_h = base_at(p).r + (-rut_dip + squeeze_up) * mud_w * (1.0 - gravel_w * 0.55);
	float dry_rut_factor = smoothstep(water_level + 0.018, water_level + 0.042, approx_h) * (1.0 - smoothstep(0.22, 0.50, pool_wave));
	float rib_breakup = 0.40 + 0.60 * value_noise(p * 5.8);
	float tread_rib = ((tire_lug - 0.5) * 0.0018 * rib_breakup + (value_noise(p * 11.0) - 0.5) * 0.0016) * max(road_rut_w, spur_rut) * dry_rut_factor;
	out_rut_mask = clamp(max(max(rut_main, rut_inner) * road_fade, spur_rut), 0.0, 1.0) * mud_w * (1.0 - gravel_w * 0.55);
	return (-rut_dip + squeeze_up + tread_rib) * mud_w * (1.0 - gravel_w * 0.55);
}

float macro_terrain_relief(vec2 p, vec4 sp) {
	float snow_w = sp.r;
	float mud_w = sp.g;
	float gravel_w = sp.a;

	vec2 w_warp = vec2(value_noise(p * 0.35), value_noise(p * 0.35 + vec2(17.3, 8.1))) * 0.80;
	vec2 q_sast = vec2(p.x * 0.34 + p.y * 0.14, p.y * 0.52 - p.x * 0.11) + w_warp;
	float ridge = pow(clamp(ridged_noise(q_sast), 0.0, 1.0), 1.35);
	float sastrugi = (ridge * 0.68 + value_noise(q_sast * 1.4) * 0.32 - 0.50) * 1.65 * mound_amplitude;
	float med_snow = (value_noise(p * 1.05 + w_warp * 0.5) * 0.62 + value_noise(p * 2.35 + vec2(31.7, 14.2)) * 0.38 - 0.5) * 1.8 * lump_amplitude;
	float snow_relief = (sastrugi + med_snow) * snow_w;

	float mud_lumps = (value_noise(p * 1.35 + w_warp * 0.4) * 0.6 + value_noise(p * 3.1 + vec2(21.4, 7.2)) * 0.4 - 0.5) * 1.45 * lump_amplitude;
	float mud_relief = mud_lumps * mud_w * (1.0 - gravel_w * 0.65);

	float gravel_relief = (value_noise(p * 2.4) - 0.5) * 0.008 * gravel_w;
	return snow_relief + mud_relief + gravel_relief;
}

float hero_terrain_detail(vec2 p, vec4 sp) {
	float hf = hero_fade(p);
	if (hf <= 0.001) {
		return 0.0;
	}
	vec2 uv1 = p / snow_tile;
	vec2 uv2 = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * p / (snow_tile * 2.15);
	float d_snow = (textureLod(snow_disp, uv1, 0.0).r + textureLod(snow_disp, uv2, 0.0).r) * 0.5 - 0.5;
	float snow_crust = (ridged_noise(p * 5.8) - 0.45) * 0.011;

	vec2 muv1 = p / mud_tile;
	vec2 muv2 = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * p / (mud_tile * 2.1);
	float d_mud = (textureLod(mud_disp, muv1, 0.0).r + textureLod(mud_disp, muv2, 0.0).r) * 0.5 - 0.5;
	float mud_pebble = (ridged_noise(p * 6.5) - 0.45) * crust_strength;

	float snow_part = (d_snow * disp_amplitude + snow_crust) * sp.r;
	float mud_part = (d_mud * disp_amplitude * 0.90 + mud_pebble) * max(sp.g, sp.a * 0.45);
	return (snow_part + mud_part) * hf;
}

float trail_height_at_world(vec2 p, float base_h, vec4 sp, float puddle_allow) {
	float softness = clamp(sp.r * 1.00 + sp.g * 0.84 + sp.a * 0.16, 0.14, 1.0);
	float local_trench = mix(0.015, trench_depth, softness);
	float local_rim = rim_height * clamp(sp.r * 1.00 + sp.g * 0.72 + sp.a * 0.12, 0.08, 1.0);

	// Zero warp inside stamped cavities so vertex depression stays 1:1 aligned with eval_footprints_pom;
	// keep jagged organic noise warp along outer displaced snow/mud rims.
	vec4 tr_raw = textureLod(trail_tex, clamp(world_to_trail_uv(p), vec2(0.0), vec2(1.0)), 0.0);
	float warp_damp = 1.0 - smoothstep(0.03, 0.28, max(tr_raw.r, tr_raw.b));
	vec2 warp = (vec2(
		value_noise(p * 6.8 + vec2(11.3, 4.7)) - 0.5,
		value_noise(p * 6.8 + vec2(47.1, 29.4)) - 0.5
	) * 0.052 + vec2(
		value_noise(p * 17.5 + vec2(3.1, 8.9)) - 0.5,
		value_noise(p * 17.5 + vec2(19.2, 63.7)) - 0.5
	) * 0.020) * warp_damp;

	vec2 uv = world_to_trail_uv(p + warp);
	vec4 tr = textureLod(trail_tex, clamp(uv, vec2(0.0), vec2(1.0)), 0.0);
	float ef = edge_fade(uv);
	float trench = max(tr_raw.r * edge_fade(world_to_trail_uv(p)), tr.r * ef * 0.85);

	float rim_raw = pow(clamp(tr.g - tr.r * 0.72, 0.0, 1.0), rim_power) * ef;
	float above_water = mix(1.0, smoothstep(-0.012, 0.010, base_h - water_level), step(0.35, puddle_allow));
	float rim = rim_raw * mix(1.0, clod_crust(p), rim_chunkiness) * above_water;

	float crumb = (value_noise(p * 20.0) - 0.5) * 0.012 * trench * softness;
	float floor_lim = max(track_floor, base_h - local_trench);
	float sunk = mix(base_h, floor_lim + crumb, pow(smoothstep(0.03, 0.86, trench), 0.90));
	return (sunk - base_h) + rim * local_rim;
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
	vec4 b = base_at(world.xz);
	vec4 sp = splat_at(world.xz);
	v_canopy = b.g;

	float rut_mask_v = 0.0;
	float rut_y = analytical_rut_height(world.xz, sp.g, sp.a, rut_mask_v);
	vec2 rut_slope_v = vec2(0.0);
	if (sp.g > 0.02) {
		float re = 0.04;
		float tmp_m = 0.0;
		float rx1 = analytical_rut_height(world.xz + vec2(re, 0.0), sp.g, sp.a, tmp_m);
		float rz1 = analytical_rut_height(world.xz + vec2(0.0, re), sp.g, sp.a, tmp_m);
		rut_slope_v = vec2((rx1 - rut_y) / re, (rz1 - rut_y) / re);
	}
	v_rut_info = vec3(rut_slope_v, rut_mask_v);
	float macro_y = macro_terrain_relief(world.xz, sp);
	float hero_y = (patch_level == 2) ? hero_terrain_detail(world.xz, sp) : 0.0;
	float base_h = b.r + rut_y + macro_y + hero_y;
	v_base_depth = base_h;

	float surf_raw = base_h;
	if (patch_level >= 1) {
		surf_raw = base_h + trail_height_at_world(world.xz, base_h, sp, b.b);
	}
	v_surf_y_raw = surf_raw;

	float rip_h = sample_ripple(world.xz);
	float puddle_ok = step(0.32, b.b) * (1.0 - smoothstep(0.28, 0.58, sp.r));
	float underwater = step(surf_raw, water_level + 0.002) * puddle_ok;
	float is_bank_v = smoothstep(water_level - 0.010, water_level + 0.002, base_h);
	float water_y = water_level + rip_h * 0.009 * underwater;
	float surf_y = mix(surf_raw, mix(max(surf_raw, water_y), surf_raw, is_bank_v * step(surf_raw, base_h - 0.003)), puddle_ok);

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
	vec4 b = base_at(p);
	vec4 sp = splat_at(p);

	// Crisp height-driven breakup for snow-slush-mud-gravel transitions (no blurry airbrush smear)
	float snow_h_n = value_noise(p * 2.1) * 0.45 + voronoi_crust(p * 4.8) * 0.32 + ridged_noise(p * 10.5) * 0.23;
	float edge_n = (snow_h_n - 0.48) * 0.58;
	float snow_raw = clamp(sp.r + edge_n * sp.r * (1.0 - sp.r * 0.35), 0.0, 1.0);
	float snow_w = smoothstep(0.18, 0.62, snow_raw);
	float mud_w = clamp(sp.g + (value_noise(p * 3.1) - 0.5) * 0.26 * sp.g, 0.0, 1.0);
	float grass_w = clamp(sp.b, 0.0, 1.0);
	float gravel_w = clamp(sp.a + (value_noise(p * 2.6) - 0.5) * 0.28 * sp.a, 0.0, 1.0);

	// Wider wet icy-brown thaw slush collar bridging snow & wet mud/gravel (only evaluate Voronoi inside transition band!)
	float border_zone = smoothstep(0.02, 0.48, snow_raw) * (1.0 - smoothstep(0.42, 0.94, snow_raw));
	float slush_clump = 0.5;
	float slush_w = 0.0;
	if (border_zone > 0.005) {
		slush_clump = smoothstep(0.18, 0.72, voronoi_crust(p * 5.2) * 0.52 + value_noise(p * 11.5) * 0.48);
		slush_w = clamp(border_zone * (0.68 + 0.76 * slush_clump) * (0.48 + 0.52 * max(mud_w, gravel_w)), 0.0, 1.0);
	}

	// Compute multi-scale world height slopes (fast forward-diff + vertex-evaluated rut gradient)
	float dh_dx = v_rut_info.x;
	float dh_dz = v_rut_info.y;
	float rut_mask = v_rut_info.z;
	float bh_step = 0.28;
	dh_dx += (base_at(p + vec2(bh_step, 0.0)).r - b.r) / bh_step;
	dh_dz += (base_at(p + vec2(0.0, bh_step)).r - b.r) / bh_step;

	float macro_eps = (patch_level == 2) ? 0.04 : 0.10;
	float mac_c = macro_terrain_relief(p, sp);
	dh_dx += (macro_terrain_relief(p + vec2(macro_eps, 0.0), sp) - mac_c) / macro_eps;
	dh_dz += (macro_terrain_relief(p + vec2(0.0, macro_eps), sp) - mac_c) / macro_eps;

	// Fine snow sugar grain relief
	if (snow_w > 0.05) {
		float grain_eps = 0.016;
		float g_c = value_noise(p * 32.0);
		dh_dx += ((value_noise((p + vec2(grain_eps, 0.0)) * 32.0) - g_c) / grain_eps) * 0.0045 * snow_w;
		dh_dz += ((value_noise((p + vec2(0.0, grain_eps)) * 32.0) - g_c) / grain_eps) * 0.0045 * snow_w;
	}

	float canopy = b.g;
	float trench = 0.0;
	float rim = 0.0;
	float raw_compaction = 0.0;
	float mud_stain = 0.0;
	float cavity_vis = 1.0;
	vec4 fp_res = vec4(0.0, 0.0, 1.0, 0.0);
	vec2 fp_slope = vec2(0.0);
	vec3 v_world = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);

	if (patch_level >= 1) {
		if (patch_level == 2) {
			float he = 0.025;
			float hd_c = hero_terrain_detail(p, sp);
			dh_dx += (hero_terrain_detail(p + vec2(he, 0.0), sp) - hd_c) / he;
			dh_dz += (hero_terrain_detail(p + vec2(0.0, he), sp) - hd_c) / he;
		}
		vec2 uv = world_to_trail_uv(p);
		float ef = edge_fade(uv);
		if (ef > 0.001) {
			vec4 tr = texture(trail_tex, uv);
			float tr_active = max(tr.r, max(tr.g, tr.b));
			if (tr_active > 0.002) {
				trench = tr.r * ef;
				float rim_raw = pow(clamp(tr.g - tr.r * 0.68, 0.0, 1.0), rim_power) * ef;
				float above_water = mix(1.0, smoothstep(-0.012, 0.010, v_base_depth - water_level), step(0.35, b.b));
				rim = rim_raw * mix(1.0, clod_crust(p), rim_chunkiness) * above_water;
				raw_compaction = tr.b * ef;
				mud_stain = tr.a * ef;

				float step_w = 1.20 * trail_world_size * trail_texel_size;
				float h_c = trail_height_at_world(p, v_base_depth, sp, b.b);
				float h_x1 = trail_height_at_world(p + vec2(step_w, 0.0), v_base_depth, sp, b.b);
				float h_z1 = trail_height_at_world(p + vec2(0.0, step_w), v_base_depth, sp, b.b);
				dh_dx += ((h_x1 - h_c) / step_w) * normal_strength;
				dh_dz += ((h_z1 - h_c) / step_w) * normal_strength;

				if (fp_count > 0) {
					fp_res = eval_footprints_pom(p, v_world, sun_dir, fp_slope);
					vec2 clamped_slope = mix(fp_slope, clamp(fp_slope, vec2(-0.88), vec2(0.88)), snow_w);
					float fp_norm_mul = mix(mix(2.35, 0.85, snow_w), 0.88, gravel_w);
					dh_dx += clamped_slope.x * fp_norm_mul;
					dh_dz += clamped_slope.y * fp_norm_mul;
				}

				// Fast 4-step directional raking-sun heightfield self-shadowing across full 20m MidPatch + HeroPatch
				if ((trench > 0.02 || rim > 0.02 || fp_res.x > 0.02) && (snow_w > 0.12 || mud_w > 0.12)) {
					vec3 sn = normalize(sun_dir);
					float horz_len = max(length(sn.xz), 0.12);
					vec2 sun_xz = sn.xz / horz_len;
					float sun_slope = max(sn.y, 0.16) / horz_len;
					float loc_tr = trench_depth * clamp(sp.r + sp.g * 0.84, 0.15, 1.0);
					float loc_rm = rim_height * clamp(sp.r + sp.g * 0.72, 0.10, 1.0);
					float h_self = -trench * loc_tr + rim * loc_rm;
					float occ = 0.0;
					for (int k = 1; k <= 4; k++) {
						float d = float(k) * 0.055;
						vec2 suv_k = clamp(world_to_trail_uv(p + sun_xz * d), vec2(0.0), vec2(1.0));
						vec4 tr_k = textureLod(trail_tex, suv_k, 0.0);
						float rm_k = pow(clamp(tr_k.g - tr_k.r * 0.68, 0.0, 1.0), rim_power);
						float h_s = -tr_k.r * loc_tr + rm_k * loc_rm;
						float delta_h = h_s - (h_self + d * sun_slope);
						if (delta_h > 0.0) {
							occ = max(occ, clamp(delta_h * 17.5, 0.0, 1.0) * (1.0 - float(k) * 0.14));
						}
					}
					cavity_vis = 1.0 - occ * mix(0.62, 0.78, snow_w);
				}
			}
		}
	}

	vec3 n_land_world = normalize(vec3(-dh_dx, 1.0, -dh_dz));
	float steep = smoothstep(0.22, 0.72, 1.0 - n_land_world.y);

	// ---- Sample PBR maps conditionally by surface weight (skips unused 2K fetches + Voronoi loops!) ----
	float snow_photo = 0.9;
	vec3 snow_nrm = vec3(0.5, 0.5, 1.0);
	float snow_r = 0.85;
	if (snow_w > 0.005) {
		vec2 suv1 = p / snow_tile;
		vec2 suv2 = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * p / (snow_tile * 2.15);
		snow_photo = dot(texture(snow_albedo, suv1).rgb + texture(snow_albedo, suv2).rgb, vec3(0.5 / 3.0));
		snow_nrm = normalize(texture(snow_normal, suv1).rgb * 2.0 - 1.0 + texture(snow_normal, suv2).rgb * 2.0 - 1.0) * 0.5 + 0.5;
		snow_r = texture(snow_rough, suv1).r;
	}

	vec2 muv1 = p / mud_tile;
	vec3 mud_tex_col = vec3(0.18, 0.13, 0.09);
	vec3 mud_nrm = vec3(0.5, 0.5, 1.0);
	float mud_r = 0.78;
	if (mud_w > 0.005 || gravel_w > 0.005 || slush_w > 0.005 || mud_stain > 0.01) {
		vec2 muv2 = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * p / (mud_tile * 2.15);
		mud_tex_col = mix(texture(mud_albedo, muv1).rgb, texture(mud_albedo, muv2).rgb, 0.42) * vec3(1.10, 0.80, 0.55);
		mud_nrm = normalize(texture(mud_normal, muv1).rgb * 2.0 - 1.0 + texture(mud_normal, muv2).rgb * 2.0 - 1.0) * 0.5 + 0.5;
		mud_r = mix(texture(mud_rough, muv1).r, texture(mud_rough, muv2).r, 0.42);
	}

	if (steep > 0.01) {
		vec2 uv_x = vec2(v_world_pos.z, v_world_pos.y) / 0.60;
		vec2 uv_z = vec2(v_world_pos.x, v_world_pos.y) / 0.60;
		vec2 nw = abs(n_land_world.xz);
		nw = nw / max(nw.x + nw.y, 0.0001);
		if (snow_w > 0.01) {
			float w_snow = dot(texture(snow_albedo, uv_x).rgb, vec3(1.0 / 3.0)) * nw.x + dot(texture(snow_albedo, uv_z).rgb, vec3(1.0 / 3.0)) * nw.y;
			vec3 w_snrm = texture(snow_normal, uv_x).rgb * nw.x + texture(snow_normal, uv_z).rgb * nw.y;
			snow_photo = mix(snow_photo, w_snow, steep);
			snow_nrm = mix(snow_nrm, w_snrm, steep);
		}
		if (mud_w > 0.01 || gravel_w > 0.01) {
			vec3 w_mcol = texture(mud_albedo, uv_x).rgb * nw.x + texture(mud_albedo, uv_z).rgb * nw.y;
			vec3 w_mnrm = texture(mud_normal, uv_x).rgb * nw.x + texture(mud_normal, uv_z).rgb * nw.y;
			mud_tex_col = mix(mud_tex_col, w_mcol, steep);
			mud_nrm = mix(mud_nrm, w_mnrm, steep);
		}
	}

	float track = smoothstep(0.06, 0.68, max(trench, raw_compaction * 0.75)) * 0.92;
	float rim_mask = clamp(rim * 1.42, 0.0, 1.0);

	// 1) Pure Alpine Snow Layer + bright displaced berms + deep glacial-blue cavity self-shadow + mud-tracked stain
	vec3 snow_lit = mix(snow_color, rim_color * 1.05, rim_mask * 0.68) * (0.84 + 0.16 * snow_photo);
	float snow_crevice = (0.80 + 0.28 * clod_crust(p)) * (1.0 - 0.18 * smoothstep(0.58, 0.96, raw_compaction));
	snow_lit = mix(snow_lit, trodden_color * snow_crevice, max(track * 0.62, steep * track * 0.68) * snow_w);
	snow_lit = mix(snow_lit, shaded_color * 0.80, (1.0 - cavity_vis) * 0.88);
	float litter = smoothstep(0.80, 0.92, value_noise(p * 5.0)) * canopy;
	snow_lit = mix(snow_lit, shaded_color, canopy * 0.44) * (1.0 - litter * 0.36);
	float mud_track_w = clamp(mud_stain * 1.65 * (0.58 + 0.42 * clod_crust(p)), 0.0, 1.0) * smoothstep(0.015, 0.12, max(trench, raw_compaction)) * snow_w;
	snow_lit = mix(snow_lit, mud_tex_col * 0.44, mud_track_w * 0.90);
	float snow_rough_f = mix(mix(snow_r, 0.60, track), 0.30, mud_track_w * 0.75);

	// 2) Rich Earthy Brown Wet Mud + Tire Ruts + Smooth Beer-Lambert Turbid Puddles
	float puddle_ok = step(0.32, b.b) * (1.0 - smoothstep(0.24, 0.52, snow_w));
	float bank_fp = clamp(max(fp_res.x, raw_compaction * 0.82) * smoothstep(water_level - 0.016, water_level - 0.002, v_base_depth), 0.0, 1.0);
	float mud_edge_h = (texture(mud_disp, muv1).r - 0.5) * 0.006;
	float water_depth = (water_level - (mix(v_surf_y_raw, v_base_depth, bank_fp) + mud_edge_h)) * puddle_ok;
	float is_water = smoothstep(-0.0025, 0.0080, water_depth) * puddle_ok * (1.0 - bank_fp * 0.96);
	float wet_shore = (1.0 - smoothstep(0.0, 0.16, max(0.0, -water_depth))) * puddle_ok;
	float wetness = clamp(max(max(wet_shore, rut_mask * 0.88), track * 0.68), 0.0, 1.0);

	float turf = clamp((grass_w - 0.14) * 1.45, 0.0, 1.0) * (1.0 - wet_shore) * (1.0 - rut_mask * 0.85) * (1.0 - track * 0.70);
	vec3 turf_col = mix(vec3(0.085, 0.072, 0.028), vec3(0.15, 0.125, 0.048), value_noise(p * 14.0));
	// Lift shaded wet-mud floor so mud under spruce canopy retains readable clay color; bright warm sunlit rims
	vec3 mud_lit = mud_tex_col * mix(0.98, 0.50, wetness) * mix(1.0, 0.84, max(track, rut_mask) * 0.42);
	mud_lit = mix(mud_lit, mud_tex_col * 1.06, rim_mask * (1.0 - wet_shore) * 0.42);
	mud_lit *= mix(0.62, 1.0, cavity_vis);
	mud_lit = mix(mud_lit, turf_col, turf * 0.72);
	float mud_rough_f = clamp(mix(mix(0.84, mud_r, 0.65), 0.18, wetness), 0.14, 0.94);
	mud_rough_f = mix(mud_rough_f, 0.92, turf * 0.82);

	// 3) Wet Icy-Brown Thaw Slush Transition Layer (only sample when inside snow-mud border!)
	vec3 slush_col = mud_tex_col * 0.52;
	if (slush_w > 0.005) {
		vec2 duv1 = p / 1.25;
		vec2 duv2 = mat2(vec2(0.6, -0.8), vec2(0.8, 0.6)) * p / 2.6;
		vec3 dirty_raw = mix(texture(dirty_snow_albedo, duv1).rgb, texture(dirty_snow_albedo, duv2).rgb, 0.45);
		slush_col = pow(max(dirty_raw, vec3(0.001)), vec3(1.12)) * vec3(0.68, 0.67, 0.66);
		float slush_wet = smoothstep(0.15, 0.75, 1.0 - slush_clump) * (0.45 + 0.55 * mud_w);
		slush_col = mix(slush_col, mud_tex_col * 0.52, clamp(0.28 + mud_w * 0.44 + slush_wet * 0.36, 0.0, 0.82));
	}

	// 4) Worked Logging Yard: Damp Earthy Soil + Seamless Woodchips (only evaluated where gravel_w > 0!)
	vec3 gravel_col = mud_tex_col * 0.72;
	vec3 gravel_nrm = mud_nrm;
	float gravel_rough_f = 0.88;
	if (gravel_w > 0.005) {
		float macro_yard = value_noise(p * 0.16) * 0.55 + value_noise(p * 0.45 + vec2(19.2, 7.4)) * 0.45;
		float pebble_n = voronoi_crust(p * 14.0) * 0.55 + voronoi_crust(p * 28.0) * 0.45;
		float shed_near = 1.0 - smoothstep(3.0, 10.5, length(p - vec2(20.5, 15.0)));
		float dock_near = 1.0 - smoothstep(2.5, 8.5, length(p - vec2(8.0, 17.0)));
		float fine_chip = value_noise(p * 14.0) * 0.55 + value_noise(p * 32.0) * 0.45;
		vec2 buv1 = p / 1.85;
		vec2 buv2 = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * p / 3.9;
		vec3 bark_col = mix(texture(bark_albedo, buv1).rgb, texture(bark_albedo, buv2).rgb, 0.45);
		vec3 gravel_earth = mix(mud_tex_col * vec3(0.88, 0.80, 0.70), vec3(0.11, 0.09, 0.065), 0.42);
		gravel_earth *= mix(0.82, 1.10, macro_yard) * mix(0.86, 1.12, pebble_n);
		vec3 sawdust_mix = bark_col * vec3(0.88, 0.82, 0.74);
		float chip_w = clamp(0.18 + max(shed_near * 0.45, dock_near * 0.34) + (fine_chip - 0.5) * 0.24, 0.08, 0.72);
		gravel_col = mix(gravel_earth, sawdust_mix, chip_w) * (1.0 - canopy * 0.16);
		gravel_nrm = mix(mud_nrm, texture(bark_normal, buv1).rgb, chip_w * 0.75);
		gravel_rough_f = mix(0.92, mix(0.82, texture(bark_rough, buv1).r, 0.65), chip_w) * mix(0.92, 1.04, macro_yard);
	}

	// Blend all terrain surface weights cleanly
	float land_sum = max(snow_w + mud_w + gravel_w, 0.001);
	vec3 land_col = (snow_lit * snow_w + mud_lit * mud_w + gravel_col * gravel_w) / land_sum;
	land_col = mix(land_col, slush_col, slush_w * 0.88);

	float land_rough = (snow_rough_f * snow_w + mud_rough_f * mud_w + gravel_rough_f * gravel_w) / land_sum;
	land_rough = mix(land_rough, mix(0.16, 0.44, slush_clump), slush_w * 0.85);

	float land_spec = mix(0.36, 0.54, wetness * mud_w + slush_w * 0.45 + rim_mask * 0.14);
	land_spec = mix(land_spec, 0.24, gravel_w * (1.0 - mud_w));

	vec3 land_nrm = normalize(mix(mix(mud_nrm, snow_nrm, snow_w / max(snow_w + mud_w, 0.001)), gravel_nrm, gravel_w * 0.80));
	float nrm_depth = mix(mix(1.22 - wetness * 0.24, 1.55, snow_w), 1.45, gravel_w);

	// Vibram bootprint lug shading: flatten coarse mud bumps inside sole so Vibram chevron lugs read razor-sharp!
	float sole_mask = fp_res.x;
	float sole_lug = fp_res.y;
	float sole_vis = fp_res.z;
	nrm_depth *= (1.0 - sole_mask * (1.0 - snow_w) * 0.72);
	float lug_press = sole_mask * smoothstep(0.35, 0.88, sole_lug);
	float deep_pool = sole_mask * smoothstep(0.80, 0.98, sole_lug);

	vec3 print_tint = mix(mud_tex_col * 0.52, trodden_color * 0.96, snow_w);
	print_tint = mix(print_tint, gravel_col * 0.72, gravel_w * 0.7);
	land_col = mix(land_col, print_tint, lug_press * (0.54 - gravel_w * 0.20));
	land_col *= mix(mix(0.62, 0.80, snow_w), 1.0, sole_vis);

	// Snow prints stay MATTE powdery (0.86 roughness); mud lugs stay crisp wet clay (0.24)
	float print_rough = mix(0.24, 0.86, snow_w);
	print_rough = mix(print_rough, 0.68, gravel_w);
	land_rough = mix(land_rough, print_rough, lug_press * 0.82);
	land_rough = mix(land_rough, mix(0.06, 0.80, snow_w), deep_pool * 0.60 * (1.0 - gravel_w));
	land_spec = mix(land_spec, mix(0.54, 0.26, snow_w), lug_press * (1.0 - gravel_w * 0.4));

	float land_ao = 1.0 - canopy * 0.18 - track * 0.14 - sole_mask * (0.06 + 0.12 * sole_lug);

	// Water seepage pooling strictly deep inside depressed wet mud boot cavities (no silver edge halo on trenches!)
	float fp_seep_noise = 0.72 + 0.28 * value_noise(p * 18.0);
	float fp_water_pool = smoothstep(0.50, 0.86, trench * fp_seep_noise) * (1.0 - rim_mask) * mud_w * (1.0 - snow_w * 0.85) * (1.0 - gravel_w * 0.85) * (0.45 + 0.55 * wetness);
	fp_water_pool = max(fp_water_pool, deep_pool * mud_w * (1.0 - snow_w * 0.85) * (1.0 - gravel_w * 0.85) * 0.80);

	// 2D Wave-Equation Ripple Normal (skipped on dry/snow pixels for GPU savings!)
	vec3 n_water_world = vec3(0.0, 1.0, 0.0);
	if (is_water > 0.01) {
		float step_r = 1.4 * ripple_world_size * ripple_texel_size;
		float rx1 = sample_ripple(p + vec2(step_r, 0.0));
		float rx0 = sample_ripple(p - vec2(step_r, 0.0));
		float rz1 = sample_ripple(p + vec2(0.0, step_r));
		float rz0 = sample_ripple(p - vec2(0.0, step_r));
		float breeze_x = cos(p.x * 12.5 + TIME * 1.4) * sin(p.y * 9.0 - TIME * 1.1) * 0.0022;
		float breeze_z = sin(p.y * 11.0 - TIME * 1.2) * cos(p.x * 9.5 + TIME * 1.5) * 0.0022;
		float r_dx = ((rx1 - rx0) / (2.0 * step_r)) * ripple_normal_strength * 0.052 + breeze_x;
		float r_dz = ((rz1 - rz0) / (2.0 * step_r)) * ripple_normal_strength * 0.052 + breeze_z;
		n_water_world = normalize(vec3(-r_dx, 1.0, -r_dz));
	} else if (fp_water_pool > 0.05) {
		float sx = (value_noise(p * 34.0 + vec2(0.2, 0.0)) - value_noise(p * 34.0)) * 0.12;
		float sz = (value_noise(p * 34.0 + vec2(0.0, 0.2)) - value_noise(p * 34.0)) * 0.12;
		n_water_world = normalize(vec3(-sx, 1.0, -sz));
	}

	// Smooth Beer-Lambert rainwater absorption over submerged mud + shimmering water-filled mud footprints
	float w_puddle = smoothstep(0.04, 0.78, is_water);
	float w_mask = max(w_puddle, fp_water_pool * 0.78);
	float eff_depth = max(water_depth, fp_water_pool * 0.022);
	float absorb = exp(-max(eff_depth, 0.0) * 76.0);
	vec3 water_col = mix(vec3(0.018, 0.016, 0.014), mud_lit * 0.48, absorb);
	vec3 final_n_world = normalize(mix(n_land_world, n_water_world, w_mask));

	NORMAL = normalize((VIEW_MATRIX * vec4(final_n_world, 0.0)).xyz);
	NORMAL_MAP = land_nrm;
	NORMAL_MAP_DEPTH = mix(nrm_depth, 0.04, w_mask);

	ALBEDO = mix(land_col, water_col, w_mask);
	ROUGHNESS = mix(land_rough, mix(0.055, 0.018, w_puddle), w_mask);
	SPECULAR = mix(land_spec, 0.66, w_mask);
	// Realistic damp-soil clearcoat outside puddles (never plastic wrap); glassy liquid clearcoat strictly on water
	CLEARCOAT = clamp(max(wetness * mud_w * (1.0 - turf * 0.85) * 0.36, max(slush_w * 0.32, w_mask * 0.92)), 0.0, 1.0);
	CLEARCOAT_ROUGHNESS = mix(0.24, 0.035, w_mask);
	AO = mix(land_ao, 1.0, w_mask);
	SSS_STRENGTH = sss_strength * snow_w * (1.0 - slush_w * 0.7) * (1.0 - track * 0.4) * (1.0 - is_water);
	BACKLIGHT = vec3(0.14, 0.20, 0.30) * rim_mask * snow_w * (1.0 - is_water);

	// Sun-aligned circular micro-facet ice crystal glitter on clean snow
	if (snow_w > 0.25 && is_water < 0.2) {
		vec3 half_vec = normalize(normalize(sun_dir) + v_world);
		vec2 sp_uv = p * 145.0;
		vec2 sp_cell = floor(sp_uv);
		vec2 sp_local = fract(sp_uv) - vec2(0.5);
		float sp_r1 = hash21(sp_cell);
		float sp_r2 = hash21(sp_cell + vec2(37.2, 91.7));
		float sp_dot = smoothstep(0.42, 0.06, length(sp_local - (vec2(sp_r1, sp_r2) - 0.5) * 0.35));
		vec3 facet_n = normalize(n_land_world + vec3(sp_r1 - 0.5, 0.35, sp_r2 - 0.5) * 0.9);
		float glint = pow(max(0.0, dot(facet_n, half_vec)), 48.0);
		float sparkle = step(0.92, sp_r1) * sp_dot * glint * sparkle_strength * snow_w * (1.0 - slush_w * 0.85) * (1.0 - track * 0.70) * (1.0 - canopy * 0.80);
		ALBEDO += vec3(0.95, 0.98, 1.0) * sparkle;
		ROUGHNESS = max(ROUGHNESS - sparkle * 0.55, 0.06);
	}
}
