# Winter spruce forest generator: snow-laden spruces with wind sway, canopy shadow cones,
# camera-cone dither clearing, snowbank heightfield, road dressing, and traversable fallen logs.
class_name WinterForest
extends Node3D

const SPRUCE_SHADER := preload("res://shaders/snow/winter_spruce.gdshader")
const BARK_SHADER := preload("res://shaders/snow/winter_bark.gdshader")
const CANOPY_SHADOW_SHADER := preload("res://shaders/snow/canopy_shadow.gdshader")
const SNOW_WIND := preload("res://scripts/snow/snow_wind.gd")
const INTERACTIVE_GROUND := preload("res://scripts/snow/interactive_ground.gd")

const TEX := "res://assets/snow_forest/textures/"

const MESH_HEIGHT := 21.0
const MESH_SPREAD := 2.0
const ROAD_SNOW := 0.075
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
var _see_on := 0.0


static func build(parent: Node3D, player_target: Player, ground: INTERACTIVE_GROUND, seed_val := 90210):
	var forest := new()
	forest.name = "WinterForest"
	forest._follow_player = player_target
	parent.add_child(forest)
	forest._populate(ground, seed_val)
	return forest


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


func _populate(ground: INTERACTIVE_GROUND, seed_val: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val

	var trees := _generate_tree_layout(rng)
	road_half_width = _compute_road_half_width(trees)

	var spruce_mat := ShaderMaterial.new()
	spruce_mat.shader = SPRUCE_SHADER
	spruce_mat.set_shader_parameter("twig", load(TEX + "fir_tree_01_twig_rgba_2k.png"))
	spruce_mat.set_shader_parameter("twig_normal", load(TEX + "fir_tree_01_twig_nor_gl_2k.jpg"))

	var bark_mat := ShaderMaterial.new()
	bark_mat.shader = BARK_SHADER
	bark_mat.set_shader_parameter("bark_albedo", load(TEX + "pine_bark_diff_2k.jpg"))
	bark_mat.set_shader_parameter("bark_normal", load(TEX + "pine_bark_nor_gl_2k.jpg"))
	bark_mat.set_shader_parameter("bark_rough", load(TEX + "pine_bark_rough_2k.jpg"))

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
			meshes[[high, v]] = _spruce_mesh(rng, 3.8 if high else 0.35, 0.0 if v == 0 else rng.randf_range(2.6, 3.6),
				spruce_mat, bark_mat)

	var placed := {}
	for key: Array in meshes:
		placed[key] = [] as Array[Transform3D]

	for t: Array in trees:
		var p: Vector3 = t[0]
		p.y += _rolling_hill_y(p.x, p.z)
		var spread: float = t[1]
		var low: float = t[3]
		# Keep sunward (+X) glade trees shorter (10-14 m) so low raking sunlight floods the open snowfield.
		var tall := rng.randf_range(10.0, 14.0) if (p.x > 16.0 and p.z > -22.0 and p.z < 46.0) else rng.randf_range(16.0, 26.0)
		var high := low > 2.0
		var k := tall / MESH_HEIGHT
		var w := spread / MESH_SPREAD * rng.randf_range(0.9, 1.12)
		var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(w, k, w))
		var variant := rng.randi() % VARIANTS
		if absf(p.x) - spread < road_half_width + 4.0:
			variant = 0
		(placed[[high, variant]] as Array[Transform3D]).append(Transform3D(basis, p))

		if not high and rng.randf() < 0.65:
			for _i in rng.randi_range(0, 3):
				var a := rng.randf() * TAU
				var at := p + Vector3(cos(a), 0.0, sin(a)) * rng.randf_range(0.9, spread * 0.95)
				if absf(at.x) < road_half_width + 0.8:
					continue
				var s := rng.randf_range(0.08, 0.18)
				(placed[[false, 0]] as Array[Transform3D]).append(
					Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s * 1.4, s, s * 1.4)), at))

	for key: Array in meshes:
		var cones := _shadow_cones(3.8 if key[0] else 0.35, 0.0 if key[1] == 0 else 2.6, cone_mat)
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

	_plant_road_dressing(coarse_ground, trees, rng)
	_plant_fallen_logs(coarse_ground)
	_build_trunk_colliders(trees)


