"""Orren, version 5, real-time build for the desktop app: sculpted face, dark fighter's uniform, split greatsword on his back.
blender -b --python build_orren_app.py -- [view ...]   views: front side back face
Moving parts keep the names and pivots the app animates.
"""
import bpy, bmesh, math, os, random, sys
import numpy as np
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
SEAT = os.environ.get("SEAT", "ledge")         # ledge or rock
VIEWS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else ["front"]
src = open(os.path.join(HERE, "build_orren.py")).read()
exec(src[src.index("bpy.ops.wm.read_factory"):src.index("SKIN = mat(")])          # scene, lin, mat
exec(src[src.index("def place("):src.index("def tube(")])                          # place, ball
random.seed(11)

TEX = os.path.join(HERE, "..", "art", "tex")
rng = np.random.default_rng(5)


def smooth1(n, k):
    a = rng.random(n)
    f = np.ones(k) / k
    a = np.convolve(np.concatenate([a, a, a]), f, "same")[n:2*n]
    return (a - a.min()) / (a.max() - a.min())


def paint(name, color, kind):
    """Hand-painted looking texture; v runs along a form, u around it."""
    N = 512
    c = np.array([int(color[i:i+2], 16) / 255 for i in (1, 3, 5)])
    v, u = np.mgrid[0:N, 0:N] / N
    wash = sum(np.sin(2*np.pi*(a*u + b*v) + f) for a, b, f in ((1, 2, .3), (3, 1, 2.), (2, 5, 4.), (5, 3, 1.))) / 4
    k = 1 + .05 * wash
    if kind == "hair":
        fine, broad = smooth1(N, 5), smooth1(N, 17)
        lines = np.where(fine[None, :] < .27, .66, 1.)
        k = k * lines * (.86 + .24 * broad[None, :])
        k *= 1 - .22 * np.clip((v - .72) / .28, 0, 1)             # darker roots
        shine = np.abs(v - .55 + .09 * (broad[None, :] - .5)) < .05 + .05 * fine[None, :]
        k = np.where(shine & (fine[None, :] > .4), k * 1.3, k)
    elif kind == "cloth":
        for _ in range(70):
            x, y, l, sl = rng.random()*N, rng.random()*N, rng.integers(30, 120), rng.uniform(-.5, .5)
            for t in range(l):
                a = int(x + sl*t) % N; b = int(y + t) % N
                w = 1 + int(2.5 * math.sin(math.pi * t / l))
                k[b, a:a+w] *= .74
    elif kind in ("worn", "quilt", "stone"):
        k *= .92 + .16 * smooth1(N, 60)[:, None]
        for _ in range({"worn": 150, "quilt": 60, "stone": 90}[kind]):       # scuffs catch the light, creases stay dark
            x, y, l, sl = rng.random()*N, rng.random()*N, rng.integers(12, 80), rng.uniform(-1.1, 1.1)
            m, wmax = (rng.choice([1.28, 1.45, .62, .7]), rng.uniform(1, 3.4))
            for t in range(l):
                a = int(x + sl*t) % N; b = int(y + t) % N
                k[b, a:a + 1 + int(wmax * math.sin(math.pi * t / l))] *= m
        if kind == "quilt":
            p, q = (u * 18 + v * 9) % 1, (u * 18 - v * 9) % 1
            k *= np.where((p < .07) | (q < .07), .55, 1.) * (1 + .18 * (np.sin(np.pi * p) * np.sin(np.pi * q)))
        if kind == "stone":
            k *= 1 + .16 * (rng.random((N // 8, N // 8)).repeat(8, 0).repeat(8, 1) - .5)
    elif kind == "wood":                                       # long grain, a few knots and cracks
        warp = .012 * np.sin(2*np.pi*(u + .2)) + .006 * np.sin(2*np.pi*(3*u + .6))
        rows = ((v + warp) * N).astype(int) % N
        fine, broad = smooth1(N, 4), smooth1(N, 31)
        k = k * (.74 + .34 * broad[rows]) * np.where(fine[rows] < .30, .66, 1.) * np.where(fine[rows] > .80, 1.18, 1.)
        for _ in range(26):
            x, y, l = rng.integers(0, N), rng.integers(0, N), rng.integers(30, 170)
            k[y:y+2, x:x+l] *= .5
    elif kind == "scarf":
        k *= np.where(np.sin(v * 180) * np.sin(u * 180) > .2, .93, 1.)
        for a, b, q in ((.05, .075, .45), (.095, .15, .62), (.17, .185, .45)):
            k = np.where((v > a) & (v < b), k * q, k)
        zig = np.abs(((u * 12) % 1) - .5) * .05 + .11
        k = np.where(np.abs(v - zig) < .008, 1.9, k)
    elif kind == "steel":
        k *= .84 + .3 * smooth1(N, 40)[None, :]
        for _ in range(60):
            x, y, l = rng.integers(0, N), rng.integers(0, N-60), rng.integers(8, 50)
            k[y:y+l, x:x+1] *= rng.choice([.7, 1.25])
    elif kind == "leather":
        k *= .9 + .18 * smooth1(N, 9)[:, None]
        for _ in range(130):
            x, y, l = rng.integers(0, N-40), rng.integers(0, N), rng.integers(5, 34)
            k[y:y+2, x:x+l] *= .72
    px = np.ones((N, N, 4), np.float32)
    px[..., :3] = np.clip(c * k[..., None], 0, 1)
    img = bpy.data.images.new(name, N, N)
    img.pixels.foreach_set(px.ravel())
    img.filepath_raw = os.path.join(TEX, name + ".png")
    img.file_format = "PNG"
    img.save()
    return img.filepath_raw


def pmat(name, color, rough, kind):
    return mat(name, color, rough, paint(name, color, kind))


SKIN = mat("Skin", "#F3CBAE", .62)
SKIND = mat("SkinDeep", "#C98B70", .7)
HAIR = pmat("Hair", "#C6C6C8", .42, "hair")
HAIRD = pmat("HairShade", "#97979B", .5, "hair")
BROW = mat("BrowGrey", "#6B6B70", .6)
COAT = pmat("Coat", "#33353F", .7, "worn")
SKIRT = mat("CoatPattern", "#33353F", .8, os.path.join(TEX, "embroidery3.png"))
LINING = pmat("Lining", "#4C1C22", .85, "cloth")
TUNIC = pmat("Tunic", "#4A4F5A", .85, "cloth")
QUILT = pmat("Quilt", "#2B2A33", .8, "quilt")
TRIM = mat("Trim", "#8B8E96", .4)
PANTS = pmat("Pants", "#2A2932", .85, "worn")
LEATHER = pmat("Leather", "#4B352A", .65, "leather")
GLOVE = pmat("Glove", "#282326", .7, "worn")
STEEL = pmat("Steel", "#7E838E", .32, "steel")
BLADE = pmat("Blade", "#9298A3", .3, "steel")
GOLD = mat("Bronze", "#94794A", .4)
SCARF = pmat("Scarf", "#6B2229", .85, "scarf")
SCLERA = mat("Sclera", "#F4F1EC", .35)
DARK = mat("Dark", "#17141B", .45)
WHITE = mat("Shine", "#FFFFFF", .3, emit=1)
MOUTH = mat("Mouth", "#55261F", .7)
CORE = mat("Core", "#B4552E", .3, emit=.6)
OAK = pmat("Oak", "#6A452B", .8, "wood")
OAKD = pmat("OakDark", "#3A2519", .8, "wood")
IRON = pmat("Iron", "#4A4B54", .5, "steel")
PARCH = pmat("Parchment", "#D8C49A", .9, "cloth")
BOOKS = [pmat("Book%d" % i, c, .7, "leather") for i, c in enumerate(("#5B2A26", "#2F4A43", "#6B5327"))]
WAX = mat("Wax", "#E6D6B4", .7)
FLAME = mat("CoreFlame", "#FFC45A", .3, emit=1)
STONE = pmat("Stone", "#6F6E70", .9, "stone")
INK = mat("Ink", "#0F0D12", 1)


def iris_texture():
    """Painted iris: dark rim, spokes, lid shadow on top, light pooled at the bottom."""
    N = 256
    v, u = np.mgrid[0:N, 0:N] / (N - 1) * 2 - 1
    r, a = np.hypot(u, v), np.arctan2(v, u)
    c = np.ones((N, N, 1)) * np.array([.70, .40, .10])
    glow = np.clip(-v * .9 + .1, 0, 1) * np.clip(1.1 - r, 0, 1)
    c = c + glow[..., None] * np.array([.42, .42, .22])
    c = c * (1 - .16 * (np.sin(a * 23) > .3) * (r > .42))[..., None]
    c = np.where((r > .84)[..., None], np.array([.17, .08, .04]), c)
    c = np.where((np.hypot(u * 1.15, v) < .40)[..., None], np.array([.06, .04, .06]), c)
    c = c * np.where(v > .42, .5, 1)[..., None]
    c = np.where((np.hypot(u + .36, (v - .34)) < .19)[..., None], 1, c)
    c = np.where((np.hypot(u - .34, (v + .5)) < .1)[..., None], np.array([1, .93, .75]), c)
    px = np.ones((N, N, 4), np.float32)
    px[..., :3] = np.clip(c, 0, 1)
    img = bpy.data.images.new("IrisPaint", N, N)
    img.pixels.foreach_set(px.ravel())
    img.filepath_raw = os.path.join(TEX, "iris.png")
    img.file_format = "PNG"
    img.save()
    return img.filepath_raw


IRIS = mat("Iris", "#C9851C", .25, iris_texture())


_ball = ball


def ball(*a, seg=48, **k):
    return _ball(*a, seg=max(8, int(seg * .6)), **k)


def spline(rows, n):
    """Catmull-Rom through rows of numbers, n samples per span."""
    a = np.array(rows, float)
    p = np.vstack([2 * a[0] - a[1], a, 2 * a[-1] - a[-2]])
    out = []
    for i in range(1, len(p) - 2):
        for k in range(n):
            t = k / n
            out.append(.5 * (2 * p[i] + (p[i+1] - p[i-1]) * t + (2*p[i-1] - 5*p[i] + 4*p[i+1] - p[i+2]) * t*t
                             + (3*p[i] - p[i-1] - 3*p[i+1] + p[i+2]) * t**3))
    out.append(p[-2])
    return np.array(out)


def raw_mesh(name, verts, faces, uv=None, centre=None):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in verts], [], faces)
    me.update()
    if uv:
        layer = me.uv_layers.new(name="UVMap")
        for p in me.polygons:
            us = [uv[i][0] for i in p.vertices]
            wrap = max(us) - min(us) > .5
            for li, vi in zip(p.loop_indices, p.vertices):
                a, b = uv[vi]
                layer.data[li].uv = (a + 1 if wrap and a < .5 else a, b)
    if centre is not None:  # open sheet: make it face away from its axis
        f = me.polygons[len(me.polygons) // 2]
        if f.normal.dot(f.center - Vector((centre[0], centre[1], f.center.z))) < 0:
            me.flip_normals()
    else:
        bm = bmesh.new()
        bm.from_mesh(me)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        bm.to_mesh(me)
        bm.free()
    o = bpy.data.objects.new(name, me)
    scene.collection.objects.link(o)
    return o


def sweep(name, rows, material, parent, wide=(1, 0, 0), pivot=None, seg=20, n=8, round_ends=True):
    """Smooth tapering form. rows: (x, y, z, half width, half thickness); `wide` is the width direction."""
    seg, n = max(8, int(seg * .62)), max(3, int(n * .62))
    s = spline(rows, n)
    pts, w, t = s[:, :3], np.maximum(s[:, 3], .002), np.maximum(s[:, 4], .002)
    tan = np.gradient(pts, axis=0)
    tan /= np.linalg.norm(tan, axis=1)[:, None]
    if round_ends:  # dome both ends
        P, W, T, D = [], [], [], []
        for k in (0, .35, .65, .88):
            c = math.sqrt(1 - (1 - k) ** 2)
            P.append(pts[0] - tan[0] * t[0] * (1 - k)); W.append(w[0] * max(c, .02)); T.append(t[0] * max(c, .02)); D.append(tan[0])
        P += list(pts); W += list(w); T += list(t); D += list(tan)
        for k in (.88, .65, .35, 0):
            c = math.sqrt(1 - (1 - k) ** 2)
            P.append(pts[-1] + tan[-1] * t[-1] * (1 - k)); W.append(w[-1] * max(c, .02)); T.append(t[-1] * max(c, .02)); D.append(tan[-1])
        pts, w, t, tan = map(np.array, (P, W, T, D))
    verts, faces = [], []
    for i in range(len(pts)):
        ref = np.array(wide(Vector(pts[i])) if callable(wide) else wide, float)
        a = ref - tan[i] * ref.dot(tan[i])
        a /= np.linalg.norm(a) + 1e-9
        b = np.cross(tan[i], a)
        for j in range(seg):
            q = 2 * math.pi * j / seg
            verts.append(pts[i] + a * math.cos(q) * w[i] + b * math.sin(q) * t[i])
    for i in range(len(pts) - 1):
        for j in range(seg):
            k = (j + 1) % seg
            faces.append((i*seg + j, i*seg + k, (i+1)*seg + k, (i+1)*seg + j))
    faces += [tuple(range(seg))[::-1], tuple((len(pts) - 1) * seg + j for j in range(seg))]
    uv = [(j / seg, 1 - i / (len(pts) - 1)) for i in range(len(pts)) for j in range(seg)]
    return place(raw_mesh(name, verts, faces, uv), name, material, parent, pivot or tuple(rows[0][:3]))


def cloth(name, rings, a0, a1, material, parent, thick=.03, wave=0, folds=0, pivot=None, lining=None, n=8, seg=64, a0_end=None):
    """Draped sheet. rings: (cx, cy, z, rx, ry); angles in degrees, -90 is the front."""
    s = spline(rings, n)
    closed = abs(a1 - a0) >= 360
    cols = seg if closed else seg + 1
    verts, faces = [], []
    for i, (cx, cy, z, rx, ry) in enumerate(s):
        d = i / (len(s) - 1)
        for j in range(cols):
            s0 = a0 if a0_end is None else a0 + (a0_end - a0) * d
            a = math.radians(s0 + (a1 - s0) * j / seg)
            k = 1 + wave * d * math.sin(folds * a + 1.3 * d)
            verts.append((cx + math.cos(a) * rx * k, cy + math.sin(a) * ry * k, z))
    for i in range(len(s) - 1):
        for j in range(seg):
            k = (j + 1) % cols
            faces.append((i*cols + j, i*cols + k, (i+1)*cols + k, (i+1)*cols + j))
    uv = [(j / seg, 1 - i / (len(s) - 1)) for i in range(len(s)) for j in range(cols)]
    o = raw_mesh(name, verts, faces, uv, rings[0][:2])
    bpy.context.view_layer.objects.active = o
    o.data.materials.append(material)
    if lining:
        o.data.materials.append(lining)
    m = o.modifiers.new("S", "SOLIDIFY")
    m.thickness, m.offset = thick, 0
    if lining:
        m.material_offset = 1
        m.material_offset_rim = 0
    bpy.ops.object.modifier_apply(modifier="S")
    return place(o, name, None if lining else material, parent, pivot or tuple(rings[0][:3]))


def plate(name, outline, depth, material, parent, pivot, y, bevel=.02):
    """Flat bevelled metal shape, outline in x/z."""
    k = len(outline)
    v = [(x, y - depth/2, z) for x, z in outline] + [(x, y + depth/2, z) for x, z in outline]
    f = [tuple(range(k)), tuple(range(2*k - 1, k - 1, -1))] + [(i, i + k, (i+1) % k + k, (i+1) % k) for i in range(k)]
    o = raw_mesh(name, v, f)
    bpy.context.view_layer.objects.active = o
    o.select_set(True)
    m = o.modifiers.new("B", "BEVEL")
    m.width, m.segments, m.limit_method = bevel, 3, "ANGLE"
    bpy.ops.object.modifier_apply(modifier="B")
    p = place(o, name, material, parent, pivot)
    p.modifiers.new("W", "WEIGHTED_NORMAL")
    bpy.ops.object.select_all(action="DESELECT")
    bpy.context.view_layer.objects.active = p
    bpy.ops.object.modifier_apply(modifier="W")
    return p


root = bpy.data.objects.new("Orren", None)
root["pivot"] = (0, 0, 0)
scene.collection.objects.link(root)


def on(rings, deg, z, out=.0):
    s = spline(rings, 12)
    r = s[np.argmin(abs(s[:, 2] - z))]
    a = math.radians(deg)
    return (r[0] + math.cos(a) * (r[3] + out), r[1] + math.sin(a) * (r[4] + out), z)


# ---------------------------------------------------------------- torso
body = cloth("Body", [(0, .05, .02, .37, .31), (0, .05, .3, .35, .29), (0, .05, .55, .34, .27), (0, .04, .85, .42, .3),
                      (0, .05, 1.08, .42, .28), (0, .06, 1.2, .28, .21), (0, .06, 1.3, .16, .16)], 0, 360, TUNIC, root, pivot=(0, .05, 0))
sweep("Neck", [(0, .05, 1.15, .15, .15), (0, .04, 1.3, .135, .135), (0, .05, 1.42, .14, .145), (0, .11, 1.58, .145, .155), (0, .19, 1.76, .15, .16)], SKIN, body, seg=28)
# Fighting jacket: closed under-layer plus a front flap that crosses on the diagonal
jacket = [(0, .06, 1.2, .33, .25), (0, .05, 1.1, .475, .33), (0, .04, .87, .475, .35), (0, .05, .6, .4, .33), (0, .07, .36, .425, .36)]
flap = [(cx, cy, z, rx + .035, ry + .035) for cx, cy, z, rx, ry in jacket]
cloth("Jacket", jacket, 0, 360, QUILT, body, .04)
cloth("Flap", flap, -62, 176, COAT, body, .035, lining=LINING, a0_end=-126)
edge = [(-62 - 64 * t, 1.2 - .84 * t) for t in [i / 7 for i in range(8)]]
sweep("FlapTrim", [(*on(flap, d, z, .016), .02, .014) for d, z in edge], TRIM, body, seg=10)
for i, t in enumerate((.17, .37, .57, .77)):            # steel toggles across the closure
    d, z = -62 - 64 * t, 1.2 - .84 * t
    sweep("Toggle%d" % i, [(*on(flap, d - 9, z - .02, .03), .024, .016), (*on(flap, d + 13, z + .02, .034), .024, .016)], LEATHER, body, wide=(0, 0, 1), seg=12)
    ball("ToggleStud%d" % i, on(flap, d - 7, z - .016, .05), (.028, .02, .028), STEEL, body, seg=20)
sweep("SeamL", [(*on(flap, 2, z, .012), .008, .008) for z in (1.08, .9, .7, .5)], DARK, body, seg=8)
sweep("ChestSeam", [(*on(flap, d, .98, .012), .008, .008) for d in (-52, -36, -18, 0)], DARK, body, seg=8)
# Thigh-length skirts, split at the back
skirt = [(0, .07, .38, .43, .365), (0, .1, .25, .54, .46), (0, .13, .1, .67, .56), (0, .15, -.04, .74, .61), (0, .16, -.2, .77, .63)]
cloth("SkirtL", skirt, -22, 86, SKIRT, body, .035, wave=.03, folds=9, lining=LINING, seg=40)
cloth("SkirtR", skirt, 94, 202, SKIRT, body, .035, wave=.03, folds=9, lining=LINING, seg=40)
# Wide waist wrap, one belt over it, steel clasp
cloth("Wrap", [(0, .06, .3, .445, .385), (0, .06, .39, .44, .375), (0, .055, .5, .425, .36)], 0, 360, LINING, body, .035, wave=.012, folds=11)
cloth("Belt", [(0, .06, .365, .468, .408), (0, .06, .435, .462, .398)], 0, 360, LEATHER, body, .03)
plate("Clasp", [(-.1, .4), (-.06, .325), (.06, .325), (.1, .4), (.06, .475), (-.06, .475)], .04, STEEL, body, (0, -.365, .4), -.365, .014)
plate("ClaspCut", [(-.045, .4), (0, .355), (.045, .4), (0, .445)], .03, DARK, body, (0, -.385, .4), -.385, .006)
for i, d in enumerate((-125, -140, -55, -40)):
    ball("BeltStud%d" % i, on([(0, .06, .3, .47, .41), (0, .06, .5, .47, .41)], d, .4, .018), (.022, .022, .022), STEEL, body, seg=14)
# Hip pouch and field knife
plate("Pouch", [(.27, .12), (.47, .12), (.48, .3), (.26, .3)], .1, LEATHER, body, (.37, -.27, .2), -.27, .03)
plate("PouchFlap", [(.255, .22), (.37, .19), (.485, .22), (.49, .32), (.25, .32)], .115, GLOVE, body, (.37, -.27, .25), -.275, .02)
ball("PouchStud", (.37, -.345, .228), (.018, .012, .018), STEEL, body, seg=12)
knife = sweep("Knife", [(-.47, -.2, .44, .035, .03), (-.5, -.2, .3, .045, .03), (-.55, -.2, .06, .03, .02)], GLOVE, body, wide=(1, 0, 0), seg=14)
sweep("KnifeGrip", [(-.465, -.2, .46, .024, .024), (-.44, -.2, .58, .022, .022)], LEATHER, knife, seg=14)
# Sword harness
sweep("Harness", [(*on(flap, d, z, .035), .046, .014) for d, z in ((-150, 1.13), (-125, 1.02), (-100, .88), (-74, .73), (-50, .58), (-34, .48))], LEATHER, body, wide=(.6, 0, .8), seg=12)
bpy.ops.mesh.primitive_torus_add(location=(0, 0, 0), major_radius=.055, minor_radius=.014, major_segments=28, minor_segments=10, rotation=(math.pi / 2, 0, 0))
bpy.context.object.location = on(flap, -100, .88, .06)
place(bpy.context.object, "HarnessRing", STEEL, body, on(flap, -100, .88, .06))
sweep("HarnessBack", [(*on(flap, d, z, .035), .046, .014) for d, z in ((-34, .48), (0, .5), (50, .7), (100, .95), (150, 1.1), (210, 1.13))], LEATHER, body, wide=(0, 0, 1), seg=12)
# Stand collar and a short, dark scarf
cloth("Collar", [(0, .06, 1.14, .29, .23), (0, .07, 1.25, .3, .25), (0, .08, 1.37, .335, .29)], -48, 228, COAT, body, .035, lining=LINING)
sweep("CollarTrim", [(math.cos(a) * .336, .08 + math.sin(a) * .291, 1.375, .014, .02) for a in [math.radians(-48 + 276 * i / 16) for i in range(17)]], TRIM, body, wide=lambda p: (p.x, p.y, 0), seg=10, n=4)
cloth("Scarf", [(0, .04, 1.1, .27, .25), (0, .02, 1.17, .3, .285), (0, .02, 1.25, .27, .25), (0, .04, 1.3, .2, .19)], 0, 360, SCARF, body, .05, wave=.035, folds=5)
tail = sweep("ScarfTail", [(.2, .36, 1.2, .07, .03), (.44, .56, 1.12, .11, .02), (.74, .64, .92, .125, .016), (1.02, .64, .76, .13, .014), (1.26, .58, .52, .11, .01)], SCARF, body, wide=(0, .35, 1), n=10)
sweep("ScarfTail2", [(.2, .38, 1.16, .06, .028), (.4, .58, .96, .09, .018), (.62, .68, .7, .1, .014), (.84, .66, .48, .085, .01)], SCARF, tail, wide=(0, .4, 1), n=10)

# ---------------------------------------------------------------- arms: both free, resting on his thighs
arms = {}
for side, x in (("L", 1), ("R", -1)):
    shoulder = (.42*x, .04, 1.06)
    arm = arms[side] = sweep("Arm" + side, [(.38*x, .04, 1.08, .13, .135), (.57*x, -.0, .9, .125, .13), (.655*x, -.12, .69, .108, .112)], QUILT, body, wide=(0, 1, 0), pivot=shoulder)
    lower = sweep("Fore" + side, [(.655*x, -.12, .69, .107, .111), (.585*x, -.33, .53, .098, .098), (.46*x, -.51, .45, .088, .084)], QUILT, arm, wide=(0, 1, 0))
    guard = ball("Guard" + side, shoulder, (.12, .12, .12), QUILT, body, seg=20)
    fore = [(.63*x, -.2, .635), (.6*x, -.29, .565), (.545*x, -.385, .51), (.48*x, -.475, .467)]
    if side == "R":                                     # plated gauntlet
        for i in range(3):
            a, b = Vector(fore[i]), Vector(fore[i + 1])
            r = .13 - .009 * i
            sweep("Gauntlet%d" % i, [(*a, r * .9, r * .9), (*b, r * 1.08, r * 1.08)], STEEL, lower, wide=(0, 0, 1), round_ends=False)
    else:                                               # leather bracer with buckled straps
        sweep("Bracer", [(*fore[0], .118, .118), (*fore[1], .12, .12), (*fore[2], .116, .116), (*fore[3], .122, .12)], LEATHER, lower, wide=(0, 0, 1), round_ends=False)
        for i in range(3):
            a, b = Vector(fore[i]).lerp(Vector(fore[i + 1]), .35), Vector(fore[i]).lerp(Vector(fore[i + 1]), .65)
            sweep("BracerStrap%d" % i, [(*a, .13, .13), (*b, .13, .13)], DARK, lower, wide=(0, 0, 1), round_ends=False)
            ball("BracerBuckle%d" % i, (a + b) / 2 + Vector((.03, -.075, .105)), (.026, .026, .02), STEEL, lower, seg=14)
    palm = sweep("Hand" + side, [(.46*x, -.51, .45, .075, .06), (.4*x, -.61, .425, .1, .055), (.355*x, -.69, .41, .095, .045)], GLOVE, lower, wide=(1, .6*x, 0))
    for i in range(4):
        fx, fy = (.43 - i * .05) * x, -.655 - i * .03
        f = sweep("Finger%s%d" % (side, i), [(fx, fy, .41, .028, .028), (fx - .035*x, fy - .075, .4, .027, .027), (fx - .05*x, fy - .12, .355, .022, .022)], GLOVE, palm, seg=12)
        ball("Knuckle%s%d" % (side, i), (fx, fy - .005, .438), (.02, .02, .014), STEEL, palm, seg=12)
    sweep("Thumb" + side, [(.34*x, -.57, .435, .031, .031), (.275*x, -.62, .415, .029, .029), (.255*x, -.68, .395, .022, .022)], GLOVE, palm, seg=12)
for i, (dx, dz, sz) in enumerate(((0, 0, 1), (.075, -.105, .93), (.125, -.21, .84))):     # layered guard, left
    ball("Lame%d" % i, (.45 + dx, .03, 1.1 + dz), (.235 * sz, .245 * sz, .165 * sz), STEEL, bpy.data.objects["GuardL"], rot=(0, .62, 0))
    ball("GuardRivet%d" % i, (.52 + dx * 1.1, -.19 * sz + .01, 1.12 + dz), (.022, .02, .022), GOLD, bpy.data.objects["GuardL"], seg=14)
ball("PadR", (-.46, .03, 1.08), (.21, .215, .15), COAT, bpy.data.objects["GuardR"], rot=(0, -.62, 0))       # leather pad, right
sweep("PadStrap", [(-.6, -.15, .98, .024, .012), (-.66, .03, .985, .024, .012), (-.6, .2, .98, .024, .012)], LEATHER, bpy.data.objects["GuardR"], wide=(0, 0, 1), seg=10)

# ---------------------------------------------------------------- legs
for side, x in (("L", 1), ("R", -1)):
    leg = sweep("Leg" + side, [(.17*x, -.08, .16, .17, .16), (.235*x, -.4, .19, .165, .155), (.28*x, -.68, .17, .145, .14)], PANTS, root, pivot=(.2*x, -.25, .18))
    calf = sweep("Calf" + side, [(.283*x, -.70, .13, .135, .132), (.295*x, -.78, .02, .13, .13), (.3*x, -.79, -.2, .115, .12)], PANTS, leg, pivot=(.283*x, -.70, .12))
    ball("Knee" + side, (.283*x, -.77, .13), (.125, .1, .125), STEEL, leg, rot=(.5, 0, 0), seg=40)
    ball("KneeRim" + side, (.281*x, -.75, .12), (.148, .095, .145), LEATHER, leg, rot=(.5, 0, 0), seg=40)
    ball("KneeStud" + side, (.284*x, -.862, .175), (.022, .018, .022), GOLD, leg, seg=14)
    sweep("Boot" + side, [(.295*x, -.785, -.06, .152, .152), (.3*x, -.79, -.22, .14, .145), (.305*x, -.8, -.4, .118, .125), (.31*x, -.81, -.58, .122, .135)], GLOVE, calf)
    sweep("BootTop" + side, [(.295*x, -.785, -.045, .166, .166), (.296*x, -.786, -.1, .163, .163)], LEATHER, calf, round_ends=False)
    plate("Shin" + side, [(.3*x - .07, -.11), (.3*x + .07, -.11), (.3*x + .08, -.22), (.3*x + .02, -.42), (.3*x - .02, -.42), (.3*x - .08, -.22)], .05, STEEL, calf, (.3*x, -.96, -.2), -.955, .015)
    plate("ShinRidge" + side, [(.3*x - .012, -.13), (.3*x + .012, -.13), (.3*x + .006, -.4), (.3*x - .006, -.4)], .03, TRIM, calf, (.3*x, -.985, -.2), -.985, .006)
    for k, z in enumerate((-.17, -.32)):
        r = .153 - .012 * k
        cloth("Strap%s%d" % (side, k), [(.3*x, -.79, z, r, r + .004), (.3*x, -.79, z - .045, r - .003, r + .002)], 0, 360, LEATHER, calf, .02)
        ball("Buckle%s%d" % (side, k), (.3*x + .125*x, -.87, z - .022), (.028, .028, .03), STEEL, calf, seg=14)
    foot = sweep("Foot" + side, [(.31*x, -.72, -.6, .11, .1), (.315*x, -.86, -.6, .125, .115), (.325*x, -1.02, -.635, .13, .085), (.335*x, -1.16, -.655, .105, .06)], GLOVE, calf, pivot=(.31*x, -.8, -.56))
    sweep("Sole" + side, [(.31*x, -.7, -.7, .115, .028), (.315*x, -.88, -.7, .125, .028), (.325*x, -1.04, -.7, .14, .028), (.335*x, -1.2, -.7, .1, .028)], DARK, foot)
    sweep("Toe" + side, [(.326*x, -1.05, -.622, .138, .088), (.337*x, -1.19, -.655, .112, .066)], STEEL, foot)

# ---------------------------------------------------------------- sculpted head
NECK = (0, .03, 1.42)
HZ, HH = 2.19, .77                     # centre and half height
#        level   half width  front   back
prof = [(-1.00, .03, .52, -.44), (-.985, .125, .575, -.37), (-.94, .20, .62, -.29), (-.85, .295, .655, -.17), (-.72, .405, .675, .0), (-.57, .50, .685, .2),
        (-.38, .565, .69, .44), (-.15, .605, .695, .66), (.10, .635, .71, .77), (.32, .64, .715, .79), (.54, .59, .685, .74), (.74, .465, .575, .6), (.89, .31, .41, .43), (.97, .16, .22, .24), (1.0, .02, .03, .03)]
P = spline(prof, 10)


def bump(x, z, cx, cz, sx, sz):
    return math.exp(-((x - cx) / sx) ** 2 - ((z - cz) / sz) ** 2)


def surf(level, deg, sculpt=True):
    """Point on the head at a height (-1 chin, 1 crown) and compass angle (-90 is the front)."""
    w, f, b = (np.interp(level, P[:, 0], P[:, k]) for k in (1, 2, 3))
    c, s_ = math.cos(math.radians(deg)), math.sin(math.radians(deg))
    e = .88                            # slightly squared, so the cheeks have planes
    x = math.copysign(abs(c) ** e, c) * w
    y = (b - f) / 2 + math.copysign(abs(s_) ** e, s_) * (f + b) / 2
    z = HZ + level * HH
    if s_ < 0:
        k = -s_
        ax = abs(x)
        if sculpt:
            under = .030 if z < 1.885 else .055                                                        # nose: long slope above, tucked below
            y -= k * (.082 * bump(x, z, 0, 1.885, .052, under) + .050 * bump(x, z, 0, 1.975, .038, .065)
                      - .008 * bump(x, z, 0, 2.085, .07, .04) + .02 * bump(x, z, 0, 2.225, .34, .05)      # nasion, brow
                      - .024 * bump(ax, z, .26, 2.05, .12, .07)                                            # eye sockets
                      + .015 * bump(x, z, 0, 1.706, .09, .026) - .006 * bump(x, z, 0, 1.674, .10, .010)    # upper lip, parting
                      + .014 * bump(x, z, 0, 1.645, .08, .022) - .012 * bump(x, z, 0, 1.598, .10, .024)     # lower lip, crease
                      + .042 * bump(x, z, 0, 1.52, .13, .05))                                              # chin
    return Vector((x, y, z))


def hairline(a):
    """Height of the hairline for an angle away from the front, 0 to 180."""
    return float(np.interp(a, [0, 10, 28, 46, 60, 74, 90, 112, 140, 180], [.45, .47, .50, .36, .14, -.02, -.06, -.36, -.48, -.52]))

rings, segs = 150, 96
verts = [surf(-1, -90)] + [surf(-math.cos(math.pi * i / rings), 360 * j / segs) for i in range(1, rings) for j in range(segs)] + [surf(1, -90)]
faces = [(0, 1 + (j + 1) % segs, 1 + j) for j in range(segs)]
for i in range(rings - 2):
    for j in range(segs):
        a, b = 1 + i * segs, 1 + (i + 1) * segs
        faces.append((a + j, a + (j + 1) % segs, b + (j + 1) % segs, b + j))
n = len(verts) - 1
faces += [(n, 1 + (rings - 2) * segs + j, 1 + (rings - 2) * segs + (j + 1) % segs) for j in range(segs)]
from mathutils.bvhtree import BVHTree
bvh = BVHTree.FromPolygons(verts, faces)
uv = [(0, 0)] + [(j / segs * 3, i / rings) for i in range(1, rings) for j in range(segs)] + [(0, 1)]
head = place(raw_mesh("Head", verts, faces, [(u % 1, v) for u, v in uv]), "Head", SKIN, body, NECK)
head.data.materials.append(HAIRD)
soft = [surf(-1, -90)] + [surf(-math.cos(math.pi * i / rings), 360 * j / segs, False) for i in range(1, rings) for j in range(segs)] + [surf(1, -90)]
sm = bpy.data.meshes.new("soft")
sm.from_pydata(soft, [], faces)
sbm = bmesh.new()
sbm.from_mesh(sm)
bmesh.ops.recalc_face_normals(sbm, faces=sbm.faces)
sbm.to_mesh(sm)
sbm.free()
for p in head.data.polygons:
    c = p.center + Vector(NECK)
    a = abs((math.degrees(math.atan2(c.y, c.x)) + 90 + 180) % 360 - 180)
    p.material_index = int((c.z - HZ) / HH > hairline(a) + .015)


head.data.normals_split_custom_set_from_vertices([(a.normal * .82 + b.normal * .18).normalized() for a, b in zip(sm.vertices, head.data.vertices)])


def ray(x, z):
    return bvh.ray_cast(Vector((x, -5, z)), Vector((0, 1, 0)))


def face(x, z, out=0.0):
    hit, normal, _, _ = ray(x, z)
    aim = x
    while hit is None and abs(x) > .01:      # past the edge of the face: use the nearest point on it
        x *= .97
        hit, normal, _, _ = ray(x, z)
    if x != aim:
        hit = Vector((aim, hit.y + (abs(aim) - abs(x)) * .5, z))
    return hit + (normal if normal.y < 0 else -normal) * out


def row(x, z, w, t, out=.006):
    return (*face(x, z, out), w, t)


def patch(name, x0, x1, lo, hi, out, material, parent, pivot, box=None, nx=36, nz=20):
    """A painted shape that hugs the face, between two curves."""
    v, f, uvs = [], [], []
    for i in range(nx + 1):
        x = x0 + (x1 - x0) * i / nx
        a, b = lo(x), hi(x)
        b = max(a, b)
        for j in range(nz + 1):
            z = a + (b - a) * j / nz
            v.append(face(x, z, out))
            uvs.append(((x - box[0]) / (box[1] - box[0]), (z - box[2]) / (box[3] - box[2])) if box else (i / nx, j / nz))
    for i in range(nx):
        for j in range(nz):
            q = i * (nz + 1) + j
            f.append((q, q + nz + 1, q + nz + 2, q + 1))
    me = bpy.data.meshes.new(name)
    me.from_pydata(v, [], f)
    layer = me.uv_layers.new(name="UVMap")
    for p in me.polygons:
        for li, vi in zip(p.loop_indices, p.vertices):
            layer.data[li].uv = uvs[vi]
    me.update()
    o = bpy.data.objects.new(name, me)
    scene.collection.objects.link(o)
    if me.polygons[len(me.polygons) // 2].normal.y > 0:
        me.flip_normals()
    return place(o, name, material, parent, pivot)


IN, OUT = .108, .415                   # eye corners
UP = lambda u: float(np.interp(u, *zip(*[(q[0], q[1]) for q in spline([(0, 0), (.1, .052), (.3, .094), (.6, .104), (.85, .074), (1, .008)], 8)])))
DN = lambda u: float(np.interp(u, *zip(*[(q[0], q[1]) for q in spline([(0, 0), (.22, -.03), (.55, -.054), (.82, -.04), (1, .008)], 8)])))
for side, x in (("L", 1), ("R", -1)):
    base = lambda u: 2.022 + .026 * u
    up = lambda u: base(u) + UP(min(max(u, 0), 1))
    dn = lambda u: base(u) + DN(min(max(u, 0), 1))
    U = lambda px: (abs(px) - IN) / (OUT - IN)
    X = lambda u: (IN + (OUT - IN) * u) * x
    piv = tuple(face(.262*x, 2.05))
    eye = patch("Eye" + side, X(0), X(1), lambda p: dn(U(p)), lambda p: up(U(p)), .004, SCLERA, head, piv)
    ex, ez, rx, rz = .256*x, 2.052, .078, .098
    el = lambda p: rz * math.sqrt(max(1 - ((p - ex) / rx) ** 2, 0))
    patch("Iris" + side, ex - rx, ex + rx, lambda p: max(dn(U(p)), ez - el(p)), lambda p: min(up(U(p)), ez + el(p)), .0105, IRIS, eye, (0, 0, 2.052), (ex - rx, ex + rx, ez - rz, ez + rz))
    # Heavy, nearly straight lid; it stops at the corner rather than flicking out
    lid = [(-.03, -.004, .003), (.1, .002, .010), (.3, .004, .016), (.6, .004, .018), (.85, .003, .016), (.98, .002, .010), (1.05, -.006, .002)]
    sweep("Lid" + side, [row(X(u), up(u) + d, w, .010, .011) for u, d, w in lid], DARK, head, wide=(0, 0, 1), seg=12, round_ends=False)
    for k, t in ((1, .2), (2, .42), (3, .64), (4, .85), (5, 1.0)):
        shut = lambda u: up(u) + (dn(u) + .010 - up(u)) * t
        sh = patch("Shut%s%d" % (side, k), X(0), X(1), lambda p: min(shut(U(p)), up(U(p))), lambda p: up(U(p)) + .012, .0125, SKIN, head, piv, nz=8)
        sweep("Lash%s%d" % (side, k), [row(X(u), shut(min(max(u, 0), 1)) + d * .5, w * .85, .008, .017) for u, d, w in lid], DARK, sh, wide=(0, 0, 1), seg=12, round_ends=False)
    sweep("Crease" + side, [row(X(u), up(u) + .034, w, .003, .003) for u, w in ((.25, .001), (.5, .0035), (.75, .0035), (.95, .001))], SKIND, head, wide=(0, 0, 1), seg=8, round_ends=False)
    sweep("LowerLid" + side, [row(X(u), dn(u) - .002, w, .003, .005) for u, w in ((.4, .001), (.65, .0035), (.88, .005), (1.0, .002))], DARK, head, wide=(0, 0, 1), seg=8, round_ends=False)
    # Strong brows set low over the eyes, tapered at both ends
    sweep("Brow" + side, [row(.075*x, 2.142, .006, .006, .008), row(.13*x, 2.165, .021, .011, .010), row(.25*x, 2.205, .024, .012, .011), row(.36*x, 2.222, .016, .010, .010), row(.455*x, 2.196, .002, .003, .006)],
          BROW, head, wide=(0, 0, 1), pivot=tuple(face(.25*x, 2.19)), seg=12, round_ends=False)
    ex_, tilt = .632*x, .03
    ear = ball("Ear" + side, (ex_, .1, 2.0), (.034, .07, .108), SKIN, head, rot=(.2, 0, -.3*x), seg=40)
    rim = [(.045, 2.035, .012), (.04, 2.09, .016), (.085, 2.13, .018), (.15, 2.112, .018), (.178, 2.04, .017), (.15, 1.96, .015), (.105, 1.905, .018), (.07, 1.905, .012)]
    sweep("EarRim" + side, [(ex_ + (.012 + .34 * (y - .04)) * x, y, z, r * 1.15, r) for y, z, r in rim], SKIN, ear, wide=(1, 0, 0), seg=14)
    sweep("EarIn" + side, [(ex_ + (.034 + .3 * (y - .04)) * x, y, z, w, .006) for y, z, w in ((.075, 2.085, .004), (.12, 2.08, .012), (.135, 2.03, .015), (.11, 1.975, .013), (.085, 1.95, .004))], SKIND, ear,
          wide=lambda p: (0, p.y - .07, p.z - 2.03), seg=10, round_ends=False)
bpy.ops.mesh.primitive_torus_add(location=(.665, .088, 1.872), major_radius=.027, minor_radius=.008, major_segments=24, minor_segments=8, rotation=(0, math.pi / 2, .3))
place(bpy.context.object, "Earring", STEEL, head, (.665, .088, 1.897))
# Nose: one clean shadow under the tip and a short line down the bridge
patch("NoseShade", -.034, .040, lambda p: 1.846 + .12 * abs(p - .002), lambda p: 1.866 - .05 * abs(p - .002), .003, SKIND, head, tuple(face(0, 1.85)), nx=14, nz=4)
sweep("NoseLine", [row(.024, 2.0, .001, .002, .003), row(.03, 1.95, .003, .002, .003), row(.036, 1.895, .001, .002, .003)], SKIND, head, wide=(1, 0, 0), seg=8, round_ends=False)
# Mouth: a short, firm line, a touch higher on his left
sweep("Smile", [row(-.088, 1.673, .0015, .003, .003), row(-.05, 1.6715, .0062, .004, .004), row(0, 1.673, .0052, .004, .004), row(.05, 1.677, .0062, .004, .004), row(.092, 1.688, .0015, .003, .003)], MOUTH, head,
      wide=(0, 0, 1), pivot=tuple(face(0, 1.674)), seg=10, round_ends=False)
mo = patch("MouthOpen", -.08, .08, lambda p: 1.655 - .088 * math.sqrt(max(1 - (p / .08) ** 2, 0)), lambda p: 1.662 + .01 * math.sqrt(max(1 - (p / .08) ** 2, 0)), .019, MOUTH, head, tuple(face(0, 1.655)))

# ---------------------------------------------------------------- hair: drawn back to a tie, loose pieces round the face
C, T = Vector((0, .08, 2.22)), Vector((0, .78, 2.62))
serial = [0]


def back(a, width, lift, m, over=1.0, jitter=0.0, flick=0.0):
    """Lock from the hairline at compass angle a (0 front, 180 nape), combed toward the tie."""
    h = surf(hairline(abs(a)) - .035, a - 90)
    d0, d1 = (h - C), (T - C)
    r0, r1 = d0.length, d1.length
    n0, n1 = d0.normalized(), (d1.normalized() + Vector((jitter, 0, abs(jitter) * .4))).normalized()
    q = n0.rotation_difference(n1)
    rows = []
    for i in range(7):
        t = i / 6 * over
        n = n0.slerp(n1, min(t, 1)) if n0.angle(n1) < 3 else n1
        r = (r0 + (r1 - r0) * t) * (1 + (-.012, .03, .036, .036, .034, .03, .03)[i] + lift * math.sin(math.pi * min(t / over, 1) ** .6)) + flick * max(t / over - .55, 0) ** 1.5
        w = width * (.1, .7, 1.0, 1.0, .85, .6, .3 if not flick else .02)[i]
        p = C + n * r
        rows.append((*p, w, max(w * .2, .003)))
    side = d0.cross(d1)
    sweep("Lock%d" % serial[0], rows, m, head, wide=lambda p: (p - C).cross(d1 - d0 * (d1.dot(d0) / d0.dot(d0))) if side.length > .02 else (1, 0, 0), seg=14, n=6, round_ends=False)
    serial[0] += 1


for i in range(56):                    # under-layer all the way round
    a = -180 + 360 * i / 56 + random.uniform(-1.5, 1.5)
    back(a, .085 * random.uniform(.85, 1.25), .012 + random.uniform(-.004, .016), HAIRD if i % 6 == 0 else HAIR)
for i in range(26):                    # top layer
    a = -95 + 190 * i / 25 + random.uniform(-3, 3)
    top = math.cos(math.radians(a))
    back(a, random.uniform(.07, .12), .03 + .035 * top + random.uniform(-.008, .014), HAIR if i % 5 else HAIRD,
         over=random.uniform(.8, .98), jitter=a / 260 + random.uniform(-.05, .05), flick=random.uniform(.1, .25))
for i, a in enumerate((-62, -38, -15, 8, 30, 55)):          # loose tips at the crown
    back(a, random.uniform(.05, .07), .075 + random.uniform(-.01, .02), HAIR if i % 2 else HAIRD, over=random.uniform(.62, .78), jitter=a / 150, flick=random.uniform(.5, .8))


PART = .13


def strand(name, tip, width, out, m):
    """Fringe lock from the crown part, over the brow, tip drifting outward to (x, z)."""
    px = lambda k: PART + (tip[0] - PART) * k
    s0 = 1 if tip[0] > PART else -1
    r = C + (Vector((px(.10), .16, 2.95)) - C) * 1.035
    q = C + (Vector((px(.26), -.24, 2.90)) - C) * (1.045 + out * .3)
    a = face(px(.47), 2.71, .035 + out * .7)
    b = face(px(.68), 2.5, .03 + out)
    c = face(px(.86), tip[1] + (2.5 - tip[1]) * .42, .02 + out * .8)
    t = face(tip[0], tip[1], .03)
    rows = [(*r, width * .12), (*q, width * .55), (*a, width * .92), (*b, width), (*c, width * .66), (*t, .002)]
    sweep(name, [(x, y, z, w, max(w * .26, .003)) for x, y, z, w in rows], m, head,
          wide=lambda p: (1, .9 * p.x, .3 * s0), seg=16, n=9, round_ends=False)


fringe = [  # tip x, tip z, width, lift, shade: longest at his right temple, clear of both eyes
    (-.56, 1.70, .062, .02, HAIRD), (-.525, 1.86, .075, .045, HAIR), (-.455, 2.02, .08, .065, HAIR), (-.355, 2.15, .078, .05, HAIR), (-.25, 2.20, .07, .075, HAIR),
    (-.165, 2.15, .06, .055, HAIRD), (-.085, 2.06, .056, .08, HAIR), (.005, 2.25, .045, .055, HAIR),
    (.555, 1.76, .058, .02, HAIRD), (.52, 1.93, .072, .045, HAIR), (.445, 2.10, .075, .065, HAIR), (.345, 2.24, .066, .05, HAIR), (.25, 2.32, .052, .07, HAIRD),
    (.10, 2.36, .05, .045, HAIRD), (.165, 2.34, .045, .06, HAIR),
    # wisps that break up the edge
    (-.50, 1.92, .024, .085, HAIR), (-.405, 2.07, .022, .09, HAIRD), (-.125, 2.09, .018, .095, HAIR), (-.30, 2.16, .02, .1, HAIR), (.40, 2.15, .022, .09, HAIRD), (.49, 2.0, .022, .085, HAIR), (.075, 2.29, .018, .08, HAIRD)]
for i, (tx, tz, w, out, m) in enumerate(fringe):
    strand("Loose%d" % i, (tx, tz), w, out, m)
for x in (1, -1):                      # cover the temples, falling just ahead of the ears
    for j, (d0, d1, low, w, m) in enumerate(((34, 52, -.30, .085, HAIR), (44, 62, -.12, .08, HAIRD), (52, 72, -.38, .07, HAIR))):
        pts = [surf(.80, -90 + d0 * .75 * x), surf(.52, -90 + d0 * 1.1 * x), surf(.2, -90 + d1 * x), surf((low + .2) / 2 - .04, -90 + (d1 + 3) * x), surf(low, -90 + d1 * x)]
        rows = []
        for p, k, o in zip(pts, (.2, .8, 1, .7, .02), (.03, .055, .06, .055, .035)):
            n = Vector((p.x, p.y - .05, (p.z - 2.15) * .4)).normalized()
            rows.append((*(p + n * (o + .008 * j)), w * k, max(w * k * .26, .003)))
        sweep("Temple%d%d" % (x, j), rows, m, head, wide=lambda p: (p.y - .05, -p.x, 0), seg=14, n=8, round_ends=False)
for x in (1, -1):                      # long pieces in front of the ears
    sweep("Sidelock%d" % x, [(.5*x, -.14, 2.58, .03, .012), (.635*x, -.18, 2.36, .075, .03), (.66*x, -.2, 2.04, .068, .027), (.62*x, -.25, 1.76, .045, .02), (.555*x, -.34, 1.52, .003, .003)], HAIR, head, wide=(.25, x, 0), seg=14, round_ends=False)
# Tie and ponytail
sweep("Tie", [(0, .78, 2.62, .115, .115), (0, .9, 2.69, .12, .12)], LEATHER, head, wide=(1, 0, 0), seg=28, round_ends=False)
sweep("TieBand", [(0, .825, 2.645, .128, .128), (0, .85, 2.66, .128, .128)], STEEL, head, wide=(1, 0, 0), seg=28, round_ends=False)
for j, (dx, up_, ln, w) in enumerate(((0, .12, 1.18, .15), (-.13, .1, 1.35, .13), (.13, .1, 1.3, .13), (-.24, .05, 1.62, .11), (.25, .05, 1.55, .11), (.08, .2, 1.45, .12), (-.07, .02, 1.1, .12))):
    sweep("Pony%d" % j, [(0, .86, 2.67, .06, .06), (dx*.5, 1.05, 2.76 + up_*.4, w*.9, .06), (dx, 1.24, 2.5 + up_*.5, w, .06), (dx*1.35, 1.27, 2.05, w*.85, .05), (dx*1.8 + .05, 1.16, ln + .25, w*.5, .03), (dx*2.1 + .07, 1.2, ln, .003, .003)],
          HAIR if j % 3 else HAIRD, head, wide=(1, 0, 0), seg=14, round_ends=False)
head.scale = (.86, .86, .86)
head.location.z -= .055

# ---------------------------------------------------------------- split greatsword, slung across his back
S = (0, 0, 0)
sword = sweep("Sword", [(0, 0, 1.92, .04, .04), (0, 0, 1.45, .044, .044)], LEATHER, body, pivot=S)
for i in range(6):
    z = 1.86 - i * .068
    sweep("Wrap%d" % i, [(-.043, 0, z, .013, .046), (.043, 0, z - .03, .013, .046)], DARK, sword, wide=(0, 0, 1), seg=10, round_ends=False)
plate("Pommel", [(-.05, 1.9), (.05, 1.9), (.075, 1.97), (0, 2.06), (-.075, 1.97)], .09, STEEL, sword, S, 0, .015)
plate("Hilt", [(-.3, 1.5), (-.22, 1.4), (-.1, 1.35), (.1, 1.35), (.22, 1.4), (.3, 1.5), (.1, 1.455), (-.1, 1.455)], .11, STEEL, sword, S, 0, .018)
ball("Core", (0, .055, 1.4), (.04, .03, .04), CORE, sword, seg=24)
for q in (1, -1):
    plate("Tine%d" % q, [(.025*q, 1.38), (.17*q, 1.38), (.185*q, 1.15), (.16*q, 1.1), (.195*q, .9), (.19*q, .35), (.05*q, 0), (.045*q, .3), (.06*q, .5), (.06*q, 1.0), (.025*q, 1.1)][::q], .06, BLADE, sword, S, 0, .018)
    plate("Bevel%d" % q, [(.15*q, 1.05), (.172*q, .9), (.168*q, .37), (.08*q, .12), (.13*q, .4), (.13*q, .95)][::q], .07, TRIM, sword, S, 0, .006)
plate("Bridge", [(-.06, .62), (.06, .62), (.06, .74), (-.06, .74)], .05, STEEL, sword, S, 0, .01)
tip, d = Vector((.66, .9, -.1)), Vector((-.68, -.17, .74)).normalized()
sword.location = tip - Vector(body["pivot"])
sword.rotation_mode = "QUATERNION"
sword.rotation_quaternion = Vector((0, 0, 1)).rotation_difference(d)
sword.scale = (1.12, 1.12, 1.12)

# ---------------------------------------------------------------- broken stone he sits on
if SEAT == "rock":
    bpy.ops.mesh.primitive_cube_add(size=1, location=(0, 0, -.37))
    rock = bpy.context.object
    rock.scale = (1.5, .98, .72)
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    m = rock.modifiers.new("Round", "BEVEL")
    m.width, m.segments = .05, 2
    m = rock.modifiers.new("Sub", "SUBSURF")
    m.subdivision_type, m.levels = "SIMPLE", 4
    for k in ("Round", "Sub"):
        bpy.ops.object.modifier_apply(modifier=k)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.cube_project(cube_size=1.2)
    bpy.ops.object.mode_set(mode="OBJECT")
    from mathutils import noise
    for v in rock.data.vertices:
        p = v.co
        k = noise.noise(p * 3.1) * .05 + noise.noise(p * 8) * .018
        chip = max(0, noise.noise(p * 1.7 + Vector((4, 1, 2))) - .1) * .22 * (abs(p.x) > .55)
        f = Vector((p.x, p.y, p.z * .3 if p.z > .3 else p.z)).normalized()
        v.co = p + f * k - f * chip
    place(rock, "Seat", STONE, root, (0, 0, -.37))
    for i, (x, y, z, r) in enumerate(((-.92, -.35, -.66, .1), (-.8, -.55, -.69, .06), (.9, -.42, -.67, .085))):
        ball("Rubble%d" % i, (x, y, z), (r, r * .85, r * .7), STONE, root, rot=(i, .4, i * 2), seg=7)
else:
    x0, x1 = -1.56, 1.52
    P = (0, 0, -.15)

    def box(name, xa, xb, za, zb, depth, y, m, parent, pivot=P, bevel=.012):
        o = plate(name, [(xa, za), (xb, za), (xb, zb), (xa, zb)], depth, m, parent, pivot, y, bevel)
        me = o.data
        uv = me.uv_layers.get("UVMap") or me.uv_layers.new(name="UVMap")
        for l in me.loops:                                                # grain runs the length of the board
            c = me.vertices[l.vertex_index].co
            uv.data[l.index].uv = (c.x * .33 + .1, (c.z + c.y) * .9 + .3)
        return o

    ledge = box("Seat", x0, x1, -.31, -.012, 1.0, -.02, OAK, root, bevel=.03)
    for i, x in enumerate((x0 + .05, 0, x1 - .05)):                       # iron bands with rivets
        box("Band%d" % i, x - .05, x + .05, -.325, .003, 1.03, -.02, IRON, ledge)
        for z in (-.255, -.07):
            ball("BandRivet%d%s" % (i, z), (x, -.54, z), (.021, .014, .021), STEEL, ledge, seg=14)
    for i, (xa, xb) in enumerate(((-1.42, -.54), (.50, 1.38))):           # sunken panels for the date and the time
        box("PanelRim%d" % i, xa - .018, xb + .018, -.278, -.044, .02, -.522, GOLD, ledge, bevel=.004)
        box("Panel%d" % i, xa, xb, -.262, -.060, .03, -.522, OAKD, ledge, bevel=.004)
    # The message board lives inside the beam and slides out of either end
    drawer = box("Drawer", -1.02, 1.02, -.285, -.036, .84, -.03, OAKD, root, bevel=.014)
    for x in (-.985, .985):
        box("DrawerBand%s" % x, x - .035, x + .035, -.292, -.029, .86, -.03, IRON, drawer)
        ball("DrawerRivet%s" % x, (x, -.463, -.16), (.018, .012, .018), GOLD, drawer, seg=12)

    def book(i, x, y, z, w, d, h, turn, m):
        o = (x, y, z)
        b = box("Book%d" % i, x - w/2, x + w/2, z, z + .022, d, y, m, ledge, o, .006)
        box("BookTop%d" % i, x - w/2, x + w/2, z + h - .022, z + h, d, y, m, b, o, .006)
        box("BookPages%d" % i, x - w/2 + .02, x + w/2 - .02, z + .02, z + h - .02, d - .04, y + .005, PARCH, b, o, .004)
        box("BookSpine%d" % i, x - w/2, x + w/2, z, z + h, .035, y - d/2, m, b, o, .012)
        for q in (-.36, -.12, .12, .36):
            box("BookCord%d%s" % (i, q), x + q*w - .012, x + q*w + .012, z + .004, z + h - .004, .02, y - d/2 - .016, GOLD, b, o, .003)
        b.rotation_euler.z = turn
    book(0, 1.10, -.06, -.008, .66, .50, .125, .06, BOOKS[0])
    book(1, 1.13, -.05, .119, .56, .44, .10, -.16, BOOKS[1])
    book(2, 1.08, -.07, .221, .48, .38, .085, .22, BOOKS[2])

    lx, ly = -1.2, -.10                                                   # lantern
    lamp = sweep("Lantern", [(lx, ly, -.01, .175, .175), (lx, ly, .035, .175, .175), (lx, ly, .06, .14, .14)], IRON, ledge, seg=30, round_ends=False)
    sweep("LanternTop", [(lx, ly, .43, .175, .175), (lx, ly, .455, .18, .18), (lx, ly, .54, .10, .10), (lx, ly, .60, .045, .045), (lx, ly, .635, .05, .05)], IRON, lamp, seg=30, round_ends=False)
    for i in range(6):
        q = math.radians(30 + 60 * i)
        c, t = lx + .145 * math.cos(q), ly + .145 * math.sin(q)
        sweep("LanternPost%d" % i, [(c, t, .04, .013, .013), (c, t, .45, .013, .013)], IRON, lamp, seg=8, round_ends=False)
    bpy.ops.mesh.primitive_torus_add(major_radius=.075, minor_radius=.013, major_segments=24, minor_segments=8, rotation=(math.pi / 2, 0, .3))
    bpy.context.object.location = (lx, ly, .70)
    place(bpy.context.object, "LanternRing", IRON, lamp, (lx, ly, .70))
    sweep("Candle", [(lx, ly, .05, .055, .055), (lx, ly, .19, .052, .052)], WAX, lamp, seg=18, round_ends=False)
    sweep("Flame", [(lx, ly, .20, .012, .012), (lx, ly, .245, .036, .036), (lx, ly, .30, .024, .024), (lx, ly, .355, .003, .003)], FLAME, lamp, pivot=(lx, ly, .20), seg=16, round_ends=False)
    for k in "LR":                         # boots hang rather than stand
        bpy.data.objects["Foot" + k].rotation_euler.x += .26
    bpy.context.view_layer.update()

SKIP = ("Shut", "Lash", "Eye", "Iris", "Lid", "LowerLid", "Crease", "Brow", "Smile", "Mouth", "Lip", "UnderEye", "Seam", "ChestSeam", "Nose", "Nostril", "EarIn", "EarRim", "FlapTrim", "CollarTrim", "ShinRidge", "Knuckle")
for o in [o for o in scene.objects if o.type == "MESH" and not o.name.startswith(SKIP)]:
    me = o.data.copy()
    n = len(me.vertices)
    co, no = np.empty(n * 3), np.empty(n * 3)
    me.vertices.foreach_get("co", co)
    me.vertices.foreach_get("normal", no)
    co, no = co.reshape(-1, 3), no.reshape(-1, 3)
    weight = (.0055 if o.name.startswith(("Lock", "Loose", "Temple")) else .0095) * (1 + .45 * np.sin(co[:, 0] * 9 + co[:, 2] * 7) * np.sin(co[:, 1] * 8 + 1))   # uneven, like a pen
    me.vertices.foreach_set("co", (co + no * weight[:, None]).ravel())
    me.flip_normals()
    me.materials.clear()
    me.materials.append(INK)
    me.polygons.foreach_set("material_index", [0] * len(me.polygons))
    k = bpy.data.objects.new("Ink_" + o.name, me)
    scene.collection.objects.link(k)
    k.parent = o
    k.visible_shadow = False
INK.use_backface_culling = True
MOVING = ["Body", "Head", "EyeL", "EyeR", "BrowL", "BrowR", "LidL", "LidR", "ScarfTail", "Smile", "MouthOpen", "IrisL", "IrisR"] + [a + b for a in ("Arm", "Fore", "Hand", "Guard", "Calf", "Foot") for b in "LR"] + ["Flame", "Drawer"] + ["Shut%s%d" % (a, b) for a in "LR" for b in range(1, 6)]
bpy.data.objects["Pony0"].name = "Pony"
bpy.data.objects["Seat"].name = "Base"


def owner(o):
    while o is not None:
        if o.name in MOVING or o.name in ("Pony", "Base"):
            return o.name
        if o.name.startswith("Pony"):
            return "Pony"
        if o.parent is None or o.parent == root:
            return "Base"
        o = o.parent


bpy.context.view_layer.update()
for o in [bpy.data.objects[n] for n in MOVING if n in bpy.data.objects]:       # joints keep their place when the fixed part above them is merged
    if o.parent and o.parent != root and owner(o.parent) == "Base":
        keep = o.matrix_world.copy()
        o.parent = root
        o.matrix_world = keep
bpy.context.view_layer.update()
groups = {}
for o in [o for o in scene.objects if o.type == "MESH"]:
    groups.setdefault(owner(o), []).append(o)
for name, members in groups.items():
    target = bpy.data.objects[name]
    bpy.ops.object.select_all(action="DESELECT")
    for o in members:
        o.select_set(True)
    bpy.context.view_layer.objects.active = target
    if len(members) > 1:
        bpy.ops.object.join()
print("PARTS", sorted(groups), len([o for o in scene.objects if o.type == "MESH"]))
bpy.context.view_layer.update()
if VIEWS == ["export"]:
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(HERE, "orren_app.blend"))
    bpy.ops.wm.usd_export(filepath=os.path.join(HERE, "orren_app.usdz"), export_animation=False, export_materials=True,
                      generate_preview_surface=True, convert_orientation=True, export_custom_properties=False)
print("TRIS", sum(len(p.vertices) - 2 for o in scene.objects if o.type == "MESH" for p in o.data.polygons))

# ---------------------------------------------------------------- renders
mo.hide_render = True
for o in scene.objects:
    if o.name.startswith("Shut"):
        o.hide_render = True
if VIEWS == ["export"]:
    sys.exit(0)
scene.render.engine = "BLENDER_EEVEE"
scene.eevee.taa_render_samples = 48


def toon(m):
    nt = m.node_tree
    b = nt.nodes["Principled BSDF"]
    out = next(n for n in nt.nodes if n.type == "OUTPUT_MATERIAL")
    e = nt.nodes.new("ShaderNodeEmission")
    nt.links.new(e.outputs[0], out.inputs["Surface"])
    inp = b.inputs["Base Color"]
    if m.name in ("Ink", "Shine", "Core", "CoreFlame", "Dark", "Iris", "Mouth"):
        if inp.is_linked:
            nt.links.new(inp.links[0].from_socket, e.inputs[0])
        else:
            e.inputs[0].default_value = inp.default_value
        return
    d = nt.nodes.new("ShaderNodeBsdfDiffuse")
    d.inputs[0].default_value = (1, 1, 1, 1)
    s2 = nt.nodes.new("ShaderNodeShaderToRGB")
    nt.links.new(d.outputs[0], s2.inputs[0])
    r = nt.nodes.new("ShaderNodeValToRGB")
    el = r.color_ramp.elements
    soft = m.name in ("Skin", "Sclera")
    el[0].position, el[0].color = .30, ((.80, .60, .57, 1) if m.name == "Skin" else (.42, .42, .44, 1) if m.name.startswith("Hair") else (.36, .33, .46, 1))
    el[1].position, el[1].color = .74, (1.06, 1.04, 1.0, 1)
    for p, c in ((.36, (.88, .73, .69, 1) if m.name == "Skin" else (.66, .66, .68, 1) if m.name.startswith("Hair") else (.62, .59, .68, 1)), (.52, (.90, .76, .72, 1) if m.name == "Skin" else (.72, .72, .74, 1) if m.name.startswith("Hair") else (.68, .65, .72, 1)), (.58, (1, 1, 1, 1))):
        k = el.new(p); k.color = c
    nt.links.new(s2.outputs[0], r.inputs[0])
    x = nt.nodes.new("ShaderNodeMix")
    x.data_type, x.blend_type = "RGBA", "MULTIPLY"
    x.inputs[0].default_value = 1
    nt.links.new(r.outputs[0], x.inputs[6])
    if inp.is_linked:
        nt.links.new(inp.links[0].from_socket, x.inputs[7])
    else:
        x.inputs[7].default_value = inp.default_value
    nt.links.new(x.outputs[2], e.inputs[0])


for m in bpy.data.materials:
    if m.node_tree and "Principled BSDF" in m.node_tree.nodes:
        toon(m)
scene.render.film_transparent = True
scene.view_settings.view_transform = "Standard"
scene.world = w = bpy.data.worlds.new("w")
w.use_nodes = True
w.node_tree.nodes["Background"].inputs[0].default_value = (1, 1, 1, 1)
w.node_tree.nodes["Background"].inputs[1].default_value = .22
rig = bpy.data.objects.new("Rig", None)
scene.collection.objects.link(rig)
for loc, e in (((-4, -6, 7), 2.6), ((5, 4, 4), .7)):
    l = bpy.data.lights.new("a", "SUN")
    l.energy, l.angle = e, .02
    o = bpy.data.objects.new("a", l)
    o.location = loc
    o.rotation_euler = (Vector((0, 0, 1.2)) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    o.parent = rig
    scene.collection.objects.link(o)
cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
scene.collection.objects.link(cam)
scene.camera = cam
shots = {"desk": ((1.3, -9.4, 1.95), (.08, 0, .84), 60, 0), "front": ((1.3, -9.4, 2.0), (0, 0, 1.0), 72, 0), "side": ((-6.6, -6.4, 2.4), (0, .1, 1.0), 72, -35),
         "back": ((3.4, 8.8, 2.9), (0, .1, 1.0), 72, 180), "face": ((1.5, -8.2, 2.0), (0, -.1, 1.98), 165, 0), "faceon": ((0, -8.4, 2.0), (0, 0, 1.98), 165, 0), "face34": ((-4.6, -7.0, 2.2), (0, 0, 1.98), 165, 0), "profile": ((8.4, -.3, 2.0), (0, 0, 1.96), 150, 40), "profileL": ((-8.4, -.3, 2.0), (0, 0, 1.96), 150, -20)}
for v in VIEWS:
    loc, at, lens, turn = shots[v]
    rig.rotation_euler.z = math.radians(turn)
    cam.location, cam.data.lens = loc, lens
    cam.rotation_euler = (Vector(at) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    scene.render.resolution_x = scene.render.resolution_y = 1000
    if v == "desk":
        scene.render.resolution_x = 1300
    scene.render.filepath = os.path.join(HERE, "app_%s%s.png" % (v, "" if SEAT == "rock" else "_" + SEAT))
    bpy.ops.render.render(write_still=True)
