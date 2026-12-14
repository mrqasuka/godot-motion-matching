# Physical 3D clinging snow chunks & mud clods (2 MultiMeshInstance3D draw calls) +
# cached 1024x1024 crisp splatter-droplet & frost-crystal atlas texture generator.
class_name CharacterClumps
extends RefCounted

const CLUMP_SHADER := preload("res://shaders/snow/character_clump.gdshader")
const SNOW_DIFF := "res://assets/snow_forest/textures/snow_02_diff_2k.jpg"
const SNOW_NOR := "res://assets/snow_forest/textures/snow_02_nor_gl_2k.jpg"
const SNOW_ROUGH := "res://assets/snow_forest/textures/snow_02_rough_2k.jpg"
const MUD_DIFF := "res://assets/mud_meadow/textures/brown_mud_02_diff_2k.jpg"
const MUD_NOR := "res://assets/mud_meadow/textures/brown_mud_02_nor_gl_2k.jpg"
const MUD_ROUGH := "res://assets/mud_meadow/textures/brown_mud_02_rough_2k.jpg"

const ATLAS_SIZE := 1024

const ZONE_FOOT_L := 0
const ZONE_FOOT_R := 1
const ZONE_SHIN_L := 2
const ZONE_SHIN_R := 3
const ZONE_THIGH_L := 4
const ZONE_THIGH_R := 5
const ZONE_HAND_L := 6
const ZONE_HAND_R := 7
const ZONE_FOREARM_L := 8
const ZONE_FOREARM_R := 9
const ZONE_SHOULDER_L := 10
const ZONE_SHOULDER_R := 11
const ZONE_TORSO_FRONT := 12
const ZONE_TORSO_BACK := 13
const ZONE_HEAD_HOOD := 14

static func _bone_to_zone(bname: String) -> int:
	if bname == "foot_l" or bname == "ball_l":
		return ZONE_FOOT_L
	if bname == "foot_r" or bname == "ball_r":
		return ZONE_FOOT_R
	if bname.begins_with("calf_") and bname.ends_with("_l"):
		return ZONE_SHIN_L
	if bname.begins_with("calf_") and bname.ends_with("_r"):
		return ZONE_SHIN_R
	if bname.begins_with("thigh_") and bname.ends_with("_l"):
		return ZONE_THIGH_L
	if bname.begins_with("thigh_") and bname.ends_with("_r"):
		return ZONE_THIGH_R
	if bname == "hand_l" or (bname.ends_with("_l") and (bname.contains("thumb") or bname.contains("index") or bname.contains("middle") or bname.contains("ring") or bname.contains("pinky"))):
		return ZONE_HAND_L
	if bname == "hand_r" or (bname.ends_with("_r") and (bname.contains("thumb") or bname.contains("index") or bname.contains("middle") or bname.contains("ring") or bname.contains("pinky"))):
		return ZONE_HAND_R
	if bname.begins_with("lowerarm_") and bname.ends_with("_l"):
		return ZONE_FOREARM_L
	if bname.begins_with("lowerarm_") and bname.ends_with("_r"):
		return ZONE_FOREARM_R
	if (bname.begins_with("upperarm_") or bname.begins_with("clavicle_")) and bname.ends_with("_l"):
		return ZONE_SHOULDER_L
	if (bname.begins_with("upperarm_") or bname.begins_with("clavicle_")) and bname.ends_with("_r"):
		return ZONE_SHOULDER_R
	if bname == "head" or bname.begins_with("neck"):
		return ZONE_HEAD_HOOD
	return ZONE_TORSO_FRONT

# Static caches shared across characters & scene reloads
static var _splat_atlas_tex: ImageTexture
static var _socket_cache := {}  # cache_key -> Array[Dictionary]
static var _snow_mesh: ArrayMesh
static var _mud_mesh: ArrayMesh
static var _snow_mat: ShaderMaterial
static var _mud_mat: ShaderMaterial

var _skeleton: Skeleton3D
var _modifier: SkeletonModifier3D
var _sockets: Array[Dictionary] = []
var _snow_mmi: MultiMeshInstance3D
var _mud_mmi: MultiMeshInstance3D
var _snow_mm: MultiMesh
var _mud_mm: MultiMesh

var _snow_scales: PackedFloat32Array
var _mud_scales: PackedFloat32Array
var _snow_slush: PackedFloat32Array
var _mud_moist: PackedFloat32Array
var _bone_poses: Array[Transform3D] = []

var _shed_snow_cd := 0.0
var _shed_mud_cd := 0.0
var _needs_pose_sync := true


## Clears static GPU/mesh caches if needed (e.g. cleanup checks).
static func clear_static_caches() -> void:
	_splat_atlas_tex = null
	_socket_cache.clear()
	_snow_mesh = null
	_mud_mesh = null
	_snow_mat = null
	_mud_mat = null


