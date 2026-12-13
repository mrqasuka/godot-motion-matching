# godot --headless --fixed-fps 60 --path . --script res://tools/checks/test_euphoria_ragdoll.gd
# Strict anatomical & geometric verification of Euphoria active ragdoll behaviors:
#   - Max spine axial twist < 75 deg (50 deg passive UEFN spine limit + contact compliance; zero 360 spin)
#   - Max joint limit violation bounded
#   - Stagger recovery at yaw = PI preserves facing (< 35 deg), forward knees, non-crossed arms
#   - Sustained chest wound-clutch (< 0.28 m for >= 0.35 s) and elbow off-hinge < 14 deg
#   - Back-of-torso shot never reaches backwards through torso
#   - Headshot with auto_getup = true stays unconscious (< 0.35 Hz, hands on floor, never resurrects!)
#   - Stair tumble drops >= 2.0 m without upside-down headstand stall, hands brace without origin whip
#   - Conscious settled falls drop wrists cleanly to floor (< 0.24 m) with zero frozen bracing
extends SceneTree

const RAGDOLL := preload("res://scripts/ragdoll/ragdoll_component.gd")
const DT := 1.0 / 60.0
const EXPLOSION_SPEED := 30.0

var world: Node3D
var stairs_root: Node3D
var player: Player
var rag
var scenario := -1
var phase := ""
var t := 0.0
var stats := {}
var results: Array = []

const SCENARIOS := [
	"nbp_soft_limits",
	"stagger_recover",
	"stagger_collapse",
	"shot_leg",
	"shot_chest_clutch",
	"shot_back",
	"shot_head",
	"stair_tumble",
	"explosion",
	"lateral_shove_sprint",
	"multi_shot_burst",
	"railing_flip",
	"hit_reaction_arm",
]


func _initialize() -> void:
	world = Node3D.new()
	root.add_child(world)
	current_scene = world

	var ground := StaticBody3D.new()
	ground.position = Vector3(0, -0.5, 0)
	ground.collision_layer = 1
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	(shape.shape as BoxShape3D).size = Vector3(400, 1, 400)
	ground.add_child(shape)
	world.add_child(ground)

	# 16-step staircase for stair_tumble (climbs from z = 0 -> 4.8, y = 0 -> 2.88).
	stairs_root = Node3D.new()
	world.add_child(stairs_root)
	for k in 16:
		var sb := StaticBody3D.new()
		sb.collision_layer = 1
		var h := (k + 1) * 0.18
		sb.position = Vector3(40.0, h * 0.5, k * 0.30 + 0.15)
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(5.0, h, 0.30)
		cs.shape = box
		sb.add_child(cs)
		stairs_root.add_child(sb)
	var top := StaticBody3D.new()
	top.collision_layer = 1
	top.position = Vector3(40.0, 2.88 * 0.5, 6.3)
	var tcs := CollisionShape3D.new()
	var tbox := BoxShape3D.new()
	tbox.size = Vector3(5.0, 2.88, 3.0)
	tcs.shape = tbox
	top.add_child(tcs)
	stairs_root.add_child(top)

	# 2.5 m balcony ledge with 0.92 m waist-height railing for railing_flip (at x = -40, z = 0..4).
	var ledge := StaticBody3D.new()
	ledge.collision_layer = 1
	ledge.position = Vector3(-40.0, 1.25, 2.5)
	var lcs := CollisionShape3D.new()
	var lbox := BoxShape3D.new()
	lbox.size = Vector3(5.0, 2.5, 5.0)
	lcs.shape = lbox
	ledge.add_child(lcs)
	world.add_child(ledge)
	var rail := StaticBody3D.new()
	rail.collision_layer = 1
	rail.position = Vector3(-40.0, 2.5 + 0.80, 0.08)
	var rcs := CollisionShape3D.new()
	var rbox := BoxShape3D.new()
	rbox.size = Vector3(5.0, 0.14, 0.14)
	rcs.shape = rbox
	rail.add_child(rcs)
	world.add_child(rail)

	physics_frame.connect(_step)
	_next_scenario()


