# Alpine Outpost foliage & backdrop generator:
#   - Snow-dusted Norwegian spruce forest perimeter & NW Snowy Pine Grove (reusing WinterForest meshes/wind)
#   - Distant snow-capped mountain ridge ring
#   - Organic clumped alpine grass tufts driven by AlpineTerrain's B grass-clump channel (parting around boots)
#   - Snow-capped boulders, cut logging stumps, frosted brush, & traversable fallen logs
class_name AlpineFoliage
extends Node3D

const ALPINE_TERRAIN := preload("res://scripts/alpine/alpine_terrain.gd")
const SPRUCE_SHADER := preload("res://shaders/alpine/alpine_spruce.gdshader")
const BARK_SHADER := preload("res://shaders/snow/winter_bark.gdshader")
const CANOPY_SHADOW_SHADER := preload("res://shaders/snow/canopy_shadow.gdshader")
const MOUNTAIN_SHADER := preload("res://shaders/alpine/alpine_mountain.gdshader")
const GRASS_SHADER := preload("res://shaders/mud/meadow_grass.gdshader")
const SNOW_WIND := preload("res://scripts/snow/snow_wind.gd")
const WINTER_FOREST := preload("res://scripts/snow/winter_forest.gd")
const MUD_MEADOW := preload("res://scripts/mud/mud_meadow.gd")

const TEX := "res://assets/snow_forest/textures/"
const MESH_HEIGHT := 21.0
const MESH_SPREAD := 2.0
const VARIANTS := 2
const CELL := 12.0
const FOG_SOLID := 105.0

var wind: SNOW_WIND
var tree_list: Array = []

var _follow_player: Player
var _view_mats: Array[ShaderMaterial] = []
var _grass_mat: ShaderMaterial
var _see_on := 0.0


