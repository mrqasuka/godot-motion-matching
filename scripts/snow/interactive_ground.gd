# Hybrid 2D HDR Snow/Mud Trail Engine + 2-Level Concentric Clipmap:
#   - HeroPatch (6.25 x 6.25 m @ 320x320 = 1.95 cm/vert, cast_shadow = ON) for real boot-wall self-shadows & 3D mounds
#   - MidPatch  (20 x 20 m @ 256x256 = 7.81 cm/vert) for persistent trails around the clearing
#   - Upright locomotion: discrete Left/Right sculpted bootprints stamped only on foot plant (zero drag lines)
#   - Crouch-slides & ragdolls: swept interpolated body/limb capsules (zero scallops)
class_name InteractiveGround
extends Node3D

const SHADER_ACCUM := preload("res://shaders/snow/trail_accumulate.gdshader")
const SHADER_FILTER := preload("res://shaders/snow/trail_filter.gdshader")
const SHADER_GROUND := preload("res://shaders/snow/interactive_ground.gdshader")
const SHADER_MUD := preload("res://shaders/mud/interactive_mud.gdshader")
const SHADER_RIPPLE := preload("res://shaders/mud/ripple_step.gdshader")

const TEX_DIR := "res://assets/snow_forest/textures/"
const MUD_TEX_DIR := "res://assets/mud_meadow/textures/"
const GEAR_TEX_DIR := "res://assets/tactical_gear/"

const FLOOR_Y := 0.0
const STEP_LIFT := 0.095
const STEP_DOWN := 0.032
const CONTACT_DOWN := 0.50
const CONTACT_UP := 0.25
const MIN_STEP_INTERVAL := 0.24
const MIN_STEP_DIST := 0.22
const SLIDE_EMIT_DIST := 0.14
const PRINT_SIZE := Vector2(0.32, 0.155)
const LOW_PELVIS := 0.70
const PRESS_BELOW := 0.12
const RESTAMP := 0.04
const SWEEP_STEP := 0.032

signal foot_stamped(world_pos: Vector3, side: int, forward_xz: Vector2, strength: float)
signal slide_carved(world_pos: Vector3, forward_xz: Vector2)

const BODY_PARTS := [
	["pelvis", "spine_02", 0.145],
	["spine_02", "spine_05", 0.155],
	["spine_05", "head", 0.15],
	["head", "", 0.115],
	["thigh_l", "calf_l", 0.085],
	["thigh_r", "calf_r", 0.085],
	["calf_l", "foot_l", 0.068],
	["calf_r", "foot_r", 0.068],
	["upperarm_l", "lowerarm_l", 0.055],
	["upperarm_r", "lowerarm_r", 0.055],
	["lowerarm_l", "hand_l", 0.045],
	["lowerarm_r", "hand_r", 0.045],
]
const HEAD_LENGTH := 0.18

@export var hero_world_size := 7.0
@export var hero_subdivisions := 320
@export var trail_world_size := 20.0
@export var trail_resolution := 2048
@export var patch_subdivisions := 224
@export var road_snow_y := 0.075
@export var recovery_rate := 0.0
@export var follow_target: Node3D
@export var is_mud_mode := false
@export var is_combined_mode := false
@export var hero_cast_shadow := true
@export var water_level := 0.046
@export var ripple_world_size := 10.0
@export var ripple_resolution := 512

var custom_ground_shader: Shader = null
var ground_height_sampler: Callable
var puddle_ripple_sampler: Callable
var surface_sampler: Callable
var boot_mud_getter: Callable
var _splat_tex: Texture2D
var _splat_rect := Vector4.ZERO
var _extra_shader_params := {}

var _stamp_vp: SubViewport
var _pen: Node2D
var _trail_vps: Array[SubViewport] = []
var _trail_mats: Array[ShaderMaterial] = []
var _ping_index := 0
var _clear_frames := 2

var _filter_vp: SubViewport
var _filter_mat: ShaderMaterial

var _ripple_imp_vp: SubViewport
var _ripple_pen: Node2D
var _ripple_vps: Array[SubViewport] = []
var _ripple_mats: Array[ShaderMaterial] = []
var _ripple_ping := 0
var _ripple_grid_step := 0.0
var _ripple_center := Vector2.ZERO
var _has_ripple_center := false
var _ripple_marks: Array = []
var _ripple_drew_last := false

var _hero_mesh: MeshInstance3D
var _mid_mesh: MeshInstance3D
var _hero_mat: ShaderMaterial
var _mid_mat: ShaderMaterial
var _coarse_mat: ShaderMaterial
var _follower_mats: Array[ShaderMaterial] = []
var _base_height_tex: Texture2D
var _base_rect := Vector4.ZERO
var _surface_params := {}

var _boot_tex_l: Texture2D
var _boot_tex_r: Texture2D
var _disc_tex: ImageTexture
var _slide_disc_tex: ImageTexture
var _ring_tex: ImageTexture

const MAX_FOOTPRINTS := 64
var _fp_img: Image
var _fp_tex: ImageTexture
var _fp_write_idx := 0
var _fp_count := 0

var _grid_step := 0.0
var _snapped_center := Vector2.ZERO
var _has_center := false
var _frames := 0
var _clock := 0.0

var _marks: Array = []
var _drew_last_frame := false
var _foot_ready := [false, false]
var _foot_plow_prev := [Vector2.INF, Vector2.INF]
var _last_stamp_time := [-10.0, -10.0]
var _last_stamp_pos := [Vector2(INF, INF), Vector2(INF, INF)]
var _last_slide_emit_pos := Vector2(INF, INF)
var _initial_prints_done := false
var _part_prev := PackedVector2Array()
var _bound_foley: Node = null


