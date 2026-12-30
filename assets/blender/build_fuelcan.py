"""Build the Fuel Can pickup (worn red can with a painted 1024 atlas) and export FBX + previews.

Run:  blender --background --python assets/blender/build_fuelcan.py

Layout follows the part-built can in ItemFactory.BUILDERS.FuelCan: red body with an X emboss on both broad
faces, open carry handle, black spout tilted 35 degrees with a yellow cap. One mesh, one material, one atlas.

Geometry is authored in Roblox axes (Y up, front = +Z) and rotated into Blender space (Z up, front = -Y).
FBX is Y-up, FBX Units Scale, 1 unit = 1 stud. The origin is the CENTRE OF THE BODY BOX (not the floor).
Note: a Roblox MeshPart is centred on its bounding box, so the script prints that centre's offset from
the origin ("BBOX centre"); use it when welding the mesh to the Handle.

The previews are rendered from the exported FBX re-imported into an empty scene, with the material the
importer creates, so they show the real UVs and texture.
Outputs: assets/export/FuelCan.fbx, FuelCan_Texture.png, assets/preview/fuelcan_*.png
"""
import math
import os
import shutil
import tempfile

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
EXPORT = os.path.join(ROOT, "assets", "export")
PREVIEW = os.path.join(ROOT, "assets", "preview")
FBX_PATH = os.path.join(EXPORT, "FuelCan.fbx")
TEX_PATH = os.path.join(EXPORT, "FuelCan_Texture.png")

TEX_SIZE = 1024
TRI_BUDGET = 3000
TO_BLENDER = Matrix(((1, 0, 0, 0), (0, 0, -1, 0), (0, 1, 0, 0), (0, 0, 0, 1)))  # (x,y,z)->(x,-z,y)

# face regions (drive the texture colours)
BODY, RIB, HANDLE, SPOUT, CAP, PLATE = range(6)

# body box
HALF_W, HALF_H, HALF_D = 0.575, 0.725, 0.30     # the weld seam adds SEAM, giving 1.2 x 1.5 x 0.6
SEAM = 0.025
CORNER = 0.16
PANEL_Z = 0.252                                  # floor of the pressed-in panel on both broad faces
LABEL_C = (0.0, -0.03)                           # label plate centre (x, y) on the front
LABEL_HALF = (0.335, 0.245)

SPOUT_BASE = Vector((0.30, 0.715, 0.0))
SPOUT_TILT = math.radians(35.0)
SPOUT_DIR = Vector((math.sin(SPOUT_TILT), math.cos(SPOUT_TILT), 0.0))


# ----------------------------------------------------------------------------- geometry
def rounded_rect(hw, hh, r, seg=5, cx=0.0, cy=0.0):
    pts = []
    corners = ((hw - r, hh - r, 0), (-(hw - r), hh - r, 90), (-(hw - r), -(hh - r), 180), (hw - r, -(hh - r), 270))
    for x, y, a0 in corners:
        for i in range(seg + 1):
            a = math.radians(a0 + 90.0 * i / seg)
            pts.append((cx + x + r * math.cos(a), cy + y + r * math.sin(a)))
    return pts


def loft(bm, layer, loops, region, cap_start=True, cap_end=True):
    """Bridge equally sized vertex loops into one closed shell."""
    rings = [[bm.verts.new(p) for p in loop] for loop in loops]
    n = len(rings[0])
    faces = []
    for a, b in zip(rings, rings[1:]):
        for i in range(n):
            faces.append(bm.faces.new((a[i], a[(i + 1) % n], b[(i + 1) % n], b[i])))
    if cap_start:
        faces.append(bm.faces.new(tuple(reversed(rings[0]))))
    if cap_end:
        faces.append(bm.faces.new(tuple(rings[-1])))
    for f in faces:
        f[layer] = region
    return faces


def body(bm, layer):
    def ring(inset, z):
        return [(x, y, z) for x, y in rounded_rect(HALF_W - inset, HALF_H - inset, max(CORNER - inset, 0.035))]

    front = [(-SEAM, 0.028), (0.0, 0.045), (0.0, 0.230), (0.016, 0.277), (0.058, HALF_D),
             (0.092, HALF_D), (0.122, PANEL_Z)]
    profile = [(i, -z) for i, z in reversed(front)] + front
    loft(bm, layer, [ring(i, z) for i, z in profile], BODY)


def x_outline(cy, half_w, reach_x, reach_y):
    """12-point outline of an X: the union of two crossed bars reaching toward the panel corners."""
    th = math.atan2(reach_y, reach_x)
    length = math.hypot(reach_x, reach_y)
    dirs = [Vector((math.cos(a), math.sin(a))) for a in (th, math.pi - th, math.pi + th, -th)]
    pts = []
    for i, d in enumerate(dirs):
        e = dirs[(i + 1) % 4]
        nd, ne = Vector((-d.y, d.x)), Vector((-e.y, e.x))
        pts.append(d * length - nd * half_w)
        pts.append(d * length + nd * half_w)
        # inner corner: intersection of this arm's left edge with the next arm's right edge
        p, q = nd * half_w, -ne * half_w
        t = ((q.x - p.x) * e.y - (q.y - p.y) * e.x) / (d.x * e.y - d.y * e.x)
        pts.append(p + d * t)
    return [(p.x, cy + p.y) for p in pts]


