# World-space terrain math, 120 x 120 m splat mask (R=snow, G=mud, B=grass, A=packed gravel),
# heightfield generation, analytical tire ruts/creek ford, and perimeter snowbank collision.
class_name AlpineTerrain
extends Node3D

const TEX_SIZE := 512
const FIELD_HALF := 76.0 # Covers [-76, +76] = 152 x 152 m (120 x 120 m arena + forest skirt)
const FIELD_SPAN := 152.0
const COARSE_SUBDIVISIONS := 304 # 0.50 m vertex spacing across 152 x 152 m

const WATER_LEVEL := 0.034
const SNOW_BASE_Y := 0.088
const MUD_ROAD_Y := 0.060
const YARD_GRAVEL_Y := 0.020
const ROAD_HALF_WIDTH := 3.10
const SPUR_HALF_WIDTH := 2.25
const CREEK_HALF_WIDTH := 1.15

# Main Muddy Thaw Road (tight alpine S-curve passing right past the logging outpost)
const ROAD_PTS: Array[Vector2] = [
	Vector2(-68.0, 56.0),
	Vector2(-42.0, 41.5),
	Vector2(-27.0, 32.5), # Player Spawn
	Vector2(-18.0, 24.5),
	Vector2(-12.0, 17.0), # Yard spur junction
	Vector2(-5.5, 9.0),   # Creek Ford
	Vector2(1.5, -3.5),
	Vector2(12.0, -16.5),
	Vector2(28.0, -29.5),
	Vector2(68.0, -54.0),
]

# Secondary muddy logging-truck track curving SE past the Sawmill Loading Dock up to the Logging Shed
const SPUR_PTS: Array[Vector2] = [
	Vector2(-15.0, 21.5),
	Vector2(-3.0, 21.8),
	Vector2(8.5, 21.2),
	Vector2(17.2, 17.5),
]

# Subtle snowmelt ford crossing tucked naturally around the central road basin
const CREEK_PTS: Array[Vector2] = [
	Vector2(-10.5, 5.2),
	Vector2(-8.0, 7.2),
	Vector2(-5.5, 9.0),
	Vector2(-2.8, 10.6),
	Vector2(0.0, 11.8),
]

# Puddle depression centers [x, z, rx, rz, depth]
const PUDDLE_POOLS: Array[Array] = [
	[-23.5, 29.4, 1.5, 1.7, 0.036],
	[-19.2, 25.6, 1.6, 1.8, 0.038],
	[-14.2, 19.6, 1.7, 1.9, 0.038],
	[-8.5, 13.0, 1.8, 2.0, 0.040],
	[-5.5, 9.0, 2.8, 2.5, 0.042], # Main creek ford basin
	[-1.5, 2.2, 1.7, 1.8, 0.036],
	[5.0, -8.5, 1.8, 2.0, 0.036],
	[16.0, -20.5, 1.9, 2.1, 0.036],
	[-7.5, 21.6, 1.6, 1.3, 0.034], # Yard spur puddles
	[3.5, 21.4, 1.5, 1.2, 0.032],
	[11.8, 19.8, 1.5, 1.1, 0.030],
]

var base_height_tex: ImageTexture
var splat_tex: ImageTexture
var base_rect := Vector4(-FIELD_HALF, -FIELD_HALF, FIELD_SPAN, FIELD_SPAN)
var coarse_ground: MeshInstance3D

var _noise_macro: FastNoiseLite
var _noise_edge: FastNoiseLite
var _noise_colony: FastNoiseLite
var _noise_bank: FastNoiseLite
var _canopy_grid := {}


