"""Synthesize the game's sounds (one music loop per season, footsteps by ground, jump, landing, wings, water,
thunder, ambience by place, rain, wind) as 16-bit WAVs, mono but for the rain and the wind.

Run:  python3 tools/make_sounds.py
Then: godot --headless --path . --import

Needs numpy (the stdlib-only version would take minutes). Seeded, so re-running gives
identical files. The music is rendered circularly: note tails and the reverb that run past the end wrap
around to the start, so the loop is seamless by construction. A WAV 'smpl' chunk marks the whole file
as a forward loop, which Godot's importer picks up ("Detect From WAV").
"""
import os
import struct
import wave

import numpy as np

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "assets", "sounds")
RATE = 22050  # music (and the bell)
FX_RATE = 44100  # effects: their crackles, drops and blades of grass live above 10 kHz


# --- instruments: (midi, velocity, hold seconds) → mono samples ---------------------------------------
def hz(midi):
    return 440.0 * 2 ** ((midi - 69) / 12)


def piano(midi, vel, hold):
    """Additive piano: inharmonic partials, two slightly detuned strings, fast attack, exponential decay,
    damper after `hold` seconds. Softer notes are darker (high partials fall off faster)."""
    f0 = hz(midi)
    t1 = np.interp(midi, [36, 84], [5.0, 1.6])  # fundamental decay time (s), shorter up high
    length = min(hold + 1.5, 6.0)
    t = np.arange(int(length * RATE)) / RATE
    out = np.zeros_like(t)
    inharm = 0.0004
    for n in range(1, 11):
        f = f0 * n * np.sqrt(1 + inharm * n * n)
        if f > RATE / 2 * 0.9:
            break
        amp = n ** -1.4 * (0.35 + vel) ** (n - 1) * 0.6  # brightness with velocity
        decay = np.exp(-t / (t1 / (1 + 0.7 * (n - 1))))
        out += amp * decay * (np.sin(2 * np.pi * f * t) + 0.6 * np.sin(2 * np.pi * f * 1.0008 * t + n))
    attack = np.minimum(t / 0.004, 1.0)
    release = np.where(t < hold, 1.0, np.exp(-(t - hold) / 0.25))
    return out * attack * release * vel


def harp(midi, vel, hold):
    """Plucked string: bright pluck that mellows quickly, rings freely, muted after `hold`."""
    f0 = hz(midi)
    t1 = np.interp(midi, [36, 84], [3.5, 1.4])
    length = min(hold + 0.8, 6.0)
    t = np.arange(int(length * RATE)) / RATE
    out = np.zeros_like(t)
    for n in range(1, 13):
        if f0 * n > RATE / 2 * 0.9:
            break
        amp = abs(np.sin(n * np.pi * 0.2)) / n  # plucked at 1/5 of the string
        out += amp * np.exp(-t * (1 + 1.1 * (n - 1)) / t1) * np.sin(2 * np.pi * f0 * n * t + n)
    attack = np.minimum(t / 0.002, 1.0)
    release = np.where(t < hold, 1.0, np.exp(-(t - hold) / 0.3))
    return out * attack * release * vel


def celesta(midi, vel, hold):
    """Celesta / soft bell: near-pure tone (resonator) plus the struck bar's inharmonic partials, which fade
    fast. Rings ~3 s whatever `hold`."""
    f0 = hz(midi)
    t = np.arange(int(3.5 * RATE)) / RATE
    out = np.zeros_like(t)
    for ratio, amp, decay in [(1, 1.0, 1.4), (2.756, 0.22, 0.3), (5.404, 0.07, 0.1)]:
        if f0 * ratio < RATE / 2 * 0.9:
            out += amp * np.exp(-t / decay) * np.sin(2 * np.pi * f0 * ratio * t)
    return out * np.minimum(t / 0.002, 1.0) * vel


def pad(midi, vel, hold):
    """Soft string pad: few harmonics, two detuned voices (slow chorus), slow swell and release."""
    f0 = hz(midi)
    t = np.arange(int((hold + 2.0) * RATE)) / RATE
    out = np.zeros_like(t)
    for n in range(1, 7):
        out += n ** -2 * (np.sin(2 * np.pi * f0 * n * t) + np.sin(2 * np.pi * f0 * n * 1.003 * t + n))
    swell = np.sin(np.pi / 2 * np.minimum(t / 1.5, 1.0)) ** 2
    release = np.where(t < hold, 1.0, np.exp(-(t - hold) / 0.6))
    return out * swell * release * vel * 0.5


# --- music ------------------------------------------------------------------------------------------
def render(bpm, beats, notes, seed, tail):
    """Mixes (beat, midi, velocity, hold beats, instrument) notes into a loop of `beats` beats, then adds
    reverb (`tail` = its decay time constant, s) and soft echoes."""
    beat_s = 60.0 / bpm
    rng = np.random.default_rng(seed)
    n = int(beats * beat_s * RATE)
    mix = np.zeros(n)
    for beat, midi, vel, hold, inst in notes:
        start = int((beat * beat_s + rng.normal(0, 0.012)) * RATE) % n  # slight human timing
        note = inst(midi, vel * rng.uniform(0.92, 1.05), hold * beat_s)
        idx = (start + np.arange(len(note))) % n  # circular: tails past the end wrap to the start
        np.add.at(mix, idx, note)

    # Reverb + echo as one impulse response, applied by circular FFT convolution (keeps the loop seamless).
    ir_t = np.arange(int(2.5 * RATE)) / RATE
    noise = rng.normal(0, 1, len(ir_t))
    noise = np.convolve(noise, np.ones(6) / 6, mode="same")  # darken the tail
    ir = noise * np.exp(-ir_t / tail) * 0.02
    for k, d in enumerate([0.32, 0.64, 0.96]):  # soft echoes
        ir[int(d * RATE)] += 0.18 * 0.5 ** k
    ir_full = np.zeros(n)
    ir_full[:len(ir)] = ir
    wet = np.fft.irfft(np.fft.rfft(mix) * np.fft.rfft(ir_full), n)
    return mix + wet


def melody(lines, span, inst, hold):
    """Per chord, (beat within its `span` beats, midi, velocity) → notes."""
    return [(c * span + b, m, v, hold, inst) for c, line in enumerate(lines) for b, m, v in line]


def summer():
    """F major, 56 BPM, 4/4: warm mid-register piano (the original loop). 8 chords x 2 bars → 68.6 s."""
    chords = [  # left hand voicings (MIDI)
        [41, 48, 52, 57],      # Fmaj7
        [45, 52, 55, 60],      # Am7
        [38, 45, 53, 60, 64],  # Dm9
        [46, 53, 57, 62],      # Bbmaj7
        [43, 50, 53, 58],      # Gm7
        [46, 53, 57, 60],      # Bbmaj9 (no 3rd)
        [41, 48, 52, 57],      # Fmaj7
        [48, 55, 60, 65],      # Csus4 (bar 16 resolves to C, see below)
    ]
    tune = [
        [(1, 69, .55), (2.5, 72, .5), (4, 76, .6), (7, 74, .45)],
        [(0, 72, .55), (3, 67, .4), (4, 69, .5), (6, 64, .4)],
        [(1, 65, .45), (2, 69, .5), (3, 72, .5), (4, 76, .6), (6, 74, .45)],
        [(0, 69, .5), (4, 65, .4), (6, 67, .45)],
        [(0, 70, .5), (2, 74, .55), (3, 72, .45), (4, 70, .5), (6, 69, .45)],
        [(0, 72, .55), (3, 77, .5), (4, 76, .55), (6, 72, .45)],
        [(0, 69, .5), (2, 67, .4), (3, 69, .45), (4, 72, .55)],
        [(0, 72, .5), (2, 65, .4), (4, 64, .45), (6, 67, .4)],  # G leads back to the opening A
    ]
    notes = []
    for c, chord in enumerate(chords):
        b0 = c * 8
        for bar in range(2):
            b = b0 + bar * 4
            voicing = chord if not (c == 7 and bar == 1) else [48, 55, 60, 64]  # Csus4 → C
            notes.append((b, voicing[0] - (12 if voicing[0] > 44 else 0), .42, 4, piano))  # bass, lower octave
            if bar == 0:
                notes.append((b + 1, voicing[1], .3, 3, piano))
            for i, m in enumerate(voicing[2:]):  # soft rolled upper chord tones
                notes.append((b + 2 + i * 0.08, m, .27, 2, piano))
        notes += [(b0 + b, m, v, 2, piano) for b, m, v in tune[c]]
    return render(56, 64, notes, 7, 0.45)


