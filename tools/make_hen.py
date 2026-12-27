"""Generate the player's hen: a feathered mesh skinned to a 14-bone armature, with its animations.

Run:  /Applications/Blender.app/Contents/MacOS/Blender --background --python tools/make_hen.py
Then: godot --headless --path . --import

Writes assets/hen/hen.glb. Feet at the origin (player.gd puts it at the bottom of the collision
capsule), beak towards Blender +Y = Godot -Z, about 1.8 m to the top of the comb. Rest pose: wings
spread flat (so the baked shading isn't darkened by the body); the animations fold them.
Body, neck and head are one smooth skin (Loft), tiled with modelled feathers (Plumage): single sheets seen
from both sides, darker at the root, each showing one whole feather of the photo texture. The wings are a
thin arm with flight feathers and three rows of coverts on each face, the tail a fan with its own coverts.
One surface with a white material: vertex colour COLOR_0 = palette colour (feather; cream on the wings
and tail; comb on the comb, wattles, ear lobes and round the eyes; beak on the beak, irises and legs; ink on
the pupils, mouth, nostrils and claws) × the baked shading (tools/make_trees.py bake_shade) and the feathers'
own, read as sRGB by hen.gd. One surface because the Compatibility
renderer (web) skins every surface in its own pass: 5 surfaces cost ~4 ms a frame on an M1, 1 ~1.8 ms.
Animations, keyed on every frame at 60 fps, all looping (the "-loop" suffix tells Godot's importer):
  idle   2.5 s, breathing, the head looks left then right
  walk   matched to 8 m/s: 0.15 s stride cycle, feet planted (no skating) for half of it
  run    matched to 20 m/s (Shift): body leaning forward, wings half out, feet planted for 30 %
  flap   two strong wing beats in 0.5 s, body tilted up, legs dangling: the take-off
  glide  2 s, wings spread and still but for a little feather wobble, legs tucked
  swim   1.2 s, body raised to float in the water, gentle bob and sway, legs paddling in turn
Legs on the ground are posed by a two-bone IK in the side plane, so the feet stay put while the body moves.
Everything is computed (no random), so re-running gives the same file.
"""
import math
import os
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.dont_write_bytecode = True  # no __pycache__ in tools/
from make_trees import PALETTE, bake_shade, tube  # noqa: E402

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "assets", "hen")
FPS = 60
FEATHER, WING, COMB, BEAK, EYE = range(5)
D = math.pi / 180
# Blender axes: +Y = front (Godot -Z), Z up, feet on z = 0. s = +1 for the hen's right side (+X), -1 left.
SIDES = ((1, "r"), (-1, "l"))
PIVOT = Vector((0, 0, 0.80))  # body bone: the hips sit next to it, so tilting the body keeps them in place
HIP, KNEE, ANKLE = (0.17, 0.0, 0.78), (0.18, 0.10, 0.42), (0.18, 0.0, 0.075)
SHOULDER, WRIST, TIP = (0.36, 0.14, 1.06), (0.76, 0.14, 1.06), (1.16, 0.0, 1.06)


def xs(p, s):
    return Vector((p[0] * s, p[1], p[2]))


BONES = [("body", PIVOT, PIVOT + Vector((0, 0.3, 0)), None),
         ("neck", (0, 0.20, 1.08), (0, 0.30, 1.36), "body"),
         ("head", (0, 0.30, 1.36), (0, 0.34, 1.64), "neck"),
         ("tail", (0, -0.40, 1.02), (0, -0.58, 1.32), "body")]
for _s, _n in SIDES:
    BONES += [(f"wing_{_n}", xs(SHOULDER, _s), xs(WRIST, _s), "body"),
              (f"hand_{_n}", xs(WRIST, _s), xs(TIP, _s), f"wing_{_n}"),
              (f"thigh_{_n}", xs(HIP, _s), xs(KNEE, _s), "body"),
              (f"shin_{_n}", xs(KNEE, _s), xs(ANKLE, _s), f"thigh_{_n}"),
              (f"foot_{_n}", xs(ANKLE, _s), xs((0.18, 0.2, 0.03), _s), f"shin_{_n}")]
GROUP = {b[0]: i for i, b in enumerate(BONES)}


# --- Mesh ---------------------------------------------------------------------------------------

def skin(bm, verts, weights):
    """weights: {bone: w} for all `verts`, or a function vert -> {bone: w}."""
    dl = bm.verts.layers.deform.verify()
    for v in verts:
        for b, w in (weights(v) if callable(weights) else weights).items():
            if w > 0:
                v[dl][GROUP[b]] = w


def faces_of(verts):
    return {f for v in verts for f in v.link_faces}


REPEAT = 0.84  # m, a repeat of assets/photos/feathers.jpg (photo.gd's "hen"): feathers 14 cm wide
BARE = (0.5576, 0.4014)  # its calmest texel, printed by tools/make_feathers.py: beak, comb, legs, eyes
# Its least hidden feathers, as (middle, tip) in repeats from the top left: each modelled feather wears one of them.
PLUMES = ((0.8263, 0.9161), (0.2395, 0.0176), (0.8437, 0.6230), (0.0074, 0.3977),
          (0.8187, 0.3706), (0.7506, 0.7734), (0.6524, 0.1212), (0.4118, 0.2604))
PLUME = (0.44 / 6, 1.25 / 8)  # half its width, and its length up from the tip