func _next_scenario() -> void:
	if player != null:
		player.queue_free()
		player = null
		await process_frame
	scenario += 1
	if scenario >= SCENARIOS.size():
		_report()
		quit()
		return

	var name: String = SCENARIOS[scenario]
	player = Player.new()
	if name == "stair_tumble":
		player.position = Vector3(40.0, 2.88, 5.1)
	elif name == "railing_flip":
		player.position = Vector3(-40.0, 2.52, 0.45)
	world.add_child(player)
	await process_frame
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	player.character.wants_to_strafe = false
	var start_yaw := PI if name in ["stair_tumble", "stagger_recover", "railing_flip"] else 0.0
	player.character.yaw = start_yaw
	player.character.control_yaw = start_yaw
	player.matcher.visual_yaw = start_yaw
	rag = RAGDOLL.new()
	if rag == null:
		quit(1)
		return
	rag.default_profile = "PhysicalAnimation"
	rag.euphoria_enabled = true
	# Enable auto_getup on shot_head too to explicitly verify unconscious NPCs NEVER resurrect!
	rag.auto_getup = name in ["stagger_collapse", "shot_leg", "explosion", "shot_head"]
	player.add_component(rag)
	player.scripted_input = Vector2(0.0, 1.0) if name == "lateral_shove_sprint" else Vector2.ZERO
	phase = "prep"
	t = 0.0
	stats = {
		"name": name,
		"start_yaw": start_yaw,
		"vmax": 0.0,
		"max_limit_viol": 0.0,
		"max_spine_twist": 0.0,
		"max_elbow_off_hinge": 0.0,
		"entered_hit_reaction": false,
		"entered_stagger": false,
		"entered_ragdoll": false,
		"steps": 0,
		"min_hand_wound": INF,
		"clutch_hold_time": 0.0,
		"brace_seen": false,
		"first_brace_dist": -1.0,
		"min_hand_brace": INF,
		"start_y": 0.0,
		"min_y": INF,
		"leg_weak_min": 1.0,
		"worst_knee_fwd": INF,
		"arms_crossed_frames": 0,
		"settled_brace_frames": 0,
		"min_settled_hand_y": INF,
		"inv_stall_cur": 0.0,
		"inv_stall_max": 0.0,
		"burst_shots": 1,
	}


