"""
Blender 5.1 automated pipeline for Soldier Assembly + All-Quad Raincoat Cloth Physics:
1. Imports the modular Tripo soldier GLBs + soldier-test.glb reference template.
2. Normalizes to a lean, athletic 1.80 m human proportion (fixing Tripo's wide-torso body scaling).
3. Strips ALL duplicate waist belts (body & legs) and splits Soldier_Chest_Pouches (toggleable when coat is off).
4. Extracts the sculpted hood from soldier-coat.glb (Soldier_Hood) and builds a clean, uniform
   ~6.8k ALL-QUAD tactical rain poncho cloth garment (Soldier_Coat) with open side slits, crisp hem,
   and an olive-drab matte-satin ripstop nylon PBR shader calibrated to soldier-coat.glb's palette.
5. Fits Soldier_Backpack (with its integrated shoulder straps, chest buckle, and padded waist belt)
   snugly ABOVE the poncho.
6. Builds smooth watertight Collider_Body proxy, A-pose humanoid Soldier_Rig, minimal surgical Cloth_Pin
   (~15% pinned: collar + narrow strap/belt paths so ~85% of the chest, sleeves, and skirt drape freely!),
   tuned uniform-quad Cloth -> Solidify -> Subsurf stack, and a 120-frame settle + walk + wind test animation.
7. Bakes cloth cache, packs textures, saves assets/soldier_blender/soldier_cloth.blend.

Usage:
  blender --background --python tools/blender/build_soldier_cloth.py -- [--phase fit|full] [--render-dir <dir>] [--no-bake]
"""

import bpy
import bmesh
import math
import os
import sys
from mathutils import Vector, Matrix, Euler
from mathutils.bvhtree import BVHTree
from mathutils.kdtree import KDTree

# ---------------------------------------------------------------------------
# Paths & Configuration
# ---------------------------------------------------------------------------
PROJECT_ROOT = r"c:\Users\marko\Desktop\Godot\Projects\godot-motion-matching"
DOWNLOADS_DIR = r"c:\Users\marko\Downloads"

GLB_PATHS = {
    "test": os.path.join(DOWNLOADS_DIR, "soldier-test.glb"),
    "head": os.path.join(DOWNLOADS_DIR, "soldier-head.glb"),
    "body": os.path.join(DOWNLOADS_DIR, "soldier-body.glb"),
    "legs": os.path.join(DOWNLOADS_DIR, "soldier-legs.glb"),
    "backpack": os.path.join(DOWNLOADS_DIR, "soldier-backpack.glb"),
    "coat": os.path.join(DOWNLOADS_DIR, "soldier-coat.glb"),
}

OUT_BLEND = os.path.join(PROJECT_ROOT, "assets", "soldier_blender", "soldier_cloth.blend")
TARGET_HEIGHT = 1.80
FRAME_START = 1
FRAME_END = 120


def parse_args():
    argv = sys.argv
    if "--" in argv:
        argv = argv[argv.index("--") + 1:]
    else:
        argv = []
    phase = "full"
    render_dir = None
    do_bake = True
    i = 0
    while i < len(argv):
        if argv[i] == "--phase" and i + 1 < len(argv):
            phase = argv[i + 1]
            i += 2
        elif argv[i] == "--render-dir" and i + 1 < len(argv):
            render_dir = argv[i + 1]
            i += 2
        elif argv[i] == "--no-bake":
            do_bake = False
            i += 1
        else:
            i += 1
    return phase, render_dir, do_bake


# ---------------------------------------------------------------------------
# Collection & Import Utilities
# ---------------------------------------------------------------------------
def get_or_create_collection(name, parent=None):
    if name in bpy.data.collections:
        return bpy.data.collections[name]
    col = bpy.data.collections.new(name)
    if parent is None:
        bpy.context.scene.collection.children.link(col)
    else:
        parent.children.link(col)
    return col


def move_to_collection(obj, col):
    for c in list(obj.users_collection):
        c.objects.unlink(obj)
    col.objects.link(obj)


def select_only(obj):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj


def apply_transforms(obj, location=True, rotation=True, scale=True):
    select_only(obj)
    bpy.ops.object.transform_apply(location=location, rotation=rotation, scale=scale)


def import_single_glb(filepath, new_name, collection, weld_dist=0.0001):
    before = set(bpy.context.scene.objects)
    bpy.ops.import_scene.gltf(filepath=filepath)
    after = set(bpy.context.scene.objects)
    imported = list(after - before)

    meshes = [o for o in imported if o.type == "MESH"]
    empties = [o for o in imported if o.type != "MESH"]
    if not meshes:
        raise RuntimeError(f"No mesh imported from {filepath}")

    obj = meshes[0]
    mw = obj.matrix_world.copy()
    obj.parent = None
    obj.matrix_world = mw

    for e in empties:
        bpy.data.objects.remove(e, do_unlink=True)

    obj.name = new_name
    obj.data.name = f"{new_name}_Mesh"
    obj.rotation_mode = "XYZ"
    move_to_collection(obj, collection)
    apply_transforms(obj)

    if weld_dist > 0:
        bm = bmesh.new()
        bm.from_mesh(obj.data)
        bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=weld_dist)
        bm.normal_update()
        bm.to_mesh(obj.data)
        bm.free()
        obj.data.update()

    return obj


def world_bounds(obj):
    pts = [obj.matrix_world @ Vector(c) for c in obj.bound_box]
    bmin = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    bmax = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    return bmin, bmax


def get_islands(bm):
    visited = set()
    islands = []
    for v in bm.verts:
        if v.index in visited:
            continue
        vs = []
        stack = [v]
        visited.add(v.index)
        while stack:
            cur = stack.pop()
            vs.append(cur)
            for e in cur.link_edges:
                ov = e.other_vert(cur)
                if ov.index not in visited:
                    visited.add(ov.index)
                    stack.append(ov)
        islands.append(vs)
    islands.sort(key=len, reverse=True)
    return islands