def smoothstep(a, b, x):
    x = min(max((x - a) / (b - a), 0.0), 1.0)
    return x * x * (3 - 2 * x)


class Loft:
    """Smooth surface through elliptic rings (centre, half axis at angle 0, half axis at 90°): at(t, a) is its
    point at ring t (fractional) and angle a."""

    def __init__(self, rings):
        self.rings = [tuple(Vector(v) for v in r) for r in rings]
        self.last = len(rings) - 1

    def ring(self, t):
        t = min(max(t, 0.0), self.last)
        i = min(int(t), self.last - 1)
        f = t - i
        p = [self.rings[min(max(j, 0), self.last)] for j in (i - 1, i, i + 1, i + 2)]
        return [0.5 * (2 * b + (c - a) * f + (2 * a - 5 * b + 4 * c - d) * f * f + (3 * b - a - 3 * c + d) * f ** 3)
                for a, b, c, d in zip(*p)]  # Catmull-Rom

    def at(self, t, a):
        c, u, v = self.ring(t)
        return c + u * math.cos(a) + v * math.sin(a)

    def normal(self, t, a):
        e = 0.02
        n = (self.at(t, a + e) - self.at(t, a - e)).cross(self.at(t + e, a) - self.at(t - e, a)).normalized()
        return n if n.dot(self.at(t, a) - self.ring(t)[0]) > 0 else -n

    def girth(self, t):
        _, u, v = self.ring(t)
        return math.pi * (u.length + v.length)


def loft(bm, surf, steps, segs, weights, mat, turns=None):
    """Closed mesh of a Loft: `steps` = the rings to sample. turns(t) = whole texture repeats round it, None for
    a bare part; the feathers point to ring 0 and shrink with the girth."""
    uv = bm.loops.layers.uv.verify()
    rings = [[bm.verts.new(surf.at(t, 2 * math.pi * k / segs)) for k in range(segs)] for t in steps]
    faces = [bm.faces.new(rings[0][::-1]), bm.faces.new(rings[-1])]
    run = 0.0
    for i, (r0, r1) in enumerate(zip(rings, rings[1:])):
        mid = (steps[i] + steps[i + 1]) / 2
        n = turns(mid) if turns else 1
        long = sum((b.co - a.co).length for a, b in zip(r0, r1)) / segs * n * REPEAT / surf.girth(mid)
        for k in range(segs):
            f = bm.faces.new((r0[k], r0[(k + 1) % segs], r1[(k + 1) % segs], r1[k]))
            faces.append(f)
            for loop, (a, b) in zip(f.loops, ((k, 0), (k + 1, 0), (k + 1, 1), (k, 1))):
                loop[uv].uv = (a / segs * n * REPEAT, run + b * long)
        run += long
    for f in faces:
        f.material_index = mat
        f.smooth = True
    for t, ring in zip(steps, rings):
        skin(bm, ring, weights(t) if callable(weights) else weights)
    return faces


# Half width along a feather, root to tip (its last row is the tip itself).
FULL = ((0.0, 0.45), (0.3, 0.86), (0.64, 1.0), (0.85, 0.82), (0.96, 0.42), (1.0, 0.0))
SMALL = ((0.0, 0.6), (0.55, 1.0), (0.83, 0.82), (0.96, 0.4), (1.0, 0.0))


