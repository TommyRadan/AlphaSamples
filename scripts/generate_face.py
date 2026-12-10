#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Writes the face sample's model, content/models/face/face.gltf and its
buffer face.bin: a head, a sphere 0.5 across facing +Z (glTF's front),
whose morph targets carry ARKit's names (jawOpen, mouthSmileLeft and
mouthSmileRight, mouthFrownLeft and mouthFrownRight, eyeBlinkLeft and
eyeBlinkRight, browInnerUp, browDownLeft and browDownRight, cheekPuff), each
pushing the patch of the surface around its place, and two eyes, nodes
eye.L and eye.R with a white ball and a dark pupil in front of it, which
the face rig turns. The face's left is +X.

Usage: scripts/generate_face.py
"""

import json
import math
import struct
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "content" / "models" / "face"

RADIUS = 0.5
RINGS = 48
SEGMENTS = 64


def sphere(radius, rings, segments):
    """Positions, normals and indices of a UV sphere around the origin."""
    positions, normals, indices = [], [], []
    for ring in range(rings + 1):
        theta = math.pi * ring / rings
        for segment in range(segments + 1):
            phi = 2.0 * math.pi * segment / segments
            n = (math.sin(theta) * math.sin(phi), math.cos(theta), math.sin(theta) * math.cos(phi))
            normals.append(n)
            positions.append(tuple(radius * c for c in n))
    for ring in range(rings):
        for segment in range(segments):
            a = ring * (segments + 1) + segment
            b = a + segments + 1
            indices += [a, b, a + 1, a + 1, b, b + 1]
    return positions, normals, indices


def bump(position, centre, width):
    """How much a target centred on centre reaches position: 1 there, falling off over width."""
    d2 = sum((p - c) ** 2 for p, c in zip(position, centre))
    return math.exp(-d2 / (width * width))


def surface(x, y):
    """The front of the head's surface at (x, y)."""
    return (x, y, math.sqrt(max(RADIUS * RADIUS - x * x - y * y, 0.0)))


# Each target: its name and, per vertex, its displacement.
def targets(positions):
    out = []

    def target(name, centre, width, move):
        deltas = []
        for p in positions:
            w = bump(p, centre, width) if p[2] > 0.0 else 0.0
            deltas.append(tuple(w * m for m in move))
        out.append((name, deltas))

    mouth = surface(0.0, -0.2)
    target("jawOpen", (0.0, -0.32, 0.38), 0.17, (0.0, -0.12, 0.0))
    target("mouthSmileLeft", surface(0.11, -0.19), 0.07, (0.03, 0.05, 0.0))
    target("mouthSmileRight", surface(-0.11, -0.19), 0.07, (-0.03, 0.05, 0.0))
    target("mouthFrownLeft", surface(0.11, -0.19), 0.07, (0.0, -0.05, 0.0))
    target("mouthFrownRight", surface(-0.11, -0.19), 0.07, (0.0, -0.05, 0.0))
    target("mouthPucker", mouth, 0.08, (0.0, 0.0, 0.06))
    target("eyeBlinkLeft", surface(0.16, 0.12), 0.06, (0.0, -0.02, -0.03))
    target("eyeBlinkRight", surface(-0.16, 0.12), 0.06, (0.0, -0.02, -0.03))
    target("browInnerUp", surface(0.0, 0.24), 0.08, (0.0, 0.05, 0.0))
    target("browDownLeft", surface(0.16, 0.24), 0.07, (0.0, -0.04, 0.0))
    target("browDownRight", surface(-0.16, 0.24), 0.07, (0.0, -0.04, 0.0))
    target("cheekPuff", surface(0.0, -0.12), 0.18, (0.0, 0.0, 0.04))
    return out