def ribs(bm, layer):
    for side in (1, -1):
        base = x_outline(0.0, 0.074, 0.385, 0.535)
        top = x_outline(0.0, 0.052, 0.380, 0.530)
        loops = [[(x, y, side * (PANEL_Z - 0.012)) for x, y in base],
                 [(x, y, side * 0.291) for x, y in top]]
        if side < 0:
            loops = [list(reversed(l)) for l in loops]
        loft(bm, layer, loops, RIB, cap_start=False)


def label_plate(bm, layer):
    def ring(inset, z):
        hw, hh = LABEL_HALF
        return [(x, y, z) for x, y in rounded_rect(hw - inset, hh - inset, 0.05 - inset, seg=3,
                                                   cx=LABEL_C[0], cy=LABEL_C[1])]
    loft(bm, layer, [ring(0.0, PANEL_Z - 0.012), ring(0.0, 0.292), ring(0.014, HALF_D)], PLATE, cap_start=False)


def handle(bm, layer):
    """Inverted-U grip swept along a path, open underneath so it reads as a handle."""
    path = [Vector(p) for p in ((-0.465, 0.69), (-0.465, 1.015), (-0.437, 1.095), (-0.360, 1.135),
                                (-0.040, 1.135), (0.035, 1.095), (0.062, 1.015), (0.062, 0.69))]
    u, w = 0.062, 0.135                       # half thickness in the XY plane / half depth along Z
    cu, cw = 0.026, 0.040                     # chamfer
    section = [(u, w - cw), (u - cu, w), (-(u - cu), w), (-u, w - cw),
               (-u, -(w - cw)), (-(u - cu), -w), (u - cu, -w), (u, -(w - cw))]
    loops = []
    for i, p in enumerate(path):
        d0 = (p - path[i - 1]).normalized() if i else (path[1] - p).normalized()
        d1 = (path[i + 1] - p).normalized() if i < len(path) - 1 else d0
        n0, n1 = Vector((-d0.y, d0.x)), Vector((-d1.y, d1.x))
        miter = (n0 + n1) / (1.0 + n0.dot(n1))
        loops.append([(p.x + miter.x * a, p.y + miter.y * a, b) for a, b in section])
    loft(bm, layer, loops, HANDLE)


def lathe(bm, layer, profile, region, segments, ridge=0.0):
    """Revolve (distance along the spout, radius) around the tilted spout axis."""
    side = Vector((SPOUT_DIR.y, -SPOUT_DIR.x, 0.0))
    other = Vector((0.0, 0.0, 1.0))
    loops = []
    for s, r in profile:
        loop = []
        for k in range(segments):
            a = -2.0 * math.pi * k / segments
            rr = r * (1.0 - ridge * (k % 2))
            p = SPOUT_BASE + SPOUT_DIR * s + (side * math.cos(a) + other * math.sin(a)) * rr
            loop.append(tuple(p))
        loops.append(loop)
    loft(bm, layer, loops, region)


def spout(bm, layer):
    # threaded collar welded on the shoulder, then the neck
    lathe(bm, layer, [(-0.06, 0.168), (0.055, 0.168), (0.078, 0.148)], BODY, 16)
    lathe(bm, layer, [(0.04, 0.118), (0.25, 0.108), (0.262, 0.130), (0.300, 0.130), (0.312, 0.105)], SPOUT, 16)
    # knurled cap
    lathe(bm, layer, [(0.295, 0.150), (0.315, 0.168), (0.470, 0.168), (0.495, 0.148)], CAP, 24, ridge=0.10)
    lathe(bm, layer, [(0.480, 0.085), (0.515, 0.085), (0.524, 0.070)], CAP, 12)


def build_mesh():
    bm = bmesh.new()
    layer = bm.faces.layers.int.new("region")
    body(bm, layer)
    ribs(bm, layer)
    label_plate(bm, layer)
    handle(bm, layer)
    spout(bm, layer)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    bmesh.ops.triangulate(bm, faces=bm.faces[:], quad_method="BEAUTY", ngon_method="BEAUTY")
    bmesh.ops.transform(bm, matrix=TO_BLENDER, verts=bm.verts[:])
    bm.normal_update()
    for f in bm.faces:
        f.smooth = True
    for e in bm.edges:
        if len(e.link_faces) == 2:
            e.smooth = e.calc_face_angle(0.0) < math.radians(35)
    mesh = bpy.data.meshes.new("FuelCan")
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new("FuelCan", mesh)
    bpy.context.scene.collection.objects.link(obj)
    return obj