class Plumage:
    """The feathers: open sheets, seen from both sides, that only this class winds (no volume to tell outside from in)."""

    def __init__(self, bm):
        self.bm, self.count, self.faces = bm, 0, set()
        self.uv = bm.loops.layers.uv.verify()
        self.dim = bm.verts.layers.float.new("dim")  # shade taken off: at the roots, so each tip stands out

    def add(self, place, up, weights, mat, rows=FULL, dim=0.3):
        """One feather: place(t, side, w) is the point at t (0 root .. 1 tip) and side (-1, 0, 1) times half
        width w; `up` its outer side; weights as skin(), or a function of t."""
        bm = self.bm
        grid = [[bm.verts.new(place(t, side, w)) for side in ((-1, 0, 1) if w else (0,))] for t, w in rows]
        cu, tip = PLUMES[(self.count * 5) % len(PLUMES)]
        self.count += 1
        spot = {}
        for (t, w), row in zip(rows, grid):
            for side, v in zip((-1, 0, 1) if w else (0,), row):
                spot[v] = ((cu + side * w * PLUME[0]) * REPEAT, 1 - (tip - (1 - t) * PLUME[1]) * REPEAT)
                v[self.dim] = dim * (1 - smoothstep(0.1, 0.85, t))
            skin(bm, row, weights(t) if callable(weights) else weights)
        faces = []
        for r0, r1 in zip(grid, grid[1:]):
            for i in (0, 1):
                faces.append((r0[i], r0[i + 1], r1[i + 1], r1[i]) if len(r1) == 3 else (r0[i], r0[i + 1], r1[0]))
        a = faces[0]
        if (a[1].co - a[0].co).cross(a[2].co - a[0].co).dot(up) < 0:
            faces = [f[::-1] for f in faces]
        for vs in faces:
            f = bm.faces.new(vs)
            self.faces.add(f)
            f.material_index = mat
            f.smooth = True
            for loop in f.loops:
                loop[self.uv].uv = spot[loop.vert]

    def quill(self, root, direction, up, length, half, weights, mat, rows=FULL, bend=0.0, dim=0.3):
        """A free feather from `root`, bending `bend` m towards `up` at the tip."""
        d = Vector(direction).normalized()
        n = (Vector(up) - d * d.dot(Vector(up))).normalized()
        side = d.cross(n)

        def place(t, s, w):
            return Vector(root) + d * length * t + n * (bend * t * t + (0 if s else 0.16 * half)) + side * s * w * half
        self.add(place, n, weights, mat, rows, dim)

    def cover(self, surf, cols, top, end, spacing, length, weights, mat, over=1.2, lift=0.03, rows=FULL,
              shift=0.0):
        """Tiles a Loft from ring `top` down to ring `end`: `cols` files of feathers pointing to ring 0, one every
        `spacing` m, neighbours half a feather apart."""
        for k in range(cols):
            a = 2 * math.pi * (k + shift) / cols
            ts, dist = [top], [0.0]  # the way down, to walk it by length
            while ts[-1] > 0:
                t = max(ts[-1] - 0.05, 0.0)
                dist.append(dist[-1] + (surf.at(t, a) - surf.at(ts[-1], a)).length)
                ts.append(t)

            def ring_at(s):
                i = next((i for i, d in enumerate(dist) if d >= s), len(dist) - 1)
                if i == 0:
                    return ts[0]
                return ts[i - 1] + (ts[i] - ts[i - 1]) * min((s - dist[i - 1]) / max(dist[i] - dist[i - 1], 1e-9), 1)
            s = spacing * (0.5 * (k % 2) + 0.04 * math.sin(7.3 * k))
            while s + 0.7 * length < dist[-1] and ring_at(s) > end:
                def place(t, side, w, s=s):
                    r = ring_at(s + length * t)
                    b = a + side * w * over * math.pi / cols
                    return surf.at(r, b) + surf.normal(r, b) * (0.004 + lift * t ** 1.3 + (0 if side else 0.008))
                self.add(place, surf.normal(ring_at(s), a), lambda t, s=s: weights(ring_at(s + length * t)), mat, rows,
                         0.3 if s > spacing else 0.06)  # the first row blends into the bare skin above it
                s += spacing


def blob(bm, c, r, bone, mat, segs=10, rings=6, basis=Matrix.Identity(3)):
    """Ellipsoid at `c`, half-extents `r` along the columns of `basis`."""
    m = Matrix.Translation(c) @ basis.to_4x4() @ Matrix.Diagonal((*r, 1))
    verts = bmesh.ops.create_uvsphere(bm, u_segments=segs, v_segments=rings, radius=1.0, matrix=m)["verts"]
    for f in faces_of(verts):
        f.material_index = mat
        f.smooth = True
    skin(bm, verts, {bone: 1.0})
    return verts


def facing(d, side=Vector((1, 0, 0))):
    """Basis with Z along d and X as close to `side` as possible."""
    z = Vector(d).normalized()
    x = (side - z * side.dot(z)).normalized()
    return Matrix((x, z.cross(x), z)).transposed()


def piped(bm, path, radii, sides, bone, mat, grooves=None):
    """Tube along `path`, every other ring darkened when `grooves` is the "dim" layer (see Plumage)."""
    before = set(bm.verts)
    tube(bm, [Vector(p) for p in path], radii, sides, bumpy=0.0)
    verts = set(bm.verts) - before
    for f in faces_of(verts):
        f.material_index = mat
    if grooves:
        for v in verts:
            i = min(range(len(path)), key=lambda i: (v.co - path[i]).length)
            v[grooves] = 0.0 if i % 2 else 0.22
    skin(bm, verts, {bone: 1.0})


def scaly(a, b, r0, r1, n):
    """Path and radii of a leg or a toe from a to b, with a scale's bulge every other ring."""
    a, b = Vector(a), Vector(b)
    return ([a.lerp(b, i / n) for i in range(n + 1)],
            [(r0 + (r1 - r0) * i / n) * (1.0 if i % 2 else 0.88) for i in range(n + 1)])


# Body, neck and head in one skin, rump to face: (back y, z), (belly y, z), half width.
SKIN = [((-0.53, 1.17), (-0.56, 1.12), 0.04), ((-0.49, 1.20), (-0.59, 1.02), 0.13), ((-0.43, 1.205), (-0.575, 0.84), 0.23),
        ((-0.34, 1.20), (-0.47, 0.63), 0.305), ((-0.24, 1.18), (-0.30, 0.48), 0.345), ((-0.12, 1.17), (-0.10, 0.42), 0.36),
        ((-0.01, 1.19), (0.13, 0.44), 0.365), ((0.06, 1.24), (0.32, 0.55), 0.355), ((0.10, 1.30), (0.44, 0.72), 0.325),
        ((0.125, 1.37), (0.48, 0.91), 0.27), ((0.14, 1.44), (0.475, 1.08), 0.225), ((0.15, 1.50), (0.45, 1.21), 0.20),
        ((0.155, 1.56), (0.435, 1.31), 0.195), ((0.175, 1.64), (0.465, 1.375), 0.21), ((0.23, 1.71), (0.52, 1.40), 0.215),
        ((0.32, 1.74), (0.565, 1.415), 0.20), ((0.42, 1.715), (0.59, 1.435), 0.17), ((0.51, 1.65), (0.605, 1.46), 0.12),
        ((0.565, 1.58), (0.605, 1.50), 0.06)]
