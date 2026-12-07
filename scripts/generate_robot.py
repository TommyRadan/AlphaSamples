#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Writes the animation graph project's character, content/models/robot/robot.gltf.

A blocky robot of thirteen joints (hips, spine, head, arms and legs with
feet), each box of its one skinned mesh bound rigidly to its joint, facing
glTF's +X with +Y up and its feet on the origin, and the clips its animation
graph blends: idle, stroll, walk, run, jump, turn_left and turn_right. The buffer is
embedded as a data URI, so the file is text and the same every time it is
written. In the stroll, walk and run the left foot lands as the cycle starts
and the right halfway through it, where the footstep events of the model's
meta (robot.gltf.meta, which this script leaves alone) stand.
"""

import argparse
import base64
import json
import math
import pathlib
import struct

# name, parent, local translation (from the parent, or from the model origin for the root)
JOINTS = [
    ("hips", None, (0.0, 0.95, 0.0)),
    ("spine", "hips", (0.0, 0.15, 0.0)),
    ("head", "spine", (0.0, 0.5, 0.0)),
    ("upper_arm_l", "spine", (0.0, 0.4, -0.27)),
    ("lower_arm_l", "upper_arm_l", (0.0, -0.3, 0.0)),
    ("upper_arm_r", "spine", (0.0, 0.4, 0.27)),
    ("lower_arm_r", "upper_arm_r", (0.0, -0.3, 0.0)),
    ("upper_leg_l", "hips", (0.0, -0.05, -0.11)),
    ("lower_leg_l", "upper_leg_l", (0.0, -0.42, 0.0)),
    ("foot_l", "lower_leg_l", (0.0, -0.42, 0.0)),
    ("upper_leg_r", "hips", (0.0, -0.05, 0.11)),
    ("lower_leg_r", "upper_leg_r", (0.0, -0.42, 0.0)),
    ("foot_r", "lower_leg_r", (0.0, -0.42, 0.0)),
]
INDEX = {name: i for i, (name, _, _) in enumerate(JOINTS)}

# joint, box centre and size in the model's bind pose, and whether it is in the accent colour
BOXES = [
    ("hips", (0.0, 0.95, 0.0), (0.24, 0.2, 0.36), False),
    ("spine", (0.0, 1.32, 0.0), (0.28, 0.5, 0.44), False),
    ("head", (0.0, 1.72, 0.0), (0.26, 0.26, 0.26), False),
    ("head", (0.15, 1.74, 0.0), (0.06, 0.07, 0.2), True),
    ("upper_arm_l", (0.0, 1.35, -0.29), (0.12, 0.3, 0.12), False),
    ("lower_arm_l", (0.0, 1.06, -0.29), (0.1, 0.3, 0.1), True),
    ("upper_arm_r", (0.0, 1.35, 0.29), (0.12, 0.3, 0.12), False),
    ("lower_arm_r", (0.0, 1.06, 0.29), (0.1, 0.3, 0.1), True),
    ("upper_leg_l", (0.0, 0.69, -0.11), (0.14, 0.42, 0.14), False),
    ("lower_leg_l", (0.0, 0.27, -0.11), (0.12, 0.42, 0.12), True),
    ("foot_l", (0.05, 0.035, -0.11), (0.25, 0.07, 0.13), False),
    ("upper_leg_r", (0.0, 0.69, 0.11), (0.14, 0.42, 0.14), False),
    ("lower_leg_r", (0.0, 0.27, 0.11), (0.12, 0.42, 0.12), True),
    ("foot_r", (0.05, 0.035, 0.11), (0.25, 0.07, 0.13), False),
]


def model_position(index):
    """A joint's bind position in model space."""
    x = y = z = 0.0
    while index is not None:
        name, parent, (dx, dy, dz) = JOINTS[index]
        x, y, z = x + dx, y + dy, z + dz
        index = INDEX[parent] if parent is not None else None
    return (x, y, z)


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


