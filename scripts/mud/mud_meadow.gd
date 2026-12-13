# Sunlit meadow & muddy track generator:
#   - Sculpted organic puddle basins dipping below water_level along the central muddy track
#   - ~5,600 multi-blade backlit golden-olive grass tufts parting cleanly around the player's boots
#   - Lush green spruce forest perimeter (snow_amount = 0.0), weathered muddy fallen logs, & wet stones
extends Node3D

const SPRUCE_SHADER := preload("res://shaders/snow/winter_spruce.gdshader")
const BARK_SHADER := preload("res://shaders/snow/winter_bark.gdshader")
const CANOPY_SHADOW_SHADER := preload("res://shaders/snow/canopy_shadow.gdshader")
const GRASS_SHADER := preload("res://shaders/mud/meadow_grass.gdshader")
const SNOW_WIND := preload("res://scripts/snow/snow_wind.gd")
const INTERACTIVE_GROUND := preload("res://scripts/snow/interactive_ground.gd")
const WINTER_FOREST := preload("res://scripts/snow/winter_forest.gd")

const SNOW_TEX := "res://assets/snow_forest/textures/"

const MESH_HEIGHT := 21.0
const MESH_SPREAD := 2.0
const ROAD_MUD := 0.058
const GROUND_STEP := 0.25
const VARIANTS := 2
const CELL := 10.0
const FOG_SOLID := 80.0

var wind: SNOW_WIND
var road_half_width := 3.5
var base_height_tex: ImageTexture
var base_rect := Vector4.ZERO

var _follow_player: Player
var _view_mats: Array[ShaderMaterial] = []
var _grass_mat: ShaderMaterial
var _see_on := 0.0


static func build(parent: Node3D, player_target: Player, ground: INTERACTIVE_GROUND, seed_val := 71309):
	var meadow := new()
	meadow.name = "MudMeadow"
	meadow._follow_player = player_target
	parent.add_child(meadow)
	meadow._populate(ground, seed_val)
	return meadow


