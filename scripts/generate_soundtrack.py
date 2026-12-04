#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Writes the soundtrack demo's music: sixteen seconds of a slow chord
progression over a bass line, stereo at 44.1 kHz, as audio/soundtrack.ogg
(Ogg Vorbis).

  generate_soundtrack.py [content root]   (default: content/)

Long enough that the engine streams it rather than decoding it whole
(clips of 10 seconds or more stream by default), and a seamless loop:
every note fades in and out within its bar, so the last sample leads
into the first. Uncooked, the runner streams the Vorbis file as it is;
cooked, the meta's import settings have the cook encode it as Opus
(projects/soundtrack). Replaces what is there; the meta file is left to
the asset database. Needs numpy and ffmpeg with libvorbis.
"""

import subprocess
import sys
import tempfile
import wave
from pathlib import Path

import numpy as np

RATE = 44100
BAR = 2.0
# A minor, F major, C major, G major, twice: one chord a bar.
CHORDS = [
    (57, 60, 64),
    (53, 57, 60),
    (48, 52, 55),
    (55, 59, 62),
] * 2


def frequency(note):
    return 440.0 * 2.0 ** ((note - 69) / 12.0)


def tone(note, seconds, harmonics):
    t = np.arange(int(seconds * RATE)) / RATE
    wave_ = sum(np.sin(2.0 * np.pi * frequency(note) * k * t) / (k * k) for k in range(1, harmonics + 1))
    # A raised-cosine envelope: silent at both ends of the bar, so bars join
    # without a click and the last one leads into the first.
    envelope = 0.5 - 0.5 * np.cos(2.0 * np.pi * t / seconds)
    return wave_ * envelope


def music():
    bar_frames = int(BAR * RATE)
    left = np.zeros(bar_frames * len(CHORDS))
    right = np.zeros_like(left)
    for index, chord in enumerate(CHORDS):
        start = index * bar_frames
        pad = sum(tone(note, BAR, 3) for note in chord) / len(chord)
        bass = tone(chord[0] - 12, BAR, 2)
        # The pad leans left, the bass right.
        left[start:start + bar_frames] += 0.30 * pad + 0.20 * bass
        right[start:start + bar_frames] += 0.20 * pad + 0.30 * bass
    return np.stack([left, right], axis=1)


def main():
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("content")
    out = root / "audio" / "soundtrack.ogg"
    out.parent.mkdir(parents=True, exist_ok=True)
    samples = (np.clip(music(), -1.0, 1.0) * 32767.0).astype("<i2")
    with tempfile.TemporaryDirectory() as scratch:
        source = Path(scratch) / "soundtrack.wav"
        with wave.open(str(source), "wb") as file:
            file.setnchannels(2)
            file.setsampwidth(2)
            file.setframerate(RATE)
            file.writeframes(samples.tobytes())
        subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-i", str(source), "-c:a", "libvorbis",
                        "-q:a", "0", "-map_metadata", "-1", "-fflags", "+bitexact", "-flags:a", "+bitexact",
                        str(out)],
                       check=True)
    print(f"wrote {out} ({out.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
