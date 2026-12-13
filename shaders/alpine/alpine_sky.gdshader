shader_type sky;

uniform vec3 zenith_color : source_color = vec3(0.20, 0.40, 0.68);
uniform vec3 mid_sky_color : source_color = vec3(0.48, 0.63, 0.80);
uniform vec3 horizon_color : source_color = vec3(0.78, 0.81, 0.82);
uniform vec3 ground_color : source_color = vec3(0.38, 0.43, 0.48);
uniform vec3 sun_tint : source_color = vec3(1.0, 0.92, 0.80);
uniform float sky_energy = 0.88;
uniform float cloud_coverage = 0.44;
uniform float cloud_warmth = 0.22;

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
		p = rot * p * 2.08 + vec2(13.7, 29.1);
		a *= 0.5;
	}
	return v;
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	float y = dir.y;

	vec3 col;
	if (y >= 0.0) {
		float t_mid = smoothstep(0.0, 0.26, y);
		float t_top = smoothstep(0.20, 0.85, y);
		col = mix(horizon_color, mid_sky_color, t_mid);
		col = mix(col, zenith_color, t_top);
	} else {
		col = mix(horizon_color * 0.85, ground_color, smoothstep(0.0, -0.35, y));
	}

	if (y > 0.015) {
		vec2 cuv = dir.xz / (y + 0.18);
		vec2 w = vec2(fbm(cuv * 0.42 + vec2(1.7, 3.2)), fbm(cuv * 0.42 + vec2(8.3, 2.8)));
		float c1 = fbm(cuv * vec2(0.50, 1.15) + w * 0.80);
		float c2 = fbm(cuv * vec2(1.3, 2.5) - w * 0.50);
		float cloud = smoothstep(1.0 - cloud_coverage, 1.0 - cloud_coverage + 0.36, c1 * 0.72 + c2 * 0.28);
		float horizon_fade = smoothstep(0.015, 0.16, y) * (1.0 - smoothstep(0.75, 0.98, y) * 0.35);
		cloud *= horizon_fade;

		float sun_dot = max(dot(dir, LIGHT0_DIRECTION), 0.0);
		vec3 cloud_lit = mix(vec3(0.82, 0.85, 0.88), sun_tint * 0.98, cloud_warmth + pow(sun_dot, 4.0) * 0.35);
		vec3 cloud_shadow = mix(mid_sky_color * 0.86, vec3(0.62, 0.68, 0.76), 0.55);
		vec3 cloud_col = mix(cloud_shadow, cloud_lit, smoothstep(0.18, 0.76, c2 + pow(sun_dot, 2.0) * 0.30));
		col = mix(col, cloud_col, cloud * 0.72);
	}

	if (LIGHT0_ENABLED) {
		float cos_t = max(dot(dir, LIGHT0_DIRECTION), 0.0);
		float mie_wide = pow(cos_t, 6.0) * 0.13;
		float mie_tight = pow(cos_t, 52.0) * 0.28;
		float sun_core = smoothstep(0.99965, 0.99995, cos_t) * 2.0;
		col += sun_tint * (mie_wide + mie_tight + sun_core) * smoothstep(-0.04, 0.06, y);
	}

	COLOR = col * sky_energy;
}