func _process(delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	var focus := Vector3.ZERO
	if cam != null and _follow_player != null and is_instance_valid(_follow_player.character):
		focus = _follow_player.character.global_position + Vector3(0.0, 1.3, 0.0)
	_see_on = move_toward(_see_on, 1.0 if focus != Vector3.ZERO else 0.0, delta / 0.35)
	var cone := Vector2(2.6, 1.1) * _see_on
	for m in _view_mats:
		if focus != Vector3.ZERO:
			m.set_shader_parameter("see_focus", focus)
		m.set_shader_parameter("see_radius", cone)
	if _grass_mat != null and _follow_player != null and is_instance_valid(_follow_player.character):
		_grass_mat.set_shader_parameter("player_pos", _follow_player.character.global_position)


func generate_tree_list(terrain: ALPINE_TERRAIN, seed_val := 84721) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var trees: Array = []

	var clear_of_features := func(p: Vector2) -> bool:
		# Keep road corridor, yard spur, creek crossing, yard clearing, and NW tower clear
		var r_d := float(ALPINE_TERRAIN._polyline_info(p, ALPINE_TERRAIN.ROAD_PTS)[0])
		if r_d < 4.7:
			return false
		var s_d := float(ALPINE_TERRAIN._polyline_info(p, ALPINE_TERRAIN.SPUR_PTS)[0])
		if s_d < 4.0 and p.x < 19.5:
			return false
		var c_d := float(ALPINE_TERRAIN._polyline_info(p, ALPINE_TERRAIN.CREEK_PTS)[0])
		if c_d < 3.6:
			return false
		# Tight active Logging Yard, Sawmill Dock & Shed clearing
		if p.x > -4.5 and p.x < 29.0 and p.y > 1.0 and p.y < 31.5:
			return false
		# Relocated NW Lookout Tower & clear sightline toward creek ford
		if p.distance_to(Vector2(-18.5, -10.5)) < 6.6:
			return false
		var tower_sight := float(ALPINE_TERRAIN._polyline_info(p, [Vector2(-8.0, 2.0), Vector2(-18.5, -10.5)])[0])
		if tower_sight < 4.2:
			return false
		# West snowy timber-felling & traversal glade (SlideTrunk_Glade + Hurdle logs)
		if p.x > -20.5 and p.x < -5.0 and p.y > -6.5 and p.y < 14.5:
			return false
		# Tightened patrol route clearances
		var patrol_pts: Array[Vector2] = [
			Vector2(-24.0, 14.0), Vector2(-26.0, -2.0), Vector2(-21.0, -18.0), Vector2(-8.0, -22.0), Vector2(6.0, -22.0),
			Vector2(-10.0, 28.0), Vector2(12.0, 30.0), Vector2(26.0, 24.0), Vector2(28.0, 8.0), Vector2(20.0, -6.0),
		]
		for i in patrol_pts.size():
			if p.distance_to(patrol_pts[i]) < 3.4:
				return false
		return true

	var edge_noise := FastNoiseLite.new()
	edge_noise.seed = seed_val + 91
	edge_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	edge_noise.frequency = 0.032

	var add_tree_if_valid := func(x: float, z: float, spread_min: float, spread_max: float, high_prob: float, force_y := -999.0) -> void:
		var p2 := Vector2(x, z)
		if force_y < -500.0 and not clear_of_features.call(p2):
			return
		# Enforce minimum spacing so trunks never overlap
		for t: Array in trees:
			var tp: Vector3 = t[0]
			if Vector2(tp.x, tp.z).distance_to(p2) < 3.0:
				return
		var spread := rng.randf_range(spread_min, spread_max)
		var trunk_r := rng.randf_range(0.24, 0.36)
		var near_clearing := p2.length() < 40.0
		var bare := 3.4 if rng.randf() < high_prob else (1.25 if near_clearing else 0.35)
		var y := force_y if force_y > -500.0 else (terrain.bank_height_at(x, z) - 0.10)
		# Keep ENE sunward corridor slightly shorter (11-14.5 m) so warm afternoon sun floods the clearing
		var sun_corridor := (x > 14.0 and z < 16.0 and z > -32.0)
		var tall := rng.randf_range(11.0, 14.5) if sun_corridor else rng.randf_range(16.0, 23.5)
		var snow_tier := 1 if rng.randf() < 0.36 else 0
		trees.append([Vector3(x, y, z), spread, trunk_r, bare, tall, snow_tier])

	# 1) Tight organic radial perimeter alpine forest belt framing the camp closely (r = 28..96 m)
	for gz in range(-96, 98, 5):
		for gx in range(-96, 98, 5):
			var p2 := Vector2(float(gx), float(gz))
			var rad := p2.length()
			var warp := edge_noise.get_noise_2d(float(gx), float(gz)) * 8.0
			var eff_r := rad + warp
			if eff_r < 28.0 or rad > 96.0:
				continue
			var jx := float(gx) + rng.randf_range(-2.0, 2.0)
			var jz := float(gz) + rng.randf_range(-2.0, 2.0)
			var density := 0.90 if eff_r > 35.0 else 0.72
			if rad > 56.0:
				var outer_p := 0.56 if rad < 78.0 else 0.34
				if rng.randf() < outer_p:
					var fy := _mountain_height_at(jx, jz) - 0.55
					add_tree_if_valid.call(jx, jz, 2.2, 3.2, 0.15, fy)
			elif rng.randf() < density:
				add_tree_if_valid.call(jx, jz, 1.9, 2.8, 0.28)

	# 2) Tight framing spruce pockets hugging the clearing perimeter (spawn flanking pines, NW tower grove, SE border)
	var nw_pockets: Array[Vector4] = [
		Vector4(-31.0, -14.0, 6.0, 9.0),
		Vector4(-16.0, -24.0, 8.0, 6.0),
		Vector4(-28.0, 12.0, 5.0, 10.0),
		Vector4(-32.0, 24.0, 5.0, 8.0),
		Vector4(4.0, -24.0, 10.0, 6.0),
		Vector4(-12.0, 34.0, 9.0, 5.0),
		Vector4(30.0, 14.0, 5.0, 14.0),
		Vector4(20.0, 32.0, 10.0, 5.0),
	]
	for pk: Vector4 in nw_pockets:
		var count := int(pk.z * pk.w * 0.14)
		for _i in count:
			var px := pk.x + rng.randf_range(-pk.z, pk.z)
			var pz := pk.y + rng.randf_range(-pk.w, pk.w)
			add_tree_if_valid.call(px, pz, 1.7, 2.4, 0.25)

	tree_list = trees
	return trees


func populate(player_target: Player, terrain: ALPINE_TERRAIN, blocked_check: Callable, seed_val := 84721) -> void:
	_follow_player = player_target
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val

	if tree_list.is_empty():
		generate_tree_list(terrain, seed_val)

	_build_spruce_forest(rng)
	_build_mountain_backdrop(rng)
	_build_clumped_grass(terrain, blocked_check, rng)
	_build_ground_dressing(terrain, blocked_check, rng)
	_build_trunk_colliders()


func _build_spruce_forest(rng: RandomNumberGenerator) -> void:
	var spruce_heavy := ShaderMaterial.new()
	spruce_heavy.shader = SPRUCE_SHADER
	spruce_heavy.set_shader_parameter("twig", load(TEX + "fir_tree_01_twig_rgba_2k.png"))
	spruce_heavy.set_shader_parameter("twig_normal", load(TEX + "fir_tree_01_twig_nor_gl_2k.jpg"))
	spruce_heavy.set_shader_parameter("snow_amount", 0.30)

	var spruce_thaw := ShaderMaterial.new()
	spruce_thaw.shader = SPRUCE_SHADER
	spruce_thaw.set_shader_parameter("twig", load(TEX + "fir_tree_01_twig_rgba_2k.png"))
	spruce_thaw.set_shader_parameter("twig_normal", load(TEX + "fir_tree_01_twig_nor_gl_2k.jpg"))
	spruce_thaw.set_shader_parameter("snow_amount", 0.22)

	var bark_mat := ShaderMaterial.new()
	bark_mat.shader = BARK_SHADER
	bark_mat.set_shader_parameter("bark_albedo", load(TEX + "pine_bark_diff_2k.jpg"))
	bark_mat.set_shader_parameter("bark_normal", load(TEX + "pine_bark_nor_gl_2k.jpg"))
	bark_mat.set_shader_parameter("bark_rough", load(TEX + "pine_bark_rough_2k.jpg"))
	bark_mat.set_shader_parameter("snow", Color(0.68, 0.72, 0.78))

	_view_mats = [spruce_heavy, spruce_thaw, bark_mat]

	wind = SNOW_WIND.new()
	wind.name = "Wind"
	wind.calm = 0.20
	wind.swell = 0.08
	wind.gust_peak = Vector2(0.36, 0.52)
	var cone_mat := ShaderMaterial.new()
	cone_mat.shader = CANOPY_SHADOW_SHADER
	wind.materials.assign([spruce_heavy, spruce_thaw, bark_mat, cone_mat])
	add_child(wind)

	var meshes := {}
	for tier in [0, 1]:
		var smat := spruce_heavy if tier == 0 else spruce_thaw
		for high in [false, true]:
			for v in VARIANTS:
				meshes[[tier, high, v]] = _alpine_spruce_mesh(
					rng,
					3.6 if high else 0.32,
					0.0 if v == 0 else rng.randf_range(2.2, 3.2),
					smat,
					bark_mat
				)

	var placed := {}
	for key: Array in meshes:
		placed[key] = [] as Array[Transform3D]

	var root_mounds: Array[Transform3D] = []
	for t: Array in tree_list:
		var p: Vector3 = t[0]
		var spread: float = t[1]
		var bare: float = t[3]
		var tall: float = t[4]
		var tier: int = t[5]
		var high := bare > 2.0
		var k := tall / MESH_HEIGHT
		var w := spread / MESH_SPREAD * rng.randf_range(0.95, 1.18)
		var lean_x := rng.randf_range(-0.045, 0.045)
		var lean_z := rng.randf_range(-0.045, 0.045)
		var basis := Basis.from_euler(Vector3(lean_x, rng.randf() * TAU, lean_z)).scaled(Vector3(w, k, w))
		var variant := rng.randi() % VARIANTS
		(placed[[tier, high, variant]] as Array[Transform3D]).append(Transform3D(basis, p))

		# Sculpted snowdrift collar around inner-basin tree roots so trunks never stab straight into flat snow
		if Vector2(p.x, p.z).length() < 68.0:
			var m_sc := rng.randf_range(0.85, 1.35)
			var mb := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(m_sc * 1.45, m_sc * 0.36, m_sc * 1.35))
			root_mounds.append(Transform3D(mb, p + Vector3(0.0, 0.06, 0.0)))

		# Juvenile spruce saplings tucked around tree bases
		if not high and Vector2(p.x, p.z).length() < 74.0 and rng.randf() < 0.48:
			for _i in rng.randi_range(0, 2):
				var a := rng.randf() * TAU
				var at := p + Vector3(cos(a), 0.0, sin(a)) * rng.randf_range(1.1, spread * 0.95)
				var s := rng.randf_range(0.10, 0.19)
				(placed[[tier, false, 0]] as Array[Transform3D]).append(
					Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s * 1.40, s, s * 1.40)), at)
				)

	if not root_mounds.is_empty():
		var snow_collar := _multi("TreeRootSnowMounds", _snow_mound_mesh(), root_mounds)
		snow_collar.visibility_range_end = 95.0
		add_child(snow_collar)

	for key: Array in meshes:
		var xforms: Array[Transform3D] = placed[key]
		if xforms.is_empty():
			continue
		var cones := WINTER_FOREST._shadow_cones(3.8 if key[1] else 0.35, 0.0 if key[2] == 0 else 2.6, cone_mat)
		var cells := {}
		for tr: Transform3D in xforms:
			var at := Vector2i(floori(tr.origin.x / CELL), floori(tr.origin.z / CELL))
			if not cells.has(at):
				cells[at] = [] as Array[Transform3D]
			(cells[at] as Array[Transform3D]).append(tr)
		for at: Vector2i in cells:
			var label := "T%d_%s%d_%d_%d" % [key[0], "High" if key[1] else "Low", key[2], at.x, at.y]
			var trees_here := _multi("Spruces_" + label, meshes[key], cells[at])
			trees_here.visibility_range_end = 130.0
			add_child(trees_here)
			var shade := _multi("CanopyShadow_" + label, cones, cells[at])
			shade.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			shade.visibility_range_end = 92.0
			add_child(shade)


