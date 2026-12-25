"""Builds the website's athlete in Blender: a muscular human from MPFB (MakeHuman), fitted sports kit cut from the
model's own clothing layer, trainers, boxing gloves modelled here and skin painted here: pores, creases, nails,
cropped hair. Writes frontend/assets/athlete/athlete.bin (mesh, skin weights, baked ambient occlusion; read by
frontend/js/athlete-body.js) and, in the work dir, skin.png, skin-normal.png, hand.png and hand-normal.png, which are
converted to WebP next to it.

  BLENDER_USER_RESOURCES=<profile with MPFB> Blender -b --python ml_lab/scripts/build_athlete.py -- \
      <MakeHuman system assets dir> <output dir> <work dir>

The model is made of CC0 assets, see frontend/assets/photos/CREDITS.md.
"""
import glob
import json
import os
import struct
import sys
from types import SimpleNamespace

import bmesh
import bpy
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree

ASSETS, OUT, WORK = sys.argv[sys.argv.index("--") + 1:][:3]
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.preferences.addon_enable(module="bl_ext.user_default.mpfb")
import bl_ext.user_default.mpfb as mpfb  # noqa: E402
from bl_ext.user_default.mpfb.services.humanservice import HumanService  # noqa: E402
from bl_ext.user_default.mpfb.services.targetservice import TargetService  # noqa: E402

macro = TargetService.get_default_macro_info_dict()
macro.update(gender=1.0, age=0.5, muscle=0.97, weight=0.42, proportions=0.95, height=0.6)
macro["race"] = {"asian": 0.0, "caucasian": 0.12, "african": 0.88}
human = HumanService.create_human(macro_detail_dict=macro, scale=0.1)
targets = os.path.join(os.path.dirname(mpfb.__file__), "data", "targets")
for name, weight in {
    "torso/torso-vshape-incr": .1, "torso/torso-muscle-pectoral-incr": .4, "torso/torso-muscle-dorsi-incr": .15,
    "stomach/stomach-tone-incr": .8, "arms/*-upperarm-muscle-incr": .45, "arms/*-upperarm-shoulder-muscle-incr": .3,
    "arms/*-lowerarm-muscle-incr": .45, "legs/*-upperleg-muscle-incr": .3, "legs/*-lowerleg-muscle-incr": .5,
}.items():
    found = glob.glob(os.path.join(targets, name + ".target.gz"))
    assert found, name
    for path in found:
        TargetService.load_target(human, path, weight=weight)
rig = HumanService.add_builtin_rig(human, "game_engine")
BONES = [b.name for b in rig.data.bones if b.name != "Root"]
HEAD = {b.name: np.array(b.head_local) for b in rig.data.bones}
TAIL = {b.name: np.array(b.tail_local) for b in rig.data.bones}


def asset(kind, name):
    return HumanService.add_mhclo_asset(os.path.join(ASSETS, kind, name, name + ".mhclo"), human,
                                        asset_type=kind.capitalize(), subdiv_levels=0)


shoes = asset("clothes", "shoes05")
brows, lashes, eyes = asset("eyebrows", "eyebrow001"), asset("eyelashes", "eyelashes01"), asset("eyes", "high-poly")


def coords(o):
    out = np.empty(len(o.data.vertices) * 3)
    if o.data.shape_keys:
        mix = o.shape_key_add(name="mix", from_mix=True)
        mix.data.foreach_get("co", out)
        o.shape_key_remove(mix)
    else:
        o.data.vertices.foreach_get("co", out)
    return out.reshape(-1, 3)


def part(name, source, keep, levels, plain_uv=False):
    """A new object from the faces of `source` whose vertices all pass `keep`, subdivided."""
    co = coords(source)
    mesh = source.data.copy()
    o = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(o)
    for g in source.vertex_groups:
        o.vertex_groups.new(name=g.name)
    if mesh.shape_keys:
        o.shape_key_clear()
    mesh.vertices.foreach_set("co", co.ravel())
    bm = bmesh.new()
    bm.from_mesh(mesh)
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not keep[v.index]], context="VERTS")
    bm.to_mesh(mesh)
    bm.free()
    if levels:
        m = o.modifiers.new("s", "SUBSURF")
        m.levels = levels
        m.boundary_smooth = "PRESERVE_CORNERS"
        if plain_uv:
            m.uv_smooth = "NONE"
        done = bpy.data.meshes.new_from_object(o.evaluated_get(bpy.context.evaluated_depsgraph_get()),
                                               preserve_all_data_layers=True, depsgraph=bpy.context.evaluated_depsgraph_get())
        o.modifiers.clear()
        o.data = done
    return o


def in_group(o, name):
    index = o.vertex_groups[name].index
    return np.array([any(g.group == index and g.weight > .01 for g in v.groups) for v in o.data.vertices])


def cut(bm, point, normal, where=lambda c: True):
    """Removes what lies on the side the normal points to, with a clean edge."""
    normal = Vector(normal).normalized()
    faces = [f for f in bm.faces if where(f.calc_center_median())]
    geom = list({e for f in faces for e in f.edges}) + list({v for f in faces for v in f.verts}) + faces
    bmesh.ops.bisect_plane(bm, geom=geom, plane_co=point, plane_no=normal, dist=1e-5)
    gone = [f for f in bm.faces if where(f.calc_center_median()) and (f.calc_center_median() - Vector(point)).dot(normal) > 0]
    bmesh.ops.delete(bm, geom=gone, context="FACES")


