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
PREVIEW_STUN = os.path.join(ROOT, "assets", "preview", "monster_painted_stun.png")
PREVIEW_STUN_SIDE = os.path.join(ROOT, "assets", "preview", "monster_painted_stun_side.png")
PREVIEW_CHASE = os.path.join(ROOT, "assets", "preview", "monster_painted_chase.png")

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
JOINTS_PRE = {}                              # pre-scale joint positions (shoulders, elbows, neck, hips, knees, toes)
HIP_Y, FOOT_TOP_Y = 3.9, 0.55                # pre-scale: legs stretch between these two heights to reach the floor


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


PIECE_FUSE_TRIS = {"Body": 3200, "ArmL": 800, "ArmR": 800, "ForearmL": 1300, "ForearmR": 1300,
                   "LegL": 500, "LegR": 500, "ShinL": 900, "ShinR": 900}
PIECE_NAMES = ("Body", "Head", "ArmL", "ArmR", "ForearmL", "ForearmR", "LegL", "LegR", "ShinL", "ShinR")
LEG_PIECES = ("LegL", "LegR", "ShinL", "ShinR")


def stretch_leg_y(y, drop):
    """Pre-scale height -> height after the legs are lengthened by `drop` (hip fixed, whole foot moves down)."""
    return y - drop * min(max((HIP_Y - y) / (HIP_Y - FOOT_TOP_Y), 0.0), 1.0)


