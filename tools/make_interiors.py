"""Generate the inside of the six village houses (tools/make_houses.py) for Godot, in assets/interiors:

  open_K.glb   house K again, with an opening in place of its front door (same five surfaces)
  leaf_K.glb   that door's leaf alone, where it closes the opening
  room_K.glb   its ground floor: floor, walls, ceiling, and the furniture, one surface per SLOTS entry used
  beams_K.glb  what is under its ceiling and round its door, which interiors.gd hides from the cameras
               that look in from outside
  rooms.json   per house, in Godot's axes: the room, the doorway, the windows, the lights and the boxes
               the player bumps into (interiors.gd)

Run:  /Applications/Blender.app/Contents/MacOS/Blender --background --python tools/make_interiors.py
Then: godot --headless --path . --import

Same frame as the houses: origin at the footprint's centre on the ground, door on the -Y side (+Z in Godot).
The room's own walls, floor and ceiling only face inwards: from outside they don't show, so a camera behind
a wall sees the room as in a doll's house. Each piece of furniture is a function that builds it at the
origin, its back along +Y, and returns the boxes that stop the player; put() turns it and moves it in.
"""
import json
import os
import sys
from math import cos, pi, sin

import bmesh
import bpy
from mathutils import Matrix, Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.dont_write_bytecode = True  # no __pycache__ in tools/
import make_houses as mh  # noqa: E402
from make_houses import Z, box, cone, grain, material, para, prism, ring, sort_faces  # noqa: E402
from make_trees import bake_shade, export  # noqa: E402

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "assets", "interiors")
INSET = 0.25  # m from the outside of a house to the face of its inner walls
LEAF = 5  # the leaf's slot while a house is built
# Surfaces, by the names interiors.gd gives its materials.
SLOTS = ["wall", "logs", "wood", "floor", "stone", "cloth", "linen", "metal", "clay", "straw", "flame", "ember", "day"]
WALL, LOGS, WOOD, FLOOR, STONE, CLOTH, LINEN, METAL, CLAY, STRAW, FLAME, EMBER, DAY = range(len(SLOTS))


def cyl(bm, c, r, h, mat, n=10, top=None):
    """Upright cylinder standing on `c`; `top`: another radius up there."""
    low, high = ring(c, r, n), ring(Vector(c) + Z * h, r if top is None else top, n)
    a, b = [bm.verts.new(p) for p in low], [bm.verts.new(p) for p in high]
    for f in [a[::-1], b] + [[a[i - 1], a[i], b[i], b[i - 1]] for i in range(n)]:
        bm.faces.new(f).material_index = mat


def candle(bm, c, h=0.12):
    cyl(bm, c, 0.022, h, LINEN, 6)
    cone(bm, Vector(c) + Z * h, 0.016, 0.07, FLAME, 5)


# --- Furniture: back along +Y, front towards -Y -----------------------------------------------------

def table(bm, length=1.8, depth=0.85, laid=True):
    """Trestle table, laid for a meal: bowls, a jug, bread and a candle."""
    h = 0.76
    for i in range(3):  # boards
        y = -depth / 2 + (i + 0.5) * depth / 3
        box(bm, (-length / 2, y - depth / 6 + 0.006, h - 0.06), (length / 2, y + depth / 6 - 0.006, h), WOOD)
    for x in (-length / 2 + 0.22, length / 2 - 0.22):
        box(bm, (x - 0.05, -depth / 2 + 0.08, 0), (x + 0.05, depth / 2 - 0.08, 0.07), WOOD)
        box(bm, (x - 0.045, -0.09, 0.07), (x + 0.045, 0.09, h - 0.13), WOOD)
        box(bm, (x - 0.05, -depth / 2 + 0.05, h - 0.13), (x + 0.05, depth / 2 - 0.05, h - 0.06), WOOD)
    box(bm, (-length / 2 + 0.22, -0.03, 0.3), (length / 2 - 0.22, 0.03, 0.4), WOOD)
    if laid:
        box(bm, (-length / 2 + 0.3, -0.16, h), (length / 2 - 0.3, 0.16, h + 0.008), CLOTH)
        for x, y in ((-0.5, -0.27), (0.45, -0.28), (-0.42, 0.27), (0.5, 0.26)):
            cyl(bm, (x, y, h), 0.05, 0.05, CLAY, 9, top=0.1)
        cyl(bm, (0.22, 0.03, h), 0.075, 0.12, CLAY, 9, top=0.09)
        cyl(bm, (0.22, 0.03, h + 0.12), 0.09, 0.09, CLAY, 9, top=0.05)
        para(bm, (-0.3, 0.02, h + 0.06), (0.3, 0.05, 0), (-0.02, 0.13, 0), (0, 0, 0.1), STRAW)
        cyl(bm, (0, 0, h), 0.06, 0.02, METAL, 8)
        candle(bm, (0, 0, h + 0.02))
    return [(-length / 2, -depth / 2, 0, length / 2, depth / 2, h)]


def bench(bm, length=1.6):
    box(bm, (-length / 2, -0.15, 0.4), (length / 2, 0.15, 0.45), WOOD)
    for x in (-length / 2 + 0.2, length / 2 - 0.2):
        box(bm, (x - 0.03, -0.12, 0), (x + 0.03, 0.12, 0.4), WOOD)
    return [(-length / 2, -0.15, 0, length / 2, 0.15, 0.45)]


def stool(bm):
    cyl(bm, (0, 0, 0.4), 0.18, 0.05, WOOD)
    for i in range(3):
        a = 2 * pi * i / 3 + 0.5
        p = Vector((0.15 * cos(a), 0.15 * sin(a), 0))
        para(bm, p * 0.85 + Z * 0.2, (0.04, 0, 0), (0, 0.04, 0), Z * 0.4 - p * 0.35, WOOD)
    return [(-0.17, -0.17, 0, 0.17, 0.17, 0.45)]


