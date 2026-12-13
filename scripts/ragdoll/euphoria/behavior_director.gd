# Euphoria Behavior Director: coordinates localized gunshot/hit responses (anatomical wound-clutch IK,
# localized limb weakness, rig-space spine curl/whip) and geometry-aware stair/fall bracing with
# front-vs-back torso orientation (face-down hand catch vs. face-up head/face shield).
class_name EuphoriaBehaviorDirector
extends RefCounted

enum HitZone { NONE, HEAD, NECK, CHEST, STOMACH, PELVIS, LEFT_ARM, RIGHT_ARM, LEFT_LEG, RIGHT_LEG }

var body
var pose_rig: PoseTargetRig
var balance: BalanceController
var _exclude: Array[RID] = []

var conscious := true
var last_zone := HitZone.NONE
var last_injury_state := 0
var trauma := 0.0
var in_fetal_tuck := false
var hit_reaction_timer := 0.0

var wound_bone_idx := -1
var wound_local_pos := Vector3.ZERO
var wound_clutch_timer := 0.0
var wound_clutch_arms := [false, false]

var active_hand_targets := [Vector3.ZERO, Vector3.ZERO]
var active_hand_weights := [0.0, 0.0]
var active_wound_world := Vector3.INF
var active_brace_points := []   # Array of Vector3 for debug overlay & tests
var hand_world_overrides := {}  # hand_idx -> world spring dict on live palm contact

var _arm_weak_timer := [0.0, 0.0]
var _leg_weak_timer := [0.0, 0.0]
var _elbow_soft_timer := [0.0, 0.0]
var _was_bracing := [false, false]
var _hand_pin_timer := [0.0, 0.0]
var _hand_pin_pos := [Vector3.ZERO, Vector3.ZERO]
var _second_clutch_delay := 0.0
var _second_clutch_side := -1
var _gaze_timer := 0.0
var _gaze_target := Vector3.INF
var _writhe_phase := 0.0
var _spine_soft_timer := 0.0

var _clutch_filters := []
var _brace_filters := []

var _i_pelvis := -1
var _i_chest := -1
var _i_head := -1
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
var _soft_spine_idxs := PackedInt32Array()
var _ray_query: PhysicsRayQueryParameters3D


func _init(ragdoll_body, rig: PoseTargetRig, bal: BalanceController, extra_exclude: Array[RID] = []) -> void:
	body = ragdoll_body
	pose_rig = rig
	balance = bal
	_exclude = extra_exclude.duplicate()
	for b: PhysicalBone3D in body.bodies:
		_exclude.append(b.get_rid())

	_i_pelvis = body.names.find("pelvis")
	_i_chest = body.names.find("spine_05")
	_i_head = body.names.find("head")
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
	for sn in ["spine_03", "spine_04", "spine_05"]:
		var si: int = body.names.find(sn)
		if si >= 0:
			_soft_spine_idxs.append(si)
	_ray_query = PhysicsRayQueryParameters3D.new()
	_ray_query.collision_mask = 1
	_ray_query.exclude = _exclude

	for _s in 2:
		_clutch_filters.append(SecondOrderDynamics.Vec3.new(4.2, 0.78, 0.25, Vector3.ZERO))
		_brace_filters.append(SecondOrderDynamics.Vec3.new(5.0, 0.80, 0.20, Vector3.ZERO))


func reset() -> void:
	conscious = true
	last_zone = HitZone.NONE
	last_injury_state = 0
	trauma = 0.0
	in_fetal_tuck = false
	hit_reaction_timer = 0.0
	wound_bone_idx = -1
	wound_local_pos = Vector3.ZERO
	wound_clutch_timer = 0.0
	wound_clutch_arms = [false, false]
	active_hand_targets = [Vector3.ZERO, Vector3.ZERO]
	active_hand_weights = [0.0, 0.0]
	active_wound_world = Vector3.INF
	active_brace_points.clear()
	hand_world_overrides.clear()
	_arm_weak_timer = [0.0, 0.0]
	_leg_weak_timer = [0.0, 0.0]
	_elbow_soft_timer = [0.0, 0.0]
	_was_bracing = [false, false]
	_hand_pin_timer = [0.0, 0.0]
	_second_clutch_delay = 0.0
	_second_clutch_side = -1
	_gaze_timer = 0.0
	_gaze_target = Vector3.INF
	_writhe_phase = 0.0
	_spine_soft_timer = 0.0
	if _i_hand_l >= 0:
		body.set_body_friction(_i_hand_l, -1.0)
	if _i_hand_r >= 0:
		body.set_body_friction(_i_hand_r, -1.0)
	balance.leg_health = [1.0, 1.0]
	body.reset_bone_multipliers()
	pose_rig.reset()