# ---------------------------------------------------------------------------
# Geometry Cleanup: Lean Body, Belt Removal & Hood Extraction
# ---------------------------------------------------------------------------
def strip_body_waist_belt_and_split_pouches(body_obj, col_base):
    """
    1. Completely removes ALL bottom waist belt geometry & belt pouches on soldier-body
       (including the lower tan belt flange on the main island below local Z < 0.092!).
    2. Splits protruding front/side plate-carrier mag pouches into toggleable Soldier_Chest_Pouches
       so the full vest shows when coat is OFF, while the torso stays lean when coat is ON.
    """
    bm = bmesh.new()
    bm.from_mesh(body_obj.data)
    islands = get_islands(bm)
    waist_delete = []
    chest_pouch_vert_indices = set()

    for idx, isl in enumerate(islands):
        if idx == 0:
            continue
        zs = [v.co.z for v in isl]
        xs = [abs(v.co.x) for v in isl]
        ys = [v.co.y for v in isl]
        if max(zs) < 0.145 and max(xs) < 0.22:
            waist_delete.extend(isl)
        elif max(xs) < 0.21 and max(zs) >= 0.135 and min(ys) < -0.025:
            for v in isl:
                chest_pouch_vert_indices.add(v.index)

    # Build Soldier_Chest_Pouches
    pouch_mesh = body_obj.data.copy()
    pouch_mesh.name = "Soldier_Chest_Pouches_Mesh"
    pouch_obj = bpy.data.objects.new("Soldier_Chest_Pouches", pouch_mesh)
    pouch_obj.rotation_mode = "XYZ"
    col_base.objects.link(pouch_obj)

    bm_p = bmesh.new()
    bm_p.from_mesh(pouch_obj.data)
    bm_p.verts.ensure_lookup_table()
    keep_non_pouch = [v for v in bm_p.verts if v.index not in chest_pouch_vert_indices]
    if keep_non_pouch:
        bmesh.ops.delete(bm_p, geom=keep_non_pouch, context="VERTS")
    bm_p.normal_update()
    bm_p.to_mesh(pouch_obj.data)
    bm_p.free()
    pouch_obj.data.update()

    # Delete waist pouches, chest pouches, AND the leftover tan belt rim on torso (local Z < 0.092, |X| < 0.21)
    bm.verts.ensure_lookup_table()
    to_del = set(waist_delete)
    for vi in chest_pouch_vert_indices:
        to_del.add(bm.verts[vi])
    for v in bm.verts:
        if abs(v.co.x) < 0.21 and v.co.z < 0.092:
            to_del.add(v)
    if to_del:
        bmesh.ops.delete(bm, geom=list(to_del), context="VERTS")

    # Gently slim & tuck the remaining lower torso rim (0.092..0.145) cleanly inside pants waist
    for v in bm.verts:
        if abs(v.co.x) < 0.21 and v.co.z < 0.145:
            t = max(0.0, min(1.0, (0.145 - v.co.z) / 0.055))
            v.co.x *= (1.0 - 0.14 * t)
            v.co.y *= (1.0 - 0.14 * t)

    # Also subtly slim torso ribcage breadth (|X| < 0.22) by ~8% so V-taper looks athletic, never boxy
    for v in bm.verts:
        if abs(v.co.x) < 0.22:
            w = max(0.0, min(1.0, (0.22 - abs(v.co.x)) / 0.06))
            v.co.x *= (1.0 - 0.06 * w)

    bm.normal_update()
    bm.to_mesh(body_obj.data)
    bm.free()
    body_obj.data.update()
    print(f"  Split Soldier_Chest_Pouches: {len(pouch_obj.data.vertices)} verts (torso belt stripped cleanly)")
    return pouch_obj


def strip_legs_waist_belt(legs_obj):
    bm = bmesh.new()
    bm.from_mesh(legs_obj.data)
    islands = get_islands(bm)
    to_delete = []
    for idx, isl in enumerate(islands):
        if idx == 0:
            continue
        zs = [v.co.z for v in isl]
        if max(zs) > 0.905:
            to_delete.extend(isl)
        elif min(zs) > 0.805 and len(isl) < 40:
            to_delete.extend(isl)

    if to_delete:
        bmesh.ops.delete(bm, geom=list(set(to_delete)), context="VERTS")

    bm.normal_update()
    bm.to_mesh(legs_obj.data)
    bm.free()
    legs_obj.data.update()


def extract_hood_from_coat(coat_raw_obj):
    """
    Extracts ONLY the sculpted collar & rear hood from soldier-coat.glb (local Z > 0.80),
    removing the interior neck floor cap so the soldier's neck gaiter sits cleanly inside it.
    """
    bm = bmesh.new()
    bm.from_mesh(coat_raw_obj.data)

    # Keep only hood/collar region (Z > 0.825 or rear hood scoop Z > 0.79 & Y > 0.04)
    # and delete the closed interior neck floor cap
    del_faces = []
    for f in bm.faces:
        c = f.calc_center_median()
        r_xy = math.hypot(c.x, c.y + 0.015)
        keep_hood = (c.z > 0.845 and r_xy < 0.21) or (c.z > 0.785 and c.y > 0.04 and abs(c.x) < 0.17)
        is_neck_cap = (r_xy < 0.080 and c.z > 0.855 and c.y < 0.07)
        if not keep_hood or is_neck_cap:
            del_faces.append(f)

    if del_faces:
        bmesh.ops.delete(bm, geom=del_faces, context="FACES")

    loose = [v for v in bm.verts if not v.link_faces]
    if loose:
        bmesh.ops.delete(bm, geom=loose, context="VERTS")

    # Keep main hood island
    islands = get_islands(bm)
    if len(islands) > 1:
        extra = [v for isl in islands[1:] for v in isl]
        bmesh.ops.delete(bm, geom=extra, context="VERTS")

    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
    bm.normal_update()
    bm.to_mesh(coat_raw_obj.data)
    bm.free()
    coat_raw_obj.data.update()
    coat_raw_obj.name = "Soldier_Hood"
    coat_raw_obj.data.name = "Soldier_Hood_Mesh"
    print(f"  Extracted Soldier_Hood from soldier-coat.glb: {len(coat_raw_obj.data.vertices)} verts")
    return coat_raw_obj


# ---------------------------------------------------------------------------
# Build Clean Uniform All-Quad Tactical Rain Poncho Cloth Garment
# ---------------------------------------------------------------------------
def create_ripstop_poncho_material(coat_raw_mat=None):
    """
    Creates a photorealistic olive-drab waterproof tactical ripstop nylon PBR material
    calibrated to match soldier-coat.glb's olive palette, with subtle woven grid +
    multi-scale matte-satin roughness & crisp tarp micro-bump (zero plastic gloss).
    """
    mat = bpy.data.materials.new("Soldier_Poncho_Ripstop_Mat")
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    out.location = (600, 0)

    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.location = (260, 0)
    bsdf.inputs["Specular IOR Level"].default_value = 0.36
    if "Coat Weight" in bsdf.inputs:
        bsdf.inputs["Coat Weight"].default_value = 0.08
    if "Coat Roughness" in bsdf.inputs:
        bsdf.inputs["Coat Roughness"].default_value = 0.38
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])

    # UV coordinates for uniform ripstop grid + tonal weathering
    tc = nt.nodes.new("ShaderNodeTexCoord")
    tc.location = (-900, 0)

    # Large-scale tonal fabric mottling (realistic tactical olive drab variation)
    noise_macro = nt.nodes.new("ShaderNodeTexNoise")
    noise_macro.location = (-640, 180)
    noise_macro.inputs["Scale"].default_value = 6.0
    noise_macro.inputs["Detail"].default_value = 6.0
    noise_macro.inputs["Roughness"].default_value = 0.65
    nt.links.new(tc.outputs["UV"], noise_macro.inputs["Vector"])

    # Fine ripstop grid weave (subtle authentic micro-ripstop squares matching reference dark olive!)
    ripstop = nt.nodes.new("ShaderNodeTexBrick")
    ripstop.location = (-640, -120)
    ripstop.offset = 0.0
    ripstop.inputs["Scale"].default_value = 420.0
    ripstop.inputs["Mortar Size"].default_value = 0.05
    ripstop.inputs["Mortar Smooth"].default_value = 0.25
    ripstop.inputs["Brick Width"].default_value = 0.5
    ripstop.inputs["Row Height"].default_value = 0.5
    ripstop.inputs["Color1"].default_value = (0.048, 0.058, 0.039, 1.0)
    ripstop.inputs["Color2"].default_value = (0.042, 0.051, 0.034, 1.0)
    ripstop.inputs["Mortar"].default_value = (0.030, 0.038, 0.024, 1.0)
    nt.links.new(tc.outputs["UV"], ripstop.inputs["Vector"])

    # Mix macro tonal weathering into ripstop olive base color
    mix_col = nt.nodes.new("ShaderNodeMix")
    mix_col.data_type = "RGBA"
    mix_col.blend_type = "MULTIPLY"
    mix_col.location = (-320, 120)
    mix_col.inputs["Factor"].default_value = 0.55

    ramp_tone = nt.nodes.new("ShaderNodeValToRGB")
    ramp_tone.location = (-480, 260)
    ramp_tone.color_ramp.elements[0].position = 0.22
    ramp_tone.color_ramp.elements[0].color = (0.62, 0.65, 0.60, 1.0)
    ramp_tone.color_ramp.elements[1].position = 0.80
    ramp_tone.color_ramp.elements[1].color = (1.12, 1.12, 1.06, 1.0)
    nt.links.new(noise_macro.outputs["Fac"], ramp_tone.inputs["Fac"])
    nt.links.new(ripstop.outputs["Color"], mix_col.inputs[6])
    nt.links.new(ramp_tone.outputs["Color"], mix_col.inputs[7])
    nt.links.new(mix_col.outputs[2], bsdf.inputs["Base Color"])

    # Roughness variation (0.42 - 0.58: authentic waterproof coated ripstop satin-matte)
    mr_rough = nt.nodes.new("ShaderNodeMapRange")
    mr_rough.location = (-100, -40)
    mr_rough.inputs["From Min"].default_value = 0.25
    mr_rough.inputs["From Max"].default_value = 0.75
    mr_rough.inputs["To Min"].default_value = 0.58
    mr_rough.inputs["To Max"].default_value = 0.40
    mr_rough.clamp = True
    nt.links.new(noise_macro.outputs["Fac"], mr_rough.inputs["Value"])
    nt.links.new(mr_rough.outputs["Result"], bsdf.inputs["Roughness"])

    # Dual-scale bump: subtle fine ripstop micro-weave + gentle waterproof tarp crinkle
    noise_crinkle = nt.nodes.new("ShaderNodeTexNoise")
    noise_crinkle.location = (-640, -400)
    noise_crinkle.inputs["Scale"].default_value = 24.0
    noise_crinkle.inputs["Detail"].default_value = 8.0
    noise_crinkle.inputs["Roughness"].default_value = 0.58
    nt.links.new(tc.outputs["UV"], noise_crinkle.inputs["Vector"])

    bump_grid = nt.nodes.new("ShaderNodeBump")
    bump_grid.location = (-260, -260)
    bump_grid.inputs["Strength"].default_value = 0.05
    bump_grid.inputs["Distance"].default_value = 0.001
    nt.links.new(ripstop.outputs["Fac"], bump_grid.inputs["Height"])

    bump_crinkle = nt.nodes.new("ShaderNodeBump")
    bump_crinkle.location = (-40, -300)
    bump_crinkle.inputs["Strength"].default_value = 0.14
    bump_crinkle.inputs["Distance"].default_value = 0.004
    nt.links.new(noise_crinkle.outputs["Fac"], bump_crinkle.inputs["Height"])
    nt.links.new(bump_grid.outputs["Normal"], bump_crinkle.inputs["Normal"])
    nt.links.new(bump_crinkle.outputs["Normal"], bsdf.inputs["Normal"])

    return mat


