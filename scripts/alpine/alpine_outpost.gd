# Alpine Logging Outpost — Combined Snow + Slush + Wet Mud/SSR Puddles + Packed Gravel tactical arena.
# Reuses & extends InteractiveGround, WinterForest, MudMeadow, SnowParticles, MudParticles, and MannequinGear.
# Hotkeys: [K] Boot-Cam  |  [L] Sky Preset  |  [T] Trail & Ripple Debug  |  [V] Film Grade  |  [X] Clear
class_name AlpineOutpost
extends Node3D

const DEBUG_VIEW := preload("res://scripts/debug/debug_view.gd")
const INTERACTIVE_GROUND := preload("res://scripts/snow/interactive_ground.gd")
const ALPINE_TERRAIN := preload("res://scripts/alpine/alpine_terrain.gd")
const ALPINE_STRUCTURES := preload("res://scripts/alpine/alpine_structures.gd")
const ALPINE_FOLIAGE := preload("res://scripts/alpine/alpine_foliage.gd")
const ALPINE_GROUND_SHADER := preload("res://shaders/alpine/alpine_ground.gdshader")
const SNOW_FALL := preload("res://scripts/snow/snow_fall.gd")
const SNOW_SPINDRIFT := preload("res://scripts/snow/snow_spindrift.gd")
const SNOW_PARTICLES := preload("res://scripts/snow/snow_particles.gd")
const MUD_PARTICLES := preload("res://scripts/mud/mud_particles.gd")
const GRADE_SHADER := preload("res://shaders/snow/cinematic_grade.gdshader")
const ALPINE_FLAKE_SHADER := preload("res://shaders/alpine/alpine_snowflake.gdshader")
const ALPINE_SKY_SHADER := preload("res://shaders/alpine/alpine_sky.gdshader")
const MANNEQUIN_GEAR := preload("res://scripts/snow/mannequin_gear.gd")
const CHARACTER_WEATHERING := preload("res://scripts/snow/character_weathering.gd")

const SNOW_TEX := "res://assets/snow_forest/textures/"
const ALPINE_TEX := "res://assets/alpine_outpost/textures/"
const ALPINE_HDRI := "res://assets/alpine_outpost/hdri/"

const COMPONENTS: Array[String] = [
	"res://scripts/traversal/traversal_component.gd",
	"res://scripts/ragdoll/ragdoll_component.gd",
	"res://scripts/interactions/interaction_component.gd",
	"res://scripts/audio/foley_component.gd",
	"res://scripts/game/body_switcher.gd",
]

enum SkyPreset { GOLDEN_LATE_AFTERNOON, CRISP_HIGH_ALPINE, MISTY_THAW_OVERCAST, ALPINE_ALPENGLOW }

var terrain: ALPINE_TERRAIN
var structures: ALPINE_STRUCTURES
var foliage: ALPINE_FOLIAGE
var ground: INTERACTIVE_GROUND
var snow_particles: SNOW_PARTICLES
var mud_particles: MUD_PARTICLES
var snowfall: SNOW_FALL
var spindrift: SNOW_SPINDRIFT
var player: Player
var weathering: CHARACTER_WEATHERING

var _world_env: WorldEnvironment
var _proc_sky: Sky
var _sky_mat: ShaderMaterial
var _sun_light: DirectionalLight3D
var _fill_light: DirectionalLight3D
var _bounce_light: DirectionalLight3D
var _mist_volume: FogVolume
var _mist_mat: FogMaterial
var _probes: Array[ReflectionProbe] = []
var _flake_mat: ShaderMaterial

var _boot_cam: Camera3D
var _boot_cam_active := false

var _grade_mat: ShaderMaterial
var _gear_mats: Array[ShaderMaterial] = []
var _grade_enabled := true
var _sky_preset := SkyPreset.GOLDEN_LATE_AFTERNOON
var _snow_coat := 0.25
var _mud_coat := 0.72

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
	_setup_world_and_player()
	_setup_reflection_probes()
	_setup_atmosphere_and_particles()
	_setup_boot_cam()
	_setup_grade()
	_setup_hud()
	apply_sky_preset(SkyPreset.GOLDEN_LATE_AFTERNOON)


func _physics_process(_dt: float) -> void:
	_update_slide_capsule()


