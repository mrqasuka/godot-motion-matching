# Dual-layer snow kick-up particles:
#   1) Solid tumbling 3D snow clods casting shadows onto the snow
#   2) Fine backlit snow powder mist puffs triggered by footsteps, landings, ragdolls, and slides
class_name SnowParticles
extends Node3D

const POOL_SIZE := 10
const MAX_CHUNKS := 420
const STATIC_CHUNKS := 140
const TEX := "res://assets/snow_forest/textures/"
const CHUNK_SHADER := preload("res://shaders/snow/settled_snow_chunk.gdshader")

var player: Player
var snow_surface_y := 0.075
var spawn_static_chunks := true
var emit_filter: Callable
var ground_height_sampler: Callable

var _mist_pool: Array[GPUParticles3D] = []
var _clod_pool: Array[GPUParticles3D] = []
var _clod_mesh: ArrayMesh
var _chunks_mmi: MultiMeshInstance3D
var _chunk_mat: ShaderMaterial
var _chunk_cursor := STATIC_CHUNKS
var _rng := RandomNumberGenerator.new()
var _next := 0
var _slide_timer := 0.0


func _ready() -> void:
	_rng.seed = 40821
	_clod_mesh = _make_clod_mesh()
	_setup_mist_pool()
	_setup_clod_pool()
	_setup_settled_chunks()


func _setup_mist_pool() -> void:
	var rad_grad := Gradient.new()
	rad_grad.set_color(0, Color(1.0, 1.0, 1.0, 0.88))
	rad_grad.set_color(0.5, Color(0.95, 0.98, 1.0, 0.46))
	rad_grad.set_color(1, Color(0.90, 0.95, 1.0, 0.0))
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
	draw_mat.roughness = 0.95

	var quad := QuadMesh.new()
	quad.size = Vector2(0.24, 0.24)
	quad.material = draw_mat

	var scale_curve := Curve.new()
	scale_curve.add_point(Vector2(0.0, 0.5))
	scale_curve.add_point(Vector2(0.25, 1.15))
	scale_curve.add_point(Vector2(1.0, 0.0))
	var scale_tex := CurveTexture.new()
	scale_tex.curve = scale_curve

	var col_grad := Gradient.new()
	col_grad.set_color(0, Color(0.95, 0.97, 1.0, 0.72))
	col_grad.set_color(1, Color(0.84, 0.91, 0.98, 0.0))
	var col_tex := GradientTexture1D.new()
	col_tex.gradient = col_grad

	for i in POOL_SIZE:
		var p := GPUParticles3D.new()
		p.name = "MistBurst_%d" % i
		p.amount = 14
		p.lifetime = 0.65
		p.one_shot = true
		p.explosiveness = 0.90
		p.emitting = false
		p.local_coords = false
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		p.visibility_aabb = AABB(Vector3(-4, -2, -4), Vector3(8, 5, 8))

		var proc := ParticleProcessMaterial.new()
		proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
		proc.emission_sphere_radius = 0.14
		proc.direction = Vector3(0.0, 1.0, 0.0)
		proc.spread = 65.0
		proc.initial_velocity_min = 0.7
		proc.initial_velocity_max = 1.9
		proc.gravity = Vector3(0.0, -4.5, 0.0)
		proc.damping_min = 2.0
		proc.damping_max = 3.5
		proc.scale_min = 0.7
		proc.scale_max = 1.65
		proc.scale_curve = scale_tex
		proc.color_ramp = col_tex
		p.process_material = proc
		p.draw_pass_1 = quad

		add_child(p)
		_mist_pool.append(p)


