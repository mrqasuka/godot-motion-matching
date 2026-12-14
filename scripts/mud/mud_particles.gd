# Dual-layer mud & water splash particles:
#   1) Glossy wet mud/water droplet arcs casting subtle shadows
#   2) Fine sunlit water spray puffs on puddle footsteps, landings, and slides
extends Node3D

const POOL_SIZE := 10

var player: Player
var ground_y := 0.055
var emit_filter: Callable
var ground_height_sampler: Callable

var _spray_pool: Array[GPUParticles3D] = []
var _drop_pool: Array[GPUParticles3D] = []
var _next := 0
var _slide_timer := 0.0


func _ready() -> void:
	_setup_spray_pool()
	_setup_drop_pool()


func _setup_spray_pool() -> void:
	var rad_grad := Gradient.new()
	rad_grad.set_color(0, Color(0.88, 0.84, 0.76, 0.42))
	rad_grad.set_color(0.45, Color(0.76, 0.72, 0.64, 0.18))
	rad_grad.set_color(1, Color(0.66, 0.62, 0.56, 0.0))
	var puff_tex := GradientTexture2D.new()
	puff_tex.width = 64
	puff_tex.height = 64
	puff_tex.fill = GradientTexture2D.FILL_RADIAL
	puff_tex.fill_from = Vector2(0.5, 0.5)
	puff_tex.fill_to = Vector2(0.5, 0.0)
	puff_tex.gradient = rad_grad

	var draw_mat := StandardMaterial3D.new()
	draw_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	draw_mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	draw_mat.vertex_color_use_as_albedo = true
	draw_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	draw_mat.billboard_keep_scale = true
	draw_mat.albedo_texture = puff_tex
	draw_mat.roughness = 0.35

	var quad := QuadMesh.new()
	quad.size = Vector2(0.16, 0.16)
	quad.material = draw_mat

	var scale_curve := Curve.new()
	scale_curve.add_point(Vector2(0.0, 0.45))
	scale_curve.add_point(Vector2(0.3, 1.05))
	scale_curve.add_point(Vector2(1.0, 0.0))
	var scale_tex := CurveTexture.new()
	scale_tex.curve = scale_curve

	var col_grad := Gradient.new()
	col_grad.set_color(0, Color(0.86, 0.82, 0.74, 0.34))
	col_grad.set_color(1, Color(0.64, 0.60, 0.52, 0.0))
	var col_tex := GradientTexture1D.new()
	col_tex.gradient = col_grad

	for i in POOL_SIZE:
		var p := GPUParticles3D.new()
		p.name = "SplashSpray_%d" % i
		p.amount = 10
		p.lifetime = 0.48
		p.one_shot = true
		p.explosiveness = 0.92
		p.emitting = false
		p.local_coords = false
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		p.visibility_aabb = AABB(Vector3(-4, -2, -4), Vector3(8, 5, 8))

		var proc := ParticleProcessMaterial.new()
		proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
		proc.emission_sphere_radius = 0.10
		proc.direction = Vector3(0.0, 1.0, 0.0)
		proc.spread = 58.0
		proc.initial_velocity_min = 0.7
		proc.initial_velocity_max = 1.8
		proc.gravity = Vector3(0.0, -7.5, 0.0)
		proc.damping_min = 2.0
		proc.damping_max = 3.5
		proc.scale_min = 0.65
		proc.scale_max = 1.45
		proc.scale_curve = scale_tex
		proc.color_ramp = col_tex
		p.process_material = proc
		p.draw_pass_1 = quad

		add_child(p)
		_spray_pool.append(p)


func _setup_drop_pool() -> void:
	var drop_mesh := _make_droplet_mesh()

	var scale_curve := Curve.new()
	scale_curve.add_point(Vector2(0.0, 1.0))
	scale_curve.add_point(Vector2(0.65, 0.85))
	scale_curve.add_point(Vector2(1.0, 0.0))
	var scale_tex := CurveTexture.new()
	scale_tex.curve = scale_curve

	for i in POOL_SIZE:
		var p := GPUParticles3D.new()
		p.name = "MudDroplet_%d" % i
		p.amount = 16
		p.lifetime = 0.56
		p.one_shot = true
		p.explosiveness = 0.94
		p.emitting = false
		p.local_coords = false
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		p.visibility_aabb = AABB(Vector3(-4, -2, -4), Vector3(8, 5, 8))

		var proc := ParticleProcessMaterial.new()
		proc.particle_flag_align_y = true
		proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
		proc.emission_sphere_radius = 0.09
		proc.direction = Vector3(0.0, 1.0, 0.0)
		proc.spread = 54.0
		proc.initial_velocity_min = 0.95
		proc.initial_velocity_max = 2.4
		proc.gravity = Vector3(0.0, -11.5, 0.0)
		proc.scale_min = 0.55
		proc.scale_max = 1.25
		proc.scale_curve = scale_tex
		p.process_material = proc
		p.draw_pass_1 = drop_mesh

		add_child(p)
		_drop_pool.append(p)


