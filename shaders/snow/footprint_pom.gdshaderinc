// Shared 64-step GPU Footprint Ring-Buffer evaluator with 6-step POM + 6-step Sun Micro-Shadowing
// Requires uniforms & value_noise(vec2) declared before #include.

float _sole_depth_at(vec2 uv, float side, float gait, vec2 world_p, float seed, out float out_mask, out float out_raw_d) {
	if (uv.x <= 0.002 || uv.x >= 0.998 || uv.y <= 0.002 || uv.y >= 0.998) {
		out_mask = 0.0;
		out_raw_d = 0.0;
		return 0.0;
	}
	vec3 s = (side < 0.5)
		? textureLod(boot_sole_l, uv, 0.0).rgb
		: textureLod(boot_sole_r, uv, 0.0).rgb;
	out_mask = s.g;
	out_raw_d = s.r;
	float tilt = clamp(mix(1.0 - gait * 0.34, 1.0 + gait * 0.34, clamp(uv.x, 0.0, 1.0)), 0.65, 1.35);
	float relief = pow(clamp(s.r * mix(0.54, 1.0, s.b), 0.0, 1.0), 1.35);
	float crumble = (value_noise(world_p * 24.0 + vec2(seed * 37.0, seed * 19.0)) - 0.5) * 0.075;
	return clamp((relief * tilt + crumble) * s.g, 0.0, 1.15);
}

// Evaluates overlapping ring-buffer footprints at world XZ position p.
// Returns vec4(sole_mask, sole_lug_depth, sun_visibility, valid_strength) and accumulates world slope into out_slope_xz.
vec4 eval_footprints_pom(vec2 p, vec3 view_w, vec3 sun_w, out vec2 out_slope_xz) {
	out_slope_xz = vec2(0.0);
	if (fp_count <= 0) {
		return vec4(0.0, 0.0, 1.0, 0.0);
	}

	float best_mask = 0.0;
	float best_lug = 0.0;
	float best_vis = 1.0;
	float best_str = 0.0;
	float best_score = 0.0;

	vec3 vn = normalize(view_w);
	vec3 sn = normalize(sun_w);
	float vy = max(vn.y, 0.32);
	float sy = max(sn.y, 0.22);

	for (int i = 0; i < 64; i++) {
		if (i >= fp_count) {
			break;
		}
		vec4 d0 = texelFetch(fp_data_tex, ivec2(i, 0), 0);
		vec2 center = d0.xy;
		vec2 diff = p - center;
		if (abs(diff.x) > 0.23 || abs(diff.y) > 0.23) {
			continue;
		}

		vec2 fwd = d0.zw;
		vec2 right_2d = vec2(-fwd.y, fwd.x);
		vec2 uv0 = vec2(dot(diff, fwd) / boot_print_size.x + 0.5, dot(diff, right_2d) / boot_print_size.y + 0.5);
		if (uv0.x < -0.04 || uv0.x > 1.04 || uv0.y < -0.04 || uv0.y > 1.04) {
			continue;
		}

		vec4 d1 = texelFetch(fp_data_tex, ivec2(i, 1), 0);
		float side = d1.x;
		float str = clamp(d1.y, 0.65, 1.35);
		float gait = d1.z;
		float seed = d1.w;

		float pom_depth = 0.014 * str;

		// 16-step Parallax Occlusion Mapping into boot cavity (zero stairstep contours at macro range)
		vec2 uv_view_total = vec2(dot(-vn.xz, fwd) / boot_print_size.x, dot(-vn.xz, right_2d) / boot_print_size.y) * (pom_depth / vy);
		vec2 step_uv = uv_view_total / 16.0;
		float layer_step = 1.0 / 16.0;

		float cur_layer = 0.0;
		vec2 cur_uv = uv0;
		float prev_layer = 0.0;
		float prev_depth = 0.0;
		float cur_mask = 0.0;
		float cur_raw = 0.0;
		float cur_depth = _sole_depth_at(cur_uv, side, gait, p, seed, cur_mask, cur_raw);

		for (int s = 0; s < 16; s++) {
			if (cur_layer >= cur_depth) {
				break;
			}
			prev_layer = cur_layer;
			prev_depth = cur_depth;
			cur_layer += layer_step;
			cur_uv += step_uv;
			cur_depth = _sole_depth_at(cur_uv, side, gait, p, seed, cur_mask, cur_raw);
		}

		vec2 prev_uv = cur_uv - step_uv;
		float after_d = cur_depth - cur_layer;
		float before_d = prev_depth - prev_layer;
		float denom = before_d - after_d;
		float w = (abs(denom) > 0.0005) ? clamp(after_d / (after_d - before_d), 0.0, 1.0) : 0.5;
		vec2 uv_hit = mix(cur_uv, prev_uv, w);

		float hit_mask = 0.0;
		float hit_raw = 0.0;
		float hit_depth = _sole_depth_at(uv_hit, side, gait, p, seed, hit_mask, hit_raw);
		if (hit_mask <= 0.04) {
			continue;
		}

		// Analytic central-difference slopes in 512x256 sole map
		float du = 1.85 / 512.0;
		float dv = 1.85 / 256.0;
		float dm, dr;
		float d_u1 = _sole_depth_at(uv_hit + vec2(du, 0.0), side, gait, p + fwd * (du * boot_print_size.x), seed, dm, dr);
		float d_u0 = _sole_depth_at(uv_hit - vec2(du, 0.0), side, gait, p - fwd * (du * boot_print_size.x), seed, dm, dr);
		float d_v1 = _sole_depth_at(uv_hit + vec2(0.0, dv), side, gait, p + right_2d * (dv * boot_print_size.y), seed, dm, dr);
		float d_v0 = _sole_depth_at(uv_hit - vec2(0.0, dv), side, gait, p - right_2d * (dv * boot_print_size.y), seed, dm, dr);

		float slope_u = clamp(-(d_u1 - d_u0) * pom_depth / (2.0 * du * boot_print_size.x), -2.2, 2.2);
		float slope_v = clamp(-(d_v1 - d_v0) * pom_depth / (2.0 * dv * boot_print_size.y), -2.2, 2.2);
		vec2 step_slope_xz = (fwd * slope_u + right_2d * slope_v) * hit_mask;

		// 10-step directional sun self-shadowing across lug walls
		vec2 uv_sun_step = vec2(dot(sn.xz, fwd) / boot_print_size.x, dot(sn.xz, right_2d) / boot_print_size.y) * (pom_depth / sy) / 10.0;
		float occ = 0.0;
		for (int k = 1; k <= 10; k++) {
			float fk = float(k) / 10.0;
			vec2 suv = uv_hit + uv_sun_step * float(k);
			float sm, sr;
			float sd = _sole_depth_at(suv, side, gait, p, seed, sm, sr);
			float ray_d = hit_depth * (1.0 - fk);
			if (sd < ray_d) {
				occ = max(occ, clamp((ray_d - sd) * 3.8, 0.0, 1.0));
			}
		}
		float sun_vis = 1.0 - occ * 0.84 * hit_mask;

		float score = hit_mask * (0.25 + hit_depth * 0.75) * str;
		if (score > best_score) {
			best_score = score;
			best_mask = hit_mask;
			best_lug = hit_raw;
			best_vis = sun_vis;
			best_str = str;
			out_slope_xz = step_slope_xz;
		}
	}

	return vec4(best_mask, best_lug, best_vis, best_str);
}
