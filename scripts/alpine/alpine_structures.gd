# Alpine Logging Outpost realistic structures & tactical cover yard:
#   - Open-sided timber Logging Shed built with 2K scanned weathered planks, rusty corrugated iron,
#     snow drifts, layered lumber bundles, generator, drums, tool chest, ladder, & warm work lantern
#   - NW elevated timber Lookout Tower with walkable stairs, railings, hip roof, deck crates & lantern
#   - 6 gnarled 16-sided pine log piles with concentric annual-ring end-grain & timber retaining stakes
#   - 5 slumped burlap sandbag barricades (2K scanned hessian_380) with timber revetment stakes
#   - Dense clusters of 16 Poly Haven CC0 2K glTF props (military/wooden crates, steel drums,
#     ammo boxes, jerrycans, concrete road barriers, generator, tool chests, axe, stumps, boulders)
class_name AlpineStructures
extends Node3D

const ALPINE_TERRAIN := preload("res://scripts/alpine/alpine_terrain.gd")
const WEATHERED_PBR := preload("res://shaders/alpine/weathered_pbr.gdshader")
const WEATHERED_PBR_DOUBLE := preload("res://shaders/alpine/weathered_pbr_double.gdshader")
const LOG_ENDGRAIN := preload("res://shaders/alpine/log_endgrain.gdshader")
const PROP_SNOW_WEATHER := preload("res://shaders/alpine/prop_snow_weather.gdshader")

const SNOW_TEX := "res://assets/snow_forest/textures/"
const ALPINE_TEX := "res://assets/alpine_outpost/textures/"
const MODEL_DIR := "res://assets/alpine_outpost/models/"

const MODEL_PATHS := {
	"crate_1": "wooden_crate_01/wooden_crate_01_2k.gltf",
	"crate_2": "wooden_crate_02/wooden_crate_02_2k.gltf",
	"mil_crate": "wooden_military_crate/wooden_military_crate_2k.gltf",
	"old_mil": "old_military_crate/old_military_crate_2k.gltf",
	"ammo": "ammo_box/ammo_box_2k.gltf",
	"barrel_1": "Barrel_01/Barrel_01_2k.gltf",
	"barrel_2": "Barrel_02/Barrel_02_2k.gltf",
	"jerrycan": "metal_jerrycan_green/metal_jerrycan_green_2k.gltf",
	"generator": "portable_generator/portable_generator_2k.gltf",
	"stump": "tree_stump_01/tree_stump_01_2k.gltf",
	"boulder": "boulder_01/boulder_01_2k.gltf",
	"ladder": "wooden_ladder/wooden_ladder_2k.gltf",
	"lantern": "Lantern_01/Lantern_01_2k.gltf",
	"barrier": "concrete_road_barrier/concrete_road_barrier_2k.gltf",
	"tool_chest": "metal_tool_chest/metal_tool_chest_2k.gltf",
	"axe": "wooden_axe/wooden_axe_2k.gltf",
	"table": "wooden_table_02/wooden_table_02_2k.gltf",
	"toolbox": "metal_toolbox/metal_toolbox_2k.gltf",
	"handsaw": "handsaw_wood/handsaw_wood_2k.gltf",
	"bucket": "wooden_bucket_01/wooden_bucket_01_2k.gltf",
	"tyre": "old_tyre/old_tyre_2k.gltf",
	"spade": "rusted_spade_01/rusted_spade_01_2k.gltf",
	"hand_truck": "hand_truck/hand_truck_2k.gltf",
	"propane": "propane_tank/propane_tank_2k.gltf",
	"stove": "barrel_stove/barrel_stove_2k.gltf",
}

var _blocked_boxes: Array[Dictionary] = []
var _models := {}
var _model_aabbs := {}
var _prop_mat_cache := {}

var _timber_mat: ShaderMaterial
var _timber_vert_mat: ShaderMaterial
var _timber_sheltered_mat: ShaderMaterial
var _timber_vert_sheltered_mat: ShaderMaterial
var _lumber_mat: ShaderMaterial
var _lumber_outdoor_mat: ShaderMaterial
var _log_bark_mat: ShaderMaterial
var _log_end_mat: ShaderMaterial
var _corrugated_mat: ShaderMaterial
var _roof_snow_mat: StandardMaterial3D
var _sandbag_mat: ShaderMaterial
var _plinth_mat: ShaderMaterial
var _iron_mat: StandardMaterial3D
var _sawdust_mat: StandardMaterial3D
var _snow_albedo_tex: Texture2D
var _snow_normal_tex: Texture2D


func build_all(terrain: ALPINE_TERRAIN) -> void:
	_init_materials()
	_preload_models()

	# Hero Structures (tightened into cohesive outpost clearing)
	_build_logging_shed(Vector3(20.5, 0.0, 15.0), -0.22)
	_build_lookout_tower(Vector3(-18.5, 0.0, -10.5), 0.68, terrain)

	# Purpose-Built Traversal & Logging Showcase Architecture
	_build_sawmill_dock_complex(Vector3(6.2, 0.0, 16.5), -0.18)
	_build_crate_parkour_stack(Vector3(12.2, 0.0, 25.0), 0.22)
	_build_slide_gantry("SlideGantry_Yard", Vector3(-0.4, 0.0, 21.6), 1.38)
	_build_slide_trunk_arch("SlideTrunk_Glade", Vector3(-12.5, 0.0, 10.5), 0.35)
	_build_traversal_fences_and_hurdles(terrain)

	# 6 Stacked Pine Log Piles with timber stakes & growth-ring sawn ends (traversable Mantle)
	_build_log_pile("LogPile_North", Vector3(4.5, 0.0, 4.5), 0.65, 4.2, 4)
	_build_log_pile("LogPile_NE", Vector3(20.5, 0.0, 4.0), 0.08, 4.4, 4)
	_build_log_pile("LogPile_South", Vector3(6.5, 0.0, 28.0), -0.52, 4.2, 4)
	_build_log_pile("LogPile_SE", Vector3(22.5, 0.0, 27.5), 0.48, 3.8, 3)
	_build_log_pile("LogPile_WestSnow", Vector3(-13.5, 0.0, 16.2), 0.18, 3.8, 3)
	_build_log_pile("LogPile_ShedEast", Vector3(25.8, 0.0, 7.5), 1.38, 3.6, 3)

	# 5 Slumped Burlap Sandbag Barricades with timber revetment stakes (traversable Mantle)
	_build_sandbag_l("Barricade_West", Vector3(-6.2, 0.0, 25.5), -0.22, 4.0, 2.8)
	_build_sandbag_l("Barricade_North", Vector3(2.8, 0.0, 6.2), -2.25, 3.8, 2.6)
	_build_sandbag_wall("Barricade_Inner", Vector3(15.2, 0.0, 9.8), 0.48, 3.4)
	_build_sandbag_l("Barricade_South", Vector3(1.8, 0.0, 29.8), 0.14, 3.8, 2.8)
	_build_sandbag_wall("Barricade_RoadSW", Vector3(-18.8, 0.0, 29.2), -0.78, 3.0)

	# Concrete Road Barriers (Hurdle-sized BoxShape3D)
	_build_checkpoint_barriers()

	# Dense Realistic Tactical & Logging Prop Clusters + Workbenches + Woodchip Piles
	_build_prop_clusters(terrain)


func is_blocked(x: float, z: float) -> bool:
	var p := Vector2(x, z)
	for box: Dictionary in _blocked_boxes:
		var rel := (p - (box.center as Vector2)).rotated(-float(box.rot))
		var half: Vector2 = box.half
		if absf(rel.x) < half.x and absf(rel.y) < half.y:
			return true
	return false


func _register_blocker(cx: float, cz: float, hx: float, hz: float, rot_y: float) -> void:
	_blocked_boxes.append({
		"center": Vector2(cx, cz),
		"half": Vector2(hx, hz),
		"rot": rot_y,
	})


func _init_materials() -> void:
	_snow_albedo_tex = load(SNOW_TEX + "snow_02_diff_2k.jpg")
	_snow_normal_tex = load(SNOW_TEX + "snow_02_nor_gl_2k.jpg")

	_timber_mat = ShaderMaterial.new()
	_timber_mat.shader = WEATHERED_PBR
	_timber_mat.set_shader_parameter("albedo_tex", load(ALPINE_TEX + "weathered_brown_planks_diff_2k.jpg"))
	_timber_mat.set_shader_parameter("normal_tex", load(ALPINE_TEX + "weathered_brown_planks_nor_gl_2k.jpg"))
	_timber_mat.set_shader_parameter("rough_tex", load(ALPINE_TEX + "weathered_brown_planks_rough_2k.jpg"))
	_timber_mat.set_shader_parameter("snow_albedo", _snow_albedo_tex)
	_timber_mat.set_shader_parameter("snow_normal", _snow_normal_tex)
	_timber_mat.set_shader_parameter("tint", Color(0.74, 0.70, 0.65))
	_timber_mat.set_shader_parameter("uv_scale", Vector2(0.55, 0.55))
	_timber_mat.set_shader_parameter("uv_rotate_90", false)
	_timber_mat.set_shader_parameter("normal_depth", 1.35)
	_timber_mat.set_shader_parameter("spec_val", 0.24)
	_timber_mat.set_shader_parameter("frost_amount", 0.42)
	_timber_mat.set_shader_parameter("frost_min_y", 0.45)
	_timber_mat.set_shader_parameter("mud_height", 0.34)
	_timber_mat.set_shader_parameter("mud_strength", 0.76)
	_timber_mat.set_shader_parameter("use_vertex_color", false)
	_timber_mat.set_shader_parameter("use_triplanar", true)

	# Vertical wood grain material for outdoor structural columns, posts, king posts & newels
	_timber_vert_mat = _timber_mat.duplicate() as ShaderMaterial
	_timber_vert_mat.set_shader_parameter("uv_rotate_90", true)
	_timber_vert_mat.set_shader_parameter("uv_scale", Vector2(0.45, 0.65))

	# Sheltered zero-snow timber materials for under-roof Logging Shed interior framing & braces
	_timber_sheltered_mat = _timber_mat.duplicate() as ShaderMaterial
	_timber_sheltered_mat.set_shader_parameter("frost_amount", 0.0)
	_timber_vert_sheltered_mat = _timber_vert_mat.duplicate() as ShaderMaterial
	_timber_vert_sheltered_mat.set_shader_parameter("frost_amount", 0.0)

	_lumber_mat = ShaderMaterial.new()
	_lumber_mat.shader = WEATHERED_PBR
	_lumber_mat.set_shader_parameter("albedo_tex", load(ALPINE_TEX + "weathered_brown_planks_diff_2k.jpg"))
	_lumber_mat.set_shader_parameter("normal_tex", load(ALPINE_TEX + "weathered_brown_planks_nor_gl_2k.jpg"))
	_lumber_mat.set_shader_parameter("rough_tex", load(ALPINE_TEX + "weathered_brown_planks_rough_2k.jpg"))
	_lumber_mat.set_shader_parameter("snow_albedo", _snow_albedo_tex)
	_lumber_mat.set_shader_parameter("snow_normal", _snow_normal_tex)
	_lumber_mat.set_shader_parameter("tint", Color(0.94, 0.82, 0.66))
	_lumber_mat.set_shader_parameter("uv_scale", Vector2(0.75, 0.75))
	_lumber_mat.set_shader_parameter("normal_depth", 1.10)
	_lumber_mat.set_shader_parameter("spec_val", 0.14)
	_lumber_mat.set_shader_parameter("rough_mul", 1.25)
	_lumber_mat.set_shader_parameter("frost_amount", 0.0)
	_lumber_mat.set_shader_parameter("mud_height", 0.14)
	_lumber_mat.set_shader_parameter("mud_strength", 0.42)
	_lumber_mat.set_shader_parameter("use_vertex_color", false)
	_lumber_mat.set_shader_parameter("use_triplanar", true)

	# Outdoor lumber stacks accumulate real snow on top and stay weathered/muted
	_lumber_outdoor_mat = _lumber_mat.duplicate() as ShaderMaterial
	_lumber_outdoor_mat.set_shader_parameter("tint", Color(0.80, 0.70, 0.58))
	_lumber_outdoor_mat.set_shader_parameter("frost_amount", 0.88)
	_lumber_outdoor_mat.set_shader_parameter("frost_min_y", 0.30)

	_log_bark_mat = ShaderMaterial.new()
	_log_bark_mat.shader = WEATHERED_PBR
	_log_bark_mat.set_shader_parameter("albedo_tex", load(SNOW_TEX + "pine_bark_diff_2k.jpg"))
	_log_bark_mat.set_shader_parameter("normal_tex", load(SNOW_TEX + "pine_bark_nor_gl_2k.jpg"))
	_log_bark_mat.set_shader_parameter("rough_tex", load(SNOW_TEX + "pine_bark_rough_2k.jpg"))
	_log_bark_mat.set_shader_parameter("snow_albedo", _snow_albedo_tex)
	_log_bark_mat.set_shader_parameter("snow_normal", _snow_normal_tex)
	_log_bark_mat.set_shader_parameter("tint", Color(0.84, 0.80, 0.76))
	_log_bark_mat.set_shader_parameter("uv_scale", Vector2(1.0, 1.0))
	_log_bark_mat.set_shader_parameter("normal_depth", 1.55)
	_log_bark_mat.set_shader_parameter("spec_val", 0.22)
	_log_bark_mat.set_shader_parameter("frost_amount", 0.78)
	_log_bark_mat.set_shader_parameter("frost_min_y", 0.42)
	_log_bark_mat.set_shader_parameter("mud_height", 0.26)
	_log_bark_mat.set_shader_parameter("mud_strength", 0.68)
	_log_bark_mat.set_shader_parameter("use_vertex_color", true)
	_log_bark_mat.set_shader_parameter("use_triplanar", false)

	_log_end_mat = ShaderMaterial.new()
	_log_end_mat.shader = LOG_ENDGRAIN
	_log_end_mat.set_shader_parameter("bark_normal", load(SNOW_TEX + "pine_bark_nor_gl_2k.jpg"))

	_corrugated_mat = ShaderMaterial.new()
	_corrugated_mat.shader = WEATHERED_PBR_DOUBLE
	_corrugated_mat.set_shader_parameter("albedo_tex", load(ALPINE_TEX + "rusty_corrugated_iron_diff_2k.jpg"))
	_corrugated_mat.set_shader_parameter("normal_tex", load(ALPINE_TEX + "rusty_corrugated_iron_nor_gl_2k.jpg"))
	_corrugated_mat.set_shader_parameter("rough_tex", load(ALPINE_TEX + "rusty_corrugated_iron_rough_2k.jpg"))
	_corrugated_mat.set_shader_parameter("tint", Color(0.82, 0.84, 0.86))
	_corrugated_mat.set_shader_parameter("uv_scale", Vector2(3.5, 1.8))
	_corrugated_mat.set_shader_parameter("normal_depth", 1.45)
	_corrugated_mat.set_shader_parameter("metallic_val", 0.64)
	_corrugated_mat.set_shader_parameter("frost_amount", 0.46)

	_roof_snow_mat = StandardMaterial3D.new()
	_roof_snow_mat.albedo_texture = _snow_albedo_tex
	_roof_snow_mat.normal_enabled = true
	_roof_snow_mat.normal_texture = _snow_normal_tex
	_roof_snow_mat.roughness_texture = load(SNOW_TEX + "snow_02_rough_2k.jpg")
	_roof_snow_mat.albedo_color = Color(0.76, 0.80, 0.86)
	_roof_snow_mat.roughness = 0.88
	_roof_snow_mat.uv1_scale = Vector3(3.0, 3.0, 3.0)

	_sandbag_mat = ShaderMaterial.new()
	_sandbag_mat.shader = WEATHERED_PBR
	_sandbag_mat.set_shader_parameter("albedo_tex", load(ALPINE_TEX + "hessian_380_diff_2k.jpg"))
	_sandbag_mat.set_shader_parameter("normal_tex", load(ALPINE_TEX + "hessian_380_nor_gl_2k.jpg"))
	_sandbag_mat.set_shader_parameter("rough_tex", load(ALPINE_TEX + "hessian_380_rough_2k.jpg"))
	_sandbag_mat.set_shader_parameter("snow_albedo", _snow_albedo_tex)
	_sandbag_mat.set_shader_parameter("snow_normal", _snow_normal_tex)
	_sandbag_mat.set_shader_parameter("tint", Color(0.52, 0.48, 0.40))
	_sandbag_mat.set_shader_parameter("uv_scale", Vector2(2.6, 2.0))
	_sandbag_mat.set_shader_parameter("normal_depth", 1.50)
	_sandbag_mat.set_shader_parameter("spec_val", 0.16)
	_sandbag_mat.set_shader_parameter("rough_mul", 1.15)
	_sandbag_mat.set_shader_parameter("frost_amount", 0.56)
	_sandbag_mat.set_shader_parameter("frost_min_y", 0.68)
	_sandbag_mat.set_shader_parameter("mud_height", 0.36)
	_sandbag_mat.set_shader_parameter("mud_strength", 0.82)
	_sandbag_mat.set_shader_parameter("use_vertex_color", true)
	_sandbag_mat.set_shader_parameter("use_triplanar", false)

	_plinth_mat = ShaderMaterial.new()
	_plinth_mat.shader = WEATHERED_PBR
	_plinth_mat.set_shader_parameter("albedo_tex", load(SNOW_TEX + "dirty_trampled_snow.png"))
	_plinth_mat.set_shader_parameter("normal_tex", load("res://assets/mud_meadow/textures/brown_mud_02_nor_gl_2k.jpg"))
	_plinth_mat.set_shader_parameter("rough_tex", load("res://assets/mud_meadow/textures/brown_mud_02_rough_2k.jpg"))
	_plinth_mat.set_shader_parameter("snow_albedo", _snow_albedo_tex)
	_plinth_mat.set_shader_parameter("snow_normal", _snow_normal_tex)
	_plinth_mat.set_shader_parameter("tint", Color(0.30, 0.31, 0.32))
	_plinth_mat.set_shader_parameter("uv_scale", Vector2(1.5, 1.5))
	_plinth_mat.set_shader_parameter("normal_depth", 1.35)
	_plinth_mat.set_shader_parameter("spec_val", 0.22)
	_plinth_mat.set_shader_parameter("frost_amount", 0.22)
	_plinth_mat.set_shader_parameter("mud_height", 0.24)
	_plinth_mat.set_shader_parameter("mud_strength", 0.78)
	_plinth_mat.set_shader_parameter("use_vertex_color", false)
	_plinth_mat.set_shader_parameter("use_triplanar", true)

	_iron_mat = StandardMaterial3D.new()
	_iron_mat.albedo_color = Color(0.11, 0.11, 0.12)
	_iron_mat.metallic = 0.78
	_iron_mat.roughness = 0.56

	_sawdust_mat = StandardMaterial3D.new()
	if ResourceLoader.exists(ALPINE_TEX + "woodchips_diff_1k.jpg"):
		_sawdust_mat.albedo_texture = load(ALPINE_TEX + "woodchips_diff_1k.jpg")
		_sawdust_mat.normal_enabled = true
		_sawdust_mat.normal_texture = load(ALPINE_TEX + "woodchips_nor_gl_1k.jpg")
		_sawdust_mat.roughness_texture = load(ALPINE_TEX + "woodchips_rough_1k.jpg")
		_sawdust_mat.albedo_color = Color(0.90, 0.85, 0.78)
		_sawdust_mat.uv1_scale = Vector3(2.2, 2.2, 2.2)
	else:
		_sawdust_mat.albedo_texture = load(SNOW_TEX + "pine_bark_diff_2k.jpg")
		_sawdust_mat.normal_enabled = true
		_sawdust_mat.normal_texture = load(SNOW_TEX + "pine_bark_nor_gl_2k.jpg")
		_sawdust_mat.albedo_color = Color(0.68, 0.52, 0.32)
		_sawdust_mat.uv1_scale = Vector3(2.8, 2.8, 2.8)
	_sawdust_mat.roughness = 0.92


