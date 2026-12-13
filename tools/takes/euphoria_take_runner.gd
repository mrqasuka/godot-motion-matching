# Renders scripted close-up visual verification takes of Euphoria ragdoll behaviors:
#   godot --path <wt> --write-movie <out.avi> --fixed-fps 60 --resolution 960x540 res://tools/takes/euphoria_take_runner.tscn -- take=<name>
# Takes: chest_shot, leg_shot, light_shove_recover, stair_tumble, bumper_hit, pachinko_drop, playground_tour
extends Node3D

const TAKES := {
	"chest_shot": {"npc_idx": 1, "length": 3.0, "fire_at": 0.4, "offset": Vector3(1.9, 1.35, -2.1), "look_y": 1.0},
	"leg_shot": {"npc_idx": 1, "length": 3.4, "fire_at": 0.4, "offset": Vector3(2.1, 1.25, -2.1), "look_y": 0.85},
	"light_shove_recover": {"npc_idx": 1, "length": 3.2, "fire_at": 0.4, "offset": Vector3(2.4, 1.35, -1.7), "look_y": 0.95},
	"stair_tumble": {"npc_idx": 0, "length": 3.8, "fire_at": 0.35, "offset": Vector3(3.6, 0.8, -2.8), "look_y": 0.65},
	"bumper_hit": {"npc_idx": 4, "length": 3.2, "fire_at": 0.1, "offset": Vector3(5.2, 2.2, 2.5), "look_y": 0.9},
	"pachinko_drop": {"npc_idx": 7, "length": 4.2, "fire_at": 0.25, "offset": Vector3(6.8, 1.6, -5.8), "look_y": 0.8},
	"playground_tour": {"npc_idx": 0, "length": 3.2, "fire_at": 0.1, "offset": Vector3(0.0, 12.0, -18.0), "look_y": 1.0},
}

var demo: Node3D
var take_name := "chest_shot"
var take: Dictionary
var npc_node: Player
var npc_rag
var cam: Camera3D
var t := 0.0
var fired := false


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("take="):
			take_name = a.trim_prefix("take=")
	take = TAKES.get(take_name, TAKES["chest_shot"])

	demo = (load("res://scenes/euphoria_demo.tscn") as PackedScene).instantiate()
	add_child(demo)
	await get_tree().process_frame
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	demo.show_overlay = false
	if demo.get("_hud_label") != null:
		demo._hud_label.visible = false
	if demo.get("_status_label") != null:
		demo._status_label.visible = false
	if demo.get("_crosshair") != null:
		demo._crosshair.visible = false

	var entry: Dictionary = demo.npcs[int(take["npc_idx"])]
	npc_node = entry["node"]
	npc_rag = entry["rag"]
	# Pause patrol so the target starts facing cleanly toward the camera.
	for c in npc_node.components:
		if "patrol" in c:
			c.patrol = false
	npc_rag.auto_getup = false

	cam = Camera3D.new()
	cam.fov = 48.0
	cam.top_level = true
	add_child(cam)
	cam.current = true
	_update_cam(1.0)
	print("VISUAL_TAKE ", take_name)


func _physics_process(dt: float) -> void:
	if npc_node == null or npc_rag == null:
		return
	t += dt
	if not fired and t >= float(take["fire_at"]):
		fired = true
		_fire_take()
	_update_cam(dt)
	if t >= float(take["length"]):
		get_tree().quit()


func _fire_take() -> void:
	var b = npc_rag.body
	match take_name:
		"chest_shot":
			var idx: int = b.names.find("spine_03")
			var pt: Vector3 = b.bone_world(idx).origin + Vector3(0.0, 0.0, -0.10)
			# NPC faces -Z (yaw=PI), so front chest shot pushes along +Z.
			npc_rag.apply_shot(idx, pt, Vector3(0.0, 0.0, 92.0))
		"leg_shot":
			var idx: int = b.names.find("thigh_l")
			var pt: Vector3 = b.bone_world(idx).origin
			npc_rag.apply_shot(idx, pt, Vector3(-0.15, 0.0, 1.0).normalized() * 98.0)
		"light_shove_recover":
			var p: Vector3 = npc_node.character.global_position
			npc_rag.apply_shove(Vector3(0.0, 0.0, 62.0), p + Vector3.UP * 1.25)
		"stair_tumble":
			var p: Vector3 = npc_node.character.global_position
			npc_rag.apply_shove(Vector3(0.0, 12.0, -155.0), p + Vector3.UP * 1.2)
		"bumper_hit":
			demo._launch_bumper_sled()
		"pachinko_drop":
			demo._drop_pachinko_npc()
		"playground_tour":
			demo._launch_bumper_sled()
			demo._drop_pachinko_npc()


func _update_cam(dt: float) -> void:
	if cam == null or npc_rag == null or npc_rag.body == null:
		return
	if take_name == "playground_tour":
		# 4 distinct wide angles (0.8s each) across all weird contraptions!
		var shots := [
			[Vector3(-9.0, 4.2, -5.5), Vector3(-16.0, 1.1, 0.5)],   # Car Bumper Lane
			[Vector3(7.5, 4.5, -14.5), Vector3(14.0, 1.4, -8.0)],  # Wipeout Sweeper
			[Vector3(7.5, 5.2, 4.5), Vector3(15.0, 2.4, 10.0)],    # Wrecking Ball Bridge
			[Vector3(-6.5, 8.2, 11.0), Vector3(-16.0, 3.8, 20.5)], # Giant Pachinko Slide
		]
		var idx := clampi(int(t / 0.8), 0, shots.size() - 1)
		cam.global_position = shots[idx][0]
		cam.look_at(shots[idx][1], Vector3.UP)
		return
	var pelvis: Vector3 = npc_rag.body.bone_world(npc_rag.body.names.find("pelvis")).origin if npc_rag.body.simulating else (npc_node.character.global_position + Vector3.UP * 0.9)
	var look_pt := Vector3(pelvis.x, maxf(pelvis.y, 0.35), pelvis.z)
	var want: Vector3 = look_pt + (take["offset"] as Vector3)
	cam.global_position = want if dt >= 0.5 else cam.global_position.lerp(want, 1.0 - exp(-dt * 8.0))
	cam.look_at(look_pt, Vector3.UP)