def autumn():
    """D minor, 50 BPM, 3/4 (slow waltz): lower, darker piano over a warm string pad. 8 chords x 2 bars
    → 57.6 s."""
    chords = [
        [38, 45, 53, 57, 64],  # Dm9
        [34, 41, 50, 57],      # Bbmaj7
        [41, 48, 52, 57],      # Fmaj7
        [36, 43, 52, 55, 62],  # Cadd9
        [43, 50, 53, 58],      # Gm7
        [41, 50, 53, 57, 60],  # Dm7/F
        [34, 46, 53, 57, 62],  # Bbmaj7
        [33, 45, 52, 57, 62],  # Asus4 (bar 16 resolves to A, see below)
    ]
    tune = [
        [(1, 69, .5), (2, 72, .45), (3, 74, .55), (5, 72, .4)],
        [(0, 70, .5), (2, 69, .4), (3, 65, .45)],
        [(1, 69, .5), (2, 67, .4), (3, 65, .45), (4, 64, .4)],
        [(0, 67, .5), (3, 62, .4), (4, 64, .45)],
        [(1, 65, .45), (2, 67, .45), (3, 70, .55), (5, 69, .4)],
        [(0, 69, .5), (3, 65, .4), (4, 62, .4)],
        [(0, 65, .45), (2, 62, .4), (3, 67, .5), (5, 65, .4)],
        [(0, 64, .5), (3, 61, .4), (4, 64, .45)],  # C# then E lead back to D minor
    ]
    notes = []
    for c, chord in enumerate(chords):
        b0 = c * 6
        notes += [(b0, m, .15, 5.7, pad) for m in chord[1:]]  # pad holds the chord
        for bar in range(2):
            b = b0 + bar * 3
            voicing = chord if not (c == 7 and bar == 1) else [33, 45, 52, 57, 61]  # Asus4 → A
            notes.append((b, voicing[0], .4, 3, piano))  # bass
            notes.append((b + 1, voicing[1], .25, 2, piano))
            for i, m in enumerate(voicing[2:]):
                notes.append((b + 2 + i * 0.1, m, .22, 1, piano))
    notes += melody(tune, 6, piano, 2)
    return render(50, 48, notes, 8, 0.6)


def winter():
    """E major (Lydian colour), 48 BPM, 4/4: sparse high celesta over a low sustained pad, long reverb.
    6 chords x 2 bars → 60 s."""
    chords = [
        [40, 47, 54, 56, 63],  # Emaj9
        [37, 44, 52, 56, 59],  # C#m7
        [33, 45, 52, 56, 63],  # Amaj7#11
        [44, 51, 54, 59, 63],  # G#m7
        [42, 49, 52, 57, 64],  # F#m7
        [35, 47, 52, 54, 59],  # Bsus4
    ]
    tune = [
        [(0, 83, .5), (1.5, 80, .4), (3, 78, .4), (4, 75, .45)],
        [(0, 76, .45), (2, 80, .45), (4, 83, .5), (6, 85, .4)],
        [(0, 81, .45), (1.5, 87, .35), (3, 85, .45), (4, 80, .45), (6, 76, .4)],
        [(0, 78, .45), (2, 75, .4), (4, 80, .5), (6, 83, .4)],
        [(0, 81, .45), (2, 85, .45), (4, 88, .45), (6, 85, .4)],
        [(0, 83, .45), (2, 78, .4), (4, 76, .45), (6, 78, .4)],
    ]
    notes = []
    for c, chord in enumerate(chords):
        notes += [(c * 8, m, .18, 7.7, pad) for m in chord]
        notes += [(c * 8 + b - 0.5, m - 12, v * 0.35, 1, celesta) for b, m, v in tune[c][1::2]]  # soft echo below
    notes += melody(tune, 8, celesta, 4)
    return render(48, 48, notes, 9, 0.9)


def spring():
    """G major, 72 BPM, 4/4: rolling harp arpeggios in eighths under a light, higher piano tune.
    8 chords x 2 bars → 53.3 s."""
    chords = [
        [43, 50, 54, 57, 62],  # Gmaj7(9)
        [40, 47, 54, 55, 59],  # Em9
        [36, 43, 52, 55, 59],  # Cmaj7
        [38, 45, 50, 52, 57],  # Dsus2
        [35, 42, 50, 54, 57],  # Bm7
        [40, 47, 50, 55, 59],  # Em7
        [45, 52, 55, 60, 64],  # Am7
        [38, 45, 50, 55, 57],  # Dsus4 (bar 16 resolves to D, see below)
    ]
    tune = [
        [(0, 74, .5), (2, 78, .5), (3, 76, .45), (4, 74, .5), (6, 71, .45)],
        [(0, 71, .45), (2, 74, .5), (4, 79, .55), (6, 78, .45)],
        [(0, 76, .5), (2, 72, .45), (3, 74, .45), (4, 76, .5), (6, 79, .45)],
        [(0, 76, .5), (2, 74, .45), (4, 69, .45), (6, 71, .4)],
        [(0, 74, .5), (2, 78, .5), (3, 81, .5), (4, 78, .45), (6, 76, .4)],
        [(0, 74, .45), (2, 71, .4), (4, 79, .5), (6, 76, .45)],
        [(0, 72, .5), (2, 76, .5), (4, 79, .5), (5, 81, .45), (6, 76, .45)],
        [(0, 74, .5), (2, 72, .45), (5, 76, .4), (6, 78, .45)],  # F# leads back to the opening D
    ]
    notes = []
    for c, chord in enumerate(chords):
        for bar in range(2):
            b = c * 8 + bar * 4
            voicing = chord if not (c == 7 and bar == 1) else [38, 45, 50, 54, 57]  # Dsus4 → D
            for k, i in enumerate([0, 1, 2, 3, 4, 3, 2, 1]):  # up and back down
                notes.append((b + k * 0.5, voicing[i], .35 if k == 0 else .22, 3 if k == 0 else 1.5, harp))
    notes += melody(tune, 8, piano, 2)
    return render(72, 64, notes, 10, 0.45)


# --- effects ----------------------------------------------------------------------------------------
# Rendered at FX_RATE. Most of them add up many tiny events (blades of grass, bubbles, drops, sparks)
# rather than shaping one burst of noise: that is what keeps two variants, or two seconds, apart.
def secs(dur):
    return np.arange(int(dur * FX_RATE)) / FX_RATE