## Generates an open sunlit snowfield: wide sunward side (+X) so low 15-deg sun rakes across the ground,
## with snow-laden spruces framing the down-sun edge (-X) and horizon.
func _generate_tree_layout(rng: RandomNumberGenerator) -> Array:
	var out: Array = []
	for z_idx in range(-44, 72, 4):
		var z := float(z_idx) + rng.randf_range(-1.2, 1.2)
		var right_half := 9.2
		var left_half := 26.0
		if z > 46.0:
			var f := clampf((z - 46.0) / 22.0, 0.0, 1.0)
			right_half = lerpf(9.2, 4.2, f)
			left_half = lerpf(26.0, 4.2, f)
		elif z < -22.0:
			var f := clampf((-22.0 - z) / 20.0, 0.0, 1.0)
			right_half = lerpf(9.2, 4.5, f)
			left_half = lerpf(26.0, 5.5, f)
		for side: float in [-1.0, 1.0]:
			var glade_half := left_half if side > 0.0 else right_half
			var edge_x := side * (glade_half + rng.randf_range(0.0, 2.8))
			out.append([Vector3(edge_x, 0.0, z), rng.randf_range(1.7, 2.5), rng.randf_range(0.24, 0.34), 0.35])
			for k in 2:
				var mx := side * rng.randf_range(glade_half + 3.5 + k * 6.5, glade_half + 9.5 + k * 7.5)
				var mz := z + rng.randf_range(-1.8, 1.8)
				var high := rng.randf() < 0.35
				out.append([Vector3(mx, 0.0, mz), rng.randf_range(1.8, 2.7), rng.randf_range(0.26, 0.38), 3.6 if high else 0.4])
			if z_idx % 8 == 0 and side < 0.0:
				var bx := side * rng.randf_range(glade_half + 18.0, glade_half + 26.0)
				out.append([Vector3(bx, 0.0, z + rng.randf_range(-2.0, 2.0)), rng.randf_range(2.0, 2.8), 0.32, 0.5])
	return out


func _compute_road_half_width(trees: Array) -> float:
	var best := INF
	for t: Array in trees:
		var p: Vector3 = t[0]
		if p.z >= -20.0 and p.z <= 44.0 and p.x < 0.0:
			best = minf(best, absf(p.x) - float(t[1]))
	return clampf(best - 0.35, 3.0, 7.8) if best < INF else 6.8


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
	noise.frequency = 0.12

	var heights := PackedFloat32Array()
	heights.resize(nx * nz)
	var colors := PackedColorArray()
	colors.resize(nx * nz)

	var img := Image.create_empty(nx, nz, false, Image.FORMAT_RGF)

	for iz in nz:
		for ix in nx:
			var x := lo.x + ix * GROUND_STEP
			var z := lo.y + iz * GROUND_STEP
			var nearest := INF
			var canopy := 0.0
			var well := 0.0
			var c := Vector2i(floori(x / 4.0), floori(z / 4.0))
			for dz in range(-1, 2):
				for dx in range(-1, 2):
					for t: Array in cells.get(c + Vector2i(dx, dz), []):
						var p: Vector3 = t[0]
						var d := Vector2(x - p.x, z - p.z).length()
						nearest = minf(nearest, d)
						canopy += clampf(1.0 - d / (float(t[1]) + 1.0), 0.0, 1.0)
						well = maxf(well, exp(-pow(d / (float(t[2]) + 0.6), 2.0)))

			var wooded := 1.0 - smoothstep(4.0, 8.5, nearest)
			var edge := absf(x) - road_half_width
			var h := ROAD_SNOW + 0.014 * noise.get_noise_2d(x * 0.4 + seed_off.x, z * 0.4) + _rolling_hill_y(x, z)
			var drift := 0.0
			if edge > 0.0:
				drift = smoothstep(0.0, 1.4, edge) * (0.20 + 0.10 * noise.get_noise_2d(z * 0.7 + seed_off.x, 3.0))
				var hummock := 0.06 + 0.09 * noise.get_noise_2d(x + seed_off.y, z)
				h += lerpf(drift, maxf(drift * 0.6, hummock + 0.08), smoothstep(1.4, 4.0, edge)) * wooded
				h -= 0.24 * well * wooded
			h = maxf(h, 0.025)
			var can_clamped := clampf(canopy, 0.0, 1.0)
			heights[iz * nx + ix] = h
			colors[iz * nx + ix] = Color(can_clamped, drift, 0.0)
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
	log_mat.albedo_texture = load(TEX + "pine_bark_diff_2k.jpg")
	log_mat.normal_enabled = true
	log_mat.normal_texture = load(TEX + "pine_bark_nor_gl_2k.jpg")
	log_mat.roughness_texture = load(TEX + "pine_bark_rough_2k.jpg")
	log_mat.vertex_color_use_as_albedo = true
	log_mat.roughness = 0.92

	# Snow-dusted fallen spruce logs tucked near the shoulders (traversable with Space).
	var specs := [
		["FallenLogA", Vector3(-4.8, 0.0, 13.5), 0.28, 3.0, 0.24],
		["FallenLogB", Vector3(5.0, 0.0, 25.0), -0.35, 3.4, 0.27],
	]
	for s in specs:
		var pos: Vector3 = s[1]
		var length: float = s[3]
		var rad: float = s[4]
		var y: float = sample_h.call(pos.x, pos.z) + rad * 0.35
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
		mi.mesh = _fallen_log_mesh(length, rad)
		mi.material_override = log_mat
		body.add_child(mi)


