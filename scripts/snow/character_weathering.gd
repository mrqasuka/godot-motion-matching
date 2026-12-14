# Dynamic per-zone mud, snow, and wetness accumulation & shedding simulator for CustomBody characters
# (primarily res://assets/soldier/soldier.glb, with seamless fallback sync when BodySwitcher toggles to Manny).
#
# Tracks 15 anatomical zones (boots, shins/knees, thighs/hem, hands/gloves, forearms, shoulders,
# torso_front, torso_back, head/hood) across walking, running splatter, crouch-sliding, puddle/creek
# wading & rinsing, snowfall dusting, and real Jolt PhysicalBone3D / Euphoria ragdoll ground contacts.
class_name CharacterWeathering
extends Node

const SOLDIER_SHADER := preload("res://shaders/snow/soldier_weathering.gdshader")
const CHARACTER_CLUMPS := preload("res://scripts/snow/character_clumps.gd")
const SNOW_DIFF := "res://assets/snow_forest/textures/snow_02_diff_2k.jpg"
const SNOW_NOR := "res://assets/snow_forest/textures/snow_02_nor_gl_2k.jpg"
const SNOW_ROUGH := "res://assets/snow_forest/textures/snow_02_rough_2k.jpg"
const MUD_DIFF := "res://assets/mud_meadow/textures/brown_mud_02_diff_2k.jpg"
const MUD_NOR := "res://assets/mud_meadow/textures/brown_mud_02_nor_gl_2k.jpg"
const MUD_ROUGH := "res://assets/mud_meadow/textures/brown_mud_02_rough_2k.jpg"

const ZONE_COUNT := 15
enum Zone {
	FOOT_L = 0,
	FOOT_R = 1,
	SHIN_L = 2,
	SHIN_R = 3,
	THIGH_L = 4,
	THIGH_R = 5,
	HAND_L = 6,
	HAND_R = 7,
	FOREARM_L = 8,
	FOREARM_R = 9,
	SHOULDER_L = 10,
	SHOULDER_R = 11,
	TORSO_FRONT = 12,
	TORSO_BACK = 13,
	HEAD_HOOD = 14,
}

# Representative bone + capsule radius per zone for kinematic proximity & bind-space transforms
const ZONE_BONES: Array[Array] = [
	["foot_l", "ball_l", 0.065],
	["foot_r", "ball_r", 0.065],
	["calf_l", "foot_l", 0.072],
	["calf_r", "foot_r", 0.072],
	["thigh_l", "calf_l", 0.095],
	["thigh_r", "calf_r", 0.095],
	["hand_l", "middle_02_l", 0.045],
	["hand_r", "middle_02_r", 0.045],
	["lowerarm_l", "hand_l", 0.055],
	["lowerarm_r", "hand_r", 0.055],
	["upperarm_l", "lowerarm_l", 0.075],
	["upperarm_r", "lowerarm_r", 0.075],
	["spine_03", "pelvis", 0.155],
	["spine_03", "pelvis", 0.155],
	["head", "neck_01", 0.115],
]

# Static cache: original mesh key -> { "mesh": ArrayMesh }
static var _annotated_cache := {}

var surface_sampler: Callable
var ground: Node
var snow_particles: Node
var mud_particles: Node
var snowfall_active_getter: Callable
var water_level := 0.034
var mode_hint := "alpine"  # "alpine", "snow", "mud"

var player: Player
var _ragdoll: Node
var _foley: Node
var _body_switcher: Node

var _active_skeleton: Skeleton3D
var _active_mesh_inst: MeshInstance3D
var _active_skin_binds: Array[Basis] = []
var _soldier_mat: ShaderMaterial
var _clumps: CHARACTER_CLUMPS
var _fallback_gear_mats: Array[ShaderMaterial] = []

# Per-zone state arrays (16 elements to match GLSL uniform vec4[16])
var _weather: Array[Vector4] = []     # (mud_mass, snow_mass, wetness, mud_moisture)
var _contact_dir: Array[Vector4] = [] # (bind_dir.xyz, directional_smear_weight)
var _ambient_snow_dust := 0.0
var _prev_speed := 0.0
var _shed_cooldown := 0.0
var _was_in_air := false
var _bound_body_path := ""


func _ready() -> void:
	player = get_parent() as Player
	_weather.resize(16)
	_contact_dir.resize(16)
	_clumps = CHARACTER_CLUMPS.new()
	reset_weathering()
	_discover_components()
	_bind_signals()
	call_deferred("_sync_active_body", true)


func _exit_tree() -> void:
	if _clumps != null:
		_clumps.unbind()


func reset_weathering() -> void:
	for i in 16:
		_weather[i] = Vector4(0.0, 0.0, 0.0, 0.85)
		_contact_dir[i] = Vector4(0.0, -1.0, 0.0, 0.0)
	_ambient_snow_dust = 0.0
	if _clumps != null:
		_clumps.reset()
	_push_shader_uniforms()


func set_fallback_gear_mats(mats: Array[ShaderMaterial]) -> void:
	_fallback_gear_mats = mats


## Returns mud carry (0..1) for InteractiveGround to stain snow footprints when stepping out of mud.
func get_boot_mud_carry(side: int) -> float:
	if side == 0:
		return clampf(_weather[Zone.FOOT_L].x * (0.45 + 0.55 * _weather[Zone.FOOT_L].w), 0.0, 1.0)
	elif side == 1:
		return clampf(_weather[Zone.FOOT_R].x * (0.45 + 0.55 * _weather[Zone.FOOT_R].w), 0.0, 1.0)
	# Body slide / ragdoll average lower-body mud carry
	var m := maxf(maxf(_weather[Zone.THIGH_L].x, _weather[Zone.THIGH_R].x), maxf(_weather[Zone.SHIN_L].x, _weather[Zone.SHIN_R].x))
	return clampf(m * 0.85, 0.0, 1.0)


func get_zone_state(zone_idx: int) -> Vector4:
	if zone_idx < 0 or zone_idx >= ZONE_COUNT:
		return Vector4.ZERO
	return _weather[zone_idx]