func _init() -> void:
	_noise_macro = FastNoiseLite.new()
	_noise_macro.seed = 44107
	_noise_macro.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise_macro.fractal_type = FastNoiseLite.FRACTAL_FBM
	_noise_macro.fractal_octaves = 3
	_noise_macro.frequency = 0.085

	_noise_edge = FastNoiseLite.new()
	_noise_edge.seed = 91823
	_noise_edge.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise_edge.fractal_type = FastNoiseLite.FRACTAL_FBM
	_noise_edge.fractal_octaves = 3
	_noise_edge.frequency = 0.24

	_noise_colony = FastNoiseLite.new()
	_noise_colony.seed = 77319
	_noise_colony.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise_colony.fractal_type = FastNoiseLite.FRACTAL_FBM
	_noise_colony.fractal_octaves = 3
	_noise_colony.frequency = 0.22

	_noise_bank = FastNoiseLite.new()
	_noise_bank.seed = 55201
	_noise_bank.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise_bank.fractal_type = FastNoiseLite.FRACTAL_FBM
	_noise_bank.fractal_octaves = 2
	_noise_bank.frequency = 0.045


func build_terrain(tree_list: Array, ground_mat: ShaderMaterial) -> void:
	_index_trees(tree_list)

	var h_img := Image.create_empty(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGBAF)
	var s_img := Image.create_empty(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGBAF)
	var step := FIELD_SPAN / float(TEX_SIZE - 1)

	for iz in TEX_SIZE:
		var z := -FIELD_HALF + float(iz) * step
		for ix in TEX_SIZE:
			var x := -FIELD_HALF + float(ix) * step
			var d := _eval_macro_fields(x, z)
			h_img.set_pixel(ix, iz, Color(d.height, d.canopy, d.puddle_allow, d.rut_zone))
			s_img.set_pixel(ix, iz, Color(d.snow, d.mud, d.grass, d.gravel))

	base_height_tex = ImageTexture.create_from_image(h_img)
	splat_tex = ImageTexture.create_from_image(s_img)

	var plane := PlaneMesh.new()
	plane.size = Vector2(FIELD_SPAN, FIELD_SPAN)
	plane.subdivide_width = COARSE_SUBDIVISIONS - 1
	plane.subdivide_depth = COARSE_SUBDIVISIONS - 1

	coarse_ground = MeshInstance3D.new()
	coarse_ground.name = "AlpineCoarseGround"
	coarse_ground.mesh = plane
	coarse_ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	coarse_ground.material_override = ground_mat
	coarse_ground.custom_aabb = AABB(
		Vector3(-FIELD_HALF, -0.5, -FIELD_HALF),
		Vector3(FIELD_SPAN, 6.0, FIELD_SPAN)
	)
	add_child(coarse_ground)

	_build_perimeter_bank_collider()


func _index_trees(tree_list: Array) -> void:
	_canopy_grid.clear()
	for t: Array in tree_list:
		var p: Vector3 = t[0]
		var c := Vector2i(floori(p.x / 6.0), floori(p.z / 6.0))
		if not _canopy_grid.has(c):
			_canopy_grid[c] = []
		_canopy_grid[c].append(t)


## Builds clean StaticBody3D sloped collision ONLY for the outer 1-2 m perimeter snowbanks
## (the flat y = 0.0 core floor stays handled by InteractiveGround's GroundCollider).
func _build_perimeter_bank_collider() -> void:
	const STEP := 2.0
	var nx := int(FIELD_SPAN / STEP) + 1
	var nz := int(FIELD_SPAN / STEP) + 1
	var bank_heights := PackedFloat32Array()
	bank_heights.resize(nx * nz)
	for iz in nz:
		var z := -FIELD_HALF + float(iz) * STEP
		for ix in nx:
			var x := -FIELD_HALF + float(ix) * STEP
			bank_heights[iz * nx + ix] = bank_height_at(x, z)

	var faces := PackedVector3Array()
	for iz in nz - 1:
		var z0 := -FIELD_HALF + float(iz) * STEP
		var z1 := z0 + STEP
		for ix in nx - 1:
			var x0 := -FIELD_HALF + float(ix) * STEP
			var x1 := x0 + STEP
			var h00 := bank_heights[iz * nx + ix]
			var h10 := bank_heights[iz * nx + ix + 1]
			var h01 := bank_heights[(iz + 1) * nx + ix]
			var h11 := bank_heights[(iz + 1) * nx + ix + 1]
			if h00 <= 0.002 and h10 <= 0.002 and h01 <= 0.002 and h11 <= 0.002:
				continue
			var v00 := Vector3(x0, h00, z0)
			var v10 := Vector3(x1, h10, z0)
			var v01 := Vector3(x0, h01, z1)
			var v11 := Vector3(x1, h11, z1)
			faces.append(v00); faces.append(v10); faces.append(v01)
			faces.append(v10); faces.append(v11); faces.append(v01)

	if faces.is_empty():
		return
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	var col := CollisionShape3D.new()
	col.shape = shape
	var body := StaticBody3D.new()
	body.name = "PerimeterSnowbankCollider"
	body.set_meta("traversable", false)
	body.add_child(col)
	add_child(body)


