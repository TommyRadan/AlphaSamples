#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Writes the mixer demo's line of dialogue: about two seconds of speech-like
murmur, mono at 22.05 kHz, as audio/dialogue.ogg (Ogg Vorbis), and the
dialogue demo's lines, each a second or so of the same murmur in a
speaker's voice, as audio/dialogue/<locale>/<line>.ogg: the traveller's and
the guard's four lines in English and German, each locale's words their own,
and the guard's shout in English alone, which the German run falls back to.

  generate_dialogue.py [content root]   (default: content/)

Each syllable is a glottal buzz whose pitch falls a little, shaped by three
vowel formants and faded in and out, with short pauses between words, so it
reads as a voice the music ducks under without being a recording of one.
The same bytes come out of every run. Replaces what is there; the meta file
is left to the asset database. Needs numpy and ffmpeg with libvorbis.
"""

import subprocess
import sys
import tempfile
import wave
from pathlib import Path

import numpy as np

RATE = 22050
# The formants of a few vowels, in Hz: a, e, i, o, u.
VOWELS = {
    "a": (730, 1090, 2440),
    "e": (530, 1840, 2480),
    "i": (390, 1990, 2550),
    "o": (570, 840, 2410),
    "u": (440, 1020, 2240),
}
# Words as vowels, each syllable 0.16 s, with a pause after each word.
WORDS = ["oa", "ei", "aou", "ia", "oe"]
SYLLABLE = 0.16
PAUSE = 0.09


def buzz(seconds, start_pitch, end_pitch):
    """A band-limited glottal pulse train whose pitch glides from start to end."""
    t = np.arange(int(seconds * RATE)) / RATE
    pitch = np.linspace(start_pitch, end_pitch, t.size)
    phase = 2.0 * np.pi * np.cumsum(pitch) / RATE
    # Harmonics up to 4 kHz with a falling spectrum, as a voice's source has.
    wave_ = np.zeros_like(t)
    for k in range(1, int(4000 / start_pitch) + 1):
        wave_ += np.sin(k * phase) / k
    return wave_


def resonate(signal, frequency, bandwidth):
    """A two-pole resonator at frequency with the given bandwidth, unity gain at its peak."""
    radius = np.exp(-np.pi * bandwidth / RATE)
    theta = 2.0 * np.pi * frequency / RATE
    a1 = -2.0 * radius * np.cos(theta)
    a2 = radius * radius
    gain = 1.0 - radius
    out = np.zeros_like(signal)
    y1 = y2 = 0.0
    for index, x in enumerate(signal):
        y = gain * x - a1 * y1 - a2 * y2
        out[index] = y
        y2, y1 = y1, y
    return out


def syllable(vowel, pitch):
    source = buzz(SYLLABLE, pitch, pitch * 0.9)
    voiced = sum(resonate(source, f, 80.0 + 0.05 * f) * weight
                 for f, weight in zip(VOWELS[vowel], (1.0, 0.6, 0.3)))
    # A raised-cosine envelope, so syllables start and end without a click.
    t = np.arange(voiced.size) / voiced.size
    return voiced * (0.5 - 0.5 * np.cos(2.0 * np.pi * t))


def dialogue():
    parts = []
    count = 0
    for word in WORDS:
        for vowel in word:
            # The intonation wanders around 150 Hz from syllable to syllable, falling towards the end.
            pitch = 150.0 + 25.0 * np.sin(1.7 * count) - 2.0 * count
            parts.append(syllable(vowel, pitch))
            count += 1
        parts.append(np.zeros(int(PAUSE * RATE)))
    line = np.concatenate(parts)
    return line / np.max(np.abs(line)) * 0.8


# The dialogue demo's lines: (speaker's pitch in Hz, words as vowels) by locale and line.
SPEAKERS = {"traveller": 210.0, "guard": 115.0}
LINES = {
    "en": {
        "traveller_greet": ("traveller", ["ei", "oa"]),
        "guard_reply": ("guard", ["a", "ou", "ei"]),
        "traveller_ask": ("traveller", ["ia", "o", "eia"]),
        "guard_answer": ("guard", ["oa", "ue"]),
        "guard_alarm": ("guard", ["aa", "a"]),
    },
    "de": {
        "traveller_greet": ("traveller", ["ua", "eo"]),
        "guard_reply": ("guard", ["i", "oe", "au"]),
        "traveller_ask": ("traveller", ["ei", "ua", "oi"]),
        "guard_answer": ("guard", ["eu", "ia"]),
    },
}


def spoken(words, base_pitch):
    """A line of words in a voice around base_pitch, its intonation falling to its end."""
    parts = []
    count = 0
    for word in words:
        for vowel in word:
            pitch = base_pitch * (1.0 + 0.15 * np.sin(1.3 * count) - 0.02 * count)
            parts.append(syllable(vowel, pitch))
            count += 1
        parts.append(np.zeros(int(PAUSE * RATE)))
    line = np.concatenate(parts)
    return line / np.max(np.abs(line)) * 0.8


def write_ogg(signal, out, quality):
    """Writes the mono signal to out as Ogg Vorbis at the quality given."""
    out.parent.mkdir(parents=True, exist_ok=True)
    samples = (signal * 32767.0).astype("<i2")
    with tempfile.TemporaryDirectory() as scratch:
        source = Path(scratch) / "line.wav"
        with wave.open(str(source), "wb") as file:
            file.setnchannels(1)
            file.setsampwidth(2)
            file.setframerate(RATE)
            file.writeframes(samples.tobytes())
        subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-i", str(source), "-c:a", "libvorbis",
                        "-q:a", str(quality), "-map_metadata", "-1", "-fflags", "+bitexact", "-flags:a", "+bitexact",
                        str(out)],
                       check=True)
    print(f"wrote {out} ({out.stat().st_size} bytes)")


def main():
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("content")
    for locale, lines in LINES.items():
        for line, (speaker, words) in lines.items():
            write_ogg(spoken(words, SPEAKERS[speaker]), root / "audio" / "dialogue" / locale / f"{line}.ogg", 2)
    out = root / "audio" / "dialogue.ogg"
    out.parent.mkdir(parents=True, exist_ok=True)
    samples = (dialogue() * 32767.0).astype("<i2")
    with tempfile.TemporaryDirectory() as scratch:
        source = Path(scratch) / "dialogue.wav"
        with wave.open(str(source), "wb") as file:
            file.setnchannels(1)
            file.setsampwidth(2)
            file.setframerate(RATE)
            file.writeframes(samples.tobytes())
        subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-i", str(source), "-c:a", "libvorbis",
                        "-q:a", "2", "-map_metadata", "-1", "-fflags", "+bitexact", "-flags:a", "+bitexact",
                        str(out)],
                       check=True)
    print(f"wrote {out} ({out.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
