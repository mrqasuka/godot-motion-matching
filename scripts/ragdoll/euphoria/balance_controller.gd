# Active balance & procedural stumble-stepping controller (Euphoria STAGGER mode).
# Tracks Center of Mass, Capture Point, per-foot ground contacts, balance energy, and drives:
#   - Soft pelvis Y-only buoyancy + pelvis/chest upright world springs (leaving X/Z momentum physical)
#   - Alternating ground/stair-raycasted footstep IK into the leg joint motors
#   - Second-order arm windmilling counterbalance
#   - Smooth gradual collapse into RAGDOLL when balance is lost or void/trip occurs
class_name BalanceController
extends RefCounted

const GRAVITY := 9.8
const COLLAPSE_RAMP_TIME := 0.22
const MAX_STAGGER_TIME := 3.0
const MAX_STUMBLE_STEPS := 8
const TILT_COLLAPSE_RAD := 1.08        # ~62 deg
const TILT_COLLAPSE_HOLD := 0.12       # sustained tilt before collapsing
const TILT_DRAIN_RAD := 0.56           # ~32 deg
const RECOVER_SPEED_XZ := 0.62         # m/s
const RECOVER_TILT_RAD := 0.48         # ~27.5 deg (seed-independent clearance above NBP crouch)
const RECOVER_HOLD_TIME := 0.24

var body
var pose_rig: PoseTargetRig
var _exclude: Array[RID] = []

var com := Vector3.ZERO
var com_vel := Vector3.ZERO
var capture_point := Vector3.ZERO
var support_center := Vector3.ZERO
var tilt_rad := 0.0
var balance_energy := 1.0
var leg_health := [1.0, 1.0]           # 0..1 per leg (reduced by leg gunshots)
var stumble_steps := 0
var stagger_time := 0.0
var recovered := false
var collapsed := false
var collapsing := false
var collapse_alpha := 0.0

var foot_grounded := [true, true]
var foot_ground_y := [0.0, 0.0]
var foot_ground_normal := [Vector3.UP, Vector3.UP]
var foot_targets := [Vector3.ZERO, Vector3.ZERO]
var hand_targets := [Vector3.ZERO, Vector3.ZERO]

var _i_pelvis := -1
var _i_chest := -1
var _i_clav_l := -1
var _i_clav_r := -1
var _i_foot_l := -1
var _i_foot_r := -1
var _i_thigh_l := -1
var _i_thigh_r := -1
var _i_hand_l := -1
var _i_hand_r := -1

var _pelvis_up_local := Vector3.UP
var _pelvis_fwd_local := Vector3.BACK
var _chest_up_local := Vector3.UP
var _chest_fwd_local := Vector3.BACK
var _rest_pelvis_height := 0.92
var _last_pelvis_fwd := Vector3.BACK

var _prev_com := Vector3.ZERO
var _air_time := 0.0
var _over_tilt_time := 0.0
var _recover_timer := 0.0
var _swing_leg := -1                   # -1 stance, 0 left, 1 right
var _last_swing_leg := 1
var _step_phase := 0.0
var _step_duration := 0.26
var _step_cooldown := 0.0
var _step_start := Vector3.ZERO
var _step_target := Vector3.ZERO
var _step_arc_h := 0.14
var _stance_target := [Vector3.ZERO, Vector3.ZERO]
var _stepped_into_void := false

var _foot_filters := []
var _hand_filters := []
var _upright_filter: SecondOrderDynamics.Vec3
var _fwd_frame := -1
var _last_arm_energy := [-1.0, -1.0]
var _ray_query: PhysicsRayQueryParameters3D


