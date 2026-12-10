#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Writes the interactive music sample's stems and stingers, stereo at 48 kHz,
as Ogg Vorbis, all at 120 beats a minute in 4/4:

  audio/music/explore_pad.ogg     two bars of a slow minor chord pad;
  audio/music/explore_pulse.ogg   two bars of a soft eighth-note pulse, the
                                  stem the "intensity" parameter brings in;
  audio/music/riser.ogg           a beat of pickup and a bar of a rising
                                  noise sweep, the bridge into combat;
  audio/music/combat_bass.ogg     two bars of a driving bass line;
  audio/music/combat_drums.ogg    two bars of kicks and snares;
  audio/music/hit.ogg             a short stinger, a struck chord.

  generate_music_stems.py [content root]   (default: content/)

Each stem is its segment's length plus a half-second tail, which rings on
under the next segment, and the stems of a segment share its downbeats, so
they play in lock step. The noise is seeded, so the same bytes come out of
every run. Replaces what is there; the meta files are left to the asset
database. Needs numpy and ffmpeg with libvorbis.
"""

import subprocess
import sys
import tempfile
import wave
from pathlib import Path

import numpy as np

RATE = 48000
BEAT = 0.5  # seconds at 120 beats a minute
BAR = 4 * BEAT
TAIL = 0.5


def note(semitones_from_a):
    """The frequency of the note that many semitones from A 220 Hz."""
    return 220.0 * 2.0 ** (semitones_from_a / 12.0)


def envelope(t, attack, decay):
    """An attack ramp and an exponential decay over the times t."""
    return np.clip(t / attack, 0.0, 1.0) * np.exp(-t / decay)


def frames(seconds):
    return int(round(seconds * RATE))


def place(out, start, sound):
    """Adds sound into out from frame start, clipped to out's end."""
    end = min(out.shape[0], start + sound.shape[0])
    out[start:end] += sound[: end - start]


def pad():
    """A minor chord, swelling over each bar, then ringing out."""
    length = 2 * BAR + TAIL
    t = np.arange(frames(length)) / RATE
    chords = ((0, 3, 7), (-4, 0, 3))  # A minor, F major
    left = np.zeros(t.size)
    right = np.zeros(t.size)
    for bar, chord in enumerate(chords):
        start = frames(bar * BAR)
        local = t[: frames(BAR + TAIL)]
        swell = np.clip(local / 0.3, 0.0, 1.0) * np.where(local < BAR, 1.0, np.exp(-(local - BAR) / 0.15))
        for index, semitones in enumerate(chord):
            frequency = note(semitones)
            detune = 1.0 + 0.002 * (index - 1)
            tone = np.sin(2 * np.pi * frequency * local) + 0.3 * np.sin(2 * np.pi * 2 * frequency * detune * local)
            place(left, start, tone * swell * (0.6 + 0.2 * index))
            place(right, start, tone * swell * (1.0 - 0.2 * index))
    return np.stack([left, right], axis=1)


def pulse():
    """Eighth notes on the chord's root, plucked."""
    length = 2 * BAR + TAIL
    out = np.zeros((frames(length), 2))
    t = np.arange(frames(BEAT)) / RATE
    for eighth in range(16):
        root = note(12 if eighth < 8 else 8)
        pluck = np.sin(2 * np.pi * root * t) * envelope(t, 0.003, 0.08)
        pan = 0.3 if eighth % 2 == 0 else 0.7
        place(out, frames(eighth * BEAT / 2), np.stack([pluck * (1 - pan), pluck * pan], axis=1))
    return out


def riser(rng):
    """A beat of pickup, then a bar of noise sweeping up, cut on the next downbeat."""
    length = BEAT + BAR + TAIL
    t = np.arange(frames(length)) / RATE
    noise = rng.standard_normal((t.size, 2))
    # A one-pole low-pass whose cutoff rises with the sweep.
    cutoff = 200.0 * 2.0 ** (6.0 * np.clip(t / (BEAT + BAR), 0.0, 1.0))
    alpha = 1.0 - np.exp(-2 * np.pi * cutoff / RATE)
    out = np.zeros_like(noise)
    state = np.zeros(2)
    for index in range(t.size):
        state += alpha[index] * (noise[index] - state)
        out[index] = state
    gain = np.clip(t / (BEAT + BAR), 0.0, 1.0) ** 2
    gain *= np.where(t < BEAT + BAR, 1.0, np.exp(-(t - BEAT - BAR) / 0.05))
    return out * gain[:, None] * 3.0


def bass():
    """Sixteenth notes of a saw bass, two bars, on A then F."""
    length = 2 * BAR + TAIL
    out = np.zeros((frames(length), 2))
    t = np.arange(frames(BEAT / 4)) / RATE
    for sixteenth in range(32):
        root = note(-12 if sixteenth < 16 else -16)
        if sixteenth % 4 == 3:
            root *= 2
        saw = 2.0 * ((root * t) % 1.0) - 1.0
        hit = saw * envelope(t, 0.002, 0.06)
        place(out, frames(sixteenth * BEAT / 4), np.stack([hit, hit], axis=1))
    return out


def drums(rng):
    """Kicks on every beat, snares on two and four, over two bars."""
    length = 2 * BAR + TAIL
    out = np.zeros((frames(length), 2))
    t = np.arange(frames(0.3)) / RATE
    kick = np.sin(2 * np.pi * (50 + 100 * np.exp(-t / 0.03)) * t) * envelope(t, 0.001, 0.12)
    snare = (0.5 * np.sin(2 * np.pi * 190 * t) + rng.standard_normal(t.size)) * envelope(t, 0.001, 0.07)
    for beat in range(8):
        place(out, frames(beat * BEAT), np.stack([kick, kick], axis=1))
        if beat % 2 == 1:
            place(out, frames(beat * BEAT), np.stack([snare * 0.6, snare * 0.4], axis=1))
    return out


def hit():
    """A struck chord, half a second and a tail."""
    t = np.arange(frames(1.0)) / RATE
    chord = sum(np.sin(2 * np.pi * note(semitones + 12) * t) for semitones in (0, 3, 7, 12))
    sound = chord * envelope(t, 0.002, 0.25)
    return np.stack([sound, sound * 0.9], axis=1)


def normalise(samples, peak):
    return samples / np.max(np.abs(samples)) * peak


def write_ogg(samples, out):
    """Writes the stereo samples to out as Ogg Vorbis."""
    out.parent.mkdir(parents=True, exist_ok=True)
    pcm = (np.clip(samples, -1.0, 1.0) * 32767.0).astype("<i2")
    with tempfile.TemporaryDirectory() as scratch:
        source = Path(scratch) / "sound.wav"
        with wave.open(str(source), "wb") as file:
            file.setnchannels(2)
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
    music = root / "audio" / "music"
    rng = np.random.default_rng(6100)
    write_ogg(normalise(pad(), 0.35), music / "explore_pad.ogg")
    write_ogg(normalise(pulse(), 0.3), music / "explore_pulse.ogg")
    write_ogg(normalise(riser(rng), 0.4), music / "riser.ogg")
    write_ogg(normalise(bass(), 0.35), music / "combat_bass.ogg")
    write_ogg(normalise(drums(rng), 0.45), music / "combat_drums.ogg")
    write_ogg(normalise(hit(), 0.4), music / "hit.ogg")


if __name__ == "__main__":
    main()
