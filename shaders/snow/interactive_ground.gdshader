shader_type spatial;

// Concentric LOD level: 2 = HeroPatch (6.25m @ ~2cm), 1 = MidPatch (20m @ ~7.8cm), 0 = Outer ForestGround
uniform int patch_level = 2;

// Player-following trail buffer (top-down XZ -> UV: +X -> +u, +Z -> +v)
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

// Forest snow heightfield (R = snow height, G = canopy shade 0..1) over base_rect = (x0, z0, size_x, size_z)
uniform sampler2D base_height : hint_default_black, filter_linear, repeat_disable;
uniform vec4 base_rect = vec4(0.0, 0.0, 0.0, 0.0);
uniform float road_half_width = 7.5;

// Poly Haven snow_02 + dirty trampled slush textures
uniform sampler2D snow_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D snow_normal : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D snow_rough : hint_roughness_gray, filter_linear_mipmap_anisotropic;
uniform sampler2D snow_disp : hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D dirty_snow_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform float snow_tile = 1.15;

// Imperfect 3D snow relief & deformation shaping
uniform float disp_amplitude = 0.026;
uniform float mound_amplitude = 0.032;
uniform float lump_amplitude = 0.022;
uniform float crust_strength = 0.016;
uniform float trench_depth = 0.14;
uniform float track_floor = 0.002;
uniform float rim_height = 0.048;
uniform float rim_power = 0.65;
uniform float rim_chunkiness = 0.92;
uniform float normal_strength = 2.8;

// Surface mode & shading (0 = Snow, 1 = Mud + Puddles future)
uniform int surface_mode = 0;
uniform vec3 sun_dir = vec3(0.92, 0.26, 0.28);
uniform vec3 snow_color : source_color = vec3(0.95, 0.97, 1.0);
uniform vec3 trodden_color : source_color = vec3(0.55, 0.66, 0.84);
uniform vec3 shaded_color : source_color = vec3(0.46, 0.58, 0.78);
uniform vec3 rim_color : source_color = vec3(0.99, 0.995, 1.0);
uniform float slush_max = 0.0;
uniform float sparkle_strength = 0.85;
uniform float sss_strength = 0.30;
uniform float puddle_level = 0.0;

varying vec3 v_world_pos;
varying float v_canopy;
varying float v_base_depth;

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

