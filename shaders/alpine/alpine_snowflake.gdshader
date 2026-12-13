shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;

uniform vec4 flake : source_color = vec4(0.96, 0.97, 1.0, 0.52);
uniform float opacity = 0.45;
uniform float streak = 0.42;
uniform float streak_max = 3.2;
uniform vec2 near_fade = vec2(1.4, 3.2);

varying float thin;
varying float depth;
varying float sheltered;

void vertex() {
	vec3 wpos = MODEL_MATRIX[3].xyz;

	// Clip snow particles inside the roofed Logging Shed (20.5, 15.0, rot -0.22)
	vec2 rs = wpos.xz - vec2(20.5, 15.0);
	float cs = cos(0.22);
	float ss = sin(0.22);
	vec2 shed_local = vec2(rs.x * cs - rs.y * ss, rs.x * ss + rs.y * cs);
	bool in_shed = (abs(shed_local.x) < 5.6 && abs(shed_local.y) < 3.8 && wpos.y < 4.75);

	// Clip snow particles under the Lookout Tower roof (-18.5, -10.5, rot 0.68)
	vec2 rt = wpos.xz - vec2(-18.5, -10.5);
	float ct = cos(-0.68);
	float st = sin(-0.68);
	vec2 tower_local = vec2(rt.x * ct - rt.y * st, rt.x * st + rt.y * ct);
	bool in_tower = (abs(tower_local.x) < 2.95 && abs(tower_local.y) < 2.95 && wpos.y < 5.55);

	sheltered = (in_shed || in_tower) ? 1.0 : 0.0;

	mat4 face = mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	face = face * mat4(
		vec4(length(MODEL_MATRIX[0].xyz), 0, 0, 0),
		vec4(0, length(MODEL_MATRIX[1].xyz), 0, 0),
		vec4(0, 0, length(MODEL_MATRIX[2].xyz), 0),
		vec4(0, 0, 0, 1)
	);
	MODELVIEW_MATRIX = VIEW_MATRIX * face;
	depth = -(MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).z;
	if (depth < near_fade.x || sheltered > 0.5) {
		VERTEX = vec3(0.0);
	}
	vec2 across_screen = (VIEW_MATRIX * vec4(INSTANCE_CUSTOM.xyz, 0.0)).xy;
	float speed = length(across_screen);
	float stretch = min(1.0 + speed * streak, streak_max);
	thin = 1.0 / sqrt(stretch);
	if (speed > 0.01) {
		vec2 d = across_screen / speed;
		float along = dot(VERTEX.xy, d);
		VERTEX.xy += d * along * (stretch - 1.0);
	}
}

void fragment() {
	if (sheltered > 0.5) {
		discard;
	}
	float r = length(UV - 0.5) * 2.0;
	float core = 1.0 - smoothstep(0.15, 0.95, r);
	float dist_fade = smoothstep(near_fade.x, near_fade.y, depth) * (1.0 - smoothstep(14.0, 26.0, depth));
	ALBEDO = flake.rgb;
	ALPHA = flake.a * opacity * thin * core * dist_fade;
}