## Builds or returns the cached 1024x1024 RGBA8 crisp splatter-droplet & frost-crystal atlas:
##   R = sharp mud/slush splatter droplets, vertical calf streaks & micro-spray specks
##   G = irregular angular mud clods & chipped dry mud crust flakes
##   B = crystalline frost grains & fractured snow crust flakes
##   A = fine woven cloth / capillary edge breakup
static func get_splat_atlas_texture() -> ImageTexture:
	if _splat_atlas_tex != null:
		return _splat_atlas_tex

	var cache_path := "user://soldier_splat_atlas_v2.png"
	if FileAccess.file_exists(cache_path):
		var cached := Image.load_from_file(cache_path)
		if cached != null and cached.get_width() == ATLAS_SIZE and cached.get_height() == ATLAS_SIZE:
			cached.generate_mipmaps()
			_splat_atlas_tex = ImageTexture.create_from_image(cached)
			return _splat_atlas_tex

	var sz := ATLAS_SIZE
	var mask := sz - 1
	var buf := PackedByteArray()
	buf.resize(sz * sz * 4)
	buf.fill(0)

	var rng := RandomNumberGenerator.new()
	rng.seed = 904217

	# 1. R Channel: Directional calf-splash bursts, teardrop streaks & flung satellite droplets
	for _b in 220:
		var bx := rng.randf_range(0.0, float(sz))
		var by := rng.randf_range(0.0, float(sz))
		var ang := rng.randf_range(-0.30, 0.30)  # primarily vertical streaks & splashes
		var main_rx := rng.randf_range(4.2, 10.5)
		var main_ry := main_rx * rng.randf_range(1.35, 3.10)
		_stamp_organic_drop(buf, sz, mask, bx, by, main_rx, main_ry, ang, 0.28, rng.randf(), 0, 255, true)
		var sat_n := rng.randi_range(5, 8)
		for _s in sat_n:
			var sa := ang + rng.randf_range(-1.15, 1.15)
			var dist := rng.randf_range(main_ry * 0.75, main_ry * 2.3 + 12.0)
			var sx := bx + sin(sa) * dist * 0.75
			var sy := by + cos(sa) * dist * (1.0 if rng.randf() < 0.65 else -0.75)
			var sr := rng.randf_range(1.6, 4.4)
			_stamp_organic_drop(buf, sz, mask, sx, sy, sr, sr * rng.randf_range(1.0, 1.8), sa, 0.20, rng.randf(), 0, rng.randi_range(215, 255), false)

	for _m in 950:
		var mx := rng.randf_range(0.0, float(sz))
		var my := rng.randf_range(0.0, float(sz))
		var mr := rng.randf_range(1.3, 2.9)
		_stamp_organic_drop(buf, sz, mask, mx, my, mr, mr * rng.randf_range(0.9, 1.5), rng.randf() * TAU, 0.14, rng.randf(), 0, rng.randi_range(195, 255), false)

	# 2. G Channel: Cohesive chunky mud clods & crisp chipped dry soil flakes
	for _c in 820:
		var cx := rng.randf_range(0.0, float(sz))
		var cy := rng.randf_range(0.0, float(sz))
		var rx := rng.randf_range(8.5, 24.0)
		var ry := rng.randf_range(7.0, 21.0)
		var peak := rng.randi_range(155, 255)
		_stamp_organic_drop(buf, sz, mask, cx, cy, rx, ry, rng.randf() * TAU, 0.36, rng.randf(), 1, peak, false)

	for _k in 320:
		var kx := rng.randf_range(0.0, float(sz))
		var ky := rng.randf_range(0.0, float(sz))
		var krx := rng.randf_range(2.2, 6.8)
		var kry := rng.randf_range(1.8, 5.2)
		_carve_drop(buf, sz, mask, kx, ky, krx, kry, rng.randf() * TAU, rng.randf(), 1, rng.randi_range(40, 125))

	# 3. B Channel: Irregular granular snow crusts & fine frost crystal clusters (organic jagged edges, no 4-star artifacts)
	for _h in 240:
		var hx := rng.randf_range(0.0, float(sz))
		var hy := rng.randf_range(0.0, float(sz))
		var hrx := rng.randf_range(6.5, 14.5)
		var hry := rng.randf_range(5.5, 13.0)
		_stamp_organic_drop(buf, sz, mask, hx, hy, hrx, hry, rng.randf() * TAU, 0.42, rng.randf(), 2, rng.randi_range(185, 255), false)
		var grains := rng.randi_range(12, 18)
		for _g in grains:
			var ga := rng.randf() * TAU
			var gd := rng.randf_range(hrx * 0.4, hrx * 1.9 + 8.0)
			var gx := hx + cos(ga) * gd
			var gy := hy + sin(ga) * gd
			var grx := rng.randf_range(1.5, 4.4)
			var gry := rng.randf_range(1.8, 5.6)
			_stamp_organic_drop(buf, sz, mask, gx, gy, grx, gry, rng.randf() * TAU, 0.34, rng.randf(), 2, rng.randi_range(175, 255), false)

	for _fg in 1500:
		var fx := rng.randf_range(0.0, float(sz))
		var fy := rng.randf_range(0.0, float(sz))
		var fr := rng.randf_range(1.3, 3.0)
		_stamp_organic_drop(buf, sz, mask, fx, fy, fr, fr * rng.randf_range(0.85, 1.6), rng.randf() * TAU, 0.28, rng.randf(), 2, rng.randi_range(185, 255), false)

	# 4. A Channel: Fast tiled 128x128 woven thread & capillary edge breakup
	var tile_a := PackedByteArray()
	tile_a.resize(128 * 128)
	for py in 128:
		var wy := 0.5 + 0.5 * sin(float(py) * 1.25)
		for px in 128:
			var wx := 0.5 + 0.5 * sin(float(px) * 1.25)
			var h := fmod(sin(float(px) * 12.9898 + float(py) * 78.233) * 43758.5453, 1.0)
			if h < 0.0:
				h += 1.0
			var v := clampf(0.28 + 0.34 * wx * wy + 0.38 * h, 0.0, 1.0)
			tile_a[py * 128 + px] = int(v * 255.0)
	for py in sz:
		var row_src := (py & 127) * 128
		var row_dst := py * sz * 4
		for px in sz:
			buf[row_dst + px * 4 + 3] = tile_a[row_src + (px & 127)]

	var img := Image.create_from_data(sz, sz, false, Image.FORMAT_RGBA8, buf)
	img.save_png(cache_path)
	img.generate_mipmaps()
	_splat_atlas_tex = ImageTexture.create_from_image(img)
	return _splat_atlas_tex