func _update_slide_capsule() -> void:
	if player == null or not is_instance_valid(player.character) or player.character._capsule == null:
		return
	var ch := player.character
	var shape := ch._capsule.shape as CapsuleShape3D
	if shape == null:
		return
	var target_h := GaspCharacter.CAPSULE_HALF_HEIGHT * 2.0 * GaspCharacter.CM
	if ch.is_sliding():
		target_h = 0.90
	elif ch.stance == GaspCharacter.Stance.CROUCH:
		target_h = 1.08
	elif shape.height < target_h - 0.05 and not _has_standing_headroom(ch):
		ch.wants_to_crouch = true
		target_h = 1.08
	if absf(shape.height - target_h) > 0.005:
		shape.height = target_h
		ch._capsule.position.y = target_h * 0.5


func _has_standing_headroom(ch: GaspCharacter) -> bool:
	var space := ch.get_world_3d().direct_space_state
	var q := PhysicsShapeQueryParameters3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = (GaspCharacter.CAPSULE_RADIUS - 2.0) * GaspCharacter.CM
	cap.height = 1.66
	q.shape = cap
	q.transform = Transform3D(Basis.IDENTITY, ch.global_position + Vector3(0.0, 0.87, 0.0))
	q.collision_mask = 3
	q.exclude = [ch.get_rid()]
	return space.intersect_shape(q, 1).is_empty()


func _process(dt: float) -> void:
	if weathering == null and not _gear_mats.is_empty() and player != null and is_instance_valid(player.character):
		var pos := player.character.global_position
		var s := terrain.sample(pos.x, pos.z)
		var target_snow := clampf(float(s.snow) * 0.90, 0.05, 0.95)
		var target_mud := clampf(float(s.mud) * 1.05 + (0.25 if bool(s.in_water) else 0.0), 0.18, 1.0)
		_snow_coat = move_toward(_snow_coat, target_snow, dt * 0.55)
		_mud_coat = move_toward(_mud_coat, target_mud, dt * 0.65)
		for gm: ShaderMaterial in _gear_mats:
			gm.set_shader_parameter("ground_y", pos.y)
			gm.set_shader_parameter("env_snow_coat", _snow_coat)
			gm.set_shader_parameter("env_mud_coat", _mud_coat)

	if _boot_cam_active and _boot_cam != null and player != null and is_instance_valid(player.character):
		var p_pos := player.character.get_global_transform_interpolated().origin
		var fwd := Vector3(sin(player.camera_yaw + PI), 0.0, cos(player.camera_yaw + PI)).normalized()
		var right := Vector3.UP.cross(fwd)
		var want_pos := p_pos - fwd * 1.75 + right * 0.14 + Vector3(0.0, 0.60, 0.0)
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
			KEY_T:
				set_trail_debug(not _debug_visible)
				get_viewport().set_input_as_handled()
			KEY_V:
				set_grade_enabled(not _grade_enabled)
				get_viewport().set_input_as_handled()
			KEY_X:
				ground.clear_trails()
				if snow_particles != null:
					snow_particles.clear_dynamic_chunks()
				if weathering != null:
					weathering.reset_weathering()
				get_viewport().set_input_as_handled()


func get_player_spawn() -> Transform3D:
	var m := get_node_or_null("PlayerSpawn") as Marker3D
	if m != null:
		return m.global_transform
	return Transform3D(Basis(Vector3.UP, 3.0 * PI * 0.25), Vector3(-27.0, 0.0, 32.5))


func get_patrol_routes() -> Dictionary:
	var out := {}
	var container := get_node_or_null("PatrolRoutes")
	if container == null:
		return out
	for route_node: Node in container.get_children():
		var pts: Array[Vector3] = []
		for wp: Node in route_node.get_children():
			if wp is Node3D:
				pts.append((wp as Node3D).global_position)
		out[route_node.name] = pts
	return out