func get_summary() -> Dictionary:
	var cc := _clumps.get_active_counts() if _clumps != null else Vector2i.ZERO
	return {
		"foot_l": _weather[Zone.FOOT_L],
		"foot_r": _weather[Zone.FOOT_R],
		"shin_l": _weather[Zone.SHIN_L],
		"shin_r": _weather[Zone.SHIN_R],
		"thigh_l": _weather[Zone.THIGH_L],
		"thigh_r": _weather[Zone.THIGH_R],
		"hand_l": _weather[Zone.HAND_L],
		"hand_r": _weather[Zone.HAND_R],
		"torso_front": _weather[Zone.TORSO_FRONT],
		"torso_back": _weather[Zone.TORSO_BACK],
		"head_hood": _weather[Zone.HEAD_HOOD],
		"ambient_snow_dust": _ambient_snow_dust,
		"active_body": _bound_body_path,
		"snow_clumps": cc.x,
		"mud_clods": cc.y,
	}


func _discover_components() -> void:
	if player == null:
		return
	for c in player.components:
		if c.has_method("trigger_ragdoll"):
			_ragdoll = c
		if c.has_signal("event_played"):
			_foley = c
		if c.has_signal("body_switched"):
			_body_switcher = c


func _bind_signals() -> void:
	if ground != null:
		if ground.has_signal("foot_stamped") and not ground.foot_stamped.is_connected(_on_foot_stamped):
			ground.foot_stamped.connect(_on_foot_stamped)
		if ground.has_signal("slide_carved") and not ground.slide_carved.is_connected(_on_slide_carved):
			ground.slide_carved.connect(_on_slide_carved)
		if "boot_mud_getter" in ground:
			ground.boot_mud_getter = Callable(self, "get_boot_mud_carry")
	if _foley != null and not _foley.event_played.is_connected(_on_foley_event):
		_foley.event_played.connect(_on_foley_event)
	if _body_switcher != null and not _body_switcher.body_switched.is_connected(_on_body_switched):
		_body_switcher.body_switched.connect(_on_body_switched)


func _on_body_switched(_path: String) -> void:
	call_deferred("_sync_active_body", true)


func _sync_active_body(force := false) -> void:
	if player == null or player.visual == null or player.visual.get_child_count() == 0:
		return
	var manny: Node3D = player.visual.get_child(0)
	var ms := Mannequin.find_skeleton(manny)
	if ms == null:
		return

	var active_mod: SkeletonModifier3D = null
	var active_path := ""
	for c in ms.get_children():
		if c is SkeletonModifier3D and c.has_meta("body_path") and c.visible:
			active_mod = c as SkeletonModifier3D
			active_path = String(c.get_meta("body_path"))
			break

	if not force and active_path == _bound_body_path and is_instance_valid(_active_skeleton):
		return
	_bound_body_path = active_path

	if active_mod != null:
		var bs := active_mod.find_child("Body", false, false) as Skeleton3D
		if bs != null:
			_active_skeleton = bs
			_bind_soldier_materials(bs, active_mod, active_path)
			_push_shader_uniforms()
			return

	# Fallback: Manny is active
	if _clumps != null:
		_clumps.unbind()
	_active_skeleton = ms
	_active_mesh_inst = null
	_active_skin_binds.clear()
	_push_shader_uniforms()


func _bind_soldier_materials(bs: Skeleton3D, modifier: SkeletonModifier3D, body_path: String) -> void:
	_active_mesh_inst = null
	_active_skin_binds.clear()
	var meshes := bs.find_children("*", "MeshInstance3D", true, false)
	if meshes.is_empty():
		return

	# Ensure crisp Option A material_overlay shader exists (never overrides soldier.glb's 4K base material)
	if _soldier_mat == null:
		_soldier_mat = ShaderMaterial.new()
		_soldier_mat.shader = SOLDIER_SHADER
		_soldier_mat.set_shader_parameter("splat_atlas", CHARACTER_CLUMPS.get_splat_atlas_texture())
		if ResourceLoader.exists(MUD_DIFF):
			_soldier_mat.set_shader_parameter("mud_albedo", load(MUD_DIFF))
		if ResourceLoader.exists(MUD_NOR):
			_soldier_mat.set_shader_parameter("mud_normal", load(MUD_NOR))
		if ResourceLoader.exists(MUD_ROUGH):
			_soldier_mat.set_shader_parameter("mud_rough", load(MUD_ROUGH))
		if ResourceLoader.exists(SNOW_DIFF):
			_soldier_mat.set_shader_parameter("snow_albedo", load(SNOW_DIFF))
		if ResourceLoader.exists(SNOW_NOR):
			_soldier_mat.set_shader_parameter("snow_normal", load(SNOW_NOR))
		if ResourceLoader.exists(SNOW_ROUGH):
			_soldier_mat.set_shader_parameter("snow_rough", load(SNOW_ROUGH))

	for mi_node in meshes:
		var mi := mi_node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		if mi.material_overlay == _soldier_mat:
			if _active_mesh_inst == null:
				_active_mesh_inst = mi
				_cache_skin_binds(bs, mi)
			continue
		var cache_key := "%s::%s" % [body_path, mi.name]
		var entry: Dictionary
		if _annotated_cache.has(cache_key):
			entry = _annotated_cache[cache_key]
		else:
			entry = _build_annotated_mesh(mi, bs)
			if not entry.is_empty():
				_annotated_cache[cache_key] = entry
		if entry.is_empty():
			continue
		mi.mesh = entry["mesh"]
		mi.material_override = null
		mi.material_overlay = _soldier_mat
		if _active_mesh_inst == null:
			_active_mesh_inst = mi
			_cache_skin_binds(bs, mi)

	if _clumps != null and _active_mesh_inst != null:
		var clump_key := "%s::%s" % [body_path, _active_mesh_inst.name]
		_clumps.bind_to_body(bs, modifier, _active_mesh_inst, clump_key)


func _cache_skin_binds(bs: Skeleton3D, mi: MeshInstance3D) -> void:
	_active_skin_binds.clear()
	var n := bs.get_bone_count()
	_active_skin_binds.resize(n)
	for i in n:
		_active_skin_binds[i] = Basis.IDENTITY
	if mi.skin == null:
		return
	var bc := mi.skin.get_bind_count()
	for i in bc:
		var bname := mi.skin.get_bind_name(i)
		var bi := bs.find_bone(bname) if bname != "" else mi.skin.get_bind_bone(i)
		if bi >= 0 and bi < n:
			_active_skin_binds[bi] = mi.skin.get_bind_pose(i).basis.orthonormalized()