static func _fallen_log_mesh(length: float, radius: float) -> ArrayMesh:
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
			# Splintered rough ends instead of flat machine-cut cylinder discs.
			var end_jagged := (0.06 * sin(a * 5.0 + f * 3.0)) if (r_idx == 0 or r_idx == RINGS) else 0.0
			var rad := radius * taper * (1.0 + 0.06 * sin(a * 3.0 + f * 7.0))
			var px := x + (end_jagged if r_idx == RINGS else -end_jagged)
			var snow_top := clampf(ny * 1.15 - 0.20, 0.0, 1.0)
			var col := Color(0.32, 0.29, 0.27).lerp(Color(0.84, 0.88, 0.94), snow_top * 0.85)
			st.set_color(col)
			st.set_uv(Vector2(float(s_idx) / float(SIDES), f * 2.5))
			st.add_vertex(Vector3(px, bend_y + ny * rad, bend_z + nz * rad))
	for r_idx in RINGS:
		for s_idx in SIDES:
			var i := r_idx * (SIDES + 1) + s_idx
			var j := i + SIDES + 1
			st.add_index(i); st.add_index(i + 1); st.add_index(j)
			st.add_index(i + 1); st.add_index(j + 1); st.add_index(j)
	# Close both log ends with warm cut-wood centers so logs never read as hollow shells
	for end_side in [-1.0, 1.0]:
		var f := 0.0 if end_side < 0.0 else 1.0
		var x := (f - 0.5) * length
		var rad := radius * lerpf(1.08, 0.80, f)
		var by := sin(f * PI) * 0.04
		var bz := sin(f * PI * 1.4) * 0.06
		var c_idx := (RINGS + 1) * (SIDES + 1) + (0 if end_side < 0.0 else SIDES + 2)
		st.set_color(Color(0.38, 0.28, 0.20))
		st.set_uv(Vector2(0.5, 0.5))
		st.add_vertex(Vector3(x + end_side * 0.02, by, bz))
		for s_idx in SIDES + 1:
			var a := TAU * float(s_idx) / float(SIDES)
			var r_end := rad * (1.0 + 0.06 * sin(a * 3.0 + f * 7.0))
			st.set_color(Color(0.32, 0.24, 0.18))
			st.set_uv(Vector2(0.5 + 0.4 * cos(a), 0.5 + 0.4 * sin(a)))
			st.add_vertex(Vector3(x, by + sin(a) * r_end, bz + cos(a) * r_end))
		for s_idx in SIDES:
			if end_side < 0.0:
				st.add_index(c_idx); st.add_index(c_idx + 1 + s_idx + 1); st.add_index(c_idx + 1 + s_idx)
			else:
				st.add_index(c_idx); st.add_index(c_idx + 1 + s_idx); st.add_index(c_idx + 1 + s_idx + 1)
	st.generate_normals()
	return st.commit()