func _ready() -> void:
	_grid_step = trail_world_size / float(patch_subdivisions)
	_ripple_grid_step = ripple_world_size / float(ripple_resolution)
	_boot_tex_l = load(GEAR_TEX_DIR + "boot_sole_l.png") if ResourceLoader.exists(GEAR_TEX_DIR + "boot_sole_l.png") else _make_boot_texture(false)
	_boot_tex_r = load(GEAR_TEX_DIR + "boot_sole_r.png") if ResourceLoader.exists(GEAR_TEX_DIR + "boot_sole_r.png") else _make_boot_texture(true)
	_disc_tex = _make_soft_disc_texture()
	_slide_disc_tex = _make_slide_disc_texture()
	_ring_tex = _make_ring_wave_texture()
	_fp_img = Image.create_empty(MAX_FOOTPRINTS, 2, false, Image.FORMAT_RGBAF)
	_fp_img.fill(Color(0.0, 0.0, 0.0, 0.0))
	_fp_tex = ImageTexture.create_from_image(_fp_img)
	_part_prev.resize(BODY_PARTS.size())
	_part_prev.fill(Vector2.INF)

	_build_stamp_pipeline()
	_build_trail_pipeline()
	_build_filter_pipeline()
	if is_mud_mode or is_combined_mode:
		_build_ripple_pipeline()
	_build_ground_materials()
	_build_clipmap_meshes()
	_build_static_floor()
	if is_combined_mode:
		set_surface_preset("alpine_combined")
	else:
		set_surface_preset("mud" if is_mud_mode else "snow")


func _build_stamp_pipeline() -> void:
	_stamp_vp = SubViewport.new()
	_stamp_vp.name = "StampViewport"
	_stamp_vp.size = Vector2i(trail_resolution, trail_resolution)
	_stamp_vp.disable_3d = true
	_stamp_vp.use_hdr_2d = true
	_stamp_vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	_stamp_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(_stamp_vp)

	var bg := ColorRect.new()
	bg.color = Color(0.0, 0.0, 0.0, 1.0)
	bg.size = Vector2(trail_resolution, trail_resolution)
	_stamp_vp.add_child(bg)

	var pen_mat := CanvasItemMaterial.new()
	pen_mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD

	_pen = Node2D.new()
	_pen.name = "StampPen"
	_pen.material = pen_mat
	_pen.draw.connect(_draw_marks)
	_stamp_vp.add_child(_pen)


func _build_trail_pipeline() -> void:
	for i in 2:
		var vp := SubViewport.new()
		vp.name = "TrailViewport_%d" % i
		vp.size = Vector2i(trail_resolution, trail_resolution)
		vp.disable_3d = true
		vp.use_hdr_2d = true
		vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		add_child(vp)

		var mat := ShaderMaterial.new()
		mat.shader = SHADER_ACCUM
		mat.set_shader_parameter("stamp_tex", _stamp_vp.get_texture())
		mat.set_shader_parameter("recovery_rate", recovery_rate)
		mat.set_shader_parameter("clear_all", true)

		var rect := ColorRect.new()
		rect.size = Vector2(trail_resolution, trail_resolution)
		rect.color = Color.WHITE
		rect.material = mat
		vp.add_child(rect)

		_trail_vps.append(vp)
		_trail_mats.append(mat)


func _build_filter_pipeline() -> void:
	_filter_vp = SubViewport.new()
	_filter_vp.name = "FilterViewport"
	_filter_vp.size = Vector2i(trail_resolution, trail_resolution)
	_filter_vp.disable_3d = true
	_filter_vp.use_hdr_2d = true
	_filter_vp.transparent_bg = true
	_filter_vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	_filter_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(_filter_vp)

	_filter_mat = ShaderMaterial.new()
	_filter_mat.shader = SHADER_FILTER
	_filter_mat.set_shader_parameter("raw_trail_tex", _trail_vps[0].get_texture())
	_filter_mat.set_shader_parameter("texel_size", 1.0 / float(trail_resolution))

	var rect := ColorRect.new()
	rect.size = Vector2(trail_resolution, trail_resolution)
	rect.color = Color.WHITE
	rect.material = _filter_mat
	_filter_vp.add_child(rect)


func _build_ripple_pipeline() -> void:
	_ripple_imp_vp = SubViewport.new()
	_ripple_imp_vp.name = "RippleImpulseViewport"
	_ripple_imp_vp.size = Vector2i(ripple_resolution, ripple_resolution)
	_ripple_imp_vp.disable_3d = true
	_ripple_imp_vp.use_hdr_2d = true
	_ripple_imp_vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	_ripple_imp_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(_ripple_imp_vp)

	var bg := ColorRect.new()
	bg.color = Color(0.0, 0.0, 0.0, 1.0)
	bg.size = Vector2(ripple_resolution, ripple_resolution)
	_ripple_imp_vp.add_child(bg)

	var pen_mat := CanvasItemMaterial.new()
	pen_mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD

	_ripple_pen = Node2D.new()
	_ripple_pen.name = "RipplePen"
	_ripple_pen.material = pen_mat
	_ripple_pen.draw.connect(_draw_ripple_marks)
	_ripple_imp_vp.add_child(_ripple_pen)

	for i in 2:
		var vp := SubViewport.new()
		vp.name = "RippleViewport_%d" % i
		vp.size = Vector2i(ripple_resolution, ripple_resolution)
		vp.disable_3d = true
		vp.use_hdr_2d = true
		vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		add_child(vp)

		var mat := ShaderMaterial.new()
		mat.shader = SHADER_RIPPLE
		mat.set_shader_parameter("impulse_tex", _ripple_imp_vp.get_texture())
		mat.set_shader_parameter("texel_size", 1.0 / float(ripple_resolution))
		mat.set_shader_parameter("clear_all", true)

		var rect := ColorRect.new()
		rect.size = Vector2(ripple_resolution, ripple_resolution)
		rect.color = Color(0.5, 0.5, 0.0, 1.0)
		rect.material = mat
		vp.add_child(rect)

		_ripple_vps.append(vp)
		_ripple_mats.append(mat)


func _build_ground_materials() -> void:
	_hero_mat = _create_ground_shader_material(2)
	_mid_mat = _create_ground_shader_material(1)
	_coarse_mat = _create_ground_shader_material(0)