static func _mountain_noise() -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = 44219
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	n.fractal_octaves = 6
	n.fractal_lacunarity = 2.2
	n.fractal_gain = 0.54
	n.frequency = 0.0072
	return n


static func _mountain_height_at(x: float, z: float, m_noise: FastNoiseLite = null) -> float:
	var rad := Vector2(x, z).length()
	if rad <= 52.0:
		return 0.0
	var n_obj := m_noise if m_noise != null else _mountain_noise()
	var t_valley := smoothstep(52.0, 150.0, rad)
	var t_fall := 1.0 - smoothstep(290.0, 400.0, rad)
	var roll := clampf(n_obj.get_noise_2d(x * 0.6, z * 0.6) * 0.5 + 0.5, 0.0, 1.0)
	var h := t_valley * (5.5 + 10.0 * roll)
	return h * t_fall


func _build_mountain_backdrop(_rng: RandomNumberGenerator) -> void:
	if DisplayServer.get_name() == "headless":
		return

	var m_noise := _mountain_noise()
	const SEGMENTS := 160
	const RADII := [44.0, 58.0, 80.0, 108.0, 142.0, 185.0, 235.0, 300.0, 380.0]
	var rings := RADII.size()

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for r_idx in rings:
		var rad: float = RADII[r_idx]
		for s_idx in SEGMENTS + 1:
			var a := TAU * float(s_idx) / float(SEGMENTS)
			var pos_xz := Vector2(cos(a), sin(a)) * rad
			var h := _mountain_height_at(pos_xz.x, pos_xz.y, m_noise)
			if r_idx == 0:
				h = -0.55
			elif r_idx == 1:
				h = maxf(h, 0.40)
			st.set_uv(Vector2(float(s_idx) / float(SEGMENTS) * 28.0, float(r_idx) / float(rings) * 10.0))
			st.add_vertex(Vector3(pos_xz.x, h, pos_xz.y))

	# Upward/inward-facing winding order
	for r_idx in rings - 1:
		for s_idx in SEGMENTS:
			var i := r_idx * (SEGMENTS + 1) + s_idx
			var j := i + SEGMENTS + 1
			st.add_index(i); st.add_index(j); st.add_index(i + 1)
			st.add_index(i + 1); st.add_index(j); st.add_index(j + 1)
	st.generate_normals()

	var mat := ShaderMaterial.new()
	mat.shader = MOUNTAIN_SHADER
	mat.set_shader_parameter("snow_albedo", load(TEX + "snow_02_diff_2k.jpg"))
	mat.set_shader_parameter("snow_normal", load(TEX + "snow_02_nor_gl_2k.jpg"))
	mat.set_shader_parameter("rock_albedo", load("res://assets/mud_meadow/textures/brown_mud_02_diff_2k.jpg"))
	mat.set_shader_parameter("rock_normal", load("res://assets/mud_meadow/textures/brown_mud_02_nor_gl_2k.jpg"))
	st.set_material(mat)

	var mtn := MeshInstance3D.new()
	mtn.name = "AlpineMountainRing"
	mtn.mesh = st.commit()
	mtn.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mtn)