static func _bone_to_zone(bname: String) -> int:
	if bname == "foot_l" or bname == "ball_l":
		return Zone.FOOT_L
	if bname == "foot_r" or bname == "ball_r":
		return Zone.FOOT_R
	if bname.begins_with("calf_") and bname.ends_with("_l"):
		return Zone.SHIN_L
	if bname.begins_with("calf_") and bname.ends_with("_r"):
		return Zone.SHIN_R
	if bname.begins_with("thigh_") and bname.ends_with("_l"):
		return Zone.THIGH_L
	if bname.begins_with("thigh_") and bname.ends_with("_r"):
		return Zone.THIGH_R
	if bname == "hand_l" or (bname.ends_with("_l") and (bname.contains("thumb") or bname.contains("index") or bname.contains("middle") or bname.contains("ring") or bname.contains("pinky"))):
		return Zone.HAND_L
	if bname == "hand_r" or (bname.ends_with("_r") and (bname.contains("thumb") or bname.contains("index") or bname.contains("middle") or bname.contains("ring") or bname.contains("pinky"))):
		return Zone.HAND_R
	if bname.begins_with("lowerarm_") and bname.ends_with("_l"):
		return Zone.FOREARM_L
	if bname.begins_with("lowerarm_") and bname.ends_with("_r"):
		return Zone.FOREARM_R
	if (bname.begins_with("upperarm_") or bname.begins_with("clavicle_")) and bname.ends_with("_l"):
		return Zone.SHOULDER_L
	if (bname.begins_with("upperarm_") or bname.begins_with("clavicle_")) and bname.ends_with("_r"):
		return Zone.SHOULDER_R
	if bname == "head" or bname.begins_with("neck"):
		return Zone.HEAD_HOOD
	return Zone.TORSO_FRONT


## Pre-bakes anatomical zone IDs, within-zone reach, material class, rest positions (CUSTOM0),
## and rest normals (CUSTOM1) onto a duplicated ArrayMesh once per asset path.
static func _build_annotated_mesh(mi: MeshInstance3D, bs: Skeleton3D) -> Dictionary:
	var orig := mi.mesh
	if orig == null or orig.get_surface_count() == 0:
		return {}
	var surf_mat: Material = orig.surface_get_material(0)
	if surf_mat == null:
		surf_mat = mi.get_surface_override_material(0)
	if surf_mat is StandardMaterial3D and (surf_mat as StandardMaterial3D).vertex_color_use_as_albedo:
		var clean_mat := (surf_mat as StandardMaterial3D).duplicate() as StandardMaterial3D
		clean_mat.vertex_color_use_as_albedo = false
		surf_mat = clean_mat

	var arr := orig.surface_get_arrays(0)
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var norms: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var bones = arr[Mesh.ARRAY_BONES]
	var weights = arr[Mesh.ARRAY_WEIGHTS]
	var n_verts := verts.size()
	if n_verts == 0 or bones == null or weights == null:
		return {}

	var infl_per_vert: int = int(bones.size()) / n_verts
	# Map skin bind index -> anatomical zone
	var bind_zone := PackedInt32Array()
	var n_binds := mi.skin.get_bind_count() if mi.skin != null else bs.get_bone_count()
	bind_zone.resize(n_binds)
	for i in n_binds:
		var bn := ""
		if mi.skin != null:
			bn = mi.skin.get_bind_name(i)
			if bn == "":
				var bi := mi.skin.get_bind_bone(i)
				if bi >= 0 and bi < bs.get_bone_count():
					bn = bs.get_bone_name(bi)
		elif i < bs.get_bone_count():
			bn = bs.get_bone_name(i)
		bind_zone[i] = _bone_to_zone(bn)

	# Measure bind-space Y bounds so thresholds stay normalized across any glTF height
	var min_y := INF
	var max_y := -INF
	for v in verts:
		min_y = minf(min_y, v.y)
		max_y = maxf(max_y, v.y)
	var inv_h := 1.0 / maxf(max_y - min_y, 0.001)

	var uv2 := PackedVector2Array()
	uv2.resize(n_verts)
	var colors := PackedColorArray()
	colors.resize(n_verts)
	var custom0 := PackedFloat32Array()
	custom0.resize(n_verts * 4)
	var custom1 := PackedFloat32Array()
	custom1.resize(n_verts * 4)

	var z_scores := PackedFloat32Array()
	z_scores.resize(ZONE_COUNT)

	for i in n_verts:
		var v := verts[i]
		var n := norms[i].normalized() if norms != null and i < norms.size() else Vector3.UP
		var yn := clampf((v.y - min_y) * inv_h, 0.0, 1.0)
		var xn := v.x * inv_h
		var zn := v.z * inv_h

		z_scores.fill(0.0)
		var base_idx: int = i * infl_per_vert
		for k in infl_per_vert:
			var w := float(weights[base_idx + k])
			if w <= 0.0001:
				continue
			var bi := int(bones[base_idx + k])
			if bi < 0 or bi >= n_binds:
				continue
			var z := bind_zone[bi]
			# Refine lower calf below boot cuff into foot zone; split torso front vs back by bind-space X
			if z == Zone.SHIN_L and yn < 0.132:
				var boot_t := clampf((0.132 - yn) / 0.025, 0.0, 1.0)
				z_scores[Zone.FOOT_L] += w * boot_t
				z_scores[Zone.SHIN_L] += w * (1.0 - boot_t)
			elif z == Zone.SHIN_R and yn < 0.132:
				var boot_t := clampf((0.132 - yn) / 0.025, 0.0, 1.0)
				z_scores[Zone.FOOT_R] += w * boot_t
				z_scores[Zone.SHIN_R] += w * (1.0 - boot_t)
			elif z == Zone.TORSO_FRONT:
				# Spine center in soldier.glb bind space is x ~ 0.045; front poncho/chest is x >= 0.025, backpack/seat is x < 0.025
				var back_t := clampf((0.032 - xn) / 0.055, 0.0, 1.0)
				z_scores[Zone.TORSO_BACK] += w * back_t
				z_scores[Zone.TORSO_FRONT] += w * (1.0 - back_t)
			else:
				z_scores[z] += w

		# Pick primary & secondary zone for smooth joint transitions
		var za := 0
		var zb := 0
		var wa := -1.0
		var wb := -1.0
		for z in ZONE_COUNT:
			var sc := z_scores[z]
			if sc > wa:
				wb = wa; zb = za
				wa = sc; za = z
			elif sc > wb:
				wb = sc; zb = z
		var zblend := 0.0
		if wb > 0.05 and (wa + wb) > 0.001:
			zblend = clampf(wb / (wa + wb), 0.0, 0.5)
		else:
			zb = za

		# Within-zone contact-climb coordinate zone_u (0 = first contact edge, 1 = upper/inner core)
		var zone_u := 0.5
		var contact_boost := 0.0
		match za:
			Zone.FOOT_L, Zone.FOOT_R:
				zone_u = clampf((yn - 0.004) / 0.132, 0.0, 1.0)
				if yn < 0.036:
					contact_boost = clampf((0.036 - yn) / 0.026, 0.0, 1.0)
			Zone.SHIN_L, Zone.SHIN_R:
				zone_u = clampf((yn - 0.125) / 0.215, 0.0, 1.0)
				# Subtle knee pad prominence at front of upper shin
				if yn > 0.245 and yn < 0.345 and xn > 0.042:
					contact_boost = 0.22
			Zone.THIGH_L, Zone.THIGH_R:
				zone_u = clampf((yn - 0.320) / 0.220, 0.0, 1.0)
			Zone.HAND_L, Zone.HAND_R:
				zone_u = clampf((0.382 - absf(zn)) / 0.088, 0.0, 1.0)
				contact_boost = clampf((absf(zn) - 0.330) / 0.045, 0.0, 1.0)
			Zone.FOREARM_L, Zone.FOREARM_R:
				zone_u = clampf((0.315 - absf(zn)) / 0.115, 0.0, 1.0)
			Zone.SHOULDER_L, Zone.SHOULDER_R:
				zone_u = clampf((yn - 0.640) / 0.175, 0.0, 1.0)
			Zone.TORSO_FRONT, Zone.TORSO_BACK:
				zone_u = clampf((yn - 0.355) / 0.455, 0.0, 1.0)
			Zone.HEAD_HOOD:
				zone_u = clampf((yn - 0.800) / 0.195, 0.0, 1.0)

		# Material classification (0=Boot, 1=Cloth Pants/Sleeves, 2=Waterproof Poncho, 3=Gloves, 4=Gear/Backpack/Helmet)
		var mat_id := 1.0
		if yn < 0.136:
			mat_id = 0.0
		elif za == Zone.HAND_L or za == Zone.HAND_R:
			mat_id = 3.0
		elif za == Zone.HEAD_HOOD or (xn < -0.022 and yn > 0.50 and yn < 0.84):
			mat_id = 4.0
		elif yn >= 0.365 and yn <= 0.835 and (za == Zone.TORSO_FRONT or za == Zone.TORSO_BACK or za == Zone.SHOULDER_L or za == Zone.SHOULDER_R or (absf(zn) < 0.215 and yn > 0.39)):
			mat_id = 2.0
		else:
			mat_id = 1.0

		uv2[i] = Vector2(zone_u, mat_id / 4.0)
		colors[i] = Color(float(za) / 15.0, float(zb) / 15.0, zblend, contact_boost)
		var c_off := i * 4
		custom0[c_off + 0] = xn
		custom0[c_off + 1] = yn
		custom0[c_off + 2] = zn
		custom0[c_off + 3] = yn
		custom1[c_off + 0] = n.x
		custom1[c_off + 1] = n.y
		custom1[c_off + 2] = n.z
		custom1[c_off + 3] = 0.0

	arr[Mesh.ARRAY_TEX_UV2] = uv2
	arr[Mesh.ARRAY_COLOR] = colors
	arr[Mesh.ARRAY_CUSTOM0] = custom0
	arr[Mesh.ARRAY_CUSTOM1] = custom1

	var orig_fmt: int = orig.surface_get_format(0)
	var flags := (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) | (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)
	if (orig_fmt & Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS) != 0:
		flags |= Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS

	var new_mesh := ArrayMesh.new()
	new_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, flags)
	if surf_mat != null:
		new_mesh.surface_set_material(0, surf_mat)
	return {"mesh": new_mesh}


