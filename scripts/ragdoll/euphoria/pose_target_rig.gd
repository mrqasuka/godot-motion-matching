# Procedural pose target generator for Euphoria behaviors.
# Produces 23 bone-local target Quaternions (fed into ragdoll_body.drive()) by layering:
#   1. Base pose (NBP / animated / ragdoll pose)
#   2. Rig/world-space spine curl & rotation-wave propagation (clamped strictly inside anatomical limits)
#   3. Rig-space clavicle aim delta (Lincoln Margison Control Rig technique) + flip-free 2-bone IK
#      with exact 1-DOF physics hinge rotations on elbows/knees and shoulder/hip limit clamping
#   4. Clamped head horizon stabilization (stagger) or chin-tuck protection (fall/stair tumble)
class_name PoseTargetRig
extends RefCounted

const SPINE_CHAIN_NAMES := ["spine_01", "spine_02", "spine_03", "spine_04", "spine_05", "neck_01", "neck_02", "head"]
const SPINE_FREQS := [4.6, 4.2, 3.8, 3.4, 3.0, 2.7, 2.4, 2.1]

var body
var _spine_idx := PackedInt32Array()
var _spine_filters: Array = []   # SecondOrderDynamics.Quat per spine/neck bone (parent-local delta)
var _spine_curl_pitch := 0.0     # forward hunch (rad around world char_left)
var _spine_curl_side := 0.0      # lateral lean toward wound (rad around world char_fwd)
var _spine_curl_yaw := 0.0       # axial torso twist (rad around world char_up)
var _spine_wave_queue: Array[Dictionary] = []  # staggered whip impulses {k, delay, world_vec}

var _i_pelvis := -1
var _i_spine5 := -1
var _i_clav_l := -1
var _i_clav_r := -1
var _i_uarm_l := -1
var _i_larm_l := -1
var _i_hand_l := -1
var _i_uarm_r := -1
var _i_larm_r := -1
var _i_hand_r := -1
var _i_thigh_l := -1
var _i_calf_l := -1
var _i_foot_l := -1
var _i_thigh_r := -1
var _i_calf_r := -1
var _i_foot_r := -1
var _i_neck1 := -1
var _i_neck2 := -1
var _i_head := -1

var _foot_up_local := [Vector3.UP, Vector3.UP]
var _foot_left_local := [Vector3.RIGHT, Vector3.RIGHT]
var _hand_palm_local := [Vector3.DOWN, Vector3.DOWN]
var _head_fwd_local := Vector3.BACK
var _hinge_cache := {}   # lower_idx -> {u1_local, u2_local, bend_local, sgn, zero_flex, lim_x}
var _axes_frame := -1
var _axes_cache: Array[Vector3] = [Vector3.RIGHT, Vector3.UP, Vector3.BACK]


func _init(ragdoll_body) -> void:
	body = ragdoll_body
	for name: String in SPINE_CHAIN_NAMES:
		var idx: int = body.names.find(name)
		_spine_idx.append(idx)
		var f_idx := _spine_filters.size()
		var freq: float = SPINE_FREQS[mini(f_idx, SPINE_FREQS.size() - 1)]
		_spine_filters.append(SecondOrderDynamics.Quat.new(freq, 0.72, 0.15, Quaternion.IDENTITY))

	_i_pelvis = body.names.find("pelvis")
	_i_spine5 = body.names.find("spine_05")
	_i_clav_l = body.names.find("clavicle_l")
	_i_clav_r = body.names.find("clavicle_r")
	_i_uarm_l = body.names.find("upperarm_l")
	_i_larm_l = body.names.find("lowerarm_l")
	_i_hand_l = body.names.find("hand_l")
	_i_uarm_r = body.names.find("upperarm_r")
	_i_larm_r = body.names.find("lowerarm_r")
	_i_hand_r = body.names.find("hand_r")
	_i_thigh_l = body.names.find("thigh_l")
	_i_calf_l = body.names.find("calf_l")
	_i_foot_l = body.names.find("foot_l")
	_i_thigh_r = body.names.find("thigh_r")
	_i_calf_r = body.names.find("calf_r")
	_i_foot_r = body.names.find("foot_r")
	_i_neck1 = body.names.find("neck_01")
	_i_neck2 = body.names.find("neck_02")
	_i_head = body.names.find("head")

	_cache_rest_and_hinges()