def carve(bm, field):
    """Removes where `field` is positive and moves the new border onto its zero line, for a smooth round edge."""
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if field(v.co) > 0], context="VERTS")
    border = [v for v in bm.verts if v.is_boundary and field(v.co) > -.02]
    line = set(border)
    for _ in range(14):
        middle = {v: [w.co.copy() for w in (e.other_vert(v) for e in v.link_edges if e.is_boundary) if w in line] for v in border}
        for v in border:
            if len(middle[v]) == 2:
                v.co = v.co * .4 + (middle[v][0] + middle[v][1]) * .3
            here, h = field(v.co), 1e-4
            g = Vector([(field(v.co + Vector(d) * h) - here) / h for d in ((1, 0, 0), (0, 1, 0), (0, 0, 1))])
            if g.length > .1:
                v.co -= g * (here / g.length_squared)


def push(bm, offset):
    """At least `offset` outside the skin."""
    for v in bm.verts:
        at, n, _, _ = skin_tree.find_nearest(v.co)
        gap, wanted = (v.co - at).dot(n), offset(v.co)
        if gap < wanted:
            v.co += n * (wanted - gap)
    bm.normal_update()


def largest(bm):
    """Keeps only the largest connected piece."""
    left, best = set(bm.verts), []
    while left:
        stack, piece = [left.pop()], []
        while stack:
            v = stack.pop()
            piece.append(v)
            for e in v.link_edges:
                w = e.other_vert(v)
                if w in left:
                    left.remove(w)
                    stack.append(w)
        if len(piece) > len(best):
            best = piece
    best = set(best)
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if v not in best], context="VERTS")


def garment(name, edit, offset, relax, pieces=1):
    o = part(name, human, in_group(human, "helper-tights"), 2)
    bm = bmesh.new()
    bm.from_mesh(o.data)
    edit(bm)
    if pieces == 1:
        largest(bm)
    bm.normal_update()
    # Outside the skin by the thickness of the cloth, then smoothed so it spans hollows instead of filling them.
    for _ in range(3):
        push(bm, offset)
        for _ in range(relax):
            bmesh.ops.smooth_vert(bm, verts=[v for v in bm.verts if not v.is_boundary], factor=.5, use_axis_x=True, use_axis_y=True, use_axis_z=True)
        bm.normal_update()
    push(bm, offset)
    # A hem: the open edges are evened out and get a visible thickness.
    edges = [e for e in bm.edges if e.is_boundary]
    for _ in range(8):
        moved = {}
        for v in {v for e in edges for v in e.verts}:
            near = [e.other_vert(v).co for e in v.link_edges if e.is_boundary]
            if len(near) == 2:
                moved[v] = v.co * .5 + (near[0] + near[1]) * .25
        for v, c in moved.items():
            v.co = c
    bm.normal_update()
    normals = {v: v.normal.copy() for e in edges for v in e.verts}
    new = [g for g in bmesh.ops.extrude_edge_only(bm, edges=edges)["geom"] if isinstance(g, bmesh.types.BMVert)]
    for v in new:
        near = min((w for w in (e.other_vert(v) for e in v.link_edges) if w in normals), key=lambda w: (w.co - v.co).length, default=None)
        if near:
            v.co = v.co - normals[near] * .006
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(o.data)
    bm.free()
    return o


skin_all = part("skin_all", human, in_group(human, "body"), 1)


def define(o, amount, most):
    """Clearer muscles: what stands out from the smoothed body stands out more. Not on head, hands and feet."""
    co, n = coords(o), len(o.data.vertices)
    ends = np.array([e.vertices for e in o.data.edges])
    degree = np.bincount(ends.ravel(), minlength=n)[:, None]
    soft = co.copy()
    for _ in range(26):
        total = np.zeros_like(soft)
        np.add.at(total, ends[:, 0], soft[ends[:, 1]])
        np.add.at(total, ends[:, 1], soft[ends[:, 0]])
        soft = soft * .5 + total / degree * .5
    step = (co - soft) * amount
    size = np.linalg.norm(step, axis=1, keepdims=True)
    step *= np.minimum(1, most / np.maximum(size, 1e-9))
    ramp = lambda x, a, b: np.clip((x - a) / (b - a), 0, 1)
    wrist = HEAD["hand_l"]
    mask = ramp(co[:, 2], HEAD["head"][2] - .02, HEAD["neck_01"][2]) * ramp(co[:, 2], .1, .2) * ramp(np.abs(co[:, 0]), wrist[0] - .06, wrist[0] - .12)
    o.data.vertices.foreach_set("co", (co + step * mask[:, None]).ravel())
    o.data.update()


define(skin_all, .9, .005)
skin_tree = BVHTree.FromPolygons([v.co for v in skin_all.data.vertices], [p.vertices for p in skin_all.data.polygons])


def limb(bone, t):
    a, b = Vector(HEAD[bone]), Vector(TAIL[bone])
    return a.lerp(b, t), b - a


def off_axis(c, bone):
    a, d = limb(bone, 0)
    return (c - a).cross(d.normalized()).length