def build_mesh():
    """Builds the monster as separate pieces (Body, Head, ArmL/R = shoulder to elbow, ForearmL/R = elbow to
    fingertips, LegL/R = hip to knee, ShinL/R = knee to toes). Each piece = a "fuse" bmesh (voxel-remeshed into one smooth surface) + a "keep" bmesh
    (spikes, fingers, head, ears: left as-is so thin parts survive). Everything stays in world space for now so
    the texture can be painted from positions; origins are moved to the joints later (place_origins)."""
    parts = {n: (bmesh.new(), bmesh.new()) for n in PIECE_NAMES}      # name -> (fuse, keep)
    for fz, kp in parts.values():
        for b in (fz, kp):
            b.faces.layers.int.new("region")    # create before any face exists (adding later invalidates face refs)
    bm, ob = parts["Body"]

    for s in (-1, 1):
        side = "L" if s < 0 else "R"
        up_f, up_k = parts["Arm" + side]
        fo_f, fo_k = parts["Forearm" + side]
        # legs: thigh (LegL/R) | knee, shin, ankle, foot (ShinL/R)
        th_f = parts["Leg" + side][0]
        sn_f, sn_k = parts["Shin" + side]
        hip, knee, ankle, toe = (s * 0.5, HIP_Y, -0.3), (s * 0.65, 2.1, 0.45), (s * 0.55, 0.4, -0.2), (s * 0.55, 0.0, 0.8)
        JOINTS_PRE["Leg" + side] = Vector(hip)
        JOINTS_PRE["Shin" + side] = Vector(knee)
        JOINTS_PRE["Toe" + side] = Vector(toe)
        limb(th_f, hip, knee, 0.27, 0.20, sides=10, jitter=0.0)
        limb(sn_f, knee, ankle, 0.20, 0.12, sides=10, jitter=0.0)
        limb(sn_f, ankle, toe, 0.15, 0.07, sides=8, jitter=0.0)
        joint(th_f, hip, 0.36)
        joint(th_f, knee, 0.27)
        joint(sn_f, knee, 0.27)                                                  # same sphere again: no gap at the knee
        joint(sn_f, ankle, 0.19)
        for dx in (-0.15, 0.0, 0.15):
            spike(sn_k, (s * 0.55 + dx, 0.12, 0.7), (s * 0.55 + dx * 2.2, 0.0, 1.45), 0.07, sides=4)
        spike(sn_k, knee, (s * 0.7, 2.25, 1.35), 0.14)

        # arms: shoulder, upper arm, elbow | forearm, wrist, palm, fingers
        sh = (s * 0.8, 6.35, 0.5)
        el = (s * 1.3, 4.3, 0.95 + 0.1 * s)
        wr = (s * 1.15, 2.1, 1.75)
        hand = (s * 1.1, 1.3 if s > 0 else 0.9, 2.0)
        JOINTS_PRE["Arm" + side] = Vector(sh)
        JOINTS_PRE["Forearm" + side] = Vector(el)
        JOINTS_PRE["Hand" + side] = Vector(hand)
        limb(up_f, sh, el, 0.24, 0.17, sides=10, jitter=0.0)
        joint(up_f, sh, 0.37)
        joint(up_f, el, 0.27)
        limb(fo_f, el, wr, 0.17, 0.10, sides=10, jitter=0.0)
        limb(fo_f, wr, hand, 0.14, 0.09, sides=8, jitter=0.0)
        joint(fo_f, el, 0.27)                                                    # same sphere again: no gap when the elbow bends
        joint(fo_f, wr, 0.17)
        sphere(fo_f, hand, (0.22, 0.17, 0.12), BODY, u=9, v=7)                   # palm
        spike(up_k, el, (s * 1.9, 4.6, 0.1), 0.15)
        spike(up_k, sh, (s * 1.7, 7.0, -0.2), 0.2)
        for k, dx in enumerate((-0.3, -0.1, 0.1, 0.3)):
            finger(fo_k, (hand[0] + dx * 0.6, hand[1] - 0.04, hand[2] + 0.04), s, k, 0.8 + 0.1 * k)
        thumb(fo_k, (hand[0] - s * 0.18, hand[1] + 0.02, hand[2] - 0.02), s)
        for k in (0.25, 0.6):
            base = Vector(el).lerp(Vector(wr), k)
            spike(fo_k, base, base + Vector((s * 0.1, -1.4 - k, 0.15)), 0.1)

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

    # neck (two segments, fused with the body), faceless head (own piece), big human ears
    limb(bm, (0, 6.5, 0.8), (0, 6.75, 1.5), 0.3, 0.26, sides=10, jitter=0.0)
    limb(bm, (0, 6.7, 1.45), (0, 6.95, 2.0), 0.26, 0.24, sides=10, jitter=0.0)
    joint(bm, (0, 6.72, 1.5), 0.3)
    JOINTS_PRE["Head"] = Vector((0, 6.95, 2.0))              # neck top: the head bows around here
    hd = parts["Head"][1]
    sphere(hd, HEAD_CENTER, HEAD_RADII, HEAD, u=14, v=11, jitter=0.02)
    ears = []
    for s in (-1, 1):
        c = HEAD_CENTER + Vector((s * 0.54, 0.12, -0.20))     # outside the skull so the ear is not buried
        ears.append(human_ear(hd, c, (s * 1.0, -0.15, 0.80), height=1.3, width=0.9))

    # the long claws hang lower than the feet: lengthen the legs (only) until the feet share the floor with them
    lows = {n: min(v.co.y for b in pair for v in b.verts) for n, pair in parts.items()}
    drop = min(lows[n] for n in LEG_PIECES) - min(lows.values())
    for n in LEG_PIECES:
        for b in parts[n]:
            for v in b.verts:
                v.co.y = stretch_leg_y(v.co.y, drop)
    for k, p in JOINTS_PRE.items():
        if k[:-1] in ("Shin", "Toe"):
            p.y = stretch_leg_y(p.y, drop)
    print("LEGS lengthened by %.2f studs" % (drop * HEIGHT_SCALE))

    # fit: scale, lowest point on the floor
    allb = [b for pair in parts.values() for b in pair]
    for b in allb:
        bmesh.ops.scale(b, vec=Vector((HEIGHT_SCALE,) * 3), verts=b.verts[:])
    shift = -min(v.co.y for b in allb for v in b.verts)

    def fin(p):                                  # pre-scale point -> final Roblox-space point
        return Vector(p) * HEIGHT_SCALE + Vector((0, shift, 0))
    INFO["head"] = fin(HEAD_CENTER)
    INFO["head_radii"] = Vector(HEAD_RADII) * HEIGHT_SCALE
    INFO["ears"] = [{"center": fin(e["center"]), "u": e["u"], "v": e["v"], "n": e["n"],
                     "a": e["a"] * HEIGHT_SCALE, "b": e["b"] * HEIGHT_SCALE, "height": e["height"] * HEIGHT_SCALE}
                    for e in ears]
    INFO["joints"] = {k: fin(v) for k, v in JOINTS_PRE.items()}

    objs = {}
    for name, (fz, kp) in parts.items():
        made = []
        for tag_, b in (("fuse", fz), ("keep", kp)):
            if not b.verts:
                b.free()
                continue
            bmesh.ops.translate(b, vec=Vector((0, shift, 0)), verts=b.verts[:])
            bmesh.ops.transform(b, matrix=TO_BLENDER, verts=b.verts[:])
            bmesh.ops.recalc_face_normals(b, faces=b.faces[:])
            mesh = bpy.data.meshes.new(name + "_" + tag_)
            b.to_mesh(mesh)
            b.free()
            o = bpy.data.objects.new(name + "_" + tag_, mesh)
            bpy.context.scene.collection.objects.link(o)
            made.append((tag_, o))
        objs[name] = made

    result = []
    for name, made in objs.items():
        fused = dict(made).get("fuse")
        keep = dict(made).get("keep")
        base = fused or keep
        if fused is not None:                       # fuse the organic part into one surface, then thin it out
            bpy.ops.object.select_all(action="DESELECT")
            fused.select_set(True)
            bpy.context.view_layer.objects.active = fused
            fused.data.remesh_voxel_size = VOXEL
            fused.data.remesh_voxel_adaptivity = 0.0
            bpy.ops.object.voxel_remesh()
            tri = sum(len(p.vertices) - 2 for p in fused.data.polygons)
            print("PIECE", name, "fused tris after remesh", tri)
            dec = fused.modifiers.new("dec", "DECIMATE")
            dec.ratio = min(1.0, PIECE_FUSE_TRIS[name] / max(tri, 1))
            bpy.ops.object.modifier_apply(modifier="dec")
            if "region" in fused.data.attributes:
                fused.data.attributes.remove(fused.data.attributes["region"])
            attr = fused.data.attributes.new("region", "INT", "FACE")
            attr.data.foreach_set("value", [BODY] * len(fused.data.polygons))
        if fused is not None and keep is not None:
            bpy.ops.object.select_all(action="DESELECT")
            fused.select_set(True)
            keep.select_set(True)
            bpy.context.view_layer.objects.active = fused
            bpy.ops.object.join()
        base.name = name
        base.data.name = name
        bpy.ops.object.select_all(action="DESELECT")
        base.select_set(True)
        bpy.context.view_layer.objects.active = base
        tri_mod = base.modifiers.new("tri", "TRIANGULATE")
        bpy.ops.object.modifier_apply(modifier="tri")
        regions = base.data.attributes["region"].data
        base.data.polygons.foreach_set("use_smooth", [regions[i].value != SPIKE for i in range(len(base.data.polygons))])
        result.append(base)
    return result


