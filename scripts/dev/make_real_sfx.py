#!/usr/bin/env python3
"""Cuts the book sounds of Kenney's "RPG Audio" pack (CC0) into the app's sound set.

    python3 scripts/dev/make_real_sfx.py <dir with bookFlip1.wav ... as 44.1 kHz mono wav> <out_dir>

The app plays a page turn as two sounds (lift when the page leaves, land on the frame it lands),
so each recorded flip is split at its landing:

    sfx_page_lift_1   bookFlip3   28-178 ms   brisk rustle
    sfx_page_lift_2   bookFlip2   32-340 ms   longer rustle
    sfx_page_lift_3   bookFlip1  288-583 ms   the rustle before the slap
    sfx_page_land_1   bookFlip1  583-705 ms   the slap
    sfx_page_land_2   bookFlip2  340-410 ms   soft settle
    sfx_page_land_3   bookFlip3  178-231 ms   soft settle
    sfx_book_open     bookOpen     0-150 ms
    sfx_book_close    bookClose   40-231 ms   (thud about 35 ms in)

Processing is light: fades at the cuts, the finger tick at the start of a lift taken down 6 dB,
gentle soft compression so the rustle is audible on a phone speaker, peak normalisation.
Source: https://kenney.nl/assets/rpg-audio (Creative Commons Zero).
"""
from __future__ import annotations

import os
import sys
import wave

import numpy as np

SR = 44100


def read(path: str) -> np.ndarray:
    with wave.open(path) as w:
        assert w.getframerate() == SR and w.getnchannels() == 1, path
        return np.frombuffer(w.readframes(w.getnframes()), dtype="<i2").astype(float) / 32768.0


def write(path: str, x: np.ndarray) -> None:
    pcm = (np.clip(x, -1.0, 1.0) * 32767.0).astype("<i2")
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(pcm.tobytes())


def ms(v: float) -> int:
    return int(round(v * SR / 1000.0))


def cut(x: np.ndarray, a: float, b: float, fade_in: float = 2.0, fade_out: float = 8.0) -> np.ndarray:
    y = x[ms(a):min(ms(b), len(x))].copy()
    i = min(ms(fade_in), len(y) // 2)
    o = min(ms(fade_out), len(y) // 2)
    y[:i] *= np.linspace(0.0, 1.0, i) ** 2
    y[len(y) - o:] *= np.linspace(1.0, 0.0, o) ** 2
    return y


def soften_tick(y: np.ndarray, until: float = 28.0, by: float = 0.5) -> np.ndarray:
    """Takes the finger-on-paper tick at the very start down, easing back to unity."""
    n = min(ms(until), len(y))
    hold = ms(until * 0.5)
    g = np.ones(len(y))
    g[:hold] = by
    g[hold:n] = np.linspace(by, 1.0, n - hold)
    return y * g


def compress(y: np.ndarray, drive: float) -> np.ndarray:
    peak = np.max(np.abs(y)) + 1e-9
    return np.tanh(drive * y / peak) / np.tanh(drive) * peak


def norm(y: np.ndarray, peak_db: float) -> np.ndarray:
    return y / (np.max(np.abs(y)) + 1e-9) * 10 ** (peak_db / 20.0)


def level(y: np.ndarray, rms_db: float, peak_cap_db: float = -3.0) -> np.ndarray:
    """Same loudness for every take of a kind: scale to an RMS level, never above a peak cap."""
    y = y * (10 ** (rms_db / 20.0) / (np.sqrt(np.mean(y * y)) + 1e-9))
    peak = np.max(np.abs(y))
    cap = 10 ** (peak_cap_db / 20.0)
    return y * (cap / peak) if peak > cap else y


def main() -> None:
    src, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    f1, f2, f3 = (read(os.path.join(src, f"bookFlip{i}.wav")) for i in (1, 2, 3))
    opened = read(os.path.join(src, "bookOpen.wav"))
    closed = read(os.path.join(src, "bookClose.wav"))

    def lift(x, a, b):
        return level(compress(soften_tick(cut(x, a, b, 1.5, 10.0)), 2.2), -20.0)

    def land(x, a, b, peak=-3.0):
        return norm(compress(cut(x, a, b, 0.5, 14.0), 1.4), peak)

    sounds = {
        "sfx_page_lift_1": lift(f3, 28, 178),
        "sfx_page_lift_2": lift(f2, 32, 340),
        "sfx_page_lift_3": level(compress(cut(f1, 288, 583, 3.0, 6.0), 2.2), -20.0),
        "sfx_page_land_1": land(f1, 583, 705),
        "sfx_page_land_2": land(f2, 340, 410, -6.0),
        "sfx_page_land_3": land(f3, 178, 231, -6.0),
        "sfx_book_open": norm(compress(cut(opened, 0, 150, 1.0, 12.0), 1.3), -3.0),
        "sfx_book_close": norm(compress(cut(closed, 40, 231, 2.0, 14.0), 1.3), -3.0),
    }
    for name, y in sounds.items():
        write(os.path.join(out, name + ".wav"), y)
        rms = 20 * np.log10(np.sqrt(np.mean(y * y)) + 1e-9)
        print(f"{name:18s} {len(y) / SR * 1000:4.0f} ms  peak {20 * np.log10(np.max(np.abs(y))):5.1f} dB  rms {rms:5.1f} dB")


if __name__ == "__main__":
    main()
