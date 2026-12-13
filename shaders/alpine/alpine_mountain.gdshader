shader_type spatial;

uniform sampler2D snow_albedo : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D snow_normal : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D rock_albedo : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D rock_normal : hint_normal, filter_linear_mipmap_anisotropic;

float hash21(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

float noise2(vec2 x) {
	vec2 i = floor(x);
	vec2 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash21(i), hash21(i + vec2(1.0, 0.0)), f.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), f.x), f.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	mat2 rot = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	for (int i = 0; i < 5; i++) {
		v += a * noise2(p);
		p = rot * p * 2.12 + vec2(17.1, 31.7);
		a *= 0.5;
	}
	return v;
}

float ridged_fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	mat2 rot = mat2(vec2(0.8, -0.6), vec2(0.6, 0.8));
	for (int i = 0; i < 4; i++) {
		v += a * (1.0 - abs(noise2(p) * 2.0 - 1.0));
		p = rot * p * 2.2 + vec2(9.4, 21.3);
		a *= 0.5;
	}
	return v;
}

void fragment() {
	vec3 wpos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float dist = length(wpos.xz);

	vec3 bw = pow(abs(wn), vec3(3.0));
	bw /= max(bw.x + bw.y + bw.z, 0.001);

	// Dual-scale rotated coordinates eliminate any repeating tiling from elevated overview
	vec2 uv_x = wpos.zy * 0.028;
	vec2 uv_y = wpos.xz * 0.022;
	vec2 uv_y2 = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * wpos.xz * 0.009;
	vec2 uv_z = wpos.xy * 0.028;

	float macro_n = fbm(wpos.xz * 0.015 + vec2(wpos.y * 0.012, 0.0));
	float strata = ridged_fbm(vec2(wpos.x * 0.04 + wpos.z * 0.04, wpos.y * 0.09));
	float crag = ridged_fbm(wpos.xz * 0.055 + vec2(wpos.y * 0.04, 0.0));

	vec3 granite_dark = vec3(0.16, 0.19, 0.23);
	vec3 granite_mid = vec3(0.32, 0.35, 0.39);
	vec3 rock_tex = (
		texture(rock_albedo, uv_x).rgb * bw.x +
		texture(rock_albedo, uv_y).rgb * bw.y +
		texture(rock_albedo, uv_z).rgb * bw.z
	);
	vec3 rock_col = mix(granite_dark, granite_mid, clamp(strata * 0.65 + crag * 0.35, 0.0, 1.0)) * (0.72 + 0.56 * rock_tex.r);

	// Dark evergreen forest skirt on foothills (y = 2..30 m)
	float lower_forest = (1.0 - smoothstep(10.0, 32.0, wpos.y + (macro_n - 0.5) * 12.0)) * smoothstep(2.5, 8.0, wpos.y);
	vec3 pine_slope = mix(vec3(0.08, 0.13, 0.11), vec3(0.24, 0.31, 0.28), crag);
	vec3 base_rock = mix(rock_col, pine_slope, lower_forest * 0.72);

	vec3 snow_tex = mix(texture(snow_albedo, uv_y * 2.5).rgb, texture(snow_albedo, uv_y2 * 2.5).rgb, 0.5);
	vec3 snow_col = snow_tex * vec3(0.95, 0.97, 1.0) * (0.90 + 0.16 * macro_n);

	// Expose steep craggy alpine granite cliff faces (wn.y < 0.72) while snow packs couloirs, ridges & valley floor
	float cliff_snow = smoothstep(0.64, 0.90, wn.y + (crag - 0.46) * 0.36);
	float valley_floor = 1.0 - smoothstep(2.0, 14.0, wpos.y + (macro_n - 0.5) * 4.5);
	float ridge_crest = smoothstep(42.0, 88.0, wpos.y) * smoothstep(0.56, 0.84, wn.y + (strata - 0.5) * 0.28);
	float snow_mask = clamp(max(max(cliff_snow, valley_floor), ridge_crest), 0.0, 1.0);

	vec3 col = mix(base_rock, snow_col, snow_mask);

	// Subtle cool alpine aerial perspective on far peaks so they sit back behind the pine forest naturally
	float aerial = smoothstep(160.0, 480.0, dist) * 0.42;
	vec3 haze_col = vec3(0.68, 0.78, 0.90);
	col = mix(col, haze_col, aerial);

	vec3 nrm = mix(
		texture(rock_normal, uv_x).rgb * bw.x + texture(rock_normal, uv_y).rgb * bw.y + texture(rock_normal, uv_z).rgb * bw.z,
		texture(snow_normal, uv_y * 2.5).rgb,
		snow_mask
	);

	ALBEDO = col;
	ROUGHNESS = mix(0.94, 0.84, snow_mask);
	SPECULAR = mix(0.22, 0.32, snow_mask);
	NORMAL_MAP = nrm;
	NORMAL_MAP_DEPTH = mix(1.35, 0.45, snow_mask);
}
