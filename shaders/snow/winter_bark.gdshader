shader_type spatial;

#include "res://shaders/snow/wind_sway.gdshaderinc"

uniform sampler2D bark_albedo : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D bark_normal : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D bark_rough : hint_roughness_gray, filter_linear_mipmap_anisotropic;
uniform vec3 bark : source_color = vec3(0.32, 0.30, 0.31);
uniform vec2 tiles = vec2(1.0, 0.7);
uniform vec3 snow : source_color = vec3(0.8, 0.83, 0.88);
uniform vec2 near_fade = vec2(0.8, 1.8);

uniform vec3 see_focus = vec3(0.0);
uniform vec2 see_radius = vec2(0.0);

varying vec3 world;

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
	VERTEX += sway(VERTEX, MODEL_MATRIX, 0.0);
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	if (bayer(FRAGCOORD.xy) > kept(VERTEX, world, INV_VIEW_MATRIX[3].xyz, near_fade)) {
		discard;
	}
	vec3 n = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
	vec2 uv = vec2(UV.x * tiles.x, UV.y * 3.0 * tiles.y);
	float plaster = smoothstep(0.55, 0.75, dot(n, normalize(vec3(-0.6, 0.0, 0.8))) * 0.6 + noise(world * 3.0) * 0.6) * 0.16;
	ALBEDO = mix(texture(bark_albedo, uv).rgb * bark, snow, plaster);
	ROUGHNESS = texture(bark_rough, uv).r;
	NORMAL_MAP = texture(bark_normal, uv).rgb;
	NORMAL_MAP_DEPTH = 1.5;
}
