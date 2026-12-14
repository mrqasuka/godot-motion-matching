shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back;

// Crisp Option A material_overlay shader for soldier.glb.
// Leaves soldier.glb's original 4096x4096 StandardMaterial3D 100% untouched on surface_0.
// Uses bind-space vertex attributes baked once by CharacterWeathering:
//   UV2.x   = zone_u (0..1 climb distance inside anatomical zone)
//   UV2.y   = material_id / 4.0 (0=Boot, 0.25=Cloth Pants/Sleeves, 0.5=Waterproof Poncho, 0.75=Gloves, 1.0=Gear/Helmet)
//   COLOR   = (zone_a / 15.0, zone_b / 15.0, blend_ab, outsole_or_contact_boost)
//   CUSTOM0 = vec4(rest_pos.xyz, height_norm)   -> pose-locked 3-axis bind-space triplanar
//   CUSTOM1 = vec4(rest_normal.xyz, 0.0)        -> pose-locked bind-space normal & directional contact smear

uniform sampler2D splat_atlas : hint_default_black, filter_linear_mipmap_anisotropic, repeat_enable;

uniform sampler2D mud_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D mud_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D mud_rough : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;

uniform sampler2D snow_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D snow_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D snow_rough : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;

uniform vec4 zone_weather[16];
uniform vec4 zone_contact_dir[16];

uniform float ambient_snow_dust = 0.0;
uniform float global_dampness = 0.0;
uniform float weather_intensity = 1.0;

varying vec4 v_weather;
varying vec4 v_cdir;
varying vec4 v_pbr;      // x = wet_rough, y = wet_spec, z = absorbency, w = zone_u
varying vec4 v_mat_w;    // x = is_boot, y = is_poncho, z = is_gear, w = contact_boost
varying vec3 v_rest_pos;
varying vec3 v_rest_nrm;

vec4 tri_sample(sampler2D tex, vec2 uvx, vec2 uvy, vec2 uvz, vec3 w, float scale, vec2 off) {
	vec4 sx = (w.x > 0.015) ? texture(tex, uvx * scale + off) : vec4(0.0);
	vec4 sy = (w.y > 0.015) ? texture(tex, uvy * scale + off) : vec4(0.0);
	vec4 sz = (w.z > 0.015) ? texture(tex, uvz * scale + off) : vec4(0.0);
	return sx * w.x + sy * w.y + sz * w.z;
}

vec3 tri_grad(sampler2D nrm_tex, vec2 uvx, vec2 uvy, vec2 uvz, vec3 w, float scale) {
	vec3 g = vec3(0.0);
	if (w.x > 0.02) {
		vec3 tn = texture(nrm_tex, uvx * scale).rgb * 2.0 - 1.0;
		float nz = max(tn.z, 0.25);
		g += vec3(0.0, -tn.y / nz, -tn.x / nz) * w.x;
	}
	if (w.y > 0.02) {
		vec3 tn = texture(nrm_tex, uvy * scale).rgb * 2.0 - 1.0;
		float nz = max(tn.z, 0.25);
		g += vec3(-tn.x / nz, 0.0, -tn.y / nz) * w.y;
	}
	if (w.z > 0.02) {
		vec3 tn = texture(nrm_tex, uvz * scale).rgb * 2.0 - 1.0;
		float nz = max(tn.z, 0.25);
		g += vec3(-tn.x / nz, -tn.y / nz, 0.0) * w.z;
	}
	return g;
}

