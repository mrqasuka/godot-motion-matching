shader_type spatial;
render_mode cull_back;

// Physical 3D clinging snow slab & mud clod shader (MultiMeshInstance3D).
// INSTANCE_CUSTOM:
//   r = per-socket deterministic seed (0..1)
//   g = growth scale factor (0..1)
//   b = mud moisture (0..1) OR snow slush stain (0..1)
//   a = material tint / grit variation

uniform int clump_type = 0; // 0 = Snow Chunk, 1 = Mud Clod

uniform sampler2D snow_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D snow_normal : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D snow_rough : hint_default_white, filter_linear_mipmap_anisotropic;

uniform sampler2D mud_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D mud_normal : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D mud_rough : hint_default_white, filter_linear_mipmap_anisotropic;

varying vec4 v_custom;
varying vec3 v_local_pos;
varying vec3 v_local_nrm;

float hash11(float p) {
	p = fract(p * 0.1031);
	p *= p + 33.33;
	p *= p + p;
	return fract(p);
}

void vertex() {
	v_custom = INSTANCE_CUSTOM;
	float seed = v_custom.r;
	float growth = clamp(v_custom.g, 0.0, 1.0);

	// Unique per-chunk angular silhouette sculpting so all ~230 MultiMesh chunks read distinctly
	float p1 = hash11(seed * 91.7 + 1.3) * 6.28318;
	float p2 = hash11(seed * 173.3 + 4.9) * 6.28318;
	float p3 = hash11(seed * 251.1 + 9.2) * 6.28318;

	vec3 n = normalize(NORMAL);
	vec3 pos = VERTEX;

	// Gentle per-chunk organic undulation without spiky star horns
	float f1 = sin(pos.x * 115.0 + p1) * cos(pos.z * 105.0 + p2);
	float f2 = sin(pos.y * 130.0 + pos.x * 85.0 + p3);
	float disp = (f1 * 0.18 + f2 * 0.12) * (0.45 + 0.55 * growth);
	pos += n * (disp * 0.0016);

	if (clump_type == 1) {
		pos.y *= mix(0.88, 0.76, v_custom.b * 0.4);
	}

	VERTEX = pos;
	v_local_pos = pos;
	v_local_nrm = n;
}

void fragment() {
	float seed = v_custom.r;
	float moist_or_slush = clamp(v_custom.b, 0.0, 1.0);
	float tint_var = v_custom.a;

	// Scanned 2K triplanar-style UV in chunk local coordinates with per-socket offset so adjacent clumps never repeat
	vec2 uv_off = vec2(hash11(seed * 57.1), hash11(seed * 113.7)) * 3.7;
	vec3 an = abs(normalize(v_local_nrm));
	vec2 tri_uv;
	if (an.y >= an.x && an.y >= an.z) {
		tri_uv = v_local_pos.xz;
	} else if (an.x >= an.z) {
		tri_uv = v_local_pos.zy;
	} else {
		tri_uv = v_local_pos.xy;
	}
	vec2 suv = tri_uv * 11.0 + uv_off;

	if (clump_type == 0) {
		// Real 2K Poly Haven snow_02 grain + normal + roughness (remapped cleanly so dark crevices stay subtle)
		float snow_photo = dot(texture(snow_albedo, suv).rgb, vec3(0.3333));
		float grain = smoothstep(0.28, 0.85, snow_photo);
		vec3 pure_snow = mix(vec3(0.74, 0.81, 0.91), vec3(0.96, 0.98, 1.0), 0.28 + 0.72 * grain);
		pure_snow *= (0.94 + 0.08 * tint_var);

		// Optional slushy soil staining when trampling mixed snow + mud borders
		vec3 slush_mud = texture(mud_albedo, suv * 0.95).rgb * vec3(1.10, 0.80, 0.55) * 0.52;
		vec3 col = mix(pure_snow, slush_mud, moist_or_slush * 0.62);

		float snow_r = texture(snow_rough, suv).r;
		ALBEDO = col;
		ROUGHNESS = clamp(mix(mix(0.74, 0.88, snow_r), 0.38, moist_or_slush * 0.65), 0.25, 0.94);
		SPECULAR = mix(0.42, 0.50, moist_or_slush * 0.5);
		METALLIC = 0.0;
		NORMAL_MAP = texture(snow_normal, suv).rgb;
		NORMAL_MAP_DEPTH = 1.65;
		SSS_STRENGTH = 0.28 * (1.0 - moist_or_slush * 0.75);
	} else {
		// Real 2K Poly Haven brown_mud_02 albedo + normal + roughness matching AlpineGround
		vec3 mud_tex = texture(mud_albedo, suv * 1.15).rgb * vec3(1.10, 0.80, 0.55);
		// Wet dark clay -> lighter dry crusty soil
		vec3 dry_mud = mud_tex * (0.92 + 0.16 * tint_var);
		vec3 wet_mud = mud_tex * (0.42 + 0.08 * tint_var);
		vec3 col = mix(dry_mud, wet_mud, moist_or_slush);

		float mud_r = texture(mud_rough, suv * 1.15).r;
		float out_r = mix(clamp(mix(0.82, mud_r, 0.65), 0.68, 0.96), clamp(mix(0.28, mud_r * 0.55, 0.45), 0.22, 0.48), moist_or_slush);

		ALBEDO = col;
		ROUGHNESS = out_r;
		SPECULAR = mix(0.24, 0.48, moist_or_slush);
		CLEARCOAT = moist_or_slush * 0.16;
		CLEARCOAT_ROUGHNESS = 0.26;
		METALLIC = 0.0;
		NORMAL_MAP = texture(mud_normal, suv * 1.15).rgb;
		NORMAL_MAP_DEPTH = 1.25;
	}
}