func _create_ground_shader_material(level: int) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	if custom_ground_shader != null:
		m.shader = custom_ground_shader
	else:
		m.shader = SHADER_MUD if is_mud_mode else SHADER_GROUND
	m.set_shader_parameter("patch_level", level)
	m.set_shader_parameter("trail_tex", _filter_vp.get_texture())
	m.set_shader_parameter("trail_world_size", trail_world_size)
	m.set_shader_parameter("hero_world_size", hero_world_size)
	m.set_shader_parameter("trail_texel_size", 1.0 / float(trail_resolution))
	m.set_shader_parameter("fp_data_tex", _fp_tex)
	m.set_shader_parameter("fp_count", _fp_count)
	m.set_shader_parameter("boot_sole_l", _boot_tex_l)
	m.set_shader_parameter("boot_sole_r", _boot_tex_r)
	m.set_shader_parameter("boot_print_size", PRINT_SIZE)
	if is_mud_mode or is_combined_mode:
		if not _ripple_vps.is_empty():
			m.set_shader_parameter("ripple_tex", _ripple_vps[0].get_texture())
		m.set_shader_parameter("ripple_world_size", ripple_world_size)
		m.set_shader_parameter("ripple_texel_size", 1.0 / float(ripple_resolution))
		m.set_shader_parameter("water_level", water_level)
		if ResourceLoader.exists(MUD_TEX_DIR + "brown_mud_02_diff_2k.jpg"):
			m.set_shader_parameter("mud_albedo", load(MUD_TEX_DIR + "brown_mud_02_diff_2k.jpg"))
			m.set_shader_parameter("mud_normal", load(MUD_TEX_DIR + "brown_mud_02_nor_gl_2k.jpg"))
			m.set_shader_parameter("mud_rough", load(MUD_TEX_DIR + "brown_mud_02_rough_2k.jpg"))
		if ResourceLoader.exists(MUD_TEX_DIR + "brown_mud_02_disp_2k.jpg"):
			m.set_shader_parameter("mud_disp", load(MUD_TEX_DIR + "brown_mud_02_disp_2k.jpg"))
	if not is_mud_mode or is_combined_mode:
		if ResourceLoader.exists(TEX_DIR + "snow_02_diff_2k.jpg"):
			m.set_shader_parameter("snow_albedo", load(TEX_DIR + "snow_02_diff_2k.jpg"))
			m.set_shader_parameter("snow_normal", load(TEX_DIR + "snow_02_nor_gl_2k.jpg"))
			m.set_shader_parameter("snow_rough", load(TEX_DIR + "snow_02_rough_2k.jpg"))
		if ResourceLoader.exists(TEX_DIR + "snow_02_disp_2k.jpg"):
			m.set_shader_parameter("snow_disp", load(TEX_DIR + "snow_02_disp_2k.jpg"))
		if ResourceLoader.exists(TEX_DIR + "dirty_trampled_snow.png"):
			m.set_shader_parameter("dirty_snow_albedo", load(TEX_DIR + "dirty_trampled_snow.png"))
	if is_combined_mode and ResourceLoader.exists(TEX_DIR + "pine_bark_diff_2k.jpg"):
		m.set_shader_parameter("bark_albedo", load(TEX_DIR + "pine_bark_diff_2k.jpg"))
		m.set_shader_parameter("bark_normal", load(TEX_DIR + "pine_bark_nor_gl_2k.jpg"))
		m.set_shader_parameter("bark_rough", load(TEX_DIR + "pine_bark_rough_2k.jpg"))
	return m


func _build_clipmap_meshes() -> void:
	var hero_plane := PlaneMesh.new()
	hero_plane.size = Vector2(hero_world_size, hero_world_size)
	hero_plane.subdivide_width = hero_subdivisions - 1
	hero_plane.subdivide_depth = hero_subdivisions - 1

	_hero_mesh = MeshInstance3D.new()
	_hero_mesh.name = "HeroPatch"
	_hero_mesh.mesh = hero_plane
	_hero_mesh.position = Vector3.ZERO
	# Real displaced self-shadowing on Snow HeroPatch; off in Mud so flat puddles never show a 5.5m patch shadow edge
	var want_shadow := false if is_mud_mode else hero_cast_shadow
	_hero_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if want_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_hero_mesh.material_override = _hero_mat
	_hero_mesh.custom_aabb = AABB(
		Vector3(-hero_world_size * 0.5, -0.5, -hero_world_size * 0.5),
		Vector3(hero_world_size, 5.5, hero_world_size)
	)
	add_child(_hero_mesh)

	var mid_plane := PlaneMesh.new()
	mid_plane.size = Vector2(trail_world_size, trail_world_size)
	mid_plane.subdivide_width = patch_subdivisions - 1
	mid_plane.subdivide_depth = patch_subdivisions - 1

	_mid_mesh = MeshInstance3D.new()
	_mid_mesh.name = "MidPatch"
	_mid_mesh.mesh = mid_plane
	_mid_mesh.position = Vector3.ZERO
	_mid_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mid_mesh.material_override = _mid_mat
	_mid_mesh.custom_aabb = AABB(
		Vector3(-trail_world_size * 0.5, -0.5, -trail_world_size * 0.5),
		Vector3(trail_world_size, 5.5, trail_world_size)
	)
	add_child(_mid_mesh)


func _build_static_floor() -> void:
	var body := StaticBody3D.new()
	body.name = "GroundCollider"
	body.position = Vector3(0.0, -5.0, 0.0)
	add_child(body)

	var shape := BoxShape3D.new()
	shape.size = Vector3(240.0, 10.0, 240.0)
	var col := CollisionShape3D.new()
	col.shape = shape
	body.add_child(col)