## Physics floor elevation at (x, z): flat 0.0 throughout the playable ~96 m arena,
## rising smoothly 1-2.6 m along organic undulating perimeter snowbanks (except road/creek corridors).
func bank_height_at(x: float, z: float) -> float:
	var road_res := _polyline_info(Vector2(x, z), ROAD_PTS)
	var road_clear := smoothstep(4.5, 9.5, float(road_res[0]))
	var creek_res := _polyline_info(Vector2(x, z), CREEK_PTS)
	var creek_clear := smoothstep(2.4, 5.5, float(creek_res[0]))
	var n_b := _noise_bank.get_noise_2d(x, z)
	var radial := Vector2(x, z).length() + n_b * 8.0
	var outer := smoothstep(32.0, 56.0, radial)
	if outer <= 0.001:
		return 0.0
	var hill := 1.10 + 0.85 * (n_b * 0.5 + 0.5)
	hill += 0.65 * smoothstep(44.0, 66.0, radial)
	return outer * hill * road_clear * creek_clear


## Full surface sample (used by foliage, particles, boots, and heightmap generation).
func sample(x: float, z: float) -> Dictionary:
	var d := _eval_macro_fields(x, z)
	var rut_h := _analytical_rut_offset(x, z, d.road_dist, d.road_signed, d.spur_dist, d.spur_signed, d.mud, d.gravel)
	var full_h: float = maxf(d.height + rut_h, 0.008)
	return {
		"height": full_h,
		"bank_y": d.bank_y,
		"snow": d.snow,
		"mud": d.mud,
		"grass": d.grass,
		"gravel": d.gravel,
		"canopy": d.canopy,
		"puddle_allow": d.puddle_allow,
		"rut_depth": -rut_h,
		"in_water": d.puddle_allow > 0.35 and full_h < WATER_LEVEL - 0.002,
	}


func height_at(x: float, z: float) -> float:
	return float(sample(x, z).height)


func is_snow_at(x: float, z: float) -> bool:
	var s := sample(x, z)
	return float(s.snow) > 0.32 and not bool(s.in_water)


func is_mud_or_puddle_at(x: float, z: float) -> bool:
	var s := sample(x, z)
	return float(s.mud) > 0.32 or bool(s.in_water)


func is_puddle_ripple_at(x: float, z: float) -> bool:
	var s := sample(x, z)
	return float(s.puddle_allow) > 0.35 and float(s.height) < WATER_LEVEL + 0.020


func is_under_shed(x: float, z: float) -> bool:
	# Logging Shed centered at (20.5, 15.0), yaw -0.22, 9.8 x 6.0 m
	var rel := Vector2(x - 20.5, z - 15.0).rotated(0.22)
	return absf(rel.x) < 5.0 and absf(rel.y) < 3.1


