shader_type spatial;
render_mode cull_disabled;

#include "res://shaders/snow/wind_sway.gdshaderinc"

uniform sampler2D twig : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D twig_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;

uniform vec3 needles : source_color = vec3(0.022, 0.036, 0.032);
uniform vec3 needles_lit : source_color = vec3(0.11, 0.15, 0.13);
uniform vec3 snow : source_color = vec3(0.78, 0.82, 0.88);
uniform float snow_amount : hint_range(0.0, 1.0) = 0.40;
uniform vec2 near_fade = vec2(1.2, 2.6);

uniform vec3 see_focus = vec3(0.0);
uniform vec2 see_radius = vec2(0.0);

varying vec3 world;
varying vec4 tint;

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

float bayer(vec2 frag) {
	ivec2 q = ivec2(mod(frag, 4.0));
	int i = q.x + q.y * 4;
	int m[16] = int[16](0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5);
	return (float(m[i]) + 0.5) / 16.0;
}

float kept(vec3 view_pos, vec3 world_pos, vec3 cam, vec2 near) {
	float keep = smoothstep(near.x, near.y, length(view_pos));
	if (see_radius.x > 0.0) {
		vec3 axis = see_focus - cam;
		float t = dot(world_pos - cam, axis) / max(dot(axis, axis), 0.0001);
		if (t > 0.0 && t < 1.0) {
			float r = mix(see_radius.x, see_radius.y, t);
			keep = min(keep, smoothstep(r * 0.6, r, length(world_pos - cam - axis * t)));
		}
	}
	return keep;
}

void vertex() {
	VERTEX += sway(VERTEX, MODEL_MATRIX, COLOR.r * mix(0.3, 1.0, COLOR.a));
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	tint = COLOR;
}

void fragment() {
	float along = tint.r;
	float up = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).y;
	float clumps = noise(world * 3.1) * 0.55 + noise(world * 9.0) * 0.3 + noise(world * 23.0) * 0.15;
	float s;
	vec3 needle;
	float coverage;
	if (tint.a > 0.5) {
		vec4 t = texture(twig, UV);
		float blurred = textureLod(twig, UV, 5.0).a;
		float lie = clumps * 0.75 + up * 0.55 + along * 0.1 + (snow_amount - 0.5) + blurred * 0.3;
		s = smoothstep(0.66, 0.76, lie) * step(0.1, up);
		vec2 texel = UV * vec2(textureSize(twig, 0));
		float mip = max(0.0, 0.5 * log2(max(dot(dFdx(texel), dFdx(texel)), dot(dFdy(texel), dFdy(texel)))));
		coverage = max(t.a * (1.0 + 0.3 * mip), s * smoothstep(0.25, 0.5, blurred));
		float lum = dot(t.rgb, vec3(0.3, 0.59, 0.11));
		needle = mix(needles, needles_lit, smoothstep(0.08, 0.5, lum));
		NORMAL_MAP = texture(twig_normal, UV).rgb;
		NORMAL_MAP_DEPTH = 1.0 - s * 0.7;
	} else {
		float edge = abs(UV.x - 0.5) * 2.0;
		float fray = noise(vec3(along * 60.0, UV.y * 40.0, UV.x * 9.0));
		coverage = step(edge, 0.7 - fray * 0.5);
		s = 0.0;
		needle = vec3(0.03, 0.026, 0.024);
	}
	ALPHA = coverage;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
	if (bayer(FRAGCOORD.xy) > kept(VERTEX, world, INV_VIEW_MATRIX[3].xyz, near_fade)) {
		discard;
	}
	float depth_shade = mix(0.3, 1.0, smoothstep(0.0, 0.75, along));
	vec3 white = snow * (0.88 + 0.12 * noise(world * 9.0)) * mix(0.55, 1.0, depth_shade);
	ALBEDO = mix(needle * depth_shade, white, s);
	ROUGHNESS = mix(0.7, 0.9, s);
	SPECULAR = mix(0.3, 0.45, s);
	AO = depth_shade;
	AO_LIGHT_AFFECT = 0.4;
}
