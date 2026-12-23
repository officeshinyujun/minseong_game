"""Build the painted-texture Monster (original hunched spiky silhouette + huge ears) and export FBX.

Run:  blender --background --python assets/blender/build_monster_painted.py

Shape: the first monster design (hunched, very long arms, claws, spines) with the head crown spikes
replaced by two big human-shaped ears. Faceless head; a lotus-root pattern (ring of holes) is painted on the
face and inside the ears. Colour comes from a 512x512 texture painted procedurally and then blurred so
it reads as smudged paint.

Geometry is authored in Roblox axes (Y up, front = +Z), then rotated into Blender space (Z-up,
front = -Y). The FBX exporter uses axis_forward='-Z', axis_up='Y' so the file is Y-up facing +Z.
1 Blender unit = 1 stud, origin = floor between the feet.
"""
import math
import os
import random

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
FBX_PATH = os.path.join(ROOT, "assets", "export", "Monster_Painted.fbx")
TEX_PATH = os.path.join(ROOT, "assets", "export", "Monster_Painted_Texture.png")
PREVIEW_FRONT = os.path.join(ROOT, "assets", "preview", "monster_painted_front.png")
PREVIEW_SIDE = os.path.join(ROOT, "assets", "preview", "monster_painted_34.png")
PREVIEW_FACE = os.path.join(ROOT, "assets", "preview", "monster_painted_face.png")

TEX_SIZE = 512
TRI_BUDGET = 16000
VOXEL = 0.09                  # body fusing resolution (studs)
BODY_TRI_TARGET = 6500
HEIGHT_SCALE = 0.92
rng = random.Random(666)
TO_BLENDER = Matrix(((1, 0, 0, 0), (0, 0, -1, 0), (0, 1, 0, 0), (0, 0, 0, 1)))  # (x,y,z)->(x,-z,y)

# face regions (drive the texture colours)
BODY, SPIKE, HEAD, EAR = 0, 1, 2, 3

HEAD_CENTER = Vector((0.0, 7.0, 2.3))      # pre-scale Roblox coordinates
HEAD_RADII = (0.42, 0.72, 0.55)
INFO = {}                                    # final-space data the painter needs (filled by build_mesh)


# ----------------------------------------------------------------------------- geometry helpers
def jitter_verts(verts, amt):
    for v in verts:
        v.co += Vector((rng.uniform(-amt, amt), rng.uniform(-amt, amt), rng.uniform(-amt, amt)))


def tag(bm, faces, region):
    layer = bm.faces.layers.int.get("region")
    for f in faces:
        f[layer] = region


def finish(bm, verts, region):
    faces = list({f for v in verts for f in v.link_faces})
    bmesh.ops.recalc_face_normals(bm, faces=faces)
    tag(bm, faces, region)


def limb(bm, a, b, r0, r1=None, sides=5, jitter=0.04, region=BODY):
    """Tapered prism from a to b (r1=0 gives a spike)."""
    a, b = Vector(a), Vector(b)
    r1 = r0 if r1 is None else r1
    if r1 != 0:
        r0, r1 = r0 * 1.3, r1 * 1.3
    d = b - a
    res = bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=sides,
                                radius1=r0, radius2=r1, depth=d.length)
    verts = res["verts"]
    q = Vector((0, 0, 1)).rotation_difference(d.normalized())
    twist = Matrix.Rotation(rng.uniform(0, math.tau), 4, "Z")
    bmesh.ops.transform(bm, matrix=Matrix.Translation((a + b) / 2) @ q.to_matrix().to_4x4() @ twist, verts=verts)
    jitter_verts(verts, jitter)
    finish(bm, verts, region)
    return verts


def spike(bm, base, tip, r, sides=3, jitter=0.03):
    return limb(bm, base, tip, r, 0.0, sides=sides, jitter=jitter, region=SPIKE)


def sphere(bm, center, radii, region, u=10, v=8, jitter=0.0):
    res = bmesh.ops.create_uvsphere(bm, u_segments=u, v_segments=v, radius=1.0)
    verts = res["verts"]
    bmesh.ops.scale(bm, vec=Vector(radii), verts=verts)
    if jitter:
        jitter_verts(verts, jitter)
    bmesh.ops.translate(bm, vec=Vector(center), verts=verts)
    finish(bm, verts, region)
    return verts