def axis_angle(axis, degrees):
    """A unit quaternion (x, y, z, w) turning by degrees about a unit axis."""
    half = math.radians(degrees) / 2
    s = math.sin(half)
    return (axis[0] * s, axis[1] * s, axis[2] * s, math.cos(half))


def pitch(degrees):
    """A swing forwards (+X) of a limb hanging down: a turn about +Z."""
    return axis_angle((0.0, 0.0, 1.0), degrees)


def yaw(degrees):
    """A turn to the left about +Y."""
    return axis_angle((0.0, 1.0, 0.0), degrees)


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


def clip(writer, name, duration, keys, sample):
    """An animation of keys + 1 samples over duration seconds, sample(t) giving {joint: (rotation, translation)}."""
    times = [duration * k / keys for k in range(keys + 1)]
    frames = [sample(t / duration) for t in times]
    time_accessor = writer.add("f", [(t,) for t in times], 5126, "SCALAR", len(times), bounds=True)
    samplers, channels = [], []
    for joint in frames[0]:
        rotations = [frame[joint][0] for frame in frames]
        samplers.append({"input": time_accessor, "output": writer.add("f", rotations, 5126, "VEC4", len(rotations))})
        channels.append({"sampler": len(samplers) - 1, "target": {"node": INDEX[joint], "path": "rotation"}})
        if frame_has_translation(frames, joint):
            moves = [frame[joint][1] for frame in frames]
            samplers.append({"input": time_accessor, "output": writer.add("f", moves, 5126, "VEC3", len(moves))})
            channels.append({"sampler": len(samplers) - 1, "target": {"node": INDEX[joint], "path": "translation"}})
    return {"name": name, "samplers": samplers, "channels": channels}


def frame_has_translation(frames, joint):
    return frames[0][joint][1] is not None


# The legs' bones and where they hang, for the foot placement the gait solves.
THIGH = 0.42
SHIN = 0.42
LEG_BELOW_HIPS = 0.05  # the upper legs' joints below the hips joint
ANKLE_HEIGHT = 0.06  # the ankle (the foot's joint) above the sole of a level foot

# How far the jump carries the robot forwards over its clip, in metres.
JUMP_DISTANCE = 2.0


def hips_at(forward, height):
    return (forward, height, 0.0)


def pose(**angles):
    """Every animated joint's rotation from swing angles in degrees (hips_yaw turns the hips), hips at (hips_x, hips_y)."""
    out = {}
    for name in (
        "spine",
        "head",
        "upper_arm_l",
        "lower_arm_l",
        "upper_arm_r",
        "lower_arm_r",
        "upper_leg_l",
        "lower_leg_l",
        "foot_l",
        "upper_leg_r",
        "lower_leg_r",
        "foot_r",
    ):
        out[name] = (pitch(angles.get(name, 0.0)), None)
    out["hips"] = (yaw(angles.get("hips_yaw", 0.0)), hips_at(angles.get("hips_x", 0.0), angles.get("hips_y", 0.95)))
    return out


def leg(side, forward, height, hips_y):
    """The swing angles (degrees) of one leg that put its ankle forward metres ahead of the hips and its sole
    height metres above the ground, the knee bending forwards and the foot kept level."""
    dx = forward
    dy = ANKLE_HEIGHT + height - (hips_y - LEG_BELOW_HIPS)
    reach = min(math.hypot(dx, dy), 0.999 * (THIGH + SHIN))
    toward = math.atan2(dx, -dy)
    hip_bend = math.acos((THIGH * THIGH + reach * reach - SHIN * SHIN) / (2 * THIGH * reach))
    knee_bend = math.acos((SHIN * SHIN + reach * reach - THIGH * THIGH) / (2 * SHIN * reach))
    thigh = math.degrees(toward + hip_bend)
    knee = -math.degrees(hip_bend + knee_bend)
    return {"upper_leg_" + side: thigh, "lower_leg_" + side: knee, "foot_" + side: -(thigh + knee)}


