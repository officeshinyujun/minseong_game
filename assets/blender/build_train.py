"""Build the low-poly Subway Train and export it as FBX for Roblox.

Run:  blender --background --python assets/blender/build_train.py

Geometry is authored directly in Roblox axes (X width, Y up, Z length, front = +Z),
then rotated into Blender space (Z-up, front = -Y).  The FBX exporter is told
axis_forward='-Z', axis_up='Y' so the file ends up Y-up with the front at +Z.
1 Blender unit = 1 Roblox stud.  Origin = underside of the floor, centred.
"""
import math
import os
import random

import bmesh
import bpy
from mathutils import Matrix, Vector

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
FBX_PATH = os.path.join(ROOT, "assets", "export", "SubwayTrain_LowPoly.fbx")
PNG_PATH = os.path.join(ROOT, "assets", "preview", "train.png")

# ---- dimensions (match src/ServerScriptService/BuildSubwayTrain.server.luau) ----
HW = 6.3            # shell half width (ribs / roof eave reach 6.5 -> 13 studs total)
HL = 25.6           # shell half length (bumpers / lamps reach 26 -> 52 studs total)
FLOOR_T = 0.8
ROOF_BOT = 8.7
ROOF_TOP = 9.5
WALL_T = 0.6
DOOR_Z = (-6.0, 14.0)   # door centres along Z (Roblox space)
DOOR_HALF = 4.2         # opening 8.4 wide

rng = random.Random(1337)

# Roblox (x, y, z) -> Blender (x, -z, y): proper rotation, front (+Z) -> Blender -Y
TO_BLENDER = Matrix(((1, 0, 0, 0), (0, 0, -1, 0), (0, 1, 0, 0), (0, 0, 0, 1)))


# ---------------------------------------------------------------- mesh helpers
def jitter_verts(verts, amt):
    if amt <= 0:
        return
    for v in verts:
        v.co += Vector((rng.uniform(-amt, amt), rng.uniform(-amt, amt), rng.uniform(-amt, amt)))


def place(bm, verts, center, rot_deg=(0, 0, 0), pivot=None):
    """Rotate (about pivot, default center) then it is already positioned at center."""
    if any(rot_deg):
        p = Vector(pivot if pivot is not None else center)
        m = (Matrix.Translation(p)
             @ Matrix.Rotation(math.radians(rot_deg[2]), 4, "Z")
             @ Matrix.Rotation(math.radians(rot_deg[1]), 4, "Y")
             @ Matrix.Rotation(math.radians(rot_deg[0]), 4, "X")
             @ Matrix.Translation(-p))
        bmesh.ops.transform(bm, matrix=m, verts=verts)


def box(bm, lo, hi, chamfer=0.0, jitter=0.0, rot=(0, 0, 0), pivot=None):
    """Axis-aligned box from lo to hi (Roblox space), optional chamfer + tilt."""
    lo, hi = Vector(lo), Vector(hi)
    c = (lo + hi) / 2
    s = hi - lo
    res = bmesh.ops.create_cube(bm, size=1.0)
    verts = res["verts"]
    bmesh.ops.scale(bm, vec=s, verts=verts)
    bmesh.ops.translate(bm, vec=c, verts=verts)
    if chamfer > 0:
        geom = list({e for v in verts for e in v.link_edges}) + verts
        out = bmesh.ops.bevel(bm, geom=geom, offset=min(chamfer, min(s) * 0.45),
                              offset_type="OFFSET", segments=1, affect="EDGES")
        verts = list({v for f in out["faces"] for v in f.verts} | set(verts))
        verts = [v for v in verts if v.is_valid]
    jitter_verts(verts, jitter)
    place(bm, verts, c, rot, pivot)
    return verts


def prism(bm, a, b, r0, r1=None, sides=6, jitter=0.0, cap=True):
    """Tapered prism from point a to point b (Roblox space)."""
    a, b = Vector(a), Vector(b)
    r1 = r0 if r1 is None else r1
    d = b - a
    res = bmesh.ops.create_cone(bm, cap_ends=cap, cap_tris=False, segments=sides,
                                radius1=r0, radius2=r1, depth=d.length)
    verts = res["verts"]
    q = Vector((0, 0, 1)).rotation_difference(d.normalized())
    bmesh.ops.transform(bm, matrix=Matrix.Translation((a + b) / 2) @ q.to_matrix().to_4x4(), verts=verts)
    jitter_verts(verts, jitter)
    return verts


def profile_extrude(bm, pts, z0, z1):
    """Extrude a CCW (x, y) profile along Z."""
    n = len(pts)
    v0 = [bm.verts.new((x, y, z0)) for x, y in pts]
    v1 = [bm.verts.new((x, y, z1)) for x, y in pts]
    bm.faces.new(v1)
    bm.faces.new(list(reversed(v0)))
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((v0[i], v0[j], v1[j], v1[i]))


