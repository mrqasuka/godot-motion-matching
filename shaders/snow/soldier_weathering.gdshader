shader_type spatial;

// Dynamic multi-zone 3D clumpy mud, snow, and wet clearcoat shader for soldier.glb (4096x4096 basecolor atlas).
// Uses bind-space vertex attributes baked once by CharacterWeathering:
//   UV2.x   = zone_u (0..1 climb distance inside anatomical zone)
//   UV2.y   = material_id / 4.0 (0=Boot, 0.25=Cloth Pants/Sleeves, 0.5=Waterproof Poncho, 0.75=Gloves, 1.0=Gear/Helmet)
//   COLOR   = (zone_a / 15.0, zone_b / 15.0, blend_ab, outsole_or_contact_boost)
//   CUSTOM0 = vec4(rest_pos.xyz, height_norm)   -> pose-locked 3D noise & 3D clump extrusion (zero swimming)
//   CUSTOM1 = vec4(rest_normal.xyz, 0.0)        -> bind-space directional ragdoll/slide smear

uniform sampler2D albedo_tex : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D mud_normal : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D snow_normal : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D fabric_normal : hint_normal, filter_linear_mipmap_anisotropic;

uniform vec4 zone_weather[16];
uniform vec4 zone_contact_dir[16];

uniform float ambient_snow_dust = 0.0;
uniform float global_dampness = 0.0;
uniform float weather_intensity = 1.0;

varying vec4 v_weather;
varying vec4 v_cdir;
varying vec4 v_pbr;      // x = base_rough, y = base_spec, z = absorbency, w = zone_u
varying vec4 v_mat_w;    // x = is_boot, y = is_poncho, z = is_gear, w = contact_boost
varying vec3 v_rest_pos;
varying vec3 v_rest_nrm;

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

float ridged3(vec3 x) {
	return 1.0 - abs(noise3(x) * 2.0 - 1.0);
}

// Fast 3D lumpy snow/mud cake field (pose-locked in bind space)
float clump_field3(vec3 rp) {
	float a = noise3(rp * 22.0);
	float b = noise3(rp * 48.0 + vec3(7.3, 2.1, 11.4));
	float c = ridged3(rp * 32.0 + vec3(1.7, 9.2, 4.5));
	return a * 0.48 + b * 0.30 + c * 0.22;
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

	float base_rough = 0.84;
	float base_spec = 0.28;
	float absorbency = 0.85;
	float is_boot = 0.0;
	float is_poncho = 0.0;
	float is_gear = 0.0;

	if (mat_id < 0.5) {
		base_rough = mix(0.46, 0.72, contact_boost);
		base_spec = mix(0.48, 0.34, contact_boost);
		absorbency = 0.16;
		is_boot = 1.0;
	} else if (mat_id < 1.5) {
		base_rough = 0.86;
		base_spec = 0.22;
		absorbency = 0.92;
	} else if (mat_id < 2.5) {
		base_rough = 0.48;
		base_spec = 0.52;
		absorbency = 0.14;
		is_poncho = 1.0;
	} else if (mat_id < 3.5) {
		base_rough = mix(0.72, 0.48, contact_boost);
		base_spec = 0.38;
		absorbency = 0.58;
	} else {
		base_rough = 0.74;
		base_spec = 0.32;
		absorbency = 0.42;
		is_gear = 1.0;
	}

	vec3 rp = CUSTOM0.xyz;
	vec3 rn = normalize(length(CUSTOM1.xyz) > 0.001 ? CUSTOM1.xyz : NORMAL);

	// Real 3D physical clump extrusion strictly on boots & lower cuffs (never pokes poncho flaps!)
	float snow_v = clamp(w_v.y, 0.0, 1.0);
	float mud_v = clamp(w_v.x, 0.0, 1.0);
	if ((snow_v > 0.08 || mud_v > 0.12) && (is_boot > 0.5 || (is_poncho < 0.5 && zone_u < 0.38))) {
		float cf = clump_field3(rp);
		float snow_reach_v = snow_v * mix(0.70, 0.72, is_boot) + contact_boost * snow_v * 0.30;
		float snow_zone_v = (1.0 - smoothstep(snow_reach_v - 0.14, snow_reach_v + 0.10, zone_u + (cf - 0.5) * 0.36)) * smoothstep(0.08, 0.30, snow_v);
		float snow_cake_v = snow_zone_v * smoothstep(0.42, 0.78, cf) * (0.45 + 0.55 * max(contact_boost, max(rn.y, 0.0)));

		float mud_reach_v = mud_v * 0.65 + contact_boost * mud_v * 0.25;
		float mud_zone_v = (1.0 - smoothstep(mud_reach_v - 0.12, mud_reach_v + 0.10, zone_u + (cf - 0.5) * 0.34)) * smoothstep(0.15, 0.45, mud_v);
		float mud_cake_v = mud_zone_v * smoothstep(0.50, 0.82, cf);

		float extrude = snow_cake_v * 0.0052 + mud_cake_v * 0.0014;
		VERTEX += NORMAL * extrude;
	}

	v_weather = w_v;
	v_cdir = cd_v;
	v_pbr = vec4(base_rough, base_spec, absorbency, zone_u);
	v_mat_w = vec4(is_boot, is_poncho, is_gear, contact_boost);
	v_rest_pos = rp;
	v_rest_nrm = rn;
}

