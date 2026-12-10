#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Writes the surround sample's ambisonic bed: a first-order sound field of
an outdoor scene around the listener, as audio/ambience/forest_bed.wav, four
channels of 16-bit PCM at 24 kHz in AmbiX order and normalisation (W, Y, Z, X;
SN3D), six seconds that loop.

  generate_ambisonic_bed.py [content root]   (default: content/)

The field is mono sources encoded into B-format, each from a direction of its
own (azimuth to the left of straight ahead, elevation above the horizon): a
stream babbling ahead and to the left, wind in leaves overhead and behind, a
bird chirping to the right and a low hum of insects all around. A source at
azimuth a and elevation e adds its sample s to W as s, to Y as s sin(a) cos(e),
to Z as s sin(e) and to X as s cos(a) cos(e). The noise is seeded, so the
same bytes come out of every run. Replaces what is there; the meta file is
left to the asset database, which the sample's meta marks ambisonic
("ambisonic": true). Needs Python's standard library alone.
"""

import math
import random
import struct
import sys
import wave
from pathlib import Path

RATE = 24000
SECONDS = 6.0


def smooth(rng, frames, cutoff):
    """Noise through a one-pole low-pass at cutoff Hz."""
    coefficient = 1.0 - math.exp(-2.0 * math.pi * cutoff / RATE)
    state = 0.0
    out = []
    for _ in range(frames):
        state += coefficient * (rng.uniform(-1.0, 1.0) - state)
        out.append(state)
    return out


def stream(rng, frames):
    """Babbling water: bright noise whose level flutters."""
    noise = smooth(rng, frames, 3000.0)
    return [v * (0.6 + 0.4 * math.sin(2.0 * math.pi * 7.3 * n / RATE)) * 1.2 for n, v in enumerate(noise)]


def wind(rng, frames):
    """Wind in leaves: soft noise swelling over seconds, faded to loop."""
    noise = smooth(rng, frames, 1200.0)
    return [v * (0.5 + 0.5 * math.sin(2.0 * math.pi * n / frames)) * 1.4 for n, v in enumerate(noise)]


def bird(rng, frames):
    """A bird: short chirps, rising tones, every second or so."""
    out = [0.0] * frames
    at = int(0.3 * RATE)
    while at < frames:
        length = int(rng.uniform(0.08, 0.16) * RATE)
        start = rng.uniform(2500.0, 3500.0)
        phase = 0.0
        for n in range(min(length, frames - at)):
            share = n / length
            phase += 2.0 * math.pi * (start + 1500.0 * share) / RATE
            out[at + n] += 0.5 * math.sin(phase) * math.sin(math.pi * share)
        at += int(rng.uniform(0.6, 1.4) * RATE)
    return out


def insects(rng, frames):
    """A hum of insects, a buzz around 220 Hz."""
    return [0.15 * math.sin(2.0 * math.pi * 220.0 * n / RATE) * (0.7 + 0.3 * math.sin(2.0 * math.pi * 3.0 * n / RATE))
            for n in range(frames)]


def main():
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("content")
    frames = int(SECONDS * RATE)
    rng = random.Random(7)
    # Each source: its samples and its direction, in degrees.
    sources = [
        (stream(rng, frames), 40.0, -10.0),
        (wind(rng, frames), 160.0, 50.0),
        (bird(rng, frames), -70.0, 20.0),
    ]
    field = [[0.0] * frames for _ in range(4)]
    for samples, azimuth, elevation in sources:
        a = math.radians(azimuth)
        e = math.radians(elevation)
        gains = (1.0, math.sin(a) * math.cos(e), math.sin(e), math.cos(a) * math.cos(e))
        for channel in range(4):
            g = gains[channel]
            target = field[channel]
            for n in range(frames):
                target[n] += samples[n] * g
    # The insects are all around: in W alone.
    for n, value in enumerate(insects(rng, frames)):
        field[0][n] += value
    peak = max(abs(v) for channel in field for v in channel)
    scale = 0.9 / peak
    data = bytearray()
    for n in range(frames):
        data += struct.pack("<hhhh", *(round(field[channel][n] * scale * 32767) for channel in range(4)))
    directory = root / "audio" / "ambience"
    directory.mkdir(parents=True, exist_ok=True)
    path = directory / "forest_bed.wav"
    with wave.open(str(path), "wb") as out:
        out.setnchannels(4)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(bytes(data))
    print(f"wrote {path}")


if __name__ == "__main__":
    main()