def finish(name, bm, color):
    """Rotate to Blender space, fix normals, triangulate, make a flat-shaded object."""
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    bmesh.ops.transform(bm, matrix=TO_BLENDER, verts=bm.verts[:])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    for p in mesh.polygons:
        p.use_smooth = False
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    mat = bpy.data.materials.new("Train_" + name)
    mat.diffuse_color = color
    mesh.materials.append(mat)
    return obj


# --------------------------------------------------------------------- layout
SPANS_WALL = [(-HL + 0.8, DOOR_Z[0] - DOOR_HALF),
              (DOOR_Z[0] + DOOR_HALF, DOOR_Z[1] - DOOR_HALF),
              (DOOR_Z[1] + DOOR_HALF, HL - 0.8)]
SPANS_SEAT = [(-24.4, DOOR_Z[0] - DOOR_HALF - 0.6),
              (DOOR_Z[0] + DOOR_HALF + 0.6, DOOR_Z[1] - DOOR_HALF - 0.6),
              (DOOR_Z[1] + DOOR_HALF + 0.6, 24.2)]


def build_body():
    bm = bmesh.new()
    # floor + roof
    box(bm, (-HW, 0, -HL), (HW, FLOOR_T, HL), chamfer=0.18)
    profile_extrude(bm, [(-6.5, ROOF_BOT), (6.5, ROOF_BOT), (6.5, 9.0), (5.0, ROOF_TOP),
                         (-5.0, ROOF_TOP), (-6.5, 9.0)], -HL, HL)
    # end walls
    for sz in (-1, 1):
        z0, z1 = sorted((sz * (HL - 0.8), sz * HL))
        box(bm, (-HW, FLOOR_T, z0), (HW, ROOF_BOT, z1), chamfer=0.1)
    # side walls (with door openings) + vertical ribs + dent patches
    for sx in (-1, 1):
        for (za, zb) in SPANS_WALL:
            x0, x1 = sorted((sx * (HW - WALL_T), sx * HW))
            box(bm, (x0, FLOOR_T, za), (x1, ROOF_BOT, zb), chamfer=0.1)
            ln = zb - za
            zs = [za + 0.35, zb - 0.35]
            inner = max(0, round(ln / 4.5) - 1)
            for k in range(inner):
                zs.append(za + ln * (k + 1) / (inner + 1))
            for z in zs:
                x0, x1 = sorted((sx * (HW - 0.05), sx * 6.5))
                box(bm, (x0, FLOOR_T + 0.2, z - 0.25), (x1, ROOF_BOT - 0.2, z + 0.25),
                    jitter=0.025)
        for i in range(6):  # beat-up patch plates / dents
            za, zb = rng.choice(SPANS_WALL)
            z = rng.uniform(za + 1.0, zb - 1.0)
            y = rng.uniform(1.6, 7.0)
            w, h = rng.uniform(1.0, 2.0), rng.uniform(0.9, 1.9)
            xo = sx * (HW + 0.05)
            x0, x1 = sorted((xo - sx * 0.1, xo + sx * 0.12))
            box(bm, (x0, y - h / 2, z - w / 2), (x1, y + h / 2, z + w / 2),
                jitter=0.04, rot=(rng.uniform(-6, 6), 0, rng.uniform(-6, 6)))
    # cab windows (frame ring; the pane itself is in the Glass object)
    for sz, (fx, y0, y1) in ((1, (5.4, 4.7, 7.6)), (-1, (3.2, 5.0, 7.4))):
        zl, zh = sorted((sz * (HL - 0.05), sz * (HL + 0.35)))
        bt = 0.4
        box(bm, (-fx, y0, zl), (fx, y0 + bt, zh), chamfer=0.06)
        box(bm, (-fx, y1 - bt, zl), (fx, y1, zh), chamfer=0.06)
        box(bm, (-fx, y0 + bt, zl), (-fx + bt, y1 - bt, zh), chamfer=0.06)
        box(bm, (fx - bt, y0 + bt, zl), (fx, y1 - bt, zh), chamfer=0.06)
    # roof boxes (AC units, vents, conduit)
    for z in (-14.0, 3.0, 19.0):
        box(bm, (-2.4, ROOF_TOP - 0.1, z - 3.0), (2.4, ROOF_TOP + 0.75, z + 3.0), chamfer=0.18, jitter=0.03)
        box(bm, (-1.5, ROOF_TOP + 0.7, z - 2.0), (1.5, ROOF_TOP + 0.95, z + 2.0), chamfer=0.1)
    box(bm, (-0.3, ROOF_TOP - 0.1, -24.0), (0.3, ROOF_TOP + 0.2, 24.0), chamfer=0.05)
    for z in (-9.0, 9.0, 12.5):
        box(bm, (-4.0, ROOF_TOP - 0.1, z - 0.8), (-3.0, ROOF_TOP + 0.45, z + 0.8), chamfer=0.08, jitter=0.03,
            rot=(0, rng.uniform(-10, 10), 0))
    return finish("Body", bm, (0.30, 0.33, 0.37, 1))


