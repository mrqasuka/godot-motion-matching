shader_type particles;
render_mode disable_velocity;

uniform vec3 reach = vec3(14.0, 7.0, 14.0);
uniform float fall = 0.9;
uniform vec3 wind_velocity = vec3(0.0);
uniform float drift = 1.0;
uniform float swirl = 0.5;
uniform vec2 flake_scale = vec2(0.6, 1.4);

float rand(uint n) {
	n = (n << 13u) ^ n;
	n = n * (n * n * 15731u + 789221u) + 1376312589u;
	return float(n & 0x7fffffffu) / float(0x7fffffff);
}

void start() {
	uint n = INDEX * 7919u + RANDOM_SEED * 104729u + NUMBER * 31u;
	if (RESTART_POSITION) {
		vec3 r = vec3(rand(n), rand(n + 1u), rand(n + 2u)) * 2.0 - 1.0;
		float s = mix(flake_scale.x, flake_scale.y, rand(n + 3u));
		TRANSFORM = mat4(vec4(s, 0, 0, 0), vec4(0, s, 0, 0), vec4(0, 0, s, 0),
			vec4(EMISSION_TRANSFORM[3].xyz + r * reach, 1.0));
		CUSTOM = vec4(0.0, 0.0, 0.0, rand(n + 4u));
	}
}

void process() {
	float seed = CUSTOM.w * 100.0;
	vec3 swirling = vec3(sin(TIME * 1.3 + seed), sin(TIME * 0.7 + seed * 1.7) * 0.4, cos(TIME * 1.1 + seed * 0.6)) * swirl;
	float weight = mix(0.75, 1.25, fract(seed * 3.1));
	VELOCITY = vec3(0.0, -fall * weight, 0.0) + wind_velocity * drift * mix(0.85, 1.15, CUSTOM.w) + swirling;
	vec3 centre = EMISSION_TRANSFORM[3].xyz;
	vec3 rel = TRANSFORM[3].xyz + VELOCITY * DELTA - centre;
	rel = mod(rel + reach, reach * 2.0) - reach;
	TRANSFORM[3].xyz = centre + rel;
	CUSTOM.xyz = VELOCITY;
}
