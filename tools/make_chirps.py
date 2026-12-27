"""Synthesize the bird calls, VARIANTS per species, as mono 16-bit WAVs for Godot.

Run:  python3 tools/make_chirps.py
Then: godot --headless --path . --import

Needs numpy. Writes assets/sounds/birds/<species>_<n>.wav (see birds.gd for the species):
  azure: thin, high "tsee-tsee-tsee" (6-7 kHz notes) and a lower, trilled closing phrase
  gold:  liquid warble, quick whistles hopping between 2.2 and 4.8 kHz, some of them two-voiced
  dusk:  harsh, buzzy descending "chrrk" calls (about 3 -> 1.7 kHz, 60-80 Hz rasp), for the flock
Seeded, so re-running gives the same files.
"""
import os
import wave

import numpy as np

RATE = 44100
VARIANTS = 5
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "assets", "sounds", "birds")


def note(rng, curve, dur, harmonics=(1.0,), vibrato=(0.0, 0.0), rasp=(0.0, 0.0), breath=0.05, attack=0.15, fade=0.4):
    """One syllable. `curve`: pitches (Hz) spread evenly over `dur` s and joined smoothly; vibrato =
    (rate Hz, depth as a share of the pitch); rasp = (rate Hz, depth) of the throat's buzz;
    harmonics = amplitudes of partials 1, 2, 3...; breath = level of the air noise around the pitch."""
    n = int(dur * RATE)
    x = np.arange(n) / n
    t = x * dur
    f = np.interp(x, np.linspace(0, 1, len(curve)), curve)
    m = max(n // 8, 1)
    f = np.convolve(np.pad(f, m, mode="edge"), np.hanning(2 * m + 1) / m, mode="valid")[:n]  # no corners
    f *= 1 + vibrato[1] * np.sin(2 * np.pi * vibrato[0] * t + rng.uniform(0, 2 * np.pi))
    wobble = np.convolve(rng.normal(0, 1, n + 600), np.hanning(600), mode="valid")[:n]
    phase = 2 * np.pi * np.cumsum(f) / RATE
    out = sum(a * np.sin(phase * (k + 1)) * (f * (k + 1) < 19000) for k, a in enumerate(harmonics))
    haze = np.convolve(rng.normal(0, 1, n + 180), np.hanning(181) / 8.2, mode="valid")[:n]  # ±500 Hz around it
    out = out + breath * haze * np.sin(phase)
    if rasp[1]:
        buzz = np.abs(np.sin(np.pi * np.cumsum(rasp[0] * (1 + 0.08 * wobble / np.max(np.abs(wobble)))) / RATE))
        out *= 1 - rasp[1] * (1 - buzz ** 1.5)
    env = np.sin(np.pi / 2 * np.minimum(x / attack, 1)) ** 2 * np.sin(np.pi / 2 * np.minimum((1 - x) / fade, 1)) ** 2
    return out * env * (1 + 0.12 * wobble / np.max(np.abs(wobble)))


def phrase(parts):
    """Joins (sound, level, gap s after it), with a short tail for the echo of the trees."""
    out = []
    for x, level, gap in parts:
        out += [x * level, np.zeros(int(gap * RATE))]
    return np.concatenate(out + [np.zeros(int(0.22 * RATE))])


def trees(rng, x):
    """The open wood around the bird: a few scattered reflections, duller and dying away in 0.2 s."""
    tail = np.zeros(int(0.2 * RATE))
    for at in rng.uniform(0.012, 0.19, 40):
        tail[int(at * RATE)] += rng.choice([-1, 1]) * np.exp(-at / 0.05) * 0.07
    tail = np.convolve(tail, np.hanning(7) / 3, mode="same")
    tail[0] += 1.0
    y = np.convolve(x, tail)[:len(x)]
    return y * np.minimum(np.arange(len(x))[::-1] / (0.05 * RATE), 1.0)


def azure(rng):
    base = rng.uniform(5800, 6500)
    parts = []
    for k in range(rng.integers(2, 5)):
        f = base * (1 + 0.02 * k)
        parts.append((note(rng, [f, f * 1.17, f * rng.uniform(1.1, 1.2)], rng.uniform(0.06, 0.085), (1.0, 0.1)), rng.uniform(0.75, 1.0), rng.uniform(0.04, 0.06)))
    f = rng.uniform(4300, 5000)
    if rng.random() < 0.6:  # the closing trill
        for k in range(rng.integers(4, 8)):
            parts.append((note(rng, [f * 1.08, f * 0.94], 0.032, (1.0, 0.18), fade=0.5), 0.8 - 0.06 * k, 0.012))
    else:
        parts.append((note(rng, [f, f * 0.95, f * 0.8], 0.15, (1.0, 0.2), vibrato=(38, 0.025)), 0.85, 0.0))
    return phrase(parts)


def gold(rng):
    parts = []
    f = rng.uniform(2700, 3600)
    for _ in range(rng.integers(7, 12)):
        f = np.clip(f * rng.choice([0.72, 0.84, 1.12, 1.26, 1.4]), 2200, 4800)
        shape = [f, f * rng.uniform(0.85, 1.3), f * rng.uniform(0.8, 1.2)]
        dur = rng.uniform(0.045, 0.12)
        x = note(rng, shape, dur, (1.0, 0.16, 0.05), vibrato=(rng.uniform(25, 45), rng.uniform(0.0, 0.05)))
        if rng.random() < 0.3:  # the syrinx's other side joins in, a third or so above
            x += 0.35 * note(rng, [g * 1.27 for g in shape], dur)
        parts.append((x, rng.uniform(0.55, 1.0), rng.uniform(0.01, 0.045)))
    return phrase(parts)


def dusk(rng):
    parts = []
    f = rng.uniform(2800, 3300)
    for k in range(rng.integers(1, 4)):
        top = f * (1 - 0.06 * k)
        parts.append((note(rng, [top * 0.9, top, top * 0.72, top * 0.55], rng.uniform(0.15, 0.22), (1.0, 0.55, 0.35, 0.18),
                           rasp=(rng.uniform(60, 80), 0.8), breath=0.5, attack=0.08), 1.0 - 0.15 * k, rng.uniform(0.07, 0.12)))
    return phrase(parts)


def save(name, x):
    pcm = np.round(x / np.max(np.abs(x)) * 0.94 * 32767).astype("<i2")
    with wave.open(os.path.join(OUT, name + ".wav"), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(pcm.tobytes())
    print(f"{name}: {len(pcm) / RATE:.2f} s")


os.makedirs(OUT, exist_ok=True)
for species, fn in enumerate([azure, gold, dusk]):
    for i in range(VARIANTS):
        rng = np.random.default_rng([species, i])
        save(f"{fn.__name__}_{i + 1}", trees(rng, fn(rng)))