func _process(dt: float) -> void:
	_frames += 1
	_clock += minf(dt, 0.05)

	var target_xz := Vector2.ZERO
	if is_instance_valid(follow_target):
		var pos := _target_world_position()
		target_xz = Vector2(pos.x, pos.z)

	var new_center := Vector2(
		roundf(target_xz.x / _grid_step) * _grid_step,
		roundf(target_xz.y / _grid_step) * _grid_step
	)
	if not _has_center:
		_snapped_center = new_center
		_has_center = true

	var delta_world := new_center - _snapped_center
	_snapped_center = new_center

	var world_center := Vector3(_snapped_center.x, 0.0, _snapped_center.y)
	_hero_mesh.global_position = world_center
	_mid_mesh.global_position = world_center

	_collect_stamps()
	var stamps_dirty := (not _marks.is_empty()) or _drew_last_frame
	if stamps_dirty:
		_pen.queue_redraw()
		_stamp_vp.render_target_update_mode = SubViewport.UPDATE_ONCE

	var uv_scroll := delta_world / trail_world_size
	var trail_dirty := stamps_dirty or (delta_world.length_squared() > 1e-10) or (_clear_frames > 0) or (recovery_rate > 0.0) or (_frames < 4)
	if trail_dirty:
		var src_idx := _ping_index
		var dst_idx := 1 - _ping_index
		var src_vp := _trail_vps[src_idx]
		var dst_vp := _trail_vps[dst_idx]
		var dst_mat := _trail_mats[dst_idx]

		dst_mat.set_shader_parameter("prev_trail_tex", src_vp.get_texture())
		dst_mat.set_shader_parameter("stamp_tex", _stamp_vp.get_texture())
		dst_mat.set_shader_parameter("uv_scroll", uv_scroll)
		dst_mat.set_shader_parameter("recovery_rate", recovery_rate)
		dst_mat.set_shader_parameter("clear_all", _clear_frames > 0)

		src_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		dst_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
		_ping_index = dst_idx

		_filter_mat.set_shader_parameter("raw_trail_tex", dst_vp.get_texture())
		_filter_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
		for mat: ShaderMaterial in [_hero_mat, _mid_mat, _coarse_mat] + _follower_mats:
			mat.set_shader_parameter("trail_center", _snapped_center)

	if (is_mud_mode or is_combined_mode) and not _ripple_vps.is_empty():
		var new_rc := Vector2(
			roundf(target_xz.x / _ripple_grid_step) * _ripple_grid_step,
			roundf(target_xz.y / _ripple_grid_step) * _ripple_grid_step
		)
		if not _has_ripple_center:
			_ripple_center = new_rc
			_has_ripple_center = true
		var delta_rc := new_rc - _ripple_center
		_ripple_center = new_rc

		if not _ripple_marks.is_empty() or _ripple_drew_last:
			_ripple_pen.queue_redraw()
			_ripple_imp_vp.render_target_update_mode = SubViewport.UPDATE_ONCE

		var r_src := _ripple_ping
		var r_dst := 1 - _ripple_ping
		var r_src_vp := _ripple_vps[r_src]
		var r_dst_vp := _ripple_vps[r_dst]
		var r_dst_mat := _ripple_mats[r_dst]

		r_dst_mat.set_shader_parameter("prev_wave_tex", r_src_vp.get_texture())
		r_dst_mat.set_shader_parameter("impulse_tex", _ripple_imp_vp.get_texture())
		r_dst_mat.set_shader_parameter("uv_scroll", delta_rc / ripple_world_size)
		r_dst_mat.set_shader_parameter("clear_all", _clear_frames > 0)

		r_src_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		r_dst_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
		_ripple_ping = r_dst

		for mat: ShaderMaterial in [_hero_mat, _mid_mat, _coarse_mat]:
			mat.set_shader_parameter("ripple_tex", r_dst_vp.get_texture())
			mat.set_shader_parameter("ripple_center", _ripple_center)

	if _clear_frames > 0:
		_clear_frames -= 1