func _init(ragdoll_body, rig: PoseTargetRig, extra_exclude: Array[RID] = []) -> void:
	body = ragdoll_body
	pose_rig = rig
	_exclude = extra_exclude.duplicate()
	for b: PhysicalBone3D in body.bodies:
		_exclude.append(b.get_rid())

	_i_pelvis = body.names.find("pelvis")
	_i_chest = body.names.find("spine_05")
	_i_clav_l = body.names.find("clavicle_l")
	_i_clav_r = body.names.find("clavicle_r")
	_i_foot_l = body.names.find("foot_l")
	_i_foot_r = body.names.find("foot_r")
	_i_thigh_l = body.names.find("thigh_l")
	_i_thigh_r = body.names.find("thigh_r")
	_i_hand_l = body.names.find("hand_l")
	_i_hand_r = body.names.find("hand_r")

	_compute_rest_axes()
	for _s in 2:
		_foot_filters.append(SecondOrderDynamics.Vec3.new(5.0, 0.85, 0.15, Vector3.ZERO))
		_hand_filters.append(SecondOrderDynamics.Vec3.new(2.4, 0.45, 0.8, Vector3.ZERO))
	_upright_filter = SecondOrderDynamics.Vec3.new(3.2, 0.8, 0.2, Vector3.UP)
	_ray_query = PhysicsRayQueryParameters3D.new()
	_ray_query.collision_mask = 1
	_ray_query.exclude = _exclude


func _compute_rest_axes() -> void:
	var sk: Skeleton3D = body.skeleton
	var rest_g: Array[Transform3D] = []
	rest_g.resize(sk.get_bone_count())
	for b in sk.get_bone_count():
		var local := Transform3D(sk.get_bone_rest(b).basis, body.offsets[b] if b < body.offsets.size() else sk.get_bone_rest(b).origin)
		var p := sk.get_bone_parent(b)
		rest_g[b] = local if p < 0 else rest_g[p] * local
	var sk_turn := Quaternion(Mannequin.SKELETON_TURN)
	if _i_pelvis >= 0:
		var qp := (sk_turn * rest_g[body.bone_ids[_i_pelvis]].basis.get_rotation_quaternion()).normalized()
		_pelvis_up_local = (qp.inverse() * Vector3.UP).normalized()
		# Character stands facing +Z (Vector3.BACK) with +X as character-left.
		_pelvis_fwd_local = (qp.inverse() * Vector3.BACK).normalized()
		var py := (Mannequin.SKELETON_TURN * rest_g[body.bone_ids[_i_pelvis]].origin).y
		_rest_pelvis_height = clampf(py, 0.78, 1.05)
	if _i_chest >= 0:
		var qc := (sk_turn * rest_g[body.bone_ids[_i_chest]].basis.get_rotation_quaternion()).normalized()
		_chest_up_local = (qc.inverse() * Vector3.UP).normalized()
		_chest_fwd_local = (qc.inverse() * Vector3.BACK).normalized()


## Resets balance state when entering STAGGER (leg_health is managed by EuphoriaBehaviorDirector).
func reset(initial_energy := 1.0) -> void:
	balance_energy = clampf(initial_energy, 0.15, 1.0)
	stumble_steps = 0
	stagger_time = 0.0
	recovered = false
	collapsed = false
	collapsing = false
	collapse_alpha = 0.0
	_air_time = 0.0
	_over_tilt_time = 0.0
	_recover_timer = 0.0
	_swing_leg = -1
	_last_swing_leg = 1
	_step_phase = 0.0
	_step_cooldown = 0.0
	_stepped_into_void = false
	_fwd_frame = -1
	_last_arm_energy = [-1.0, -1.0]

	com = body.center_of_mass()
	_prev_com = com
	com_vel = body.state(_i_pelvis).linear_velocity if _i_pelvis >= 0 else Vector3.ZERO
	_last_pelvis_fwd = _pelvis_fwd_xz()
	var fl: Vector3 = body.bone_world(_i_foot_l).origin
	var fr: Vector3 = body.bone_world(_i_foot_r).origin
	_stance_target = [fl, fr]
	foot_targets = [fl, fr]
	(_foot_filters[0] as SecondOrderDynamics.Vec3).reset(fl)
	(_foot_filters[1] as SecondOrderDynamics.Vec3).reset(fr)
	if _i_hand_l >= 0 and _i_hand_r >= 0:
		var hl: Vector3 = body.bone_world(_i_hand_l).origin
		var hr: Vector3 = body.bone_world(_i_hand_r).origin
		hand_targets = [hl, hr]
		(_hand_filters[0] as SecondOrderDynamics.Vec3).reset(hl)
		(_hand_filters[1] as SecondOrderDynamics.Vec3).reset(hr)
	_upright_filter.reset(Vector3.UP)