static func _stamp_organic_drop(buf: PackedByteArray, sz: int, mask: int, cx: float, cy: float, rx: float, ry: float, angle: float, jag: float, seed_f: float, ch: int, peak: int, teardrop: bool) -> void:
	var ca := cos(-angle)
	var sa := sin(-angle)
	var pad := int(ceil(maxf(rx, ry) * (1.0 + jag))) + 2
	var x0 := int(floor(cx)) - pad
	var x1 := int(ceil(cx)) + pad
	var y0 := int(floor(cy)) - pad
	var y1 := int(ceil(cy)) + pad
	var p1 := seed_f * 19.3
	var p2 := seed_f * 31.7
	var p3 := seed_f * 47.1
	var inv_rx := 1.0 / maxf(rx, 0.5)
	var inv_ry := 1.0 / maxf(ry, 0.5)
	var max_r2 := (1.0 + jag) * (1.0 + jag)

	for py in range(y0, y1 + 1):
		var dy := float(py) - cy
		var wy := (py & mask) * sz * 4
		for px in range(x0, x1 + 1):
			var dx := float(px) - cx
			var lx := dx * ca - dy * sa
			var ly := dx * sa + dy * ca
			var qx := lx * inv_rx
			if teardrop:
				var t := clampf(0.5 - ly * 0.5 * inv_ry, 0.0, 1.0)
				qx = lx / maxf(rx * (0.48 + 0.64 * t), 0.5)
			var qy := ly * inv_ry
			var d2 := qx * qx + qy * qy
			if d2 > max_r2:
				continue
			var d := sqrt(d2)
			# Fast trigonometric angular perturbation via normalized (ux, uy) without atan2!
			var inv_d := 1.0 / maxf(d, 0.001)
			var ux := qx * inv_d
			var uy := qy * inv_d
			var h3 := ux * (4.0 * ux * ux - 3.0)
			var h5 := uy * (4.0 * uy * uy - 3.0)
			var edge := 1.0 + jag * (0.50 * sin(h3 * 2.2 + p1) + 0.32 * cos(h5 * 2.6 - p2) + 0.18 * sin((ux - uy) * 4.5 + p3))
			var val := clampf((edge - d) * 6.0, 0.0, 1.0)
			if val > 0.0:
				var iv := int(val * float(peak))
				var idx := wy + (px & mask) * 4 + ch
				if iv > buf[idx]:
					buf[idx] = iv


static func _carve_drop(buf: PackedByteArray, sz: int, mask: int, cx: float, cy: float, rx: float, ry: float, angle: float, seed_f: float, ch: int, floor_val: int) -> void:
	var ca := cos(-angle)
	var sa := sin(-angle)
	var pad := int(ceil(maxf(rx, ry) * 1.35)) + 1
	var x0 := int(floor(cx)) - pad
	var x1 := int(ceil(cx)) + pad
	var y0 := int(floor(cy)) - pad
	var y1 := int(ceil(cy)) + pad
	var inv_rx := 1.0 / maxf(rx, 0.5)
	var inv_ry := 1.0 / maxf(ry, 0.5)
	var p1 := seed_f * 23.1

	for py in range(y0, y1 + 1):
		var dy := float(py) - cy
		var wy := (py & mask) * sz * 4
		for px in range(x0, x1 + 1):
			var dx := float(px) - cx
			var qx := (dx * ca - dy * sa) * inv_rx
			var qy := (dx * sa + dy * ca) * inv_ry
			var d := sqrt(qx * qx + qy * qy)
			if d > 1.3:
				continue
			var edge := 1.0 + 0.25 * sin(atan2(qy, qx) * 4.0 + p1)
			if d < edge:
				var idx := wy + (px & mask) * 4 + ch
				if buf[idx] > floor_val:
					buf[idx] = floor_val


## Builds sculpted watertight flattened snow-cake / mud-clod meshes from a subdivided SphereMesh
## (organic rounded-crust silhouettes hugging boots & cloth without sharp star spikes).
static func _get_chunk_mesh(is_mud: bool) -> ArrayMesh:
	if is_mud and _mud_mesh != null:
		return _mud_mesh
	if not is_mud and _snow_mesh != null:
		return _snow_mesh

	var sph := SphereMesh.new()
	sph.radius = 0.0195 if not is_mud else 0.012
	sph.height = 0.0105 if not is_mud else 0.0070
	sph.radial_segments = 12 if not is_mud else 10
	sph.rings = 6 if not is_mud else 5

	var src := ArrayMesh.new()
	src.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sph.get_mesh_arrays())
	var mdt := MeshDataTool.new()
	mdt.create_from_surface(src, 0)

	# Displace strictly by spatial coordinate so UV seam vertices move identically (100% watertight)
	for i in mdt.get_vertex_count():
		var v := mdt.get_vertex(i)
		var r_xz := Vector2(v.x, v.z).length()
		var n1 := sin(v.x * 165.0 + v.z * 135.0 + (2.4 if is_mud else 0.7))
		var n2 := cos(v.z * 215.0 - v.y * 145.0 + (4.1 if is_mud else 1.8))
		var n3 := sin((v.x - v.z) * 280.0 + 0.9)
		var radial := 0.82 + 0.22 * n1 + 0.14 * n2 + 0.08 * n3
		var out_x := v.x * radial * 1.15
		var out_z := v.z * radial * 0.95
		var out_y := v.y
		if out_y > 0.0:
			# Craggy flat-topped packed snow crust / gnarly mud clod (no smooth pebble domes)
			var lump := 0.78 + 0.30 * absf(n1 * 0.55 + n2 * 0.45) + 0.14 * n3
			var rim_bevel := lerpf(1.0, 0.84, clampf(r_xz / sph.radius, 0.0, 1.0))
			out_y = out_y * lump * rim_bevel + (0.0010 if not is_mud else 0.0006)
		else:
			# Solid embedded underside (~45% inside boot/cloth so grazing angles never show floating gaps)
			out_y = out_y * 0.75 - 0.0016
		mdt.set_vertex(i, Vector3(out_x, out_y, out_z))

	var sculpted := ArrayMesh.new()
	mdt.commit_to_surface(sculpted)
	var st := SurfaceTool.new()
	st.create_from(sculpted, 0)
	st.generate_normals()
	st.generate_tangents()
	var final_mesh := st.commit()

	if is_mud:
		_mud_mesh = final_mesh
	else:
		_snow_mesh = final_mesh
	return final_mesh


