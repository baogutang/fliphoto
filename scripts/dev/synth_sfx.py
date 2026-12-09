#!/usr/bin/env python3
"""Synthesises the book sound effects into app/src/main/res/raw (numpy only, reproducible).

    python3 scripts/dev/synth_sfx.py [--all] [out_dir]

The app ships real recordings for the page and cover sounds (see make_real_sfx.py); by default
this script only writes the one sound that is still synthesised, sfx_trash_whoosh.wav. With
--all it also writes synthesised versions of the others, which were the first attempt.

A page turn is two sounds, so the app can put the landing exactly on the frame the page lands:

  sfx_page_lift_{1,2,3}.wav   the page leaving the stack: a soft, papery swish
  sfx_page_land_{1,2,3}.wav   the page landing: a soft pat
  sfx_book_open.wav           hardcover opening: board releasing, then a slow swish
  sfx_book_close.wav          hardcover closing: short swish, then a deep soft thud
  sfx_trash_whoosh.wav        a photo leaving to the bin: a short falling whoosh

What makes these read as paper instead of hiss (the old files were flat white-noise bursts):
  * energy sits between about 0.8 and 6 kHz and rolls off above 7 kHz;
  * the swish band glides up and back down as the page speeds up and slows;
  * the level flutters at 25-70 Hz, the way a bending sheet ripples;
  * a sparse layer of very short fibre crackles rides on top;
  * the landing is a low, quickly damped thump with a short mid-band slap, not a click.
"""
from __future__ import annotations

import os
import sys
import wave

import numpy as np

SR = 44100


# ----------------------------------------------------------------------------------------------
# building blocks
# ----------------------------------------------------------------------------------------------

def seconds(n: float) -> int:
    return int(round(n * SR))


def time(n: int) -> np.ndarray:
    return np.arange(n) / SR


def smoothstep(x: np.ndarray) -> np.ndarray:
    x = np.clip(x, 0.0, 1.0)
    return x * x * (3.0 - 2.0 * x)


def bell(n: int, peak: float, rise: float = 1.6, fall: float = 2.2) -> np.ndarray:
    """0 → 1 → 0 envelope peaking at fraction [peak]; rise / fall are curve exponents."""
    u = np.linspace(0.0, 1.0, n)
    up = smoothstep(u / peak) ** rise
    down = smoothstep((1.0 - u) / (1.0 - peak)) ** fall
    return np.where(u < peak, up, down)


