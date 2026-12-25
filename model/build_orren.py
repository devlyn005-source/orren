"""Builds Orren, an original chibi swordsman. Run with Blender in background mode.

Every moving part has its origin at its pivot and no baked rotation, so the app
can animate parts by name (Head, ArmL, LegR, EyeL, ...).
"""
import bpy, math, os
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
ART = os.path.join(HERE, "..", "art")
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene


def lin(h):
    c = [int(h[i:i + 2], 16) / 255 for i in (1, 3, 5)]
    return [x / 12.92 if x <= .04045 else ((x + .055) / 1.055) ** 2.4 for x in c] + [1]


def mat(name, color, rough=.5, image=None, coat=0, emit=0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = lin(color)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Coat Weight"].default_value = coat
    if emit:
        b.inputs["Emission Color"].default_value = lin(color)
        b.inputs["Emission Strength"].default_value = emit
    if image and os.path.exists(image):
        t = m.node_tree.nodes.new("ShaderNodeTexImage")
        t.image = bpy.data.images.load(image)
        m.node_tree.links.new(t.outputs["Color"], b.inputs["Base Color"])
    return m


SKIN = mat("Skin", "#E9B48F", .6)
HAIR = mat("Hair", "#D5DCE8", .45)
TEAL = mat("Teal", "#1FA39A", .4)
COAT = mat("Coat", "#25365F", .75, os.path.join(ART, "cloth.png"))
SLEEVE = mat("Sleeve", "#2A3C69", .75)
SHIRT = mat("Shirt", "#EFE6D2", .8)
EMBER = mat("Ember", "#E8622C", .7)
PANTS = mat("Pants", "#4A4652", .8)
BOOT = mat("Boot", "#6B3F2A", .5)
SCLERA = mat("Sclera", "#FBFAF6", .25)
IRIS = mat("Iris", "#E09A1E", .2)
DARK = mat("Dark", "#1B1728", .3)
WHITE = mat("Shine", "#FFFFFF", .2, emit=1)
PINK = mat("Blush", "#E8957C", .7)
MOUTH = mat("Mouth", "#6E2A2A", .6)
CUP = mat("Cup", "#17696B", .3, coat=.6)
GOLD = mat("Gold", "#E3B04B", .3, coat=.4)
STEEL = mat("Steel", "#A9B8CC", .25, coat=.5)
EMBLEM = mat("Emblem", "#E3B04B", .4, os.path.join(ART, "emblem.png"))


def place(o, name, material, parent, pivot):
    """Bake geometry (built in world space) so the origin sits on `pivot`."""
    bpy.context.view_layer.update()
    o.name = o.data.name = name
    o.data.transform(Matrix.Translation(-Vector(pivot)) @ o.matrix_world)
    o.matrix_world = Matrix.Identity(4)
    if material:
        o.data.materials.clear()
        o.data.materials.append(material)
    o.data.polygons.foreach_set("use_smooth", [True] * len(o.data.polygons))
    if parent:
        o.parent = parent
        base = Vector(parent["pivot"])
    else:
        base = Vector()
    o["pivot"] = tuple(pivot)
    o.location = Vector(pivot) - base
    return o


def ball(name, c, s, material, parent, pivot=None, rot=(0, 0, 0), seg=48):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=seg, ring_count=seg // 2, location=c, rotation=rot)
    o = bpy.context.object
    o.scale = s
    return place(o, name, material, parent, pivot or c)


def tube(name, pts, radii, material, parent, pivot=None):
    cu = bpy.data.curves.new(name, "CURVE")
    cu.dimensions = "3D"
    cu.bevel_depth = 1
    cu.bevel_resolution = 8
    cu.resolution_u = 12
    cu.use_fill_caps = True
    sp = cu.splines.new("NURBS")
    sp.points.add(len(pts) - 1)
    for p, co, r in zip(sp.points, pts, radii):
        p.co = (*co, 1)
        p.radius = r
    sp.use_endpoint_u = True
    sp.order_u = 3
    o = bpy.data.objects.new(name, cu)
    scene.collection.objects.link(o)
    bpy.ops.object.select_all(action="DESELECT")
    o.select_set(True)
    bpy.context.view_layer.objects.active = o
    bpy.ops.object.convert(target="MESH")
    return place(bpy.context.object, name, material, parent, pivot or pts[0])


def join(target, others):
    bpy.ops.object.select_all(action="DESELECT")
    for o in others + [target]:
        o.select_set(True)
    bpy.context.view_layer.objects.active = target
    bpy.ops.object.join()


root = bpy.data.objects.new("Orren", None)
root["pivot"] = (0, 0, 0)
scene.collection.objects.link(root)

# Front is -Y. The seat is z = 0; the shins hang below it.
body = ball("Body", (0, .05, .68), (.56, .44, .7), COAT, root, pivot=(0, .05, 0))
ball("Shirt", (0, -.1, .78), (.3, .34, .5), SHIRT, body)
for x in (1, -1):
    tube("Lapel%d" % x, [(.24 * x, -.33, 1.2), (.3 * x, -.4, .85), (.3 * x, -.42, .5), (.4 * x, -.4, .15)], [.05] * 4, EMBER, body)
    ball("CoatTail%d" % x, (.46 * x, .12, .16), (.34, .5, .17), COAT, body, rot=(0, .3 * x, 0))
tube("Belt", [(-.5, -.2, .4), (-.25, -.44, .36), (.25, -.44, .36), (.5, -.2, .4)], [.055] * 4, BOOT, body)
ball("Buckle", (0, -.46, .36), (.1, .05, .085), GOLD, body, seg=20)

# Scarf: wrapped collar plus a loose end that the app sways
bpy.ops.mesh.primitive_torus_add(location=(0, .02, 1.3), major_radius=.4, minor_radius=.17, major_segments=48, minor_segments=20)
place(bpy.context.object, "Scarf", EMBER, body, (0, .02, 1.3))
tail = tube("ScarfTail", [(.3, .3, 1.3), (.75, .6, 1.2), (1.05, .65, .85), (1.4, .6, .75), (1.6, .55, .5)], [.13, .16, .17, .17, .1], EMBER, body)

for side, x in (("L", 1), ("R", -1)):
    leg = tube("Leg" + side, [(.27 * x, -.25, .18), (.31 * x, -.62, .22), (.33 * x, -.85, .12), (.33 * x, -.88, -.3)],
               [.21, .2, .18, .17], PANTS, root)
    tube("Boot" + side, [(.33 * x, -.88, -.2), (.33 * x, -.88, -.55)], [.215, .19], BOOT, leg)
    foot = ball("Foot" + side, (.34 * x, -1.0, -.62), (.2, .31, .16), BOOT, leg, pivot=(.33 * x, -.88, -.5), seg=32)
    ball("Sole" + side, (.34 * x, -1.0, -.72), (.21, .32, .08), EMBER, foot, seg=32)

armL = tube("ArmL", [(.42, 0, 1.1), (.72, -.12, .85), (.66, -.4, .55), (.42, -.66, .46)], [.16, .16, .15, .15], SLEEVE, body)
ball("CuffL", (.44, -.63, .46), (.17, .12, .17), EMBER, armL, rot=(0, 0, .7), seg=24)
ball("HandL", (.36, -.74, .46), (.15, .15, .13), SKIN, armL, seg=24)
armR = tube("ArmR", [(-.42, 0, 1.1), (-.75, -.1, .95), (-1.0, -.28, 1.0), (-1.16, -.4, 1.12)], [.16, .16, .15, .14], SLEEVE, body)
ball("CuffR", (-1.12, -.36, 1.08), (.13, .16, .16), EMBER, armR, rot=(0, 0, .6), seg=24)
ball("HandR", (-1.25, -.44, 1.2), (.16, .15, .13), SKIN, armR, seg=24)

# The amp he sits on
bpy.ops.mesh.primitive_cube_add(size=1, location=(0, .1, -.4))
amp = bpy.context.object
amp.scale = (1.9, 1.3, .8)
bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
bv = amp.modifiers.new("Round", "BEVEL")
bv.width, bv.segments = .1, 5
bpy.ops.object.modifier_apply(modifier="Round")
place(amp, "Amp", CUP, root, (0, .1, -.4))
bpy.ops.mesh.primitive_cube_add(size=1, location=(0, -.55, -.47))
g = bpy.context.object
g.scale = (1.66, .03, .52)
place(g, "Grille", DARK, amp, (0, -.55, -.47))
for i in range(4):
    ball("Knob%d" % i, ((-.72, -.56, .56, .72)[i], -.57, -.13), (.05, .05, .05), GOLD, amp, seg=16)

# Tuning-fork sword, planted beside him
X, Y = -1.27, -.44
sword = tube("Sword", [(X, Y, 1.12), (X, Y, .72)], [.06, .06], BOOT, root, pivot=(X, Y, -.65))
ball("Pommel", (X, Y, 1.1), (.1, .1, .08), GOLD, sword, seg=20)
tube("Fork", [(X - .17, Y, -.62), (X - .17, Y, .3), (X - .17, Y, .7), (X, Y, .7), (X + .17, Y, .7), (X + .17, Y, .3), (X + .17, Y, -.62)],
     [.05, .075, .075, .08, .075, .075, .05], STEEL, sword)
ball("Core", (X, Y, .56), (.09, .07, .09), TEAL, sword, seg=24)

HC = Vector((0, 0, 2.12))
RX, RY, RZ = .95, .88, .84
head = ball("Head", HC, (RX, RY, RZ), SKIN, body, pivot=(0, 0, 1.4), seg=64)


def face(x, z, out=0.0):
    """Point on the front of the head at x, z."""
    k = 1 - (x / RX) ** 2 - ((z - HC.z) / RZ) ** 2
    return Vector((x, -RY * math.sqrt(max(k, 0)) - out, z))


for side, x in (("L", 1), ("R", -1)):
    p = face(.34 * x, 2.0)
    r = (0, 0, .36 * x)
    eye = ball("Eye" + side, p, (.17, .05, .2), SCLERA, head, rot=r)
    n = Vector((.33 * x, -.94, 0))
    ball("Iris" + side, p + n * .035 + Vector((-.015 * x, 0, -.01)), (.118, .03, .165), IRIS, eye, rot=r, seg=32)
    ball("Pupil" + side, p + n * .055 + Vector((-.015 * x, 0, -.01)), (.062, .02, .1), DARK, eye, rot=r, seg=24)
    ball("Shine" + side, p + n * .07 + Vector((-.05, 0, .07)), (.034, .015, .04), WHITE, eye, seg=16)
    # Heavy, level upper lid gives him the unimpressed look
    tube("Lid" + side, [face(.16 * x, 2.1, .05), face(.34 * x, 2.17, .055), face(.54 * x, 2.12, .05)], [.03, .042, .02], DARK, head)
    tube("Brow" + side, [face(.16 * x, 2.27, .03), face(.34 * x, 2.35, .03), face(.52 * x, 2.36, .03)], [.028, .034, .014], TEAL, head,
         pivot=face(.34 * x, 2.33))
    ball("Cheek" + side, face(.55 * x, 1.79, -.022), (.12, .035, .06), PINK, head, rot=(0, 0, .65 * x), seg=24)
    for nm, off, rr, d, m in (("Cushion", 1.0, .35, .13, GOLD), ("Cup", 1.12, .32, .12, CUP)):
        ball(nm + side, (off * x, .06, 2.08), (d, rr, rr), m, head, seg=40)
    bpy.ops.mesh.primitive_circle_add(vertices=48, radius=.21, fill_type="NGON", calc_uvs=True,
                                      location=(1.247 * x, .06, 2.08), rotation=(math.pi / 2, 0, math.pi / 2 * x))
    place(bpy.context.object, "Emblem" + side, EMBLEM, head, (1.247 * x, .06, 2.08))
ball("Nose", face(0, 1.86, .0), (.04, .04, .035), SKIN, head, seg=16)

# Hair: a cap set back from the face, a long side-swept fringe, and a ragged back
ball("HairCap", (0, .13, 2.24), (1.0, .95, .92), HAIR, head, seg=64)
fringe = [(-.35, -.62, 2.0, HAIR), (-.12, -.36, 2.24, HAIR), (.12, -.08, 2.3, TEAL), (.3, .16, 2.4, HAIR), (.45, .5, 2.42, HAIR), (.5, .78, 2.05, HAIR)]
for i, (x0, x1, z1, m) in enumerate(fringe):
    a, b = Vector((x0 * .6 + .1, -.42, 3.0)), face(x1, z1, .05)
    c = face((x0 + x1) / 2, 2.62, .13)
    tube("Fringe%d" % i, [a, c, (c + b) / 2 + Vector((0, -.05, 0)), b], [.13, .17, .12, .012], m, head)
for i in range(9):
    t = math.pi * (i / 8)
    x, y = math.cos(t), math.sin(t)
    lo = i % 2
    tube("Back%d" % i, [(.7 * x, .15 + .62 * y, 2.2), (.88 * x, .15 + .85 * y, 1.8), (1.0 * x, .2 + 1.0 * y, 1.5 - .12 * lo)],
         [.24, .19, .012], TEAL if i in (2, 6) else HAIR, head)
for i, (x, y, z) in enumerate(((-.5, .25, 3.42), (-.05, .5, 3.55), (.42, .3, 3.4), (.85, .45, 3.15), (-.9, .45, 3.1))):
    tube("Crown%d" % i, [(x * .45, .1, 2.85), (x * .7, y * .6, 3.1), (x, y, z)], [.24, .17, .012], HAIR, head)
arc = [(1.12 * math.cos(a), .06, 2.08 + 1.16 * math.sin(a)) for a in [math.pi * i / 12 for i in range(13)]]
tube("Band", arc, [.07] * 13, CUP, head, pivot=HC)

tube("Smile", [face(-.09, 1.665, .01), face(0, 1.672, .01), face(.1, 1.68, .01)], [.014, .02, .012], MOUTH, head, pivot=face(0, 1.67))
mo = ball("MouthOpen", face(0, 1.65, -.01), (.095, .035, .075), MOUTH, head, seg=32)

bpy.ops.wm.save_as_mainfile(filepath=os.path.join(HERE, "orren.blend"))
bpy.ops.wm.usd_export(filepath=os.path.join(HERE, "orren.usdz"), export_animation=False, export_materials=True,
                      generate_preview_surface=True, convert_orientation=True, export_custom_properties=False)

# Preview render
mo.hide_render = True
for c in mo.children:
    c.hide_render = True
scene.render.engine = "CYCLES"
try:
    p = bpy.context.preferences.addons["cycles"].preferences
    p.compute_device_type = "METAL"
    p.refresh_devices()
    scene.cycles.device = "GPU"
except Exception as e:
    print("CPU render", e)
scene.cycles.samples = 48
scene.render.film_transparent = True
scene.render.resolution_x = scene.render.resolution_y = 768
scene.view_settings.view_transform = "Standard"
w = scene.world or bpy.data.worlds.new("w")
scene.world = w
w.use_nodes = True
w.node_tree.nodes["Background"].inputs[0].default_value = (.8, .85, 1, 1)
w.node_tree.nodes["Background"].inputs[1].default_value = .6
for loc, e, s in (((-4, -5, 6), 420, 3), ((5, -3, 3), 160, 3), ((1, 5, 5), 350, 2)):
    l = bpy.data.lights.new("a", "AREA")
    l.energy, l.size = e, s
    o = bpy.data.objects.new("a", l)
    o.location = loc
    o.rotation_euler = (Vector((0, 0, 1.4)) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    scene.collection.objects.link(o)
cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
cam.data.lens = 60
cam.location = (1.4, -9.4, 2.2)
cam.rotation_euler = (Vector((0, 0, 1.4)) - cam.location).to_track_quat("-Z", "Y").to_euler()
scene.collection.objects.link(cam)
scene.camera = cam
scene.render.filepath = os.path.join(HERE, "preview.png")
bpy.ops.render.render(write_still=True)