# ------------------------------------------------------------------ per-tick gameplay & contact update

func after_animation(dt: float) -> void:
	if player == null or not is_instance_valid(player.character):
		return
	if _shed_cooldown > 0.0:
		_shed_cooldown = maxf(0.0, _shed_cooldown - dt)

	_sync_active_body(false)
	if _active_skeleton == null or not is_instance_valid(_active_skeleton):
		return

	var ch := player.character
	var char_pos := ch.global_position
	var spd := ch.speed_2d() * GaspCharacter.CM
	var accel_jerk := absf(spd - _prev_speed) / maxf(dt, 0.008)
	_prev_speed = spd

	var is_rag: bool = _ragdoll != null and _ragdoll.has_method("bodies_active") and bool(_ragdoll.bodies_active())
	var is_sliding := ch.is_sliding()
	var in_air := (ch.movement_mode == GaspCharacter.MovementMode.IN_AIR)
	var samp := _sample_surface(char_pos.x, char_pos.z)
	var sheltered := bool(samp.get("sheltered", false))

	# 1. Foot wading & continuous immersion in water/snow/mud while grounded
	if not is_rag and not in_air:
		_update_foot_immersion(dt, spd, is_sliding)

	# 2. Crouch-slide scraping across low legs, hips, poncho hem, and trailing hand
	if is_sliding and not is_rag and not in_air:
		_update_slide_contact(dt, spd)

	# 3. Ragdoll & Euphoria real physics limb contacts + soft snow/puddle immersion + palm brace
	if is_rag:
		_update_ragdoll_contacts(dt)

	# 4. Ambient snowfall dusting on upward shoulders/helmet/backpack when snowing outdoors
	var snowing := false
	if snowfall_active_getter.is_valid():
		snowing = bool(snowfall_active_getter.call())
	elif mode_hint == "snow":
		snowing = true
	if snowing and not sheltered:
		_ambient_snow_dust = minf(_ambient_snow_dust + dt * 0.016, 0.44)
	else:
		var dust_melt := 0.065 if sheltered else 0.020
		_ambient_snow_dust = maxf(0.0, _ambient_snow_dust - dt * dust_melt)

	# 5. Drying, snow melting, capillary wicking, and kinematic shedding
	_update_decay_and_shedding(dt, spd, accel_jerk, sheltered, in_air)
	_was_in_air = in_air
	if _clumps != null:
		_clumps.update_simulation(dt, _weather, _contact_dir, _ambient_snow_dust, snow_particles, mud_particles)
	_push_shader_uniforms()