def joint(bm, p, r):
    sphere(bm, p, (r, r, r), BODY, u=9, v=7)


def human_ear(bm, center, normal, height, width, rings=7, segs=22):
    """Human-shaped ear: outline wider at the top with a narrow lobe, raised helix rim, antihelix ridge,
    concha bowl. Built as a closed thick plate. Returns the frame so the painter can find it."""
    n = Vector(normal).normalized()
    u_ax = Vector((0, 1, 0)).cross(n).normalized()
    v_ax = n.cross(u_ax).normalized()
    a, b = width / 2, height / 2
    k = height * 0.45
    thick = height * 0.07

    def uvw(rho, th, back):
        sn = math.sin(th)
        wscale = 1.0 - 0.32 * max(0.0, -sn) + 0.10 * max(0.0, sn)
        u = a * rho * math.cos(th) * wscale
        v = b * rho * sn
        lobe = max(0.0, -sn - 0.35)                      # lower part (earlobe) stays a plain thick pad
        helix = 0.26 * math.exp(-((rho - 0.92) / 0.09) ** 2) * (1 - lobe)
        anti = 0.17 * math.exp(-((rho - 0.58) / 0.10) ** 2) * (0.4 + 0.6 * max(0.0, sn + 0.35)) * (1 - lobe)
        concha = -0.22 * math.exp(-(rho / 0.28) ** 2) * (1 - lobe)
        w = (0.10 * rho ** 2 + helix + anti + concha) * k
        if back:
            w = 0.10 * rho ** 2 * k - thick * (0.45 + 0.55 * (1 - rho ** 2))
        return center + u_ax * u + v_ax * v + n * w

    def ring(rho, back):
        return [bm.verts.new(uvw(rho, j * math.tau / segs, back)) for j in range(segs)]
    fc, bc = bm.verts.new(uvw(0.0, 0.0, False)), bm.verts.new(uvw(0.0, 0.0, True))
    f_rings = [ring(i / rings, False) for i in range(1, rings + 1)]
    b_rings = [ring(i / rings, True) for i in range(1, rings + 1)]
    verts = [fc, bc] + [v for r in f_rings + b_rings for v in r]
    for j in range(segs):
        bm.faces.new((fc, f_rings[0][j], f_rings[0][(j + 1) % segs]))
        bm.faces.new((bc, b_rings[0][(j + 1) % segs], b_rings[0][j]))
    for i in range(rings - 1):
        for j in range(segs):
            j2 = (j + 1) % segs
            bm.faces.new((f_rings[i][j], f_rings[i + 1][j], f_rings[i + 1][j2], f_rings[i][j2]))
            bm.faces.new((b_rings[i][j2], b_rings[i + 1][j2], b_rings[i + 1][j], b_rings[i][j]))
    for j in range(segs):                                  # rim strip joins front and back
        j2 = (j + 1) % segs
        bm.faces.new((f_rings[-1][j], b_rings[-1][j], b_rings[-1][j2], f_rings[-1][j2]))
    finish(bm, verts, EAR)
    return {"center": center, "u": u_ax, "v": v_ax, "n": n, "a": a, "b": b, "height": height}


def finger(ob, base, s, k, length_scale=1.0):
    """Three knuckled segments + claw (kept outside the voxel remesh so thin fingers survive)."""
    lat = s * 0.025 * (k - 1.5)
    p0 = Vector(base)
    p1 = p0 + Vector((lat, -0.38 * length_scale, 0.08))
    p2 = p1 + Vector((lat, -0.30 * length_scale, 0.14))
    p3 = p2 + Vector((lat, -0.24 * length_scale, 0.18))
    limb(ob, p0, p1, 0.055, 0.048, sides=7, jitter=0.0)
    sphere(ob, p1, (0.058, 0.058, 0.058), BODY, u=7, v=5)
    limb(ob, p1, p2, 0.048, 0.04, sides=7, jitter=0.0)
    sphere(ob, p2, (0.05, 0.05, 0.05), BODY, u=7, v=5)
    limb(ob, p2, p3, 0.04, 0.032, sides=7, jitter=0.0)
    spike(ob, p3, p3 + Vector((lat, -0.45 * length_scale, 0.24)), 0.034, sides=4, jitter=0.0)


