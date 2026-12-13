# The sample's physics asset PA_UEFN_Mannequin on the character's skeleton (one PhysicalBone3D per
# body under a PhysicalBoneSimulator3D, the constraints as Jolt 6DOF joints from the asset's own
# frames) and the PhysicsControlComponent of PCA_SandboxCharacter: per body a world-space control and
# a parent-space control, switched by the profiles Kinematic / PhysicalAnimation / Ragdoll
# (PhysicsControlComponentImpl.cpp, PhysicsControlHelpers.h).
#
# Units: the asset is in Unreal bone space (cm). The skeleton's bone frames are Unreal's with Y
# negated, so positions/axes map (x, y, z) -> (x, -y, z) / 100 and quaternions (x, y, z, w) ->
# (-x, y, -z, w). Unreal capsules lie along their local Z, Godot's along Y. As in the sample, the bodies
# simulate the UEFN mannequin the asset and the clips were made for (BP_Manny retargets the UEFN
# mesh's pose, physics included, onto Manny afterwards): the bone offsets are the clip skeleton's
# (ClipGeometry), not Manny's longer ones (spine_05 19.4 cm up spine_04 instead of 10.0, calves 43.3 vs
# 39.0 cm), which put the feet 1 to 3 cm into the floor, where the foot bodies were pushed out.
#
# Controls (acceleration mode, mass independent): strength s -> w = 2 pi s, k = w^2,
# d = 2 * ratio * w (PhysicsControlHelpers.h), then Chaos's drive conversion: angular k and d x1.5,
# linear x1 (ChaosConstraintSettings.cpp, PhysInterface_Chaos UpdateAngularDrive); target = the animated
# pose (bUseSkeletalAnimation), target velocity = its change over the tick. Chaos solves them as soft
# joint drives inside the solver (implicit: the spring holds k * error against gravity and contacts).
# Here they are Jolt 6DOF springs (position motors, a soft constraint solved with the joints and
# contacts) with stiffness/damping = k, d times the effective mass/inertia along each axis (Chaos's
# acceleration mode, InitRotationDatasMass), re-set every tick; the velocity target is folded into
# the equilibrium (k (x_t - x) + d (v_t - v) = k ((x_t + d/k v_t) - x) - d v):
#  - world-space controls: per body a 6DOF joint to the world, all axes free, linear + angular springs;
#  - parent-space controls: the angular springs of the asset's joint between child and parent body.
# The asset's LimitViolationResponse is WidenLimits: a joint whose drive target lies past a limit gets
# the limit widened to the target + 0.5 deg (ConstraintInstance::WidenLimitsForDriveTarget), every tick.
extends RefCounted

const DATA := "res://extracted/data/physics_asset.json"
const ASSET := "PA_UEFN_Mannequin"
const CM := 0.01
## Ragdoll bodies' own collision layer (10); they collide with layer 1 (the world) and, for the leg
## pairs only, with each other.
const LAYER := 1 << 9
const MASK := 1 | (1 << 9)
const FRICTION := 1.75            # PM_UEFN_Mannequin (all bodies but neck_02 and head)
const DEFAULT_FRICTION := 0.7     # Unreal's default physical material
const EUPHORIA_BODY_FRICTION := 0.62
const EUPHORIA_FOOT_FRICTION := 1.55
const FOREARM_HAND := ["lowerarm_l", "hand_l", "lowerarm_r", "hand_r"]
const SELF_COLLIDE_TARGETS := ["spine_02", "spine_03", "spine_04", "spine_05", "head", "thigh_l", "thigh_r"]
const UPPERARM_CALF := ["upperarm_l", "upperarm_r", "calf_l", "calf_r"]
const MID_TORSO := ["spine_02", "spine_03", "spine_04"]
## neck_02 has no mass override: Unreal's volume mass (448.5 cm3 at 1 g/cm3) ^ 0.75.
const NECK_02_MASS := 0.55
const WIDEN_MARGIN := 0.5         # degrees
const MASS_CONDITIONING := 0.3
## Chaos's conversion of joint drive stiffness/damping (ChaosConstraintSettings.cpp
## JointConstraintDefaults: AngularDriveStiffnessScale = AngularDriveDampingScale = 1.5,
## LinearDrive*Scale = 1.0), applied to every FConstraintInstance drive, the PCC's controls included.
const ANGULAR_DRIVE_STIFFNESS_SCALE := 1.5
const ANGULAR_DRIVE_DAMPING_SCALE := 1.5
const LINEAR_DRIVE_STIFFNESS_SCALE := 1.0
const LINEAR_DRIVE_DAMPING_SCALE := 1.0
## Drive targets this far (m) from their body count as a teleport (bHasJustTeleported): the bodies
## jump to the pose instead of being dragged there.
const TELEPORT_DISTANCE := 1.0
## A root target moving faster than this (m/s, rad/s) in one tick is a placement, not animation: no
## target velocities that tick.
const JUMP_SPEED := 15.0
const JUMP_TURN_RATE := 20.0
## The angular velocity targets go into the springs' equilibria as a lead of d/k * w_t; past a quarter
## turn a rotation lead no longer means "faster" (it wraps), so it is capped there (rad).
const MAX_LEAD := PI * 0.5
## SetPhysicsProfile("Ragdoll"): EnableCollisionBetweenBodyArrays(left leg, right leg). Every other
## pair is kept apart (the asset's collision disable table is not exported).
const LEFT_LEG := ["thigh_l", "calf_l", "foot_l"]
const RIGHT_LEG := ["thigh_r", "calf_r", "foot_r"]
const FEET := ["foot_l", "foot_r"]
const LIMBS := {
	"Head": ["neck_01", "neck_02", "head"],
	"Torso": ["pelvis", "spine_01", "spine_02", "spine_03", "spine_04", "spine_05"],
	"Arms": ["clavicle_l", "upperarm_l", "lowerarm_l", "hand_l", "clavicle_r", "upperarm_r", "lowerarm_r", "hand_r"],
	"Legs": ["thigh_l", "calf_l", "foot_l", "thigh_r", "calf_r", "foot_r"],
}
const LIMB_INDEX := {"Head": 0, "Torso": 1, "Arms": 2, "Legs": 3}
## The bone whose offset gives a body bone's length (to fit the asset to Manny's proportions).
const LENGTH_CHILD := {
	"spine_01": "spine_02", "spine_02": "spine_03", "spine_03": "spine_04", "spine_04": "spine_05",
	"spine_05": "neck_01", "neck_01": "neck_02", "neck_02": "head",
	"clavicle_l": "upperarm_l", "upperarm_l": "lowerarm_l", "lowerarm_l": "hand_l",
	"clavicle_r": "upperarm_r", "upperarm_r": "lowerarm_r", "lowerarm_r": "hand_r",
	"thigh_l": "calf_l", "calf_l": "foot_l", "thigh_r": "calf_r", "calf_r": "foot_r",
}
## PCA_SandboxCharacter profiles (spec 1.3). Strengths in Hz; the parent-space strength is also scaled
## per limb (Ragdoll_Strength_* curves, Ragdoll profile only).
const PROFILES := {
	"Kinematic": {"simulated": false},
	"PhysicalAnimation": {"simulated": true, "gravity": 0.0,
		"world_lin": 3.0, "world_ang": 3.0, "world_ratio": 1.0, "feet_lin": 10.0, "feet_ang": 10.0,
		"parent_ang": 15.0, "parent_ratio": 3.0},
	"ActiveBalance": {"simulated": true, "gravity": 1.0,
		"world_lin": 0.0, "world_ang": 0.0, "world_ratio": 1.2, "feet_lin": 0.0, "feet_ang": 0.0,
		"parent_ang": 12.0, "parent_ratio": 2.2},
	"Ragdoll": {"simulated": true, "gravity": 1.0,
		"world_lin": 0.0, "world_ang": 0.0, "world_ratio": 1.0, "feet_lin": 0.0, "feet_ang": 0.0,
		"parent_ang": 10.0, "parent_ratio": 3.0},
}
const SOFT_LIMIT_MAX_DELTA_W := 4.5
const HINGE_BONES := ["lowerarm_l", "lowerarm_r", "calf_l", "calf_r"]