func _build_clumped_grass(terrain: ALPINE_TERRAIN, blocked_check: Callable, rng: RandomNumberGenerator) -> void:
	if DisplayServer.get_name() == "headless":
		return
	_grass_mat = ShaderMaterial.new()
	_grass_mat.shader = GRASS_SHADER
	_grass_mat.set_shader_parameter("wind_speed", 1.65)
	_grass_mat.set_shader_parameter("wind_strength", 0.065)

	var base_sod_mesh := MUD_MEADOW._base_sod_mesh(rng)
	base_sod_mesh.surface_set_material(0, _grass_mat)
	var clump_mesh := MUD_MEADOW._dense_meadow_clump_mesh(rng)
	clump_mesh.surface_set_material(0, _grass_mat)
	var tall_mesh := MUD_MEADOW._tall_seed_stalks_mesh(rng)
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
	colony_noise.frequency = 0.34

	var add_tuft := func(xf_dict: Dictionary, cu_dict: Dictionary, x: float, z: float, min_s: float, max_s: float, seed_val: float) -> void:
		var s: Dictionary = terrain.sample(x, z)
		if float(s.height) <= ALPINE_TERRAIN.WATER_LEVEL + 0.007:
			return
		if float(s.snow) > 0.60 or float(s.rut_depth) > 0.014:
			return
		if terrain.is_under_shed(x, z):
			return
		if blocked_check.is_valid() and bool(blocked_check.call(x, z)):
			return
		var sc := rng.randf_range(min_s, max_s)
		var b := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(
			sc * rng.randf_range(0.86, 1.24),
			sc * rng.randf_range(0.76, 1.22),
			sc * rng.randf_range(0.86, 1.24)
		))
		var at := Vector2i(floori(x / 10.0), floori(z / 10.0))
		if not xf_dict.has(at):
			xf_dict[at] = [] as Array[Transform3D]
			cu_dict[at] = [] as Array[Color]
		(xf_dict[at] as Array[Transform3D]).append(Transform3D(b, Vector3(x, float(s.height) - 0.015, z)))
		# Bias grass tint slightly dry/olive for late-afternoon alpine thaw
		var thaw_seed := clampf(seed_val * 0.7 + 0.25, 0.0, 1.0)
		(cu_dict[at] as Array[Color]).append(Color(thaw_seed, sc, 0.0, 1.0))

	# 1) Road & Creek embankment colonies driven strictly by AlpineTerrain's B grass-clump channel
	var z := -38.0
	while z <= 40.0:
		var x := -40.0
		while x <= 40.0:
			var jx := x + rng.randf_range(-0.09, 0.09)
			var jz := z + rng.randf_range(-0.09, 0.09)
			var s: Dictionary = terrain.sample(jx, jz)
			var g_dens: float = s.grass
			if g_dens > 0.24:
				var col_n := colony_noise.get_noise_2d(jx, jz)
				if col_n > (0.24 - g_dens * 0.42):
					var s_val := clampf(0.5 + col_n * 0.7 + rng.randf_range(-0.18, 0.18), 0.0, 1.0)
					var dens_sc := lerpf(0.68, 1.12, g_dens)
					add_tuft.call(sod_xf, sod_cu, jx, jz, 0.70 * dens_sc, 1.14 * dens_sc, s_val)
					add_tuft.call(clump_xf, clump_cu, jx, jz, 0.68 * dens_sc, 1.14 * dens_sc, s_val)
					if col_n > 0.18 and rng.randf() < 0.34:
						add_tuft.call(tall_xf, tall_cu, jx + rng.randf_range(-0.05, 0.05), jz + rng.randf_range(-0.05, 0.05), 0.75, 1.08, s_val)
			x += 0.25
		z += 0.25

	# 2) Tightly clustered tussock bunches along mud road central grassy spine & road verges
	for _t in 85:
		var idx := rng.randi_range(1, ALPINE_TERRAIN.ROAD_PTS.size() - 2)
		var a := ALPINE_TERRAIN.ROAD_PTS[idx]
		var b := ALPINE_TERRAIN.ROAD_PTS[idx + 1]
		var center := a.lerp(b, rng.randf())
		var tang := (b - a).normalized()
		var perp := Vector2(-tang.y, tang.x)
		# Place on central spine (~0 m) OR left/right road bank (1.6 - 2.9 m)
		var lat := rng.randf_range(-0.24, 0.24) if rng.randf() < 0.48 else (1.0 if rng.randf() < 0.5 else -1.0) * rng.randf_range(1.65, 2.95)
		var anchor := center + perp * lat
		var sa: Dictionary = terrain.sample(anchor.x, anchor.y)
		if float(sa.height) <= ALPINE_TERRAIN.WATER_LEVEL + 0.008 or float(sa.snow) > 0.55:
			continue
		for _k in rng.randi_range(8, 15):
			var ang := rng.randf() * TAU
			var rad := sqrt(rng.randf()) * 0.26
			var px := anchor.x + cos(ang) * rad
			var pz := anchor.y + sin(ang) * rad
			var s_val := rng.randf()
			add_tuft.call(sod_xf, sod_cu, px, pz, 0.72, 1.12, s_val)
			add_tuft.call(clump_xf, clump_cu, px, pz, 0.65, 1.08, s_val)

	var spawn_grid := func(prefix: String, mesh_res: ArrayMesh, xf_dict: Dictionary, cu_dict: Dictionary, vis_end: float, allow_shadow: bool) -> void:
		for at: Vector2i in xf_dict:
			var xforms: Array[Transform3D] = xf_dict[at]
			var customs: Array[Color] = cu_dict[at]
			if xforms.is_empty():
				continue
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
			var in_core := allow_shadow and absf(float(at.x)) <= 5 and absf(float(at.y)) <= 5
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if in_core else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.visibility_range_end = vis_end
			node.extra_cull_margin = 1.0
			add_child(node)

	spawn_grid.call("BaseSod", base_sod_mesh, sod_xf, sod_cu, 36.0, false)
	spawn_grid.call("AlpineGrass", clump_mesh, clump_xf, clump_cu, 56.0, true)
	spawn_grid.call("TallStalks", tall_mesh, tall_xf, tall_cu, 58.0, true)