func _cache_rest_and_hinges() -> void:
	var sk: Skeleton3D = body.skeleton
	var rest_g := []
	var rest_xf: Array[Transform3D] = []
	rest_g.resize(sk.get_bone_count())
	rest_xf.resize(sk.get_bone_count())
	for b in sk.get_bone_count():
		var lt := sk.get_bone_rest(b)
		var ql := lt.basis.get_rotation_quaternion()
		var p := sk.get_bone_parent(b)
		rest_g[b] = ql if p < 0 else (rest_g[p] as Quaternion) * ql
		rest_xf[b] = lt if p < 0 else rest_xf[p] * lt
	var sk_turn := Quaternion(Mannequin.SKELETON_TURN)
	for s_i in 2:
		var fi := _i_foot_l if s_i == 0 else _i_foot_r
		if fi >= 0:
			var q_foot_world := (sk_turn * (rest_g[body.bone_ids[fi]] as Quaternion)).normalized()
			_foot_up_local[s_i] = (q_foot_world.inverse() * Vector3.UP).normalized()
			_foot_left_local[s_i] = (q_foot_world.inverse() * Vector3.RIGHT).normalized()
		var hi := _i_hand_l if s_i == 0 else _i_hand_r
		if hi >= 0:
			var hb: int = body.bone_ids[hi]
			var q_hand_sk: Quaternion = rest_g[hb]
			var q_hand_world := (sk_turn * q_hand_sk).normalized()
			var side_sign := 1.0 if s_i == 0 else -1.0
			var palm_ref_world := Vector3(-side_sign * 0.72, -0.64, 0.24).normalized()
			# Derive exact palm plane normal from actual finger knuckle bones when present.
			var suf := "_l" if s_i == 0 else "_r"
			var b_idx := sk.find_bone("index_01" + suf)
			var b_pnk := sk.find_bone("pinky_01" + suf)
			if b_idx >= 0 and b_pnk >= 0:
				var to_i := rest_xf[b_idx].origin - rest_xf[hb].origin
				var to_p := rest_xf[b_pnk].origin - rest_xf[hb].origin
				var f_fwd := (to_i + to_p) * 0.5
				var k_span := to_i - to_p
				var n_sk := f_fwd.cross(k_span)
				if n_sk.length_squared() > 1e-6:
					n_sk = n_sk.normalized()
					if (sk_turn * n_sk).dot(palm_ref_world) < 0.0:
						n_sk = -n_sk
					_hand_palm_local[s_i] = (q_hand_sk.inverse() * n_sk).normalized()
				else:
					_hand_palm_local[s_i] = (q_hand_world.inverse() * palm_ref_world).normalized()
			else:
				_hand_palm_local[s_i] = (q_hand_world.inverse() * palm_ref_world).normalized()
	if _i_head >= 0:
		var q_head_world := (sk_turn * (rest_g[body.bone_ids[_i_head]] as Quaternion)).normalized()
		_head_fwd_local = (q_head_world.inverse() * Vector3.BACK).normalized()

	# Precompute exact anatomical hinge geometry for both elbows and both knees from physics constraints.
	var chains := [
		[_i_uarm_l, _i_larm_l, _i_hand_l],
		[_i_uarm_r, _i_larm_r, _i_hand_r],
		[_i_thigh_l, _i_calf_l, _i_foot_l],
		[_i_thigh_r, _i_calf_r, _i_foot_r],
	]
	for ch: Array in chains:
		var lower_idx: int = ch[1]
		var end_idx: int = ch[2]
		if lower_idx < 0 or end_idx < 0:
			continue
		var u1_local: Vector3 = body.offsets[body.bone_ids[lower_idx]].normalized()
		var u2_local: Vector3 = body.offsets[body.bone_ids[end_idx]].normalized()
		var sgn: float = body.hinge_straight_sign(lower_idx)
		var lim_x: float = body.joint_limits[lower_idx].x
		var q_zero: Quaternion = body.hinge_local_rotation(lower_idx, 0.0)
		var zero_flex := acos(clampf(u1_local.dot((q_zero * u2_local).normalized()), -1.0, 1.0))
		var q_bent: Quaternion = body.hinge_local_rotation(lower_idx, -sgn * lim_x)
		var u2_bent: Vector3 = (q_bent * u2_local).normalized()
		# In any limb triangle, (d1 - d2) projected orthogonal to d1 points strictly toward the pole.
		var bend_local := (u1_local - u2_bent)
		bend_local = (bend_local - u1_local * bend_local.dot(u1_local)).normalized()
		_hinge_cache[lower_idx] = {
			"u1_local": u1_local,
			"u2_local": u2_local,
			"bend_local": bend_local,
			"sgn": sgn,
			"zero_flex": zero_flex,
			"lim_x": lim_x,
		}