## Updates COM, Capture Point, foot grounding, balance energy, step planner, and writes
## leg/arm IK into `targets`. Returns `{world_overrides, leg_strengths, support_factor}`.
func update(dt: float, space: PhysicsDirectSpaceState3D, targets: Array, clutch_arms := [false, false]) -> Dictionary:
	stagger_time += dt
	com = body.center_of_mass()
	var raw_vel := (com - _prev_com) / maxf(dt, 1e-4)
	_prev_com = com
	com_vel = com_vel.lerp(raw_vel, clampf(dt * 18.0, 0.0, 1.0))

	var pelvis_pos: Vector3 = body.bone_world(_i_pelvis).origin
	var chest_pos: Vector3 = body.bone_world(_i_chest).origin
	var torso_up: Vector3 = (chest_pos - pelvis_pos)
	torso_up = torso_up.normalized() if torso_up.length_squared() > 1e-5 else Vector3.UP
	tilt_rad = acos(clampf(torso_up.dot(Vector3.UP), -1.0, 1.0))

	_sense_feet(space)
	var min_ground_y := minf(foot_ground_y[0], foot_ground_y[1])
	var h := maxf(com.y - min_ground_y, 0.55)
	var omega0 := sqrt(GRAVITY / h)
	capture_point = Vector3(com.x + com_vel.x / omega0, min_ground_y, com.z + com_vel.z / omega0)

	_update_energy_and_state(dt)
	var support_factor := _support_factor()
	_update_stepping(dt, space, pelvis_pos, support_factor)
	_apply_ik_targets(dt, targets, pelvis_pos, torso_up, support_factor, clutch_arms)
	var overrides := _build_world_overrides(dt, pelvis_pos, chest_pos, support_factor)
	return {"world_overrides": overrides, "support_factor": support_factor}


func _sense_feet(space: PhysicsDirectSpaceState3D) -> void:
	for s in 2:
		var fi := _i_foot_l if s == 0 else _i_foot_r
		var fpos: Vector3 = body.bone_world(fi).origin
		_ray_query.from = fpos + Vector3.UP * 0.12
		_ray_query.to = fpos - Vector3.UP * 0.24
		var hit := space.intersect_ray(_ray_query)
		if hit:
			foot_grounded[s] = true
			foot_ground_y[s] = (hit["position"] as Vector3).y
			foot_ground_normal[s] = hit["normal"]
		else:
			foot_grounded[s] = false
			foot_ground_y[s] = fpos.y - 0.06
			foot_ground_normal[s] = Vector3.UP

	var fl: Vector3 = body.bone_world(_i_foot_l).origin
	var fr: Vector3 = body.bone_world(_i_foot_r).origin
	if foot_grounded[0] and foot_grounded[1]:
		support_center = (fl + fr) * 0.5
	elif foot_grounded[0]:
		support_center = fl
	elif foot_grounded[1]:
		support_center = fr
	else:
		support_center = body.bone_world(_i_pelvis).origin