void vertex() {
	int za = clamp(int(round(COLOR.r * 15.0)), 0, 15);
	int zb = clamp(int(round(COLOR.g * 15.0)), 0, 15);
	float zblend = clamp(COLOR.b, 0.0, 1.0);
	float contact_boost = COLOR.a;

	vec4 w_v = mix(zone_weather[za], zone_weather[zb], zblend) * vec4(weather_intensity, weather_intensity, weather_intensity, 1.0);
	vec4 cd_v = mix(zone_contact_dir[za], zone_contact_dir[zb], zblend);

	float zone_u = clamp(UV2.x, 0.0, 1.0);
	float mat_id = floor(UV2.y * 4.0 + 0.5); // 0=Boot, 1=Cloth, 2=Poncho, 3=Glove, 4=Gear

	float wet_rough = 0.44;
	float wet_spec = 0.46;
	float absorbency = 0.85;
	float is_boot = 0.0;
	float is_poncho = 0.0;
	float is_gear = 0.0;

	if (mat_id < 0.5) {
		wet_rough = mix(0.42, 0.56, contact_boost);
		wet_spec = 0.38;
		absorbency = 0.24;
		is_boot = 1.0;
	} else if (mat_id < 1.5) {
		wet_rough = 0.56;
		wet_spec = 0.30;
		absorbency = 0.92;
	} else if (mat_id < 2.5) {
		wet_rough = 0.34;
		wet_spec = 0.44;
		absorbency = 0.16;
		is_poncho = 1.0;
	} else if (mat_id < 3.5) {
		wet_rough = 0.46;
		wet_spec = 0.36;
		absorbency = 0.58;
	} else {
		wet_rough = 0.50;
		wet_spec = 0.34;
		absorbency = 0.42;
		is_gear = 1.0;
	}

	v_weather = w_v;
	v_cdir = cd_v;
	v_pbr = vec4(wet_rough, wet_spec, absorbency, zone_u);
	v_mat_w = vec4(is_boot, is_poncho, is_gear, contact_boost);
	v_rest_pos = CUSTOM0.xyz;
	v_rest_nrm = normalize(length(CUSTOM1.xyz) > 0.001 ? CUSTOM1.xyz : NORMAL);
}