BODY = Loft([((0, (b[0] + u[0]) / 2, (b[1] + u[1]) / 2), (0, (b[0] - u[0]) / 2, (b[1] - u[1]) / 2), (w, 0, 0))
             for b, u, w in SKIN])


def body_weights(t):
    neck, head = smoothstep(7.5, 10.5, t), smoothstep(11.6, 13.4, t)
    return {"body": 1 - neck, "neck": neck - head, "head": head}


def comb(bm):
    """Single comb: a blade along the top of the head, cut into five points, thick at the base."""
    teeth, per = 5, 6
    cols = []
    for i in range(teeth * per + 1):
        u = i / (teeth * per)
        t = 16.7 - 4.2 * u  # rings of the head, from the brow back
        root = BODY.at(t, 0.0) - BODY.normal(t, 0.0) * 0.03
        out = Vector((0, 0.30 - 0.95 * u, 1)).normalized()
        tooth = abs(math.sin(math.pi * u * teeth)) ** 0.6
        tall = (0.06 + 0.04 * math.sin(math.pi * min(u * 1.2, 1.0))) * (0.45 + 0.55 * tooth) + 0.03
        if u in (0.0, 1.0):
            tall = 0.035
        thick = 0.038 * (0.5 + 0.5 * math.sin(math.pi * (0.1 + 0.8 * u)))
        cols.append([bm.verts.new(root + out * tall * h + Vector((x * thick, 0, 0)))
                     for h, x in ((0, -1), (0.55, -0.85), (0.88, -0.45), (1, 0), (0.88, 0.45), (0.55, 0.85), (0, 1))])
    faces = [bm.faces.new(cols[0]), bm.faces.new(cols[-1][::-1])]
    faces += [bm.faces.new((a[j], b[j], b[j + 1], a[j + 1])) for a, b in zip(cols, cols[1:]) for j in range(6)]
    for f in faces:
        f.material_index = COMB
        f.smooth = True
    skin(bm, [v for c in cols for v in c], {"head": 1.0})


def beak(bm):
    """Hooked upper half over a shorter lower one, the mouth a dark line between them."""
    def half(rings):
        return Loft([((0, y, z), (0, 0.25 * h, h), (w, 0, 0)) for y, z, w, h in rings])
    loft(bm, half([(0.54, 1.545, 0.075, 0.058), (0.60, 1.542, 0.066, 0.052), (0.66, 1.529, 0.048, 0.042),
                   (0.71, 1.505, 0.028, 0.030), (0.74, 1.476, 0.008, 0.012)]), [i / 2 for i in range(9)], 10, {"head": 1.0}, BEAK)
    loft(bm, half([(0.54, 1.486, 0.058, 0.030), (0.62, 1.482, 0.046, 0.024), (0.68, 1.476, 0.022, 0.012)]),
         [0, 1, 2], 10, {"head": 1.0}, BEAK)
    loft(bm, half([(0.54, 1.508, 0.062, 0.018), (0.62, 1.502, 0.051, 0.015), (0.685, 1.490, 0.024, 0.008)]),
         [0, 1, 2], 10, {"head": 1.0}, EYE)
    for s, _ in SIDES:
        blob(bm, (0.046 * s, 0.63, 1.563), (0.010, 0.017, 0.008), "head", EYE, 6, 4)


def face(bm, s):
    """Red skin round an orange eye, an ear lobe behind it, a wattle under the beak."""
    t, a = 15.0, s * 1.42
    n = BODY.normal(t, a)
    at, out = BODY.at(t, a), facing(n, Vector((0, 1, 0)))
    blob(bm, at - n * 0.008, (0.080, 0.080, 0.016), "head", COMB, 14, 6, out)
    eye = blob(bm, at - n * 0.001, (0.058, 0.060, 0.032), "head", EYE, 14, 10, out)
    for f in faces_of(eye):  # rings from the pole outwards: pupil, then iris
        far = ((f.calc_center_median() - at) @ out).xy.length
        if far > 0.043:
            f.material_index = BEAK
    blob(bm, at + n * 0.026 + Vector((0, 0.012, 0.020)), (0.014, 0.014, 0.009), "head", FEATHER, 8, 4, out)
    lobe = BODY.at(13.3, s * 1.8)
    blob(bm, lobe + BODY.normal(13.3, s * 1.8) * 0.012, (0.020, 0.030, 0.042), "head", COMB, 10, 6)
    wattle = Loft([((0.050 * s, 0.560, 1.47), (0, 0.018, 0), (0.014, 0, 0)), ((0.056 * s, 0.570, 1.42), (0, 0.040, 0), (0.021, 0, 0)),
                   ((0.060 * s, 0.575, 1.355), (0, 0.056, 0), (0.025, 0, 0)), ((0.060 * s, 0.575, 1.30), (0, 0.044, 0), (0.021, 0, 0)),
                   ((0.058 * s, 0.573, 1.268), (0, 0.012, 0), (0.008, 0, 0))])
    loft(bm, wattle, [i / 2 for i in range(9)], 10, {"head": 1.0}, COMB)


