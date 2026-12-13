# Euphoria Active Ragdoll Weird Physics Playground (scenes/euphoria_demo.tscn).
# Features: flat arena, 24-step staircase + uneven broken stairs + side ramp, waist-height railing
# drop ledge, GTA Car-Bumper sled lane, Wipeout Spinning Sweeper carousel, Swinging Wrecking-Ball
# pendulum bridge, Giant Pachinko/Plinko ragdoll slide, narrow balance beam, trampoline catapult +
# stacked RigidBody3D crate wall, cannonball launcher, zone quick-jump, and A/B mode toggle.
extends Node3D

const RAGDOLL := preload("res://scripts/ragdoll/ragdoll_component.gd")
const RAGDOLL_BODY := preload("res://scripts/ragdoll/ragdoll_body.gd")
const DEBUG_VIEW := preload("res://scripts/debug/debug_view.gd")
const NPC_PATROL := preload("res://scripts/game/npc_patrol.gd")

const PLAYER_COMPONENTS := [
	"res://scripts/traversal/traversal_component.gd",
	"res://scripts/ragdoll/ragdoll_component.gd",
	"res://scripts/interactions/interaction_component.gd",
	"res://scripts/audio/foley_component.gd",
	"res://scripts/game/body_switcher.gd",
]
const NPC_COMPONENTS := [
	"res://scripts/ragdoll/ragdoll_component.gd",
	"res://scripts/interactions/interaction_component.gd",
]

const POWER_LEVELS := [
	{"name": "Light", "shot": 38.0, "shove": 65.0},
	{"name": "Medium", "shot": 88.0, "shove": 125.0},
	{"name": "Heavy", "shot": 160.0, "shove": 195.0},
]

var player: Player
var player_rag
var npcs: Array[Dictionary] = []   # {node, rag, spawn_pos, spawn_yaw, patrol}
var euphoria_active := true
var power_idx := 1                 # default Medium
var slow_mo := false
var show_overlay := true
var free_cam := false

var _demo_cam: Camera3D
var _cam_pivot := Vector3.INF
var _hud_label: Label
var _status_label: Label
var _aim_label: Label
var _crosshair: ColorRect
var _debug_mesh := ImmediateMesh.new()
var _debug_inst := MeshInstance3D.new()
var _markers: Array[Dictionary] = []  # {node: MeshInstance3D, ttl: float, expand: float}
var _tracers: Array[Dictionary] = []  # {a: Vector3, b: Vector3, ttl: float}
var _last_event := "Aim & LMB shoot | RMB shove | Tab jump zones | B bumper | P pachinko | C boulder"
var _mouse_was_captured := false

# Weird playground moving contraptions & dynamic toys.
var hazards_enabled := true
var _hazard_time := 0.0
var _bumper_body: AnimatableBody3D
var _bumper_phase := 0.0
var _bumper_active := false
var _bumper_prev_pos := Vector3(-16.0, 0.45, -12.0)
var _sweeper_pivot: Node3D
var _sweeper_low: AnimatableBody3D
var _sweeper_high: AnimatableBody3D
var _pendulum_pivot: Node3D
var _pendulum_ball: AnimatableBody3D
var _pendulum_prev_pos := Vector3.ZERO
var _trampoline_pos := Vector3(8.0, 0.0, -3.0)
var _hazard_cooldowns := {}          # npc_idx -> float
var _crates: Array[Dictionary] = []  # {body: RigidBody3D, pos: Vector3}
var _boulders: Array[RigidBody3D] = []
var _zone_idx := 0

var _player_excludes: Array[RID] = []
var _capsule_excludes: Array[RID] = []
var _world_ray_q: PhysicsRayQueryParameters3D
var _bone_ray_q: PhysicsRayQueryParameters3D
var _demo_cam_query: PhysicsShapeQueryParameters3D
var _aim_hover_accum := 0.05
var _npc_pos := PackedVector3Array()
var _player_pos := Vector3.ZERO
var _player_pelvis_idx := -1
var _player_hazard_bones := {}
var _boulder_shape: SphereShape3D
var _boulder_mesh: SphereMesh
var _boulder_mat: StandardMaterial3D

const ZONES := [
	{"name": "Main Arena & Stairs", "pos": Vector3(0.0, 0.0, -2.0), "yaw": 0.0},
	{"name": "GTA Car-Bumper Lane", "pos": Vector3(-11.0, 0.0, 0.0), "yaw": 1.35},
	{"name": "Wipeout Spinning Sweeper", "pos": Vector3(8.0, 0.0, -8.5), "yaw": -1.45},
	{"name": "Wrecking-Ball Pendulum", "pos": Vector3(9.5, 0.0, 10.5), "yaw": -1.5},
	{"name": "Giant Pachinko Slide", "pos": Vector3(-10.5, 0.0, 14.5), "yaw": 1.15},
	{"name": "Balcony Railing & Beam", "pos": Vector3(-3.0, 0.0, 3.0), "yaw": 0.9},
	{"name": "Trampoline & Crate Wall", "pos": Vector3(3.5, 0.0, -2.5), "yaw": -1.4},
]


func _ready() -> void:
	if not DirAccess.dir_exists_absolute("res://databases/MotionMatchingData"):
		var msg := "The animations aren't set up yet. Run tools/extract_gasp.ps1 first."
		push_error(msg)
		var err_lbl := Label.new()
		err_lbl.text = msg
		add_child(err_lbl)
		return

	_build_environment()
	_build_gym_geometry()
	_spawn_characters()
	_player_excludes = _player_body_excludes()
	_capsule_excludes = _all_capsule_excludes()
	_npc_pos.resize(npcs.size())
	_setup_demo_camera()
	_build_ui_and_debug()


func _exit_tree() -> void:
	Engine.time_scale = 1.0


# ------------------------------------------------------------------ world & geometry

func _build_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.035, 0.035, 0.04)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.58, 0.65)
	env.ambient_light_energy = 0.4
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.ssao_enabled = false
	env.glow_enabled = true
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.035, 0.035, 0.04)
	env.fog_density = 0.008

	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52.0, 35.0, 0.0)
	sun.light_energy = 1.35
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 55.0
	add_child(sun)


func _make_grid_material(base: Color, line: Color) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
uniform vec3 base : source_color = vec3(0.075, 0.075, 0.08);
uniform vec3 line : source_color = vec3(0.186, 0.186, 0.19);
varying vec3 world_pos;
void vertex() { world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec2 g = abs(fract(world_pos.xz - 0.5) - 0.5) / max(fwidth(world_pos.xz), vec2(1e-4));
	float l = 1.0 - min(min(g.x, g.y), 1.0);
	vec2 g10 = abs(fract(world_pos.xz * 0.1 - 0.5) - 0.5) / max(fwidth(world_pos.xz * 0.1), vec2(1e-4));
	float l10 = 1.0 - min(min(g10.x, g10.y), 1.0);
	ALBEDO = mix(base, line, max(l * 0.55, l10));
	ROUGHNESS = 0.88;
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = sh
	mat.set_shader_parameter("base", base)
	mat.set_shader_parameter("line", line)
	return mat


func _add_box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material, rot_deg := Vector3.ZERO,
		cast_shadow := GeometryInstance3D.SHADOW_CASTING_SETTING_ON) -> StaticBody3D:
	var sb := StaticBody3D.new()
	sb.position = pos
	sb.rotation_degrees = rot_deg
	sb.collision_layer = 1
	sb.collision_mask = 0
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	cs.shape = box
	sb.add_child(cs)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.cast_shadow = cast_shadow
	sb.add_child(mi)
	parent.add_child(sb)
	return sb


func _add_cylinder(parent: Node3D, radius: float, height: float, pos: Vector3, mat: Material, rot_deg := Vector3.ZERO,
		shared_shape: CylinderShape3D = null, shared_mesh: CylinderMesh = null) -> StaticBody3D:
	var sb := StaticBody3D.new()
	sb.position = pos
	sb.rotation_degrees = rot_deg
	sb.collision_layer = 1
	sb.collision_mask = 0
	var cs := CollisionShape3D.new()
	if shared_shape != null:
		cs.shape = shared_shape
	else:
		var cyl := CylinderShape3D.new()
		cyl.radius = radius
		cyl.height = height
		cs.shape = cyl
	sb.add_child(cs)
	var mi := MeshInstance3D.new()
	if shared_mesh != null:
		mi.mesh = shared_mesh
	else:
		var cm := CylinderMesh.new()
		cm.top_radius = radius
		cm.bottom_radius = radius
		cm.height = height
		mi.mesh = cm
	mi.material_override = mat
	sb.add_child(mi)
	parent.add_child(sb)
	return sb