var skeleton: Skeleton3D
var simulator: PhysicalBoneSimulator3D
## Body bones, parents first; index i is used by every per-body array.
var names: PackedStringArray
var bodies: Array[PhysicalBone3D] = []
var bone_ids: PackedInt32Array
## Index of the physical parent body, -1 for the pelvis.
var parent: PackedInt32Array
## Limb (0 head, 1 torso, 2 arms, 3 legs) of each body.
var limb: PackedInt32Array
var is_foot: PackedByteArray
## Rotation of the body frame in its bone frame (body_offset).
var offset_rot: Array[Quaternion] = []
var offset_rot_inv: Array[Quaternion] = []
var body_offset_inv: Array[Transform3D] = []
var pick_radius: PackedFloat32Array
var pick_half_len: PackedFloat32Array
## Joint per child body: frames in the parent and child body spaces, the asset's limits
## (twist, swing2, swing1) rad, and the limits now set (widened).
var joint_parent_frame: Array[Transform3D] = []
var joint_child_frame: Array[Transform3D] = []
var joint_fp_q: Array[Quaternion] = []
var joint_fp_q_inv: Array[Quaternion] = []
var joint_fc_q: Array[Quaternion] = []
var joint_fc_q_inv: Array[Quaternion] = []
var joint_limits: Array[Vector3] = []
var joint_set_limits: Array[Vector3] = []
var joint_rids: Array[RID] = []
var _joint_of := {}   # body index -> joint RID
## Per body a 6DOF joint to the world, all axes free, carrying the world-space controls' springs.
var _world_joint: Array[RID] = []
var mass: PackedFloat32Array
var friction: PackedFloat32Array
var total_mass := 0.0
var simulating := false
var profile := "Kinematic"
var params: Dictionary = PROFILES["Kinematic"]
## Joint and angles of the last max_limit_violation() (diagnostics).
var worst_joint := ""
## Parent-space target of each body (child body rel. parent body) and its strength (Hz) at the last
## drive(), for the bend checks (tools/checks/test_ragdoll_bend.gd).
var last_rel_target: Array = []
var last_strength := PackedFloat32Array()

var _prev_local: Array = []     # last parent-space targets (child body rel. parent body)
var _prev_world: Array = []     # last world-space targets (body frames)
var _world_springs_active := false
var _exclude: CollisionObject3D
var _root_idx := -1
var _skel_bone_count := 0
var _skel_parents: PackedInt32Array
## Opt-in Euphoria physics layer: soft joint limits, NASA NBP resting tone, per-bone multipliers.
var euphoria_physics := false
var bone_strength_mult := PackedFloat32Array()
var bone_damping_mult := PackedFloat32Array()
var nbp_targets: Array = []:
	set(val):
		nbp_targets = val
		_rebuild_nbp_rel_targets()
var _nbp_rel_targets: Array[Quaternion] = []
var nbp_floor_strength := 0.62
var nbp_tone_scale := 1.0         # 0.0 when unconscious/dead; decays toward 0.02 after ground settle
var euphoria_ratio_scale := 1.0   # scales Ragdoll parent_ratio (3.0 -> ~0.78 on settle so limbs drop under gravity)
var nbp_floor_ratio := 2.0
var soft_limit_start := 0.80
var soft_limit_stiffness := 38.0
var soft_limit_damping := 12.0
var _recoil_rng := RandomNumberGenerator.new()
var _is_hinge := PackedByteArray()
var _hinge_straight_sign := PackedFloat32Array()
## Per-physics-tick cache of body direct states, transforms, bone worlds, and COM.
var _cache_frame := -1
var _cached_states: Array[PhysicsDirectBodyState3D] = []
var _cached_xforms: Array[Transform3D] = []
var _cached_bone_world: Array[Transform3D] = []
var _cached_bone_world_valid := PackedByteArray()
var _cached_com := Vector3.ZERO
var _cached_com_valid := false
## State tracking for PhysicsServer3D joint motors & body params to skip redundant calls.
var _parent_spring_on := PackedInt32Array()
var _parent_spring_stiff: Array[Vector3] = []
var _parent_spring_damp: Array[Vector3] = []
var _world_lin_flag := PackedInt32Array()
var _world_ang_flag := PackedInt32Array()
var _world_lin_k := PackedFloat32Array()
var _world_lin_d := PackedFloat32Array()
var _world_ang_k: Array[Vector3] = []
var _world_ang_d: Array[Vector3] = []
var _gravity_scale := -1.0
## Puts the bones on the bodies as they are now; runs right after the simulator (see BodyPose).
var pose_writer: SkeletonModifier3D
## Puts the bones at the clip skeleton's offsets; runs first (see ClipGeometry).
var geometry: SkeletonModifier3D
## Per skeleton bone: its offset from its parent on the clip skeleton (the UEFN mannequin), and whether
## its position is animated (Mannequin.POSITION_BONES) instead.
var offsets := PackedVector3Array()
var animated_pos := PackedByteArray()


## The pose under the bodies is the clip skeleton's: each bone at its UEFN offset, the animated
## positions kept. The retarget reads only rotations and the animated positions, so Manny is unchanged
## by it; the simulator also places bodies that start simulating from this pose.
class ClipGeometry extends SkeletonModifier3D:
	var body

	func _process_modification_with_delta(_delta: float) -> void:
		var sk := get_skeleton()
		for b in body.offsets.size():
			if not body.animated_pos[b]:
				sk.set_bone_pose_position(b, body.offsets[b])


## The simulator's bone poses come from the bodies' state callbacks, which Godot delivers at the start
## of the next physics tick (Main::iteration: sync, flush_queries, physics_process, step), so the mesh
## drew the bodies of the step before over this frame's animation: a frame behind, 10 deg at the wrist
## in a run. Unreal blends the bodies of this frame's simulation (BlendInPhysics after the physics
## tick). This writes the bodies' current transforms over the simulator's.
class BodyPose extends SkeletonModifier3D:
	var body

	func _process_modification_with_delta(_delta: float) -> void:
		if not body.simulating:
			return
		var sk := get_skeleton()
		var inv := sk.global_transform.affine_inverse()
		for i in body.bodies.size():
			sk.set_bone_global_pose(body.bone_ids[i], (inv * body.bone_world(i)).orthonormalized())


func _init(skel: Skeleton3D, exclude: CollisionObject3D) -> void:
	skeleton = skel
	_exclude = exclude
	var pa: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DATA))["physics_assets"][ASSET]
	var by_bone := {}
	for b: Dictionary in pa["bodies"]:
		by_bone[b["bone"]] = b
	var constraints := {}
	for c: Dictionary in pa["constraints"]:
		constraints[c["child_bone"]] = c
	var cs := Mannequin.clip_skeleton()
	_skel_bone_count = skeleton.get_bone_count()
	_skel_parents.resize(_skel_bone_count)
	for b in _skel_bone_count:
		_skel_parents[b] = skeleton.get_bone_parent(b)
		var c := cs.find_bone(skeleton.get_bone_name(b))
		offsets.append(cs.get_bone_rest(c).origin if c >= 0 else skeleton.get_bone_rest(b).origin)
		animated_pos.append(1 if skeleton.get_bone_name(b) in Mannequin.POSITION_BONES else 0)
	geometry = ClipGeometry.new()
	geometry.name = "RagdollClipGeometry"
	geometry.body = self
	skeleton.add_child(geometry)
	simulator = PhysicalBoneSimulator3D.new()
	simulator.name = "RagdollSimulator"
	skeleton.add_child(simulator)
	pose_writer = BodyPose.new()
	pose_writer.name = "RagdollBodyPose"
	pose_writer.body = self
	skeleton.add_child(pose_writer)
	for bone in skeleton.get_bone_count():
		var bone_name := skeleton.get_bone_name(bone)
		if by_bone.has(bone_name):
			_add_body(bone, by_bone[bone_name], constraints)
	for i in names.size():
		var p := skeleton.get_bone_parent(bone_ids[i])
		var pi := -1
		while p >= 0 and pi < 0:
			pi = names.find(skeleton.get_bone_name(p))
			p = skeleton.get_bone_parent(p)
		parent.append(pi)
		var l := 1
		for limb_name: String in LIMBS:
			if (LIMBS[limb_name] as Array).has(names[i]):
				l = LIMB_INDEX[limb_name]
		limb.append(l)
		is_foot.append(1 if FEET.has(names[i]) else 0)
		_add_joint_data(i, constraints.get(names[i], {}))
	for i in bodies.size():
		if exclude != null:
			bodies[i].add_collision_exception_with(exclude)
		for j in range(i + 1, bodies.size()):
			var legs := (LEFT_LEG.has(names[i]) and RIGHT_LEG.has(names[j])) or (RIGHT_LEG.has(names[i]) and LEFT_LEG.has(names[j]))
			if not legs:
				bodies[i].add_collision_exception_with(bodies[j])
	_root_idx = parent.find(-1)
	bone_strength_mult.resize(bodies.size())
	bone_damping_mult.resize(bodies.size())
	reset_bone_multipliers()
	_recoil_rng.randomize()
	_init_hinge_signs()


static func to_glb(v: Array) -> Vector3:
	return Vector3(float(v[0]), -float(v[1]), float(v[2]))


## Unreal FRotator (pitch, yaw, roll degrees) to the glb-space quaternion.
static func rotator_to_glb(r: Array) -> Quaternion:
	var p := deg_to_rad(float(r[0])) * 0.5
	var y := deg_to_rad(float(r[1])) * 0.5
	var ro := deg_to_rad(float(r[2])) * 0.5
	var sp := sin(p); var cp := cos(p); var sy := sin(y); var cy := cos(y); var sr := sin(ro); var cr := cos(ro)
	var q := Quaternion(cr * sp * sy - sr * cp * cy, -cr * sp * cy - sr * cp * sy, cr * cp * sy - sr * sp * cy, cr * cp * cy + sr * sp * sy)
	return Quaternion(-q.x, q.y, -q.z, q.w).normalized()