func _plant_road_dressing(ground: MeshInstance3D, trees: Array, rng: RandomNumberGenerator) -> void:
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

	var rocks: Array[Transform3D] = []
	var branches: Array[Transform3D] = []
	var brush: Array[Transform3D] = []

	for side: float in [-1.0, 1.0]:
		for _i in 48:
			var z := rng.randf_range(-24.0, 48.0)
			var x := side * rng.randf_range(road_half_width + 0.05, road_half_width + 6.0)
			var y: float = sample_h.call(x, z) - 0.06
			var s := Vector3(rng.randf_range(0.22, 0.62), rng.randf_range(0.11, 0.30), rng.randf_range(0.18, 0.52))
			var b := Basis.from_euler(Vector3(rng.randf_range(-0.25, 0.25), rng.randf() * TAU, rng.randf_range(-0.25, 0.25))).scaled(s)
			rocks.append(Transform3D(b, Vector3(x, y, z)))
		for _i in 40:
			var z := rng.randf_range(-24.0, 48.0)
			var x := side * rng.randf_range(road_half_width + 0.15, road_half_width + 8.0)
			var y: float = sample_h.call(x, z) - 0.01
			var sc := rng.randf_range(0.65, 1.25)
			var b := Basis.from_euler(Vector3(rng.randf_range(-0.12, 0.12), rng.randf() * TAU, rng.randf_range(-0.12, 0.12))) \
				.scaled(Vector3(sc, sc * rng.randf_range(0.8, 1.15), sc * rng.randf_range(0.85, 1.35)))
			branches.append(Transform3D(b, Vector3(x, y, z)))
		for _i in 64:
			var z := rng.randf_range(-24.0, 48.0)
			var x := side * rng.randf_range(road_half_width + 0.2, road_half_width + 6.5)
			var y: float = sample_h.call(x, z) - 0.03
			var sc := rng.randf_range(0.55, 1.15)
			var b := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(sc, sc * rng.randf_range(0.75, 1.15), sc))
			brush.append(Transform3D(b, Vector3(x, y, z)))

	for t: Array in trees:
		var tp: Vector3 = t[0]
		if absf(tp.x) > road_half_width + 9.0 or tp.z < -24.0 or tp.z > 48.0:
			continue
		for _k in rng.randi_range(1, 2):
			var ang := rng.randf() * TAU
			var dir := Vector3(cos(ang), 0.0, sin(ang))
			var pos := tp + dir * (float(t[2]) + 0.3)
			pos.y = sample_h.call(pos.x, pos.z) - 0.02
			var sc := rng.randf_range(0.6, 1.0)
			var b := Basis.looking_at(dir, Vector3.UP).rotated(dir.cross(Vector3.UP).normalized(), -0.14).scaled(Vector3.ONE * sc)
			branches.append(Transform3D(b, pos))

	var rock_node := _multi("RoadRocks", _rock_mesh(), rocks)
	rock_node.visibility_range_end = 36.0
	rock_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(rock_node)

	var branch_node := _multi("RoadBranches", _branch_mesh(), branches)
	branch_node.visibility_range_end = 32.0
	add_child(branch_node)

	var brush_node := _multi("RoadBrush", _brush_mesh(rng), brush)
	brush_node.visibility_range_end = 28.0
	add_child(brush_node)

	# Snow-capped glade boulders & weathered stumps breaking up the flat horizon
	var boulders: Array[Transform3D] = []
	for i in 18:
		var z := rng.randf_range(10.0, 44.0) if i < 10 else rng.randf_range(-16.0, 40.0)
		var side := -1.0 if (i % 2 == 0) else 1.0
		var x := rng.randf_range(-6.5, 6.5) if (z > 23.0 and i < 6) else side * rng.randf_range(road_half_width - 1.2, road_half_width + 5.5)
		var y: float = sample_h.call(x, z) - 0.14
		var sc := rng.randf_range(0.55, 1.38)
		var b := Basis.from_euler(Vector3(rng.randf_range(-0.18, 0.18), rng.randf() * TAU, rng.randf_range(-0.18, 0.18))) \
			.scaled(Vector3(sc * rng.randf_range(0.95, 1.4), sc * rng.randf_range(0.65, 1.0), sc * rng.randf_range(0.95, 1.35)))
		boulders.append(Transform3D(b, Vector3(x, y, z)))
	var boulder_node := _multi("GladeBoulders", _rock_mesh(), boulders)
	boulder_node.visibility_range_end = 68.0
	boulder_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(boulder_node)

	var stumps: Array[Transform3D] = []
	for i in 10:
		var z := rng.randf_range(6.0, 42.0)
		var side := -1.0 if (i % 2 == 0) else 1.0
		var x := rng.randf_range(-5.5, 6.0) if (z > 40.0 and i < 4) else side * rng.randf_range(road_half_width - 0.8, road_half_width + 4.5)
		var y: float = sample_h.call(x, z) - 0.14
		var sc := rng.randf_range(0.58, 0.96)
		var b := Basis.from_euler(Vector3(rng.randf_range(-0.08, 0.08), rng.randf() * TAU, rng.randf_range(-0.08, 0.08))).scaled(Vector3(sc, sc * rng.randf_range(0.65, 1.05), sc))
		stumps.append(Transform3D(b, Vector3(x, y, z)))
	var stump_node := _multi("GladeStumps", _stump_mesh(), stumps)
	stump_node.visibility_range_end = 64.0
	stump_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(stump_node)


