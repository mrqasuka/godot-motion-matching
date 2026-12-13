shader_type spatial;

uniform sampler2D bark_normal : hint_normal, filter_linear_mipmap_anisotropic;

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

void fragment() {
	// Per-log variation passed via COLOR.rgb (r=ring/pith seed, g=crack rotation seed, b=wood tone)
	float s_ring = COLOR.r;
	float s_crack = COLOR.g * 6.283185;
	float s_tone = COLOR.b;

	vec2 pith_off = vec2(sin(s_ring * 23.1), cos(s_ring * 37.7)) * 0.14;
	vec2 d = (UV - vec2(0.5)) * 2.0;
	float r_edge = length(d);
	vec2 dp = d - pith_off;
	float r = length(dp);
	float ang = atan(dp.y, dp.x);

	float wobble = (noise2(vec2(ang * 2.3 + s_ring * 11.0, r * 3.2 + s_crack)) - 0.5) * 0.11;
	float rr = r + wobble;

	// Unique annual growth rings per log
	float freq = mix(42.0, 74.0, s_ring);
	float rings = sin(rr * freq + s_ring * 12.0) * 0.5 + 0.5;
	float fine_rings = sin(rr * freq * 2.4 + s_crack) * 0.5 + 0.5;
	float ring_val = mix(rings, fine_rings, 0.28);

	// Varied heartwood / sapwood tone (fresh golden pine -> weathered amber/grey spruce)
	vec3 heart = mix(vec3(0.26, 0.16, 0.08), vec3(0.36, 0.22, 0.11), s_tone);
	vec3 sap = mix(vec3(0.46, 0.36, 0.23), vec3(0.62, 0.46, 0.28), s_tone);
	vec3 ring_dark = mix(vec3(0.16, 0.10, 0.05), vec3(0.24, 0.14, 0.07), s_tone);
	vec3 bark_rim = vec3(0.09, 0.07, 0.055);

	vec3 wood = mix(heart, sap, smoothstep(0.20, 0.76, rr));
	wood = mix(ring_dark, wood, 0.42 + 0.58 * ring_val);

	// Unique radial drying checks / heart splits per log
	float crack_a = abs(sin(ang * 2.0 + s_crack));
	float crack_b = abs(sin(ang * 3.0 - s_crack * 1.7 + 1.1));
	float crack_c = abs(sin(ang * 5.0 + s_ring * 19.0));
	float crack_min = min(crack_a, min(crack_b, crack_c * 1.4));
	float crack = (1.0 - smoothstep(0.0, 0.028, crack_min)) * (1.0 - smoothstep(0.45, 0.86, r_edge)) * smoothstep(0.03, 0.14, r);
	wood *= (1.0 - crack * 0.76);

	// Saw kerf subtle parallel streaks + outer bark collar
	float saw_mark = 0.94 + 0.06 * sin((d.x * cos(s_crack) + d.y * sin(s_crack)) * 75.0);
	wood *= saw_mark;

	float is_bark = smoothstep(0.84, 0.95, r_edge + wobble * 0.5);
	wood = mix(wood, bark_rim, is_bark);

	vec3 wpos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float grain_var = 0.86 + 0.26 * noise2(wpos.xy * 11.0 + wpos.zy * 11.0);

	ALBEDO = wood * grain_var;
	ROUGHNESS = mix(0.88, 0.95, is_bark);
	SPECULAR = 0.22;
	NORMAL_MAP = texture(bark_normal, UV * 3.0 + vec2(s_ring, s_tone)).rgb;
	NORMAL_MAP_DEPTH = mix(0.60, 1.35, is_bark);
	AO = 1.0 - crack * 0.62;
}