## How much longer this skeleton's bone is than the asset's (1 when unknown).
func _length_ratio(bone_name: String, constraints: Dictionary) -> float:
	var child: String = LENGTH_CHILD.get(bone_name, "")
	var c: Dictionary = constraints.get(child, {})
	var b := skeleton.find_bone(child)
	if c.is_empty() or b < 0:
		return 1.0
	var asset_len := (to_glb(c["frame2"]["Pos"]) * CM).length()
	if asset_len < 1e-3:
		return 1.0
	return offsets[b].length() / asset_len


func _add_body(bone: int, def: Dictionary, constraints: Dictionary) -> void:
	var s: Dictionary = def["shapes"][0]
	var inst: Dictionary = def["body_instance"]
	var ratio := _length_ratio(def["bone"], constraints)
	var center := to_glb(s["Center"]) * CM
	center.x *= ratio
	var xf := Transform3D(Basis(rotator_to_glb(s["Rotation"])), center)
	var shape: Shape3D
	var shape_radius: float
	var half_len := 0.0
	if s["type"] == "capsule":
		var c := CapsuleShape3D.new()
		c.radius = float(s["Radius"]) * CM
		var length := float(s["Length"]) * CM
		# Capsules along the bone (limbs) stretch with it; across the bone (spine) they don't.
		var along := absf((xf.basis * Vector3(0, 0, 1)).x)
		length *= lerpf(1.0, ratio, along)
		c.height = length + 2.0 * c.radius
		shape = c
		xf.basis = xf.basis * Basis(Vector3.RIGHT, PI * 0.5)  # Godot's capsule axis Y onto Unreal's Z
		shape_radius = c.radius
		half_len = length * 0.5
	else:
		var b := BoxShape3D.new()
		b.size = Vector3(float(s["X"]), float(s["Y"]), float(s["Z"])) * CM
		shape = b
		shape_radius = maxf(b.size.x, maxf(b.size.y, b.size.z)) * 0.5
	var body := PhysicalBone3D.new()
	body.name = def["bone"]
	body.bone_name = def["bone"]
	body.body_offset = xf
	var m := float(inst["MassInKgOverride"]) if inst.get("bOverrideMass", false) else NECK_02_MASS
	body.mass = m
	friction.append(FRICTION if def.get("PhysMaterial") != null else DEFAULT_FRICTION)
	body.friction = minf(friction[-1], 1.0)  # the node clamps to 1; the server gets the real value
	body.bounce = 0.0
	body.linear_damp_mode = PhysicalBone3D.DAMP_MODE_REPLACE
	body.linear_damp = float(inst.get("LinearDamping", 0.01))
	body.angular_damp_mode = PhysicalBone3D.DAMP_MODE_REPLACE
	body.angular_damp = float(inst.get("AngularDamping", 0.0))
	body.can_sleep = false
	body.collision_layer = 0
	body.collision_mask = 0
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	simulator.add_child(body)
	bodies.append(body)
	names.append(def["bone"])
	bone_ids.append(bone)
	var oq := xf.basis.get_rotation_quaternion()
	offset_rot.append(oq)
	offset_rot_inv.append(oq.inverse())
	body_offset_inv.append(xf.affine_inverse())
	pick_radius.append(clampf(shape_radius + 0.03, 0.09, 0.22))
	pick_half_len.append(half_len)
	mass.append(m)
	total_mass += m


# Constraint frames: X = PriAxis, Y = SecAxis, Z = X x Y; frame1 in the child bone, frame2 in the parent
# bone (ConstraintInstance.h), frame2's position being where the child bone sits on this skeleton.
# Limits: X twist, Y swing2, Z swing1.
func _add_joint_data(i: int, c: Dictionary) -> void:
	if c.is_empty() or parent[i] < 0:
		joint_parent_frame.append(Transform3D.IDENTITY)
		joint_child_frame.append(Transform3D.IDENTITY)
		joint_fp_q.append(Quaternion.IDENTITY)
		joint_fp_q_inv.append(Quaternion.IDENTITY)
		joint_fc_q.append(Quaternion.IDENTITY)
		joint_fc_q_inv.append(Quaternion.IDENTITY)
		joint_limits.append(Vector3.ZERO)
		joint_set_limits.append(Vector3.ZERO)
		return
	var f1 := _frame(c["frame1"])
	f1.origin = Vector3.ZERO
	var f2 := _frame(c["frame2"])
	f2.origin = offsets[bone_ids[i]]
	var jcf: Transform3D = body_offset_inv[i] * f1
	var jpf: Transform3D = body_offset_inv[parent[i]] * f2
	joint_child_frame.append(jcf)
	joint_parent_frame.append(jpf)
	var fp_q := jpf.basis.get_rotation_quaternion()
	var fc_q := jcf.basis.get_rotation_quaternion()
	joint_fp_q.append(fp_q)
	joint_fp_q_inv.append(fp_q.inverse())
	joint_fc_q.append(fc_q)
	joint_fc_q_inv.append(fc_q.inverse())
	var p: Dictionary = c["profile"]
	var lim := Vector3(
		deg_to_rad(float(p["TwistLimit"]["TwistLimitDegrees"])),
		deg_to_rad(float(p["ConeLimit"]["Swing2LimitDegrees"])),
		deg_to_rad(float(p["ConeLimit"]["Swing1LimitDegrees"])))
	joint_limits.append(lim)
	joint_set_limits.append(lim)


static func _frame(f: Dictionary) -> Transform3D:
	var x := to_glb(f["PriAxis"]).normalized()
	var y := to_glb(f["SecAxis"])
	y = (y - x * x.dot(y)).normalized()
	return Transform3D(Basis(x, y, x.cross(y)), to_glb(f["Pos"]) * CM)


# ------------------------------------------------------------------ profiles

## SetPhysicsProfile: Kinematic stops the bodies; PhysicalAnimation and Ragdoll simulate them (from
## the current pose with `velocities` [linear, angular] per body when they were not simulating).
func set_profile(name: String, velocities: Array = []) -> void:
	profile = name
	params = PROFILES[name]
	if not params["simulated"]:
		_stop()
		return
	if not simulating:
		_start(velocities)
	# The world-space controls come back on with the next drive() of a profile that has them.
	for i in bodies.size():
		_set_world_springs(i, false)
	_prev_world.clear()
	_prev_local.clear()
	_world_springs_active = false
	set_gravity_scale(params["gravity"])


func _start(velocities: Array) -> void:
	var n := bodies.size()
	for i in n:
		bodies[i].collision_layer = LAYER
		bodies[i].collision_mask = MASK
	simulator.physical_bones_start_simulation()
	invalidate_cache()
	for i in n:
		var rid := bodies[i].get_rid()
		PhysicsServer3D.body_set_collision_layer(rid, LAYER)
		PhysicsServer3D.body_set_collision_mask(rid, MASK)
		PhysicsServer3D.body_set_enable_continuous_collision_detection(rid, true)
		PhysicsServer3D.body_set_param(rid, PhysicsServer3D.BODY_PARAM_FRICTION, _active_friction(i))
		if i < velocities.size():
			PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, velocities[i][0])
			PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, velocities[i][1])
	_condition_inertia()
	for i in n:
		if parent[i] < 0:
			continue
		var j := PhysicsServer3D.joint_create()
		PhysicsServer3D.joint_make_generic_6dof(j, bodies[parent[i]].get_rid(), joint_parent_frame[i], bodies[i].get_rid(), joint_child_frame[i])
		for axis in 3:
			PhysicsServer3D.generic_6dof_joint_set_flag(j, axis, PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_LINEAR_LIMIT, true)
			PhysicsServer3D.generic_6dof_joint_set_param(j, axis, PhysicsServer3D.G6DOF_JOINT_LINEAR_LOWER_LIMIT, 0.0)
			PhysicsServer3D.generic_6dof_joint_set_param(j, axis, PhysicsServer3D.G6DOF_JOINT_LINEAR_UPPER_LIMIT, 0.0)
			PhysicsServer3D.generic_6dof_joint_set_flag(j, axis, PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_ANGULAR_LIMIT, true)
		PhysicsServer3D.joint_disable_collisions_between_bodies(j, true)
		joint_rids.append(j)
		_joint_of[i] = j
		joint_set_limits[i] = Vector3(-1, -1, -1)
		_set_limits(i, joint_limits[i])
	for i in n:
		var wj := PhysicsServer3D.joint_create()
		PhysicsServer3D.joint_make_generic_6dof(wj, bodies[i].get_rid(), Transform3D.IDENTITY, RID(), Transform3D.IDENTITY)
		for axis in 3:
			PhysicsServer3D.generic_6dof_joint_set_flag(wj, axis, PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_LINEAR_LIMIT, false)
			PhysicsServer3D.generic_6dof_joint_set_flag(wj, axis, PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_ANGULAR_LIMIT, false)
		_world_joint.append(wj)
	_parent_spring_on.resize(n)
	_parent_spring_on.fill(-1)
	_parent_spring_stiff.resize(n)
	_parent_spring_stiff.fill(Vector3(-1, -1, -1))
	_parent_spring_damp.resize(n)
	_parent_spring_damp.fill(Vector3(-1, -1, -1))
	_world_lin_flag.resize(n * 3)
	_world_lin_flag.fill(-1)
	_world_ang_flag.resize(n * 3)
	_world_ang_flag.fill(-1)
	_world_lin_k.resize(n)
	_world_lin_k.fill(-1.0)
	_world_lin_d.resize(n)
	_world_lin_d.fill(-1.0)
	_world_ang_k.resize(n)
	_world_ang_k.fill(Vector3(-1, -1, -1))
	_world_ang_d.resize(n)
	_world_ang_d.fill(Vector3(-1, -1, -1))
	_gravity_scale = -1.0
	_prev_local.clear()
	_prev_world.clear()
	_world_springs_active = false
	simulating = true
	invalidate_cache()


