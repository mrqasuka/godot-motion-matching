# Standalone photorealistic winter snow showcase:
#   - Solo mannequin (Motion Matching locomotion, traversal, crouch-slide, ragdoll)
#   - 2 cm Hero Clipmap (real displaced self-shadows + 3D snow mounds + chunky rims)
#   - Discrete sculpted bootprints + swept slide/ragdoll craters + tumbling 3D snow clods
#   - Sunlit alpine spruce glade, snowfall, spindrift, volumetric fog, & Boot-Cam ([K])
# Hotkeys: [K] Boot-Cam  |  [L] Sky Preset  |  [M] Mud Scene  |  [T] Trail Debug  |  [V] Film Grade  |  [X] Clear
extends Node3D

const DEBUG_VIEW := preload("res://scripts/debug/debug_view.gd")
const INTERACTIVE_GROUND := preload("res://scripts/snow/interactive_ground.gd")
const WINTER_FOREST := preload("res://scripts/snow/winter_forest.gd")
const SNOW_FALL := preload("res://scripts/snow/snow_fall.gd")
const SNOW_SPINDRIFT := preload("res://scripts/snow/snow_spindrift.gd")
const SNOW_PARTICLES := preload("res://scripts/snow/snow_particles.gd")
const GRADE_SHADER := preload("res://shaders/snow/cinematic_grade.gdshader")
const MANNEQUIN_GEAR := preload("res://scripts/snow/mannequin_gear.gd")
const CHARACTER_WEATHERING := preload("res://scripts/snow/character_weathering.gd")

const TEX := "res://assets/snow_forest/textures/"

const COMPONENTS: Array[String] = [
	"res://scripts/traversal/traversal_component.gd",
	"res://scripts/ragdoll/ragdoll_component.gd",
	"res://scripts/interactions/interaction_component.gd",
	"res://scripts/audio/foley_component.gd",
	"res://scripts/game/body_switcher.gd",
]

enum SkyPreset { BRIGHT_ALPINE, GOLDEN_WINTER_SUN, MISTY_OVERCAST, BLUE_HOUR }

var ground: INTERACTIVE_GROUND
var forest: WINTER_FOREST
var snowfall: SNOW_FALL
var spindrift: SNOW_SPINDRIFT
var particles: SNOW_PARTICLES
var player: Player
var weathering: CHARACTER_WEATHERING

var _world_env: WorldEnvironment
var _pano_sky: Sky
var _pano_mat: PanoramaSkyMaterial
var _proc_sky: Sky
var _proc_mat: ProceduralSkyMaterial
var _sun_light: DirectionalLight3D
var _fill_light: DirectionalLight3D
var _mist_volume: FogVolume
var _mist_mat: FogMaterial

var _boot_cam: Camera3D
var _boot_cam_active := false

var _grade_mat: ShaderMaterial
var _gear_mats: Array[ShaderMaterial] = []
var _grade_enabled := true
var _sky_preset := SkyPreset.BRIGHT_ALPINE

var _hud_label: Label
var _debug_panel: Control
var _debug_rect: TextureRect
var _debug_visible := false


func _ready() -> void:
	if not DirAccess.dir_exists_absolute("res://databases/MotionMatchingData"):
		var msg := "The animations aren't set up yet. Run tools/extract_gasp.ps1 first (see README.md)."
		push_error(msg)
		var label := Label.new()
		label.text = msg
		add_child(label)
		return

	_setup_lighting()
	_setup_quality()
	_setup_ground_and_player()
	_setup_forest_and_atmosphere()
	_setup_boot_cam()
	_setup_grade()
	_setup_hud()
	apply_sky_preset(SkyPreset.BRIGHT_ALPINE)