func _update_energy_and_state(dt: float) -> void:
	var any_grounded: bool = foot_grounded[0] or foot_grounded[1]
	_air_time = 0.0 if any_grounded else (_air_time + dt)

	var cp_err := Vector2(capture_point.x - support_center.x, capture_point.z - support_center.z).length()
	var speed_xz := Vector2(com_vel.x, com_vel.z).length()
	var min_leg := minf(leg_health[0], leg_health[1])
	# Decouple voluntary wound-clutch spine hunch from balance tilt so chest shots never trap in a limbo bow.
	var eff_tilt := maxf(0.0, tilt_rad - absf(pose_rig._spine_curl_pitch) * 0.75)

	if not collapsing:
		var drain := 0.0
		if cp_err > 0.46:
			drain += (cp_err - 0.46) * 1.15
		if eff_tilt > TILT_DRAIN_RAD:
			drain += (eff_tilt - TILT_DRAIN_RAD) * 1.45
		if _air_time > 0.10:
			drain += 2.5
		if _stepped_into_void:
			drain += 2.8
		if min_leg < 0.6:
			drain += (0.6 - min_leg) * 1.35
		if stumble_steps >= MAX_STUMBLE_STEPS:
			drain += 1.6
		if stagger_time > MAX_STAGGER_TIME:
			drain += 1.6

		if drain > 0.0:
			balance_energy = maxf(0.0, balance_energy - drain * dt)
			_recover_timer = 0.0
		elif any_grounded and speed_xz < RECOVER_SPEED_XZ and eff_tilt < RECOVER_TILT_RAD and min_leg >= 0.75:
			balance_energy = minf(1.0, balance_energy + 0.60 * dt)
			_recover_timer += dt
			if _recover_timer >= RECOVER_HOLD_TIME and stagger_time > 0.35:
				recovered = true
		else:
			_recover_timer = 0.0

		if eff_tilt >= TILT_COLLAPSE_RAD:
			_over_tilt_time += dt
		else:
			_over_tilt_time = maxf(0.0, _over_tilt_time - dt * 2.0)

		if balance_energy <= 0.0 or _over_tilt_time >= TILT_COLLAPSE_HOLD or _air_time >= 0.30:
			collapsing = true
	else:
		collapse_alpha = minf(1.0, collapse_alpha + dt / COLLAPSE_RAMP_TIME)
		if collapse_alpha >= 1.0:
			collapsed = true


func _support_factor() -> float:
	var ground_fac := 1.0 if (foot_grounded[0] or foot_grounded[1]) else clampf(1.0 - _air_time / 0.25, 0.0, 1.0)
	var energy_fac := clampf(balance_energy * 2.0, 0.22, 1.0)
	return (1.0 - collapse_alpha) * ground_fac * energy_fac