def env(t, attack, decay):
    return np.minimum(np.maximum(t, 0.0) / attack, 1.0) * np.exp(-np.maximum(t, 0.0) / decay)


def bump(t, at, before, after):
    """Swell peaking at `at`: gaussian rise, then exponential-like fall."""
    d = t - at
    return np.where(d < 0, np.exp(-(d / before) ** 2), np.exp(-np.maximum(d, 0.0) / after))


def band(x, lo, hi, order=2):
    """Band-pass x between lo and hi Hz in the frequency domain (circular, so a loop stays a loop)."""
    f = np.maximum(np.fft.rfftfreq(len(x), 1 / FX_RATE), 1e-3)
    gain = 1 / np.sqrt((1 + (lo / f) ** (2 * order)) * (1 + (f / hi) ** (2 * order)))
    return np.fft.irfft(np.fft.rfft(x) * gain, len(x))


def hiss(rng, n, lo, hi, order=2):
    """Noise between lo and hi Hz, RMS 1."""
    x = band(rng.normal(0, 1, n), lo, hi, order)
    return x / np.sqrt(np.mean(x ** 2))


def place(mix, at, sound):
    """Adds `sound` into the loop `mix` from sample `at`, wrapping past the end."""
    np.add.at(mix, (at + np.arange(len(sound))) % len(mix), sound)


def put(mix, at, sound):
    """Adds `sound` into the one-shot `mix` from `at` seconds, cut at the end."""
    i = max(int(at * FX_RATE), 0)
    m = min(len(sound), len(mix) - i)
    if m > 0:
        mix[i:i + m] += sound[:m]


def modes(t, parts, rng=None, attack=0.0004):
    """Struck body: sum of (Hz, amplitude, decay s) damped sines."""
    out = np.zeros_like(t)
    for f, a, d in parts:
        out += a * np.exp(-t / d) * np.sin(2 * np.pi * f * t + (rng.uniform(0, 2 * np.pi) if rng else 0.0))
    return out * np.minimum(t / attack, 1.0)


def grains(rng, lo, hi, decay, count=48):
    """A stock of short noise ticks (peak 1) to scatter, their pitch spread between lo and hi Hz."""
    out = []
    for _ in range(count):
        t = secs(decay * rng.uniform(4, 7))
        fc = np.exp(rng.uniform(np.log(lo), np.log(hi)))
        g = band(rng.normal(0, 1, len(t)), fc * 0.6, min(fc * 1.7, 18000)) * env(t, decay * 0.12, decay)
        out.append(g / np.max(np.abs(g)))
    return out


def bubble(rng, radius_mm, amp=1.0):
    """An air bubble closing under water: a damped sine at Minnaert's frequency (3.3 kHz·mm), rising as
    it nears the surface."""
    f = 3300.0 / radius_mm
    damp = 0.13 / radius_mm * 1000 + 0.0072 * (radius_mm / 1000) ** -1.5
    t = secs(min(5.0 / damp, 0.25))
    rise = rng.uniform(0.0, 0.12) * damp
    phase = 2 * np.pi * f * (t + rise * t * t / 2)
    return amp * np.sin(phase) * np.exp(-damp * t) * np.minimum(t / 0.0006, 1.0)


def bubbles(rng, mix, times, small, big, amp, loop=False):
    """Scatters bubbles of small..big mm (mostly small ones) at the given seconds."""
    for at in times:
        r = small * (big / small) ** (rng.random() ** 1.8)
        b = bubble(rng, r, amp * rng.uniform(0.25, 1.0) * (r / big) ** 0.35)
        if loop:
            place(mix, int(at * FX_RATE), b)
        else:
            put(mix, at, b)


# --- footsteps: 0.35 s, heel then toe -------------------------------------------------------------------
def step_grass(rng):
    """Turf: a soft dull heel, then blades brushing and folding under the roll of the foot."""
    t = secs(0.35)
    toe = rng.uniform(0.07, 0.1)
    out = modes(t, [(rng.uniform(75, 95), 0.3, 0.025), (rng.uniform(150, 200), 0.22, 0.016)], attack=0.004)
    out += hiss(rng, len(t), 180, 900) * env(t, 0.004, 0.026) * 0.24
    out += hiss(rng, len(t), 200, 1300) * env(t - toe, 0.008, 0.028) * (t > toe) * 0.16
    out += hiss(rng, len(t), 1800, 7500, 1) * (bump(t, 0.02, 0.012, 0.03) + 0.8 * bump(t, toe + 0.015, 0.02, 0.045)) * 0.05
    stock = grains(rng, 1500, 8000, 0.0025)
    for at in np.concatenate([rng.gamma(2.0, 0.012, 45), toe + rng.gamma(2.0, 0.02, 60)]):
        put(out, at, stock[rng.integers(len(stock))] * 0.16 * rng.random() ** 2)
    return out


def step_snow(rng):
    """Fresh snow: a muffled press, and the packed crystals giving way in a dense creaking crunch."""
    t = secs(0.42)
    out = modes(t, [(rng.uniform(70, 90), 0.4, 0.03)], attack=0.006)
    press = bump(t, 0.05, 0.03, 0.07) + 0.75 * bump(t, rng.uniform(0.15, 0.18), 0.035, 0.05)
    out += hiss(rng, len(t), 350, 1700) * press * 0.12 + hiss(rng, len(t), 2000, 9000, 1) * press * 0.035
    stock = grains(rng, 900, 5500, 0.003)
    at, rate = 0.012, rng.uniform(210, 270)  # crystals break almost regularly: that is the creak
    while at < 0.3:
        level = np.interp(at, t, press)
        put(out, at, stock[rng.integers(len(stock))] * 0.55 * level * rng.uniform(0.3, 1.0))
        at += rng.gamma(5.0, 0.2) / (rate * (1 - 0.9 * at))
    return out


def step_sand(rng):
    """Dry sand: no knock, just grains sliding under the heel and pushed back by the toe."""
    t = secs(0.38)
    toe = rng.uniform(0.11, 0.14)
    slide = bump(t, 0.03, 0.016, 0.04) + 0.7 * bump(t, toe, 0.03, 0.06)
    out = hiss(rng, len(t), 700, 5200, 1) * slide * 0.13
    out += hiss(rng, len(t), 120, 420) * bump(t, 0.02, 0.012, 0.03) * 0.2
    stock = grains(rng, 2500, 10000, 0.0012)
    for at in rng.uniform(0.0, 0.3, 160):
        put(out, at, stock[rng.integers(len(stock))] * 0.12 * np.interp(at, t, slide) * rng.random())
    return out


def step_wood(rng):
    """Deck planks: the board's hollow knock under the heel, a lighter one under the toe, a hint of creak."""
    t = secs(0.35)
    f = rng.uniform(0.92, 1.1)
    board = [(118, 0.4, 0.05), (187, 0.7, 0.045), (276, 0.7, 0.036), (415, 0.6, 0.027), (640, 0.4, 0.018),
             (980, 0.25, 0.012), (1530, 0.15, 0.007)]
    hit = modes(t, [(m * f * rng.uniform(0.97, 1.03), a * rng.uniform(0.6, 1.2), d) for m, a, d in board], rng)
    hit += hiss(rng, len(t), 600, 4000, 1) * env(t, 0.0005, 0.004) * 0.3
    out = hit.copy()
    put(out, rng.uniform(0.075, 0.1), hit * rng.uniform(0.3, 0.45))
    creak = np.zeros_like(t)
    at = 0.05
    while at < 0.2:  # stick-slip: a slow train of tiny knocks
        put(creak, at, modes(secs(0.02), [(820 * f, 1.0, 0.004), (1370 * f, 0.6, 0.003)]))
        at += rng.uniform(0.008, 0.013)
    return out + creak * 0.05