func _preload_models() -> void:
	for key: String in MODEL_PATHS:
		var path: String = MODEL_DIR + String(MODEL_PATHS[key])
		if ResourceLoader.exists(path):
			var ps := load(path) as PackedScene
			if ps != null:
				_models[key] = ps
				var tmp := ps.instantiate() as Node3D
				_model_aabbs[key] = _merged_aabb(tmp)
				tmp.free()


func _weather_material_for(key: String, orig: StandardMaterial3D, sheltered: bool) -> ShaderMaterial:
	var cache_key := "%s_%d_%d" % [key, orig.get_instance_id(), 1 if sheltered else 0]
	if _prop_mat_cache.has(cache_key):
		return _prop_mat_cache[cache_key]

	var sm := ShaderMaterial.new()
	sm.shader = PROP_SNOW_WEATHER
	if orig.albedo_texture != null:
		sm.set_shader_parameter("albedo_tex", orig.albedo_texture)
	if orig.normal_texture != null:
		sm.set_shader_parameter("normal_tex", orig.normal_texture)
	if orig.roughness_texture != null:
		sm.set_shader_parameter("rough_tex", orig.roughness_texture)
	if orig.metallic_texture != null:
		sm.set_shader_parameter("metal_tex", orig.metallic_texture)
	sm.set_shader_parameter("snow_albedo", _snow_albedo_tex)
	sm.set_shader_parameter("snow_normal", _snow_normal_tex)

	var tint := orig.albedo_color
	var desat := 0.12
	var r_add := 0.08
	var snow_amt := 0.0 if sheltered else 0.80
	var mud_s := 0.42 if sheltered else 0.62

	match key:
		"tool_chest":
			# Weathered matte industrial olive-slate field tool chest (readable detail, not crushed black)
			tint = orig.albedo_color * Color(0.62, 0.66, 0.60)
			desat = 0.64
			r_add = 0.20
			snow_amt = 0.0 if sheltered else 0.62
		"generator":
			# Rugged weathered field ochre-olive generator
			tint = orig.albedo_color * Color(0.76, 0.72, 0.60)
			desat = 0.36
			r_add = 0.18
			snow_amt = 0.0 if sheltered else 0.70
		"barrel_1":
			# Muted weathered rusty steel drum (no primary-red arcade look; snow caps flat lid outdoors)
			tint = orig.albedo_color * Color(0.64, 0.54, 0.48)
			desat = 0.58
			r_add = 0.24
			snow_amt = 0.0 if sheltered else 0.90
		"barrel_2":
			# Matte dark weathered industrial slate steel drum (zero glossy plastic blue!)
			tint = orig.albedo_color * Color(0.46, 0.50, 0.52)
			desat = 0.80
			r_add = 0.36
			snow_amt = 0.0 if sheltered else 0.92
		"boulder":
			tint = orig.albedo_color * Color(0.84, 0.85, 0.86)
			desat = 0.22
			r_add = 0.10
			snow_amt = 0.20 if sheltered else 0.94
		"stump":
			tint = orig.albedo_color * Color(0.90, 0.86, 0.82)
			desat = 0.15
			snow_amt = 0.15 if sheltered else 0.92
		"barrier":
			tint = orig.albedo_color * Color(0.90, 0.90, 0.88)
			snow_amt = 0.90
		"lantern":
			snow_amt = 0.0
			mud_s = 0.0
		"table":
			tint = orig.albedo_color * Color(0.84, 0.80, 0.75)
			desat = 0.16
			snow_amt = 0.0 if sheltered else 0.72
		"toolbox", "hand_truck", "propane", "stove":
			tint = orig.albedo_color * Color(0.78, 0.78, 0.76)
			desat = 0.32
			r_add = 0.16
			snow_amt = 0.0 if sheltered else 0.65
		"tyre":
			tint = orig.albedo_color * Color(0.70, 0.70, 0.72)
			r_add = 0.22
			snow_amt = 0.0 if sheltered else 0.72
			mud_s = 0.75
		"bucket", "handsaw", "spade":
			tint = orig.albedo_color * Color(0.88, 0.86, 0.84)
			snow_amt = 0.0 if sheltered else 0.45

	sm.set_shader_parameter("albedo_tint", tint)
	sm.set_shader_parameter("desaturate", desat)
	sm.set_shader_parameter("rough_mul", orig.roughness)
	sm.set_shader_parameter("rough_add", r_add)
	sm.set_shader_parameter("metal_mul", orig.metallic)
	sm.set_shader_parameter("normal_depth", orig.normal_scale if orig.normal_enabled else 0.0)
	sm.set_shader_parameter("snow_amount", snow_amt)
	var min_slope := 0.28 if (key == "barrel_1" or key == "barrel_2" or key == "boulder") else (0.52 if key == "stump" else 0.42)
	sm.set_shader_parameter("snow_slope_min", min_slope)
	sm.set_shader_parameter("mud_height", 0.26)
	sm.set_shader_parameter("mud_strength", mud_s)
	_prop_mat_cache[cache_key] = sm
	return sm


func _spawn_prop(
	parent: Node3D,
	key: String,
	pos: Vector3,
	rot_y: float,
	scale_mul := 1.0,
	add_collider := true,
	traversable := true,
	block_grass := true,
	tilt_euler := Vector3.ZERO,
	sheltered := false,
	custom_col_size := Vector3.ZERO
) -> Node3D:
	if not _models.has(key):
		return null
	var ps: PackedScene = _models[key]
	var aabb: AABB = _model_aabbs[key]
	var inst := ps.instantiate() as Node3D
	inst.scale = Vector3.ONE * scale_mul
	# Shift mesh so its AABB bottom sits cleanly on local y = 0
	inst.position = Vector3(0.0, -aabb.position.y * scale_mul, 0.0)
	for mi: MeshInstance3D in inst.find_children("*", "MeshInstance3D", true, false):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		for si in mi.get_surface_override_material_count():
			var orig := mi.get_active_material(si)
			if orig is StandardMaterial3D:
				var std := orig as StandardMaterial3D
				# Keep transparent glass parts on lanterns transparent
				if std.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
					continue
				mi.set_surface_override_material(si, _weather_material_for(key, std, sheltered))

	var holder: Node3D
	if add_collider:
		var body := StaticBody3D.new()
		body.set_meta("traversable", traversable)
		body.add_to_group("cover_object")
		var col := CollisionShape3D.new()
		var box := BoxShape3D.new()
		var col_sz := custom_col_size if custom_col_size != Vector3.ZERO else (aabb.size * scale_mul)
		box.size = col_sz
		col.shape = box
		col.position = Vector3(
			(aabb.position.x + aabb.size.x * 0.5) * scale_mul,
			col_sz.y * 0.5,
			(aabb.position.z + aabb.size.z * 0.5) * scale_mul
		)
		body.add_child(col)
		body.add_child(inst)
		holder = body
	else:
		holder = Node3D.new()
		holder.add_child(inst)

	holder.name = "Prop_" + key
	holder.position = pos
	holder.rotation = Vector3(tilt_euler.x, rot_y, tilt_euler.z)
	parent.add_child(holder)

	if block_grass and parent == self:
		var hx := maxf(aabb.size.x * 0.55 * scale_mul, 0.35)
		var hz := maxf(aabb.size.z * 0.55 * scale_mul, 0.35)
		_register_blocker(pos.x, pos.z, hx, hz, rot_y)

	return holder


# ------------------------------------------------------------------ Logging Shed