def wing(bm, plumes, s, n):
    """The arm, eleven flight feathers fanned out from its trailing edge, and three rows of coverts on each face
    (folded, the underside is the one that shows). The hand bone takes what grows past the wrist."""
    z = SHOULDER[2]
    arm = Loft([((x * s, y, z), (0, c, 0), (0, 0, h)) for x, y, c, h in (
        (0.27, 0.12, 0.10, 0.050), (0.40, 0.17, 0.10, 0.046), (0.56, 0.19, 0.085, 0.038), (0.72, 0.18, 0.070, 0.030),
        (0.86, 0.13, 0.055, 0.022), (0.98, 0.06, 0.035, 0.013))])

    def hold(x):
        h = smoothstep(WRIST[0] - 0.09, WRIST[0] + 0.09, abs(x))
        return {f"wing_{n}": 1 - h, f"hand_{n}": h}
    loft(bm, arm, [i / 2 for i in range(11)], 10, lambda t: hold(arm.ring(t)[0].x), WING, lambda t: 1)

    def row(count, first, last, back, length, half, height, tip, face_, angles, bend=0.0, rows=FULL, dim=0.3):
        for i in range(count):
            u = i / (count - 1)
            t = first + (last - first) * u
            c, chord, thick = arm.ring(t)
            a = (angles[0] + (angles[1] - angles[0]) * u ** 1.15) * D
            root = c + chord * back + Vector((0, 0, face_ * (thick.z * height + 0.0015 * i)))
            d = Vector((math.sin(a) * s, -math.cos(a), face_ * (tip - thick.z * height) / length[0]))
            up = Vector((0.12 * s, 0, face_)) if face_ > 0 else Vector((-0.12 * s, 0, face_))
            plumes.quill(root, d, up, length[0] + (length[1] - length[0]) * u + length[2] * math.sin(math.pi * u), half,
                         hold(root.x), WING, rows, bend * face_, dim)
    row(11, 0.45, 4.7, -0.55, (0.40, 0.37, 0.10), 0.068, 0.0, 0.0, 1, (30, 72))
    for f in (1, -1):
        row(10, 0.35, 4.6, -0.55, (0.24, 0.20, 0.05), 0.062, 0.35, 0.014, f, (32, 70))
        row(9, 0.3, 4.5, -0.1, (0.17, 0.13, 0.03), 0.056, 0.85, 0.026, f, (34, 68), rows=SMALL)
        row(8, 0.25, 4.3, 0.62, (0.13, 0.10, 0.02), 0.052, 0.80, 0.038, f, (36, 66), rows=SMALL)


def tail(plumes):
    """A fan of nine long feathers with two rows of coverts on each face, hiding where the body's feathers meet."""
    def fan(count, spread_, rise, root, length, half, bend, mat=WING, side=1):
        for i in range(count):
            u = 2 * i / (count - 1) - 1  # -1 .. 1, left to right
            a = u * spread_ * D
            e = (rise - 24 * abs(u) ** 1.5) * D
            d = Vector((math.sin(a) * math.cos(e) * 1.1, -math.cos(a) * math.cos(e), math.sin(e)))
            up = Vector((1.3 * u, 0.7, 0.5)) * side
            r = Vector(root) + Vector((0.07 * u, 0, -0.03 * abs(u) + 0.003 * (i % 2)))
            plumes.quill(r, d, up, length * (1 - 0.16 * u * u), half, {"tail": 1.0}, mat, bend=bend * side)
    fan(9, 62, 62, (0, -0.44, 1.06), 0.56, 0.078, -0.05)
    fan(8, 58, 56, (0, -0.42, 1.10), 0.33, 0.070, -0.04)
    fan(7, 56, 48, (0, -0.38, 1.13), 0.23, 0.066, -0.05)
    fan(8, 66, 54, (0, -0.59, 1.05), 0.32, 0.074, 0.0, FEATHER, -1)
    fan(7, 74, 62, (0, -0.63, 0.97), 0.23, 0.074, 0.02, FEATHER, -1)


def leg_mesh(bm, plumes, s, n):
    """Feathered thigh, scaly shank, three toes and the hind one, each with its claw."""
    h, k = xs(HIP, s), xs(KNEE, s)
    thigh = Loft([(k + Vector((0, -0.03, -0.05)), (0, 0.045, 0), (0.045, 0, 0)), (k + Vector((0, -0.025, 0.01)), (0, 0.085, 0), (0.078, 0, 0)),
                  (k + Vector((0, -0.03, 0.09)), (0, 0.13, 0), (0.112, 0, 0)), (h + Vector((0.01 * s, 0.03, -0.17)), (0, 0.165, 0), (0.13, 0, 0)),
                  (h + Vector((0, 0.02, -0.04)), (0, 0.16, 0), (0.12, 0, 0)), (h + Vector((-0.02 * s, 0, 0.08)), (0, 0.10, 0), (0.08, 0, 0))])
    hold = {f"thigh_{n}": 1.0}
    loft(bm, thigh, [i / 2 for i in range(11)], 12, hold, FEATHER, lambda t: 1)
    plumes.cover(thigh, 8, 4.4, 0.0, 0.095, 0.17, lambda t: hold, FEATHER, lift=0.025, rows=SMALL)
    a = xs(ANKLE, s)
    piped(bm, *scaly(k + Vector((0, 0, 0.04)), a, 0.042, 0.038, 14), 8, f"shin_{n}", BEAK, plumes.dim)
    blob(bm, a, (0.046, 0.048, 0.044), f"foot_{n}", BEAK, 8, 6)
    for yaw, length, r in ((-0.48, 0.19, 0.030), (0.0, 0.225, 0.032), (0.48, 0.19, 0.030), (math.pi, 0.085, 0.027)):
        d = Vector((math.sin(yaw) * s, math.cos(yaw), 0))
        mid, end = a + d * length * 0.5 + Vector((0, 0, -0.030)), a + d * length + Vector((0, 0, -0.049))
        p0, r0 = scaly(a, mid, r, r * 0.92, 4)
        p1, r1 = scaly(mid, end, r * 0.92, r * 0.72, 4)
        piped(bm, p0 + p1[1:], r0 + r1[1:], 7, f"foot_{n}", BEAK, plumes.dim)
        piped(bm, [end - d * 0.012, end + d * 0.022 + Vector((0, 0, 0.004)), end + d * 0.050 + Vector((0, 0, -0.014))],
              [0.017, 0.013, 0.002], 6, f"foot_{n}", EYE)