def bed(bm, width=1.25, blanket=CLOTH):
    """Head against the wall: a boarded headboard, mattress, pillow and a turned-down blanket."""
    w, d = width / 2, 2.05
    for x in (-w, w):
        box(bm, (x - 0.045, d / 2 - 0.09, 0), (x + 0.045, d / 2, 1.05), WOOD)
        box(bm, (x - 0.045, -d / 2, 0), (x + 0.045, -d / 2 + 0.09, 0.62), WOOD)
        box(bm, (x - 0.025, -d / 2 + 0.09, 0.22), (x + 0.025, d / 2 - 0.09, 0.4), WOOD)
    n = 5
    for i in range(n):
        a, b = -w + 0.045 + i * (2 * w - 0.09) / n, -w + 0.045 + (i + 1) * (2 * w - 0.09) / n
        box(bm, (a + 0.005, d / 2 - 0.065, 0.3), (b - 0.005, d / 2 - 0.025, 0.95 + 0.04 * (2 - abs(i - 2))), WOOD)
        box(bm, (a + 0.005, -d / 2 + 0.025, 0.22), (b - 0.005, -d / 2 + 0.065, 0.55), WOOD)
    box(bm, (-w + 0.03, -d / 2 + 0.07, 0.3), (w - 0.03, d / 2 - 0.07, 0.48), LINEN)
    box(bm, (-w - 0.01, -d / 2 + 0.07, 0.36), (w + 0.01, d / 2 - 0.75, 0.55), blanket)
    box(bm, (-w - 0.014, d / 2 - 0.83, 0.37), (w + 0.014, d / 2 - 0.62, 0.565), LINEN)
    prism(bm, [(-w + 0.14, d / 2 - 0.5, 0.48), (-w + 0.14, d / 2 - 0.12, 0.48), (-w + 0.14, d / 2 - 0.15, 0.62),
               (-w + 0.14, d / 2 - 0.42, 0.59)], Vector((2 * w - 0.28, 0, 0)), LINEN)
    return [(-w - 0.05, -d / 2, 0, w + 0.05, d / 2, 0.55)]


def wardrobe(bm, width=1.2):
    w, d, h = width / 2, 0.5, 1.9
    box(bm, (-w, -d / 2, 0.08), (w, d / 2, h), WOOD)
    box(bm, (-w - 0.05, -d / 2 - 0.05, h), (w + 0.05, d / 2, h + 0.08), WOOD)
    box(bm, (-w - 0.03, -d / 2 - 0.03, 0), (w + 0.03, d / 2, 0.1), WOOD)
    for s in (-1, 1):
        x = s * w / 2
        for z0, z1 in ((0.2, 0.95), (1.05, h - 0.1)):  # framed panels
            box(bm, (x - w / 2 + 0.04, -d / 2 - 0.02, z0), (x + w / 2 - 0.04, -d / 2, z1), WOOD)
            box(bm, (x - w / 2 + 0.11, -d / 2 - 0.035, z0 + 0.07), (x + w / 2 - 0.11, -d / 2, z1 - 0.07), WOOD)
        cyl(bm, (s * 0.06, -d / 2 - 0.045, 0.97), 0.02, 0.05, METAL, 6)
    return [(-w, -d / 2, 0, w, d / 2, h)]


def chest(bm):
    """Coffer with a rounded lid and iron bands."""
    w, d = 0.48, 0.28
    box(bm, (-w, -d, 0), (w, d, 0.4), WOOD)
    lid = [(-d, 0.4), (d, 0.4), (d * 0.85, 0.52), (d * 0.4, 0.58), (-d * 0.4, 0.58), (-d * 0.85, 0.52)]
    prism(bm, [(-w - 0.01, y, z) for y, z in lid], Vector((2 * w + 0.02, 0, 0)), WOOD)
    for x in (-w + 0.12, 0, w - 0.12):
        box(bm, (x - 0.025, -d - 0.008, 0), (x + 0.025, d, 0.41), METAL)
        prism(bm, [(x - 0.025, y * 1.03, z + 0.008) for y, z in lid], Vector((0.05, 0, 0)), METAL)
    box(bm, (-0.05, -d - 0.025, 0.33), (0.05, -d, 0.44), METAL)
    return [(-w, -d, 0, w, d, 0.58)]


def dresser(bm, width=1.5):
    """Sideboard with plates standing on the shelves above it."""
    w, d = width / 2, 0.42
    box(bm, (-w, -d / 2, 0.06), (w, d / 2, 0.82), WOOD)
    box(bm, (-w - 0.03, -d / 2 - 0.03, 0.82), (w + 0.03, d / 2, 0.87), WOOD)
    n = 3
    for i in range(n):
        a, b = -w + i * width / n, -w + (i + 1) * width / n
        box(bm, (a + 0.04, -d / 2 - 0.02, 0.62), (b - 0.04, -d / 2, 0.78), WOOD)
        box(bm, (a + 0.04, -d / 2 - 0.02, 0.12), (b - 0.04, -d / 2, 0.58), WOOD)
        for z in (0.69, 0.4):
            box(bm, ((a + b) / 2 - 0.02, -d / 2 - 0.05, z - 0.012), ((a + b) / 2 + 0.02, -d / 2 - 0.02, z + 0.012), METAL)
    for x in (-w, w - 0.04):
        box(bm, (x, d / 2 - 0.24, 0.87), (x + 0.04, d / 2, 1.95), WOOD)
    box(bm, (-w, d / 2 - 0.02, 0.87), (w, d / 2, 1.95), WOOD)
    for z in (1.22, 1.58, 1.92):
        box(bm, (-w, d / 2 - 0.24, z), (w, d / 2, z + 0.035), WOOD)
    for row, z in enumerate((1.255, 1.615)):
        k = 5
        for i in range(k):
            x = -w + 0.15 + i * (width - 0.3) / (k - 1)
            if (i + row) % 3 == 2:  # a pot between the plates
                cyl(bm, (x, d / 2 - 0.13, z), 0.05, 0.1, CLAY, 8, top=0.07)
                cyl(bm, (x, d / 2 - 0.13, z + 0.1), 0.07, 0.05, CLAY, 8, top=0.04)
            else:
                c, r, n_ = Vector((x, d / 2 - 0.07, z + 0.11)), 0.105, 10
                face = [c + Vector((r * cos(2 * pi * j / n_), 0.25 * r * sin(2 * pi * j / n_), r * sin(2 * pi * j / n_))) for j in range(n_)]
                prism(bm, face, Vector((0, -0.02, 0.005)), LINEN if i % 2 else CLAY)
    cyl(bm, (-w + 0.25, -0.05, 0.87), 0.11, 0.02, CLAY)
    for x, y in ((-0.05, 0), (0.05, 0.02), (0, -0.06)):  # eggs in a dish
        cone(bm, (-w + 0.25 + x, -0.05 + y, 0.89), 0.035, 0.07, LINEN, 7)
    return [(-w, -d / 2, 0, w, d / 2, 1.95)]