func _setup_clod_pool() -> void:
	var clod_mesh := _clod_mesh

	var scale_curve := Curve.new()
	scale_curve.add_point(Vector2(0.0, 1.0))
	scale_curve.add_point(Vector2(0.7, 0.9))
	scale_curve.add_point(Vector2(1.0, 0.0))
	var scale_tex := CurveTexture.new()
	scale_tex.curve = scale_curve

	for i in POOL_SIZE:
		var p := GPUParticles3D.new()
		p.name = "ClodBurst_%d" % i
		p.amount = 14
		p.lifetime = 0.68
		p.one_shot = true
		p.explosiveness = 0.95
		p.emitting = false
		p.local_coords = false
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		p.visibility_aabb = AABB(Vector3(-4, -2, -4), Vector3(8, 5, 8))

		var proc := ParticleProcessMaterial.new()
		proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
		proc.emission_sphere_radius = 0.09
		proc.direction = Vector3(0.0, 1.0, 0.0)
		proc.spread = 48.0
		proc.initial_velocity_min = 0.7
		proc.initial_velocity_max = 1.7
		proc.gravity = Vector3(0.0, -9.8, 0.0)
		proc.angular_velocity_min = -320.0
		proc.angular_velocity_max = 320.0
		proc.scale_min = 0.30
		proc.scale_max = 0.70
		proc.scale_curve = scale_tex
		p.process_material = proc
		p.draw_pass_1 = clod_mesh

		add_child(p)
		_clod_pool.append(p)


static func _make_clod_mesh() -> ArrayMesh:
	# Irregular flattened fractured snow clod (~3.5 cm wide, natural faceted slab instead of round hailstone beads)
	var sphere := SphereMesh.new()
	sphere.radius = 0.018
	sphere.height = 0.016
	sphere.radial_segments = 7
	sphere.rings = 4
	var src := ArrayMesh.new()
	src.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sphere.get_mesh_arrays())
	var mdt := MeshDataTool.new()
	mdt.create_from_surface(src, 0)
	for i in mdt.get_vertex_count():
		var v := mdt.get_vertex(i)
		var lumpy := 0.72 + 0.44 * sin(v.x * 145.0 + v.z * 115.0) * cos(v.y * 130.0 - v.x * 85.0)
		mdt.set_vertex(i, Vector3(v.x * lumpy * 1.25, v.y * lumpy * 0.65, v.z * lumpy * 1.05))
	var mesh := ArrayMesh.new()
	mdt.commit_to_surface(mesh)
	var st := SurfaceTool.new()
	st.create_from(mesh, 0)
	st.generate_normals()
	st.generate_tangents()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.95, 0.97, 1.0)
	if ResourceLoader.exists(TEX + "snow_02_nor_gl_2k.jpg"):
		mat.normal_enabled = true
		mat.normal_texture = load(TEX + "snow_02_nor_gl_2k.jpg")
		mat.normal_scale = 1.25
	mat.roughness = 0.80
	st.set_material(mat)
	return st.commit()


func _setup_settled_chunks() -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _clod_mesh
	mm.instance_count = MAX_CHUNKS
	var hidden := Transform3D(Basis.IDENTITY.scaled(Vector3(0.001, 0.001, 0.001)), Vector3(0.0, -50.0, 0.0))
	for i in MAX_CHUNKS:
		mm.set_instance_transform(i, hidden)

	if spawn_static_chunks:
		for i in STATIC_CHUNKS:
			var x := _rng.randf_range(-8.5, 8.5)
			var z := _rng.randf_range(-14.0, 22.0)
			var sx := _rng.randf_range(0.55, 1.25)
			var sy := _rng.randf_range(0.45, 0.85)
			var sz := _rng.randf_range(0.55, 1.25)
			var b := Basis.from_euler(Vector3(_rng.randf_range(-0.4, 0.4), _rng.randf() * TAU, _rng.randf_range(-0.4, 0.4))).scaled(Vector3(sx, sy, sz))
			# Small embed offset only: settled_snow_chunk.gdshader tracks live deformed snow height (holes, rims, hills).
			mm.set_instance_transform(i, Transform3D(b, Vector3(x, 0.005, z)))

	_chunk_mat = ShaderMaterial.new()
	_chunk_mat.shader = CHUNK_SHADER
	if ResourceLoader.exists(TEX + "snow_02_nor_gl_2k.jpg"):
		_chunk_mat.set_shader_parameter("snow_normal", load(TEX + "snow_02_nor_gl_2k.jpg"))

	_chunks_mmi = MultiMeshInstance3D.new()
	_chunks_mmi.name = "SettledSnowChunks"
	_chunks_mmi.multimesh = mm
	_chunks_mmi.material_override = _chunk_mat
	_chunks_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_chunks_mmi.extra_cull_margin = 2.0
	add_child(_chunks_mmi)


