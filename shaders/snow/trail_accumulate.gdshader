shader_type canvas_item;
render_mode unshaded;

uniform sampler2D prev_trail_tex : filter_nearest, repeat_disable;
uniform sampler2D stamp_tex : filter_linear, repeat_disable;
uniform vec2 uv_scroll = vec2(0.0);
uniform float recovery_rate = 0.0;
uniform bool clear_all = false;

void fragment() {
	if (clear_all) {
		COLOR = vec4(0.0, 0.0, 0.0, 1.0);
	} else {
		vec2 prev_uv = UV + uv_scroll;
		vec4 prev = vec4(0.0);
		if (prev_uv.x >= 0.0 && prev_uv.x <= 1.0 && prev_uv.y >= 0.0 && prev_uv.y <= 1.0) {
			prev = texture(prev_trail_tex, prev_uv);
		}
		float prev_depth = max(0.0, prev.r - recovery_rate);
		float prev_mud = max(0.0, prev.g - recovery_rate * 0.5);
		float prev_compaction = max(0.0, prev.b - recovery_rate * 0.5);
		vec2 curr_stamp = clamp(texture(stamp_tex, UV).rg, vec2(0.0), vec2(1.0));

		float next_depth = max(prev_depth, curr_stamp.r);
		float next_mud = max(prev_mud, curr_stamp.g);
		float next_compaction = max(prev_compaction, curr_stamp.r);
		COLOR = vec4(next_depth, next_mud, next_compaction, 1.0);
	}
}
