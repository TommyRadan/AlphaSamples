#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Writes the model the terrain demo scatters as trees: a pine of a short
trunk under a cone of foliage, standing along +Z (the engine's up) with its
foot at the origin, 7 m tall, so a scatter rule stands it upright on the
terrain without turning it.

  generate_scatter_models.py [content root]   (default: content/)

Writes models/terrain/pine.gltf and models/terrain/pine.bin, replacing what
is there; the meta files are left to the asset database. Flat-shaded, one
primitive with positions, normals and texture coordinates, so it draws
with one material.
"""

import json
import math
import os
import struct
import sys

SIDES = 10
TRUNK_RADIUS = 0.25
TRUNK_TOP = 1.6
CANOPY_RADIUS = 1.7
CANOPY_BOTTOM = 1.2
CANOPY_TOP = 7.0


def ring(radius, z, index):
    angle = 2.0 * math.pi * index / SIDES
    return (radius * math.cos(angle), radius * math.sin(angle), z)


def sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def normalize(v):
    length = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
    return (v[0] / length, v[1] / length, v[2] / length)


def triangles():
    """Counter-clockwise triangles seen from outside."""
    out = []
    for i in range(SIDES):
        j = (i + 1) % SIDES
        # The trunk's side, two triangles per face.
        a, b = ring(TRUNK_RADIUS, 0.0, i), ring(TRUNK_RADIUS, 0.0, j)
        c, d = ring(TRUNK_RADIUS, TRUNK_TOP, j), ring(TRUNK_RADIUS, TRUNK_TOP, i)
        out += [(a, b, c), (a, c, d)]
        # The canopy's cone and the disc under it.
        apex = (0.0, 0.0, CANOPY_TOP)
        e, f = ring(CANOPY_RADIUS, CANOPY_BOTTOM, i), ring(CANOPY_RADIUS, CANOPY_BOTTOM, j)
        out.append((e, f, apex))
        out.append((f, e, (0.0, 0.0, CANOPY_BOTTOM)))
    return out


def main():
    root = sys.argv[1] if len(sys.argv) > 1 else "content"
    directory = os.path.join(root, "models", "terrain")
    os.makedirs(directory, exist_ok=True)

    positions = bytearray()
    normals = bytearray()
    uvs = bytearray()
    count = 0
    low = [math.inf] * 3
    high = [-math.inf] * 3
    for triangle in triangles():
        normal = normalize(cross(sub(triangle[1], triangle[0]), sub(triangle[2], triangle[0])))
        for corner in triangle:
            positions += struct.pack("<3f", *corner)
            normals += struct.pack("<3f", *normal)
            uvs += struct.pack("<2f", 0.0, corner[2] / CANOPY_TOP)
            for axis in range(3):
                low[axis] = min(low[axis], corner[axis])
                high[axis] = max(high[axis], corner[axis])
            count += 1
    indices = bytearray(struct.pack("<%dI" % count, *range(count)))
    buffer = bytes(positions + normals + uvs + indices)

    views = []
    offset = 0
    for block, target in ((positions, 34962), (normals, 34962), (uvs, 34962), (indices, 34963)):
        views.append({"buffer": 0, "byteOffset": offset, "byteLength": len(block), "target": target})
        offset += len(block)

    document = {
        "asset": {"version": "2.0", "generator": "generate_scatter_models.py"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "pine", "mesh": 0}],
        "meshes": [{
            "name": "pine",
            "primitives": [{
                "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2},
                "indices": 3,
                "material": 0,
            }],
        }],
        "materials": [{
            "name": "pine",
            "pbrMetallicRoughness": {"baseColorFactor": [0.16, 0.34, 0.14, 1.0], "metallicFactor": 0.0,
                                     "roughnessFactor": 0.9},
        }],
        "buffers": [{"uri": "pine.bin", "byteLength": len(buffer)}],
        "bufferViews": views,
        "accessors": [
            {"bufferView": 0, "componentType": 5126, "count": count, "type": "VEC3", "min": low, "max": high},
            {"bufferView": 1, "componentType": 5126, "count": count, "type": "VEC3"},
            {"bufferView": 2, "componentType": 5126, "count": count, "type": "VEC2"},
            {"bufferView": 3, "componentType": 5125, "count": count, "type": "SCALAR"},
        ],
    }
    with open(os.path.join(directory, "pine.bin"), "wb") as file:
        file.write(buffer)
    with open(os.path.join(directory, "pine.gltf"), "w", encoding="utf-8") as file:
        json.dump(document, file, indent=4)
        file.write("\n")


if __name__ == "__main__":
    main()