def make_top(bm):
    for s in "lr":
        sign = 1 if s == "l" else -1
        cut(bm, *limb("upperarm_" + s, .46), where=lambda c: c.x * sign > .1 and off_axis(c, "upperarm_" + s) < .1)
    cut(bm, (0, 0, HEAD["pelvis"][2] + .04), (0, -.06, -1), where=lambda c: abs(c.x) < .3)
    base = Vector(HEAD["neck_01"])

    def neck(c):
        d = c - base
        across, depth, down = d.x / .087, (d.y + .026) / .088, min(0, d.z) / .125
        return .085 * (1 - (across * across + depth * depth + down * down) ** .5)
    carve(bm, neck)


def make_shorts(bm):
    waist = HEAD["pelvis"][2] + .075
    cut(bm, (0, 0, waist), (0, -.06, 1))
    for s in "lr":
        sign = 1 if s == "l" else -1
        cut(bm, *limb("thigh_" + s, .56), where=lambda c: c.x * sign > 0 and c.z < waist - .15)


crotch = HEAD["pelvis"][2] - .16
hem = limb("thigh_l", .56)[0].z


def shorts_gap(c):
    down = min(1, max(0, (HEAD["pelvis"][2] + .04 - c.z) / (HEAD["pelvis"][2] + .04 - hem)))
    outside = min(1, max(0, (abs(c.x) - .03) / .08))
    a = np.arctan2(c.y, abs(c.x) - .12)
    folds = .0035 * np.sin(a * 5 + c.z * 22) * down + .002 * np.sin(a * 9 - c.z * 41) * down
    return .012 + .02 * down * (.35 + .65 * outside) + folds


top = garment("top", make_top, lambda c: .0035, 2)
shorts = garment("shorts", make_shorts, shorts_gap, 1)


def make_bands(bm):
    for sd in "lr":
        sign = 1 if sd == "l" else -1
        cut(bm, *limb("lowerarm_" + sd, .93), where=lambda c: c.x * sign > .3)
    for sd in "lr":
        point, along = limb("lowerarm_" + sd, .74)
        sign = 1 if sd == "l" else -1
        cut(bm, point, -along, where=lambda c: c.x * sign > .3)
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if min(off_axis(v.co, "lowerarm_l"), off_axis(v.co, "lowerarm_r")) > .09
                               or abs(v.co.x) < abs(limb("lowerarm_l", .45)[0].x)], context="VERTS")


bands = garment("bands", make_bands, lambda c: .005, 1, pieces=2)

# ---- hands: finer than the rest, with a skin of their own ----
FINGER = ("thumb", "index", "middle", "ring", "pinky")
group_name = {g.index: g.name for g in human.vertex_groups}
human_co = coords(human)
hand_side = np.array(["" for _ in human.data.vertices], dtype=object)
body_mask = in_group(human, "body")
for v in human.data.vertices:
    c, sd = human_co[v.index], "l" if human_co[v.index][0] > 0 else "r"
    a, b = HEAD["lowerarm_" + sd], TAIL["lowerarm_" + sd]
    if body_mask[v.index] and np.dot(c - a, b - a) / np.dot(b - a, b - a) > .85 and abs(c[0]) > abs(a[0]):
        hand_side[v.index] = sd
# Each hand fills a good part of the texture instead of a corner of the body's.
base_hands = part("base_hands", human, hand_side != "", 0)
bpy.ops.object.select_all(action="DESELECT")
base_hands.select_set(True)
bpy.context.view_layer.objects.active = base_hands
bpy.ops.object.mode_set(mode="EDIT")
bpy.ops.mesh.select_all(action="SELECT")
bpy.ops.uv.select_all(action="SELECT")
bpy.ops.uv.average_islands_scale()
bpy.ops.uv.pack_islands(margin=.012)
bpy.ops.object.mode_set(mode="OBJECT")
everything = np.ones(len(base_hands.data.vertices), bool)
hands, hands_out = part("hands_fine", base_hands, everything, 2, True), part("hands", base_hands, everything, 1, True)


def frame(sd):
    """Origin at the wrist; y to the knuckles, x to the thumb, z out of the back of the hand."""
    o = HEAD["hand_" + sd]
    y = (HEAD["index_01_" + sd] + HEAD["middle_01_" + sd] + HEAD["ring_01_" + sd]) / 3 - o
    y /= np.linalg.norm(y)
    x = HEAD["index_01_" + sd] - HEAD["pinky_01_" + sd]
    x -= y * np.dot(x, y)
    x /= np.linalg.norm(x)
    z = np.cross(x, y) * (1 if sd == "r" else -1)
    # Fingers bend towards the palm.
    bend = (TAIL["middle_03_" + sd] - HEAD["middle_03_" + sd]) - (TAIL["middle_01_" + sd] - HEAD["middle_01_" + sd])
    if np.dot(z, bend) > 0:
        z = -z
    return o, np.stack([x, y, z])


FRAME = {sd: frame(sd) for sd in "lr"}
hand_co = coords(hands)
hand_no = np.empty(len(hand_co) * 3)
hands.data.vertices.foreach_get("normal", hand_no)
hand_no = hand_no.reshape(-1, 3)
nails = in_group(hands, "fingernails")
paint, crease = np.zeros((len(hand_co), 4)), np.zeros((len(hand_co), 4))
names_h = {g.index: g.name for g in hands.vertex_groups}
for v in hands.data.vertices:
    c, sd = hand_co[v.index], "l" if hand_co[v.index][0] > 0 else "r"
    o, axes = FRAME[sd]
    local = axes @ (c - o)
    back = float(axes[2] @ hand_no[v.index])
    w = {names_h[g.group]: g.weight for g in v.groups}
    best, far = 1.0, 0.0
    fingers = [f for f in FINGER if sum(w.get(f"{f}_0{i}_{sd}", 0) for i in (1, 2, 3)) > .5]
    if fingers:
        f = fingers[0]
        for i in (2, 3):
            j, t = HEAD[f"{f}_0{i}_{sd}"], TAIL[f"{f}_0{i}_{sd}"] - HEAD[f"{f}_0{i - 1}_{sd}"]
            d = float(np.dot(c - j, t / np.linalg.norm(t)))
            if abs(d) < abs(best):
                best = d
        far = 1.0
    paint[v.index] = [back * .5 + .5, float(nails[v.index]), far, 1]
    crease[v.index] = [np.clip(best, -.03, .03) / .06 + .5, np.clip(local[0] / .12 + .5, 0, 1), np.clip(local[1] / .2 + .2, 0, 1), 1]