func invalidate_cache() -> void:
	_axes_frame = -1


func reset() -> void:
	for k in _spine_filters.size():
		(_spine_filters[k] as SecondOrderDynamics.Quat).reset(Quaternion.IDENTITY)
	_spine_curl_pitch = 0.0
	_spine_curl_side = 0.0
	_spine_curl_yaw = 0.0
	_spine_wave_queue.clear()
	_axes_frame = -1


## Injects a bounded world-space angular whip at `from_bone_idx` that propagates along the spine
## with a realistic staggered wave delay across vertebrae (including off-center axial yaw whip).
func inject_spine_impulse(from_bone_idx: int, world_rot_vec: Vector3) -> void:
	var start_k := _spine_idx.find(from_bone_idx)
	if start_k < 0:
		start_k = 2  # default spine_03
	var clamped_vec := world_rot_vec.limit_length(1.35)
	for k in _spine_filters.size():
		var dist := absi(k - start_k)
		var falloff := exp(-float(dist) * 0.45)
		var delay := float(dist) * 0.022
		var vec := clamped_vec * (falloff * 2.5)
		if delay <= 1e-4:
			_apply_spine_filter_kick(k, vec)
		else:
			_spine_wave_queue.append({"k": k, "delay": delay, "world_vec": vec})


func _apply_spine_filter_kick(k: int, world_vec: Vector3) -> void:
	if k < 0 or k >= _spine_idx.size():
		return
	var bone_idx: int = _spine_idx[k]
	if bone_idx < 0:
		return
	var p_idx: int = body.parent[bone_idx]
	var parent_q: Quaternion = body.bone_world(p_idx).basis.orthonormalized().get_rotation_quaternion() if p_idx >= 0 else Quaternion.IDENTITY
	var local_axis: Vector3 = parent_q.inverse() * world_vec
	var filt: SecondOrderDynamics.Quat = _spine_filters[k]
	filt.yd = (filt.yd + local_axis).limit_length(7.2)


## Sets a character-space spine curl target: `pitch_rad` > 0 hunches forward, `side_rad` leans laterally,
## `yaw_rad` adds bounded axial twist.
func set_spine_curl_angles(pitch_rad: float, side_rad := 0.0, yaw_rad := 0.0) -> void:
	_spine_curl_pitch = clampf(pitch_rad, -0.40, 0.62)
	_spine_curl_side = clampf(side_rad, -0.40, 0.40)
	_spine_curl_yaw = clampf(yaw_rad, -0.42, 0.42)


