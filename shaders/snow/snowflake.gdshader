shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;

uniform vec4 flake : source_color = vec4(0.92, 0.94, 0.97, 0.85);
uniform float opacity = 1.0;
uniform float streak = 0.3;
uniform float streak_max = 3.5;
uniform vec2 near_fade = vec2(1.0, 2.0);

varying float thin;
varying float depth;

void vertex() {
	mat4 face = mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	face = face * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0, 0, 0), vec4(0, length(MODEL_MATRIX[1].xyz), 0, 0),
		vec4(0, 0, length(MODEL_MATRIX[2].xyz), 0), vec4(0, 0, 0, 1));
	MODELVIEW_MATRIX = VIEW_MATRIX * face;
	depth = -(MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).z;
	if (depth < near_fade.x) {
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
	float r = length(UV - 0.5) * 2.0;
	ALBEDO = flake.rgb;
	ALPHA = flake.a * opacity * thin * (1.0 - smoothstep(0.3, 1.0, r)) * smoothstep(near_fade.x, near_fade.y, depth);
}