func _update_stepping(dt: float, space: PhysicsDirectSpaceState3D, pelvis_pos: Vector3, support_factor: float) -> void:
	var fl: Vector3 = body.bone_world(_i_foot_l).origin
	var fr: Vector3 = body.bone_world(_i_foot_r).origin
	var p_left := _pelvis_left_xz()
	var cp_delta := Vector2(capture_point.x - support_center.x, capture_point.z - support_center.z)
	var cp_dist := cp_delta.length()

	if _swing_leg < 0:
		_step_cooldown = maxf(0.0, _step_cooldown - dt)
		var speed_xz_now := Vector2(com_vel.x, com_vel.z).length()
		var step_thresh := 0.20 if speed_xz_now < 0.55 else 0.14
		if support_factor > 0.15 and _step_cooldown <= 0.0 and (cp_dist > step_thresh or not foot_grounded[0] or not foot_grounded[1]):
			# Choose swing leg intelligently: on predominantly LATERAL shoves step with the side of the fall first
			# (prevents crossover tangling), while keeping clean alternation on forward/backward shoves.
			var p_fwd_step := _pelvis_fwd_xz()
			var cp_world := Vector3(cp_delta.x, 0.0, cp_delta.y)
			var cp_lat := cp_world.dot(p_left)
			var cp_fwd := cp_world.dot(p_fwd_step)
			var cand := 1 - _last_swing_leg
			if absf(cp_lat) > 0.14 and absf(cp_lat) > absf(cp_fwd) * 0.85:
				var fall_side := 0 if cp_lat > 0.0 else 1
				var side_foot := fl if fall_side == 0 else fr
				var spread := (side_foot - pelvis_pos).dot(p_left) * (1.0 if fall_side == 0 else -1.0)
				if spread < 0.32:
					cand = fall_side
			if leg_health[cand] < 0.5 and leg_health[1 - cand] >= 0.75 and foot_grounded[1 - cand]:
				cand = 1 - cand
			elif not foot_grounded[0] and foot_grounded[1]:
				cand = 0
			elif not foot_grounded[1] and foot_grounded[0]:
				cand = 1

			_swing_leg = cand
			_last_swing_leg = cand
			_step_phase = 0.0
			stumble_steps += 1
			_step_start = fl if cand == 0 else fr
			_stance_target[1 - cand] = fr if cand == 0 else fl

			var fall_xz := Vector3(cp_delta.x, 0.0, cp_delta.y)
			var fall_dir := fall_xz.normalized() if fall_xz.length_squared() > 1e-4 else Vector3(com_vel.x, 0.0, com_vel.z).normalized()
			var speed_xz := Vector2(com_vel.x, com_vel.z).length()
			_step_duration = clampf(0.27 - speed_xz * 0.025, 0.17, 0.29)

			var side_sign := 1.0 if cand == 0 else -1.0
			var stance_w := clampf(0.15 + speed_xz * 0.04, 0.15, 0.25)
			var desired := Vector3(capture_point.x, pelvis_pos.y, capture_point.z) + fall_dir * clampf(0.20 + speed_xz * 0.11, 0.20, 0.44) + p_left * (side_sign * stance_w)
			var ray_from := Vector3(desired.x, maxf(_step_start.y, pelvis_pos.y - 0.15) + 0.55, desired.z)
			var ray_to := ray_from + Vector3.DOWN * 1.55
			_ray_query.from = ray_from
			_ray_query.to = ray_to
			var hit := space.intersect_ray(_ray_query)
			if hit:
				var hit_y := (hit["position"] as Vector3).y + 0.05
				_step_target = Vector3(desired.x, hit_y, desired.z)
				if _step_start.y - hit_y > 0.45:
					_stepped_into_void = true
			else:
				_step_target = Vector3(desired.x, _step_start.y - 0.5, desired.z)
				_stepped_into_void = true
			var step_up := maxf(0.0, _step_target.y - _step_start.y)
			_step_arc_h = clampf(0.13 + step_up * 0.85, 0.13, 0.36)
	else:
		_step_phase += dt / maxf(_step_duration, 0.1)
		# Contact-confirmed landing: only end swing early when descending past 72% AND within 7.5 cm of real ground!
		var live_swing: Vector3 = fl if _swing_leg == 0 else fr
		var touched_down: bool = _step_phase > 0.72 and bool(foot_grounded[_swing_leg]) and (live_swing.y - float(foot_ground_y[_swing_leg])) <= 0.075
		if _step_phase >= 1.0 or touched_down:
			_stance_target[_swing_leg] = live_swing if touched_down else _step_target
			_swing_leg = -1
			_step_cooldown = 0.04

	for s in 2:
		var raw_t: Vector3
		if s == _swing_leg:
			var u := clampf(_step_phase, 0.0, 1.0)
			var smooth_u := u * u * (3.0 - 2.0 * u)
			raw_t = _step_start.lerp(_step_target, smooth_u)
			raw_t.y += sin(u * PI) * _step_arc_h
		else:
			var live_f: Vector3 = fl if s == 0 else fr
			if foot_grounded[s]:
				var slip_xz := Vector2(_stance_target[s].x - live_f.x, _stance_target[s].z - live_f.z).length()
				if slip_xz > 0.12:
					_stance_target[s] = _stance_target[s].lerp(live_f, clampf(dt * 8.0, 0.0, 1.0))
			raw_t = _stance_target[s]
			if foot_grounded[s]:
				raw_t.y = foot_ground_y[s] + 0.05
		foot_targets[s] = (_foot_filters[s] as SecondOrderDynamics.Vec3).step(dt, raw_t)


