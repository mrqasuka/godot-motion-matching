# NASA Neutral Body Posture (NBP) target pose builder for Euphoria-style resting muscle tone.
# Uses exact 1-DOF constraint-hinge rotations for elbows/knees (zero off-axis twist) and
# rig-space deltas clamped inside 60% of anatomical joint limits for all other joints.
class_name NeutralPosture
extends RefCounted

const SKELETON_TURN_Q := Quaternion(Mannequin.SKELETON_TURN)

# Pure 1-DOF anatomical flexion (degrees from straight) for hinge joints.
const NBP_HINGE_FLEX_DEG := {
	"lowerarm_l": 36.0,
	"lowerarm_r": 36.0,
	"calf_l": 32.0,
	"calf_r": 32.0,
}

# Character-space joint deltas (degrees) from standing idle rest pose:
# [pitch_deg, inward_yaw_deg, outward_roll_deg]
# Godot character space (+Z forward, +Y up, +X left).
const NBP_OFFSETS_DEG := {
	"spine_01": Vector3(3.5, 0.0, 0.0),
	"spine_02": Vector3(3.5, 0.0, 0.0),
	"spine_03": Vector3(4.0, 0.0, 0.0),
	"spine_04": Vector3(3.5, 0.0, 0.0),
	"spine_05": Vector3(3.0, 0.0, 0.0),
	"neck_01": Vector3(2.5, 0.0, 0.0),
	"neck_02": Vector3(2.5, 0.0, 0.0),
	"head": Vector3(3.0, 0.0, 0.0),
	"clavicle_l": Vector3(-3.0, 3.0, 0.0),
	"clavicle_r": Vector3(-3.0, 3.0, 0.0),
	"upperarm_l": Vector3(-22.0, 6.0, 14.0),
	"upperarm_r": Vector3(-22.0, 6.0, 14.0),
	"hand_l": Vector3(3.0, 0.0, 0.0),
	"hand_r": Vector3(3.0, 0.0, 0.0),
	"thigh_l": Vector3(-22.0, -4.0, 6.0),
	"thigh_r": Vector3(-22.0, -4.0, 6.0),
	"foot_l": Vector3(10.0, 0.0, 0.0),
	"foot_r": Vector3(10.0, 0.0, 0.0),
}


## Builds 23 bone-local target rotations for `body`, optionally seeded for natural variation.
static func build(body, variation_seed := 0) -> Array[Quaternion]:
	var sk: Skeleton3D = body.skeleton
	var n: int = body.bodies.size()
	var rest_local: Array[Quaternion] = []
	var rest_global: Array[Quaternion] = []
	rest_local.resize(sk.get_bone_count())
	rest_global.resize(sk.get_bone_count())
	for b in sk.get_bone_count():
		var ql := sk.get_bone_rest(b).basis.get_rotation_quaternion()
		rest_local[b] = ql
		var p := sk.get_bone_parent(b)
		rest_global[b] = ql if p < 0 else (rest_global[p] * ql)

	var rng := RandomNumberGenerator.new()
	rng.seed = hash(variation_seed) if variation_seed != 0 else 1337

	var out: Array[Quaternion] = []
	out.resize(n)
	for i in n:
		var bone_id: int = body.bone_ids[i]
		var name: String = body.names[i]
		var q_rest := rest_local[bone_id]
		var p_idx: int = body.parent[i]
		if p_idx < 0:
			out[i] = q_rest
			continue
		if NBP_HINGE_FLEX_DEG.has(name):
			var flex_deg: float = float(NBP_HINGE_FLEX_DEG[name]) + (rng.randf_range(-3.0, 3.0) if variation_seed != 0 else 0.0)
			out[i] = _hinge_nbp(body, i, deg_to_rad(flex_deg))
			continue
		if not NBP_OFFSETS_DEG.has(name):
			out[i] = q_rest
			continue
		var deg: Vector3 = NBP_OFFSETS_DEG[name]
		if variation_seed != 0:
			deg += Vector3(rng.randf_range(-2.0, 2.0), rng.randf_range(-1.5, 1.5), rng.randf_range(-1.5, 1.5))
		var q_local := compute_bone_axes_delta(body, i, rest_global, q_rest, deg.x, deg.y, deg.z)
		out[i] = body.clamp_local_to_limits(i, q_local, 0.62)
	return out


## Pure 1-DOF flexion rotation about the physics joint's exact PriAxis (0 deg off-hinge swing).
static func _hinge_nbp(body, i: int, flex_rad: float) -> Quaternion:
	var child_name: String = body.LENGTH_CHILD.get(body.names[i], "")
	var child_bone: int = body.skeleton.find_bone(child_name)
	var u1: Vector3 = body.offsets[body.bone_ids[i]].normalized()
	var u2: Vector3 = body.offsets[child_bone].normalized() if child_bone >= 0 else Vector3.RIGHT
	var q_zero: Quaternion = body.hinge_local_rotation(i, 0.0)
	var zero_flex := acos(clampf(u1.dot((q_zero * u2).normalized()), -1.0, 1.0))
	var lim_x: float = body.joint_limits[i].x
	var sgn: float = body.hinge_straight_sign(i)
	var twist_rad := clampf(sgn * (zero_flex - flex_rad), -lim_x * 0.85, lim_x * 0.85)
	return body.hinge_local_rotation(i, twist_rad)


## Converts a character-space delta (pitch, inward yaw, outward roll in degrees) into bone-local space.
static func compute_bone_axes_delta(body, i: int, rest_global: Array[Quaternion], q_rest: Quaternion,
		pitch_deg: float, yaw_deg: float, roll_deg: float) -> Quaternion:
	var p_idx: int = body.parent[i]
	if p_idx < 0:
		return q_rest
	var name: String = body.names[i]
	var side := 1.0 if name.ends_with("_l") else (-1.0 if name.ends_with("_r") else 1.0)
	var q_pitch := Quaternion(Vector3.RIGHT, deg_to_rad(pitch_deg))
	var q_yaw := Quaternion(Vector3.UP, deg_to_rad(-yaw_deg * side))
	var q_roll := Quaternion(Vector3.BACK, deg_to_rad(roll_deg * side))
	var q_world := (q_roll * q_yaw * q_pitch).normalized()
	var q_skel := SKELETON_TURN_Q.inverse() * q_world * SKELETON_TURN_Q
	var gp: Quaternion = rest_global[body.bone_ids[p_idx]]
	return (gp.inverse() * q_skel * gp * q_rest).normalized()