# ----------------------------------------------------------------------------- UV
def unwrap(obj):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(60), island_margin=0.004, area_weight=0.0)
    bpy.ops.object.mode_set(mode="OBJECT")
    # give the label face more texels than the rest so its lettering stays sharp
    uv = obj.data.uv_layers.active.data
    regions = obj.data.attributes["region"].data
    loops = [l for p in obj.data.polygons if regions[p.index].value == PLATE and p.normal.y < -0.9
             for l in p.loop_indices]
    centre = sum((uv[l].uv for l in loops), Vector((0, 0))) / len(loops)
    for l in loops:
        uv[l].uv = centre + (uv[l].uv - centre) * 1.8
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.select_all(action="SELECT")
    bpy.ops.uv.pack_islands(margin=0.006, rotate=True)
    bpy.ops.object.mode_set(mode="OBJECT")


# ----------------------------------------------------------------------------- texture
def rasterise(obj, size):
    """Per texel: Roblox-space position and face region."""
    pos = np.zeros((size, size, 3))
    reg = np.zeros((size, size), dtype=int)
    filled = np.zeros((size, size), dtype=bool)
    mesh = obj.data
    uv = mesh.uv_layers.active.data
    regions = mesh.attributes["region"].data
    for poly in mesh.polygons:
        a, b, c = np.array([[uv[l].uv[0] * size, uv[l].uv[1] * size] for l in poly.loop_indices])
        ps = np.array([(mesh.vertices[v].co.x, mesh.vertices[v].co.z, -mesh.vertices[v].co.y) for v in poly.vertices])
        x0, y0 = np.maximum(np.floor(np.minimum(np.minimum(a, b), c)).astype(int) - 1, 0)
        x1, y1 = np.minimum(np.ceil(np.maximum(np.maximum(a, b), c)).astype(int) + 1, size - 1)
        den = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1])
        if abs(den) < 1e-9 or x1 < x0 or y1 < y0:
            continue
        gx, gy = np.meshgrid(np.arange(x0, x1 + 1) + 0.5, np.arange(y0, y1 + 1) + 0.5)
        w0 = ((b[1] - c[1]) * (gx - c[0]) + (c[0] - b[0]) * (gy - c[1])) / den
        w1 = ((c[1] - a[1]) * (gx - c[0]) + (a[0] - c[0]) * (gy - c[1])) / den
        w2 = 1 - w0 - w1
        inside = (w0 >= -0.002) & (w1 >= -0.002) & (w2 >= -0.002)
        if not inside.any():
            continue
        p = w0[..., None] * ps[0] + w1[..., None] * ps[1] + w2[..., None] * ps[2]
        sl = (slice(y0, y1 + 1), slice(x0, x1 + 1))
        pos[sl][inside] = p[inside]
        reg[sl][inside] = regions[poly.index].value
        filled[sl][inside] = True
    return pos, reg, filled


def bake_ao(obj):
    img = bpy.data.images.new("ao", TEX_SIZE, TEX_SIZE, alpha=False)
    img.colorspace_settings.name = "Non-Color"
    mat = bpy.data.materials.new("ao")
    mat.use_nodes = True
    node = mat.node_tree.nodes.new("ShaderNodeTexImage")
    node.image = img
    mat.node_tree.nodes.active = node
    obj.data.materials.clear()
    obj.data.materials.append(mat)
    sc = bpy.context.scene
    sc.world = bpy.data.worlds.new("bake")
    sc.world.light_settings.distance = 0.22
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = 96
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.bake(type="AO", margin=8, use_clear=True)
    buf = np.empty(TEX_SIZE * TEX_SIZE * 4, dtype=np.float32)
    img.pixels.foreach_get(buf)
    obj.data.materials.clear()
    bpy.data.materials.remove(mat)
    bpy.data.images.remove(img)
    return buf.reshape(TEX_SIZE, TEX_SIZE, 4)[..., 0].astype(float)


LAT = np.random.RandomState(11).rand(64, 64, 64)


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def vnoise(p, freq):
    q = p * freq
    i = np.floor(q).astype(int)
    f = q - i
    f = f * f * (3 - 2 * f)

    def g(dx, dy, dz):
        return LAT[(i[..., 0] + dx) & 63, (i[..., 1] + dy) & 63, (i[..., 2] + dz) & 63]
    fx, fy, fz = f[..., 0], f[..., 1], f[..., 2]
    c00 = g(0, 0, 0) * (1 - fx) + g(1, 0, 0) * fx
    c10 = g(0, 1, 0) * (1 - fx) + g(1, 1, 0) * fx
    c01 = g(0, 0, 1) * (1 - fx) + g(1, 0, 1) * fx
    c11 = g(0, 1, 1) * (1 - fx) + g(1, 1, 1) * fx
    return (c00 * (1 - fy) + c10 * fy) * (1 - fz) + (c01 * (1 - fy) + c11 * fy) * fz