def gait(speed, duration, duty, lift, arm, elbow, lean, settle):
    """A walking or running cycle that carries the hips forwards at speed (m/s) over a cycle of duration
    seconds. Each foot stands still on the ground for duty of the cycle while the hips pass over it, then
    swings ahead, lifted by lift metres, leaving and meeting the ground at rest, so the root motion moves
    the character exactly as fast as its planted foot pushes it and the foot does not slide. The hips sit
    as high as a nearly straight leg allows at the planted foot's contact and settle by settle of the way
    towards a straight leg over it (below zero: they dip, as a running stride does)."""
    stance = speed * duration * duty
    reach = 0.97 * (THIGH + SHIN)

    # The swing leaves and meets the ground as fast as the stance moves the foot back, so the foot is
    # still on the ground at both ends: a cubic from behind the hips to ahead of them with those slopes.
    slope = -stance * (1 - duty) / duty

    def foot(phase):
        if phase < duty:
            return stance / 2 - stance * phase / duty, 0.0
        f = (phase - duty) / (1 - duty)
        h00, h10, h01, h11 = 2 * f**3 - 3 * f**2 + 1, f**3 - 2 * f**2 + f, -2 * f**3 + 3 * f**2, f**3 - f**2
        forward = h00 * (-stance / 2) + h10 * slope + h01 * (stance / 2) + h11 * slope
        return forward, lift * math.sin(math.pi * f)

    def height_over(forward):
        return ANKLE_HEIGHT + LEG_BELOW_HIPS + math.sqrt(reach * reach - forward * forward)

    def sample(phase):
        phases = (phase, (phase + 0.5) % 1.0)
        feet = [foot(p) for p in phases]
        contact = height_over(stance / 2)
        planted = [height_over(dx) for p, (dx, _) in zip(phases, feet) if p < duty]
        top = min(planted) if planted else contact
        hips_y = contact + settle * (top - contact)
        p = 2 * math.pi * phase
        angles = dict(
            upper_arm_l=-arm * math.cos(p),
            upper_arm_r=arm * math.cos(p),
            lower_arm_l=elbow,
            lower_arm_r=elbow,
            spine=-lean,
            hips_x=speed * duration * phase,
            hips_y=hips_y,
        )
        for side, (dx, dy) in zip("lr", feet):
            angles.update(leg(side, dx, dy, hips_y))
        return pose(**angles)

    return sample


def idle(phase):
    p = 2 * math.pi * phase
    hips_y = 0.93 - 0.01 * (1 - math.cos(p))
    return pose(
        spine=2.0 * math.sin(p),
        head=-2.0 * math.sin(p),
        upper_arm_l=3.0 * math.sin(p),
        upper_arm_r=3.0 * math.sin(p),
        lower_arm_l=8.0,
        lower_arm_r=8.0,
        hips_y=hips_y,
        **leg("l", 0.0, 0.0, hips_y),
        **leg("r", 0.0, 0.0, hips_y),
    )


def turn(direction):
    """Stepping on the spot with the hips twisting towards direction (+1 left, -1 right)."""

    def sample(phase):
        p = 2 * math.pi * phase
        hips_y = 0.92 - 0.01 * abs(math.sin(p))
        return pose(
            upper_arm_l=6.0 * math.sin(p),
            upper_arm_r=-6.0 * math.sin(p),
            lower_arm_l=12.0,
            lower_arm_r=12.0,
            hips_yaw=direction * (8.0 + 4.0 * math.sin(2 * p)),
            hips_y=hips_y,
            **leg("l", 0.0, 0.08 * max(0.0, math.sin(p)), hips_y),
            **leg("r", 0.0, 0.08 * max(0.0, -math.sin(p)), hips_y),
        )

    return sample


