#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Writes the talking head sample's lines: three lines of speech-like audio,
mono 16-bit WAV at 22.05 kHz, as content/audio/talking_head/<line>.wav,
their dialogue file, content/audio/talking_head/talking_head.dialogue.json,
and their English text, content/localization/talking_head.en.strings.json.

Each word is as many voiced syllables as it has (a glottal buzz shaped by a
vowel's formants), an s a short hiss, with a pause after each word and a
longer one after a comma, so the cook's alignment has a word to each run of
speech. The same bytes come out of every run. Replaces what is there; the
meta files are left to the asset database. Needs numpy.

Usage: scripts/generate_talking_head.py
"""

import json
import wave
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parent.parent
RATE = 22050
SYLLABLE = 0.17
PAUSE = 0.08
COMMA = 0.3
VOWELS = {
    "a": (730, 1090, 2440),
    "e": (530, 1840, 2480),
    "i": (390, 1990, 2550),
    "o": (570, 840, 2410),
    "u": (440, 1020, 2240),
}

# Each line: its text and its words, each as its syllables' vowels, "s" for a hiss, "," for a comma's pause.
LINES = {
    "hello": ("Hello there, my friend.", ["eo", "e", ",", "a", "e"]),
    "welcome": ("Welcome to the talking head.", ["eo", "u", "e", "ai", "e"]),
    "goodbye": ("See you soon, goodbye.", ["si", "u", "su", ",", "ua"]),
}


def buzz(seconds, pitch):
    t = np.arange(int(seconds * RATE)) / RATE
    phase = 2.0 * np.pi * np.cumsum(np.linspace(pitch, pitch * 0.92, t.size)) / RATE
    out = np.zeros_like(t)
    for k in range(1, int(4000 / pitch) + 1):
        out += np.sin(k * phase) / k
    return out


def resonate(signal, frequency, bandwidth):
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


def envelope(size):
    t = np.arange(size) / size
    return 0.5 - 0.5 * np.cos(2.0 * np.pi * t)


def syllable(vowel, pitch):
    source = buzz(SYLLABLE, pitch)
    voiced = sum(resonate(source, f, 80.0 + 0.05 * f) * w for f, w in zip(VOWELS[vowel], (1.0, 0.6, 0.3)))
    return voiced / np.max(np.abs(voiced)) * envelope(voiced.size)


def hiss(seed):
    size = int(0.1 * RATE)
    noise = np.random.default_rng(seed).uniform(-1.0, 1.0, size)
    return 0.12 * noise * envelope(size)


def spoken(words, seed):
    parts = [np.zeros(int(0.15 * RATE))]
    count = 0
    for word in words:
        if word == ",":
            parts.append(np.zeros(int(COMMA * RATE)))
            continue
        for sound in word:
            if sound == "s":
                parts.append(hiss(seed + count))
            else:
                parts.append(0.8 * syllable(sound, 165.0 * (1.0 + 0.12 * np.sin(1.3 * count) - 0.015 * count)))
            count += 1
        parts.append(np.zeros(int(PAUSE * RATE)))
    parts.append(np.zeros(int(0.15 * RATE)))
    return np.concatenate(parts)


def write_wav(signal, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(RATE)
        file.writeframes((np.clip(signal, -1.0, 1.0) * 32767.0).astype("<i2").tobytes())


def main():
    audio = ROOT / "content" / "audio" / "talking_head"
    for index, (line, (_, words)) in enumerate(LINES.items()):
        write_wav(spoken(words, 100 * index), audio / f"{line}.wav")
    dialogue = {
        "format": "alphaengine.dialogue",
        "version": 1,
        "audio": "audio/talking_head/{id}.wav",
        "lines": [{"id": line, "speaker": "talking_head.speaker", "text_key": f"talking_head.{line}"} for line in LINES],
    }
    (audio / "talking_head.dialogue.json").write_text(json.dumps(dialogue, indent=4) + "\n")
    strings = {
        "format": "alphaengine.strings",
        "version": 1,
        "locale": "en",
        "strings": {"talking_head": {"speaker": "Head", **{line: text for line, (text, _) in LINES.items()}}},
    }
    (ROOT / "content" / "localization" / "talking_head.en.strings.json").write_text(json.dumps(strings, indent=4) + "\n")


if __name__ == "__main__":
    main()