## Classifies a body index into an anatomical hit zone.
func classify_zone(bone_idx: int) -> int:
	if bone_idx < 0 or bone_idx >= body.names.size():
		return HitZone.CHEST
	var n: String = body.names[bone_idx]
	if n == "head":
		return HitZone.HEAD
	if n.begins_with("neck"):
		return HitZone.NECK
	if n in ["spine_03", "spine_04", "spine_05"]:
		return HitZone.CHEST
	if n in ["spine_01", "spine_02"]:
		return HitZone.STOMACH
	if n == "pelvis":
		return HitZone.PELVIS
	if n in ["clavicle_l", "upperarm_l", "lowerarm_l", "hand_l"]:
		return HitZone.LEFT_ARM
	if n in ["clavicle_r", "upperarm_r", "lowerarm_r", "hand_r"]:
		return HitZone.RIGHT_ARM
	if n in ["thigh_l", "calf_l", "foot_l"]:
		return HitZone.LEFT_LEG
	if n in ["thigh_r", "calf_r", "foot_r"]:
		return HitZone.RIGHT_LEG
	return HitZone.CHEST


## Processes a localized hit or gunshot, applying physical recoil and returning:
## `{zone, action ("hit_reaction"|"stagger"|"ragdoll"), injury_state}`
func on_hit(bone_idx: int, world_point: Vector3, impulse: Vector3, is_gunshot := true) -> Dictionary:
	var zone := classify_zone(bone_idx)
	last_zone = zone
	var imp_mag := impulse.length()
	var hit_pos: Vector3 = world_point if world_point.is_finite() else body.body_transform(maxi(bone_idx, 0)).origin
	body.apply_hit_impulse(bone_idx, impulse, hit_pos, 0.22 if is_gunshot else 0.28)

	var dir := impulse.normalized() if imp_mag > 1e-4 else Vector3.BACK
	var axes := pose_rig._torso_axes()
	var char_left: Vector3 = axes[0]
	var char_up: Vector3 = axes[1]
	var chest_pos: Vector3 = body.bone_world(_i_chest).origin if _i_chest >= 0 else hit_pos
	var lever := hit_pos - chest_pos
	var side_bias := clampf(lever.dot(char_left) * 2.2, -1.0, 1.0)

	# Bounded spine whip wave combining pitch/roll knockback + off-center axial Y-axis torso twist!
	var torque_vec := Vector3.UP.cross(dir)
	var axial_twist := clampf(lever.cross(dir).dot(char_up) * 2.8, -0.85, 0.85)
	var whip_vec := torque_vec + char_up * axial_twist
	if whip_vec.length_squared() > 1e-4:
		var whip_scale := clampf(imp_mag / 105.0, 0.28, 1.25)
		pose_rig.inject_spine_impulse(bone_idx, whip_vec.normalized() * whip_scale)

	# Cumulative trauma budget across rapid multi-shots.
	trauma = clampf(trauma + clampf(imp_mag / 250.0, 0.15, 0.45) + (0.50 if zone == HitZone.NECK else 0.0), 0.0, 1.6)
	_gaze_timer = 0.80
	_gaze_target = hit_pos

	var action := "stagger"
	var injury_state := 0

	match zone:
		HitZone.HEAD:
			conscious = false
			body.nbp_tone_scale = 0.0
			body.bone_strength_mult.fill(0.05)
			action = "ragdoll"
			injury_state = 5  # LIMP
			wound_clutch_timer = 0.0
			wound_clutch_arms = [false, false]
		HitZone.CHEST, HitZone.STOMACH, HitZone.NECK:
			_setup_wound_clutch(bone_idx, hit_pos)
			var imp_frac := clampf(imp_mag / 130.0, 0.0, 1.0)
			var curl_pitch := lerpf(0.24, 0.44, imp_frac) if zone != HitZone.STOMACH else lerpf(0.32, 0.52, imp_frac)
			pose_rig.set_spine_curl_angles(curl_pitch, -side_bias * 0.16, clampf(axial_twist * 0.38, -0.32, 0.32))
			injury_state = 4  # BODY_FRONT
			if imp_mag >= 145.0 or zone == HitZone.NECK or trauma >= 1.15:
				action = "ragdoll"
				balance.balance_energy = minf(balance.balance_energy, 0.22)
			else:
				action = "stagger"
				balance.balance_energy = maxf(0.28, balance.balance_energy - clampf(imp_mag / 180.0, 0.2, 0.7))
		HitZone.PELVIS:
			_setup_wound_clutch(bone_idx, hit_pos)
			pose_rig.set_spine_curl_angles(0.36, -side_bias * 0.14, clampf(axial_twist * 0.25, -0.22, 0.22))
			action = "ragdoll" if (imp_mag >= 150.0 or trauma >= 1.15) else "stagger"
			injury_state = 6
			balance.balance_energy = maxf(0.2, balance.balance_energy - 0.55)
		HitZone.LEFT_LEG, HitZone.RIGHT_LEG:
			var side := 0 if zone == HitZone.LEFT_LEG else 1
			_leg_weak_timer[side] = 3.2
			balance.leg_health[side] = 0.25
			_apply_leg_weakness(side, 0.28)
			# Always target the anatomically reachable upper thigh, never the calf/ankle.
			var thigh_idx := _i_thigh_l if side == 0 else _i_thigh_r
			var thigh_pt: Vector3 = body.bone_world(thigh_idx).origin if thigh_idx >= 0 else hit_pos
			_setup_wound_clutch(thigh_idx, thigh_pt, side)
			pose_rig.set_spine_curl_angles(0.22, -0.14 if side == 0 else 0.14, clampf(axial_twist * 0.25, -0.22, 0.22))
			action = "ragdoll" if (imp_mag >= 165.0 or trauma >= 1.15) else "stagger"
			balance.balance_energy = minf(balance.balance_energy, 0.52)
		HitZone.LEFT_ARM, HitZone.RIGHT_ARM:
			var side := 0 if zone == HitZone.LEFT_ARM else 1
			_arm_weak_timer[side] = 1.8
			_apply_arm_weakness(side, 0.15)
			var shoulder_idx := _i_uarm_l if side == 0 else _i_uarm_r
			if shoulder_idx >= 0:
				_setup_wound_clutch(shoulder_idx, body.bone_world(shoulder_idx).origin, 1 - side)
			pose_rig.set_spine_curl_angles(0.10, -side_bias * 0.12, clampf(axial_twist * 0.40, -0.30, 0.30))
			if imp_mag < 65.0 and trauma < 0.85:
				action = "hit_reaction"
				hit_reaction_timer = 0.85
				_spine_soft_timer = 0.75
				for si in _soft_spine_idxs:
					body.bone_strength_mult[si] = 0.35
			else:
				action = "ragdoll" if trauma >= 1.15 else "stagger"
				balance.balance_energy = maxf(0.42, balance.balance_energy - 0.32)

	if trauma >= 1.45 and zone != HitZone.HEAD:
		conscious = false
		action = "ragdoll"
		injury_state = 5
	last_injury_state = injury_state
	return {"zone": zone, "action": action, "injury_state": injury_state}