func _collect_stamps() -> void:
	if not is_instance_valid(follow_target) or not (follow_target is Player):
		return
	var p := follow_target as Player
	if _bound_foley == null:
		for c in p.components:
			if c.has_signal("event_played"):
				_bound_foley = c
				c.event_played.connect(_on_foley_event)
				break

	var sk := Mannequin.find_skeleton(p.visual)
	if sk == null:
		return

	var ground_y := _sample_floor_y(p.character.global_position.x, p.character.global_position.z)
	if not _initial_prints_done and _frames >= 5:
		_initial_prints_done = true
		_stamp_foot_side(sk, 0, ground_y, 0.90, true)
		_stamp_foot_side(sk, 1, ground_y, 0.90, true)

	var is_rag := false
	for c in p.components:
		if c.has_method("is_ragdoll") and c.is_ragdoll():
			is_rag = true
			break
	var is_sliding := p.character.is_sliding()
	var in_air := (p.character.movement_mode == GaspCharacter.MovementMode.IN_AIR)

	if not is_rag and not is_sliding and not in_air:
		var foot_lock := p.matcher.foot_lock
		for side in 2:
			var ball_name := "ball_l" if side == 0 else "ball_r"
			var foot_name := "foot_l" if side == 0 else "foot_r"
			var bi := sk.find_bone(ball_name)
			var fi := sk.find_bone(foot_name)
			if bi < 0 or fi < 0:
				continue
			var ball_pos := (sk.global_transform * sk.get_bone_global_pose(bi)).origin
			var foot_pos := (sk.global_transform * sk.get_bone_global_pose(fi)).origin
			var ball_h := ball_pos.y - _sample_floor_y(ball_pos.x, ball_pos.z)

			if _can_ripple_at(ball_pos.x, ball_pos.z) and _is_foot_in_water(ball_pos) and p.character.speed_2d() > 35.0:
				queue_ripple_impulse(Vector2(ball_pos.x, ball_pos.z), 0.22, 0.34)

			# Deep-snow foot-drag plowing: swinging boots brush a shallow furrow through deep fluffy snow
			# connecting the deep boot pits with puffy displaced ridges (just like real deep powder).
			var snow_w := _query_snow_weight(ball_pos.x, ball_pos.z)
			if snow_w > 0.55 and p.character.speed_2d() > 55.0 and ball_h < road_snow_y + 0.045:
				var f_xz := Vector2((foot_pos.x + ball_pos.x) * 0.5, (foot_pos.z + ball_pos.z) * 0.5)
				var prev_f: Vector2 = _foot_plow_prev[side]
				if prev_f != Vector2.INF:
					var d := prev_f.distance_to(f_xz)
					if d >= 0.045 and d < 0.75:
						var ang := (f_xz - prev_f).angle()
						var steps := maxi(1, int(ceilf(d / 0.045)))
						var mud_c := _query_mud_carry(side) * 0.55
						for s in range(1, steps + 1):
							var q := prev_f.lerp(f_xz, float(s) / float(steps))
							_queue_world_mark(q, ang, Vector2(0.165, 0.135), _slide_disc_tex, 0.36, mud_c)
						_foot_plow_prev[side] = f_xz
					elif d >= 0.75:
						_foot_plow_prev[side] = f_xz
				else:
					_foot_plow_prev[side] = f_xz
			else:
				_foot_plow_prev[side] = Vector2.INF

			var contact_val := -1.0
			if foot_lock != null and "contact" in foot_lock:
				contact_val = float(foot_lock.contact[side])

			if contact_val >= 0.0:
				# Use GASP's authoritative ground-contact curve (0 in swing, 1 on plant) so low mid-swing grazes never double-stamp.
				if contact_val < CONTACT_UP:
					_foot_ready[side] = true
				elif _foot_ready[side] and contact_val > CONTACT_DOWN and ball_h < 0.12:
					_try_stamp_foot(foot_pos, ball_pos, side, 1.0, false)
			else:
				if ball_h > STEP_LIFT:
					_foot_ready[side] = true
				elif _foot_ready[side] and ball_h < STEP_DOWN:
					_try_stamp_foot(foot_pos, ball_pos, side, 1.0, false)
	elif in_air and not is_rag:
		_foot_ready = [false, false]
		_foot_plow_prev = [Vector2.INF, Vector2.INF]

	if is_sliding and not is_rag and not in_air:
		var slide_xz := Vector2(p.character.global_position.x, p.character.global_position.z)
		if _last_slide_emit_pos == Vector2(INF, INF) or slide_xz.distance_to(_last_slide_emit_pos) >= SLIDE_EMIT_DIST:
			var vel := p.character.velocity
			var fwd_xz := Vector2(vel.x, vel.z)
			if fwd_xz.length_squared() < 0.01:
				fwd_xz = Vector2(sin(p.matcher.visual_yaw), cos(p.matcher.visual_yaw))
			else:
				fwd_xz = fwd_xz.normalized()
			_last_slide_emit_pos = slide_xz
			if _can_ripple_at(slide_xz.x, slide_xz.y):
				queue_ripple_impulse(slide_xz, 0.28, 0.72)
			slide_carved.emit(Vector3(slide_xz.x, _sample_floor_y(slide_xz.x, slide_xz.y) + road_snow_y, slide_xz.y), fwd_xz)
	else:
		_last_slide_emit_pos = Vector2(INF, INF)

	var pelvis_idx := sk.find_bone("pelvis")
	var pelvis_y := INF
	if pelvis_idx >= 0:
		pelvis_y = (sk.global_transform * sk.get_bone_global_pose(pelvis_idx)).origin.y
	var is_low_crouch := (p.character.stance == GaspCharacter.Stance.CROUCH and not in_air and (pelvis_y - ground_y) < LOW_PELVIS)
	if is_rag or is_sliding or is_low_crouch:
		var xform := sk.global_transform
		var sweep_tex := _slide_disc_tex if is_sliding else _disc_tex
		var width_mul := 2.45 if is_sliding else 2.0
		var sweep_str := 0.66 if is_sliding else 0.72
		var mud_carry := _query_mud_carry(-1)
		for i in BODY_PARTS.size():
			var part: Array = BODY_PARTS[i]
			var ia := sk.find_bone(part[0])
			if ia < 0:
				continue
			var a := (xform * sk.get_bone_global_pose(ia)).origin
			var b: Vector3
			if part[1] != "":
				var ib := sk.find_bone(part[1])
				if ib < 0:
					continue
				b = (xform * sk.get_bone_global_pose(ib)).origin
			else:
				var ineck := sk.find_bone("neck_01")
				var base_p := (xform * sk.get_bone_global_pose(ineck)).origin if ineck >= 0 else (a - Vector3.UP * 0.15)
				b = a + (a - base_p).normalized() * HEAD_LENGTH

			var radius: float = part[2]
			if minf(a.y, b.y) - radius - ground_y < PRESS_BELOW:
				var mid := Vector2((a.x + b.x) * 0.5, (a.z + b.z) * 0.5)
				var along := Vector2(b.x - a.x, b.z - a.z)
				var cap_size := Vector2(along.length() + radius * width_mul, radius * width_mul)
				var angle := along.angle() if along.length() > 0.01 else 0.0
				var prev := _part_prev[i]
				if prev != Vector2.INF:
					var dist := prev.distance_to(mid)
					if dist >= RESTAMP and dist < 1.5:
						var steps := maxi(1, int(ceilf(dist / SWEEP_STEP)))
						for s in range(1, steps + 1):
							var pos := prev.lerp(mid, float(s) / float(steps))
							_queue_world_mark(pos, angle, cap_size, sweep_tex, sweep_str, mud_carry)
						_part_prev[i] = mid
					elif dist >= 1.5:
						_queue_world_mark(mid, angle, cap_size, sweep_tex, sweep_str, mud_carry)
						_part_prev[i] = mid
				else:
					_queue_world_mark(mid, angle, cap_size, sweep_tex, sweep_str + 0.04, mud_carry)
					_part_prev[i] = mid
	else:
		if _part_prev[0] != Vector2.INF:
			_part_prev.fill(Vector2.INF)