## Steps the spine propagation wave in character/rig space and applies strictly clamped offsets to `targets`.
func apply_spine_wave(targets: Array, dt: float, wave_weight := 1.0) -> void:
	# Flush any staggered spine-whip wave arrivals.
	for i in range(_spine_wave_queue.size() - 1, -1, -1):
		var item: Dictionary = _spine_wave_queue[i]
		item["delay"] = float(item["delay"]) - dt
		if float(item["delay"]) <= 0.0:
			_apply_spine_filter_kick(int(item["k"]), item["world_vec"] as Vector3)
			_spine_wave_queue.remove_at(i)
	if wave_weight <= 1e-4 or _i_pelvis < 0 or _i_spine5 < 0:
		return
	var char_axes := _torso_axes()
	var char_left: Vector3 = char_axes[0]
	var char_up: Vector3 = char_axes[1]
	var char_fwd: Vector3 = char_axes[2]

	var prev_world_delta := Quaternion.IDENTITY
	for k in _spine_filters.size():
		var bone_idx: int = _spine_idx[k]
		if bone_idx < 0:
			continue
		var p_idx: int = body.parent[bone_idx]
		if p_idx < 0:
			continue
		var q_p_w: Quaternion = body.bone_world(p_idx).basis.orthonormalized().get_rotation_quaternion()
		var share := 0.20 if k < 5 else 0.07
		var q_world_curl := (Quaternion(char_left, _spine_curl_pitch * share) * Quaternion(char_fwd, _spine_curl_side * share) * Quaternion(char_up, _spine_curl_yaw * share)).normalized()
		var desired_world := Quaternion.IDENTITY.slerp(prev_world_delta, 0.32) * q_world_curl
		var desired_local := (q_p_w.inverse() * desired_world * q_p_w).normalized()

		var filt: SecondOrderDynamics.Quat = _spine_filters[k]
		var out_local: Quaternion = filt.step(dt, desired_local)
		# Strictly bound per-vertebra delta to <= 11.5 deg (rich gut-fold/whip, zero 360 windup).
		out_local = _clamp_quat_angle(out_local, deg_to_rad(11.5))
		filt.y = out_local
		prev_world_delta = (q_p_w * out_local * q_p_w.inverse()).normalized()

		var applied := Quaternion.IDENTITY.slerp(out_local, wave_weight)
		var q_new: Quaternion = (applied * (targets[bone_idx] as Quaternion)).normalized()
		targets[bone_idx] = body.clamp_local_to_limits(bone_idx, q_new, 0.88)


## Lincoln Margison Control Rig technique (uuFWqFExlW4): computes a clamped world/rig-space aim delta
## from `initial_dir` to `goal_dir`, applies it to bone `bone_idx` in world space, and writes the
## clamped parent-local rotation into `targets[bone_idx]`.
func apply_rig_space_aim_delta(targets: Array, bone_idx: int, initial_dir: Vector3, goal_dir: Vector3,
		max_angle_rad: float, weight: float) -> void:
	if bone_idx < 0 or weight <= 1e-4:
		return
	var p_idx: int = body.parent[bone_idx]
	if p_idx < 0:
		return
	if initial_dir.length_squared() < 1e-6 or goal_dir.length_squared() < 1e-6:
		return
	var q_delta := _clamped_from_to(initial_dir, goal_dir, max_angle_rad)
	var q_p_w: Quaternion = body.bone_world(p_idx).basis.orthonormalized().get_rotation_quaternion()
	var q_old_w: Quaternion = q_p_w * (targets[bone_idx] as Quaternion)
	var q_new_w: Quaternion = (q_delta * q_old_w).normalized()
	var q_new_local: Quaternion = (q_p_w.inverse() * q_new_w).normalized()
	var blended := (targets[bone_idx] as Quaternion).slerp(q_new_local, clampf(weight, 0.0, 1.0)).normalized()
	targets[bone_idx] = body.clamp_local_to_limits(bone_idx, blended, 0.85)