func _setup_wound_clutch(bone_idx: int, world_point: Vector3, force_side := -1) -> void:
	if bone_idx < 0 or bone_idx >= body.bodies.size():
		return
	wound_bone_idx = bone_idx
	var bxf: Transform3D = body.bone_world(bone_idx)
	var axes := pose_rig._torso_axes()
	var char_left: Vector3 = axes[0]
	var char_fwd: Vector3 = axes[2]

	# Project back-of-torso hits onto the accessible front/side ribcage so arms never reach through the torso.
	var target_world := world_point
	var offset_from_bone := world_point - bxf.origin
	if offset_from_bone.dot(char_fwd) < -0.02 and body.limb[bone_idx] <= 1:
		var side_sign := 1.0 if offset_from_bone.dot(char_left) >= 0.0 else -1.0
		target_world = bxf.origin + char_fwd * 0.13 + char_left * (side_sign * 0.11)
	else:
		target_world = bxf.origin + offset_from_bone.limit_length(0.14) + char_fwd * 0.05

	wound_local_pos = (bxf.affine_inverse() * target_world).limit_length(0.18)
	wound_clutch_timer = 2.8
	_second_clutch_delay = 0.0
	_second_clutch_side = -1

	# Default to non-symmetric SINGLE-HAND clutching (nearest arm); other arm stays free to windmill/brace!
	if force_side == 0 or force_side == 1:
		wound_clutch_arms = [force_side == 0, force_side == 1]
	else:
		var hl: Vector3 = body.bone_world(_i_hand_l).origin if _i_hand_l >= 0 else target_world
		var hr: Vector3 = body.bone_world(_i_hand_r).origin if _i_hand_r >= 0 else target_world
		var primary := 0 if hl.distance_to(target_world) <= hr.distance_to(target_world) else 1
		wound_clutch_arms = [primary == 0, primary == 1]
		# For heavy torso hits, bring the second hand in after a staggered 0.32s delay with asymmetric offset.
		if body.limb[bone_idx] <= 1 and trauma >= 0.45:
			_second_clutch_side = 1 - primary
			_second_clutch_delay = 0.32

	for s in 2:
		if wound_clutch_arms[s]:
			var hi := _i_hand_l if s == 0 else _i_hand_r
			var h_pos: Vector3 = body.bone_world(hi).origin if hi >= 0 else target_world
			(_clutch_filters[s] as SecondOrderDynamics.Vec3).reset(h_pos)


