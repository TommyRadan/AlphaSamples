#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Writes the retargeting project's second character, content/models/strider/strider.gltf.

A strider: a humanoid of other proportions than the robot (generate_robot.py),
with no animations of its own, which plays the robot's clips through
retargeting. Its hips stand 1.2 m high, not 0.95 m; its thigh is longer than
its shin (0.58 m over 0.48 m, where the robot's are both 0.42 m), its torso
shorter and its arms longer. Its joints have other names, and its limbs'
joints other axes: each limb bone lies along its own +Y, pointing down its
limb, rolled a quarter turn about it, and each foot's +Y points forwards, as
an authoring tool exports a rig, where the robot's joints are unturned at
rest. Like the robot it faces glTF's +X with +Y up and its feet on the
origin, its head unturned at rest, so the robot's animation graph aims its
head and bends its knees the same way, and its one skinned mesh binds each
box rigidly to its joint. Its meta (strider.gltf.meta, which this script
leaves alone) maps its joints to the bones of the humanoid rig. The buffer
is embedded as a data URI, so the file is text and the same every time it
is written.
"""

import argparse
import base64
import json
import math
import pathlib
import struct


def axis_angle(axis, degrees):
    """A unit quaternion (x, y, z, w) turning by degrees about a unit axis."""
    half = math.radians(degrees) / 2
    s = math.sin(half)
    return (axis[0] * s, axis[1] * s, axis[2] * s, math.cos(half))


def multiply(a, b):
    """The quaternion product a * b: b's turn, then a's."""
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return (
        aw * bx + ax * bw + ay * bz - az * by,
        aw * by - ax * bz + ay * bw + az * bx,
        aw * bz + ax * by - ay * bx + az * bw,
        aw * bw - ax * bx - ay * by - az * bz,
    )


def conjugate(q):
    return (-q[0], -q[1], -q[2], q[3])


def rotate(q, v):
    """v turned by the unit quaternion q."""
    x, y, z, _ = multiply(multiply(q, (v[0], v[1], v[2], 0.0)), conjugate(q))
    return (x, y, z)


def matrix(q, t):
    """The column-major 4x4 matrix of the turn q, then the move t."""
    x, y, z, w = q
    return (
        1 - 2 * (y * y + z * z), 2 * (x * y + z * w), 2 * (x * z - y * w), 0.0,
        2 * (x * y - z * w), 1 - 2 * (x * x + z * z), 2 * (y * z + x * w), 0.0,
        2 * (x * z + y * w), 2 * (y * z - x * w), 1 - 2 * (x * x + y * y), 0.0,
        t[0], t[1], t[2], 1.0,
    )


UNTURNED = (0.0, 0.0, 0.0, 1.0)
# A limb bone's turn at rest: its +Y down the limb (half a turn about X), rolled a quarter turn about it.
LIMB = multiply(axis_angle((1.0, 0.0, 0.0), 180.0), axis_angle((0.0, 1.0, 0.0), 90.0))
# A foot's turn at rest: its +Y forwards (+X), along the foot.
FOOT = axis_angle((0.0, 0.0, 1.0), -90.0)

# name, parent, model-space position and turn at rest
JOINTS = [
    ("pelvis", None, (0.0, 1.2, 0.0), UNTURNED),
    ("torso", "pelvis", (0.0, 1.33, 0.0), UNTURNED),
    ("skull", "torso", (0.0, 1.74, 0.0), UNTURNED),
    ("arm.L", "torso", (0.0, 1.66, -0.25), LIMB),
    ("forearm.L", "arm.L", (0.0, 1.3, -0.25), LIMB),
    ("arm.R", "torso", (0.0, 1.66, 0.25), LIMB),
    ("forearm.R", "arm.R", (0.0, 1.3, 0.25), LIMB),
    ("thigh.L", "pelvis", (0.0, 1.12, -0.13), LIMB),
    ("shin.L", "thigh.L", (0.0, 0.54, -0.13), LIMB),
    ("ankle.L", "shin.L", (0.0, 0.06, -0.13), FOOT),
    ("thigh.R", "pelvis", (0.0, 1.12, 0.13), LIMB),
    ("shin.R", "thigh.R", (0.0, 0.54, 0.13), LIMB),
    ("ankle.R", "shin.R", (0.0, 0.06, 0.13), FOOT),
]
INDEX = {name: i for i, (name, _, _, _) in enumerate(JOINTS)}

# joint, box centre and size in the model's rest pose, and whether it is in the accent colour
BOXES = [
    ("pelvis", (0.0, 1.2, 0.0), (0.22, 0.18, 0.34), False),
    ("torso", (0.0, 1.5, 0.0), (0.26, 0.36, 0.46), False),
    ("skull", (0.0, 1.84, 0.0), (0.24, 0.24, 0.22), False),
    ("skull", (0.13, 1.86, 0.0), (0.05, 0.06, 0.18), True),
    ("arm.L", (0.0, 1.48, -0.25), (0.09, 0.36, 0.09), False),
    ("forearm.L", (0.0, 1.12, -0.25), (0.08, 0.36, 0.08), True),
    ("arm.R", (0.0, 1.48, 0.25), (0.09, 0.36, 0.09), False),
    ("forearm.R", (0.0, 1.12, 0.25), (0.08, 0.36, 0.08), True),
    ("thigh.L", (0.0, 0.83, -0.13), (0.13, 0.58, 0.13), False),
    ("shin.L", (0.0, 0.3, -0.13), (0.11, 0.48, 0.11), True),
    ("ankle.L", (0.06, 0.035, -0.13), (0.27, 0.07, 0.12), False),
    ("thigh.R", (0.0, 0.83, 0.13), (0.13, 0.58, 0.13), False),
    ("shin.R", (0.0, 0.3, 0.13), (0.11, 0.48, 0.11), True),
    ("ankle.R", (0.06, 0.035, 0.13), (0.27, 0.07, 0.12), False),
]


def box(center, size, joint):
    """The 24 vertices (position, normal, joint) and 36 indices of a box."""
    cx, cy, cz = center
    hx, hy, hz = size[0] / 2, size[1] / 2, size[2] / 2
    faces = [
        ((1, 0, 0), [(1, -1, -1), (1, 1, -1), (1, 1, 1), (1, -1, 1)]),
        ((-1, 0, 0), [(-1, -1, 1), (-1, 1, 1), (-1, 1, -1), (-1, -1, -1)]),
        ((0, 1, 0), [(-1, 1, -1), (-1, 1, 1), (1, 1, 1), (1, 1, -1)]),
        ((0, -1, 0), [(-1, -1, 1), (-1, -1, -1), (1, -1, -1), (1, -1, 1)]),
        ((0, 0, 1), [(1, -1, 1), (1, 1, 1), (-1, 1, 1), (-1, -1, 1)]),
        ((0, 0, -1), [(-1, -1, -1), (-1, 1, -1), (1, 1, -1), (1, -1, -1)]),
    ]
    vertices, indices = [], []
    for normal, corners in faces:
        base = len(vertices)
        for sx, sy, sz in corners:
            vertices.append(((cx + sx * hx, cy + sy * hy, cz + sz * hz), normal, joint))
        indices += [base, base + 1, base + 2, base, base + 2, base + 3]
    return vertices, indices


class Writer:
    """Packs accessors into one buffer."""

    def __init__(self):
        self.data = bytearray()
        self.views = []
        self.accessors = []

    def add(self, fmt, values, component, kind, count, target=None, bounds=False):
        while len(self.data) % 4:
            self.data.append(0)
        offset = len(self.data)
        flat = [v for value in values for v in value]
        self.data += struct.pack("<" + fmt * len(flat), *flat)
        view = {"buffer": 0, "byteOffset": offset, "byteLength": len(self.data) - offset}
        if target is not None:
            view["target"] = target
        self.views.append(view)
        accessor = {"bufferView": len(self.views) - 1, "componentType": component, "count": count, "type": kind}
        if bounds:
            accessor["min"] = [min(value[i] for value in values) for i in range(len(values[0]))]
            accessor["max"] = [max(value[i] for value in values) for i in range(len(values[0]))]
        self.accessors.append(accessor)
        return len(self.accessors) - 1


def rounded(values):
    """Values rounded to 7 places, so the file reads the same on every machine."""
    return [round(v, 7) + 0.0 for v in values]


def build():
    writer = Writer()

    # The mesh: one primitive per colour, each vertex bound wholly to its box's joint.
    primitives = []
    for accent in (False, True):
        vertices, indices = [], []
        for joint, center, size, is_accent in BOXES:
            if is_accent != accent:
                continue
            box_vertices, box_indices = box(center, size, INDEX[joint])
            indices += [len(vertices) + i for i in box_indices]
            vertices += box_vertices
        count = len(vertices)
        positions = writer.add("f", [v[0] for v in vertices], 5126, "VEC3", count, 34962, bounds=True)
        normals = writer.add("f", [v[1] for v in vertices], 5126, "VEC3", count, 34962)
        joints = writer.add("H", [(v[2], 0, 0, 0) for v in vertices], 5123, "VEC4", count, 34962)
        weights = writer.add("f", [(1.0, 0.0, 0.0, 0.0) for _ in vertices], 5126, "VEC4", count, 34962)
        index_accessor = writer.add("H", [(i,) for i in indices], 5123, "SCALAR", len(indices), 34963)
        primitives.append(
            {
                "attributes": {"POSITION": positions, "NORMAL": normals, "JOINTS_0": joints, "WEIGHTS_0": weights},
                "indices": index_accessor,
                "material": 1 if accent else 0,
            }
        )

    # Each joint's inverse bind matrix undoes its rest position and turn.
    inverse_binds = []
    for _, _, position, turned in JOINTS:
        back = conjugate(turned)
        moved = rotate(back, position)
        inverse_binds.append(rounded(matrix(back, (-moved[0], -moved[1], -moved[2]))))
    inverse_bind_accessor = writer.add("f", inverse_binds, 5126, "MAT4", len(inverse_binds))

    # Each node's pose against its parent's.
    nodes = []
    for name, parent, position, turned in JOINTS:
        if parent is None:
            translation, rotation = position, turned
        else:
            _, _, above_position, above_turned = JOINTS[INDEX[parent]]
            back = conjugate(above_turned)
            translation = rotate(back, tuple(p - a for p, a in zip(position, above_position)))
            rotation = multiply(back, turned)
        node = {"name": name, "translation": rounded(translation)}
        if rounded(rotation) != list(UNTURNED):
            node["rotation"] = rounded(rotation)
        children = [i for i, (_, p, _, _) in enumerate(JOINTS) if p == name]
        if children:
            node["children"] = children
        nodes.append(node)
    nodes.append({"name": "body", "mesh": 0, "skin": 0})

    return {
        "asset": {"version": "2.0", "generator": "AlphaSamples scripts/generate_strider.py"},
        "scene": 0,
        "scenes": [{"name": "strider", "nodes": [0, len(nodes) - 1]}],
        "nodes": nodes,
        "meshes": [{"name": "strider", "primitives": primitives}],
        "skins": [{"name": "strider", "joints": list(range(len(JOINTS))), "inverseBindMatrices": inverse_bind_accessor}],
        "materials": [
            {"name": "body", "pbrMetallicRoughness": {"baseColorFactor": [0.2, 0.55, 0.5, 1.0], "metallicFactor": 0.3, "roughnessFactor": 0.55}},
            {"name": "accent", "pbrMetallicRoughness": {"baseColorFactor": [0.92, 0.9, 0.82, 1.0], "metallicFactor": 0.1, "roughnessFactor": 0.6}},
        ],
        "accessors": writer.accessors,
        "bufferViews": writer.views,
        "buffers": [
            {
                "byteLength": len(writer.data),
                "uri": "data:application/octet-stream;base64," + base64.b64encode(bytes(writer.data)).decode("ascii"),
            }
        ],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    root = pathlib.Path(__file__).resolve().parent.parent
    parser.add_argument("--output", type=pathlib.Path, default=root / "content" / "models" / "strider" / "strider.gltf")
    args = parser.parse_args()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(build(), indent=1) + "\n", encoding="utf-8")
    print(f"wrote {args.output}")


if __name__ == "__main__":
    main()