func _setup_lighting() -> void:
	_sky_mat = ShaderMaterial.new()
	_sky_mat.shader = ALPINE_SKY_SHADER
	_proc_sky = Sky.new()
	_proc_sky.sky_material = _sky_mat
	_proc_sky.radiance_size = Sky.RADIANCE_SIZE_512

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = _proc_sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.ambient_light_energy = 0.52
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 0.99

	# Forward+ SSR for glassy mirror rainwater puddles (64 steps: 2x faster, crisp puddle reflections)
	env.ssr_enabled = true
	env.ssr_max_steps = 64
	env.ssr_fade_in = 0.02
	env.ssr_fade_out = 2.0
	env.ssr_depth_tolerance = 0.85

	env.ssao_enabled = true
	env.ssao_radius = 0.60
	env.ssao_intensity = 1.65
	env.ssao_power = 1.30
	env.ssil_enabled = true
	env.ssil_radius = 3.2
	env.ssil_intensity = 0.72
	env.glow_enabled = true
	env.glow_intensity = 0.09
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 1.35
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_density = 0.22
	env.fog_depth_curve = 1.5
	env.fog_sky_affect = 0.04
	env.volumetric_fog_enabled = true
	env.volumetric_fog_anisotropy = 0.50
	env.volumetric_fog_length = 80.0
	env.volumetric_fog_ambient_inject = 0.22
	env.volumetric_fog_sky_affect = 0.04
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
	_sun_light.shadow_bias = 0.015
	_sun_light.shadow_normal_bias = 0.24
	_sun_light.shadow_blur = 0.26
	_sun_light.shadow_opacity = 0.96
	_sun_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	_sun_light.directional_shadow_split_1 = 0.06
	_sun_light.directional_shadow_split_2 = 0.18
	_sun_light.directional_shadow_split_3 = 0.48
	_sun_light.directional_shadow_blend_splits = true
	_sun_light.directional_shadow_max_distance = 135.0
	add_child(_sun_light)

	_fill_light = DirectionalLight3D.new()
	_fill_light.name = "SkyFillLight"
	_fill_light.shadow_enabled = false
	add_child(_fill_light)

	_bounce_light = DirectionalLight3D.new()
	_bounce_light.name = "SnowBounceLight"
	_bounce_light.shadow_enabled = false
	_bounce_light.light_energy = 0.0
	add_child(_bounce_light)

	_mist_mat = FogMaterial.new()
	_mist_mat.density = 0.01
	_mist_mat.albedo = Color(0.84, 0.87, 0.90)
	_mist_mat.height_falloff = 1.6
	_mist_mat.edge_fade = 0.25

	_mist_volume = FogVolume.new()
	_mist_volume.name = "GroundMist"
	_mist_volume.size = Vector3(150.0, 4.2, 150.0)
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


func _setup_world_and_player() -> void:
	terrain = ALPINE_TERRAIN.new()
	terrain.name = "AlpineTerrain"
	add_child(terrain)

	structures = ALPINE_STRUCTURES.new()
	structures.name = "AlpineStructures"
	add_child(structures)
	structures.build_all(terrain)

	foliage = ALPINE_FOLIAGE.new()
	foliage.name = "AlpineFoliage"
	add_child(foliage)
	var tree_list := foliage.generate_tree_list(terrain)

	ground = INTERACTIVE_GROUND.new()
	ground.name = "InteractiveGround"
	ground.is_combined_mode = true
	ground.hero_cast_shadow = false
	ground.custom_ground_shader = ALPINE_GROUND_SHADER
	ground.road_snow_y = ALPINE_TERRAIN.SNOW_BASE_Y
	ground.water_level = ALPINE_TERRAIN.WATER_LEVEL
	ground.ground_height_sampler = Callable(terrain, "bank_height_at")
	ground.puddle_ripple_sampler = Callable(terrain, "is_puddle_ripple_at")
	ground.surface_sampler = Callable(terrain, "sample")
	add_child(ground)

	terrain.build_terrain(tree_list, ground.get_coarse_material())
	ground.set_forest_heightmap(terrain.base_height_tex, terrain.base_rect, ALPINE_TERRAIN.ROAD_HALF_WIDTH)
	ground.set_splat_map(terrain.splat_tex, terrain.base_rect)
	ground.set_combined_params(terrain.get_shader_params())
	var wood_params := {
		"snow_color": Color(0.83, 0.87, 0.92),
		"trodden_color": Color(0.46, 0.56, 0.72),
		"rim_color": Color(0.90, 0.93, 0.97),
		"shaded_color": Color(0.36, 0.46, 0.62),
		"sparkle_strength": 0.30,
		"sss_strength": 0.22,
	}
	if ResourceLoader.exists(ALPINE_TEX + "woodchips_diff_1k.jpg"):
		wood_params["bark_albedo"] = load(ALPINE_TEX + "woodchips_diff_1k.jpg")
		wood_params["bark_normal"] = load(ALPINE_TEX + "woodchips_nor_gl_1k.jpg")
		wood_params["bark_rough"] = load(ALPINE_TEX + "woodchips_rough_1k.jpg")
	ground.set_combined_params(wood_params)

	# Player Spawn at SW mud road approach looking NE
	var spawn_xf := get_player_spawn()
	var spawn_yaw := atan2(spawn_xf.basis.z.x, spawn_xf.basis.z.z)

	player = Player.new()
	player.name = "Player"
	player.position = spawn_xf.origin
	add_child(player)
	player.character.collision_mask = 3
	player.character.yaw = spawn_yaw
	player.character.control_yaw = spawn_yaw
	player.matcher.visual_yaw = spawn_yaw
	player.camera_yaw = spawn_yaw - PI
	player.camera_pitch = -0.26
	player.camera_back = 4.2
	player.camera_back_target = 4.2
	if player.camera != null:
		player.camera.far = 900.0
	for path: String in COMPONENTS:
		if ResourceLoader.exists(path):
			var component: Node = load(path).new()
			player.add_component(component)
			if path.contains("traversal"):
				player.matcher.traversal = component
	player.add_component(DEBUG_VIEW.new())
	_gear_mats = MANNEQUIN_GEAR.attach(player, true, ground.water_level, true)

	ground.follow_target = player
	foliage.populate(player, terrain, Callable(structures, "is_blocked"))