## Frees the joints (call when the character leaves the tree).
func release() -> void:
	_stop()


func _stop() -> void:
	if not simulating:
		return
	for j in joint_rids:
		PhysicsServer3D.free_rid(j)
	joint_rids.clear()
	for j in _world_joint:
		PhysicsServer3D.free_rid(j)
	_world_joint.clear()
	_joint_of.clear()
	simulator.physical_bones_stop_simulation()
	for b in bodies:
		b.collision_layer = 0
		b.collision_mask = 0
		var rid := b.get_rid()
		if rid.is_valid():
			PhysicsServer3D.body_set_collision_layer(rid, 0)
			PhysicsServer3D.body_set_collision_mask(rid, 0)
	_parent_spring_on.clear()
	_world_lin_flag.clear()
	_world_ang_flag.clear()
	_gravity_scale = -1.0
	simulating = false
	invalidate_cache()


func _set_limits(i: int, lim: Vector3) -> void:
	if (joint_set_limits[i] - lim).length_squared() < 1e-8:
		return
	joint_set_limits[i] = lim
	var j: RID = _joint_of[i]
	for axis in 3:
		PhysicsServer3D.generic_6dof_joint_set_param(j, axis, PhysicsServer3D.G6DOF_JOINT_ANGULAR_LOWER_LIMIT, -lim[axis])
		PhysicsServer3D.generic_6dof_joint_set_param(j, axis, PhysicsServer3D.G6DOF_JOINT_ANGULAR_UPPER_LIMIT, lim[axis])


## The asset's constraints have bEnableMassConditioning (Chaos scales the inertia of a light body
## against its heavy neighbour inside the joint solve). Jolt has no such option, and neck_02
## (0.55 kg between two 2.5 kg bodies) spun at Jolt's 47 rad/s cap on every landing; here each body's
## inertia is raised to at least MASS_CONDITIONING of its joint neighbours' (mass is unchanged).
func _condition_inertia() -> void:
	var inertia: Array[float] = []
	for i in bodies.size():
		var inv := state(i).inverse_inertia
		inertia.append(3.0 / maxf(inv.x + inv.y + inv.z, 1e-9))
	for i in bodies.size():
		var floor_i := 0.0
		for k in bodies.size():
			if parent[k] == i or parent[i] == k:
				floor_i = maxf(floor_i, inertia[k] * MASS_CONDITIONING)
		var inv := state(i).inverse_inertia
		var own := Vector3(1.0 / maxf(inv.x, 1e-9), 1.0 / maxf(inv.y, 1e-9), 1.0 / maxf(inv.z, 1e-9))
		if own.x < floor_i or own.y < floor_i or own.z < floor_i:
			PhysicsServer3D.body_set_param(bodies[i].get_rid(), PhysicsServer3D.BODY_PARAM_INERTIA, Vector3(maxf(own.x, floor_i), maxf(own.y, floor_i), maxf(own.z, floor_i)))


# ------------------------------------------------------------------ queries

## The skeleton's animated local pose of bone b (outside the modifiers) on the clip skeleton's offsets.
func local_pose(b: int) -> Transform3D:
	var pos := skeleton.get_bone_pose_position(b) if animated_pos[b] else offsets[b]
	return Transform3D(Basis(skeleton.get_bone_pose_rotation(b)), pos)


## Skeleton-space transforms of every bone for the given local poses (index = bone), parents first.
func globals_of(locals: Array) -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	out.resize(_skel_bone_count)
	for b in _skel_bone_count:
		var p := _skel_parents[b]
		out[b] = locals[b] if p < 0 else out[p] * (locals[b] as Transform3D)
	return out


## The animated pose on the clip skeleton's offsets, skeleton space, every bone.
func animated_globals() -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	out.resize(_skel_bone_count)
	for b in _skel_bone_count:
		var pos := skeleton.get_bone_pose_position(b) if animated_pos[b] else offsets[b]
		var loc := Transform3D(Basis(skeleton.get_bone_pose_rotation(b)), pos)
		var p := _skel_parents[b]
		out[b] = loc if p < 0 else out[p] * loc
	return out


func _rebuild_nbp_rel_targets() -> void:
	var n := bodies.size()
	_nbp_rel_targets.resize(n)
	if nbp_targets.size() != n:
		_nbp_rel_targets.fill(Quaternion.IDENTITY)
		return
	for i in n:
		var p := parent[i]
		_nbp_rel_targets[i] = Quaternion.IDENTITY if p < 0 else (offset_rot_inv[p] * (nbp_targets[i] as Quaternion) * offset_rot[i])


## Invalidates the per-physics-tick state cache (called on teleport, start, and stop).
func invalidate_cache() -> void:
	_cache_frame = -1
	_cached_com_valid = false
	_cached_bone_world_valid.fill(0)


func _ensure_tick_cache() -> void:
	var frame := Engine.get_physics_frames()
	if frame == _cache_frame:
		return
	_cache_frame = frame
	_cached_com_valid = false
	var n := bodies.size()
	if _cached_states.size() != n:
		_cached_states.resize(n)
		_cached_xforms.resize(n)
		_cached_bone_world.resize(n)
		_cached_bone_world_valid.resize(n)
	_cached_bone_world_valid.fill(0)
	for i in n:
		var s := PhysicsServer3D.body_get_direct_state(bodies[i].get_rid())
		_cached_states[i] = s
		_cached_xforms[i] = s.transform if s != null else Transform3D.IDENTITY


func state(i: int) -> PhysicsDirectBodyState3D:
	_ensure_tick_cache()
	return _cached_states[i]


func body_transform(i: int) -> Transform3D:
	if not simulating:
		return skeleton.global_transform * skeleton.get_bone_global_pose(bone_ids[i]) * bodies[i].body_offset
	_ensure_tick_cache()
	return _cached_xforms[i]


## World transform of the bone of body i (body transform without the body offset).
func bone_world(i: int) -> Transform3D:
	if not simulating:
		return skeleton.global_transform * skeleton.get_bone_global_pose(bone_ids[i])
	_ensure_tick_cache()
	if _cached_bone_world_valid[i] == 0:
		_cached_bone_world[i] = _cached_xforms[i] * body_offset_inv[i]
		_cached_bone_world_valid[i] = 1
	return _cached_bone_world[i]


func center_of_mass() -> Vector3:
	if not simulating:
		var c := Vector3.ZERO
		var xf := skeleton.global_transform
		for i in bodies.size():
			c += (xf * skeleton.get_bone_global_pose(bone_ids[i]) * bodies[i].body_offset).origin * mass[i]
		return c / total_mass
	_ensure_tick_cache()
	if not _cached_com_valid:
		var c := Vector3.ZERO
		for i in bodies.size():
			c += _cached_xforms[i].origin * mass[i]
		_cached_com = c / total_mass
		_cached_com_valid = true
	return _cached_com


func set_gravity_scale(g: float) -> void:
	if _gravity_scale == g:
		return
	_gravity_scale = g
	for b in bodies:
		PhysicsServer3D.body_set_param(b.get_rid(), PhysicsServer3D.BODY_PARAM_GRAVITY_SCALE, g)


## Fastest body (m/s), for explosion checks; 0 while the bodies don't simulate (a kinematic body's
## velocity is then just its per-frame placement).
func max_speed() -> float:
	if not simulating:
		return 0.0
	_ensure_tick_cache()
	var v := 0.0
	for i in bodies.size():
		v = maxf(v, _cached_states[i].linear_velocity.length())
	return v


## Fastest spin (rad/s), diagnostics.
func max_spin() -> float:
	if not simulating:
		return 0.0
	_ensure_tick_cache()
	var v := 0.0
	for i in bodies.size():
		v = maxf(v, _cached_states[i].angular_velocity.length())
	return v