def thumb(ob, base, s):
    p0 = Vector(base)
    p1 = p0 + Vector((-s * 0.16, -0.30, 0.16))
    p2 = p1 + Vector((-s * 0.10, -0.26, 0.20))
    limb(ob, p0, p1, 0.065, 0.052, sides=7, jitter=0.0)
    sphere(ob, p1, (0.06, 0.06, 0.06), BODY, u=7, v=5)
    limb(ob, p1, p2, 0.052, 0.036, sides=7, jitter=0.0)
    spike(ob, p2, p2 + Vector((-s * 0.08, -0.32, 0.18)), 0.036, sides=4, jitter=0.0)


def build_mesh():
    bm = bmesh.new()                        # organic body: gets voxel-remeshed into ONE fused surface
    ob = bmesh.new()                        # pieces kept as-is: spikes, fingers, head, ears
    for b in (bm, ob):
        b.faces.layers.int.new("region")    # create before any face exists (adding later invalidates face refs)

    for s in (-1, 1):
        # legs: thigh, knee, shin, ankle, foot
        hip, knee, ankle, toe = (s * 0.5, 3.9, -0.3), (s * 0.65, 2.1, 0.45), (s * 0.55, 0.4, -0.2), (s * 0.55, 0.0, 0.8)
        limb(bm, hip, knee, 0.27, 0.20, sides=10, jitter=0.0)
        limb(bm, knee, ankle, 0.20, 0.12, sides=10, jitter=0.0)
        limb(bm, ankle, toe, 0.15, 0.07, sides=8, jitter=0.0)
        joint(bm, hip, 0.36)
        joint(bm, knee, 0.27)
        joint(bm, ankle, 0.19)
        for dx in (-0.15, 0.0, 0.15):
            spike(ob, (s * 0.55 + dx, 0.12, 0.7), (s * 0.55 + dx * 2.2, 0.0, 1.45), 0.07, sides=4)
        spike(ob, (s * 0.65, 2.1, 0.45), (s * 0.7, 2.25, 1.35), 0.14)

        # arms: shoulder, upper arm, elbow, forearm, wrist, palm
        sh = (s * 0.8, 6.35, 0.5)
        el = (s * 1.3, 4.3, 0.95 + 0.1 * s)
        wr = (s * 1.15, 2.1, 1.75)
        hand = (s * 1.1, 1.3 if s > 0 else 0.9, 2.0)
        limb(bm, sh, el, 0.24, 0.17, sides=10, jitter=0.0)
        limb(bm, el, wr, 0.17, 0.10, sides=10, jitter=0.0)
        limb(bm, wr, hand, 0.14, 0.09, sides=8, jitter=0.0)
        joint(bm, sh, 0.37)
        joint(bm, el, 0.27)
        joint(bm, wr, 0.17)
        sphere(bm, hand, (0.22, 0.17, 0.12), BODY, u=9, v=7)                      # palm
        spike(ob, el, (s * 1.9, 4.6, 0.1), 0.15)
        spike(ob, sh, (s * 1.7, 7.0, -0.2), 0.2)
        for k, dx in enumerate((-0.3, -0.1, 0.1, 0.3)):
            finger(ob, (hand[0] + dx * 0.6, hand[1] - 0.04, hand[2] + 0.04), s, k, 0.8 + 0.1 * k)
        thumb(ob, (hand[0] - s * 0.18, hand[1] + 0.02, hand[2] - 0.02), s)
        for k in (0.25, 0.6):
            base = Vector(el).lerp(Vector(wr), k)
            spike(ob, base, base + Vector((s * 0.1, -1.4 - k, 0.15)), 0.1)

    # pelvis, abdomen, chest (hunched), shoulder hump -- no back spikes
    sphere(bm, (0, 4.1, -0.3), (0.7, 0.45, 0.55), BODY, u=10, v=8)
    limb(bm, (0, 4.2, -0.3), (0, 5.2, 0.15), 0.46, 0.5, sides=10, jitter=0.0)
    limb(bm, (0, 5.0, 0.0), (0, 6.4, 0.7), 0.52, 0.72, sides=10, jitter=0.0)
    sphere(bm, (0, 6.55, 0.2), (1.0, 0.7, 0.8), BODY, u=12, v=9)
    for dx, dz, ln in ((-0.5, 0.2, 1.7), (0.0, 0.5, 2.1), (0.45, 0.1, 1.5), (-0.2, -0.5, 1.9), (0.3, -0.55, 1.6)):
        spike(ob, (dx, 4.0, dz), (dx * 1.2, 4.0 - ln, dz + 0.1), 0.13)
    for i in range(5):                                       # vertebrae as soft bumps along the spine
        t = i / 4
        joint(bm, (0, 4.85 + 2.2 * t, -0.5 + 0.35 * t), 0.2 - 0.02 * i)
    for s in (-1, 1):
        for y, z in ((5.2, 0.2), (5.7, 0.4), (6.1, 0.6)):
            spike(ob, (s * 0.5, y, z), (s * 1.05, y - 0.3, z + 0.25), 0.06)

    # neck (two segments, fused with the body), faceless head, big human ears
    limb(bm, (0, 6.5, 0.8), (0, 6.75, 1.5), 0.3, 0.26, sides=10, jitter=0.0)
    limb(bm, (0, 6.7, 1.45), (0, 6.95, 2.0), 0.26, 0.24, sides=10, jitter=0.0)
    joint(bm, (0, 6.72, 1.5), 0.3)
    sphere(ob, HEAD_CENTER, HEAD_RADII, HEAD, u=14, v=11, jitter=0.02)
    ears = []
    for s in (-1, 1):
        c = HEAD_CENTER + Vector((s * 0.54, 0.12, -0.20))     # outside the skull so the ear is not buried
        ears.append(human_ear(ob, c, (s * 1.0, -0.15, 0.80), height=1.3, width=0.9))

    # fit: scale, feet on the floor
    for b in (bm, ob):
        bmesh.ops.scale(b, vec=Vector((HEIGHT_SCALE,) * 3), verts=b.verts[:])
    shift = -min(v.co.y for b in (bm, ob) for v in b.verts)

    def fin(p):                                  # pre-scale point -> final Roblox-space point
        return Vector(p) * HEIGHT_SCALE + Vector((0, shift, 0))
    INFO["head"] = fin(HEAD_CENTER)
    INFO["head_radii"] = Vector(HEAD_RADII) * HEIGHT_SCALE
    INFO["ears"] = [{"center": fin(e["center"]), "u": e["u"], "v": e["v"], "n": e["n"],
                     "a": e["a"] * HEIGHT_SCALE, "b": e["b"] * HEIGHT_SCALE, "height": e["height"] * HEIGHT_SCALE}
                    for e in ears]

    objs = []
    for name, b in (("MonsterBody", bm), ("MonsterParts", ob)):
        bmesh.ops.translate(b, vec=Vector((0, shift, 0)), verts=b.verts[:])
        bmesh.ops.transform(b, matrix=TO_BLENDER, verts=b.verts[:])
        bmesh.ops.recalc_face_normals(b, faces=b.faces[:])
        mesh = bpy.data.meshes.new(name)
        b.to_mesh(mesh)
        b.free()
        o = bpy.data.objects.new(name, mesh)
        bpy.context.scene.collection.objects.link(o)
        objs.append(o)
    body, parts = objs

    # fuse the organic body into one surface, then thin it out
    bpy.ops.object.select_all(action="DESELECT")
    body.select_set(True)
    bpy.context.view_layer.objects.active = body
    body.data.remesh_voxel_size = VOXEL
    body.data.remesh_voxel_adaptivity = 0.0
    bpy.ops.object.voxel_remesh()
    tri = sum(len(p.vertices) - 2 for p in body.data.polygons)
    print("BODY TRIS after remesh", tri)
    dec = body.modifiers.new("dec", "DECIMATE")
    dec.ratio = min(1.0, BODY_TRI_TARGET / max(tri, 1))
    bpy.ops.object.modifier_apply(modifier="dec")
    attr = body.data.attributes.new("region", "INT", "FACE")
    attr.data.foreach_set("value", [BODY] * len(body.data.polygons))

    bpy.ops.object.select_all(action="DESELECT")
    for o in (body, parts):
        o.select_set(True)
    bpy.context.view_layer.objects.active = body
    bpy.ops.object.join()
    obj = body
    obj.name = "Monster"
    obj.data.name = "Monster"
    tri_mod = obj.modifiers.new("tri", "TRIANGULATE")
    bpy.ops.object.modifier_apply(modifier="tri")
    regions = obj.data.attributes["region"].data
    obj.data.polygons.foreach_set("use_smooth", [regions[i].value != SPIKE for i in range(len(obj.data.polygons))])
    return obj


