#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Checks that the eye sample draws its pupil where the refraction predicts.

Given a capture of the eye or eye_side project taken while the gaze target
rests (scripts/eye/wander.lua; any frame before two seconds), it works out
where the pupil's centre appears, as the engine's CPU twin of the eye
shader's refraction does (rendering_engine::eye_apparent_iris_point,
mirrored here line for line): the point of the cornea whose view ray, bent
into the cornea, meets the iris plane on the eye's axis. It projects that
point through the scene's camera and finds the pupil in the capture: the
centroid of the dark pixels inside the iris's projected disc. It fails
when the two lie more than --tolerance pixels apart, and prints where the
pupil would be drawn without the refraction too, which lies further off.

The scene's constants are scripts/generate_eye_content.py's.

Usage: scripts/check_eye_pupil.py <capture.png> --scene eye|eye_side [--tolerance <px>]
"""

import argparse
import math
import struct
import sys
import zlib
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import generate_eye_content as content  # noqa: E402


def read_png(path):
    """The width, height and rows of 8-bit RGB or RGBA pixels of a non-interlaced PNG."""
    data = Path(path).read_bytes()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"{path} is not a PNG")
    offset, chunks, header = 8, [], None
    while offset < len(data):
        length, kind = struct.unpack(">I4s", data[offset:offset + 8])
        body = data[offset + 8:offset + 8 + length]
        if kind == b"IHDR":
            header = struct.unpack(">IIBBBBB", body)
        elif kind == b"IDAT":
            chunks.append(body)
        offset += 12 + length
    width, height, depth, color, _, _, interlace = header
    if depth != 8 or color not in (2, 6) or interlace:
        raise ValueError(f"{path}: only 8-bit RGB or RGBA without interlacing is read")
    channels = 3 if color == 2 else 4
    raw = zlib.decompress(b"".join(chunks))
    stride = width * channels
    rows, previous, at = [], bytearray(stride), 0
    for _ in range(height):
        kind, line = raw[at], bytearray(raw[at + 1:at + 1 + stride])
        at += 1 + stride
        for i in range(stride):
            left = line[i - channels] if i >= channels else 0
            up = previous[i]
            corner = previous[i - channels] if i >= channels else 0
            if kind == 1:
                line[i] = (line[i] + left) & 0xFF
            elif kind == 2:
                line[i] = (line[i] + up) & 0xFF
            elif kind == 3:
                line[i] = (line[i] + (left + up) // 2) & 0xFF
            elif kind == 4:
                p = left + up - corner
                pa, pb, pc = abs(p - left), abs(p - up), abs(p - corner)
                line[i] = (line[i] + (left if pa <= pb and pa <= pc else up if pb <= pc else corner)) & 0xFF
        rows.append([tuple(line[x * channels:x * channels + 3]) for x in range(width)])
        previous = line
    return width, height, rows


def sub(a, b):
    return [a[0] - b[0], a[1] - b[1], a[2] - b[2]]


def add(a, b):
    return [a[0] + b[0], a[1] + b[1], a[2] + b[2]]


def scale(a, s):
    return [a[0] * s, a[1] * s, a[2] * s]


def dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def normalize(a):
    return scale(a, 1.0 / math.sqrt(dot(a, a)))


def rotation_matrix(q):
    w, x, y, z = q
    return [[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
            [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
            [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]]


def apply(m, v):
    return [dot(m[0], v), dot(m[1], v), dot(m[2], v)]


def apply_transposed(m, v):
    return [m[0][0] * v[0] + m[1][0] * v[1] + m[2][0] * v[2],
            m[0][1] * v[0] + m[1][1] * v[1] + m[2][1] * v[2],
            m[0][2] * v[0] + m[1][2] * v[1] + m[2][2] * v[2]]


# The CPU twin of the eye shader's refraction, as
# rendering_engine::eye_refracted_iris_point and eye_apparent_iris_point
# work it out: the eye looks along its +X.
def refracted_iris_point(eye, surface, view):
    plane = eye["eyeball_radius"] - eye["iris_depth"]
    n = normalize(surface)
    incoming = normalize(sub(surface, view))
    cos_incidence = -dot(n, incoming)
    if cos_incidence <= 0.0:
        return None
    eta = 1.0 / eye["ior"]
    k = 1.0 - eta * eta * (1.0 - cos_incidence * cos_incidence)
    bent = add(scale(incoming, eta), scale(n, eta * cos_incidence - math.sqrt(max(k, 0.0))))
    if bent[0] >= 0.0 or surface[0] < plane:
        return None
    return add(surface, scale(bent, (plane - surface[0]) / bent[0]))


def front_point(radius, y, z):
    return [math.sqrt(max(radius * radius - y * y - z * z, 0.0)), y, z]


def surface_point(eye, origin, direction):
    d = normalize(direction)
    b = dot(origin, d)
    c = dot(origin, origin) - eye["eyeball_radius"] ** 2
    if b * b - c < 0.0:
        return None
    t = -b - math.sqrt(b * b - c)
    return add(origin, scale(d, t if t >= 0.0 else -b + math.sqrt(b * b - c)))


def apparent_iris_point(eye, iris_y, iris_z, view):
    radius = eye["eyeball_radius"]
    target = [radius - eye["iris_depth"], iris_y, iris_z]
    start = surface_point(eye, view, sub(target, view))

    def miss(y, z):
        hit = refracted_iris_point(eye, front_point(radius, y, z), view)
        return None if hit is None else (hit[1] - target[1], hit[2] - target[2])

    y, z = start[1], start[2]
    step, tolerance = radius * 1e-3, radius * 1e-5
    for _ in range(32):
        f = miss(y, z)
        if f is None:
            return None
        if abs(f[0]) < tolerance and abs(f[1]) < tolerance:
            return front_point(radius, y, z)
        fy, fz = miss(y + step, z), miss(y, z + step)
        a, c = (fy[0] - f[0]) / step, (fy[1] - f[1]) / step
        b, d = (fz[0] - f[0]) / step, (fz[1] - f[1]) / step
        determinant = a * d - b * c
        y -= (d * f[0] - b * f[1]) / determinant
        z -= (a * f[1] - c * f[0]) / determinant
    return None


def project(point, camera, width, height):
    """The pixel the world point lands on, for a camera looking along its +X with +Z up."""
    position = camera["position"]
    m = rotation_matrix(content.look_at([-c for c in position]))
    forward, left, up = [m[i][0] for i in range(3)], [m[i][1] for i in range(3)], [m[i][2] for i in range(3)]
    d = sub(point, position)
    depth = dot(d, forward)
    half = math.tan(camera["field_of_view"] / 2.0)
    x = -dot(d, left) / (depth * half * width / height)
    y = dot(d, up) / (depth * half)
    return ((x + 1.0) * 0.5 * width, (1.0 - y) * 0.5 * height)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("capture")
    parser.add_argument("--scene", choices=sorted(content.CAMERAS), required=True)
    parser.add_argument("--tolerance", type=float, default=3.0)
    arguments = parser.parse_args()

    camera = content.CAMERAS[arguments.scene]
    eye = content.EYE
    s = content.EYE_SCALE
    rotation = rotation_matrix(content.look_at(content.TARGET))
    to_world = lambda local: apply(rotation, scale(local, s))  # noqa: E731
    view = scale(apply_transposed(rotation, camera["position"]), 1.0 / s)

    width, height, rows = read_png(arguments.capture)
    apparent = apparent_iris_point(eye, 0.0, 0.0, view)
    if apparent is None:
        print("check_eye_pupil.py: the pupil is hidden from this view")
        return 1
    predicted = project(to_world(apparent), camera, width, height)
    straight = surface_point(eye, view, sub([eye["eyeball_radius"] - eye["iris_depth"], 0.0, 0.0], view))
    unrefracted = project(to_world(straight), camera, width, height)

    # The iris's projected radius, from the limbus's point toward the view.
    limbus = project(to_world(front_point(eye["eyeball_radius"], eye["iris_radius"], 0.0)), camera, width, height)
    centre = project(to_world([math.sqrt(eye["eyeball_radius"] ** 2 - eye["iris_radius"] ** 2), 0.0, 0.0]),
                     camera, width, height)
    reach = max(math.dist(limbus, centre), 4.0)

    # The pupil: the darkest pixels near the iris's centre, under a
    # threshold between the darkest and the median there.
    window = []
    for y in range(max(int(centre[1] - reach), 0), min(int(centre[1] + reach) + 1, height)):
        for x in range(max(int(centre[0] - reach), 0), min(int(centre[0] + reach) + 1, width)):
            if math.dist((x + 0.5, y + 0.5), centre) <= reach:
                r, g, b = rows[y][x]
                window.append((0.2126 * r + 0.7152 * g + 0.0722 * b, x + 0.5, y + 0.5))
    lumas = sorted(w[0] for w in window)
    threshold = lumas[0] + 0.35 * (lumas[len(lumas) // 2] - lumas[0])
    dark = [w for w in window if w[0] <= threshold]
    measured = (sum(w[1] for w in dark) / len(dark), sum(w[2] for w in dark) / len(dark))

    error = math.dist(measured, predicted)
    print(f"{arguments.scene}: the pupil at ({measured[0]:.1f}, {measured[1]:.1f}) of {width}x{height}, "
          f"predicted at ({predicted[0]:.1f}, {predicted[1]:.1f}), {error:.2f} px off "
          f"(without the refraction it would be at ({unrefracted[0]:.1f}, {unrefracted[1]:.1f}), "
          f"{math.dist(measured, unrefracted):.2f} px off; {len(dark)} pupil pixels)")
    if error > arguments.tolerance:
        print(f"check_eye_pupil.py: FAILED, more than {arguments.tolerance} px off")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