## Puts every body on the given bone world transforms, at rest (teleport).
func teleport(bone_world_targets: Array) -> void:
	for i in bodies.size():
		var rid := bodies[i].get_rid()
		var xf := (bone_world_targets[i] as Transform3D) * bodies[i].body_offset
		# The node too: a PhysicalBone3D sends its node transform to the server on its (deferred)
		# transform notification, which would undo this right after a start.
		bodies[i].global_transform = xf
		PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_TRANSFORM, xf)
		PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3.ZERO)
		PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
		_set_world_springs(i, false)  # their equilibria are still where the bodies were
	_prev_world.clear()
	_prev_local.clear()
	invalidate_cache()


# ------------------------------------------------------------------ controls

## One tick of the active profile's controls.
## world_targets: bone world transforms per body (the animated pose), or [] when there are no
## world-space targets; local_targets: bone-local rotations per body (relative to the parent bone);
## parent_mult: the four Ragdoll_Strength multipliers (head, torso, arms, legs) on the parent-space
## strength; extra_spin: body -> angular velocity change applied first (roll torque).
func drive(world_targets: Array, local_targets: Array, parent_mult: Vector4, dt: float, extra_spin := {}, world_overrides := {}) -> void:
	if not simulating:
		return
	_ensure_tick_cache()
	var n := bodies.size()
	var q: Array[Quaternion] = []
	var w: Array[Vector3] = []
	var pos: Array[Vector3] = []
	var inv_i: Array[Basis] = []
	for i in n:
		var s := _cached_states[i]
		var xf := _cached_xforms[i]
		q.append(xf.basis.get_rotation_quaternion())
		pos.append(xf.origin)
		w.append(s.angular_velocity + extra_spin.get(i, Vector3.ZERO))
		inv_i.append(s.inverse_inertia_tensor)

	# World-space controls.
	var world_on: bool = not world_targets.is_empty() and (params["world_lin"] > 0.0 or params["world_ang"] > 0.0)
	if world_on:
		var frames: Array[Transform3D] = []
		var far := 0.0
		for i in n:
			var f: Transform3D = (world_targets[i] as Transform3D) * bodies[i].body_offset
			frames.append(f)
			far = maxf(far, f.origin.distance_to(pos[i]))
		if far > TELEPORT_DISTANCE:
			teleport(world_targets)
			_prev_world = frames
			return
		var first := _prev_world.size() != n
		if not first:
			# bHasJustTeleported: the PCC drops the target velocities for a frame when the component jumps
			# (TeleportDistanceThreshold 300 cm). Placing the character by script (turning it in one tick)
			# is caught here too: the root body's target moving or turning faster than any animation does.
			var r := _root_idx
			var rv := (frames[r].origin - (_prev_world[r] as Transform3D).origin).length() / dt
			var rw := _axis_angle(frames[r].basis.get_rotation_quaternion() * (_prev_world[r] as Transform3D).basis.get_rotation_quaternion().inverse()).length() / dt
			first = rv > JUMP_SPEED or rw > JUMP_TURN_RATE
		for i in n:
			var f := frames[i]
			var lin_s: float = params["feet_lin"] if is_foot[i] else params["world_lin"]
			var ang_s: float = params["feet_ang"] if is_foot[i] else params["world_ang"]
			if euphoria_physics and i < bone_strength_mult.size() and bone_strength_mult[i] < 0.99:
				lin_s *= bone_strength_mult[i]
				ang_s *= bone_strength_mult[i]
			var ratio: float = params["world_ratio"]
			var v_t := Vector3.ZERO
			var w_t := Vector3.ZERO
			if not first:
				var pf: Transform3D = _prev_world[i]
				v_t = (f.origin - pf.origin) / dt
				w_t = _axis_angle(f.basis.get_rotation_quaternion() * pf.basis.get_rotation_quaternion().inverse()) / dt
			_drive_world(i, f, v_t, w_t, lin_s, ang_s, ratio, q[i], inv_i[i])
		_prev_world = frames
		_world_springs_active = true
	elif not world_overrides.is_empty():
		_prev_world.clear()
		for i in n:
			if world_overrides.has(i):
				var ov: Dictionary = world_overrides[i]
				var f: Transform3D = (ov["xf"] as Transform3D) * bodies[i].body_offset
				_drive_world(i, f, ov.get("v_t", Vector3.ZERO), ov.get("w_t", Vector3.ZERO),
					float(ov.get("lin_s", 0.0)), float(ov.get("ang_s", 0.0)),
					float(ov.get("ratio", params["world_ratio"])), q[i], inv_i[i],
					ov.get("lin_axes_mask", Vector3.ONE))
			else:
				_set_world_springs(i, false)
		_world_springs_active = true
	else:
		if _world_springs_active or not _prev_world.is_empty():
			for i in n:
				_set_world_springs(i, false)
		_prev_world.clear()
		_world_springs_active = false

	# Parent-space controls (joint motors) and WidenLimits.
	var first_local := _prev_local.size() != n
	if first_local:
		_prev_local.resize(n)
	last_rel_target.resize(n)
	last_strength.resize(n)
	var use_nbp := euphoria_physics and nbp_targets.size() == n and profile != "PhysicalAnimation"
	var eff_nbp_floor := nbp_floor_strength * clampf(nbp_tone_scale, 0.0, 1.0)
	var nbp_on := use_nbp and eff_nbp_floor > 1e-4
	if nbp_on and _nbp_rel_targets.size() != n:
		_rebuild_nbp_rel_targets()
	for i in n:
		if extra_spin.has(i):
			PhysicsServer3D.body_set_state(bodies[i].get_rid(), PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, w[i])
		var p := parent[i]
		if p < 0 or not _joint_of.has(i):
			continue
		var rel_t: Quaternion = offset_rot_inv[p] * (local_targets[i] as Quaternion) * offset_rot[i]
		var b_mult := bone_strength_mult[i] if i < bone_strength_mult.size() else 1.0
		var d_mult := bone_damping_mult[i] if i < bone_damping_mult.size() else 1.0
		var strength: float = params["parent_ang"] * parent_mult[limb[i]] * b_mult
		var drive_ratio: float = float(params["parent_ratio"]) * d_mult
		if euphoria_physics and profile != "PhysicalAnimation":
			drive_ratio *= clampf(euphoria_ratio_scale, 0.22, 1.5)
		if nbp_on:
			var rel_nbp := _nbp_rel_targets[i]
			var w_act := clampf(strength / maxf(strength + eff_nbp_floor, 1e-4), 0.0, 1.0)
			rel_t = rel_nbp.slerp(rel_t, w_act)
			strength = maxf(strength, eff_nbp_floor)
			drive_ratio = lerpf(nbp_floor_ratio * clampf(euphoria_ratio_scale, 0.25, 1.0), drive_ratio, w_act)
		var prev: Quaternion = rel_t if first_local or _prev_local[i] == null else _prev_local[i]
		_prev_local[i] = rel_t
		last_rel_target[i] = rel_t
		last_strength[i] = strength
		if euphoria_physics and profile != "PhysicalAnimation":
			_set_limits(i, joint_limits[i])
			_apply_soft_limit(i, p, q[i], q[p], w[i], w[p], inv_i[i], inv_i[p], dt)
		else:
			_widen_limits(i, rel_t, strength > 0.0)
		if strength <= 1e-4:
			_set_spring(i, false)
			continue
		# Chaos's angular drive (PhysInterface_Chaos UpdateAngularDrive): stiffness and damping x1.5
		# (p.Chaos.JointConstraint.AngularDriveStiffnessScale / DampingScale), acceleration mode: per
		# axis times the pair's effective inertia (InitRotationDatasMass), solved implicitly with the
		# joints. Here Jolt's 6DOF position motor (a soft constraint solved with the limits and
		# contacts), along the child's joint axes as Jolt drives them.
		var omega := TAU * strength
		var k := ANGULAR_DRIVE_STIFFNESS_SCALE * omega * omega
		var d := ANGULAR_DRIVE_DAMPING_SCALE * 2.0 * drive_ratio * omega
		# The drive's velocity target (the target's own angular velocity, AngularTargetVelocityMultiplier
		# 1): k (x_t - x) + d (v_t - v) = k ((x_t + d/k v_t) - x) - d v, so the target leads by d/k v_t.
		var delta_ang := _axis_angle(rel_t * prev.inverse())
		var lead := Vector3.ZERO if (euphoria_physics and delta_ang.length() > 0.35) else (delta_ang * (d / k / dt)).limit_length(MAX_LEAD)
		var rel_drive := rel_t
		if lead.length_squared() > 1e-12:
			rel_drive = Quaternion(lead.normalized(), lead.length()) * rel_t
		var axes := Basis(q[i]) * joint_child_frame[i].basis
		var inv_sum := Basis(inv_i[i].x + inv_i[p].x, inv_i[i].y + inv_i[p].y, inv_i[i].z + inv_i[p].z)
		var stiffness := Vector3.ZERO
		var damping := Vector3.ZERO
		for axis in 3:
			var a: Vector3 = axes[axis]
			var ii := a.dot(inv_sum * a)
			var m_eff := 1.0 / maxf(ii, 1e-9)
			stiffness[axis] = k * m_eff
			damping[axis] = d * m_eff
		_set_spring(i, true, _equilibrium(i, rel_drive), stiffness, damping)