class buffer:
    def __init__(self):
        self.data = bytearray()
        self.views = []
        self.accessors = []

    def add(self, values, kind, component, count, target=None, bounds=False):
        while len(self.data) % 4:
            self.data.append(0)
        offset = len(self.data)
        for v in values:
            self.data += struct.pack("<" + ("f" * len(v) if component == 5126 else "I"), *(v if isinstance(v, tuple) else (v,)))
        view = {"buffer": 0, "byteOffset": offset, "byteLength": len(self.data) - offset}
        if target is not None:
            view["target"] = target
        self.views.append(view)
        accessor = {"bufferView": len(self.views) - 1, "componentType": component, "count": count, "type": kind}
        if bounds:
            accessor["min"] = [min(v[i] for v in values) for i in range(3)]
            accessor["max"] = [max(v[i] for v in values) for i in range(3)]
        self.accessors.append(accessor)
        return len(self.accessors) - 1


def primitive(buf, positions, normals, indices, material, morphs=None):
    p = buf.add(positions, "VEC3", 5126, len(positions), 34962, True)
    n = buf.add(normals, "VEC3", 5126, len(normals), 34962)
    i = buf.add(indices, "SCALAR", 5125, len(indices), 34963)
    out = {"attributes": {"POSITION": p, "NORMAL": n}, "indices": i, "material": material}
    if morphs:
        out["targets"] = [{"POSITION": buf.add(d, "VEC3", 5126, len(d), 34962, True)} for _, d in morphs]
    return out


def main():
    buf = buffer()
    head_p, head_n, head_i = sphere(RADIUS, RINGS, SEGMENTS)
    morphs = targets(head_p)
    ball_p, ball_n, ball_i = sphere(0.06, 16, 24)
    pupil_p, pupil_n, pupil_i = sphere(0.025, 8, 12)
    meshes = [
        {
            "name": "head",
            "primitives": [primitive(buf, head_p, head_n, head_i, 0, morphs)],
            "weights": [0.0] * len(morphs),
            "extras": {"targetNames": [name for name, _ in morphs]},
        },
        {"name": "eyeball", "primitives": [primitive(buf, ball_p, ball_n, ball_i, 1)]},
        {"name": "pupil", "primitives": [primitive(buf, pupil_p, pupil_n, pupil_i, 2)]},
    ]
    eye_z = math.sqrt(RADIUS * RADIUS - 0.16 * 0.16 - 0.1 * 0.1) - 0.03
    nodes = [
        {"name": "head", "mesh": 0, "children": [1, 2]},
        {"name": "eye.L", "mesh": 1, "translation": [0.16, 0.1, eye_z], "children": [3]},
        {"name": "eye.R", "mesh": 1, "translation": [-0.16, 0.1, eye_z], "children": [4]},
        {"name": "pupil.L", "mesh": 2, "translation": [0.0, 0.0, 0.045]},
        {"name": "pupil.R", "mesh": 2, "translation": [0.0, 0.0, 0.045]},
    ]
    materials = [
        {"name": "skin", "pbrMetallicRoughness": {"baseColorFactor": [0.86, 0.66, 0.55, 1.0], "metallicFactor": 0.0, "roughnessFactor": 0.7}},
        {"name": "eyeball", "pbrMetallicRoughness": {"baseColorFactor": [0.95, 0.95, 0.93, 1.0], "metallicFactor": 0.0, "roughnessFactor": 0.3}},
        {"name": "pupil", "pbrMetallicRoughness": {"baseColorFactor": [0.05, 0.05, 0.08, 1.0], "metallicFactor": 0.0, "roughnessFactor": 0.3}},
    ]
    document = {
        "asset": {"version": "2.0", "generator": "AlphaSamples scripts/generate_face.py"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": nodes,
        "meshes": meshes,
        "materials": materials,
        "buffers": [{"uri": "face.bin", "byteLength": len(buf.data)}],
        "bufferViews": buf.views,
        "accessors": buf.accessors,
    }
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "face.bin").write_bytes(bytes(buf.data))
    (OUT / "face.gltf").write_text(json.dumps(document, indent=1) + "\n")


if __name__ == "__main__":
    main()