func _process(dt: float) -> void:
	if weathering == null and not _gear_mats.is_empty() and player != null and is_instance_valid(player.character):
		var gy := player.character.global_position.y
		for gm: ShaderMaterial in _gear_mats:
			gm.set_shader_parameter("ground_y", gy)
	if _boot_cam_active and _boot_cam != null and player != null and is_instance_valid(player.character):
		var p_pos := player.character.get_global_transform_interpolated().origin
		var fwd := Vector3(sin(player.camera_yaw + PI), 0.0, cos(player.camera_yaw + PI)).normalized()
		var right := Vector3.UP.cross(fwd)
		var want_pos := p_pos - fwd * 1.75 + right * 0.15 + Vector3(0.0, 0.62, 0.0)
		var look_target := p_pos + fwd * 0.40 + Vector3(0.0, 0.28, 0.0)
		var alpha := 1.0 - pow(0.5, dt / 0.04)
		if _boot_cam.global_position == Vector3.ZERO:
			_boot_cam.global_position = want_pos
		else:
			_boot_cam.global_position = _boot_cam.global_position.lerp(want_pos, alpha)
		_boot_cam.look_at(look_target)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.is_echo():
		match (event as InputEventKey).physical_keycode:
			KEY_K:
				set_boot_cam(not _boot_cam_active)
				get_viewport().set_input_as_handled()
			KEY_L:
				cycle_sky_preset()
				get_viewport().set_input_as_handled()
			KEY_M:
				get_viewport().set_input_as_handled()
				get_tree().change_scene_to_file("res://scenes/mud_demo.tscn")
			KEY_T:
				set_trail_debug(not _debug_visible)
				get_viewport().set_input_as_handled()
			KEY_V:
				set_grade_enabled(not _grade_enabled)
				get_viewport().set_input_as_handled()
			KEY_X:
				ground.clear_trails()
				if particles != null:
					particles.clear_dynamic_chunks()
				if weathering != null:
					weathering.reset_weathering()
				get_viewport().set_input_as_handled()


func _setup_lighting() -> void:
	_pano_mat = PanoramaSkyMaterial.new()
	if ResourceLoader.exists(TEX + "snowy_forest_2k.hdr"):
		_pano_mat.panorama = load(TEX + "snowy_forest_2k.hdr")
	_pano_mat.energy_multiplier = 0.72
	_pano_sky = Sky.new()
	_pano_sky.sky_material = _pano_mat

	_proc_mat = ProceduralSkyMaterial.new()
	_proc_sky = Sky.new()
	_proc_sky.sky_material = _proc_mat

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = _proc_sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.36
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 0.90
	env.ssao_enabled = true
	env.ssao_radius = 0.85
	env.ssao_intensity = 2.2
	env.ssil_enabled = true
	env.ssil_radius = 3.0
	env.ssil_intensity = 0.70
	env.glow_enabled = true
	env.glow_intensity = 0.04
	env.glow_bloom = 0.0
	env.glow_hdr_threshold = 3.4
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_density = 1.0
	env.fog_depth_curve = 1.5
	env.volumetric_fog_enabled = true
	env.volumetric_fog_anisotropy = 0.42
	env.volumetric_fog_length = 45.0
	env.volumetric_fog_ambient_inject = 0.30
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.08
	env.adjustment_saturation = 0.94

	_world_env = WorldEnvironment.new()
	_world_env.name = "WorldEnvironment"
	_world_env.environment = env
	add_child(_world_env)

	_sun_light = DirectionalLight3D.new()
	_sun_light.name = "Sun"
	_sun_light.shadow_enabled = true
	_sun_light.shadow_bias = 0.016
	_sun_light.shadow_normal_bias = 0.28
	_sun_light.shadow_blur = 0.26
	_sun_light.shadow_opacity = 0.96
	_sun_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	_sun_light.directional_shadow_split_1 = 0.08
	_sun_light.directional_shadow_split_2 = 0.22
	_sun_light.directional_shadow_split_3 = 0.52
	_sun_light.directional_shadow_blend_splits = true
	_sun_light.directional_shadow_max_distance = 58.0
	add_child(_sun_light)

	_fill_light = DirectionalLight3D.new()
	_fill_light.name = "SkyFillLight"
	_fill_light.shadow_enabled = false
	add_child(_fill_light)

	_mist_mat = FogMaterial.new()
	_mist_mat.density = 0.06
	_mist_mat.albedo = Color(0.84, 0.90, 0.96)
	_mist_mat.height_falloff = 1.6
	_mist_mat.edge_fade = 0.25

	_mist_volume = FogVolume.new()
	_mist_volume.name = "GroundMist"
	_mist_volume.size = Vector3(160.0, 4.2, 160.0)
	_mist_volume.material = _mist_mat
	add_child(_mist_volume)


func _setup_quality() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var vp := get_viewport()
	vp.use_taa = false
	vp.msaa_3d = Viewport.MSAA_2X
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
	vp.use_debanding = true
	RenderingServer.directional_shadow_atlas_set_size(4096, true)
	RenderingServer.environment_set_ssao_quality(RenderingServer.ENV_SSAO_QUALITY_MEDIUM, true, 0.5, 2, 50.0, 260.0)
	RenderingServer.environment_set_ssil_quality(RenderingServer.ENV_SSIL_QUALITY_MEDIUM, true, 0.5, 3, 50.0, 260.0)
	RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM)