def fbm(p, freq, octaves=4):
    total, amp, norm = 0.0, 1.0, 0.0
    for _ in range(octaves):
        total = total + vnoise(p, freq) * amp
        norm += amp
        amp *= 0.5
        freq *= 2.03
    return total / norm


def over(base, colour, alpha):
    a = np.clip(alpha, 0.0, 1.0)[..., None]
    return base * (1 - a) + np.array(colour) * a


def segment_distance(pts, a, b):
    ab = b - a
    t = np.clip(((pts - a) @ ab) / max(ab @ ab, 1e-12), 0.0, 1.0)
    return np.linalg.norm(pts - a - t[:, None] * ab, axis=1)


def edge_distance(obj, pts):
    """Distance from each point to the nearest outward-facing (convex) crease: where paint wears off."""
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    bm.normal_update()
    best = np.full(len(pts), 1.0)
    for e in bm.edges:
        if len(e.link_faces) != 2 or not e.is_convex or e.calc_face_angle(0.0) < math.radians(24):
            continue
        a, b = (np.array((v.co.x, v.co.z, -v.co.y)) for v in e.verts)
        lo, hi = np.minimum(a, b) - 0.09, np.maximum(a, b) + 0.09
        near = np.nonzero(np.all((pts >= lo) & (pts <= hi), axis=1))[0]
        if len(near):
            best[near] = np.minimum(best[near], segment_distance(pts[near], a, b))
    bm.free()
    return best


def scratches(pts, count=90):
    r = np.random.RandomState(5)
    mask = np.zeros(len(pts))
    for i in range(count):
        axis = r.randint(3) if i % 3 else 2          # many of them on the two broad faces
        c = np.array((r.uniform(-0.55, 0.55), r.uniform(-0.72, 0.72), r.uniform(-0.28, 0.28)))
        c[axis] = (HALF_W, HALF_H, HALF_D)[axis] * (1 if r.rand() < 0.5 else -1)
        d = r.normal(size=3)
        d[axis] = 0.0
        d *= r.uniform(0.04, 0.17) / np.linalg.norm(d)
        a, b = c - d, c + d
        width = r.uniform(0.0022, 0.0048)
        lo, hi = np.minimum(a, b) - 0.07, np.maximum(a, b) + 0.07
        near = np.nonzero(np.all((pts >= lo) & (pts <= hi), axis=1))[0]
        if len(near):
            dist = segment_distance(pts[near], a, b)
            mask[near] = np.maximum(mask[near], (1 - smoothstep(width * 0.5, width, dist)) * r.uniform(0.35, 0.8))
    return mask


def text_mask(text, width, height):
    """Rasterise a line of text (Blender's bundled font, which covers Hangul) fitted into width x height."""
    curve = bpy.data.curves.new("t", "FONT")
    curve.body = text
    curve.offset = 0.012                              # fatten the strokes so they survive distance
    obj = bpy.data.objects.new("t", curve)
    bpy.context.scene.collection.objects.link(obj)
    deps = bpy.context.evaluated_depsgraph_get()
    mesh = obj.evaluated_get(deps).to_mesh()
    mesh.calc_loop_triangles()
    co = np.array([(v.co.x, v.co.y) for v in mesh.vertices])
    lo, hi = co.min(axis=0), co.max(axis=0)
    ss = 3
    w, h = width * ss, height * ss
    scale = min((w - 2) / (hi[0] - lo[0]), (h - 2) / (hi[1] - lo[1]))
    co = (co - (lo + hi) / 2) * scale + np.array((w / 2, h / 2))
    mask = np.zeros((h, w), dtype=bool)
    for tri in mesh.loop_triangles:
        a, b, c = co[list(tri.vertices)]
        den = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1])
        if abs(den) < 1e-9:
            continue
        x0, y0 = np.maximum(np.floor(np.minimum(np.minimum(a, b), c)).astype(int), 0)
        x1, y1 = np.minimum(np.ceil(np.maximum(np.maximum(a, b), c)).astype(int), (w - 1, h - 1))
        gx, gy = np.meshgrid(np.arange(x0, x1 + 1) + 0.5, np.arange(y0, y1 + 1) + 0.5)
        w0 = ((b[1] - c[1]) * (gx - c[0]) + (c[0] - b[0]) * (gy - c[1])) / den
        w1 = ((c[1] - a[1]) * (gx - c[0]) + (a[0] - c[0]) * (gy - c[1])) / den
        inside = (w0 >= 0) & (w1 >= 0) & (1 - w0 - w1 >= 0)
        mask[y0:y1 + 1, x0:x1 + 1] |= inside
    bpy.data.objects.remove(obj)
    bpy.data.curves.remove(curve)
    return mask.reshape(height, ss, width, ss).mean(axis=(1, 3))     # row 0 = bottom