## Turns body i's parent-space spring (the joint's angular position motor) on or off; equilibrium as
## Godot's 6DOF spring equilibrium angles, stiffness (N m/rad) and damping (N m s/rad) per joint axis.
func _set_spring(i: int, on: bool, equilibrium := Vector3.ZERO, stiffness := Vector3.ZERO, damping := Vector3.ZERO) -> void:
	var j: RID = _joint_of[i]
	var want := 1 if on else 0
	if _parent_spring_on[i] != want:
		_parent_spring_on[i] = want
		for axis in 3:
			PhysicsServer3D.generic_6dof_joint_set_flag(j, axis, PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_ANGULAR_SPRING, on)
	if not on:
		return
	var prev_k := _parent_spring_stiff[i]
	var prev_d := _parent_spring_damp[i]
	for axis in 3:
		var ka := stiffness[axis]
		if prev_k[axis] < 0.0 or absf(ka - prev_k[axis]) > 1e-3 * maxf(1.0, ka):
			prev_k[axis] = ka
			PhysicsServer3D.generic_6dof_joint_set_param(j, axis, PhysicsServer3D.G6DOF_JOINT_ANGULAR_SPRING_STIFFNESS, ka)
		var da := damping[axis]
		if prev_d[axis] < 0.0 or absf(da - prev_d[axis]) > 1e-3 * maxf(1.0, da):
			prev_d[axis] = da
			PhysicsServer3D.generic_6dof_joint_set_param(j, axis, PhysicsServer3D.G6DOF_JOINT_ANGULAR_SPRING_DAMPING, da)
		PhysicsServer3D.generic_6dof_joint_set_param(j, axis, PhysicsServer3D.G6DOF_JOINT_ANGULAR_SPRING_EQUILIBRIUM_POINT, equilibrium[axis])
	_parent_spring_stiff[i] = prev_k
	_parent_spring_damp[i] = prev_d


## Spring equilibrium for a child-body-relative-to-parent-body rotation. Jolt drives the joint's
## rotation in constraint space (child frame relative to parent frame) to
## Basis.from_euler(-equilibrium, ZYX) (JoltGeneric6DOFJoint3D::_update_spring_equilibrium).
func _equilibrium(i: int, rel: Quaternion) -> Vector3:
	return -Basis(joint_fp_q_inv[i] * rel * joint_fc_q[i]).get_euler(EULER_ORDER_ZYX)


## World-space control of body i (a PCC control with no parent: a drive between the body's centre
## of mass and the world): the body frame f with velocity v_t, w_t; strengths in Hz. Linear drives are
## used as is (LinearDriveStiffnessScale 1), angular ones x1.5; both in acceleration mode (times the
## body's mass / its inertia about each world axis). The velocity targets lead the targets by d/k.
func _drive_world(i: int, f: Transform3D, v_t: Vector3, w_t: Vector3, lin_s: float, ang_s: float, ratio: float, q: Quaternion, inv_inertia: Basis, lin_axes_mask := Vector3.ONE) -> void:
	var j: RID = _world_joint[i]
	var r1 := Basis(q)
	var lin_on := lin_s > 0.0
	var ang_on := ang_s > 0.0
	var base := i * 3
	for axis in 3:
		var lf := 1 if (lin_on and lin_axes_mask[axis] > 0.5) else 0
		if _world_lin_flag[base + axis] != lf:
			_world_lin_flag[base + axis] = lf
			PhysicsServer3D.generic_6dof_joint_set_flag(j, axis, PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_LINEAR_SPRING, lf == 1)
		var af := 1 if ang_on else 0
		if _world_ang_flag[base + axis] != af:
			_world_ang_flag[base + axis] = af
			PhysicsServer3D.generic_6dof_joint_set_flag(j, axis, PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_ANGULAR_SPRING, ang_on)
	if lin_on:
		var omega := TAU * lin_s
		var k := LINEAR_DRIVE_STIFFNESS_SCALE * omega * omega
		var d := LINEAR_DRIVE_DAMPING_SCALE * 2.0 * ratio * omega
		# With no body B Godot makes the world Jolt's body 1, so the joint drives the body's centre of
		# mass to the equilibrium in world coordinates along the world axes (measured).
		var target := f.origin + v_t * (d / k)
		var m := mass[i]
		var km := k * m
		var dm := d * m
		var write_k := _world_lin_k[i] < 0.0 or absf(km - _world_lin_k[i]) > 1e-4
		var write_d := _world_lin_d[i] < 0.0 or absf(dm - _world_lin_d[i]) > 1e-4
		if write_k:
			_world_lin_k[i] = km
		if write_d:
			_world_lin_d[i] = dm
		for axis in 3:
			if write_k:
				PhysicsServer3D.generic_6dof_joint_set_param(j, axis, PhysicsServer3D.G6DOF_JOINT_LINEAR_SPRING_STIFFNESS, km)
			if write_d:
				PhysicsServer3D.generic_6dof_joint_set_param(j, axis, PhysicsServer3D.G6DOF_JOINT_LINEAR_SPRING_DAMPING, dm)
			PhysicsServer3D.generic_6dof_joint_set_param(j, axis, PhysicsServer3D.G6DOF_JOINT_LINEAR_SPRING_EQUILIBRIUM_POINT, target[axis])
	if ang_on:
		var omega := TAU * ang_s
		var k := ANGULAR_DRIVE_STIFFNESS_SCALE * omega * omega
		var d := ANGULAR_DRIVE_DAMPING_SCALE * 2.0 * ratio * omega
		var qt := f.basis.get_rotation_quaternion()
		var lead := (w_t * (d / k)).limit_length(MAX_LEAD)
		if lead.length_squared() > 1e-12:
			qt = Quaternion(lead.normalized(), lead.length()) * qt
		# The constraint rotation is the body's world rotation; Jolt drives it about the body's axes.
		var eq := -Basis(qt).get_euler(EULER_ORDER_ZYX)
		var prev_ak := _world_ang_k[i]
		var prev_ad := _world_ang_d[i]
		for axis in 3:
			var a: Vector3 = r1[axis]
			var m_eff := 1.0 / maxf(a.dot(inv_inertia * a), 1e-9)
			var ka := k * m_eff
			var da := d * m_eff
			if prev_ak[axis] < 0.0 or absf(ka - prev_ak[axis]) > 1e-3 * maxf(1.0, ka):
				prev_ak[axis] = ka
				PhysicsServer3D.generic_6dof_joint_set_param(j, axis, PhysicsServer3D.G6DOF_JOINT_ANGULAR_SPRING_STIFFNESS, ka)
			if prev_ad[axis] < 0.0 or absf(da - prev_ad[axis]) > 1e-3 * maxf(1.0, da):
				prev_ad[axis] = da
				PhysicsServer3D.generic_6dof_joint_set_param(j, axis, PhysicsServer3D.G6DOF_JOINT_ANGULAR_SPRING_DAMPING, da)
			PhysicsServer3D.generic_6dof_joint_set_param(j, axis, PhysicsServer3D.G6DOF_JOINT_ANGULAR_SPRING_EQUILIBRIUM_POINT, eq[axis])
		_world_ang_k[i] = prev_ak
		_world_ang_d[i] = prev_ad


func _set_world_springs(i: int, on: bool) -> void:
	if i >= _world_joint.size():
		return
	var want := 1 if on else 0
	var base := i * 3
	var wj := _world_joint[i]
	for axis in 3:
		if _world_lin_flag[base + axis] != want:
			_world_lin_flag[base + axis] = want
			PhysicsServer3D.generic_6dof_joint_set_flag(wj, axis, PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_LINEAR_SPRING, on)
		if _world_ang_flag[base + axis] != want:
			_world_ang_flag[base + axis] = want
			PhysicsServer3D.generic_6dof_joint_set_flag(wj, axis, PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_ANGULAR_SPRING, on)


## Joint angles (twist, swing about Y, swing about Z) of a child-relative-to-parent body rotation.
func joint_angles(i: int, rel: Quaternion) -> Vector3:
	var j := joint_fp_q_inv[i] * rel * joint_fc_q[i]
	if j.w < 0.0:
		j = -j
	var twist := Quaternion(j.x, 0.0, 0.0, j.w).normalized()
	var swing := j * twist.inverse()
	var x := swing * Vector3.RIGHT
	return Vector3(wrapf(2.0 * atan2(twist.x, twist.w), -PI, PI), atan2(-x.z, x.x), atan2(x.y, x.x))


## WidenLimits: limits that a drive target lies past open to the target + 0.5 deg; back to the
## asset's when not driven.
func _widen_limits(i: int, rel_t: Quaternion, driven: bool) -> void:
	var lim := joint_limits[i]
	if driven:
		var a := joint_angles(i, rel_t).abs()
		var m := deg_to_rad(WIDEN_MARGIN)
		lim = Vector3(maxf(lim.x, a.x + m if a.x > lim.x else lim.x), maxf(lim.y, a.y + m if a.y > lim.y else lim.y), maxf(lim.z, a.z + m if a.z > lim.z else lim.z))
	_set_limits(i, lim)