func bind_to_ground(ground_node: Node) -> void:
	if ground_node == null:
		return
	if ground_node.has_method("register_follower_material") and _chunk_mat != null:
		ground_node.register_follower_material(_chunk_mat)
	if ground_node.has_signal("foot_stamped") and not ground_node.foot_stamped.is_connected(_on_foot_stamped):
		ground_node.foot_stamped.connect(_on_foot_stamped)
	if ground_node.has_signal("slide_carved") and not ground_node.slide_carved.is_connected(_on_slide_carved):
		ground_node.slide_carved.connect(_on_slide_carved)


func scatter_static_chunks(filter: Callable, bounds_min: Vector2, bounds_max: Vector2) -> void:
	if _chunks_mmi == null or _chunks_mmi.multimesh == null:
		return
	var mm := _chunks_mmi.multimesh
	var placed := 0
	var attempts := 0
	while placed < STATIC_CHUNKS and attempts < STATIC_CHUNKS * 16:
		attempts += 1
		var x := _rng.randf_range(bounds_min.x, bounds_max.x)
		var z := _rng.randf_range(bounds_min.y, bounds_max.y)
		if filter.is_valid() and not bool(filter.call(x, z)):
			continue
		var sx := _rng.randf_range(0.55, 1.25)
		var sy := _rng.randf_range(0.45, 0.85)
		var sz := _rng.randf_range(0.55, 1.25)
		var b := Basis.from_euler(Vector3(_rng.randf_range(-0.4, 0.4), _rng.randf() * TAU, _rng.randf_range(-0.4, 0.4))).scaled(Vector3(sx, sy, sz))
		mm.set_instance_transform(placed, Transform3D(b, Vector3(x, 0.005, z)))
		placed += 1


func clear_dynamic_chunks() -> void:
	if _chunks_mmi == null or _chunks_mmi.multimesh == null:
		return
	var mm := _chunks_mmi.multimesh
	var hidden := Transform3D(Basis.IDENTITY.scaled(Vector3(0.001, 0.001, 0.001)), Vector3(0.0, -50.0, 0.0))
	for i in range(STATIC_CHUNKS, MAX_CHUNKS):
		mm.set_instance_transform(i, hidden)
	_chunk_cursor = STATIC_CHUNKS


func _spawn_settled_chunk(pos: Vector3, scale_mul: float) -> void:
	if _chunks_mmi == null or _chunks_mmi.multimesh == null:
		return
	var b := Basis.from_euler(Vector3(
		_rng.randf_range(-0.6, 0.6),
		_rng.randf() * TAU,
		_rng.randf_range(-0.6, 0.6)
	)).scaled(Vector3(
		scale_mul * _rng.randf_range(0.75, 1.35),
		scale_mul * _rng.randf_range(0.50, 0.95),
		scale_mul * _rng.randf_range(0.75, 1.35)
	))
	_chunks_mmi.multimesh.set_instance_transform(_chunk_cursor, Transform3D(b, pos))
	_chunk_cursor += 1
	if _chunk_cursor >= MAX_CHUNKS:
		_chunk_cursor = STATIC_CHUNKS


func _on_foot_stamped(world_pos: Vector3, _side: int, forward_xz: Vector2, strength: float) -> void:
	if emit_filter.is_valid() and not bool(emit_filter.call(world_pos)):
		return
	var fwd := Vector3(forward_xz.x, 0.0, forward_xz.y).normalized()
	if fwd.length_squared() < 0.01:
		fwd = Vector3.BACK
	var right := Vector3(-fwd.z, 0.0, fwd.x)
	var count := _rng.randi_range(5, 8)
	for _i in count:
		var ang := _rng.randf_range(-PI * 0.75, PI * 0.75)
		var dir := (fwd * cos(ang) + right * sin(ang)).normalized()
		var dist := _rng.randf_range(0.11, 0.24)
		var pos := Vector3(
			world_pos.x + dir.x * dist,
			_rng.randf_range(0.004, 0.009) * clampf(strength, 0.85, 1.15),
			world_pos.z + dir.z * dist
		)
		_spawn_settled_chunk(pos, _rng.randf_range(0.55, 1.15))