func _eval_macro_fields(x: float, z: float) -> Dictionary:
	var p := Vector2(x, z)
	var n_edge := _noise_edge.get_noise_2d(x, z)
	var n_macro := _noise_macro.get_noise_2d(x, z)
	var n_col := _noise_colony.get_noise_2d(x, z)

	var r_info := _polyline_info(p, ROAD_PTS)
	var r_dist: float = r_info[0]
	var r_signed: float = r_info[1]
	var s_info := _polyline_info(p, SPUR_PTS)
	var s_dist: float = s_info[0]
	var s_signed: float = s_info[1]
	var c_info := _polyline_info(p, CREEK_PTS)
	var c_dist: float = c_info[0]
	var c_t: float = c_info[2]

	# Yard footprint: SE Cover Yard roughly x in [-2, 38], z in [1, 39]
	var yard_w := _yard_mask(p, n_edge)
	# Mud road + curved yard truck track + continuous NW->SE meltwater stream
	var road_w := 1.0 - smoothstep(ROAD_HALF_WIDTH - 0.9, ROAD_HALF_WIDTH + 1.4, r_dist + n_edge * 0.85)
	var spur_w := (1.0 - smoothstep(SPUR_HALF_WIDTH - 0.7, SPUR_HALF_WIDTH + 1.2, s_dist + n_edge * 0.65)) * (1.0 - smoothstep(16.0, 20.0, p.x))
	var creek_end_fade := sin(clampf(c_t, 0.0, 1.0) * PI)
	var creek_w := (1.0 - smoothstep(CREEK_HALF_WIDTH - 0.40, CREEK_HALF_WIDTH + 0.85, c_dist + n_edge * 0.60)) * smoothstep(0.0, 0.42, creek_end_fade)

	# Keep shed interior dry packed gravel/sawdust
	var shed_mask := 1.0 if is_under_shed(x, z) else 0.0
	var mud_raw := clampf(maxf(maxf(road_w, spur_w), creek_w), 0.0, 1.0)
	# Gravel yard overrides deep snow, but allows muddy spur tracks right up to the shed
	var gravel := clampf(yard_w * (1.0 - maxf(road_w, creek_w) * 0.78) * (1.0 - spur_w * 0.78), 0.0, 1.0)
	gravel = maxf(gravel, shed_mask * 0.95)
	var mud := clampf(mud_raw * (1.0 - shed_mask * 0.88), 0.0, 1.0)

	# Scattered wind-blown snow drifts encroaching onto unused corners of the gravel yard
	var yard_snow_drift := smoothstep(0.18, 0.55, n_macro * 0.7 + n_edge * 0.45) * yard_w * (1.0 - shed_mask) * (1.0 - spur_w) * (1.0 - road_w)
	gravel *= (1.0 - yard_snow_drift * 0.55)

	# Snow fills everything outside mud road, creek, and packed yard (natural snow around Lookout Tower — zero painted circle)
	var melted := clampf(mud * 1.18 + gravel * 1.02, 0.0, 1.0)
	var slush_noise := (n_edge * 0.5 + 0.5) * 0.35
	var snow := clampf(1.0 - smoothstep(0.18, 0.90, melted - slush_noise * 0.35), 0.0, 1.0)
	snow = maxf(snow, yard_snow_drift * 0.72)
	# Keep road ruts, spur ruts & creek channel snow-free
	var core_road := 1.0 - smoothstep(1.35, 2.35, r_dist + n_edge * 0.25)
	var core_spur := (1.0 - smoothstep(1.15, 2.00, s_dist + n_edge * 0.22)) * (1.0 - smoothstep(15.2, 19.2, p.x))
	var core_creek := (1.0 - smoothstep(0.75, 1.45, c_dist + n_edge * 0.22)) * creek_end_fade
	snow *= (1.0 - clampf(maxf(maxf(core_road, core_spur), core_creek), 0.0, 1.0))

	# Organic Clumped Grass Density (B channel): tufted pockets along mud road shoulders, central spine, & banks
	var spine_band := 1.0 - smoothstep(0.14, 0.52, absf(r_signed))
	var road_shoulder := smoothstep(1.55, 2.35, r_dist) * (1.0 - smoothstep(3.0, 4.6, r_dist))
	var spur_shoulder := smoothstep(1.30, 1.95, s_dist) * (1.0 - smoothstep(2.5, 3.8, s_dist)) * (1.0 - smoothstep(9.0, 16.0, p.x))
	var creek_bank := smoothstep(1.35, 2.05, c_dist) * (1.0 - smoothstep(2.6, 4.0, c_dist))
	var yard_rim := smoothstep(0.10, 0.45, yard_w) * (1.0 - smoothstep(0.50, 0.80, yard_w))
	var grass_zones := maxf(maxf(spine_band * road_w * 0.95, maxf(road_shoulder, spur_shoulder)), maxf(creek_bank, yard_rim * 0.82))
	var colony := smoothstep(-0.08, 0.42, n_col)
	var grass := clampf(grass_zones * (0.20 + 1.10 * colony) * (1.0 - smoothstep(0.46, 0.78, snow)) * (1.0 - shed_mask), 0.0, 1.0)

	# Tree canopy shade & tree wells
	var canopy := 0.0
	var well := 0.0
	var gc := Vector2i(floori(x / 6.0), floori(z / 6.0))
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			for t: Array in _canopy_grid.get(gc + Vector2i(dx, dz), []):
				var tp: Vector3 = t[0]
				var dist := Vector2(x - tp.x, z - tp.z).length()
				canopy += clampf(1.0 - dist / (float(t[1]) + 1.2), 0.0, 1.0)
				well = maxf(well, exp(-pow(dist / (float(t[2]) + 0.65), 2.0)))
	var tower_d := p.distance_to(Vector2(-18.5, -10.5))
	if shed_mask > 0.5:
		canopy = maxf(canopy, 0.72)
	elif tower_d < 3.4:
		canopy = maxf(canopy, 0.55)
	canopy = clampf(canopy, 0.0, 1.0)

	# Base height field: undulating snow (~9.5 cm), mud road (~5.8 cm), yard gravel (~2.2 cm), perimeter banks
	var bank_y := bank_height_at(x, z)
	var surf_h := lerpf(MUD_ROAD_Y, SNOW_BASE_Y, snow)
	surf_h = lerpf(surf_h, YARD_GRAVEL_Y, gravel * 0.92)
	surf_h += 0.032 * n_macro * (0.35 + 0.65 * snow)
	surf_h -= 0.045 * well * snow

	# Gentle puddle basins in the mud road, yard spur & creek ford
	var dip := 0.0
	for pool: Array in PUDDLE_POOLS:
		var dx := (x - float(pool[0])) / float(pool[2])
		var dz := (z - float(pool[1])) / float(pool[3])
		var d2 := dx * dx + dz * dz
		if d2 < 2.2:
			dip = maxf(dip, float(pool[4]) * exp(-d2 * 1.45))
	# Continuous snowmelt creek channel dips smoothly along its center
	var creek_spine := exp(-pow(c_dist / 0.92, 2.0)) * 0.036 * creek_end_fade
	dip = maxf(dip, creek_spine)

	var puddle_allow := clampf(mud * (1.0 - snow * 1.4) * (1.0 - gravel * 0.95), 0.0, 1.0)
	surf_h -= dip * puddle_allow
	surf_h += bank_y
	surf_h = maxf(surf_h, 0.010)

	var rut_zone := clampf(maxf(road_w, spur_w) * (1.0 - gravel * 0.85), 0.0, 1.0)
	return {
		"height": surf_h,
		"bank_y": bank_y,
		"snow": snow,
		"mud": mud,
		"grass": grass,
		"gravel": gravel,
		"canopy": canopy,
		"puddle_allow": puddle_allow,
		"rut_zone": rut_zone,
		"road_dist": r_dist,
		"road_signed": r_signed,
		"spur_dist": s_dist,
		"spur_signed": s_signed,
	}