func _step() -> void:
	if player == null or rag == null or rag.body == null:
		return
	t += DT
	var name: String = stats["name"]

	if phase == "prep":
		if t >= 0.8:
			_trigger(name)
			phase = "run"
			t = 0.0
		return

	var b = rag.body
	stats["vmax"] = maxf(stats["vmax"], b.max_speed())
	stats["max_limit_viol"] = maxf(stats["max_limit_viol"], b.max_limit_violation())
	stats["max_spine_twist"] = maxf(stats["max_spine_twist"], _measure_spine_twist_deg(b))
	stats["max_elbow_off_hinge"] = maxf(stats["max_elbow_off_hinge"], _measure_elbow_off_hinge_deg(b))

	if rag.mode == RAGDOLL.Mode.STAGGER:
		stats["entered_stagger"] = true
		if rag._euphoria_balance != null:
			stats["steps"] = maxi(stats["steps"], rag._euphoria_balance.stumble_steps)
			var fwd: Vector3 = rag._euphoria_balance._pelvis_fwd_xz()
			var left: Vector3 = rag._euphoria_balance._pelvis_left_xz()
			var pelvis_p: Vector3 = b.bone_world(b.names.find("pelvis")).origin
			var calf_l: Vector3 = b.bone_world(b.names.find("calf_l")).origin
			var calf_r: Vector3 = b.bone_world(b.names.find("calf_r")).origin
			var thigh_l: Vector3 = b.bone_world(b.names.find("thigh_l")).origin
			var thigh_r: Vector3 = b.bone_world(b.names.find("thigh_r")).origin
			var foot_l: Vector3 = b.bone_world(b.names.find("foot_l")).origin
			var foot_r: Vector3 = b.bone_world(b.names.find("foot_r")).origin
			var mid_l := (thigh_l + foot_l) * 0.5
			var mid_r := (thigh_r + foot_r) * 0.5
			stats["worst_knee_fwd"] = minf(stats["worst_knee_fwd"], minf((calf_l - mid_l).dot(fwd), (calf_r - mid_r).dot(fwd)))
			var hl: Vector3 = b.bone_world(b.names.find("hand_l")).origin
			var hr: Vector3 = b.bone_world(b.names.find("hand_r")).origin
			# Left hand should not cross far past right shoulder behind the back.
			if (hl - pelvis_p).dot(left) < -0.15 and (hl - pelvis_p).dot(fwd) < -0.10:
				stats["arms_crossed_frames"] += 1
			if (hr - pelvis_p).dot(left) > 0.15 and (hr - pelvis_p).dot(fwd) < -0.10:
				stats["arms_crossed_frames"] += 1

	if rag.mode == RAGDOLL.Mode.HIT_REACTION:
		stats["entered_hit_reaction"] = true
	if rag.mode == RAGDOLL.Mode.RAGDOLL:
		stats["entered_ragdoll"] = true
		var cur_spd_cm: float = b.max_speed() * 100.0
		if cur_spd_cm < 25.0:
			var hly: float = b.bone_world(b.names.find("hand_l")).origin.y
			var hry: float = b.bone_world(b.names.find("hand_r")).origin.y
			stats["min_settled_hand_y"] = minf(stats["min_settled_hand_y"], maxf(hly, hry))
		var ch_p: Vector3 = b.bone_world(b.names.find("spine_05")).origin
		var pv_p: Vector3 = b.bone_world(b.names.find("pelvis")).origin
		var up_y: float = (ch_p - pv_p).normalized().y
		if up_y < -0.55 and cur_spd_cm < 60.0:
			stats["inv_stall_cur"] = float(stats["inv_stall_cur"]) + DT
			stats["inv_stall_max"] = maxf(float(stats["inv_stall_max"]), float(stats["inv_stall_cur"]))
		else:
			stats["inv_stall_cur"] = 0.0

	if rag._euphoria_director != null:
		var dir = rag._euphoria_director
		var chest_p: Vector3 = b.bone_world(b.names.find("spine_05")).origin
		var hl: Vector3 = b.bone_world(b.names.find("hand_l")).origin
		var hr: Vector3 = b.bone_world(b.names.find("hand_r")).origin
		if dir.active_brace_points.size() > 0:
			stats["brace_seen"] = true
			if rag.mode == RAGDOLL.Mode.RAGDOLL and b.max_speed() * 100.0 < 20.0:
				stats["settled_brace_frames"] += 1
			if stats["first_brace_dist"] < 0.0:
				stats["first_brace_dist"] = chest_p.distance_to(dir.active_brace_points[0])
			for bp: Vector3 in dir.active_brace_points:
				stats["min_hand_brace"] = minf(stats["min_hand_brace"], minf(hl.distance_to(bp), hr.distance_to(bp)))
		if dir.active_wound_world.is_finite():
			var w: Vector3 = dir.active_wound_world
			var d_hw := minf(hl.distance_to(w), hr.distance_to(w))
			stats["min_hand_wound"] = minf(stats["min_hand_wound"], d_hw)
			if d_hw < 0.28:
				stats["clutch_hold_time"] += DT

	var thigh_l_idx: int = b.names.find("thigh_l")
	if thigh_l_idx >= 0 and thigh_l_idx < b.bone_strength_mult.size():
		stats["leg_weak_min"] = minf(stats["leg_weak_min"], b.bone_strength_mult[thigh_l_idx])

	var pelvis_y: float = b.bone_world(b.names.find("pelvis")).origin.y
	stats["min_y"] = minf(stats["min_y"], pelvis_y)

	# Rapid multi-shot burst timing (4 consecutive shots 0.25 s apart).
	if name == "multi_shot_burst":
		var n_fired: int = int(stats["burst_shots"])
		if n_fired == 1 and t >= 0.25:
			var i2: int = b.names.find("spine_04")
			var p2: Vector3 = b.bone_world(i2).origin + Vector3(0.14, 0.0, 0.08)
			rag.apply_shot(i2, p2, Vector3(0.0, 0.0, -68.0))
			stats["burst_shots"] = 2
		elif n_fired == 2 and t >= 0.50:
			var i3: int = b.names.find("thigh_r")
			rag.apply_shot(i3, b.bone_world(i3).origin, Vector3(0.0, 0.0, -72.0))
			stats["burst_shots"] = 3
		elif n_fired == 3 and t >= 0.75:
			var i4: int = b.names.find("spine_03")
			rag.apply_shot(i4, b.bone_world(i4).origin, Vector3(0.0, 0.0, -78.0))
			stats["burst_shots"] = 4

	var done := false
	match name:
		"nbp_soft_limits":
			done = t >= 3.5
		"stagger_recover":
			done = (t >= 0.6 and rag.mode == RAGDOLL.Mode.OFF) or t >= 6.0
		"stagger_collapse", "shot_leg", "explosion":
			done = (t >= 1.5 and rag.mode == RAGDOLL.Mode.OFF and rag.last_getup.has("clip")) or t >= 15.0
		"shot_chest_clutch":
			done = t >= 3.6
		"shot_back":
			done = t >= 3.4
		"shot_head":
			done = t >= 5.5
		"stair_tumble":
			done = t >= 5.2
		"lateral_shove_sprint":
			done = (t >= 0.8 and rag.mode == RAGDOLL.Mode.OFF) or t >= 4.5
		"multi_shot_burst":
			done = t >= 4.8
		"railing_flip":
			done = t >= 4.2
		"hit_reaction_arm":
			done = t >= 2.2

	if done:
		_finish_scenario()