func _process(delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	var focus := Vector3.ZERO
	if cam != null and _follow_player != null and is_instance_valid(_follow_player.character):
		focus = _follow_player.character.global_position + Vector3(0.0, 1.3, 0.0)
	_see_on = move_toward(_see_on, 1.0 if focus != Vector3.ZERO else 0.0, delta / 0.35)
	var cone := Vector2(4.6, 1.9) * _see_on
	for m in _view_mats:
		if focus != Vector3.ZERO:
			m.set_shader_parameter("see_focus", focus)
		m.set_shader_parameter("see_radius", cone)
	if _grass_mat != null and _follow_player != null and is_instance_valid(_follow_player.character):
		_grass_mat.set_shader_parameter("player_pos", _follow_player.character.global_position)


func _populate(ground: INTERACTIVE_GROUND, seed_val: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val

	var trees := _generate_tree_layout(rng)
	road_half_width = _compute_road_half_width(trees)

	var spruce_mat := ShaderMaterial.new()
	spruce_mat.shader = SPRUCE_SHADER
	spruce_mat.set_shader_parameter("twig", load(SNOW_TEX + "fir_tree_01_twig_rgba_2k.png"))
	spruce_mat.set_shader_parameter("twig_normal", load(SNOW_TEX + "fir_tree_01_twig_nor_gl_2k.jpg"))
	spruce_mat.set_shader_parameter("snow_amount", -2.0)
	spruce_mat.set_shader_parameter("snow", Color(0.08, 0.13, 0.05))
	spruce_mat.set_shader_parameter("needles", Color(0.032, 0.058, 0.030))
	spruce_mat.set_shader_parameter("needles_lit", Color(0.14, 0.21, 0.08))

	var bark_mat := ShaderMaterial.new()
	bark_mat.shader = BARK_SHADER
	bark_mat.set_shader_parameter("bark_albedo", load(SNOW_TEX + "pine_bark_diff_2k.jpg"))
	bark_mat.set_shader_parameter("bark_normal", load(SNOW_TEX + "pine_bark_nor_gl_2k.jpg"))
	bark_mat.set_shader_parameter("bark_rough", load(SNOW_TEX + "pine_bark_rough_2k.jpg"))
	bark_mat.set_shader_parameter("snow", Color(0.22, 0.26, 0.16))
	spruce_mat.set_shader_parameter("snow_amount", -2.0)
	bark_mat.set_shader_parameter("snow_amount", -2.0)

	_view_mats = [spruce_mat, bark_mat]

	wind = SNOW_WIND.new()
	wind.name = "Wind"
	var cone_mat := ShaderMaterial.new()
	cone_mat.shader = CANOPY_SHADOW_SHADER
	wind.materials.assign([spruce_mat, bark_mat, cone_mat])
	add_child(wind)

	var meshes := {}
	for high in [false, true]:
		for v in VARIANTS:
			meshes[[high, v]] = WINTER_FOREST._spruce_mesh(rng, 3.8 if high else 0.35, 0.0 if v == 0 else rng.randf_range(2.6, 3.6),
				spruce_mat, bark_mat)

	var placed := {}
	for key: Array in meshes:
		placed[key] = [] as Array[Transform3D]

	for t: Array in trees:
		var p: Vector3 = t[0]
		p.y += _rolling_hill_y(p.x, p.z)
		var spread: float = t[1]
		var low: float = t[3]
		var tall := rng.randf_range(12.0, 16.0) if (p.z > -20.0 and p.z < 46.0 and absf(p.x) > 14.0) else rng.randf_range(16.0, 24.0)
		var high := low > 2.0
		var k := tall / MESH_HEIGHT
		var w := spread / MESH_SPREAD * rng.randf_range(0.9, 1.12)
		var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(w, k, w))
		var variant := rng.randi() % VARIANTS
		if absf(p.x) - spread < road_half_width + 4.0:
			variant = 0
		(placed[[high, variant]] as Array[Transform3D]).append(Transform3D(basis, p))

	for key: Array in meshes:
		var cones := WINTER_FOREST._shadow_cones(3.8 if key[0] else 0.35, 0.0 if key[1] == 0 else 2.6, cone_mat)
		var cells := {}
		for tr: Transform3D in placed[key]:
			var at := Vector2i(floori(tr.origin.x / CELL), floori(tr.origin.z / CELL))
			if not cells.has(at):
				cells[at] = [] as Array[Transform3D]
			(cells[at] as Array[Transform3D]).append(tr)
		for at: Vector2i in cells:
			var label := "%s%d_%d_%d" % ["High" if key[0] else "Low", key[1], at.x, at.y]
			var trees_here := _multi("Spruces" + label, meshes[key], cells[at])
			trees_here.visibility_range_end = _past_fog(trees_here.multimesh.get_aabb())
			add_child(trees_here)
			var shade := _multi("CanopyShadow" + label, cones, cells[at])
			shade.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			add_child(shade)

	var coarse_ground := _build_ground_and_heightmap(trees, rng)
	coarse_ground.material_override = ground.get_coarse_material()
	add_child(coarse_ground)
	ground.set_forest_heightmap(base_height_tex, base_rect, road_half_width)

	_plant_meadow_grass(coarse_ground, ground.water_level, rng)
	_plant_stones_and_stumps(coarse_ground, rng)
	_plant_fallen_logs(coarse_ground)
	_build_trunk_colliders(trees)


func _generate_tree_layout(rng: RandomNumberGenerator) -> Array:
	var out: Array = []
	for z_idx in range(-44, 72, 5):
		var z := float(z_idx) + rng.randf_range(-1.3, 1.3)
		var right_half := 11.5
		var left_half := 15.0
		if z > 46.0:
			var f := clampf((z - 46.0) / 22.0, 0.0, 1.0)
			right_half = lerpf(11.5, 5.0, f)
			left_half = lerpf(15.0, 5.0, f)
		elif z < -22.0:
			var f := clampf((-22.0 - z) / 20.0, 0.0, 1.0)
			right_half = lerpf(11.5, 5.5, f)
			left_half = lerpf(15.0, 5.5, f)
		for side: float in [-1.0, 1.0]:
			var glade_half := left_half if side > 0.0 else right_half
			var edge_x := side * (glade_half + rng.randf_range(0.0, 3.0))
			out.append([Vector3(edge_x, 0.0, z), rng.randf_range(1.7, 2.5), rng.randf_range(0.24, 0.34), 0.35])
			for k in 2:
				var mx := side * rng.randf_range(glade_half + 4.0 + k * 7.0, glade_half + 10.5 + k * 8.0)
				var mz := z + rng.randf_range(-2.0, 2.0)
				var high := rng.randf() < 0.35
				out.append([Vector3(mx, 0.0, mz), rng.randf_range(1.8, 2.7), rng.randf_range(0.26, 0.38), 3.6 if high else 0.4])
	return out


func _compute_road_half_width(trees: Array) -> float:
	var best := INF
	for t: Array in trees:
		var p: Vector3 = t[0]
		if p.z >= -20.0 and p.z <= 44.0 and p.x < 0.0:
			best = minf(best, absf(p.x) - float(t[1]))
	return clampf(best - 0.35, 3.0, 7.8) if best < INF else 6.8


static func _puddle_dip(x: float, z: float) -> float:
	# Organic sculpted puddle basins right down the muddy path (+ small side pools)
	const POOLS := [
		[-0.18, -3.2, 1.15, 1.55, 0.042],
		[0.32, 0.85, 1.35, 1.85, 0.044],
		[-0.42, 5.4, 1.25, 1.95, 0.045],
		[0.24, 10.6, 1.45, 2.10, 0.046],
		[-0.28, 16.5, 1.30, 1.85, 0.044],
		[0.18, 23.0, 1.40, 2.20, 0.045],
		[-0.25, 29.5, 1.25, 1.75, 0.043],
		[2.15, -1.2, 0.90, 1.35, 0.036],
		[-2.20, 3.2, 0.95, 1.45, 0.036],
	]
	var dip := 0.0
	for p: Array in POOLS:
		var dx := (x - float(p[0])) / float(p[2])
		var dz := (z - float(p[1])) / float(p[3])
		var d2 := dx * dx + dz * dz
		if d2 < 2.2:
			dip = maxf(dip, float(p[4]) * exp(-d2 * 1.45))
	return dip


static func _rolling_hill_y(x: float, z: float) -> float:
	var far_z := maxf(smoothstep(40.0, 62.0, z), smoothstep(-20.0, -38.0, z))
	var side_x := smoothstep(9.0, 24.0, absf(x))
	var mask := clampf(maxf(far_z, side_x * 0.65), 0.0, 1.0)
	if mask <= 0.001:
		return 0.0
	var w1 := sin(x * 0.085 + 0.4) * cos(z * 0.075 - 0.3) * 0.5 + 0.5
	var w2 := sin(x * 0.19 - z * 0.14 + 1.1) * 0.5 + 0.5
	return mask * (0.42 + 1.15 * w1 + 0.38 * w2)


func _build_ground_and_heightmap(trees: Array, rng: RandomNumberGenerator) -> MeshInstance3D:
	var lo := Vector2(-42.0, -52.0)
	var hi := Vector2(42.0, 76.0)
	var cells := {}
	for t: Array in trees:
		var p: Vector3 = t[0]
		var c := Vector2i(floori(p.x / 4.0), floori(p.z / 4.0))
		if not cells.has(c):
			cells[c] = []
		cells[c].append(t)

	var nx := int((hi.x - lo.x) / GROUND_STEP) + 1
	var nz := int((hi.y - lo.y) / GROUND_STEP) + 1
	var seed_off := Vector2(rng.randf() * 100.0, rng.randf() * 100.0)
	var noise := FastNoiseLite.new()
	noise.seed = rng.randi()
	noise.frequency = 0.14

	var heights := PackedFloat32Array()
	heights.resize(nx * nz)
	var colors := PackedColorArray()
	colors.resize(nx * nz)
	var img := Image.create_empty(nx, nz, false, Image.FORMAT_RGF)

	for iz in nz:
		for ix in nx:
			var x := lo.x + ix * GROUND_STEP
			var z := lo.y + iz * GROUND_STEP
			var canopy := 0.0
			var c := Vector2i(floori(x / 4.0), floori(z / 4.0))
			for dz in range(-1, 2):
				for dx in range(-1, 2):
					for t: Array in cells.get(c + Vector2i(dx, dz), []):
						var p: Vector3 = t[0]
						var d := Vector2(x - p.x, z - p.z).length()
						canopy += clampf(1.0 - d / (float(t[1]) + 1.5), 0.0, 1.0)

			var wavy_edge := absf(x) - (2.3 + 0.45 * sin(z * 0.45 + 0.3) + 0.25 * cos(z * 0.9))
			var bank := smoothstep(0.0, 2.8, wavy_edge) * (0.09 + 0.045 * noise.get_noise_2d(x * 0.6 + seed_off.x, z * 0.6))
			var n := 0.014 * noise.get_noise_2d(x * 0.55 + seed_off.x, z * 0.55)
			var h := ROAD_MUD + n + bank + _rolling_hill_y(x, z) - _puddle_dip(x, z)
			h = maxf(h, 0.010)
			var can_clamped := clampf(canopy + smoothstep(0.1, 2.2, wavy_edge) * 0.55, 0.0, 1.0)
			heights[iz * nx + ix] = h
			colors[iz * nx + ix] = Color(can_clamped, bank, 0.0)
			img.set_pixel(ix, iz, Color(h, can_clamped, 0.0))

	base_height_tex = ImageTexture.create_from_image(img)
	var span_x := float(nx - 1) * GROUND_STEP
	var span_z := float(nz - 1) * GROUND_STEP
	base_rect = Vector4(lo.x - GROUND_STEP * 0.5, lo.y - GROUND_STEP * 0.5, span_x + GROUND_STEP, span_z + GROUND_STEP)

	var verts := PackedVector3Array()
	verts.resize(nx * nz)
	var normals := PackedVector3Array()
	normals.resize(nx * nz)
	for iz in nz:
		for ix in nx:
			var i := iz * nx + ix
			verts[i] = Vector3(lo.x + ix * GROUND_STEP, heights[i], lo.y + iz * GROUND_STEP)
			var hx := heights[iz * nx + mini(ix + 1, nx - 1)] - heights[iz * nx + maxi(ix - 1, 0)]
			var hz := heights[mini(iz + 1, nz - 1) * nx + ix] - heights[maxi(iz - 1, 0) * nx + ix]
			normals[i] = Vector3(-hx, 2.0 * GROUND_STEP, -hz).normalized()

	var indices := PackedInt32Array()
	indices.resize((nx - 1) * (nz - 1) * 6)
	var k := 0
	for iz in nz - 1:
		for ix in nx - 1:
			var i := iz * nx + ix
			indices[k] = i; indices[k + 1] = i + 1; indices[k + 2] = i + nx
			indices[k + 3] = i + 1; indices[k + 4] = i + nx + 1; indices[k + 5] = i + nx
			k += 6

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var node := MeshInstance3D.new()
	node.name = "ForestGround"
	node.mesh = mesh
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.set_meta(&"grid", [lo, nx, nz, heights])
	return node


func _plant_meadow_grass(ground: MeshInstance3D, water_lvl: float, rng: RandomNumberGenerator) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var grid: Array = ground.get_meta(&"grid")
	var lo: Vector2 = grid[0]
	var nx: int = grid[1]
	var nz: int = grid[2]
	var heights: PackedFloat32Array = grid[3]
	var sample_h := func(x: float, z: float) -> float:
		var gx := clampf((x - lo.x) / GROUND_STEP, 0.0, nx - 1.001)
		var gz := clampf((z - lo.y) / GROUND_STEP, 0.0, nz - 1.001)
		return heights[int(gz) * nx + int(gx)]

	_grass_mat = ShaderMaterial.new()
	_grass_mat.shader = GRASS_SHADER
	var base_sod_mesh := _base_sod_mesh(rng)
	base_sod_mesh.surface_set_material(0, _grass_mat)
	var clump_mesh := _dense_meadow_clump_mesh(rng)
	clump_mesh.surface_set_material(0, _grass_mat)
	var tall_mesh := _tall_seed_stalks_mesh(rng)
	tall_mesh.surface_set_material(0, _grass_mat)

	var sod_xf := {}
	var sod_cu := {}
	var clump_xf := {}
	var clump_cu := {}
	var tall_xf := {}
	var tall_cu := {}

	var colony_noise := FastNoiseLite.new()
	colony_noise.seed = rng.randi()
	colony_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	colony_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	colony_noise.fractal_octaves = 3
	colony_noise.frequency = 0.24

	var add_instance := func(xf_dict: Dictionary, cu_dict: Dictionary, x: float, z: float, min_s: float, max_s: float, seed_val: float) -> void:
		var h: float = sample_h.call(x, z)
		if h <= water_lvl + 0.008:
			return
		var sc := rng.randf_range(min_s, max_s)
		var b := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc * rng.randf_range(0.88, 1.22), sc * rng.randf_range(0.80, 1.28), sc * rng.randf_range(0.88, 1.22)))
		var at := Vector2i(floori(x / 8.0), floori(z / 8.0))
		if not xf_dict.has(at):
			xf_dict[at] = [] as Array[Transform3D]
			cu_dict[at] = [] as Array[Color]
		(xf_dict[at] as Array[Transform3D]).append(Transform3D(b, Vector3(x, h - 0.016, z)))
		(cu_dict[at] as Array[Color]).append(Color(seed_val, sc, 0.0, 1.0))

	# Continuous interlocking grass banks (jittered tight grid -> zero scattered single dots)
	for side: float in [-1.0, 1.0]:
		var z := -13.0
		while z <= 37.0:
			var edge := 0.78 + 0.30 * sin(z * 0.38 + side * 0.8)
			var dist := 0.0
			while dist <= 7.8:
				var x := side * (edge + dist)
				var jx := x + rng.randf_range(-0.075, 0.075)
				var jz := z + rng.randf_range(-0.085, 0.085)
				var col_n := colony_noise.get_noise_2d(jx, jz)
				var threshold := -0.12 if dist < 1.1 else -0.48
				if col_n > threshold:
					var bank_f := clampf(dist / 1.5, 0.55, 1.15)
					var s_val := clampf(0.5 + col_n * 0.8 + rng.randf_range(-0.18, 0.18), 0.0, 1.0)
					if dist < 4.5:
						add_instance.call(sod_xf, sod_cu, jx, jz, 0.85, 1.30, s_val)
					add_instance.call(clump_xf, clump_cu, jx, jz, 0.78 * bank_f, 1.25 * bank_f, s_val)
					if col_n > 0.14 and dist > 0.25 and rng.randf() < 0.45:
						add_instance.call(tall_xf, tall_cu, jx + rng.randf_range(-0.06, 0.06), jz + rng.randf_range(-0.06, 0.06), 0.85, 1.20, s_val)
				dist += lerpf(0.17, 0.44, clampf(dist / 4.2, 0.0, 1.0))
			z += 0.21

	# Tightly clustered mossy sod tussocks along dry verge margins (8-12 overlapping clumps per tussock)
	for _t in 18:
		var side := -1.0 if (_t % 2 == 0) else 1.0
		var cz := rng.randf_range(-9.0, 32.0)
		var cx := side * rng.randf_range(0.68, 1.35)
		if sample_h.call(cx, cz) <= water_lvl + 0.011:
			continue
		for _k in rng.randi_range(8, 12):
			var ang := rng.randf() * TAU
			var rad := sqrt(rng.randf()) * 0.22
			var px := cx + cos(ang) * rad
			var pz := cz + sin(ang) * rad
			if absf(px) < 0.52:
				continue
			var s_val := rng.randf()
			add_instance.call(sod_xf, sod_cu, px, pz, 0.75, 1.15, s_val)
			add_instance.call(clump_xf, clump_cu, px, pz, 0.65, 1.05, s_val)

	var spawn_grass_grid := func(prefix: String, mesh_res: ArrayMesh, xf_dict: Dictionary, cu_dict: Dictionary, vis_end: float, allow_shadow: bool) -> void:
		for at: Vector2i in xf_dict:
			var xforms: Array[Transform3D] = xf_dict[at]
			var customs: Array[Color] = cu_dict[at]
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_custom_data = true
			mm.mesh = mesh_res
			mm.instance_count = xforms.size()
			for i in xforms.size():
				mm.set_instance_transform(i, xforms[i])
				mm.set_instance_custom_data(i, customs[i])
			var node := MultiMeshInstance3D.new()
			node.name = "%s_%d_%d" % [prefix, at.x, at.y]
			node.multimesh = mm
			var near_track := allow_shadow and absf(float(at.x)) <= 1.1 and at.y >= -2 and at.y <= 5
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if near_track else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.visibility_range_end = vis_end
			node.extra_cull_margin = 1.0
			add_child(node)

	spawn_grass_grid.call("BaseSod", base_sod_mesh, sod_xf, sod_cu, 26.0, false)
	spawn_grass_grid.call("MeadowGrass", clump_mesh, clump_xf, clump_cu, 36.0, true)
	spawn_grass_grid.call("TallStalks", tall_mesh, tall_xf, tall_cu, 38.0, true)


