# Standalone photorealistic interactive Mud & SSR Puddles showcase:
#   - Solo mannequin (Motion Matching locomotion, traversal, crouch-slide, ragdoll)
#   - 1.56 cm Hero Clipmap + 2D Wave-Equation Ripples + Opaque Forward+ SSR Puddles
#   - Sunlit golden meadow grass parting around boots + wet mud/water droplet splashes
# Hotkeys: [K] Boot-Cam  |  [L] Sky Preset  |  [M] Snow Scene  |  [T] Trail & Ripple Debug  |  [V] Grade  |  [X] Clear
extends Node3D

const DEBUG_VIEW := preload("res://scripts/debug/debug_view.gd")
const INTERACTIVE_GROUND := preload("res://scripts/snow/interactive_ground.gd")
const MUD_MEADOW := preload("res://scripts/mud/mud_meadow.gd")
const MUD_PARTICLES := preload("res://scripts/mud/mud_particles.gd")
const GRADE_SHADER := preload("res://shaders/snow/cinematic_grade.gdshader")
const MANNEQUIN_GEAR := preload("res://scripts/snow/mannequin_gear.gd")
const CHARACTER_WEATHERING := preload("res://scripts/snow/character_weathering.gd")

const SNOW_TEX := "res://assets/snow_forest/textures/"
const MUD_TEX := "res://assets/mud_meadow/textures/"

const COMPONENTS: Array[String] = [
	"res://scripts/traversal/traversal_component.gd",
	"res://scripts/ragdoll/ragdoll_component.gd",
	"res://scripts/interactions/interaction_component.gd",
	"res://scripts/audio/foley_component.gd",
	"res://scripts/game/body_switcher.gd",
]

enum SkyPreset { GOLDEN_MEADOW_SUN, BRIGHT_DAYLIGHT, RAINY_OVERCAST, AMBER_SUNSET }

var ground: INTERACTIVE_GROUND
var meadow: MUD_MEADOW
var particles: MUD_PARTICLES
var player: Player
var weathering: CHARACTER_WEATHERING

var _world_env: WorldEnvironment
var _pano_sky: Sky
var _pano_mat: PanoramaSkyMaterial
var _proc_sky: Sky
var _proc_mat: ProceduralSkyMaterial
var _sun_light: DirectionalLight3D
var _fill_light: DirectionalLight3D

var _boot_cam: Camera3D
var _boot_cam_active := false

var _grade_mat: ShaderMaterial
var _gear_mats: Array[ShaderMaterial] = []
var _grade_enabled := true
var _sky_preset := SkyPreset.GOLDEN_MEADOW_SUN

var _hud_label: Label
var _debug_panel: Control
var _debug_trail_rect: TextureRect
var _debug_ripple_rect: TextureRect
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
	_setup_meadow_and_particles()
	_setup_boot_cam()
	_setup_grade()
	_setup_hud()
	apply_sky_preset(SkyPreset.GOLDEN_MEADOW_SUN)


func _process(dt: float) -> void:
	if weathering == null and not _gear_mats.is_empty() and player != null and is_instance_valid(player.character):
		var gy := player.character.global_position.y
		for gm: ShaderMaterial in _gear_mats:
			gm.set_shader_parameter("ground_y", gy)
	if _boot_cam_active and _boot_cam != null and player != null and is_instance_valid(player.character):
		var p_pos := player.character.get_global_transform_interpolated().origin
		var fwd := Vector3(sin(player.camera_yaw + PI), 0.0, cos(player.camera_yaw + PI)).normalized()
		var right := Vector3.UP.cross(fwd)
		var want_pos := p_pos - fwd * 1.75 + right * 0.14 + Vector3(0.0, 0.58, 0.0)
		var look_target := p_pos + fwd * 0.45 + Vector3(0.0, 0.25, 0.0)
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
				get_tree().change_scene_to_file("res://scenes/snow_demo.tscn")
			KEY_T:
				set_trail_debug(not _debug_visible)
				get_viewport().set_input_as_handled()
			KEY_V:
				set_grade_enabled(not _grade_enabled)
				get_viewport().set_input_as_handled()
			KEY_X:
				ground.clear_trails()
				if weathering != null:
					weathering.reset_weathering()
				get_viewport().set_input_as_handled()