## Solves world-space two-bone IK for a leg (`side` 0 = left, 1 = right) onto `foot_world`,
## with ground-normal leveling and optional heel-strike/toe-off `ankle_pitch_rad`.
func solve_leg_ik(targets: Array, side: int, foot_world: Vector3, pole_world: Vector3, weight: float,
		foot_flat_normal := Vector3.UP, ankle_pitch_rad := 0.0) -> void:
	if weight <= 1e-4:
		return
	var upper_idx := _i_thigh_l if side == 0 else _i_thigh_r
	var lower_idx := _i_calf_l if side == 0 else _i_calf_r
	var end_idx := _i_foot_l if side == 0 else _i_foot_r
	if _i_pelvis < 0 or upper_idx < 0 or lower_idx < 0 or end_idx < 0:
		return
	var T_anchor: Transform3D = body.bone_world(_i_pelvis)
	solve_limb_ik(targets, T_anchor, upper_idx, lower_idx, end_idx, foot_world, pole_world, weight)
	if foot_flat_normal.length_squared() > 0.5 and targets.size() > end_idx:
		var q_pelvis: Quaternion = T_anchor.basis.orthonormalized().get_rotation_quaternion()
		var q_calf_w: Quaternion = q_pelvis * (targets[upper_idx] as Quaternion) * (targets[lower_idx] as Quaternion)
		var rest_foot_w: Quaternion = q_calf_w * (targets[end_idx] as Quaternion)
		var foot_up: Vector3 = rest_foot_w * _foot_up_local[side]
		var align := _clamped_from_to(foot_up, foot_flat_normal.normalized(), deg_to_rad(28.0))
		var desired_foot_w: Quaternion = (align * rest_foot_w).normalized()
		if absf(ankle_pitch_rad) > 0.01:
			var foot_left_w: Vector3 = (desired_foot_w * _foot_left_local[side]).normalized()
			desired_foot_w = (Quaternion(foot_left_w, clampf(ankle_pitch_rad, -0.28, 0.30)) * desired_foot_w).normalized()
		var target_foot_local: Quaternion = (q_calf_w.inverse() * desired_foot_w).normalized()
		var blended := (targets[end_idx] as Quaternion).slerp(target_foot_local, clampf(weight * 0.62, 0.0, 1.0)).normalized()
		targets[end_idx] = body.clamp_local_to_limits(end_idx, blended, 0.85)