def edges(x: np.ndarray, fade_in: float = 0.003, fade_out: float = 0.012) -> np.ndarray:
    n = len(x)
    a = min(seconds(fade_in), n // 2)
    b = min(seconds(fade_out), n // 2)
    out = x.copy()
    out[:a] *= smoothstep(np.linspace(0, 1, a))
    out[n - b:] *= smoothstep(np.linspace(1, 0, b))
    return out


def shaped_noise(n: int, rng: np.random.Generator, centre, width_oct, hi_cut=7000.0, lo_cut=120.0) -> np.ndarray:
    """White noise filtered by a band that moves in time.

    centre: array of n values in Hz (band centre per sample); width_oct: float or array (octaves,
    standard deviation of a log-gaussian band). hi_cut / lo_cut: gentle fixed roll-offs.
    """
    win = 1024
    hop = 256
    pad = win
    x = rng.standard_normal(n + 2 * pad)
    w = np.hanning(win)
    out = np.zeros_like(x)
    norm = np.zeros_like(x)
    freqs = np.fft.rfftfreq(win, 1.0 / SR)
    f = np.maximum(freqs, 1.0)
    fixed = 1.0 / (1.0 + (f / hi_cut) ** 4) * (1.0 - 1.0 / (1.0 + (f / lo_cut) ** 4))
    centre = np.asarray(centre, dtype=float)
    width = np.broadcast_to(np.asarray(width_oct, dtype=float), centre.shape)
    for start in range(0, len(x) - win, hop):
        mid = min(max(start + win // 2 - pad, 0), n - 1)
        fc = centre[mid]
        bw = width[mid]
        band = np.exp(-0.5 * (np.log2(f / fc) / bw) ** 2)
        spec = np.fft.rfft(x[start:start + win] * w) * band * fixed
        out[start:start + win] += np.fft.irfft(spec, win) * w
        norm[start:start + win] += w * w
    out = out / np.maximum(norm, 1e-6)
    return out[pad:pad + n]


def flutter(n: int, rng: np.random.Generator, lo: float = 25.0, hi: float = 70.0, depth: float = 0.35) -> np.ndarray:
    """Slow irregular level ripple, 1 ± depth."""
    spec = np.fft.rfft(rng.standard_normal(n))
    f = np.fft.rfftfreq(n, 1.0 / SR)
    spec[(f < lo) | (f > hi)] = 0.0
    r = np.fft.irfft(spec, n)
    r = r / (np.max(np.abs(r)) + 1e-9)
    return 1.0 + depth * r


def crackle(n: int, rng: np.random.Generator, density, band=(1800.0, 6000.0), tau=(0.0012, 0.0045)) -> np.ndarray:
    """Sparse fibre crackles: tiny decaying resonant grains. density: grains per second, per sample."""
    out = np.zeros(n)
    density = np.broadcast_to(np.asarray(density, dtype=float), (n,))
    hits = np.nonzero(rng.random(n) < density / SR)[0]
    for i in hits:
        t0 = rng.uniform(*tau)
        length = min(seconds(t0 * 6), n - i)
        if length < 8:
            continue
        t = time(length)
        fc = np.exp(rng.uniform(np.log(band[0]), np.log(band[1])))
        grain = np.sin(2 * np.pi * fc * t + rng.uniform(0, 2 * np.pi)) * np.exp(-t / t0)
        grain *= 1.0 + 0.35 * rng.standard_normal(length) * np.exp(-t / (t0 * 0.5))  # roughen the onset
        attack = min(length, seconds(0.0009))  # soft onset: a fibre giving way, not a click
        grain[:attack] *= smoothstep(np.linspace(0, 1, attack))
        out[i:i + length] += grain * np.exp(rng.normal(-0.5, 0.55))
    return out


def thump(n: int, f0: float, f1: float, tau: float, attack: float = 0.003) -> np.ndarray:
    """Damped sine gliding from f0 to f1 Hz."""
    t = time(n)
    freq = f1 + (f0 - f1) * np.exp(-t / (tau * 0.7))
    phase = 2 * np.pi * np.cumsum(freq) / SR
    env = np.exp(-t / tau) * smoothstep(t / attack)
    return np.sin(phase) * env


def normalise(x: np.ndarray, peak_db: float) -> np.ndarray:
    return x / (np.max(np.abs(x)) + 1e-9) * (10 ** (peak_db / 20.0))


def soft_clip(x: np.ndarray, drive: float = 1.0) -> np.ndarray:
    return np.tanh(x * drive) / np.tanh(drive)


# ----------------------------------------------------------------------------------------------
# the sounds
# ----------------------------------------------------------------------------------------------

def page_lift(seed: int, dur: float = 0.30, f_lo: float = 620.0, f_hi: float = 1900.0, crackles: float = 1.0) -> np.ndarray:
    rng = np.random.default_rng(seed)
    n = seconds(dur)
    u = np.linspace(0.0, 1.0, n)
    speed = bell(n, peak=0.46, rise=1.3, fall=1.7)  # how fast the page is moving

    # Swish: the band follows the page's speed.
    centre = f_lo * (f_hi / f_lo) ** speed
    swish = shaped_noise(n, rng, centre, width_oct=0.9, hi_cut=5200.0)
    swish *= speed ** 1.25 * flutter(n, rng, 25, 70, 0.34)

    # Body: lower, steadier air movement gives the page some weight.
    body = shaped_noise(n, rng, 420.0 + 240.0 * speed, width_oct=0.7, hi_cut=1800.0)
    body *= bell(n, peak=0.5, rise=1.6, fall=1.8) * 0.42

    # Fibre crackles, busiest while the sheet bends the most (early and around the middle).
    bend = np.clip(1.25 * bell(n, peak=0.3, rise=1.0, fall=1.4), 0, 1)
    fibre = crackle(n, rng, density=260.0 * crackles * bend, band=(1300.0, 3800.0)) * 0.085 * crackles

    # The finger catching the edge: a tiny soft scrape at the very start.
    catch_n = seconds(0.035)
    catch = shaped_noise(catch_n, rng, np.full(catch_n, 2300.0), width_oct=0.9, hi_cut=5200.0)
    catch *= np.exp(-time(catch_n) / 0.008) * 0.26

    x = swish + body + fibre
    x[:catch_n] += catch
    x *= 1.0 - 0.25 * smoothstep((u - 0.75) / 0.25)
    return normalise(edges(x, 0.004, 0.035), -7.0)


def page_land(seed: int, f0: float = 168.0, f1: float = 92.0, bright: float = 1.0) -> np.ndarray:
    rng = np.random.default_rng(seed)
    n = seconds(0.15)
    t = time(n)

    # Low body (headphones, bigger speakers) and a mid knock that a phone speaker can reproduce.
    low = thump(n, f0, f1, tau=0.024)
    knock = thump(n, f0 * 3.3, f0 * 2.5, tau=0.011, attack=0.002) + 0.5 * thump(n, f0 * 5.4, f0 * 4.4, tau=0.007, attack=0.0015)

    # The slap of paper on paper: fast mid-band burst, then the air squeezing out.
    slap = shaped_noise(n, rng, 1050.0 + 700.0 * np.exp(-t / 0.012), width_oct=1.05, hi_cut=4600.0)
    slap *= (np.exp(-t / 0.015) + 0.12 * np.exp(-t / 0.05)) * smoothstep(t / 0.002)

    fibre = crackle(n, rng, density=240.0 * np.exp(-t / 0.014), band=(1300.0, 3400.0)) * 0.16

    x = 0.42 * low + 0.5 * knock + 1.9 * bright * slap + fibre * bright
    return normalise(edges(soft_clip(x, 1.1), 0.001, 0.03), -6.0)


def book_open(seed: int = 41) -> np.ndarray:
    rng = np.random.default_rng(seed)
    n = seconds(0.42)
    t = time(n)
    speed = bell(n, peak=0.42, rise=1.4, fall=1.6)

    # The board letting go of the block: a soft woody knock.
    knock = (thump(n, 330.0, 250.0, tau=0.016, attack=0.0015) + 0.5 * thump(n, 610.0, 520.0, tau=0.008, attack=0.001)) * 0.55

    swish = shaped_noise(n, rng, 520.0 * (1900.0 / 520.0) ** speed, width_oct=0.9, hi_cut=5500.0)
    swish *= speed ** 1.2 * flutter(n, rng, 18, 45, 0.28)
    body = shaped_noise(n, rng, 240.0 + 180.0 * speed, width_oct=0.7, hi_cut=1200.0) * speed * 0.4
    fibre = crackle(n, rng, density=140.0 * speed, band=(1300.0, 3600.0)) * 0.07

    x = knock + swish + body + fibre
    return normalise(edges(x, 0.001, 0.05), -7.0)


def book_close(seed: int = 43) -> np.ndarray:
    rng = np.random.default_rng(seed)
    n = seconds(0.34)
    t = time(n)
    hit = 0.125  # when the cover meets the block

    lead_n = seconds(hit + 0.02)
    lead_speed = np.linspace(0.0, 1.0, lead_n) ** 1.8
    lead = shaped_noise(lead_n, rng, 600.0 * (2100.0 / 600.0) ** lead_speed, width_oct=0.85, hi_cut=5500.0)
    lead *= lead_speed * np.clip((seconds(hit + 0.02) - np.arange(lead_n)) / seconds(0.02), 0, 1) * 1.1

    tail_n = n - seconds(hit)
    tt = time(tail_n)
    thud = 0.5 * thump(tail_n, 128.0, 68.0, tau=0.046, attack=0.002) + 0.55 * thump(tail_n, 420.0, 300.0, tau=0.018, attack=0.002) \
        + 0.3 * thump(tail_n, 760.0, 610.0, tau=0.009, attack=0.0015)
    slap = shaped_noise(tail_n, rng, 900.0 + 600.0 * np.exp(-tt / 0.014), width_oct=1.05, hi_cut=4000.0)
    slap *= (np.exp(-tt / 0.018) + 0.13 * np.exp(-tt / 0.06)) * smoothstep(tt / 0.002) * 1.9
    puff = shaped_noise(tail_n, rng, np.full(tail_n, 520.0), width_oct=0.8, hi_cut=1500.0) * np.exp(-tt / 0.05) * 0.5

    x = np.zeros(n)
    x[:lead_n] += lead
    x[seconds(hit):] += thud + slap + puff
    return normalise(edges(soft_clip(x, 1.15), 0.004, 0.05), -5.5)


def trash_whoosh(seed: int = 47) -> np.ndarray:
    rng = np.random.default_rng(seed)
    n = seconds(0.26)
    u = np.linspace(0.0, 1.0, n)
    env = bell(n, peak=0.3, rise=1.3, fall=2.0)
    centre = 2300.0 * (480.0 / 2300.0) ** smoothstep(u)
    air = shaped_noise(n, rng, centre, width_oct=0.8, hi_cut=6000.0) * env * flutter(n, rng, 20, 55, 0.22)
    body = shaped_noise(n, rng, 380.0 - 160.0 * u, width_oct=0.7, hi_cut=1400.0) * env * 0.45
    return normalise(edges(air + body, 0.004, 0.05), -8.0)


SOUNDS = {
    "sfx_page_lift_1": lambda: page_lift(11),
    "sfx_page_lift_2": lambda: page_lift(12, dur=0.29, f_lo=680.0, f_hi=2080.0, crackles=0.8),
    "sfx_page_lift_3": lambda: page_lift(13, dur=0.31, f_lo=570.0, f_hi=1760.0, crackles=1.2),
    "sfx_page_land_1": lambda: page_land(21),
    "sfx_page_land_2": lambda: page_land(22, f0=182.0, f1=98.0, bright=0.9),
    "sfx_page_land_3": lambda: page_land(23, f0=156.0, f1=86.0, bright=1.1),
    "sfx_book_open": book_open,
    "sfx_book_close": book_close,
    "sfx_trash_whoosh": trash_whoosh,
}


def write_wav(path: str, x: np.ndarray) -> None:
    pcm = np.clip(x, -1.0, 1.0)
    pcm = (pcm * 32767.0).astype("<i2")
    with wave.open(path, "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(SR)
        f.writeframes(pcm.tobytes())


def describe(x: np.ndarray) -> str:
    spec = np.abs(np.fft.rfft(x)) ** 2
    f = np.fft.rfftfreq(len(x), 1.0 / SR)
    total = spec.sum() + 1e-12
    centroid = (spec * f).sum() / total
    above8k = spec[f > 8000].sum() / total
    below300 = spec[f < 300].sum() / total
    peak = 20 * np.log10(np.max(np.abs(x)) + 1e-9)
    rms = 20 * np.log10(np.sqrt(np.mean(x * x)) + 1e-9)
    return (f"{len(x) / SR * 1000:4.0f} ms  peak {peak:5.1f} dB  rms {rms:5.1f} dB  centroid {centroid:5.0f} Hz"
            f"  >8k {above8k * 100:4.1f}%  <300 {below300 * 100:4.1f}%")


def main() -> None:
    root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    args = [a for a in sys.argv[1:] if a != "--all"]
    everything = "--all" in sys.argv[1:]
    out = args[0] if args else os.path.join(root, "app", "src", "main", "res", "raw")
    os.makedirs(out, exist_ok=True)
    for name, make in SOUNDS.items():
        if not everything and name != "sfx_trash_whoosh":
            continue
        x = make()
        write_wav(os.path.join(out, name + ".wav"), x)
        print(f"{name:18s} {describe(x)}")


if __name__ == "__main__":
    main()