def build_interior():
    bm = bmesh.new()
    for sx in (-1, 1):
        for (za, zb) in SPANS_SEAT:
            wall = sx * (HW - WALL_T)
            xa, xb = sorted((wall, sx * 3.7))
            xc, xd = sorted((wall, sx * 4.1))
            box(bm, (xc, FLOOR_T, za), (xd, 1.4, zb), chamfer=0.06)                   # base
            box(bm, (xa, 1.4, za), (xb, 2.0, zb), chamfer=0.14, jitter=0.02)          # cushion
            bx0, bx1 = sorted((sx * 5.2, sx * 5.62))
            box(bm, (bx0, 2.0, za + 0.1), (bx1, 3.8, zb - 0.1), chamfer=0.1, jitter=0.02,
                rot=(0, 0, -8 * sx), pivot=(sx * 5.4, 2.0, (za + zb) / 2))            # backrest
            zc = (za + zb) / 2
            for zp in ([zc] if zb - za < 9 else [za + 1.2, zb - 1.2]):               # grab poles
                prism(bm, (sx * 3.4, FLOOR_T, zp), (sx * 3.4, ROOF_BOT, zp), 0.14, sides=6)
        box(bm, (sx * 3.4 - 0.1, 7.8, -24.0), (sx * 3.4 + 0.1, 8.0, 24.0), chamfer=0.03)  # ceiling rail
    return finish("Interior", bm, (0.30, 0.20, 0.17, 1))


def build_doors():
    bm = bmesh.new()
    for sx in (-1, 1):
        for zc in DOOR_Z:
            x0, x1 = sorted((sx * 5.775, sx * 6.225))
            # threshold plate
            a, b = sorted((sx * 5.5, sx * 6.4))
            box(bm, (a, FLOOR_T, zc - DOOR_HALF), (b, 0.95, zc + DOOR_HALF), chamfer=0.05)
            for (za, zb) in ((zc - 4.15, zc - 0.05), (zc + 0.05, zc + 4.15)):
                box(bm, (x0, 0.95, za), (x1, ROOF_BOT, zb), chamfer=0.1, jitter=0.015)
                a, b = sorted((sx * 6.2, sx * 6.32))                                   # lower raised panel
                box(bm, (a, 1.4, za + 0.4), (b, 4.2, zb - 0.4), jitter=0.015)
                box(bm, (a, 7.6, za + 0.4), (b, 8.2, zb - 0.4))                      # top strip
    return finish("Doors", bm, (0.45, 0.50, 0.55, 1))


def build_glass():
    bm = bmesh.new()
    for sx in (-1, 1):
        for zc in DOOR_Z:
            a, b = sorted((sx * 5.74, sx * 6.26))
            for (za, zb) in ((zc - 4.15, zc - 0.05), (zc + 0.05, zc + 4.15)):
                box(bm, (a, 4.7, za + 0.5), (b, 7.4, zb - 0.5))
    box(bm, (-5.0, 5.1, HL + 0.05), (5.0, 7.2, HL + 0.15))
    box(bm, (-2.8, 5.4, -HL - 0.15), (2.8, 7.0, -HL - 0.05))
    return finish("Glass", bm, (0.35, 0.50, 0.58, 1))