# ---------------------------------------------------------------- procedural spruce & dressing meshes

static func _spruce_mesh(rng: RandomNumberGenerator, first_whorl: float, bare_below: float, needles: ShaderMaterial,
		bark_mat: ShaderMaterial) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var bark := SurfaceTool.new()
	bark.begin(Mesh.PRIMITIVE_TRIANGLES)
	const SIDES := 7
	const RINGS := 10
	for ring in RINGS + 1:
		var y := MESH_HEIGHT * 0.97 * ring / RINGS
		for side in SIDES + 1:
			var a := TAU * side / SIDES
			var r := _trunk_radius(y)
			bark.set_uv(Vector2(float(side) / SIDES, y / 3.0))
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
	while y < MESH_HEIGHT - 0.4:
		var up_share := y / MESH_HEIGHT
		var base_len := MESH_SPREAD * pow(1.0 - up_share, 0.85) + 0.25
		var dead := y < bare_below
		var n := clampi(int(5.0 + base_len * 2.2), 5, 10)
		var turn := rng.randf() * TAU
		for b in n:
			if dead and rng.randf() < 0.55:
				continue
			var a := turn + TAU * (b + rng.randf_range(-0.3, 0.3)) / n
			var bough := {
				"root": Vector3(cos(a), 0, sin(a)) * _trunk_radius(y) * 0.8 + Vector3(0, y + rng.randf_range(-0.08, 0.08), 0),
				"dir": Vector3(cos(a), 0, sin(a)),
				"length": base_len * rng.randf_range(0.65, 1.15) * (0.35 if dead else 1.0),
				"lift": rng.randf_range(0.1, 0.35),
			}
			bough["drop"] = rng.randf_range(0.35, 0.75) * (0.35 + 0.65 * minf(float(bough.length) / 1.4, 1.0))
			if dead:
				_dead_twig(st, count, bough, rng)
			else:
				_spray_cards(st, count, bough, rng)
		y += rng.randf_range(0.26, 0.38) * (1.8 if dead else 1.0)
	st.generate_normals()
	st.set_material(needles)
	st.commit(mesh)
	return mesh


static func _bough_at(bough: Dictionary, f: float) -> Vector3:
	var length: float = bough.length
	var drop: float = bough.drop
	var lift: float = bough.lift
	return (bough.root as Vector3) + (bough.dir as Vector3) * length * (f - drop * 0.25 * f * f * f) \
		+ Vector3(0, length * (lift * f - (lift + drop) * pow(f, 2.2)), 0)


const SPRAYS_BIG := [[0.295, 0.652, 0.391, 0.787], [0.625, 0.967, 0.441, 0.842]]
const SPRAYS_SMALL := [[0.641, 0.947, 0.031, 0.381], [0.178, 0.439, 0.035, 0.324], [0.482, 0.643, 0.25, 0.412]]


static func _spray_cards(st: SurfaceTool, count: Array, bough: Dictionary, rng: RandomNumberGenerator) -> void:
	var length: float = bough.length
	var shade := rng.randf()
	var cards := clampi(int(length / 0.38) + 1, 2, 6)
	for k in cards:
		var f := (k + rng.randf_range(0.0, 0.4)) / cards * 0.92
		var base := _bough_at(bough, f)
		var ahead := (_bough_at(bough, minf(f + 0.08, 1.0)) - base).normalized()
		ahead = ahead.rotated(Vector3.UP, rng.randf_range(-0.45, 0.45))
		var tip_card := k == cards - 1
		var box: Array = (SPRAYS_SMALL if tip_card or length < 0.6 else SPRAYS_BIG)[rng.randi() % (3 if tip_card or length < 0.6 else 2)]
		var lc := clampf(length * 0.5, 0.28, 0.85) * rng.randf_range(0.85, 1.2)
		var aspect := (float(box[1]) - float(box[0])) / (float(box[3]) - float(box[2]))
		var wc := lc * aspect
		var side := ahead.cross(Vector3.UP).normalized()
		side = side.rotated(ahead, rng.randf_range(-0.3, 0.3))
		var lift := side.cross(ahead).normalized()
		if lift.y < 0.0:
			lift = -lift
		var col := Color(f, base.y / MESH_HEIGHT, shade, 1.0)
		for along in 3:
			var g := along / 2.0
			var spine := base + ahead * lc * g - Vector3(0, lc * 0.18 * g * g, 0)
			for across in 3:
				var h := across / 2.0 - 0.5
				var p := spine + side * wc * h + lift * wc * (0.06 - 0.32 * h * h)
				st.set_color(col)
				st.set_uv(Vector2(lerpf(box[0], box[1], h + 0.5), lerpf(box[3], box[2], g)))
				st.add_vertex(p)
		var i: int = count[0]
		for q in [[0, 1, 3], [1, 4, 3], [1, 2, 4], [2, 5, 4], [3, 4, 6], [4, 7, 6], [4, 5, 7], [5, 8, 7]]:
			st.add_index(i + q[0]); st.add_index(i + q[1]); st.add_index(i + q[2])
		count[0] = i + 9