void fragment() {
	vec3 world_n = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vec3 base_col = texture(albedo_tex, UV).rgb;

	float mud_mass = clamp(v_weather.x, 0.0, 1.0);
	float snow_mass = clamp(v_weather.y, 0.0, 1.0);
	float wetness = clamp(max(v_weather.z, global_dampness), 0.0, 1.0);
	float mud_moist = clamp(v_weather.w, 0.0, 1.0);

	float base_rough = v_pbr.x;
	float base_spec = v_pbr.y;
	float absorbency = v_pbr.z;
	float zone_u = clamp(v_pbr.w, 0.0, 1.0);

	float is_boot = v_mat_w.x;
	float is_poncho = v_mat_w.y;
	float is_gear = v_mat_w.z;
	float contact_boost = v_mat_w.w;

	// Pose-locked bind-space multi-scale clumping & discrete splatter droplets
	vec3 rp = v_rest_pos;
	vec3 rn = normalize(v_rest_nrm);
	float n_macro = noise3(rp * 16.0);
	float n_med = noise3(rp * 42.0 + vec3(5.3, 1.9, 8.7));
	float n_fine = noise3(rp * 94.0 + vec3(13.1, 29.4, 7.2));
	float cf = clump_field3(rp);
	float clod_n = n_macro * 0.46 + n_med * 0.34 + n_fine * 0.20;

	// Discrete high-contrast mud/slush splatter flecks spraying upward onto shins & knee pads
	float splat_a = noise3(vec3(rp.x * 62.0, rp.y * 26.0, rp.z * 62.0) + vec3(2.4, 7.1, 4.8));
	float splat_b = ridged3(rp * 84.0 + vec3(4.1, 1.3, 7.9));
	float splat_specks = smoothstep(0.68, 0.84, splat_a * 0.62 + splat_b * 0.38);

	// Directional contact smear (crouch-slides & ragdoll/Euphoria limb contacts)
	float dir_str = clamp(v_cdir.w, 0.0, 1.0);
	vec3 cdir_n = length(v_cdir.xyz) > 0.01 ? normalize(v_cdir.xyz) : vec3(0.0, -1.0, 0.0);
	float dir_align = smoothstep(-0.06, 0.68, dot(rn, cdir_n));
	float dir_patch = dir_align * dir_str * smoothstep(0.28, 0.66, cf);

	// 1) Wetness coverage (climbs higher via capillary wicking on porous cloth + damp melt-ring around snow)
	float wet_reach = wetness * (1.08 + 0.24 * absorbency) + contact_boost * wetness * 0.24;
	float wet_climb = 1.0 - smoothstep(wet_reach - 0.20, wet_reach + 0.16, zone_u + (n_macro - 0.5) * 0.26);
	float wet_mask = clamp(max(wet_climb * smoothstep(0.02, 0.18, wetness), dir_patch * wetness * 1.15), 0.0, 1.0);
	float drip_n = noise3(vec3(rp.x * 46.0, rp.y * 12.0, rp.z * 46.0));
	float poncho_bead = is_poncho * smoothstep(0.42, 0.78, drip_n) * wet_mask;

	// 2) Chunky glossy mud caking + crisp upward splatter flecks (preserves boot/fabric detail between clods!)
	float mud_reach = mud_mass * mix(0.88, 0.52, is_gear) + contact_boost * mud_mass * 0.28;
	float mud_zone = (1.0 - smoothstep(mud_reach - 0.14, mud_reach + 0.12, zone_u + (cf - 0.48) * 0.38)) * smoothstep(0.04, 0.22, mud_mass);
	// Thick glossy slurry sticks heavily on outsole/lower welt & forms crisp organic clumps higher up
	float mud_clump_edge = smoothstep(0.28, 0.64, cf * 0.80 + contact_boost * 0.35 + (1.0 - zone_u) * 0.22);
	float mud_splatter = splat_specks * (1.0 - smoothstep(mud_reach * 0.55, mud_reach + 0.44, zone_u)) * smoothstep(0.10, 0.50, mud_mass) * 0.90;
	float mud_dir = dir_patch * smoothstep(0.06, 0.30, mud_mass) * (0.68 + 0.32 * n_med);
	float mud_raw = clamp(max(max(mud_zone * mud_clump_edge, mud_splatter), mud_dir), 0.0, 1.0);
	// Slick waterproof poncho sheds thick clay cake (leaves subtle wet mud streaks instead)
	mud_raw *= mix(1.0, 0.45, is_poncho);
	// Keep mottled earth texture breaking through so knee rivets, seams & fabric folds never turn into smooth brown plastic
	float mud_grain = 0.72 + 0.36 * n_med + 0.20 * (n_fine - 0.5);
	float mud_mask = smoothstep(0.28, 0.72, mud_raw * mud_grain) * mix(0.84, 0.94, contact_boost);

	// 3) Crisp chunky 3D-extruded clinging snow cakes (with dark wet melt-halo on boot leather/cloth!)
	float boot_snow_reach = snow_mass * 0.72 + contact_boost * snow_mass * 0.38;
	float cloth_snow_reach = snow_mass * 0.78 + contact_boost * snow_mass * 0.24;
	float snow_reach = mix(cloth_snow_reach, boot_snow_reach, is_boot);

	float snow_zone = (1.0 - smoothstep(snow_reach - 0.14, snow_reach + 0.12, zone_u + (cf - 0.48) * 0.42)) * smoothstep(0.04, 0.22, snow_mass);
	// Sharp lumpy snow chunks clinging to welt, heel, toe creases & upward ledges — dark wet leather exposed between chunks!
	float ledge_hold = clamp(0.26 + contact_boost * 0.66 + max(rn.y, 0.0) * 0.42 + (1.0 - zone_u) * 0.28, 0.0, 1.0);
	float snow_chunks = smoothstep(0.36, 0.68, cf * 0.88 + n_fine * 0.18) * ledge_hold;
	float snow_dir = dir_patch * smoothstep(0.06, 0.28, snow_mass) * smoothstep(0.32, 0.66, cf);
	float snow_contact = clamp(max(snow_zone * (0.20 + 1.05 * snow_chunks), snow_dir * 0.95), 0.0, 1.0);

	// Ambient falling snowfall dusting on upward-facing helmet/shoulders/hood/backpack
	float up_dust = smoothstep(0.54, 0.88, world_n.y + (n_macro - 0.48) * 0.26)
		* smoothstep(0.38, 0.70, rp.y)
		* smoothstep(0.34, 0.70, cf)
		* ambient_snow_dust;
	float snow_raw = clamp(max(snow_contact, up_dust), 0.0, 1.0) * (1.0 - mud_mask * 0.78);
	// Crisp clumped snow edge (not soft airbrushed fog)
	float snow_mask = smoothstep(0.30, 0.62, snow_raw) * mix(0.90, 0.96, contact_boost);
	// Dark damp melt-halo right around clinging snow crusts
	float snow_melt_halo = smoothstep(0.14, 0.34, snow_raw) * (1.0 - snow_mask);
	wet_mask = clamp(max(wet_mask, snow_melt_halo * 0.75), 0.0, 1.0);

	// ---- PBR Shading Composition ----
	// Deep realistic wetness darkening on porous ripstop vs sleek oiled sheen on boots/poncho
	vec3 wet_col = mix(base_col, pow(max(base_col, vec3(0.001)), vec3(1.34)) * 0.46, wet_mask * absorbency);
	// Slightly darken wet leather too so contrast against bright white snow chunks pops like hero_intro_04!
	wet_col = mix(wet_col, wet_col * 0.68, wet_mask * is_boot);
	float out_rough = mix(base_rough, mix(0.14, 0.36, absorbency), wet_mask);
	out_rough = mix(out_rough, 0.08, poncho_bead * 0.65);
	float out_spec = mix(base_spec, 0.66, wet_mask);

	// Rich gritty earthy wet alpine soil -> matte dried silt crust (NEVER smooth shiny plastic!)
	float grit = 0.76 + 0.32 * n_macro + 0.26 * (n_med - 0.5) + 0.16 * (n_fine - 0.5);
	vec3 wet_mud_col = vec3(0.052, 0.036, 0.022) * grit;
	vec3 dry_mud_col = vec3(0.180, 0.142, 0.098) * grit;
	vec3 mud_col = mix(dry_mud_col, wet_mud_col, mud_moist);
	float mud_rough = clamp(mix(0.88, 0.38, mud_moist) + (0.5 - n_med) * 0.14, 0.28, 0.94);
	float mud_spec = mix(0.24, 0.50, mud_moist);

	vec3 col = mix(wet_col, mud_col, mud_mask);
	out_rough = mix(out_rough, mud_rough, mud_mask);
	out_spec = mix(out_spec, mud_spec, mud_mask);

	// Crisp chunky sunlit snow with cool ambient recess tint
	vec3 snow_col = mix(vec3(0.76, 0.82, 0.90), vec3(0.95, 0.97, 1.0), smoothstep(0.32, 0.78, cf));
	col = mix(col, snow_col, snow_mask);
	out_rough = mix(out_rough, 0.78, snow_mask);
	out_spec = mix(out_spec, 0.42, snow_mask);

	// Gritty pose-locked micro-bump on mud & snow (gives authentic earthy soil relief!)
	vec2 n_uv = vec2(rp.x + rp.z, rp.y) * 2.4;
	vec3 f_nrm = texture(fabric_normal, n_uv * 1.8).rgb;
	vec3 m_nrm = texture(mud_normal, n_uv * 1.45).rgb;
	vec3 s_nrm = texture(snow_normal, n_uv * 1.35).rgb;
	vec3 comb_nrm = mix(f_nrm, m_nrm, mud_mask);
	comb_nrm = mix(comb_nrm, s_nrm, snow_mask);

	// Subtle physically-based damp clearcoat sheen (never mirror car-paint lacquer!)
	float wet_clearcoat = clamp(
		max(mud_mask * mud_moist * 0.34,
		max(poncho_bead * 0.42,
			wet_mask * (1.0 - absorbency * 0.72) * 0.32)) * (1.0 - snow_mask),
		0.0, 0.45);
	float cc_rough = mix(0.28, 0.16, clamp(mud_moist * mud_mask + poncho_bead, 0.0, 1.0));

	ALBEDO = col;
	ROUGHNESS = clamp(out_rough, 0.14, 0.96);
	SPECULAR = clamp(out_spec, 0.18, 0.68);
	CLEARCOAT = wet_clearcoat;
	CLEARCOAT_ROUGHNESS = cc_rough;
	METALLIC = 0.0;
	NORMAL_MAP = comb_nrm;
	NORMAL_MAP_DEPTH = mix(mix(0.05, 0.56, mud_mask), 0.54, snow_mask);
	SSS_STRENGTH = 0.28 * snow_mask;
}