func _build_logging_shed(origin: Vector3, rot_y: float) -> void:
	var root := Node3D.new()
	root.name = "LoggingShed"
	root.position = origin
	root.rotation.y = rot_y
	add_child(root)
	_register_blocker(origin.x, origin.z, 5.4, 3.6, rot_y)

	const LENGTH := 9.8
	const WIDTH := 6.0
	const EAVE_Y := 3.20
	const RIDGE_Y := 4.55
	const POST_W := 0.24

	# 6 heavy weathered vertical-grain sheltered timber posts + tapered footings + iron base brackets + knee braces
	var post_xs := [-LENGTH * 0.46, 0.0, LENGTH * 0.46]
	var post_zs := [-WIDTH * 0.44, WIDTH * 0.44]
	for px: float in post_xs:
		for pz: float in post_zs:
			var post_body := _make_static_box("Post", Vector3(POST_W, EAVE_Y, POST_W), Vector3(px, EAVE_Y * 0.5, pz), _timber_vert_sheltered_mat, false)
			post_body.add_to_group("cover_object")
			root.add_child(post_body)
			root.add_child(_make_tapered_plinth(Vector3(px, 0.0, pz), 0.24, 0.19, 0.24))
			root.add_child(_make_mesh_box(Vector3(0.28, 0.08, 0.28), Vector3(px, 0.26, pz), _iron_mat))
			if absf(px) > 0.1:
				var sign_x := -signf(px)
				var brace := _make_mesh_box(Vector3(0.14, 1.10, 0.14), Vector3(px + sign_x * 0.42, EAVE_Y - 0.42, pz), _timber_vert_sheltered_mat)
				brace.rotation.z = sign_x * 0.78
				root.add_child(brace)
			var sign_z := -signf(pz)
			var zbrace := _make_mesh_box(Vector3(0.14, 0.95, 0.14), Vector3(px, EAVE_Y - 0.38, pz + sign_z * 0.36), _timber_vert_sheltered_mat)
			zbrace.rotation.x = -sign_z * 0.78
			root.add_child(zbrace)

	# Wall plates, tie beams, king posts, diagonal truss struts, & ridge beam (all sheltered under roof -> zero snow!)
	for pz: float in post_zs:
		root.add_child(_make_mesh_box(Vector3(LENGTH + 0.5, 0.24, 0.22), Vector3(0.0, EAVE_Y + 0.05, pz), _timber_sheltered_mat))
	for px: float in post_xs:
		root.add_child(_make_mesh_box(Vector3(0.22, 0.22, WIDTH + 0.3), Vector3(px, EAVE_Y + 0.05, 0.0), _timber_sheltered_mat))
		root.add_child(_make_mesh_box(Vector3(0.18, RIDGE_Y - EAVE_Y, 0.18), Vector3(px, (RIDGE_Y + EAVE_Y) * 0.5, 0.0), _timber_vert_sheltered_mat))
		for s: float in [-1.0, 1.0]:
			var strut := _make_mesh_box(Vector3(0.13, 1.35, 0.13), Vector3(px, EAVE_Y + 0.55, s * 0.75), _timber_vert_sheltered_mat)
			strut.rotation.x = s * 0.88
			root.add_child(strut)
	root.add_child(_make_mesh_box(Vector3(LENGTH + 0.9, 0.22, 0.20), Vector3(0.0, RIDGE_Y - 0.05, 0.0), _timber_sheltered_mat))
	# Crisp dark iron ridge flashing cap raised cleanly above roof panels & snow caps (zero Z-fighting)
	root.add_child(_make_mesh_box(Vector3(LENGTH + 1.24, 0.075, 0.38), Vector3(0.0, RIDGE_Y + 0.115, 0.0), _iron_mat))

	# Corrugated rusty galvanized roof + purlins + rafters + eave fascia + clean snow blanket
	var half_w := WIDTH * 0.5 + 0.65
	var rise := RIDGE_Y - EAVE_Y
	var slope_len := sqrt(half_w * half_w + rise * rise)
	var slope_ang := atan2(rise, half_w)
	var roof_len := LENGTH + 1.15

	for side: float in [-1.0, 1.0]:
		var slope_pivot := Node3D.new()
		slope_pivot.position = Vector3(0.0, RIDGE_Y, 0.0)
		slope_pivot.rotation.x = side * slope_ang
		root.add_child(slope_pivot)

		for rx: float in [-LENGTH * 0.46, -LENGTH * 0.23, 0.0, LENGTH * 0.23, LENGTH * 0.46]:
			slope_pivot.add_child(_make_mesh_box(Vector3(0.13, 0.14, slope_len), Vector3(rx, -0.06, side * slope_len * 0.5), _timber_sheltered_mat))
		for pf: float in [0.30, 0.72]:
			slope_pivot.add_child(_make_mesh_box(Vector3(roof_len, 0.09, 0.11), Vector3(0.0, -0.01, side * slope_len * pf), _timber_sheltered_mat))
		# Timber eave fascia board closing the overhang edge cleanly
		slope_pivot.add_child(_make_mesh_box(Vector3(roof_len + 0.06, 0.16, 0.07), Vector3(0.0, -0.03, side * (slope_len + 0.02)), _timber_sheltered_mat))

		var panel := MeshInstance3D.new()
		panel.mesh = _corrugated_roof_mesh(roof_len, slope_len)
		panel.material_override = _corrugated_mat
		panel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		panel.position = Vector3(0.0, 0.03, side * slope_len * 0.5)
		slope_pivot.add_child(panel)

		var snow_cap := MeshInstance3D.new()
		snow_cap.mesh = _roof_snow_mesh(roof_len - 0.08, slope_len - 0.28)
		snow_cap.material_override = _roof_snow_mat
		snow_cap.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		snow_cap.position = Vector3(0.0, 0.082, side * (slope_len * 0.5 + 0.12))
		slope_pivot.add_child(snow_cap)

		var rbody := StaticBody3D.new()
		rbody.set_meta("traversable", false)
		var rcol := CollisionShape3D.new()
		var rbox := BoxShape3D.new()
		rbox.size = Vector3(roof_len, 0.16, slope_len)
		rcol.shape = rbox
		rcol.position = Vector3(0.0, 0.03, side * slope_len * 0.5)
		rbody.add_child(rcol)
		slope_pivot.add_child(rbody)

	# Interior Workshop Clutter (sheltered=true so dry sheltered props stay snow-free!)
	_build_lumber_bundle(root, Vector3(-2.3, 0.0, -0.95), 0.04, 3.2, 1.15, 6)
	_build_lumber_bundle(root, Vector3(1.8, 0.0, 1.20), -0.08, 2.8, 1.05, 5)
	_build_sawdust_mound(root, Vector3(-0.3, 0.0, 0.30), 1.45, 0.22)
	_build_sawdust_mound(root, Vector3(3.4, 0.0, 0.70), 1.15, 0.18)

	# Heavy timber logging workbench + tool chest + barrel stove + industrial fuel corner
	_spawn_prop(root, "table", Vector3(-0.35, 0.0, -1.75), 0.0, 1.05, true, false, false, Vector3.ZERO, true)
	_spawn_prop(root, "toolbox", Vector3(-0.58, 0.84, -1.75), 0.28, 1.05, false, false, false, Vector3.ZERO, true)
	_spawn_prop(root, "handsaw", Vector3(-0.02, 0.84, -1.72), 1.15, 1.10, false, false, false, Vector3(0.0, 0.0, PI * 0.5), true)
	_spawn_prop(root, "lantern", Vector3(0.16, 0.84, -1.92), -0.35, 1.15, false, false, false, Vector3.ZERO, true)
	_spawn_prop(root, "tool_chest", Vector3(-1.45, 0.0, -1.80), 0.12, 1.12, true, false, false, Vector3.ZERO, true)
	_spawn_prop(root, "ammo", Vector3(-1.55, 0.73, -1.80), 0.40, 1.10, false, false, false, Vector3.ZERO, true)
	_spawn_prop(root, "stove", Vector3(1.15, 0.0, -1.85), 0.40, 1.05, true, false, false, Vector3.ZERO, true)
	_spawn_prop(root, "bucket", Vector3(0.55, 0.0, -1.65), 0.20, 1.05, false, false, false, Vector3.ZERO, true)

	_spawn_prop(root, "generator", Vector3(2.9, 0.0, -1.25), -0.45, 1.15, true, false, false, Vector3.ZERO, true)
	_spawn_prop(root, "barrel_1", Vector3(3.85, 0.0, -0.85), 0.3, 1.0, true, false, false, Vector3.ZERO, true)
	_spawn_prop(root, "barrel_2", Vector3(3.75, 0.0, -1.60), 1.4, 1.0, true, false, false, Vector3.ZERO, true)
	_spawn_prop(root, "propane", Vector3(2.30, 0.0, -1.85), 0.20, 1.10, false, false, false, Vector3.ZERO, true)
	_spawn_prop(root, "jerrycan", Vector3(2.00, 0.0, -1.72), 1.10, 1.05, false, false, false, Vector3.ZERO, true)
	_spawn_prop(root, "mil_crate", Vector3(-3.3, 0.0, 1.15), 0.22, 1.05, true, true, false, Vector3.ZERO, true)
	_spawn_prop(root, "crate_1", Vector3(-3.2, 0.49, 1.12), -0.18, 1.05, false, false, false, Vector3.ZERO, true)
	_spawn_prop(root, "tyre", Vector3(3.75, 0.30, 2.05), 0.22, 1.15, false, false, false, Vector3(0.0, 0.0, 0.18), true)
	_spawn_prop(root, "spade", Vector3(-4.10, 0.0, -2.24), 0.35, 1.05, false, false, false, Vector3(-0.15, 0.0, 0.0), true)
	# Grounded stepladder resting on a weathered timber floor plank (locks all 4 feet to the ground!)
	root.add_child(_make_mesh_box(Vector3(1.15, 0.04, 0.78), Vector3(-0.45, 0.02, WIDTH * 0.44 - 0.55), _timber_sheltered_mat))
	_spawn_prop(root, "ladder", Vector3(-0.45, 0.04, WIDTH * 0.44 - 0.55), 0.32, 1.35, true, false, false, Vector3.ZERO, true)

	# Climbable Shed East Side Access (framed timber loading decks: 1.0 m -> 2.0 m right beside East shed eave!)
	_build_timber_deck_tier(root, "ShedSideStep_100", Vector3(LENGTH * 0.5 + 1.25, 0.0, 1.10), Vector3(2.1, 1.00, 1.9), true)
	_build_timber_deck_tier(root, "ShedSideDeck_200", Vector3(LENGTH * 0.5 + 1.25, 0.0, -1.00), Vector3(2.2, 2.00, 2.2), true)
	_build_sawdust_mound(root, Vector3(LENGTH * 0.5 + 1.25, 0.0, 2.55), 1.35, 0.18)

	# Hanging work lantern under shed center beam + subtle warm daytime accent
	_spawn_prop(root, "lantern", Vector3(0.0, EAVE_Y - 0.34, 0.0), 0.4, 1.25, false, false, false, Vector3.ZERO, true)
	var bulb := MeshInstance3D.new()
	var bulb_s := SphereMesh.new()
	bulb_s.radius = 0.06
	bulb_s.height = 0.12
	bulb.mesh = bulb_s
	var bulb_m := StandardMaterial3D.new()
	bulb_m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bulb_m.albedo_color = Color(1.0, 0.88, 0.64)
	bulb_m.emission_enabled = true
	bulb_m.emission = Color(1.0, 0.78, 0.44)
	bulb_m.emission_energy_multiplier = 3.5
	bulb.material_override = bulb_m
	bulb.position = Vector3(0.0, EAVE_Y - 0.22, 0.0)
	root.add_child(bulb)

	var shed_light := OmniLight3D.new()
	shed_light.name = "ShedLanternLight"
	shed_light.position = Vector3(0.0, EAVE_Y - 0.38, 0.0)
	shed_light.light_color = Color(1.0, 0.80, 0.52)
	shed_light.light_energy = 3.2
	shed_light.omni_range = 12.5
	shed_light.omni_attenuation = 1.15
	shed_light.shadow_enabled = false
	root.add_child(shed_light)

	var bench_light := OmniLight3D.new()
	bench_light.name = "ShedWorkbenchLight"
	bench_light.position = Vector3(-0.2, 2.25, -1.15)
	bench_light.light_color = Color(1.0, 0.84, 0.60)
	bench_light.light_energy = 1.4
	bench_light.omni_range = 7.5
	bench_light.omni_attenuation = 1.25
	bench_light.shadow_enabled = false
	root.add_child(bench_light)


# ------------------------------------------------------------------ NW Lookout Tower