## Solves world-space two-bone IK for an arm (`side` 0 = left, 1 = right) with clavicle rig-space aim assist
## and optional wrist/palm normal orientation (`palm_normal` = desired direction the palm faces in world space).
func solve_arm_ik(targets: Array, side: int, hand_world: Vector3, pole_world: Vector3, weight: float,
		palm_normal := Vector3.ZERO) -> void:
	if weight <= 1e-4:
		return
	var anchor_idx := _i_clav_l if side == 0 else _i_clav_r
	var upper_idx := _i_uarm_l if side == 0 else _i_uarm_r
	var lower_idx := _i_larm_l if side == 0 else _i_larm_r
	var end_idx := _i_hand_l if side == 0 else _i_hand_r
	if anchor_idx < 0 or upper_idx < 0 or lower_idx < 0 or end_idx < 0:
		return

	var T_clav_used: Transform3D = body.bone_world(anchor_idx)
	# Rig-space clavicle assist (uuFWqFExlW4): gently rotate clavicle toward target before shoulder IK.
	if _i_spine5 >= 0:
		var p_shoulder_live: Vector3 = T_clav_used * body.offsets[body.bone_ids[upper_idx]]
		var init_dir := (p_shoulder_live - T_clav_used.origin)
		var goal_dir := (hand_world - T_clav_used.origin)
		apply_rig_space_aim_delta(targets, anchor_idx, init_dir, goal_dir, deg_to_rad(14.0), weight * 0.65)
		var T_chest: Transform3D = body.bone_world(_i_spine5)
		T_clav_used = T_chest * Transform3D(Basis(targets[anchor_idx] as Quaternion), body.offsets[body.bone_ids[anchor_idx]])
	solve_limb_ik(targets, T_clav_used, upper_idx, lower_idx, end_idx, hand_world, pole_world, weight)

	# Wrist/palm orientation IK: press palm flat onto wounds or brace surfaces (dorsiflexion <= 62 deg).
	if palm_normal.length_squared() > 0.25 and targets.size() > end_idx:
		var q_clav_w := T_clav_used.basis.orthonormalized().get_rotation_quaternion()
		var q_larm_w: Quaternion = q_clav_w * (targets[upper_idx] as Quaternion) * (targets[lower_idx] as Quaternion)
		var rest_hand_w: Quaternion = q_larm_w * (targets[end_idx] as Quaternion)
		var cur_palm: Vector3 = (rest_hand_w * _hand_palm_local[side]).normalized()
		var align := _clamped_from_to(cur_palm, palm_normal.normalized(), deg_to_rad(62.0))
		var target_hand_local: Quaternion = (q_larm_w.inverse() * (align * rest_hand_w)).normalized()
		var blended := (targets[end_idx] as Quaternion).slerp(target_hand_local, clampf(weight * 0.72, 0.0, 1.0)).normalized()
		targets[end_idx] = body.clamp_local_to_limits(end_idx, blended, 0.88)


## Flip-free analytical two-bone IK writing strictly anatomical bone-local rotations into `targets`.
## Lower bone (`lowerarm` / `calf`) is solved as an exact 1-DOF rotation about its physics PriAxis.
func solve_limb_ik(targets: Array, T_anchor: Transform3D, upper_idx: int, lower_idx: int, end_idx: int,
		target_world: Vector3, pole_world: Vector3, weight: float) -> void:
	if not _hinge_cache.has(lower_idx):
		return
	var hc: Dictionary = _hinge_cache[lower_idx]
	var q_anchor_w := T_anchor.basis.orthonormalized().get_rotation_quaternion()
	var p_upper_local: Vector3 = body.offsets[body.bone_ids[upper_idx]]
	var L1: float = body.offsets[body.bone_ids[lower_idx]].length()
	var L2: float = body.offsets[body.bone_ids[end_idx]].length()
	if L1 < 1e-4 or L2 < 1e-4:
		return

	var p_root := T_anchor * p_upper_local
	var to_target := target_world - p_root
	var raw_d := to_target.length()
	var dir := to_target / raw_d if raw_d > 1e-5 else Vector3.DOWN

	# Soft extension clamping (prevents singular straight-limb snap).
	var total := L1 + L2
	var min_reach := absf(L1 - L2) + 0.06
	var hard := total * 0.95
	var soft_span := total * 0.035
	var d := clampf(raw_d, min_reach, total * 0.985)
	if raw_d > hard:
		d = minf(hard + soft_span * (1.0 - exp(-(raw_d - hard) / maxf(soft_span, 1e-4))), total * 0.985)

	# Pole direction orthogonal to `dir`.
	var bend_dir := pole_world - p_root
	bend_dir = bend_dir - dir * bend_dir.dot(dir)
	if bend_dir.length_squared() < 1e-6:
		var fallback := Vector3.BACK if absf(dir.z) < 0.8 else Vector3.RIGHT
		bend_dir = fallback - dir * fallback.dot(dir)
	bend_dir = bend_dir.normalized()

	# Flip-free orthonormal upper frame (continuous for all cos_a in [-1, 1]).
	var cos_a := clampf((L1 * L1 + d * d - L2 * L2) / (2.0 * L1 * d), -1.0, 1.0)
	var sin_a := sqrt(maxf(0.0, 1.0 - cos_a * cos_a))
	var d1 := (dir * cos_a + bend_dir * sin_a).normalized()
	var plane_n := dir.cross(bend_dir)
	if plane_n.length_squared() < 1e-6:
		plane_n = d1.cross(Vector3.UP if absf(d1.y) < 0.8 else Vector3.RIGHT)
	plane_n = plane_n.normalized()
	var y_world := plane_n.cross(d1).normalized()

	var u1_local: Vector3 = hc["u1_local"]
	var bend_local: Vector3 = hc["bend_local"]
	var b_local := Basis(u1_local, bend_local, u1_local.cross(bend_local)).orthonormalized()
	var b_world := Basis(d1, y_world, plane_n).orthonormalized()
	var q_upper_w := (b_world * b_local.inverse()).get_rotation_quaternion().normalized()
	var q_upper_local: Quaternion = body.clamp_local_to_limits(upper_idx, (q_anchor_w.inverse() * q_upper_w).normalized(), 0.92)

	# Exact 1-DOF hinge flexion for elbow / knee (zero off-hinge swing violation).
	var cos_inner := clampf((L1 * L1 + L2 * L2 - d * d) / (2.0 * L1 * L2), -1.0, 1.0)
	var flex_rad := clampf(PI - acos(cos_inner), deg_to_rad(6.0), deg_to_rad(118.0))
	var sgn: float = hc["sgn"]
	var zero_flex: float = hc["zero_flex"]
	var lim_x: float = hc["lim_x"]
	var twist_rad := clampf(sgn * (zero_flex - flex_rad), -lim_x * 0.94, lim_x * 0.94)
	var q_lower_local: Quaternion = body.hinge_local_rotation(lower_idx, twist_rad)

	var w := clampf(weight, 0.0, 1.0)
	targets[upper_idx] = (targets[upper_idx] as Quaternion).slerp(q_upper_local, w).normalized()
	targets[lower_idx] = (targets[lower_idx] as Quaternion).slerp(q_lower_local, w).normalized()