func _sample_surface(x: float, z: float) -> Dictionary:
	if surface_sampler.is_valid():
		return surface_sampler.call(x, z)
	if mode_hint == "snow":
		return {"snow": 1.0, "mud": 0.0, "gravel": 0.0, "height": 0.075, "bank_y": 0.0, "in_water": false, "water_depth": 0.0, "sheltered": false}
	if mode_hint == "mud":
		return {"snow": 0.0, "mud": 1.0, "gravel": 0.0, "height": 0.048, "bank_y": 0.0, "in_water": false, "water_depth": 0.0, "sheltered": false}
	return {"snow": 0.0, "mud": 0.0, "gravel": 1.0, "height": 0.0, "bank_y": 0.0, "in_water": false, "water_depth": 0.0, "sheltered": false}


func _bone_world_pos(bone_name: String) -> Vector3:
	if _active_skeleton == null:
		return player.character.global_position
	var bi := _active_skeleton.find_bone(bone_name)
	if bi < 0:
		return player.character.global_position
	return (_active_skeleton.global_transform * _active_skeleton.get_bone_global_pose(bi)).origin


func _world_dir_to_bind(bone_name: String, world_dir: Vector3) -> Vector3:
	if _active_skeleton == null or world_dir.length_squared() < 1e-6:
		return Vector3.DOWN
	var bi := _active_skeleton.find_bone(bone_name)
	if bi < 0:
		return Vector3.DOWN
	var sk_rot := _active_skeleton.global_transform.basis
	var pose_rot := _active_skeleton.get_bone_global_pose(bi).basis
	var skin_rot := _active_skin_binds[bi] if bi < _active_skin_binds.size() else Basis.IDENTITY
	var total_rot := (sk_rot * pose_rot * skin_rot).orthonormalized()
	return (total_rot.inverse() * world_dir).normalized()


func _blend_contact_dir(zone_idx: int, bind_dir: Vector3, strength: float) -> void:
	var cur := _contact_dir[zone_idx]
	var prev_v := Vector3(cur.x, cur.y, cur.z) * maxf(cur.w, 0.05)
	var next_v := (prev_v + bind_dir.normalized() * strength)
	if next_v.length_squared() > 1e-5:
		next_v = next_v.normalized()
	else:
		next_v = bind_dir.normalized()
	var next_w := clampf(maxf(cur.w, strength) + strength * 0.25, 0.0, 1.0)
	_contact_dir[zone_idx] = Vector4(next_v.x, next_v.y, next_v.z, next_w)


func _accumulate_zone(zone_idx: int, snow_w: float, mud_w: float, water_depth: float, intensity: float, bind_dir := Vector3.ZERO, dir_weight := 0.0) -> void:
	if zone_idx < 0 or zone_idx >= ZONE_COUNT or intensity <= 0.0:
		return
	var w := _weather[zone_idx]
	var mud := w.x
	var snow := w.y
	var wet := w.z
	var moist := w.w

	var in_water := water_depth > 0.002
	if in_water:
		# Water rapidly saturates cloth/boots, washes off snow, and rinses thick caked mud clods to a damp silt stain
		wet = clampf(wet + intensity * 2.4, 0.0, 1.0)
		snow = maxf(0.0, snow - intensity * 3.4)
		var rinse_target := 0.24 if water_depth < 0.014 else 0.16
		if mud > rinse_target:
			mud = move_toward(mud, rinse_target, intensity * 0.85)
		else:
			mud = minf(rinse_target, mud + mud_w * intensity * 0.28)
		moist = clampf(moist + intensity * 2.5, 0.0, 1.0)
	else:
		var slush := clampf(minf(snow_w, mud_w) * 2.0, 0.0, 1.0)
		if mud_w > 0.05:
			mud = clampf(mud + mud_w * intensity * 0.95, 0.0, 1.0)
			wet = clampf(wet + mud_w * intensity * (0.72 + 0.35 * slush), 0.0, 1.0)
			moist = clampf(moist + mud_w * intensity * 1.4, 0.0, 1.0)
			snow = maxf(0.0, snow - mud_w * intensity * 0.55)
		if snow_w > 0.05:
			snow = clampf(snow + snow_w * intensity * 0.90 * (1.0 - slush * 0.35), 0.0, 1.0)
			wet = clampf(wet + snow_w * intensity * (0.22 + 0.55 * slush), 0.0, 1.0)
			if mud > 0.05 and snow_w > 0.5:
				mud = maxf(0.0, mud - snow_w * intensity * 0.18)

	_weather[zone_idx] = Vector4(mud, snow, wet, moist)
	if dir_weight > 0.01 and bind_dir.length_squared() > 0.01:
		_blend_contact_dir(zone_idx, bind_dir, dir_weight)


func _update_foot_immersion(dt: float, spd: float, is_sliding: bool) -> void:
	for side in 2:
		var foot_zone := Zone.FOOT_L if side == 0 else Zone.FOOT_R
		var shin_zone := Zone.SHIN_L if side == 0 else Zone.SHIN_R
		var ball_name := "ball_l" if side == 0 else "ball_r"
		var foot_name := "foot_l" if side == 0 else "foot_r"
		var p := (_bone_world_pos(foot_name) + _bone_world_pos(ball_name)) * 0.5
		var s := _sample_surface(p.x, p.z)
		var bank_y := float(s.get("bank_y", 0.0))
		var surf_y := float(s.get("height", 0.0))
		var mud_w := float(s.get("mud", 0.0))
		var snow_w := float(s.get("snow", 0.0))
		var in_w := bool(s.get("in_water", false))
		var w_depth := maxf(0.0, water_level - surf_y) if in_w else float(s.get("water_depth", 0.0))
		var rel_y := p.y - bank_y

		if w_depth > 0.002 and rel_y < water_level + 0.095:
			var wade_rate := (0.65 + spd * 0.40) * dt
			_accumulate_zone(foot_zone, 0.0, mud_w, w_depth, wade_rate)
			# Splash & wicking up onto lower shin when striding through puddles/creek
			if spd > 0.8 or is_sliding or w_depth > 0.025:
				var splash := clampf((0.25 + spd * 0.28) * dt, 0.0, 0.35)
				_accumulate_zone(shin_zone, 0.0, mud_w * 0.80, w_depth * 0.5, splash)
		elif rel_y < surf_y + 0.065 and spd > 0.35:
			var drag := (0.35 + spd * 0.22) * dt
			_accumulate_zone(foot_zone, snow_w, mud_w, 0.0, drag)
			if snow_w > 0.55 and surf_y > 0.065:
				_accumulate_zone(shin_zone, snow_w * 0.45, 0.0, 0.0, drag * 0.42)