static func _analytical_rut_offset(x: float, z: float, r_dist: float, r_signed: float, s_dist: float, s_signed: float, mud: float, gravel: float) -> float:
	if mud <= 0.02:
		return 0.0
	var wobble := 0.11 * sin(x * 0.52 + z * 0.39) + 0.06 * cos(z * 0.85 - x * 0.33)
	var r_lat := absf(r_signed + wobble)
	var rut_main := exp(-pow((r_lat - 1.04) / 0.30, 2.0))
	var rut_inner := exp(-pow((r_lat - 0.62) / 0.21, 2.0)) * 0.42
	var rut_center_berm := exp(-pow(r_lat / 0.44, 2.0)) * 0.85
	var rut_ridge := exp(-pow((r_lat - 1.48) / 0.28, 2.0)) * 0.65
	var road_fade := 1.0 - smoothstep(2.3, 3.5, r_dist)

	var s_lat := absf(s_signed + wobble * 0.7)
	var spur_rut := exp(-pow((s_lat - 0.92) / 0.26, 2.0)) * (1.0 - smoothstep(1.9, 2.8, s_dist)) * 0.85
	var spur_berm := exp(-pow(s_lat / 0.40, 2.0)) * (1.0 - smoothstep(1.8, 2.6, s_dist)) * 0.45

	# Break puddles into organic separated mud pools (matched deterministically with alpine_ground.gdshader)
	var pool_n := 0.5 + 0.32 * sin(x * 0.31 + z * 0.24) * cos(x * 0.23 - z * 0.29) + 0.18 * sin(x * 0.67 - z * 0.52)
	var pool_wave := smoothstep(0.38, 0.72, pool_n)
	var rut_dip := maxf(maxf(rut_main, rut_inner) * road_fade, spur_rut) * (0.008 + 0.044 * pool_wave)
	var squeeze_up := (rut_ridge * 0.026 + rut_center_berm * 0.028) * road_fade + spur_berm * 0.016
	return (-rut_dip + squeeze_up) * mud * (1.0 - gravel * 0.55)


