shader_type spatial;
render_mode cull_disabled, alpha_to_coverage;

uniform vec4 wind = vec4(1.0, 0.0, 0.0, 0.0);

uniform sampler2D twig : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D twig_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;

// Deep living alpine dark evergreen needles with restrained top-dusted snow
uniform vec3 needles : source_color = vec3(0.052, 0.105, 0.054);
uniform vec3 needles_lit : source_color = vec3(0.135, 0.235, 0.105);
uniform vec3 snow : source_color = vec3(0.75, 0.80, 0.86);
uniform float snow_amount : hint_range(0.0, 1.0) = 0.34;
uniform vec2 near_fade = vec2(1.0, 2.2);

uniform vec3 see_focus = vec3(0.0);
uniform vec2 see_radius = vec2(0.0);

varying vec3 world;
varying vec4 tint;

const float SWAY_MESH_HEIGHT = 21.0;

float sway_hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

// Gentle, temporally coherent alpine sway (zero high-frequency card buzzing)
vec3 alpine_sway(vec3 local, mat4 model, float flutter) {
	vec3 root = model[3].xyz;
	vec3 dir = vec3(wind.x, 0.0, wind.y);
	vec3 across = vec3(-wind.y, 0.0, wind.x);
	float height = length(model[1].xyz) * SWAY_MESH_HEIGHT;
	float h = clamp(local.y / SWAY_MESH_HEIGHT, 0.0, 1.0);
	float phase = sway_hash(root.xz) * 6.2832;
	float here = wind.z * (0.85 + 0.15 * sin(dot(root.xz, wind.xy) * 0.09 - TIME * 0.75));
	float rock = (0.20 + 0.65 * here) * 0.008 * height;
	vec3 off = dir * (here * 0.018 * height + rock * sin(TIME * (0.72 + 0.18 * sway_hash(root.zx)) + phase))
		+ across * rock * 0.35 * cos(TIME * 0.58 + phase);
	off *= h * h;
	if (flutter > 0.0) {
		vec3 w = (model * vec4(local, 1.0)).xyz;
		float amp = flutter * flutter * (0.006 + 0.014 * here);
		off.y += amp * sin(TIME * 1.45 + dot(w, vec3(0.55, 0.35, 0.50)) + phase);
	}
	return inverse(mat3(model)) * off;
}

float hash(vec3 p) {
	p = fract(p * 0.3183099 + 0.1);
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float noise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x), mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x), mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

float kept(vec3 view_pos, vec3 world_pos, vec3 cam, vec2 near) {
	float keep = smoothstep(near.x, near.y, length(view_pos));
	if (see_radius.x > 0.0) {
		vec3 axis = see_focus - cam;
		float t = dot(world_pos - cam, axis) / max(dot(axis, axis), 0.0001);
		if (t > 0.0 && t < 1.0) {
			float r = mix(see_radius.x, see_radius.y, t);
			keep = min(keep, smoothstep(r * 0.55, r, length(world_pos - cam - axis * t)));
		}
	}
	return keep;
}

void vertex() {
	VERTEX += alpine_sway(VERTEX, MODEL_MATRIX, COLOR.r * mix(0.3, 1.0, COLOR.a));
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	tint = COLOR;
}

void fragment() {
	float along = tint.r;
	float up = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).y;
	float dist_cam = length(VERTEX);
	float detail_fade = 1.0 - smoothstep(10.0, 34.0, dist_cam);
	float mip_bias = mix(0.25, 1.15, smoothstep(6.0, 34.0, dist_cam));
	float clumps = noise(world * 2.4) * 0.65 + noise(world * 6.5) * 0.35;
	float s;
	vec3 needle;
	float coverage;
	if (tint.a > 0.5) {
		vec4 t = texture(twig, UV, mip_bias);
		float blurred = textureLod(twig, UV, 4.5).a;
		float lie = clumps * 0.52 + up * 0.62 + along * 0.06 + (snow_amount - 0.52) + blurred * 0.22;
		s = smoothstep(0.64, 0.90, lie) * smoothstep(0.22, 0.64, up);
		vec2 texel = UV * vec2(textureSize(twig, 0));
		float mip = max(0.0, 0.5 * log2(max(dot(dFdx(texel), dFdx(texel)), dot(dFdy(texel), dFdy(texel)))));
		float cov_alpha = clamp(t.a * (1.0 + 0.34 * mip), 0.0, 1.0);
		coverage = max(cov_alpha, s * smoothstep(0.24, 0.54, blurred));
		float lum = dot(t.rgb, vec3(0.3, 0.59, 0.11));
		float tree_var = noise(floor(world * 0.25));
		vec3 n_dark = mix(needles, needles * vec3(0.88, 1.06, 0.92), tree_var);
		vec3 n_bright = mix(needles_lit, needles_lit * vec3(1.04, 1.02, 0.88), tree_var);
		needle = mix(n_dark, n_bright, smoothstep(0.06, 0.50, lum));
		NORMAL_MAP = texture(twig_normal, UV, mip_bias + 0.45).rgb;
		NORMAL_MAP_DEPTH = (1.0 - s * 0.70) * mix(0.18, 0.85, detail_fade);
	} else {
		float edge = abs(UV.x - 0.5) * 2.0;
		float fray = noise(vec3(along * 28.0, UV.y * 18.0, UV.x * 5.0));
		coverage = smoothstep(0.76 - fray * 0.38, 0.50 - fray * 0.38, edge);
		s = 0.0;
		needle = vec3(0.045, 0.034, 0.026);
	}

	float keep = kept(VERTEX, world, INV_VIEW_MATRIX[3].xyz, near_fade);
	ALPHA = clamp(coverage * keep, 0.0, 1.0);
	ALPHA_SCISSOR_THRESHOLD = 0.26;
	ALPHA_ANTIALIASING_EDGE = 0.28;
	ALPHA_TEXTURE_COORDINATE = UV * vec2(textureSize(twig, 0));

	float depth_shade = mix(0.56, 1.0, smoothstep(0.0, 0.72, along));
	vec3 white = snow * (0.90 + 0.10 * noise(world * 5.5)) * mix(0.72, 1.0, depth_shade);
	ALBEDO = mix(needle * depth_shade, white, s);
	ROUGHNESS = mix(0.84, 0.92, s);
	SPECULAR = mix(0.12, 0.18, s) * mix(0.22, 0.85, detail_fade);
	BACKLIGHT = vec3(0.14, 0.22, 0.09) * (1.0 - s * 0.80) * depth_shade;
	AO = mix(0.62, 1.0, depth_shade);
	AO_LIGHT_AFFECT = 0.35;
}