func _build_lookout_tower(origin: Vector3, rot_y: float, terrain: ALPINE_TERRAIN) -> void:
	var root := Node3D.new()
	root.name = "LookoutTower"
	root.position = Vector3(origin.x, terrain.bank_height_at(origin.x, origin.z), origin.z)
	root.rotation.y = rot_y
	add_child(root)
	_register_blocker(origin.x, origin.z, 4.6, 4.6, rot_y)

	const DECK_W := 4.2
	const DECK_Y := 2.0
	const ROOF_BASE_Y := 4.35
	const ROOF_PEAK_Y := 5.60
	const POST_W := 0.24

	var half := DECK_W * 0.5 - 0.16
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			var p := _make_static_box("TowerPost", Vector3(POST_W, ROOF_BASE_Y, POST_W), Vector3(sx * half, ROOF_BASE_Y * 0.5, sz * half), _timber_vert_mat, false)
			p.add_to_group("cover_object")
			root.add_child(p)
			root.add_child(_make_tapered_plinth(Vector3(sx * half, 0.0, sz * half), 0.24, 0.18, 0.22))
			root.add_child(_make_mesh_box(Vector3(0.28, 0.07, 0.28), Vector3(sx * half, 0.24, sz * half), _iron_mat))
			_build_snow_collar(root, Vector3(sx * half, 0.02, sz * half), 0.85, 0.24)

	# Exact post-to-post diagonal cross-bracing under deck on all 4 sides (zero protruding tips)
	var brace_span := 2.0 * half - 0.14
	var brace_h := DECK_Y - 0.38
	var brace_len := sqrt(brace_span * brace_span + brace_h * brace_h)
	var brace_ang := atan2(brace_span, brace_h)
	var brace_cy := 0.22 + brace_h * 0.5
	for side: float in [-1.0, 1.0]:
		var b1 := _make_mesh_box(Vector3(0.11, brace_len, 0.11), Vector3(0.0, brace_cy, side * half), _timber_vert_mat)
		b1.rotation.z = brace_ang
		root.add_child(b1)
		var b2 := _make_mesh_box(Vector3(0.11, brace_len, 0.11), Vector3(0.0, brace_cy, side * half), _timber_vert_mat)
		b2.rotation.z = -brace_ang
		root.add_child(b2)
		var b3 := _make_mesh_box(Vector3(0.11, brace_len, 0.11), Vector3(side * half, brace_cy, 0.0), _timber_vert_mat)
		b3.rotation.x = brace_ang
		root.add_child(b3)
		var b4 := _make_mesh_box(Vector3(0.11, brace_len, 0.11), Vector3(side * half, brace_cy, 0.0), _timber_vert_mat)
		b4.rotation.x = -brace_ang
		root.add_child(b4)

	# Walkable wooden deck + perimeter rim joists
	var deck := _make_static_box("TowerDeck", Vector3(DECK_W, 0.20, DECK_W), Vector3(0.0, DECK_Y - 0.10, 0.0), _timber_mat, false)
	deck.add_to_group("cover_object")
	root.add_child(deck)
	for jz: float in [-half, 0.0, half]:
		root.add_child(_make_mesh_box(Vector3(DECK_W + 0.12, 0.18, 0.14), Vector3(0.0, DECK_Y - 0.24, jz), _timber_mat))

	# Slatted waist railings (East rail is a 1.0 m traversable Vault Parapet over the 2.0 m drop!)
	var rail_h := 1.02
	root.add_child(_make_slatted_rail("RailNorth", DECK_W - 1.85, rail_h, Vector3(-0.92, DECK_Y, -half), 0.0, false))
	root.add_child(_make_slatted_rail("RailWest", DECK_W, rail_h, Vector3(-half, DECK_Y, 0.0), PI * 0.5, false))
	root.add_child(_make_slatted_rail("RailEastVault", DECK_W - 0.55, rail_h, Vector3(DECK_W * 0.5 - 0.06, DECK_Y, 0.0), PI * 0.5, true, 0.22))
	root.add_child(_make_slatted_rail("RailSouthLeft", DECK_W - 1.55, rail_h, Vector3(-0.78, DECK_Y, half), 0.0, false))

	# North-side climbable cargo step (framed crate step 1.0 m -> protruding 2.0 m timber deck lip cleanly past TowerDeck!)
	_build_crate_tier_block(root, "TowerClimbStep_100", Vector3(0.95, 0.0, -3.18), Vector3(1.85, 1.00, 1.85), 2)
	var tower_climb_lip := StaticBody3D.new()
	tower_climb_lip.name = "TowerClimbLip_200"
	tower_climb_lip.position = Vector3(0.95, DECK_Y - 0.11, -1.80)
	tower_climb_lip.set_meta("traversable", true)
	tower_climb_lip.add_to_group("cover_object")
	var lip_col := CollisionShape3D.new()
	var lip_box := BoxShape3D.new()
	lip_box.size = Vector3(1.80, 0.22, 0.90)
	lip_col.shape = lip_box
	tower_climb_lip.add_child(lip_col)
	# Visible timber landing extension ONLY outside TowerDeck (z = -2.25..-2.10) so zero Z-fighting with TowerDeck!
	tower_climb_lip.add_child(_make_mesh_box(Vector3(1.84, 0.20, 0.16), Vector3(0.0, 0.01, -0.37), _timber_mat))
	for cx: float in [-0.72, 0.72]:
		var corbel := _make_mesh_box(Vector3(0.14, 0.42, 0.14), Vector3(cx, -0.22, -0.26), _timber_vert_mat)
		corbel.rotation.x = 0.62
		tower_climb_lip.add_child(corbel)
	root.add_child(tower_climb_lip)

	# Walkable wooden stairs + timber landing sill nestled in snowdrift
	const STAIR_RUN := 3.6
	const STAIR_STEPS := 9
	const STAIR_W := 1.35
	var stair_x := half - STAIR_W * 0.5 - 0.1
	for i in STAIR_STEPS:
		var f := float(i + 1) / float(STAIR_STEPS)
		var sy := f * DECK_Y - 0.06
		var sz := half + (1.0 - f) * STAIR_RUN
		root.add_child(_make_mesh_box(Vector3(STAIR_W, 0.10, 0.44), Vector3(stair_x, sy, sz), _timber_mat))
	# Subtle snowdrift mound grounding the base of the wooden stairs (no dark floating slab)
	_build_snow_collar(root, Vector3(stair_x, 0.03, half + STAIR_RUN + 0.15), 1.65, 0.26)

	var ramp_len := sqrt(STAIR_RUN * STAIR_RUN + DECK_Y * DECK_Y)
	var ramp_ang := atan2(DECK_Y, STAIR_RUN)
	var ramp_body := StaticBody3D.new()
	ramp_body.name = "TowerStairRamp"
	ramp_body.set_meta("traversable", false)
	ramp_body.position = Vector3(stair_x, DECK_Y * 0.5 - 0.08, half + STAIR_RUN * 0.5)
	ramp_body.rotation.x = ramp_ang
	var ramp_col := CollisionShape3D.new()
	var ramp_box := BoxShape3D.new()
	ramp_box.size = Vector3(STAIR_W, 0.16, ramp_len)
	ramp_col.shape = ramp_box
	ramp_body.add_child(ramp_col)
	root.add_child(ramp_body)

	for sx: float in [-STAIR_W * 0.48, STAIR_W * 0.48]:
		var str_mi := _make_mesh_box(Vector3(0.12, 0.24, ramp_len), Vector3(stair_x + sx, DECK_Y * 0.5 - 0.14, half + STAIR_RUN * 0.5), _timber_mat)
		str_mi.rotation.x = ramp_ang
		root.add_child(str_mi)
		var rail_mi := _make_mesh_box(Vector3(0.08, 0.08, ramp_len + 0.15), Vector3(stair_x + sx, DECK_Y * 0.5 + 0.85, half + STAIR_RUN * 0.5), _timber_mat)
		rail_mi.rotation.x = ramp_ang
		root.add_child(rail_mi)
		root.add_child(_make_mesh_box(Vector3(0.12, 1.0, 0.12), Vector3(stair_x + sx, 0.45, half + STAIR_RUN), _timber_vert_mat))

	# Detailed timber roof framing under the hip roof (eave plates, tie beams, 4 hip rafters & fascia boards)
	var eave_w := DECK_W + 1.25
	var eave_h := eave_w * 0.5
	for side: float in [-1.0, 1.0]:
		root.add_child(_make_mesh_box(Vector3(DECK_W + 0.2, 0.18, 0.16), Vector3(0.0, ROOF_BASE_Y - 0.04, side * half), _timber_mat))
		root.add_child(_make_mesh_box(Vector3(0.16, 0.18, DECK_W + 0.2), Vector3(side * half, ROOF_BASE_Y - 0.04, 0.0), _timber_mat))
		# Perimeter eaves fascia trim
		root.add_child(_make_mesh_box(Vector3(eave_w + 0.08, 0.16, 0.07), Vector3(0.0, ROOF_BASE_Y - 0.02, side * eave_h), _timber_mat))
		root.add_child(_make_mesh_box(Vector3(0.07, 0.16, eave_w + 0.08), Vector3(side * eave_h, ROOF_BASE_Y - 0.02, 0.0), _timber_mat))
	# Ceiling cross tie beams
	root.add_child(_make_mesh_box(Vector3(DECK_W, 0.14, 0.14), Vector3(0.0, ROOF_BASE_Y - 0.06, 0.0), _timber_mat))
	root.add_child(_make_mesh_box(Vector3(0.14, 0.14, DECK_W), Vector3(0.0, ROOF_BASE_Y - 0.06, 0.0), _timber_mat))
	# 4 diagonal hip rafters tucked cleanly underneath the corrugated iron hip roof
	var hip_rise := ROOF_PEAK_Y - ROOF_BASE_Y
	var corner_r := eave_h * sqrt(2.0)
	var hip_diag := sqrt(corner_r * corner_r + hip_rise * hip_rise)
	var hip_pitch := atan2(hip_rise, corner_r)
	for k in 4:
		var ang := float(k) * PI * 0.5 + PI * 0.25
		var piv := Node3D.new()
		piv.position = Vector3(0.0, ROOF_PEAK_Y - 0.08, 0.0)
		piv.rotation.y = ang
		var raf := _make_mesh_box(Vector3(0.11, 0.13, hip_diag), Vector3(0.0, -hip_rise * 0.5, corner_r * 0.5), _timber_mat)
		raf.rotation.x = hip_pitch
		piv.add_child(raf)
		root.add_child(piv)

	# Corrugated iron hip roof + thick snow cap
	var hip := MeshInstance3D.new()
	hip.mesh = _hip_roof_mesh(eave_w, hip_rise)
	hip.material_override = _corrugated_mat
	hip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	hip.position = Vector3(0.0, ROOF_BASE_Y, 0.0)
	root.add_child(hip)

	var hip_snow := MeshInstance3D.new()
	hip_snow.mesh = _hip_roof_mesh(eave_w - 0.12, hip_rise + 0.07)
	hip_snow.material_override = _roof_snow_mat
	hip_snow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	hip_snow.position = Vector3(0.0, ROOF_BASE_Y + 0.055, 0.0)
	root.add_child(hip_snow)

	# Deck & Tower Base Props (sheltered under tower roof & deck)
	_spawn_prop(root, "mil_crate", Vector3(-1.05, DECK_Y, -1.15), 0.12, 0.95, true, true, false, Vector3.ZERO, true)
	_spawn_prop(root, "ammo", Vector3(-1.10, DECK_Y + 0.44, -1.12), 0.45, 1.15, false, false, false, Vector3.ZERO, true)
	_spawn_prop(root, "ammo", Vector3(-0.82, DECK_Y + 0.44, -1.18), -0.15, 1.15, false, false, false, Vector3.ZERO, true)
	_spawn_prop(root, "lantern", Vector3(-0.62, DECK_Y + 0.43, -1.12), 0.3, 1.15, false, false, false, Vector3.ZERO, true)
	var t_light := OmniLight3D.new()
	t_light.position = Vector3(-0.62, DECK_Y + 0.85, -1.12)
	t_light.light_color = Color(1.0, 0.80, 0.52)
	t_light.light_energy = 1.35
	t_light.omni_range = 7.5
	t_light.shadow_enabled = false
	root.add_child(t_light)

	# Ground supply cache neatly on wooden pallet underneath the tower deck
	_build_pallet(root, Vector3(-0.15, 0.0, -0.85), 0.06, 2.3, 1.35)
	_spawn_prop(root, "barrel_1", Vector3(-0.95, 0.11, -0.85), 0.4, 1.0, true, false, false, Vector3.ZERO, true)
	_spawn_prop(root, "barrel_2", Vector3(-0.32, 0.11, -1.05), 1.2, 1.0, true, false, false, Vector3.ZERO, true)
	_spawn_prop(root, "crate_2", Vector3(0.62, 0.11, -0.78), 0.25, 1.05, true, true, false, Vector3.ZERO, true)
	_spawn_prop(root, "jerrycan", Vector3(-1.05, 0.11, -0.25), -0.5, 1.05, false, false, false, Vector3.ZERO, true)


# ------------------------------------------------------------------ Stacked Pine Log Piles

func _build_log_pile(label: String, origin: Vector3, rot_y: float, length: float, base_count: int) -> void:
	var root := Node3D.new()
	root.name = label
	root.position = origin
	root.rotation.y = rot_y
	add_child(root)

	const LOG_R := 0.205
	var width := float(base_count) * LOG_R * 2.04
	var height := LOG_R * 2.0 + float(base_count - 1) * LOG_R * 1.72
	_register_blocker(origin.x, origin.z, length * 0.55 + 0.45, width * 0.55 + 0.45, rot_y)

	var st_bark := SurfaceTool.new()
	st_bark.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_ends := SurfaceTool.new()
	st_ends.begin(Mesh.PRIMITIVE_TRIANGLES)
	var vb := [0]
	var ve := [0]
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(label)

	var row_dx := LOG_R * 2.05
	var row_dy := LOG_R * 1.72
	for row in base_count:
		var n := base_count - row
		var y := LOG_R + float(row) * row_dy
		var start_z := -float(n - 1) * row_dx * 0.5
		var is_top := (row >= base_count - 2)
		for k in n:
			var z := start_z + float(k) * row_dx + rng.randf_range(-0.018, 0.018)
			var lr := LOG_R * rng.randf_range(0.88, 1.12)
			var llen := length * rng.randf_range(0.84, 1.14)
			var x_off := rng.randf_range(-0.34, 0.34)
			var end_seed := Color(rng.randf(), rng.randf(), rng.randf())
			_append_pine_log(st_bark, vb, st_ends, ve, Vector3(x_off, y, z), llen, lr, is_top, end_seed)

	st_bark.generate_normals()
	st_bark.set_material(_log_bark_mat)
	var mesh := st_bark.commit()
	st_ends.generate_normals()
	st_ends.set_material(_log_end_mat)
	st_ends.commit(mesh)

	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON

	var body := StaticBody3D.new()
	body.name = label + "_Body"
	body.add_to_group("cover_object")
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(length, minf(height, 1.25), width * 0.90)
	col.shape = box
	col.position = Vector3(0.0, box.size.y * 0.5, 0.0)
	body.add_child(col)
	body.add_child(mi)
	root.add_child(body)

	# Top snow accumulation handled cleanly by weathered_pbr shader on _log_bark_mat (no synthetic capsule pillows)

	# Rounded rough-hewn bark timber retaining stakes (replaces boxy posts)
	var stake_z := width * 0.50 + 0.09
	var stake_h := minf(height * 0.94, 1.22)
	for sx: float in [-length * 0.34, length * 0.34]:
		for sz_s: float in [-1.0, 1.0]:
			var stake := _make_round_post(0.068, stake_h, Vector3(sx, stake_h * 0.5, sz_s * stake_z), _log_bark_mat)
			stake.rotation.x = sz_s * 0.07
			root.add_child(stake)


# ------------------------------------------------------------------ Sandbag Barricades

func _build_sandbag_l(label: String, origin: Vector3, rot_y: float, len_a: float, len_b: float) -> void:
	_build_sandbag_wall(label + "_ArmA", origin, rot_y, len_a)
	var arm_b_off := Vector3(len_a * 0.5 - 0.30, 0.0, len_b * 0.5 - 0.25).rotated(Vector3.UP, rot_y)
	_build_sandbag_wall(label + "_ArmB", origin + arm_b_off, rot_y + PI * 0.5, len_b)


func _build_sandbag_wall(label: String, origin: Vector3, rot_y: float, length: float) -> void:
	var root := Node3D.new()
	root.name = label
	root.position = origin
	root.rotation.y = rot_y
	add_child(root)
	_register_blocker(origin.x, origin.z, length * 0.52 + 0.38, 0.78, rot_y)

	const BAG_L := 0.58
	const BAG_W := 0.40
	const BAG_H := 0.175
	const COURSES := 7

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var vcount := [0]
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(label)

	for c in COURSES:
		var y := BAG_H * 0.42 + float(c) * BAG_H * 0.70
		var stagger := (BAG_L * 0.44) if (c % 2 == 1) else 0.0
		var count := maxi(2, int(floorf((length - stagger) / (BAG_L * 0.84))))
		var start_x := -float(count - 1) * (BAG_L * 0.42)
		for i in count:
			var bx := start_x + float(i) * (BAG_L * 0.84) + rng.randf_range(-0.02, 0.02)
			var bz := rng.randf_range(-0.028, 0.028) + (0.020 if c == 0 else 0.0)
			var yaw := rng.randf_range(-0.09, 0.09)
			var pitch := rng.randf_range(-0.03, 0.03)
			var shade := rng.randf_range(0.84, 1.06)
			var col_tint := Color(shade, shade * 0.96, shade * 0.88)
			_append_sandbag(st, vcount, Vector3(bx, y, bz), yaw, pitch, BAG_L * rng.randf_range(0.94, 1.06), BAG_H * rng.randf_range(0.96, 1.08), BAG_W * rng.randf_range(0.95, 1.06), col_tint)

	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = _sandbag_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON

	var body := StaticBody3D.new()
	body.name = label + "_Body"
	body.add_to_group("cover_object")
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(length, 1.02, 0.64)
	col.shape = box
	col.position = Vector3(0.0, 0.51, 0.0)
	body.add_child(col)
	body.add_child(mi)
	root.add_child(body)

	# Rounded rough-hewn bark timber revetment stakes along the rear & ends of the sandbag wall
	var stake_count := maxi(2, int(length / 1.35) + 1)
	for s in stake_count:
		var sx := lerpf(-length * 0.46, length * 0.46, float(s) / float(maxi(stake_count - 1, 1)))
		var stake := _make_round_post(0.052, 1.14, Vector3(sx, 0.55, 0.26), _log_bark_mat)
		stake.rotation.z = rng.randf_range(-0.06, 0.06)
		root.add_child(stake)


