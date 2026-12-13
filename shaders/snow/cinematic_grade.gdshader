shader_type canvas_item;

uniform sampler2D screen : hint_screen_texture, filter_linear_mipmap;
uniform sampler2D lens_dirt : hint_default_black, filter_linear_mipmap;
uniform float grade_enabled = 1.0;
uniform float vignette : hint_range(0.0, 1.0) = 0.16;
uniform vec3 shadow_tint : source_color = vec3(0.76, 0.88, 1.0);
uniform float tint_amount : hint_range(0.0, 1.0) = 0.18;
uniform float crush : hint_range(0.0, 0.2) = 0.006;
uniform float grain : hint_range(0.0, 0.2) = 0.002;
uniform float sharpness : hint_range(0.0, 1.0) = 0.38;
uniform float lens_dirt_strength : hint_range(0.0, 1.0) = 0.0;

float hash(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

void fragment() {
	vec3 c = texture(screen, SCREEN_UV).rgb;
	if (grade_enabled < 0.5) {
		COLOR = vec4(c, 1.0);
	} else {
		if (sharpness > 0.001) {
			vec3 c_n = texture(screen, SCREEN_UV + vec2(0.0, -SCREEN_PIXEL_SIZE.y)).rgb;
			vec3 c_s = texture(screen, SCREEN_UV + vec2(0.0, SCREEN_PIXEL_SIZE.y)).rgb;
			vec3 c_w = texture(screen, SCREEN_UV + vec2(-SCREEN_PIXEL_SIZE.x, 0.0)).rgb;
			vec3 c_e = texture(screen, SCREEN_UV + vec2(SCREEN_PIXEL_SIZE.x, 0.0)).rgb;
			vec3 min_c = min(c, min(min(c_n, c_s), min(c_w, c_e)));
			vec3 max_c = max(c, max(max(c_n, c_s), max(c_w, c_e)));
			vec3 avg4 = (c_n + c_s + c_w + c_e) * 0.25;
			float contrast_amp = clamp(min(dot(min_c, vec3(0.333)), 1.0 - dot(max_c, vec3(0.333))), 0.0, 1.0);
			c = clamp(c + (c - avg4) * sharpness * (0.5 + 0.5 * contrast_amp), min_c, max_c);
		}
		vec2 d = SCREEN_UV - 0.5;
		d.x *= SCREEN_PIXEL_SIZE.y / SCREEN_PIXEL_SIZE.x;
		c *= mix(1.0 - vignette, 1.0, smoothstep(0.92, 0.25, length(d)));
		float lum = dot(c, vec3(0.299, 0.587, 0.114));
		c = mix(c * mix(vec3(1.0), shadow_tint, tint_amount), c, smoothstep(0.0, 0.52, lum));
		c = max(c - crush, vec3(0.0)) / (1.0 - crush);

		vec3 raw_dirt = texture(lens_dirt, SCREEN_UV).rgb;
		float dirt = smoothstep(0.03, 0.62, max(raw_dirt.r, max(raw_dirt.g, raw_dirt.b)));
		if (dirt > 0.001 && lens_dirt_strength > 0.001) {
			vec3 wide_col = textureLod(screen, SCREEN_UV, 4.5).rgb;
			float wide_lum = dot(wide_col, vec3(0.299, 0.587, 0.114));
			float bright_drive = smoothstep(0.14, 0.72, max(lum, wide_lum * 1.12));
			float corner_r = length((SCREEN_UV - 0.5) * vec2(1.0, 0.85));
			float corner_mask = smoothstep(0.24, 0.70, corner_r);
			vec3 frost_tint = mix(vec3(0.80, 0.87, 0.96), max(wide_col, vec3(0.75, 0.83, 0.94)), 0.45);
			float dirt_amt = dirt * lens_dirt_strength * (0.12 + 0.88 * bright_drive) * (0.30 + 0.70 * corner_mask);
			c = 1.0 - (1.0 - c) * (1.0 - frost_tint * dirt_amt);
		}

		float n = hash(FRAGCOORD.xy + fract(TIME * 7.13) * 917.0) - 0.5;
		c += n * grain * (1.0 - lum * 0.6);
		COLOR = vec4(c, 1.0);
	}
}