static func _build_clump_mesh(rng: RandomNumberGenerator, blades: int, min_h: float, max_h: float, max_rad: float, min_w: float, max_w: float) -> ArrayMesh:
	const SEGS := 4
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var v_base := 0
	for b in blades:
		var ang := TAU * float(b) / float(blades) + rng.randf_range(-0.35, 0.35)
		var rad0 := rng.randf_range(0.008, max_rad)
		var dir := Vector2(cos(ang), sin(ang))
		var tilt_ang := ang + rng.randf_range(-0.4, 0.4)
		var tdir := Vector2(cos(tilt_ang), sin(tilt_ang))
		var perp := Vector3(-tdir.y, 0.0, tdir.x).normalized()
		var h := rng.randf_range(min_h, max_h)
		var arch := rng.randf_range(0.05, 0.19) * (h / maxf(max_h, 0.01))
		var droop := rng.randf_range(0.01, 0.065) * (h / maxf(max_h, 0.01))
		var w0 := rng.randf_range(min_w, max_w)
		var dry := clampf(rng.randf_range(-0.15, 1.15), 0.0, 1.0)
		var ao_base := lerpf(0.45, 1.0, rad0 / maxf(max_rad, 0.01))
		var col := Color(dry, clampf(h / maxf(max_h, 0.01), 0.0, 1.0), ao_base, 1.0)
		var p0 := Vector3(dir.x * rad0, 0.0, dir.y * rad0)
		for s in SEGS + 1:
			var f := float(s) / float(SEGS)
			var w := maxf(w0 * pow(1.0 - f, 0.9), 0.00035)
			var py := h * f - droop * f * f * f
			var cur := p0 + Vector3(tdir.x * arch * f * f, py, tdir.y * arch * f * f)
			var nrm := Vector3(tdir.x * (0.4 + 0.6 * f), 1.35 - 0.5 * f, tdir.y * (0.4 + 0.6 * f)).normalized()
			st.set_color(col)
			st.set_normal(nrm)
			st.set_uv(Vector2(0.0, f))
			st.add_vertex(cur - perp * w)
			st.set_color(col)
			st.set_normal(nrm)
			st.set_uv(Vector2(1.0, f))
			st.add_vertex(cur + perp * w)
		for s in SEGS:
			var i := v_base + s * 2
			st.add_index(i); st.add_index(i + 2); st.add_index(i + 1)
			st.add_index(i + 1); st.add_index(i + 2); st.add_index(i + 3)
		v_base += (SEGS + 1) * 2
	return st.commit()