# ------------------------------------------------------------------ Sawmill Dock, Crate Parkour, Slide Frames & Hurdles

func _build_sawmill_dock_complex(origin: Vector3, rot_y: float) -> void:
	var root := Node3D.new()
	root.name = "SawmillDockComplex"
	root.position = origin
	root.rotation.y = rot_y
	add_child(root)
	_register_blocker(origin.x, origin.z, 7.5, 7.0, rot_y)

	# 1) Lower Sawmill Loading Dock (3.8 x 1.00 x 3.2 m, top = 1.00 m, open North/South Mantle edges)
	const LOW_W := 3.8
	const LOW_H := 1.00
	const LOW_D := 3.2
	_build_timber_deck_tier(root, "DockLower_100", Vector3(0.0, 0.0, 0.0), Vector3(LOW_W, LOW_H, LOW_D), true)

	# Walkable timber plank ramp on West (-X) approach (2.8 m run -> easy walk up to 1.0 m tier)
	const RAMP_RUN := 2.8
	var ramp_len := sqrt(RAMP_RUN * RAMP_RUN + LOW_H * LOW_H)
	var ramp_ang := atan2(LOW_H, RAMP_RUN)
	var ramp_body := StaticBody3D.new()
	ramp_body.name = "DockRamp"
	ramp_body.set_meta("traversable", false)
	ramp_body.position = Vector3(-LOW_W * 0.5 - RAMP_RUN * 0.5, LOW_H * 0.5 - 0.06, 0.0)
	ramp_body.rotation.z = ramp_ang
	var rcol := CollisionShape3D.new()
	var rbox := BoxShape3D.new()
	rbox.size = Vector3(ramp_len, 0.14, 1.8)
	rcol.shape = rbox
	ramp_body.add_child(rcol)
	ramp_body.add_child(_make_mesh_box(rbox.size, Vector3.ZERO, _timber_mat))
	root.add_child(ramp_body)

	# 2) Upper Sawmill Mill Deck (4.0 x 2.00 x 3.4 m, top = 2.00 m -> 1.0 m Mantle from Lower Dock, 2.0 m High Climb from yard)
	const HI_W := 4.0
	const HI_H := 2.00
	const HI_D := 3.4
	var hi_x := LOW_W * 0.5 + HI_W * 0.5
	_build_timber_deck_tier(root, "DockUpper_200", Vector3(hi_x, 0.0, 0.0), Vector3(HI_W, HI_H, HI_D), true)

	# Vaultable 1.00 m thin timber parapet on East (+X) drop-off edge (HasBackFloor = false -> VAULT off 2.0 m deck!)
	var vault_rail := _make_slatted_rail("DockVaultRail", 2.5, 1.00, Vector3(hi_x + HI_W * 0.5 - 0.12, HI_H, 0.0), PI * 0.5, true, 0.24)
	root.add_child(vault_rail)

	# Upper deck industrial dressing (set away from traversable edges so ledges stay clean)
	_spawn_prop(root, "crate_1", Vector3(hi_x - 0.6, HI_H, 0.85), 0.15, 0.95, false, false, false)
	_spawn_prop(root, "lantern", Vector3(hi_x - 0.6, HI_H + 0.34, 0.85), 0.3, 1.15, false, false, false)
	_spawn_prop(root, "hand_truck", Vector3(-0.9, LOW_H, -0.85), 0.55, 1.0, false, false, false)
	_spawn_prop(root, "bucket", Vector3(0.4, LOW_H, 1.05), 0.2, 1.05, false, false, false)
	_build_sawdust_mound(root, Vector3(hi_x, 0.0, 2.35), 1.55, 0.22)

	# 3) Elevated Timber Catwalk Bridge (2.00 m deck height, 1.8 x 3.0 m, leaves 1.76 m walk-through below)
	const CAT_LEN := 3.0
	const CAT_W := 1.85
	var cat_z := -HI_D * 0.5 - CAT_LEN * 0.5
	var cat_body := _make_static_box("SawmillCatwalk_200", Vector3(CAT_W, 0.22, CAT_LEN), Vector3(hi_x, HI_H - 0.11, cat_z), _timber_mat, true)
	cat_body.add_to_group("cover_object")
	root.add_child(cat_body)
	for cz: float in [cat_z - CAT_LEN * 0.42, cat_z + CAT_LEN * 0.42]:
		for cx: float in [hi_x - CAT_W * 0.44, hi_x + CAT_W * 0.44]:
			root.add_child(_make_mesh_box(Vector3(0.18, HI_H - 0.20, 0.18), Vector3(cx, (HI_H - 0.20) * 0.5, cz), _timber_vert_mat))
			root.add_child(_make_tapered_plinth(Vector3(cx, 0.0, cz), 0.19, 0.15, 0.18))
		root.add_child(_make_mesh_box(Vector3(CAT_W + 0.12, 0.16, 0.16), Vector3(hi_x, HI_H - 0.26, cz), _timber_mat))

	# 4) 1.65 m Jump Gap -> 2.25 m High Timber Sorting Deck (Air Catch Mantle across gap OR 2.25 m Climb from ground!)
	const GAP := 1.65
	const SORT_W := 2.8
	const SORT_H := 2.25
	const SORT_D := 2.8
	var sort_z := cat_z - CAT_LEN * 0.5 - GAP - SORT_D * 0.5
	_build_timber_deck_tier(root, "SortingDeck_225", Vector3(hi_x, 0.0, sort_z), Vector3(SORT_W, SORT_H, SORT_D), true)

	# 1.00 m Crate Step on East side of Sorting Deck
	_build_timber_deck_tier(root, "SortingStep_100", Vector3(hi_x + SORT_W * 0.5 + 1.0, 0.0, sort_z), Vector3(2.0, 1.00, 2.0), true)


func _build_timber_deck_tier(parent: Node3D, label: String, base_pos: Vector3, size: Vector3, traversable: bool) -> void:
	var body := StaticBody3D.new()
	body.name = label
	body.position = base_pos
	body.set_meta("traversable", traversable)
	body.add_to_group("cover_object")
	parent.add_child(body)

	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	col.shape = box
	col.position = Vector3(0.0, size.y * 0.5, 0.0)
	body.add_child(col)

	# Top planked deck slab + rim joists
	var slab_h := 0.18
	body.add_child(_make_mesh_box(Vector3(size.x, slab_h, size.z), Vector3(0.0, size.y - slab_h * 0.5, 0.0), _timber_mat))
	body.add_child(_make_mesh_box(Vector3(size.x + 0.06, 0.14, 0.14), Vector3(0.0, size.y - slab_h - 0.07, size.z * 0.5 - 0.10), _timber_mat))
	body.add_child(_make_mesh_box(Vector3(size.x + 0.06, 0.14, 0.14), Vector3(0.0, size.y - slab_h - 0.07, -size.z * 0.5 + 0.10), _timber_mat))

	# Corner & mid pilings + horizontal crib rails so traversal faces look solid & grounded
	var hx := size.x * 0.5 - 0.14
	var hz := size.z * 0.5 - 0.14
	for px: float in [-hx, hx]:
		for pz: float in [-hz, hz]:
			body.add_child(_make_mesh_box(Vector3(0.22, size.y - slab_h, 0.22), Vector3(px, (size.y - slab_h) * 0.5, pz), _timber_vert_mat))
			body.add_child(_make_tapered_plinth(Vector3(px, 0.0, pz), 0.21, 0.16, 0.18))
	var courses := maxi(2, int(floorf(size.y / 0.42)))
	for c in courses:
		var ry := lerpf(0.22, size.y - slab_h - 0.18, float(c) / float(maxi(courses - 1, 1)))
		for sz_s: float in [-hz, hz]:
			body.add_child(_make_mesh_box(Vector3(size.x - 0.12, 0.15, 0.10), Vector3(0.0, ry, sz_s), _timber_mat))
		for sx_s: float in [-hx, hx]:
			body.add_child(_make_mesh_box(Vector3(0.10, 0.15, size.z - 0.12), Vector3(sx_s, ry, 0.0), _timber_mat))


func _build_crate_parkour_stack(origin: Vector3, rot_y: float) -> void:
	var root := Node3D.new()
	root.name = "CrateParkourStack"
	root.position = origin
	root.rotation.y = rot_y
	add_child(root)
	_register_blocker(origin.x, origin.z, 4.2, 2.2, rot_y)

	# Tier 1: 1.00 m Mantle Crate Stack (2.2 x 1.00 x 2.0 m)
	_build_crate_tier_block(root, "CrateTier_100", Vector3(-2.1, 0.0, 0.0), Vector3(2.2, 1.00, 2.0), 2)
	# Tier 2: 2.00 m Climb / 1.00 m Step-Mantle Crate Stack (2.2 x 2.00 x 2.0 m)
	_build_crate_tier_block(root, "CrateTier_200", Vector3(0.1, 0.0, 0.0), Vector3(2.2, 2.00, 2.0), 4)
	# Tier 3: 2.45 m Max Climb Crate Stack (2.0 x 2.45 x 2.0 m)
	_build_crate_tier_block(root, "CrateTier_245", Vector3(2.2, 0.0, 0.0), Vector3(2.0, 2.45, 2.0), 5)


func _build_crate_tier_block(parent: Node3D, label: String, pos: Vector3, size: Vector3, layers: int) -> void:
	var body := StaticBody3D.new()
	body.name = label
	body.position = pos
	body.set_meta("traversable", true)
	body.add_to_group("cover_object")
	parent.add_child(body)

	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	col.shape = box
	col.position = Vector3(0.0, size.y * 0.5, 0.0)
	body.add_child(col)

	_build_pallet(body, Vector3(0.0, 0.0, 0.0), 0.0, size.x * 0.96, size.z * 0.96)
	var rem_h := size.y - 0.11
	var step_h := rem_h / float(layers)
	for l in layers:
		var cy := 0.11 + (float(l) + 0.5) * step_h
		var w := size.x * (0.94 if l % 2 == 0 else 0.90)
		var d := size.z * (0.94 if l % 2 == 0 else 0.90)
		body.add_child(_make_mesh_box(Vector3(w, step_h * 0.96, d), Vector3(0.0, cy, 0.0), _lumber_outdoor_mat))
		# Outer wooden shipping crate corner posts, perimeter rails, and iron corner strapping
		for cx_s: float in [-0.46, 0.46]:
			for cz_s: float in [-0.46, 0.46]:
				body.add_child(_make_mesh_box(Vector3(0.09, step_h * 0.98, 0.09), Vector3(w * cx_s, cy, d * cz_s), _timber_vert_mat))
		for cz_s: float in [-0.48, 0.48]:
			body.add_child(_make_mesh_box(Vector3(w * 0.96, 0.075, 0.055), Vector3(0.0, cy + step_h * 0.38, d * cz_s), _timber_mat))
			body.add_child(_make_mesh_box(Vector3(w * 0.96, 0.075, 0.055), Vector3(0.0, cy - step_h * 0.38, d * cz_s), _timber_mat))
		for cx_s: float in [-0.48, 0.48]:
			body.add_child(_make_mesh_box(Vector3(0.055, 0.075, d * 0.96), Vector3(w * cx_s, cy + step_h * 0.38, 0.0), _timber_mat))
			body.add_child(_make_mesh_box(Vector3(0.055, 0.075, d * 0.96), Vector3(w * cx_s, cy - step_h * 0.38, 0.0), _timber_mat))
		body.add_child(_make_mesh_box(Vector3(w + 0.025, 0.04, d + 0.025), Vector3(0.0, cy, 0.0), _iron_mat))
	# Top Poly Haven military crate cap flush with top height
	var cap := MeshInstance3D.new()
	cap.mesh = _roof_snow_mesh(size.x * 0.86, size.z * 0.86)
	cap.position = Vector3(0.0, size.y - 0.018, 0.0)
	cap.material_override = _roof_snow_mat
	body.add_child(cap)


func _build_slide_gantry(label: String, origin: Vector3, rot_y: float) -> void:
	var root := Node3D.new()
	root.name = label
	root.position = origin
	root.rotation.y = rot_y
	add_child(root)
	_register_blocker(origin.x, origin.z, 2.2, 0.9, rot_y)

	const CLEAR_W := 2.90
	const CLEAR_H := 1.15
	const BEAM_H := 0.36
	const BEAM_D := 0.36
	var post_x := CLEAR_W * 0.5 + 0.16

	# Side posts on Layer 1 + upper knee braces tucked cleanly ABOVE the 1.15 m slide clearance
	for sx: float in [-post_x, post_x]:
		var post := _make_static_box("GantryPost", Vector3(0.28, 2.15, 0.28), Vector3(sx, 1.075, 0.0), _timber_vert_mat, false)
		post.add_to_group("cover_object")
		root.add_child(post)
		root.add_child(_make_tapered_plinth(Vector3(sx, 0.0, 0.0), 0.25, 0.20, 0.22))
		var sgn := -signf(sx)
		var brace := _make_mesh_box(Vector3(0.13, 0.58, 0.13), Vector3(sx + sgn * 0.26, CLEAR_H + BEAM_H + 0.24, 0.0), _timber_vert_mat)
		brace.rotation.z = -sgn * 0.78
		root.add_child(brace)

	# Low-clearance overhead sawmill beam (y = 1.15..1.51 m) on Collision Layer 2:
	# Standing character (mask 3, height 1.72 m) hits it; Sliding character (0.90 m) glides under; Camera (mask 1) never clips!
	var beam_body := StaticBody3D.new()
	beam_body.name = "SlideBeam"
	beam_body.collision_layer = 2
	beam_body.collision_mask = 0
	beam_body.set_meta("traversable", false)
	beam_body.position = Vector3(0.0, CLEAR_H + BEAM_H * 0.5, 0.0)
	var bcol := CollisionShape3D.new()
	var bbox := BoxShape3D.new()
	bbox.size = Vector3(CLEAR_W + 0.65, BEAM_H, BEAM_D)
	bcol.shape = bbox
	beam_body.add_child(bcol)
	beam_body.add_child(_make_mesh_box(Vector3(CLEAR_W + 0.65, BEAM_H, BEAM_D), Vector3.ZERO, _timber_mat))
	for strap_x: float in [-post_x + 0.06, -0.55, 0.55, post_x - 0.06]:
		beam_body.add_child(_make_mesh_box(Vector3(0.08, BEAM_H + 0.02, BEAM_D + 0.025), Vector3(strap_x, 0.0, 0.0), _iron_mat))
	root.add_child(beam_body)

	# Upper truss tie-beam framing above (visual only)
	root.add_child(_make_mesh_box(Vector3(CLEAR_W + 0.60, 0.20, 0.24), Vector3(0.0, 2.05, 0.0), _timber_mat))
	_spawn_prop(root, "lantern", Vector3(post_x - 0.20, 1.85, 0.22), 0.3, 1.15, false, false, false)