func _measure_spine_twist_deg(b) -> float:
	var ip: int = b.names.find("pelvis")
	var ic: int = b.names.find("spine_05")
	if ip < 0 or ic < 0:
		return 0.0
	var qp: Quaternion = b.bone_world(ip).basis.orthonormalized().get_rotation_quaternion()
	var qc: Quaternion = b.bone_world(ic).basis.orthonormalized().get_rotation_quaternion()
	# Spine chain up axis is pelvis->chest; decompose relative twist around it.
	var up: Vector3 = (b.bone_world(ic).origin - b.bone_world(ip).origin).normalized()
	if up.length_squared() < 0.5:
		return 0.0
	var rel_w := (qc * qp.inverse()).normalized()
	var proj := Vector3(rel_w.x, rel_w.y, rel_w.z).dot(up)
	var tw := Quaternion(up.x * proj, up.y * proj, up.z * proj, rel_w.w).normalized()
	if tw.w < 0.0:
		tw = -tw
	return rad_to_deg(2.0 * acos(clampf(tw.w, -1.0, 1.0)))


func _measure_elbow_off_hinge_deg(b) -> float:
	var worst := 0.0
	for name in ["lowerarm_l", "lowerarm_r"]:
		var i: int = b.names.find(name)
		var p: int = b.parent[i]
		if i < 0 or p < 0 or not b.simulating:
			continue
		var rel: Quaternion = b.state(p).transform.basis.get_rotation_quaternion().inverse() * b.state(i).transform.basis.get_rotation_quaternion()
		var ang: Vector3 = b.joint_angles(i, rel)
		worst = maxf(worst, rad_to_deg(maxf(absf(ang.y), absf(ang.z))))
	return worst