static func _base_sod_mesh(rng: RandomNumberGenerator) -> ArrayMesh:
	return _build_clump_mesh(rng, 22, 0.06, 0.14, 0.14, 0.0024, 0.0044)


static func _dense_meadow_clump_mesh(rng: RandomNumberGenerator) -> ArrayMesh:
	return _build_clump_mesh(rng, 28, 0.14, 0.34, 0.105, 0.0024, 0.0045)


static func _tall_seed_stalks_mesh(rng: RandomNumberGenerator) -> ArrayMesh:
	return _build_clump_mesh(rng, 14, 0.34, 0.50, 0.085, 0.0020, 0.0036)


func _plant_stones_and_stumps(ground: MeshInstance3D, rng: RandomNumberGenerator) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var grid: Array = ground.get_meta(&"grid")
	var lo: Vector2 = grid[0]
	var nx: int = grid[1]
	var nz: int = grid[2]
	var heights: PackedFloat32Array = grid[3]
	var sample_h := func(x: float, z: float) -> float:
		var gx := clampf((x - lo.x) / GROUND_STEP, 0.0, nx - 1.001)
		var gz := clampf((z - lo.y) / GROUND_STEP, 0.0, nz - 1.001)
		return heights[int(gz) * nx + int(gx)]

	var stones: Array[Transform3D] = []
	for _i in 65:
		var z := rng.randf_range(-14.0, 38.0)
		var side := -1.0 if rng.randf() < 0.5 else 1.0
		var x := side * rng.randf_range(0.95, 5.2)
		var y: float = sample_h.call(x, z) - 0.03
		var s := Vector3(rng.randf_range(0.09, 0.34), rng.randf_range(0.05, 0.17), rng.randf_range(0.09, 0.30))
		var b := Basis.from_euler(Vector3(rng.randf_range(-0.2, 0.2), rng.randf() * TAU, rng.randf_range(-0.2, 0.2))).scaled(s)
		stones.append(Transform3D(b, Vector3(x, y, z)))

	var stone_node := _multi("MeadowStones", _wet_stone_mesh(), stones)
	stone_node.visibility_range_end = 42.0
	stone_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(stone_node)