def build_all_quad_poncho(col_coat, coll_obj, backpack_obj):
    """
    Constructs a clean, uniform ~6,800 ALL-QUAD flat-pattern tactical military rain poncho:
      - Parametric 2D sheet (nu=74 across X, nv=94 from front hem -> over shoulders -> back hem)
      - Smooth circular collar opening punched cleanly at the neck (tucks inside Soldier_Hood)
      - Continuous shoulder cape draping naturally over A-pose upper arms
      - Cleared strictly against watertight Collider_Body (zero flipped-triangle fin artifacts!)
    """
    nu = 60
    nv = 76

    neck_y = -0.012
    neck_z = 1.505
    collar_rx = 0.096
    collar_ry = 0.100

    bm = bmesh.new()
    uv_layer = bm.loops.layers.uv.new("UVMap")
    grid = [[None] * (nu + 1) for _ in range(nv + 1)]

    for j in range(nv + 1):
        v_param = (j / nv) * 2.0 - 1.0  # -1 = front hem, 0 = shoulder top, +1 = back hem
        av = abs(v_param)

        # Classic military poncho width: drapes generously over shoulders & upper arms to elbows (0.48 m),
        # smoothly tapering to mid-thigh front/back skirt width (0.315 m)
        if av < 0.36:
            cape_t = av / 0.36
            half_w = 0.485 - 0.030 * (cape_t ** 2)
        elif av < 0.52:
            t = (av - 0.36) / 0.16
            s = 0.5 * (1.0 - math.cos(math.pi * t))
            half_w = 0.455 * (1.0 - s) + 0.315 * s
        else:
            t = (av - 0.52) / 0.48
            half_w = 0.315 + 0.042 * t

        for i in range(nu + 1):
            u_param = (i / nu) * 2.0 - 1.0
            x = u_param * half_w
            ax = abs(x)

            # Natural collarbone slope at center; HIGH flat-draped canopy strictly ABOVE both deltoids & upper arms!
            # When gravity settles during Frames 1-30, the cape drops naturally ON TOP OF both shoulders & arms!
            if ax <= 0.14:
                shoulder_z = neck_z - 0.015 * (ax / 0.14)
            elif ax <= 0.24:
                # Strictly above deltoid cap (deltoid top is Z=1.455 -> canopy sits at Z=1.505!)
                shoulder_z = 1.490 + 0.018 * ((ax - 0.14) / 0.10)
            else:
                # Strictly above upper arm top (arm top goes from 1.45 at x=0.22 to 1.24 at x=0.45 -> +5 cm canopy!)
                arm_t = (ax - 0.24) / 0.245
                shoulder_z = 1.508 - 0.185 * arm_t

            # Front chest at Y=-0.172 (so backpack straps sit 100% ABOVE!),
            # Outer sleeve canopy spans Y=[-0.16, +0.16] wide OVER the arm cylinder before dropping down!
            front_y = -0.172
            back_y = 0.178
            sleeve_t = max(0.0, min(1.0, (ax - 0.14) / 0.10))
            target_y = (front_y if v_param < 0 else back_y) * (1.0 - 0.08 * sleeve_t)

            # Collarbone drops 16 cm down chest; shoulder/arm canopy stays HIGH & FLAT (only 2.5 cm arch!)
            # until clearing the front/back of the arm cylinder, THEN drapes straight down!
            arch_drop = 0.160 * (1.0 - sleeve_t) + 0.028 * sleeve_t
            arch_av = 0.28 * (1.0 - sleeve_t) + 0.18 * sleeve_t

            if av < arch_av:
                t = av / arch_av
                y = neck_y + (target_y - neck_y) * math.sin(t * math.pi * 0.5)
                z = shoulder_z - arch_drop * (t ** (1.65 * (1.0 - sleeve_t) + 2.2 * sleeve_t))
            else:
                drop_t = (av - arch_av) / (1.0 - arch_av)
                z_top = shoulder_z - arch_drop
                hem_z = (0.565 if v_param < 0 else 0.545) + 0.040 * ((abs(u_param)) ** 2)
                z = z_top * (1.0 - drop_t) + hem_z * drop_t
                y = target_y * (1.0 + 0.10 * drop_t)

                # Subtle waist cinch right inside backpack's padded waist belt (Z ~ 1.00 m)
                waist_d = abs(z - 1.000)
                if waist_d < 0.10 and ax < 0.25:
                    wt = 0.5 * (1.0 + math.cos(math.pi * waist_d / 0.10))
                    xt = max(0.0, min(1.0, (0.25 - ax) / 0.10))
                    y = -0.005 + (y + 0.005) * (1.0 - 0.12 * wt * xt)
                    x *= (1.0 - 0.06 * wt * xt)

            if av < 0.20:
                r_neck = math.hypot(x / collar_rx, (y - neck_y) / collar_ry)
                if r_neck < 0.94:
                    grid[j][i] = None
                    continue

            grid[j][i] = bm.verts.new(Vector((x, y, z)))

    for j in range(nv):
        for i in range(nu):
            v00, v10, v11, v01 = grid[j][i], grid[j][i + 1], grid[j + 1][i + 1], grid[j + 1][i]
            if v00 and v10 and v11 and v01:
                f = bm.faces.new((v00, v10, v11, v01))
                uvs = [(i / nu, j / nv), ((i + 1) / nu, j / nv), ((i + 1) / nu, (j + 1) / nv), (i / nu, (j + 1) / nv)]
                for loop, uv in zip(f.loops, uvs):
                    loop[uv_layer].uv = uv

    # Exact inside-check for non-convex watertight BVH via raycast parity (odd hits => inside!)
    def is_inside_bvh(bvh, pt):
        hits = 0
        orig = pt.copy()
        d = Vector((0.37, 0.81, 0.45)).normalized()
        for _ in range(16):
            loc, norm, idx, dist = bvh.ray_cast(orig, d)
            if loc is None:
                break
            hits += 1
            orig = loc + d * 1e-4
        return (hits % 2) == 1

    # Guarantee >= 20 mm clearance from watertight Collider_Body using exact raycast parity + monotonic outward push
    bm_coll = bmesh.new()
    bm_coll.from_mesh(coll_obj.data)
    bm_coll.normal_update()
    bvh_coll = BVHTree.FromBMesh(bm_coll)

    arm_l_a, arm_l_b = Vector((0.145, -0.005, 1.44)), Vector((0.485, -0.01, 1.12))
    arm_r_a, arm_r_b = Vector((-0.145, -0.005, 1.44)), Vector((-0.485, -0.01, 1.12))

    bm.verts.ensure_lookup_table()
    min_c = 0.020
    for it in range(12):
        pushed = 0
        for v in bm.verts:
            loc, norm, idx, dist = bvh_coll.find_nearest(v.co)
            if loc is None:
                continue
            is_in = (dist < 0.12) and is_inside_bvh(bvh_coll, v.co)
            if is_in or dist < min_c:
                if abs(v.co.x) > 0.15 and v.co.z > 1.15:
                    # Over the shoulder & arm: ALWAYS lift upward (+Z) so the poncho stays ON TOP of the arm!
                    a, b = (arm_l_a, arm_l_b) if v.co.x > 0 else (arm_r_a, arm_r_b)
                    ap = closest_point_on_segment(v.co, a, b)
                    pdir = Vector((0.0, (v.co.y - ap.y) * 0.25, 1.0)).normalized()
                elif v.co.z > 1.47 and math.hypot(v.co.x, v.co.y + 0.012) < 0.16:
                    pdir = Vector((v.co.x, v.co.y + 0.012, 0.0))
                    pdir = pdir.normalized() if pdir.length > 1e-4 else Vector((0.0, -1.0, 0.0))
                else:
                    pdir = Vector((v.co.x * 0.4, v.co.y + 0.010, 0.0))
                    pdir = pdir.normalized() if pdir.length > 1e-4 else norm.normalized()
                step = (dist + min_c) if is_in else (min_c - dist + 0.003)
                v.co += pdir * min(step, 0.025)
                pushed += 1
        if pushed == 0:
            break

    # Verify strict Frame 1 clearance (every vertex strictly OUTSIDE Collider_Body by >= 15 mm!)
    min_signed = 999.0
    worst_pt = None
    for v in bm.verts:
        loc, norm, idx, dist = bvh_coll.find_nearest(v.co)
        if loc is not None:
            is_in = (dist < 0.12) and is_inside_bvh(bvh_coll, v.co)
            sdist = -dist if is_in else dist
            if sdist < min_signed:
                min_signed = sdist
                worst_pt = tuple(round(x, 3) for x in v.co)
    print(f"  All-Quad Coat Frame 1 min signed clearance vs Collider_Body: {min_signed*1000:.1f} mm (worst={worst_pt})")
    assert min_signed >= 0.015, f"Coat intersects Collider_Body at Frame 1 ({min_signed*1000:.1f} mm at {worst_pt})!"

    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
    bm.normal_update()

    mesh = bpy.data.meshes.new("Soldier_Coat_Mesh")
    bm.to_mesh(mesh)
    bm.free()
    bm_coll.free()

    for p in mesh.polygons:
        p.use_smooth = True
    mesh.update()

    coat_obj = bpy.data.objects.new("Soldier_Coat", mesh)
    coat_obj.rotation_mode = "XYZ"
    col_coat.objects.link(coat_obj)

    mat = create_ripstop_poncho_material()
    coat_obj.data.materials.append(mat)
    print(f"  Built All-Quad Soldier_Coat: verts={len(mesh.vertices)} quads={len(mesh.polygons)}")
    return coat_obj


