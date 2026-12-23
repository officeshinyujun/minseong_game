"""Build the low-poly Monster (tall, thin, hunched, long arms) and export it as FBX for Roblox.

Run:  blender --background --python assets/blender/build_monster.py

Geometry is authored directly in Roblox axes (Y up, front = +Z), then rotated into Blender
space (Z-up, front = -Y).  The FBX exporter uses axis_forward='-Z', axis_up='Y' so the file is
Y-up with the monster facing +Z.  1 Blender unit = 1 stud, origin = floor between the feet.
"""
import math
import os
import random

import bmesh
import bpy
from mathutils import Matrix, Vector

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
FBX_PATH = os.path.join(ROOT, "assets", "export", "Monster_LowPoly.fbx")
PNG_PATH = os.path.join(ROOT, "assets", "preview", "monster.png")

HEIGHT_SCALE = 0.92
rng = random.Random(666)
TO_BLENDER = Matrix(((1, 0, 0, 0), (0, 0, -1, 0), (0, 1, 0, 0), (0, 0, 0, 1)))  # (x,y,z)->(x,-z,y)


def jitter_verts(verts, amt):
    for v in verts:
        v.co += Vector((rng.uniform(-amt, amt), rng.uniform(-amt, amt), rng.uniform(-amt, amt)))


def limb(bm, a, b, r0, r1=None, sides=5, jitter=0.04, cap=True):
    """Tapered prism from a to b (r1=0 gives a spike)."""
    a, b = Vector(a), Vector(b)
    r1 = r0 if r1 is None else r1
    if r1 != 0:                      # spikes keep their size, limbs get a bit more body
        r0, r1 = r0 * 1.3, r1 * 1.3
    d = b - a
    res = bmesh.ops.create_cone(bm, cap_ends=cap, cap_tris=False, segments=sides,
                                radius1=r0, radius2=r1, depth=d.length)
    verts = res["verts"]
    q = Vector((0, 0, 1)).rotation_difference(d.normalized())
    # random twist so the facets of neighbouring pieces do not line up
    twist = Matrix.Rotation(rng.uniform(0, math.tau), 4, "Z")
    bmesh.ops.transform(bm, matrix=Matrix.Translation((a + b) / 2) @ q.to_matrix().to_4x4() @ twist, verts=verts)
    jitter_verts(verts, jitter)
    return verts


def spike(bm, base, tip, r, sides=3, jitter=0.03):
    return limb(bm, base, tip, r, 0.0, sides=sides, jitter=jitter)


def blob(bm, center, radii, jitter=0.1):
    """Crude icosphere (12 verts / 20 faces) scaled to radii and roughened."""
    res = bmesh.ops.create_icosphere(bm, subdivisions=1, radius=1.0)
    verts = res["verts"]
    bmesh.ops.scale(bm, vec=Vector(radii), verts=verts)
    jitter_verts(verts, jitter)
    bmesh.ops.translate(bm, vec=Vector(center), verts=verts)
    return verts