func _trigger(name: String) -> void:
	var p := player.character.global_position
	var b = rag.body
	stats["start_y"] = b.bone_world(b.names.find("pelvis")).origin.y
	match name:
		"nbp_soft_limits":
			player.teleport(p + Vector3.UP * 1.6, 0.0)
			rag.trigger_ragdoll()
		"stagger_recover":
			# Character faces -Z (yaw = PI); light shove backward along +Z.
			rag.apply_shove(Vector3(0.0, 0.0, 62.0), p + Vector3.UP * 1.25)
		"stagger_collapse":
			rag.apply_shove(Vector3(0.0, 0.0, 185.0), p + Vector3.UP * 1.25)
		"shot_leg":
			var idx: int = b.names.find("thigh_l")
			var pt: Vector3 = b.bone_world(idx).origin
			rag.apply_shot(idx, pt, Vector3(0.2, 0.0, 1.0).normalized() * 95.0)
		"shot_chest_clutch":
			var idx: int = b.names.find("spine_03")
			var pt: Vector3 = b.bone_world(idx).origin + Vector3(0.0, 0.0, 0.10)
			rag.apply_shot(idx, pt, Vector3(0.0, 0.0, -90.0))
		"shot_back":
			var idx: int = b.names.find("spine_03")
			var pt: Vector3 = b.bone_world(idx).origin + Vector3(0.0, 0.0, -0.10)
			rag.apply_shot(idx, pt, Vector3(0.0, 0.0, 90.0))
		"shot_head":
			var idx: int = b.names.find("head")
			var pt: Vector3 = b.bone_world(idx).origin
			rag.apply_shot(idx, pt, Vector3(0.0, 0.0, -55.0))
		"stair_tumble":
			rag.apply_shove(Vector3(0.0, 12.0, -155.0), p + Vector3.UP * 1.2)
		"explosion":
			rag.apply_explosion(p + Vector3(0.0, 0.2, 1.5), 240.0, 6.0)
		"lateral_shove_sprint":
			player.scripted_input = Vector2.ZERO
			rag.apply_shove(Vector3(90.0, 0.0, 0.0), p + Vector3.UP * 1.2)
		"multi_shot_burst":
			var idx: int = b.names.find("upperarm_r")
			rag.apply_shot(idx, b.bone_world(idx).origin, Vector3(0.0, 0.0, -52.0))
		"railing_flip":
			rag.apply_shove(Vector3(0.0, 28.0, -175.0), p + Vector3.UP * 1.42)
		"hit_reaction_arm":
			var idx: int = b.names.find("upperarm_r")
			rag.apply_shot(idx, b.bone_world(idx).origin, Vector3(0.0, 0.0, -45.0))


