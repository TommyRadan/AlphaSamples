#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Writes the forest demo's content: the ground its plants stand on, their
meshes and their textures.

  generate_forest_content.py [content root]   (default: content/)

  forest/forest.r16             257 x 257 16-bit heightmap of rolling hills
                                (raw, little-endian), a sample every 4 m of
                                the 1024 m terrain, 0 to 24 m high.
  forest/forest.splatmap.png    256 x 256 RGBA splat map: meadow (R), forest
                                floor (G) and a dirt path (B) winding across
                                the terrain along y = 120 sin(x / 150), which
                                no plant stands on.
  models/forest/grass.gltf      a tuft of three crossed blades' cards
                                (mesh 0) and one card (mesh 1).
  models/forest/bush.gltf       four crossed cards.
  models/forest/tree.gltf       a trunk and 32 leaf cards (mesh 0), a
                                coarser trunk and 12 cards (mesh 1) and the
                                impostor, one card the tree is painted on
                                (mesh 2).
  textures/forest/grass.png     64 x 128 RGBA: blades, cut out by alpha.
  textures/forest/bush.png      128 x 128 RGBA: a leafy clump.
  textures/forest/tree.png      512 x 256 RGBA atlas: bark (u 0 to 0.125),
                                a cluster of leaves (u 0.125 to 0.5) and
                                the tree's impostor (u 0.5 to 1).

