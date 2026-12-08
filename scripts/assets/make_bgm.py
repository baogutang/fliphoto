#!/usr/bin/env python3
"""Generates app/src/main/res/raw/bgm_atelier_warm.wav, the soundtrack of the yearbook film.

    python3 scripts/assets/make_bgm.py [output.wav]

Standard library only, no randomness: the same script always writes the same bytes.

What it makes: a 12.000 s seamless loop, 44.1 kHz, mono, 16-bit PCM. Four bars of 3 s at 80 BPM
(4/4) in C major, one chord per bar: Fmaj9 - Em7 - Dm9 - Cmaj9 (IV - iii - ii - I). Each chord
is rolled upwards over about 0.4 s on a soft electric-piano voice, over a quiet root an octave
down; halfway through each bar a single answering note steps down C5 - B4 - A4 - G4.

The voice: a sine with a faint 2nd and 3rd harmonic (about -35 dB) that fade faster than the
fundamental, which gives the slightly rounded "tine" attack of an electric piano without any
brightness above 1 kHz. Notes decay exponentially (lower notes ring longer). Every sample is
written into a 12 s ring, so the tails of the last bar run on into the start of the first and the
loop has no seam.
"""

import math
import os
import struct
import sys
import wave

RATE = 44100
SECONDS = 12.0
N = int(RATE * SECONDS)  # 529200 frames
BAR = 3.0  # seconds per chord (80 BPM, 4/4)
PEAK = 0.85  # final peak level (about -1.4 dBFS)

# (MIDI notes of the rolled chord, low to high), bass root, answering note
BARS = [
    ([53, 57, 60, 64, 67], 41, 72),  # Fmaj9: F3 A3 C4 E4 G4, bass F2, answer C5
    ([52, 55, 59, 62, 67], 40, 71),  # Em7:   E3 G3 B3 D4 G4, bass E2, answer B4
    ([50, 57, 60, 64, 65], 38, 69),  # Dm9:   D3 A3 C4 E4 F4, bass D2, answer A4
    ([48, 55, 59, 62, 64], 36, 67),  # Cmaj9: C3 G3 B3 D4 E4, bass C2, answer G4
]

ROLL = [0.00, 0.10, 0.20, 0.31, 0.42]  # onset of each chord note within the bar (s)
ROLL_VEL = [0.74, 0.80, 0.86, 0.92, 1.00]  # the roll gets a little louder towards the top
BASS_AT, BASS_VEL = 0.00, 0.42
ANSWER_AT, ANSWER_VEL = 1.50, 0.46


def freq(midi):
    return 440.0 * 2.0 ** ((midi - 69) / 12.0)


def add_note(ring, midi, start, vel, length=7.0):
    """Adds one electric-piano note to the ring buffer (wrapping at the loop end)."""
    f = freq(midi)
    tau = 0.95 * (220.0 / f) ** 0.35  # decay time constant (s): longer for low notes
    w1 = 2.0 * math.pi * f / RATE
    s0 = int(round(start * RATE))
    for i in range(int(length * RATE)):
        t = i / RATE
        attack = 1.0 - math.exp(-t / 0.004)
        body = math.exp(-t / tau)
        if body < 1e-4:
            break
        ph = w1 * i
        v = (
            math.sin(ph)
            + 0.020 * math.exp(-t / 0.35) * math.sin(2.0 * ph)
            + 0.014 * math.exp(-t / 0.22) * math.sin(3.0 * ph)
        )
        ring[(s0 + i) % N] += vel * attack * body * v


def render():
    ring = [0.0] * N
    for b, (chord, bass, answer) in enumerate(BARS):
        t0 = b * BAR
        add_note(ring, bass, t0 + BASS_AT, BASS_VEL)
        for k, note in enumerate(chord):
            add_note(ring, note, t0 + ROLL[k], ROLL_VEL[k])
        add_note(ring, answer, t0 + ANSWER_AT, ANSWER_VEL)
    peak = max(abs(s) for s in ring)
    gain = PEAK / peak
    return [s * gain for s in ring]


def write(path, samples):
    frames = bytearray()
    for s in samples:
        frames += struct.pack("<h", max(-32767, min(32767, int(round(s * 32767.0)))))
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(bytes(frames))


def main():
    root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(root, "app/src/main/res/raw/bgm_atelier_warm.wav")
    samples = render()
    write(out, samples)
    rms = math.sqrt(sum(s * s for s in samples) / len(samples))
    seam = abs(samples[0] - samples[-1])
    print(f"{out}: {len(samples)} frames, {len(samples) / RATE:.3f} s, {RATE} Hz mono 16-bit, "
          f"peak {max(abs(s) for s in samples):.3f}, rms {20 * math.log10(rms):.1f} dBFS, seam step {seam:.4f}")


if __name__ == "__main__":
    main()