def build_undercarriage():
    bm = bmesh.new()
    # bumpers + couplers
    for sz in (-1, 1):
        zl, zh = sorted((sz * (HL - 0.05), sz * (HL + 0.4)))
        box(bm, (-5.6, -0.1, zl), (5.6, 1.0, zh), chamfer=0.12, jitter=0.02)
        box(bm, (-0.5, -0.55, zl), (0.5, 0.1, zh), chamfer=0.06)
    # side skirts
    for sx in (-1, 1):
        a, b = sorted((sx * 5.6, sx * 6.0))
        for (z0, z1) in ((-12.5, -2.5), (3.0, 12.5)):
            box(bm, (a, -0.3, z0), (b, 0.0, z1), chamfer=0.05)
    # underfloor equipment
    for (x, z0, z1) in ((3.0, -11.0, -5.0), (-3.0, 2.0, 9.0), (2.4, 4.5, 9.5)):
        box(bm, (x - 1.3, -1.0, z0), (x + 1.3, 0.0, z1), chamfer=0.1, jitter=0.03)
    prism(bm, (0, -0.75, -9.5), (0, -0.75, 0.5), 0.8, sides=7, jitter=0.02)
    # bogies
    for zb in (-17.0, 17.0):
        for sx in (-1, 1):
            a, b = sorted((sx * 2.9, sx * 3.4))
            box(bm, (a, -0.6, zb - 2.6), (b, -0.05, zb + 2.6), chamfer=0.06)           # side beam
            for dz in (-1.8, 1.8):
                wa, wb = sx * 3.45, sx * 4.0
                prism(bm, (wa, -0.4, zb + dz), (wb, -0.4, zb + dz), 0.95, sides=10)    # wheel
        box(bm, (-3.4, -0.6, zb - 0.4), (3.4, -0.05, zb + 0.4), chamfer=0.06)           # cross beam
        for dz in (-1.8, 1.8):
            prism(bm, (-3.5, -0.4, zb + dz), (3.5, -0.4, zb + dz), 0.2, sides=5)       # axle
    return finish("Undercarriage", bm, (0.10, 0.10, 0.11, 1))


def build_stripe():
    bm = bmesh.new()
    for sx in (-1, 1):
        a, b = sorted((sx * (HW - 0.02), sx * (HW + 0.1)))
        for (za, zb) in SPANS_WALL:
            box(bm, (a, 2.45, za + 0.1), (b, 3.15, zb - 0.1))
    for sz in (-1, 1):
        zl, zh = sorted((sz * (HL - 0.02), sz * (HL + 0.08)))
        box(bm, (-HW, 2.45, zl), (HW, 3.15, zh))
    return finish("Stripe", bm, (0.63, 0.16, 0.16, 1))


def build_lights():
    bm = bmesh.new()
    for z in (-16.0, 0.0, 16.0):                                     # ceiling fixtures
        box(bm, (-1.0, 8.4, z - 3.4), (1.0, ROOF_BOT, z + 3.4), chamfer=0.08)
    for sx in (-1, 1):                                               # headlights (front, +Z)
        box(bm, (sx * 3.2 - 0.5, 1.5, HL), (sx * 3.2 + 0.5, 2.5, HL + 0.4), chamfer=0.1)
        box(bm, (sx * 4.4 - 0.35, 1.8, -HL - 0.3), (sx * 4.4 + 0.35, 2.4, -HL), chamfer=0.05)  # tail lights
    box(bm, (-1.6, 8.0, HL), (1.6, 8.6, HL + 0.35), chamfer=0.08)    # warning lamp
    return finish("Lights", bm, (0.95, 0.90, 0.65, 1))


# ----------------------------------------------------------------- scene/export
def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.unit_settings.system = "NONE"  # per Roblox docs: Unit System None
    sc.unit_settings.scale_length = 1.0


def render(path, loc, target, lens=35, res=(1280, 720), hide=()):
    sc = bpy.context.scene
    for o in sc.objects:
        o.hide_render = o.name in hide
    cam_data = bpy.data.cameras.new("cam")
    cam_data.lens = lens
    cam_data.clip_end = 1000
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
    sc.world.color = (0.55, 0.60, 0.66)
    sc.render.film_transparent = False
    sc.render.filepath = path
    sc.render.image_settings.file_format = "PNG"
    bpy.ops.render.render(write_still=True)
    bpy.data.objects.remove(cam)


def main():
    reset_scene()
    objs = [build_body(), build_interior(), build_doors(), build_glass(),
            build_undercarriage(), build_stripe(), build_lights()]
    tris = 0
    for o in objs:
        n = len(o.data.polygons)
        tris += n
        print("TRIS %-14s %d" % (o.name, n))
    print("TRIS TOTAL", tris)
    assert tris < 6000, "triangle budget exceeded"

    os.makedirs(os.path.dirname(FBX_PATH), exist_ok=True)
    os.makedirs(os.path.dirname(PNG_PATH), exist_ok=True)
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.export_scene.fbx(
        filepath=FBX_PATH, use_selection=True, object_types={"MESH"},
        axis_forward="-Z", axis_up="Y", global_scale=1.0,
        apply_unit_scale=True, apply_scale_options="FBX_SCALE_UNITS",
        bake_space_transform=True, mesh_smooth_type="FACE",
        use_mesh_modifiers=True, add_leaf_bones=False, path_mode="AUTO")
    print("EXPORTED", FBX_PATH)

    # preview: 3/4 view from front-right (front is Blender -Y)
    render(PNG_PATH, (44, -58, 13), (0, -3, 3.5), lens=40)
    print("RENDERED")


main()