func _on_foley_event(e: Dictionary) -> void:
	if not is_instance_valid(follow_target) or not (follow_target is Player):
		return
	var p := follow_target as Player
	if p.character.is_sliding():
		return
	var sk := Mannequin.find_skeleton(p.visual)
	if sk == null:
		return
	var ground_y := _sample_floor_y(p.character.global_position.x, p.character.global_position.z)
	var tag := String(e.get("tag", ""))
	if tag.contains("Land"):
		_stamp_foot_side(sk, 0, ground_y, 1.1, true)
		_stamp_foot_side(sk, 1, ground_y, 1.1, true)
		_foot_ready = [false, false]
		if _can_ripple_at(p.character.global_position.x, p.character.global_position.z):
			queue_ripple_impulse(Vector2(p.character.global_position.x, p.character.global_position.z), 0.36, 1.25)


func _stamp_foot_side(sk: Skeleton3D, side: int, _ground_y: float, strength: float, force := false) -> bool:
	var bi := sk.find_bone("ball_l" if side == 0 else "ball_r")
	var fi := sk.find_bone("foot_l" if side == 0 else "foot_r")
	if bi < 0 or fi < 0:
		return false
	var ball_pos := (sk.global_transform * sk.get_bone_global_pose(bi)).origin
	var foot_pos := (sk.global_transform * sk.get_bone_global_pose(fi)).origin
	return _try_stamp_foot(foot_pos, ball_pos, side, strength, force)


func _try_stamp_foot(foot_pos: Vector3, ball_pos: Vector3, side: int, strength: float, force: bool) -> bool:
	var dir := Vector2(ball_pos.x - foot_pos.x, ball_pos.z - foot_pos.z)
	var fwd := dir.normalized() if dir.length_squared() > 0.0004 else Vector2(0.0, 1.0)
	var center := Vector2((foot_pos.x + ball_pos.x) * 0.5, (foot_pos.z + ball_pos.z) * 0.5)
	if dir.length_squared() > 0.0004:
		center += fwd * 0.025
	if not force:
		if (_clock - _last_stamp_time[side]) < MIN_STEP_INTERVAL:
			return false
		if _last_stamp_pos[side] != Vector2(INF, INF) and center.distance_to(_last_stamp_pos[side]) < MIN_STEP_DIST:
			return false
	var angle := dir.angle() if dir.length_squared() > 0.0001 else 0.0
	var tex := _boot_tex_l if side == 0 else _boot_tex_r
	var mud_carry := _query_mud_carry(side)
	_queue_world_mark(center, angle, PRINT_SIZE, tex, strength, mud_carry)

	var gait_bias := 0.0
	if not (force and strength > 1.05) and is_instance_valid(follow_target) and follow_target is Player:
		var spd := (follow_target as Player).character.speed_2d()
		gait_bias = clampf((spd - 220.0) / 350.0, -0.15, 0.40)
	_record_footprint_ring(center, angle, side, strength, gait_bias)

	_last_stamp_time[side] = _clock
	_last_stamp_pos[side] = center
	_foot_ready[side] = false
	if _can_ripple_at(center.x, center.y):
		queue_ripple_impulse(center, 0.30, clampf(strength * 1.15, 0.55, 1.40))
	foot_stamped.emit(Vector3(center.x, _sample_floor_y(center.x, center.y) + road_snow_y, center.y), side, fwd, strength)
	return true


func _query_mud_carry(side: int) -> float:
	if boot_mud_getter.is_valid():
		return clampf(float(boot_mud_getter.call(side)), 0.0, 1.0)
	return 0.0


func _query_snow_weight(x: float, z: float) -> float:
	if surface_sampler.is_valid():
		var s: Dictionary = surface_sampler.call(x, z)
		return float(s.get("snow", 0.0))
	return 0.0 if is_mud_mode else 1.0


func _is_foot_in_water(ball_pos: Vector3) -> bool:
	if surface_sampler.is_valid():
		var s: Dictionary = surface_sampler.call(ball_pos.x, ball_pos.z)
		var surf_h := float(s.get("height", 0.0))
		var bank_y := float(s.get("bank_y", 0.0))
		var in_w := bool(s.get("in_water", false))
		var p_allow := float(s.get("puddle_allow", 0.0))
		if in_w or (p_allow > 0.35 and surf_h < water_level + 0.018):
			return (ball_pos.y - bank_y) < water_level + 0.095
		return false
	var ball_h := ball_pos.y - _sample_floor_y(ball_pos.x, ball_pos.z)
	return ball_h < water_level + 0.055


func _sample_floor_y(x: float, z: float) -> float:
	if ground_height_sampler.is_valid():
		return float(ground_height_sampler.call(x, z))
	return FLOOR_Y


func _can_ripple_at(x: float, z: float) -> bool:
	if is_mud_mode:
		return true
	if is_combined_mode and puddle_ripple_sampler.is_valid():
		return bool(puddle_ripple_sampler.call(x, z))
	return false


func _record_footprint_ring(center: Vector2, angle: float, side: int, strength: float, gait_bias: float) -> void:
	if _fp_img == null or _fp_tex == null:
		return
	var ca := cos(angle)
	var sa := sin(angle)
	var seed := fposmod(_clock * 1.6180339 + float(_fp_write_idx) * 0.37, 1.0)
	_fp_img.set_pixel(_fp_write_idx, 0, Color(center.x, center.y, ca, sa))
	_fp_img.set_pixel(_fp_write_idx, 1, Color(float(side), strength, gait_bias, seed))
	_fp_write_idx = (_fp_write_idx + 1) % MAX_FOOTPRINTS
	_fp_count = mini(_fp_count + 1, MAX_FOOTPRINTS)
	_fp_tex.update(_fp_img)
	for mat: ShaderMaterial in [_hero_mat, _mid_mat]:
		if mat != null:
			mat.set_shader_parameter("fp_count", _fp_count)


func queue_ripple_impulse(world_xz: Vector2, radius_m: float, strength: float) -> void:
	if (not is_mud_mode and not is_combined_mode) or _ripple_imp_vp == null:
		return
	var ruv := (world_xz - _ripple_center) / ripple_world_size + Vector2(0.5, 0.5)
	if ruv.x < 0.02 or ruv.y < 0.02 or ruv.x > 0.98 or ruv.y > 0.98:
		return
	var px_pos := ruv * float(ripple_resolution)
	var px_size := Vector2.ONE * (radius_m * 2.0 / ripple_world_size) * float(ripple_resolution)
	_ripple_marks.append([px_pos, px_size, strength])