# ----------------------------------------------------------------------------- UV + painted texture
def unwrap(obj):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(66), island_margin=0.004)
    bpy.ops.object.mode_set(mode="OBJECT")


LAT = np.random.RandomState(7).rand(32, 32, 32)


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def vnoise(p, freq):
    q = p * freq
    i = np.floor(q).astype(int)
    f = q - i
    f = f * f * (3 - 2 * f)

    def g(dx, dy, dz):
        return LAT[(i[..., 0] + dx) & 31, (i[..., 1] + dy) & 31, (i[..., 2] + dz) & 31]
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


def rasterise(obj, size):
    """Interpolate Roblox-space position and face region for every texel."""
    mesh = obj.data
    uv = mesh.uv_layers.active.data
    region_attr = mesh.attributes["region"].data
    pos = np.zeros((size, size, 3))
    reg = np.zeros((size, size), dtype=int)
    filled = np.zeros((size, size), dtype=bool)
    for poly in mesh.polygons:
        loops = list(poly.loop_indices)
        uvs = np.array([[uv[l].uv[0] * size, uv[l].uv[1] * size] for l in loops])
        ps = np.array([(mesh.vertices[vi].co.x, mesh.vertices[vi].co.z, -mesh.vertices[vi].co.y)
                       for vi in poly.vertices])             # Blender -> Roblox axes
        x0, y0 = np.floor(uvs.min(axis=0) - 1).astype(int)
        x1, y1 = np.ceil(uvs.max(axis=0) + 1).astype(int)
        x0, y0, x1, y1 = max(x0, 0), max(y0, 0), min(x1, size - 1), min(y1, size - 1)
        if x1 < x0 or y1 < y0:
            continue
        gx, gy = np.meshgrid(np.arange(x0, x1 + 1) + 0.5, np.arange(y0, y1 + 1) + 0.5)
        a, b, c = uvs
        den = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1])
        if abs(den) < 1e-9:
            continue
        w0 = ((b[1] - c[1]) * (gx - c[0]) + (c[0] - b[0]) * (gy - c[1])) / den
        w1 = ((c[1] - a[1]) * (gx - c[0]) + (a[0] - c[0]) * (gy - c[1])) / den
        w2 = 1 - w0 - w1
        inside = (w0 >= -0.04) & (w1 >= -0.04) & (w2 >= -0.04)
        if not inside.any():
            continue
        p = w0[..., None] * ps[0] + w1[..., None] * ps[1] + w2[..., None] * ps[2]
        sl = (slice(y0, y1 + 1), slice(x0, x1 + 1))
        pos[sl][inside] = p[inside]
        reg[sl][inside] = region_attr[poly.index].value
        filled[sl][inside] = True
    return pos, reg, filled


