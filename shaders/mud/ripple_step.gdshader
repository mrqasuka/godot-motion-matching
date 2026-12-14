shader_type canvas_item;
render_mode unshaded;

uniform sampler2D prev_wave_tex : filter_nearest, repeat_disable;
uniform sampler2D impulse_tex : filter_linear, repeat_disable;
uniform vec2 uv_scroll = vec2(0.0);
uniform float texel_size = 0.001953125;
uniform float damping = 0.985;
uniform float wave_c2 = 0.29;
uniform bool clear_all = false;

vec2 read_wave(vec2 uv_coord) {
	if (uv_coord.x < 0.0 || uv_coord.y < 0.0 || uv_coord.x > 1.0 || uv_coord.y > 1.0) {
		return vec2(0.0);
	}
	return (texture(prev_wave_tex, clamp(uv_coord, vec2(0.0), vec2(1.0))).rg - vec2(0.5)) * 2.0;
}

void fragment() {
	if (clear_all) {
		COLOR = vec4(0.5, 0.5, 0.0, 1.0);
	} else {
		vec2 puv = UV + uv_scroll;
		vec2 c = read_wave(puv);
		float hl = read_wave(puv - vec2(texel_size, 0.0)).x;
		float hr = read_wave(puv + vec2(texel_size, 0.0)).x;
		float hd = read_wave(puv - vec2(0.0, texel_size)).x;
		float hu = read_wave(puv + vec2(0.0, texel_size)).x;

		float lap = (hl + hr + hd + hu) - 4.0 * c.x;
		float next_h = (2.0 * c.x - c.y + wave_c2 * lap) * damping;

		vec2 imp = clamp(texture(impulse_tex, UV).rg, vec2(0.0), vec2(1.5));
		next_h += imp.g * 0.36 - imp.r * 0.82;

		vec2 d_edge = abs(UV - vec2(0.5));
		float sponge = 1.0 - smoothstep(0.41, 0.49, max(d_edge.x, d_edge.y));
		next_h = clamp(next_h * sponge, -1.0, 1.0);
		float cur_h = clamp(c.x * sponge, -1.0, 1.0);

		COLOR = vec4(next_h * 0.5 + 0.5, cur_h * 0.5 + 0.5, 0.0, 1.0);
	}
}