static func _wet_stone_mesh() -> ArrayMesh:
	var sphere := SphereMesh.new()
	sphere.radius = 0.5
	sphere.height = 1.0
	sphere.radial_segments = 8
	sphere.rings = 5
	var src := ArrayMesh.new()
	src.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sphere.get_mesh_arrays())
	var mdt := MeshDataTool.new()
	mdt.create_from_surface(src, 0)
	for i in mdt.get_vertex_count():
		var v := mdt.get_vertex(i)
		var jitter := 0.80 + 0.28 * sin(v.x * 7.1 + v.z * 5.3) * cos(v.y * 6.7 - v.x * 4.2)
		v *= jitter
		v.y *= 0.72
		mdt.set_vertex(i, v)
		var wet_band := clampf(1.0 - (v.y + 0.25) * 1.8, 0.0, 1.0)
		mdt.set_vertex_color(i, Color(0.14, 0.12, 0.10).lerp(Color(0.075, 0.06, 0.045), wet_band))
	var mesh := ArrayMesh.new()
	mdt.commit_to_surface(mesh)
	var st := SurfaceTool.new()
	st.create_from(mesh, 0)
	st.generate_normals()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.32
	mat.metallic_specular = 0.55
	st.set_material(mat)
	return st.commit()


func _plant_fallen_logs(ground: MeshInstance3D) -> void:
	var grid: Array = ground.get_meta(&"grid")
	var lo: Vector2 = grid[0]
	var nx: int = grid[1]
	var nz: int = grid[2]
	var heights: PackedFloat32Array = grid[3]
	var sample_h := func(x: float, z: float) -> float:
		var gx := clampi(int((x - lo.x) / GROUND_STEP), 0, nx - 1)
		var gz := clampi(int((z - lo.y) / GROUND_STEP), 0, nz - 1)
		return heights[gz * nx + gx]

	var log_mat := StandardMaterial3D.new()
	log_mat.albedo_texture = load(SNOW_TEX + "pine_bark_diff_2k.jpg")
	log_mat.normal_enabled = true
	log_mat.normal_texture = load(SNOW_TEX + "pine_bark_nor_gl_2k.jpg")
	log_mat.roughness_texture = load(SNOW_TEX + "pine_bark_rough_2k.jpg")
	log_mat.vertex_color_use_as_albedo = true
	log_mat.roughness = 0.72

	var specs := [
		["FallenLogA", Vector3(-3.8, 0.0, 12.5), 0.24, 2.9, 0.22],
		["FallenLogB", Vector3(4.0, 0.0, 23.0), -0.32, 3.2, 0.24],
	]
	for s in specs:
		var pos: Vector3 = s[1]
		var length: float = s[3]
		var rad: float = s[4]
		var y: float = sample_h.call(pos.x, pos.z) + rad * 0.28
		var body := StaticBody3D.new()
		body.name = s[0]
		body.position = Vector3(pos.x, y, pos.z)
		body.rotation.y = s[2]
		add_child(body)

		var box := BoxShape3D.new()
		box.size = Vector3(length, rad * 1.9, rad * 1.9)
		var col := CollisionShape3D.new()
		col.shape = box
		body.add_child(col)

		var mi := MeshInstance3D.new()
		mi.mesh = _muddy_log_mesh(length, rad)
		mi.material_override = log_mat
		body.add_child(mi)