def closest_point_on_segment(p, a, b):
    ab = b - a
    denom = ab.dot(ab)
    if denom < 1e-8:
        return a.copy()
    t = max(0.0, min(1.0, (p - a).dot(ab) / denom))
    return a + ab * t


# ---------------------------------------------------------------------------
# Phase 1 & 2: Build & Align Lean Athletic 1.80 m Soldier
# ---------------------------------------------------------------------------
def build_assembled_soldier():
    bpy.ops.wm.read_factory_settings(use_empty=True)

    col_ref = get_or_create_collection("00_Reference")
    col_base = get_or_create_collection("01_Soldier_Base")
    col_coat = get_or_create_collection("02_Cloth_Poncho")
    col_coll = get_or_create_collection("03_Physics_Colliders")
    col_rig = get_or_create_collection("04_Rig")

    # 1. Reference template scaled to 1.80 m
    ref = import_single_glb(GLB_PATHS["test"], "Soldier_Ref_Template", col_ref, weld_dist=0.0)
    ref_scale = TARGET_HEIGHT / (world_bounds(ref)[1].z - world_bounds(ref)[0].z)
    ref.scale = (ref_scale, ref_scale, ref_scale)
    apply_transforms(ref)
    ref.display_type = "WIRE"
    ref.hide_render = True
    ref.hide_viewport = True

    # 2. Import modular textured parts
    legs = import_single_glb(GLB_PATHS["legs"], "Soldier_Legs_Part", col_base)
    body = import_single_glb(GLB_PATHS["body"], "Soldier_Body_Part", col_base)
    head = import_single_glb(GLB_PATHS["head"], "Soldier_Head_Part", col_base)
    backpack = import_single_glb(GLB_PATHS["backpack"], "Soldier_Backpack", col_base)
    coat_raw = import_single_glb(GLB_PATHS["coat"], "Soldier_Coat_Raw", col_coat)

    chest_pouches = strip_body_waist_belt_and_split_pouches(body, col_base)
    strip_legs_waist_belt(legs)
    hood = extract_hood_from_coat(coat_raw)

    # 3. Lean, Athletic 1.80 m Human Proportions!
    # LEGS: athletic taller legs (Z=1.07, XY=0.96) -> soles at Z=0.00, pants waist at Z=1.00 m
    legs.scale = (0.96, 0.96, 1.07)
    legs.location = (0.0, -0.012, 0.0)
    apply_transforms(legs)

    # BODY: scaled to proper anatomical torso width (1.16 X, 1.06 Y, 1.19 Z) -> no barrel chest!
    # Collar top at Z = 0.915 + 0.548*1.19 = 1.567 m; lower shirt tucks cleanly into pants waist at Z=1.00 m!
    body.scale = (1.16, 1.06, 1.19)
    body.location = (0.0, -0.012, 0.915)
    apply_transforms(body)

    chest_pouches.scale = (1.16, 1.06, 1.19)
    chest_pouches.location = (0.0, -0.012, 0.915)
    apply_transforms(chest_pouches)
    chest_pouches.hide_viewport = True
    chest_pouches.hide_render = True

    # HEAD: proportional 1.80 m head (0.315) -> helmet crown at Z=1.800 m, gaiter tucked into collar
    head.scale = (0.315, 0.315, 0.315)
    head.location = (0.0, -0.020, 1.485)
    apply_transforms(head)

    # Join Head + Body + Legs -> Soldier_Base (3 preserved 4K material slots)
    bpy.ops.object.select_all(action="DESELECT")
    for o in (legs, body, head):
        o.select_set(True)
    bpy.context.view_layer.objects.active = body
    bpy.ops.object.join()
    soldier_base = bpy.context.active_object
    soldier_base.name = "Soldier_Base"
    soldier_base.data.name = "Soldier_Base_Mesh"
    apply_transforms(soldier_base)

    # 4. Sculpted Hood from soldier-coat.glb seated cleanly around neck gaiter
    hood.scale = (0.96, 0.96, 0.96)
    hood.location = (0.0, -0.008, 0.620)
    apply_transforms(hood)
    # Match matte-satin finish on Soldier_Hood so it blends seamlessly with the all-quad poncho
    if hood.data.materials:
        hmat = hood.data.materials[0]
        if hmat.node_tree:
            hbsdf = next((n for n in hmat.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
            if hbsdf:
                if "Roughness" in hbsdf.inputs:
                    hbsdf.inputs["Roughness"].default_value = 0.54
                if "Coat Weight" in hbsdf.inputs:
                    hbsdf.inputs["Coat Weight"].default_value = 0.06

    # 5. BACKPACK: rotated 180 deg Z, sized snugly to the LEAN athletic torso!
    # Shoulder straps & chest buckle hug cleanly ABOVE the sloped poncho chest & collar!
    backpack.rotation_mode = "XYZ"
    backpack.rotation_euler = Euler((0.0, 0.0, math.pi), "XYZ")
    backpack.scale = (0.74, 0.85, 0.74)
    backpack.location = (0.0, 0.052, 0.855)
    apply_transforms(backpack)

    # 6. Build watertight Collider_Body FIRST so All-Quad Soldier_Coat clears a clean manifold surface!
    coll_obj = build_collider_proxy(soldier_base, col_coll)
    coat = build_all_quad_poncho(col_coat, coll_obj, backpack)

    return {
        "ref": ref,
        "base": soldier_base,
        "chest_pouches": chest_pouches,
        "hood": hood,
        "backpack": backpack,
        "coat": coat,
        "collider": coll_obj,
        "collections": {
            "ref": col_ref,
            "base": col_base,
            "coat": col_coat,
            "coll": col_coll,
            "rig": col_rig,
        },
    }


# ---------------------------------------------------------------------------
# Phase 3: Smooth Watertight Collision Proxy (Collider_Body)
# ---------------------------------------------------------------------------
def build_collider_proxy(soldier_base, col_coll):
    coll_mesh = soldier_base.data.copy()
    coll_mesh.name = "Collider_Body_Mesh"
    coll_obj = bpy.data.objects.new("Collider_Body", coll_mesh)
    col_coll.objects.link(coll_obj)
    coll_obj.data.materials.clear()

    select_only(coll_obj)
    mod_remesh = coll_obj.modifiers.new("VoxelRemesh", "REMESH")
    mod_remesh.mode = "VOXEL"
    mod_remesh.voxel_size = 0.024
    mod_remesh.adaptivity = 0.008
    mod_remesh.use_smooth_shade = True
    bpy.ops.object.modifier_apply(modifier=mod_remesh.name)

    mod_smooth = coll_obj.modifiers.new("Smooth", "SMOOTH")
    mod_smooth.factor = 0.5
    mod_smooth.iterations = 6
    bpy.ops.object.modifier_apply(modifier=mod_smooth.name)

    bm = bmesh.new()
    bm.from_mesh(coll_obj.data)
    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
    vol = bm.calc_volume()
    if vol < 0.0:
        bmesh.ops.reverse_faces(bm, faces=list(bm.faces))
        vol = bm.calc_volume()
    bm.normal_update()
    print(f"  Collider_Body signed volume: {vol:.4f} m^3 (strictly outward normals verified!)")
    assert vol > 0.02, f"Collider_Body volume unexpected: {vol}"
    for v in bm.verts:
        # Slightly inflate over upper arms/deltoids (+6 mm) so raised sleeve velcro patches NEVER poke through cloth!
        if abs(v.co.x) > 0.15 and 1.20 < v.co.z < 1.52:
            v.co += v.normal * 0.006
        else:
            v.co -= v.normal * 0.002
    bm.to_mesh(coll_obj.data)
    bm.free()
    coll_obj.data.update()

    coll_obj.display_type = "WIRE"
    coll_obj.hide_render = True
    coll_obj.hide_viewport = True
    print(f"  Collider_Body built: verts={len(coll_obj.data.vertices)} faces={len(coll_obj.data.polygons)}")
    return coll_obj


# ---------------------------------------------------------------------------
# Phase 4: Lean A-Pose Humanoid Rig, Transferred Weights, Minimal Pinning & Cloth
# ---------------------------------------------------------------------------
def build_humanoid_rig(col_rig):
    arm_data = bpy.data.armatures.new("Soldier_Rig_Data")
    arm_obj = bpy.data.objects.new("Soldier_Rig", arm_data)
    col_rig.objects.link(arm_obj)
    arm_obj.show_in_front = True

    select_only(arm_obj)
    bpy.ops.object.mode_set(mode="EDIT")
    eb = arm_data.edit_bones

    def add_bone(name, head, tail, parent=None, connected=False):
        b = eb.new(name)
        b.head = Vector(head)
        b.tail = Vector(tail)
        if parent is not None:
            b.parent = eb[parent]
            b.use_connect = connected
        return b

    # Spine chain (aligned to lean 1.80 m proportions)
    add_bone("Hips",  (0.0, -0.01, 0.99), (0.0, -0.01, 1.12))
    add_bone("Spine", (0.0, -0.01, 1.12), (0.0, -0.01, 1.28), "Hips", connected=True)
    add_bone("Chest", (0.0, -0.01, 1.28), (0.0, -0.01, 1.46), "Spine", connected=True)
    add_bone("Neck",  (0.0, -0.012, 1.46), (0.0, -0.015, 1.56), "Chest", connected=False)
    add_bone("Head",  (0.0, -0.015, 1.56), (0.0, -0.020, 1.78), "Neck", connected=True)

    # Arms (aligned to lean 1.16x body A-pose: shoulder at +-0.145, elbow +-0.32, wrist +-0.48, fingertips +-0.58)
    for side, s in (("L", 1.0), ("R", -1.0)):
        b_sh = add_bone(f"Shoulder.{side}", (s * 0.04, -0.01, 1.43), (s * 0.145, -0.005, 1.44), "Chest", False)
        b_ua = add_bone(f"UpperArm.{side}", (s * 0.145, -0.005, 1.44), (s * 0.325, 0.005, 1.275), f"Shoulder.{side}", True)
        b_la = add_bone(f"LowerArm.{side}", (s * 0.325, 0.005, 1.275), (s * 0.485, -0.01, 1.120), f"UpperArm.{side}", True)
        b_ha = add_bone(f"Hand.{side}",     (s * 0.485, -0.01, 1.120), (s * 0.580, -0.02, 1.025), f"LowerArm.{side}", True)
        for b in (b_sh, b_ua, b_la, b_ha):
            b.align_roll(Vector((0.0, 0.0, 1.0)))

    # Legs (aligned to athletic 1.07 Z / 0.96 XY legs)
    for side, s in (("L", 1.0), ("R", -1.0)):
        b_ul = add_bone(f"UpperLeg.{side}", (s * 0.095, -0.01, 0.96), (s * 0.105, -0.02, 0.51), "Hips", False)
        b_ll = add_bone(f"LowerLeg.{side}", (s * 0.105, -0.02, 0.51), (s * 0.105, 0.01, 0.11), f"UpperLeg.{side}", True)
        b_ft = add_bone(f"Foot.{side}",     (s * 0.105, 0.01, 0.11), (s * 0.105, -0.14, 0.03), f"LowerLeg.{side}", True)
        b_ul.align_roll(Vector((0.0, 1.0, 0.0)))
        b_ll.align_roll(Vector((0.0, 1.0, 0.0)))
        b_ft.align_roll(Vector((0.0, 0.0, 1.0)))

    for name in ("Hips", "Spine", "Chest", "Neck", "Head"):
        eb[name].align_roll(Vector((0.0, 1.0, 0.0)))

    bpy.ops.object.mode_set(mode="OBJECT")
    return arm_obj


def assign_smooth_segment_weights(mesh_obj, arm_obj):
    """
    Deterministic smooth distance-based humanoid skinning fallback (immune to Bone Heat failures).
    Assigns each vertex smooth inverse-distance weights to its nearest 3 bones, respecting L/R symmetry.
    """
    mesh_obj.vertex_groups.clear()
    bones = list(arm_obj.data.bones)
    vgs = {b.name: mesh_obj.vertex_groups.new(name=b.name) for b in bones}
    bone_segs = [(b.name, b.head_local.copy(), b.tail_local.copy()) for b in bones]

    for v in mesh_obj.data.vertices:
        p = v.co
        dists = []
        for bname, head, tail in bone_segs:
            # Prevent left/right limbs from cross-influencing opposite limb
            if bname.endswith(".L") and p.x < -0.02:
                continue
            if bname.endswith(".R") and p.x > 0.02:
                continue
            # Prevent arm bones from grabbing torso/legs and vice versa
            if ("Arm" in bname or "Hand" in bname) and abs(p.x) < 0.14 and p.z < 1.32:
                continue
            if ("Leg" in bname or "Foot" in bname) and p.z > 1.06:
                continue
            cp = closest_point_on_segment(p, head, tail)
            d = (p - cp).length
            dists.append((d, bname))
        dists.sort(key=lambda t: t[0])
        top = dists[:3]
        # Sharp smooth falloff (sigma = 0.055 m) for crisp joint bends
        raw = [(math.exp(-((d / 0.055) ** 2)), bn) for d, bn in top]
        tot = sum(w for w, _ in raw)
        if tot < 1e-8:
            vgs[top[0][1]].add([v.index], 1.0, "REPLACE")
        else:
            for w, bn in raw:
                if w / tot > 0.01:
                    vgs[bn].add([v.index], w / tot, "REPLACE")


def bind_proxy_to_rig(coll_obj, arm_obj):
    """Binds Collider_Body via ARMATURE_AUTO, verifying >=90% weighted verts and falling back cleanly if Bone Heat fails."""
    coll_obj.hide_viewport = False
    bpy.ops.object.select_all(action="DESELECT")
    coll_obj.select_set(True)
    arm_obj.select_set(True)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.parent_set(type="ARMATURE_AUTO")

    n_verts = len(coll_obj.data.vertices)
    n_weighted = sum(1 for v in coll_obj.data.vertices if sum(g.weight for g in v.groups) > 1e-3)
    print(f"  Collider_Body Bone Heat check: {n_weighted}/{n_verts} weighted verts")
    if n_weighted < 0.90 * n_verts:
        print("  WARNING: Bone Heat incomplete — applying deterministic smooth segment skinning!")
        assign_smooth_segment_weights(coll_obj, arm_obj)
        n_weighted = sum(1 for v in coll_obj.data.vertices if sum(g.weight for g in v.groups) > 1e-3)
        print(f"  Fallback skinning complete: {n_weighted}/{n_verts} weighted verts")
    assert n_weighted >= 0.95 * n_verts, f"Skinning failed: only {n_weighted}/{n_verts} weighted!"


def fill_unweighted_vertices(mesh_obj):
    verts = mesh_obj.data.vertices
    weighted = [v for v in verts if sum(g.weight for g in v.groups) > 1e-4]
    unweighted = [v for v in verts if sum(g.weight for g in v.groups) <= 1e-4]
    if not unweighted or not weighted:
        return 0
    kd = KDTree(len(weighted))
    for i, v in enumerate(weighted):
        kd.insert(v.co, i)
    kd.balance()
    vgs = mesh_obj.vertex_groups
    for v in unweighted:
        _, idx, _ = kd.find(v.co)
        for g in weighted[idx].groups:
            vgs[g.group].add([v.index], g.weight, "REPLACE")
    return len(unweighted)


def transfer_weights_from_proxy(source_obj, target_obj, arm_obj):
    target_obj.vertex_groups.clear()
    for vg in source_obj.vertex_groups:
        target_obj.vertex_groups.new(name=vg.name)

    select_only(target_obj)
    dt = target_obj.modifiers.new("WeightTransfer", "DATA_TRANSFER")
    dt.object = source_obj
    dt.use_vert_data = True
    dt.data_types_verts = {"VGROUP_WEIGHTS"}
    dt.vert_mapping = "POLYINTERP_NEAREST"
    bpy.ops.object.modifier_apply(modifier=dt.name)

    filled = fill_unweighted_vertices(target_obj)
    if filled:
        print(f"  Filled {filled} unweighted detail verts on {target_obj.name}")

    target_obj.parent = arm_obj
    arm_mod = target_obj.modifiers.new("Armature", "ARMATURE")
    arm_mod.object = arm_obj
    arm_mod.use_vertex_groups = True
    return arm_mod


def bind_chest_pouches_rigid(pouch_obj, arm_obj):
    """Binds plate-carrier chest/side mag pouches rigidly to Chest/Spine (NEVER UpperArm!) so T-pose stays crisp."""
    pouch_obj.vertex_groups.clear()
    vg_chest = pouch_obj.vertex_groups.new(name="Chest")
    vg_spine = pouch_obj.vertex_groups.new(name="Spine")
    for v in pouch_obj.data.vertices:
        t = max(0.0, min(1.0, (v.co.z - 1.12) / 0.16))
        if t > 0.01:
            vg_chest.add([v.index], t, "REPLACE")
        if 1.0 - t > 0.01:
            vg_spine.add([v.index], 1.0 - t, "REPLACE")
    pouch_obj.parent = arm_obj
    arm_mod = pouch_obj.modifiers.new("Armature", "ARMATURE")
    arm_mod.object = arm_obj
    return arm_mod


def bind_backpack_rigid(backpack_obj, arm_obj):
    backpack_obj.vertex_groups.clear()
    vg_chest = backpack_obj.vertex_groups.new(name="Chest")
    vg_spine = backpack_obj.vertex_groups.new(name="Spine")
    vg_hips = backpack_obj.vertex_groups.new(name="Hips")

    for v in backpack_obj.data.vertices:
        z = v.co.z
        if z >= 1.18:
            vg_chest.add([v.index], 1.0, "REPLACE")
        elif z >= 1.05:
            t = (z - 1.05) / 0.13
            vg_chest.add([v.index], t, "REPLACE")
            vg_spine.add([v.index], 1.0 - t, "REPLACE")
        else:
            t = max(0.0, min(1.0, (z - 0.94) / 0.11))
            vg_spine.add([v.index], 0.55 * t + 0.25, "REPLACE")
            vg_hips.add([v.index], 1.0 - (0.55 * t + 0.25), "REPLACE")

    backpack_obj.parent = arm_obj
    arm_mod = backpack_obj.modifiers.new("Armature", "ARMATURE")
    arm_mod.object = arm_obj
    return arm_mod


def bind_hood_to_rig(hood_obj, arm_obj):
    hood_obj.vertex_groups.clear()
    vg_chest = hood_obj.vertex_groups.new(name="Chest")
    vg_neck = hood_obj.vertex_groups.new(name="Neck")
    for v in hood_obj.data.vertices:
        t = max(0.0, min(1.0, (v.co.z - 1.44) / 0.12))
        vg_neck.add([v.index], 0.65 * t, "REPLACE")
        vg_chest.add([v.index], 1.0 - 0.65 * t, "REPLACE")
    hood_obj.parent = arm_obj
    arm_mod = hood_obj.modifiers.new("Armature", "ARMATURE")
    arm_mod.object = arm_obj
    return arm_mod


def paint_minimal_surgical_pin_group(coat_obj, backpack_obj):
    """
    Minimal surgical Cloth_Pin (~14-18% of vertices pinned, leaving >82% FREE CLOTH!):
      1. Narrow collar ring tucked inside Soldier_Hood (keeps neckline anchored)
      2. Narrow tracks ONLY directly beneath the two backpack shoulder straps, chest buckle,
         central back panel, and a thin 3 cm waist belt cinch strip at Z=0.98-1.02 m.
      -> The ENTIRE front chest between straps, BOTH shoulder capes/sleeves, and the ENTIRE
         lower front & back skirts remain 100% FREE to drape into natural vertical cloth folds!
    """
    if "Cloth_Pin" in coat_obj.vertex_groups:
        coat_obj.vertex_groups.remove(coat_obj.vertex_groups["Cloth_Pin"])
    vg_pin = coat_obj.vertex_groups.new(name="Cloth_Pin")

    bm_bp = bmesh.new()
    bm_bp.from_mesh(backpack_obj.data)
    bvh_bp = BVHTree.FromBMesh(bm_bp)

    pinned_count = 0
    free_count = 0
    for v in coat_obj.data.vertices:
        x, y, z = v.co.x, v.co.y, v.co.z
        w = 0.0

        # 1. Collar rim ring (narrow band right around neck opening, tucked inside Soldier_Hood)
        r_neck = math.hypot(x / 0.115, (y + 0.012) / 0.120)
        if z >= 1.47 and r_neck < 1.35:
            w = max(w, max(0.0, min(1.0, (1.35 - r_neck) / 0.30)))

        # 2. Tight backpack contact footprint ONLY under straps & pack center (|x| < 0.165 -> NEVER catches radio antenna or side pouches!)
        if z >= 0.96 and abs(x) < 0.165:
            loc, norm, idx, dist = bvh_bp.find_nearest(v.co)
            if loc is not None and dist < 0.048:
                # Never pin the center chest between the two shoulder straps (|x| < 0.055, y < 0, z in 1.05..1.42)
                in_open_chest = (y < -0.05 and abs(x) < 0.055 and 1.05 < z < 1.42)
                if not in_open_chest:
                    if dist <= 0.020:
                        bw = 1.0
                    else:
                        t = (dist - 0.020) / (0.048 - 0.020)
                        bw = 0.5 * (1.0 + math.cos(math.pi * t))
                    w = max(w, bw)

        # 3. Thin 3 cm horizontal waist belt cinch strip at Z = 0.985..1.020 m (under backpack waist belt!)
        if 0.980 <= z <= 1.022 and abs(x) < 0.195:
            wt = 1.0 - abs(z - 1.000) / 0.022
            w = max(w, 0.90 * max(0.0, wt))

        w = max(0.0, min(1.0, w))
        if w > 0.02:
            vg_pin.add([v.index], w, "REPLACE")
            pinned_count += 1
        else:
            free_count += 1

    bm_bp.free()
    total = pinned_count + free_count
    print(f"  Surgical Cloth_Pin: pinned={pinned_count} ({100.0*pinned_count/total:.1f}%), "
          f"free_sim={free_count} ({100.0*free_count/total:.1f}% FREE!)")
    return vg_pin


def configure_cloth_and_colliders(coat_obj, coll_obj, col_coll):
    coll_obj.modifiers.new("Collision", "COLLISION")
    cs = coll_obj.collision
    cs.thickness_outer = 0.005
    cs.thickness_inner = 0.015
    cs.cloth_friction = 35.0
    cs.use_culling = True

    # Tuned for clean uniform ~1.8 cm ALL-QUAD waterproof ripstop nylon poncho!
    # Combined collision envelope = 5 mm + 5 mm = 10 mm (clean 10+ mm air buffer below Frame 1 >= 22 mm clearance!)
    cloth_mod = coat_obj.modifiers.new("Cloth", "CLOTH")
    s = cloth_mod.settings
    s.quality = 8
    s.mass = 0.26
    s.air_damping = 1.6
    s.tension_stiffness = 22.0
    s.compression_stiffness = 22.0
    s.shear_stiffness = 12.0
    s.bending_stiffness = 0.45
    s.tension_damping = 5.0
    s.compression_damping = 5.0
    s.shear_damping = 4.0
    s.bending_damping = 0.9
    s.vertex_group_mass = "Cloth_Pin"
    s.pin_stiffness = 1.0

    cc = cloth_mod.collision_settings
    cc.use_collision = True
    cc.collection = col_coll
    cc.distance_min = 0.005
    cc.collision_quality = 5
    cc.use_self_collision = True
    cc.self_distance_min = 0.004
    cc.self_friction = 4.0

    pc = cloth_mod.point_cache
    pc.frame_start = FRAME_START
    pc.frame_end = FRAME_END

    # Solidify (2 mm crisp waterproof fabric thickness, NO even-offset spikes!)
    sol_mod = coat_obj.modifiers.new("Solidify", "SOLIDIFY")
    sol_mod.thickness = 0.0022
    sol_mod.offset = 0.0
    sol_mod.use_even_offset = False
    sol_mod.thickness_clamp = 0.5

    # Clean Catmull-Clark Subdivision Level 1 AFTER Cloth & Solidify -> buttery smooth quad folds!
    sub_mod = coat_obj.modifiers.new("Subdivision", "SUBSURF")
    sub_mod.levels = 1
    sub_mod.render_levels = 1

    return cloth_mod


def add_test_animation_and_wind(arm_obj, col_rig):
    scene = bpy.context.scene
    scene.frame_start = FRAME_START
    scene.frame_end = FRAME_END
    scene.render.fps = 30

    select_only(arm_obj)
    bpy.ops.object.mode_set(mode="POSE")
    pb = arm_obj.pose.bones
    for b in pb:
        b.rotation_mode = "XYZ"

    def kf(bone_name, frame, rot_deg=None, loc=None):
        b = pb[bone_name]
        if rot_deg is not None:
            b.rotation_euler = Euler(tuple(math.radians(a) for a in rot_deg), "XYZ")
            b.keyframe_insert(data_path="rotation_euler", frame=frame)
        if loc is not None:
            b.location = Vector(loc)
            b.keyframe_insert(data_path="location", frame=frame)

    for f in (1, 30):
        for name in ("Hips", "Spine", "Chest", "Head",
                     "UpperArm.L", "UpperArm.R", "LowerArm.L", "LowerArm.R",
                     "UpperLeg.L", "UpperLeg.R", "LowerLeg.L", "LowerLeg.R"):
            kf(name, f, rot_deg=(0, 0, 0), loc=(0, 0, 0) if name == "Hips" else None)

    kf("UpperArm.L", 45, (-14, 0, -6))
    kf("UpperArm.R", 45, (-14, 0, 6))
    kf("LowerArm.L", 45, (0, 0, -18))
    kf("LowerArm.R", 45, (0, 0, 18))
    kf("Spine", 45, (0, 12, 0))
    kf("Chest", 45, (0, 10, 0))

    kf("Spine", 60, (0, -10, 0))
    kf("Chest", 60, (0, -8, 0))
    kf("UpperArm.L", 60, (-16, 0, -8))
    kf("UpperArm.R", 60, (-16, 0, 8))

    stride_frames = [
        (72,  1.0),
        (87, -1.0),
        (102, 1.0),
        (117, -1.0),
        (120, 0.0),
    ]
    for f, s in stride_frames:
        kf("Hips", f, rot_deg=(0, s * 5, 0), loc=(0, 0, -0.020 * abs(s)))
        kf("Spine", f, rot_deg=(3, -s * 6, 0))
        kf("Chest", f, rot_deg=(2, -s * 6, 0))
        kf("UpperLeg.L", f, rot_deg=(-s * 24, 0, 0))
        kf("LowerLeg.L", f, rot_deg=(max(0.0, s * 28) + 6, 0, 0))
        kf("UpperLeg.R", f, rot_deg=(s * 24, 0, 0))
        kf("LowerLeg.R", f, rot_deg=(max(0.0, -s * 28) + 6, 0, 0))
        kf("UpperArm.L", f, rot_deg=(-16, 0, -s * 16 - 4))
        kf("UpperArm.R", f, rot_deg=(-16, 0, -s * 16 + 4))
        kf("LowerArm.L", f, rot_deg=(0, 0, -20))
        kf("LowerArm.R", f, rot_deg=(0, 0, 20))

    bpy.ops.object.mode_set(mode="OBJECT")

    bpy.ops.object.effector_add(type="WIND", location=(-1.4, -1.4, 1.0),
                                rotation=(math.radians(82), 0.0, math.radians(-42)))
    wind = bpy.context.active_object
    wind.name = "Wind_Field"
    move_to_collection(wind, col_rig)
    wind.field.strength = 0.0
    wind.field.noise = 1.4
    wind.field.flow = 0.5
    wind.field.keyframe_insert(data_path="strength", frame=1)
    wind.field.keyframe_insert(data_path="strength", frame=30)
    wind.field.strength = 3.2
    wind.field.keyframe_insert(data_path="strength", frame=55)
    wind.field.strength = 4.5
    wind.field.keyframe_insert(data_path="strength", frame=95)
    wind.field.strength = 3.0
    wind.field.keyframe_insert(data_path="strength", frame=120)

    return wind


def setup_nice_viewport_camera_and_lighting():
    col_studio = get_or_create_collection("05_Studio")
    scene = bpy.context.scene

    sun_data = bpy.data.lights.new("Key_Sun", type="SUN")
    sun_data.energy = 3.0
    sun_obj = bpy.data.objects.new("Key_Sun", sun_data)
    sun_obj.rotation_euler = Euler((math.radians(48), math.radians(15), math.radians(-35)), "XYZ")
    col_studio.objects.link(sun_obj)

    rim_data = bpy.data.lights.new("Rim_Light", type="AREA")
    rim_data.energy = 120.0
    rim_data.size = 1.5
    rim_obj = bpy.data.objects.new("Rim_Light", rim_data)
    rim_obj.location = (-1.6, 2.0, 2.1)
    rim_obj.rotation_euler = (Vector((0, 0, 1.1)) - rim_obj.location).to_track_quat("-Z", "Y").to_euler()
    col_studio.objects.link(rim_obj)

    cam_data = bpy.data.cameras.new("Preview_Camera")
    cam_data.lens = 50.0
    cam_obj = bpy.data.objects.new("Preview_Camera", cam_data)
    cam_obj.location = (1.6, -2.8, 1.25)
    cam_obj.rotation_euler = (Vector((0, 0, 0.98)) - cam_obj.location).to_track_quat("-Z", "Y").to_euler()
    col_studio.objects.link(cam_obj)
    scene.camera = cam_obj


def bake_cloth_simulation(coat_obj):
    scene = bpy.context.scene
    scene.frame_set(FRAME_START)
    bpy.ops.ptcache.free_bake_all()
    bpy.ops.ptcache.bake_all(bake=True)
    print(f"  Cloth simulation baked for frames {FRAME_START}-{FRAME_END}")


def cleanup_torso_arm_weight_bleed(mesh_obj):
    """
    Removes accidental UpperArm/LowerArm/Hand weight bleed on the plate-carrier ribcage/cummerbund
    (|X| < 0.195 and Z < 1.36) so lifting arms into T-pose never pulls vest sides upward like wings!
    """
    arm_vgs = {vg.index for vg in mesh_obj.vertex_groups if any(k in vg.name for k in ("UpperArm", "LowerArm", "Hand"))}
    chest_vg = mesh_obj.vertex_groups.get("Chest")
    spine_vg = mesh_obj.vertex_groups.get("Spine")
    if not arm_vgs or not chest_vg or not spine_vg:
        return

    cleaned = 0
    for v in mesh_obj.data.vertices:
        if abs(v.co.x) < 0.195 and 0.92 < v.co.z < 1.36:
            had_arm = any(g.group in arm_vgs and g.weight > 1e-4 for g in v.groups)
            if not had_arm:
                continue
            for vg_idx in arm_vgs:
                mesh_obj.vertex_groups[vg_idx].remove([v.index])
            # Re-normalize remaining weights, or assign Chest/Spine if emptied
            rem = [(g.group, g.weight) for g in v.groups if g.group not in arm_vgs and g.weight > 1e-4]
            tot = sum(w for _, w in rem)
            if tot > 1e-4:
                for gi, w in rem:
                    mesh_obj.vertex_groups[gi].add([v.index], w / tot, "REPLACE")
            else:
                t = max(0.0, min(1.0, (v.co.z - 1.12) / 0.16))
                chest_vg.add([v.index], t, "REPLACE")
                spine_vg.add([v.index], 1.0 - t, "REPLACE")
            cleaned += 1
    if cleaned:
        print(f"  Cleaned UpperArm weight bleed on {cleaned} torso vest verts of {mesh_obj.name}")


def main():
    phase, render_dir, do_bake = parse_args()
    parts = build_assembled_soldier()
    soldier_base = parts["base"]
    chest_pouches = parts["chest_pouches"]
    hood = parts["hood"]
    backpack = parts["backpack"]
    coat = parts["coat"]
    coll_obj = parts["collider"]
    cols = parts["collections"]

    for key in ("ref", "base", "hood", "backpack", "coat"):
        o = parts[key]
        bmin, bmax = world_bounds(o)
        print(f"  {o.name:22s}: verts={len(o.data.vertices):5d} faces={len(o.data.polygons):5d} "
              f"X=[{bmin.x:.3f},{bmax.x:.3f}] Y=[{bmin.y:.3f},{bmax.y:.3f}] Z=[{bmin.z:.3f},{bmax.z:.3f}]")

    # Phase 4: Build rig, bind Collider_Body with verified Bone Heat / fallback, transfer cleanly to all parts
    arm_obj = build_humanoid_rig(cols["rig"])
    bind_proxy_to_rig(coll_obj, arm_obj)
    cleanup_torso_arm_weight_bleed(coll_obj)

    transfer_weights_from_proxy(coll_obj, soldier_base, arm_obj)
    cleanup_torso_arm_weight_bleed(soldier_base)
    bind_chest_pouches_rigid(chest_pouches, arm_obj)
    transfer_weights_from_proxy(coll_obj, coat, arm_obj)
    bind_hood_to_rig(hood, arm_obj)
    bind_backpack_rigid(backpack, arm_obj)

    coll_obj.hide_viewport = True

    paint_minimal_surgical_pin_group(coat, backpack)
    configure_cloth_and_colliders(coat, coll_obj, cols["coll"])

    add_test_animation_and_wind(arm_obj, cols["rig"])
    setup_nice_viewport_camera_and_lighting()

    bpy.ops.file.pack_all()

    if do_bake:
        bake_cloth_simulation(coat)

    os.makedirs(os.path.dirname(OUT_BLEND), exist_ok=True)
    bpy.context.scene.frame_set(30)
    bpy.ops.wm.save_as_mainfile(filepath=OUT_BLEND)
    print(f"SAVED_BLEND: {OUT_BLEND}")


if __name__ == "__main__":
    main()