func _update_slide_contact(dt: float, spd: float) -> void:
	var speed_gain := clampf(spd / 4.5, 0.35, 1.45)
	var check_zones := [
		Zone.FOOT_L, Zone.FOOT_R,
		Zone.SHIN_L, Zone.SHIN_R,
		Zone.THIGH_L, Zone.THIGH_R,
		Zone.TORSO_BACK, Zone.TORSO_FRONT,
		Zone.HAND_L, Zone.HAND_R,
		Zone.FOREARM_L, Zone.FOREARM_R,
	]
	for z: int in check_zones:
		var zb: Array = ZONE_BONES[z]
		var bname := String(zb[0])
		var radius := float(zb[2])
		var bp := _bone_world_pos(bname)
		var s := _sample_surface(bp.x, bp.z)
		var bank_y := float(s.get("bank_y", 0.0))
		var surf_y := float(s.get("height", 0.0))
		var mud_w := float(s.get("mud", 0.0))
		var snow_w := float(s.get("snow", 0.0))
		var w_depth := maxf(0.0, water_level - surf_y) if bool(s.get("in_water", false)) else float(s.get("water_depth", 0.0))
		var ground_top := bank_y + maxf(surf_y, water_level if w_depth > 0.002 else surf_y)
		var clearance := bp.y - radius - ground_top
		if clearance < 0.14:
			var prox := clampf(1.0 - maxf(clearance, 0.0) / 0.14, 0.25, 1.0)
			var rate := dt * (1.85 * speed_gain * prox)
			var bdir := _world_dir_to_bind(bname, Vector3.DOWN)
			_accumulate_zone(z, snow_w, mud_w, w_depth, rate, bdir, clampf(0.65 * prox, 0.0, 1.0))


func _update_ragdoll_contacts(dt: float) -> void:
	if _ragdoll == null or _ragdoll.get("body") == null:
		return
	var rbody = _ragdoll.body
	if not rbody.simulating:
		return

	var n_bodies: int = rbody.bodies.size()
	for i in n_bodies:
		var bname: String = rbody.names[i]
		var state: PhysicsDirectBodyState3D = rbody.state(i)
		if state == null:
			continue
		var bxf: Transform3D = rbody.bone_world(i)
		var radius: float = rbody.pick_radius[i] if i < rbody.pick_radius.size() else 0.08
		var vel := state.linear_velocity
		var contacted_ground := false

		# A) Exact Jolt contact manifolds (guards against coating when resting on dry timber decks/crates/logs!)
		var c_count := state.get_contact_count()
		for c in c_count:
			var col := state.get_contact_collider_object(c)
			if col is PhysicalBone3D:
				continue
			var cp := state.get_contact_collider_position(c)
			var cn := state.get_contact_local_normal(c)
			if cn.length_squared() < 1e-4:
				cn = Vector3.UP
			else:
				cn = cn.normalized()

			var s := _sample_surface(cp.x, cp.z)
			var bank_y := float(s.get("bank_y", 0.0))
			var surf_y := float(s.get("height", 0.0))
			var w_depth := maxf(0.0, water_level - surf_y) if bool(s.get("in_water", false)) else float(s.get("water_depth", 0.0))
			var ground_top := bank_y + maxf(surf_y, water_level if w_depth > 0.002 else surf_y)
			# Elevated dry structure/deck/crate/log contact -> stays dry & clean!
			if cp.y > ground_top + 0.11:
				continue

			contacted_ground = true
			var mud_w := float(s.get("mud", 0.0))
			var snow_w := float(s.get("snow", 0.0))
			var scrub := vel.slide(cn).length()
			var impact := maxf(0.0, -vel.dot(cn))
			var rate := dt * (0.55 + scrub * 0.95 + impact * 0.55)
			var z := _resolve_ragdoll_zone(bname, bxf, -cn)
			var bdir := _world_dir_to_bind(bname, -cn)
			_accumulate_zone(z, snow_w, mud_w, w_depth, rate, bdir, 0.85)

		# B) Soft snowdrift / shallow puddle immersion probe (surface_y sits up to 9 cm above GroundCollider)
		if not contacted_ground:
			var p := bxf.origin
			var s := _sample_surface(p.x, p.z)
			var bank_y := float(s.get("bank_y", 0.0))
			var surf_y := float(s.get("height", 0.0))
			var w_depth := maxf(0.0, water_level - surf_y) if bool(s.get("in_water", false)) else float(s.get("water_depth", 0.0))
			var ground_top := bank_y + maxf(surf_y, water_level if w_depth > 0.002 else surf_y)
			var bottom_y := p.y - radius
			if bottom_y < ground_top + 0.025 and p.y < ground_top + radius + 0.10:
				var mud_w := float(s.get("mud", 0.0))
				var snow_w := float(s.get("snow", 0.0))
				if mud_w > 0.05 or snow_w > 0.05 or w_depth > 0.002:
					var pen := clampf((ground_top + 0.025 - bottom_y) / 0.08, 0.20, 1.0)
					var scrub := Vector2(vel.x, vel.z).length()
					var rate := dt * (0.42 + scrub * 0.75) * pen
					var z := _resolve_ragdoll_zone(bname, bxf, Vector3.DOWN)
					var bdir := _world_dir_to_bind(bname, Vector3.DOWN)
					_accumulate_zone(z, snow_w, mud_w, w_depth, rate, bdir, 0.78)

	# C) Euphoria palm-bracing & wound-clutch smudge coupling
	var director = _ragdoll.get("_euphoria_director")
	if director != null:
		var overrides: Dictionary = director.hand_world_overrides
		for side in 2:
			var hname := "hand_l" if side == 0 else "hand_r"
			var hi: int = rbody.names.find(hname)
			if hi >= 0 and overrides.has(hi):
				var hp: Vector3 = rbody.bone_world(hi).origin
				var hs := _sample_surface(hp.x, hp.z)
				var h_top := float(hs.get("bank_y", 0.0)) + float(hs.get("height", 0.0))
				if hp.y < h_top + 0.14:
					var hw := maxf(0.0, water_level - float(hs.get("height", 0.0))) if bool(hs.get("in_water", false)) else float(hs.get("water_depth", 0.0))
					var hdir := _world_dir_to_bind(hname, Vector3.DOWN)
					_accumulate_zone(Zone.HAND_L if side == 0 else Zone.HAND_R, float(hs.get("snow", 0.0)), float(hs.get("mud", 0.0)), hw, dt * 1.65, hdir, 0.90)
		# Dirty glove clutching chest/stomach wound transfers localized smudge onto torso_front
		if float(director.wound_clutch_timer) > 0.1:
			var clutch_arms: Array = director.wound_clutch_arms
			for side in 2:
				if side < clutch_arms.size() and bool(clutch_arms[side]):
					var hz := Zone.HAND_L if side == 0 else Zone.HAND_R
					var hw_state := _weather[hz]
					if hw_state.x > 0.20 or hw_state.y > 0.20:
						_accumulate_zone(Zone.TORSO_FRONT, hw_state.y * 0.45, hw_state.x * 0.55, 0.0, dt * 0.45, Vector3(1.0, 0.0, 0.0), 0.55)