static func _dead_twig(st: SurfaceTool, count: Array, bough: Dictionary, rng: RandomNumberGenerator) -> void:
	const SEGMENTS := 4
	var length: float = bough.length
	var dir: Vector3 = bough.dir
	var across := Vector3(-dir.z, 0, dir.x)
	var width := rng.randf_range(0.1, 0.15)
	for s in SEGMENTS + 1:
		var f := float(s) / SEGMENTS
		var centre := _bough_at(bough, f)
		var w := length * width * pow(sin(PI * (0.1 + 0.9 * f)), 0.55) + 0.02
		var col := Color(f, centre.y / MESH_HEIGHT, 0.0, 0.0)
		for k in 3:
			st.set_color(col)
			st.set_uv(Vector2(k * 0.5, f))
			st.add_vertex(centre + across * w * (k - 1) - Vector3(0, w * 0.4 * absf(k - 1), 0))
	var i0: int = count[0]
	for s in SEGMENTS:
		var i := i0 + s * 3
		for q in [[i, i + 1, i + 3], [i + 1, i + 4, i + 3], [i + 1, i + 2, i + 4], [i + 2, i + 5, i + 4]]:
			st.add_index(q[0]); st.add_index(q[1]); st.add_index(q[2])
	count[0] = i0 + (SEGMENTS + 1) * 3


static func _past_fog(bounds: AABB) -> float:
	var across := Vector2(bounds.size.x, bounds.size.z).length() * 0.5
	var centre_y := bounds.get_center().y
	var up := maxf(absf(centre_y), absf(12.0 - centre_y))
	return Vector2(FOG_SOLID + across, up).length()


static func _trunk_radius(y: float) -> float:
	return 0.2 * pow(maxf(1.0 - y / MESH_HEIGHT, 0.0), 0.9) + 0.025 + 0.12 * exp(-y * 2.5)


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


static func _shadow_cones(first_whorl: float, bare_below: float, material: Material) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	const SIDES := 8
	var low := maxf(first_whorl, bare_below)
	var tiers := [[low, 0.85], [lerpf(low, MESH_HEIGHT, 0.35), 0.62], [lerpf(low, MESH_HEIGHT, 0.65), 0.38]]
	for tier: Array in tiers:
		var bottom: float = tier[0]
		var radius := MESH_SPREAD * float(tier[1])
		var top := minf(bottom + (MESH_HEIGHT - bottom) * 0.6, MESH_HEIGHT)
		for k in SIDES:
			var a0 := TAU * k / SIDES
			var a1 := TAU * (k + 1) / SIDES
			st.add_vertex(Vector3(0, top, 0))
			st.add_vertex(Vector3(cos(a1) * radius, bottom, sin(a1) * radius))
			st.add_vertex(Vector3(cos(a0) * radius, bottom, sin(a0) * radius))
	for k in SIDES:
		var a0 := TAU * k / SIDES
		var a1 := TAU * (k + 1) / SIDES
		var r := 0.22
		for q in [[a0, 0.0], [a1, 0.0], [a1, low], [a0, 0.0], [a1, low], [a0, low]]:
			st.add_vertex(Vector3(cos(q[0]) * r, q[1], sin(q[0]) * r))
	st.generate_normals()
	st.set_material(material)
	return st.commit()


