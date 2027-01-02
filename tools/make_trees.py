"""Generate low-poly tree models (3 variants each of conifer, oak, birch) as .glb files for Godot.

Run:  /Applications/Blender.app/Contents/MacOS/Blender --background --python tools/make_trees.py
Then: godot --headless --path . --import

Writes assets/trees/<species>_<n><level>.glb, a LEVELS suffix per choice of the "Branches des arbres"
graphics option (none for the normal one): same skeleton, one forking less or more; then a FAR suffix per model of the
distant forests, which world.gd merges into one mesh per zone (far_tree). Each model is one mesh with two materials (bark, leaves),
trunk base at the origin, Y up after export, soft occlusion and a base-to-top gradient baked as
vertex colour (bake_shade, also used by the other make_*.py). Seeded, so re-running gives the same models.
The branches are fractals: one rule (branch) applied to its own shoots, down to the twigs that bear the
leaves. Variants differ by the numbers of that rule (shoots, angle, size ratio, droop), not just by seed.
"""
import json
import math
import os
import random

import bmesh
import bpy
from mathutils import Euler, Matrix, Quaternion, Vector, noise
from mathutils.bvhtree import BVHTree

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "assets", "trees")
BARK, LEAVES = 0, 1
with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "assets", "palette.json")) as f:
    PALETTE = json.load(f)["colours"]


def linear(colour):
    """Blender/glTF colours are linear; the game's palette (assets/palette.json) is sRGB hex, by name."""
    srgb = (int(PALETTE[colour][i:i + 2], 16) / 255 for i in (1, 3, 5))
    return tuple(c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in srgb)


def material(name, colour):
    m = bpy.data.materials.new(name)
    bsdf = m.node_tree.nodes["Principled BSDF"]
    bsdf.inputs["Base Color"].default_value = (*linear(colour), 1.0)
    bsdf.inputs["Roughness"].default_value = 0.9
    return m


def tube(bm, path, radii, sides, bumpy=0.15, seed=0.0):
    """Closed-top tube along `path`; radius wobbles with noise so trunks look irregular."""
    d = (path[1] - path[0]).normalized()
    a = d.orthogonal().normalized()
    rings = []
    for i, p in enumerate(path):
        d = (path[min(i + 1, len(path) - 1)] - path[max(i - 1, 0)]).normalized()
        a = (a - d * a.dot(d)).normalized()  # parallel transport: no twist between rings
        b = d.cross(a)
        ring = []
        for s in range(sides):
            ang = 2 * math.pi * s / sides
            r = radii[i] * (1 + bumpy * noise.noise(p * 2.5 + Vector((s * 1.7, seed, 0))))
            ring.append(bm.verts.new(p + (a * math.cos(ang) + b * math.sin(ang)) * r))
        rings.append(ring)
    faces = []
    for r0, r1 in zip(rings, rings[1:]):
        for s in range(sides):
            faces.append(bm.faces.new((r0[s], r0[(s + 1) % sides], r1[(s + 1) % sides], r1[s])))
    faces.append(bm.faces.new(rings[-1]))
    for f in faces:
        f.material_index = BARK
        f.smooth = True


def wander_path(start, direction, length, segments, wobble, rng):
    """Points from `start` along `direction`, each step nudged sideways: a crooked branch."""
    pts = [start.copy()]
    step = length / segments
    d = direction.normalized()
    for _ in range(segments):
        d = (d + Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-0.3, 0.6))) * wobble).normalized()
        pts.append(pts[-1] + d * step)
    return pts


def clump(bm, centre, radius, squash, rng, segs=7):
    """Lumpy foliage blob: coarse UV sphere (segs*6 triangles) with jittered vertices, flat shaded."""
    m = Matrix.Translation(centre) @ Matrix.Rotation(rng.uniform(0, math.tau), 4, "Z") @ Matrix.Diagonal((1, 1, squash, 1))
    res = bmesh.ops.create_uvsphere(bm, u_segments=segs, v_segments=4, radius=radius, matrix=m)
    for v in res["verts"]:
        v.co += (v.co - centre).normalized() * radius * rng.uniform(-0.18, 0.18)
    for f in {f for v in res["verts"] for f in v.link_faces}:
        f.material_index = LEAVES