## Drives neck & head toward horizon gaze, procedural look-at target, or clamped chin-tuck protection.
func apply_head_behavior(targets: Array, tuck_amount: float, horizon_weight: float,
		look_target_world := Vector3.INF, look_weight := 0.0) -> void:
	if _i_spine5 < 0 or _i_head < 0 or _i_pelvis < 0:
		return
	var axes := _torso_axes()
	var char_left: Vector3 = axes[0]
	var chest_pos: Vector3 = body.bone_world(_i_spine5).origin
	var pelvis_pos: Vector3 = body.bone_world(_i_pelvis).origin

	if tuck_amount > 0.01:
		# Max 9 deg per joint across 3 joints (~27 deg total, strictly within 30 deg asset limit).
		var tuck_q := Quaternion(char_left, deg_to_rad(9.0 * clampf(tuck_amount, 0.0, 1.0)))
		for idx in [_i_neck1, _i_neck2, _i_head]:
			if idx >= 0:
				var p_idx: int = body.parent[idx]
				var q_p: Quaternion = body.bone_world(p_idx).basis.orthonormalized().get_rotation_quaternion()
				var q_t_w: Quaternion = tuck_q * (q_p * (targets[idx] as Quaternion))
				var q_t_local: Quaternion = (q_p.inverse() * q_t_w).normalized()
				targets[idx] = body.clamp_local_to_limits(idx, q_t_local, 0.85)
		return

	if horizon_weight > 0.01:
		var neck_base: Vector3 = body.bone_world(_i_neck1).origin if _i_neck1 >= 0 else chest_pos
		var head_pos: Vector3 = body.bone_world(_i_head).origin
		var head_up: Vector3 = (head_pos - neck_base)
		if head_up.length_squared() < 1e-5:
			head_up = chest_pos - pelvis_pos
		if head_up.length_squared() >= 1e-5:
			var level_rot := _clamped_from_to(head_up.normalized(), Vector3.UP, deg_to_rad(18.0))
			var p_idx: int = body.parent[_i_head]
			var q_p: Quaternion = body.bone_world(p_idx).basis.orthonormalized().get_rotation_quaternion()
			var q_head_desired_w: Quaternion = level_rot * (q_p * (targets[_i_head] as Quaternion))
			var q_head_desired_local: Quaternion = (q_p.inverse() * q_head_desired_w).normalized()
			var blended := (targets[_i_head] as Quaternion).slerp(q_head_desired_local, clampf(horizon_weight * 0.45, 0.0, 0.60)).normalized()
			targets[_i_head] = body.clamp_local_to_limits(_i_head, blended, 0.85)

	# Procedural look-at gaze distributed across neck_01 (25%), neck_02 (30%), head (45%).
	if look_target_world.is_finite() and look_weight > 0.05:
		var head_xf: Transform3D = body.bone_world(_i_head)
		var to_look := look_target_world - head_xf.origin
		if to_look.length_squared() > 0.01:
			var cur_fwd := (head_xf.basis.orthonormalized().get_rotation_quaternion() * _head_fwd_local).normalized()
			var goal_dir := to_look.normalized()
			var lw := clampf(look_weight, 0.0, 1.0)
			if _i_neck1 >= 0:
				apply_rig_space_aim_delta(targets, _i_neck1, cur_fwd, goal_dir, deg_to_rad(12.0), lw * 0.35)
			if _i_neck2 >= 0:
				apply_rig_space_aim_delta(targets, _i_neck2, cur_fwd, goal_dir, deg_to_rad(15.0), lw * 0.45)
			apply_rig_space_aim_delta(targets, _i_head, cur_fwd, goal_dir, deg_to_rad(24.0), lw * 0.65)