def build_mesh():
    bm = bmesh.new()
    bm.verts.layers.deform.verify()  # before any vertex: adding a layer invalidates them
    uv = bm.loops.layers.uv.new("UVMap")
    plumes = Plumage(bm)
    # Texture on the skin: three repeats round the body, two round the neck, the change under the feathers.
    loft(bm, BODY, [i / 2 for i in range(2 * BODY.last + 1)], 20, body_weights, FEATHER, lambda t: 3 if t < 9 else 2)
    comb(bm)
    beak(bm)
    for s, n in SIDES:
        face(bm, s)
        leg_mesh(bm, plumes, s, n)
        wing(bm, plumes, s, n)
    plumes.cover(BODY, 18, 9.3, 0.6, 0.125, 0.23, body_weights, FEATHER)
    plumes.cover(BODY, 12, 13.2, 8.4, 0.105, 0.21, body_weights, FEATHER, lift=0.035, shift=0.5)
    tail(plumes)
    bmesh.ops.recalc_face_normals(bm, faces=[f for f in bm.faces if f not in plumes.faces])
    # Same triangulate-and-sort as make_trees.build, so the file comes out byte-identical.
    bmesh.ops.triangulate(bm, faces=bm.faces, quad_method="FIXED", ngon_method="EAR_CLIP")
    rank = {f: i for i, f in enumerate(sorted(
        bm.faces, key=lambda f: (f.material_index, *(round(c, 5) for v in f.verts for c in v.co))))}
    bm.faces.sort(key=rank.__getitem__)
    bake_shade(bm, 0.25, strength=0.45, base=0.85)
    col = bm.loops.layers.float_color["Col"]
    paint = [[int(PALETTE[c][i:i + 2], 16) / 255 for i in (1, 3, 5)] for c in ("feather", "cream", "comb", "beak", "ink")]
    for f in bm.faces:
        for loop in f.loops:
            shade = loop[col][0] * (1 - loop.vert[plumes.dim])
            loop[col] = (*(shade * c for c in paint[f.material_index]), 1.0)
            if f.material_index in (COMB, BEAK, EYE):
                loop[uv].uv = (BARE[0] * REPEAT, 1 - BARE[1] * REPEAT)  # glTF's V runs down from 1
        f.material_index = 0
    mesh = bpy.data.meshes.new("hen")
    bm.to_mesh(mesh)
    print(f"hen: {len(bm.faces)} triangles, {plumes.count} feathers, {len(BONES)} bones, "
          f"{min(v.co.z for v in bm.verts):.3f} to {max(v.co.z for v in bm.verts):.2f} m, "
          f"beak tip y {max(v.co.y for v in bm.verts):.2f}")
    bm.free()
    mat = bpy.data.materials.new("hen")
    bsdf = mat.node_tree.nodes["Principled BSDF"]
    bsdf.inputs["Base Color"].default_value = (1, 1, 1, 1)
    bsdf.inputs["Roughness"].default_value = 0.9
    mesh.materials.append(mat)
    return mesh


# --- Poses --------------------------------------------------------------------------------------
# A pose is {bone: rotation} (3x3, about the bone's head, in armature axes as if its parent were at
# rest) plus the body's translation; keys() converts to Blender's bone-local quaternions.

def rx(a):
    return Matrix.Rotation(a, 3, "X")  # + = front up


def ry(a):
    return Matrix.Rotation(a, 3, "Y")  # + = right side down


def rz(a):
    return Matrix.Rotation(a, 3, "Z")  # + = turn left


def fold(s):
    """Wing folded against the body's side: rolled so the leading edge is on top and the trailing edge
    flares out over the body, swung back, tip a little down."""
    return rx(12 * D) @ rz(-s * 90 * D) @ rx(106 * D)


def spread(s, elev, sweep=0.0):
    """Wing out to the side, raised `elev` above flat, swept back `sweep`."""
    return rz(-s * sweep) @ ry(-s * elev)


def mix(a, b, t):
    return a.to_quaternion().slerp(b.to_quaternion(), t).to_matrix()


def ang(v):
    return math.atan2(v.z, v.y)


