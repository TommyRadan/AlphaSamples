#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Writes the eye sample's two scenes, content/scenes/eye.scene.json and
content/scenes/eye_side.scene.json: one eyeball of the engine's eye
material, looking at a target that wanders in front of it after a rest
(scripts/eye/gaze.lua, scripts/eye/wander.lua), under a light that circles
it (scripts/eye/orbit.lua) and the procedural sky, with the occlusion
shell over it, seen close up from the front and from the side. The two
differ in their camera alone. scripts/check_eye_pupil.py reads the same
constants (EYE, TARGET, CAMERAS), so it predicts the pupil in each one's
capture.

Usage: scripts/generate_eye_content.py
"""

import json
import math
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# The eyeball: the engine's unit sphere scaled to a 12 mm eye, its look in
# the mesh's units (a radius of 1).
EYE_SCALE = 0.012
EYE = {
    "eyeball_radius": 1.0,
    "iris_radius": 0.5,
    "iris_depth": 0.21,
    "ior": 1.376,
}
LOOK = {
    "iris_color": [0.16, 0.34, 0.5],
    "pupil_size": 0.38,
    "iris_concavity": 0.6,
    "limbus_width": 0.12,
    "limbus_darkness": 0.75,
    "sclera_color": [0.86, 0.82, 0.78],
    "sclera_roughness": 0.45,
    "scatter_color": [1.0, 0.45, 0.35],
    "scatter_radius": 0.002,
    "cornea_roughness": 0.05,
    "wetness": 1.0,
}

# Where the target rests, in front of the eye, before it wanders.
TARGET = [0.5, 0.06, 0.03]

# Each scene's camera: its position, looking at the eye's centre, its
# vertical field of view in radians.
CAMERAS = {
    "eye": {"position": [0.075, -0.025, 0.012], "field_of_view": 0.5},
    "eye_side": {"position": [0.045, 0.062, -0.008], "field_of_view": 0.5},
}


def normalize(v):
    length = math.sqrt(sum(c * c for c in v))
    return [c / length for c in v]


def cross(a, b):
    return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]


def look_at(direction, up=(0.0, 0.0, 1.0)):
    """The rotation, [w, x, y, z], turning +X along direction with +Z up, as core::math::quat_look_at."""
    forward = normalize(direction)
    right = normalize(cross(forward, up))
    true_up = cross(right, forward)
    left = [-c for c in right]
    # The rotation matrix's columns are the images of X, Y and Z.
    m = [[forward[0], left[0], true_up[0]], [forward[1], left[1], true_up[1]], [forward[2], left[2], true_up[2]]]
    trace = m[0][0] + m[1][1] + m[2][2]
    if trace > 0.0:
        s = math.sqrt(trace + 1.0) * 2.0
        return [0.25 * s, (m[2][1] - m[1][2]) / s, (m[0][2] - m[2][0]) / s, (m[1][0] - m[0][1]) / s]
    if m[0][0] > m[1][1] and m[0][0] > m[2][2]:
        s = math.sqrt(1.0 + m[0][0] - m[1][1] - m[2][2]) * 2.0
        return [(m[2][1] - m[1][2]) / s, 0.25 * s, (m[0][1] + m[1][0]) / s, (m[0][2] + m[2][0]) / s]
    if m[1][1] > m[2][2]:
        s = math.sqrt(1.0 + m[1][1] - m[0][0] - m[2][2]) * 2.0
        return [(m[0][2] - m[2][0]) / s, (m[0][1] + m[1][0]) / s, 0.25 * s, (m[1][2] + m[2][1]) / s]
    s = math.sqrt(1.0 + m[2][2] - m[0][0] - m[1][1]) * 2.0
    return [(m[1][0] - m[0][1]) / s, (m[0][2] + m[2][0]) / s, (m[1][2] + m[2][1]) / s, 0.25 * s]


def transform(position, rotation=(1.0, 0.0, 0.0, 0.0), scale=(1.0, 1.0, 1.0)):
    return {"position": list(position), "rotation": [round(c, 7) for c in rotation], "scale": list(scale)}


def script(path):
    return {"type": "lua_behavior", "fields": {"script": path}}


def node(identifier, name, parent, the_transform, components):
    return {
        "id": identifier,
        "name": name,
        "parent": parent,
        "active": True,
        "transform": the_transform,
        "components": components,
    }


def scene(camera):
    eye_material = {"type": "eye", "fields": dict(EYE, **LOOK)}
    shell_material = {
        "type": "eye_occlusion",
        "fields": {"strength": 0.55, "lid_extent": 0.3, "corner_extent": 0.001, "falloff": 2.0},
    }
    sphere = "sphere:64x128:position_uv_normal_tangent"
    nodes = [
        node(1, "eye_demo", None, transform([0.0, 0.0, 0.0]),
             [script("scripts/demo/sky.lua"), script("scripts/demo/quit_on_escape.lua")]),
        node(2, "eye", 1, transform([0.0, 0.0, 0.0], look_at(TARGET), [EYE_SCALE] * 3),
             [{"type": "mesh", "fields": {"mesh": sphere, "material": eye_material}},
              script("scripts/eye/gaze.lua")]),
        # The shell over the eye, fixed to the head: a sphere a little larger,
        # its poles the lids, its seam turned behind.
        node(3, "eye_occlusion", 1, transform([0.0, 0.0, 0.0], [0.0, 0.0, 0.0, 1.0], [EYE_SCALE * 1.03] * 3),
             [{"type": "mesh", "fields": {"mesh": sphere, "material": shell_material}}]),
        node(4, "gaze_target", 1, transform(TARGET), [script("scripts/eye/wander.lua")]),
        node(5, "key", 1, transform([0.12, 0.0, 0.05]),
             [{"type": "light", "fields": {"kind": "point", "color": [1.0, 0.95, 0.88], "intensity": 0.06,
                                            "cast_shadow": False, "range": 0.0, "constant_attenuation": 0.0,
                                            "linear_attenuation": 0.0, "quadratic_attenuation": 1.0}},
              script("scripts/eye/orbit.lua")]),
        node(6, "camera", None, transform(camera["position"], look_at([-c for c in camera["position"]])),
             [{"type": "camera", "fields": {"projection": "perspective", "field_of_view": camera["field_of_view"],
                                            "near_clip": 0.005, "far_clip": 50.0, "priority": 0, "main": False}}]),
    ]
    return {"format": "alphaengine.scene", "version": 3, "nodes": nodes}


def main():
    for name, camera in CAMERAS.items():
        path = ROOT / "content" / "scenes" / f"{name}.scene.json"
        path.write_text(json.dumps(scene(camera), indent=4) + "\n")
        print(f"wrote {path.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