def worktop(bm, width=1.5, pans=False):
    """Kitchen counter: a stone slab with a wash bowl, a chopping board, and `pans` hung above (not under a
    window)."""
    w, d = width / 2, 0.6
    box(bm, (-w, -d / 2 + 0.04, 0), (w, d / 2, 0.8), WOOD)
    box(bm, (-w - 0.02, -d / 2, 0.8), (w + 0.02, d / 2, 0.88), STONE)
    for i in range(3):
        a = -w + i * width / 3
        box(bm, (a + 0.04, -d / 2 + 0.02, 0.1), (a + width / 3 - 0.04, -d / 2 + 0.04, 0.72), WOOD)
    cyl(bm, (w - 0.35, 0, 0.88), 0.14, 0.12, CLAY, 12, top=0.22)
    box(bm, (-w + 0.15, -0.16, 0.88), (-w + 0.6, 0.12, 0.91), WOOD)
    for x in (-w + 0.28, -w + 0.4, -w + 0.49):  # carrots to be chopped
        para(bm, (x, -0.02, 0.93), (0.035, 0, 0), (0.02, 0.18, 0), (0, 0, 0.035), CLAY)
    if not pans:
        return [(-w, -d / 2, 0, w, d / 2, 0.88)]
    box(bm, (-w + 0.1, d / 2 - 0.03, 1.62), (w - 0.1, d / 2, 1.68), WOOD)
    for i, r in enumerate((0.13, 0.1, 0.15, 0.09)):
        x = -w + 0.25 + i * (width - 0.5) / 3
        face = [Vector((x + r * cos(2 * pi * j / 10), d / 2 - 0.02, 1.36 - r + r * sin(2 * pi * j / 10) + 0.06)) for j in range(10)]
        prism(bm, face, Vector((0, -0.045, 0)), METAL)
        box(bm, (x - 0.012, d / 2 - 0.045, 1.4), (x + 0.012, d / 2 - 0.03, 1.66), METAL)
    return [(-w, -d / 2, 0, w, d / 2, 0.88)]


def fireplace(bm, height, width=1.5):
    """Stone hearth: jambs, a beam for a mantel with things on it, a hood up to the ceiling (`height`),
    a fire between two dogs and a pot over it. The flames are interiors.gd's."""
    w, d, top = width / 2, 0.75, 1.15
    f, b = -d / 2, d / 2
    box(bm, (-w, f - 0.2, 0), (w, b, 0.1), STONE)
    for s in (-1, 1):
        for k in range(4):  # coursed jambs
            z0, e = 0.1 + k * (top - 0.1) / 4, 0.02 * (k % 2)
            x0, x1 = sorted((s * w, s * (w - 0.26 - e)))
            box(bm, (x0, f - e, z0 + 0.005), (x1, b, z0 + (top - 0.1) / 4 - 0.005), STONE)
    box(bm, (-w + 0.2, b - 0.1, 0.1), (w - 0.2, b, top), METAL)  # soot
    box(bm, (-w - 0.1, f - 0.1, top), (w + 0.1, b, top + 0.16), WOOD)
    z0 = top + 0.16
    hood = [(f + 0.05, z0), (b, z0), (b, height), (b - 0.45, height)]
    prism(bm, [(-w + 0.08, y, z) for y, z in hood], Vector((2 * w - 0.16, 0, 0)), WALL)
    for x, r, h, m in ((-w + 0.12, 0.05, 0.16, CLAY), (w - 0.1, 0.06, 0.1, METAL), (w - 0.27, 0.035, 0.2, CLAY)):
        cyl(bm, (x, f - 0.02, z0), r, h, m, 8, top=r * 0.7)
    for s in (-1, 1):  # fire dogs
        box(bm, (s * 0.22 - 0.015, f + 0.1, 0.1), (s * 0.22 + 0.015, b - 0.15, 0.16), METAL)
        box(bm, (s * 0.22 - 0.02, f + 0.08, 0.1), (s * 0.22 + 0.02, f + 0.12, 0.32), METAL)
    box(bm, (-0.3, f + 0.16, 0.1), (0.3, b - 0.14, 0.13), EMBER)
    for y, z, t in ((0.0, 0.2, 0.05), (0.13, 0.2, -0.08), (0.07, 0.3, 0.12)):
        para(bm, (0, y, z), (0.62, t, t / 2), (0, 0.1, 0), (0, 0, 0.1), WOOD)
    box(bm, (-0.01, -0.01, 0.75), (0.01, 0.01, top), METAL)
    cyl(bm, (0, 0, 0.5), 0.1, 0.1, METAL, 10, top=0.16)
    cyl(bm, (0, 0, 0.6), 0.16, 0.1, METAL, 10, top=0.14)
    return [(-w, f - 0.05, 0, w, b, height)]


