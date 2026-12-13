shader_type spatial;
render_mode cull_disabled;

#include "res://shaders/snow/wind_sway.gdshaderinc"

void vertex() {
	VERTEX += sway(VERTEX, MODEL_MATRIX, 0.0);
}

void fragment() {
	ALBEDO = vec3(0.0);
}