func _apply_arm_weakness(side: int, mult: float) -> void:
	var idxs := [_i_uarm_l, _i_larm_l, _i_hand_l] if side == 0 else [_i_uarm_r, _i_larm_r, _i_hand_r]
	for idx in idxs:
		if idx >= 0:
			body.bone_strength_mult[idx] = mult


func _apply_leg_weakness(side: int, mult: float) -> void:
	var idxs := [_i_thigh_l, _i_calf_l, _i_foot_l] if side == 0 else [_i_thigh_r, _i_calf_r, _i_foot_r]
	for idx in idxs:
		if idx >= 0:
			body.bone_strength_mult[idx] = mult


## Updates timers and applies fetal stair-tuck, contact-aware fall-brace, asymmetric wound-clutch,
## head gaze, and subtle conscious ground writhing into `targets`.
func update(dt: float, mode: int, space: PhysicsDirectSpaceState3D, targets: Array,
		com_vel: Vector3, time_to_impact: float, speed_cm: float,
		macro_slope_deg := 0.0, ground_relax := 0.0) -> void:
	active_brace_points.clear()
	hand_world_overrides.clear()
	active_hand_targets = [Vector3.ZERO, Vector3.ZERO]
	active_hand_weights = [0.0, 0.0]
	active_wound_world = Vector3.INF
	in_fetal_tuck = false

	if not conscious:
		pose_rig.apply_spine_wave(targets, dt, 0.08)
		_was_bracing = [false, false]
		return

	# Decay localized weakness timers cleanly.
	hit_reaction_timer = maxf(0.0, hit_reaction_timer - dt)
	if _spine_soft_timer > 0.0:
		_spine_soft_timer = maxf(0.0, _spine_soft_timer - dt)
		var sw := lerpf(1.0, 0.35, clampf(_spine_soft_timer / 0.75, 0.0, 1.0))
		for si in _soft_spine_idxs:
			body.bone_strength_mult[si] = sw

	for s in 2:
		if _arm_weak_timer[s] > 0.0:
			_arm_weak_timer[s] = maxf(0.0, _arm_weak_timer[s] - dt)
			_apply_arm_weakness(s, lerpf(1.0, 0.15, clampf(_arm_weak_timer[s] / 1.2, 0.0, 1.0)))
		if _elbow_soft_timer[s] > 0.0:
			_elbow_soft_timer[s] = maxf(0.0, _elbow_soft_timer[s] - dt)
			var lidx := _i_larm_l if s == 0 else _i_larm_r
			if lidx >= 0 and _arm_weak_timer[s] <= 0.0:
				body.bone_strength_mult[lidx] = 0.50 if _elbow_soft_timer[s] > 0.0 else 1.0
		if _leg_weak_timer[s] > 0.0:
			_leg_weak_timer[s] = maxf(0.0, _leg_weak_timer[s] - dt)
			if _leg_weak_timer[s] <= 0.0:
				_apply_leg_weakness(s, 1.0)
				balance.leg_health[s] = 1.0
		if _hand_pin_timer[s] > 0.0:
			_hand_pin_timer[s] = maxf(0.0, _hand_pin_timer[s] - dt)
			var hi := _i_hand_l if s == 0 else _i_hand_r
			if hi >= 0:
				if _hand_pin_timer[s] > 0.0:
					var hxf: Transform3D = body.bone_world(hi)
					hxf.origin = _hand_pin_pos[s]
					hand_world_overrides[hi] = {"xf": hxf, "lin_s": 3.0, "ang_s": 0.0, "ratio": 1.2}
				else:
					body.set_body_friction(hi, -1.0)

	# Staggered second-hand wound clutch activation.
	if _second_clutch_side >= 0 and wound_clutch_timer > 0.0:
		_second_clutch_delay -= dt
		if _second_clutch_delay <= 0.0:
			var sc := _second_clutch_side
			_second_clutch_side = -1
			if not _was_bracing[sc] and _arm_weak_timer[sc] <= 0.0:
				wound_clutch_arms[sc] = true
				var hi := _i_hand_l if sc == 0 else _i_hand_r
				var h_pos: Vector3 = body.bone_world(hi).origin if hi >= 0 else body.bone_world(_i_chest).origin
				(_clutch_filters[sc] as SecondOrderDynamics.Vec3).reset(h_pos)

	if wound_clutch_timer > 0.0:
		wound_clutch_timer = maxf(0.0, wound_clutch_timer - dt)
		if wound_clutch_timer <= 0.0:
			wound_clutch_arms = [false, false]
			_second_clutch_side = -1
			pose_rig.set_spine_curl_angles(0.0, 0.0, 0.0)
	if _gaze_timer > 0.0:
		_gaze_timer = maxf(0.0, _gaze_timer - dt)

	# Release voluntary spine hunch when collapsing or resting on ground; subtle writhing while wounded.
	if mode == 2 and balance.collapsing:
		pose_rig.set_spine_curl_angles(pose_rig._spine_curl_pitch * (1.0 - balance.collapse_alpha), pose_rig._spine_curl_side * (1.0 - balance.collapse_alpha), 0.0)
	elif mode == 3 and speed_cm < 45.0 and trauma > 0.18 and ground_relax < 0.85:
		_writhe_phase += dt * 3.8
		var wr := sin(_writhe_phase) * 0.11 * (1.0 - ground_relax)
		pose_rig.set_spine_curl_angles(0.08 * (1.0 - ground_relax) + wr, cos(_writhe_phase * 0.7) * 0.06 * (1.0 - ground_relax), 0.0)

	# Detect inverted or high-spin stair/slope tumble -> compact defensive fetal roll ball!
	# Keep tuck active down to 25 cm/s while inverted on a steep slope so stairs never stall in an L-hook.
	var axes := pose_rig._torso_axes()
	var char_up: Vector3 = axes[1]
	var ang_spd: float = body.state(_i_chest).angular_velocity.length() if _i_chest >= 0 else 0.0
	var inverted_slope := char_up.y < -0.22 and macro_slope_deg >= 18.0 and speed_cm > 25.0
	if mode == 3 and (inverted_slope or (speed_cm > 65.0 and (char_up.y < -0.18 or (macro_slope_deg >= 18.0 and (ang_spd > 2.8 or char_up.y < 0.15))))):
		in_fetal_tuck = true
		pose_rig.set_spine_curl_angles(0.46, 0.0, 0.0)
		pose_rig.apply_spine_wave(targets, dt, 0.90)
		_apply_fetal_roll_tuck(dt, targets, axes)
		return

	# During HIT_REACTION wound-clutch fade-out (e.g. post-stagger recovery), soften clutching arm
	# world springs so PhysicalAnimation doesn't fight the clutch while blending back to idle.
	if mode == 1 and wound_clutch_timer > 0.0:
		var fade_h := clampf(wound_clutch_timer / 0.85, 0.0, 1.0)
		for s in 2:
			if wound_clutch_arms[s] and _arm_weak_timer[s] <= 0.0:
				_apply_arm_weakness(s, lerpf(1.0, 0.25, fade_h))

	# Bounded rig-space spine propagation wave.
	var wave_w := (0.85 if mode != 2 else 0.70) * lerpf(1.0, 0.15, ground_relax)
	pose_rig.apply_spine_wave(targets, dt, wave_w)

	# Mode 1 = HIT_REACTION, Mode 2 = STAGGER, Mode 3 = RAGDOLL.
	var want_brace := false
	if mode == 3:
		want_brace = speed_cm > 45.0 and (time_to_impact < 0.65 or speed_cm > 130.0)
	elif mode == 2:
		want_brace = balance.collapsing or balance._stepped_into_void or balance._air_time > 0.05 or balance.tilt_rad > 0.62 or (com_vel.y < -120.0 and time_to_impact < 0.38)
	var imminent_impact := want_brace and (time_to_impact < 0.35 or speed_cm > 160.0)

	# 1. Geometry-aware & Contact-aware Fall-Brace / Wall-Slap / Face-Up Head Shield Arm IK.
	var braced_arm := [false, false]
	if want_brace and _i_chest >= 0:
		braced_arm = _update_fall_brace(dt, mode, space, targets, com_vel, time_to_impact, speed_cm, imminent_impact)
	else:
		_was_bracing = [false, false]

	# 2. Non-Symmetric Anatomical Wound-Clutch IK with palm alignment.
	if wound_clutch_timer > 0.0 and wound_bone_idx >= 0 and ground_relax < 0.75:
		_update_wound_clutch(dt, targets, braced_arm, imminent_impact, ground_relax)

	# 3. Procedural Head Gaze (look at wound) or chin-tuck during fast tumbles.
	if mode == 3 and speed_cm > 110.0:
		var tuck := clampf((speed_cm - 100.0) / 180.0, 0.30, 1.0)
		pose_rig.apply_head_behavior(targets, tuck, 0.0)
	elif _gaze_timer > 0.0 and _gaze_target.is_finite() and ground_relax < 0.5:
		pose_rig.apply_head_behavior(targets, 0.0, 0.0, _gaze_target, clampf(_gaze_timer / 0.5, 0.0, 1.0) * 0.75)


