"""Subway Train with a painted texture (rust, panel seams, grimy floor, seat fabric).

Run:  blender --background --python assets/blender/build_train_painted.py

Reuses the geometry of build_train.py. The three big pieces (Body, Interior, Undercarriage) are UV
unwrapped into ONE shared atlas, a procedural shader paints it, Cycles bakes it to a PNG, and the FBX is
exported with that image. Glass, Stripe, Lights and Doors stay plain (TrainSkin colours them in Roblox).
In Roblox: if the importer drops the embedded image, upload the PNG and set TextureID on Body, Interior
and Undercarriage (TrainSkin.TEXTURE_ID does that for you).
Outputs: assets/export/SubwayTrain_Painted.fbx, SubwayTrain_Painted_Texture.png,
         assets/preview/train_painted_*.png
"""
import math
import os

import bmesh
import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", ".."))
EXPORT = os.path.join(ROOT, "assets", "export")
PREVIEW = os.path.join(ROOT, "assets", "preview")
FBX_PATH = os.path.join(EXPORT, "SubwayTrain_Painted.fbx")
TEX_PATH = os.path.join(EXPORT, "SubwayTrain_Painted_Texture.png")
TEX_SIZE = 2048

# --- load the geometry builders from build_train.py without running its main() ---
_src_path = os.path.join(HERE, "build_train.py")
with open(_src_path) as _f:
    _src = _f.read()
_src = _src.rstrip()
assert _src.endswith("main()")
_src = _src[: -len("main()")]
NS = {"__name__": "build_train", "__file__": _src_path}
exec(compile(_src, _src_path, "exec"), NS)


# ------------------------------------------------------------------ node helpers
class Shader:
    def __init__(self, mat):
        mat.use_nodes = True
        self.nt = mat.node_tree
        self.nt.nodes.clear()

    def node(self, kind, **props):
        n = self.nt.nodes.new(kind)
        for k, v in props.items():
            setattr(n, k, v)
        return n

    def put(self, socket, value):
        if isinstance(value, bpy.types.NodeSocket):
            self.nt.links.new(value, socket)
        else:
            socket.default_value = value

    def math(self, op, a, b=None, clamp=False):
        n = self.node("ShaderNodeMath", operation=op, use_clamp=clamp)
        self.put(n.inputs[0], a)
        if b is not None:
            self.put(n.inputs[1], b)
        return n.outputs[0]

    def mix(self, fac, a, b):
        n = self.node("ShaderNodeMix", data_type="RGBA")
        self.put(n.inputs[0], fac)
        self.put(n.inputs[6], a)
        self.put(n.inputs[7], b)
        return n.outputs[2]

    def noise(self, vec, scale, detail=4.0, rough=0.55):
        n = self.node("ShaderNodeTexNoise")
        self.put(n.inputs["Vector"], vec)
        n.inputs["Scale"].default_value = scale
        n.inputs["Detail"].default_value = detail
        n.inputs["Roughness"].default_value = rough
        return n.outputs["Fac"]

    def ramp(self, fac, stops):
        n = self.node("ShaderNodeValToRGB")
        n.color_ramp.elements[0].position = stops[0][0]
        n.color_ramp.elements[0].color = (stops[0][1],) * 3 + (1,)
        n.color_ramp.elements[1].position = stops[1][0]
        n.color_ramp.elements[1].color = (stops[1][1],) * 3 + (1,)
        self.put(n.inputs["Fac"], fac)
        return n.outputs["Color"]  # grey ramp: use as a float via .r below

    def scaled(self, vec, sx, sy, sz):
        n = self.node("ShaderNodeMapping")
        self.put(n.inputs["Vector"], vec)
        n.inputs["Scale"].default_value = (sx, sy, sz)
        return n.outputs["Vector"]

    def rgb(self, r, g, b):
        n = self.node("ShaderNodeRGB")
        n.outputs[0].default_value = (r, g, b, 1)
        return n.outputs[0]

    def tint(self, color, fac):
        """colour * fac (fac float socket)."""
        n = self.node("ShaderNodeMix", data_type="RGBA", blend_type="MULTIPLY")
        self.put(n.inputs[0], 1.0)
        self.put(n.inputs[6], color)
        g = self.node("ShaderNodeCombineColor")
        for i in range(3):
            self.put(g.inputs[i], fac)
        self.put(n.inputs[7], g.outputs[0])
        return n.outputs[2]


def smooth_mask(sh, x, lo, hi):
    """0 below lo, 1 above hi (linear)."""
    return sh.math("DIVIDE", sh.math("SUBTRACT", x, lo), hi - lo, clamp=True)