static func _get_clump_material(is_mud: bool) -> ShaderMaterial:
	if is_mud and _mud_mat != null:
		return _mud_mat
	if not is_mud and _snow_mat != null:
		return _snow_mat

	var mat := ShaderMaterial.new()
	mat.shader = CLUMP_SHADER
	mat.set_shader_parameter("clump_type", 1 if is_mud else 0)
	if ResourceLoader.exists(SNOW_DIFF):
		mat.set_shader_parameter("snow_albedo", load(SNOW_DIFF))
	if ResourceLoader.exists(SNOW_NOR):
		mat.set_shader_parameter("snow_normal", load(SNOW_NOR))
	if ResourceLoader.exists(SNOW_ROUGH):
		mat.set_shader_parameter("snow_rough", load(SNOW_ROUGH))
	if ResourceLoader.exists(MUD_DIFF):
		mat.set_shader_parameter("mud_albedo", load(MUD_DIFF))
	if ResourceLoader.exists(MUD_NOR):
		mat.set_shader_parameter("mud_normal", load(MUD_NOR))
	if ResourceLoader.exists(MUD_ROUGH):
		mat.set_shader_parameter("mud_rough", load(MUD_ROUGH))

	if is_mud:
		_mud_mat = mat
	else:
		_snow_mat = mat
	return mat