func _setup_lighting() -> void:
	_pano_mat = PanoramaSkyMaterial.new()
	if ResourceLoader.exists(MUD_TEX + "meadow_2_2k.hdr"):
		_pano_mat.panorama = load(MUD_TEX + "meadow_2_2k.hdr")
	_pano_mat.energy_multiplier = 0.92
	_pano_sky = Sky.new()
	_pano_sky.sky_material = _pano_mat

	_proc_mat = ProceduralSkyMaterial.new()
	_proc_sky = Sky.new()
	_proc_sky.sky_material = _proc_mat

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = _pano_sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.44
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 0.96

	# Forward+ Screen-Space Reflections for glassy mirror mud puddles
	env.ssr_enabled = true
	env.ssr_max_steps = 64
	env.ssr_fade_in = 0.08
	env.ssr_fade_out = 1.6
	env.ssr_depth_tolerance = 0.25

	env.ssao_enabled = true
	env.ssao_radius = 0.75
	env.ssao_intensity = 1.85
	env.ssil_enabled = true
	env.ssil_radius = 2.8
	env.ssil_intensity = 0.65
	env.glow_enabled = true
	env.glow_intensity = 0.10
	env.glow_bloom = 0.05
	env.glow_hdr_threshold = 1.35
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_density = 1.0
	env.fog_depth_curve = 1.5
	env.volumetric_fog_enabled = true
	env.volumetric_fog_anisotropy = 0.55
	env.volumetric_fog_length = 45.0
	env.volumetric_fog_ambient_inject = 0.28
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.07
	env.adjustment_saturation = 1.02

	_world_env = WorldEnvironment.new()
	_world_env.name = "WorldEnvironment"
	_world_env.environment = env
	add_child(_world_env)

	_sun_light = DirectionalLight3D.new()
	_sun_light.name = "Sun"
	_sun_light.shadow_enabled = true
	_sun_light.shadow_bias = 0.016
	_sun_light.shadow_normal_bias = 0.28
	_sun_light.shadow_blur = 0.35
	_sun_light.shadow_opacity = 0.94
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
	ground.is_mud_mode = true
	ground.road_snow_y = 0.056
	ground.water_level = 0.046
	ground.surface_sampler = Callable(self, "_sample_mud_surface")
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
	_gear_mats = MANNEQUIN_GEAR.attach(player, true, ground.road_snow_y)

	weathering = CHARACTER_WEATHERING.new()
	weathering.mode_hint = "mud"
	weathering.water_level = ground.water_level
	weathering.surface_sampler = Callable(self, "_sample_mud_surface")
	weathering.ground = ground
	weathering.set_fallback_gear_mats(_gear_mats)
	player.add_component(weathering)

	ground.follow_target = player


func _setup_meadow_and_particles() -> void:
	meadow = MUD_MEADOW.build(self, player, ground)

	particles = MUD_PARTICLES.new()
	particles.name = "MudParticles"
	add_child(particles)
	particles.bind(player, ground, ground.water_level)
	if weathering != null:
		weathering.mud_particles = particles