def sample(mask, u, v):
    """Nearest lookup of mask at u, v in 0..1 (0 outside)."""
    h, w = mask.shape
    inside = (u >= 0) & (u < 1) & (v >= 0) & (v < 1)
    out = np.zeros(u.shape)
    out[inside] = mask[(v[inside] * h).astype(int), (u[inside] * w).astype(int)]
    return out


def paint_label(col, p, front):
    """Warning label on the plate: hazard stripe, flame pictogram, 연료 / 화기엄금."""
    hw, hh = LABEL_HALF[0] - 0.022, LABEL_HALF[1] - 0.022
    x, y = p[:, 0] - LABEL_C[0], p[:, 1] - LABEL_C[1]
    on = front & (np.abs(x) < hw) & (np.abs(y) < hh)
    paper = np.tile((0.90, 0.84, 0.62), (len(x), 1))
    ink = (0.07, 0.055, 0.045)
    red = (0.66, 0.07, 0.04)

    stripe = (y > hh - 0.070)
    diagonal = ((x + y) / 0.085) % 1.0 < 0.5
    paper = np.where((stripe & diagonal)[:, None], np.array(ink), paper)
    paper = np.where((stripe & ~diagonal)[:, None], np.array((0.96, 0.70, 0.08)), paper)
    paper = over(paper, ink, ((np.abs(x) > hw - 0.014) | (np.abs(y) > hh - 0.014)).astype(float))

    # pictogram: flame inside a red diamond, left half
    fx, fy = x + 0.175, y + 0.035
    diamond = np.abs(fx) + np.abs(fy)
    paper = over(paper, red, ((diamond < 0.128)).astype(float))
    paper = over(paper, (0.97, 0.93, 0.80), ((diamond < 0.108)).astype(float))
    bulb = np.hypot(fx, fy + 0.020) < 0.043
    tongue = (fy > -0.020) & (fy < 0.072) & (np.abs(fx - 0.016 * ((fy + 0.02) / 0.09) ** 2)
                                             < 0.043 * (1 - (fy + 0.02) / 0.095))
    core = np.hypot(fx * 1.35, fy + 0.033) < 0.022
    paper = over(paper, ink, ((bulb | tongue) & ~core).astype(float))

    big = text_mask("연료", 220, 130)
    small = text_mask("화기엄금", 240, 70)
    paper = over(paper, ink, sample(big, (x - (-0.040)) / 0.310, (y - (-0.045)) / 0.180) * 1.5)
    paper = over(paper, red, sample(small, (x - (-0.048)) / 0.312, (y - (-0.170)) / 0.110) * 1.7)

    # age: yellow blotches, brown stains, and a torn lower-right corner showing the red paint again
    blot = fbm(p * 1.0 + 3.1, 7.0, 4)
    paper = over(paper, (0.45, 0.30, 0.12), smoothstep(0.55, 0.82, blot) * 0.55)
    ragged = (fbm(p + 9.0, 22.0, 3) - 0.5) * 0.11
    torn = (x - y) + ragged > (hw + hh) - 0.028
    scuff = smoothstep(0.66, 0.74, fbm(p + 21.0, 14.0, 4))
    alpha = on.astype(float) * (1 - torn) * (1 - 0.8 * scuff)
    col = col * (1 - alpha[:, None]) + paper * alpha[:, None]
    return col