def build_paint_material():
    mat = bpy.data.materials.new("TrainPaint")
    sh = Shader(mat)
    tc = sh.node("ShaderNodeTexCoord")
    pos = tc.outputs["Object"]
    geo = sh.node("ShaderNodeNewGeometry")
    normal = geo.outputs["Normal"]
    xyz = sh.node("ShaderNodeSeparateXYZ")
    sh.put(xyz.inputs[0], pos)
    X, Y, Z = xyz.outputs[0], xyz.outputs[1], xyz.outputs[2]
    nxyz = sh.node("ShaderNodeSeparateXYZ")
    sh.put(nxyz.inputs[0], normal)
    NZ = nxyz.outputs[2]

    n_big = sh.noise(sh.scaled(pos, 0.35, 0.35, 0.35), 1.0, 5)
    n_fine = sh.noise(sh.scaled(pos, 5.0, 5.0, 5.0), 1.0, 8)
    n_speck = sh.noise(sh.scaled(pos, 22.0, 22.0, 22.0), 1.0, 2, 0.7)
    n_streak = sh.noise(sh.scaled(pos, 1.4, 1.4, 0.10), 1.0, 4)  # tall thin streaks

    # ---- Body: painted metal, rust streaks low and at the roof edge, seams, grimy floor
    base = sh.mix(n_big, sh.rgb(0.20, 0.23, 0.26), sh.rgb(0.34, 0.37, 0.40))
    low = sh.math("SUBTRACT", 1.0, smooth_mask(sh, Z, 0.5, 8.0), clamp=True)  # 1 at the bottom
    rust_amt = sh.math("MULTIPLY", smooth_mask(sh, n_streak, 0.42, 0.62), sh.math("ADD", sh.math("MULTIPLY", low, 0.9), 0.15), clamp=True)
    body = sh.mix(rust_amt, base, sh.rgb(0.33, 0.16, 0.08))
    body = sh.tint(body, sh.math("SUBTRACT", 1.15, sh.math("MULTIPLY", n_fine, 0.45)))
    # panel seams every 3 studs in height / 5.2 along the length
    seam_z = sh.math("LESS_THAN", sh.math("FRACT", sh.math("DIVIDE", Z, 3.0)), 0.03)
    seam_y = sh.math("LESS_THAN", sh.math("FRACT", sh.math("DIVIDE", Y, 5.2)), 0.012)
    seam = sh.math("MAXIMUM", seam_z, seam_y)
    body = sh.tint(body, sh.math("SUBTRACT", 1.0, sh.math("MULTIPLY", seam, 0.55)))
    # rivet-like speckle
    body = sh.tint(body, sh.math("SUBTRACT", 1.1, sh.math("MULTIPLY", smooth_mask(sh, n_speck, 0.6, 0.8), 0.35)))
    # the floor (upward faces near the bottom): dark worn linoleum with a yellow safety strip by the doors
    floor_mask = sh.math("MULTIPLY", smooth_mask(sh, NZ, 0.85, 0.95), sh.math("SUBTRACT", 1.0, smooth_mask(sh, Z, 0.85, 1.0)))
    floor = sh.tint(sh.rgb(0.16, 0.16, 0.15), sh.math("ADD", 0.7, sh.math("MULTIPLY", n_fine, 0.7)))
    door_x = sh.math("GREATER_THAN", sh.math("ABSOLUTE", X), 4.9)
    strip = sh.math("MULTIPLY", door_x, sh.math("LESS_THAN", sh.math("ABSOLUTE", X), 5.4))
    floor = sh.mix(sh.math("MULTIPLY", strip, 0.8), floor, sh.rgb(0.55, 0.45, 0.10))
    body = sh.mix(floor_mask, body, floor)

    # ---- Interior: maroon seat fabric, scuffed grey poles
    seat_mask = sh.math("MULTIPLY", sh.math("LESS_THAN", Z, 3.95), sh.math("GREATER_THAN", sh.math("ABSOLUTE", X), 3.4))
    fabric = sh.mix(n_big, sh.rgb(0.26, 0.10, 0.09), sh.rgb(0.40, 0.18, 0.14))
    weave = sh.math("LESS_THAN", sh.math("FRACT", sh.math("DIVIDE", Y, 0.5)), 0.12)
    fabric = sh.tint(fabric, sh.math("SUBTRACT", 1.1, sh.math("MULTIPLY", weave, 0.25)))
    fabric = sh.tint(fabric, sh.math("ADD", 0.7, sh.math("MULTIPLY", n_fine, 0.6)))
    metal = sh.mix(n_fine, sh.rgb(0.42, 0.44, 0.45), sh.rgb(0.66, 0.68, 0.68))
    interior = sh.mix(seat_mask, metal, fabric)

    # ---- Undercarriage: black grease with rust
    under = sh.mix(smooth_mask(sh, n_big, 0.45, 0.7), sh.rgb(0.07, 0.07, 0.08), sh.rgb(0.28, 0.14, 0.07))
    under = sh.tint(under, sh.math("ADD", 0.6, sh.math("MULTIPLY", n_fine, 0.8)))

    # ---- pick by object index (1 body, 2 interior, 3 undercarriage)
    info = sh.node("ShaderNodeObjectInfo")
    idx = info.outputs["Object Index"]
    is_int = sh.math("COMPARE", idx, 2.0)
    n = sh.nt.nodes[-1]
    n.inputs[2].default_value = 0.5
    is_und = sh.math("COMPARE", idx, 3.0)
    n = sh.nt.nodes[-1]
    n.inputs[2].default_value = 0.5
    color = sh.mix(is_int, body, interior)
    color = sh.mix(is_und, color, under)

    emit = sh.node("ShaderNodeEmission")
    sh.put(emit.inputs["Color"], color)
    out = sh.node("ShaderNodeOutputMaterial")
    sh.nt.links.new(emit.outputs[0], out.inputs["Surface"])
    return mat


