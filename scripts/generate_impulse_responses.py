#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Writes the impulse responses the convolution reverb plays, synthetic rooms
made of decaying filtered noise, so no recording's licence is in question:
audio/impulse_responses/<room>.wav, stereo 16-bit PCM at 48 kHz.

  generate_impulse_responses.py [content root]   (default: content/)

Each response is a few early reflections, single taps that differ between
the ears, over a dense tail of white noise that decays exponentially to
-60 dB over the room's reverberation time (RT60), low-passed by a one-pole
filter whose cutoff falls as the tail decays, since walls absorb the highs
first; each ear's noise is its own, so the tail comes out wide. The noise is
seeded, so the same bytes come out of every run. Replaces what is there; the
meta file is left to the asset database. Needs Python's standard library
alone.
"""

import math
import random
import struct
import sys
import wave
from pathlib import Path

RATE = 48000

# Each room: its RT60 in seconds, its tail's starting and ending cutoffs in Hz,
# its early reflections as (seconds, left gain, right gain), and a seed.
ROOMS = {
    # A long concrete tunnel: a flutter of reflections off the near walls, then
    # a dark tail that rings on.
    "tunnel": {
        "rt60": 2.2,
        "cutoff": (6000.0, 700.0),
        "early": [(0.007, 0.8, 0.5), (0.011, 0.4, 0.75), (0.019, 0.6, 0.45), (0.023, 0.35, 0.55),
                  (0.031, 0.45, 0.4), (0.043, 0.3, 0.35)],
        "seed": 1,
    },
}


def room_response(room):
    """The room's response as two lists of floats, the left and the right ear's."""
    rng = random.Random(room["seed"])
    frames = int(room["rt60"] * RATE)
    high, low = room["cutoff"]
    channels = []
    for ear in range(2):
        samples = [0.0] * frames
        state = 0.0
        for n in range(frames):
            t = n / RATE
            # -60 dB at the RT60: an amplitude of 10^(-3 t / rt60).
            envelope = 10.0 ** (-3.0 * t / room["rt60"])
            share = t / room["rt60"]
            cutoff = math.exp(math.log(high) + (math.log(low) - math.log(high)) * share)
            coefficient = 1.0 - math.exp(-2.0 * math.pi * cutoff / RATE)
            state += coefficient * (rng.uniform(-1.0, 1.0) - state)
            samples[n] = state * envelope * 0.5
        for seconds, left, right in room["early"]:
            samples[int(seconds * RATE)] += left if ear == 0 else right
        samples[0] += 1.0  # the direct sound
        channels.append(samples)
    return channels


def write_wav(path, channels):
    peak = max(max(abs(v) for v in channel) for channel in channels)
    scale = 0.95 / peak
    frames = bytearray()
    for left, right in zip(*channels):
        frames += struct.pack("<hh", round(left * scale * 32767), round(right * scale * 32767))
    with wave.open(str(path), "wb") as out:
        out.setnchannels(2)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(bytes(frames))


def main():
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("content")
    directory = root / "audio" / "impulse_responses"
    directory.mkdir(parents=True, exist_ok=True)
    for name, room in ROOMS.items():
        path = directory / f"{name}.wav"
        write_wav(path, room_response(room))
        print(f"wrote {path}")


if __name__ == "__main__":
    main()