## Angle (rad) between body i's rotation relative to its parent body now and its last parent-space
## target; -1 when it has none.
func bend_error(i: int) -> float:
	var p := parent[i]
	if p < 0 or i >= last_rel_target.size() or last_rel_target[i] == null:
		return -1.0
	var rel := body_transform(p).basis.get_rotation_quaternion().inverse() * body_transform(i).basis.get_rotation_quaternion()
	return _axis_angle((last_rel_target[i] as Quaternion).inverse() * rel).length()


static func _axis_angle(r: Quaternion) -> Vector3:
	if r.w < 0.0:
		r = -r
	var v := Vector3(r.x, r.y, r.z)
	var s := v.length()
	if s < 1e-7:
		return v * 2.0
	return v / s * (2.0 * atan2(s, r.w))


## Largest overshoot of the joint limits now (as widened), degrees (twist about X, swing against the
## elliptical bound in its direction).
func max_limit_violation() -> float:
	var worst := 0.0
	for i in bodies.size():
		var p := parent[i]
		if p < 0:
			continue
		var fp := body_transform(p) * joint_parent_frame[i]
		var fc := body_transform(i) * joint_child_frame[i]
		var rel := (fp.basis.orthonormalized().inverse() * fc.basis.orthonormalized()).get_rotation_quaternion()
		var twist := wrapf(2.0 * atan2(rel.x, rel.w), -PI, PI)
		var x := rel * Vector3.RIGHT
		var lim := joint_set_limits[i] if _joint_of.has(i) else joint_limits[i]
		var swing := acos(clampf(x.x, -1.0, 1.0))
		var phi := atan2(x.y, -x.z)
		var bound := 1.0 / sqrt(pow(cos(phi) / maxf(lim.y, 1e-3), 2.0) + pow(sin(phi) / maxf(lim.z, 1e-3), 2.0))
		var over := maxf(absf(twist) - lim.x, swing - bound)
		if over > worst:
			worst = over
			worst_joint = "%s tw %.0f swing %.0f (limit %.0f)" % [names[i], rad_to_deg(twist), rad_to_deg(swing), rad_to_deg(bound)]
	return rad_to_deg(worst)


# ------------------------------------------------------------------ Euphoria helpers

## Resets per-bone active muscle multipliers, damping scale, and resting tone back to 1.0.
func reset_bone_multipliers() -> void:
	bone_strength_mult.fill(1.0)
	bone_damping_mult.fill(1.0)
	nbp_tone_scale = 1.0
	euphoria_ratio_scale = 1.0


func _active_friction(i: int) -> float:
	if not euphoria_physics:
		return friction[i]
	return EUPHORIA_FOOT_FRICTION if is_foot[i] == 1 else EUPHORIA_BODY_FRICTION


## Temporarily overrides friction on a specific body (e.g., high palm grip during active bracing).
func set_body_friction(i: int, value: float) -> void:
	if i < 0 or i >= bodies.size():
		return
	var f := _active_friction(i) if value < 0.0 else value
	bodies[i].friction = minf(f, 1.0)
	if simulating:
		PhysicsServer3D.body_set_param(bodies[i].get_rid(), PhysicsServer3D.BODY_PARAM_FRICTION, f)


## Enables/disables Euphoria physics tuning: realistic torso friction + selective forearm-vs-torso self-collision.
func set_euphoria_physics(on: bool) -> void:
	euphoria_physics = on
	nbp_tone_scale = 1.0
	euphoria_ratio_scale = 1.0
	for i in bodies.size():
		var f := _active_friction(i)
		bodies[i].friction = minf(f, 1.0)
		if simulating:
			PhysicsServer3D.body_set_param(bodies[i].get_rid(), PhysicsServer3D.BODY_PARAM_FRICTION, f)
	for i in bodies.size():
		for j in range(i + 1, bodies.size()):
			var ni: String = names[i]
			var nj: String = names[j]
			var legs := (LEFT_LEG.has(ni) and RIGHT_LEG.has(nj)) or (RIGHT_LEG.has(ni) and LEFT_LEG.has(nj))
			if legs:
				continue
			var upper_pair := (FOREARM_HAND.has(ni) and SELF_COLLIDE_TARGETS.has(nj)) \
				or (FOREARM_HAND.has(nj) and SELF_COLLIDE_TARGETS.has(ni)) \
				or (UPPERARM_CALF.has(ni) and MID_TORSO.has(nj)) \
				or (UPPERARM_CALF.has(nj) and MID_TORSO.has(ni)) \
				or (ni == "hand_l" and nj == "hand_r") or (ni == "hand_r" and nj == "hand_l")
			if upper_pair:
				if on:
					bodies[i].remove_collision_exception_with(bodies[j])
				else:
					bodies[i].add_collision_exception_with(bodies[j])


## Precomputes which bodies are 1-DOF elbow/knee hinges and which twist sign extends them straight.
func _init_hinge_signs() -> void:
	_is_hinge.resize(bodies.size())
	_hinge_straight_sign.resize(bodies.size())
	for i in bodies.size():
		if not HINGE_BONES.has(names[i]) or parent[i] < 0:
			_is_hinge[i] = 0
			_hinge_straight_sign[i] = 1.0
			continue
		_is_hinge[i] = 1
		var child_name: String = LENGTH_CHILD.get(names[i], "")
		var child_bone := skeleton.find_bone(child_name)
		var u1 := offsets[bone_ids[i]].normalized()
		var u2 := offsets[child_bone].normalized() if child_bone >= 0 else Vector3.RIGHT
		var lim_x := joint_limits[i].x
		var q_pos := hinge_local_rotation(i, lim_x)
		var q_neg := hinge_local_rotation(i, -lim_x)
		_hinge_straight_sign[i] = 1.0 if u1.dot(q_pos * u2) >= u1.dot(q_neg * u2) else -1.0


## Exact 1-DOF bone-local rotation for joint `i` at constraint twist `twist_rad` (0 swing1/swing2).
func hinge_local_rotation(i: int, twist_rad: float) -> Quaternion:
	var p := parent[i]
	if p < 0:
		return Quaternion.IDENTITY
	var rel := joint_fp_q[i] * Quaternion(Vector3.RIGHT, twist_rad) * joint_fc_q_inv[i]
	return (offset_rot[p] * rel * offset_rot_inv[i]).normalized()


## Returns the twist sign (+1 or -1) that extends a 1-DOF hinge bone straight.
func hinge_straight_sign(i: int) -> float:
	return _hinge_straight_sign[i] if i >= 0 and i < _hinge_straight_sign.size() else 1.0


## Clamps any bone-local target quaternion smoothly inside `max_frac * joint_limits[i]`.
func clamp_local_to_limits(i: int, q_local: Quaternion, max_frac := 0.90) -> Quaternion:
	var p := parent[i]
	if p < 0:
		return q_local
	var rel := offset_rot_inv[p] * q_local * offset_rot[i]
	var j := joint_fp_q_inv[i] * rel * joint_fc_q[i]
	if j.w < 0.0:
		j = -j
	var twist_q := Quaternion(j.x, 0.0, 0.0, j.w).normalized()
	var swing_q := j * twist_q.inverse()
	var lim := joint_limits[i] * max_frac
	var tw_raw := wrapf(2.0 * atan2(twist_q.x, twist_q.w), -PI, PI)
	var tw := clampf(tw_raw, -lim.x, lim.x)
	var x := swing_q * Vector3.RIGHT
	var swing := acos(clampf(x.x, -1.0, 1.0))
	var phi := atan2(x.y, -x.z)
	var bound := 1.0 / sqrt(pow(cos(phi) / maxf(lim.y, 1e-3), 2.0) + pow(sin(phi) / maxf(lim.z, 1e-3), 2.0))
	if absf(tw_raw) <= lim.x + 1e-5 and swing <= bound + 1e-5:
		return q_local
	var clamped_swing := swing_q
	if swing > bound:
		var sx_dir := Vector3(cos(bound), sin(bound) * sin(phi), -sin(bound) * cos(phi)).normalized()
		clamped_swing = Quaternion(Vector3.RIGHT, sx_dir).normalized()
	var j_clamped := (clamped_swing * Quaternion(Vector3.RIGHT, tw)).normalized()
	var rel_clamped := joint_fp_q[i] * j_clamped * joint_fc_q_inv[i]
	return (offset_rot[p] * rel_clamped * offset_rot_inv[i]).normalized()