## Deterministic stratified triangle sampler cached once per mesh path.
## Produces ~232 sockets weighted toward boot outsole lugs, toe welt, heel counter,
## ankle cuff, shins/knee pads, thigh/poncho hem, gloved palms, torso & backpack/helmet.
static func _get_or_build_sockets(mi: MeshInstance3D, bs: Skeleton3D, cache_key: String) -> Array[Dictionary]:
	if _socket_cache.has(cache_key):
		return _socket_cache[cache_key]

	var sockets: Array[Dictionary] = []
	var mesh := mi.mesh
	if mesh == null or mesh.get_surface_count() == 0 or mi.skin == null:
		return sockets

	var arr := mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var norms: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var bones_arr = arr[Mesh.ARRAY_BONES]
	var weights_arr = arr[Mesh.ARRAY_WEIGHTS]
	if verts.is_empty() or indices.is_empty() or bones_arr == null or weights_arr == null:
		return sockets

	var n_verts := verts.size()
	var infl_per_vert: int = int(bones_arr.size()) / n_verts
	var n_binds := mi.skin.get_bind_count()

	var bind_to_bone := PackedInt32Array()
	bind_to_bone.resize(n_binds)
	var bind_zone := PackedInt32Array()
	bind_zone.resize(n_binds)
	var inv_binds: Array[Transform3D] = []
	inv_binds.resize(n_binds)
	for bi in n_binds:
		var bn := mi.skin.get_bind_name(bi)
		var bidx := bs.find_bone(bn) if bn != "" else mi.skin.get_bind_bone(bi)
		if bidx < 0:
			bidx = 0
		bind_to_bone[bi] = bidx
		bind_zone[bi] = _bone_to_zone(bs.get_bone_name(bidx))
		inv_binds[bi] = mi.skin.get_bind_pose(bi)

	var min_y := INF
	var max_y := -INF
	for v in verts:
		min_y = minf(min_y, v.y)
		max_y = maxf(max_y, v.y)
	var inv_h := 1.0 / maxf(max_y - min_y, 0.001)

	# Bucket candidate triangle centroids into anatomical strata:
	var buckets := {
		"sole_l":   {"quota": 34, "spacing": 0.011, "s_scale": Vector3(1.08, 0.95, 1.08), "m_scale": Vector3(0.95, 0.85, 0.95), "t0": 0.04, "t1": 0.26, "tris": []},
		"sole_r":   {"quota": 34, "spacing": 0.011, "s_scale": Vector3(1.08, 0.95, 1.08), "m_scale": Vector3(0.95, 0.85, 0.95), "t0": 0.04, "t1": 0.26, "tris": []},
		"boot_l":   {"quota": 28, "spacing": 0.014, "s_scale": Vector3(1.04, 0.86, 1.02), "m_scale": Vector3(0.88, 0.70, 0.88), "t0": 0.14, "t1": 0.50, "tris": []},
		"boot_r":   {"quota": 28, "spacing": 0.014, "s_scale": Vector3(1.04, 0.86, 1.02), "m_scale": Vector3(0.88, 0.70, 0.88), "t0": 0.14, "t1": 0.50, "tris": []},
		"cuff_l":   {"quota": 16, "spacing": 0.020, "s_scale": Vector3(0.92, 0.76, 0.90), "m_scale": Vector3(0.80, 0.62, 0.80), "t0": 0.26, "t1": 0.65, "tris": []},
		"cuff_r":   {"quota": 16, "spacing": 0.020, "s_scale": Vector3(0.92, 0.76, 0.90), "m_scale": Vector3(0.80, 0.62, 0.80), "t0": 0.26, "t1": 0.65, "tris": []},
		"shin_l":   {"quota": 10, "spacing": 0.030, "s_scale": Vector3(0.82, 0.62, 0.82), "m_scale": Vector3(0.72, 0.52, 0.72), "t0": 0.28, "t1": 0.72, "tris": []},
		"shin_r":   {"quota": 10, "spacing": 0.030, "s_scale": Vector3(0.82, 0.62, 0.82), "m_scale": Vector3(0.72, 0.52, 0.72), "t0": 0.28, "t1": 0.72, "tris": []},
		"knee_l":   {"quota": 10, "spacing": 0.024, "s_scale": Vector3(0.88, 0.68, 0.88), "m_scale": Vector3(0.80, 0.58, 0.80), "t0": 0.26, "t1": 0.70, "tris": []},
		"knee_r":   {"quota": 10, "spacing": 0.024, "s_scale": Vector3(0.88, 0.68, 0.88), "m_scale": Vector3(0.80, 0.58, 0.80), "t0": 0.26, "t1": 0.70, "tris": []},
		"thigh_hem":{"quota": 18, "spacing": 0.044, "s_scale": Vector3(0.90, 0.64, 0.88), "m_scale": Vector3(0.78, 0.52, 0.78), "t0": 0.26, "t1": 0.78, "tris": []},
		"hands":    {"quota": 14, "spacing": 0.026, "s_scale": Vector3(0.68, 0.56, 0.68), "m_scale": Vector3(0.64, 0.50, 0.64), "t0": 0.20, "t1": 0.68, "tris": []},
		"torso_f":  {"quota": 10, "spacing": 0.052, "s_scale": Vector3(0.92, 0.64, 0.90), "m_scale": Vector3(0.80, 0.50, 0.80), "t0": 0.30, "t1": 0.80, "tris": []},
		"torso_b":  {"quota": 12, "spacing": 0.050, "s_scale": Vector3(0.98, 0.66, 0.94), "m_scale": Vector3(0.84, 0.52, 0.84), "t0": 0.26, "t1": 0.78, "tris": []},
		"top_gear": {"quota": 12, "spacing": 0.048, "s_scale": Vector3(0.90, 0.60, 0.88), "m_scale": Vector3(0.76, 0.48, 0.76), "t0": 0.24, "t1": 0.76, "tris": []},
	}

	var n_tris := indices.size() / 3
	for ti in n_tris:
		var i0 := indices[ti * 3 + 0]
		var i1 := indices[ti * 3 + 1]
		var i2 := indices[ti * 3 + 2]
		var v0 := verts[i0]
		var v1 := verts[i1]
		var v2 := verts[i2]
		var area2 := (v1 - v0).cross(v2 - v0).length()
		if area2 < 1e-8:
			continue
		var pc := (v0 + v1 + v2) / 3.0
		var nc := (norms[i0] + norms[i1] + norms[i2]).normalized()
		var yn := clampf((pc.y - min_y) * inv_h, 0.0, 1.0)
		var xn := pc.x * inv_h
		var zn := pc.z * inv_h

		var bkey := ""
		if yn >= 0.005 and yn < 0.032 and absf(nc.y) < 0.72:
			# Boot outsole lug perimeter & lower welt edge
			bkey = "sole_l" if zn < 0.0 else "sole_r"
		elif yn >= 0.030 and yn < 0.090 and (nc.y > 0.14 or xn > 0.068 or xn < 0.020):
			# Toe cap shelf, lace bridge & heel counter (avoid flat mid-shaft spikes)
			bkey = "boot_l" if zn < 0.0 else "boot_r"
		elif yn >= 0.090 and yn < 0.146:
			bkey = "cuff_l" if zn < 0.0 else "cuff_r"
		elif yn >= 0.142 and yn < 0.245:
			bkey = "shin_l" if zn < 0.0 else "shin_r"
		elif yn >= 0.245 and yn < 0.355 and xn > 0.005:
			bkey = "knee_l" if zn < 0.0 else "knee_r"
		elif yn >= 0.355 and yn < 0.540 and absf(zn) < 0.24:
			bkey = "thigh_hem"
		elif absf(zn) > 0.275 and yn > 0.54 and yn < 0.70:
			bkey = "hands"
		elif yn >= 0.72 and nc.y > 0.38:
			bkey = "top_gear"
		elif yn >= 0.50 and yn < 0.82 and absf(zn) < 0.21:
			if xn >= 0.032:
				bkey = "torso_f"
			elif xn < 0.020:
				bkey = "torso_b"

		if bkey != "":
			(buckets[bkey]["tris"] as Array).append([ti, pc])

	var rng := RandomNumberGenerator.new()
	rng.seed = 40877

	for bkey: String in buckets:
		var cfg: Dictionary = buckets[bkey]
		var cand: Array = cfg["tris"]
		if cand.is_empty():
			continue
		# Deterministic Fisher-Yates shuffle
		for k in range(cand.size() - 1, 0, -1):
			var j := rng.randi_range(0, k)
			var tmp = cand[k]
			cand[k] = cand[j]
			cand[j] = tmp

		var quota: int = cfg["quota"]
		var min_d2: float = float(cfg["spacing"]) * float(cfg["spacing"])
		var chosen_pts: Array[Vector3] = []
		var pass_d2 := min_d2
		for _relax in 2:
			for entry in cand:
				if chosen_pts.size() >= quota:
					break
				var pc: Vector3 = entry[1]
				var ok := true
				for prev in chosen_pts:
					if pc.distance_squared_to(prev) < pass_d2:
						ok = false
						break
				if not ok:
					continue
				chosen_pts.append(pc)
				var ti: int = entry[0]
				var sock := _build_socket_from_tri(
					ti, verts, norms, indices, bones_arr, weights_arr, infl_per_vert,
					n_binds, bind_to_bone, bind_zone, inv_binds,
					min_y, inv_h, cfg, rng
				)
				if not sock.is_empty():
					sockets.append(sock)
			if chosen_pts.size() >= quota:
				break
			pass_d2 *= 0.45

	_socket_cache[cache_key] = sockets
	return sockets