func _draw_ripple_marks() -> void:
	for m: Array in _ripple_marks:
		var px_pos: Vector2 = m[0]
		var px_size: Vector2 = m[1]
		var strength: float = m[2]
		_ripple_pen.draw_texture_rect(_ring_tex, Rect2(px_pos - px_size * 0.5, px_size), false, Color(strength, strength, 0.0, 1.0))
	_ripple_drew_last = not _ripple_marks.is_empty()
	_ripple_marks.clear()


func _queue_world_mark(world_xz: Vector2, angle: float, size_m: Vector2, tex: Texture2D, strength: float, mud_carry := 0.0) -> void:
	var uv := (world_xz - _snapped_center) / trail_world_size + Vector2(0.5, 0.5)
	if uv.x < -0.05 or uv.y < -0.05 or uv.x > 1.05 or uv.y > 1.05:
		return
	var px_pos := uv * float(trail_resolution)
	var px_size := (size_m / trail_world_size) * float(trail_resolution)
	_marks.append([px_pos, angle, px_size, tex, strength, mud_carry])


func _draw_marks() -> void:
	for m: Array in _marks:
		var px_pos: Vector2 = m[0]
		var angle: float = m[1]
		var px_size: Vector2 = m[2]
		var tex: Texture2D = m[3]
		var strength: float = m[4]
		var mud_carry: float = m[5]
		_pen.draw_set_transform(px_pos, angle)
		_pen.draw_texture_rect(tex, Rect2(-px_size * 0.5, px_size), false, Color(strength, mud_carry, 0.0, 1.0))
	_pen.draw_set_transform(Vector2.ZERO)
	_drew_last_frame = not _marks.is_empty()
	_marks.clear()


func _target_world_position() -> Vector3:
	if follow_target is Player:
		var p := follow_target as Player
		for c in p.components:
			if c.has_method("is_ragdoll") and c.is_ragdoll():
				var sk := Mannequin.find_skeleton(p.visual)
				var pelvis := sk.find_bone("pelvis")
				if pelvis >= 0:
					return (sk.global_transform * sk.get_bone_global_pose(pelvis)).origin
		return p.character.global_position
	return follow_target.global_position


func set_forest_heightmap(tex: Texture2D, rect: Vector4, road_half_w: float) -> void:
	_base_height_tex = tex
	_base_rect = rect
	for mat: ShaderMaterial in [_hero_mat, _mid_mat, _coarse_mat] + _follower_mats:
		mat.set_shader_parameter("base_height", tex)
		mat.set_shader_parameter("base_rect", rect)
		mat.set_shader_parameter("road_half_width", road_half_w)


func set_splat_map(tex: Texture2D, rect: Vector4) -> void:
	_splat_tex = tex
	_splat_rect = rect
	for mat: ShaderMaterial in [_hero_mat, _mid_mat, _coarse_mat] + _follower_mats:
		mat.set_shader_parameter("splat_map", tex)
		mat.set_shader_parameter("splat_rect", rect)


func set_combined_params(params: Dictionary) -> void:
	for k: String in params:
		_extra_shader_params[k] = params[k]
		for mat: ShaderMaterial in [_hero_mat, _mid_mat, _coarse_mat] + _follower_mats:
			mat.set_shader_parameter(k, params[k])


func register_follower_material(mat: ShaderMaterial) -> void:
	if mat == null or _follower_mats.has(mat):
		return
	_follower_mats.append(mat)
	mat.set_shader_parameter("trail_tex", _filter_vp.get_texture())
	mat.set_shader_parameter("trail_center", _snapped_center)
	mat.set_shader_parameter("trail_world_size", trail_world_size)
	mat.set_shader_parameter("trail_texel_size", 1.0 / float(trail_resolution))
	if _base_height_tex != null:
		mat.set_shader_parameter("base_height", _base_height_tex)
		mat.set_shader_parameter("base_rect", _base_rect)
	if _splat_tex != null:
		mat.set_shader_parameter("splat_map", _splat_tex)
		mat.set_shader_parameter("splat_rect", _splat_rect)
	for k: String in _surface_params:
		mat.set_shader_parameter(k, _surface_params[k])
	for k: String in _extra_shader_params:
		mat.set_shader_parameter(k, _extra_shader_params[k])


func set_sun_direction(dir_toward_sun: Vector3) -> void:
	var d := dir_toward_sun.normalized()
	for mat: ShaderMaterial in [_hero_mat, _mid_mat, _coarse_mat]:
		mat.set_shader_parameter("sun_dir", d)


func get_coarse_material() -> ShaderMaterial:
	return _coarse_mat


func clear_trails() -> void:
	_clear_frames = 2
	_initial_prints_done = false
	_last_stamp_time = [-10.0, -10.0]
	_last_stamp_pos = [Vector2(INF, INF), Vector2(INF, INF)]
	_foot_ready = [false, false]
	_foot_plow_prev = [Vector2.INF, Vector2.INF]
	_last_slide_emit_pos = Vector2(INF, INF)
	_part_prev.fill(Vector2.INF)
	_fp_write_idx = 0
	_fp_count = 0
	if _fp_img != null and _fp_tex != null:
		_fp_img.fill(Color(0.0, 0.0, 0.0, 0.0))
		_fp_tex.update(_fp_img)
	for mat: ShaderMaterial in [_hero_mat, _mid_mat]:
		if mat != null:
			mat.set_shader_parameter("fp_count", 0)


func get_trail_texture() -> ViewportTexture:
	return _filter_vp.get_texture()


func get_ripple_texture() -> ViewportTexture:
	if _ripple_vps.is_empty():
		return null
	return _ripple_vps[_ripple_ping].get_texture()