def paint(p, reg, edge, ao):
    """p: (n,3) Roblox-space positions; reg, edge, ao: (n,) arrays. Returns sRGB colours."""
    x, y, z = p[:, 0], p[:, 1], p[:, 2]
    big = fbm(p + 4.0, 2.1, 4)
    mid = fbm(p + 17.0, 6.0, 4)
    fine = fbm(p + 29.0, 17.0, 3)
    grain = fbm(p, 55.0, 2)
    drip = fbm(np.stack([x * 13.0, y * 1.5, z * 13.0], -1) + 2.0, 1.0, 3)

    red_area = np.isin(reg, (BODY, RIB, HANDLE, PLATE))
    spout_m, cap_m = reg == SPOUT, reg == CAP

    # --- red enamel, faded in patches
    col = np.tile((0.70, 0.065, 0.045), (len(p), 1))
    col = over(col, (0.83, 0.17, 0.09), smoothstep(0.50, 0.78, big) * 0.8)
    col = over(col, (0.45, 0.025, 0.028), smoothstep(0.50, 0.25, big) * 0.8)
    col = over(col, (0.88, 0.30, 0.20), smoothstep(0.60, 0.82, mid) * 0.30)

    # --- spout: black rubberised plastic; cap: safety yellow
    black = over(np.tile((0.085, 0.082, 0.085), (len(p), 1)), (0.22, 0.20, 0.18), smoothstep(0.55, 0.8, mid) * 0.6)
    yellow = over(np.tile((0.95, 0.70, 0.06), (len(p), 1)), (0.72, 0.45, 0.03), smoothstep(0.52, 0.80, mid))
    col = np.where(spout_m[:, None], black, col)
    col = np.where(cap_m[:, None], yellow, col)

    label = (reg == PLATE) & (z > 0.285)

    scr = scratches(p)
    col = over(col, (0.86, 0.55, 0.45), scr * red_area * 0.65)

    # rust blooms: along the weld seam, around the bottom, and a few random spots
    seam = (1 - smoothstep(0.015, 0.075, np.abs(z))) * (reg == BODY)
    low = smoothstep(-0.44, -0.74, y)
    bloom = smoothstep(0.56, 0.70, mid * 0.6 + fine * 0.4 + seam * 0.16 + low * 0.15) * red_area
    rust = over(np.tile((0.40, 0.17, 0.055), (len(p), 1)), (0.19, 0.080, 0.035), smoothstep(0.45, 0.70, grain))
    rust = over(rust, (0.62, 0.30, 0.07), smoothstep(0.60, 0.80, fine) * 0.6)
    col = col * (1 - bloom[:, None] * 0.92) + rust * (bloom[:, None] * 0.92)

    # paint chipped off the edges: rust halo, then bare dark steel with a bright rim
    wear = fbm(p + 41.0, 6.5, 4) * 0.82 + grain * 0.18
    reach = smoothstep(0.052, 0.006, edge)
    halo = smoothstep(0.68, 0.77, wear + reach * 0.17) * smoothstep(0.080, 0.015, edge) * red_area
    chip = smoothstep(0.745, 0.790, wear + reach * 0.17) * reach * red_area
    col = over(col, (0.34, 0.14, 0.05), halo * 0.85)
    steel = over(np.tile((0.25, 0.22, 0.20), (len(p), 1)), (0.50, 0.47, 0.43), smoothstep(0.55, 0.75, grain))
    col = col * (1 - chip[:, None]) + steel * chip[:, None]
    # the grip is rubbed bare where hands hold it
    rubbed = (reg == HANDLE) * smoothstep(1.08, 1.17, y) * smoothstep(0.47, 0.62, mid * 0.7 + grain * 0.3)
    col = over(col, (0.44, 0.38, 0.34), rubbed * 0.85)
    col = over(col, (0.52, 0.49, 0.45), (spout_m | cap_m) * reach * smoothstep(0.55, 0.72, wear) * 0.6)

    # rust runs below the seam, the panel rim and the label
    runs = smoothstep(0.60, 0.76, drip) * smoothstep(-0.05, -0.55, y) * smoothstep(0.35, 0.60, big) * red_area
    col = over(col, (0.30, 0.11, 0.035), runs * 0.6)

    # fuel / oil: spilled from the spout down the right shoulder, dark and greasy
    near_spout = np.exp(-(((x - 0.45) / 0.30) ** 2 + ((y - 0.62) / 0.34) ** 2))
    trail = np.exp(-(((x - 0.47 - 0.03 * np.sin(y * 9.0)) / 0.085) ** 2)) * smoothstep(-0.55, 0.3, y)
    oil = smoothstep(0.46, 0.66, fbm(p + 55.0, 5.0, 4) * 0.55 + near_spout * 0.34 + trail * 0.22)
    oil = oil * (near_spout + trail > 0.12)
    col = over(col, (0.14, 0.060, 0.022), oil * 0.62)
    smudge = smoothstep(0.64, 0.80, fbm(p + 71.0, 3.4, 4))
    col = over(col, (0.10, 0.055, 0.035), smudge * 0.55)

    # --- the label: applied after the rust and fuel so the lettering stays readable (it has its own ageing)
    col = paint_label(col, p, label)

    # floor dust and splashed grime
    dust = smoothstep(-0.42, -0.76, y + (fine - 0.5) * 0.35)
    col = over(col, (0.25, 0.19, 0.13), dust * 0.62)
    speck = smoothstep(0.76, 0.82, fbm(p + 83.0, 34.0, 2))
    col = over(col, (0.09, 0.055, 0.04), speck * 0.7)

    # crevices: baked occlusion, tinted toward grime
    shade = np.clip((1.0 - ao) * 1.15, 0.0, 1.0)
    col = over(col, (0.11, 0.030, 0.022), shade * 0.72)
    col = col * (0.91 + 0.18 * grain)[:, None]
    return np.clip(col, 0.0, 1.0)


def dilate(img, filled, steps):
    mask = filled.copy()
    img = img.copy()
    for _ in range(steps):
        acc = np.zeros_like(img)
        cnt = np.zeros(mask.shape)
        for dy, dx in ((0, 1), (0, -1), (1, 0), (-1, 0)):
            m = np.roll(mask, (dy, dx), (0, 1))
            acc += np.roll(img * mask[..., None], (dy, dx), (0, 1))
            cnt += m
        grow = (~mask) & (cnt > 0)
        img[grow] = acc[grow] / cnt[grow][:, None]
        mask |= grow
    img[~mask] = (0.45, 0.06, 0.045)                   # unused space: red, so mipmaps never bleed dark
    return img