func _setup_ground_and_player() -> void:
	ground = INTERACTIVE_GROUND.new()
	ground.name = "InteractiveGround"
	add_child(ground)

	player = Player.new()
	player.name = "Player"
	player.position = Vector3(0.0, 0.0, -6.0)
	add_child(player)
	for path: String in COMPONENTS:
		if ResourceLoader.exists(path):
			var component: Node = load(path).new()
			player.add_component(component)
			if path.contains("traversal"):
				player.matcher.traversal = component
	player.add_component(DEBUG_VIEW.new())
	player.camera_back = 4.2
	player.camera_back_target = 4.2
	_gear_mats = MANNEQUIN_GEAR.attach(player, false, ground.road_snow_y)

	ground.follow_target = player


func _setup_forest_and_atmosphere() -> void:
	forest = WINTER_FOREST.build(self, player, ground)

	snowfall = SNOW_FALL.new()
	snowfall.name = "SnowFall"
	snowfall.wind = forest.wind
	add_child(snowfall)

	spindrift = SNOW_SPINDRIFT.new()
	spindrift.name = "SnowSpindrift"
	spindrift.wind = forest.wind
	add_child(spindrift)

	particles = SNOW_PARTICLES.new()
	particles.name = "SnowParticles"
	add_child(particles)
	particles.bind_to_player(player, ground.road_snow_y)
	particles.bind_to_ground(ground)

	weathering = CHARACTER_WEATHERING.new()
	weathering.name = "CharacterWeathering"
	weathering.mode_hint = "snow"
	weathering.ground = ground
	weathering.snow_particles = particles
	weathering.surface_sampler = func(_x: float, _z: float) -> Dictionary:
		return {
			"snow": 1.0,
			"mud": 0.0,
			"gravel": 0.0,
			"height": ground.road_snow_y,
			"bank_y": 0.0,
			"in_water": false,
			"water_depth": 0.0,
			"sheltered": false,
		}
	weathering.snowfall_active_getter = func() -> bool:
		return snowfall != null and snowfall.visible
	weathering.set_fallback_gear_mats(_gear_mats)
	player.add_component(weathering)


func _setup_boot_cam() -> void:
	_boot_cam = Camera3D.new()
	_boot_cam.name = "BootCam"
	_boot_cam.fov = 52.0
	_boot_cam.top_level = true
	_boot_cam.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_boot_cam.current = false
	add_child(_boot_cam)


func _setup_grade() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var layer := CanvasLayer.new()
	layer.name = "CinematicGrade"
	layer.layer = -1
	add_child(layer)

	var rect := ColorRect.new()
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_grade_mat = ShaderMaterial.new()
	_grade_mat.shader = GRADE_SHADER
	if ResourceLoader.exists(TEX + "lens_dirt_overlay.png"):
		_grade_mat.set_shader_parameter("lens_dirt", load(TEX + "lens_dirt_overlay.png"))
	_grade_mat.set_shader_parameter("lens_dirt_strength", 0.0)
	_grade_mat.set_shader_parameter("sharpness", 0.38)
	_grade_mat.set_shader_parameter("grade_enabled", 1.0 if _grade_enabled else 0.0)
	rect.material = _grade_mat
	layer.add_child(rect)


func _setup_hud() -> void:
	var canvas := CanvasLayer.new()
	canvas.name = "SnowHUD"
	add_child(canvas)

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.07, 0.11, 0.65)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(10)

	var panel := PanelContainer.new()
	panel.position = Vector2(16, 16)
	panel.add_theme_stylebox_override("panel", style)
	canvas.add_child(panel)

	_hud_label = Label.new()
	_hud_label.add_theme_font_size_override("font_size", 15)
	panel.add_child(_hud_label)

	_debug_panel = PanelContainer.new()
	_debug_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 16)
	_debug_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_debug_panel.add_theme_stylebox_override("panel", style)
	_debug_panel.visible = false
	canvas.add_child(_debug_panel)

	var vbox := VBoxContainer.new()
	_debug_panel.add_child(vbox)

	var title := Label.new()
	title.text = "Trail Buffer (R: Trench  G: Rim Blur)"
	title.add_theme_font_size_override("font_size", 13)
	vbox.add_child(title)

	_debug_rect = TextureRect.new()
	_debug_rect.custom_minimum_size = Vector2(220, 220)
	_debug_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_debug_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT
	_debug_rect.texture = ground.get_trail_texture()
	_debug_rect.material = INTERACTIVE_GROUND.create_debug_trail_material()
	vbox.add_child(_debug_rect)

	_refresh_hud_text()