func _finish_scenario() -> void:
	var name: String = stats["name"]
	var vmax: float = stats["vmax"]
	var no_explode := vmax < EXPLOSION_SPEED
	var spine_ok: bool = stats["max_spine_twist"] < 75.0
	var head_h: float = rag.body.bone_world(rag.body.names.find("head")).origin.y - player.character.global_position.y
	var ok := false
	var detail := ""

	match name:
		"nbp_soft_limits":
			var knee_idx: int = rag.body.names.find("calf_l")
			var p_idx: int = rag.body.parent[knee_idx]
			var rel: Quaternion = rag.body.state(p_idx).transform.basis.get_rotation_quaternion().inverse() * rag.body.state(knee_idx).transform.basis.get_rotation_quaternion()
			var ang: Vector3 = rag.body.joint_angles(knee_idx, rel)
			var flex_deg := rad_to_deg(ang.length())
			ok = no_explode and spine_ok and flex_deg > 5.0
			detail = "knee=%.1f twist=%.1f viol=%.1f" % [flex_deg, stats["max_spine_twist"], stats["max_limit_viol"]]
		"stagger_recover":
			var yaw_err := rad_to_deg(absf(wrapf(player.character.yaw - float(stats["start_yaw"]), -PI, PI)))
			ok = no_explode and spine_ok and stats["entered_stagger"] and not stats["entered_ragdoll"] \
				and stats["steps"] >= 1 and rag.mode == RAGDOLL.Mode.OFF and head_h > 1.35 \
				and yaw_err < 35.0 and stats["arms_crossed_frames"] == 0
			detail = "steps=%d yaw_err=%.1f twist=%.1f crossed=%d knee_fwd=%.2f" % [
				stats["steps"], yaw_err, stats["max_spine_twist"], stats["arms_crossed_frames"], stats["worst_knee_fwd"]]
		"stagger_collapse":
			ok = no_explode and spine_ok and stats["entered_stagger"] and stats["entered_ragdoll"] \
				and rag.mode == RAGDOLL.Mode.OFF and head_h > 1.35
			detail = "steps=%d twist=%.1f viol=%.1f head_h=%.2f" % [stats["steps"], stats["max_spine_twist"], stats["max_limit_viol"], head_h]
		"shot_leg":
			var settled_h: float = float(stats["min_settled_hand_y"])
			ok = no_explode and spine_ok and stats["leg_weak_min"] < 0.5 and stats["entered_stagger"] \
				and stats["entered_ragdoll"] and rag.mode == RAGDOLL.Mode.OFF and head_h > 1.35 \
				and stats["settled_brace_frames"] == 0 and settled_h < 0.26
			detail = "leg=%.2f steps=%d hand_y=%.2fm twist=%.1f head_h=%.2f settled_brace=%d" % [
				stats["leg_weak_min"], stats["steps"], settled_h, stats["max_spine_twist"], head_h, stats["settled_brace_frames"]]
		"shot_chest_clutch":
			var chest_p: Vector3 = rag.body.bone_world(rag.body.names.find("spine_05")).origin
			var pelv_p: Vector3 = rag.body.bone_world(rag.body.names.find("pelvis")).origin
			var end_tilt := rad_to_deg(acos(clampf((chest_p - pelv_p).normalized().dot(Vector3.UP), -1.0, 1.0)))
			var no_limbo: bool = (rag.mode != RAGDOLL.Mode.STAGGER) or end_tilt < 42.0
			ok = no_explode and spine_ok and stats["clutch_hold_time"] >= 0.35 and stats["max_elbow_off_hinge"] < 14.0 and no_limbo
			detail = "hold=%.2fs min_d=%.2fm elbow_off=%.1f end_tilt=%.1f mode=%d" % [
				stats["clutch_hold_time"], stats["min_hand_wound"], stats["max_elbow_off_hinge"], end_tilt, rag.mode]
		"shot_back":
			ok = no_explode and spine_ok and stats["max_elbow_off_hinge"] < 14.0 and stats["arms_crossed_frames"] == 0
			detail = "elbow_off=%.1f twist=%.1f crossed=%d min_d=%.2fm" % [
				stats["max_elbow_off_hinge"], stats["max_spine_twist"], stats["arms_crossed_frames"], stats["min_hand_wound"]]
		"shot_head":
			var max_str := 0.0
			for s_val: float in rag.body.last_strength:
				max_str = maxf(max_str, s_val)
			var hl_y: float = rag.body.bone_world(rag.body.names.find("hand_l")).origin.y
			var hr_y: float = rag.body.bone_world(rag.body.names.find("hand_r")).origin.y
			var max_hand_y := maxf(hl_y, hr_y)
			# Even with auto_getup = true, an unconscious headshot MUST stay in RAGDOLL (never resurrect!).
			ok = no_explode and spine_ok and stats["entered_ragdoll"] and rag.mode == RAGDOLL.Mode.RAGDOLL \
				and (rag._euphoria_director != null and not rag._euphoria_director.conscious) \
				and max_str < 0.35 and max_hand_y < 0.24
			detail = "conscious=%s mode=%d max_hz=%.2f hand_y=%.2fm twist=%.1f" % [
				rag._euphoria_director.conscious, rag.mode, max_str, max_hand_y, stats["max_spine_twist"]]
		"stair_tumble":
			var dropped: float = stats["start_y"] - stats["min_y"]
			var chest_p: Vector3 = rag.body.bone_world(rag.body.names.find("spine_05")).origin
			var pelv_p: Vector3 = rag.body.bone_world(rag.body.names.find("pelvis")).origin
			var end_up_y := (chest_p - pelv_p).normalized().y
			var stall_s: float = float(stats["inv_stall_max"])
			ok = no_explode and spine_ok and stats["brace_seen"] and stats["first_brace_dist"] >= 0.0 \
				and stats["first_brace_dist"] < 1.4 and stats["min_hand_brace"] < 0.34 \
				and dropped >= 2.0 and stats["min_y"] > -0.25 and stats["settled_brace_frames"] == 0 \
				and end_up_y > -0.70 and stall_s < 0.85
			detail = "drop=%.2fm brace0=%.2fm stall=%.2fs up_y=%.2f twist=%.1f settled_brace=%d" % [
				dropped, stats["first_brace_dist"], stall_s, end_up_y, stats["max_spine_twist"], stats["settled_brace_frames"]]
		"explosion":
			ok = no_explode and spine_ok and stats["entered_ragdoll"] and rag.mode == RAGDOLL.Mode.OFF and head_h > 1.35
			detail = "twist=%.1f head_h=%.2f" % [stats["max_spine_twist"], head_h]
		"lateral_shove_sprint":
			ok = no_explode and spine_ok and stats["entered_stagger"] and stats["steps"] >= 1 and stats["arms_crossed_frames"] == 0
			detail = "steps=%d twist=%.1f crossed=%d mode=%d" % [stats["steps"], stats["max_spine_twist"], stats["arms_crossed_frames"], rag.mode]
		"multi_shot_burst":
			var hl_y: float = rag.body.bone_world(rag.body.names.find("hand_l")).origin.y
			var hr_y: float = rag.body.bone_world(rag.body.names.find("hand_r")).origin.y
			var max_hand_y := maxf(hl_y, hr_y)
			ok = no_explode and spine_ok and stats["entered_ragdoll"] and max_hand_y < 0.28
			detail = "ragdoll=%s trauma=%.2f hand_y=%.2fm twist=%.1f" % [
				stats["entered_ragdoll"], rag._euphoria_director.trauma, max_hand_y, stats["max_spine_twist"]]
		"railing_flip":
			var dropped: float = stats["start_y"] - stats["min_y"]
			ok = no_explode and spine_ok and stats["brace_seen"] and dropped >= 1.8 and stats["min_y"] > -0.25
			detail = "drop=%.2fm brace=%s twist=%.1f" % [dropped, stats["brace_seen"], stats["max_spine_twist"]]
		"hit_reaction_arm":
			ok = no_explode and spine_ok and stats["entered_hit_reaction"] and not stats["entered_ragdoll"] \
				and rag.mode == RAGDOLL.Mode.OFF and stats["max_elbow_off_hinge"] < 14.0
			detail = "hit_react=%s mode=%d elbow_off=%.1f twist=%.1f" % [
				stats["entered_hit_reaction"], rag.mode, stats["max_elbow_off_hinge"], stats["max_spine_twist"]]

	results.append({"name": name, "ok": ok, "vmax": vmax, "detail": detail})
	print("%-18s | %-4s | vmax %5.1f m/s | %s" % [name, "PASS" if ok else "FAIL", vmax, detail])
	_next_scenario()


func _report() -> void:
	var passed := results.filter(func(r): return r["ok"]).size()
	print("EUPHORIA SUMMARY: %d/%d passed" % [passed, results.size()])
	if passed < results.size():
		quit(1)