static func _rock_mesh() -> ArrayMesh:
	var sphere := SphereMesh.new()
	sphere.radius = 0.5
	sphere.height = 1.0
	sphere.radial_segments = 9
	sphere.rings = 5
	var src_mesh := ArrayMesh.new()
	src_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sphere.get_mesh_arrays())
	var mdt := MeshDataTool.new()
	mdt.create_from_surface(src_mesh, 0)
	for i in mdt.get_vertex_count():
		var v := mdt.get_vertex(i)
		var jitter := 0.78 + 0.32 * sin(v.x * 7.1 + v.z * 5.3) * cos(v.y * 6.7 - v.x * 4.2)
		v *= jitter
		v.y *= 0.72
		mdt.set_vertex(i, v)
		var snow_top := clampf((v.normalized().y - 0.18) * 2.3, 0.0, 1.0)
		var col := Color(0.18, 0.19, 0.21).lerp(Color(0.92, 0.95, 0.99), snow_top * 0.92)
		mdt.set_vertex_color(i, col)
	var mesh := ArrayMesh.new()
	mdt.commit_to_surface(mesh)
	var st := SurfaceTool.new()
	st.create_from(mesh, 0)
	st.generate_normals()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.86
	st.set_material(mat)
	return st.commit()


static func _rolling_hill_y(x: float, z: float) -> float:
	# Keep central walkable clearing (-20 < z < 40, |x| < 8.5) flat so feet match GroundCollider,
	# while shoulders and distant horizon rise into natural snow hills.
	var far_z := maxf(smoothstep(40.0, 62.0, z), smoothstep(-20.0, -38.0, z))
	var side_x := smoothstep(8.5, 22.0, absf(x))
	var mask := clampf(maxf(far_z, side_x * 0.72), 0.0, 1.0)
	if mask <= 0.001:
		return 0.0
	var w1 := sin(x * 0.085 + 0.4) * cos(z * 0.075 - 0.3) * 0.5 + 0.5
	var w2 := sin(x * 0.19 - z * 0.14 + 1.1) * 0.5 + 0.5
	return mask * (0.45 + 1.20 * w1 + 0.42 * w2)


static func _stump_mesh() -> ArrayMesh:
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.24
	cyl.bottom_radius = 0.33
	cyl.height = 0.62
	cyl.radial_segments = 10
	cyl.rings = 3
	var src := ArrayMesh.new()
	src.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, cyl.get_mesh_arrays())
	var mdt := MeshDataTool.new()
	mdt.create_from_surface(src, 0)
	for i in mdt.get_vertex_count():
		var v := mdt.get_vertex(i)
		v.y += 0.31
		if v.y > 0.56:
			v.y += 0.055 * (1.0 - clampf(Vector2(v.x, v.z).length() / 0.24, 0.0, 1.0)) + 0.025 * sin(atan2(v.z, v.x) * 3.0)
			v.x *= 1.10
			v.z *= 1.10
		else:
			var flute := 1.0 + 0.14 * sin(atan2(v.z, v.x) * 5.0) * (1.0 - clampf(v.y / 0.62, 0.0, 1.0))
			v.x *= flute
			v.z *= flute
		mdt.set_vertex(i, v)
		var snow_cap := clampf((v.y - 0.46) * 5.5, 0.0, 1.0)
		var col := Color(0.28, 0.25, 0.22).lerp(Color(0.95, 0.97, 1.0), snow_cap)
		mdt.set_vertex_color(i, col)
	var mesh := ArrayMesh.new()
	mdt.commit_to_surface(mesh)
	var st := SurfaceTool.new()
	st.create_from(mesh, 0)
	st.generate_normals()
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = load(TEX + "pine_bark_diff_2k.jpg")
	mat.normal_enabled = true
	mat.normal_texture = load(TEX + "pine_bark_nor_gl_2k.jpg")
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.90
	st.set_material(mat)
	return st.commit()