static func _build_socket_from_tri(
	ti: int, verts: PackedVector3Array, norms: PackedVector3Array, indices: PackedInt32Array,
	bones_arr, weights_arr, infl_per_vert: int, n_binds: int,
	bind_to_bone: PackedInt32Array, bind_zone: PackedInt32Array,
	inv_binds: Array[Transform3D],
	min_y: float, inv_h: float, cfg: Dictionary, rng: RandomNumberGenerator
) -> Dictionary:
	var i0 := indices[ti * 3 + 0]
	var i1 := indices[ti * 3 + 1]
	var i2 := indices[ti * 3 + 2]

	# Slightly jittered barycentric point inside triangle
	var r1 := rng.randf_range(0.15, 0.70)
	var r2 := rng.randf_range(0.15, 0.85 - r1)
	var r0 := 1.0 - r1 - r2
	var bary := [r0, r1, r2]
	var vidx := [i0, i1, i2]

	var p_bind := verts[i0] * r0 + verts[i1] * r1 + verts[i2] * r2
	var n_bind := (norms[i0] * r0 + norms[i1] * r1 + norms[i2] * r2).normalized()
	if n_bind.length_squared() < 1e-4:
		n_bind = Vector3.UP

	var ref_up := Vector3.UP if absf(n_bind.y) < 0.90 else Vector3.RIGHT
	var t_bind := n_bind.cross(ref_up).normalized().rotated(n_bind, rng.randf() * TAU).normalized()

	# Accumulate bind-pose skin weights & zone weights across the triangle
	var bind_w := {}
	var zone_w := {}
	var yn := clampf((p_bind.y - min_y) * inv_h, 0.0, 1.0)
	var xn := p_bind.x * inv_h

	for v_k in 3:
		var vi: int = vidx[v_k]
		var bw: float = bary[v_k]
		var base_off := vi * infl_per_vert
		for k in infl_per_vert:
			var w := float(weights_arr[base_off + k]) * bw
			if w <= 0.0001:
				continue
			var bi := int(bones_arr[base_off + k])
			if bi < 0 or bi >= n_binds:
				continue
			bind_w[bi] = float(bind_w.get(bi, 0.0)) + w
			var z := bind_zone[bi]
			if z == ZONE_SHIN_L and yn < 0.132:
				var boot_t := clampf((0.132 - yn) / 0.025, 0.0, 1.0)
				zone_w[ZONE_FOOT_L] = float(zone_w.get(ZONE_FOOT_L, 0.0)) + w * boot_t
				zone_w[ZONE_SHIN_L] = float(zone_w.get(ZONE_SHIN_L, 0.0)) + w * (1.0 - boot_t)
			elif z == ZONE_SHIN_R and yn < 0.132:
				var boot_t := clampf((0.132 - yn) / 0.025, 0.0, 1.0)
				zone_w[ZONE_FOOT_R] = float(zone_w.get(ZONE_FOOT_R, 0.0)) + w * boot_t
				zone_w[ZONE_SHIN_R] = float(zone_w.get(ZONE_SHIN_R, 0.0)) + w * (1.0 - boot_t)
			elif z == ZONE_TORSO_FRONT:
				var back_t := clampf((0.032 - xn) / 0.055, 0.0, 1.0)
				zone_w[ZONE_TORSO_BACK] = float(zone_w.get(ZONE_TORSO_BACK, 0.0)) + w * back_t
				zone_w[ZONE_TORSO_FRONT] = float(zone_w.get(ZONE_TORSO_FRONT, 0.0)) + w * (1.0 - back_t)
			else:
				zone_w[z] = float(zone_w.get(z, 0.0)) + w

	if bind_w.is_empty():
		return {}

	# Keep up to top-4 bind influences for bit-exact GPU Linear Blend Skinning match (zero joint drift!)
	var infl_list: Array = []
	for bi: int in bind_w:
		infl_list.append([bi, float(bind_w[bi])])
	infl_list.sort_custom(func(a, b) -> bool: return float(a[1]) > float(b[1]))
	if infl_list.size() > 4:
		infl_list.resize(4)

	var total_w := 0.0
	for pair in infl_list:
		total_w += float(pair[1])
	if total_w < 0.01:
		return {}

	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	var lpos: Array[Vector3] = []
	var lnrm: Array[Vector3] = []
	var ltang: Array[Vector3] = []

	for pair in infl_list:
		var bi: int = pair[0]
		var w: float = float(pair[1]) / total_w
		var inv_b: Transform3D = inv_binds[bi]
		bones.append(bind_to_bone[bi])
		weights.append(w)
		lpos.append(inv_b * p_bind)
		lnrm.append((inv_b.basis * n_bind).normalized())
		ltang.append((inv_b.basis * t_bind).normalized())

	# Dominant anatomical zone
	var dom_z := 0
	var dom_zw := -1.0
	for z: int in zone_w:
		var zw := float(zone_w[z])
		if zw > dom_zw:
			dom_zw = zw
			dom_z = z

	var is_upward := yn >= 0.55 and n_bind.y > 0.35
	var dir_sensitive := dom_z >= ZONE_SHIN_L and not (yn < 0.14)
	var jiggle := Vector3(rng.randf_range(0.84, 1.28), rng.randf_range(0.80, 1.28), rng.randf_range(0.84, 1.28))

	return {
		"bones": bones,
		"weights": weights,
		"lpos": lpos,
		"lnrm": lnrm,
		"ltang": ltang,
		"zone": dom_z,
		"bind_nrm": n_bind,
		"yn": yn,
		"threshold": rng.randf_range(float(cfg["t0"]), float(cfg["t1"])),
		"snow_scale": (cfg["s_scale"] as Vector3) * jiggle,
		"mud_scale": (cfg["m_scale"] as Vector3) * jiggle,
		"is_upward": is_upward,
		"dir_sensitive": dir_sensitive,
		"seed": rng.randf(),
		"tint": rng.randf(),
		"mix_bias": rng.randf(),
	}