def jump(phase):
    """Crouch, spring up with the arms raised, tuck, and reach down for the landing, carried forwards."""
    keys = [
        (0.0, dict(upper_leg_l=40, upper_leg_r=40, lower_leg_l=-80, lower_leg_r=-80, upper_arm_l=-30, upper_arm_r=-30, hips_y=0.8)),
        (0.25, dict(upper_leg_l=0, upper_leg_r=0, lower_leg_l=0, lower_leg_r=0, upper_arm_l=150, upper_arm_r=150, hips_y=0.97)),
        (0.6, dict(upper_leg_l=35, upper_leg_r=35, lower_leg_l=-65, lower_leg_r=-65, upper_arm_l=110, upper_arm_r=110, hips_y=0.95)),
        (1.0, dict(upper_leg_l=20, upper_leg_r=20, lower_leg_l=-30, lower_leg_r=-30, upper_arm_l=30, upper_arm_r=30, hips_y=0.92)),
    ]
    angles = keys[-1][1]
    for (t0, a), (t1, b) in zip(keys, keys[1:]):
        if t0 <= phase <= t1:
            f = (phase - t0) / (t1 - t0)
            angles = {k: a.get(k, 0.0) + (b.get(k, 0.0) - a.get(k, 0.0)) * f for k in set(a) | set(b)}
            break
    return pose(hips_x=JUMP_DISTANCE * phase, **angles)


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

    # Each joint's inverse bind matrix undoes its bind position (the joints are not turned at bind).
    inverse_binds = []
    for i in range(len(JOINTS)):
        x, y, z = model_position(i)
        inverse_binds.append((1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, -x, -y, -z, 1))
    inverse_bind_accessor = writer.add("f", inverse_binds, 5126, "MAT4", len(inverse_binds))

    animations = [
        clip(writer, "idle", 2.0, 16, idle),
        clip(writer, "stroll", 1.0, 32, gait(speed=0.75, duration=1.0, duty=0.65, lift=0.06, arm=10, elbow=10, lean=1, settle=0.45)),
        clip(writer, "walk", 0.8, 32, gait(speed=1.5, duration=0.8, duty=0.6, lift=0.08, arm=20, elbow=15, lean=3, settle=0.45)),
        clip(writer, "run", 0.6, 24, gait(speed=4.5, duration=0.6, duty=0.35, lift=0.15, arm=40, elbow=70, lean=12, settle=-0.3)),
        clip(writer, "jump", 0.8, 16, jump),
        clip(writer, "turn_left", 0.8, 16, turn(1.0)),
        clip(writer, "turn_right", 0.8, 16, turn(-1.0)),
    ]

    nodes = []
    for name, parent, translation in JOINTS:
        node = {"name": name, "translation": list(translation)}
        children = [i for i, (_, p, _) in enumerate(JOINTS) if p == name]
        if children:
            node["children"] = children
        nodes.append(node)
    nodes.append({"name": "body", "mesh": 0, "skin": 0})

    return {
        "asset": {"version": "2.0", "generator": "AlphaSamples scripts/generate_robot.py"},
        "scene": 0,
        "scenes": [{"name": "robot", "nodes": [0, len(nodes) - 1]}],
        "nodes": nodes,
        "meshes": [{"name": "robot", "primitives": primitives}],
        "skins": [{"name": "robot", "joints": list(range(len(JOINTS))), "inverseBindMatrices": inverse_bind_accessor}],
        "materials": [
            {"name": "body", "pbrMetallicRoughness": {"baseColorFactor": [0.55, 0.6, 0.68, 1.0], "metallicFactor": 0.4, "roughnessFactor": 0.5}},
            {"name": "accent", "pbrMetallicRoughness": {"baseColorFactor": [0.95, 0.55, 0.15, 1.0], "metallicFactor": 0.1, "roughnessFactor": 0.6}},
        ],
        "animations": animations,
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
    parser.add_argument("--output", type=pathlib.Path, default=root / "content" / "models" / "robot" / "robot.gltf")
    args = parser.parse_args()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(build(), indent=1) + "\n", encoding="utf-8")
    print(f"wrote {args.output}")


if __name__ == "__main__":
    main()