func _setup_reflection_probes() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var specs := [
		["RoadReflectionProbe", Vector3(-12.0, 2.5, 20.0), Vector3(60.0, 22.0, 60.0)],
		["FordReflectionProbe", Vector3(6.0, 2.5, 8.0), Vector3(64.0, 24.0, 64.0)],
	]
	for sp: Array in specs:
		var rp := ReflectionProbe.new()
		rp.name = String(sp[0])
		rp.position = sp[1]
		rp.size = sp[2]
		rp.box_projection = true
		rp.interior = false
		rp.enable_shadows = false
		rp.ambient_mode = ReflectionProbe.AMBIENT_ENVIRONMENT
		rp.update_mode = ReflectionProbe.UPDATE_ONCE
		rp.max_distance = 320.0
		rp.intensity = 1.05
		add_child(rp)
		_probes.append(rp)


func _setup_atmosphere_and_particles() -> void:
	snowfall = SNOW_FALL.new()
	snowfall.name = "SnowFall"
	snowfall.flakes = 3200
	snowfall.ground_flakes = 900
	snowfall.wind = foliage.wind
	add_child(snowfall)
	# Replace default snowflake shader with shed-clipped delicate sunlit flurry shader
	_flake_mat = ShaderMaterial.new()
	_flake_mat.shader = ALPINE_FLAKE_SHADER
	_flake_mat.set_shader_parameter("flake", Color(0.98, 0.98, 1.0, 0.55))
	_flake_mat.set_shader_parameter("opacity", 0.36)
	var main_quad := snowfall.draw_pass_1 as QuadMesh
	if main_quad != null:
		main_quad.size = Vector2(0.015, 0.015)
		main_quad.material = _flake_mat
	if snowfall.ground_layer != null:
		var g_quad := snowfall.ground_layer.draw_pass_1 as QuadMesh
		if g_quad != null:
			g_quad.size = Vector2(0.014, 0.014)
			var g_mat := _flake_mat.duplicate() as ShaderMaterial
			g_mat.set_shader_parameter("opacity", 0.28)
			g_quad.material = g_mat

	spindrift = SNOW_SPINDRIFT.new()
	spindrift.name = "SnowSpindrift"
	spindrift.wind = foliage.wind
	add_child(spindrift)

	snow_particles = SNOW_PARTICLES.new()
	snow_particles.name = "SnowParticles"
	snow_particles.spawn_static_chunks = false
	snow_particles.emit_filter = func(pos: Vector3) -> bool:
		return terrain.is_snow_at(pos.x, pos.z)
	snow_particles.ground_height_sampler = Callable(terrain, "bank_height_at")
	add_child(snow_particles)
	snow_particles.bind_to_player(player, ALPINE_TERRAIN.SNOW_BASE_Y)
	snow_particles.bind_to_ground(ground)
	snow_particles.scatter_static_chunks(
		func(x: float, z: float) -> bool: return terrain.is_snow_at(x, z) and not structures.is_blocked(x, z),
		Vector2(-32.0, -32.0),
		Vector2(32.0, 32.0)
	)

	mud_particles = MUD_PARTICLES.new()
	mud_particles.name = "MudParticles"
	mud_particles.emit_filter = func(pos: Vector3) -> bool:
		return terrain.is_mud_or_puddle_at(pos.x, pos.z)
	mud_particles.ground_height_sampler = Callable(terrain, "bank_height_at")
	add_child(mud_particles)
	mud_particles.bind(player, ground, ALPINE_TERRAIN.WATER_LEVEL)

	weathering = CHARACTER_WEATHERING.new()
	weathering.name = "CharacterWeathering"
	weathering.mode_hint = "alpine"
	weathering.water_level = ALPINE_TERRAIN.WATER_LEVEL
	weathering.ground = ground
	weathering.snow_particles = snow_particles
	weathering.mud_particles = mud_particles
	weathering.surface_sampler = func(x: float, z: float) -> Dictionary:
		var s := terrain.sample(x, z)
		s["sheltered"] = terrain.is_under_shed(x, z)
		s["water_depth"] = maxf(0.0, ALPINE_TERRAIN.WATER_LEVEL - float(s.height)) if bool(s.in_water) else 0.0
		return s
	weathering.snowfall_active_getter = func() -> bool:
		return snowfall != null and snowfall.visible
	weathering.set_fallback_gear_mats(_gear_mats)
	player.add_component(weathering)