func bind_to_body(bs: Skeleton3D, modifier: SkeletonModifier3D, mi: MeshInstance3D, cache_key: String) -> void:
	unbind()
	if bs == null or mi == null:
		return

	_skeleton = bs
	_modifier = modifier
	_sockets = _get_or_build_sockets(mi, bs, cache_key)
	var count := _sockets.size()
	if count == 0:
		return

	_snow_scales.resize(count)
	_mud_scales.resize(count)
	_snow_slush.resize(count)
	_mud_moist.resize(count)
	_snow_scales.fill(0.0)
	_mud_scales.fill(0.0)
	_snow_slush.fill(0.0)
	_mud_moist.fill(0.85)
	_bone_poses.resize(bs.get_bone_count())

	_snow_mm = MultiMesh.new()
	_snow_mm.transform_format = MultiMesh.TRANSFORM_3D
	_snow_mm.use_custom_data = true
	_snow_mm.mesh = _get_chunk_mesh(false)
	_snow_mm.instance_count = count
	_snow_mm.visible_instance_count = 0

	_snow_mmi = MultiMeshInstance3D.new()
	_snow_mmi.name = "ClingingSnowClumps"
	_snow_mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_snow_mmi.multimesh = _snow_mm
	_snow_mmi.material_override = _get_clump_material(false)
	_snow_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_snow_mmi.extra_cull_margin = 2.0
	_snow_mmi.custom_aabb = AABB(Vector3(-1.5, -1.5, -1.5), Vector3(3.0, 3.0, 3.0))
	bs.add_child(_snow_mmi)

	_mud_mm = MultiMesh.new()
	_mud_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mud_mm.use_custom_data = true
	_mud_mm.mesh = _get_chunk_mesh(true)
	_mud_mm.instance_count = count
	_mud_mm.visible_instance_count = 0

	_mud_mmi = MultiMeshInstance3D.new()
	_mud_mmi.name = "ClingingMudClods"
	_mud_mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_mud_mmi.multimesh = _mud_mm
	_mud_mmi.material_override = _get_clump_material(true)
	_mud_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_mud_mmi.extra_cull_margin = 2.0
	_mud_mmi.custom_aabb = AABB(Vector3(-1.5, -1.5, -1.5), Vector3(3.0, 3.0, 3.0))
	bs.add_child(_mud_mmi)

	if _modifier != null and not _modifier.modification_processed.is_connected(sync_transforms):
		_modifier.modification_processed.connect(sync_transforms)
	_needs_pose_sync = true


func unbind() -> void:
	if _modifier != null and is_instance_valid(_modifier):
		if _modifier.modification_processed.is_connected(sync_transforms):
			_modifier.modification_processed.disconnect(sync_transforms)
	if _snow_mmi != null and is_instance_valid(_snow_mmi):
		_snow_mmi.queue_free()
	if _mud_mmi != null and is_instance_valid(_mud_mmi):
		_mud_mmi.queue_free()
	_snow_mmi = null
	_mud_mmi = null
	_snow_mm = null
	_mud_mm = null
	_skeleton = null
	_modifier = null


func reset() -> void:
	_snow_scales.fill(0.0)
	_mud_scales.fill(0.0)
	_snow_slush.fill(0.0)
	_mud_moist.fill(0.85)
	if _snow_mm != null:
		_snow_mm.visible_instance_count = 0
	if _mud_mm != null:
		_mud_mm.visible_instance_count = 0
	_needs_pose_sync = false


## Advances organic clump growth & shedding and triggers coupled particle shed bursts at exact bone sockets.
func update_simulation(dt: float, weather: Array[Vector4], contact_dir: Array[Vector4], ambient_snow_dust: float, snow_particles: Node, mud_particles: Node) -> void:
	if _skeleton == null or not is_instance_valid(_skeleton) or _sockets.is_empty():
		return
	if _shed_snow_cd > 0.0:
		_shed_snow_cd = maxf(0.0, _shed_snow_cd - dt)
	if _shed_mud_cd > 0.0:
		_shed_mud_cd = maxf(0.0, _shed_mud_cd - dt)

	var count := _sockets.size()
	var shed_snow_idx := -1
	var shed_snow_amt := 0.0
	var shed_mud_idx := -1
	var shed_mud_amt := 0.0
	var shed_mud_dry := false
	var any_visible := false

	for i in count:
		var s: Dictionary = _sockets[i]
		var z: int = s["zone"]
		var w: Vector4 = weather[z]
		var cd: Vector4 = contact_dir[z]
		var mud_w := clampf(w.x, 0.0, 1.0)
		var snow_w := clampf(w.y, 0.0, 1.0)
		var moist := clampf(w.w, 0.0, 1.0)

		if bool(s["is_upward"]):
			snow_w = maxf(snow_w, clampf(ambient_snow_dust * 1.45, 0.0, 0.88))

		if bool(s["dir_sensitive"]):
			var dir_str := clampf(cd.w, 0.0, 1.0)
			if dir_str > 0.05:
				var cdir := Vector3(cd.x, cd.y, cd.z)
				var align := clampf((s["bind_nrm"] as Vector3).dot(cdir) * 0.8 + 0.35, 0.0, 1.0)
				var factor := lerpf(1.0, 0.25 + 1.05 * align, dir_str)
				snow_w *= factor
				mud_w *= factor

		# Deterministic split when both snow and mud occupy the same zone so chunks never Z-fight
		var snow_target := 0.0
		var mud_target := 0.0
		var thresh: float = s["threshold"]
		var snow_raw := clampf((snow_w - thresh) / 0.24, 0.0, 1.0)
		var mud_raw := clampf((mud_w - (thresh + 0.04)) / 0.24, 0.0, 1.0)
		if snow_raw > 0.0 and mud_raw > 0.0:
			var prefer_snow: bool = (snow_w + (float(s["mix_bias"]) - 0.5) * 0.28) >= mud_w
			if prefer_snow:
				snow_target = snow_raw
			else:
				mud_target = mud_raw
		else:
			snow_target = snow_raw
			mud_target = mud_raw

		var prev_s := _snow_scales[i]
		var prev_m := _mud_scales[i]
		var rate_s := 3.6 if snow_target >= prev_s else 5.0
		var rate_m := 3.4 if mud_target >= prev_m else 4.8
		var next_s := move_toward(prev_s, snow_target, dt * rate_s)
		var next_m := move_toward(prev_m, mud_target, dt * rate_m)

		_snow_scales[i] = next_s
		_mud_scales[i] = next_m
		_snow_slush[i] = clampf(mud_w * 0.90, 0.0, 1.0)
		_mud_moist[i] = moist

		if next_s > 0.02 or next_m > 0.02:
			any_visible = true

		# Detect active clump pop-off / shedding and spawn matching 3D particle bursts at exact socket
		var ds := prev_s - next_s
		if prev_s > 0.28 and next_s < 0.16 and ds > 0.03 and ds > shed_snow_amt:
			shed_snow_amt = ds
			shed_snow_idx = i
		var dm := prev_m - next_m
		if prev_m > 0.28 and next_m < 0.16 and dm > 0.03 and dm > shed_mud_amt:
			shed_mud_amt = dm
			shed_mud_idx = i
			shed_mud_dry = moist < 0.40

	if shed_snow_idx >= 0 and _shed_snow_cd <= 0.0 and snow_particles != null and snow_particles.has_method("emit_shed_burst"):
		_shed_snow_cd = 0.22
		snow_particles.emit_shed_burst(_socket_world_pos(shed_snow_idx), clampf(0.38 + shed_snow_amt * 2.0, 0.35, 0.85))

	if shed_mud_idx >= 0 and _shed_mud_cd <= 0.0 and mud_particles != null and mud_particles.has_method("emit_shed_burst"):
		_shed_mud_cd = 0.24
		mud_particles.emit_shed_burst(_socket_world_pos(shed_mud_idx), clampf(0.34 + shed_mud_amt * 2.0, 0.32, 0.80), shed_mud_dry)

	if any_visible or _needs_pose_sync:
		_needs_pose_sync = any_visible
		sync_transforms()


