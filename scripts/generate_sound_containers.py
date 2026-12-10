#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Writes the sound containers sample's impacts and engine loops, mono at
22.05 kHz, as Ogg Vorbis:

  audio/impacts/impact_<n>.ogg   four crates knocking into the ground, a third
                                 of a second each, each of another size and
                                 another seed of noise;
  audio/engine/idle.ogg          an engine idling, a looping second;
  audio/engine/drive.ogg         the same engine pulling hard, a looping second.

  generate_sound_containers.py [content root]   (default: content/)

An engine loop is a sum of harmonics of a firing rate that fits a whole
number of cycles in the second, with a seeded rumble whose noise wraps
around, so it loops without a seam. The noise is seeded, so the same bytes
come out of every run. Replaces what is there; the meta files are left to
the asset database. The footsteps come from generate_footstep.py. Needs
numpy and ffmpeg with libvorbis.
"""

import subprocess
import sys
import tempfile
import wave
from pathlib import Path

import numpy as np

RATE = 22050


def low_pass(signal, cutoff, wrap=False):
    """A one-pole low-pass filter at cutoff Hz; with wrap, run twice so the
    end flows into the start."""
    alpha = 1.0 - np.exp(-2.0 * np.pi * cutoff / RATE)
    out = np.zeros_like(signal)
    y = 0.0
    for _ in range(2 if wrap else 1):
        for index, x in enumerate(signal):
            y += alpha * (x - y)
            out[index] = y
    return out


def impact(seed, size):
    """A crate of relative size knocking into the ground."""
    rng = np.random.default_rng(seed)
    seconds = 0.33
    t = np.arange(int(seconds * RATE)) / RATE
    body = 90.0 / size
    tone = sum(np.sin(2.0 * np.pi * body * ratio * t) * amp
               for ratio, amp in ((1.0, 1.0), (2.37, 0.45), (3.91, 0.25)))
    tone *= np.exp(-t / (0.06 * size))
    crack = low_pass(rng.standard_normal(t.size), 3000.0 / size) * np.exp(-t / 0.012)
    hit = 1.2 * tone + 2.0 * crack
    hit *= np.clip(t / 0.001, 0.0, 1.0) * np.clip((seconds - t) / 0.05, 0.0, 1.0)
    return hit / np.max(np.abs(hit)) * 0.8


def engine(firing, roughness, seed):
    """A second of an engine firing at firing Hz, looping."""
    rng = np.random.default_rng(seed)
    t = np.arange(RATE) / RATE
    firing = 2 * round(firing / 2)
    hum = sum(np.sin(2.0 * np.pi * firing * harmonic * t + harmonic) / harmonic ** 0.8
              for harmonic in range(1, 9))
    # Each firing a little uneven: an amplitude wobble at the firing rate's half.
    hum *= 1.0 + 0.25 * np.sin(np.pi * firing * t)
    rumble = low_pass(rng.standard_normal(t.size), 400.0 + 1200.0 * roughness, wrap=True)
    loop = hum + roughness * 3.0 * rumble
    return loop / np.max(np.abs(loop)) * 0.7


def write_ogg(samples, out):
    """Writes the mono samples to out as Ogg Vorbis."""
    out.parent.mkdir(parents=True, exist_ok=True)
    pcm = (samples * 32767.0).astype("<i2")
    with tempfile.TemporaryDirectory() as scratch:
        source = Path(scratch) / "sound.wav"
        with wave.open(str(source), "wb") as file:
            file.setnchannels(1)
            file.setsampwidth(2)
            file.setframerate(RATE)
            file.writeframes(pcm.tobytes())
        subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-i", str(source), "-c:a", "libvorbis",
                        "-q:a", "4", "-map_metadata", "-1", "-fflags", "+bitexact", "-flags:a", "+bitexact",
                        str(out)],
                       check=True)
    print(f"wrote {out} ({out.stat().st_size} bytes)")


def main():
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("content")
    for index, size in enumerate((1.0, 1.3, 0.8, 1.6)):
        write_ogg(impact(3000 + index, size), root / "audio" / "impacts" / f"impact_{index + 1}.ogg")
    write_ogg(engine(32.0, 0.2, 4000), root / "audio" / "engine" / "idle.ogg")
    write_ogg(engine(70.0, 0.6, 4001), root / "audio" / "engine" / "drive.ogg")


if __name__ == "__main__":
    main()