def step_stone(rng):
    """Rock and masonry: a short hard click of the claw, a dull thud, a little grit."""
    t = secs(0.3)
    click = [(rng.uniform(1500, 2100), 0.5, 0.005), (rng.uniform(2600, 3400), 0.35, 0.0035),
             (rng.uniform(4200, 5600), 0.2, 0.002)]
    hit = modes(t, click, rng, 0.0002) + hiss(rng, len(t), 900, 7000, 1) * env(t, 0.0003, 0.004) * 0.35
    hit += modes(t, [(rng.uniform(150, 190), 0.22, 0.016), (rng.uniform(300, 380), 0.25, 0.012)], attack=0.001)
    out = hit.copy()
    put(out, rng.uniform(0.06, 0.085), hit * rng.uniform(0.35, 0.5))
    stock = grains(rng, 2500, 9000, 0.0015)
    for at in rng.gamma(2.0, 0.035, 22):
        put(out, at, stock[rng.integers(len(stock))] * 0.13 * rng.random())
    return out


# --- moves ------------------------------------------------------------------------------------------
def wing_beat(rng, dur, low=1.0):
    """One stroke of a hen's wing: the push of air, the rustle of the feathers, their tips flicking last."""
    t = secs(dur)
    x = t / dur
    push = np.sin(np.pi * np.clip(x / 0.75, 0, 1)) ** 2
    out = band(rng.normal(0, 1, len(t)), 70, 320) * 3.0 * push * low
    out += hiss(rng, len(t), 500, 2600, 1) * push ** 1.5 * 0.3
    flutter = 0.6 + 0.4 * np.sin(2 * np.pi * rng.uniform(75, 110) * t)
    out += hiss(rng, len(t), 2500, 8500, 1) * push ** 2 * flutter * 0.12
    tips = grains(rng, 1500, 6000, 0.003, 12)
    for g in tips[:6]:
        put(out, dur * rng.uniform(0.45, 0.8), g * rng.uniform(0.15, 0.45))
    return out


def flap(rng):
    """Wing beat in the air: two or three quick strokes, fading."""
    out = np.zeros(int(0.42 * FX_RATE))
    at = 0.0
    for a in (1.0, rng.uniform(0.6, 0.8), rng.uniform(0.3, 0.5)):
        put(out, at, wing_beat(rng, rng.uniform(0.1, 0.13)) * a)
        at += rng.uniform(0.095, 0.12)
    return out


def jump(rng):
    """Take-off: the claws push off the ground, then one strong wing stroke."""
    out = np.zeros(int(0.42 * FX_RATE))
    t = secs(0.12)
    put(out, 0, modes(t, [(rng.uniform(80, 95), 0.7, 0.03)], attack=0.003) + hiss(rng, len(t), 300, 2200) * env(t, 0.002, 0.025) * 0.3)
    stock = grains(rng, 1500, 7000, 0.002)
    for at in rng.gamma(2.0, 0.015, 40):
        put(out, at, stock[rng.integers(len(stock))] * 0.2 * rng.random())
    put(out, 0.05, wing_beat(rng, rng.uniform(0.2, 0.24)) * 0.75)
    return out


def land(rng):
    """Touch-down: the body's soft thud and a shake of feathers (audio.gd adds the ground's own step)."""
    t = secs(0.5)
    f = rng.uniform(70, 82) * np.exp(-t / 0.12) + rng.uniform(42, 50)
    out = np.sin(2 * np.pi * np.cumsum(f) / FX_RATE) * env(t, 0.004, 0.08)
    out += modes(t, [(rng.uniform(140, 175), 0.35, 0.03)], attack=0.003)
    out += hiss(rng, len(t), 150, 900) * env(t, 0.003, 0.045) * 0.35
    for at, a in [(0.05, 0.3), (0.14, 0.2), (0.22, 0.1)]:
        put(out, at + rng.uniform(-0.01, 0.01), wing_beat(rng, 0.11, 0.3) * a)
    return out


def splash(rng):
    """Falling into the water: the slap, the cavity's deep gulp, spray going up and pattering back."""
    t = secs(1.5)
    out = hiss(rng, len(t), 300, 5000, 1) * env(t, 0.003, 0.05) * 0.5
    out += hiss(rng, len(t), 500, 3500, 1) * bump(t, 0.16, 0.06, 0.2) * 0.2
    out += hiss(rng, len(t), 3000, 11000, 1) * bump(t, 0.2, 0.08, 0.28) * 0.06
    f = np.interp(t, [0, 0.07, 0.25], [95, 130, 260])
    out += np.sin(2 * np.pi * np.cumsum(f) / FX_RATE) * bump(t, 0.08, 0.035, 0.05) * 0.6
    bubbles(rng, out, 0.05 + rng.gamma(2.0, 0.11, 130), 0.9, 9.0, 0.3)
    stock = grains(rng, 1800, 8000, 0.002)
    for at in 0.2 + rng.gamma(2.5, 0.13, 90):
        put(out, at, stock[rng.integers(len(stock))] * 0.13 * rng.random())
    return out * np.minimum((t[-1] - t) / 0.3, 1.0)


def stroke(rng):
    """Swimming: one paddling stroke, a swirl of water pushed back and a few bubbles."""
    t = secs(0.75)
    at = rng.uniform(0.14, 0.18)
    out = hiss(rng, len(t), 180, 900) * bump(t, at, 0.07, 0.12) * 0.25
    out += hiss(rng, len(t), 900, 4500, 1) * bump(t, at + 0.06, 0.06, 0.1) * 0.07
    bubbles(rng, out, at + rng.uniform(-0.1, 0.22, 38), 1.3, 10.0, 0.3)
    return out * np.minimum(t / 0.02, 1.0) * np.minimum((t[-1] - t) / 0.15, 1.0)