static func _make_droplet_mesh() -> ArrayMesh:
	# Elongated velocity-aligned splash streak/teardrop (replaces round black marble spheres)
	var cyl := SphereMesh.new()
	cyl.radius = 0.0045
	cyl.height = 0.036
	cyl.radial_segments = 6
	cyl.rings = 4
	var src := ArrayMesh.new()
	src.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, cyl.get_mesh_arrays())
	var mdt := MeshDataTool.new()
	mdt.create_from_surface(src, 0)
	for i in mdt.get_vertex_count():
		var v := mdt.get_vertex(i)
		var t := clampf((v.y + 0.018) / 0.036, 0.0, 1.0)
		var taper := lerpf(0.32, 1.22, t)
		var jitter := 0.86 + 0.28 * sin(v.x * 240.0 + v.y * 130.0)
		mdt.set_vertex(i, Vector3(v.x * taper * jitter, v.y, v.z * taper * jitter))
	var mesh := ArrayMesh.new()
	mdt.commit_to_surface(mesh)
	var st := SurfaceTool.new()
	st.create_from(mesh, 0)
	st.generate_normals()
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.14, 0.105, 0.072, 0.76)
	mat.roughness = 0.14
	mat.metallic_specular = 0.68
	st.set_material(mat)
	return st.commit()


func bind(p: Player, ground_node: Node, surface_y: float) -> void:
	player = p
	ground_y = surface_y
	if ground_node != null:
		if ground_node.has_signal("foot_stamped") and not ground_node.foot_stamped.is_connected(_on_foot_stamped):
			ground_node.foot_stamped.connect(_on_foot_stamped)
		if ground_node.has_signal("slide_carved") and not ground_node.slide_carved.is_connected(_on_slide_carved):
			ground_node.slide_carved.connect(_on_slide_carved)
	for c in p.components:
		if c.has_signal("event_played"):
			c.event_played.connect(_on_foley_event)


func _physics_process(dt: float) -> void:
	if player == null or not is_instance_valid(player.character):
		return
	if player.character.is_sliding():
		_slide_timer -= dt
		if _slide_timer <= 0.0:
			_slide_timer = 0.065
			var vel := player.character.velocity
			var fwd := Vector3(vel.x, 0.0, vel.z).normalized() if Vector2(vel.x, vel.z).length_squared() > 0.01 else Vector3.BACK
			var pos := player.character.global_position + fwd * 0.30
			if emit_filter.is_valid() and not bool(emit_filter.call(pos)):
				return
			var gy := float(ground_height_sampler.call(pos.x, pos.z)) if ground_height_sampler.is_valid() else 0.0
			pos.y = gy + ground_y + 0.02
			_trigger_burst(pos, 0.85, 1.85)
	else:
		_slide_timer = 0.0


func _on_foot_stamped(world_pos: Vector3, _side: int, _fwd: Vector2, strength: float) -> void:
	if player == null:
		return
	if emit_filter.is_valid() and not bool(emit_filter.call(world_pos)):
		return
	var speed := player.character.speed_2d() * GaspCharacter.CM
	var v_min := 0.55 + speed * 0.14
	var v_max := 1.10 + speed * 0.26 * clampf(strength, 0.8, 1.3)
	var gy := float(ground_height_sampler.call(world_pos.x, world_pos.z)) if ground_height_sampler.is_valid() else 0.0
	_trigger_burst(Vector3(world_pos.x, gy + ground_y + 0.02, world_pos.z), v_min, v_max)


func _on_slide_carved(world_pos: Vector3, _fwd: Vector2) -> void:
	if emit_filter.is_valid() and not bool(emit_filter.call(world_pos)):
		return
	var gy := float(ground_height_sampler.call(world_pos.x, world_pos.z)) if ground_height_sampler.is_valid() else 0.0
	_trigger_burst(Vector3(world_pos.x, gy + ground_y + 0.02, world_pos.z), 0.75, 1.70)


func _on_foley_event(e: Dictionary) -> void:
	if player == null:
		return
	var tag := String(e.get("tag", ""))
	if tag.contains("Land") or tag.contains("Ragdoll"):
		var pos := player.character.global_position
		if emit_filter.is_valid() and not bool(emit_filter.call(pos)):
			return
		var gy := float(ground_height_sampler.call(pos.x, pos.z)) if ground_height_sampler.is_valid() else 0.0
		pos.y = gy + ground_y + 0.025
		_trigger_burst(pos, 1.3, 2.7)


func emit_shed_burst(pos: Vector3, strength := 0.6, _is_dry := false) -> void:
	var s := clampf(strength, 0.25, 1.2)
	_trigger_burst(pos, 0.35 * s, 0.95 * s)


func _trigger_burst(pos: Vector3, v_min: float, v_max: float) -> void:
	if _spray_pool.is_empty():
		return
	var idx := _next
	_next = (_next + 1) % POOL_SIZE

	var ps := _spray_pool[idx]
	var proc_s := ps.process_material as ParticleProcessMaterial
	proc_s.initial_velocity_min = v_min
	proc_s.initial_velocity_max = v_max
	ps.global_position = pos
	ps.restart()
	ps.emitting = true

	var pd := _drop_pool[idx]
	var proc_d := pd.process_material as ParticleProcessMaterial
	proc_d.initial_velocity_min = v_min * 1.1
	proc_d.initial_velocity_max = v_max * 1.3
	pd.global_position = pos
	pd.restart()
	pd.emitting = true