The plants' meshes are in the engine's frame, +Z up, each plant's foot at
its origin, as a foliage layer draws its meshes (they are drawn as the file
holds them, not turned from glTF's +Y up). Every file is the same bytes on
every run. Replaces what is there; the meta files are left to the asset
database. Needs numpy.
"""

import json
import math
import struct
import sys
import zlib
from pathlib import Path

import numpy as np

TERRAIN_SIZE = 1024.0
TERRAIN_SAMPLES = 257
TERRAIN_HEIGHT = 24.0
SPLAT_SIZE = 256


def write_png(path, pixels):
    """Writes an (h, w, 4) uint8 array as an RGBA PNG."""
    height, width, _ = pixels.shape
    raw = b"".join(b"\x00" + pixels[row].tobytes() for row in range(height))

    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

    header = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(raw, 9)) +
                     chunk(b"IEND", b""))


def value_noise(x, y, scale, seed):
    """Smooth value noise in [0, 1] at the points (x, y), with features `scale` apart."""
    gx, gy = x / scale, y / scale
    ix, iy = np.floor(gx).astype(np.int64), np.floor(gy).astype(np.int64)
    fx, fy = gx - ix, gy - iy

    def lattice(i, j):
        h = (i * 374761393 + j * 668265263 + seed * 2147483647) & 0xFFFFFFFF
        h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
        return ((h ^ (h >> 16)) & 0xFFFF) / 65535.0

    sx, sy = fx * fx * (3 - 2 * fx), fy * fy * (3 - 2 * fy)
    top = lattice(ix, iy) * (1 - sx) + lattice(ix + 1, iy) * sx
    bottom = lattice(ix, iy + 1) * (1 - sx) + lattice(ix + 1, iy + 1) * sx
    return top * (1 - sy) + bottom * sy


def path_distance(x, y):
    """How far the points (x, y) are from the path y = 120 sin(x / 150), measured across it."""
    return np.abs(y - 120.0 * np.sin(x / 150.0)) / np.sqrt(1.0 + (0.8 * np.cos(x / 150.0)) ** 2)


def terrain(root):
    axis = np.linspace(-TERRAIN_SIZE / 2, TERRAIN_SIZE / 2, TERRAIN_SAMPLES)
    x, y = np.meshgrid(axis, axis, indexing="xy")
    hills = 0.55 * value_noise(x, y, 220.0, 1) + 0.3 * value_noise(x, y, 90.0, 2) + 0.15 * value_noise(x, y, 35.0, 3)
    # The path's bed is smoothed towards its own height, so it runs level across.
    along = np.exp(-(path_distance(x, y) / 12.0) ** 2)
    hills = hills * (1.0 - 0.5 * along) + 0.5 * along * hills.mean()
    hills = (hills - hills.min()) / (hills.max() - hills.min())
    samples = np.round(hills * 65535.0).astype("<u2")
    (root / "forest").mkdir(parents=True, exist_ok=True)
    # The grid's first row is the -Y edge; a heightmap's is the +Y edge.
    (root / "forest" / "forest.r16").write_bytes(samples[::-1].tobytes())

    texel = (np.arange(SPLAT_SIZE) + 0.5) / SPLAT_SIZE * TERRAIN_SIZE - TERRAIN_SIZE / 2
    tx, ty = np.meshgrid(texel, texel, indexing="xy")
    woods = np.clip((value_noise(tx, ty, 140.0, 7) + 0.25 * value_noise(tx, ty, 40.0, 8) - 0.62) * 6.0, 0.0, 1.0)
    path = np.clip(1.6 - path_distance(tx, ty) / 2.5, 0.0, 1.0)
    meadow = (1.0 - woods) * (1.0 - path)
    floor = woods * (1.0 - path)
    splat = np.zeros((SPLAT_SIZE, SPLAT_SIZE, 4), dtype=np.uint8)
    splat[..., 0] = np.round(meadow * 255)
    splat[..., 1] = np.round(floor * 255)
    splat[..., 2] = np.round(path * 255)
    # No texel is a hole: the path keeps a little dirt wherever the others fade.
    splat[..., 2] = np.maximum(splat[..., 2], (splat[..., 0].astype(int) + splat[..., 1] == 0) * 255)
    # A splat map's first row is the +Y edge too.
    write_png(root / "forest" / "forest.splatmap.png", splat[::-1])


class mesh_builder:
    """Gathers the positions, normals, texture coordinates and indices of one mesh."""

    def __init__(self):
        self.positions, self.normals, self.uvs, self.indices = [], [], [], []

    def quad(self, corners, normals, uv_min, uv_max):
        """Adds a quad of corners (bottom left, bottom right, top right, top left)."""
        base = len(self.positions)
        self.positions += corners
        self.normals += normals
        u0, v0 = uv_min
        u1, v1 = uv_max
        self.uvs += [(u0, v1), (u1, v1), (u1, v0), (u0, v0)]
        self.indices += [base, base + 1, base + 2, base, base + 2, base + 3]

    def card(self, centre, width, height, yaw, tilt, uv_min, uv_max, normal=None):
        """A card `width` across and `height` up, its bottom edge's middle at `centre`, turned by `yaw` about Z
        and leaning by `tilt` from upright; lit by `normal`, or by its face's normal tipped up."""
        across = np.array([math.cos(yaw), math.sin(yaw), 0.0])
        facing = np.array([math.sin(yaw), -math.cos(yaw), 0.0])
        up = np.array([0.0, 0.0, 1.0]) * math.cos(tilt) + facing * math.sin(tilt)
        c = np.array(centre)
        half = across * (width / 2)
        corners = [c - half, c + half, c + half + up * height, c - half + up * height]
        if normal is None:
            lit = facing * 0.35 + np.array([0.0, 0.0, 1.0])
        else:
            lit = np.array(normal)
        lit = lit / np.linalg.norm(lit)
        self.quad([tuple(p) for p in corners], [tuple(lit)] * 4, uv_min, uv_max)

    def trunk(self, sides, height, bottom_radius, top_radius, uv_min, uv_max):
        u0, v0 = uv_min
        u1, v1 = uv_max
        for side in range(sides):
            a0 = 2 * math.pi * side / sides
            a1 = 2 * math.pi * (side + 1) / sides
            n0 = (math.cos(a0), math.sin(a0), 0.0)
            n1 = (math.cos(a1), math.sin(a1), 0.0)
            corners = [(bottom_radius * n0[0], bottom_radius * n0[1], 0.0),
                       (bottom_radius * n1[0], bottom_radius * n1[1], 0.0),
                       (top_radius * n1[0], top_radius * n1[1], height),
                       (top_radius * n0[0], top_radius * n0[1], height)]
            base = len(self.positions)
            self.positions += corners
            self.normals += [n0, n1, n1, n0]
            su0 = u0 + (u1 - u0) * side / sides
            su1 = u0 + (u1 - u0) * (side + 1) / sides
            self.uvs += [(su0, v1), (su1, v1), (su1, v0), (su0, v0)]
            self.indices += [base, base + 1, base + 2, base, base + 2, base + 3]


def write_gltf(path, name, meshes):
    """Writes `meshes` (mesh_builders) as the meshes of one glTF file, each one primitive, with its buffer."""
    chunks, views, accessors, gltf_meshes = [], [], [], []
    offset = 0
    for index, mesh in enumerate(meshes):
        position = np.array(mesh.positions, dtype=np.float32)
        normal = np.array(mesh.normals, dtype=np.float32)
        uv = np.array(mesh.uvs, dtype=np.float32)
        indices = np.array(mesh.indices, dtype=np.uint16)
        first = len(accessors)
        for data, target, kind in ((position, 34962, "VEC3"), (normal, 34962, "VEC3"), (uv, 34962, "VEC2"),
                                   (indices, 34963, "SCALAR")):
            raw = data.tobytes()
            raw += b"\x00" * (-len(raw) % 4)
            views.append({"buffer": 0, "byteOffset": offset, "byteLength": data.nbytes, "target": target})
            accessor = {"bufferView": len(views) - 1, "componentType": 5123 if kind == "SCALAR" else 5126,
                        "count": len(data), "type": kind}
            if data is position:
                accessor["min"] = position.min(axis=0).tolist()
                accessor["max"] = position.max(axis=0).tolist()
            accessors.append(accessor)
            chunks.append(raw)
            offset += len(raw)
        gltf_meshes.append({"name": f"{name}{index}", "primitives": [{
            "attributes": {"POSITION": first, "NORMAL": first + 1, "TEXCOORD_0": first + 2}, "indices": first + 3}]})
    binary = path.with_suffix(".bin")
    binary.write_bytes(b"".join(chunks))
    gltf = {
        "asset": {"version": "2.0", "generator": "scripts/generate_forest_content.py"},
        "scene": 0,
        "scenes": [{"nodes": list(range(len(meshes)))}],
        "nodes": [{"name": f"{name}{i}", "mesh": i} for i in range(len(meshes))],
        "meshes": gltf_meshes,
        "buffers": [{"uri": binary.name, "byteLength": offset}],
        "bufferViews": views,
        "accessors": accessors,
    }
    path.write_text(json.dumps(gltf, indent=2) + "\n")


def crown_points(count, centre, radii, seed):
    """`count` points spread over an ellipsoid's surface (a golden-angle spiral), with each one's outward normal."""
    points = []
    for i in range(count):
        z = 1.0 - 2.0 * (i + 0.5) / count
        r = math.sqrt(max(0.0, 1.0 - z * z))
        angle = i * 2.39996323 + seed
        unit = np.array([r * math.cos(angle), r * math.sin(angle), z])
        points.append((np.array(centre) + unit * np.array(radii), unit, angle))
    return points


def models(root):
    folder = root / "models" / "forest"
    folder.mkdir(parents=True, exist_ok=True)

    tuft = mesh_builder()
    for i in range(3):
        tuft.card((0.0, 0.0, 0.0), 0.55, 0.6, i * math.pi / 3, 0.12 * (i - 1), (0.0, 0.0), (1.0, 1.0))
    blade = mesh_builder()
    blade.card((0.0, 0.0, 0.0), 0.6, 0.55, 0.0, 0.0, (0.0, 0.0), (1.0, 1.0))
    write_gltf(folder / "grass.gltf", "grass", [tuft, blade])

    bush = mesh_builder()
    for i in range(4):
        bush.card((0.0, 0.0, -0.05), 1.5, 1.2, i * math.pi / 4, 0.0, (0.0, 0.0), (1.0, 1.0))
    write_gltf(folder / "bush.gltf", "bush", [bush])

    bark = ((0.0, 0.0), (0.125, 1.0))
    leaves = ((0.125, 0.0), (0.5, 1.0))
    near = mesh_builder()
    near.trunk(8, 7.5, 0.32, 0.12, *bark)
    for centre, normal, angle in crown_points(32, (0.0, 0.0, 6.2), (2.4, 2.4, 2.6), 0.0):
        near.card(tuple(centre - np.array([0.0, 0.0, 1.3])), 2.2, 2.9, angle + math.pi / 2, 0.25 * normal[2], *leaves,
                  normal=tuple(normal + np.array([0.0, 0.0, 0.4])))
    far = mesh_builder()
    far.trunk(4, 7.5, 0.34, 0.14, *bark)
    for centre, normal, angle in crown_points(12, (0.0, 0.0, 6.2), (2.0, 2.0, 2.2), 0.7):
        far.card(tuple(centre - np.array([0.0, 0.0, 1.8])), 3.2, 3.9, angle + math.pi / 2, 0.2 * normal[2], *leaves,
                 normal=tuple(normal + np.array([0.0, 0.0, 0.4])))
    impostor = mesh_builder()
    impostor.card((0.0, 0.0, 0.0), 9.6, 9.6, 0.0, 0.0, (0.5, 0.0), (1.0, 1.0), normal=(0.0, -1.0, 0.0))
    write_gltf(folder / "tree.gltf", "tree", [near, far, impostor])


def blobs(width, height, centres, radius_px, rng_seed):
    """Coverage in [0, 1] of round leaves of about `radius_px` at `centres` (in pixels)."""
    yy, xx = np.mgrid[0:height, 0:width].astype(np.float64)
    cover = np.zeros((height, width))
    rng = np.random.default_rng(rng_seed)
    for cx, cy in centres:
        r = radius_px * (0.7 + 0.6 * rng.random())
        d = np.hypot(xx - cx, (yy - cy) * 1.3) / r
        cover = np.maximum(cover, np.clip((1.0 - d) * 4.0, 0.0, 1.0))
    return cover


def textures(root):
    folder = root / "textures" / "forest"
    folder.mkdir(parents=True, exist_ok=True)
    rng = np.random.default_rng(42)

    # Grass: tapering blades from the bottom edge, darker at their roots.
    width, height = 64, 128
    yy, xx = np.mgrid[0:height, 0:width].astype(np.float64)
    grass = np.zeros((height, width, 4))
    up = 1.0 - (yy + 0.5) / height
    for _ in range(18):
        root_x = rng.uniform(4, width - 4)
        lean = rng.uniform(-14, 14)
        top = rng.uniform(0.55, 1.0)
        centre = root_x + lean * up ** 1.6
        half = 4.0 * np.clip(1.0 - up / top, 0.0, 1.0)
        cover = np.clip(half - np.abs(xx - centre), 0.0, 1.0) * (up <= top)
        shade = 0.55 + 0.45 * up
        colour = np.stack([0.32 * shade, 0.58 * shade, 0.16 * shade], axis=-1)
        grass[..., :3] = np.where(cover[..., None] > grass[..., 3:4], colour, grass[..., :3])
        grass[..., 3] = np.maximum(grass[..., 3], cover)
    write_png(folder / "grass.png", np.round(np.clip(grass, 0, 1) * 255).astype(np.uint8))

    # Bush: a clump of leaves, darker inside.
    size = 128
    centres = [(rng.uniform(16, size - 16), rng.uniform(30, size - 6)) for _ in range(60)]
    cover = blobs(size, size, centres, 10.0, 5)
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float64)
    shade = 0.6 + 0.4 * (1.0 - yy / size) * rng.uniform(0.85, 1.0, (size, size))
    bush = np.stack([0.2 * shade, 0.42 * shade, 0.14 * shade, cover], axis=-1)
    write_png(folder / "bush.png", np.round(np.clip(bush, 0, 1) * 255).astype(np.uint8))

    # The tree's atlas.
    width, height = 512, 256
    atlas = np.zeros((height, width, 4))
    yy, xx = np.mgrid[0:height, 0:width].astype(np.float64)
    # Bark: vertical furrows, opaque.
    furrows = 0.75 + 0.25 * np.sin(xx[:, :64] * 0.9 + 3.0 * np.sin(yy[:, :64] * 0.05))
    atlas[:, :64, 0] = 0.30 * furrows
    atlas[:, :64, 1] = 0.21 * furrows
    atlas[:, :64, 2] = 0.13 * furrows
    atlas[:, :64, 3] = 1.0
    # Leaves: a cluster cut out by alpha.
    centres = [(64 + rng.uniform(14, 178), rng.uniform(14, 242)) for _ in range(150)]
    cover = blobs(width, height, centres, 13.0, 9)[:, 64:256]
    shade = 0.65 + 0.35 * rng.uniform(0.8, 1.0, (height, 192))
    atlas[:, 64:256, 0] = 0.18 * shade
    atlas[:, 64:256, 1] = 0.40 * shade
    atlas[:, 64:256, 2] = 0.12 * shade
    atlas[:, 64:256, 3] = cover
    # Impostor: the tree as it looks from the side, 9.6 m on a side, its foot at the bottom edge's middle.
    metres = 9.6 / 256.0
    ix = (xx[:, 256:] - 256 - 127.5) * metres
    iz = (255.5 - yy[:, 256:]) * metres
    trunk = (np.abs(ix) < 0.32 - 0.026 * iz) & (iz < 7.5)
    crown_centres = [(256 + 127.5 + p[0][0] / metres, 255.5 - p[0][2] / metres)
                     for p in crown_points(40, (0.0, 0.0, 6.2), (2.6, 2.6, 2.8), 0.3)]
    crown = blobs(width, height, crown_centres, 26.0, 11)[:, 256:]
    light = np.clip(0.55 + 0.45 * (iz - 3.5) / 6.0 - 0.15 * ix / 3.0, 0.4, 1.0)
    impostor = np.zeros((height, 256, 4))
    impostor[..., 0] = np.where(crown > 0, 0.18 * light, 0.30)
    impostor[..., 1] = np.where(crown > 0, 0.40 * light, 0.21)
    impostor[..., 2] = np.where(crown > 0, 0.12 * light, 0.13)
    impostor[..., 3] = np.maximum(crown, trunk.astype(float))
    atlas[:, 256:] = impostor
    write_png(folder / "tree.png", np.round(np.clip(atlas, 0, 1) * 255).astype(np.uint8))


def main():
    root = Path(sys.argv[1] if len(sys.argv) > 1 else "content")
    terrain(root)
    models(root)
    textures(root)


if __name__ == "__main__":
    main()