# --- thunder ----------------------------------------------------------------------------------------
def thunder(rng, dur, dist, branches):
    """A strike `dist` m away. The bolt is a crooked channel 5 km high with branches; every stretch of
    it cracks at once, but is heard later the further it is, duller (the air soaks up the highs) and
    fainter: the near foot of the bolt makes the clap, all the rest the roll. Then the hills echo."""
    lines = [(np.array([dist, 0.0, 0.0]), 5000.0, 1.0)]
    for _ in range(branches):
        lines.append((np.array([dist + rng.normal(0, 400), rng.normal(0, 400), rng.uniform(800, 3500)]), rng.uniform(800, 2500), 0.45))
    n = int(dur * FX_RATE)
    edges = np.geomspace(dist * 0.9, dist + 9000, 9)
    # Each stretch cracks with a pressure wave shaped like an N, 2 to 11 ms long.
    lengths = [int(ms * FX_RATE / 1000) for ms in (2.0, 3.1, 4.7, 7.3, 11.0)]
    layers = np.zeros((len(edges), len(lengths), n))
    for foot, length, loud in lines:
        # Crooked at two scales: 200 m bends (they make the claps and lulls) and 4 m kinks.
        m = int(length / 4)
        bends = np.repeat(rng.normal(0, 0.9, (m // 50 + 1, 3)), 50, axis=0)[:m]
        steps = bends + rng.normal(0, 0.7, (m, 3)) + [0, 0, 1.0]
        steps *= 4 / np.linalg.norm(steps, axis=1)[:, None]
        pos = foot + np.cumsum(steps, axis=0)
        pos[:, 2] = np.abs(pos[:, 2])
        r = np.linalg.norm(pos, axis=1)
        # A stretch seen side-on arrives all at once (loud), end-on it is drawn out (faint).
        side = 1 - np.abs(np.sum(pos * steps, axis=1) / (4 * r))
        amp = loud * rng.uniform(0.3, 1.0, m) * (0.15 + side ** 2) / r ** 1.6
        i = ((r - dist * 0.93) / 343.0 * FX_RATE).astype(int)
        ok = (i >= 0) & (i < n)
        where = (np.searchsorted(edges, r[ok]).clip(0, len(edges) - 1), rng.integers(0, len(lengths), ok.sum()), i[ok])
        np.add.at(layers, where, amp[ok])
    out = np.zeros(n)
    for edge, waves in zip(edges, layers):
        x = sum(np.convolve(w, np.linspace(1, -1, m), mode="full")[:n] / m ** 0.5 for w, m in zip(waves, lengths))
        out += band(x, 25, np.clip(2.2e6 / edge, 180, 9000), 1)
    first = max(np.argmax(np.abs(out) > 0.02 * np.max(np.abs(out))) - 200, 0)
    out = np.concatenate([out[first:], np.zeros(first)])  # the wait before the thunder is weather.gd's
    out /= np.max(np.abs(out))
    if dist < 1500:  # close by, the air tears before it booms: a volley of sharp cracks
        for at, a in [(0.004, 1.0)] + [(rng.gamma(1.6, 0.13), rng.uniform(0.15, 0.7)) for _ in range(16)]:
            t = secs(0.5)
            tear = hiss(rng, len(t), 500, 7000, 1) * env(t, 0.0008, rng.uniform(0.012, 0.06))
            put(out, at, tear * a * 0.55)
    # Echoes off the hills and the cloud base, duller and duller.
    t = secs(dur)
    size = 2 ** int(np.ceil(np.log2(2 * n)))
    tail = band(rng.normal(0, 1, n), 30, 320, 1) * np.exp(-t / 1.1) * np.minimum(t / 0.25, 1.0)
    tail /= np.sqrt(np.sum(tail ** 2))
    wet = np.fft.irfft(np.fft.rfft(out, size) * np.fft.rfft(tail, size), size)[:n]
    out += wet * 0.55
    return out * np.minimum((t[-1] - t) / (dur * 0.3), 1.0) ** 1.5


# --- ambience (ambience.gd): loops are built circularly, like the music, so they never click -----------
def voice(rng, t, f0, formants, tilt=1.0, breath=0.1):
    """Animal call: harmonics of a gliding f0 (array), each weighted as it goes by the formants
    (Hz, bandwidth, gain; Hz may be an array, the mouth opening), with a breathy, unsteady throat."""
    shake = np.convolve(rng.normal(0, 1, len(t) + 800), np.hanning(800), mode="valid")[:len(t)]
    f0 = f0 * (1 + 0.012 * shake / np.std(shake))
    phase = 2 * np.pi * np.cumsum(f0) / FX_RATE
    out = np.zeros_like(t)
    for n in range(1, int(7000 / np.min(f0))):
        f = n * f0
        gain = sum(g / (1 + ((f - fc) / bw) ** 2) for fc, bw, g in formants)
        out += gain * n ** -tilt * np.sin(n * phase + rng.uniform(0, 2 * np.pi)) * (f < 9000)
    out /= np.max(np.abs(out))
    air = sum(hiss(rng, len(t), np.mean(fc) * 0.75, np.mean(fc) * 1.3) * g for fc, _, g in formants)
    return out + air / np.max(np.abs(air)) * breath


def far(x, metres):
    """`x` heard from further off: fainter, duller, and smeared by the ground and the trees."""
    y = band(np.concatenate([x, np.zeros(int(0.35 * FX_RATE))]), 60, 120000 / metres, 1)
    rng = np.random.default_rng(len(x))
    tail = rng.normal(0, 1, int(0.3 * FX_RATE)) * np.exp(-secs(0.3) / 0.07) * 0.012
    tail[0] = 1.0
    size = len(y) + len(tail)
    y = np.fft.irfft(np.fft.rfft(y, size) * np.fft.rfft(tail, size), size)
    return y * 10.0 / metres


def water_lap():
    """Lake shore, 24 s loop: uneven little waves slapping the bank, running up with a fizz, draining
    back through the pebbles in a gurgle of bubbles. It starts between two waves."""
    rng = np.random.default_rng(600)
    dur = 24.0
    n = int(dur * FX_RATE)
    t = np.arange(n) / FX_RATE
    slosh, fizz = np.zeros(n), np.zeros(n)
    mix = np.zeros(n)
    at = 0.9
    while at < dur - 1.0:
        a = rng.uniform(0.35, 1.0)
        up = rng.uniform(0.16, 0.3)
        slosh += a * bump(t, at, up, rng.uniform(0.3, 0.5))
        fizz += a * bump(t, at + rng.uniform(0.2, 0.35), 0.2, rng.uniform(0.35, 0.6))
        bubbles(rng, mix, at + rng.gamma(2.5, 0.16, int(45 * a)), 1.2, 9.0, 0.5 * a, loop=True)
        at += rng.uniform(1.1, 2.3)
    bubbles(rng, mix, rng.uniform(0, dur, 130), 1.5, 8.0, 0.16, loop=True)  # between the waves
    lilt = 0.75 + 0.25 * hiss(rng, n, 2, 14)  # the water's own turbulence
    mix += hiss(rng, n, 160, 850) * slosh * lilt * 0.3
    mix += hiss(rng, n, 900, 3500, 1) * (slosh ** 2 * 0.09 + fizz * 0.04)
    mix += hiss(rng, n, 3500, 11000, 1) * fizz * 0.028
    return mix + hiss(rng, n, 150, 700) * 0.018


def bell():
    """One toll of a small village bell (~G4): hum, prime, minor-third tierce, quint, nominal and the
    inharmonic upper partials, each a pair beating slowly, struck with a dull clang. Not played yet, so
    kept short and at the music's rate."""
    rng = np.random.default_rng(700)
    t = np.arange(int(5.0 * RATE)) / RATE
    f0 = 392.0
    out = np.zeros_like(t)
    for r, a, d in [(0.5, 0.45, 2.8), (1.0, 0.8, 1.9), (1.183, 0.6, 1.6), (1.506, 0.25, 1.0), (2.0, 0.75, 1.2),
                    (2.514, 0.25, 0.7), (2.662, 0.2, 0.6), (3.011, 0.3, 0.5), (4.166, 0.2, 0.32), (5.433, 0.12, 0.2),
                    (6.796, 0.08, 0.13), (8.215, 0.05, 0.09)]:
        beat = rng.uniform(0.4, 1.4)
        for f, k in [(f0 * r, 1.0), (f0 * r + beat, 0.6)]:
            out += k * a * np.exp(-t / d) * np.sin(2 * np.pi * f * t + rng.uniform(0, 2 * np.pi))
    clang = np.diff(rng.normal(0, 1, len(t) + 1)) * np.exp(-t / 0.006) * 0.5
    return (out + clang) * np.minimum(t / 0.001, 1.0) * np.minimum((t[-1] - t) / 0.5, 1.0)


def forge():
    """Smithy, 20 s loop: heats of hammer blows on the anvil, never two alike, the hammer bouncing on the
    face between them; the bellows and the hearth in the pauses."""
    rng = np.random.default_rng(800)
    dur = 20.0
    n = int(dur * FX_RATE)
    t = np.arange(n) / FX_RATE
    mix = hiss(rng, n, 60, 380) * 0.01 * (1 + 0.3 * np.sin(2 * np.pi * 3 * t / dur))
    pump = sum(bump(t, at, 0.35, 0.3) for at in (6.7, 8.0, 16.0, 17.3, 18.6))
    mix += hiss(rng, n, 200, 1300, 1) * pump * 0.022
    sparks = grains(rng, 1500, 7000, 0.002)
    for at in rng.uniform(0, dur, 90):
        place(mix, int(at * FX_RATE), sparks[rng.integers(len(sparks))] * 0.05 * rng.random() ** 2 * (1 + 2 * np.interp(at, t, pump)))
    tt = secs(1.4)
    anvil = [(1135, 0.5, 0.42), (1862, 0.8, 0.36), (2790, 0.75, 0.27), (3415, 0.35, 0.2), (4480, 0.4, 0.15),
             (5630, 0.25, 0.1), (7120, 0.18, 0.07), (8900, 0.1, 0.045)]

    def blow(at, vel, iron):
        """`iron`: 1 = on the hot work (dull, short), 0 = on the bare anvil face (it rings)."""
        parts = []
        for f, a, d in anvil:  # where the hammer falls decides which modes ring; each is a beating pair
            a *= rng.uniform(0.35, 1.0) * vel ** (1 + f / 6000)
            d *= 1 - 0.55 * iron
            parts += [(f, a, d), (f * (1 + rng.uniform(0.0008, 0.002)), a * 0.6, d)]
        hit = modes(tt, parts, rng, 0.0003) * (0.36 - 0.1 * iron)
        hit += hiss(rng, len(tt), 300, 2600, 1) * env(tt, 0.0005, 0.011) * vel * (0.12 + 0.2 * iron)
        hit += modes(tt, [(182, 0.22 * vel, 0.03), (310, 0.15 * vel, 0.02)], attack=0.001)
        place(mix, int(at * FX_RATE), hit)

    for start, blows in [(0.25, 8), (9.7, 9)]:
        at = start
        for k in range(blows):
            blow(at + rng.normal(0, 0.012), rng.uniform(0.75, 1.0), rng.uniform(0.6, 1.0))
            if rng.random() < 0.45:  # the hammer left to bounce on the face
                blow(at + 0.27, 0.3, 0.1)
                blow(at + 0.42, 0.17, 0.0)
            at += rng.uniform(0.6, 0.68)
    return mix


def cowbells():
    """Pasture, 30 s loop: four cows' bells of beaten iron, clonking by fits as each one grazes or tosses
    her head, two lows and the odd snort."""
    rng = np.random.default_rng(900)
    dur = 30.0
    n = int(dur * FX_RATE)
    mix = np.zeros(n)
    tt = secs(0.7)
    for f0, metres, fits in [(438, 11, (1.0, 9.3, 21.0)), (562, 15, (4.6, 15.2, 25.5)), (655, 24, (7.6, 18.4)), (820, 34, (2.6, 12.4, 23.2))]:
        shell = [(1.0, 1.0, 0.16), (1.52, 0.75, 0.13), (2.07, 0.6, 0.11), (2.71, 0.45, 0.08), (3.46, 0.35, 0.06),
                 (4.62, 0.25, 0.045), (6.1, 0.15, 0.03), (7.9, 0.08, 0.02)]
        for fit in fits:
            at = fit
            for _ in range(rng.integers(5, 12)):
                vel = rng.uniform(0.2, 1.0)
                parts = [(f0 * r * rng.uniform(0.997, 1.003), a * rng.uniform(0.4, 1.0) * vel ** (1 + r / 5), d) for r, a, d in shell]
                clonk = modes(tt, parts, rng, 0.0006) + hiss(rng, len(tt), 700, 4500, 1) * env(tt, 0.0004, 0.004) * 0.25 * vel
                place(mix, int(at * FX_RATE), far(clonk, metres))
                at += rng.choice([rng.uniform(0.13, 0.22), rng.uniform(0.3, 0.75)], p=[0.45, 0.55])
    for at, base, length, metres in [(11.2, 112, 2.1, 20), (27.2, 98, 1.7, 34)]:
        t = secs(length)
        x = t / length
        f0 = base * np.interp(x, [0, 0.15, 0.6, 1], [0.82, 1.0, 1.12, 0.8])
        open_ = np.interp(x, [0, 0.25, 0.8, 1], [0, 1, 0.9, 0.2])  # "mm" opening into "oooh"
        moo = voice(rng, t, f0, [(260 + 190 * open_, 90, 1.0), (640 + 260 * open_, 130, 0.5 * open_), (2300, 350, 0.08)], 0.7, 0.05)
        moo *= np.minimum(x / 0.12, 1.0) * np.minimum((1 - x) / 0.22, 1.0) * (0.35 + 0.65 * open_)
        place(mix, int(at * FX_RATE), far(moo, metres) * 1.3)
    for at in (6.3, 20.1):
        t = secs(0.45)
        place(mix, int(at * FX_RATE), far(hiss(rng, len(t), 300, 2200, 1) * bump(t, 0.1, 0.05, 0.09), 18) * 0.12)
    return mix + hiss(rng, n, 200, 1500, 1) * 0.0008


def sheep():
    """Flock, 30 s loop: ewes and a lamb bleating to one another, near and far, each with her own voice,
    over the tearing of grass and one small bell."""
    rng = np.random.default_rng(1000)
    dur = 30.0
    n = int(dur * FX_RATE)
    mix = np.zeros(n)
    # at (s), pitch (Hz), length (s), metres, quaver (Hz)
    for at, pitch, length, metres, quaver in [
            (1.2, 205, 0.95, 11, 9.5), (4.4, 430, 0.6, 16, 12.5), (6.0, 180, 1.1, 26, 8.5), (10.3, 210, 0.75, 12, 9.8),
            (13.5, 445, 0.7, 15, 12.0), (14.6, 200, 1.05, 13, 9.3), (19.4, 235, 0.85, 32, 10.5), (22.9, 178, 1.2, 22, 8.2),
            (26.6, 415, 0.5, 18, 13.0)]:
        t = secs(length)
        x = t / length
        shake = np.sin(2 * np.pi * np.cumsum(quaver * (1 + 0.15 * np.sin(2 * np.pi * 1.7 * t))) / FX_RATE)
        grow = np.interp(x, [0, 0.15, 0.4, 1], [0, 0.4, 1, 0.8])  # steady "m", then the bleat proper
        f0 = pitch * np.interp(x, [0, 0.12, 0.5, 1], [0.86, 1.05, 1.0, 0.84]) * (1 + 0.045 * shake * grow)
        size = (pitch / 200) ** 0.35  # a lamb's throat is shorter
        mouth = np.interp(x, [0, 0.14, 0.9, 1], [0.15, 1, 0.85, 0.3])
        call = voice(rng, t, f0, [((420 + 330 * mouth) * size, 130, 1.0), ((1150 + 350 * mouth) * size, 190, 0.8 * mouth),
                                  (2650 * size, 320, 0.45 * mouth), (3700 * size, 450, 0.2 * mouth)], 0.35, 0.16)
        call *= (1 - 0.42 * grow * (0.5 + 0.5 * shake)) * np.minimum(x / 0.07, 1.0) * np.minimum((1 - x) / 0.18, 1.0) * (0.3 + 0.7 * mouth)
        place(mix, int(at * FX_RATE), far(call, metres) * rng.uniform(0.85, 1.1))
    blades = grains(rng, 1500, 6000, 0.004)
    for at in np.arange(0.4, dur, 0.85):  # grazing: a rip of a few blades, chewing between
        if rng.random() < 0.7:
            for k in rng.uniform(0, 0.11, 9):
                place(mix, int((at + rng.uniform(-0.1, 0.1) + k) * FX_RATE), blades[rng.integers(len(blades))] * 0.045 * rng.random())
    tt = secs(0.45)
    for start in (3.0, 11.8, 24.6):
        at = start
        for _ in range(rng.integers(4, 9)):
            ring = modes(tt, [(1480 * r, a * rng.uniform(0.5, 1), d) for r, a, d in [(1, 1.0, 0.11), (1.58, 0.5, 0.08), (2.31, 0.4, 0.06), (3.4, 0.2, 0.04)]], rng)
            place(mix, int(at * FX_RATE), far(ring, 24) * rng.uniform(0.15, 0.4))
            at += rng.uniform(0.14, 0.5)
    return mix


def campfire():
    """Campfire, 24 s loop: flames licking and breathing, sap hissing, and crackles of every size, most of
    them tiny, in bursts as a log gives way; now and then a knot snaps. It starts in a lull."""
    rng = np.random.default_rng(1100)
    dur = 24.0
    n = int(dur * FX_RATE)
    t = np.arange(n) / FX_RATE
    calm = 0.5 - 0.5 * np.cos(2 * np.pi * t / dur)  # 0 at the loop's seam
    breath = np.clip(0.8 + 0.3 * hiss(rng, n, 0.15, 0.9), 0.2, 2.0) * (0.55 + 0.45 * calm)
    lick = np.clip(0.8 + 0.3 * hiss(rng, n, 3, 11), 0.0, 2.5)  # flames flutter several times a second
    mix = hiss(rng, n, 45, 260) * breath * lick * 0.05 + hiss(rng, n, 250, 1100, 1) * breath * lick * 0.026
    mix += hiss(rng, n, 3000, 10000, 1) * breath * 0.0035
    for at in (5.0, 14.2, 18.8):  # sap boiling out
        mix += hiss(rng, n, 4500, 12000, 1) * bump(t, at, 0.25, rng.uniform(0.4, 0.9)) * 0.012
    ticks = grains(rng, 1800, 9000, 0.0011, 96)
    pops = grains(rng, 700, 3800, 0.0045, 64)
    times = list(rng.uniform(0, dur, 420))
    for _ in range(26):  # bursts
        times += list(rng.uniform(1.0, dur - 1.0) + rng.exponential(0.12, rng.integers(5, 22)))
    for at in times:
        a = min(0.035 * rng.pareto(1.5) + 0.02, 0.6)
        g = pops if a > 0.13 and rng.random() < 0.7 else ticks
        place(mix, int(at * FX_RATE), g[rng.integers(len(g))] * a)
    tt = secs(0.2)
    for at in (3.4, 9.1, 12.6, 20.3):  # knots
        snap = hiss(rng, len(tt), 1000, 9000, 1) * env(tt, 0.0003, 0.006) * 0.3
        snap += modes(tt, [(rng.uniform(190, 260), 0.35, 0.018), (rng.uniform(480, 700), 0.3, 0.01), (rng.uniform(1300, 1900), 0.25, 0.005)], rng)
        place(mix, int(at * FX_RATE), snap * rng.uniform(0.6, 1.0))
    return mix


# --- weather and wind: stereo "beds" (bed.gd), faded in and out so that two copies overlap seamlessly ----
def creak(rng, n, lo, hi, amp):
    """A dry hinge: stick and slip, a train of clicks whose rate wanders between `lo` and `hi` per second,
    ringing in the wood."""
    t = np.arange(n) / FX_RATE
    rate = np.interp(t, np.linspace(0, t[-1], 7), rng.uniform(lo, hi, 7))
    phase = np.cumsum(rate) / FX_RATE
    clicks = np.diff(np.floor(phase), prepend=0.0) * rng.uniform(0.5, 1.0, n)
    ring = np.arange(int(0.03 * FX_RATE)) / FX_RATE
    body = sum(a * np.sin(2 * np.pi * f * ring) * np.exp(-ring / d)
               for f, a, d in ((430, 0.7, 0.008), (980, 1.0, 0.006), (1720, 0.6, 0.004), (2900, 0.3, 0.003)))
    return np.convolve(clicks, body)[:n] * np.sin(np.pi * np.minimum(t / t[-1], 1.0)) ** 0.6 * amp


def knock(rng, n, at, freqs, decay):
    """Wood against wood at `at` s."""
    t = np.arange(n) / FX_RATE - at
    on = t >= 0
    thud = sum(np.sin(2 * np.pi * f * t) / (1 + i) * np.exp(-np.maximum(t, 0) / (decay / (1 + 0.5 * i))) for i, f in enumerate(freqs))
    return on * (thud + 0.5 * rng.normal(0, 1, n) * np.exp(-np.maximum(t, 0) / 0.004))


def door_open():
    """The latch lifts, then the hinges creak."""
    rng = np.random.default_rng(2301)
    n = int(0.95 * FX_RATE)
    x = knock(rng, n, 0.01, (900, 2100, 3400), 0.02) * 0.6
    x[int(0.1 * FX_RATE):] += creak(rng, n - int(0.1 * FX_RATE), 45, 110, 0.8)
    return x


def door_close():
    """A shorter creak, then the leaf meets its frame and the latch falls."""
    rng = np.random.default_rng(2302)
    n = int(1.1 * FX_RATE)
    x = knock(rng, n, 0.66, (82, 147, 260, 410), 0.09) * 1.6 + knock(rng, n, 0.74, (1100, 2600), 0.015) * 0.5
    x[:int(0.62 * FX_RATE)] += creak(rng, int(0.62 * FX_RATE), 60, 130, 0.5)
    return x * np.minimum(np.arange(n)[::-1] / (0.05 * FX_RATE), 1.0)


def bed(x, fade):
    """Equal-power fades at both ends: the next copy starts `fade` s before this one stops."""
    t = secs(x.shape[-1] / FX_RATE)[:x.shape[-1]]
    return x * np.sin(np.pi / 2 * np.clip(np.minimum(t, t[-1] - t) / fade, 0, 1))


def rain(rng, dur, drops, near, wash):
    """`drops` per second heard one by one (size as in real rain: few big ones), each somewhere between
    left and right, over the `wash` (lo, hi, level) of all those too many to tell apart."""
    n = int(dur * FX_RATE)
    out = np.zeros((2, n))
    lo, hi, level = wash
    mid = hiss(rng, n, lo, hi, 1)
    for c in range(2):  # half shared, half its own: wide, but not two separate rains
        out[c] = (mid + hiss(rng, n, lo, hi, 1)) * level * (1 + 0.06 * hiss(rng, n, 0.2, 1.5))
    leaves = grains(rng, 1200, 8000, 0.0022, 128)
    puddles = [bubble(rng, rng.uniform(0.8, 2.6)) for _ in range(48)]
    for at in rng.integers(0, n - 4000, int(drops * dur)):
        a = near * min(rng.pareto(2.2) * 0.35 + 0.05, 1.5)
        g = (puddles[rng.integers(48)] * 0.45 if rng.random() < 0.12 else leaves[rng.integers(128)]) * a
        pan = rng.uniform(0.1, np.pi / 2 - 0.1)
        out[0, at:at + len(g)] += g * np.cos(pan)
        out[1, at:at + len(g)] += g * np.sin(pan)
    return bed(out, 1.5)


def rain_light():
    return rain(np.random.default_rng(1200), 12.0, 260, 0.35, (900, 9000, 0.035))


def rain_heavy():
    """Downpour: a full wash with a low roar on the ground, single drops nearly drowned."""
    rng = np.random.default_rng(1300)
    x = rain(rng, 12.0, 900, 0.4, (350, 8000, 0.1))
    n = x.shape[1]
    low = hiss(rng, n, 90, 420)
    return x + bed(np.stack([low + 0.6 * hiss(rng, n, 90, 420), low + 0.6 * hiss(rng, n, 90, 420)]) * 0.035, 1.5)


def wind():
    """Air rushing past while gliding: a broad low rush, gusting, with a breathy band that wanders in
    pitch (audio.gd raises the volume and the pitch with speed)."""
    rng = np.random.default_rng(1400)
    n = int(9.5 * FX_RATE)
    gust = 1 + 0.22 * hiss(rng, n, 0.2, 1.2)
    # The wandering band: five fixed ones, each swelling as the drifting pitch passes by.
    drift = 620 * 2 ** (0.5 * hiss(rng, n, 0.1, 0.5))
    out = np.zeros((2, n))
    for c in range(2):
        out[c] = hiss(rng, n, 90, 520, 1) * gust * 0.12
        for fc in (300, 450, 675, 1010, 1520):
            near = np.exp(-(np.log2(drift / fc) / 0.45) ** 2)
            out[c] += hiss(rng, n, fc * 0.8, fc * 1.25) * near * gust ** 2 * 0.05
        out[c] += hiss(rng, n, 1500, 7000, 1) * gust ** 3 * 0.012
    return bed(out, 1.5)


# --- output -----------------------------------------------------------------------------------------
def write(name, x, peak=None, loop=False, rate=RATE):
    """`x`: mono samples, or (2, n) for stereo, scaled to `peak` if given."""
    if peak:
        x = x / np.max(np.abs(x)) * peak
    pcm = np.round(x * 32767).astype("<i2")
    path = os.path.join(OUT, name)
    with wave.open(path, "wb") as w:
        w.setnchannels(pcm.ndim)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(pcm.T.tobytes())
    if loop:  # append a 'smpl' chunk: one forward loop over the whole file
        smpl = struct.pack("<9I", 0, 0, round(1e9 / rate), 60, 0, 0, 0, 1, 0)
        smpl += struct.pack("<6I", 0, 0, 0, len(pcm), 0, 0)  # spec says inclusive; Godot reads it as exclusive
        with open(path, "r+b") as f:
            f.seek(0, 2)
            f.write(b"smpl" + struct.pack("<I", len(smpl)) + smpl)
            size = f.tell()
            f.seek(4)
            f.write(struct.pack("<I", size - 8))
    rms = np.sqrt(np.mean(x ** 2))
    print(f"{name:20s} {pcm.shape[-1] / rate:6.2f} s  peak {20 * np.log10(np.max(np.abs(x))):6.1f} dBFS  "
          f"rms {20 * np.log10(rms):6.1f} dBFS  {os.path.getsize(path) / 1024:7.0f} KiB")
    return pcm


def check_seam(pcm):
    """The wrap-around step must look like any other step between neighbouring samples."""
    pcm = pcm.astype(float)
    seam = abs(pcm[0] - pcm[-1])
    typical = np.percentile(np.abs(np.diff(pcm)), 99)
    print(f"  loop seam jump {seam:.0f} vs 99th percentile sample step {typical:.0f}")
    assert seam <= typical, "loop seam would click"


def loudness(x):
    """A-weighted (as the ear hears it) level of `x` in dB: (over the whole sound, in its loudest 0.1 s)."""
    f2 = np.fft.rfftfreq(x.shape[-1], 1 / FX_RATE) ** 2
    gain = 1.2589 * 12194 ** 2 * f2 ** 2 / ((f2 + 20.6 ** 2) * np.sqrt((f2 + 107.7 ** 2) * (f2 + 737.9 ** 2)) * (f2 + 12194 ** 2))
    power = np.atleast_2d(np.fft.irfft(np.fft.rfft(x) * gain, x.shape[-1]) ** 2).mean(axis=0)
    m = FX_RATE // 10
    return 10 * np.log10(np.mean(power)), 10 * np.log10(np.max(np.convolve(power, np.ones(m) / m)))


def level(x, db, whole=False):
    """Brings `x` to `db` dB(A) in its loudest 0.1 s, or over the `whole` of it, so that the variants of a
    sound are all as loud as one another. Peaks past half scale are rounded off below PEAK."""
    for _ in range(4):  # rounding the peaks off costs a little level: make up for it
        x = x * 10 ** ((db - loudness(x)[0 if whole else 1]) / 20)
        over = np.maximum(np.abs(x) - 0.5, 0.0)
        x = np.where(over > 0, np.sign(x) * (0.5 + (PEAK - 0.5) * np.tanh(over / (PEAK - 0.5))), x)
    return x


def main():
    os.makedirs(OUT, exist_ok=True)
    for name, piece in [("summer", summer), ("autumn", autumn), ("winter", winter), ("spring", spring)]:
        check_seam(write(f"music_{name}.wav", piece(), 0.5, loop=True))  # -6 dBFS; in-game volume trims it
    for k, (name, fn, variants, db) in enumerate(SHOTS):
        for i in range(variants):  # each variant has its own seed
            x = fn(np.random.default_rng([2000 + k, i]))
            x *= np.minimum(np.arange(len(x))[::-1] / (0.03 * FX_RATE), 1.0)  # whatever still rings ends at 0
            write(f"{name}_{i + 1}.wav", level(x, db), rate=FX_RATE)
    for name, fn, db in LOOPS:
        check_seam(write(f"{name}.wav", level(fn(), db, True), loop=True, rate=FX_RATE))
    for name, fn, db in BEDS:
        write(f"{name}.wav", level(fn(), db, True), rate=FX_RATE)
    write("bell.wav", bell(), 0.8)
    for name, fn in [("door_open", door_open), ("door_close", door_close)]:
        write(f"{name}.wav", level(fn(), -19.0), rate=FX_RATE)


# Levels in dB(A), see level(): the loudest 0.1 s of a one-shot, the whole of a loop.
PEAK = 0.94
SHOTS = [  # name, function, variants, level
    ("step_grass", step_grass, 6, -19.5), ("step_snow", step_snow, 6, -19.5), ("step_sand", step_sand, 6, -21.0),
    ("step_wood", step_wood, 6, -19.5), ("step_stone", step_stone, 6, -20.5),
    ("jump", jump, 3, -20.0), ("land", land, 3, -20.5), ("flap", flap, 4, -20.0),
    ("splash", splash, 3, -15.0), ("stroke", stroke, 5, -19.0),
    ("thunder_near", lambda rng: thunder(rng, 6.0, rng.uniform(500, 900), 4), 3, -15.5),
    ("thunder_far", lambda rng: thunder(rng, 6.0, rng.uniform(5000, 6500), 6), 3, -27.0),
]
LOOPS = [("water_lap", water_lap, -25.0), ("forge", forge, -22.0), ("cowbells", cowbells, -25.0),
         ("sheep", sheep, -24.5), ("campfire", campfire, -32.0)]
BEDS = [("rain_light", rain_light, -25.0), ("rain_heavy", rain_heavy, -20.5), ("wind", wind, -22.5)]


if __name__ == "__main__":
    main()
