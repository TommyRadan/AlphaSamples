#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Writes the open world demo's content (projects/open_world): a world of
16 by 16 km with its origin at the south-west corner, an island with
meadows, woods, highlands, a lake and a coast, roads between ten villages
built from prefabs, and the startup scene with the car, the walker and the
agents its director drives (content/scripts/open_world/director.lua).

  generate_open_world_content.py [--jobs n] [--window x y n] <output directory>

The output, several tens of megabytes, is not committed: scripts/open_world.py
writes it into the build tree and cooks it. What is committed is the seed,
projects/open_world/seed.json: the seed of the noise, the shape of the
land, where the villages, the lake and the roads lie. The output directory
is a content root of its own, which the generator empties first and which
holds everything the project loads, the shared assets it uses (the plants,
the ground's textures, the scripts) copied from content/.

The same seed gives the same bytes on every platform and with any number
of --jobs: the heights, the plants and the layout are worked out with
additions, multiplications, divisions and square roots of doubles alone,
which IEEE 754 rounds the same everywhere, never with a sine or a power,
whose last bit is the C library's; the images are written without
compression, whose result is the zlib version's; and every meta file is
written here, with a GUID made from the asset's path.

The world is edited as one: its objects are in one split scene, on two
grids, and the engine's partition cuts it into cells as the cook runs
(assets/world_partition.hpp in the engine).

  ground  cells of 512 m: a tile each of the one terrain (its heights,
          heightfield collider, trees and bushes), and the road across it
  props   cells of 128 m: the villages' houses, wells and fences, the
          lamps of the night layer and the stalls of the day layer, and
          the grass beside the main road

It prints a digest of what it wrote, the shared assets aside, which
scripts/open_world.py holds to the committed one.

--window keeps n by n cells of the ground grid from cell (x, y) on and
what stands on them, to try a change on a small part of the world.
"""

import argparse
import hashlib
import json
import math
import multiprocessing
import os
import shutil
import struct
import sys
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SEED = ROOT / "projects/open_world/seed.json"

STEP = 4  # metres between two samples of the heightmap
SPLAT_STEP = 8  # metres a pixel of the splat map spans
BLEND = 56.0  # metres over which the ground beside a road returns to its own height
ROAD_BED = 9.0  # metres each side of a road's middle that are level with it
ROAD_HALF = 4.0  # half the paved width
ROAD_SPACING = 8.0  # metres between two points of a road
ROAD_LIFT = 0.05  # metres the paving lies above the ground
VERTEX = "position_uv_normal_tangent"
BOX = "box:1x1x1:1x1x1:" + VERTEX
SPHERE = "sphere:12x16:" + VERTEX

# The shared assets the project uses, by their paths under content/, copied with their meta files.
SHARED = [
    "models/forest/grass.gltf", "models/forest/grass.bin", "models/forest/bush.gltf", "models/forest/bush.bin",
    "models/forest/tree.gltf", "models/forest/tree.bin",
    "textures/forest/grass.png", "textures/forest/bush.png", "textures/forest/tree.png",
    "textures/terrain/grass.png", "textures/terrain/rock.png", "textures/terrain/sand.png",
    "scripts/demo/quit_on_escape.lua", "scripts/third_person/follow_camera.lua",
    "scripts/open_world/director.lua",
]


# --- Arithmetic every platform rounds alike -------------------------------------------------------------------


def smooth(t):
    return t * t * (3.0 - 2.0 * t)


def smoothstep(edge0, edge1, value):
    return smooth(min(1.0, max(0.0, (value - edge0) / (edge1 - edge0))))


def distance_between(a, b):
    # Products and square roots round the same on every platform; the C library's pow, under Python's **, need not.
    x, y = b[0] - a[0], b[1] - a[1]
    return math.sqrt(x * x + y * y)


def lattice(ix, iy, seed):
    # The noise's value at a lattice point, in [0, 1): a hash of the point.
    h = (ix * 374761393 + iy * 668265263 + seed * 2246822519) & 0xFFFFFFFF
    h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
    return ((h ^ (h >> 16)) & 0xFFFFFFFF) / 4294967296.0


def noise(x, y, wavelength, seed):
    # Value noise at (x, y), in [0, 1).
    ix, iy = int(x // wavelength), int(y // wavelength)
    fx, fy = smooth(x / wavelength - ix), smooth(y / wavelength - iy)
    a = lattice(ix, iy, seed) + (lattice(ix, iy + 1, seed) - lattice(ix, iy, seed)) * fy
    b = lattice(ix + 1, iy, seed) + (lattice(ix + 1, iy + 1, seed) - lattice(ix + 1, iy, seed)) * fy
    return a + (b - a) * fx


class noise_rows:
    # Value noise along rows of samples STEP apart from x0 on, the values noise() gives, a row at a time.
    def __init__(self, x0, count, wavelength, seed):
        assert wavelength % STEP == 0
        self.seed, self.wavelength = seed, wavelength
        self.per = wavelength // STEP
        self.first = x0 // wavelength
        self.skip = (x0 - self.first * wavelength) // STEP
        self.count = count
        self.points = (self.skip + count) // self.per + 2
        self.weights = [smooth(k * STEP / wavelength) for k in range(self.per)]
        self.rows = {}

    def values(self, iy):
        if iy not in self.rows:
            if len(self.rows) > 2:
                self.rows.clear()
            self.rows[iy] = [lattice(self.first + i, iy, self.seed) for i in range(self.points)]
        return self.rows[iy]

    def row(self, y):
        iy = int(y // self.wavelength)
        fy = smooth(y / self.wavelength - iy)
        low, high = self.values(iy), self.values(iy + 1)
        across = [a + (b - a) * fy for a, b in zip(low, high)]
        out = [a + (b - a) * w for a, b in zip(across, across[1:]) for w in self.weights]
        return out[self.skip:self.skip + self.count]


# --- The land ---------------------------------------------------------------------------------------------------

# The octaves of the noise: wavelength in metres.
OCTAVES = (4096, 2048, 1024, 512, 256, 128, 64, 32)


def shape(world, x, y, n):
    # The land's own height at (x, y), before the villages, the lake and the roads level it, from the octaves' @n.
    n0, n1, n2, n3, n4, n5, n6, n7 = n
    size = world["size"]
    edge = min(x, size - x, y, size - y)
    shore = edge - (300.0 + 1500.0 * n1 * n1 + 260.0 * n3)
    for cx, cy, radius in world["bays"]:
        distance = distance_between((x, y), (cx, cy))
        shore = min(shore, distance - radius + 420.0 * (n2 - 0.5) + 160.0 * (n3 - 0.5))
    land = min(1.0, max(0.0, (shore + 260.0) / 900.0))
    land = land * land * (3.0 - 2.0 * land)
    hills = 46.0 * n0 + 34.0 * n1 + 24.0 * n2 + 16.0 * n3 + 8.0 * n4 + 3.0 * n5 + 1.2 * n6
    rise = 0.0
    for cx, cy, radius, high in world["massifs"]:
        inside = 1.0 - ((x - cx) * (x - cx) + (y - cy) * (y - cy)) / (radius * radius)
        if inside > 0.0:
            ridge = 1.0 - abs(2.0 * n2 - 1.0)
            ridge = 0.45 * ridge * ridge + 0.3 * (1.0 - abs(2.0 * n3 - 1.0)) + 0.16 * n4 + 0.07 * n5 + 0.02 * n7
            rise += inside * inside * high * ridge
    return -30.0 + land * (24.0 + hills + rise)


def natural(world, x, y):
    seed = world["seed"]
    return shape(world, x, y, [noise(x, y, wave, seed + i) for i, wave in enumerate(OCTAVES)])


def levelled(world, x, y, height):
    # @height after the villages' ground is levelled and the lake is dug.
    for village in world["villages"]:
        dx, dy = x - village["at"][0], y - village["at"][1]
        radius = village["radius"]
        reach = radius + 120.0
        squared = dx * dx + dy * dy
        if squared < reach * reach:
            blend = 1.0 - smoothstep(radius, reach, math.sqrt(max(0.0, squared)))
            height += (village["height"] - height) * blend
    lake = world["lake"]
    dx, dy = x - lake["at"][0], y - lake["at"][1]
    squared = dx * dx + dy * dy
    reach = lake["radius"] + 420.0
    if squared < reach * reach:
        # A bowl whose rim stands above the water, then the land's own height.
        distance = math.sqrt(max(0.0, squared))
        level, radius = lake["level"], lake["radius"]
        if distance < radius:
            t = distance / radius
            bowl = level - 14.0 * (1.0 - t * t)
        else:
            bowl = level + 0.05 * (distance - radius)
        blend = 1.0 - smoothstep(radius + 120.0, reach, distance)
        height += (bowl - height) * blend
    return height


# --- The roads --------------------------------------------------------------------------------------------------


def curve(points):
    # A Catmull-Rom curve through @points, as points at most two metres apart.
    out = []
    ends = [[2 * points[0][i] - points[1][i] for i in range(2)]] + points
    ends.append([2 * points[-1][i] - points[-2][i] for i in range(2)])
    for i in range(len(points) - 1):
        p0, p1, p2, p3 = ends[i:i + 4]
        length = distance_between(p1, p2)
        steps = int(length / 2.0) + 1
        for k in range(steps):
            t = k / steps
            out.append(tuple(
                0.5 * (2.0 * p1[a] + (p2[a] - p0[a]) * t
                       + (2.0 * p0[a] - 5.0 * p1[a] + 4.0 * p2[a] - p3[a]) * t * t
                       + (3.0 * p1[a] - p0[a] - 3.0 * p2[a] + p3[a]) * t * t * t) for a in range(2)))
    out.append(tuple(float(v) for v in points[-1]))
    return out


def evenly(points, spacing):
    # @points resampled about @spacing apart along the curve.
    along = [0.0]
    for a, b in zip(points, points[1:]):
        along.append(along[-1] + distance_between(a, b))
    count = max(1, int(along[-1] / spacing + 0.5))
    out, k = [], 0
    for i in range(count + 1):
        target = along[-1] * i / count
        while k < len(along) - 2 and along[k + 1] < target:
            k += 1
        t = (target - along[k]) / (along[k + 1] - along[k])
        out.append(tuple(points[k][a] + (points[k + 1][a] - points[k][a]) * min(1.0, max(0.0, t)) for a in range(2)))
    return out


def lay_roads(world):
    # Each road as a list of (x, y, height), the heights the land's own made gentle along it, meeting where roads meet.
    lake, places = world["lake"], {v["name"]: v for v in world["villages"]}
    roads = []
    for road in world["roads"]:
        points = [places[p]["at"] if isinstance(p, str) else p for p in road["through"]]
        line = evenly(curve([[float(v) for v in p] for p in points]), ROAD_SPACING)
        heights = [max(6.0, levelled(world, x, y, natural(world, x, y))) for x, y in line]
        for i, (x, y) in enumerate(line):
            distance = distance_between((x, y), lake["at"])
            if distance < lake["radius"] + 150.0:
                heights[i] = max(heights[i], lake["level"] + 4.0)
        # The heights are averaged over about 200 m, three times.
        reach = 12
        for _ in range(3):
            padded = [heights[0]] * reach + heights + [heights[-1]] * reach
            total = 0.0
            for value in padded[:2 * reach + 1]:  # not sum(), which adds floats another way from Python 3.12 on
                total += value
            means = [total / (2 * reach + 1)]
            for i in range(1, len(heights)):
                total += padded[i + 2 * reach] - padded[i - 1]
                means.append(total / (2 * reach + 1))
            heights = means
        # Through a village the road is level, at the height of its houses. From there the height eases back to the
        # road's own over 320 m, or by the next village.
        level = [next((v for v in world["villages"] if distance_between(p, v["at"]) < v["radius"]), None) for p in line]
        held = [i for i, village in enumerate(level) if village is not None]
        own = list(heights)
        for i in held:
            heights[i] = level[i]["height"]
        for k, i in enumerate(held):
            ahead = (held[k + 1] if k + 1 < len(held) else len(line)) - i
            behind = i - (held[k - 1] if k > 0 else -1)
            for step, gap in ((1, ahead), (-1, behind)):
                reach = min(40, gap)
                for j in range(1, reach):
                    heights[i + step * j] += (level[i]["height"] - own[i]) * (1.0 - smooth(j / reach))
        roads.append({"name": road["name"], "points": [(x, y, h) for (x, y), h in zip(line, heights)]})
    return roads


def road_cover(world, roads):
    # For each row of the heightmap, the samples near a road: column -> (distance to its middle, its height there).
    size, near = world["size"], ROAD_BED + BLEND
    rows = {}
    for road in roads:
        for (ax, ay, az), (bx, by, bz) in zip(road["points"], road["points"][1:]):
            dx, dy = bx - ax, by - ay
            inverse = 1.0 / (dx * dx + dy * dy)
            x0 = max(0, int((min(ax, bx) - near) // STEP) + 1)
            x1 = min(size // STEP, int((max(ax, bx) + near) // STEP))
            y0 = max(0, int((min(ay, by) - near) // STEP) + 1)
            y1 = min(size // STEP, int((max(ay, by) + near) // STEP))
            for iy in range(y0, y1 + 1):
                y = iy * STEP
                row = rows.setdefault(iy, {})
                for ix in range(x0, x1 + 1):
                    x = ix * STEP
                    t = ((x - ax) * dx + (y - ay) * dy) * inverse
                    t = 0.0 if t < 0.0 else 1.0 if t > 1.0 else t
                    ox, oy = x - ax - dx * t, y - ay - dy * t
                    squared = ox * ox + oy * oy
                    held = row.get(ix)
                    if held is None or squared < held[0]:
                        row[ix] = (squared, az + (bz - az) * t)
    return rows


# --- The heightmap and the splat map, a band of rows a job --------------------------------------------------------

JOB = {}


def start_job(world, cover, window):
    JOB.update(world=world, cover=cover, window=window)


class height_rows:
    # The ground's heights along rows of the heightmap, from the window's west edge on.
    def __init__(self, world, cover, window):
        self.world, self.cover = world, cover
        self.x0 = window[0]
        self.count = window[2] // STEP + 1
        self.noise = [noise_rows(self.x0, self.count, wave, world["seed"] + i) for i, wave in enumerate(OCTAVES)]
        self.kept = {}

    def row(self, iy):
        # The row at y = iy * STEP, clamped to the world.
        world = self.world
        iy = min(world["size"] // STEP, max(0, iy))
        if iy in self.kept:
            return self.kept[iy]
        y = float(iy * STEP)
        x0 = self.x0
        xs = range(x0, x0 + self.count * STEP, STEP)
        heights = [shape(world, x, y, n) for x, n in zip(xs, zip(*(rows.row(y) for rows in self.noise)))]
        # The villages and the lake.
        spans = [(v["at"], v["radius"] + 120.0) for v in world["villages"]]
        spans.append((world["lake"]["at"], world["lake"]["radius"] + 420.0))
        touched = set()
        for (cx, cy), reach in spans:
            if abs(y - cy) < reach:
                low = max(0, int((cx - reach - x0) // STEP))
                high = min(self.count, int((cx + reach - x0) // STEP) + 2)
                touched.update(range(low, high))
        for i in sorted(touched):
            heights[i] = levelled(world, float(x0 + i * STEP), y, heights[i])
        # The roads.
        for ix, (squared, height) in self.cover.get(iy, {}).items():
            i = ix - x0 // STEP
            if 0 <= i < self.count:
                distance = math.sqrt(max(0.0, squared))
                heights[i] += (height - heights[i]) * (1.0 - smoothstep(ROAD_BED, ROAD_BED + BLEND, distance))
        if len(self.kept) > 4:
            self.kept.pop(next(iter(self.kept)))
        self.kept[iy] = heights
        return heights


def splat_row(world, rows, iy, moist, patches):
    # The splat map's pixels centred on the heightmap's row iy: meadow, wood floor, sand and dirt, and rock.
    below, here, above = rows.row(iy - 1), rows.row(iy), rows.row(iy + 1)
    y = float(iy * STEP)
    cover = rows.cover.get(iy, {})
    first = rows.x0 // STEP
    clearings = [(v["at"][0], (y - v["at"][1]) * (y - v["at"][1]), v["radius"] + 40.0) for v in world["villages"]
                 if abs(y - v["at"][1]) < v["radius"] + 40.0]
    lake = world["lake"]
    lake_reach, lake_dy = lake["radius"] + 30.0, y - lake["at"][1]
    pixels = bytearray()
    span = 2.0 * STEP
    for i in range(1, rows.count - 1, SPLAT_STEP // STEP):
        x = float(rows.x0 + i * STEP)
        height = here[i]
        gx, gy = (here[i + 1] - here[i - 1]) / span, (above[i] - below[i]) / span
        steep = gx * gx + gy * gy
        rock = min(1.0, max(0.0, (steep - 0.22) / 0.3))
        rock = max(rock, min(1.0, max(0.0, (height - 235.0 + 70.0 * patches[i]) / 60.0)))
        sand = min(1.0, max(0.0, (5.5 + 2.0 * patches[i] - height) / 3.0))
        wood = min(1.0, max(0.0, (moist[i] * 0.75 + patches[i] * 0.25 - 0.47) / 0.09))
        for cx, squared, reach in clearings:
            if (x - cx) * (x - cx) + squared < reach * reach:
                wood = 0.0
        held = cover.get(first + i)
        if held is not None:
            if held[0] < 484.0:
                wood = 0.0
            if held[0] < 100.0:
                sand = max(sand, min(1.0, (100.0 - held[0]) / 64.0))
        dx = x - lake["at"][0]
        if dx * dx + lake_dy * lake_dy < lake_reach * lake_reach:
            sand = 1.0
        rock *= 1.0 - sand
        left = 1.0 - sand - rock
        weights = (left * (1.0 - wood), left * wood, sand)
        w0, w1, w2 = (int(255.0 * w + 0.5) for w in weights)
        pixels += bytes((w0, w1, w2, max(0, 255 - w0 - w1 - w2)))
    return bytes(pixels)


def make_band(band):
    # The heightmap's rows [band.start, band.stop), as 16-bit samples, and the splat map's rows centred on odd ones.
    world, window = JOB["world"], JOB["window"]
    rows = height_rows(world, JOB["cover"], window)
    moist = noise_rows(rows.x0, rows.count, 1024, world["seed"] + 101)
    moist_fine = noise_rows(rows.x0, rows.count, 256, world["seed"] + 102)
    patches = noise_rows(rows.x0, rows.count, 64, world["seed"] + 103)
    low, scale = world["low"], 65535.0 / world["height_scale"]
    heights, splat = [], []
    top = (window[1] + window[2]) // STEP
    for r in band:
        iy = top - r  # the first row lies along the +y edge
        row = rows.row(iy)
        heights.append(struct.pack("<%dH" % len(row), *[
            int(min(65535.0, max(0.0, (h - low) * scale)) + 0.5) for h in row]))
        if r % 2 == 1:
            y = float(iy * STEP)
            wet = [0.7 * a + 0.3 * b for a, b in zip(moist.row(y), moist_fine.row(y))]
            splat.append(b"\x00" + splat_row(world, rows, iy, wet, patches.row(y)))
    return b"".join(heights), b"".join(splat)


# --- Files --------------------------------------------------------------------------------------------------------


def guid_of(path):
    return hashlib.md5(("open_world/" + path).encode()).hexdigest()


def fnv1a(data):
    # The hash of a source the asset database keeps in its meta: FNV-1a, 64 bits, a CR LF counted as LF.
    value = 0xCBF29CE484222325
    for byte in data.replace(b"\r\n", b"\n"):
        value = ((value ^ byte) * 0x100000001B3) & 0xFFFFFFFFFFFFFFFF
    return "%016x" % value


IMPORTERS = ((".scene.json", "scene"), (".prefab.json", "prefab"), (".foliage.json", "foliage_layer"),
             (".world.json", "world"), (".splatmap.png", "splatmap"), (".r16", "heightmap"), (".png", "texture"),
             (".gltf", "model"), (".foliage", "foliage"))


def png(width, height, scanlines):
    # A PNG of RGBA pixels, @scanlines each with its filter byte, stored without compression: a zlib stream of
    # stored blocks is the same bytes whichever zlib wrote it.
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)

    blocks = [b"\x78\x01"]
    for at in range(0, len(scanlines), 65535):
        part = scanlines[at:at + 65535]
        blocks.append(struct.pack("<BHH", at + 65535 >= len(scanlines), len(part), 0xFFFF ^ len(part)))
        blocks.append(part)
    blocks.append(struct.pack(">I", zlib.adler32(scanlines) & 0xFFFFFFFF))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", b"".join(blocks)) + chunk(b"IEND", b""))


class content_root:
    # The content root being written: its files and, for each asset, its meta file.
    def __init__(self, path):
        self.path = Path(path)
        self.unhashed = []
        self.written = {}

    def write(self, path, data, settings=None):
        full = self.path / path
        os.makedirs(full.parent, exist_ok=True)
        with open(full, "wb") as out:
            out.write(data)
        self.written[path] = hashlib.sha256(data).hexdigest()
        importer = next((name for ending, name in IMPORTERS if path.endswith(ending)), None)
        if importer is not None:
            self.unhashed.append((str(full), path, importer, settings or {}))

    def write_json(self, path, document):
        self.write(path, (json.dumps(document, indent=1) + "\n").encode(),
                   {"lightmap": False, "scale": 1.0} if path.endswith(".gltf") else None)

    def digest(self):
        # One digest of every file written, by path and content.
        return hashlib.sha256("".join(
            "%s %s\n" % (self.written[path], path) for path in sorted(self.written)).encode()).hexdigest()

    def write_metas(self, pool):
        list(pool.imap_unordered(write_meta, self.unhashed, chunksize=1))


def write_meta(asset):
    full, path, importer, settings = asset
    with open(full, "rb") as source:
        digest = fnv1a(source.read())
    document = {"format": "alphaengine.meta", "version": 1, "guid": guid_of(path), "importer": importer,
                "settings": settings, "source_hash": digest}
    with open(full + ".meta", "wb") as out:
        out.write((json.dumps(document, indent=4) + "\n").encode())


def rounded(values, places=4):
    # + 0.0 turns a negative zero into zero.
    return [round(float(v), places) + 0.0 for v in values]


def node(id, name, position, components=(), parent=None, rotation=(1.0, 0.0, 0.0, 0.0), scale=(1.0, 1.0, 1.0)):
    # A node entry of a scene file, with the components given.
    entry = {"id": id, "name": name, "parent": parent, "active": True,
             "transform": {"position": rounded(position), "rotation": rounded(rotation, 7), "scale": rounded(scale)}}
    if components:
        entry["components"] = list(components)
    return entry


def component(name, /, **fields):
    return {"type": name, "fields": fields}


def mesh(key, color, roughness=0.85, **material):
    fields = {"base_color": rounded(color, 3) + [1.0], "metalness": 0.0, "roughness": roughness}
    fields.update(material)
    return component("mesh", mesh=key, material={"type": "standard", "fields": fields})


def turned(cosine, sine):
    # The rotation about +z that turns +x to (cosine, sine), by half-angle formulas, which need no trigonometry.
    length = math.sqrt(cosine * cosine + sine * sine)
    cosine, sine = cosine / length, sine / length
    w = math.sqrt(max(0.0, (1.0 + cosine) * 0.5))
    z = math.sqrt(max(0.0, (1.0 - cosine) * 0.5))
    return (w, 0.0, 0.0, z if sine >= 0.0 else -z)


class objects_scene:
    # The world's objects: one split scene, an object file each, named by a GUID made from the object's name.
    def __init__(self, content, path, window):
        self.content, self.path, self.window = content, path, window
        self.count = 0
        content.write_json(path + ".scene.json", {"format": "alphaengine.scene", "version": 4, "layout": "split"})

    def within(self, position):
        x0, y0, side = self.window
        return x0 <= position[0] < x0 + side and y0 <= position[1] < y0 + side

    def add(self, name, nodes):
        if not self.within(nodes[0]["transform"]["position"]):
            return
        guid = guid_of("objects/" + name)
        self.content.write_json("%s.objects/%s.object.json" % (self.path, guid), {
            "format": "alphaengine.scene.object", "version": 4, "guid": guid, "order": float(self.count),
            "nodes": nodes})
        self.count += 1

    def add_prefab(self, name, prefab, position, rotation, grid, layers=None):
        fields = {"grid": grid}
        if layers:
            fields["data_layers"] = layers
        # A prefab entry holds no components of its own: the object is an empty root with the instance under it.
        self.add(name, [node(1, name, position, [component("world_object", **fields)], rotation=rotation), {
            "id": 2, "name": name, "parent": 1, "active": True,
            "transform": {"position": [0.0, 0.0, 0.0], "rotation": [1.0, 0.0, 0.0, 0.0], "scale": [1.0, 1.0, 1.0]},
            "prefab": {"guid": guid_of(prefab), "path": prefab}, "overrides": []}])


# --- Prefabs --------------------------------------------------------------------------------------------------------

PREFABS = "prefabs/open_world/"


def solid(half, center=(0.0, 0.0, 0.0)):
    return component("collider", shape="box", fit_to_mesh=False, half_extents=rounded(half), center=rounded(center),
                     trigger=False, layer=0)


def house(length, width, walls, wall_color, roof_color):
    # A house @length along x and @width across, its door on the +y side: walls, a gable roof, a door and windows.
    # Its floor reaches below the ground, which the village levels but the last of its slope does not.
    nodes = [node(1, "house", (0, 0, 0), [solid((length / 2, width / 2, walls / 2 + 0.5), (0, 0, walls / 2 - 0.5))]),
             node(2, "walls", (0, 0, walls / 2 - 0.5), [mesh(BOX, wall_color, 0.9)], 1,
                  scale=(length, width, walls + 1.0))]
    # The roof is a block turned 45 degrees about its ridge and flattened by its parent's scale. It ends just inside the
    # gable walls, which hide its lower half.
    rise = width * 0.32
    half = 0.70710678
    nodes.append(node(3, "roof", (0, 0, walls), [], 1, scale=(1.0, 1.0, rise / (width / 2))))
    nodes.append(node(4, "gable", (0, 0, 0), [mesh(BOX, roof_color, 0.8)], 3,
                      rotation=(0.9238795, 0.3826834, 0.0, 0.0),
                      scale=(length - 0.1, (width + 0.9) * half, (width + 0.9) * half)))
    nodes.append(node(5, "door", (0, width / 2, 1.0), [mesh(BOX, (0.16, 0.09, 0.05), 0.7)], 1, scale=(1.1, 0.12, 2.1)))
    place = 6
    for side in (-1, 1):
        for x in (-length * 0.32, length * 0.32):
            nodes.append(node(place, "window", (x, side * width / 2, walls * 0.55),
                              [mesh(BOX, (0.07, 0.09, 0.12), 0.2)], 1, scale=(1.2, 0.1, 1.1)))
            place += 1
    return nodes


def write_prefabs(content):
    def write(name, nodes):
        content.write_json(PREFABS + name + ".prefab.json",
                           {"format": "alphaengine.scene", "version": 3, "nodes": nodes})

    write("cottage", house(9.0, 6.5, 2.8, (0.72, 0.66, 0.55), (0.33, 0.11, 0.07)))
    write("farmhouse", house(13.0, 7.5, 4.6, (0.62, 0.5, 0.38), (0.2, 0.16, 0.14)))
    write("barn", house(16.0, 9.0, 4.2, (0.36, 0.1, 0.07), (0.16, 0.15, 0.15)))
    stone = "cylinder:1:1:1:16:1:0:" + VERTEX
    upright = (0.7071068, 0.7071068, 0.0, 0.0)  # a cylinder's axis is its y: turned up
    write("well", [
        node(1, "well", (0, 0, 0), [solid((1.1, 1.1, 0.5), (0, 0, 0.5))]),
        node(2, "ring", (0, 0, 0.4), [mesh(stone, (0.36, 0.35, 0.33), 0.95)], 1, rotation=upright,
             scale=(1.1, 1.2, 1.1)),
        node(3, "post", (0.9, 0, 1.4), [mesh(BOX, (0.24, 0.15, 0.08))], 1, scale=(0.14, 0.14, 2.0)),
        node(4, "post", (-0.9, 0, 1.4), [mesh(BOX, (0.24, 0.15, 0.08))], 1, scale=(0.14, 0.14, 2.0)),
        node(5, "roof", (0, 0, 2.5), [mesh(BOX, (0.33, 0.11, 0.07))], 1, scale=(2.6, 1.8, 0.14))])
    write("fence", [node(1, "fence", (0, 0, 0), [solid((4.0, 0.08, 0.55), (0, 0, 0.55))])] + [
        node(2 + i, "rail", (0, 0, z), [mesh(BOX, (0.3, 0.21, 0.13))], 1, scale=(8.0, 0.07, 0.14))
        for i, z in enumerate((0.45, 0.95))] + [
        node(4 + i, "post", (x, 0, 0.45), [mesh(BOX, (0.24, 0.16, 0.1))], 1, scale=(0.14, 0.14, 1.3))
        for i, x in enumerate((-3.9, 0.0, 3.9))])
    # The day layer's: a market stall under an awning.
    write("stall", [
        node(1, "stall", (0, 0, 0), [solid((1.5, 0.7, 0.45), (0, 0, 0.45))]),
        node(2, "counter", (0, 0, 0.45), [mesh(BOX, (0.42, 0.29, 0.17))], 1, scale=(3.0, 1.4, 0.9)),
        node(3, "awning", (0, 0.2, 2.3), [mesh(BOX, (0.75, 0.16, 0.1), 0.7)], 1,
             rotation=(0.9914449, 0.1305262, 0.0, 0.0), scale=(3.4, 2.4, 0.06)),
        node(4, "pole", (-1.5, 1.2, 1.2), [mesh(BOX, (0.3, 0.21, 0.13))], 1, scale=(0.08, 0.08, 2.4)),
        node(5, "pole", (1.5, 1.2, 1.2), [mesh(BOX, (0.3, 0.21, 0.13))], 1, scale=(0.08, 0.08, 2.4))])
    # The night layer's: a lamp, lit.
    write("lamp", [
        node(1, "lamp", (0, 0, 0)),
        node(2, "post", (0, 0, 1.9), [mesh(BOX, (0.06, 0.06, 0.07), 0.5)], 1, scale=(0.12, 0.12, 3.8)),
        node(3, "globe", (0, 0, 3.95), [mesh(SPHERE, (1.0, 0.8, 0.5), 0.4, emissive=[1.0, 0.72, 0.36],
                                             emissive_intensity=6.0)], 1, scale=(0.24, 0.24, 0.24)),
        node(4, "light", (0, 0, 3.6), [component("light", kind="point", color=[1.0, 0.72, 0.4], intensity=26.0,
                                                 range=22.0)], 1)])


# --- What stands on the ground --------------------------------------------------------------------------------------


def road_piece(content, objects, index, points, center):
    # One piece of a road's paving as a model, its vertices about @center: level across, with skirts that reach into
    # the ground on both sides.
    if not objects.within(center):
        return
    profile = ((-ROAD_HALF - 1.6, -0.5, 0.0), (-ROAD_HALF, ROAD_LIFT, 0.05), (ROAD_HALF, ROAD_LIFT, 0.95),
               (ROAD_HALF + 1.6, -0.5, 1.0))
    positions, uvs, normals, triangles = [], [], [], []
    along = 0.0
    for i, (x, y, z) in enumerate(points):
        ax, ay, _ = points[max(0, i - 1)]
        bx, by, _ = points[min(len(points) - 1, i + 1)]
        length = distance_between((ax, ay), (bx, by))
        side = ((by - ay) / length, -(bx - ax) / length)  # to the right of the way the points run
        if i > 0:
            along += distance_between(points[i - 1], (x, y))
        for offset, lift, u in profile:
            # A mesh a component names is drawn as its file holds it: z up, as the engine has it.
            positions.append((x + side[0] * offset - center[0], y + side[1] * offset - center[1],
                              z + lift - center[2]))
            uvs.append((u, along / 12.0))
            normals.append((0.0, 0.0, 1.0))
        if i > 0:
            for k in range(3):
                a, b = (i - 1) * 4 + k, i * 4 + k
                triangles += [a, a + 1, b + 1, a, b + 1, b]
    pack = struct.pack
    blobs = [b"".join(pack("<3f", *p) for p in positions), b"".join(pack("<3f", *n) for n in normals),
             b"".join(pack("<2f", *uv) for uv in uvs), pack("<%dH" % len(triangles), *triangles)]
    kept = [struct.unpack("<3f", blobs[0][i:i + 12]) for i in range(0, len(blobs[0]), 12)]
    views, at = [], 0
    for blob in blobs:
        views.append({"buffer": 0, "byteOffset": at, "byteLength": len(blob)})
        at += len(blob)
    name = "open_world/roads/%s" % index
    buffer = b"".join(blobs)
    buffer += b"\x00" * (-len(buffer) % 4)
    content.write(name + ".bin", buffer)
    count = len(positions)
    content.write_json(name + ".gltf", {
        "asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": [0]}], "nodes": [{"mesh": 0}],
        "buffers": [{"uri": name.rsplit("/", 1)[1] + ".bin", "byteLength": len(buffer)}], "bufferViews": views,
        "accessors": [
            {"bufferView": 0, "componentType": 5126, "count": count, "type": "VEC3",
             "min": [min(p[a] for p in kept) for a in range(3)], "max": [max(p[a] for p in kept) for a in range(3)]},
            {"bufferView": 1, "componentType": 5126, "count": count, "type": "VEC3"},
            {"bufferView": 2, "componentType": 5126, "count": count, "type": "VEC2"},
            {"bufferView": 3, "componentType": 5123, "count": len(triangles), "type": "SCALAR"}],
        "meshes": [{"primitives": [{"attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2}, "indices": 3}]}]})
    objects.add("road_" + index, [node(1, "road_" + index, center, [
        component("world_object", grid="ground"),
        component("mesh", mesh="gltf:%s.gltf#mesh0/prim0" % name, material={"type": "standard", "fields": {
            "base_color": [1.0, 1.0, 1.0, 1.0], "metalness": 0.0, "roughness": 0.9,
            "albedo_map": "open_world/road.png"}})])])


def road_texture():
    # The paving, 64 pixels across the road and 64 along 12 m of it: asphalt, its edge lines and a dashed middle.
    rows = bytearray()
    for y in range(64):
        rows.append(0)
        for x in range(64):
            grain = int(14.0 * lattice(x, y, 77))
            shade = 52 + grain
            if x in (5, 58) or (x in (31, 32) and y < 26):
                shade = 176 + grain
            if x < 3 or x > 60:
                rows += bytes((92 + grain, 78 + grain, 58 + grain, 255))
            else:
                rows += bytes((shade, shade, shade + 2, 255))
    return png(64, 64, bytes(rows))


def lay_paving(content, objects, world, roads):
    # The roads' paving, cut where they cross into another cell of the ground grid.
    content.write("open_world/road.png", road_texture(),
                  {"color_space": "srgb", "compression": "none", "mipmaps": True})
    cell = world["ground_cell"]
    for road in roads:
        points = road["points"]
        start, piece = 0, 0
        for i in range(1, len(points)):
            here = (int(points[i - 1][0] // cell), int(points[i - 1][1] // cell))
            there = (int(points[i][0] // cell), int(points[i][1] // cell))
            if there == here and i < len(points) - 1:
                continue
            run = points[start:i + 1]
            # Placed by the middle of the piece, which lies in the cell the piece starts in.
            middle = run[(len(run) - 1) // 2]
            road_piece(content, objects, "%s_%02d" % (road["name"], piece), run,
                       tuple(round(v, 4) for v in middle))
            start, piece = i, piece + 1


def distance_to_roads(roads, x, y):
    best = 1.0e9
    for road in roads:
        for px, py, _ in road["points"]:
            best = min(best, (x - px) * (x - px) + (y - py) * (y - py))
    return math.sqrt(best)


def build_villages(objects, world, roads, ground_at):
    # Each village along the roads that run through it: houses facing the road on both sides, a well, fences, the
    # stalls of the day layer and the lamps of the night layer. Returns the lamps' places.
    lit = []

    def stand(name, prefab, at, *rest):
        # No run would notice a house sunk in the ground or floating over it.
        if objects.within(at) and abs(ground_at(at[0], at[1]) - at[2]) > 0.25:
            raise SystemExit("open world: %s stands %.2f m from the ground" % (name, at[2] - ground_at(at[0], at[1])))
        objects.add_prefab(name, PREFABS + prefab + ".prefab.json", at, *rest)

    for v, village in enumerate(world["villages"]):
        cx, cy = village["at"]
        height, radius = village["height"], village["radius"]
        near = []
        for road in roads:
            line = [p for p in road["points"] if distance_between(p, (cx, cy)) < radius - 14.0]
            if len(line) > 3:
                near.append(line)
        placed = []

        def clear(x, y, room):
            return (distance_to_roads(near and [{"points": line} for line in near] or roads, x, y) > room
                    and all(distance_between((x, y), (px, py)) > gap + room for px, py, gap in placed))

        houses = lamps = stalls = fences = 0
        for line in near:
            for i in range(1, len(line) - 1):
                (ax, ay, _), (x, y, _), (bx, by, _) = line[i - 1:i + 2]
                length = distance_between((ax, ay), (bx, by))
                dx, dy = (bx - ax) / length, (by - ay) / length
                for side in (-1.0, 1.0):
                    sx, sy = dy * side, -dx * side  # away from the road
                    pick = lattice(int(x), int(y), world["seed"] + 500 + int(side))
                    kind, room, back = (("cottage", 8.0, 13.0) if pick < 0.6 else
                                        ("farmhouse", 9.5, 15.0) if pick < 0.87 else ("barn", 11.0, 19.0))
                    if houses < village["houses"] and i % 2 == (0 if side > 0 else 1):
                        hx, hy = x + sx * back, y + sy * back
                        if clear(hx, hy, room):
                            placed.append((hx, hy, room))
                            # The door is on the house's +y side, which faces the road.
                            stand("%s_%s_%02d" % (village["name"], kind, houses), kind, (hx, hy, height),
                                  turned(-sy, sx), "props")
                            houses += 1
                            if fences < 6 and pick > 0.3:
                                fx, fy = hx + sx * (room + 1.0), hy + sy * (room + 1.0)
                                stand("%s_fence_%02d" % (village["name"], fences), "fence", (fx, fy, height),
                                      turned(-sy, sx), "props")
                                fences += 1
                    if i % 4 == 2 and side == (1.0 if (i // 4) % 2 else -1.0) and lamps < 10:
                        stand("%s_lamp_%02d" % (village["name"], lamps), "lamp",
                              (x + sx * 5.8, y + sy * 5.8, height), turned(dx, dy), "props", "night")
                        lit.append((x + sx * 5.8, y + sy * 5.8))
                        lamps += 1
                    if i % 4 == 0 and side == (1.0 if (i // 4) % 2 else -1.0) and stalls < 5:
                        tx, ty = x + sx * 7.2, y + sy * 7.2
                        if all(distance_between((tx, ty), (px, py)) > gap + 1.0 for px, py, gap in placed):
                            stand("%s_stall_%02d" % (village["name"], stalls), "stall", (tx, ty, height),
                                  turned(-sy, sx), "props", "day")
                            stalls += 1
        # The well, at the first clear place around the middle.
        for ox, oy in ((14, 14), (-14, 14), (14, -14), (-14, -14), (24, 0), (0, 24), (-24, 0), (0, -24)):
            if clear(cx + ox, cy + oy, 6.0):
                stand(village["name"] + "_well", "well", (cx + ox, cy + oy, height), (1.0, 0.0, 0.0, 0.0), "props")
                break
    return lit


def lamp_cells(world, lamps, at):
    # How many cells of the props grid that hold a lamp are surely loaded around a source at the point.
    grid = next(grid for grid in world["grids"] if grid["name"] == "props")
    side, reach = grid["cell_size"], grid["loading_range"] - 10.0
    cells = {(int(x // side), int(y // side)) for x, y in lamps}
    nearest = [(min(max(at[0], cx * side), (cx + 1) * side), min(max(at[1], cy * side), (cy + 1) * side))
               for cx, cy in cells]
    return sum(distance_between(at, point) < reach for point in nearest)


def plant_grass(content, objects, world, roads, window, ground_at):
    # Grass beside the main road and in the villages it joins: every tuft written, over the ground the heightmap gives.
    grass = world["grass"]
    seed = world["seed"] + 900
    spacing, reach = 1.0 / math.sqrt(grass["density"]), grass["reach"]
    line = next(road for road in roads if road["name"] == grass["road"])["points"]
    crossing = [point for road in roads if road["name"] != grass["road"] for point in road["points"]
                if min(distance_between(point, end) for end in (line[0], line[-1])) < 2.0 * reach]
    cells = {}
    for (ax, ay, _), (bx, by, _) in zip(line, line[1:]):
        for iy in range(int((min(ay, by) - reach) // spacing), int((max(ay, by) + reach) // spacing) + 1):
            for ix in range(int((min(ax, bx) - reach) // spacing), int((max(ax, bx) + reach) // spacing) + 1):
                x, y = (ix + 0.5) * spacing, (iy + 0.5) * spacing
                squared = (x - ax) * (x - ax) + (y - ay) * (y - ay)
                if squared < cells.get((ix, iy), (1.0e18,))[0]:
                    cells[(ix, iy)] = (squared,)
    x0, y0, side = window
    origin = (line[len(line) // 2][0] // 1.0, line[len(line) // 2][1] // 1.0)
    records = []
    for (ix, iy) in sorted(cells):
        x = (ix + lattice(ix, iy, seed)) * spacing
        y = (iy + lattice(ix, iy, seed + 1)) * spacing
        squared = cells[(ix, iy)][0]
        if squared > reach * reach or squared < 1.2 * (ROAD_HALF + 2.5) * (ROAD_HALF + 2.5):
            continue
        if any(distance_between((x, y), point) < ROAD_HALF + 5.0 for point in crossing):
            continue
        # Thinner away from the road.
        if lattice(ix, iy, seed + 2) > 1.15 - squared / (reach * reach):
            continue
        if not (x0 <= x < x0 + side and y0 <= y < y0 + side):
            continue
        ground = ground_at(x, y)
        if ground is None:
            continue
        yaw = 6.2831853 * lattice(ix, iy, seed + 3)
        scale = 0.75 + 0.6 * lattice(ix, iy, seed + 4)
        records.append(struct.pack("<5fI", x - origin[0], y - origin[1], ground, yaw, scale, 0))
    content.write("open_world/grass.foliage", b"AFOL" + struct.pack("<2I", 1, len(records)) + b"".join(records))
    content.write_json("foliage/open_world_grass.foliage.json", {
        "format": "alphaengine.foliage_layer", "version": 1, "cell_size": 32, "types": [
            {"name": "grass",
             "levels": [{"mesh": "gltf:models/forest/grass.gltf#mesh0/prim0"},
                        {"mesh": "gltf:models/forest/grass.gltf#mesh1/prim0", "distance": 25}],
             "cull_distance": 60, "albedo": "textures/forest/grass.png", "roughness": 0.85, "alpha_cutoff": 0.4,
             "height": 0.6, "flutter": 0.03, "casts_shadow": False, "tint_variation": 0.2}]})
    objects.add("grass", [node(1, "grass", (origin[0], origin[1], 0.0), [
        component("world_object", grid="props"),
        component("foliage", layer="foliage/open_world_grass.foliage.json", instances="open_world/grass.foliage",
                  wind_direction=[0.8, 0.6], wind_strength=0.15, wind_frequency=0.35)])])
    return len(records)


def woods_layer(world):
    # The terrain's own plants: trees, which collide on layer 1, and bushes where the ground is the woods' floor.
    trees = world["trees"]
    # Heights above the terrain's own origin, its lowest ground: from the shore up to the bare rock.
    heights = [8.0 - world["low"], 240.0 - world["low"]]
    return {
        "format": "alphaengine.foliage_layer", "version": 1, "cell_size": 64, "collision_layer": 1,
        "types": [
            {"name": "bush",
             "levels": [{"mesh": "gltf:models/forest/bush.gltf#mesh0/prim0"}],
             "cull_distance": 90, "albedo": "textures/forest/bush.png", "roughness": 0.8, "alpha_cutoff": 0.45,
             "height": 1.2, "flutter": 0.04, "casts_shadow": False, "tint_variation": 0.15,
             "scatter": {"density": trees["bushes"], "scale": [0.8, 1.6], "max_slope": 30, "height": heights,
                         "layer": 1, "seed": world["seed"] + 21}},
            {"name": "tree",
             "levels": [{"mesh": "gltf:models/forest/tree.gltf#mesh0/prim0"},
                        {"mesh": "gltf:models/forest/tree.gltf#mesh1/prim0", "distance": 40},
                        {"mesh": "gltf:models/forest/tree.gltf#mesh2/prim0", "distance": 110, "billboard": True}],
             "cull_distance": 700, "hysteresis": 0.05, "albedo": "textures/forest/tree.png", "roughness": 0.8,
             "alpha_cutoff": 0.5, "height": 7.5, "flutter": 0.05, "casts_shadow": True, "tint_variation": 0.1,
             "scatter": {"density": trees["density"], "scale": [0.9, 1.7], "max_slope": 28, "height": heights,
                         "layer": 1, "sink": 0.1, "seed": world["seed"] + 22},
             "collision": {"radius": 0.35, "height": 7.0}}]}


# --- The startup scene --------------------------------------------------------------------------------------------


def startup_scene(world, roads, lamps, window):
    # The lights, the sea and the lake, the road the car follows as nodes, the car of the vehicle sample, the walker,
    # the couriers and the camera. The director reads the road and the villages' places from the nodes.
    places = {v["name"]: v for v in world["villages"]}
    drive = next(road for road in roads if road["name"] == world["drive"]["road"])["points"]
    street = next(road for road in roads if road["name"] == world["drive"]["street"])["points"]
    grids = {grid["name"]: grid for grid in world["grids"]}
    streaming = world["streaming"]
    limits = {"unload_margin": streaming["unload_margin"], "hlod_distance": streaming["hlod_distance"],
              "world_limit": streaming["max_loaded_cells"], "min_lamps": lamp_cells(world, lamps, drive[-1])}
    for name, grid in grids.items():
        limits.update({name + "_limit": grid["max_loaded_cells"], name + "_range": grid["loading_range"],
                       name + "_cell": grid["cell_size"]})
    for i, distance in enumerate(streaming["hlod_levels"]):
        limits["hlod_level%d" % (i + 1)] = distance
    # Where the car may set off at the earliest: 600 m inside the part of the world that is written.
    along = 0.0
    for a, b in zip(drive, drive[1:]):
        along += distance_between(a, b)
        if not all(window[axis] + 600.0 <= b[axis] <= window[axis] + window[2] - 600.0 for axis in (0, 1)):
            limits["drive_from"] = round(along + 20.0, 1)
    nodes = [node(1, "open_world", (0, 0, 0), [
        component("lua_behavior", script="scripts/open_world/director.lua", **limits),
        component("lua_behavior", script="scripts/demo/quit_on_escape.lua")])]

    def add(name, position, components=(), parent=None, **pose):
        nodes.append(node(len(nodes) + 1, name, position, components, parent, **pose))
        return len(nodes)

    add("ambient", (0, 0, 0), [component("light", kind="ambient", color=[0.8, 0.88, 1.0], intensity=0.3)])
    add("sun", (0, 0, 0), [component("light", kind="directional", color=[1.0, 0.95, 0.86], intensity=3.0,
                                     cast_shadow=True)],
        rotation=(0.9504174, 0.04754295, 0.2468707, -0.18303366))
    add("sea", (0, 0, 0), [component("water", body="ocean", size=[12000.0, 12000.0], cell_size=1.0,
                                     wave0_direction=17.0, wave0_wavelength=24.0, wave0_amplitude=0.25,
                                     wave0_steepness=0.4, wave1_direction=68.0, wave1_wavelength=11.0,
                                     wave1_amplitude=0.1, wave1_steepness=0.4)])
    lake = world["lake"]
    across = 2.0 * lake["radius"] + 120.0
    add("lake", (lake["at"][0], lake["at"][1], lake["level"]), [
        component("water", body="lake", size=[across, across], cell_size=8.0, wave0_wavelength=9.0,
                  wave0_amplitude=0.05, wave0_steepness=0.3, wave0_direction=45.0)])
    for name, line, every in (("drive", drive, 3), ("street", street, 2)):
        root = add(name, (0, 0, 0))
        picked = line[::every]
        if picked[-1] != line[-1]:
            picked.append(line[-1])
        for i, (x, y, z) in enumerate(picked):
            add("%s_%03d" % (name, i), (x, y, z), parent=root)

    # The car, the vehicle sample's, on the drive's start, facing along it.
    with open(ROOT / "content/scenes/vehicle.scene.json", encoding="utf-8") as source:
        parts = json.load(source)["nodes"]
    car = next(entry for entry in parts if entry["name"] == "car")
    ids = {}
    (ax, ay, az), (bx, by, _) = drive[0], drive[2]
    for entry in parts:
        if entry["id"] == car["id"] or entry["parent"] in ids:
            copy = json.loads(json.dumps(entry))
            ids[entry["id"]] = copy["id"] = len(nodes) + 1
            copy["parent"] = ids.get(entry["parent"])
            if entry["id"] == car["id"]:
                copy["transform"].update(position=rounded((ax, ay, az + 0.9)),
                                         rotation=rounded(turned(bx - ax, by - ay), 7))
            nodes.append(copy)
    body = "capsule:0.3:1.2:8x16:" + VERTEX
    upright = (0.7071068, 0.7071068, 0.0, 0.0)
    walker = add("walker", (ax, ay, az + 40.0), [
        component("character_controller", radius=0.3, height=1.8, max_slope_angle=45.0, step_height=0.35,
                  stick_to_floor=0.5, mass=70.0, push_strength=200.0, gravity_scale=1.0, layer=1)])
    nodes[walker - 1]["active"] = False
    add("body", (0, 0, 0.9), [mesh(body, (0.2, 0.42, 0.75), 0.6)], walker, rotation=upright)
    add("visor", (0.24, 0, 1.5), [mesh(BOX, (0.06, 0.06, 0.08), 0.3)], walker, scale=(0.14, 0.36, 0.12))
    home, away = places[world["drive"]["home"]], places[world["drive"]["away"]]
    for i in range(world["drive"]["couriers"]):
        # Half of them set out from each village.
        start = home if i % 2 == 0 else away
        x = start["at"][0] + 6.0 * (i // 2) - 6.0
        y = start["at"][1] + 9.0
        courier = add("courier_%d" % (i + 1), (x, y, start["height"]), [
            component("nav_agent", radius=0.4, height=1.8, max_speed=10.0, max_acceleration=20.0)])
        nodes[courier - 1]["active"] = False
        add("courier_body", (0, 0, 0.9), [mesh(body, (0.85, 0.36, 0.12), 0.6)], courier, rotation=upright)
    for name, place in (("home", home), ("away", away)):
        add(name, (place["at"][0], place["at"][1], place["height"]))
    for name, target, distance, head, pitch in (("car_camera", "car", 9.0, 1.0, 0.22),
                                                ("walker_camera", "walker", 6.0, 1.5, 0.3),
                                                ("courier_camera", "courier_1", 9.0, 1.5, 0.35)):
        add(name, (ax - 10.0, ay, az + 4.0), [
            component("camera", projection="perspective", field_of_view=1.2217305, near_clip=0.1, far_clip=24000.0,
                      priority=0, main=name == "car_camera"),
            component("lua_behavior", script="scripts/third_person/follow_camera.lua", target=target,
                      distance=distance, head=head, pitch=pitch)])
        nodes[-1]["active"] = name == "car_camera"
    return {"format": "alphaengine.scene", "version": 3, "nodes": nodes}


# --- The world ------------------------------------------------------------------------------------------------------


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("output")
    parser.add_argument("--jobs", type=int, default=os.cpu_count())
    parser.add_argument("--window", type=int, nargs=3, metavar=("X", "Y", "N"))
    parser.add_argument("--seed", type=Path, default=SEED)
    options = parser.parse_args()
    with open(options.seed, encoding="utf-8") as source:
        world = json.load(source)
    size, cell = world["size"], world["ground_cell"]
    x, y, n = options.window or (0, 0, size // cell)
    window = (x * cell, y * cell, n * cell)

    output = Path(options.output)
    if output.is_dir():
        shutil.rmtree(output)
    content = content_root(output)
    for path in SHARED:
        for name in (path, path + ".meta"):
            source = ROOT / "content" / name
            if source.is_file():
                os.makedirs((output / name).parent, exist_ok=True)
                shutil.copyfile(source, output / name)

    # The villages stand at the height of the land at their middle, kept off the sea and the lake.
    for village in world["villages"]:
        village["height"] = round(max(9.0, natural(world, *(float(v) for v in village["at"]))), 2)
    roads = lay_roads(world)
    cover = road_cover(world, roads)

    # The heights and the splat map, in bands of rows, the first row along the +y edge.
    samples = window[2] // STEP + 1
    bands = [range(at, min(samples, at + 64)) for at in range(0, samples, 64)]
    with multiprocessing.get_context("spawn").Pool(options.jobs, start_job, (world, cover, window)) as pool:
        heights, splat = [], []
        for band_heights, band_splat in pool.imap(make_band, bands):
            heights.append(band_heights)
            splat.append(band_splat)
        heights = b"".join(heights)
        content.write("open_world/ground.r16", heights)
        pixels = window[2] // SPLAT_STEP
        content.write("open_world/ground.splatmap.png", png(pixels, pixels, b"".join(splat)))

        def ground_at(px, py):
            # The ground's height under (px, py), as the terrain's two triangles a quad draw it; none under water.
            column, row = (px - window[0]) / STEP, (window[1] + window[2] - py) / STEP
            c, r = min(samples - 2, int(column)), min(samples - 2, int(row))
            fx, fy = column - c, row - r
            a, b = struct.unpack_from("<2H", heights, 2 * (r * samples + c))
            d, e = struct.unpack_from("<2H", heights, 2 * ((r + 1) * samples + c))
            value = (a * (1.0 - fx) + b * fx) * (1.0 - fy) + (d * (1.0 - fx) + e * fx) * fy
            ground = world["low"] + value * world["height_scale"] / 65535.0
            lake = world["lake"]
            if distance_between((px, py), lake["at"]) < lake["radius"] + 8.0:
                return None
            return ground if ground > 6.0 else None

        write_prefabs(content)
        content.write_json("foliage/open_world_woods.foliage.json", woods_layer(world))
        objects = objects_scene(content, "scenes/open_world/objects", window)
        middle = (window[0] + window[2] / 2, window[1] + window[2] / 2, world["low"])
        objects.add("ground", [node(1, "ground", middle, [
            component("world_object", grid="ground"),
            component("terrain", heightmap="open_world/ground.r16", splat_map="open_world/ground.splatmap.png",
                      size=float(window[2]), height_scale=world["height_scale"],
                      layer0_albedo="textures/terrain/grass.png", layer0_color=[0.85, 1.0, 0.7, 1.0],
                      layer1_albedo="textures/terrain/grass.png", layer1_color=[0.55, 0.6, 0.38, 1.0],
                      layer2_albedo="textures/terrain/sand.png", layer2_color=[0.9, 0.86, 0.78, 1.0],
                      layer3_albedo="textures/terrain/rock.png", layer3_color=[0.95, 0.95, 1.0, 1.0],
                      layer_scale=[6.0, 7.0, 4.0, 14.0], layer_roughness=[0.92, 0.95, 0.95, 0.85],
                      casts_shadow=True),
            component("collider", shape="heightfield"),
            component("foliage", layer="foliage/open_world_woods.foliage.json", wind_direction=[0.8, 0.6],
                      wind_strength=0.15, wind_frequency=0.35)])])
        objects.add("navigation", [node(1, "navigation", (window[0] + 1.0, window[1] + 1.0, 0.0), [
            component("world_object", always_loaded=True),
            component("navmesh", **world["navmesh"])])])
        lay_paving(content, objects, world, roads)
        lamps = [lamp for lamp in build_villages(objects, world, roads, ground_at) if objects.within(lamp)]
        tufts = plant_grass(content, objects, world, roads, window, ground_at)
        content.write_json("worlds/open_world.world.json", {
            "format": "alphaengine.world", "version": 2, "objects": "scenes/open_world/objects.scene.json",
            "streaming": world["streaming"], "grids": world["grids"], "data_layers": world["data_layers"],
            "cells": []})
        content.write_json("scenes/open_world.scene.json", startup_scene(world, roads, lamps, window))
        content.write_metas(pool)
    length = sum(distance_between(a, b)
                 for road in roads for a, b in zip(road["points"], road["points"][1:]))
    print("open world: %d x %d cells of %d m, %d objects, %.1f km of roads, %d tufts of grass"
          % (n, n, cell, objects.count, length / 1000.0, tufts))
    print("open world: digest " + content.digest())
    return 0


if __name__ == "__main__":
    sys.exit(main())