def save_png(path, rgb, name):
    """rgb: (h,w,3) floats, row 0 = bottom."""
    h, w = rgb.shape[:2]
    rgba = np.ones((h, w, 4), dtype=np.float32)
    rgba[..., :3] = rgb
    image = bpy.data.images.new(name, w, h, alpha=False)
    image.pixels.foreach_set(rgba.ravel())
    image.filepath_raw = path
    image.file_format = "PNG"
    image.save()
    return image


def make_texture(obj):
    pos, reg, filled = rasterise(obj, TEX_SIZE)
    print("TEXELS FILLED %.1f%%" % (100.0 * filled.mean()))
    ao = bake_ao(obj)
    pts = pos[filled]
    col = paint(pts, reg[filled], edge_distance(obj, pts), ao[filled])
    img = np.zeros((TEX_SIZE, TEX_SIZE, 3))
    img[filled] = col
    img = dilate(img, filled, 10)
    return save_png(TEX_PATH, img, "FuelCan_Texture")


def make_material(obj, image):
    mat = bpy.data.materials.new("FuelCan")
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = image
    nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    bsdf.inputs["Roughness"].default_value = 0.75
    obj.data.materials.clear()
    obj.data.materials.append(mat)


# ----------------------------------------------------------------------------- export
def export(obj):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.fbx(
        filepath=FBX_PATH, use_selection=True, object_types={"MESH"},
        axis_forward="-Z", axis_up="Y", global_scale=1.0,
        apply_unit_scale=True, apply_scale_options="FBX_SCALE_UNITS",
        bake_space_transform=True, mesh_smooth_type="FACE",
        use_mesh_modifiers=True, add_leaf_bones=False,
        path_mode="COPY", embed_textures=True)
    print("EXPORTED", FBX_PATH)


