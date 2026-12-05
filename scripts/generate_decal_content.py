#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Writes the decal demo's textures, the maps scenes/decals.scene.json's
decals project.

  generate_decal_content.py [content root]   (default: content/)

Four small images, each the same bytes on every run (no randomness, no
dependency beyond the standard library):

  textures/decals/splat.png         128x128 RGBA: a paint splat, white so a
                                    decal's colour tints it, its coverage in
                                    alpha, soft at the rim.
  textures/decals/arrow.png         128x128 RGBA: an arrow pointing up the
                                    image with a bar along its right edge, so
                                    a decal's orientation shows.
  textures/decals/dent_normal.png   128x128 RGB: the tangent-space normal map
                                    (glTF convention, +Y up the image) of a
                                    round dent with a raised rim.
  textures/decals/plate_surface.png 128x128 RGB: a surface map in the glTF
                                    ORM layout (G roughness, B metalness): a
                                    polished metal plate with rough rivets.

Replaces what is there; the meta files are left to the asset database (the
normal and surface maps' are linear).
"""

import math
import struct
import sys
import zlib
from pathlib import Path

SIZE = 128


def write_png(path, pixels, channels):
    """Writes rows of 8-bit pixels (each a tuple of `channels` ints) as a PNG."""
    colour_type = {3: 2, 4: 6}[channels]
    raw = bytearray()
    for row in pixels:
        raw.append(0)
        for pixel in row:
            raw.extend(pixel)

    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

    header = struct.pack(">IIBBBBB", SIZE, SIZE, 8, colour_type, 0, 0, 0)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(bytes(raw), 9)) +
                     chunk(b"IEND", b""))


def byte(value):
    return max(0, min(255, int(round(value * 255.0))))


def smoothstep(edge0, edge1, x):
    t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
    return t * t * (3.0 - 2.0 * t)


def centred(x, y):
    """The texel's centre in [-1, 1], +y up the image."""
    return (x + 0.5) / SIZE * 2.0 - 1.0, 1.0 - (y + 0.5) / SIZE * 2.0


def splat():
    rows = []
    for y in range(SIZE):
        row = []
        for x in range(SIZE):
            u, v = centred(x, y)
            angle = math.atan2(v, u)
            radius = math.hypot(u, v)
            # Lobes of a few frequencies give the splat a ragged outline.
            edge = 0.62 + 0.12 * math.sin(5.0 * angle) + 0.07 * math.sin(11.0 * angle + 1.3) + \
                0.04 * math.sin(23.0 * angle + 0.4)
            body = 1.0 - smoothstep(edge - 0.08, edge, radius)
            # Two droplets beside it.
            for cx, cy, r in ((0.78, 0.55, 0.09), (-0.7, -0.68, 0.07)):
                body = max(body, 1.0 - smoothstep(r - 0.03, r, math.hypot(u - cx, v - cy)))
            shade = 0.85 + 0.15 * (1.0 - radius)
            row.append((byte(shade), byte(shade), byte(shade), byte(body)))
        rows.append(row)
    return rows


def arrow():
    rows = []
    for y in range(SIZE):
        row = []
        for x in range(SIZE):
            u, v = centred(x, y)
            shaft = abs(u) < 0.14 and -0.75 < v < 0.25
            head = v >= 0.25 and v < 0.8 and abs(u) < (0.8 - v) * 0.9
            bar = u > 0.7 and abs(v) < 0.85
            inside = shaft or head or bar
            colour = (1.0, 1.0, 1.0) if not bar else (1.0, 0.25, 0.2)
            row.append((byte(colour[0]), byte(colour[1]), byte(colour[2]), 255 if inside else 0))
        rows.append(row)
    return rows


def dent_height(u, v):
    radius = math.hypot(u, v)
    # A bowl falling to -1 at the centre, then a rim rising past the surface.
    bowl = -math.cos(min(radius / 0.6, 1.0) * math.pi * 0.5)
    rim = 0.35 * math.exp(-((radius - 0.68) / 0.08) ** 2)
    fade = 1.0 - smoothstep(0.8, 0.95, radius)
    return (bowl * (radius < 0.6) + rim) * fade


def dent_normal():
    step = 2.0 / SIZE
    depth = 0.25
    rows = []
    for y in range(SIZE):
        row = []
        for x in range(SIZE):
            u, v = centred(x, y)
            du = (dent_height(u + step, v) - dent_height(u - step, v)) / (2.0 * step) * depth
            dv = (dent_height(u, v + step) - dent_height(u, v - step)) / (2.0 * step) * depth
            nx, ny, nz = -du, -dv, 1.0
            length = math.sqrt(nx * nx + ny * ny + nz * nz)
            row.append(tuple(byte(c / length * 0.5 + 0.5) for c in (nx, ny, nz)))
        rows.append(row)
    return rows


def plate_surface():
    rows = []
    for y in range(SIZE):
        row = []
        for x in range(SIZE):
            u, v = centred(x, y)
            rivet = min(math.hypot(abs(u) - 0.75, abs(v) - 0.75), math.hypot(u, abs(v) - 0.75),
                        math.hypot(abs(u) - 0.75, v))
            on_rivet = 1.0 - smoothstep(0.08, 0.11, rivet)
            brushed = 0.08 * (0.5 + 0.5 * math.sin(y * 0.9))
            roughness = 0.18 + brushed + on_rivet * 0.6
            metalness = 1.0 - on_rivet * 0.9
            row.append((255, byte(roughness), byte(metalness)))
        rows.append(row)
    return rows


def main():
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent / "content"
    out = root / "textures" / "decals"
    out.mkdir(parents=True, exist_ok=True)
    write_png(out / "splat.png", splat(), 4)
    write_png(out / "arrow.png", arrow(), 4)
    write_png(out / "dent_normal.png", dent_normal(), 3)
    write_png(out / "plate_surface.png", plate_surface(), 3)


if __name__ == "__main__":
    main()