def stove(bm, height):
    """Cast-iron stove on a stone slab, its pipe up to the ceiling, a kettle on top."""
    box(bm, (-0.5, -0.45, 0), (0.5, 0.45, 0.08), STONE)
    for x in (-0.25, 0.25):
        for y in (-0.2, 0.2):
            box(bm, (x - 0.03, y - 0.03, 0.08), (x + 0.03, y + 0.03, 0.24), METAL)
    box(bm, (-0.32, -0.26, 0.24), (0.32, 0.26, 0.86), METAL)
    box(bm, (-0.36, -0.3, 0.86), (0.36, 0.3, 0.91), METAL)
    box(bm, (-0.2, -0.275, 0.4), (0.2, -0.262, 0.7), EMBER)
    for x in (-0.2, -0.1, 0.0, 0.1, 0.2):  # its grate
        box(bm, (x - 0.014, -0.3, 0.38), (x + 0.014, -0.262, 0.72), METAL)
    cyl(bm, (0, 0.12, 0.91), 0.08, height - 0.91, METAL, 10)
    cyl(bm, (-0.16, -0.12, 0.91), 0.1, 0.12, CLAY, 9, top=0.07)
    return [(-0.4, -0.35, 0, 0.4, 0.45, height)]


def armchair(bm, cloth=CLOTH):
    """Wooden armchair with a cushion, by the fire."""
    w, d = 0.31, 0.29
    for x in (-w, w):
        box(bm, (x - 0.03, -d, 0), (x + 0.03, -d + 0.06, 0.66), WOOD)
        box(bm, (x - 0.03, d - 0.06, 0), (x + 0.03, d, 1.12), WOOD)
        box(bm, (x - 0.045, -d - 0.03, 0.66), (x + 0.045, d - 0.05, 0.7), WOOD)
    box(bm, (-w, -d, 0.36), (w, d, 0.42), WOOD)
    for z in (0.6, 0.78, 0.96):
        box(bm, (-w, d - 0.045, z), (w, d - 0.015, z + 0.1), WOOD)
    box(bm, (-w + 0.05, -d + 0.02, 0.42), (w - 0.05, d - 0.06, 0.5), cloth)
    return [(-w, -d, 0, w, d, 0.7)]


def barrel(bm):
    cyl(bm, (0, 0, 0), 0.22, 0.4, WOOD, 12, top=0.27)
    cyl(bm, (0, 0, 0.4), 0.27, 0.4, WOOD, 12, top=0.22)
    for z, r in ((0.12, 0.245), (0.62, 0.252)):
        cyl(bm, (0, 0, z), r, 0.05, METAL, 12)
    return [(-0.24, -0.24, 0, 0.24, 0.24, 0.8)]