func _build_slide_trunk_arch(label: String, origin: Vector3, rot_y: float) -> void:
	var root := Node3D.new()
	root.name = label
	root.position = origin
	root.rotation.y = rot_y
	add_child(root)
	_register_blocker(origin.x, origin.z, 2.6, 0.9, rot_y)

	const PASS_W := 2.75
	const CLEAR_H := 1.15
	const LOG_R := 0.26
	var leg_x := PASS_W * 0.5 + 0.35

	# Timber A-frame log cribbing supports on Layer 1 (crossed round posts + invisible collider)
	for sx: float in [-leg_x, leg_x]:
		var crib := StaticBody3D.new()
		crib.name = "TrunkCrib"
		crib.position = Vector3(sx, 0.625, 0.0)
		crib.add_to_group("cover_object")
		var ccol := CollisionShape3D.new()
		var cbox := BoxShape3D.new()
		cbox.size = Vector3(0.65, 1.25, 0.85)
		ccol.shape = cbox
		crib.add_child(ccol)
		for sz_s: float in [-1.0, 1.0]:
			var leg := _make_round_post(0.105, 1.48, Vector3(0.0, 0.0, sz_s * 0.24), _log_bark_mat)
			leg.rotation.x = -sz_s * 0.34
			crib.add_child(leg)
		var saddle := _make_round_post(0.11, 0.78, Vector3(0.0, 0.42, 0.0), _log_bark_mat)
		saddle.rotation.x = PI * 0.5
		crib.add_child(saddle)
		crib.add_child(_make_mesh_box(Vector3(0.24, 0.06, 0.52), Vector3(0.0, 0.44, 0.0), _iron_mat))
		root.add_child(crib)
		_build_snow_collar(root, Vector3(sx, 0.02, 0.0), 0.95, 0.22)

	# Propped fallen pine trunk mesh + Layer 2 collider at 1.15 m clearance
	var st_bark := SurfaceTool.new()
	st_bark.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_ends := SurfaceTool.new()
	st_ends.begin(Mesh.PRIMITIVE_TRIANGLES)
	var vb := [0]
	var ve := [0]
	_append_pine_log(st_bark, vb, st_ends, ve, Vector3.ZERO, 4.6, LOG_R, true, Color(0.42, 0.71, 0.55))
	st_bark.generate_normals()
	st_bark.set_material(_log_bark_mat)
	var log_mesh := st_bark.commit()
	st_ends.generate_normals()
	st_ends.set_material(_log_end_mat)
	st_ends.commit(log_mesh)

	var log_body := StaticBody3D.new()
	log_body.name = "ProppedTrunk"
	log_body.collision_layer = 2
	log_body.collision_mask = 0
	log_body.set_meta("traversable", false)
	log_body.position = Vector3(0.0, CLEAR_H + LOG_R, 0.0)
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(4.6, LOG_R * 2.0, LOG_R * 2.0)
	col.shape = box
	log_body.add_child(col)
	var mi := MeshInstance3D.new()
	mi.mesh = log_mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	log_body.add_child(mi)
	root.add_child(log_body)


func _build_traversal_fences_and_hurdles(terrain: ALPINE_TERRAIN) -> void:
	# 1) Split-Rail Wooden Logging Fences (2.8 x 1.00 x 0.24 m -> Hurdle!)
	var fences := [
		["LoggingFence_RoadSW", Vector3(-20.0, 0.0, 27.6), -0.78, 2.8],
		["LoggingFence_Spur", Vector3(-10.5, 0.0, 19.6), 1.35, 2.8],
		["LoggingFence_NorthGlade", Vector3(-6.5, 0.0, 3.0), 0.25, 3.0],
		["LoggingFence_YardSouth", Vector3(16.5, 0.0, 29.0), -0.15, 3.0],
	]
	for f: Array in fences:
		_build_split_rail_fence(String(f[0]), f[1], float(f[2]), float(f[3]), 1.00)

	# 2) Timber Sawhorse Barricades (2.4 x 0.98 x 0.36 m -> Hurdle!)
	_build_sawhorse_barricade("Sawhorse_YardWest", Vector3(0.5, 0.0, 25.2), -0.32, 2.4, 0.98)
	_build_sawhorse_barricade("Sawhorse_YardEast", Vector3(19.5, 0.0, 23.5), 0.45, 2.4, 0.98)

	# 3) Propped Hurdle Logs in the NW Snowy Glade (3.2 x 0.96 x 0.44 m -> Hurdle!)
	_build_hurdle_log("FallenLog_Hurdle1", Vector3(-14.5, 0.0, 3.8), 0.40, 3.2, 0.96, terrain)
	_build_hurdle_log("FallenLog_Hurdle2", Vector3(-10.5, 0.0, -3.5), -0.35, 3.2, 1.02, terrain)


func _build_split_rail_fence(label: String, origin: Vector3, rot_y: float, length: float, height: float) -> void:
	var body := StaticBody3D.new()
	body.name = label
	body.position = origin
	body.rotation.y = rot_y
	body.set_meta("traversable", true)
	body.add_to_group("cover_object")
	add_child(body)
	_register_blocker(origin.x, origin.z, length * 0.52, 0.45, rot_y)

	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(length, height, 0.24)
	col.shape = box
	col.position = Vector3(0.0, height * 0.5, 0.0)
	body.add_child(col)

	for px: float in [-length * 0.44, 0.0, length * 0.44]:
		body.add_child(_make_round_post(0.072, height + 0.04, Vector3(px, (height + 0.04) * 0.5, 0.0), _log_bark_mat))
	body.add_child(_make_mesh_box(Vector3(length, 0.11, 0.14), Vector3(0.0, height - 0.055, 0.0), _timber_mat))
	body.add_child(_make_mesh_box(Vector3(length - 0.04, 0.10, 0.10), Vector3(0.0, height * 0.52, 0.0), _timber_mat))
	body.add_child(_make_mesh_box(Vector3(length - 0.04, 0.09, 0.10), Vector3(0.0, 0.22, 0.0), _timber_mat))


func _build_sawhorse_barricade(label: String, origin: Vector3, rot_y: float, length: float, height: float) -> void:
	var body := StaticBody3D.new()
	body.name = label
	body.position = origin
	body.rotation.y = rot_y
	body.set_meta("traversable", true)
	body.add_to_group("cover_object")
	add_child(body)
	_register_blocker(origin.x, origin.z, length * 0.52, 0.55, rot_y)

	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(length, height, 0.36)
	col.shape = box
	col.position = Vector3(0.0, height * 0.5, 0.0)
	body.add_child(col)

	# Top heavy timber beam + middle rail + A-frame legs
	body.add_child(_make_mesh_box(Vector3(length, 0.18, 0.24), Vector3(0.0, height - 0.09, 0.0), _timber_mat))
	body.add_child(_make_mesh_box(Vector3(length - 0.18, 0.12, 0.12), Vector3(0.0, height * 0.45, 0.0), _timber_mat))
	for lx: float in [-length * 0.38, length * 0.38]:
		for tilt: float in [-0.36, 0.36]:
			var leg := _make_mesh_box(Vector3(0.11, height * 1.05, 0.11), Vector3(lx, height * 0.46, sin(tilt) * 0.18), _timber_vert_mat)
			leg.rotation.x = tilt
			body.add_child(leg)


func _build_hurdle_log(label: String, origin: Vector3, rot_y: float, length: float, top_h: float, terrain: ALPINE_TERRAIN) -> void:
	var by := terrain.bank_height_at(origin.x, origin.z)
	var body := StaticBody3D.new()
	body.name = label
	body.position = Vector3(origin.x, by, origin.z)
	body.rotation.y = rot_y
	body.set_meta("traversable", true)
	body.add_to_group("cover_object")
	add_child(body)
	_register_blocker(origin.x, origin.z, length * 0.52, 0.55, rot_y)

	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(length, top_h, 0.44)
	col.shape = box
	col.position = Vector3(0.0, top_h * 0.5, 0.0)
	body.add_child(col)

	# Bottom bed log + top propped hurdle log on notched skids (creates crisp 0.96-1.02 m Hurdle height!)
	const R_BOT := 0.23
	const R_TOP := 0.22
	var st_bark := SurfaceTool.new()
	st_bark.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_ends := SurfaceTool.new()
	st_ends.begin(Mesh.PRIMITIVE_TRIANGLES)
	var vb := [0]
	var ve := [0]
	_append_pine_log(st_bark, vb, st_ends, ve, Vector3(0.0, R_BOT, 0.0), length, R_BOT, false, Color(0.25, 0.42, 0.65))
	_append_pine_log(st_bark, vb, st_ends, ve, Vector3(0.0, top_h - R_TOP, 0.0), length * 0.96, R_TOP, true, Color(0.75, 0.18, 0.48))
	st_bark.generate_normals()
	st_bark.set_material(_log_bark_mat)
	var mesh := st_bark.commit()
	st_ends.generate_normals()
	st_ends.set_material(_log_end_mat)
	st_ends.commit(mesh)

	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	body.add_child(mi)
	for sx: float in [-length * 0.36, length * 0.36]:
		for sz_s: float in [-0.24, 0.24]:
			body.add_child(_make_round_post(0.055, top_h, Vector3(sx, top_h * 0.5, sz_s), _log_bark_mat))
	_build_snow_collar(body, Vector3(0.0, 0.02, 0.0), length * 0.42, 0.22)


# ------------------------------------------------------------------ Concrete Barriers & Dense Prop Clusters

func _build_checkpoint_barriers() -> void:
	var barriers := [
		[Vector3(-14.2, 0.0, 23.8), -0.45],
		[Vector3(-12.4, 0.0, 24.6), -0.36],
		[Vector3(-1.5, 0.0, 11.5), -2.25],
		[Vector3(7.5, 0.0, 2.5), -0.78],
		[Vector3(11.8, 0.0, 30.8), 0.18],
	]
	for b: Array in barriers:
		# Tapered Jersey barrier collider sized to 0.45 m top depth x 0.88 m height -> crisp Hurdle!
		_spawn_prop(self, "barrier", b[0], float(b[1]), 1.05, true, true, true, Vector3.ZERO, false, Vector3(1.60, 0.90, 0.45))