func _setup_boot_cam() -> void:
	_boot_cam = Camera3D.new()
	_boot_cam.name = "BootCam"
	_boot_cam.fov = 52.0
	_boot_cam.far = 900.0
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
	_grade_mat.set_shader_parameter("shadow_tint", Color(0.82, 0.87, 0.95))
	_grade_mat.set_shader_parameter("tint_amount", 0.10)
	_grade_mat.set_shader_parameter("lens_dirt_strength", 0.0)
	_grade_mat.set_shader_parameter("sharpness", 0.30)
	_grade_mat.set_shader_parameter("grade_enabled", 1.0 if _grade_enabled else 0.0)
	rect.material = _grade_mat
	layer.add_child(rect)


func _setup_hud() -> void:
	var canvas := CanvasLayer.new()
	canvas.name = "AlpineHUD"
	add_child(canvas)

	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.06, 0.09, 0.66)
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
	t1.text = "Trail Buffer (R: Trench  G: Rim)"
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
		SkyPreset.GOLDEN_LATE_AFTERNOON:
			# Natural clear late-afternoon alpine light: crisp shadows, grounded snow & dark wet mud
			env.sky = _proc_sky
			env.sky_rotation = Vector3.ZERO
			_sky_mat.set_shader_parameter("zenith_color", Color(0.18, 0.38, 0.66))
			_sky_mat.set_shader_parameter("mid_sky_color", Color(0.46, 0.62, 0.80))
			_sky_mat.set_shader_parameter("horizon_color", Color(0.80, 0.82, 0.83))
			_sky_mat.set_shader_parameter("ground_color", Color(0.32, 0.36, 0.42))
			_sky_mat.set_shader_parameter("sun_tint", Color(1.0, 0.90, 0.76))
			_sky_mat.set_shader_parameter("sky_energy", 1.04)
			_sky_mat.set_shader_parameter("cloud_coverage", 0.44)
			_sky_mat.set_shader_parameter("cloud_warmth", 0.24)
			env.ambient_light_energy = 0.62
			env.tonemap_exposure = 1.04
			env.adjustment_contrast = 1.05
			env.adjustment_saturation = 1.04
			env.fog_light_color = Color(0.76, 0.78, 0.82)
			env.fog_density = 0.20
			env.fog_depth_begin = 38.0
			env.fog_depth_end = 165.0
			env.fog_sky_affect = 0.04
			env.volumetric_fog_density = 0.0008
			env.volumetric_fog_albedo = Color(0.92, 0.87, 0.78)
			env.volumetric_fog_sky_affect = 0.04
			_mist_mat.density = 0.004
			_mist_mat.albedo = Color(0.86, 0.87, 0.88)

			# Low warm golden raking afternoon sun (~21 deg elevation) carving long sculptural shadows & warm rim highlights
			_sun_light.rotation_degrees = Vector3(-21.0, 96.0, 0.0)
			_sun_light.light_color = Color(1.0, 0.89, 0.72)
			_sun_light.light_energy = 3.35
			_sun_light.shadow_blur = 0.28
			_sun_light.light_volumetric_fog_energy = 1.2
			_fill_light.rotation_degrees = Vector3(-52.0, -84.0, 0.0)
			_fill_light.light_color = Color(0.62, 0.78, 1.0)
			_fill_light.light_energy = 0.36
			_bounce_light.light_energy = 0.0
			if snowfall != null:
				snowfall.visible = false
			if spindrift != null:
				spindrift.visible = true
				spindrift.opacity = 0.020

		SkyPreset.CRISP_HIGH_ALPINE:
			env.sky = _proc_sky
			env.sky_rotation = Vector3.ZERO
			_sky_mat.set_shader_parameter("zenith_color", Color(0.14, 0.34, 0.70))
			_sky_mat.set_shader_parameter("mid_sky_color", Color(0.42, 0.62, 0.86))
			_sky_mat.set_shader_parameter("horizon_color", Color(0.74, 0.82, 0.90))
			_sky_mat.set_shader_parameter("ground_color", Color(0.30, 0.36, 0.44))
			_sky_mat.set_shader_parameter("sun_tint", Color(1.0, 0.96, 0.90))
			_sky_mat.set_shader_parameter("sky_energy", 1.00)
			_sky_mat.set_shader_parameter("cloud_coverage", 0.36)
			_sky_mat.set_shader_parameter("cloud_warmth", 0.10)
			env.ambient_light_energy = 0.48
			env.tonemap_exposure = 0.96
			env.adjustment_contrast = 1.04
			env.adjustment_saturation = 1.01
			env.fog_light_color = Color(0.72, 0.80, 0.90)
			env.fog_density = 0.22
			env.fog_depth_begin = 46.0
			env.fog_depth_end = 185.0
			env.fog_sky_affect = 0.04
			env.volumetric_fog_density = 0.0005
			env.volumetric_fog_albedo = Color(0.86, 0.91, 0.96)
			env.volumetric_fog_sky_affect = 0.03
			_mist_mat.density = 0.0
			_mist_mat.albedo = Color(0.84, 0.89, 0.95)

			_sun_light.rotation_degrees = Vector3(-28.0, 76.0, 0.0)
			_sun_light.light_color = Color(1.0, 0.96, 0.90)
			_sun_light.light_energy = 2.85
			_sun_light.shadow_blur = 0.24
			_sun_light.light_volumetric_fog_energy = 0.85
			_fill_light.rotation_degrees = Vector3(-55.0, -104.0, 0.0)
			_fill_light.light_color = Color(0.56, 0.76, 1.0)
			_fill_light.light_energy = 0.24
			_bounce_light.light_energy = 0.0
			if snowfall != null:
				snowfall.visible = false
			if spindrift != null:
				spindrift.visible = true
				spindrift.opacity = 0.022

		SkyPreset.MISTY_THAW_OVERCAST:
			env.sky = _proc_sky
			env.sky_rotation = Vector3.ZERO
			_sky_mat.set_shader_parameter("zenith_color", Color(0.38, 0.44, 0.50))
			_sky_mat.set_shader_parameter("mid_sky_color", Color(0.54, 0.60, 0.66))
			_sky_mat.set_shader_parameter("horizon_color", Color(0.66, 0.70, 0.74))
			_sky_mat.set_shader_parameter("ground_color", Color(0.28, 0.31, 0.35))
			_sky_mat.set_shader_parameter("sun_tint", Color(0.84, 0.88, 0.92))
			_sky_mat.set_shader_parameter("sky_energy", 0.88)
			_sky_mat.set_shader_parameter("cloud_coverage", 0.96)
			_sky_mat.set_shader_parameter("cloud_warmth", 0.04)
			env.ambient_light_energy = 0.56
			env.tonemap_exposure = 0.95
			env.adjustment_contrast = 1.02
			env.adjustment_saturation = 0.82
			env.fog_light_color = Color(0.54, 0.60, 0.66)
			env.fog_density = 0.58
			env.fog_depth_begin = 22.0
			env.fog_depth_end = 110.0
			env.fog_sky_affect = 0.40
			env.volumetric_fog_density = 0.0040
			env.volumetric_fog_albedo = Color(0.76, 0.80, 0.86)
			env.volumetric_fog_sky_affect = 0.35
			_mist_mat.density = 0.06
			_mist_mat.albedo = Color(0.74, 0.79, 0.86)

			_sun_light.rotation_degrees = Vector3(-28.0, 58.0, 0.0)
			_sun_light.light_color = Color(0.92, 0.94, 0.96)
			_sun_light.light_energy = 1.38
			_sun_light.shadow_blur = 1.4
			_sun_light.light_volumetric_fog_energy = 1.4
			_fill_light.rotation_degrees = Vector3(-55.0, -130.0, 0.0)
			_fill_light.light_color = Color(0.64, 0.74, 0.88)
			_fill_light.light_energy = 0.26
			_bounce_light.light_energy = 0.0
			if _flake_mat != null:
				_flake_mat.set_shader_parameter("opacity", 0.42)
			if snowfall != null:
				snowfall.visible = true
				snowfall.ground_show = Vector2(0.35, 0.80)
			if spindrift != null:
				spindrift.visible = true
				spindrift.opacity = 0.08

		SkyPreset.ALPINE_ALPENGLOW:
			env.sky = _proc_sky
			_sky_mat.set_shader_parameter("zenith_color", Color(0.10, 0.22, 0.46))
			_sky_mat.set_shader_parameter("mid_sky_color", Color(0.42, 0.40, 0.56))
			_sky_mat.set_shader_parameter("horizon_color", Color(0.84, 0.54, 0.38))
			_sky_mat.set_shader_parameter("ground_color", Color(0.24, 0.26, 0.36))
			_sky_mat.set_shader_parameter("sun_tint", Color(1.0, 0.68, 0.42))
			_sky_mat.set_shader_parameter("sky_energy", 0.94)
			_sky_mat.set_shader_parameter("cloud_coverage", 0.52)
			_sky_mat.set_shader_parameter("cloud_warmth", 0.55)
			env.ambient_light_energy = 0.46
			env.tonemap_exposure = 0.96
			env.adjustment_contrast = 1.04
			env.adjustment_saturation = 1.04
			env.fog_light_color = Color(0.66, 0.54, 0.52)
			env.fog_density = 0.28
			env.fog_depth_begin = 42.0
			env.fog_depth_end = 165.0
			env.fog_sky_affect = 0.06
			env.volumetric_fog_density = 0.0012
			env.volumetric_fog_albedo = Color(0.88, 0.68, 0.54)
			env.volumetric_fog_sky_affect = 0.06
			_mist_mat.density = 0.015
			_mist_mat.albedo = Color(0.68, 0.56, 0.58)

			_sun_light.rotation_degrees = Vector3(-16.0, -142.0, 0.0)
			_sun_light.light_color = Color(1.0, 0.70, 0.44)
			_sun_light.light_energy = 2.55
			_sun_light.shadow_blur = 0.42
			_sun_light.light_volumetric_fog_energy = 1.5
			_fill_light.rotation_degrees = Vector3(-50.0, 38.0, 0.0)
			_fill_light.light_color = Color(0.52, 0.68, 0.94)
			_fill_light.light_energy = 0.22
			_bounce_light.light_energy = 0.0
			if _flake_mat != null:
				_flake_mat.set_shader_parameter("opacity", 0.28)
			if snowfall != null:
				snowfall.visible = true
				snowfall.ground_show = Vector2(0.45, 0.88)
			if spindrift != null:
				spindrift.visible = true
				spindrift.opacity = 0.05

	for rp: ReflectionProbe in _probes:
		rp.update_mode = ReflectionProbe.UPDATE_ALWAYS
		rp.call_deferred("set", "update_mode", ReflectionProbe.UPDATE_ONCE)
	ground.set_sun_direction(_sun_light.global_transform.basis.z)
	_refresh_hud_text()


func _refresh_hud_text() -> void:
	if _hud_label == null:
		return
	var names := ["Golden Late-Afternoon", "Crisp High Alpine", "Misty Thaw Overcast", "Alpine Alpenglow"]
	_hud_label.text = "[K] Cam: %s  |  [L] Sky: %s  |  [T] Debug: %s  |  [V] Grade: %s  |  [X] Clear\nWASD Walk/Run | Ctrl Walk | Shift Sprint | C Slide | R Ragdoll | Space Traverse" % [
		"Boot-Cam" if _boot_cam_active else "Third-Person",
		names[_sky_preset],
		"ON" if _debug_visible else "OFF",
		"ON" if _grade_enabled else "OFF",
	]