func _apply_fetal_roll_tuck(dt: float, targets: Array, axes: Array[Vector3]) -> void:
	var char_left: Vector3 = axes[0]
	var char_up: Vector3 = axes[1]
	var char_fwd: Vector3 = axes[2]
	var chest_pos: Vector3 = body.bone_world(_i_chest).origin
	var head_pos: Vector3 = body.bone_world(_i_head).origin if _i_head >= 0 else (chest_pos + char_up * 0.22)

	for s in 2:
		if _arm_weak_timer[s] > 0.0:
			continue
		var side_sign := 1.0 if s == 0 else -1.0
		var clav_pos: Vector3 = body.bone_world(_i_clav_l if s == 0 else _i_clav_r).origin
		var hi := _i_hand_l if s == 0 else _i_hand_r
		var live_hand: Vector3 = body.bone_world(hi).origin if hi >= 0 else clav_pos
		# Pull forearms snugly across temples/upper chest (prevents arms jamming on stairs!).
		var raw_t := head_pos + char_fwd * 0.14 + char_left * (side_sign * 0.11) - char_up * 0.05
		var pole := clav_pos + char_fwd * 0.26 + char_left * (side_sign * 0.16) - char_up * 0.20
		if not _was_bracing[s]:
			(_brace_filters[s] as SecondOrderDynamics.Vec3).reset(live_hand)
			_was_bracing[s] = true
		var smooth_t: Vector3 = (_brace_filters[s] as SecondOrderDynamics.Vec3).step(dt, raw_t)
		pose_rig.solve_arm_ik(targets, s, smooth_t, pole, 0.85, -char_fwd)
		active_hand_targets[s] = smooth_t
		active_hand_weights[s] = 0.85
		active_brace_points.append(smooth_t)

	# Flex BOTH hips (thigh_l/r) AND knees (calf_l/r) snugly toward chest via 2-bone leg IK
	# so the legs form a compact rolling cannonball instead of an inverted L-hook on stairs!
	var pelvis_pos: Vector3 = body.bone_world(_i_pelvis).origin if _i_pelvis >= 0 else chest_pos
	for s in 2:
		var side_sign := 1.0 if s == 0 else -1.0
		var tucked_foot := pelvis_pos + char_fwd * 0.22 + char_left * (side_sign * 0.16) - char_up * 0.16
		var knee_pole := pelvis_pos + char_fwd * 0.58 + char_left * (side_sign * 0.20) + char_up * 0.26
		pose_rig.solve_leg_ik(targets, s, tucked_foot, knee_pole, 0.82, Vector3.ZERO)

	pose_rig.apply_head_behavior(targets, 1.0, 0.0)