func _apply_ik_targets(dt: float, targets: Array, pelvis_pos: Vector3, torso_up: Vector3,
		support_factor: float, clutch_arms: Array) -> void:
	var p_fwd := _pelvis_fwd_xz()
	var p_left := _pelvis_left_xz()
	# Leg IK with dynamic heel-strike / toe-off ankle articulation; releases sharply on collapse
	# so falling characters buckle at the knees instead of toppling like a stiff wooden plank.
	var collapse_fade := (1.0 - collapse_alpha) * (1.0 - collapse_alpha) if collapsing else 1.0
	for s in 2:
		var leg_w := clampf(support_factor * collapse_fade * (0.55 + 0.45 * leg_health[s]), 0.0, 0.95)
		var ankle_pitch := 0.0
		if s == _swing_leg:
			leg_w = clampf(support_factor * collapse_fade * (0.68 + 0.32 * leg_health[s]), 0.0, 0.95)
			if _step_phase < 0.28:
				ankle_pitch = -0.16 * (1.0 - _step_phase / 0.28)   # toe-off plantarflexion
			elif _step_phase > 0.52:
				ankle_pitch = 0.22 * ((_step_phase - 0.52) / 0.48) # heel-strike dorsiflexion
		var thigh_pos: Vector3 = body.bone_world(_i_thigh_l if s == 0 else _i_thigh_r).origin
		var side_sign := 1.0 if s == 0 else -1.0
		var knee_pole: Vector3 = thigh_pos + p_fwd * 0.55 + p_left * (side_sign * 0.12) + Vector3.DOWN * 0.15
		pose_rig.solve_leg_ik(targets, s, foot_targets[s], knee_pole, leg_w, foot_ground_normal[s], ankle_pitch)

	# Asymmetric angular-momentum arm windmilling (phase-shifted elliptical arcs, NOT mirrored boxer guard!).
	var vel_xz := Vector3(com_vel.x, 0.0, com_vel.z)
	var speed_xz := vel_xz.length()
	var vel_dir := vel_xz / speed_xz if speed_xz > 0.12 else -p_fwd
	var fall_lat := vel_dir.dot(p_left)
	# Windmill intensity calms down smoothly once speed & tilt settle so arms never shake the COM into endless steps.
	var panic := clampf(maxf(0.0, tilt_rad - 0.22) * 1.65 + maxf(0.0, speed_xz - 0.30) * 0.55, 0.0, 1.0)
	var mill_phase := stagger_time * (2.1 * TAU)
	var counter_dir := -vel_xz.limit_length(2.5) * 0.22

	# Modulate arm responsiveness by remaining balance energy (alert -> stunned -> exhausted).
	var arm_freq := lerpf(1.6, 3.0, balance_energy)
	var arm_zeta := lerpf(0.75, 0.42, balance_energy)
	for s in 2:
		if clutch_arms[s]:
			continue
		var hf: SecondOrderDynamics.Vec3 = _hand_filters[s]
		if absf(balance_energy - float(_last_arm_energy[s])) > 0.02:
			_last_arm_energy[s] = balance_energy
			hf.set_params(arm_freq, arm_zeta, 0.65)
		var clav_pos: Vector3 = body.bone_world(_i_clav_l if s == 0 else _i_clav_r).origin
		var side_sign := 1.0 if s == 0 else -1.0
		# Phase-shift opposite arms by PI + slight side asymmetry so silhouette is never mirrored.
		var phi := mill_phase + (0.0 if s == 0 else PI * 0.88)
		var side_bias := 1.0 + clampf(fall_lat * side_sign * 0.45, -0.25, 0.35)
		var mill_fwd := cos(phi) * 0.20 * panic * side_bias
		var mill_up := sin(phi) * 0.18 * panic * side_bias
		var reach_out := lerpf(0.26, 0.48, panic) * side_bias
		var hand_y := lerpf(-0.34, 0.10, panic) + mill_up
		var raw_hand: Vector3 = clav_pos + p_left * (side_sign * reach_out) + p_fwd * (lerpf(0.08, 0.22, panic) + mill_fwd) + counter_dir + Vector3.UP * hand_y
		hand_targets[s] = hf.step(dt, raw_hand)
		var elbow_pole: Vector3 = clav_pos - p_fwd * 0.38 + p_left * (side_sign * 0.34) + Vector3.DOWN * 0.26
		var arm_w := clampf(support_factor * lerpf(0.10, 0.85, panic), 0.0, 0.85)
		pose_rig.solve_arm_ik(targets, s, hand_targets[s], elbow_pole, arm_w)

	var gaze_pt := capture_point + Vector3.UP * 0.70
	pose_rig.apply_head_behavior(targets, 0.0, support_factor * 0.8, gaze_pt, support_factor * 0.55)