GOLDEN = math.pi * (3 - math.sqrt(5))
# Fixed cosine-weighted directions around +Z (Fibonacci spiral): the same rays on every run.
RAYS = [Vector((math.sqrt((i + 0.5) / 32) * math.cos(i * GOLDEN), math.sqrt((i + 0.5) / 32) * math.sin(i * GOLDEN),
                math.sqrt(1 - (i + 0.5) / 32))) for i in range(32)]


def bake_shade(bm, reach, strength=0.45, base=0.8):
    """Soft painted shading baked as a grey vertex colour "Col" (per face corner), which world.gd
    multiplies with the palette colour (and with a tree's instance colour on the leaves): ambient
    occlusion from RAYS cast within `reach` m against the model and the ground (z = 0), nearer hits
    darker, times a height gradient from `base` at the foot to 1 at the top. A fully enclosed corner
    ends at 1 - strength. Stored as sRGB (world.gd sets vertex_color_is_srgb, so both renderers apply
    the same multiplier). Flat faces use their face normal, smooth ones their vertex normal."""
    bm.normal_update()
    bm.verts.index_update()
    tree = BVHTree.FromBMesh(bm)
    top = max(v.co.z for v in bm.verts) or 1.0
    layer = bm.loops.layers.float_color.new("Col")
    memo = {}
    for f in bm.faces:
        for loop in f.loops:
            n = loop.vert.normal if f.smooth else f.normal
            key = (loop.vert.index, round(n.x, 4), round(n.y, 4), round(n.z, 4))
            if key not in memo:
                p = loop.vert.co + n * 0.02
                t = n.orthogonal().normalized()
                b = n.cross(t)
                occ = 0.0
                for r in RAYS:
                    d = t * r.x + b * r.y + n * r.z
                    _, hit_n, _, dist = tree.ray_cast(p, d, reach)
                    if dist is not None and hit_n.dot(d) > 0:
                        dist = None  # a back face: the corner is buried in another part (a beam on a wall)
                    if d.z < 0 and p.z > 0 and p.z / -d.z < (dist or reach):
                        dist = p.z / -d.z  # the ground
                    if dist is not None:
                        occ += 1 - dist / reach
                memo[key] = (1 - strength * occ / len(RAYS)) * (base + (1 - base) * min(max(p.z / top, 0), 1) ** 0.6)
            loop[layer] = (memo[key],) * 3 + (1.0,)


def export(obj, path):
    """Selected object as .glb with its baked shading (bake_shade) as COLOR_0."""
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True, export_yup=True,
                              export_vertex_color="NAME", export_vertex_color_name="Col", export_all_vertex_colors=False)


def lerp_radii(r0, r1, n):
    return [r0 + (r1 - r0) * i / (n - 1) for i in range(n)]