static func _muddy_log_mesh(length: float, radius: float) -> ArrayMesh:
	const RINGS := 10
	const SIDES := 12
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for r_idx in RINGS + 1:
		var f := float(r_idx) / float(RINGS)
		var x := (f - 0.5) * length
		var taper := lerpf(1.08, 0.80, f)
		var bend_y := sin(f * PI) * 0.04
		var bend_z := sin(f * PI * 1.4) * 0.06
		for s_idx in SIDES + 1:
			var a := TAU * float(s_idx) / float(SIDES)
			var ny := sin(a)
			var nz := cos(a)
			var rad := radius * taper * (1.0 + 0.06 * sin(a * 3.0 + f * 7.0))
			var moss_top := clampf(ny * 1.1 - 0.25, 0.0, 1.0)
			var col := Color(0.22, 0.18, 0.14).lerp(Color(0.28, 0.34, 0.16), moss_top * 0.65)
			st.set_color(col)
			st.set_uv(Vector2(float(s_idx) / float(SIDES), f * 2.5))
			st.add_vertex(Vector3(x, bend_y + ny * rad, bend_z + nz * rad))
	for r_idx in RINGS:
		for s_idx in SIDES:
			var i := r_idx * (SIDES + 1) + s_idx
			var j := i + SIDES + 1
			st.add_index(i); st.add_index(i + 1); st.add_index(j)
			st.add_index(i + 1); st.add_index(j + 1); st.add_index(j)
	for end_side in [-1.0, 1.0]:
		var f := 0.0 if end_side < 0.0 else 1.0
		var x := (f - 0.5) * length
		var rad := radius * lerpf(1.08, 0.80, f)
		var by := sin(f * PI) * 0.04
		var bz := sin(f * PI * 1.4) * 0.06
		var c_idx := (RINGS + 1) * (SIDES + 1) + (0 if end_side < 0.0 else SIDES + 2)
		st.set_color(Color(0.34, 0.25, 0.18))
		st.set_uv(Vector2(0.5, 0.5))
		st.add_vertex(Vector3(x + end_side * 0.02, by, bz))
		for s_idx in SIDES + 1:
			var a := TAU * float(s_idx) / float(SIDES)
			var r_end := rad * (1.0 + 0.06 * sin(a * 3.0 + f * 7.0))
			st.set_color(Color(0.28, 0.20, 0.14))
			st.set_uv(Vector2(0.5 + 0.4 * cos(a), 0.5 + 0.4 * sin(a)))
			st.add_vertex(Vector3(x, by + sin(a) * r_end, bz + cos(a) * r_end))
		for s_idx in SIDES:
			if end_side < 0.0:
				st.add_index(c_idx); st.add_index(c_idx + 1 + s_idx + 1); st.add_index(c_idx + 1 + s_idx)
			else:
				st.add_index(c_idx); st.add_index(c_idx + 1 + s_idx); st.add_index(c_idx + 1 + s_idx + 1)
	st.generate_normals()
	return st.commit()