func _build_ground_dressing(terrain: ALPINE_TERRAIN, blocked_check: Callable, rng: RandomNumberGenerator) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var boulders: Array[Transform3D] = []
	var wet_stones: Array[Transform3D] = []
	var stumps: Array[Transform3D] = []
	var brush: Array[Transform3D] = []
	var branches: Array[Transform3D] = []

	# Distant snow-capped boulders out in the perimeter forest
	for _i in 24:
		var x := rng.randf_range(-38.0, 38.0)
		var z := rng.randf_range(-38.0, 38.0)
		if maxf(absf(x), absf(z)) < 22.0:
			continue
		var s: Dictionary = terrain.sample(x, z)
		if float(s.snow) < 0.55 or (blocked_check.is_valid() and bool(blocked_check.call(x, z))):
			continue
		var r_d := float(ALPINE_TERRAIN._polyline_info(Vector2(x, z), ALPINE_TERRAIN.ROAD_PTS)[0])
		if r_d < 5.5:
			continue
		var sc := rng.randf_range(0.65, 1.40)
		var b := Basis.from_euler(Vector3(rng.randf_range(-0.16, 0.16), rng.randf() * TAU, rng.randf_range(-0.16, 0.16))) \
			.scaled(Vector3(sc * rng.randf_range(0.95, 1.4), sc * rng.randf_range(0.65, 1.0), sc * rng.randf_range(0.95, 1.35)))
		boulders.append(Transform3D(b, Vector3(x, float(s.height) - 0.14, z)))

	# Wet river stones along the Creek Ford banks & road verges
	for _i in 44:
		var p_idx := rng.randi_range(0, ALPINE_TERRAIN.CREEK_PTS.size() - 2)
		var pt := ALPINE_TERRAIN.CREEK_PTS[p_idx].lerp(ALPINE_TERRAIN.CREEK_PTS[p_idx + 1], rng.randf())
		pt += Vector2(rng.randf_range(-3.0, 3.0), rng.randf_range(-3.0, 3.0))
		var s: Dictionary = terrain.sample(pt.x, pt.y)
		if blocked_check.is_valid() and bool(blocked_check.call(pt.x, pt.y)):
			continue
		var st_s := Vector3(rng.randf_range(0.10, 0.34), rng.randf_range(0.05, 0.16), rng.randf_range(0.10, 0.30))
		var b := Basis.from_euler(Vector3(rng.randf_range(-0.2, 0.2), rng.randf() * TAU, rng.randf_range(-0.2, 0.2))).scaled(st_s)
		wet_stones.append(Transform3D(b, Vector3(pt.x, float(s.height) - 0.03, pt.y)))

	# Perimeter stumps around the treeline
	for _i in 16:
		var x := rng.randf_range(-36.0, 36.0)
		var z := rng.randf_range(-36.0, 36.0)
		if maxf(absf(x), absf(z)) < 24.0:
			continue
		var s: Dictionary = terrain.sample(x, z)
		if float(s.mud) > 0.45 or terrain.is_under_shed(x, z) or (blocked_check.is_valid() and bool(blocked_check.call(x, z))):
			continue
		var r_d := float(ALPINE_TERRAIN._polyline_info(Vector2(x, z), ALPINE_TERRAIN.ROAD_PTS)[0])
		if r_d < 5.0:
			continue
		var sc := rng.randf_range(0.62, 1.05)
		var b := Basis.from_euler(Vector3(rng.randf_range(-0.07, 0.07), rng.randf() * TAU, rng.randf_range(-0.07, 0.07))) \
			.scaled(Vector3(sc, sc * rng.randf_range(0.68, 1.05), sc))
		stumps.append(Transform3D(b, Vector3(x, float(s.height) - 0.12, z)))

	# Subtle delicate winter understory twigs clustered near the treeline & shaded banks
	var shrubs: Array[Transform3D] = []
	for _i in 135:
		var x := rng.randf_range(-38.0, 38.0)
		var z := rng.randf_range(-38.0, 38.0)
		var s: Dictionary = terrain.sample(x, z)
		if bool(s.in_water) or terrain.is_under_shed(x, z) or float(s.gravel) > 0.30:
			continue
		if blocked_check.is_valid() and bool(blocked_check.call(x, z)):
			continue
		if float(s.canopy) < 0.20 and Vector2(x, z).length() < 26.0:
			continue
		var r_d := float(ALPINE_TERRAIN._polyline_info(Vector2(x, z), ALPINE_TERRAIN.ROAD_PTS)[0])
		if r_d < 3.4:
			continue
		var sc := rng.randf_range(0.55, 1.05)
		var b := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc * rng.randf_range(0.85, 1.25), sc * rng.randf_range(0.65, 1.05), sc * rng.randf_range(0.85, 1.25)))
		shrubs.append(Transform3D(b, Vector3(x, float(s.height) - 0.03, z)))

	# Frosted brush tucked strictly along grassy road margins
	for _i in 90:
		var x := rng.randf_range(-34.0, 34.0)
		var z := rng.randf_range(-34.0, 34.0)
		var s: Dictionary = terrain.sample(x, z)
		if bool(s.in_water) or terrain.is_under_shed(x, z) or (blocked_check.is_valid() and bool(blocked_check.call(x, z))):
			continue
		if float(s.grass) > 0.24:
			var sc := rng.randf_range(0.55, 1.05)
			var b := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc, sc * rng.randf_range(0.75, 1.10), sc))
			brush.append(Transform3D(b, Vector3(x, float(s.height) - 0.02, z)))

	if not shrubs.is_empty():
		var shn := _multi("WinterShrubs", _winter_shrub_mesh(rng), shrubs)
		shn.visibility_range_end = 78.0
		shn.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		add_child(shn)

	if not boulders.is_empty():
		var bn := _multi("AlpineBoulders", WINTER_FOREST._rock_mesh(), boulders)
		bn.visibility_range_end = 85.0
		bn.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		add_child(bn)
	if not wet_stones.is_empty():
		var sn := _multi("CreekWetStones", MUD_MEADOW._wet_stone_mesh(), wet_stones)
		sn.visibility_range_end = 55.0
		sn.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		add_child(sn)
	if not stumps.is_empty():
		var stn := _multi("LoggingStumps", WINTER_FOREST._stump_mesh(), stumps)
		stn.visibility_range_end = 85.0
		stn.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		add_child(stn)
	if not brush.is_empty():
		var brn := _multi("FrostedBrush", WINTER_FOREST._brush_mesh(rng), brush)
		brn.visibility_range_end = 42.0
		add_child(brn)
	if not branches.is_empty():
		var frn := _multi("FallenBranches", WINTER_FOREST._branch_mesh(), branches)
		frn.visibility_range_end = 45.0
		add_child(frn)