func set_boot_cam(active: bool) -> void:
	_boot_cam_active = active
	if active and _boot_cam != null:
		_boot_cam.global_position = Vector3.ZERO
		_boot_cam.current = true
		if player != null and player.camera != null:
			player.camera.current = false
	else:
		if _boot_cam != null:
			_boot_cam.current = false
		if player != null and player.camera != null:
			player.camera.current = true
	_refresh_hud_text()


func cycle_sky_preset() -> void:
	apply_sky_preset((_sky_preset + 1) % SkyPreset.size())


func set_trail_debug(visible_flag: bool) -> void:
	_debug_visible = visible_flag
	if _debug_panel != null:
		_debug_panel.visible = visible_flag
	_refresh_hud_text()


func set_grade_enabled(enabled_flag: bool) -> void:
	_grade_enabled = enabled_flag
	if _grade_mat != null:
		_grade_mat.set_shader_parameter("grade_enabled", 1.0 if _grade_enabled else 0.0)
	_refresh_hud_text()


func apply_sky_preset(preset: int) -> void:
	_sky_preset = preset
	var env := _world_env.environment
	match preset:
		SkyPreset.BRIGHT_ALPINE:
			env.sky = _proc_sky
			_proc_mat.sky_top_color = Color(0.14, 0.36, 0.78)
			_proc_mat.sky_horizon_color = Color(0.74, 0.85, 0.96)
			_proc_mat.ground_bottom_color = Color(0.40, 0.48, 0.58)
			_proc_mat.ground_horizon_color = Color(0.74, 0.85, 0.96)
			_proc_mat.sun_angle_max = 16.0
			env.ambient_light_energy = 0.22
			env.tonemap_exposure = 1.00
			env.adjustment_contrast = 1.08
			env.adjustment_saturation = 0.94
			env.fog_light_color = Color(0.74, 0.84, 0.94)
			env.fog_depth_begin = 38.0
			env.fog_depth_end = 155.0
			env.volumetric_fog_density = 0.003
			env.volumetric_fog_albedo = Color(0.86, 0.92, 0.98)
			_mist_mat.density = 0.03
			_mist_mat.albedo = Color(0.86, 0.92, 0.98)

			# Low 15.5-degree side-raking sun carves razor-sharp shadows even on shallow 7.5 cm drifts & footprint walls.
			_sun_light.rotation_degrees = Vector3(-15.5, 76.0, 0.0)
			_sun_light.light_color = Color(1.0, 0.96, 0.90)
			_sun_light.light_energy = 3.45
			_sun_light.shadow_blur = 0.26
			_sun_light.light_volumetric_fog_energy = 1.4
			_fill_light.rotation_degrees = Vector3(-55.0, -140.0, 0.0)
			_fill_light.light_color = Color(0.46, 0.68, 1.0)
			_fill_light.light_energy = 0.06
			if snowfall != null:
				snowfall.visible = true
				snowfall.ground_show = Vector2(0.55, 0.95)
			if spindrift != null:
				spindrift.visible = true
				spindrift.opacity = 0.08

		SkyPreset.GOLDEN_WINTER_SUN:
			env.sky = _pano_sky
			_pano_mat.energy_multiplier = 0.72
			env.ambient_light_energy = 0.36
			env.tonemap_exposure = 0.86
			env.adjustment_contrast = 1.07
			env.adjustment_saturation = 0.85
			env.fog_light_color = Color(0.60, 0.67, 0.76)
			env.fog_depth_begin = 12.0
			env.fog_depth_end = 56.0
			env.volumetric_fog_density = 0.010
			env.volumetric_fog_albedo = Color(0.84, 0.86, 0.90)
			_mist_mat.density = 0.18
			_mist_mat.albedo = Color(0.82, 0.86, 0.92)

			_sun_light.rotation_degrees = Vector3(-26.0, 26.0, 0.0)
			_sun_light.light_color = Color(1.0, 0.84, 0.64)
			_sun_light.light_energy = 1.22
			_sun_light.shadow_blur = 0.95
			_sun_light.light_volumetric_fog_energy = 3.2
			_fill_light.rotation_degrees = Vector3(-55.0, -140.0, 0.0)
			_fill_light.light_color = Color(0.55, 0.70, 0.92)
			_fill_light.light_energy = 0.15
			if snowfall != null:
				snowfall.visible = true
				snowfall.ground_show = Vector2(0.40, 0.85)
			if spindrift != null:
				spindrift.visible = true
				spindrift.opacity = 0.18

		SkyPreset.MISTY_OVERCAST:
			env.sky = _pano_sky
			_pano_mat.energy_multiplier = 0.56
			env.ambient_light_energy = 0.46
			env.tonemap_exposure = 0.82
			env.adjustment_contrast = 1.06
			env.adjustment_saturation = 0.68
			env.fog_light_color = Color(0.42, 0.47, 0.54)
			env.fog_depth_begin = 5.0
			env.fog_depth_end = 25.0
			env.volumetric_fog_density = 0.016
			env.volumetric_fog_albedo = Color(0.78, 0.83, 0.90)
			_mist_mat.density = 0.35
			_mist_mat.albedo = Color(0.76, 0.82, 0.90)

			_sun_light.rotation_degrees = Vector3(-28.0, 52.0, 0.0)
			_sun_light.light_color = Color(0.92, 0.90, 0.88)
			_sun_light.light_energy = 0.95
			_sun_light.shadow_blur = 1.8
			_sun_light.light_volumetric_fog_energy = 3.0
			_fill_light.rotation_degrees = Vector3(-55.0, -130.0, 0.0)
			_fill_light.light_color = Color(0.62, 0.72, 0.88)
			_fill_light.light_energy = 0.18
			if snowfall != null:
				snowfall.visible = true
				snowfall.ground_show = Vector2(0.30, 0.75)
			if spindrift != null:
				spindrift.visible = true
				spindrift.opacity = 0.24

		SkyPreset.BLUE_HOUR:
			env.sky = _proc_sky
			_proc_mat.sky_top_color = Color(0.05, 0.10, 0.24)
			_proc_mat.sky_horizon_color = Color(0.24, 0.36, 0.56)
			_proc_mat.ground_bottom_color = Color(0.12, 0.16, 0.24)
			_proc_mat.ground_horizon_color = Color(0.24, 0.36, 0.56)
			env.ambient_light_energy = 0.32
			env.tonemap_exposure = 0.86
			env.adjustment_saturation = 0.76
			env.fog_light_color = Color(0.24, 0.32, 0.48)
			env.fog_depth_begin = 7.0
			env.fog_depth_end = 36.0
			env.volumetric_fog_density = 0.014
			env.volumetric_fog_albedo = Color(0.54, 0.66, 0.86)
			_mist_mat.density = 0.26
			_mist_mat.albedo = Color(0.48, 0.60, 0.80)

			_sun_light.rotation_degrees = Vector3(-18.0, 145.0, 0.0)
			_sun_light.light_color = Color(0.58, 0.76, 1.0)
			_sun_light.light_energy = 0.60
			_sun_light.shadow_blur = 1.2
			_sun_light.light_volumetric_fog_energy = 2.6
			_fill_light.rotation_degrees = Vector3(-45.0, -35.0, 0.0)
			_fill_light.light_color = Color(0.35, 0.48, 0.75)
			_fill_light.light_energy = 0.15
			if snowfall != null:
				snowfall.visible = true
				snowfall.ground_show = Vector2(0.35, 0.80)
			if spindrift != null:
				spindrift.visible = true
				spindrift.opacity = 0.20

	# DirectionalLight3D shines along -Z; +Z points toward the sun source.
	ground.set_sun_direction(_sun_light.global_transform.basis.z)
	_refresh_hud_text()


func _refresh_hud_text() -> void:
	if _hud_label == null:
		return
	var names := ["Bright Alpine Sun", "Golden Winter Sun", "Misty Ambush Overcast", "Blue Hour Twilight"]
	_hud_label.text = "[K] Cam: %s  |  [L] Sky: %s  |  [M] Mud Scene  |  [T] Trail: %s  |  [V] Grade: %s  |  [X] Clear\nWASD Walk/Run | Ctrl Walk | Shift Sprint | C Slide | R Ragdoll | Space Traverse" % [
		"Boot-Cam" if _boot_cam_active else "Third-Person",
		names[_sky_preset],
		"ON" if _debug_visible else "OFF",
		"ON" if _grade_enabled else "OFF",
	]
