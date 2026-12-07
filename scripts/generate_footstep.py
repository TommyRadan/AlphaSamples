#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Writes the animation graph sample's footstep: a fifth of a second of a
foot landing on hard ground, mono at 22.05 kHz, as audio/footstep.ogg (Ogg
Vorbis).

  generate_footstep.py [content root]   (default: content/)

The step is a heel's dull thump (a low tone that drops in pitch, under a
burst of low-passed noise) and, a few milliseconds behind it, the sole's
short scuff of brighter noise, each dying away within a tenth of a second.
The noise is seeded, so the same bytes come out of every run. Replaces what
is there; the meta file is left to the asset database. Needs numpy and
ffmpeg with libvorbis.
"""

import subprocess
import sys
import tempfile
import wave
from pathlib import Path

import numpy as np

RATE = 22050
SECONDS = 0.2


def low_pass(signal, cutoff):
    """A one-pole low-pass filter at cutoff Hz."""
    alpha = 1.0 - np.exp(-2.0 * np.pi * cutoff / RATE)
    out = np.zeros_like(signal)
    y = 0.0
    for index, x in enumerate(signal):
        y += alpha * (x - y)
        out[index] = y
    return out


def footstep():
    rng = np.random.default_rng(1729)
    t = np.arange(int(SECONDS * RATE)) / RATE
    # The heel: a tone falling from 110 Hz to 60 Hz and a low-passed burst of noise, dying in about 40 ms.
    pitch = 60.0 + 50.0 * np.exp(-t / 0.03)
    tone = np.sin(2.0 * np.pi * np.cumsum(pitch) / RATE) * np.exp(-t / 0.04)
    thump = low_pass(rng.standard_normal(t.size), 500.0) * np.exp(-t / 0.025)
    # The sole: brighter noise (the burst less its low end) starting 12 ms later, dying in about 15 ms.
    noise = rng.standard_normal(t.size)
    bright = noise - low_pass(noise, 2500.0)
    scuff = np.where(t >= 0.012, bright * np.exp(-np.maximum(t - 0.012, 0.0) / 0.015), 0.0)
    step = 1.0 * tone + 2.5 * thump + 0.35 * scuff
    # A 2 ms fade in and a fade out over the last 40 ms, so the clip starts and ends without a click.
    step *= np.clip(t / 0.002, 0.0, 1.0) * np.clip((SECONDS - t) / 0.04, 0.0, 1.0)
    return step / np.max(np.abs(step)) * 0.8


def main():
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("content")
    out = root / "audio" / "footstep.ogg"
    out.parent.mkdir(parents=True, exist_ok=True)
    samples = (footstep() * 32767.0).astype("<i2")
    with tempfile.TemporaryDirectory() as scratch:
        source = Path(scratch) / "footstep.wav"
        with wave.open(str(source), "wb") as file:
            file.setnchannels(1)
            file.setsampwidth(2)
            file.setframerate(RATE)
            file.writeframes(samples.tobytes())
        subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-i", str(source), "-c:a", "libvorbis",
                        "-q:a", "4", "-map_metadata", "-1", "-fflags", "+bitexact", "-flags:a", "+bitexact",
                        str(out)],
                       check=True)
    print(f"wrote {out} ({out.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