def place_origins(objs):
    """Move each piece's origin to its joint (feet-centre for the body) without moving the geometry."""
    for o in objs:
        if o.name == "Body":
            continue
        j = TO_BLENDER.to_3x3() @ INFO["joints"][o.name]
        o.data.transform(Matrix.Translation(-j))
        o.location = j


# ----------------------------------------------------------------------------- UV + painted texture
def unwrap(objs):
    """One shared atlas for every piece: unwrap all objects together in multi-object edit mode."""
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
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


def rasterise(objs, size):
    """Interpolate Roblox-space position and face region for every texel (all pieces share the atlas)."""
    pos = np.zeros((size, size, 3))
    reg = np.zeros((size, size), dtype=int)
    filled = np.zeros((size, size), dtype=bool)
    for obj in objs:
        before = filled.copy()
        own = np.zeros_like(filled)
        _raster_obj(obj, size, pos, reg, own)
        print("ATLAS overlap with earlier pieces: %-9s %d texels" % (obj.name, int((own & before).sum())))
        filled |= own
    return pos, reg, filled


def _raster_obj(obj, size, pos, reg, filled):
    mesh = obj.data
    uv = mesh.uv_layers.active.data
    region_attr = mesh.attributes["region"].data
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


def make_texture(objs):
    pos, reg, filled = rasterise(objs, TEX_SIZE)
    print("TEXELS FILLED %.1f%%" % (100.0 * filled.mean()))
    img = smudge(paint(pos, reg), filled)
    rgba = np.concatenate([img, np.ones(img.shape[:2] + (1,))], axis=-1)
    image = bpy.data.images.new("Monster_Painted_Texture", TEX_SIZE, TEX_SIZE, alpha=False)
    image.pixels.foreach_set(rgba.astype(np.float32).ravel())
    image.filepath_raw = TEX_PATH
    image.file_format = "PNG"
    image.save()
    return image