func _build_fallen_logs(terrain: ALPINE_TERRAIN) -> void:
	var log_mat := StandardMaterial3D.new()
	log_mat.albedo_texture = load(TEX + "pine_bark_diff_2k.jpg")
	log_mat.normal_enabled = true
	log_mat.normal_texture = load(TEX + "pine_bark_nor_gl_2k.jpg")
	log_mat.roughness_texture = load(TEX + "pine_bark_rough_2k.jpg")
	log_mat.vertex_color_use_as_albedo = true
	log_mat.roughness = 0.88

	var specs := [
		["FallenLogNW", Vector3(-22.5, 0.0, -9.5), 0.34, 3.4, 0.25, true],
		["FallenLogCreek", Vector3(-13.5, 0.0, 1.5), -0.45, 3.1, 0.23, false],
	]
	for s in specs:
		var pos: Vector3 = s[1]
		var length: float = s[3]
		var rad: float = s[4]
		var snowy: bool = s[5]
		var y := terrain.height_at(pos.x, pos.z) + rad * 0.30
		var body := StaticBody3D.new()
		body.name = s[0]
		body.position = Vector3(pos.x, y, pos.z)
		body.rotation.y = s[2]
		body.add_to_group("cover_object")
		add_child(body)

		var box := BoxShape3D.new()
		box.size = Vector3(length, rad * 1.9, rad * 1.9)
		var col := CollisionShape3D.new()
		col.shape = box
		body.add_child(col)

		var mi := MeshInstance3D.new()
		mi.mesh = WINTER_FOREST._fallen_log_mesh(length, rad) if snowy else MUD_MEADOW._muddy_log_mesh(length, rad)
		mi.material_override = log_mat
		body.add_child(mi)