def bake_texture(objs, mat):
    img = bpy.data.images.new("TrainPaint", TEX_SIZE, TEX_SIZE)
    img.colorspace_settings.name = "sRGB"
    img_node = mat.node_tree.nodes.new("ShaderNodeTexImage")
    img_node.image = img
    mat.node_tree.nodes.active = img_node
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = 1
    sc.cycles.bake_type = "EMIT"
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.object.bake(type="EMIT", margin=6, use_clear=True)
    img.filepath_raw = TEX_PATH
    img.file_format = "PNG"
    img.save()
    return img


def final_material(img):
    mat = bpy.data.materials.new("TrainAtlas")
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = img
    nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    bsdf.inputs["Roughness"].default_value = 1.0
    return mat


def build_cab_glass():
    """Cab windows only: the door windows would stay in the openings while the Roblox door parts slide."""
    bm = bmesh.new()
    HL = NS["HL"]
    NS["box"](bm, (-5.0, 5.1, HL + 0.05), (5.0, 7.2, HL + 0.15))
    NS["box"](bm, (-2.8, 5.4, -HL - 0.15), (2.8, 7.0, -HL - 0.05))
    return NS["finish"]("Glass", bm, (0.35, 0.50, 0.58, 1))


def unwrap_together(objs):
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(66), island_margin=0.004, area_weight=0.0)
    bpy.ops.uv.select_all(action="SELECT")
    bpy.ops.uv.pack_islands(margin=0.004)
    bpy.ops.object.mode_set(mode="OBJECT")


def preview(path, loc, target, lens=40, res=(1280, 720)):
    sc = bpy.context.scene
    cam_data = bpy.data.cameras.new("cam")
    cam_data.lens = lens
    cam_data.clip_start = 0.05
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
    sh.color_type = "TEXTURE"
    sh.show_object_outline = False
    sc.display.render_aa = "8"
    sc.view_settings.view_transform = "Standard"
    sc.world = bpy.data.worlds.new("w")
    sc.world.color = (0.30, 0.33, 0.36)
    sc.render.filepath = path
    sc.render.image_settings.file_format = "PNG"
    bpy.ops.render.render(write_still=True)
    bpy.data.objects.remove(cam)


def main():
    NS["reset_scene"]()
    body = NS["build_body"]()
    interior = NS["build_interior"]()
    doors = NS["build_doors"]()
    glass = build_cab_glass()
    under = NS["build_undercarriage"]()
    stripe = NS["build_stripe"]()
    lights = NS["build_lights"]()
    painted = [body, interior, under]
    for i, o in enumerate(painted, start=1):
        o.pass_index = i
    objs = painted + [doors, glass, stripe, lights]

    unwrap_together(painted)
    paint = build_paint_material()
    for o in painted:
        o.data.materials.clear()
        o.data.materials.append(paint)
    img = bake_texture(painted, paint)
    atlas = final_material(img)
    for o in painted:
        o.data.materials.clear()
        o.data.materials.append(atlas)

    os.makedirs(EXPORT, exist_ok=True)
    os.makedirs(PREVIEW, exist_ok=True)
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.export_scene.fbx(
        filepath=FBX_PATH, use_selection=True, object_types={"MESH"},
        axis_forward="-Z", axis_up="Y", global_scale=1.0,
        apply_unit_scale=True, apply_scale_options="FBX_SCALE_UNITS",
        bake_space_transform=True, mesh_smooth_type="FACE",
        use_mesh_modifiers=True, add_leaf_bones=False,
        path_mode="COPY", embed_textures=True)
    print("EXPORTED", FBX_PATH)

    # previews: outside 3/4 view, and from inside the cabin looking toward the front (front is Blender -Y)
    names = {o.name for o in objs}
    preview(os.path.join(PREVIEW, "train_painted_outside.png"), (44, -58, 13), (0, -3, 3.5))
    preview(os.path.join(PREVIEW, "train_painted_inside.png"), (0, 12.0, 4.6), (0, -8, 3.2), lens=24)
    print("RENDERED", names)


main()
