shader_type canvas_item;
render_mode unshaded;

uniform sampler2D raw_trail_tex : filter_linear, repeat_disable;
uniform float texel_size = 0.0009765625;

// Outputs:
// R = tight smoothed trench depth (preserves boot sole silhouette without stairstepping)
// G = wide blurred footprint mask for pushed-up snow/mud rims
// B = unblurred raw compaction/wetness history
// A = 1.0 (reserved for future puddle ripple height)
void fragment() {
	float raw = texture(raw_trail_tex, UV).r;
	float compaction = texture(raw_trail_tex, UV).b;

	float t1 = 0.95 * texel_size;
	float trench = raw * 0.36;
	trench += texture(raw_trail_tex, UV + vec2( t1,  0.0)).r * 0.11;
	trench += texture(raw_trail_tex, UV + vec2(-t1,  0.0)).r * 0.11;
	trench += texture(raw_trail_tex, UV + vec2( 0.0,  t1)).r * 0.11;
	trench += texture(raw_trail_tex, UV + vec2( 0.0, -t1)).r * 0.11;
	trench += texture(raw_trail_tex, UV + vec2( t1,  t1)).r * 0.05;
	trench += texture(raw_trail_tex, UV + vec2(-t1,  t1)).r * 0.05;
	trench += texture(raw_trail_tex, UV + vec2( t1, -t1)).r * 0.05;
	trench += texture(raw_trail_tex, UV + vec2(-t1, -t1)).r * 0.05;

	float r1 = 5.0 * texel_size;
	float r2 = 11.0 * texel_size;
	float d2 = 8.0 * texel_size;
	float wide = raw * 0.14;
	wide += texture(raw_trail_tex, UV + vec2( r1,  0.0)).r * 0.10;
	wide += texture(raw_trail_tex, UV + vec2(-r1,  0.0)).r * 0.10;
	wide += texture(raw_trail_tex, UV + vec2( 0.0,  r1)).r * 0.10;
	wide += texture(raw_trail_tex, UV + vec2( 0.0, -r1)).r * 0.10;
	wide += texture(raw_trail_tex, UV + vec2( d2,  d2)).r * 0.065;
	wide += texture(raw_trail_tex, UV + vec2(-d2,  d2)).r * 0.065;
	wide += texture(raw_trail_tex, UV + vec2( d2, -d2)).r * 0.065;
	wide += texture(raw_trail_tex, UV + vec2(-d2, -d2)).r * 0.065;
	wide += texture(raw_trail_tex, UV + vec2( r2,  0.0)).r * 0.05;
	wide += texture(raw_trail_tex, UV + vec2(-r2,  0.0)).r * 0.05;
	wide += texture(raw_trail_tex, UV + vec2( 0.0,  r2)).r * 0.05;
	wide += texture(raw_trail_tex, UV + vec2( 0.0, -r2)).r * 0.05;

	COLOR = vec4(trench, wide, compaction, 1.0);
}