func _torso_axes() -> Array[Vector3]:
	var frame := Engine.get_physics_frames()
	if frame == _axes_frame:
		return _axes_cache
	_axes_frame = frame
	var chest_pos: Vector3 = body.bone_world(_i_spine5).origin
	var pelvis_pos: Vector3 = body.bone_world(_i_pelvis).origin
	var up := (chest_pos - pelvis_pos)
	up = up.normalized() if up.length_squared() > 1e-4 else Vector3.UP
	var left := Vector3.RIGHT
	if _i_clav_l >= 0 and _i_clav_r >= 0:
		var span: Vector3 = body.bone_world(_i_clav_l).origin - body.bone_world(_i_clav_r).origin
		span = span - up * span.dot(up)
		if span.length_squared() > 1e-4:
			left = span.normalized()
	var fwd := left.cross(up).normalized()
	left = up.cross(fwd).normalized()
	_axes_cache = [left, up, fwd]
	return _axes_cache


static func _from_to(a: Vector3, b: Vector3) -> Quaternion:
	var an := a.normalized()
	var bn := b.normalized()
	var d := clampf(an.dot(bn), -1.0, 1.0)
	if d > 0.99999:
		return Quaternion.IDENTITY
	if d < -0.99999:
		var ortho := Vector3.RIGHT if absf(an.x) < 0.8 else Vector3.UP
		return Quaternion(an.cross(ortho).normalized(), PI)
	return Quaternion(an, bn).normalized()


static func _clamped_from_to(a: Vector3, b: Vector3, max_angle_rad: float) -> Quaternion:
	return _clamp_quat_angle(_from_to(a, b), max_angle_rad)


static func _clamp_quat_angle(q: Quaternion, max_angle_rad: float) -> Quaternion:
	var qn := q.normalized()
	if qn.w < 0.0:
		qn = -qn
	var ang := 2.0 * acos(clampf(qn.w, -1.0, 1.0))
	if ang <= max_angle_rad or ang < 1e-6:
		return qn
	var axis := Vector3(qn.x, qn.y, qn.z).normalized()
	return Quaternion(axis, max_angle_rad).normalized()
