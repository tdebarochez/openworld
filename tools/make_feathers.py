"""Draw the plumage texture of the "Textures photo" option: overlapping feathers, tips down, tiling.

Run:  python3 tools/make_feathers.py   (needs numpy and Pillow)
Then: godot --headless --path . --import

Drawn, not photographed: ambientCG has no plumage. Writes assets/photos/feathers.jpg (grey, linear mean
0.4 like the photos: photo.gd's MEAN) and feathers_n.jpg (OpenGL normal x, y in red and green, roughness
in blue). Also prints the calmest texel, make_hen.py's BARE, for the beak, the comb and the legs.
Seeded, so re-running gives the same files.
"""
import os

import numpy as np
from PIL import Image

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "assets", "photos")
S = 1024  # drawn at twice the final size
COLS, ROWS = 6, 8  # feathers per repeat; ROWS is even, as every other row is shifted by half a feather
W, H = S / COLS, S / ROWS
TIP = 0.95 * W  # length of the rounded end
rng = np.random.default_rng(7)
y, x = np.mgrid[0:S, 0:S].astype(float)


def streaks(b, period):
    """Smooth 1D noise of `b` (px), 0..1."""
    t = rng.random(512)
    i = np.floor(b / period).astype(int)
    f = b / period - i
    f = f * f * (3 - 2 * f)
    return t[i % 512] * (1 - f) + t[(i + 1) % 512] * f


nearest = np.full((S, S), np.inf)  # px from the tip of the feather on top (the one closest to the head)
tone, height, shadow = np.zeros((S, S)), np.zeros((S, S)), np.zeros((S, S))
layers = []
for row in range(ROWS):
    for col in range(COLS):
        cx = (col + 0.5 * (row % 2)) * W + rng.normal(0, 0.05 * W)
        tip = (row + 1) * H + rng.normal(0, 0.1 * H)
        up = (tip - y + S / 2) % S - S / 2
        across = (x - cx + S / 2) % S - S / 2 + rng.normal(0, 0.07) * up  # a little askew
        out = np.abs(across)
        barb = up + 1.1 * out + 600  # the barbs leave the shaft towards the tip
        coarse, fine = streaks(barb, 22), streaks(barb, 5)
        half = 0.66 * W * (1 - 0.13 * coarse ** 3)  # ragged edge
        edge = np.where(up < TIP, np.hypot(out / half, (TIP - up) / TIP), out / half)
        layers.append((up, edge))
        top = (edge < 1) & (up < nearest) & (up < 3.4 * H)
        nearest[top] = up[top]
        shaft = np.exp(-(out / 2.6) ** 2)
        t = 0.8 + rng.normal(0, 0.07) + 0.16 * coarse + 0.2 * (fine - 0.5) + 0.22 * edge ** 6 + 0.12 * shaft \
            - 0.2 * np.clip(up / (2 * H), 0, 1)
        h = 16 * (1 - edge ** 2.5) - 0.07 * up + 2.2 * coarse + 1.6 * fine + 4 * shaft
        tone[top], height[top] = t[top], h[top]
for up, edge in layers:  # the feather above casts a soft shadow past its edge
    past = (edge >= 1) & (up < nearest) & (up > -0.5 * H)
    shadow[past] = np.maximum(shadow[past], np.exp(-(edge[past] - 1) * 9))
assert np.isfinite(nearest).all(), "bare skin between the feathers"


def shrink(a):
    return a.reshape(S // 2, 2, S // 2, 2).mean((1, 3))


def save(channels, name, **options):
    img = np.stack([np.clip(c * 255 + 0.5, 0, 255).astype(np.uint8) for c in channels], -1)
    Image.fromarray(img).save(os.path.join(OUT, name), quality=90, **options)


linear = shrink(np.clip(tone, 0.2, None) ** 2 * (1 - 0.6 * shadow))
linear = np.clip(linear * 0.4 / linear.mean(), 0, 1)
linear = np.clip(linear * 0.4 / linear.mean(), 0, 1)  # again, for what the clip took
srgb = np.where(linear < 0.0031308, linear * 12.92, 1.055 * linear ** (1 / 2.4) - 0.055)
save([srgb] * 3, "feathers.jpg")
low = shrink(height)
nx = (np.roll(low, 1, 1) - np.roll(low, -1, 1)) * 0.11
ny = (np.roll(low, -1, 0) - np.roll(low, 1, 0)) * 0.11
n = np.sqrt(nx ** 2 + ny ** 2 + 1)
nx, ny = nx / n, ny / n
rough = 0.62 + 0.25 * shrink(shadow)
save([nx * 0.5 + 0.5, ny * 0.5 + 0.5, rough], "feathers_n.jpg", subsampling=0)

fault = np.abs(linear - 0.4) + np.abs(nx) + np.abs(ny)
fault = sum(np.roll(fault, (i, j), (0, 1)) for i in (-1, 0, 1) for j in (-1, 0, 1))
r, c = np.unravel_index(fault.argmin(), fault.shape)
print(f"BARE = ({(c + 0.5) / (S // 2):.4f}, {(r + 0.5) / (S // 2):.4f})  # off by {fault.min() / 9:.3f}")