func _build_world_overrides(dt: float, pelvis_pos: Vector3, chest_pos: Vector3, support_factor: float) -> Dictionary:
	if support_factor <= 0.02:
		return {}
	var vel_xz := Vector3(com_vel.x, 0.0, com_vel.z)
	var speed_xz := vel_xz.length()
	var vel_dir := vel_xz / speed_xz if speed_xz > 0.10 else Vector3.ZERO
	# Subtle dynamic momentum-aligned upright lean through second-order filter.
	var lean_target := (Vector3.UP + vel_xz.limit_length(2.2) * 0.03).normalized()
	var desired_up := _upright_filter.step(dt, lean_target).normalized()

	var avg_ground_y: float = 0.5 * (foot_ground_y[0] + foot_ground_y[1])
	var stance_dist := Vector2(pelvis_pos.x - support_center.x, pelvis_pos.z - support_center.z).length()
	# Hips genuinely drop when legs spread wide, buckle, or get swept out by a low bumper!
	var align_fac := exp(-(stance_dist * stance_dist) / 0.42)
	var leg_fac := minf(leg_health[0], leg_health[1])
	var leg_sag: float = (1.0 - leg_fac) * 0.20 + collapse_alpha * 0.34 + clampf(stance_dist * 0.16, 0.0, 0.20)
	var target_pelvis_y: float = avg_ground_y + _rest_pelvis_height - leg_sag

	# Soft yaw-following upright orientation: smoothly tracks genuine impact turns while preventing
	# single-foot step-twist wobble and chest-vs-pelvis windup.
	var p_fwd := _pelvis_fwd_xz()
	var p_xf := _orient_from_local_axes(_pelvis_up_local, _pelvis_fwd_local, desired_up, p_fwd)
	p_xf.origin = Vector3(pelvis_pos.x, target_pelvis_y, pelvis_pos.z)

	var c_xf := _orient_from_local_axes(_chest_up_local, _chest_fwd_local, desired_up, p_fwd)
	c_xf.origin = chest_pos

	var overrides := {}
	# Momentum-preserving stance braking: feet planted ahead of COM push strongly against stumble velocity
	# (without rigid foot-world pinning that trips the pelvis over the ankle).
	var fl: Vector3 = body.bone_world(_i_foot_l).origin
	var fr: Vector3 = body.bone_world(_i_foot_r).origin
	var brake_weight := 0.0
	for s in 2:
		if not foot_grounded[s] or collapsing:
			continue
		var fpos: Vector3 = fl if s == 0 else fr
		var lead := (fpos - com).dot(vel_dir) if speed_xz > 0.10 else 0.2
		# Let initial shove momentum carry further before a catching foot steps ahead of COM.
		var f_w := clampf((lead + 0.14) / 0.22, 0.34, 1.0) if speed_xz > 0.58 else 0.90
		brake_weight += f_w * 0.5

	if brake_weight > 0.01 and not collapsing and _i_pelvis >= 0:
		var brake_gain := brake_weight * support_factor * leg_fac * 202.0
		var brake_force := (-vel_xz * brake_gain).limit_length(body.total_mass * 4.8 * support_factor)
		# Split stance braking through the COM (60% pelvis, 40% chest) so braking never creates
		# a rug-pull torque that tips the upper torso backward!
		if _i_chest >= 0:
			PhysicsServer3D.body_apply_central_force(body.bodies[_i_pelvis].get_rid(), brake_force * 0.60)
			PhysicsServer3D.body_apply_central_force(body.bodies[_i_chest].get_rid(), brake_force * 0.40)
		else:
			PhysicsServer3D.body_apply_central_force(body.bodies[_i_pelvis].get_rid(), brake_force)
		# Light viscous yaw damping (zero fixed target angle -> impacts still twist freely, no windmilling spin drift).
		var w_pelvis: Vector3 = body.state(_i_pelvis).angular_velocity
		PhysicsServer3D.body_apply_torque(body.bodies[_i_pelvis].get_rid(), Vector3(0.0, -w_pelvis.y * 16.0 * support_factor, 0.0))

	# Release pelvis Y-crane immediately when collapsing so hips drop & buckle instead of toppling like a plank!
	var vert_fac := 0.0 if collapsing else (support_factor * align_fac * lerpf(0.35, 1.0, leg_fac))
	var ang_fac := support_factor * ((1.0 - collapse_alpha) if collapsing else 1.0)
	overrides[_i_pelvis] = {
		"xf": p_xf,
		"lin_s": lerpf(0.0, 6.6, vert_fac),
		"ang_s": lerpf(0.0, 5.8, ang_fac),
		"ratio": 1.25,
		"lin_axes_mask": Vector3(0.0, 1.0, 0.0),
	}
	if _i_chest >= 0:
		# Soften chest upright spring during active forward wound hunch so torso visibly folds around gut/chest shots.
		var hunch_yield := 1.0 - clampf(absf(pose_rig._spine_curl_pitch) * 1.35, 0.0, 0.62)
		overrides[_i_chest] = {
			"xf": c_xf,
			"lin_s": 0.0,
			"ang_s": lerpf(0.0, 3.5, ang_fac) * hunch_yield,
			"ratio": 1.3,
		}
	return overrides