def branch(bm, rng, p, start, direction, length, radius, depth=0, seed=1):
    """One branch, then the same rule again on each of its shoots: a fractal. Every shoot is a copy of
    the whole at `ratio` its size, turned away from its parent by `angle`, until p["shoots"] (how many
    per branch, at each depth) runs out. `thin` sets their radius; on an oak, the shoots of a fork have
    together about the section of the limb that bears them (Leonardo's rule). Returns [(depth, path)] of
    all of them.

    bare: share of the branch without shoots. taper: how much shorter the last shoots are than the first.
    crowd: < 1 packs the shoots towards the tip. lead: how much of `angle` the last shoot takes (near 0: it
    carries the branch on). lift: pull towards the sky (< 0: drooping). flat: shoots left and right in one
    plane, as on a fir bough."""
    last = depth == len(p["shoots"])
    sides, segs = p["tube"][depth]
    path = wander_path(start, direction, length, segs, p["wobble"], rng)
    end = radius * (0.35 if last or p["taper"] else 0.7)  # a leader thins out, a forking limb stays stout
    if sides:  # 0: a twig hidden in its needles
        tube(bm, path, lerp_radii(radius, end, segs + 1), sides, bumpy=0.15 if depth == 0 else 0.0, seed=seed)
    out = [(depth, path)]
    if last:
        return out
    n = p["shoots"][depth]
    turn = rng.uniform(0, math.tau)
    for i in range(n):
        t = (i / max(n - 1, 1)) ** p["crowd"]
        at = (p["bare"][depth] + (1 - p["bare"][depth]) * t) * segs
        k = min(int(at), segs - 1)
        axis = (path[k + 1] - path[k]).normalized()
        if p["flat"] and depth > 0:
            side = Vector((0, 0, 1)).cross(axis).normalized() * (1 if i % 2 else -1)
        else:
            side = axis.orthogonal().normalized()
            side.rotate(Quaternion(axis, turn + i * GOLDEN + rng.uniform(-0.25, 0.25)))
        angle = p["angle"][depth] * rng.uniform(0.85, 1.15) * (p["lead"] if i == n - 1 else 1)
        d = axis * math.cos(angle) + side * math.sin(angle) + Vector((0, 0, p["lift"]))
        size = p["ratio"][depth] * (1 - p["taper"] * t) * rng.uniform(0.88, 1.12)
        own = random.Random(rng.getrandbits(32))  # so a shoot's own shoots, at another level, don't move its neighbours
        r = max((radius + (end - radius) * at / segs) * p["thin"], 0.014)
        out += branch(bm, own, p, path[k].lerp(path[k + 1], at - k), d, length * size, r, depth + 1, seed * 7 + i)
    return out


def leaf_ball(bm, centre, radius, squash, rng):
    """The foliage of one shoot: a jittered icosahedron (20 triangles), turned any way up."""
    turn = Euler([rng.uniform(0, math.tau) for _ in range(3)]).to_matrix().to_4x4()
    res = bmesh.ops.create_icosphere(bm, subdivisions=1, radius=radius,
                                     matrix=Matrix.Translation(centre) @ Matrix.Diagonal((1, 1, squash, 1)) @ turn)
    for v in res["verts"]:
        v.co += (v.co - centre) * rng.uniform(-0.15, 0.15)
    for f in {f for v in res["verts"] for f in v.link_faces}:
        f.material_index = LEAVES


def broadleaf(bm, rng, p):
    """Oak and birch: a small ball of leaves at the tip of every last shoot. Returns branch's paths."""
    out = []
    for i, (lean, height) in enumerate(p["stems"]):
        paths = branch(bm, rng, p, Vector((0, 0, 0)), Vector(lean), height, p["r"], seed=1 + i)
        out += paths
        for depth, path in paths:
            if depth == len(p["shoots"]) or depth == 0 and p["taper"]:  # the leader ends in leaves too
                leaf_ball(bm, path[-1], rng.uniform(*p["leaf"]), p["squash"], rng)
    return out


def needles(bm, path, width, sag):
    """A spray of needles over a twig: a flat four-sided blade, ridged along the twig, its edges hanging."""
    base, tip = path[0], path[-1] + (path[-1] - path[-2]) * 0.4
    mid = base.lerp(tip, 0.4)
    side = Vector((0, 0, 1)).cross(tip - base).normalized() * width
    a, b, left, right = (bm.verts.new(v) for v in (
        base + Vector((0, 0, 0.05)), tip, mid + side - Vector((0, 0, sag)), mid - side - Vector((0, 0, sag))))
    for f in ((a, left, b), (a, b, right), (a, right, left), (left, right, b)):
        bm.faces.new(f).material_index = LEAVES


