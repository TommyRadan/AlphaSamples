#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Writes the particles demo's textures, the images the campfire's emitters
(particles/campfire.particles.json) draw their quads with.

  generate_particle_textures.py [content root]   (default: content/)

Two images, each the same bytes on every run (no randomness, no dependency
beyond the standard library), white in colour so an emitter's colour tints
them, their coverage in alpha:

  textures/particles/smoke.png   128x128 RGBA: a soft, cloudy puff.
  textures/particles/flame.png   256x256 RGBA: a flipbook of 4x4 frames of
                                 64x64, a flame's tongue licking upward and
                                 thinning out over its frames, which the
                                 flames emitter plays over a particle's life.

Replaces what is there; the meta files are left to the asset database.
"""

import math
import struct
import sys
import zlib
from pathlib import Path


def write_png(path, width, height, pixels):
    """Writes rows of 8-bit RGBA pixels as a PNG."""
    raw = bytearray()
    for row in pixels:
        raw.append(0)
        for pixel in row:
            raw.extend(pixel)

    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

    header = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) +
                     chunk(b"IEND", b""))


def byte(value):
    return max(0, min(255, int(round(value * 255.0))))


def smoothstep(edge0, edge1, x):
    t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
    return t * t * (3.0 - 2.0 * t)


def lattice(ix, iy, seed):
    """A value in [0, 1) for a lattice point, from an integer hash."""
    h = (ix * 374761393 + iy * 668265263 + seed * 2147483647) & 0xFFFFFFFF
    h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
    return ((h ^ (h >> 16)) & 0xFFFF) / 65536.0


def value_noise(x, y, seed):
    ix, iy = math.floor(x), math.floor(y)
    fx, fy = x - ix, y - iy
    sx, sy = fx * fx * (3.0 - 2.0 * fx), fy * fy * (3.0 - 2.0 * fy)
    a = lattice(ix, iy, seed)
    b = lattice(ix + 1, iy, seed)
    c = lattice(ix, iy + 1, seed)
    d = lattice(ix + 1, iy + 1, seed)
    return (a + (b - a) * sx) + ((c + (d - c) * sx) - (a + (b - a) * sx)) * sy


def fractal(x, y, seed, octaves=4):
    total, amplitude, scale, norm = 0.0, 1.0, 1.0, 0.0
    for octave in range(octaves):
        total += value_noise(x * scale, y * scale, seed + octave) * amplitude
        norm += amplitude
        amplitude *= 0.5
        scale *= 2.0
    return total / norm


def smoke():
    size = 128
    rows = []
    for y in range(size):
        row = []
        for x in range(size):
            u = (x + 0.5) / size * 2.0 - 1.0
            v = (y + 0.5) / size * 2.0 - 1.0
            radius = math.hypot(u, v)
            cloud = fractal(u * 3.0 + 7.0, v * 3.0 + 3.0, 11)
            falloff = 1.0 - smoothstep(0.35, 1.0, radius + (cloud - 0.5) * 0.5)
            alpha = falloff * (0.55 + 0.45 * cloud)
            row.append((255, 255, 255, byte(alpha)))
        rows.append(row)
    return size, rows


def flame():
    frame, columns = 64, 4
    size = frame * columns
    rows = [[(255, 255, 255, 0)] * size for _ in range(size)]
    for index in range(columns * columns):
        life = index / (columns * columns - 1)
        left = (index % columns) * frame
        top = (index // columns) * frame
        for y in range(frame):
            for x in range(frame):
                u = (x + 0.5) / frame * 2.0 - 1.0
                # The image's up is +v: the tongue rises from the bottom.
                v = 1.0 - (y + 0.5) / frame * 2.0
                height = (v + 1.0) * 0.5
                lick = fractal(u * 2.5 + index * 0.37, height * 3.0 - index * 0.45, 5)
                width = (0.75 - 0.25 * life) * (1.0 - height) ** 0.8 + 0.05
                sway = (lick - 0.5) * 0.5 * height
                body = 1.0 - smoothstep(width * 0.6, width, abs(u - sway))
                fade = 1.0 - smoothstep(0.55 - 0.3 * life, 1.0 - 0.3 * life, height + (lick - 0.5) * 0.4)
                alpha = body * fade * (0.6 + 0.4 * lick) * (1.0 - 0.5 * life)
                core = 1.0 - smoothstep(0.0, width * 0.5, abs(u - sway))
                warmth = 0.75 + 0.25 * core
                rows[top + y][left + x] = (byte(warmth), byte(warmth), byte(warmth), byte(alpha))
    return size, rows


def main():
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("content")
    directory = root / "textures" / "particles"
    directory.mkdir(parents=True, exist_ok=True)
    for name, make in (("smoke.png", smoke), ("flame.png", flame)):
        size, pixels = make()
        write_png(directory / name, size, size, pixels)
        print(directory / name)


if __name__ == "__main__":
    main()