func _update_wound_clutch(dt: float, targets: Array, braced_arm: Array, imminent_impact: bool, ground_relax := 0.0) -> void:
	var wxf: Transform3D = body.bone_world(wound_bone_idx)
	active_wound_world = wxf * wound_local_pos
	var axes := pose_rig._torso_axes()
	var char_left: Vector3 = axes[0]
	var char_up: Vector3 = axes[1]
	var char_fwd: Vector3 = axes[2]

	var fade := clampf(wound_clutch_timer / 0.6, 0.0, 1.0) * clampf(1.0 - ground_relax * 1.4, 0.0, 1.0)
	if fade <= 0.02:
		return
	var both_active: bool = wound_clutch_arms[0] and wound_clutch_arms[1]
	for s in 2:
		if not wound_clutch_arms[s] or _arm_weak_timer[s] > 0.0:
			continue
		if braced_arm[s] and imminent_impact:
			continue
		var side_sign := 1.0 if s == 0 else -1.0
		var clav_pos: Vector3 = body.bone_world(_i_clav_l if s == 0 else _i_clav_r).origin
		# Skip clutching unreachable distant targets (e.g. thigh while standing fully straight).
		if clav_pos.distance_to(active_wound_world) > 0.64:
			continue
		# Asymmetric offset when both hands are involved so hands never overlap in a symmetric praying pose.
		var lat_off := side_sign * (0.08 if both_active else 0.02)
		var vert_off := (-0.06 if s == 1 else 0.02) if both_active else 0.0
		var raw_t := active_wound_world + char_left * lat_off + char_up * vert_off + char_fwd * 0.03
		var smooth_t: Vector3 = (_clutch_filters[s] as SecondOrderDynamics.Vec3).step(dt, raw_t)
		var pole: Vector3 = clav_pos - char_fwd * 0.25 + char_left * (side_sign * 0.42) - char_up * 0.30
		var w := 0.90 * fade * (0.35 if braced_arm[s] else 1.0)
		var palm_n := (wxf.origin - smooth_t)
		palm_n = palm_n.normalized() if palm_n.length_squared() > 1e-4 else -char_fwd
		pose_rig.solve_arm_ik(targets, s, smooth_t, pole, w, palm_n)
		active_hand_targets[s] = smooth_t
		active_hand_weights[s] = w


