// Spruce sway in the wind (`SnowWind` sets `wind`), for meshes built MESH_HEIGHT tall from the ground up.
uniform vec4 wind = vec4(1.0, 0.0, 0.0, 0.0);

const float SWAY_MESH_HEIGHT = 21.0;

float sway_hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

vec3 sway(vec3 local, mat4 model, float flutter) {
	vec3 root = model[3].xyz;
	vec3 dir = vec3(wind.x, 0.0, wind.y);
	vec3 across = vec3(-wind.y, 0.0, wind.x);
	float height = length(model[1].xyz) * SWAY_MESH_HEIGHT;
	float h = clamp(local.y / SWAY_MESH_HEIGHT, 0.0, 1.0);
	float phase = sway_hash(root.xz) * 6.2832;
	float here = wind.z * (0.8 + 0.2 * sin(dot(root.xz, wind.xy) * 0.12 - TIME * 1.3));
	float rock = (0.25 + 0.75 * here) * 0.012 * height;
	vec3 off = dir * (here * 0.03 * height + rock * sin(TIME * (1.1 + 0.3 * sway_hash(root.zx)) + phase))
		+ across * rock * 0.4 * cos(TIME * 0.9 + phase);
	off *= h * h;
	if (flutter > 0.0) {
		vec3 w = (model * vec4(local, 1.0)).xyz;
		float amp = flutter * flutter * (0.03 + 0.1 * here);
		off.y += amp * sin(TIME * 5.0 + dot(w, vec3(1.3, 0.7, 1.1)) + phase);
		off += dir * amp * 0.6 * (0.5 + 0.5 * sin(TIME * 7.3 + w.x * 2.0 + w.z * 1.7));
	}
	return inverse(mat3(model)) * off;
}