void fragment() {
	float mud_mass = clamp(v_weather.x, 0.0, 1.0);
	float snow_mass = clamp(v_weather.y, 0.0, 1.0);
	float wetness = clamp(max(v_weather.z, global_dampness), 0.0, 1.0);
	float mud_moist = clamp(v_weather.w, 0.0, 1.0);

	if (mud_mass < 0.008 && snow_mass < 0.008 && wetness < 0.008 && ambient_snow_dust < 0.008) {
		discard;
	}

	vec3 world_n = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vec3 rn = normalize(v_rest_nrm);
	vec3 p_m = v_rest_pos * 1.91;

	float wet_rough = v_pbr.x;
	float wet_spec = v_pbr.y;
	float absorbency = v_pbr.z;
	float zone_u = clamp(v_pbr.w, 0.0, 1.0);

	float is_boot = v_mat_w.x;
	float is_poncho = v_mat_w.y;
	float is_gear = v_mat_w.z;
	float contact_boost = v_mat_w.w;

	// True 3-axis bind-space triplanar weights & meter-scaled planes (vertical Y stays vertical on front/back & sides!)
	vec3 an = abs(rn);
	vec3 tri_w = pow(max(an, vec3(0.0001)), vec3(4.5));
	tri_w /= (tri_w.x + tri_w.y + tri_w.z);

	vec2 uv_x = vec2(p_m.z, p_m.y);
	vec2 uv_y = vec2(p_m.x, p_m.z);
	vec2 uv_z = vec2(p_m.x, p_m.y);

	// 1024x1024 crisp splatter-droplet & frost-crystal atlas (R=droplets/streaks, G=mud flakes/clods, B=frost crystals, A=weave breakup)
	vec4 atl_a = tri_sample(splat_atlas, uv_x, uv_y, uv_z, tri_w, 2.25, vec2(0.0));
	vec4 atl_b = tri_sample(splat_atlas, uv_x, uv_y, uv_z, tri_w, 3.85, vec2(0.37, 0.61));

	float splat_drops = max(atl_a.r, atl_b.r * 0.90);
	float mud_clods = max(atl_a.g * 0.85, atl_b.g * 0.72);
	float frost_crust = max(atl_a.b * 0.78, atl_b.b * 0.88);
	float weave_break = atl_a.a * 0.58 + atl_b.a * 0.42;

	// Directional contact smear (crouch-slides & ragdoll/Euphoria limb contacts)
	float dir_str = clamp(v_cdir.w, 0.0, 1.0);
	vec3 cdir_n = length(v_cdir.xyz) > 0.01 ? normalize(v_cdir.xyz) : vec3(0.0, -1.0, 0.0);
	float dir_align = smoothstep(-0.08, 0.62, dot(rn, cdir_n));
	float dir_patch = dir_align * dir_str;

	// 1) Razor-sharp mud caking + discrete upward calf/knee splatter droplets
	float mud_mask = 0.0;
	if (mud_mass > 0.008) {
		float mud_reach = mud_mass * mix(0.88, 0.54, is_gear) + contact_boost * mud_mass * 0.30;
		float mud_cake_zone = (1.0 - smoothstep(mud_reach - 0.14, mud_reach + 0.09, zone_u + (weave_break - 0.5) * 0.14)) * smoothstep(0.04, 0.22, mud_mass);
		float cake_val = mud_clods * (0.44 + 0.62 * mud_cake_zone) + contact_boost * mud_cake_zone * 0.36;
		float mud_cake_mask = smoothstep(0.49, 0.55, cake_val) * smoothstep(0.04, 0.18, mud_mass);

		// Discrete mud splatter droplets & vertical streaks climbing shins, knees, thighs & lower hem
		float splat_reach = mud_reach * 1.15 + 0.26;
		float splat_zone = (1.0 - smoothstep(mud_reach * 0.45, splat_reach, zone_u)) * smoothstep(0.06, 0.38, mud_mass);
		float splat_val = splat_drops * (0.52 + 0.64 * splat_zone);
		float mud_splat_mask = smoothstep(0.44, 0.51, splat_val) * smoothstep(0.06, 0.30, mud_mass);

		float mud_dir_mask = smoothstep(0.36, 0.44, mud_clods * (0.50 + 0.62 * dir_patch)) * dir_patch * smoothstep(0.04, 0.22, mud_mass);

		mud_cake_mask *= mix(1.0, 0.35, is_poncho);
		mud_mask = clamp(max(max(mud_cake_mask, mud_splat_mask), mud_dir_mask), 0.0, 1.0);
	}

	// 2) Crisp granular frost crystals & packed snow crust ridges (complementing 3D physical SnowClumps)
	float snow_mask = 0.0;
	float snow_halo = 0.0;
	if (snow_mass > 0.008 || ambient_snow_dust > 0.008) {
		float snow_reach = snow_mass * mix(0.76, 0.78, is_boot) + contact_boost * snow_mass * 0.34;
		float snow_zone = (1.0 - smoothstep(snow_reach - 0.13, snow_reach + 0.09, zone_u + (weave_break - 0.5) * 0.14)) * smoothstep(0.04, 0.20, snow_mass);
		float ledge_hold = clamp(0.32 + contact_boost * 0.58 + max(rn.y, 0.0) * 0.44 + (1.0 - zone_u) * 0.24, 0.0, 1.0);
		// Combine granular frost crystals with crisp packed crust patches along boot toe/welt/heel & cuff ridges
		float pack_patch = max(frost_crust, mud_clods * (is_boot * 0.86 + (1.0 - zone_u) * 0.48));
		float frost_val = pack_patch * (0.36 + 0.70 * snow_zone * ledge_hold) + contact_boost * snow_zone * 0.22;
		float snow_contact_mask = smoothstep(0.43, 0.49, frost_val) * smoothstep(0.04, 0.18, snow_mass);

		float snow_dir_mask = smoothstep(0.36, 0.43, pack_patch * (0.52 + 0.58 * dir_patch)) * dir_patch * smoothstep(0.04, 0.22, snow_mass);

		float up_dust = smoothstep(0.52, 0.84, world_n.y + (weave_break - 0.5) * 0.16)
			* smoothstep(0.72, 1.28, p_m.y)
			* smoothstep(0.36, 0.44, frost_crust)
			* clamp(ambient_snow_dust * 1.45, 0.0, 1.0);

		snow_mask = clamp(max(max(snow_contact_mask, snow_dir_mask), up_dust), 0.0, 1.0) * (1.0 - mud_mask * 0.82);
		snow_halo = smoothstep(0.24, 0.42, frost_val) * (1.0 - snow_mask) * 0.72;
	}

	// 3) Clean wetness darkening (preserves 4K camo/stitches/laces crisply, zero chrome glare)
	float wet_reach = wetness * (1.05 + 0.22 * absorbency) + contact_boost * wetness * 0.22;
	float wet_climb = 1.0 - smoothstep(wet_reach - 0.14, wet_reach + 0.10, zone_u + (weave_break - 0.5) * 0.18);
	float wet_mask = clamp(max(max(wet_climb * smoothstep(0.02, 0.16, wetness), dir_patch * wetness * 1.1), snow_halo), 0.0, 1.0);

	float wet_darken = wet_mask * mix(mix(0.48, 0.16, is_poncho), 0.44, is_boot);
	float solid_cover = clamp(max(mud_mask, snow_mask), 0.0, 1.0);
	float out_alpha = clamp(max(wet_darken, solid_cover * 0.98), 0.0, 1.0);
	if (out_alpha < 0.008) {
		discard;
	}

	// ---- Scanned 2K Triplanar PBR Sampling (conditional by active masks) ----
	vec3 mud_col = vec3(0.08, 0.06, 0.04);
	float mud_r = 0.52;
	vec3 grad_bind = vec3(0.0);
	float bump_str = 0.0;

	if (mud_mask > 0.01) {
		float m_scale = 2.65;
		vec3 mud_tex = tri_sample(mud_albedo, uv_x, uv_y, uv_z, tri_w, m_scale, vec2(0.0)).rgb * vec3(1.10, 0.80, 0.55);
		float mud_rough_s = tri_sample(mud_rough, uv_x, uv_y, uv_z, tri_w, m_scale, vec2(0.0)).r;
		mud_col = mud_tex * mix(0.96, 0.42, mud_moist);
		mud_r = mix(clamp(mix(0.84, mud_rough_s, 0.65), 0.68, 0.95), clamp(mix(0.28, mud_rough_s * 0.55, 0.45), 0.24, 0.48), mud_moist);
		grad_bind += tri_grad(mud_normal, uv_x, uv_y, uv_z, tri_w, m_scale) * mud_mask;
		bump_str = max(bump_str, mud_mask * 0.72);
	}

	vec3 snow_col = vec3(0.92, 0.95, 0.99);
	float snow_r = 0.80;
	if (snow_mask > 0.01) {
		float s_scale = 2.90;
		vec3 snow_tex = tri_sample(snow_albedo, uv_x, uv_y, uv_z, tri_w, s_scale, vec2(0.0)).rgb;
		float snow_rough_s = tri_sample(snow_rough, uv_x, uv_y, uv_z, tri_w, s_scale, vec2(0.0)).r;
		float s_grain = smoothstep(0.28, 0.85, dot(snow_tex, vec3(0.3333)));
		snow_col = mix(vec3(0.79, 0.85, 0.93), vec3(0.96, 0.98, 1.0), 0.35 + 0.65 * s_grain);
		snow_r = clamp(mix(0.74, 0.88, snow_rough_s), 0.68, 0.92);
		grad_bind += tri_grad(snow_normal, uv_x, uv_y, uv_z, tri_w, s_scale) * snow_mask;
		bump_str = max(bump_str, snow_mask * 0.65);
	}

	// Tangentless Mikkelsen surface-gradient bump mapping in view space (immune to UV0 seam rotation!)
	if (bump_str > 0.02) {
		vec3 surf_grad = grad_bind - rn * dot(rn, grad_bind);
		vec3 v_n = normalize(NORMAL);
		vec3 v_dx = dFdx(VERTEX);
		vec3 v_dy = dFdy(VERTEX);
		vec3 r1 = cross(v_dy, v_n);
		vec3 r2 = cross(v_n, v_dx);
		float det = dot(v_dx, r1);
		if (abs(det) > 1e-8) {
			float d_bs_x = dot(surf_grad, dFdx(p_m));
			float d_bs_y = dot(surf_grad, dFdy(p_m));
			NORMAL = normalize(abs(det) * v_n - sign(det) * (d_bs_x * r1 + d_bs_y * r2) * bump_str);
		}
	}

	// Blend solid mud/frost with damp darkening tint cleanly
	float ms_sum = mud_mask + snow_mask;
	vec3 solid_col = (ms_sum > 0.001) ? mix(mud_col, snow_col, snow_mask / ms_sum) : vec3(0.015);
	float solid_r = (ms_sum > 0.001) ? mix(mud_r, snow_r, snow_mask / ms_sum) : wet_rough;
	float solid_spec = (ms_sum > 0.001) ? mix(mix(0.24, 0.46, mud_moist), 0.42, snow_mask / ms_sum) : wet_spec;

	vec3 wet_tint_col = vec3(0.012, 0.014, 0.017);
	float solid_w = clamp(solid_cover / max(out_alpha, 0.001), 0.0, 1.0);

	ALBEDO = mix(wet_tint_col, solid_col, solid_w);
	ROUGHNESS = clamp(mix(wet_rough, solid_r, solid_w), 0.22, 0.95);
	SPECULAR = clamp(mix(wet_spec, solid_spec, solid_w), 0.20, 0.54);
	CLEARCOAT = clamp(max(mud_mask * mud_moist * 0.16, is_poncho * wet_mask * 0.14) * (1.0 - snow_mask), 0.0, 0.20);
	CLEARCOAT_ROUGHNESS = 0.28;
	METALLIC = 0.0;
	SSS_STRENGTH = 0.24 * snow_mask;
	ALPHA = out_alpha;
}