func _update_fall_brace(dt: float, mode: int, space: PhysicsDirectSpaceState3D, targets: Array,
		com_vel: Vector3, time_to_impact: float, speed_cm: float, imminent_impact: bool) -> Array:
	var braced := [false, false]
	var speed_fade := 1.0 if mode != 3 else clampf((speed_cm - 42.0) / 55.0, 0.0, 1.0)
	if speed_fade <= 0.01:
		_was_bracing = [false, false]
		return braced
	var vel_mps := com_vel * 0.01
	var dir_blend := (vel_mps.normalized() * 0.62 + Vector3.DOWN * 0.78) if vel_mps.length() > 0.35 else Vector3.DOWN
	dir_blend = dir_blend.normalized()

	var chest_pos: Vector3 = body.bone_world(_i_chest).origin
	var head_pos: Vector3 = body.bone_world(_i_head).origin if _i_head >= 0 else (chest_pos + Vector3.UP * 0.22)
	var axes := pose_rig._torso_axes()
	var char_left: Vector3 = axes[0]
	var char_up: Vector3 = axes[1]
	var char_fwd: Vector3 = axes[2]

	# Probe chest and shoulders along fall trajectory AND forward toward nearby walls/railings!
	var probe_origins := [chest_pos]
	if _i_uarm_l >= 0:
		probe_origins.append(body.bone_world(_i_uarm_l).origin)
	if _i_uarm_r >= 0:
		probe_origins.append(body.bone_world(_i_uarm_r).origin)

	var best_hit := {}
	var best_dist := INF
	for o: Vector3 in probe_origins:
		for probe_dir: Vector3 in [dir_blend, char_fwd]:
			var probe_len := 1.25 if probe_dir == dir_blend else 0.85
			_ray_query.from = o
			_ray_query.to = o + probe_dir * probe_len
			var h := space.intersect_ray(_ray_query)
			if h:
				var d := o.distance_to(h["position"])
				if d < best_dist:
					best_dist = d
					best_hit = h

	if best_hit.is_empty() and time_to_impact > 0.65:
		_was_bracing = [false, false]
		return braced

	var hit_pos: Vector3 = best_hit.get("position", chest_pos + dir_blend * 0.75)
	var hit_n: Vector3 = best_hit.get("normal", Vector3.UP)
	var to_hit_dir := (hit_pos - chest_pos).normalized() if hit_pos.distance_to(chest_pos) > 0.02 else dir_blend
	var front_dot := to_hit_dir.dot(char_fwd)
	var face_up_fall := front_dot <= -0.15

	var lateral := char_left - hit_n * char_left.dot(hit_n)
	lateral = lateral.normalized() if lateral.length_squared() > 1e-4 else char_left
	var fwd_slide := Vector3(vel_mps.x, 0.0, vel_mps.z)
	fwd_slide = (fwd_slide - hit_n * fwd_slide.dot(hit_n)).limit_length(0.28)
	var urg := clampf(1.0 - (best_dist - 0.15) / 1.05, 0.45, 1.0) if not best_hit.is_empty() else clampf(1.0 - time_to_impact / 0.65, 0.40, 0.90)

	for s in 2:
		if _arm_weak_timer[s] > 0.0:
			_was_bracing[s] = false
			continue
		if wound_clutch_arms[s] and not imminent_impact:
			_was_bracing[s] = false
			continue
		var side_sign := 1.0 if s == 0 else -1.0
		var clav_pos: Vector3 = body.bone_world(_i_clav_l if s == 0 else _i_clav_r).origin
		var hi := _i_hand_l if s == 0 else _i_hand_r
		var live_hand: Vector3 = body.bone_world(hi).origin if hi >= 0 else clav_pos

		var raw_target: Vector3
		var pole: Vector3
		var palm_n: Vector3
		var w: float

		if face_up_fall:
			# Already nearly flat on back at low speed: NEVER project arms straight into the sky!
			if char_fwd.y > 0.65 and speed_cm < 140.0:
				_was_bracing[s] = false
				continue
			# Tumbling backward at speed: tuck hands snug to temples/clavicles with elbows down & out.
			var asym_y := -0.02 if s == 0 else -0.09
			raw_target = head_pos + char_fwd * 0.09 + char_left * (side_sign * 0.14) + char_up * asym_y
			pole = clav_pos + char_fwd * 0.12 + char_left * (side_sign * 0.30) - char_up * 0.16
			palm_n = -char_fwd
			w = clampf(0.84 * urg, 0.42, 0.88) * speed_fade
		else:
			# Face-down or wall/railing impact: plant palms flat onto approaching stair/floor/wall!
			var raw_brace := hit_pos + lateral * (side_sign * 0.24) + fwd_slide * 0.30 + hit_n * 0.04
			_ray_query.from = raw_brace - to_hit_dir * 0.38
			_ray_query.to = raw_brace + to_hit_dir * 0.38
			var hh := space.intersect_ray(_ray_query)
			if hh:
				raw_brace = (hh["position"] as Vector3) + (hh["normal"] as Vector3) * 0.04
				hit_n = hh["normal"]
			var from_clav := raw_brace - clav_pos
			if from_clav.length() > 0.68:
				raw_brace = clav_pos + from_clav.normalized() * 0.68
			raw_target = raw_brace
			pole = clav_pos - char_fwd * 0.34 + char_left * (side_sign * 0.34) - char_up * 0.22
			palm_n = -hit_n
			w = clampf(0.94 * urg, 0.55, 0.96) * speed_fade

		if not _was_bracing[s]:
			(_brace_filters[s] as SecondOrderDynamics.Vec3).reset(live_hand)
			_was_bracing[s] = true

		var smooth_target: Vector3 = (_brace_filters[s] as SecondOrderDynamics.Vec3).step(dt, raw_target)
		pose_rig.solve_arm_ik(targets, s, smooth_target, pole, w, palm_n)

		braced[s] = true
		active_hand_targets[s] = smooth_target
		active_hand_weights[s] = w
		active_brace_points.append(smooth_target)

		# Live physics contact weight-bearing: brief palm friction grip + soft pin + elbow yield on real touch!
		if not face_up_fall and hi >= 0:
			var touching: bool = body.state(hi).get_contact_count() > 0 or live_hand.distance_to(smooth_target) < 0.14
			if touching and speed_cm > 100.0 and _hand_pin_timer[s] <= 0.0:
				_hand_pin_timer[s] = 0.14
				_hand_pin_pos[s] = live_hand
				body.set_body_friction(hi, 1.45)
				_elbow_soft_timer[s] = 0.24
				var lidx := _i_larm_l if s == 0 else _i_larm_r
				if lidx >= 0:
					body.bone_strength_mult[lidx] = 0.50

	if face_up_fall:
		pose_rig.apply_head_behavior(targets, 0.9 * speed_fade, 0.0)
	else:
		# Look toward the approaching stair/floor/wall surface!
		pose_rig.apply_head_behavior(targets, 0.0, 0.0, hit_pos, 0.55 * speed_fade)

	return braced