func _resolve_ragdoll_zone(bname: String, _bxf: Transform3D, press_world_dir: Vector3) -> int:
	var z := _bone_to_zone(bname)
	if z == Zone.TORSO_FRONT:
		# Determine whether front chest (+X in soldier bind space) or rear backpack/seat (-X) is pressed into ground
		var bind_press := _world_dir_to_bind(bname, press_world_dir)
		return Zone.TORSO_FRONT if bind_press.x >= 0.0 else Zone.TORSO_BACK
	return z


func _on_foot_stamped(world_pos: Vector3, side: int, _forward_xz: Vector2, strength: float) -> void:
	if player == null or not is_instance_valid(player.character):
		return
	var foot_zone := Zone.FOOT_L if side == 0 else Zone.FOOT_R
	var shin_zone := Zone.SHIN_L if side == 0 else Zone.SHIN_R
	var opp_shin := Zone.SHIN_R if side == 0 else Zone.SHIN_L
	var thigh_zone := Zone.THIGH_L if side == 0 else Zone.THIGH_R

	var s := _sample_surface(world_pos.x, world_pos.z)
	var mud_w := float(s.get("mud", 0.0))
	var snow_w := float(s.get("snow", 0.0))
	var gravel_w := float(s.get("gravel", 0.0))
	var surf_y := float(s.get("height", 0.0))
	var in_w := bool(s.get("in_water", false))
	var w_depth := maxf(0.0, water_level - surf_y) if in_w else float(s.get("water_depth", 0.0))

	var spd := player.character.speed_2d() * GaspCharacter.CM
	var spd_f := clampf(spd / 5.5, 0.15, 1.35)
	var str_f := clampf(strength, 0.65, 1.40)

	if mud_w > 0.12 or snow_w > 0.12 or w_depth > 0.002:
		_accumulate_zone(foot_zone, snow_w, mud_w, w_depth, (0.20 + 0.24 * spd_f) * str_f)
		# Running/sprinting flings wet mud & slush onto lower shins & opposite calf/hem
		if spd > 2.2 or w_depth > 0.004:
			var kick := (0.06 + 0.16 * spd_f) * str_f
			_accumulate_zone(shin_zone, snow_w * 0.52, mud_w * 0.78, w_depth * 0.45, kick)
			if spd > 3.6 and (mud_w > 0.25 or w_depth > 0.004):
				_accumulate_zone(opp_shin, 0.0, mud_w * 0.48, w_depth * 0.25, kick * 0.55)
				_accumulate_zone(thigh_zone, 0.0, mud_w * 0.28, 0.0, kick * 0.35)
	elif gravel_w > 0.45 or bool(s.get("sheltered", false)):
		# Stepping on dry packed gravel or timber shed planks shakes off loose snow & dry mud crust!
		var w := _weather[foot_zone]
		var shed_snow := minf(w.y, 0.14 * str_f)
		var dry_f := 1.0 - w.w
		var shed_mud := minf(w.x, (0.04 + 0.10 * dry_f) * str_f)
		w.y = maxf(0.0, w.y - shed_snow)
		w.x = maxf(0.0, w.x - shed_mud)
		_weather[foot_zone] = w
		if shed_snow > 0.04 and snow_particles != null and snow_particles.has_method("emit_shed_burst"):
			snow_particles.emit_shed_burst(world_pos + Vector3.UP * 0.06, 0.45)
		elif shed_mud > 0.03 and mud_particles != null and mud_particles.has_method("emit_shed_burst"):
			mud_particles.emit_shed_burst(world_pos + Vector3.UP * 0.05, 0.35, true)


func _on_slide_carved(world_pos: Vector3, _forward_xz: Vector2) -> void:
	var s := _sample_surface(world_pos.x, world_pos.z)
	var mud_w := float(s.get("mud", 0.0))
	var snow_w := float(s.get("snow", 0.0))
	var surf_y := float(s.get("height", 0.0))
	var w_depth := maxf(0.0, water_level - surf_y) if bool(s.get("in_water", false)) else float(s.get("water_depth", 0.0))
	if mud_w < 0.08 and snow_w < 0.08 and w_depth <= 0.002:
		return
	for z in [Zone.FOOT_L, Zone.FOOT_R, Zone.SHIN_L, Zone.SHIN_R, Zone.THIGH_L, Zone.THIGH_R]:
		_accumulate_zone(z, snow_w, mud_w, w_depth, 0.14)


func _on_foley_event(e: Dictionary) -> void:
	if player == null or not is_instance_valid(player.character):
		return
	var tag := String(e.get("tag", ""))
	var pos: Vector3 = e.get("position", player.character.global_position)
	var s := _sample_surface(pos.x, pos.z)
	var mud_w := float(s.get("mud", 0.0))
	var snow_w := float(s.get("snow", 0.0))
	var surf_y := float(s.get("height", 0.0))
	var w_depth := maxf(0.0, water_level - surf_y) if bool(s.get("in_water", false)) else float(s.get("water_depth", 0.0))

	if tag.contains("Land"):
		# Heavy landing bursts splatter onto boots, shins, thighs, and poncho hem
		if mud_w > 0.10 or snow_w > 0.10 or w_depth > 0.002:
			for z in [Zone.FOOT_L, Zone.FOOT_R]:
				_accumulate_zone(z, snow_w, mud_w, w_depth, 0.42)
			for z in [Zone.SHIN_L, Zone.SHIN_R]:
				_accumulate_zone(z, snow_w * 0.72, mud_w * 0.85, w_depth * 0.65, 0.30)
			for z in [Zone.THIGH_L, Zone.THIGH_R, Zone.TORSO_FRONT, Zone.TORSO_BACK]:
				_accumulate_zone(z, snow_w * 0.32, mud_w * 0.42, w_depth * 0.25, 0.14)
		# Also shake loose snow off upper torso/shoulders/head on hard impact
		_shake_off_upper(0.28, pos)
	elif tag.contains("Jump"):
		_shake_off_upper(0.18, pos)
	elif tag.contains("Ragdoll"):
		# Impact splash burst at ragdoll collision point
		if snow_w > 0.35 and snow_particles != null and snow_particles.has_method("emit_shed_burst"):
			snow_particles.emit_shed_burst(pos + Vector3.UP * 0.08, 0.85)
		elif (mud_w > 0.35 or w_depth > 0.002) and mud_particles != null and mud_particles.has_method("emit_shed_burst"):
			mud_particles.emit_shed_burst(pos + Vector3.UP * 0.06, 0.85, false)