def build_monster():
    bm = bmesh.new()

    for s in (-1, 1):
        # ---- legs (thin, bent, spidery)
        hip, knee, ankle, toe = (s * 0.5, 3.9, -0.3), (s * 0.65, 2.1, 0.45), (s * 0.55, 0.4, -0.2), (s * 0.55, 0.0, 0.8)
        limb(bm, hip, knee, 0.27, 0.2)
        limb(bm, knee, ankle, 0.2, 0.12)
        limb(bm, ankle, toe, 0.15, 0.05, sides=4)
        for dx in (-0.15, 0.15):
            spike(bm, (s * 0.55 + dx, 0.12, 0.7), (s * 0.55 + dx * 2.2, 0.0, 1.45), 0.07)
        spike(bm, (s * 0.65, 2.1, 0.45), (s * 0.7, 2.25, 1.35), 0.14)      # knee spike (forward)

        # ---- arms (very long, hands almost at the floor)
        sh = (s * 0.8, 6.35, 0.5)
        el = (s * 1.3, 4.3, 0.95 + 0.1 * s)
        wr = (s * 1.15, 2.1, 1.75)
        hand = (s * 1.1, 1.3 if s > 0 else 0.9, 2.0)
        limb(bm, sh, el, 0.24, 0.17)
        limb(bm, el, wr, 0.17, 0.1)
        limb(bm, wr, hand, 0.14, 0.09, sides=4)
        spike(bm, el, (s * 1.9, 4.6, 0.1), 0.15)                           # elbow spike (back/out)
        spike(bm, sh, (s * 1.7, 7.0, -0.2), 0.2)                           # shoulder spike
        for k, dx in enumerate((-0.3, -0.1, 0.1, 0.3)):                        # long claws
            drop = 1.25 + 0.15 * k
            spike(bm, (hand[0] + dx, hand[1], hand[2]), (hand[0] + dx * 1.6, max(0.05, hand[1] - drop), hand[2] + 0.5 + 0.2 * k), 0.07, sides=3)
        # tattered strips hanging off the forearm
        for k in (0.25, 0.6):
            base = Vector(el).lerp(Vector(wr), k)
            spike(bm, base, base + Vector((s * 0.1, -1.4 - k, 0.15)), 0.1)

    # ---- pelvis + torso (hunched: chest leans far forward of the hips)
    limb(bm, (0, 3.9, -0.35), (0, 4.5, -0.25), 0.6, 0.55, sides=6)
    limb(bm, (0, 4.4, -0.3), (0, 6.4, 0.7), 0.5, 0.72, sides=6, jitter=0.07)
    blob(bm, (0, 6.6, 0.15), (1.0, 0.7, 0.8), jitter=0.12)                # shoulder hump
    # waist rags
    for dx, dz, ln in ((-0.5, 0.2, 1.7), (0.0, 0.5, 2.1), (0.45, 0.1, 1.5), (-0.2, -0.5, 1.9), (0.3, -0.55, 1.6)):
        spike(bm, (dx, 4.0, dz), (dx * 1.2, 4.0 - ln, dz + 0.1), 0.13)
    # ragged shroud: long torn strips hanging from the shoulder hump
    for dx, ln, dz in ((-0.8, 3.0, -0.5), (-0.45, 3.8, -0.8), (-0.1, 2.6, -1.0), (0.3, 3.4, -0.9),
                       (0.65, 2.4, -0.6), (0.95, 3.1, -0.3), (0.0, 4.2, -1.2)):
        spike(bm, (dx, 6.5, -0.2 + dz * 0.3), (dx * 1.3, 6.5 - ln, -0.6 + dz), 0.2)
    # spine spikes
    for i in range(5):
        t = i / 4
        y = 4.9 + 2.2 * t
        z = -0.55 + 0.35 * t
        spike(bm, (0, y, z), (0, y + 0.5 + 0.2 * t, z - 0.9 - 0.2 * (1 - t)), 0.14 - 0.02 * i)
    # rib spikes
    for s in (-1, 1):
        for y, z in ((5.2, 0.2), (5.7, 0.4), (6.1, 0.6)):
            spike(bm, (s * 0.5, y, z), (s * 1.05, y - 0.3, z + 0.25), 0.06)

    # ---- neck + head (long, faceless, jagged crown)
    limb(bm, (0, 6.5, 0.8), (0, 6.95, 2.0), 0.3, 0.24)
    hc = Vector((0, 7.0, 2.3))
    blob(bm, hc, (0.42, 0.72, 0.55), jitter=0.12)
    for dx, dz, h in ((-0.25, -0.1, 0.85), (0.0, -0.3, 1.05), (0.25, -0.05, 0.8), (-0.12, 0.2, 0.6), (0.14, 0.25, 0.55)):
        spike(bm, hc + Vector((dx, 0.55, dz)), hc + Vector((dx * 1.6, 0.55 + h, dz - 0.35)), 0.14, jitter=0.04)
    spike(bm, hc + Vector((0, -0.4, 0.25)), hc + Vector((0.05, -1.4, 0.55)), 0.2, sides=4)   # drooping jaw shard

    # fit to ~8 studs tall, feet exactly on the floor
    bmesh.ops.scale(bm, vec=Vector((HEIGHT_SCALE,) * 3), verts=bm.verts[:])
    bmesh.ops.translate(bm, vec=Vector((0, -min(v.co.y for v in bm.verts), 0)), verts=bm.verts[:])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    bmesh.ops.transform(bm, matrix=TO_BLENDER, verts=bm.verts[:])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    mesh = bpy.data.meshes.new("Monster")
    bm.to_mesh(mesh)
    bm.free()
    for p in mesh.polygons:
        p.use_smooth = False
    obj = bpy.data.objects.new("Monster", mesh)
    bpy.context.scene.collection.objects.link(obj)
    mat = bpy.data.materials.new("Monster_Mat")
    mat.diffuse_color = (0.10, 0.10, 0.11, 1)
    mesh.materials.append(mat)
    return obj


def render(path, loc, target, lens=50, res=(1280, 720)):
    sc = bpy.context.scene
    cam_data = bpy.data.cameras.new("cam")
    cam_data.lens = lens
    cam = bpy.data.objects.new("cam", cam_data)
    sc.collection.objects.link(cam)
    cam.location = loc
    cam.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    sc.camera = cam
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.resolution_percentage = 100
    sc.render.engine = "BLENDER_WORKBENCH"
    sh = sc.display.shading
    sh.light = "STUDIO"
    sh.color_type = "MATERIAL"
    sh.show_object_outline = True
    sh.object_outline_color = (0, 0, 0)
    sc.display.render_aa = "8"
    sc.view_settings.view_transform = "Standard"
    sc.world = bpy.data.worlds.new("w")
    sc.world.color = (0.62, 0.64, 0.68)
    sc.render.filepath = path
    sc.render.image_settings.file_format = "PNG"
    bpy.ops.render.render(write_still=True)


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.unit_settings.system = "NONE"  # per Roblox docs: Unit System None
    sc.unit_settings.scale_length = 1.0
    obj = build_monster()
    tris = len(obj.data.polygons)
    print("TRIS Monster", tris)
    assert tris < 1500, "triangle budget exceeded"

    os.makedirs(os.path.dirname(FBX_PATH), exist_ok=True)
    os.makedirs(os.path.dirname(PNG_PATH), exist_ok=True)
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.fbx(
        filepath=FBX_PATH, use_selection=True, object_types={"MESH"},
        axis_forward="-Z", axis_up="Y", global_scale=1.0,
        apply_unit_scale=True, apply_scale_options="FBX_SCALE_UNITS",
        bake_space_transform=True, mesh_smooth_type="FACE",
        use_mesh_modifiers=True, add_leaf_bones=False, path_mode="AUTO")
    print("EXPORTED", FBX_PATH)
    # 3/4 view from front-right (front is Blender -Y)
    render(PNG_PATH, (10.0, -16.0, 4.8), (0, 0.3, 4.2), lens=35)
    print("RENDERED")


main()
