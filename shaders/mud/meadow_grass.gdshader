shader_type spatial;
render_mode cull_disabled;

uniform vec3 player_pos = vec3(0.0, -50.0, 0.0);
uniform float wind_speed = 1.85;
uniform float wind_strength = 0.075;

varying float v_tip;
varying float v_seed;
varying float v_dry;
varying float v_ao;

void vertex() {
	v_tip = clamp(UV.y, 0.0, 1.0);
	v_seed = INSTANCE_CUSTOM.r;
	v_dry = COLOR.r;
	v_ao = COLOR.b;

	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float sway_phase = world.x * 1.55 + world.z * 1.15 + TIME * wind_speed + v_seed * 6.28;
	float gust = sin(world.x * 0.35 - TIME * 0.9 + world.z * 0.25) * 0.5 + 0.5;
	float flex = pow(v_tip, 1.65);

	float wx = (sin(sway_phase) * 0.65 + cos(sway_phase * 2.1) * 0.25) * wind_strength * (0.65 + 0.7 * gust) * flex;
	float wz = cos(sway_phase * 0.85) * wind_strength * 0.55 * (0.65 + 0.7 * gust) * flex;

	// Part grass blades organically outward from player's boots/legs
	vec2 to_blade = world.xz - player_pos.xz;
	float dist = length(to_blade);
	float push = (1.0 - smoothstep(0.16, 0.68, dist)) * smoothstep(-0.3, 0.4, player_pos.y + 0.8 - world.y);
	vec2 push_dir = (dist > 0.001) ? (to_blade / dist) : vec2(1.0, 0.0);

	vec3 world_offset = vec3(wx + push_dir.x * push * 0.26 * flex, -push * 0.12 * flex, wz + push_dir.y * push * 0.26 * flex);
	vec3 world_displaced = world + world_offset;
	VERTEX = (inverse(MODEL_MATRIX) * vec4(world_displaced, 1.0)).xyz;
}

void fragment() {
	vec3 root_col = vec3(0.032, 0.045, 0.014);
	vec3 green_mid = mix(vec3(0.095, 0.145, 0.040), vec3(0.165, 0.185, 0.062), v_seed);
	vec3 dry_mid = mix(vec3(0.24, 0.21, 0.085), vec3(0.32, 0.26, 0.105), fract(v_seed * 2.3));
	vec3 mid_col = mix(green_mid, dry_mid, v_dry * 0.80);

	vec3 tip_green = vec3(0.24, 0.27, 0.095);
	vec3 tip_straw = vec3(0.42, 0.34, 0.135);
	vec3 tip_col = mix(tip_green, tip_straw, clamp(v_dry * 0.75 + 0.25, 0.0, 1.0));

	vec3 col = mix(root_col, mid_col, smoothstep(0.0, 0.52, v_tip));
	col = mix(col, tip_col, smoothstep(0.46, 0.98, v_tip));
	col *= 0.92 + 0.12 * sin(UV.x * 18.0);

	ALBEDO = col;
	ROUGHNESS = mix(0.68, 0.42, v_tip);
	SPECULAR = 0.46;
	AO = mix(0.16, 1.0, smoothstep(0.0, 0.55, v_tip)) * v_ao;
	BACKLIGHT = mix(vec3(0.22, 0.28, 0.07), vec3(0.46, 0.35, 0.11), v_dry) * smoothstep(0.18, 0.95, v_tip);
}