func _shake_off_upper(amount: float, world_pos: Vector3) -> void:
	var shed_total := 0.0
	for z in range(Zone.THIGH_L, ZONE_COUNT):
		var w := _weather[z]
		var ds := minf(w.y, amount * 0.55)
		w.y = maxf(0.0, w.y - ds)
		var dm := minf(w.x, amount * 0.25 * (1.0 - w.w))
		w.x = maxf(0.0, w.x - dm)
		_weather[z] = w
		shed_total += ds
	_ambient_snow_dust = maxf(0.0, _ambient_snow_dust - amount * 0.45)
	if shed_total > 0.12 and _shed_cooldown <= 0.0 and snow_particles != null and snow_particles.has_method("emit_shed_burst"):
		_shed_cooldown = 0.25
		snow_particles.emit_shed_burst(world_pos + Vector3.UP * 0.85, clampf(shed_total * 1.4, 0.35, 0.95))


func _update_decay_and_shedding(dt: float, spd: float, accel_jerk: float, sheltered: bool, in_air: bool) -> void:
	var dry_rate := (0.042 if sheltered else 0.014) + spd * 0.004
	var mud_dry_rate := (0.048 if sheltered else 0.024) + spd * 0.003
	var melt_base := 0.055 if sheltered else 0.009
	var motion_shed := clampf((spd - 3.5) * 0.025 + maxf(accel_jerk - 12.0, 0.0) * 0.006, 0.0, 0.35)

	var shed_snow_acc := 0.0
	var shed_mud_acc := 0.0

	for z in ZONE_COUNT:
		var w := _weather[z]
		var mud := w.x
		var snow := w.y
		var wet := w.z
		var moist := w.w

		# 1. Mud moisture dries gradually -> dark glossy clay turns lighter matte crust
		moist = maxf(0.0, moist - mud_dry_rate * dt)

		# 2. Wetness dries slowly (faster in wind / under shed)
		wet = maxf(0.0, wet - dry_rate * dt)

		# 3. Snow melts smoothly when wet or warm/sheltered, feeding meltwater back into wetness
		var melt := (melt_base + wet * 0.045) * dt
		if snow > 0.0:
			var melted := minf(snow, melt)
			snow -= melted
			wet = clampf(wet + melted * 0.55, 0.0, 1.0)

		# 4. Kinematic shaking sheds loose snow & dried mud flakes during sprinting / sharp pivots
		if motion_shed > 0.001:
			var s_drop := minf(snow, motion_shed * dt * 1.15)
			snow -= s_drop
			shed_snow_acc += s_drop
			var m_drop := minf(mud, motion_shed * dt * (1.0 - moist) * 0.65)
			mud -= m_drop
			shed_mud_acc += m_drop

		# Fade directional smear weight gently only once both mud & snow clear
		var c := _contact_dir[z]
		if mud < 0.03 and snow < 0.03 and wet < 0.05:
			c.w = maxf(0.0, c.w - dt * 0.5)
			_contact_dir[z] = c

		_weather[z] = Vector4(mud, snow, wet, moist)

	# Capillary wicking: wet boots gradually wick dampness into lower shins; wet shins wick slightly into thighs
	_wick_pair(Zone.FOOT_L, Zone.SHIN_L, dt * 0.09)
	_wick_pair(Zone.FOOT_R, Zone.SHIN_R, dt * 0.09)
	_wick_pair(Zone.SHIN_L, Zone.THIGH_L, dt * 0.04)
	_wick_pair(Zone.SHIN_R, Zone.THIGH_R, dt * 0.04)

	if not in_air and _shed_cooldown <= 0.0:
		if shed_snow_acc > 0.015 and snow_particles != null and snow_particles.has_method("emit_shed_burst"):
			_shed_cooldown = 0.35
			snow_particles.emit_shed_burst(player.character.global_position + Vector3.UP * 0.35, 0.45)
		elif shed_mud_acc > 0.012 and mud_particles != null and mud_particles.has_method("emit_shed_burst"):
			_shed_cooldown = 0.40
			mud_particles.emit_shed_burst(player.character.global_position + Vector3.UP * 0.25, 0.38, true)


func _wick_pair(src_z: int, dst_z: int, rate: float) -> void:
	var src_w := _weather[src_z].z
	var dst := _weather[dst_z]
	if src_w > dst.z + 0.15:
		dst.z = move_toward(dst.z, src_w * 0.72, rate)
		_weather[dst_z] = dst


func _push_shader_uniforms() -> void:
	if _soldier_mat != null:
		_soldier_mat.set_shader_parameter("zone_weather", _weather)
		_soldier_mat.set_shader_parameter("zone_contact_dir", _contact_dir)
		_soldier_mat.set_shader_parameter("ambient_snow_dust", _ambient_snow_dust)

	# Keep Manny's fallback tactical_gear ShaderMaterials synchronized if [B] toggles away from Soldier
	if not _fallback_gear_mats.is_empty() and player != null and is_instance_valid(player.character):
		var avg_mud := clampf((_weather[Zone.FOOT_L].x + _weather[Zone.FOOT_R].x) * 0.55 + (_weather[Zone.SHIN_L].x + _weather[Zone.SHIN_R].x) * 0.25, 0.0, 1.0)
		var avg_snow := clampf((_weather[Zone.FOOT_L].y + _weather[Zone.FOOT_R].y) * 0.55 + _ambient_snow_dust * 0.6, 0.0, 1.0)
		var gy := player.character.global_position.y
		for gm: ShaderMaterial in _fallback_gear_mats:
			if is_instance_valid(gm):
				gm.set_shader_parameter("ground_y", gy)
				gm.set_shader_parameter("env_mud_coat", avg_mud)
				gm.set_shader_parameter("env_snow_coat", avg_snow)