## Locks every active snow chunk & mud clod to Body's live skeleton pose (locomotion, slide, & ragdoll).
func sync_transforms() -> void:
	if _skeleton == null or not is_instance_valid(_skeleton) or _snow_mm == null or _mud_mm == null:
		return

	var bone_count := _skeleton.get_bone_count()
	if _bone_poses.size() != bone_count:
		_bone_poses.resize(bone_count)
	for b in bone_count:
		_bone_poses[b] = _skeleton.get_bone_global_pose(b)

	var s_vis := 0
	var m_vis := 0
	var p_min := Vector3(INF, INF, INF)
	var p_max := Vector3(-INF, -INF, -INF)

	for i in _sockets.size():
		var ss := _snow_scales[i]
		var ms := _mud_scales[i]
		if ss <= 0.02 and ms <= 0.02:
			continue

		var s: Dictionary = _sockets[i]
		var bones: PackedInt32Array = s["bones"]
		var weights: PackedFloat32Array = s["weights"]
		var lpos: Array[Vector3] = s["lpos"]
		var lnrm: Array[Vector3] = s["lnrm"]
		var ltang: Array[Vector3] = s["ltang"]
		var pos := Vector3.ZERO
		var nrm := Vector3.ZERO
		var tang := Vector3.ZERO
		for k in bones.size():
			var w := weights[k]
			var pxf: Transform3D = _bone_poses[bones[k]]
			pos += (pxf * lpos[k]) * w
			nrm += (pxf.basis * lnrm[k]) * w
			tang += (pxf.basis * ltang[k]) * w

		nrm = nrm.normalized()
		tang = (tang - nrm * nrm.dot(tang)).normalized()
		if tang.length_squared() < 1e-4:
			var ref := Vector3.UP if absf(nrm.y) < 0.90 else Vector3.RIGHT
			tang = nrm.cross(ref).normalized()
		var bitang := tang.cross(nrm).normalized()

		p_min = p_min.min(pos)
		p_max = p_max.max(pos)

		if ss > 0.02:
			var sc := (s["snow_scale"] as Vector3) * (0.28 + 0.72 * ss)
			var b := Basis(tang * sc.x, nrm * sc.y, bitang * sc.z)
			_snow_mm.set_instance_transform(s_vis, Transform3D(b, pos))
			_snow_mm.set_instance_custom_data(s_vis, Color(float(s["seed"]), ss, _snow_slush[i], float(s["tint"])))
			s_vis += 1

		if ms > 0.02:
			var sc := (s["mud_scale"] as Vector3) * (0.28 + 0.72 * ms)
			var b := Basis(tang * sc.x, nrm * sc.y, bitang * sc.z)
			_mud_mm.set_instance_transform(m_vis, Transform3D(b, pos))
			_mud_mm.set_instance_custom_data(m_vis, Color(float(s["seed"]), ms, _mud_moist[i], float(s["tint"])))
			m_vis += 1

	_snow_mm.visible_instance_count = s_vis
	_mud_mm.visible_instance_count = m_vis

	if s_vis > 0 or m_vis > 0:
		var aabb := AABB(p_min - Vector3(0.25, 0.25, 0.25), (p_max - p_min) + Vector3(0.50, 0.50, 0.50))
		if _snow_mmi != null:
			_snow_mmi.custom_aabb = aabb
		if _mud_mmi != null:
			_mud_mmi.custom_aabb = aabb


func get_active_counts() -> Vector2i:
	var s := _snow_mm.visible_instance_count if _snow_mm != null else 0
	var m := _mud_mm.visible_instance_count if _mud_mm != null else 0
	return Vector2i(s, m)


func _socket_world_pos(idx: int) -> Vector3:
	var s: Dictionary = _sockets[idx]
	var bones: PackedInt32Array = s["bones"]
	var weights: PackedFloat32Array = s["weights"]
	var lpos: Array[Vector3] = s["lpos"]
	var pos := Vector3.ZERO
	for k in bones.size():
		pos += (_skeleton.get_bone_global_pose(bones[k]) * lpos[k]) * weights[k]
	return _skeleton.global_transform * pos
