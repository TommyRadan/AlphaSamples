#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Writes the meshes the hair sample's grooms grow on (content/models/hair/).

Only the hair component reads them, as the scalps of its grooms, so they are
in the engine's axes (+Z up, +X forward) rather than glTF's +Y up, and no
scene draws them:

- scalp.gltf: a cap of a sphere of 0.112 m, a little over the head's skull
  of 0.11 m, reaching down to 55 degrees from the crown over the brow and
  115 degrees at the nape;
- fur_ball.gltf: a whole sphere of 0.35 m.

Run from the repository's root: python3 scripts/hair/make_scalps.py
"""

import json
import math
import struct
import sys
from pathlib import Path


def sphere_patch(radius, rings, segments, reach):
    """A latitude-longitude patch of a sphere from the +Z pole to the polar
    angle reach(azimuth), with outward normals and texture coordinates."""
    positions, normals, uvs, indices = [], [], [], []
    for i in range(rings + 1):
        t = i / rings
        for j in range(segments + 1):
            phi = 2.0 * math.pi * j / segments
            theta = t * reach(phi)
            n = (math.sin(theta) * math.cos(phi), math.sin(theta) * math.sin(phi), math.cos(theta))
            normals.append(n)
            positions.append(tuple(radius * c for c in n))
            uvs.append((j / segments, t))
    row = segments + 1
    for i in range(rings):
        for j in range(segments):
            a = i * row + j
            b = a + row
            # Counter-clockwise seen from outside.
            if i > 0:
                indices += [a, b, a + 1]
            indices += [a + 1, b, b + 1]
    return positions, normals, uvs, indices


def write_gltf(path, name, mesh):
    positions, normals, uvs, indices = mesh
    data = bytearray()

    def append(values, fmt):
        offset = len(data)
        for value in values:
            data.extend(struct.pack(fmt, *value) if isinstance(value, tuple) else struct.pack(fmt, value))
        while len(data) % 4:
            data.append(0)
        return offset, len(data) - offset

    views = [append(positions, "<3f"), append(normals, "<3f"), append(uvs, "<2f"), append(indices, "<I")]
    low = [min(p[k] for p in positions) for k in range(3)]
    high = [max(p[k] for p in positions) for k in range(3)]
    bin_path = path.with_suffix(".bin")
    bin_path.write_bytes(bytes(data))
    document = {
        "asset": {"version": "2.0", "generator": "AlphaSamples scripts/hair/make_scalps.py"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": name, "mesh": 0}],
        "meshes": [{"name": name, "primitives": [{
            "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2},
            "indices": 3,
            "mode": 4,
        }]}],
        "buffers": [{"uri": bin_path.name, "byteLength": len(data)}],
        "bufferViews": [
            {"buffer": 0, "byteOffset": views[0][0], "byteLength": views[0][1], "target": 34962},
            {"buffer": 0, "byteOffset": views[1][0], "byteLength": views[1][1], "target": 34962},
            {"buffer": 0, "byteOffset": views[2][0], "byteLength": views[2][1], "target": 34962},
            {"buffer": 0, "byteOffset": views[3][0], "byteLength": views[3][1], "target": 34963},
        ],
        "accessors": [
            {"bufferView": 0, "componentType": 5126, "count": len(positions), "type": "VEC3", "min": low, "max": high},
            {"bufferView": 1, "componentType": 5126, "count": len(normals), "type": "VEC3"},
            {"bufferView": 2, "componentType": 5126, "count": len(uvs), "type": "VEC2"},
            {"bufferView": 3, "componentType": 5125, "count": len(indices), "type": "SCALAR"},
        ],
    }
    path.write_text(json.dumps(document, indent=2) + "\n")


def main():
    out = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("content/models/hair")
    out.mkdir(parents=True, exist_ok=True)
    scalp = sphere_patch(0.112, 12, 32, lambda phi: math.radians(85.0 - 30.0 * math.cos(phi)))
    write_gltf(out / "scalp.gltf", "scalp", scalp)
    ball = sphere_patch(0.35, 16, 32, lambda phi: math.pi)
    write_gltf(out / "fur_ball.gltf", "fur_ball", ball)


if __name__ == "__main__":
    main()