# ----------------------------------------------------------------------------- verify + preview (from the FBX)
def reimport():
    """Load a COPY of the FBX into an empty scene (the importer unpacks textures next to the file)."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    tmp = tempfile.mkdtemp(prefix="fuelcan_")
    copy = shutil.copy(FBX_PATH, os.path.join(tmp, "FuelCan.fbx"))
    bpy.ops.import_scene.fbx(filepath=copy)
    meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    assert len(meshes) == 1, "expected one mesh, got %d" % len(meshes)
    return meshes[0], tmp


def verify(obj, tmp):
    mesh = obj.data
    mesh.calc_loop_triangles()
    pts = np.array([obj.matrix_world @ v.co for v in mesh.vertices])
    pts = np.stack([pts[:, 0], pts[:, 2], -pts[:, 1]], -1)            # back to Roblox axes
    lo, hi = pts.min(axis=0), pts.max(axis=0)
    size, centre = hi - lo, (hi + lo) / 2
    print("VERIFY meshes=1 materials=%d uv_layers=%d tris=%d" % (len(mesh.materials), len(mesh.uv_layers),
                                                                 len(mesh.loop_triangles)))
    print("VERIFY size X %.3f  Y %.3f  Z %.3f" % tuple(size))
    print("VERIFY min (%.3f, %.3f, %.3f) max (%.3f, %.3f, %.3f)" % (tuple(lo) + tuple(hi)))
    print("VERIFY BBOX centre from origin (%.3f, %.3f, %.3f)" % tuple(centre))
    uv = np.array([d.uv[:] for d in mesh.uv_layers.active.data])
    print("VERIFY uv range %.4f..%.4f" % (uv.min(), uv.max()))
    bsdf = next(n for n in mesh.materials[0].node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    link = bsdf.inputs["Base Color"].links[0].from_node
    image = link.image
    a = np.empty(image.size[0] * image.size[1] * 4, dtype=np.float32)
    image.pixels.foreach_get(a)
    ref = bpy.data.images.load(TEX_PATH)
    b = np.empty(ref.size[0] * ref.size[1] * 4, dtype=np.float32)
    ref.pixels.foreach_get(b)
    print("VERIFY texture %dx%d linked to Base Color, unpacked=%s, identical to PNG=%s"
          % (image.size[0], image.size[1], bpy.path.abspath(image.filepath).startswith(os.path.realpath(tmp))
             or bpy.path.abspath(image.filepath).startswith(tmp), a.size == b.size and np.allclose(a, b)))
    assert len(mesh.loop_triangles) <= TRI_BUDGET
    assert size[1] <= 2.1 and len(mesh.materials) == 1


def add_light(kind, loc, target, energy, colour=(1, 1, 1), **props):
    data = bpy.data.lights.new(kind, kind)
    data.energy = energy
    data.color = colour
    for k, v in props.items():
        setattr(data, k, v)
    ob = bpy.data.objects.new(kind, data)
    bpy.context.scene.collection.objects.link(ob)
    ob.location = loc
    ob.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    return ob


def camera(loc, target, lens):
    data = bpy.data.cameras.new("cam")
    data.lens = lens
    cam = bpy.data.objects.new("cam", data)
    bpy.context.scene.collection.objects.link(cam)
    cam.location = loc
    cam.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    bpy.context.scene.camera = cam
    return cam


def setup_render(world_colour, world_strength):
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = 96
    sc.cycles.use_denoising = True
    sc.render.resolution_x = sc.render.resolution_y = 800
    sc.view_settings.view_transform = "Standard"
    sc.render.image_settings.file_format = "PNG"
    sc.world = bpy.data.worlds.new("w")
    sc.world.use_nodes = True
    bg = sc.world.node_tree.nodes["Background"]
    bg.inputs["Color"].default_value = (*world_colour, 1)
    bg.inputs["Strength"].default_value = world_strength


def shoot(path, loc, target, lens=85):
    cam = camera(loc, target, lens)
    bpy.context.scene.render.filepath = path
    bpy.ops.render.render(write_still=True)
    bpy.data.objects.remove(cam)


def previews():
    target = (0.04, 0.0, 0.22)
    views = {}
    setup_render((0.19, 0.20, 0.22), 1.0)
    lights = [add_light("SUN", (-3, -5, 5), target, 2.6, angle=math.radians(20)),
              add_light("SUN", (5, -2, 2), target, 1.0, angle=math.radians(40)),
              add_light("SUN", (1, 5, 4), target, 1.6, angle=math.radians(20))]
    dist = 7.0

    def orbit(az, el):                       # az 0 = straight on the front face (Blender -Y)
        a, e = math.radians(az), math.radians(el)
        t = Vector(target)
        return t + Vector((math.sin(a) * math.cos(e), -math.cos(a) * math.cos(e), math.sin(e))) * dist

    for name, az, el in (("34", 34, 18), ("front", 0, 0), ("side", 90, 0), ("back", 180 + 30, 16)):
        views[name] = os.path.join(PREVIEW, "fuelcan_%s.png" % name)
        shoot(views[name], orbit(az, el), target)
    for l in lights:
        bpy.data.objects.remove(l)

    # dark station: one warm flashlight from the viewer's side, concrete floor under the can
    setup_render((0.012, 0.014, 0.018), 1.0)
    floor_mat = bpy.data.materials.new("floor")
    floor_mat.use_nodes = True
    floor_mat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.055, 0.052, 0.048, 1)
    floor_mat.node_tree.nodes["Principled BSDF"].inputs["Roughness"].default_value = 0.9
    bpy.ops.mesh.primitive_plane_add(size=600, location=(0, 0, -0.752))
    bpy.context.active_object.data.materials.append(floor_mat)
    add_light("SPOT", (-2.0, -5.2, 2.7), (0.1, 0, 0.0), 1700, (1.0, 0.93, 0.80),
              spot_size=math.radians(27), spot_blend=0.6, shadow_soft_size=0.08)
    views["dark"] = os.path.join(PREVIEW, "fuelcan_dark.png")
    shoot(views["dark"], (1.9, -7.4, 2.5), (0.05, 0, 0.12), lens=70)
    return views


def sheet(views):
    """2 x 2 contact sheet with captions."""
    cell, bar, gap = 800, 56, 8
    canvas = np.full((2 * (cell + bar) + 3 * gap, 2 * cell + 3 * gap, 3), 0.07)
    items = (("34", "1  3/4 정면"), ("front", "2  정면"), ("side", "3  옆 (주둥이 쪽)"), ("dark", "4  어두운 역 + 손전등"))
    for i, (key, title) in enumerate(items):
        img = bpy.data.images.load(views[key], check_existing=False)
        buf = np.empty(cell * cell * 4, dtype=np.float32)
        img.pixels.foreach_get(buf)
        col, row = i % 2, 1 - i // 2                                   # row 1 = upper (rows start at bottom)
        x = gap + col * (cell + gap)
        y = gap + row * (cell + bar + gap)
        canvas[y:y + cell, x:x + cell] = buf.reshape(cell, cell, 4)[..., :3]
        caption = text_mask(title, 420, 36)
        used = np.nonzero(caption.max(axis=0) > 0)[0]
        caption = caption[:, used[0]:used[-1] + 1]                     # left aligned
        area = canvas[y + cell + 10:y + cell + 46, x + 16:x + 16 + caption.shape[1]]
        area += (0.92 - area) * caption[..., None]
    save_png(os.path.join(PREVIEW, "fuelcan_sheet.png"), canvas, "sheet")


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    os.makedirs(EXPORT, exist_ok=True)
    os.makedirs(PREVIEW, exist_ok=True)
    obj = build_mesh()
    unwrap(obj)
    image = make_texture(obj)
    make_material(obj, image)
    export(obj)

    obj, tmp = reimport()
    try:
        verify(obj, tmp)
        sheet(previews())
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print("DONE")


main()