def lotus(u, v, spacing, hole_r):
    """Lotus-root cross section: one hole in the middle, six around it. Returns (hole mask, rim mask)."""
    centers = [(0.0, 0.0)] + [(math.cos(k * math.pi / 3) * spacing, math.sin(k * math.pi / 3) * spacing) for k in range(6)]
    d = np.min([np.sqrt((u - cu) ** 2 + (v - cv) ** 2) for cu, cv in centers], axis=0)
    hole = 1 - smoothstep(hole_r * 0.7, hole_r * 1.1, d)
    rim = (1 - smoothstep(hole_r * 1.1, hole_r * 1.9, d)) * (1 - hole)
    return hole, rim


def paint(pos, reg):
    x, y, z = pos[..., 0], pos[..., 1], pos[..., 2]
    warp = fbm(pos + 5.2, 2.2, 3)
    smear = fbm(pos + warp[..., None] * 1.4, 2.6, 4)
    big = fbm(pos * 0.7 + 11.0, 1.0, 3)
    drip = fbm(np.stack([x * 4.0, y * 0.55, z * 4.0], -1), 1.0, 3)
    grain = fbm(pos * 9.0, 1.0, 2)

    def mix(c0, c1, t):
        return np.array(c0) * (1 - t[..., None]) + np.array(c1) * t[..., None]

    # body: charcoal with greasy grey-brown smears and a few dried dark-red stains
    pale = smoothstep(0.45, 0.80, smear) * 0.8
    body = mix((0.030, 0.029, 0.033), (0.20, 0.17, 0.16), pale)
    stain = smoothstep(0.62, 0.86, drip) * smoothstep(0.4, 0.7, big)
    body = body + stain[..., None] * np.array((0.11, 0.012, 0.01))
    body = body * (0.8 + 0.4 * grain[..., None])

    # spines / claws: dirty bone
    spike_c = mix((0.07, 0.06, 0.06), (0.52, 0.47, 0.40), smoothstep(0.35, 0.8, big))
    spike_c = spike_c * (0.75 + 0.5 * grain[..., None])

    # head: mottled grey skin, lotus-root holes on the front of the face
    hc, hr = INFO["head"], INFO["head_radii"]
    head = mix((0.17, 0.15, 0.15), (0.42, 0.38, 0.35), smoothstep(0.3, 0.75, smear))
    head = head * (0.8 + 0.4 * grain[..., None])
    face = (z > hc.z + hr.z * 0.25).astype(float)
    hole, rim = lotus(x - hc.x, (y - (hc.y - 0.05)) * 1.15, 0.19, 0.058)
    hole, rim = hole * face, rim * face
    head = head * (1 - 0.5 * rim[..., None]) + np.array((0.06, 0.03, 0.03)) * 0.5 * rim[..., None]
    head = head * (1 - hole[..., None]) + np.array((0.008, 0.004, 0.004)) * hole[..., None]

    # ears: paler skin than the body so they read at a glance; shading baked in (bowl dark, rim light)
    ear_c = mix((0.34, 0.25, 0.24), (0.68, 0.55, 0.50), smoothstep(0.3, 0.75, smear))
    ear_c = ear_c * (0.85 + 0.3 * grain[..., None])
    for e in INFO["ears"]:
        rel = np.stack([x - e["center"].x, y - e["center"].y, z - e["center"].z], -1)
        uu, vv = rel @ np.array(e["u"]), rel @ np.array(e["v"])
        rho = np.sqrt((uu / e["a"]) ** 2 + (vv / e["b"]) ** 2)
        mine = np.sqrt((rel ** 2).sum(-1)) < e["height"] * 0.8
        shade = 0.55 + 0.45 * smoothstep(0.10, 0.60, rho)                      # concha darker
        shade = shade + 0.22 * np.exp(-((rho - 0.92) / 0.10) ** 2)              # helix rim catches light
        shade = shade + 0.12 * np.exp(-((rho - 0.58) / 0.08) ** 2)              # antihelix ridge
        canal = 1 - smoothstep(0.03, 0.09, np.sqrt((uu / e["a"]) ** 2 + ((vv + 0.02) / e["b"]) ** 2))
        ec = ear_c * shade[..., None]
        ec = ec * (1 - canal[..., None]) + np.array((0.02, 0.008, 0.008)) * canal[..., None]
        ear_c = np.where(mine[..., None], ec, ear_c)

    out = np.where((reg == BODY)[..., None], body, 0.0)
    out = np.where((reg == SPIKE)[..., None], spike_c, out)
    out = np.where((reg == HEAD)[..., None], head, out)
    out = np.where((reg == EAR)[..., None], ear_c, out)
    return out