func _build_trunk_colliders(trees: Array) -> void:
	var bodies := StaticBody3D.new()
	bodies.name = "TrunkBodies"
	add_child(bodies)
	for t: Array in trees:
		var shape := CylinderShape3D.new()
		shape.radius = t[2]
		shape.height = 4.0
		var col := CollisionShape3D.new()
		col.shape = shape
		col.position = (t[0] as Vector3) + Vector3(0.0, 2.0, 0.0)
		bodies.add_child(col)


static func _multi(label: String, mesh: Mesh, transforms: Array[Transform3D]) -> MultiMeshInstance3D:
	var multi := MultiMesh.new()
	multi.transform_format = MultiMesh.TRANSFORM_3D
	multi.mesh = mesh
	multi.instance_count = transforms.size()
	for i in transforms.size():
		multi.set_instance_transform(i, transforms[i])
	var node := MultiMeshInstance3D.new()
	node.name = label
	node.multimesh = multi
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.extra_cull_margin = 1.0
	return node


static func _past_fog(bounds: AABB) -> float:
	var across := Vector2(bounds.size.x, bounds.size.z).length() * 0.5
	var centre_y := bounds.get_center().y
	var up := maxf(absf(centre_y), absf(12.0 - centre_y))
	return Vector2(FOG_SOLID + across, up).length()