func _build_trunk_colliders() -> void:
	var bodies := StaticBody3D.new()
	bodies.name = "TrunkBodies"
	bodies.set_meta("traversable", false)
	add_child(bodies)
	for t: Array in tree_list:
		var shape := CylinderShape3D.new()
		shape.radius = t[2]
		shape.height = 4.5
		var col := CollisionShape3D.new()
		col.shape = shape
		col.position = (t[0] as Vector3) + Vector3(0.0, 2.25, 0.0)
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


static func _alpine_trunk_radius(y: float) -> float:
	# Natural cylindrical spruce trunk with subtle ground-level root taper (zero flared cone skirt!)
	return 0.175 * pow(maxf(1.0 - y / (MESH_HEIGHT * 0.90), 0.0), 0.88) + 0.020 + 0.042 * exp(-y * 4.8)


static func _alpine_spruce_mesh(rng: RandomNumberGenerator, first_whorl: float, bare_below: float, needles: ShaderMaterial,
		bark_mat: ShaderMaterial) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var bark := SurfaceTool.new()
	bark.begin(Mesh.PRIMITIVE_TRIANGLES)
	const SIDES := 12
	const RINGS := 12
	# Trunk terminates at 0.87 * MESH_HEIGHT inside the dense crown apex so zero skinny bare spire pokes out
	for ring in RINGS + 1:
		var y := MESH_HEIGHT * 0.87 * ring / RINGS
		var root_flare := exp(-y * 5.0)
		for side in SIDES + 1:
			var a := TAU * side / SIDES
			var buttress := 1.0 + root_flare * 0.14 * sin(a * 5.0 + 0.6)
			var r := _alpine_trunk_radius(y) * buttress
			bark.set_uv(Vector2(float(side) / SIDES * 2.0, y / 2.2))
			bark.set_color(Color(0, y / MESH_HEIGHT, 0))
			bark.add_vertex(Vector3(cos(a) * r, y, sin(a) * r))
	for ring in RINGS:
		for side in SIDES:
			var i := ring * (SIDES + 1) + side
			var j := i + SIDES + 1
			bark.add_index(i); bark.add_index(i + 1); bark.add_index(j)
			bark.add_index(i + 1); bark.add_index(j + 1); bark.add_index(j)
	bark.generate_normals()
	bark.set_material(bark_mat)
	bark.commit(mesh)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var count := [0]
	var y := first_whorl
	while y < MESH_HEIGHT * 0.91:
		var up_share := clampf(y / (MESH_HEIGHT * 0.93), 0.0, 0.99)
		# Fuller, snow-heavy alpine conifer silhouette without rat-tail needle top
		var base_len := MESH_SPREAD * 1.12 * pow(1.0 - up_share, 0.62) + 0.34
		var dead := y < bare_below
		var n := clampi(int(6.0 + base_len * 2.4), 6, 11)
		var turn := rng.randf() * TAU
		for b in n:
			if dead and rng.randf() < 0.78:
				continue
			var a := turn + TAU * (b + rng.randf_range(-0.32, 0.32)) / n
			var lift_val := rng.randf_range(0.18, 0.42) if up_share > 0.72 else rng.randf_range(0.08, 0.30)
			var drop_mul := 0.25 if up_share > 0.78 else rng.randf_range(0.38, 0.72)
			var bough := {
				"root": Vector3(cos(a), 0, sin(a)) * _alpine_trunk_radius(y) * 0.75 + Vector3(0, y + rng.randf_range(-0.08, 0.08), 0),
				"dir": Vector3(cos(a), 0, sin(a)),
				"length": base_len * rng.randf_range(0.72, 1.16) * (0.22 if dead else 1.0),
				"lift": lift_val,
			}
			bough["drop"] = drop_mul * (0.35 + 0.65 * minf(float(bough.length) / 1.4, 1.0))
			if dead:
				WINTER_FOREST._dead_twig(st, count, bough, rng)
			else:
				WINTER_FOREST._spray_cards(st, count, bough, rng)
		y += rng.randf_range(0.24, 0.35) * (1.7 if dead else 1.0)

	# Dense upturned snow-laden alpine crown cap covering the apex cleanly
	for k in 7:
		var a := TAU * float(k) / 7.0 + rng.randf_range(-0.2, 0.2)
		var top_y := MESH_HEIGHT * rng.randf_range(0.84, 0.90)
		var bough := {
			"root": Vector3(cos(a) * 0.05, top_y, sin(a) * 0.05),
			"dir": Vector3(cos(a) * 0.75, 0.66, sin(a) * 0.75).normalized(),
			"length": rng.randf_range(0.85, 1.35),
			"lift": 0.48,
			"drop": 0.14,
		}
		WINTER_FOREST._spray_cards(st, count, bough, rng)

	st.generate_normals()
	st.set_material(needles)
	st.commit(mesh)
	return mesh