for name, data in (("paint", paint), ("crease", crease)):
    hands.data.color_attributes.new(name, "FLOAT_COLOR", "POINT").data.foreach_set("color", data.ravel())


# The colour of the forearm, so the hands belong to the same person.
photo = bpy.data.images.load(glob.glob(os.path.join(ASSETS, "skins", "young_african_male", "*diffuse.png"))[0])
pixels = np.array(photo.pixels[:], np.float32).reshape(photo.size[1], photo.size[0], -1)[:, :, :3]


def tone(o, keep):
    co, uv = coords(o), o.data.uv_layers.active.data
    found = [pixels[int(uv[l].uv[1] % 1 * (photo.size[1] - 1)), int(uv[l].uv[0] % 1 * (photo.size[0] - 1))]
             for l, loop in enumerate(o.data.loops) if keep(co[loop.vertex_index])]
    return np.median(np.array(found), 0) ** 2.2


arm = tone(skin_all, lambda c: abs(c[0]) > abs(HEAD["lowerarm_l"][0]) + .03 and abs(c[0]) < abs(HEAD["hand_l"][0]) - .02)
print("PART forearm colour", arm.round(3))
shade_of = lambda k, warm=1.0: (*(arm * [k, k * warm, k * warm]).clip(0, 1), 1)