func _sample_mud_surface(x: float, z: float) -> Dictionary:
	var dip := MUD_MEADOW._puddle_dip(x, z)
	var wavy_edge := absf(x) - (2.3 + 0.45 * sin(z * 0.45 + 0.3) + 0.25 * cos(z * 0.9))
	var bank := smoothstep(0.0, 2.8, wavy_edge) * 0.09
	var h := maxf(MUD_MEADOW.ROAD_MUD + bank + MUD_MEADOW._rolling_hill_y(x, z) - dip, 0.010)
	var water_depth := maxf(ground.water_level - h, 0.0) if ground != null else 0.0
	var mud_w := clampf(1.0 - smoothstep(0.0, 2.2, wavy_edge), 0.15, 1.0)
	var wet := clampf(0.45 * mud_w + smoothstep(0.0, 0.022, dip) * 0.55 + (0.40 if water_depth > 0.002 else 0.0), 0.0, 1.0)
	return {
		"height": h,
		"bank_y": 0.0,
		"snow": 0.0,
		"mud": mud_w,
		"gravel": 0.0,
		"in_water": water_depth > 0.002,
		"water_depth": water_depth,
		"sheltered": false,
		"wetness": wet,
	}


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
	if ResourceLoader.exists(SNOW_TEX + "lens_dirt_overlay.png"):
		_grade_mat.set_shader_parameter("lens_dirt", load(SNOW_TEX + "lens_dirt_overlay.png"))
	_grade_mat.set_shader_parameter("shadow_tint", Color(0.92, 0.90, 0.84))
	_grade_mat.set_shader_parameter("tint_amount", 0.10)
	_grade_mat.set_shader_parameter("lens_dirt_strength", 0.0)
	_grade_mat.set_shader_parameter("sharpness", 0.40)
	_grade_mat.set_shader_parameter("grade_enabled", 1.0 if _grade_enabled else 0.0)
	rect.material = _grade_mat
	layer.add_child(rect)