def conifer(bm, rng, p):
    """Straight trunk, boughs shorter and shorter towards the top, each a flat copy of the tree. Returns
    branch's paths."""
    paths = branch(bm, rng, p, Vector((0, 0, 0)), Vector((p["lean"], 0, 1)), p["height"], p["r"])
    for depth, path in paths:
        reach = (path[-1] - path[0]).length
        if depth > 0:
            needles(bm, path, reach * p["blade"][depth - 1], reach * p["sag"])
        else:  # the top shoot
            top = path[-1]
            for i in range(3):
                a = math.tau * i / 3
                needles(bm, [top - Vector((0, 0, 0.35)), top + Vector((math.cos(a) * 0.02, math.sin(a) * 0.02, 0.35))], 0.2, 0.25)
    return paths


def far_tree(fn, balls, tiers):
    """Builder of the distant version of the trees `fn` makes: about a hundred triangles or less, with the
    outline of the full tree, which is built aside from the same numbers and measured. Its leaves become
    `balls` lumps per stem (oak, birch) or `tiers` stacked cones (conifer); its first two orders of
    branches stay, as single triangles past the first: bare in winter, they are all there is to see."""
    def make(bm, rng, p):
        full = bmesh.new()
        paths = fn(full, rng, p)
        needle_tips = [v.co.copy() for v in full.verts if v.link_faces and v.link_faces[0].material_index == LEAVES]
        full.free()
        rng = random.Random(len(paths))
        stems = []
        for depth, path in paths:
            if depth == 0:
                stems.append((path, []))
            stems[-1][1].append((depth, path))
        for trunk, own in stems:
            ends = [trunk[0], trunk[len(trunk) // 2], trunk[-1]] if balls > 1 else [trunk[0], trunk[-1]]
            thin = 0.35 if p["taper"] else 0.7
            tube(bm, ends, lerp_radii(p["r"], p["r"] * thin, len(ends)), 4 if balls > 1 else 3, bumpy=0.0)
            if "leaf" not in p:
                continue
            for depth, path in own:
                if depth == 1 or depth == 2 and balls > 1:
                    limb(bm, path, p["r"] * (0.55 if p["taper"] == 0 else 0.3) * (0.5 if depth == 2 else 1))
            tips = [path[-1] for depth, path in own if depth == len(p["shoots"]) or depth == 0 and p["taper"]]
            if p["taper"]:  # shoots all along the stem: from the bottom to the top
                tips.sort(key=lambda v: v.z)
            for i in range(balls):
                group = tips[i * len(tips) // balls:(i + 1) * len(tips) // balls]
                lump(bm, group, sum(p["leaf"]) / 2, p["squash"], rng)
        if "leaf" not in p:
            skirts(bm, needle_tips, stems[0][0], tiers, rng)
        for f in bm.faces:
            f.smooth = True  # shared vertices: a third of the weight; world.gd's shader facets them again
    return make


def limb(bm, path, r):
    """A branch as one upright triangle."""
    f = bm.faces.new([bm.verts.new(v) for v in (path[0] + Vector((0, 0, r)), path[0] - Vector((0, 0, r)), path[-1])])
    f.material_index = BARK


def lump(bm, tips, leaf, squash, rng):
    """One jittered icosahedron round the leaf balls (`leaf` m in radius) at `tips`."""
    lo, hi = (Vector(f(t[k] for t in tips) for k in range(3)) for f in (min, max))
    half = (hi - lo) / 2 * 0.9 + Vector((leaf, leaf, leaf * squash))
    centre = (lo + hi) / 2
    res = bmesh.ops.create_icosphere(bm, subdivisions=1, radius=1.0, matrix=Matrix.Translation(centre) @ Matrix.Diagonal((*half, 1))
                                     @ Matrix.Rotation(rng.uniform(0, math.tau), 4, "Z"))
    for v in res["verts"]:
        v.co += (v.co - centre) * rng.uniform(-0.15, 0.1)
    for f in {f for v in res["verts"] for f in v.link_faces}:
        f.material_index = LEAVES


def skirts(bm, tips, trunk, tiers, rng, sides=8):
    """Open cones one above the other, each as wide as the needles (`tips`) at its height, its rim a star."""
    low, top = min(v.z for v in tips), max(v.z for v in tips)
    for i in range(tiers):
        z0, z1 = (low + (top - low) * (k / tiers) ** 0.85 for k in (i, i + 1))
        axis = trunk[0].lerp(trunk[-1], min((z0 + z1) / 2 / trunk[-1].z, 1))
        reach = sorted((v.xy - axis.xy).length for v in tips if z0 <= v.z <= z1)
        r = reach[int(len(reach) * 0.75)]
        peak = bm.verts.new((axis.x, axis.y, top if i == tiers - 1 else min(z1 + (z1 - z0) * 0.5, top)))
        turn = rng.uniform(0, math.tau)
        ring = []
        for k in range(sides):
            a, far = turn + math.tau * k / sides, r * rng.uniform(0.9, 1.1) * (0.7 if k % 2 else 1.2)
            ring.append(bm.verts.new((axis.x + far * math.cos(a), axis.y + far * math.sin(a), z0 + rng.uniform(0, 0.15) * (z1 - z0))))
        for k in range(sides):
            bm.faces.new((ring[k], ring[(k + 1) % sides], peak)).material_index = LEAVES


# The fractal rule of each species (see branch); the variants below change some of it. `tube`: sides and
# segments of a branch at each depth, `thin`: a shoot's radius against its parent's.
FIR = dict(tube=[(5, 3), (3, 1), (0, 1)], wobble=0.02, angle=(1.5, 0.75), lead=1.0, taper=0.8, crowd=0.75, thin=0.3,
           flat=True, blade=(0.3, 0.42), sag=0.42)
OAK = dict(tube=[(6, 3), (5, 2), (4, 2), (3, 1)], wobble=0.14, bare=(0.75, 0.6, 0.5), ratio=(0.75, 0.72, 0.65), lead=0.25, taper=0.0, crowd=1.0,
           thin=0.62, flat=False, leaf=(0.65, 0.9), squash=0.8)
BIRCH = dict(tube=[(5, 5), (4, 2), (3, 1)], wobble=0.06, ratio=(0.28, 0.5), angle=(0.75, 0.6), lead=0.6, lift=0.25, taper=0.5, crowd=1.0, thin=0.45,
             flat=False, leaf=(0.37, 0.52), squash=1.3)

# species -> (builder, bark, leaves (palette names), [variant params]). Comments say what sets each variant apart.
SPECIES = {
    "conifer": (conifer, "bark", "leaf_deep", [
        # classic spruce: a regular cone from low down
        dict(FIR, height=5.8, r=0.22, lean=0.0, shoots=(28, 4), bare=(0.22, 0.25), ratio=(0.33, 0.55), lift=-0.35),
        # tall narrow fir: many short boughs
        dict(FIR, height=7.0, r=0.2, lean=0.0, shoots=(34, 4), bare=(0.14, 0.25), ratio=(0.22, 0.55), lift=-0.4),
        # old pine-like: bare lower trunk, few long heavily drooping boughs, slight lean
        dict(FIR, height=6.1, r=0.26, lean=0.07, shoots=(20, 5), bare=(0.45, 0.25), ratio=(0.4, 0.5), lift=-0.5, taper=0.7),
    ]),
    "oak": (broadleaf, "bark", "leaf", [
        # round crown: four limbs forking three by three
        dict(OAK, stems=[((0, 0, 1), 2.3)], r=0.4, shoots=(4, 3, 3), angle=(0.8, 0.65, 0.65), lift=0.15, wobble=0.08),
        # spreading: short stout trunk, long low limbs, flat wide crown
        dict(OAK, stems=[((0, 0, 1), 2.0)], r=0.46, shoots=(4, 3, 3), ratio=(1.0, 0.72, 0.65), angle=(1.05, 0.65, 0.6),
             lead=0.8, lift=0.1, squash=0.65),
        # tall leaning: three upswept limbs
        dict(OAK, stems=[((0.22, 0.08, 1), 2.9)], r=0.36, shoots=(3, 3, 3), angle=(0.55, 0.6, 0.65), lift=0.3),
    ]),
    "birch": (broadleaf, "cream", "leaf_light", [
        # single straight stem, shoots up most of its length
        dict(BIRCH, stems=[((0.05, 0, 1), 6.4)], r=0.14, shoots=(9, 3), bare=(0.4, 0.4)),
        # tall slender leaner: short shoots near the top, narrow columnar crown
        dict(BIRCH, stems=[((0.2, 0.05, 1), 6.8)], r=0.12, shoots=(9, 3), bare=(0.48, 0.4), ratio=(0.2, 0.55)),
        # twin stem: two diverging trunks from the base
        dict(BIRCH, stems=[((0.3, 0, 1), 6.0), ((-0.25, 0.15, 1), 5.0)], r=0.11, shoots=(6, 3), bare=(0.45, 0.4)),
    ]),
}


# What each level changes: how many forkings more, the leaves' size (they fill the same crown), the needles' width.
LEVELS = {"_simple": (-1, 1.65, 1.8), "": (0, 1.0, 1.0), "_dense": (1, 0.68, 0.7)}

# Distant forests: suffix -> (lumps of leaves per oak or birch, cones per conifer). "_speck": a kilometre away.
FAR = {"_far": (4, 5), "_speck": (1, 2)}


def at_level(p, level):
    """Variant params `p` with one forking less, or one more that repeats the last."""
    more, leaf, blade = LEVELS[level]
    p = dict(p)
    if more < 0:
        p["shoots"] = p["shoots"][:more]
    elif more:
        for key in ("shoots", "bare", "ratio", "angle", "tube") + (("blade",) if "blade" in p else ()):
            p[key] = (*p[key], p[key][-1])
    if "leaf" in p:
        p["leaf"] = tuple(r * leaf for r in p["leaf"])
    else:
        p["blade"] = tuple(w * blade for w in p["blade"])
        p["sag"] *= min(blade, 1.0)  # narrower but no steeper: the snow lies on them all the same
    return p


def build(name, fn, params, seed, bark, leaves, out=OUT, reach=2.0):
    rng = random.Random(seed)
    bm = bmesh.new()
    fn(bm, rng, params)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    # Face order out of bmesh ops varies between runs and the exporter keeps it as triangle order:
    # triangulate and sort by position so the files come out byte-identical.
    bmesh.ops.triangulate(bm, faces=bm.faces, quad_method="FIXED", ngon_method="EAR_CLIP")
    rank = {f: i for i, f in enumerate(sorted(
        bm.faces, key=lambda f: (f.material_index, *(round(c, 5) for v in f.verts for c in v.co))))}
    bm.faces.sort(key=rank.__getitem__)
    bake_shade(bm, reach)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    height = max(v.co.z for v in bm.verts)
    print(f"{name}: {len(bm.faces)} faces, {sum(len(f.verts) - 2 for f in bm.faces)} triangles, {height:.2f} m tall")
    bm.free()
    mesh.materials.append(material(name + "_bark", bark))
    mesh.materials.append(material(name + "_leaves", leaves))
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    export(obj, os.path.join(out, name + ".glb"))


if __name__ == "__main__":  # tools/make_bushes.py imports the helpers above
    bpy.ops.wm.read_factory_settings(use_empty=True)
    os.makedirs(OUT, exist_ok=True)
    for s, (species, (fn, bark, leaves, variants)) in enumerate(SPECIES.items()):
        for i, params in enumerate(variants):
            for level in LEVELS:
                build(f"{species}_{i}{level}", fn, at_level(params, level), 10 * (s + 1) + i, bark, leaves)
            for suffix, (balls, tiers) in FAR.items():
                balls = max(balls // len(params.get("stems", "1")), 1)
                build(f"{species}_{i}{suffix}", far_tree(fn, balls, tiers), at_level(params, ""), 10 * (s + 1) + i, bark, leaves)