def leg(pose, s, n, body_r, body_t, foot_y, lift, toe):
    """Two-bone IK in the side plane: ankle to (foot_y, ANKLE z + lift) from the posed hip, knee forward,
    foot pitched `toe` (0 = flat on the ground)."""
    hip, knee, ankle = Vector(HIP), Vector(KNEE), Vector(ANKLE)
    l1, l2 = (knee - hip).length, (ankle - knee).length
    h = PIVOT + body_t + body_r @ (hip - PIVOT)
    t = Vector((0, foot_y, ANKLE[2] + lift))
    v = t - h
    v.x = 0
    dist = min(max(v.length, abs(l1 - l2) + 1e-4), l1 + l2 - 1e-4)
    a1 = ang(v) + math.acos((l1 * l1 + dist * dist - l2 * l2) / (2 * l1 * dist))
    k = h + Vector((0, math.cos(a1), math.sin(a1))) * l1
    th = a1 - ang(knee - hip)
    sh = ang(t - k) - ang(ankle - knee)
    pose[f"thigh_{n}"] = body_r.inverted() @ rx(th)
    pose[f"shin_{n}"] = rx(sh - th)
    pose[f"foot_{n}"] = rx(toe - sh)


def gait(pose, p, body_r, body_t, stride, duty, height):
    """Feet planted for `duty` of the cycle, sliding back `stride` m at the body's speed, then swung forward."""
    for s, n in SIDES:
        ph = (p + (0.0 if s > 0 else 0.5)) % 1.0
        if ph < duty:
            y, lift, toe = stride * (0.5 - ph / duty), 0.0, 0.0
        else:
            u = (ph - duty) / (1 - duty)
            y = stride * (0.5 * (1 - math.cos(math.pi * u)) - 0.5)
            lift, toe = height * math.sin(math.pi * u), -0.7 * math.sin(math.pi * u)
        leg(pose, s, n, body_r, body_t, ANKLE[1] + 0.02 + y, lift, toe)


def body(pose, pitch=0.0, roll=0.0, yaw=0.0, z=0.0):
    r = rz(yaw) @ ry(roll) @ rx(pitch)
    pose["body"] = r
    return r, Vector((0, 0, z))


def idle(p):
    pose = {}
    w = 2 * math.pi * p
    r, t = body(pose, pitch=1.5 * D * math.sin(2 * w), z=-0.008 + 0.008 * math.cos(2 * w))
    look = math.tanh(5 * math.sin(w)) / math.tanh(5)  # snaps left, holds, snaps right
    pose["neck"] = rx(4 * D * math.sin(2 * w + 1)) @ rz(10 * D * look)
    pose["head"] = rz(18 * D * look) @ ry(-10 * D * math.tanh(5 * math.sin(w + 0.4)) / math.tanh(5))
    pose["tail"] = rz(5 * D * math.sin(w))
    for s, n in SIDES:
        pose[f"wing_{n}"] = ry(-s * 2 * D * (1 + math.sin(2 * w))) @ fold(s)
        leg(pose, s, n, r, t, ANKLE[1] + 0.02 * s, 0.0, 0.0)
    return pose, t


def walk(p):
    pose = {}
    w = 2 * math.pi * p
    r, t = body(pose, pitch=-8 * D + 2 * D * math.cos(2 * w), roll=4 * D * math.sin(w),
                z=-0.03 + 0.025 * math.cos(2 * w))
    pose["neck"] = rx(-8 * D + 6 * D * math.sin(2 * w + 1))
    pose["head"] = rx(8 * D - 5 * D * math.sin(2 * w + 1))
    pose["tail"] = rz(6 * D * math.sin(w)) @ rx(4 * D * math.cos(2 * w))
    for s, n in SIDES:
        pose[f"wing_{n}"] = ry(-s * 4 * D * (1 + math.sin(2 * w))) @ fold(s)
    gait(pose, p, r, t, 0.6, 0.5, 0.10)
    return pose, t


def run(p):
    pose = {}
    w = 2 * math.pi * p
    r, t = body(pose, pitch=-22 * D, roll=3 * D * math.sin(w), z=-0.10 + 0.04 * math.cos(2 * w))
    pose["neck"] = rx(-28 * D + 4 * D * math.sin(2 * w))
    pose["head"] = rx(30 * D - 4 * D * math.sin(2 * w))
    pose["tail"] = rx(12 * D) @ rz(5 * D * math.sin(w))
    for s, n in SIDES:
        pose[f"wing_{n}"] = ry(-s * 12 * D * math.sin(2 * w)) @ mix(fold(s), spread(s, 10 * D, 30 * D), 0.4)
    gait(pose, p, r, t, 0.8, 0.3, 0.18)
    return pose, t


def flap(p):
    pose = {}
    w = 4 * math.pi * p  # two beats
    body(pose, pitch=25 * D + 4 * D * math.cos(w), z=-0.04 * math.cos(w))  # rises on the downstroke
    pose["neck"] = rx(-18 * D)
    pose["head"] = rx(-8 * D)
    pose["tail"] = rx(-15 * D + 6 * D * math.cos(w))
    up = max(0.0, -math.sin(w))  # upstroke: sweep the wing back and fold the hand
    for s, n in SIDES:
        pose[f"wing_{n}"] = spread(s, 20 * D + 60 * D * math.cos(w), 20 * D * up)
        pose[f"hand_{n}"] = spread(s, 25 * D * math.cos(w - 0.9), 35 * D * max(0.0, -math.sin(w - 0.5)))
        pose[f"thigh_{n}"] = rx(-45 * D + 8 * D * math.sin(w + s))
        pose[f"shin_{n}"] = rx(-20 * D)
        pose[f"foot_{n}"] = rx(-40 * D)
    return pose, Vector((0, 0, -0.04 * math.cos(w)))


