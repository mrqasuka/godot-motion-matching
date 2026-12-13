# Attaches rigged tactical combat boots + fitted cargo pants + clean upper torso onto Manny
# using CustomBody.attach (keeping base Manny assets, main.tscn, and custom_body.gd untouched).
extends RefCounted

const GEAR_GLB := "res://assets/tactical_gear/tactical_gear.glb"
const GEAR_SHADER := preload("res://shaders/snow/tactical_gear.gdshader")
const SNOW_NOR := "res://assets/snow_forest/textures/snow_02_nor_gl_2k.jpg"
const MUD_NOR := "res://assets/mud_meadow/textures/brown_mud_02_nor_gl_2k.jpg"


static func attach(player: Player, is_mud: bool, surface_depth := 0.075, combined := false) -> Array[ShaderMaterial]:
	var mats: Array[ShaderMaterial] = []
	if player == null or player.visual == null or player.visual.get_child_count() == 0:
		return mats
	if Mannequin.body_mesh != "":
		return mats
	if not ResourceLoader.exists(GEAR_GLB):
		return mats

	var manny: Node3D = player.visual.get_child(0)
	var bs := CustomBody.attach(manny, GEAR_GLB)
	if bs == null:
		return mats

	var nor_path := MUD_NOR if is_mud else SNOW_NOR
	var detail_tex: Texture2D = load(nor_path) if ResourceLoader.exists(nor_path) else null

	for mi: MeshInstance3D in bs.find_children("*", "MeshInstance3D", true, false):
		var nm := mi.name
		var part := 0
		if nm.contains("Boot"):
			part = 2
		elif nm.contains("Pants"):
			part = 1
		var mat := ShaderMaterial.new()
		mat.shader = GEAR_SHADER
		mat.set_shader_parameter("env_mode", 2 if combined else (1 if is_mud else 0))
		mat.set_shader_parameter("part_mode", part)
		mat.set_shader_parameter("surface_depth", surface_depth)
		if combined and ResourceLoader.exists(MUD_NOR):
			mat.set_shader_parameter("mud_detail_normal", load(MUD_NOR))
		if detail_tex != null:
			mat.set_shader_parameter("detail_normal", detail_tex)
		mi.material_override = mat
		mats.append(mat)
	return mats