func _build_prop_clusters(terrain: ALPINE_TERRAIN) -> void:
	# 1) SW Road Approach Staging Area on timber pallet (grounded foreground/midground from spawn)
	_build_pallet(self, Vector3(-18.5, 0.0, 31.0), -0.60, 2.5, 1.6)
	_spawn_prop(self, "barrel_1", Vector3(-18.2, 0.11, 30.3), 0.5, 1.0, true, false, true)
	_spawn_prop(self, "barrel_2", Vector3(-17.6, 0.11, 30.8), 1.8, 1.0, true, false, true)
	_spawn_prop(self, "mil_crate", Vector3(-19.2, 0.11, 31.5), -0.60, 1.15, true, true, true)
	_spawn_prop(self, "crate_1", Vector3(-19.1, 0.64, 31.5), -0.35, 1.05, false, false, false)
	_spawn_prop(self, "jerrycan", Vector3(-18.4, 0.11, 31.2), 0.35, 1.05, false, false, false)
	_spawn_prop(self, "tyre", Vector3(-17.2, 0.30, 31.6), 0.4, 1.05, false, false, false, Vector3(0.0, 0.0, 0.22))
	_spawn_prop(self, "stump", Vector3(-21.8, 0.0, 24.5), 1.1, 0.88, true, false, true, Vector3.ZERO, true)
	_spawn_prop(self, "axe", Vector3(-21.75, 1.04, 24.55), 0.6, 1.15, false, false, false, Vector3(2.48, 0.0, 0.0))

	# 2) West Yard Entrance Barricade & Supply Cluster on pallet
	_build_pallet(self, Vector3(-2.5, 0.0, 26.8), 0.15, 2.8, 1.5)
	_spawn_prop(self, "old_mil", Vector3(-3.2, 0.11, 27.0), 0.15, 1.05, true, true, true)
	_spawn_prop(self, "mil_crate", Vector3(-3.4, 0.42, 26.9), 0.22, 1.05, true, true, false)
	_spawn_prop(self, "crate_2", Vector3(-1.6, 0.11, 26.5), -0.35, 1.15, true, true, true)
	_spawn_prop(self, "crate_1", Vector3(-1.7, 0.64, 26.5), -0.18, 1.10, false, false, false)
	_spawn_prop(self, "barrel_1", Vector3(-4.6, 0.0, 24.2), 0.8, 1.0, true, false, true)
	_spawn_prop(self, "barrel_2", Vector3(-3.9, 0.0, 24.5), 2.1, 1.0, true, false, true)
	_spawn_prop(self, "spade", Vector3(-4.25, 0.0, 24.75), 0.2, 1.05, false, false, false, Vector3(-0.18, 0.0, 0.0))
	_spawn_prop(self, "ammo", Vector3(-3.3, 0.91, 26.9), 0.55, 1.15, false, false, false)

	# 3) North Ford Barricade & Generator Post on pallet
	_build_pallet(self, Vector3(3.8, 0.0, 8.2), -0.55, 2.6, 1.6)
	_spawn_prop(self, "mil_crate", Vector3(3.4, 0.11, 7.8), -0.55, 1.15, true, true, true)
	_spawn_prop(self, "crate_2", Vector3(3.5, 0.64, 7.8), -0.40, 1.0, false, false, false)
	_spawn_prop(self, "generator", Vector3(4.5, 0.11, 8.5), -1.1, 1.15, true, false, true)
	_spawn_prop(self, "barrel_1", Vector3(2.4, 0.0, 8.9), 0.2, 1.0, true, false, true)
	_spawn_prop(self, "propane", Vector3(4.1, 0.11, 9.1), 0.7, 1.10, false, false, false)
	_spawn_prop(self, "lantern", Vector3(3.3, 1.11, 7.8), 0.0, 1.2, false, false, false)

	# 4) Outdoor Yard Workbench & Tool Depot (south-west of Logging Shed)
	_build_pallet(self, Vector3(16.0, 0.0, 21.8), -0.20, 2.6, 1.5)
	_spawn_prop(self, "table", Vector3(15.6, 0.11, 21.7), -0.20, 1.05, true, false, true, Vector3.ZERO, true)
	_spawn_prop(self, "toolbox", Vector3(15.4, 0.95, 21.6), 0.35, 1.05, false, false, false, Vector3.ZERO, true)
	_spawn_prop(self, "handsaw", Vector3(15.9, 0.95, 21.8), 0.85, 1.10, false, false, false, Vector3(0.0, 0.0, PI * 0.5), true)
	_spawn_prop(self, "barrel_2", Vector3(17.1, 0.11, 21.5), 1.3, 1.0, true, false, true, Vector3.ZERO, true)
	_spawn_prop(self, "barrel_1", Vector3(17.7, 0.11, 21.9), 0.4, 1.0, true, false, true, Vector3.ZERO, true)
	_spawn_prop(self, "tool_chest", Vector3(14.5, 0.0, 21.5), 0.45, 1.15, true, false, true, Vector3.ZERO, true)
	_spawn_prop(self, "hand_truck", Vector3(16.6, 0.0, 22.8), -0.8, 1.05, true, false, true, Vector3.ZERO, true)
	_build_sawdust_mound(self, Vector3(14.2, 0.0, 19.6), 1.45, 0.20)

	# 5) NE Shed Flank & Lumber Prep Area
	_spawn_prop(self, "mil_crate", Vector3(17.2, 0.0, 9.2), 0.14, 1.15, true, true, true)
	_spawn_prop(self, "mil_crate", Vector3(17.3, 0.53, 9.2), 0.05, 1.05, true, true, false)
	_spawn_prop(self, "crate_1", Vector3(18.6, 0.0, 9.5), -0.35, 1.15, true, true, true)
	_spawn_prop(self, "barrel_1", Vector3(16.0, 0.0, 9.8), 0.9, 1.0, true, false, true)
	_spawn_prop(self, "barrel_2", Vector3(16.4, 0.0, 10.5), 1.6, 1.0, true, false, true)
	_spawn_prop(self, "stump", Vector3(15.8, -0.04, 13.8), 0.4, 0.80, true, false, true, Vector3.ZERO, true)
	_spawn_prop(self, "axe", Vector3(15.82, 0.98, 13.80), -0.3, 1.15, false, false, false, Vector3(2.48, 0.0, 0.0), true)
	_spawn_prop(self, "tyre", Vector3(17.5, 0.08, 11.4), 0.0, 1.15, false, false, false, Vector3(PI * 0.5, 0.0, 0.0), true)

	# 6) South Yard Barricade & Rear Supply Dump
	_spawn_prop(self, "mil_crate", Vector3(3.8, 0.0, 29.0), 0.42, 1.15, true, true, true)
	_spawn_prop(self, "crate_2", Vector3(5.0, 0.0, 28.4), -0.20, 1.15, true, true, true)
	_spawn_prop(self, "crate_1", Vector3(3.8, 0.53, 29.0), 0.30, 1.05, false, false, false)
	_spawn_prop(self, "barrel_1", Vector3(5.8, 0.0, 29.2), 1.1, 1.0, true, false, true)
	_spawn_prop(self, "old_mil", Vector3(19.5, 0.0, 26.8), 0.18, 1.05, true, true, true)
	_spawn_prop(self, "barrel_2", Vector3(21.0, 0.0, 27.1), 0.7, 1.0, true, false, true)
	_spawn_prop(self, "bucket", Vector3(18.6, 0.0, 26.6), 0.4, 1.05, false, false, false)

	# 7) NE Road Exit Guard Post & Creek Crossing Props
	_spawn_prop(self, "barrel_1", Vector3(9.8, 0.0, -7.2), 0.2, 1.0, true, false, true)
	_spawn_prop(self, "barrel_2", Vector3(10.4, 0.0, -7.7), 1.4, 1.0, true, false, true)
	_spawn_prop(self, "mil_crate", Vector3(9.5, 0.0, -9.0), -0.82, 1.15, true, true, true)
	_spawn_prop(self, "crate_1", Vector3(9.5, 0.53, -9.0), -0.60, 1.05, false, false, false)
	_spawn_prop(self, "jerrycan", Vector3(8.9, 0.0, -8.2), 0.5, 1.05, false, false, false)

	# 7b) Outdoor Snow-Capped Banded Lumber Stacks (traversable 0.90-1.05 m Mantle) + Yard/Perimeter Dressing
	_build_lumber_bundle(self, Vector3(12.2, 0.0, 20.4), -0.18, 3.0, 1.15, 5, true)
	_build_lumber_bundle(self, Vector3(22.3, 0.0, 23.0), -0.40, 3.2, 1.10, 5, true)
	_build_lumber_bundle(self, Vector3(20.5, 0.0, 10.8), -0.22, 3.2, 1.15, 5, true)
	_build_lumber_bundle(self, Vector3(-5.2, 0.0, 15.8), 0.45, 2.8, 1.10, 5, true)
	_build_pallet(self, Vector3(-6.8, 0.0, 24.2), -0.30, 2.8, 1.5)
	_spawn_prop(self, "mil_crate", Vector3(-7.6, 0.11, 24.0), -0.30, 1.15, true, true, true)
	_spawn_prop(self, "crate_2", Vector3(-6.4, 0.11, 24.5), 0.45, 1.10, true, true, true)
	_spawn_prop(self, "barrel_1", Vector3(-5.5, 0.11, 23.9), 0.8, 1.0, true, false, true)
	_spawn_prop(self, "tyre", Vector3(-8.2, 0.08, 23.6), 0.0, 1.10, false, false, false, Vector3(PI * 0.5, 0.0, 0.0))
	# SE Shed Corner Supply Cache (well clear of ShedSideStep_100 East & South approaches!)
	_build_pallet(self, Vector3(25.8, 0.0, 22.2), 0.22, 2.4, 1.4)
	_spawn_prop(self, "crate_2", Vector3(25.2, 0.11, 22.3), 0.22, 1.15, true, true, true)
	_spawn_prop(self, "barrel_1", Vector3(26.3, 0.11, 21.8), 1.5, 1.0, true, false, true)
	_spawn_prop(self, "barrel_2", Vector3(26.7, 0.11, 22.5), 0.2, 1.0, true, false, true)
	_build_sawdust_mound(self, Vector3(24.5, 0.0, 23.8), 1.4, 0.18)

	# 7c) NE Corridor & NW Lookout Snow Apron Dressing (fills remaining bare perimeter snow naturally)
	_build_lumber_bundle(self, Vector3(14.8, 0.0, -2.5), 0.32, 2.8, 1.10, 5, true)
	_spawn_prop(self, "barrel_1", Vector3(16.8, 0.0, -3.2), 0.6, 1.0, true, false, true)
	_spawn_prop(self, "crate_1", Vector3(17.5, 0.0, -2.6), -0.4, 1.10, true, true, true)
	_spawn_prop(self, "bucket", Vector3(16.4, 0.0, -2.1), 0.2, 1.05, false, false, false)
	_build_snow_collar(self, Vector3(13.2, 0.02, -4.6), 0.95, 0.20)
	_spawn_prop(self, "stump", Vector3(13.2, 0.0, -4.6), 0.9, 0.92, true, false, true)

	_build_pallet(self, Vector3(-22.2, 0.0, -5.8), 0.55, 2.2, 1.35)
	_spawn_prop(self, "mil_crate", Vector3(-22.6, 0.11, -5.6), 0.55, 1.10, true, true, true)
	_spawn_prop(self, "crate_2", Vector3(-21.6, 0.11, -6.1), 0.20, 1.05, true, true, true)
	_spawn_prop(self, "barrel_2", Vector3(-22.8, 0.11, -6.4), 1.1, 1.0, true, false, true)
	_build_snow_collar(self, Vector3(-20.4, 0.02, -3.5), 0.85, 0.18)
	_spawn_prop(self, "stump", Vector3(-20.4, 0.0, -3.5), 2.1, 0.86, true, false, true)

	# 8) Photogrammetry Boulders & Logged Tree Stumps framing the tightened snowy glade & yard edge
	var hero_boulders := [
		[Vector3(-18.2, 0.0, 14.5), 0.4, 1.15],
		[Vector3(-11.5, 0.0, 0.5), 1.7, 1.25],
		[Vector3(-1.2, 0.0, -7.5), 2.3, 1.25],
		[Vector3(-25.8, 0.0, 27.2), 0.9, 1.25],
		[Vector3(-22.5, 0.0, -16.5), 2.8, 1.30],
		[Vector3(28.8, 0.0, 24.8), 1.2, 1.35],
		[Vector3(24.5, 0.0, -1.5), 0.5, 1.25],
		[Vector3(-8.5, 0.0, 27.5), 2.1, 1.10],
		[Vector3(-25.0, 0.0, 19.5), 1.4, 1.30],
		[Vector3(-19.5, 0.0, 6.2), 2.5, 1.10],
		[Vector3(-7.0, 0.0, -14.0), 0.7, 1.30],
		[Vector3(16.0, 0.0, -12.5), 1.9, 1.20],
	]
	for hb: Array in hero_boulders:
		var p: Vector3 = hb[0]
		var s: Dictionary = terrain.sample(p.x, p.z)
		var by := float(s.bank_y)
		p.y = by - 0.14
		var sc: float = float(hb[2])
		var on_snow := float(s.snow) > 0.55
		if on_snow:
			_build_snow_collar(self, Vector3(p.x, by + 0.02, p.z), 1.10 * sc, 0.22 * sc)
		_spawn_prop(self, "boulder", p, float(hb[1]), sc, true, false, true, Vector3.ZERO, not on_snow)

	var hero_stumps := [
		[Vector3(-25.5, 0.0, 23.0), 0.5, 0.92],
		[Vector3(-21.0, 0.0, 12.0), 1.9, 1.05],
		[Vector3(-13.2, 0.0, -7.2), 2.6, 0.95],
		[Vector3(-4.0, 0.0, -11.5), 0.8, 1.00],
		[Vector3(24.5, 0.0, 24.5), 2.2, 0.96],
		[Vector3(-14.5, 0.0, 30.5), 0.2, 1.02],
		[Vector3(4.5, 0.0, 32.5), 1.6, 0.90],
		[Vector3(-22.5, 0.0, 19.5), 1.1, 0.95],
		[Vector3(-3.0, 0.0, 24.0), 2.4, 0.88],
		[Vector3(19.0, 0.0, -4.0), 0.3, 0.96],
		[Vector3(-18.5, 0.0, -2.5), 1.8, 0.92],
	]
	for hs: Array in hero_stumps:
		var p: Vector3 = hs[0]
		var s: Dictionary = terrain.sample(p.x, p.z)
		var by := float(s.bank_y)
		p.y = by - 0.08
		var sc: float = float(hs[2])
		var on_snow := float(s.snow) > 0.55
		if on_snow:
			_build_snow_collar(self, Vector3(p.x, by + 0.02, p.z), 0.90 * sc, 0.18 * sc)
		_spawn_prop(self, "stump", p, float(hs[1]), sc, true, false, true, Vector3.ZERO, not on_snow)


# ------------------------------------------------------------------ Layered Lumber Bundle & Slatted Railings

func _build_lumber_bundle(parent: Node3D, origin: Vector3, rot_y: float, length: float, width: float, layers: int, outdoor := false) -> void:
	var root := Node3D.new()
	root.position = origin
	root.rotation.y = rot_y
	parent.add_child(root)

	const BOARD_H := 0.095
	const STICKER_H := 0.035
	const GAP_Z := 0.025
	const BOARDS_ACROSS := 4
	var board_w := (width - GAP_Z * float(BOARDS_ACROSS - 1)) / float(BOARDS_ACROSS)
	var total_h := 0.10 + float(layers) * (BOARD_H + STICKER_H)
	var b_mat: Material = _lumber_outdoor_mat if outdoor else _lumber_mat

	for sx: float in [-length * 0.36, 0.0, length * 0.36]:
		root.add_child(_make_mesh_box(Vector3(0.14, 0.10, width + 0.08), Vector3(sx, 0.05, 0.0), _timber_mat))

	var rng := RandomNumberGenerator.new()
	rng.seed = hash(origin)
	for l in layers:
		var y := 0.10 + float(l) * (BOARD_H + STICKER_H) + BOARD_H * 0.5
		for b in BOARDS_ACROSS:
			var bz := -width * 0.5 + board_w * 0.5 + float(b) * (board_w + GAP_Z)
			var blen := length * rng.randf_range(0.95, 1.03)
			var bx := rng.randf_range(-0.08, 0.08)
			root.add_child(_make_mesh_box(Vector3(blen, BOARD_H, board_w), Vector3(bx, y, bz), b_mat))
		if l < layers - 1:
			var sy := y + BOARD_H * 0.5 + STICKER_H * 0.5
			for sx: float in [-length * 0.35, 0.0, length * 0.35]:
				root.add_child(_make_mesh_box(Vector3(0.08, STICKER_H, width), Vector3(sx, sy, 0.0), _timber_mat))

	if outdoor:
		# Sculpted snow blanket resting on top of outdoor yard lumber stacks
		var cap := MeshInstance3D.new()
		cap.mesh = _roof_snow_mesh(length * 0.94, width * 0.96)
		cap.position = Vector3(0.0, total_h - 0.025, 0.0)
		cap.material_override = _roof_snow_mat
		root.add_child(cap)

	var body := StaticBody3D.new()
	body.add_to_group("cover_object")
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(length, total_h, width)
	col.shape = box
	col.position = Vector3(0.0, total_h * 0.5, 0.0)
	body.add_child(col)
	root.add_child(body)