def nodes(name):
    """A new material and short names for building its nodes."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    t, n = m.node_tree, m.node_tree.nodes
    n.clear()
    link = t.links.new

    def add(kind, **inputs):
        node = n.new(kind)
        for k, value in inputs.items():
            key = int(k[1:]) if k[0] == "i" and k[1:].isdigit() else k
            if hasattr(value, "node"):
                link(value, node.inputs[key])
            else:
                node.inputs[key].default_value = value
        return node

    def math_(op, a, b=0.0, c=0.0, clamp=False):
        node = add("ShaderNodeMath", i0=a, i1=b, i2=c)
        node.operation, node.use_clamp = op, clamp
        return node.outputs[0]

    def step(x, low, high):
        node = add("ShaderNodeMapRange", Value=x)
        node.interpolation_type = "SMOOTHSTEP"
        node.inputs["From Min"].default_value, node.inputs["From Max"].default_value = low, high
        return node.outputs["Result"]

    def blend(f, a, b):
        node = n.new("ShaderNodeMix")
        node.data_type = "RGBA"
        for socket, value in ((node.inputs[0], f), (node.inputs[6], a), (node.inputs[7], b)):
            if hasattr(value, "node"):
                link(value, socket)
            else:
                socket.default_value = value
        return node.outputs[2]

    def split(name):
        a = n.new("ShaderNodeAttribute")
        a.attribute_name = name
        node = add("ShaderNodeSeparateColor", Color=a.outputs["Color"])
        return node.outputs

    place = n.new("ShaderNodeTexCoord").outputs["Object"]

    def noise(scale, detail=4.0):
        return add("ShaderNodeTexNoise", Vector=place, Scale=scale, Detail=detail).outputs["Fac"]

    def pores(scale, width):
        cells = n.new("ShaderNodeTexVoronoi")
        cells.feature = "DISTANCE_TO_EDGE"
        cells.inputs["Scale"].default_value = scale
        link(place, cells.inputs["Vector"])
        return step(cells.outputs["Distance"], 0.0, width)

    return SimpleNamespace(m=m, n=n, link=link, add=add, math=math_, step=step, blend=blend, split=split, noise=noise, pores=pores)


def bake(o, k, colour, height, strength, distance, files):
    """Writes the colour and the bumps of a material into two pictures."""
    bump = k.add("ShaderNodeBump", Height=height, Strength=strength, Distance=distance)
    shader = k.add("ShaderNodeBsdfPrincipled", **{"Base Color": colour, "Normal": bump.outputs["Normal"], "Roughness": 1.0})
    glow, out = k.add("ShaderNodeEmission", Color=colour), k.n.new("ShaderNodeOutputMaterial")
    k.link(shader.outputs[0], out.inputs[0])
    o.data.materials.clear()
    o.data.materials.append(k.m)
    for p in o.data.polygons:
        p.use_smooth = True
    bpy.context.scene.render.engine = "CYCLES"
    bpy.context.scene.cycles.samples = 8
    bpy.ops.object.select_all(action="DESELECT")
    o.select_set(True)
    bpy.context.view_layer.objects.active = o
    for file, kind, space in zip(files, ("EMIT", "NORMAL"), ("sRGB", "Non-Color")):
        image = bpy.data.images.new(file, 2048, 2048)
        image.colorspace_settings.name = space
        target = k.n.new("ShaderNodeTexImage")
        target.image = image
        k.n.active = target
        k.link((glow if kind == "EMIT" else shader).outputs[0], out.inputs[0])
        bpy.ops.object.bake(type=kind, margin=24, use_clear=True)
        image.filepath_raw, image.file_format = os.path.join(WORK, file + ".png"), "PNG"
        image.save()


def hand_skin(o):
    k = nodes("hand")
    add, math_, step, blend, split = k.add, k.math, k.step, k.blend, k.split
    back, nail, finger = split("paint")
    along, px, py = split("crease")
    fine, soft, wobble = k.noise(900.0), k.noise(45.0), k.noise(120.0)
    grain = k.pores(620, .16)

    # Metres from the nearest finger joint, a little uneven.
    d = math_("MULTIPLY_ADD", math_("SUBTRACT", along, .5), .06, math_("MULTIPLY_ADD", wobble, .0022, -.0011))
    line = lambda at, width: math_("SUBTRACT", 1.0, step(math_("ABSOLUTE", math_("SUBTRACT", d, at)), 0.0, width))
    palm_side, back_side = step(back, .5, .3), step(back, .55, .75)
    folds = 0.0
    for at, width, power in ((0, .0007, 1), (.0021, .0006, .7), (-.0021, .0006, .7)):
        folds = math_("MAXIMUM", folds, math_("MULTIPLY", line(at, width), power))
    folds = math_("MULTIPLY", math_("MULTIPLY", folds, palm_side), finger)
    knuckle = 0.0
    for i, at in enumerate((-.0052, -.0036, -.0019, -.0002, .0016, .0033, .005)):
        knuckle = math_("MAXIMUM", knuckle, math_("MULTIPLY", line(at, .0006), .95 - abs(i - 3) * .17))
    knuckle = math_("MULTIPLY", math_("MULTIPLY", knuckle, back_side), finger)
    # The palm's own lines: three arcs.
    arcs = 0.0
    for cx, cy, radius in ((.93, .33, .3), (.55, 1.15, .62), (.62, 1.02, .4)):
        r_ = math_("SQRT", math_("ADD", math_("POWER", math_("MULTIPLY", math_("SUBTRACT", px, cx), .75), 2.0), math_("POWER", math_("SUBTRACT", py, cy), 2.0)))
        off = math_("ABSOLUTE", math_("SUBTRACT", math_("MULTIPLY_ADD", wobble, .02, r_), radius))
        arcs = math_("MAXIMUM", arcs, math_("SUBTRACT", 1.0, step(off, 0.0, .009)))
    arcs = math_("MULTIPLY", math_("MULTIPLY", arcs, palm_side), math_("SUBTRACT", 1.0, finger))
    lines = math_("MAXIMUM", math_("MAXIMUM", folds, knuckle), math_("MULTIPLY", arcs, .8))

    near_joint = math_("MULTIPLY", math_("SUBTRACT", 1.0, step(math_("ABSOLUTE", d), .002, .011)), math_("MULTIPLY", finger, back_side))
    dorsal = blend(soft, shade_of(.8), shade_of(1.2))
    dorsal = blend(math_("MULTIPLY", near_joint, .55), dorsal, shade_of(.45))
    palmar = blend(soft, shade_of(2.3, 1.1), shade_of(3.0, 1.2))
    skin_ = blend(step(back, .56, .36), dorsal, palmar)
    skin_ = blend(math_("MULTIPLY", math_("SUBTRACT", 1.0, grain), .08), skin_, shade_of(.4))
    skin_ = blend(math_("MULTIPLY", lines, .34), skin_, shade_of(.4))
    skin_ = blend(step(nail, .35, .65), skin_, blend(soft, (.42, .23, .17, 1), (.5, .3, .23, 1)))

    smooth_nail = math_("SUBTRACT", 1.0, step(nail, .3, .6))
    height = math_("MULTIPLY_ADD", grain, .22, math_("MULTIPLY", fine, .18))
    height = math_("SUBTRACT", height, math_("MULTIPLY", lines, 1.5))
    height = math_("MULTIPLY_ADD", height, smooth_nail, math_("MULTIPLY", step(nail, .3, .7), .7))
    bake(o, k, skin_, height, .75, .0007, ("hand", "hand-normal"))


hand_skin(hands)
for o in (hands, base_hands):
    bpy.data.objects.remove(o)
hands = hands_out


# ---- boxing gloves, modelled around the fist ----
def glove(sd):
    o, axes = FRAME[sd]

    def blob(name, shapes, voxel, relax):
        bm = bmesh.new()
        for centre, radii in shapes:
            made = bmesh.ops.create_icosphere(bm, subdivisions=4, radius=1)["verts"]
            for v in made:
                v.co = Vector([v.co[i] * radii[i] / 100 + centre[i] / 100 for i in range(3)])
        mesh = bpy.data.meshes.new(name)
        bm.to_mesh(mesh)
        bm.free()
        ob = bpy.data.objects.new(name, mesh)
        bpy.context.scene.collection.objects.link(ob)
        m = ob.modifiers.new("r", "REMESH")
        m.mode, m.voxel_size = "VOXEL", voxel
        m = ob.modifiers.new("s", "SMOOTH")
        m.factor, m.iterations = .5, relax
        dg = bpy.context.evaluated_depsgraph_get()
        ob.data = bpy.data.meshes.new_from_object(ob.evaluated_get(dg))
        ob.modifiers.clear()
        return ob

    cuff = [((0, -y, 0), (4.6 + y * .05, 1.8, 4.2 + y * .05)) for y in np.arange(-1.5, 9.1, .8)]
    along = np.arange(-.6, 13.4, .7)
    wide = np.interp(along, [-1, 1.5, 4, 7, 10, 13.4], [4.5, 4.9, 5.7, 6.4, 6.6, 5.6])
    deep = np.interp(along, [-1, 1.5, 4, 7, 10, 13.4], [4.2, 4.4, 4.9, 5.5, 5.7, 4.7])
    mitt = [((-.3 * t / 13, t, .25 - .05 * t), (w, 2.6, d)) for t, w, d in zip(along, wide, deep)]
    main = blob("main", mitt + [((-.3, 13.2, -.6), (5.2, 3.4, 4.4))] + cuff, .0042, 30)
    thumb = blob("thumb", [((4.6 + 1.9 * t, 2.6 + 7.6 * t, -.8 - 1.9 * t), (2.3 + .35 * np.sin(t * 3), 2.6, 2.4 + .3 * np.sin(t * 3))) for t in np.linspace(0, 1, 12)], .0042, 14)
    out = []
    for ob in (main, thumb):
        co = coords(ob)
        mesh = ob.data
        mesh.uv_layers.new(name="uv")
        mesh.attributes.new("edge", "FLOAT", "POINT").data.foreach_set("value", co[:, 2] / .1)
        flat = np.stack([co[:, 0] / .2 + .5, (co[:, 1] + .12) / .32], 1)
        flat[:, 1] = np.clip(flat[:, 1], .002, .998)
        corner = np.empty(len(mesh.loops), int)
        mesh.loops.foreach_get("vertex_index", corner)
        mesh.uv_layers["uv"].data.foreach_set("uv", flat[corner].ravel())
        for n_ in ("hand_" + sd, "lowerarm_" + sd):
            ob.vertex_groups.new(name=n_)
        for i, c in enumerate(co):
            t = float(np.clip((c[1] + .045) / .05, 0, 1))
            t = t * t * (3 - 2 * t)
            ob.vertex_groups["hand_" + sd].add([i], t, "REPLACE")
            ob.vertex_groups["lowerarm_" + sd].add([i], 1 - t, "REPLACE")
        # The cuff follows the forearm, the rest the hand.
        fore = HEAD["hand_" + sd] - HEAD["lowerarm_" + sd]
        fore /= np.linalg.norm(fore)
        world = o + co @ axes
        bend = np.clip(-co[:, 1:2] / .03, 0, 1)
        straight = o + fore * co[:, 1:2] + (co * [1, 0, 1]) @ axes
        world = world * (1 - bend) + straight * bend
        mesh.vertices.foreach_set("co", world.ravel())
        if np.linalg.det(axes) < 0:
            mesh.flip_normals()
        mesh.update()
        out.append(ob)
    return out


glove_parts = glove("l") + glove("r")
bpy.ops.object.select_all(action="DESELECT")
for ob in glove_parts:
    ob.select_set(True)
bpy.context.view_layer.objects.active = glove_parts[0]
bpy.ops.object.join()
gloves = glove_parts[0]
gloves.name = "gloves"

# Skin under the kit is removed, except a margin at every hem.
covers = []
for o in (top, shorts, bands, shoes):
    co = coords(o)
    bm = bmesh.new()
    bm.from_mesh(o.data)
    covers.append((BVHTree.FromPolygons([Vector(c) for c in co], [p.vertices for p in o.data.polygons]),
                   [Vector(co[v.index]) for v in bm.verts if v.is_boundary] if o is not shoes else [], o))
    bm.free()
foot = HEAD["foot_l"][2]
hidden = np.zeros(len(skin_all.data.vertices), bool)
from mathutils.kdtree import KDTree  # noqa: E402
for tree, border, o in covers:
    kd = KDTree(max(1, len(border)))
    for i, c in enumerate(border):
        kd.insert(c, i)
    kd.balance()
    for v in skin_all.data.vertices:
        if hidden[v.index]:
            continue
        if o is shoes:
            hidden[v.index] = v.co.z < foot + .035
            continue
        at, n, _, d = tree.find_nearest(v.co)
        if d < .05 and (v.co - at).dot(n) < 0 and kd.find(v.co)[2] > (.13 if o is shorts else .012 if o is bands else .028):
            hidden[v.index] = True
for v in skin_all.data.vertices:  # the hands are a part of their own
    sd = "l" if v.co.x > 0 else "r"
    a, b = Vector(HEAD["lowerarm_" + sd]), Vector(TAIL["lowerarm_" + sd])
    if abs(v.co.x) > abs(a.x) and (v.co - a).dot(b - a) / (b - a).length_squared > .885:
        hidden[v.index] = True
skin = part("skin", skin_all, ~hidden, 0)


def scalp(c):
    """1 where hair grows: above a line that runs from the forehead past the temples and ears to the neck."""
    a = np.degrees(np.arctan2(np.abs(c[:, 0]), -(c[:, 1] + .035)))
    top_ = c[HEAD_ROWS, 2].max()
    line = top_ - np.interp(a, [0, 30, 52, 66, 80, 100, 118, 140, 180], [.047, .046, .058, .092, .112, .098, .125, .165, .172])
    ear_ = (np.abs(c[:, 0]) > .081) & (c[:, 2] < top_ - .085)
    return np.clip((c[:, 2] - line) / .012 + .5, 0, 1) * ~ear_


co = coords(skin)
HEAD_ROWS = co[:, 2] > HEAD["head"][2]
hair = np.where(HEAD_ROWS | (co[:, 2] > HEAD["neck_01"][2] + .03), scalp(co), 0)
skin.data.attributes.new("edge", "FLOAT", "POINT").data.foreach_set("value", hair)
rgba = np.stack([hair, hair, hair, np.ones(len(hair))], 1)
skin.data.color_attributes.new("paint", "FLOAT_COLOR", "POINT").data.foreach_set("color", rgba.ravel())


def body_skin(o):
    k = nodes("skin")
    source = k.n.new("ShaderNodeTexImage")
    source.image = photo
    grown = k.split("paint")[0]
    soft, fine, stubble = k.noise(28.0), k.noise(900.0), k.noise(1500.0, 2.0)
    grain = k.pores(420, .2)
    colour = k.blend(k.math("MULTIPLY", k.math("SUBTRACT", 1.0, grain), .1), source.outputs["Color"], shade_of(.4))
    colour = k.blend(k.math("MULTIPLY", k.step(soft, .5, .75), .22), colour, shade_of(1.5, .9))
    colour = k.blend(k.math("MULTIPLY", k.step(soft, .5, .25), .22), colour, shade_of(.55))
    # Cropped hair: dense dark dots, thinner towards the edge.
    dots = k.step(k.math("ADD", stubble, k.math("MULTIPLY", grown, .42)), .52, .72)
    cover = k.math("MULTIPLY", dots, k.step(grown, .02, .7))
    colour = k.blend(k.math("MULTIPLY", cover, .93), colour, (.006, .005, .005, 1))
    height = k.math("MULTIPLY_ADD", grain, .5, k.math("MULTIPLY", fine, .35))
    height = k.math("MULTIPLY_ADD", k.math("MULTIPLY", stubble, grown), 2.2, height)
    bake(o, k, colour, height, .6, .0006, ("skin", "skin-normal"))


body_skin(skin)
for o in (skin_all,):
    bpy.data.objects.remove(o)

# Shoes and socks are one object: the socks are the pieces that reach up the leg.
bm = bmesh.new()
bm.from_mesh(shoes.data)
sock, left = np.zeros(len(bm.verts), bool), set(bm.verts)
while left:
    stack, piece = [left.pop()], []
    while stack:
        v = stack.pop()
        piece.append(v)
        for w in (e.other_vert(v) for e in v.link_edges):
            if w in left:
                left.remove(w)
                stack.append(w)
    if max(v.co.z for v in piece) > foot + .1:
        sock[[v.index for v in piece]] = True
bm.free()
parts = {"skin": skin, "top": top, "shorts": shorts, "bands": bands, "hands": hands, "gloves": gloves}
bm = bmesh.new()
bm.from_mesh(shoes.data)
push(bm, lambda c: .004 if c.z > foot + .02 else -1)
bm.to_mesh(shoes.data)
bm.free()
for name, o, levels in (("shoes", shoes, 1), ("socks", shoes, 1), ("eyes", eyes, 0), ("brows", brows, 0), ("lashes", lashes, 0)):
    parts[name] = part(name, o, sock if name == "socks" else ~sock if name == "shoes" else np.ones(len(o.data.vertices), bool), levels)
for o in list(bpy.data.objects):
    if o not in parts.values():
        bpy.data.objects.remove(o)

# Ambient occlusion per vertex, for contact shadows that follow the body.
scene = bpy.context.scene
scene.render.engine = "CYCLES"
scene.cycles.samples = 96
scene.world = bpy.data.worlds.new("w")
scene.world.light_settings.distance = .16
for name, o in parts.items():
    o.data.materials.clear()
    for spare in ("paint", "crease"):
        if spare in o.data.color_attributes:
            o.data.color_attributes.remove(o.data.color_attributes[spare])
    for p in o.data.polygons:
        p.use_smooth = True
    layer = o.data.color_attributes.new("ao", "FLOAT_COLOR", "POINT")
    o.data.color_attributes.active_color = layer
    if "edge" not in o.data.attributes:  # metres to the nearest open edge, for seams and trims
        bm = bmesh.new()
        bm.from_mesh(o.data)
        border = [v.co.copy() for v in bm.verts if v.is_boundary]
        kd = KDTree(max(1, len(border)))
        for i, c in enumerate(border):
            kd.insert(c, i)
        kd.balance()
        o.data.attributes.new("edge", "FLOAT", "POINT").data.foreach_set("value", [min(1, kd.find(v.co)[2] / .1) if border else 1 for v in bm.verts])
        bm.free()
    if name in ("brows", "lashes", "eyes", "gloves"):  # gloves are not always worn: no shadow of theirs on the hands
        layer.data.foreach_set("color", np.ones(len(o.data.vertices) * 4))
        o.hide_render = True
for name, o in parts.items():
    if o.hide_render:
        continue
    bpy.ops.object.select_all(action="DESELECT")
    o.select_set(True)
    bpy.context.view_layer.objects.active = o
    bpy.ops.object.bake(type="AO", target="VERTEX_COLORS")
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(WORK, "athlete.blend"))

# Bones that turn along their length get a second copy for the far end, so a turned forearm does not collapse.
TWIST = [f"{b}_{s}" for b in ("upperarm", "lowerarm", "thigh") for s in "lr"]
names = BONES + [b + "_far" for b in TWIST]
number = {n: i for i, n in enumerate(names)}
flip = lambda a: np.stack([a[..., 0], a[..., 2], -a[..., 1]], -1)  # Blender's z-up to the web's y-up
blob, meta = bytearray(), {"bones": names, "rest": {n: flip(HEAD[n]).round(4).tolist() for n in BONES},
                           "tail": {n: flip(TAIL[n]).round(4).tolist() for n in BONES}, "scale": 2, "parts": {}}


def put(array):
    while len(blob) % 4:
        blob.append(0)
    at = len(blob)
    blob.extend(array.tobytes())
    return [at, int(array.size)]


landmarks = {}
for name, o in parts.items():
    mesh = o.data
    mesh.calc_loop_triangles()
    n = len(mesh.vertices)
    co, no = np.empty(n * 3), np.empty(n * 3)
    mesh.vertices.foreach_get("co", co)
    mesh.vertices.foreach_get("normal", no)
    co, no = co.reshape(-1, 3), no.reshape(-1, 3)
    ao = np.empty(n * 4)
    mesh.color_attributes["ao"].data.foreach_get("color", ao)
    ao = ao.reshape(-1, 4)[:, 0]
    uv = np.empty(len(mesh.loops) * 2)
    mesh.uv_layers.active.data.foreach_get("uv", uv)
    uv = uv.reshape(-1, 2) % 1.000001
    group = {g.index: g.name for g in o.vertex_groups}
    index, weight = np.zeros((n, 4), np.uint8), np.zeros((n, 4))
    for v in mesh.vertices:
        w = {}
        for g in v.groups:
            b = group.get(g.group)
            if b not in BONES or g.weight < 1e-3:
                continue
            if b in TWIST:
                a, e = HEAD[b], TAIL[b]
                t = float(np.clip(np.dot(co[v.index] - a, e - a) / np.dot(e - a, e - a), 0, 1))
                w[b] = w.get(b, 0) + g.weight * (1 - t)
                w[b + "_far"] = g.weight * t
            else:
                w[b] = g.weight
        best = sorted(w.items(), key=lambda x: -x[1])[:4] or [("head", 1)]
        for k, (b, x) in enumerate(best):
            index[v.index, k], weight[v.index, k] = number[b], x
    weight /= weight.sum(1, keepdims=True)
    whole = np.floor(weight * 255).astype(int)
    whole[:, 0] += 255 - whole.sum(1)
    if name == "skin":
        face = co[(np.abs(co[:, 0]) < .012) & (co[:, 2] > HEAD["head"][2] - .03)]
        landmarks["nose"] = flip(face[face[:, 1].argmin()]).round(4).tolist()
        side = co[(co[:, 2] > HEAD["head"][2]) & (co[:, 2] < HEAD["head"][2] + .08)]
        landmarks["ear"] = flip(side[side[:, 0].argmax()]).round(4).tolist()
    key, order = {}, []
    tri = np.empty(len(mesh.loop_triangles) * 3, int)
    mesh.loop_triangles.foreach_get("loops", tri)
    corners = np.empty(len(mesh.loops), int)
    mesh.loops.foreach_get("vertex_index", corners)
    quant = (uv * 65535).round().astype(int)
    faces = np.empty(len(tri), np.uint32)
    for i, l in enumerate(tri):
        k = (corners[l], quant[l, 0] >> 3, quant[l, 1] >> 3)
        if k not in key:
            key[k] = len(order)
            order.append((corners[l], quant[l, 0], quant[l, 1]))
        faces[i] = key[k]
    order = np.array(order)
    v = order[:, 0]
    pos = np.zeros((len(v), 4), np.int16)
    pos[:, :3] = (flip(co)[v] / 2 * 32767).round()
    pos[:, 3] = (np.clip(ao[v], 0, 1) * 32767).round()
    nor = np.zeros((len(v), 4), np.int16)
    nor[:, :3] = (flip(no)[v] * 32767).round()
    edge = np.empty(n)
    mesh.attributes["edge"].data.foreach_get("value", edge)
    nor[:, 3] = (np.clip(edge[v], -1, 1) * 32767).round()
    meta["parts"][name] = {
        "position": put(pos), "normal": put(nor), "uv": put(order[:, 1:].astype(np.uint16)),
        "skinIndex": put(index[v]), "skinWeight": put(whole[v].astype(np.uint8)),
        "index": put(faces.astype(np.uint16 if len(v) < 65536 else np.uint32)), "wide": bool(len(v) >= 65536)}
    print("PART", name, len(v), "vertices", len(faces) // 3, "triangles", co.min(0).round(2), co.max(0).round(2), "ao", ao.min().round(2), ao.mean().round(2))
meta["landmarks"] = landmarks
meta["thumb"] = {sd: flip(FRAME[sd][1][0]).round(4).tolist() for sd in "lr"}
meta["backOfHand"] = {sd: flip(FRAME[sd][1][2]).round(4).tolist() for sd in "lr"}
head = json.dumps(meta, separators=(",", ":")).encode()
head += b" " * (-len(head) % 4)
os.makedirs(OUT, exist_ok=True)
with open(os.path.join(OUT, "athlete.bin"), "wb") as f:
    f.write(struct.pack("<I", len(head)) + head + bytes(blob))
print("PART total", os.path.basename(OUT), os.path.getsize(os.path.join(OUT, "athlete.bin")), landmarks)