static func _yard_mask(p: Vector2, n_edge: float) -> float:
	# Tight organic logging yard footprint centered on Sawmill Dock & Logging Shed
	var c := Vector2(11.5, 16.8)
	var rel := p - c
	var ang := atan2(rel.y, rel.x)
	var warp := 1.0 + 0.15 * sin(ang * 3.0 + 0.7) + 0.10 * cos(ang * 5.0 - 1.1)
	var qx := absf(rel.x) / (15.0 * warp)
	var qz := absf(rel.y) / (13.8 * warp)
	var d := pow(pow(qx, 3.2) + pow(qz, 3.2), 1.0 / 3.2)
	return 1.0 - smoothstep(0.72, 1.08, d + n_edge * 0.22)


static func _polyline_info(p: Vector2, pts: Array[Vector2]) -> Array:
	var best_d := INF
	var best_signed := 0.0
	var best_u := 0.0
	var n_segs := maxi(pts.size() - 1, 1)
	for i in pts.size() - 1:
		var a := pts[i]
		var b := pts[i + 1]
		var ab := b - a
		var len2 := ab.length_squared()
		if len2 < 1e-6:
			continue
		var t := clampf((p - a).dot(ab) / len2, 0.0, 1.0)
		var q := a + ab * t
		var diff := p - q
		var d := diff.length()
		if d < best_d:
			best_d = d
			var tangent := ab / sqrt(len2)
			var perp := Vector2(-tangent.y, tangent.x)
			best_signed = diff.dot(perp)
			best_u = (float(i) + t) / float(n_segs)
	return [best_d, best_signed, best_u]


func get_shader_params() -> Dictionary:
	var rp := PackedVector2Array(ROAD_PTS)
	var sp := PackedVector2Array(SPUR_PTS)
	var cp := PackedVector2Array(CREEK_PTS)
	return {
		"splat_map": splat_tex,
		"splat_rect": base_rect,
		"road_pts": rp,
		"spur_pts": sp,
		"creek_pts": cp,
		"water_level": WATER_LEVEL,
	}