func _pelvis_fwd_xz() -> Vector3:
	var frame := Engine.get_physics_frames()
	if frame == _fwd_frame:
		return _last_pelvis_fwd
	_fwd_frame = frame
	var q: Quaternion = body.bone_world(_i_pelvis).basis.orthonormalized().get_rotation_quaternion()
	var f: Vector3 = q * _pelvis_fwd_local
	f.y = 0.0
	if f.length_squared() > 0.04:
		_last_pelvis_fwd = f.normalized()
	return _last_pelvis_fwd


func _pelvis_left_xz() -> Vector3:
	var f := _pelvis_fwd_xz()
	# In Godot (+Z forward, +Y up), character's left is Vector3.UP.cross(f) = (+1, 0, 0) when f = +Z.
	return Vector3.UP.cross(f).normalized()


static func _orient_from_local_axes(up_local: Vector3, fwd_local: Vector3, up_world: Vector3, fwd_world: Vector3) -> Transform3D:
	var f_ortho := (fwd_world - up_world * fwd_world.dot(up_world))
	if f_ortho.length_squared() < 1e-5:
		f_ortho = Vector3.BACK - up_world * Vector3.BACK.dot(up_world)
	f_ortho = f_ortho.normalized()
	var f_loc_ortho := (fwd_local - up_local * fwd_local.dot(up_local)).normalized()
	var b_loc := Basis(up_local, f_loc_ortho, up_local.cross(f_loc_ortho)).orthonormalized()
	var b_wrd := Basis(up_world, f_ortho, up_world.cross(f_ortho)).orthonormalized()
	return Transform3D((b_wrd * b_loc.inverse()).orthonormalized(), Vector3.ZERO)
