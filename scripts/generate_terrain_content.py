#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Writes the terrain demo's maps and layer textures: a 4 km x 4 km island
of hills, with mountains along its north and a lake to its south-east, a
flat plateau at its centre where scenes/terrain.scene.json drops its
bodies, and a square hole in the plateau.

  generate_terrain_content.py [content root]   (default: content/)

Writes terrain/terrain.heightmap.png (1025 x 1025 16-bit samples, a
sample every 4 m across the 4096 m terrain, 0 to 400 m high),
terrain/terrain.splatmap.png (1024 x 1024 RGBA: grass, rock, sand and
snow weights, from the height and the slope; all four 0 in the hole) and
textures/terrain/{grass,rock,sand,snow}.png (256 x 256, tiling), replacing
what is there; the meta files are left to the asset database. The heights
and the hole are what scripts/terrain/director.lua checks the terrain
against: keep its constants in step. Needs numpy.
"""

import struct
import sys
import zlib
from pathlib import Path

import numpy as np

SIZE_M = 4096.0
HEIGHT_SCALE = 400.0
SAMPLES = 1025
SPLAT = 1024
TEXTURE = 256

PLATEAU_HEIGHT = 60.0
PLATEAU_RADIUS = 160.0
PLATEAU_BLEND = 320.0
# The hole: a square of this side, centred at (HOLE_X, HOLE_Y), in metres.
HOLE_X = 60.0
HOLE_Y = 0.0
HOLE_SIDE = 24.0


def write_png(path, pixels, bit_depth, colour_type):
    """Writes @p pixels (rows of samples, uint8 or big-endian uint16 bytes)
    as a PNG, each row with the filter that leaves it smallest."""
    height = pixels.shape[0]
    rows = pixels.reshape(height, -1).view(np.uint8) if pixels.dtype != np.uint8 else pixels.reshape(height, -1)
    channels = {0: 1, 2: 3, 6: 4}[colour_type]
    bpp = channels * bit_depth // 8
    raw = rows.astype(np.int16)
    above = np.vstack([np.zeros((1, raw.shape[1]), np.int16), raw[:-1]])
    left = np.hstack([np.zeros((height, bpp), np.int16), raw[:, :-bpp]])
    upper_left = np.hstack([np.zeros((height, bpp), np.int16), above[:, :-bpp]])
    # Paeth's predictor: whichever of left, above and upper-left lies
    # nearest left + above - upper-left.
    estimate = left + above - upper_left
    pa, pb, pc = np.abs(estimate - left), np.abs(estimate - above), np.abs(estimate - upper_left)
    paeth = np.where((pa <= pb) & (pa <= pc), left, np.where(pb <= pc, above, upper_left))
    candidates = [raw, raw - left, raw - above, raw - (left + above) // 2, raw - paeth]
    filtered = [(candidate & 0xFF).astype(np.uint8) for candidate in candidates]
    # The usual heuristic: the filter whose bytes, read as signed, sum
    # smallest.
    scores = np.stack([np.abs(f.astype(np.int8).astype(np.int32)).sum(axis=1) for f in filtered])
    best = scores.argmin(axis=0)
    out = bytearray()
    for y in range(height):
        out.append(int(best[y]))
        out += filtered[best[y]][y].tobytes()

    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

    width = rows.shape[1] // bpp
    header = struct.pack(">IIBBBBB", width, height, bit_depth, colour_type, 0, 0, 0)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(bytes(out), 9)) +
                     chunk(b"IEND", b""))


def value_noise(rng, size, cells, wrap=False):
    """Smooth noise in [0, 1] over a size x size grid, from a grid of cells x
    cells random values interpolated with a smoothstep; tiling when @p wrap."""
    count = cells if wrap else cells + 1
    grid = rng.random((count, count))
    t = np.linspace(0.0, cells, size, endpoint=wrap is False) if not wrap else np.arange(size) * cells / size
    i0 = np.floor(t).astype(int)
    f = t - i0
    f = f * f * (3.0 - 2.0 * f)
    i0 = np.minimum(i0, count - 1) if not wrap else i0 % count
    i1 = (i0 + 1) % count if wrap else np.minimum(i0 + 1, count - 1)
    top = grid[i0][:, i0] * (1.0 - f)[None, :] + grid[i0][:, i1] * f[None, :]
    bottom = grid[i1][:, i0] * (1.0 - f)[None, :] + grid[i1][:, i1] * f[None, :]
    return top * (1.0 - f)[:, None] + bottom * f[:, None]


def fbm(rng, size, base_cells, octaves, wrap=False):
    total = np.zeros((size, size))
    amplitude = 1.0
    norm = 0.0
    for octave in range(octaves):
        total += amplitude * value_noise(rng, size, base_cells * 2 ** octave, wrap)
        norm += amplitude
        amplitude *= 0.5
    return total / norm


def smoothstep(edge0, edge1, x):
    t = np.clip((x - edge0) / (edge1 - edge0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def heights_m():
    rng = np.random.default_rng(609)
    # Sample (row, column): x along the columns from -2048, y down the rows from +2048.
    coords = np.linspace(-SIZE_M / 2.0, SIZE_M / 2.0, SAMPLES)
    x = coords[None, :]
    y = coords[::-1][:, None]
    hills = fbm(rng, SAMPLES, 4, 7)
    ridges = 1.0 - np.abs(2.0 * fbm(rng, SAMPLES, 6, 6) - 1.0)
    height = 30.0 + 140.0 * hills
    # Mountains along the north, a lake bowl to the south-east.
    height += 260.0 * smoothstep(600.0, 1700.0, y) * ridges ** 2
    lake = np.sqrt((x - 1100.0) ** 2 + (y + 900.0) ** 2)
    height -= 70.0 * (1.0 - smoothstep(200.0, 700.0, lake))
    # The plateau at the centre, blended into the hills around it.
    radius = np.sqrt(x ** 2 + y ** 2)
    flat = 1.0 - smoothstep(PLATEAU_RADIUS, PLATEAU_BLEND, radius)
    height = height * (1.0 - flat) + PLATEAU_HEIGHT * flat
    return np.clip(height, 0.0, HEIGHT_SCALE)


def splat(height):
    # The heightmap's cells resampled at the splat map's texel centres.
    spacing = SIZE_M / (SAMPLES - 1)
    centres = (np.arange(SPLAT) + 0.5) * (SAMPLES - 1) / SPLAT
    i0 = np.minimum(np.floor(centres).astype(int), SAMPLES - 2)
    f = centres - i0
    h = (height[i0][:, i0] * (1 - f)[None, :] + height[i0][:, i0 + 1] * f[None, :]) * (1 - f)[:, None] + \
        (height[i0 + 1][:, i0] * (1 - f)[None, :] + height[i0 + 1][:, i0 + 1] * f[None, :]) * f[:, None]
    gy, gx = np.gradient(height, spacing)
    slope_full = np.sqrt(gx ** 2 + gy ** 2)
    slope = slope_full[i0][:, i0]

    rock = smoothstep(0.45, 0.8, slope)
    snow = smoothstep(240.0, 290.0, h) * (1.0 - rock)
    sand = (1.0 - smoothstep(25.0, 45.0, h)) * (1.0 - rock)
    grass = np.clip(1.0 - rock - snow - sand, 0.0, 1.0)
    weights = np.stack([grass, rock, sand, snow], axis=-1)
    weights /= np.maximum(weights.sum(axis=-1, keepdims=True), 1e-6)
    texels = np.round(weights * 255.0).astype(np.uint8)
    # No texel but the hole's may be all 0.
    empty = texels.sum(axis=-1) == 0
    texels[empty, 0] = 255

    texel = SIZE_M / SPLAT
    x = -SIZE_M / 2.0 + (np.arange(SPLAT) + 0.5) * texel
    y = SIZE_M / 2.0 - (np.arange(SPLAT) + 0.5) * texel
    in_x = np.abs(x - HOLE_X) < HOLE_SIDE / 2.0
    in_y = np.abs(y - HOLE_Y) < HOLE_SIDE / 2.0
    texels[np.ix_(in_y, in_x)] = 0
    return texels


def layer_texture(seed, colour, contrast, cells):
    rng = np.random.default_rng(seed)
    detail = fbm(rng, TEXTURE, cells, 4, wrap=True)
    shade = 1.0 - contrast + contrast * detail
    image = np.clip(np.array(colour)[None, None, :] * shade[:, :, None], 0.0, 1.0)
    return (image * 255.0 + 0.5).astype(np.uint8)


def main():
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("content")
    height = heights_m()
    samples = np.round(height / HEIGHT_SCALE * 65535.0).astype(">u2")
    write_png(root / "terrain" / "terrain.heightmap.png", samples, 16, 0)
    write_png(root / "terrain" / "terrain.splatmap.png", splat(height), 8, 6)
    layers = {
        "grass": (11, (0.30, 0.45, 0.16), 0.35, 8),
        "rock": (12, (0.42, 0.40, 0.37), 0.5, 4),
        "sand": (13, (0.76, 0.68, 0.50), 0.25, 16),
        "snow": (14, (0.92, 0.94, 0.97), 0.12, 4),
    }
    for name, (seed, colour, contrast, cells) in layers.items():
        write_png(root / "textures" / "terrain" / f"{name}.png", layer_texture(seed, colour, contrast, cells), 8, 2)
    print(f"plateau {PLATEAU_HEIGHT} m within {PLATEAU_RADIUS} m of the centre; hole {HOLE_SIDE} m at "
          f"({HOLE_X}, {HOLE_Y})")


if __name__ == "__main__":
    main()