def make_material(objs, image):
    mat = bpy.data.materials.new("Monster_Painted")
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = image
    tex.interpolation = "Linear"
    nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    bsdf.inputs["Roughness"].default_value = 1.0
    for obj in objs:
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


# ----------------------------------------------------------------------------- pose preview
# The same maths MonsterAnimate.client.luau uses, in Roblox ROOT space (the monster faces -Z there; the
# authored mesh faces +Z, so authored <-> root is a 180 degree turn about Y).
FLIP = Matrix(((-1, 0, 0, 0), (0, 1, 0, 0), (0, 0, -1, 0), (0, 0, 0, 1)))


def rx(a):
    return Matrix.Rotation(a, 4, "X")


def rz(a):
    return Matrix.Rotation(a, 4, "Z")


def about(j, r):
    return Matrix.Translation(j) @ r @ Matrix.Translation(-j)


def root_joint(name):
    return FLIP.to_3x3() @ INFO["joints"][name]


def pose_matrices(P):
    """P: body (pitch about the hips; the legs stay planted), head (pitch), and per root-side (+1 = +X,
    -1 = -X): sh, abd, el."""
    hips = (root_joint("LegL") + root_joint("LegR")) / 2
    mb = about(hips, rx(P.get("body", 0.0)))
    out = {"Body": mb}
    for leg in LEG_PIECES:
        out[leg] = Matrix.Identity(4)
    out["Head"] = mb @ about(root_joint("Head"), rx(P.get("head", 0.0)))
    for side_name in ("L", "R"):
        js = root_joint("Arm" + side_name)
        je = root_joint("Forearm" + side_name)
        sd = 1 if js.x > 0 else -1
        arm = mb @ about(js, rx(P["sh"][sd]) @ rz(sd * P["abd"][sd]))
        out["Arm" + side_name] = arm
        out["Forearm" + side_name] = arm @ about(je, rx(P["el"][sd]))
    return out


def apply_pose(objs, P):
    mats = pose_matrices(P)
    for o in objs:
        rest = Matrix.Translation(TO_BLENDER.to_3x3() @ INFO["joints"][o.name]) if o.name != "Body" else Matrix.Identity(4)
        auth_to_b = TO_BLENDER
        m_auth = FLIP @ mats[o.name] @ FLIP
        o.matrix_world = auth_to_b @ m_auth @ auth_to_b.inverted() @ rest


def pose_point(name, local_auth_point, P):
    """Where a point (authored final space) of piece `name` ends up, in root space."""
    return pose_matrices(P)[name] @ (FLIP.to_3x3() @ local_auth_point)