def smudge(img, filled, passes=1):
    """Fill gutters, blur like a dragged brush, add a little noise."""
    img = img.copy()
    mask = filled.copy()
    for _ in range(8):
        acc = np.zeros_like(img)
        cnt = np.zeros(mask.shape)
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                m = np.roll(np.roll(mask, dy, 0), dx, 1)
                acc += np.roll(np.roll(img * mask[..., None], dy, 0), dx, 1)
                cnt += m
        grow = (~mask) & (cnt > 0)
        img[grow] = acc[grow] / cnt[grow][:, None]
        mask |= grow
    for _ in range(passes):
        acc = np.zeros_like(img)
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                acc += np.roll(np.roll(img, dy, 0), dx, 1)
        img = acc / 9.0
    img += (np.random.RandomState(3).rand(*img.shape) - 0.5) * 0.035
    return np.clip(img, 0.0, 1.0)


def make_texture(obj):
    pos, reg, filled = rasterise(obj, TEX_SIZE)
    print("TEXELS FILLED %.1f%%" % (100.0 * filled.mean()))
    img = smudge(paint(pos, reg), filled)
    rgba = np.concatenate([img, np.ones(img.shape[:2] + (1,))], axis=-1)
    image = bpy.data.images.new("Monster_Painted_Texture", TEX_SIZE, TEX_SIZE, alpha=False)
    image.pixels.foreach_set(rgba.astype(np.float32).ravel())
    image.filepath_raw = TEX_PATH
    image.file_format = "PNG"
    image.save()
    return image