func set_surface_preset(mode_name: String) -> void:
	var params: Dictionary
	if mode_name == "alpine_combined":
		params = {
			"water_level": water_level,
			"disp_amplitude": 0.028,
			"mound_amplitude": 0.032,
			"lump_amplitude": 0.022,
			"crust_strength": 0.017,
			"trench_depth": 0.148,
			"track_floor": 0.002,
			"rim_height": 0.082,
			"rim_power": 0.74,
			"normal_strength": 2.05,
			"snow_color": Color(0.96, 0.98, 1.0),
			"trodden_color": Color(0.50, 0.62, 0.80),
			"rim_color": Color(1.0, 1.0, 1.0),
			"shaded_color": Color(0.42, 0.55, 0.76),
			"sparkle_strength": 1.15,
			"sss_strength": 0.42,
		}
	elif mode_name == "mud":
		params = {
			"water_level": water_level,
			"disp_amplitude": 0.028,
			"mound_amplitude": 0.022,
			"lump_amplitude": 0.018,
			"crust_strength": 0.017,
			"trench_depth": 0.085,
			"track_floor": 0.002,
			"rim_height": 0.048,
		}
	else:
		params = {
			"surface_mode": 0,
			"disp_amplitude": 0.028,
			"mound_amplitude": 0.036,
			"lump_amplitude": 0.026,
			"crust_strength": 0.018,
			"trench_depth": 0.165,
			"track_floor": 0.002,
			"rim_height": 0.088,
			"snow_color": Color(0.96, 0.98, 1.0),
			"trodden_color": Color(0.50, 0.62, 0.82),
			"rim_color": Color(1.0, 1.0, 1.0),
			"shaded_color": Color(0.42, 0.55, 0.78),
			"slush_max": 0.0,
			"sparkle_strength": 1.15,
			"sss_strength": 0.42,
		}
	_surface_params = params
	for mat: ShaderMaterial in [_hero_mat, _mid_mat, _coarse_mat] + _follower_mats:
		for k: String in params:
			mat.set_shader_parameter(k, params[k])


static func _make_boot_texture(right_foot: bool) -> ImageTexture:
	const W := 128
	const H := 64
	var img := Image.create_empty(W, H, false, Image.FORMAT_RGBAF)
	var arch_sign := 1.0 if right_foot else -1.0
	for y in H:
		var v := (float(y) + 0.5) / float(H) * 2.0 - 1.0
		for x in W:
			var u := (float(x) + 0.5) / float(W) * 2.0 - 1.0
			var center_v := arch_sign * 0.08 * sin(u * PI * 0.85)
			var half_w := 0.58
			if u < -0.15:
				half_w = lerpf(0.50, 0.60, clampf((u + 0.85) / 0.70, 0.0, 1.0))
			elif u < 0.15:
				half_w = 0.48
			else:
				half_w = lerpf(0.66, 0.36, pow(clampf((u - 0.20) / 0.75, 0.0, 1.0), 1.6))

			var dv := absf(v - center_v) / maxf(half_w, 0.05)
			var du := maxf(0.0, (absf(u) - 0.78) / 0.22)
			var radial := sqrt(dv * dv + du * du)
			var sole := 1.0 - _smoothstep(0.68, 1.0, radial)
			var arch_dip := 1.0 - 0.25 * exp(-pow((u + 0.02) / 0.18, 2.0))
			var tread := 0.90 + 0.10 * sin(u * 34.0)
			var val := clampf(sole * arch_dip * tread, 0.0, 1.0)
			img.set_pixel(x, y, Color(val, val, val, 1.0))
	return ImageTexture.create_from_image(img)


static func _make_soft_disc_texture() -> ImageTexture:
	const S := 64
	var img := Image.create_empty(S, S, false, Image.FORMAT_RGBAF)
	for y in S:
		var v := (float(y) + 0.5) / float(S) * 2.0 - 1.0
		for x in S:
			var u := (float(x) + 0.5) / float(S) * 2.0 - 1.0
			var r := sqrt(u * u + v * v)
			var val := 1.0 - _smoothstep(0.35, 1.0, r)
			img.set_pixel(x, y, Color(val, val, val, 1.0))
	return ImageTexture.create_from_image(img)


static func _make_slide_disc_texture() -> ImageTexture:
	const S := 64
	var img := Image.create_empty(S, S, false, Image.FORMAT_RGBAF)
	for y in S:
		var v := (float(y) + 0.5) / float(S) * 2.0 - 1.0
		for x in S:
			var u := (float(x) + 0.5) / float(S) * 2.0 - 1.0
			var r := sqrt(u * u + v * v)
			# Broad gentle U-shaped bowl so slide trenches have sloped sidewalls, not boxy steps
			var val := pow(1.0 - _smoothstep(0.12, 1.0, r), 1.35)
			img.set_pixel(x, y, Color(val, val, val, 1.0))
	return ImageTexture.create_from_image(img)


static func _make_ring_wave_texture() -> ImageTexture:
	const S := 64
	var img := Image.create_empty(S, S, false, Image.FORMAT_RGBAF)
	for y in S:
		var v := (float(y) + 0.5) / float(S) * 2.0 - 1.0
		for x in S:
			var u := (float(x) + 0.5) / float(S) * 2.0 - 1.0
			var r := sqrt(u * u + v * v)
			# R = inner downward depression, G = displaced outer crest ring -> launches crisp circular ripples
			var trough := 1.0 - _smoothstep(0.18, 0.55, r)
			var crest := exp(-pow((r - 0.66) / 0.16, 2.0)) * (1.0 - _smoothstep(0.84, 1.0, r))
			img.set_pixel(x, y, Color(trough, crest, 0.0, 1.0))
	return ImageTexture.create_from_image(img)


static func create_debug_trail_material() -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = "shader_type canvas_item;\nvoid fragment() {\n\tvec4 t = texture(TEXTURE, UV);\n\tCOLOR = vec4(t.r, t.g, max(t.a, t.b * 0.45), 1.0);\n}\n"
	var mat := ShaderMaterial.new()
	mat.shader = sh
	return mat


static func _smoothstep(e0: float, e1: float, x: float) -> float:
	var t := clampf((x - e0) / (e1 - e0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)