func _make_slatted_rail(label: String, length: float, height: float, pos: Vector3, rot_y: float, traversable := false, thickness := 0.16) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = label
	body.position = pos
	body.rotation.y = rot_y
	body.set_meta("traversable", traversable)
	body.add_to_group("cover_object")

	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(length, height, thickness)
	col.shape = box
	col.position = Vector3(0.0, height * 0.5, 0.0)
	body.add_child(col)

	body.add_child(_make_mesh_box(Vector3(length, 0.10, 0.16), Vector3(0.0, height - 0.05, 0.0), _timber_mat))
	for ry: float in [0.22, 0.52, 0.80]:
		body.add_child(_make_mesh_box(Vector3(length, 0.16, 0.06), Vector3(0.0, ry, 0.0), _timber_mat))
	# Grounded vertical rail posts so standalone vault rails (DockVaultRail, Tower rails) never float
	var post_h := height - 0.05
	var end_x := length * 0.5 - 0.07
	var post_xs: Array[float] = [-end_x, end_x]
	if length >= 2.2:
		post_xs.append(0.0)
	for px: float in post_xs:
		body.add_child(_make_mesh_box(Vector3(0.12, post_h, 0.12), Vector3(px, post_h * 0.5, 0.0), _timber_vert_mat))
	return body


# ------------------------------------------------------------------ Procedural Geometry Helpers

static func _merged_aabb(node: Node3D) -> AABB:
	var has := false
	var out := AABB()
	for mi: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		var local_box := mi.get_aabb()
		var xf := Transform3D.IDENTITY
		var cur: Node = mi
		while cur != null and cur != node:
			if cur is Node3D:
				xf = (cur as Node3D).transform * xf
			cur = cur.get_parent()
		var world_box := xf * local_box
		out = world_box if not has else out.merge(world_box)
		has = true
	return out if has else AABB(Vector3(-0.5, 0.0, -0.5), Vector3.ONE)


static func _make_static_box(label: String, sz: Vector3, pos: Vector3, mat: Material, traversable: bool) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = label
	body.position = pos
	body.set_meta("traversable", traversable)
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = sz
	col.shape = box
	body.add_child(col)
	body.add_child(_make_mesh_box(sz, Vector3.ZERO, mat))
	return body


static func _make_mesh_box(sz: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var bm := BoxMesh.new()
	bm.size = sz
	var mi := MeshInstance3D.new()
	mi.mesh = bm
	mi.position = pos
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	return mi


static func _corrugated_roof_mesh(length: float, slope_len: float) -> ArrayMesh:
	const NX := 72
	const NZ := 4
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for iz in NZ + 1:
		var v := float(iz) / float(NZ)
		var z := (v - 0.5) * slope_len
		for ix in NX + 1:
			var u := float(ix) / float(NX)
			var x := (u - 0.5) * length
			var rib := sin(x * 46.0) * 0.024
			st.set_uv(Vector2(u, v))
			st.add_vertex(Vector3(x, rib, z))
	for iz in NZ:
		for ix in NX:
			var i := iz * (NX + 1) + ix
			var j := i + NX + 1
			st.add_index(i); st.add_index(i + 1); st.add_index(j)
			st.add_index(i + 1); st.add_index(j + 1); st.add_index(j)
	st.generate_normals()
	return st.commit()


func _build_pallet(parent: Node3D, origin: Vector3, rot_y: float, length: float, width: float) -> void:
	var root := Node3D.new()
	root.position = origin
	root.rotation.y = rot_y
	parent.add_child(root)
	for rz: float in [-width * 0.42, 0.0, width * 0.42]:
		root.add_child(_make_mesh_box(Vector3(length, 0.07, 0.10), Vector3(0.0, 0.035, rz), _timber_mat))
	var slats := maxi(5, int(length / 0.24))
	for i in slats:
		var sx := lerpf(-length * 0.46, length * 0.46, float(i) / float(slats - 1))
		root.add_child(_make_mesh_box(Vector3(0.16, 0.035, width), Vector3(sx, 0.09, 0.0), _timber_mat))


func _build_snow_collar(parent: Node3D, origin: Vector3, radius: float, height: float) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	const RINGS := 4
	const SEGS := 12
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(origin)
	var ph := rng.randf() * TAU
	for r_i in RINGS + 1:
		var f := float(r_i) / float(RINGS)
		var rad := f * radius
		var y := pow(1.0 - f, 1.85) * height * 0.65
		for s_i in SEGS + 1:
			var a := TAU * float(s_i) / float(SEGS)
			var lump := 1.0 + 0.18 * sin(a * 3.0 + ph) * f
			st.set_uv(Vector2(0.5 + cos(a) * f * 0.5, 0.5 + sin(a) * f * 0.5))
			st.add_vertex(Vector3(cos(a) * rad * 1.18 * lump, y - 0.06, sin(a) * rad * 1.18 * lump))
	for r_i in RINGS:
		for s_i in SEGS:
			var i := r_i * (SEGS + 1) + s_i
			var j := i + SEGS + 1
			st.add_index(i); st.add_index(i + 1); st.add_index(j)
			st.add_index(i + 1); st.add_index(j + 1); st.add_index(j)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.position = origin
	mi.material_override = _roof_snow_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)


func _build_sawdust_mound(parent: Node3D, origin: Vector3, radius: float, height: float) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	const RINGS := 4
	const SEGS := 12
	for r_i in RINGS + 1:
		var f := float(r_i) / float(RINGS)
		var rad := f * radius
		var y := pow(1.0 - f, 1.45) * height
		for s_i in SEGS + 1:
			var a := TAU * float(s_i) / float(SEGS)
			var lump := 1.0 + 0.16 * sin(a * 3.0 + 0.7) * f
			st.set_uv(Vector2(0.5 + cos(a) * f * 0.5, 0.5 + sin(a) * f * 0.5))
			st.add_vertex(Vector3(cos(a) * rad * lump, y - 0.02, sin(a) * rad * lump))
	for r_i in RINGS:
		for s_i in SEGS:
			var i := r_i * (SEGS + 1) + s_i
			var j := i + SEGS + 1
			st.add_index(i); st.add_index(i + 1); st.add_index(j)
			st.add_index(i + 1); st.add_index(j + 1); st.add_index(j)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.position = origin
	mi.material_override = _sawdust_mat
	parent.add_child(mi)


func _make_tapered_plinth(pos: Vector3, bot_r: float, top_r: float, h: float) -> MeshInstance3D:
	var cm := CylinderMesh.new()
	cm.bottom_radius = bot_r
	cm.top_radius = top_r
	cm.height = h
	cm.radial_segments = 8
	var mi := MeshInstance3D.new()
	mi.mesh = cm
	mi.position = pos + Vector3(0.0, h * 0.5, 0.0)
	mi.material_override = _plinth_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	return mi


static func _make_round_post(radius: float, height: float, pos: Vector3, mat: Material) -> MeshInstance3D:
	var cm := CylinderMesh.new()
	cm.top_radius = radius * 0.88
	cm.bottom_radius = radius * 1.08
	cm.height = height
	cm.radial_segments = 8
	var mi := MeshInstance3D.new()
	mi.mesh = cm
	mi.position = pos
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	return mi


static func _roof_snow_mesh(length: float, slope_len: float) -> ArrayMesh:
	const NX := 28
	const NZ := 8
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for iz in NZ + 1:
		var v := float(iz) / float(NZ)
		var z := (v - 0.5) * slope_len
		# Keep ridge edge tight and flush (no bulging wave above the ridge!), slight drifted pillow toward eaves
		var edge_z := smoothstep(0.0, 0.25, v) * smoothstep(1.0, 0.82, v)
		for ix in NX + 1:
			var u := float(ix) / float(NX)
			var x := (u - 0.5) * length
			var edge_x := smoothstep(0.0, 0.08, u) * smoothstep(1.0, 0.92, u)
			var lump := 0.5 + 0.5 * sin(x * 0.9 + z * 1.4) * cos(x * 0.6 - z * 0.9)
			var h := 0.042 * edge_x * edge_z * (0.72 + 0.36 * lump)
			st.set_uv(Vector2(u * 3.0, v * 2.0))
			st.add_vertex(Vector3(x, h - 0.008, z))
	for iz in NZ:
		for ix in NX:
			var i := iz * (NX + 1) + ix
			var j := i + NX + 1
			st.add_index(i); st.add_index(i + 1); st.add_index(j)
			st.add_index(i + 1); st.add_index(j + 1); st.add_index(j)
	st.generate_normals()
	return st.commit()


static func _hip_roof_mesh(width: float, rise: float) -> ArrayMesh:
	var h := width * 0.5
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var peak := Vector3(0.0, rise, 0.0)
	var corners := [
		Vector3(-h, 0.0, -h),
		Vector3(h, 0.0, -h),
		Vector3(h, 0.0, h),
		Vector3(-h, 0.0, h),
	]
	for k in 4:
		var a: Vector3 = corners[k]
		var b: Vector3 = corners[(k + 1) % 4]
		st.set_uv(Vector2(0.0, 0.0))
		st.add_vertex(a)
		st.set_uv(Vector2(1.0, 0.0))
		st.add_vertex(b)
		st.set_uv(Vector2(0.5, 1.0))
		st.add_vertex(peak)
	st.generate_normals()
	return st.commit()


static func _append_pine_log(
	st_bark: SurfaceTool,
	vb: Array,
	st_ends: SurfaceTool,
	ve: Array,
	center: Vector3,
	length: float,
	radius: float,
	snow_top: bool,
	end_seed: Color = Color(0.5, 0.5, 0.5)
) -> void:
	const RINGS := 8
	const SIDES := 24
	var base_i: int = vb[0]
	for r_idx in RINGS + 1:
		var f := float(r_idx) / float(RINGS)
		var x := center.x + (f - 0.5) * length
		var taper := lerpf(1.05, 0.91, f)
		var bow_y := sin(f * PI) * 0.015
		for s_idx in SIDES + 1:
			var a := TAU * float(s_idx) / float(SIDES)
			var ny := sin(a)
			var nz := cos(a)
			var gnarl := 1.0 + 0.045 * sin(a * 4.0 + f * 6.0 + end_seed.r * 6.28) + 0.025 * cos(a * 7.0 - f * 9.0)
			var rad := radius * taper * gnarl
			var shade := lerpf(0.70, 1.05, clampf(ny * 0.5 + 0.5, 0.0, 1.0))
			if not snow_top:
				shade *= 0.82
			st_bark.set_color(Color(shade, shade, shade))
			st_bark.set_uv(Vector2(float(s_idx) / float(SIDES), f * 2.4 + end_seed.g))
			st_bark.add_vertex(Vector3(x, center.y + bow_y + ny * rad, center.z + nz * rad))
	for r_idx in RINGS:
		for s_idx in SIDES:
			var i := base_i + r_idx * (SIDES + 1) + s_idx
			var j := i + SIDES + 1
			st_bark.add_index(i); st_bark.add_index(i + 1); st_bark.add_index(j)
			st_bark.add_index(i + 1); st_bark.add_index(j + 1); st_bark.add_index(j)
	vb[0] = base_i + (RINGS + 1) * (SIDES + 1)

	# Sawn circular end-grain faces with unique per-log seed in COLOR.rgb
	var base_e: int = ve[0]
	for end_side: float in [-1.0, 1.0]:
		var f := 0.0 if end_side < 0.0 else 1.0
		var x := center.x + (f - 0.5) * length
		var rad := radius * lerpf(1.05, 0.91, f)
		var c_idx := base_e
		var side_seed := end_seed if end_side < 0.0 else Color(fmod(end_seed.r + 0.37, 1.0), fmod(end_seed.g + 0.53, 1.0), end_seed.b)
		st_ends.set_color(side_seed)
		st_ends.set_uv(Vector2(0.5, 0.5))
		st_ends.add_vertex(Vector3(x + end_side * 0.008, center.y, center.z))
		for s_idx in SIDES + 1:
			var a := TAU * float(s_idx) / float(SIDES)
			var gnarl := 1.0 + 0.045 * sin(a * 4.0 + f * 6.0 + end_seed.r * 6.28) + 0.025 * cos(a * 7.0 - f * 9.0)
			var r_end := rad * gnarl
			st_ends.set_color(side_seed)
			st_ends.set_uv(Vector2(0.5 + 0.49 * cos(a), 0.5 + 0.49 * sin(a)))
			st_ends.add_vertex(Vector3(x, center.y + sin(a) * r_end, center.z + cos(a) * r_end))
		for s_idx in SIDES:
			if end_side < 0.0:
				st_ends.add_index(c_idx); st_ends.add_index(c_idx + 1 + s_idx + 1); st_ends.add_index(c_idx + 1 + s_idx)
			else:
				st_ends.add_index(c_idx); st_ends.add_index(c_idx + 1 + s_idx); st_ends.add_index(c_idx + 1 + s_idx + 1)
		base_e += SIDES + 2
	ve[0] = base_e


static func _append_sandbag(
	st: SurfaceTool,
	vcount: Array,
	center: Vector3,
	yaw: float,
	pitch: float,
	length: float,
	height: float,
	width: float,
	tint: Color
) -> void:
	const SEG_X := 8
	const SEG_R := 10
	var base_i: int = vcount[0]
	var ca := cos(yaw)
	var sa := sin(yaw)
	for ix in SEG_X + 1:
		var u := float(ix) / float(SEG_X)
		var lx := (u - 0.5) * length
		var pinch := pow(sin(u * PI), 0.38)
		var droop := -0.018 * sin(u * PI)
		var wrinkle := 1.0 + 0.045 * sin(u * PI * 7.0 + yaw * 11.0)
		for ir in SEG_R + 1:
			var a := TAU * float(ir) / float(SEG_R)
			var ny := sin(a)
			var nz := cos(a)
			var flat_bot := 0.72 if ny < 0.0 else 1.0
			var ly := ny * (height * 0.5) * (0.22 + 0.78 * pinch) * flat_bot * wrinkle + droop + lx * pitch
			var lz := nz * (width * 0.5) * (0.38 + 0.62 * pinch) * wrinkle
			var crease := lerpf(0.68, 1.04, clampf(ny * 0.5 + 0.6, 0.0, 1.0))
			if absf(ny) < 0.22:
				crease *= 0.84
			var wx := center.x + lx * ca - lz * sa
			var wz := center.z + lx * sa + lz * ca
			st.set_color(tint * crease)
			st.set_uv(Vector2(u * 1.4, float(ir) / float(SEG_R)))
			st.add_vertex(Vector3(wx, center.y + ly, wz))
	for ix in SEG_X:
		for ir in SEG_R:
			var i := base_i + ix * (SEG_R + 1) + ir
			var j := i + SEG_R + 1
			st.add_index(i); st.add_index(i + 1); st.add_index(j)
			st.add_index(i + 1); st.add_index(j + 1); st.add_index(j)
	vcount[0] = base_i + (SEG_X + 1) * (SEG_R + 1)