def make_material(obj, image):
    mat = bpy.data.materials.new("Monster_Painted")
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = image
    tex.interpolation = "Linear"
    nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    bsdf.inputs["Roughness"].default_value = 1.0
    obj.data.materials.append(mat)


# ----------------------------------------------------------------------------- preview
def render(path, loc, target, lens=50, res=(900, 1200)):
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
    sh.show_specular_highlight = False
    sh.color_type = "TEXTURE"
    sc.display.render_aa = "8"
    sc.view_settings.view_transform = "Standard"
    sc.world = bpy.data.worlds.new("w")
    sc.world.color = (0.30, 0.31, 0.34)
    sc.render.filepath = path
    sc.render.image_settings.file_format = "PNG"
    bpy.ops.render.render(write_still=True)
    sc.collection.objects.unlink(cam)


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.unit_settings.system = "NONE"
    sc.unit_settings.scale_length = 1.0
    obj = build_mesh()
    tris = len(obj.data.polygons)
    print("TRIS Monster", tris)
    assert tris < TRI_BUDGET, "triangle budget exceeded"
    unwrap(obj)
    image = make_texture(obj)
    make_material(obj, image)

    os.makedirs(os.path.dirname(FBX_PATH), exist_ok=True)
    os.makedirs(os.path.dirname(PREVIEW_FRONT), exist_ok=True)
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.fbx(
        filepath=FBX_PATH, use_selection=True, object_types={"MESH"},
        axis_forward="-Z", axis_up="Y", global_scale=1.0,
        apply_unit_scale=True, apply_scale_options="FBX_SCALE_UNITS",
        bake_space_transform=True, mesh_smooth_type="FACE",
        use_mesh_modifiers=True, add_leaf_bones=False, path_mode="COPY", embed_textures=True)
    print("EXPORTED", FBX_PATH)
    h = INFO["head"]
    # front is Blender -Y; Roblox (x, y, z) is Blender (x, -z, y)
    render(PREVIEW_FRONT, (0.0, -17.0, 4.6), (0.0, 0.0, 4.2), lens=35)
    render(PREVIEW_SIDE, (10.0, -16.0, 4.8), (0.0, 0.3, 4.2), lens=35)
    render(PREVIEW_FACE, (2.2, -h.z - 4.6, h.y + 0.3), (0.0, -h.z, h.y), lens=50, res=(900, 900))
    print("RENDERED")


main()