static func _branch_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var vcount := [0]
	var add_tube := func(pts: Array[Vector3], r0: float, r1: float) -> void:
		const SIDES := 6
		var base_i: int = vcount[0]
		for s in pts.size():
			var f := float(s) / maxf(pts.size() - 1, 1)
			var r := lerpf(r0, r1, f)
			var fwd := (pts[mini(s + 1, pts.size() - 1)] - pts[maxi(s - 1, 0)]).normalized()
			var up := Vector3.UP if absf(fwd.y) < 0.95 else Vector3.RIGHT
			var right := fwd.cross(up).normalized()
			up = right.cross(fwd).normalized()
			for k in SIDES + 1:
				var a := TAU * k / SIDES
				var n := right * cos(a) + up * sin(a)
				var snow_top := clampf(n.y * 1.05 - 0.15, 0.0, 1.0)
				st.set_uv(Vector2(float(k) / SIDES, f * 2.0))
				st.set_color(Color(0.58, 0.52, 0.46).lerp(Color(0.92, 0.95, 0.99), snow_top * 0.85))
				st.add_vertex(pts[s] + n * r)
		for s in pts.size() - 1:
			for k in SIDES:
				var i := base_i + s * (SIDES + 1) + k
				var j := i + SIDES + 1
				st.add_index(i); st.add_index(j); st.add_index(i + 1)
				st.add_index(i + 1); st.add_index(j); st.add_index(j + 1)
		vcount[0] = base_i + pts.size() * (SIDES + 1)
	var main_pts: Array[Vector3] = [
		Vector3(-0.08, 0.01, -0.58),
		Vector3(0.05, 0.055, -0.25),
		Vector3(-0.04, 0.04, 0.08),
		Vector3(0.09, 0.025, 0.38),
		Vector3(0.16, 0.01, 0.62),
	]
	add_tube.call(main_pts, 0.058, 0.018)
	var fork1: Array[Vector3] = [main_pts[1], main_pts[1] + Vector3(0.18, 0.06, 0.14), main_pts[1] + Vector3(0.34, 0.02, 0.26)]
	var fork2: Array[Vector3] = [main_pts[2], main_pts[2] + Vector3(-0.19, 0.05, 0.16), main_pts[2] + Vector3(-0.32, 0.01, 0.34)]
	add_tube.call(fork1, 0.028, 0.008)
	add_tube.call(fork2, 0.024, 0.007)
	st.generate_normals()
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = load(TEX + "pine_bark_diff_2k.jpg")
	mat.normal_enabled = true
	mat.normal_texture = load(TEX + "pine_bark_nor_gl_2k.jpg")
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.92
	st.set_material(mat)
	return st.commit()


static func _brush_mesh(rng: RandomNumberGenerator) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var idx := [0]
	var add_twig := func(a: Vector3, b: Vector3, w0: float, w1: float, c0: Color, c1: Color) -> void:
		var i: int = idx[0]
		var dir := (b - a).normalized()
		var s := dir.cross(Vector3.UP if absf(dir.y) < 0.9 else Vector3.RIGHT).normalized()
		st.set_color(c0); st.add_vertex(a - s * w0)
		st.set_color(c0); st.add_vertex(a + s * w0)
		st.set_color(c1); st.add_vertex(b + s * w1)
		st.set_color(c1); st.add_vertex(b - s * w1)
		st.add_index(i); st.add_index(i + 1); st.add_index(i + 2)
		st.add_index(i); st.add_index(i + 2); st.add_index(i + 3)
		idx[0] = i + 4
	var dark := Color(0.12, 0.10, 0.09)
	var mid := Color(0.19, 0.17, 0.16)
	var frost := Color(0.62, 0.66, 0.74)
	for b in 6:
		var yaw := TAU * b / 6.0 + rng.randf_range(-0.4, 0.4)
		var lean := rng.randf_range(0.55, 1.05)
		var l1 := rng.randf_range(0.14, 0.24)
		var p0 := Vector3(cos(yaw), 0.0, sin(yaw)) * rng.randf_range(0.02, 0.06)
		var d1 := Vector3(cos(yaw) * sin(lean), cos(lean), sin(yaw) * sin(lean)).normalized()
		var p1 := p0 + d1 * l1
		var d2 := (d1 + Vector3(rng.randf_range(-0.45, 0.45), rng.randf_range(-0.15, 0.35), rng.randf_range(-0.45, 0.45))).normalized()
		var p2 := p1 + d2 * rng.randf_range(0.10, 0.18)
		add_twig.call(p0, p1, 0.008, 0.005, dark, mid)
		add_twig.call(p1, p2, 0.005, 0.0025, mid, frost)
		var df := (d1.rotated(Vector3.UP, rng.randf_range(0.55, 1.0) * (1.0 if b % 2 == 0 else -1.0)) + Vector3(0.0, 0.25, 0.0)).normalized()
		add_twig.call(p1, p1 + df * rng.randf_range(0.08, 0.15), 0.0045, 0.002, mid, frost)
	st.generate_normals()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.92
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	st.set_material(mat)
	return st.commit()