def glide(p):
    pose = {}
    w = 2 * math.pi * p
    _, t = body(pose, pitch=4 * D + 1.5 * D * math.sin(w), roll=4 * D * math.sin(w), z=0.02 * math.sin(w))
    pose["neck"] = rx(-6 * D)
    pose["head"] = rx(-2 * D + 2 * D * math.sin(2 * w)) @ ry(-3 * D * math.sin(w))
    pose["tail"] = rx(-5 * D) @ rz(4 * D * math.sin(w + 1))
    for s, n in SIDES:
        pose[f"wing_{n}"] = spread(s, 8 * D + 2 * D * math.sin(2 * w + s))
        pose[f"hand_{n}"] = spread(s, 5 * D + 4 * D * math.sin(2 * w - 0.8)) @ rx(3 * D * math.sin(3 * w + s))
        pose[f"thigh_{n}"] = rx(-70 * D)
        pose[f"shin_{n}"] = rx(-50 * D)
        pose[f"foot_{n}"] = rx(-30 * D)
    return pose, t


def swim(p):
    """Floating like a duck: player.gd keeps the body centre FLOAT_DEPTH under the surface, i.e. the water
    at z ≈ 1.3 here, so the body rides 0.32 m up to sit in it to mid-height; legs paddle underneath."""
    pose = {}
    w = 2 * math.pi * p
    r, t = body(pose, pitch=5 * D + 1.5 * D * math.sin(2 * w), roll=3 * D * math.sin(w),
                z=0.32 + 0.015 * math.sin(2 * w))
    pose["neck"] = rx(-4 * D + 3 * D * math.sin(2 * w + 1))
    pose["head"] = rx(4 * D - 3 * D * math.sin(2 * w + 1)) @ rz(12 * D * math.sin(w * 0.5 + 0.3))
    pose["tail"] = rx(-15 * D) @ rz(8 * D * math.sin(w + 0.5))
    for s, n in SIDES:
        k = w + (0.0 if s > 0 else math.pi)  # alternate strokes
        pose[f"wing_{n}"] = ry(-s * 6 * D) @ fold(s)
        pose[f"thigh_{n}"] = r.inverted() @ rx(-25 * D + 30 * D * math.sin(k))
        pose[f"shin_{n}"] = rx(-35 * D + 25 * D * math.cos(k))
        pose[f"foot_{n}"] = rx(-10 * D - 35 * D * math.cos(k))  # paddle open on the back stroke
    return pose, t


ANIMS = [("idle", 150, idle), ("walk", 9, walk), ("run", 8, run), ("flap", 30, flap), ("glide", 120, glide),
         ("swim", 72, swim)]


# --- Rig, keys, export --------------------------------------------------------------------------

def rig():
    arm = bpy.data.objects.new("hen_rig", bpy.data.armatures.new("hen_rig"))
    bpy.context.scene.collection.objects.link(arm)
    bpy.context.view_layer.objects.active = arm
    bpy.ops.object.mode_set(mode="EDIT")
    for name, head, tail, parent in BONES:
        eb = arm.data.edit_bones.new(name)
        eb.head, eb.tail, eb.roll = Vector(head), Vector(tail), 0.0
        if parent:
            eb.parent = arm.data.edit_bones[parent]
    bpy.ops.object.mode_set(mode="OBJECT")
    return arm


def keys(arm, name, frames, fn):
    """One action, keyed on every frame from 0 to `frames` (the same pose: a seamless loop)."""
    arm.animation_data_create()
    arm.animation_data.action = bpy.data.actions.new(name + "-loop")  # Godot strips "-loop" and loops it
    rest = {b.name: b.matrix_local.to_3x3() for b in arm.data.bones}
    prev = {}
    for f in range(frames + 1):
        pose, t = fn(f / frames)
        for b in arm.pose.bones:
            r = rest[b.name]
            q = (r.inverted() @ pose.get(b.name, Matrix.Identity(3)) @ r).to_quaternion()
            if b.name in prev and prev[b.name].dot(q) < 0:
                q.negate()  # no flips between keys
            prev[b.name] = q
            b.rotation_quaternion = q
            b.keyframe_insert("rotation_quaternion", frame=f)
        b = arm.pose.bones["body"]
        b.location = rest["body"].inverted() @ t
        b.keyframe_insert("location", frame=f)
    arm.animation_data.action.use_fake_user = True


bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.context.scene.render.fps = FPS
os.makedirs(OUT, exist_ok=True)
arm = rig()
obj = bpy.data.objects.new("hen", build_mesh())
bpy.context.scene.collection.objects.link(obj)
for name, *_ in BONES:  # GROUP order
    obj.vertex_groups.new(name=name)
obj.parent = arm
obj.modifiers.new("rig", "ARMATURE").object = arm
for anim in ANIMS:
    keys(arm, *anim)
arm.animation_data.action = None
for b in arm.pose.bones:  # export the rest pose as the bind pose
    b.rotation_quaternion = (1, 0, 0, 0)
    b.location = (0, 0, 0)
bpy.ops.object.select_all(action="DESELECT")
arm.select_set(True)
obj.select_set(True)
bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, "hen.glb"), export_format="GLB", use_selection=True,
                          export_yup=True, export_vertex_color="NAME", export_vertex_color_name="Col",
                          export_all_vertex_colors=False, export_animation_mode="ACTIONS")