func _add_sign(parent: Node3D, text: String, pos: Vector3, color := Color(1.0, 0.9, 0.35)) -> void:
	var lbl := Label3D.new()
	lbl.text = text
	lbl.position = pos
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lbl.font_size = 44
	lbl.outline_size = 10
	lbl.modulate = color
	lbl.no_depth_test = false
	lbl.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(lbl)


func _make_mat(color: Color, roughness := 0.65, emission := Color.BLACK) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	if emission != Color.BLACK:
		m.emission_enabled = true
		m.emission = emission
		m.emission_energy_multiplier = 0.7
	return m


func _build_gym_geometry() -> void:
	var geo := Node3D.new()
	geo.name = "GymGeometry"
	add_child(geo)

	var floor_mat := _make_grid_material(Color(0.075, 0.078, 0.085), Color(0.20, 0.21, 0.23))
	var stair_mat := _make_grid_material(Color(0.11, 0.12, 0.14), Color(0.32, 0.35, 0.40))
	var accent_mat := _make_mat(Color(0.75, 0.42, 0.18), 0.7)
	var yellow_mat := _make_mat(Color(0.95, 0.75, 0.12), 0.45)
	var red_mat := _make_mat(Color(0.88, 0.20, 0.18), 0.45)
	var cyan_mat := _make_mat(Color(0.16, 0.78, 0.92), 0.4, Color(0.08, 0.45, 0.55))
	var neon_pink := _make_mat(Color(0.92, 0.22, 0.58), 0.4, Color(0.45, 0.08, 0.28))
	var green_mat := _make_mat(Color(0.18, 0.85, 0.36), 0.35, Color(0.1, 0.55, 0.2))
	var crate_mat := _make_mat(Color(0.58, 0.38, 0.20), 0.82)
	var dark_steel := _make_mat(Color(0.18, 0.20, 0.24), 0.42)

	# Main arena floor (top y = 0.0, expanded for weird contraption zones).
	_add_box(geo, Vector3(110.0, 2.0, 110.0), Vector3(0.0, -1.0, 4.0), floor_mat, Vector3.ZERO, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)

	# ---------------- 1. 24-step staircase + uneven broken stairs + ramp ----------------
	var steps := 24
	var rise := 0.18
	var run := 0.30
	var width := 5.0
	for k in steps:
		var step_h := (k + 1) * rise
		var step_z := 6.0 + k * run + run * 0.5
		_add_box(geo, Vector3(width, step_h, run), Vector3(0.0, step_h * 0.5, step_z), stair_mat)

	var top_y := steps * rise
	var top_z0 := 6.0 + steps * run
	_add_box(geo, Vector3(width, top_y, 5.0), Vector3(0.0, top_y * 0.5, top_z0 + 2.5), stair_mat)
	_add_box(geo, Vector3(0.2, 0.45, 5.0), Vector3(-width * 0.5 + 0.1, top_y + 0.225, top_z0 + 2.5), accent_mat)
	_add_box(geo, Vector3(width, 0.45, 0.2), Vector3(0.0, top_y + 0.225, top_z0 + 4.9), accent_mat)
	_add_sign(geo, "STAIRS [T]", Vector3(0.0, top_y + 2.4, top_z0 + 0.5))

	# Side ramp next to stairs (x = 4.0) for walking up.
	var ramp_len := sqrt(pow(steps * run + 2.5, 2.0) + top_y * top_y)
	var ramp_angle := rad_to_deg(atan2(top_y, steps * run + 2.5))
	_add_box(geo, Vector3(2.8, 0.3, ramp_len), Vector3(4.0, top_y * 0.5 - 0.15, 6.0 + (steps * run) * 0.5), stair_mat, Vector3(-ramp_angle, 0.0, 0.0))

	# Uneven/broken zig-zag steps right next to the ramp (x = 7.4) with an angled baffle wall.
	var cur_y := 0.0
	var cur_z := 6.0
	var odd_rises := [0.28, 0.14, 0.34, 0.16, 0.32, 0.18, 0.36, 0.20, 0.30, 0.22, 0.34, 0.24]
	for k in odd_rises.size():
		var rh: float = odd_rises[k]
		var rd: float = 0.55 if (k % 2 == 0) else 0.28
		cur_y += rh
		_add_box(geo, Vector3(3.0, cur_y, rd), Vector3(7.5, cur_y * 0.5, cur_z + rd * 0.5), dark_steel)
		cur_z += rd
	_add_box(geo, Vector3(3.0, cur_y, 2.4), Vector3(7.5, cur_y * 0.5, cur_z + 1.2), dark_steel)
	# Angled ricochet wall halfway down the uneven stairs.
	_add_box(geo, Vector3(0.25, 1.8, 2.2), Vector3(6.15, 2.3, 8.2), accent_mat, Vector3(0.0, 22.0, 0.0))
	_add_sign(geo, "BROKEN STAIRS", Vector3(7.5, cur_y + 2.0, cur_z + 0.5), Color(1.0, 0.65, 0.3))

	# ---------------- 2. Drop ledge with waist-height balcony railing ----------------
	_add_box(geo, Vector3(4.5, 2.5, 5.0), Vector3(-8.0, 1.25, 8.5), stair_mat)
	# True waist-height balcony railing (open gap beneath, solid rail at 0.92 m above platform!).
	_add_box(geo, Vector3(4.5, 0.12, 0.14), Vector3(-8.0, 2.5 + 0.92, 6.08), yellow_mat)
	_add_box(geo, Vector3(0.14, 0.92, 0.14), Vector3(-10.15, 2.5 + 0.46, 6.08), dark_steel)
	_add_box(geo, Vector3(0.14, 0.92, 0.14), Vector3(-5.85, 2.5 + 0.46, 6.08), dark_steel)
	_add_sign(geo, "BALCONY RAILING FLIP", Vector3(-8.0, 4.6, 6.2), Color(1.0, 0.85, 0.25))

	# Low tripping rails & waist barrier in arena.
	_add_box(geo, Vector3(3.6, 0.38, 0.24), Vector3(-4.5, 0.19, -0.5), accent_mat)
	_add_box(geo, Vector3(3.6, 0.90, 0.28), Vector3(-9.5, 0.45, 1.5), accent_mat)

	# Narrow elevated balance beam (x = -4.5, z = -10.5..-4.5, height 2.2 m, width 0.36 m!).
	_add_box(geo, Vector3(2.2, 2.2, 2.0), Vector3(-4.5, 1.1, -11.5), stair_mat)
	_add_box(geo, Vector3(2.2, 2.2, 2.0), Vector3(-4.5, 1.1, -4.5), stair_mat)
	_add_box(geo, Vector3(0.36, 0.22, 5.2), Vector3(-4.5, 2.11, -8.0), cyan_mat)
	_add_sign(geo, "BALANCE BEAM", Vector3(-4.5, 3.8, -8.0), Color(0.35, 0.95, 1.0))

	# ---------------- 3. GTA Car-Bumper / Battering-Ram Sled Lane (x = -16) ----------------
	# Lane curbs + markings.
	_add_box(geo, Vector3(4.2, 0.04, 24.0), Vector3(-16.0, 0.02, 0.0), dark_steel, Vector3.ZERO, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	_add_box(geo, Vector3(0.25, 0.45, 24.0), Vector3(-18.2, 0.225, 0.0), yellow_mat)
	_add_sign(geo, "GTA CAR BUMPER LANE [B]", Vector3(-16.0, 3.2, 1.0), Color(1.0, 0.85, 0.2))

	_bumper_body = AnimatableBody3D.new()
	_bumper_body.name = "CarBumperSled"
	_bumper_body.collision_layer = 1
	_bumper_body.collision_mask = 0
	_bumper_body.position = Vector3(-16.0, 0.45, -11.0)
	_bumper_prev_pos = _bumper_body.position
	# Low front bumper (hits shins/knees at y = 0.25..0.65 m).
	var b_cs := CollisionShape3D.new()
	var b_shape := BoxShape3D.new()
	b_shape.size = Vector3(2.4, 0.42, 0.85)
	b_cs.shape = b_shape
	b_cs.position = Vector3(0.0, 0.0, 0.85)
	_bumper_body.add_child(b_cs)
	var b_mi := MeshInstance3D.new()
	var b_bm := BoxMesh.new()
	b_bm.size = b_shape.size
	b_mi.mesh = b_bm
	b_mi.position = b_cs.position
	b_mi.material_override = yellow_mat
	_bumper_body.add_child(b_mi)
	# Sloped car hood + windshield wedge behind the bumper so victims flip up and over!
	var hood_cs := CollisionShape3D.new()
	var hood_shape := BoxShape3D.new()
	hood_shape.size = Vector3(2.3, 0.45, 1.8)
	hood_cs.shape = hood_shape
	hood_cs.position = Vector3(0.0, 0.35, -0.35)
	hood_cs.rotation_degrees = Vector3(-14.0, 0.0, 0.0)
	_bumper_body.add_child(hood_cs)
	var hood_mi := MeshInstance3D.new()
	var hood_bm := BoxMesh.new()
	hood_bm.size = hood_shape.size
	hood_mi.mesh = hood_bm
	hood_mi.position = hood_cs.position
	hood_mi.rotation_degrees = hood_cs.rotation_degrees
	hood_mi.material_override = red_mat
	_bumper_body.add_child(hood_mi)
	geo.add_child(_bumper_body)

	# ---------------- 4. Wipeout Spinning Sweeper Carousel (x = +14, z = -8) ----------------
	_add_cylinder(geo, 4.4, 0.6, Vector3(14.0, 0.3, -8.0), stair_mat)
	_add_cylinder(geo, 0.42, 2.2, Vector3(14.0, 1.1, -8.0), dark_steel)
	_add_sign(geo, "WIPEOUT SWEEPER [H]", Vector3(14.0, 3.6, -8.0), Color(1.0, 0.35, 0.55))

	_sweeper_pivot = Node3D.new()
	_sweeper_pivot.name = "SweeperPivot"
	_sweeper_pivot.position = Vector3(14.0, 0.6, -8.0)
	geo.add_child(_sweeper_pivot)

	# Low shin-sweeper boom (+X side, height 0.46 m above platform).
	_sweeper_low = _make_moving_beam("SweeperLow", Vector3(3.8, 0.24, 0.24), Vector3(2.1, 0.46, 0.0), yellow_mat)
	_sweeper_pivot.add_child(_sweeper_low)
	# High torso-knocker boom (-X side, height 1.24 m above platform).
	_sweeper_high = _make_moving_beam("SweeperHigh", Vector3(3.8, 0.30, 0.30), Vector3(-2.1, 1.24, 0.0), red_mat)
	_sweeper_pivot.add_child(_sweeper_high)

	# ---------------- 5. Swinging Wrecking-Ball Pendulum Alley (x = +15, z = +10) ----------------
	# Elevated catwalk bridge (y = 1.6 m, width 1.6 m, length 9 m along Z).
	_add_box(geo, Vector3(1.6, 0.35, 9.5), Vector3(15.0, 1.425, 10.0), stair_mat)
	_add_box(geo, Vector3(1.6, 1.4, 1.2), Vector3(15.0, 0.7, 5.8), dark_steel)
	_add_box(geo, Vector3(1.6, 1.4, 1.2), Vector3(15.0, 0.7, 14.2), dark_steel)
	# Overhead gantry arch.
	_add_box(geo, Vector3(0.35, 6.2, 0.35), Vector3(11.5, 3.1, 10.0), dark_steel)
	_add_box(geo, Vector3(0.35, 6.2, 0.35), Vector3(18.5, 3.1, 10.0), dark_steel)
	_add_box(geo, Vector3(7.4, 0.35, 0.35), Vector3(15.0, 6.1, 10.0), dark_steel)
	_add_sign(geo, "WRECKING BALL BRIDGE", Vector3(15.0, 7.0, 10.0), Color(1.0, 0.55, 0.2))

	_pendulum_pivot = Node3D.new()
	_pendulum_pivot.name = "PendulumPivot"
	_pendulum_pivot.position = Vector3(15.0, 6.0, 10.0)
	geo.add_child(_pendulum_pivot)

	_pendulum_ball = AnimatableBody3D.new()
	_pendulum_ball.name = "WreckingBall"
	_pendulum_ball.collision_layer = 1
	_pendulum_ball.collision_mask = 0
	_pendulum_ball.position = Vector3(0.0, -3.25, 0.0)
	var rod_mi := MeshInstance3D.new()
	var rod_cm := CylinderMesh.new()
	rod_cm.top_radius = 0.06
	rod_cm.bottom_radius = 0.06
	rod_cm.height = 3.25
	rod_mi.mesh = rod_cm
	rod_mi.position = Vector3(0.0, 1.625, 0.0)
	rod_mi.material_override = dark_steel
	_pendulum_ball.add_child(rod_mi)
	var pb_cs := CollisionShape3D.new()
	var pb_sp := SphereShape3D.new()
	pb_sp.radius = 0.55
	pb_cs.shape = pb_sp
	_pendulum_ball.add_child(pb_cs)
	var pb_mi := MeshInstance3D.new()
	var pb_sm := SphereMesh.new()
	pb_sm.radius = 0.55
	pb_sm.height = 1.1
	pb_mi.mesh = pb_sm
	pb_mi.material_override = red_mat
	_pendulum_ball.add_child(pb_mi)
	_pendulum_pivot.add_child(_pendulum_ball)

	# ---------------- 6. Giant Pachinko / Plinko Ragdoll Slide (x = -16, z = +15..+25) ----------------
	# Steep 35-deg slide descending from z = 24.8 (y = 7.25 m) down to z = 14.8 (y = 0.25 m).
	var slide_angle := 35.0
	var slide_len := 12.2
	var slide_center := Vector3(-16.0, 3.60, 19.8)
	var s_rad := deg_to_rad(slide_angle)
	var s_up := Vector3(0.0, cos(s_rad), -sin(s_rad))
	var s_down := Vector3(0.0, -sin(s_rad), -cos(s_rad))
	var slide_body := _add_box(geo, Vector3(6.4, 0.35, slide_len), slide_center, dark_steel, Vector3(-slide_angle, 0.0, 0.0))
	var slick := PhysicsMaterial.new()
	slick.friction = 0.08
	slick.bounce = 0.25
	slide_body.physics_material_override = slick
	# Side containment walls along the chute (perpendicular to the slide).
	_add_box(geo, Vector3(0.3, 1.5, slide_len), slide_center + Vector3(-3.3, 0.0, 0.0) + s_up * 0.75, neon_pink, Vector3(-slide_angle, 0.0, 0.0))
	_add_box(geo, Vector3(0.3, 1.5, slide_len), slide_center + Vector3(3.3, 0.0, 0.0) + s_up * 0.75, neon_pink, Vector3(-slide_angle, 0.0, 0.0))
	# Top launch deck flush with the top lip of the slide.
	_add_box(geo, Vector3(6.4, 7.25, 2.8), Vector3(-16.0, 3.625, 26.2), stair_mat)
	# Staggered Pachinko bumper pegs sticking perpendicular UP out of the slide!
	var peg_shape := CylinderShape3D.new()
	peg_shape.radius = 0.24
	peg_shape.height = 0.95
	var peg_mesh := CylinderMesh.new()
	peg_mesh.top_radius = 0.24
	peg_mesh.bottom_radius = 0.24
	peg_mesh.height = 0.95
	for row in 6:
		var along := -4.4 + float(row) * 1.65
		var cols := 3 if (row % 2 == 0) else 4
		for col in cols:
			var lat := (float(col) - float(cols - 1) * 0.5) * 1.45
			var peg_pos := slide_center + s_down * along + Vector3(lat, 0.0, 0.0) + s_up * 0.62
			var peg_mat := cyan_mat if ((row + col) % 2 == 0) else neon_pink
			_add_cylinder(geo, 0.24, 0.95, peg_pos, peg_mat, Vector3(-slide_angle, 0.0, 0.0), peg_shape, peg_mesh)
	_add_sign(geo, "GIANT PACHINKO SLIDE [P]", Vector3(-16.0, 9.2, 25.0), Color(1.0, 0.35, 0.75))

	# ---------------- 7. Blast Pad, Trampoline Catapult & Physics Crate Wall (x = +8) ----------------
	# Blast pad visual accent (preserved at exact x = 8, z = 1.5 for BlastNPC).
	_add_box(geo, Vector3(3.6, 0.04, 3.6), Vector3(8.0, 0.02, 1.5), accent_mat, Vector3.ZERO, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	# Bouncy Trampoline Launch Pad at (8, 0, -3.0).
	_add_box(geo, Vector3(2.8, 0.14, 2.8), _trampoline_pos + Vector3(0.0, 0.07, 0.0), green_mat, Vector3.ZERO, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	_add_sign(geo, "TRAMPOLINE PAD", _trampoline_pos + Vector3(0.0, 1.8, 0.0), Color(0.3, 1.0, 0.5))

	# Stacked RigidBody3D physics crate wall at (8.0, y, 4.2) behind BlastNPC!
	var crate_shape := BoxShape3D.new()
	crate_shape.size = Vector3(0.65, 0.65, 0.65)
	var crate_mesh := BoxMesh.new()
	crate_mesh.size = crate_shape.size
	for row in 3:
		for col in 4:
			var cr := RigidBody3D.new()
			cr.mass = 14.0
			cr.collision_layer = 1
			cr.collision_mask = 1 | RAGDOLL_BODY.LAYER
			var cpos := Vector3(8.0 + (float(col) - 1.5) * 0.72, 0.34 + float(row) * 0.68, 4.2)
			cr.position = cpos
			var ccs := CollisionShape3D.new()
			ccs.shape = crate_shape
			cr.add_child(ccs)
			var cmi := MeshInstance3D.new()
			cmi.mesh = crate_mesh
			cmi.material_override = crate_mat
			cr.add_child(cmi)
			geo.add_child(cr)
			_crates.append({"body": cr, "pos": cpos})


func _make_moving_beam(beam_name: String, size: Vector3, local_pos: Vector3, mat: Material) -> AnimatableBody3D:
	var ab := AnimatableBody3D.new()
	ab.name = beam_name
	ab.collision_layer = 1
	ab.collision_mask = 0
	ab.position = local_pos
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	cs.shape = box
	ab.add_child(cs)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	ab.add_child(mi)
	return ab


# ------------------------------------------------------------------ characters

func _spawn_characters() -> void:
	player = Player.new()
	player.name = "Player"
	player.position = Vector3(0.0, 0.0, -2.0)
	add_child(player)
	for path: String in PLAYER_COMPONENTS:
		if ResourceLoader.exists(path):
			var comp: Node = load(path).new()
			if comp.get("default_profile") != null:
				comp.default_profile = "Kinematic"
				comp.euphoria_enabled = euphoria_active
				player_rag = comp
			player.add_component(comp)
			if path.contains("traversal"):
				player.matcher.traversal = comp
	player.add_component(DEBUG_VIEW.new())
	player.camera_pitch = -0.22
	if player_rag != null and player_rag.body != null:
		_player_pelvis_idx = player_rag.body.names.find("pelvis")
		_player_hazard_bones = _cache_hazard_bones(player_rag)

	# Original 4 dedicated test NPCs (indices 0..3 preserved for automated visual takes!).
	_spawn_npc("StairNPC", Vector3(0.0, 4.35, 13.7), PI, [])
	_spawn_npc("ArenaNPC", Vector3(-4.5, 0.0, 3.2), PI, [Vector3(-4.5, 0.0, 3.2), Vector3(-4.5, 0.0, -3.2)])
	_spawn_npc("LedgeNPC", Vector3(-8.0, 2.52, 6.75), PI, [])
	_spawn_npc("BlastNPC", Vector3(8.0, 0.0, 1.5), PI, [])

	# Weird playground NPCs (indices 4..9).
	_spawn_npc("BumperNPC", Vector3(-16.0, 0.04, 1.0), PI, [Vector3(-16.0, 0.04, 3.0), Vector3(-16.0, 0.04, -1.5)])
	_spawn_npc("SweeperNPC", Vector3(14.0, 0.62, -5.6), PI, [])
	_spawn_npc("PendulumNPC", Vector3(15.0, 1.62, 7.5), 0.0, [Vector3(15.0, 1.62, 7.2), Vector3(15.0, 1.62, 12.8)])
	_spawn_npc("PachinkoNPC", Vector3(-16.0, 7.28, 25.4), PI, [])
	_spawn_npc("BeamNPC", Vector3(-4.5, 2.24, -10.8), 0.0, [Vector3(-4.5, 2.24, -11.0), Vector3(-4.5, 2.24, -5.0)])
	_spawn_npc("BrokenStairNPC", Vector3(7.5, 3.12, 11.4), PI, [])


func _spawn_npc(npc_name: String, at: Vector3, yaw: float, patrol_pts: Array) -> void:
	var p := Player.new()
	p.name = npc_name
	p.is_npc = true
	p.position = at
	add_child(p)
	p.character.yaw = yaw
	p.character.control_yaw = yaw
	p.matcher.visual_yaw = yaw

	var rag = null
	for path: String in NPC_COMPONENTS:
		if ResourceLoader.exists(path):
			var c: Node = load(path).new()
			if c.get("default_profile") != null:
				c.default_profile = "Kinematic"
				c.euphoria_enabled = euphoria_active
				rag = c
			p.add_component(c)

	var brain := NPC_PATROL.new()
	var pts: Array[Vector3] = []
	for v: Vector3 in patrol_pts:
		pts.append(v)
	brain.points = pts
	brain.patrol = not pts.is_empty()
	p.add_component(brain)

	npcs.append({
		"node": p,
		"rag": rag,
		"spawn_pos": at,
		"spawn_yaw": yaw,
		"pelvis_idx": rag.body.names.find("pelvis") if (rag != null and rag.body != null) else -1,
		"hazard_bones": _cache_hazard_bones(rag),
	})


static func _cache_hazard_bones(rag) -> Dictionary:
	var out := {}
	if rag != null and rag.body != null:
		for bn in ["thigh_l", "calf_l", "spine_03", "spine_04", "pelvis"]:
			out[bn] = rag.body.names.find(bn)
	return out


# ------------------------------------------------------------------ UI & debug

func _setup_demo_camera() -> void:
	_demo_cam = Camera3D.new()
	_demo_cam.name = "EuphoriaDemoCamera"
	_demo_cam.keep_aspect = Camera3D.KEEP_WIDTH
	_demo_cam.fov = 72.0
	_demo_cam.top_level = true
	_demo_cam.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(_demo_cam)
	_demo_cam.current = true
	_update_demo_camera(1.0 / 60.0)


func _build_ui_and_debug() -> void:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.no_depth_test = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.render_priority = 12
	_debug_inst.mesh = _debug_mesh
	_debug_inst.material_override = mat
	_debug_inst.top_level = true
	add_child(_debug_inst)

	var layer := CanvasLayer.new()
	add_child(layer)

	_hud_label = Label.new()
	_hud_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud_label.position = Vector2(20, 16)
	_hud_label.add_theme_font_size_override("font_size", 18)
	_hud_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_hud_label.add_theme_constant_override("outline_size", 5)
	layer.add_child(_hud_label)

	_status_label = Label.new()
	_status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_label.position = Vector2(20, 190)
	_status_label.add_theme_font_size_override("font_size", 20)
	_status_label.add_theme_color_override("font_color", Color(1.0, 0.9, 0.45))
	_status_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_status_label.add_theme_constant_override("outline_size", 5)
	layer.add_child(_status_label)

	_crosshair = ColorRect.new()
	_crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_crosshair.color = Color(1.0, 0.35, 0.3, 0.9)
	_crosshair.set_anchors_preset(Control.PRESET_CENTER)
	_crosshair.offset_left = -4
	_crosshair.offset_top = -4
	_crosshair.offset_right = 4
	_crosshair.offset_bottom = 4
	layer.add_child(_crosshair)

	_aim_label = Label.new()
	_aim_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_aim_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_aim_label.set_anchors_preset(Control.PRESET_CENTER)
	_aim_label.offset_left = -160
	_aim_label.offset_top = 14
	_aim_label.offset_right = 160
	_aim_label.offset_bottom = 40
	_aim_label.add_theme_font_size_override("font_size", 16)
	_aim_label.add_theme_color_override("font_color", Color(0.35, 1.0, 0.45))
	_aim_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_aim_label.add_theme_constant_override("outline_size", 4)
	_aim_label.visible = false
	layer.add_child(_aim_label)
	_refresh_hud()


func _refresh_hud() -> void:
	if _hud_label == null:
		return
	var p_name: String = POWER_LEVELS[power_idx]["name"]
	var mode_tag := "EUPHORIA" if euphoria_active else "VANILLA GASP"
	var slo_tag := "0.25x" if slow_mo else "1.0x"
	var cam_tag := "Free-Cam (WASD+Space/Ctrl)" if free_cam else "Elevated Shoulder"
	var haz_tag := "ON" if hazards_enabled else "PAUSED"
	_hud_label.text = (
		"[%s]  Power [1/2/3]: %s  Time [V]: %s  Cam [E]: %s  Hazards [H]: %s  Overlay [F2]: %s\n" % [mode_tag, p_name, slo_tag, cam_tag, haz_tag, "ON" if show_overlay else "OFF"]
		+ "LMB: Gunshot | RMB: Shove | G: Blast | C: Shoot Boulder | Tab: Next Zone (%s)\n" % ZONES[_zone_idx]["name"]
		+ "T: Stair Shove | B: Launch Car Bumper | P: Drop Pachinko | R/Shift+R: Player | F3: A/B | Backspace: Reset"
	)
	_status_label.text = _last_event


# ------------------------------------------------------------------ input

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and _mouse_was_captured and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_fire_gunshot()
			get_viewport().set_input_as_handled()
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			_fire_shove()
			get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and not event.is_echo():
		match event.physical_keycode:
			KEY_1:
				power_idx = 0
				_refresh_hud()
			KEY_2:
				power_idx = 1
				_refresh_hud()
			KEY_3:
				power_idx = 2
				_refresh_hud()
			KEY_G:
				_detonate_aim_explosion()
			KEY_T:
				_shove_stair_npc()
			KEY_B:
				_launch_bumper_sled()
			KEY_P:
				_drop_pachinko_npc()
			KEY_H:
				hazards_enabled = not hazards_enabled
				_last_event = "Moving Hazards %s" % ("ENABLED" if hazards_enabled else "PAUSED")
				_refresh_hud()
			KEY_C:
				_fire_boulder()
			KEY_TAB:
				_jump_next_zone()
				get_viewport().set_input_as_handled()
			KEY_V:
				slow_mo = not slow_mo
				Engine.time_scale = 0.25 if slow_mo else 1.0
				_refresh_hud()
			KEY_E:
				_toggle_free_cam()
			KEY_F2:
				show_overlay = not show_overlay
				_refresh_hud()
			KEY_F3:
				_toggle_euphoria_mode()
			KEY_BACKSPACE:
				_reset_npcs()
			KEY_R:
				if event.shift_pressed and player_rag != null:
					var fwd := player.character.forward()
					player_rag.apply_shove(fwd * float(POWER_LEVELS[power_idx]["shove"]))
					_last_event = "Player stagger shoved (%.0f kg m/s)" % POWER_LEVELS[power_idx]["shove"]
					_refresh_hud()
					get_viewport().set_input_as_handled()


func _toggle_free_cam() -> void:
	free_cam = not free_cam
	if free_cam:
		player.scripted_input = Vector2.ZERO
		if _demo_cam != null:
			_demo_cam.global_position += Vector3.UP * 0.6
		_last_event = "Free-Cam enabled: WASD fly, Space/Ctrl up/down, Shift boost."
	else:
		player.scripted_input = null
		_cam_pivot = Vector3.INF
		_last_event = "Elevated Shoulder camera restored."
	_refresh_hud()


func _aim_ray() -> Array:
	var cam := _demo_cam if _demo_cam != null else player.camera
	var center := get_viewport().get_visible_rect().size * 0.5
	var origin := cam.project_ray_origin(center)
	var dir := cam.project_ray_normal(center)
	return [origin, dir]


func _player_body_excludes() -> Array[RID]:
	var ex: Array[RID] = [player.character.get_rid()]
	if player_rag != null and player_rag.body != null:
		for b: PhysicalBone3D in player_rag.body.bodies:
			ex.append(b.get_rid())
	return ex


func _all_capsule_excludes() -> Array[RID]:
	var ex := _player_body_excludes()
	for entry in npcs:
		var n: Player = entry["node"]
		if is_instance_valid(n) and n.character != null:
			ex.append(n.character.get_rid())
	return ex


static func _closest_seg_param(ray_origin: Vector3, ray_dir: Vector3, seg_center: Vector3, seg_axis: Vector3, half_len: float) -> float:
	var w0 := ray_origin - seg_center
	var b := ray_dir.dot(seg_axis)
	var denom := 1.0 - b * b
	if denom <= 1e-6:
		return 0.0
	var s := (seg_axis.dot(w0) - b * ray_dir.dot(w0)) / denom
	return clampf(s, -half_len, half_len)


## Two-stage raycast: world geometry first (excluding character capsules), then NPC PhysicalBone3Ds,
## with broadphase capsule rejection + per-bone pick_radius fallback for Kinematic NPCs and thin limbs.
func _raycast_target(origin: Vector3, dir: Vector3, max_dist := 60.0) -> Dictionary:
	var dn := dir.normalized()
	var space := get_world_3d().direct_space_state
	if _world_ray_q == null:
		_world_ray_q = PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.ZERO, 1, _capsule_excludes)
		_bone_ray_q = PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.ZERO, RAGDOLL_BODY.LAYER, _player_excludes)
	_world_ray_q.from = origin
	_world_ray_q.to = origin + dn * max_dist
	var world_hit := space.intersect_ray(_world_ray_q)
	var world_dist := origin.distance_to(world_hit["position"]) if world_hit else max_dist
	var world_pos: Vector3 = world_hit["position"] if world_hit else (origin + dn * max_dist)

	_bone_ray_q.from = origin
	_bone_ray_q.to = origin + dn * world_dist
	var bone_hit := space.intersect_ray(_bone_ray_q)
	var bone_hit_dist := INF
	var bone_hit_res := {}
	if bone_hit:
		var col: Object = bone_hit["collider"]
		for entry in npcs:
			var rag = entry["rag"]
			var idx: int = rag.body.bone_index_of_collider(col)
			if idx >= 0:
				bone_hit_dist = origin.distance_to(bone_hit["position"])
				bone_hit_res = {
					"hit_npc": true,
					"hit_world": false,
					"entry": entry,
					"bone_idx": idx,
					"bone_name": rag.body.names[idx],
					"pos": bone_hit["position"],
				}
				break

	var search_limit := minf(world_dist, bone_hit_dist)
	var best_hit_t := bone_hit_dist
	var best_entry := {}
	var best_idx := -1
	var best_pos := Vector3.ZERO
	var has_bone_hit := not bone_hit_res.is_empty()

	for entry in npcs:
		var rag = entry["rag"]
		if rag == null or rag.body == null:
			continue
		var b = rag.body
		if has_bone_hit and b.simulating:
			continue
		var bp_proj: float
		var bp_dist: float
		if not b.simulating:
			var cpos: Vector3 = (entry["node"] as Player).character.global_position
			var seg_s := _closest_seg_param(origin, dn, cpos + Vector3.UP * 0.875, Vector3.UP, 0.875)
			var seg_pt := cpos + Vector3.UP * (0.875 + seg_s)
			bp_proj = clampf((seg_pt - origin).dot(dn), 0.0, search_limit)
			bp_dist = seg_pt.distance_to(origin + dn * bp_proj)
			if bp_dist > 0.55 or (bp_proj - 0.55) > best_hit_t:
				continue
		else:
			var com: Vector3 = b.center_of_mass()
			bp_proj = clampf((com - origin).dot(dn), 0.0, search_limit)
			bp_dist = com.distance_to(origin + dn * bp_proj)
			if bp_dist > 1.25 or (bp_proj - 1.25) > best_hit_t:
				continue

		var sk: Skeleton3D = rag.skeleton
		var xf: Transform3D = sk.global_transform
		for i in b.bodies.size():
			var bxf: Transform3D = b.body_transform(i) if b.simulating else (xf * sk.get_bone_global_pose(b.bone_ids[i]) * b.bodies[i].body_offset)
			var hl: float = b.pick_half_len[i]
			var b_pt := bxf.origin
			if hl > 1e-4:
				var axis := bxf.basis.y.normalized()
				var seg_s := _closest_seg_param(origin, dn, bxf.origin, axis, hl)
				b_pt = bxf.origin + axis * seg_s
			var proj := (b_pt - origin).dot(dn)
			if proj < 0.0 or proj > search_limit:
				continue
			var on_ray := origin + dn * proj
			var d := b_pt.distance_to(on_ray)
			var pr: float = b.pick_radius[i]
			if d <= pr:
				var hit_t := proj - sqrt(maxf(0.0, pr * pr - d * d))
				if hit_t < best_hit_t:
					best_hit_t = hit_t
					best_entry = entry
					best_idx = i
					best_pos = origin + dn * maxf(0.0, hit_t)
	if best_idx >= 0:
		return {
			"hit_npc": true,
			"hit_world": false,
			"entry": best_entry,
			"bone_idx": best_idx,
			"bone_name": best_entry["rag"].body.names[best_idx],
			"pos": best_pos,
		}
	if has_bone_hit:
		return bone_hit_res
	return {"hit_npc": false, "hit_world": not world_hit.is_empty(), "pos": world_pos}


func _fire_gunshot() -> void:
	var ray := _aim_ray()
	var origin: Vector3 = ray[0]
	var dir: Vector3 = ray[1]
	var res_ray := _raycast_target(origin, dir, 60.0)
	var cam := _demo_cam if _demo_cam != null else player.camera
	var muzzle := cam.global_position + cam.global_basis * Vector3(0.22, -0.18, -0.45)
	var pos: Vector3 = res_ray["pos"]
	_tracers.append({"a": muzzle, "b": pos, "ttl": 0.16})
	if res_ray["hit_npc"]:
		var entry: Dictionary = res_ray["entry"]
		var rag = entry["rag"]
		var idx: int = res_ray["bone_idx"]
		var mag: float = POWER_LEVELS[power_idx]["shot"]
		var res: Dictionary = rag.apply_shot(idx, pos, dir * mag)
		_spawn_marker(pos, Color(1.0, 0.2, 0.15), 0.06, 0.7)
		_last_event = "Hit %s -> %s (%s, %.0f kg m/s)" % [entry["node"].name, res.get("bone", res_ray["bone_name"]), res.get("action", "?"), mag]
	elif res_ray["hit_world"]:
		_spawn_marker(pos, Color(0.8, 0.8, 0.8), 0.04, 0.4)
		_last_event = "Shot hit world geometry."
	else:
		_last_event = "Shot missed."
	_refresh_hud()


func _fire_shove() -> void:
	var ray := _aim_ray()
	var origin: Vector3 = ray[0]
	var dir: Vector3 = ray[1]
	var res_ray := _raycast_target(origin, dir, 40.0)
	if not res_ray["hit_npc"]:
		return
	var entry: Dictionary = res_ray["entry"]
	var pos: Vector3 = res_ray["pos"]
	var mag: float = POWER_LEVELS[power_idx]["shove"]
	entry["rag"].apply_shove(Vector3(dir.x, 0.08, dir.z).normalized() * mag, pos)
	_spawn_marker(pos, Color(0.25, 0.75, 1.0), 0.09, 0.55)
	_last_event = "Shoved %s (%.0f kg m/s)" % [entry["node"].name, mag]
	_refresh_hud()


func _detonate_aim_explosion() -> void:
	var ray := _aim_ray()
	var origin: Vector3 = ray[0]
	var dir: Vector3 = ray[1]
	var res_ray := _raycast_target(origin, dir, 60.0)
	var pos: Vector3 = res_ray["pos"] if (res_ray["hit_npc"] or res_ray["hit_world"]) else (origin + dir * 8.0)
	_spawn_marker(pos, Color(1.0, 0.55, 0.1), 0.25, 0.45, 7.5)
	for entry in npcs:
		entry["rag"].apply_explosion(pos, 240.0, 6.5)
	_last_event = "Detonated blast (240 kg m/s, r=6.5 m)"
	_refresh_hud()


func _shove_stair_npc() -> void:
	if npcs.is_empty():
		return
	var stair: Dictionary = npcs[0]
	var rag = stair["rag"]
	var p: Vector3 = stair["spawn_pos"]
	rag.reset_state()
	stair["node"].teleport(p + Vector3.UP * 0.86, PI)
	await get_tree().physics_frame
	rag.apply_shove(Vector3(0.0, 15.0, -145.0))
	_last_event = "Shoved StairNPC down the staircase!"
	_refresh_hud()


func _toggle_euphoria_mode() -> void:
	euphoria_active = not euphoria_active
	if player_rag != null:
		player_rag.set_euphoria_enabled(euphoria_active)
	for entry in npcs:
		entry["rag"].set_euphoria_enabled(euphoria_active)
	_last_event = "Switched mode to %s" % ("EUPHORIA" if euphoria_active else "VANILLA GASP")
	_refresh_hud()


func _reset_npcs() -> void:
	for entry in npcs:
		var n: Player = entry["node"]
		var rag = entry["rag"]
		rag.reset_state()
		n.teleport((entry["spawn_pos"] as Vector3) + Vector3.UP * 0.86, entry["spawn_yaw"])
	for c in _crates:
		var rb: RigidBody3D = c["body"]
		rb.linear_velocity = Vector3.ZERO
		rb.angular_velocity = Vector3.ZERO
		rb.global_transform = Transform3D(Basis.IDENTITY, c["pos"])
	for b in _boulders:
		if is_instance_valid(b):
			b.queue_free()
	_boulders.clear()
	_bumper_active = false
	_bumper_phase = 0.0
	if _bumper_body != null:
		_bumper_body.position = Vector3(-16.0, 0.45, -11.0)
		_bumper_prev_pos = _bumper_body.position
	_hazard_cooldowns.clear()
	_last_event = "Reset all NPCs, crates, and contraptions."
	_refresh_hud()


func _launch_bumper_sled() -> void:
	if npcs.size() > 4:
		var b_entry: Dictionary = npcs[4]
		b_entry["rag"].reset_state()
		(b_entry["node"] as Player).teleport((b_entry["spawn_pos"] as Vector3) + Vector3.UP * 0.86, PI)
	_bumper_phase = 0.0
	_bumper_active = true
	if _bumper_body != null:
		_bumper_body.position = Vector3(-16.0, 0.45, -11.0)
		_bumper_prev_pos = _bumper_body.position
	_last_event = "Car Bumper Sled launched at BumperNPC!"
	_refresh_hud()


func _drop_pachinko_npc() -> void:
	if npcs.size() <= 7:
		return
	var pe: Dictionary = npcs[7]
	var rag = pe["rag"]
	var p: Vector3 = pe["spawn_pos"]
	rag.reset_state()
	(pe["node"] as Player).teleport(p + Vector3.UP * 0.86, PI)
	await get_tree().physics_frame
	rag.apply_shove(Vector3(randf_range(-22.0, 22.0), 12.0, -135.0))
	_last_event = "Dropped PachinkoNPC down the Plinko slide!"
	_refresh_hud()


func _fire_boulder() -> void:
	var ray := _aim_ray()
	var origin: Vector3 = ray[0]
	var dir: Vector3 = ray[1]
	if _boulder_shape == null:
		_boulder_shape = SphereShape3D.new()
		_boulder_shape.radius = 0.42
		_boulder_mesh = SphereMesh.new()
		_boulder_mesh.radius = 0.42
		_boulder_mesh.height = 0.84
		_boulder_mat = _make_mat(Color(0.95, 0.42, 0.12), 0.45)
	var rb := RigidBody3D.new()
	rb.mass = 45.0
	rb.collision_layer = 1
	rb.collision_mask = 1 | RAGDOLL_BODY.LAYER
	rb.position = origin + dir * 1.4
	var cs := CollisionShape3D.new()
	cs.shape = _boulder_shape
	rb.add_child(cs)
	var mi := MeshInstance3D.new()
	mi.mesh = _boulder_mesh
	mi.material_override = _boulder_mat
	rb.add_child(mi)
	add_child(rb)
	rb.linear_velocity = dir * 18.0 + Vector3.UP * 1.8
	_boulders.append(rb)
	if _boulders.size() > 8:
		var old: RigidBody3D = _boulders.pop_front()
		if is_instance_valid(old):
			old.queue_free()
	_last_event = "Fired 45 kg physics boulder!"
	_refresh_hud()


func _jump_next_zone() -> void:
	_zone_idx = (_zone_idx + 1) % ZONES.size()
	var z: Dictionary = ZONES[_zone_idx]
	var pos: Vector3 = z["pos"]
	var yaw: float = z["yaw"]
	if free_cam and _demo_cam != null:
		_demo_cam.global_position = pos + Vector3.UP * 3.0
		player.camera_yaw = yaw
		player.camera_pitch = -0.22
	else:
		if player_rag != null and player_rag.is_ragdoll():
			player_rag.reset_state()
		player.teleport(pos + Vector3.UP * 0.86, yaw)
		player.camera_yaw = yaw
		player.camera_pitch = -0.22
		_cam_pivot = Vector3.INF
	_last_event = "Zone %d/%d: %s" % [_zone_idx + 1, ZONES.size(), z["name"]]
	_refresh_hud()


func _physics_process(dt: float) -> void:
	for k in _hazard_cooldowns.keys():
		_hazard_cooldowns[k] = maxf(0.0, float(_hazard_cooldowns[k]) - dt)
		if float(_hazard_cooldowns[k]) <= 0.0:
			_hazard_cooldowns.erase(k)

	for i in npcs.size():
		var entry: Dictionary = npcs[i]
		var rag = entry["rag"]
		if rag != null and rag.body != null and rag.body.simulating and int(entry["pelvis_idx"]) >= 0:
			_npc_pos[i] = rag.body.bone_world(int(entry["pelvis_idx"])).origin
		else:
			_npc_pos[i] = (entry["node"] as Player).character.global_position + Vector3.UP * 0.85
	if player != null:
		if player_rag != null and player_rag.body != null and player_rag.body.simulating and _player_pelvis_idx >= 0:
			_player_pos = player_rag.body.bone_world(_player_pelvis_idx).origin
		else:
			_player_pos = player.character.global_position + Vector3.UP * 0.85

	if hazards_enabled:
		_hazard_time += dt
		_step_sweeper(dt)
		_step_pendulum(dt)
	_step_bumper(dt)
	_step_trampoline_and_boulders()


func _step_bumper(dt: float) -> void:
	if _bumper_body == null:
		return
	if _bumper_active or hazards_enabled:
		_bumper_phase += dt
		var cycle := fmod(_bumper_phase, 4.6)
		var z := -11.0
		if cycle < 2.2:
			# Accelerate down lane (-11 -> +10 at ~9.5 m/s peak!).
			var u := cycle / 2.2
			z = lerpf(-11.0, 10.5, u * u * (1.8 - 0.8 * u))
		elif cycle < 3.4:
			# Reverse slowly back to start.
			var u := (cycle - 2.2) / 1.2
			z = lerpf(10.5, -11.0, u)
		else:
			z = -11.0
			if _bumper_active and not hazards_enabled:
				_bumper_active = false
		_bumper_body.position = Vector3(-16.0, 0.45, z)

	var vel := (_bumper_body.position - _bumper_prev_pos) / maxf(dt, 1e-4)
	_bumper_prev_pos = _bumper_body.position
	if vel.z > 2.5:
		var front_pos := _bumper_body.global_position + Vector3(0.0, 0.0, 1.0)
		_check_hazard_hit(front_pos, Vector3(1.35, 0.55, 0.85), Vector3(0.0, 3.2, vel.z) * 18.0, "thigh_l")


func _step_sweeper(_dt: float) -> void:
	if _sweeper_pivot == null:
		return
	var omega := 1.45
	_sweeper_pivot.rotation.y = _hazard_time * omega
	var center := _sweeper_pivot.global_position
	# Check NPCs & Player along both rotating booms (sample 3 points per boom).
	for side in 2:
		var is_low := side == 0
		var beam: AnimatableBody3D = _sweeper_low if is_low else _sweeper_high
		var b_axis := (beam.global_position - center)
		b_axis.y = 0.0
		if b_axis.length_squared() < 1e-4:
			continue
		var radial := b_axis.normalized()
		var tangent := Vector3.UP.cross(radial).normalized()
		for r: float in [1.4, 2.7, 3.6]:
			var pt: Vector3 = Vector3(center.x, beam.global_position.y, center.z) + radial * r
			var imp: Vector3 = (tangent * (omega * r) + Vector3.UP * (1.5 if is_low else 0.4)) * (28.0 if is_low else 24.0)
			_check_hazard_hit(pt, Vector3(0.65, 0.45, 0.65), imp, "calf_l" if is_low else "spine_03")


func _step_pendulum(dt: float) -> void:
	if _pendulum_pivot == null or _pendulum_ball == null:
		return
	var ang := sin(_hazard_time * 1.9) * 0.92
	_pendulum_pivot.rotation.z = ang
	var ball_pos := _pendulum_ball.global_position
	if _pendulum_prev_pos == Vector3.ZERO:
		_pendulum_prev_pos = ball_pos
	var vel := (ball_pos - _pendulum_prev_pos) / maxf(dt, 1e-4)
	_pendulum_prev_pos = ball_pos
	if vel.length() > 1.8:
		_check_hazard_hit(ball_pos, Vector3(0.75, 0.75, 0.75), (vel + Vector3.UP * 1.4) * 24.0, "spine_04")


func _step_trampoline_and_boulders() -> void:
	# Trampoline launch pad checks both player and NPCs!
	for i in npcs.size():
		if _hazard_cooldowns.has(i):
			continue
		var entry: Dictionary = npcs[i]
		var n: Player = entry["node"]
		var rag = entry["rag"]
		var p: Vector3 = _npc_pos[i]
		if absf(p.x - _trampoline_pos.x) < 1.35 and absf(p.z - _trampoline_pos.z) < 1.35 and p.y < 1.35:
			_hazard_cooldowns[i] = 1.1
			rag.apply_shove(Vector3(0.0, 220.0, 145.0), p)
			_spawn_marker(_trampoline_pos + Vector3.UP * 0.3, Color(0.25, 1.0, 0.45), 0.3, 0.45, 4.0)
			_last_event = "Trampoline launched %s toward the crate wall!" % n.name
			_refresh_hud()

	# Check player on trampoline too!
	if player != null and player_rag != null and not _hazard_cooldowns.has(-1):
		var pp: Vector3 = _player_pos
		if absf(pp.x - _trampoline_pos.x) < 1.35 and absf(pp.z - _trampoline_pos.z) < 1.35 and pp.y < 1.35:
			_hazard_cooldowns[-1] = 1.2
			player_rag.apply_shove(Vector3(0.0, 225.0, 150.0), pp)
			_spawn_marker(_trampoline_pos + Vector3.UP * 0.3, Color(0.25, 1.0, 0.45), 0.3, 0.45, 4.0)

	# Heavy rolling boulders trigger ragdoll impacts on NPCs they strike.
	for b in _boulders:
		if not is_instance_valid(b) or b.linear_velocity.length() < 2.2:
			continue
		_check_hazard_hit(b.global_position, Vector3(0.68, 0.68, 0.68), b.linear_velocity * 14.0, "pelvis")


func _check_hazard_hit(hit_center: Vector3, half_extents: Vector3, impulse: Vector3, prefer_bone: String) -> void:
	for i in npcs.size():
		if _hazard_cooldowns.has(i):
			continue
		var entry: Dictionary = npcs[i]
		var rag = entry["rag"]
		if rag == null or rag.body == null:
			continue
		var target_p: Vector3 = _npc_pos[i]
		var d := target_p - hit_center
		if absf(d.x) <= half_extents.x and absf(d.y) <= (half_extents.y + 0.72) and absf(d.z) <= half_extents.z:
			_hazard_cooldowns[i] = 0.55
			var hbones: Dictionary = entry["hazard_bones"]
			var b_idx: int = hbones[prefer_bone] if hbones.has(prefer_bone) else rag.body.names.find(prefer_bone)
			if b_idx >= 0 and prefer_bone != "pelvis":
				rag.apply_shot(b_idx, hit_center, impulse)
			else:
				rag.apply_shove(impulse, hit_center)
	# Check player against moving hazards too!
	if player != null and player_rag != null and player_rag.body != null and not _hazard_cooldowns.has(-2):
		var dp := _player_pos - hit_center
		if absf(dp.x) <= half_extents.x and absf(dp.y) <= (half_extents.y + 0.72) and absf(dp.z) <= half_extents.z:
			_hazard_cooldowns[-2] = 0.65
			var pb_idx: int = _player_hazard_bones[prefer_bone] if _player_hazard_bones.has(prefer_bone) else player_rag.body.names.find(prefer_bone)
			if pb_idx >= 0 and prefer_bone != "pelvis":
				player_rag.apply_shot(pb_idx, hit_center, impulse)
			else:
				player_rag.apply_shove(impulse, hit_center)
			_spawn_marker(hit_center, Color(1.0, 0.65, 0.15), 0.14, 0.35)


# ------------------------------------------------------------------ frame & debug draw

func _spawn_marker(pos: Vector3, color: Color, radius: float, ttl: float, expand := 0.0) -> void:
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = radius
	sm.height = radius * 2.0
	mi.mesh = sm
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mi.material_override = mat
	mi.position = pos
	add_child(mi)
	_markers.append({"node": mi, "ttl": ttl, "max_ttl": ttl, "expand": expand})


func _process(dt: float) -> void:
	_update_demo_camera(dt)
	var captured := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	if _crosshair != null:
		_crosshair.visible = captured
		if captured and _demo_cam != null:
			_aim_hover_accum += dt / maxf(Engine.time_scale, 0.05)
			if _aim_hover_accum >= 0.05:
				_aim_hover_accum = 0.0
				var ray := _aim_ray()
				var aim := _raycast_target(ray[0], ray[1], 60.0)
				if aim["hit_npc"]:
					_crosshair.color = Color(0.25, 1.0, 0.35, 0.95)
					if _aim_label != null:
						_aim_label.text = "%s : %s" % [aim["entry"]["node"].name, aim["bone_name"]]
						_aim_label.visible = true
				else:
					_crosshair.color = Color(1.0, 0.35, 0.3, 0.9)
					if _aim_label != null:
						_aim_label.visible = false
		elif _aim_label != null:
			_aim_label.visible = false
			_aim_hover_accum = 0.05

	for i in range(_tracers.size() - 1, -1, -1):
		_tracers[i]["ttl"] -= dt
		if _tracers[i]["ttl"] <= 0.0:
			_tracers.remove_at(i)

	for i in range(_markers.size() - 1, -1, -1):
		var m := _markers[i]
		m["ttl"] -= dt
		if m["ttl"] <= 0.0:
			(m["node"] as Node).queue_free()
			_markers.remove_at(i)
		else:
			var frac: float = m["ttl"] / m["max_ttl"]
			var mi: MeshInstance3D = m["node"]
			if m["expand"] > 0.0:
				var s := 1.0 + (1.0 - frac) * float(m["expand"])
				mi.scale = Vector3.ONE * s
			(mi.material_override as StandardMaterial3D).albedo_color.a = frac * 0.85

	_draw_debug_overlay()
	_mouse_was_captured = captured


func _update_demo_camera(dt: float) -> void:
	if _demo_cam == null or player == null:
		return
	var real_dt := dt / maxf(Engine.time_scale, 0.05)
	var rot := Basis(Vector3.UP, player.camera_yaw) * Basis(Vector3.RIGHT, clampf(player.camera_pitch, -1.15, 0.75))
	if free_cam:
		_demo_cam.global_basis = rot
		var move := Vector3.ZERO
		if Input.is_action_pressed("move_forward"):
			move -= _demo_cam.global_basis.z
		if Input.is_action_pressed("move_back"):
			move += _demo_cam.global_basis.z
		if Input.is_action_pressed("move_left"):
			move -= _demo_cam.global_basis.x
		if Input.is_action_pressed("move_right"):
			move += _demo_cam.global_basis.x
		if Input.is_action_pressed("jump"):
			move += Vector3.UP
		if Input.is_action_pressed("crouch") or Input.is_key_pressed(KEY_CTRL):
			move -= Vector3.UP
		if move.length_squared() > 1e-4:
			var spd := 18.0 if Input.is_action_pressed("sprint") else 7.5
			_demo_cam.global_position += move.normalized() * spd * real_dt
		return

	var target := player.character.get_global_transform_interpolated().origin + Vector3.UP * 1.68
	if player_rag != null and player_rag.is_ragdoll() and _player_pelvis_idx >= 0:
		var pelvis: Vector3 = player_rag.body.bone_world(_player_pelvis_idx).origin
		target = Vector3(pelvis.x, target.y, pelvis.z)
	if _cam_pivot == Vector3.INF:
		_cam_pivot = target
	var axz := 1.0 - pow(0.5, real_dt / 0.04)
	var ay := 1.0 - pow(0.5, real_dt / 0.12)
	_cam_pivot = Vector3(lerpf(_cam_pivot.x, target.x, axz), lerpf(_cam_pivot.y, target.y, ay), lerpf(_cam_pivot.z, target.z, axz))

	var zoom := clampf(player.camera_back / 5.5, 0.4, 2.0)
	var want := _cam_pivot + rot * Vector3(0.85, 0.62, 3.2 * zoom)
	if _demo_cam_query == null:
		_demo_cam_query = PhysicsShapeQueryParameters3D.new()
		var ball := SphereShape3D.new()
		ball.radius = 0.15
		_demo_cam_query.shape = ball
		_demo_cam_query.collision_mask = 1
		_demo_cam_query.exclude = _capsule_excludes
	_demo_cam_query.transform = Transform3D(Basis.IDENTITY, _cam_pivot)
	_demo_cam_query.motion = want - _cam_pivot
	var hit := get_world_3d().direct_space_state.cast_motion(_demo_cam_query)
	_demo_cam.global_position = _cam_pivot + (want - _cam_pivot) * minf(hit[0], 1.0)
	_demo_cam.global_basis = rot


func _draw_debug_overlay() -> void:
	_debug_mesh.clear_surfaces()
	var states: Array[Dictionary] = []
	if show_overlay:
		if player_rag != null and player_rag.mode != RAGDOLL.Mode.OFF:
			states.append(player_rag.get_debug_state())
		for entry in npcs:
			var rag = entry["rag"]
			if rag != null and rag.mode != RAGDOLL.Mode.OFF:
				states.append(rag.get_debug_state())
	if states.is_empty() and _tracers.is_empty():
		return

	_debug_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for tr in _tracers:
		_draw_line(tr["a"], tr["b"], Color(1.0, 0.92, 0.45))
	for st in states:
		var com: Vector3 = st["com"]
		_draw_cross(com, 0.14, Color.YELLOW)
		if st.has("capture_point") and st["mode"] == "STAGGER":
			var cp: Vector3 = st["capture_point"]
			_draw_cross(cp + Vector3.UP * 0.03, 0.12, Color.CYAN)
			_draw_line(com, cp, Color(0.2, 0.9, 1.0))
		if st.has("foot_targets") and st["mode"] == "STAGGER":
			for ft: Vector3 in st["foot_targets"]:
				_draw_cross(ft, 0.09, Color.GREEN)
		if st.has("hand_targets"):
			for ht: Vector3 in st["hand_targets"]:
				if ht != Vector3.ZERO:
					_draw_cross(ht, 0.08, Color(1.0, 0.5, 0.1))
		if st.has("wound") and (st["wound"] as Vector3).is_finite():
			_draw_cross(st["wound"], 0.10, Color.RED)
	_debug_mesh.surface_end()


func _draw_line(a: Vector3, b: Vector3, c: Color) -> void:
	_debug_mesh.surface_set_color(c)
	_debug_mesh.surface_add_vertex(a)
	_debug_mesh.surface_set_color(c)
	_debug_mesh.surface_add_vertex(b)


func _draw_cross(p: Vector3, r: float, c: Color) -> void:
	_draw_line(p - Vector3(r, 0, 0), p + Vector3(r, 0, 0), c)
	_draw_line(p - Vector3(0, r, 0), p + Vector3(0, r, 0), c)
	_draw_line(p - Vector3(0, 0, r), p + Vector3(0, 0, r), c)