func _on_slide_carved(world_pos: Vector3, forward_xz: Vector2) -> void:
	if emit_filter.is_valid() and not bool(emit_filter.call(world_pos)):
		return
	var fwd := Vector3(forward_xz.x, 0.0, forward_xz.y).normalized()
	if fwd.length_squared() < 0.01:
		fwd = Vector3.BACK
	var right := Vector3(-fwd.z, 0.0, fwd.x)
	var count := _rng.randi_range(4, 6)
	for _i in count:
		var lr := 1.0 if _rng.randf() < 0.5 else -1.0
		var lat := _rng.randf_range(0.19, 0.36) * lr
		var along := _rng.randf_range(-0.14, 0.14)
		var pos := Vector3(
			world_pos.x + right.x * lat + fwd.x * along,
			_rng.randf_range(0.004, 0.010),
			world_pos.z + right.z * lat + fwd.z * along
		)
		_spawn_settled_chunk(pos, _rng.randf_range(0.65, 1.25))


func bind_to_player(p: Player, surface_y: float) -> void:
	player = p
	snow_surface_y = surface_y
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
			var pos := player.character.global_position + fwd * 0.35
			if emit_filter.is_valid() and not bool(emit_filter.call(pos)):
				return
			var gy := float(ground_height_sampler.call(pos.x, pos.z)) if ground_height_sampler.is_valid() else 0.0
			pos.y = gy + snow_surface_y + 0.04
			_trigger_burst(pos, 0.65, 1.45)
	else:
		_slide_timer = 0.0


func _on_foley_event(e: Dictionary) -> void:
	if player == null:
		return
	var tag := String(e.get("tag", ""))
	var pos: Vector3 = e.get("position", player.character.global_position)
	if emit_filter.is_valid() and not bool(emit_filter.call(pos)):
		return
	var gy := float(ground_height_sampler.call(pos.x, pos.z)) if ground_height_sampler.is_valid() else 0.0
	pos.y = gy + snow_surface_y + 0.03
	var speed := player.character.speed_2d() * GaspCharacter.CM
	if tag.contains("Land") or tag.contains("Ragdoll"):
		_trigger_burst(pos, 1.4, 2.9)
	elif tag.contains("Jump"):
		_trigger_burst(pos, 1.0, 2.1)
	elif tag.contains("Step") or tag.contains("Walk") or tag.contains("Run") or tag.contains("Sprint") or tag.contains("Shuffle") or tag.contains("Pivot") or String(e.get("side", "")) != "":
		var v_min := 0.55 + speed * 0.14
		var v_max := 1.15 + speed * 0.25
		_trigger_burst(pos, v_min, v_max)


func emit_shed_burst(pos: Vector3, strength := 0.6) -> void:
	var s := clampf(strength, 0.25, 1.2)
	_trigger_burst(pos, 0.35 * s, 0.90 * s)


func _trigger_burst(pos: Vector3, v_min: float, v_max: float) -> void:
	if _mist_pool.is_empty():
		return
	var idx := _next
	_next = (_next + 1) % POOL_SIZE

	var pm := _mist_pool[idx]
	var proc_m := pm.process_material as ParticleProcessMaterial
	proc_m.initial_velocity_min = v_min
	proc_m.initial_velocity_max = v_max
	pm.global_position = pos
	pm.restart()
	pm.emitting = true

	var pc := _clod_pool[idx]
	var proc_c := pc.process_material as ParticleProcessMaterial
	proc_c.initial_velocity_min = v_min * 0.85
	proc_c.initial_velocity_max = v_max * 1.05
	pc.global_position = pos
	pc.restart()
	pc.emitting = true