def solve_stun(head_pitch, body_pitch):
    """Grid search the arm angles that put each palm on the outside of the matching ear."""
    best = {}
    for side_name in ("L", "R"):
        palm_auth = INFO["joints"]["Hand" + side_name]
        js = root_joint("Arm" + side_name)
        sd = 1 if js.x > 0 else -1
        for e in INFO["ears"]:
            ear_root = FLIP.to_3x3() @ e["center"]
            if (ear_root.x > 0) != (sd > 0):
                continue
            n_root = FLIP.to_3x3() @ e["n"]
            mats = pose_matrices({"body": body_pitch, "head": head_pitch, "sh": {1: 0, -1: 0}, "abd": {1: 0, -1: 0}, "el": {1: 0, -1: 0}})
            target = mats["Head"] @ ear_root + n_root.normalized() * 0.35
        res = (1e9, None)
        for sh in range(0, 151, 5):
            for abd in range(-20, 76, 5):
                for el in range(0, 171, 5):
                    P = {"body": body_pitch, "head": head_pitch,
                         "sh": {sd: math.radians(sh), -sd: 0.0}, "abd": {sd: math.radians(abd), -sd: 0.0},
                         "el": {sd: math.radians(el), -sd: 0.0}}
                    d = (pose_point("Forearm" + side_name, palm_auth, P) - target).length
                    if d < res[0]:
                        res = (d, (sh, abd, el))
        best[sd] = res
    return best


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.unit_settings.system = "NONE"
    sc.unit_settings.scale_length = 1.0
    objs = build_mesh()
    tris = sum(len(o.data.polygons) for o in objs)
    for o in objs:
        print("TRIS", o.name, len(o.data.polygons))
    print("TRIS total", tris)
    assert tris < TRI_BUDGET, "triangle budget exceeded"
    unwrap(objs)
    image = make_texture(objs)
    make_material(objs, image)
    place_origins(objs)

    os.makedirs(os.path.dirname(FBX_PATH), exist_ok=True)
    os.makedirs(os.path.dirname(PREVIEW_FRONT), exist_ok=True)
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.export_scene.fbx(
        filepath=FBX_PATH, use_selection=True, object_types={"MESH"},
        axis_forward="-Z", axis_up="Y", global_scale=1.0,
        apply_unit_scale=True, apply_scale_options="FBX_SCALE_UNITS",
        bake_space_transform=True, mesh_smooth_type="FACE",
        use_mesh_modifiers=True, add_leaf_bones=False, path_mode="COPY", embed_textures=True)
    print("EXPORTED", FBX_PATH, [o.name for o in objs])
    h = INFO["head"]
    # front is Blender -Y; Roblox (x, y, z) is Blender (x, -z, y)
    render(PREVIEW_FRONT, (0.0, -17.0, 4.6), (0.0, 0.0, 4.2), lens=35)
    render(PREVIEW_SIDE, (10.0, -16.0, 4.8), (0.0, 0.3, 4.2), lens=35)
    render(PREVIEW_FACE, (2.2, -h.z - 4.6, h.y + 0.3), (0.0, -h.z, h.y), lens=50, res=(900, 900))

    # pose previews (same angles as MonsterAnimate); stun angles are solved so the palms cover the ears
    HEAD_BOW, HUNCH = math.radians(-32), math.radians(-20)
    sol = solve_stun(HEAD_BOW, HUNCH)
    for sd, (d, ang) in sol.items():
        print("STUN side", sd, "palm-to-ear error %.2f" % d, "shoulder/abduct/elbow deg", ang)
    stun = {"body": HUNCH, "head": HEAD_BOW, "sh": {}, "abd": {}, "el": {}}
    for sd, (d, ang) in sol.items():
        stun["sh"][sd], stun["abd"][sd], stun["el"][sd] = (math.radians(a) for a in ang)
    apply_pose(objs, stun)
    render(PREVIEW_STUN, (0.0, -17.0, 4.6), (0.0, 0.0, 4.2), lens=35)
    render(PREVIEW_STUN_SIDE, (16.0, 0.0, 4.4), (0.0, 0.0, 4.4), lens=35)
    chase = {"body": math.radians(-24), "head": math.radians(-10),
             "sh": {1: math.radians(72), -1: math.radians(52)}, "abd": {1: math.radians(8), -1: math.radians(8)},
             "el": {1: math.radians(18), -1: math.radians(40)}}
    apply_pose(objs, chase)
    render(PREVIEW_CHASE, (10.0, -16.0, 4.8), (0.0, 0.3, 4.2), lens=35)
    print("RENDERED")


main()