## Progressive tendon/ligament braking as a joint approaches its anatomical limits.
## Uses exact twist limit on PriAxis and true elliptical swing cone on Sec/Tert axes (zero diagonal snap).
func _apply_soft_limit(i: int, p: int, qi: Quaternion, qp: Quaternion, wi: Vector3, wp: Vector3,
		inv_ii: Basis, inv_ip: Basis, dt: float) -> void:
	var lim := joint_limits[i]
	var j := joint_fp_q_inv[i] * (qp.inverse() * qi) * joint_fc_q[i]
	if j.w < 0.0:
		j = -j
	var twist_q := Quaternion(j.x, 0.0, 0.0, j.w).normalized()
	var swing_q := j * twist_q.inverse()
	var tw := wrapf(2.0 * atan2(twist_q.x, twist_q.w), -PI, PI)

	var p_axes := Basis(qp) * joint_parent_frame[i].basis
	var c_axes := Basis(qi) * joint_child_frame[i].basis
	var inv_sum := Basis(inv_ii.x + inv_ip.x, inv_ii.y + inv_ip.y, inv_ii.z + inv_ip.z)
	var rel_w := wi - wp
	var total_imp := Vector3.ZERO
	var is_hinge := i < _is_hinge.size() and _is_hinge[i] == 1

	# 1. Twist soft limit about instantaneous child PriAxis (c_axes.x, matching j = swing * twist).
	if lim.x >= 0.04:
		var start_u := soft_limit_start
		# On 1-DOF elbow/knee hinges, straight extension sits near +/-lim.x; don't fight straight reach/stance.
		if is_hinge and tw * _hinge_straight_sign[i] > 0.0:
			start_u = 0.94
		var u_tw := absf(tw) / lim.x
		if u_tw > start_u:
			var t := clampf((u_tw - start_u) / maxf(1.0 - start_u, 0.05), 0.0, 1.3)
			var axis_v := c_axes.x
			var m_eff := 1.0 / maxf(axis_v.dot(inv_sum * axis_v), 1e-6)
			var sgn := 1.0 if tw >= 0.0 else -1.0
			var acc := -sgn * (t * t) * soft_limit_stiffness
			var w_ax := rel_w.dot(axis_v)
			if w_ax * sgn > 0.0:
				acc -= w_ax * t * soft_limit_damping
			var dw := clampf(acc * dt, -SOFT_LIMIT_MAX_DELTA_W, SOFT_LIMIT_MAX_DELTA_W)
			total_imp += axis_v * (dw * m_eff)

	# 2. Elliptical swing cone soft limit along true swing-plane normal.
	if lim.y >= 0.04 and lim.z >= 0.04:
		var x := swing_q * Vector3.RIGHT
		var swing := acos(clampf(x.x, -1.0, 1.0))
		if swing > 1e-4:
			var phi := atan2(x.y, -x.z)
			var bound := 1.0 / sqrt(pow(cos(phi) / maxf(lim.y, 1e-3), 2.0) + pow(sin(phi) / maxf(lim.z, 1e-3), 2.0))
			var u_sw := swing / maxf(bound, 1e-3)
			if u_sw > soft_limit_start:
				var t := clampf((u_sw - soft_limit_start) / maxf(1.0 - soft_limit_start, 0.05), 0.0, 1.3)
				var swing_axis_local := Vector3.RIGHT.cross(x)
				if swing_axis_local.length_squared() > 1e-6:
					var axis_v := (p_axes * swing_axis_local.normalized()).normalized()
					var m_eff := 1.0 / maxf(axis_v.dot(inv_sum * axis_v), 1e-6)
					var acc := -(t * t) * soft_limit_stiffness
					var w_ax := rel_w.dot(axis_v)
					if w_ax > 0.0:
						acc -= w_ax * t * soft_limit_damping
					var dw := clampf(acc * dt, -SOFT_LIMIT_MAX_DELTA_W, SOFT_LIMIT_MAX_DELTA_W)
					total_imp += axis_v * (dw * m_eff)

	if total_imp.length_squared() > 1e-8:
		PhysicsServer3D.body_apply_torque_impulse(bodies[i].get_rid(), total_imp)
		PhysicsServer3D.body_apply_torque_impulse(bodies[p].get_rid(), -total_imp)


## Maps a raycast collider back to its body index in this rig (-1 if unrelated).
func bone_index_of_collider(obj: Object) -> int:
	if obj is PhysicalBone3D:
		return bodies.find(obj)
	return -1


## Fallback ray-to-bone picker when bodies are kinematic (e.g. Kinematic profile).
func closest_bone_to_ray(origin: Vector3, dir: Vector3, max_dist := 50.0) -> Dictionary:
	var dn := dir.normalized()
	var best_idx := -1
	var best_dist := 0.28
	var best_point := Vector3.ZERO
	var best_ray_t := INF
	for i in bodies.size():
		var b_pos := body_transform(i).origin
		var proj := clampf((b_pos - origin).dot(dn), 0.0, max_dist)
		var on_ray := origin + dn * proj
		var d := b_pos.distance_to(on_ray)
		if d < best_dist or (absf(d - best_dist) < 0.04 and proj < best_ray_t):
			best_dist = d
			best_idx = i
			best_point = on_ray
			best_ray_t = proj
	return {"bone_idx": best_idx, "point": best_point, "distance": best_ray_t}


## Applies a localized gunshot/hit impulse around `hit_idx` with safe joint falloff and limb recoil.
func apply_hit_impulse(hit_idx: int, impulse: Vector3, world_point: Vector3, radius := 0.22) -> void:
	if not simulating or impulse == Vector3.ZERO:
		return
	var p := world_point
	if not p.is_finite():
		var fallback_idx := hit_idx if hit_idx >= 0 and hit_idx < bodies.size() else names.find("spine_03")
		p = body_transform(fallback_idx).origin
	var weights := PackedFloat32Array()
	weights.resize(bodies.size())
	var total := 0.0
	for i in bodies.size():
		var d: float = body_transform(i).origin.distance_to(p)
		var w := mass[i] * exp(-d * d / (2.0 * radius * radius))
		if i == hit_idx:
			w *= 2.2
		weights[i] = w
		total += w
	if total <= 1e-6:
		return
	for i in bodies.size():
		if weights[i] > 1e-5 * total:
			var imp_i := impulse * (weights[i] / total)
			var rid := bodies[i].get_rid()
			PhysicsServer3D.body_apply_central_impulse(rid, imp_i)
			var lever := (p - body_transform(i).origin).limit_length(0.18)
			PhysicsServer3D.body_apply_torque_impulse(rid, lever.cross(imp_i) * 0.35)
	# Subtle asymmetric shoulder/arm recoil on torso or head hits.
	if hit_idx >= 0 and hit_idx < bodies.size() and (limb[hit_idx] == 0 or limb[hit_idx] == 1):
		var torque_axis := Vector3.UP.cross(impulse.normalized())
		if torque_axis.length_squared() > 1e-4:
			torque_axis = torque_axis.normalized()
			var arm_mag := clampf(impulse.length() * 0.028, 0.4, 3.5)
			for arm_name in ["upperarm_l", "upperarm_r"]:
				var ai := names.find(arm_name)
				if ai >= 0:
					var asym := _recoil_rng.randf_range(0.75, 1.25)
					PhysicsServer3D.body_apply_torque_impulse(bodies[ai].get_rid(), torque_axis * (arm_mag * asym))


## Applies a radial blast impulse plus Lincoln Margison's opposing arm/leg rotational recoil.
func apply_blast_impulse(blast_origin: Vector3, strength: float, radius := 6.0, grounded := true) -> void:
	if not simulating or strength <= 0.0:
		return
	var pelvis_idx := names.find("pelvis")
	var pelvis_pos := body_transform(pelvis_idx).origin if pelvis_idx >= 0 else center_of_mass()
	var to_body := pelvis_pos - blast_origin
	var dist := to_body.length()
	if dist > radius:
		return
	var falloff := pow(clampf(1.0 - dist / maxf(radius, 0.1), 0.0, 1.0), 1.35)
	var horiz := Vector3(to_body.x, 0.0, to_body.z)
	var dir := (horiz.normalized() if horiz.length_squared() > 1e-5 else Vector3.FORWARD)
	var push_dir := (dir + Vector3.UP * 0.42).normalized()
	var total_imp := push_dir * (strength * falloff)
	for i in bodies.size():
		var w := mass[i] / maxf(total_mass, 1.0)
		PhysicsServer3D.body_apply_central_impulse(bodies[i].get_rid(), total_imp * w)
	var whip_axis := Vector3.UP.cross(dir).normalized()
	if whip_axis.length_squared() > 1e-4:
		var arm_torque := clampf(strength * falloff * 0.018, 0.5, 4.5)
		for arm_name in ["upperarm_l", "upperarm_r", "lowerarm_l", "lowerarm_r"]:
			var ai := names.find(arm_name)
			if ai >= 0:
				var asym := _recoil_rng.randf_range(0.7, 1.3)
				PhysicsServer3D.body_apply_torque_impulse(bodies[ai].get_rid(), whip_axis * (arm_torque * asym))
		if grounded:
			var leg_torque := clampf(strength * falloff * 0.025, 0.8, 6.0)
			for leg_name in ["thigh_l", "thigh_r", "calf_l", "calf_r"]:
				var li := names.find(leg_name)
				if li >= 0:
					var asym := _recoil_rng.randf_range(0.8, 1.2)
					PhysicsServer3D.body_apply_torque_impulse(bodies[li].get_rid(), -whip_axis * (leg_torque * asym))