def sacks(bm):
    """Two flour sacks and a crate of apples."""
    for x, y, h in ((-0.3, 0.06, 0.55), (0.06, 0.12, 0.45)):
        cyl(bm, (x, y, 0), 0.17, h * 0.55, LINEN, 9, top=0.2)
        cyl(bm, (x, y, h * 0.55), 0.2, h * 0.35, LINEN, 9, top=0.07)
        cyl(bm, (x, y, h * 0.9), 0.07, h * 0.12, LINEN, 9, top=0.1)
    box(bm, (0.24, -0.16, 0), (0.64, 0.2, 0.22), WOOD)
    for i in range(6):
        cone(bm, (0.32 + 0.12 * (i % 3), -0.06 + 0.16 * (i // 3), 0.2), 0.06, 0.08, CLAY, 6)
    return [(-0.47, -0.15, 0, 0.64, 0.3, 0.5)]


def nest(bm):
    """A wicker basket full of straw, with three eggs: made for the hen."""
    cyl(bm, (0, 0, 0), 0.27, 0.2, WOOD, 14, top=0.36)
    cyl(bm, (0, 0, 0.16), 0.35, 0.07, STRAW, 14, top=0.24)
    for i in range(14):
        a = 2 * pi * i / 14
        p = Vector((cos(a), sin(a), 0))
        para(bm, p * 0.31 + Z * 0.22, p * 0.03, Vector((-p.y, p.x, 0)) * 0.22 + Z * (0.05 if i % 2 else -0.04), Z * 0.03, STRAW)
    for x, y in ((-0.07, 0.02), (0.07, 0.04), (0.01, -0.08)):
        cyl(bm, (x, y, 0.22), 0.04, 0.05, LINEN, 8, top=0.055)
        cone(bm, (x, y, 0.27), 0.055, 0.07, LINEN, 8)
    return []


def rug(bm, w=1.9, d=1.3):
    """Banded rug with fringes."""
    for k, (m, mat) in enumerate(((0.0, CLOTH), (0.14, LINEN), (0.24, CLOTH))):
        box(bm, (-w / 2 + m, -d / 2 + m, 0), (w / 2 - m, d / 2 - m, 0.012 + 0.004 * k), mat)
    n = 16
    for s in (-1, 1):
        for i in range(n):
            y = -d / 2 + (i + 0.5) * d / n
            box(bm, (s * w / 2 - 0.05, y - 0.02, 0), (s * w / 2 + 0.05, y + 0.02, 0.008), LINEN)
    return []


def shelf(bm, width=1.1):
    """Wall shelf on two brackets, 1.45 m up: jars, books and a hanging bunch of herbs."""
    w = width / 2
    box(bm, (-w, -0.24, 1.45), (w, 0, 1.49), WOOD)
    for x in (-w + 0.12, w - 0.12):
        prism(bm, [(x - 0.02, 0, 1.45), (x - 0.02, -0.2, 1.45), (x - 0.02, 0, 1.22)], Vector((0.04, 0, 0)), WOOD)
    for i, (h, m) in enumerate(((0.2, CLOTH), (0.24, METAL), (0.18, CLAY), (0.22, CLOTH))):
        x = -w + 0.12 + i * 0.055
        box(bm, (x, -0.2, 1.49), (x + 0.045, -0.04, 1.49 + h), m)
    for i, r in enumerate((0.055, 0.07, 0.05)):
        x = 0.05 + i * (w - 0.15) / 2
        cyl(bm, (x, -0.12, 1.49), r, 0.14, CLAY, 8, top=r * 0.9)
        cyl(bm, (x, -0.12, 1.63), r * 0.95, 0.03, LINEN, 8)
    return []


def ladder(bm, height):
    """Steep stairs to the floor above, up to a closed hatch in the ceiling."""
    n, d = 9, 1.5
    for x in (-0.36, 0.36):
        prism(bm, [(x - 0.03, -d / 2, 0), (x - 0.03, -d / 2 + 0.22, 0), (x - 0.03, d / 2, height), (x - 0.03, d / 2 - 0.22, height)],
              Vector((0.06, 0, 0)), WOOD)
    for i in range(1, n):
        t = i / n
        y, z = -d / 2 + 0.11 + t * (d - 0.22), t * height
        box(bm, (-0.34, y - 0.12, z - 0.02), (0.34, y + 0.12, z + 0.02), WOOD)
    box(bm, (-0.45, 0.0, height - 0.05), (0.45, d / 2 + 0.1, height), WOOD)
    return [(-0.4, -d / 2, 0, 0.4, d / 2, height)]


def crates(bm):
    for x, y, z, s in ((-0.22, 0, 0, 0.5), (0.3, 0.04, 0, 0.42), (-0.16, 0.02, 0.5, 0.38)):
        box(bm, (x - s / 2 + 0.02, y - s / 2 + 0.02, z), (x + s / 2 - 0.02, y + s / 2 - 0.02, z + s - 0.02), WOOD)
        for zz in (z, z + s / 2 - 0.05, z + s - 0.1):
            box(bm, (x - s / 2, y - s / 2, zz), (x + s / 2, y + s / 2, zz + 0.09), WOOD)
    return [(-0.47, -0.25, 0, 0.51, 0.25, 0.85)]


def lamp(bm, drop, height):
    """Wheel chandelier hung `drop` m under the ceiling (`height`): six candles on an iron-bound ring."""
    z = height - drop
    box(bm, (-0.01, -0.01, z), (0.01, 0.01, height), METAL)
    n, r = 12, 0.36
    for i in range(n):
        a, b = 2 * pi * i / n, 2 * pi * (i + 1) / n
        p, q = Vector((r * cos(a), r * sin(a), z)), Vector((r * cos(b), r * sin(b), z))
        out = ((p + q) / 2 - Z * z).normalized()
        para(bm, (p + q) / 2, (q - p) * 1.06, out * 0.05, Z * 0.06, WOOD)
    for i in range(3):
        a = pi * i / 3
        para(bm, (0, 0, z), (2 * r * cos(a), 2 * r * sin(a), 0), (-0.025 * sin(a), 0.025 * cos(a), 0), Z * 0.025, METAL)
    for i in range(6):
        a = 2 * pi * (i + 0.5) / 6
        c = (r * cos(a), r * sin(a), z + 0.03)
        cyl(bm, c, 0.045, 0.012, METAL, 8)
        candle(bm, (c[0], c[1], c[2] + 0.01), 0.09)
    return []


# --- Rooms ------------------------------------------------------------------------------------------

def put(bm, boxes, x, y, z, turn, fn, *args, **kw):
    """Builds furniture `fn` at (x, y, z), its back turned `turn` quarter turns from +Y to +X…"""
    old = set(bm.verts)
    rot = Matrix.Rotation(-turn * pi / 2, 3, "Z")
    at = Vector((x, y, z))
    found = fn(bm, *args, **kw)
    for v in bm.verts:
        if v not in old:
            v.co = rot @ v.co + at
    for b in found:
        p, q = rot @ Vector(b[:3]) + at, rot @ Vector(b[3:]) + at
        boxes.append([[min(p[i], q[i]) for i in range(3)], [max(p[i], q[i]) for i in range(3)]])


class Face:
    """One inner wall seen from the room: at(s, z, e) is s m from its left end, z m up, e m into the wall."""

    def __init__(self, a, b, mat):
        self.a, self.along, self.length = Vector(a), (Vector(b) - Vector(a)).normalized(), (Vector(b) - Vector(a)).length
        self.back = Vector((self.along.y, -self.along.x, 0)) * -1  # away from the room
        self.mat, self.holes = mat, []

    def at(self, s, z, e=0.0):
        return self.a + self.along * s + Z * z + self.back * e


def quad(shell, pts, mat, facing):
    """Single face turned towards the direction `facing`."""
    pts = [Vector(p) for p in pts]
    n = (pts[1] - pts[0]).cross(pts[2] - pts[0])
    f = shell.faces.new([shell.verts.new(p) for p in (pts if n.dot(facing) > 0 else pts[::-1])])
    f.material_index = mat


def wall(shell, face, z0, z1):
    """The wall from z0 to z1 around its holes [s0, s1, z0, z1, depth, mat]: each is lined `depth` m back."""
    ss = sorted({0.0, face.length, *(v for h in face.holes for v in h[:2])})
    zs = sorted({z0, z1, *(v for h in face.holes for v in h[2:4])})
    for a, b in zip(ss, ss[1:]):
        for c, d in zip(zs, zs[1:]):
            m = ((a + b) / 2, (c + d) / 2)
            if b - a > 1e-4 and d - c > 1e-4 and not any(h[0] < m[0] < h[1] and h[2] < m[1] < h[3] for h in face.holes):
                quad(shell, [face.at(a, c), face.at(b, c), face.at(b, d), face.at(a, d)], face.mat, -face.back)
    for s0, s1, h0, h1, e, mat in face.holes:
        for p, q, facing in (((s0, h0), (s0, h1), face.along), ((s1, h0), (s1, h1), -face.along),
                             ((s0, h1), (s1, h1), -Z), ((s0, h0), (s1, h0), Z)):
            quad(shell, [face.at(*p), face.at(*q), face.at(*q, e), face.at(*p, e)], mat, facing)


def grooves(shell, face, z0, z1, step, mat):
    """Logs on a wall: every `step` m a rounded ridge, cut around the holes. Only its faces towards the room."""
    z = z0
    while z < z1 - 0.05:
        top = min(z + step, z1)
        cuts = sorted((h[0] - 0.08, h[1] + 0.08) for h in face.holes if h[2] - 0.08 < top and h[3] + 0.08 > z)
        s = 0.0
        for a, b in cuts + [(face.length, face.length)]:
            if a - s > 0.05:
                line = [(z + 0.012, 0.0), (z + 0.05, -0.05), (top - 0.05, -0.05), (top - 0.012, 0.0)]
                for p, q in zip(line, line[1:]):
                    quad(shell, [face.at(s, *p), face.at(a, *p), face.at(a, *q), face.at(s, *q)], mat, -face.back)
                for e, facing in ((s, -face.along), (a, face.along)):  # the ends, at a window or the door
                    quad(shell, [face.at(e, *p) for p in line], mat, facing)
            s = max(s, b)
        z += step


def room(k, spec, door, windows):
    """Room k: (its mesh, its beams, its rooms.json entry). `door`: [x0, x1, top, outline, y of the facade]."""
    x0, x1, y0, y1, z0, z1 = spec["room"]
    lined = LOGS if spec["logs"] else WALL
    shell, bm, beams, boxes = bmesh.new(), bmesh.new(), bmesh.new(), []
    faces = [Face((x1, y0, 0), (x0, y0, 0), lined), Face((x0, y0, 0), (x0, y1, 0), lined),
             Face((x0, y1, 0), (x1, y1, 0), lined), Face((x1, y1, 0), (x1, y0, 0), lined)]  # front, left, back, right
    dx0, dx1, dtop, outline, fy = door
    depth = y0 - fy
    front = faces[0]
    front.holes.append([x1 - dx1, x1 - dx0, z0, dtop, depth, STONE if k < 3 else WOOD])
    # What an arch leaves of the doorway's rectangle, just behind the leaf.
    for (ax, az), (bx, bz) in zip(outline, outline[1:]):
        if min(az, bz) < dtop - 1e-3:
            quad(shell, [(ax, fy + 0.07, az), (bx, fy + 0.07, bz), (bx, fy + 0.07, dtop), (ax, fy + 0.07, dtop)], STONE, Vector((0, 1, 0)))
    panes = []
    for c, out, w, h in windows:
        if not (z0 < c.z and c.z + h < z1) or c.z > 2.6:
            continue
        for f in faces:
            s, e = (c - f.a).dot(f.along), (c - f.a).dot(f.back)
            if out.dot(f.back) > 0.9 and abs(e - INSET) < 0.02 and 0.1 < s - w / 2 and s + w / 2 < f.length - 0.1 and not \
                    any((Vector((c.x, c.y)) - Vector(t[:2])).length < t[2] + 0.3 for t in spec.get("tower", [])):
                f.holes.append([s - w / 2, s + w / 2, c.z, c.z + h, 0.2, f.mat])
                quad(shell, [f.at(s + i * w / 2, c.z + j * h, 0.16) for i, j in ((-1, 0), (1, 0), (1, 1), (-1, 1))], DAY, -f.back)
                for a, b, p, q in ((s - 0.025, s + 0.025, c.z, c.z + h), (s - w / 2, s + w / 2, c.z + h * 0.6 - 0.025, c.z + h * 0.6 + 0.025)):
                    para(bm, f.at((a + b) / 2, (p + q) / 2, 0.14), f.along * (b - a), Z * (q - p), f.back * 0.05, WOOD)
                sill = f.at(s, c.z - 0.03, 0.02)
                para(bm, sill, f.along * (w + 0.16), Z * 0.05, f.back * 0.18, WOOD)
                para(bm, f.at(s, c.z + h + 0.05, 0), f.along * (w + 0.2), Z * 0.1, f.back * 0.08, WOOD)
                for side in (-1, 1):  # drawn curtains
                    para(bm, f.at(s + side * (w / 2 + 0.02), c.z + h / 2, -0.06), f.along * 0.16, Z * (h + 0.16), f.back * 0.04, CLOTH if k % 2 else LINEN)
                panes.append({"at": f.at(s, c.z + h / 2, 0.1), "out": f.back, "size": [w, h]})
                break
    for f in faces:
        wall(shell, f, z0, z1)
        if spec["logs"]:
            grooves(shell, f, z0, z1, 0.3, LOGS)
        else:  # a skirting board and, at the top, the beam the joists rest on
            cuts = [(h[0], h[1]) for h in f.holes if h[2] < z0 + 0.1]
            s = 0.0
            for a, b in cuts + [(f.length, f.length)]:
                para(bm, f.at((s + a) / 2, z0 + 0.07, -0.01), f.along * (a - s), Z * 0.14, f.back * 0.05, WOOD)
                s = b
            para(beams, f.at(f.length / 2, z1 - 0.08, -0.03), f.along * f.length, Z * 0.16, f.back * 0.1, WOOD)
    # Door frame.
    for x in (dx0 - 0.06, dx1 + 0.06):
        box(beams, (x - 0.06, y0 - 0.03, z0), (x + 0.06, y0 + 0.05, dtop + 0.06), WOOD)
    box(beams, (dx0 - 0.16, y0 - 0.03, dtop + 0.02), (dx1 + 0.16, y0 + 0.06, dtop + 0.16), WOOD)
    # Floor boards, run through the doorway's own stone sill; ceiling on joists.
    quad(shell, [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0)], WOOD, Z)
    quad(shell, [(x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)], FLOOR if spec["logs"] else WALL, -Z)
    n = round((x1 - x0) / 0.3)
    for i in range(n):
        a, b = x0 + i * (x1 - x0) / n, x0 + (i + 1) * (x1 - x0) / n
        cut = y0 + (y1 - y0) * ((i * 0.37 + 0.3) % 0.8 + 0.1)  # the joint between two boards
        for p, q in ((y0, cut), (cut, y1)):
            box(bm, (a + 0.005, p + 0.005, z0 - 0.02), (b - 0.005, q - 0.005, z0 + 0.012), FLOOR)
    box(bm, (dx0, fy - 0.02, z0 - 0.02), (dx1, y0 + 0.02, z0 + 0.014), STONE if k < 3 else WOOD)
    joists = round((y1 - y0) / 1.1)
    for i in range(joists):
        y = y0 + (i + 0.5) * (y1 - y0) / joists
        box(beams, (x0, y - 0.07, z1 - 0.14), (x1, y + 0.07, z1), WOOD)
    for cx, cy, r in spec.get("tower", []):  # the manor's stair tower comes into the room
        around = ring((cx, cy, z0), r, 24)
        for p, q in zip(around, around[1:] + around[:1]):  # not the part past the walls
            m = (p + q) / 2
            if m.x < x1 + 0.2 and m.y < y1 + 0.2:
                quad(shell, [p, q, q + Z * (z1 - z0), p + Z * (z1 - z0)], STONE, m - Vector((cx, cy, z0)))
        boxes.append([[cx - r * 0.92, cy - r * 0.92, z0], [max(x1, cx), max(y1, cy), z1]])
        a = pi * 1.25
        d, t = Vector((cos(a), sin(a), 0)), Vector((-sin(a), cos(a), 0))
        para(bm, Vector((cx, cy, z0 + 0.95)) + d * r, t * 0.8, Z * 1.9, d * 0.1, WOOD)
        for s in (-1, 1):
            para(bm, Vector((cx, cy, z0 + 0.97)) + d * r + t * s * 0.46, t * 0.14, Z * 1.94, d * 0.2, STONE)
        para(bm, Vector((cx, cy, z0 + 2.0)) + d * r, t * 1.1, Z * 0.16, d * 0.24, STONE)
        for z in (0.35, 1.5):
            para(bm, Vector((cx, cy, z0 + z)) + d * (r + 0.055), t * 0.74, Z * 0.06, d * 0.02, METAL)
    lights = []
    for x, y, turn, fn, *args in spec["things"]:
        z, kw = z0 + 0.012, {}
        if fn in (fireplace, stove, ladder):
            args = [z1 - z0 - 0.012] + args
        if fn is lamp:
            args = args + [z1 - z0 - 0.012]
            lights.append({"kind": "lamp", "at": Vector((x, y, z1 - args[0] - 0.2))})
        if fn in (fireplace, stove):
            inwards = Matrix.Rotation(-turn * pi / 2, 3, "Z") @ Vector((0, -1, 0))
            lights.append({"kind": "fire" if fn is fireplace else "stove", "at": Vector((x, y, z + (0.45 if fn is fireplace else 0.55))) + inwards * (0.1 if fn is fireplace else 0.45)})
        if fn is table and (not args or len(args) < 3):
            lights.append({"kind": "candle", "at": Vector((x, y, z + 1.0))})
        put(bm, boxes, x, y, z, turn, fn, *args, **kw)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)  # solids: outwards (the shell's faces are set by hand)
    tmp = bpy.data.meshes.new("shell")
    shell.to_mesh(tmp)
    bm.from_mesh(tmp)
    shell.free()

    def godot(v):
        return [round(v[0], 3), round(v[2], 3), round(-v[1], 3)]

    def span(lo, hi):
        """Box corners in Godot's axes: [lowest, highest]."""
        return [[round(lo[0], 3), round(lo[2], 3), round(-hi[1], 3)], [round(hi[0], 3), round(hi[2], 3), round(-lo[1], 3)]]
    bmesh.ops.recalc_face_normals(beams, faces=beams.faces)
    return bm, beams, {
        "room": span((x0, y0, z0), (x1, y1, z1)),
        "door": {"x": [round(dx0, 3), round(dx1, 3)], "top": round(dtop, 3), "z": round(-fy, 3), "porch": spec.get("porch", 0.0)},
        "windows": [{"at": godot(p["at"]), "out": godot(p["out"]), "size": [round(v, 3) for v in p["size"]]} for p in panes],
        "lights": [{"kind": li["kind"], "at": godot(li["at"])} for li in lights],
        "boxes": [span(*b) for b in boxes]}


# Inner faces [x0, x1, y0, y1, floor, ceiling], and [x, y, quarter turns (back to +Y, +X, -Y, -X), function, arguments…].
ROOMS = [
    {"build": mh.colombage, "turned": False, "logs": False, "room": (-3.55, 3.55, -2.75, 2.75, 0.3, 2.66), "things": [
        (3.17, 1.35, 1, fireplace), (0.9, -0.3, 0, rug), (0.9, -0.3, 0, table), (0.9, 0.42, 0, bench), (0.9, -1.02, 0, bench),
        (-2.85, 1.7, 0, bed), (-1.0, 2.5, 0, wardrobe), (-3.25, 0.0, 3, chest), (1.1, 2.53, 0, dresser, 1.3),
        (3.2, -2.35, 0, barrel), (2.2, -2.4, 2, sacks), (-3.1, -2.3, 3, nest), (-3.55, -1.3, 3, shelf), (0.9, -0.3, 0, lamp, 0.5)]},
    {"build": mh.gable_front, "turned": True, "logs": False, "room": (-2.65, 2.65, -3.95, 3.95, 0.3, 2.56), "things": [
        (1.35, -3.6, 2, worktop, 1.9), (2.4, -2.3, 1, dresser, 1.4), (2.27, 2.5, 1, fireplace), (0.5, 0.3, 0, rug),
        (0.5, 0.3, 1, table), (-0.25, 0.3, 1, bench), (1.25, 0.3, 1, bench), (-1.95, 2.85, 0, bed), (-2.4, 0.95, 3, wardrobe),
        (0.75, 3.1, 0, armchair), (-0.75, 3.6, 0, chest), (-2.25, -2.7, 3, crates), (-2.25, -1.8, 0, barrel), (-2.2, -0.05, 0, nest),
        (0.5, 0.3, 0, lamp, 0.45)]},
    {"build": mh.manor, "turned": False, "logs": False, "room": (-3.75, 3.75, -2.85, 2.85, 0.3, 2.56), "tower": [(3.3, 2.5, 1.85)], "things": [
        (-3.37, 1.55, 3, fireplace), (1.25, -0.5, 0, rug), (1.25, -0.5, 0, table), (1.25, 0.24, 0, bench), (1.25, -1.24, 0, bench),
        (0.35, 2.63, 0, dresser, 1.3), (-2.3, 2.3, 3, armchair), (-2.2, 0.75, 2, armchair), (3.15, -0.45, 0, bed, 1.1), (3.45, -2.4, 0, barrel),
        (2.35, -2.5, 2, chest), (-3.3, -2.4, 2, nest), (-3.75, -1.2, 3, shelf), (-0.75, 2.6, 0, wardrobe, 0.7), (1.25, -0.5, 0, lamp, 0.45), (-2.2, 1.5, 0, lamp, 0.4)]},
    {"build": mh.chalet, "turned": True, "logs": True, "room": (-3.75, 3.75, -4.25, 4.25, 0.3, 2.56), "things": [
        (1.3, 3.87, 0, fireplace, 1.7), (1.3, 2.3, 0, rug, 2.2, 1.4), (0.35, 2.5, 3, armchair), (2.3, 2.5, 1, armchair),
        (1.5, -0.9, 0, table), (1.5, -0.18, 0, bench), (1.5, -1.62, 0, bench), (-3.05, 3.1, 0, bed), (-1.6, 3.1, 0, bed), (-3.5, 0.9, 3, wardrobe),
        (3.5, 0.7, 1, dresser), (2.9, -3.95, 2, worktop, 1.5, True), (-2.98, -2.9, 3, ladder), (3.4, -2.6, 0, barrel), (-2.1, 1.5, 0, nest),
        (-3.3, -0.6, 3, crates), (3.75, 2.3, 1, shelf), (1.5, -0.9, 0, lamp, 0.5), (-2.0, 1.7, 0, lamp, 0.4)]},
    {"build": mh.farmhouse, "turned": False, "logs": False, "room": (0.25, 5.75, -3.45, 3.45, 0.5, 2.56), "things": [
        (3.0, 3.07, 0, fireplace, 1.6), (3.4, 0.2, 0, rug), (3.4, 0.2, 0, table), (3.4, 0.92, 0, bench), (3.4, -0.52, 0, bench),
        (0.95, 2.35, 0, bed), (5.5, 1.5, 1, dresser), (5.1, 2.85, 1, armchair), (0.5, 0.3, 3, wardrobe), (4.15, -3.13, 2, worktop, 2.2),
        (5.4, -0.4, 0, barrel), (5.45, -1.5, 1, sacks), (0.75, -0.75, 0, nest), (5.75, 0.1, 1, shelf, 0.9), (3.4, 0.2, 0, lamp, 0.35)]},
    {"build": mh.mazot, "turned": True, "logs": True, "porch": 1.4, "room": (-2.65, 2.65, -3.05, 3.05, 0.9, 3.45), "things": [
        (-0.95, 2.45, 0, stove), (0.7, 0.3, 0, rug), (0.7, 0.3, 0, table, 1.4), (0.65, 0.95, 0, bench, 1.0), (0.7, -0.42, 0, stool),
        (1.95, 2.0, 0, bed), (-2.4, 1.9, 3, wardrobe, 1.1), (0.35, 2.72, 0, chest), (1.35, -2.72, 2, worktop, 1.4), (2.38, -1.8, 1, crates),
        (-2.15, 0.75, 3, armchair), (-2.2, -0.75, 0, nest), (-2.65, -1.75, 3, shelf, 0.9), (0.7, 0.3, 0, lamp, 0.75)]},
]


def save(bm, name, slots, reach, strength, base):
    """Shaded and exported with the materials `slots` ({material index: name}), dropping the empty ones."""
    sort_faces(bm)
    bake_shade(bm, reach, strength=strength, base=base)
    grain(bm)
    used = sorted({f.material_index for f in bm.faces})
    for f in bm.faces:
        f.material_index = used.index(f.material_index)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    print(f"{name}: {len(bm.faces)} triangles, {len(used)} surfaces")
    for i in used:
        mesh.materials.append(material(f"{name}_{slots[i]}", "stone", 0.9))  # the colours are interiors.gd's
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    export(obj, os.path.join(OUT, name + ".glb"))


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    os.makedirs(OUT, exist_ok=True)
    info = []
    for k, spec in enumerate(ROOMS):
        mh.LEAF, mh.WINDOWS = LEAF, []
        bm = bmesh.new()
        spec["build"](bm)
        windows = mh.WINDOWS
        if spec["turned"]:
            rot = Matrix.Rotation(-pi / 2, 3, "Z")
            windows = [(rot @ c, rot @ out, w, h) for c, out, w, h in windows]
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        leaf = bm.copy()
        bmesh.ops.delete(leaf, geom=[f for f in leaf.faces if f.material_index != LEAF], context="FACES")
        bmesh.ops.delete(bm, geom=[f for f in bm.faces if f.material_index == LEAF], context="FACES")
        xs, zs = [v.co.x for v in leaf.verts], [v.co.z for v in leaf.verts]
        fy = spec["room"][2] - INSET
        # The leaf's top edge, left to right: the arch, or the lintel.
        flat = sorted({(round(v.co.x, 4), round(v.co.z, 4)) for v in leaf.verts if abs(v.co.y - (fy + 0.06)) < 1e-3 and v.co.z > spec["room"][4] + 0.5})
        save(bm, f"open_{k}", dict(enumerate(("wall", "roof", "wood", "glass", "stone"))), 2.5, 0.5, 0.85)
        save(leaf, f"leaf_{k}", {LEAF: "wood"}, 0.5, 0.0, 0.95)
        inside, beams, entry = room(k, spec, [min(xs), max(xs), max(zs), flat, fy], windows)
        save(inside, f"room_{k}", dict(enumerate(SLOTS)), 1.2, 0.6, 0.9)
        save(beams, f"beams_{k}", {WOOD: "wood"}, 0.6, 0.4, 0.9)
        info.append(entry)
    with open(os.path.join(OUT, "rooms.json"), "w") as f:
        f.write("[\n" + ",\n".join(json.dumps(e) for e in info) + "\n]\n")


if __name__ == "__main__":
    main()