func _setup_hud() -> void:
	var canvas := CanvasLayer.new()
	canvas.name = "MudHUD"
	add_child(canvas)

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.06, 0.05, 0.65)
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

	var t1 := Label.new()
	t1.text = "Mud Trail (R: Trench  G: Rim)"
	t1.add_theme_font_size_override("font_size", 12)
	vbox.add_child(t1)

	_debug_trail_rect = TextureRect.new()
	_debug_trail_rect.custom_minimum_size = Vector2(170, 170)
	_debug_trail_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_debug_trail_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT
	_debug_trail_rect.texture = ground.get_trail_texture()
	_debug_trail_rect.material = INTERACTIVE_GROUND.create_debug_trail_material()
	vbox.add_child(_debug_trail_rect)

	var t2 := Label.new()
	t2.text = "2D Wave Ripples"
	t2.add_theme_font_size_override("font_size", 12)
	vbox.add_child(t2)

	_debug_ripple_rect = TextureRect.new()
	_debug_ripple_rect.custom_minimum_size = Vector2(170, 170)
	_debug_ripple_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_debug_ripple_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT
	_debug_ripple_rect.texture = ground.get_ripple_texture()
	vbox.add_child(_debug_ripple_rect)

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
		SkyPreset.GOLDEN_MEADOW_SUN:
			env.sky = _pano_sky
			_pano_mat.energy_multiplier = 0.95
			env.ambient_light_energy = 0.42
			env.tonemap_exposure = 0.96
			env.adjustment_contrast = 1.07
			env.adjustment_saturation = 1.02
			env.fog_light_color = Color(0.76, 0.72, 0.62)
			env.fog_depth_begin = 24.0
			env.fog_depth_end = 115.0
			env.volumetric_fog_density = 0.0055
			env.volumetric_fog_albedo = Color(0.95, 0.90, 0.78)

			# Low warm backlight ahead-right carves golden reflections across puddles & backlit grass tips
			_sun_light.rotation_degrees = Vector3(-16.5, 148.0, 0.0)
			_sun_light.light_color = Color(1.0, 0.90, 0.72)
			_sun_light.light_energy = 3.25
			_sun_light.shadow_blur = 0.35
			_sun_light.light_volumetric_fog_energy = 2.0
			_fill_light.rotation_degrees = Vector3(-55.0, -35.0, 0.0)
			_fill_light.light_color = Color(0.58, 0.74, 0.96)
			_fill_light.light_energy = 0.14

		SkyPreset.BRIGHT_DAYLIGHT:
			env.sky = _proc_sky
			_proc_mat.sky_top_color = Color(0.16, 0.42, 0.82)
			_proc_mat.sky_horizon_color = Color(0.72, 0.84, 0.94)
			_proc_mat.ground_bottom_color = Color(0.20, 0.24, 0.16)
			_proc_mat.ground_horizon_color = Color(0.72, 0.84, 0.94)
			_proc_mat.sun_angle_max = 12.0
			env.ambient_light_energy = 0.36
			env.tonemap_exposure = 0.94
			env.adjustment_contrast = 1.06
			env.adjustment_saturation = 1.04
			env.fog_light_color = Color(0.72, 0.82, 0.92)
			env.fog_depth_begin = 32.0
			env.fog_depth_end = 135.0
			env.volumetric_fog_density = 0.0025
			env.volumetric_fog_albedo = Color(0.88, 0.92, 0.96)

			_sun_light.rotation_degrees = Vector3(-38.0, 68.0, 0.0)
			_sun_light.light_color = Color(1.0, 0.97, 0.91)
			_sun_light.light_energy = 2.75
			_sun_light.shadow_blur = 0.28
			_sun_light.light_volumetric_fog_energy = 1.2
			_fill_light.rotation_degrees = Vector3(-55.0, -135.0, 0.0)
			_fill_light.light_color = Color(0.52, 0.72, 0.98)
			_fill_light.light_energy = 0.10

		SkyPreset.RAINY_OVERCAST:
			env.sky = _pano_sky
			_pano_mat.energy_multiplier = 0.62
			env.ambient_light_energy = 0.56
			env.tonemap_exposure = 0.92
			env.adjustment_contrast = 1.04
			env.adjustment_saturation = 0.82
			env.fog_light_color = Color(0.46, 0.52, 0.56)
			env.fog_depth_begin = 8.0
			env.fog_depth_end = 42.0
			env.volumetric_fog_density = 0.012
			env.volumetric_fog_albedo = Color(0.76, 0.82, 0.86)

			_sun_light.rotation_degrees = Vector3(-32.0, 52.0, 0.0)
			_sun_light.light_color = Color(0.86, 0.90, 0.94)
			_sun_light.light_energy = 1.15
			_sun_light.shadow_blur = 1.6
			_sun_light.light_volumetric_fog_energy = 2.0
			_fill_light.rotation_degrees = Vector3(-55.0, -130.0, 0.0)
			_fill_light.light_color = Color(0.62, 0.72, 0.84)
			_fill_light.light_energy = 0.22

		SkyPreset.AMBER_SUNSET:
			env.sky = _pano_sky
			_pano_mat.energy_multiplier = 0.78
			env.ambient_light_energy = 0.34
			env.tonemap_exposure = 0.94
			env.adjustment_contrast = 1.09
			env.adjustment_saturation = 1.08
			env.fog_light_color = Color(0.72, 0.54, 0.38)
			env.fog_depth_begin = 16.0
			env.fog_depth_end = 85.0
			env.volumetric_fog_density = 0.008
			env.volumetric_fog_albedo = Color(0.95, 0.76, 0.54)

			_sun_light.rotation_degrees = Vector3(-10.5, 162.0, 0.0)
			_sun_light.light_color = Color(1.0, 0.74, 0.42)
			_sun_light.light_energy = 3.40
			_sun_light.shadow_blur = 0.50
			_sun_light.light_volumetric_fog_energy = 2.8
			_fill_light.rotation_degrees = Vector3(-50.0, -25.0, 0.0)
			_fill_light.light_color = Color(0.45, 0.56, 0.82)
			_fill_light.light_energy = 0.14

	ground.set_sun_direction(_sun_light.global_transform.basis.z)
	_refresh_hud_text()


func _refresh_hud_text() -> void:
	if _hud_label == null:
		return
	var names := ["Golden Meadow Sun", "Bright Daylight", "Rainy Overcast", "Amber Sunset"]
	_hud_label.text = "[K] Cam: %s  |  [L] Sky: %s  |  [M] Snow Scene  |  [T] Debug: %s  |  [V] Grade: %s  |  [X] Clear\nWASD Walk/Run | Ctrl Walk | Shift Sprint | C Slide | R Ragdoll | Space Traverse" % [
		"Boot-Cam" if _boot_cam_active else "Third-Person",
		names[_sky_preset],
		"ON" if _debug_visible else "OFF",
		"ON" if _grade_enabled else "OFF",
	]