static func _snow_mound_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	const RINGS := 5
	const SEGS := 12
	for r_i in RINGS + 1:
		var f := float(r_i) / float(RINGS)
		var rad := f * 0.95
		var y := pow(1.0 - f, 1.55) * 0.42
		for s_i in SEGS + 1:
			var a := TAU * float(s_i) / float(SEGS)
			var lump := 1.0 + 0.16 * sin(a * 3.0 + f * 4.0) * f
			st.set_uv(Vector2(0.5 + cos(a) * f * 0.5, 0.5 + sin(a) * f * 0.5))
			st.add_vertex(Vector3(cos(a) * rad * lump, y - 0.06, sin(a) * rad * lump))
	for r_i in RINGS:
		for s_i in SEGS:
			var i := r_i * (SEGS + 1) + s_i
			var j := i + SEGS + 1
			st.add_index(i); st.add_index(i + 1); st.add_index(j)
			st.add_index(i + 1); st.add_index(j + 1); st.add_index(j)
	st.generate_normals()
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = load(TEX + "snow_02_diff_2k.jpg")
	mat.normal_enabled = true
	mat.normal_texture = load(TEX + "snow_02_nor_gl_2k.jpg")
	mat.roughness_texture = load(TEX + "snow_02_rough_2k.jpg")
	mat.albedo_color = Color(0.76, 0.80, 0.86)
	mat.roughness = 0.88
	st.set_material(mat)
	return st.commit()


static func _winter_shrub_mesh(rng: RandomNumberGenerator) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var vcount := [0]
	# Delicate crooked woody alpine twigs (thin natural branches, never spiky star blades)
	for s in 9:
		var a := TAU * float(s) / 9.0 + rng.randf_range(-0.35, 0.35)
		var lean := rng.randf_range(0.28, 0.65)
		var h := rng.randf_range(0.32, 0.68)
		var dir := Vector3(cos(a) * lean, 1.0, sin(a) * lean).normalized()
		var base := Vector3(cos(a), 0.0, sin(a)) * rng.randf_range(0.04, 0.22)
		var mid := base + dir * h * 0.50
		_append_twig_seg(st, vcount, base, mid, 0.009, 0.005, Color(0.18, 0.14, 0.11))
		for fork in 2:
			var fa := a + (0.65 if fork == 0 else -0.65) + rng.randf_range(-0.25, 0.25)
			var fdir := (dir * 0.6 + Vector3(cos(fa) * 0.65, 0.45, sin(fa) * 0.65)).normalized()
			var tip_col := Color(0.72, 0.76, 0.82) if rng.randf() < 0.40 else Color(0.24, 0.19, 0.14)
			var tip := mid + fdir * h * 0.46
			_append_twig_seg(st, vcount, mid, tip, 0.005, 0.0018, tip_col)
			# Fine sub-twig fork for organic shrub silhouette
			var sa := fa + rng.randf_range(-0.8, 0.8)
			var sdir := Vector3(cos(sa) * 0.7, 0.55, sin(sa) * 0.7).normalized()
			_append_twig_seg(st, vcount, mid.lerp(tip, 0.55), mid.lerp(tip, 0.55) + sdir * h * 0.25, 0.003, 0.0012, tip_col)
	st.generate_normals()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.94
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	st.set_material(mat)
	return st.commit()


static func _append_twig_seg(st: SurfaceTool, vcount: Array, a: Vector3, b: Vector3, ra: float, rb: float, tip_col: Color) -> void:
	var axis := (b - a).normalized()
	var side := axis.cross(Vector3.UP)
	if side.length_squared() < 0.001:
		side = Vector3.RIGHT
	side = side.normalized()
	var up := side.cross(axis).normalized()
	var base_col := Color(0.11, 0.09, 0.07)
	for cross_dir: Vector3 in [side, up]:
		var i0: int = vcount[0]
		st.set_color(base_col); st.add_vertex(a - cross_dir * ra)
		st.set_color(base_col); st.add_vertex(a + cross_dir * ra)
		st.set_color(tip_col); st.add_vertex(b + cross_dir * rb)
		st.set_color(tip_col); st.add_vertex(b - cross_dir * rb)
		st.add_index(i0); st.add_index(i0 + 1); st.add_index(i0 + 2)
		st.add_index(i0); st.add_index(i0 + 2); st.add_index(i0 + 3)
		vcount[0] = i0 + 4


static func _past_fog(bounds: AABB) -> float:
	var across := Vector2(bounds.size.x, bounds.size.z).length() * 0.5
	var centre_y := bounds.get_center().y
	var up := maxf(absf(centre_y), absf(14.0 - centre_y))
	return Vector2(FOG_SOLID + across, up).length()