float lumps(vec2 p, float rough) {
	return value_noise(p * 0.9) * 0.55 + value_noise(p * 2.7) * 0.30 * rough + value_noise(p * 6.3) * 0.15 * rough;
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

float hero_fade(vec2 world_xz) {
	vec2 d = abs(world_xz - trail_center) / hero_world_size;
	float m = max(d.x, d.y);
	return 1.0 - smoothstep(0.36, 0.48, m);
}

vec2 base_at(vec2 world_xz) {
	if (base_rect.z <= 0.001 || base_rect.w <= 0.001) {
		return vec2(0.19, 0.0);
	}
	vec2 buv = clamp((world_xz - base_rect.xy) / base_rect.zw, vec2(0.0), vec2(1.0));
	return textureLod(base_height, buv, 0.0).rg;
}

// Seamless world-space snowdrifts, wind-carved sastrugi, and broken crust ledges (shared by ALL 3 LOD meshes).
float macro_snow_relief(vec2 p) {
	vec2 w_warp = vec2(value_noise(p * 0.35), value_noise(p * 0.35 + vec2(17.3, 8.1))) * 0.85;
	vec2 q_sast = vec2(p.x * 0.34 + p.y * 0.14, p.y * 0.52 - p.x * 0.11) + w_warp;
	float ridge = pow(clamp(ridged_noise(q_sast), 0.0, 1.0), 1.35);
	float sastrugi = (ridge * 0.68 + value_noise(q_sast * 1.4) * 0.32 - 0.50) * 1.75 * mound_amplitude;

	float med = (value_noise(p * 1.05 + w_warp * 0.5) * 0.62 + value_noise(p * 2.35 + vec2(31.7, 14.2)) * 0.38 - 0.5) * 2.0 * lump_amplitude;
	float slab = (voronoi_crust(p * 1.45 + w_warp * 0.4) - 0.35) * crust_strength * 0.75;
	return sastrugi + med + slab;
}

// High-frequency hero crust, scanned displacement, and wind-scoured micro pitting (HeroPatch only).
float hero_snow_detail(vec2 p) {
	float hf = hero_fade(p);
	if (hf <= 0.001) {
		return 0.0;
	}
	vec2 w_warp = vec2(value_noise(p * 0.35), value_noise(p * 0.35 + vec2(17.3, 8.1))) * 0.55;
	vec2 uv1 = p / snow_tile;
	vec2 uv2 = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * p / (snow_tile * 2.15);
	float d_photo = (textureLod(snow_disp, uv1, 0.0).r + textureLod(snow_disp, uv2, 0.0).r) * 0.5 - 0.5;
	float crust = (ridged_noise(p * 5.8 + w_warp) - 0.45) * 0.012;
	float pits = (1.0 - smoothstep(0.0, 0.45, voronoi_crust(p * 4.2))) * 0.009;
	return (d_photo * disp_amplitude + crust + pits) * hf;
}

float trail_height_at_world(vec2 p, float base_h) {
	// Keep outer displaced snow rim walls chunky/jagged while keeping interior boot welt silhouette crisp
	float raw_c = textureLod(trail_tex, clamp(world_to_trail_uv(p), vec2(0.0), vec2(1.0)), 0.0).b;
	float warp_damp = 1.0 - smoothstep(0.08, 0.55, raw_c) * 0.80;
	vec2 warp = (vec2(
		value_noise(p * 6.8 + vec2(11.3, 4.7)) - 0.5,
		value_noise(p * 6.8 + vec2(47.1, 29.4)) - 0.5
	) * 0.065 + vec2(
		value_noise(p * 17.5 + vec2(3.1, 8.9)) - 0.5,
		value_noise(p * 17.5 + vec2(19.2, 63.7)) - 0.5
	) * 0.026) * warp_damp;

	vec2 uv = world_to_trail_uv(p + warp);
	vec4 tr = textureLod(trail_tex, clamp(uv, vec2(0.0), vec2(1.0)), 0.0);
	float ef = edge_fade(uv);
	float trench = tr.r * ef;

	float rim_raw = pow(clamp(tr.g - tr.r * 0.72, 0.0, 1.0), rim_power) * ef;
	float rim = rim_raw * mix(1.0, clod_crust(p), rim_chunkiness);

	float crumb = (value_noise(p * 21.0) - 0.5) * 0.016 * trench;
	float sunk = mix(base_h, max(min(base_h, track_floor), base_h - trench_depth) + crumb, smoothstep(0.03, 0.78, trench));
	return (sunk - base_h) + rim * rim_height;
}

void vertex() {
	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float macro_y = macro_snow_relief(world.xz);
	if (patch_level >= 1) {
		vec2 b = base_at(world.xz);
		v_canopy = b.g;
		float base_h = b.r + macro_y + (patch_level == 2 ? hero_snow_detail(world.xz) : 0.0);
		v_base_depth = base_h;

		float delta_y = trail_height_at_world(world.xz, base_h);
		VERTEX.y = base_h + delta_y;

		if (patch_level == 1) {
			vec2 hrel = abs(world.xz - trail_center);
			float hm = max(hrel.x, hrel.y);
			float half_h = hero_world_size * 0.5;
			if (hm < half_h - 0.45) {
				VERTEX.y -= 1.0;
			} else if (hm < half_h - 0.02) {
				VERTEX.y -= 0.005 * (1.0 - smoothstep(half_h - 0.45, half_h - 0.02, hm));
			}
		}
		world.y = VERTEX.y;
	} else {
		float base_h = (base_rect.z > 0.001 && base_rect.w > 0.001) ? base_at(world.xz).r : VERTEX.y;
		v_canopy = (base_rect.z > 0.001 && base_rect.w > 0.001) ? base_at(world.xz).g : COLOR.r;
		VERTEX.y = base_h + macro_y;
		v_base_depth = VERTEX.y;
		vec2 rel = abs(world.xz - trail_center);
		float m = max(rel.x, rel.y);
		float half_t = trail_world_size * 0.5;
		if (m < half_t - 0.95) {
			VERTEX.y -= 1.0;
		} else if (m < half_t - 0.05) {
			VERTEX.y -= 0.008 * (1.0 - smoothstep(half_t - 0.95, half_t - 0.05, m));
		}
		world.y = VERTEX.y;
	}
	v_world_pos = world;
}

void fragment() {
	vec2 p = v_world_pos.xz;
	float edge = abs(p.x) - road_half_width;
	float on_road = 1.0 - smoothstep(-0.6, 0.4, edge + (value_noise(p * 0.8) - 0.5) * 0.8);
	float rough = mix(1.0, 0.72, on_road);

	// Fine sugar-snow grain relief
	vec2 e_lump = vec2(0.032, 0.0);
	float h = lumps(p, rough);
	vec2 slope = vec2(lumps(p + e_lump.xy, rough) - h, lumps(p + e_lump.yx, rough) - h) / e_lump.x;
	float grain_eps = 0.015;
	float g_x = value_noise((p + vec2(grain_eps, 0.0)) * 32.0) - value_noise((p - vec2(grain_eps, 0.0)) * 32.0);
	float g_z = value_noise((p + vec2(0.0, grain_eps)) * 32.0) - value_noise((p - vec2(0.0, grain_eps)) * 32.0);
	float dh_dx = slope.x * 0.05 + (g_x / (2.0 * grain_eps)) * 0.005;
	float dh_dz = slope.y * 0.05 + (g_z / (2.0 * grain_eps)) * 0.005;

	float canopy = v_canopy;
	float trench = 0.0;
	float rim = 0.0;
	float raw_compaction = 0.0;
	vec4 fp_res = vec4(0.0, 0.0, 1.0, 0.0);
	vec2 fp_slope = vec2(0.0);
	vec3 v_world = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);

	if (base_rect.z > 0.001 && base_rect.w > 0.001) {
		vec2 bh_step = vec2(0.25, 0.0);
		float bh_x1 = base_at(p + bh_step.xy).r;
		float bh_x0 = base_at(p - bh_step.xy).r;
		float bh_z1 = base_at(p + bh_step.yx).r;
		float bh_z0 = base_at(p - bh_step.yx).r;
		dh_dx += (bh_x1 - bh_x0) / (2.0 * bh_step.x);
		dh_dz += (bh_z1 - bh_z0) / (2.0 * bh_step.x);
		canopy = base_at(p).g;
	}

	// Seamless world-space macro snow relief slope across ALL 3 LOD meshes (Hero, Mid, and ForestGround).
	float macro_eps = (patch_level == 2) ? 0.032 : 0.08;
	dh_dx += (macro_snow_relief(p + vec2(macro_eps, 0.0)) - macro_snow_relief(p - vec2(macro_eps, 0.0))) / (2.0 * macro_eps);
	dh_dz += (macro_snow_relief(p + vec2(0.0, macro_eps)) - macro_snow_relief(p - vec2(0.0, macro_eps))) / (2.0 * macro_eps);

	if (patch_level >= 1) {
		if (patch_level == 2) {
			float he = 0.025;
			dh_dx += (hero_snow_detail(p + vec2(he, 0.0)) - hero_snow_detail(p - vec2(he, 0.0))) / (2.0 * he);
			dh_dz += (hero_snow_detail(p + vec2(0.0, he)) - hero_snow_detail(p - vec2(0.0, he))) / (2.0 * he);
		}
		vec2 uv = world_to_trail_uv(p);
		float ef = edge_fade(uv);
		if (ef > 0.001) {
			vec4 tr = texture(trail_tex, uv);
			trench = tr.r * ef;
			float rim_raw = pow(clamp(tr.g - tr.r * 0.72, 0.0, 1.0), rim_power) * ef;
			rim = rim_raw * mix(1.0, clod_crust(p), rim_chunkiness);
			raw_compaction = tr.b * ef;

			float step_w = 1.15 * trail_world_size * trail_texel_size;
			float h_x1 = trail_height_at_world(p + vec2(step_w, 0.0), v_base_depth);
			float h_x0 = trail_height_at_world(p - vec2(step_w, 0.0), v_base_depth);
			float h_z1 = trail_height_at_world(p + vec2(0.0, step_w), v_base_depth);
			float h_z0 = trail_height_at_world(p - vec2(0.0, step_w), v_base_depth);

			dh_dx += ((h_x1 - h_x0) / (2.0 * step_w)) * normal_strength;
			dh_dz += ((h_z1 - h_z0) / (2.0 * step_w)) * normal_strength;

			if (fp_count > 0) {
				fp_res = eval_footprints_pom(p, v_world, sun_dir, fp_slope);
				dh_dx += fp_slope.x * 1.45;
				dh_dz += fp_slope.y * 1.45;
			}
		}
	}

	vec3 n_world = normalize(vec3(-dh_dx, 1.0, -dh_dz));
	NORMAL = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);

	// Tight dual-scale PolyHaven snow_02 texture + triplanar side-wall projection on steep footprint walls
	vec2 uv1 = p / snow_tile;
	vec2 uv2 = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * p / (snow_tile * 2.15);
	float photo = dot(texture(snow_albedo, uv1).rgb + texture(snow_albedo, uv2).rgb, vec3(0.5 / 3.0));
	vec3 planar_norm = normalize(texture(snow_normal, uv1).rgb * 2.0 - 1.0 + texture(snow_normal, uv2).rgb * 2.0 - 1.0) * 0.5 + 0.5;

	float steep = smoothstep(0.22, 0.72, 1.0 - n_world.y);
	if (steep > 0.01) {
		vec2 uv_x = vec2(v_world_pos.z, v_world_pos.y) / 0.58;
		vec2 uv_z = vec2(v_world_pos.x, v_world_pos.y) / 0.58;
		vec2 nw = abs(n_world.xz);
		nw = nw / max(nw.x + nw.y, 0.0001);
		float wall_photo = dot(texture(snow_albedo, uv_x).rgb, vec3(1.0 / 3.0)) * nw.x
						 + dot(texture(snow_albedo, uv_z).rgb, vec3(1.0 / 3.0)) * nw.y;
		vec3 wall_norm = texture(snow_normal, uv_x).rgb * nw.x + texture(snow_normal, uv_z).rgb * nw.y;
		float gran_x = value_noise(uv_x * 18.0) - 0.5;
		float gran_z = value_noise(uv_z * 18.0) - 0.5;
		wall_norm = normalize(wall_norm * 2.0 - 1.0 + vec3(gran_x, gran_z, 0.0) * 0.55) * 0.5 + 0.5;
		photo = mix(photo, wall_photo, steep);
		planar_norm = mix(planar_norm, wall_norm, steep);
	}
	NORMAL_MAP = planar_norm;

	float track = smoothstep(0.08, 0.68, max(trench, raw_compaction * 0.75)) * 0.90;
	float rim_mask = clamp(rim * 1.45, 0.0, 1.0);
	float slush_mix = 0.0;
	if (slush_max > 0.001) {
		vec2 duv1 = p / 2.0;
		vec2 duv2 = mat2(vec2(0.6, -0.8), vec2(0.8, 0.6)) * p / 4.2;
		vec3 dirty_raw = mix(texture(dirty_snow_albedo, duv1).rgb, texture(dirty_snow_albedo, duv2).rgb, 0.45);
		vec3 dirty_col = pow(max(dirty_raw, vec3(0.001)), vec3(1.10)) * vec3(0.95, 0.98, 1.04);
		slush_mix = clamp(track * 0.40, 0.0, slush_max);
		NORMAL_MAP_DEPTH = mix(1.85, 1.45, slush_mix);
		vec3 base = mix(snow_color, rim_color, rim_mask * 0.55) * (0.88 + 0.18 * photo);
		base = mix(base, trodden_color, track * 0.58);
		base = mix(base, dirty_col * (0.85 + 0.20 * h), slush_mix);
		float litter = smoothstep(0.78, 0.91, value_noise(p * 5.0)) * canopy;
		base = mix(base, shaded_color, canopy * 0.45) * (1.0 - litter * 0.45);
		ALBEDO = base * (0.95 + 0.05 * h);
	} else {
		NORMAL_MAP_DEPTH = mix(1.95, 1.45, track * 0.35) + steep * 0.40;
		vec3 base = mix(snow_color, rim_color, rim_mask * 0.55) * (0.88 + 0.18 * photo);
		float crevice = (0.85 + 0.30 * clod_crust(p)) * (1.0 - 0.16 * smoothstep(0.62, 0.98, raw_compaction));
		base = mix(base, trodden_color * crevice, max(track * 0.58, steep * track * 0.65));
		float litter = smoothstep(0.80, 0.92, value_noise(p * 5.0)) * canopy;
		base = mix(base, shaded_color, canopy * 0.42) * (1.0 - litter * 0.42);
		ALBEDO = base * (0.96 + 0.04 * h);
	}

	float base_rough = texture(snow_rough, uv1).r;
	float sole_mask = fp_res.x;
	float sole_lug = fp_res.y;
	float sole_vis = fp_res.z;
	float lug_press = sole_mask * smoothstep(0.44, 0.92, sole_lug);

	ALBEDO = mix(ALBEDO, trodden_color * 0.84, lug_press * 0.55);
	ALBEDO *= mix(0.50, 1.0, sole_vis);

	ROUGHNESS = mix(mix(base_rough, 0.58, track), 0.34, slush_mix);
	ROUGHNESS = mix(ROUGHNESS, 0.34, lug_press * 0.72);
	SPECULAR = mix(0.45, 0.60, track * 0.4 + rim_mask * 0.25);
	SPECULAR = mix(SPECULAR, 0.70, lug_press);
	AO = 1.0 - canopy * 0.25 - track * 0.26 - sole_mask * (0.12 + 0.24 * sole_lug);
	SSS_STRENGTH = sss_strength * (1.0 - track * 0.40);
	BACKLIGHT = vec3(0.10, 0.16, 0.26) * rim_mask;

	// Sun-aligned circular micro-facet ice crystal glitter
	vec3 half_vec = normalize(normalize(sun_dir) + v_world);
	vec2 sp_uv = p * 145.0;
	vec2 sp_cell = floor(sp_uv);
	vec2 sp_local = fract(sp_uv) - vec2(0.5);
	float sp_r1 = hash21(sp_cell);
	float sp_r2 = hash21(sp_cell + vec2(37.2, 91.7));
	float sp_dot = smoothstep(0.42, 0.06, length(sp_local - (vec2(sp_r1, sp_r2) - 0.5) * 0.35));
	vec3 facet_n = normalize(n_world + vec3(sp_r1 - 0.5, 0.35, sp_r2 - 0.5) * 0.9);
	float glint = pow(max(0.0, dot(facet_n, half_vec)), 48.0);
	float sparkle = step(0.92, sp_r1) * sp_dot * glint * sparkle_strength * (1.0 - track * 0.70) * (1.0 - canopy * 0.80);
	ALBEDO += vec3(0.95, 0.98, 1.0) * sparkle;
	ROUGHNESS = max(ROUGHNESS - sparkle * 0.55, 0.06);
}
