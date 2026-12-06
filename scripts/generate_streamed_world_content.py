#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Writes the streamed world demo's content: a world of 6 x 6 cells, 32 m
each, as worlds/streamed_world.world.json, each cell a scene of its own,
scenes/streamed_world/cell_<x>_<y>.scene.json (a ground tile and six
blocks and trees, placed by a generator seeded with the cell's position),
the world's persistent level, scenes/streamed_world/level.scene.json (a
tower at its centre), and the startup scene, scenes/streamed_world.scene.json
(the lights, the walker with its streaming source and the camera following
it).

  generate_streamed_world_content.py [content root]   (default: content/)

The same every time, so the files it writes match those in the repository.
Replaces what is there; the meta files are left to the asset database.
"""

import json
import math
import os
import random
import sys
from pathlib import Path

GRID = 6  # cells along x and along y
CELL = 32.0  # metres a cell's box spans along x and y
BOX = "box:1x1x1:1x1x1:position_uv_normal_tangent"
SPHERE = "sphere:16x32:position_uv_normal_tangent"


def node(id, name, position, components=(), parent=None, rotation=(1.0, 0.0, 0.0, 0.0), scale=(1.0, 1.0, 1.0)):
    # A node entry of a scene file, with the components given.
    entry = {"id": id, "name": name, "parent": parent, "active": True,
             "transform": {"position": list(position), "rotation": list(rotation), "scale": list(scale)}}
    if components:
        entry["components"] = list(components)
    return entry


def mesh(key, color, roughness=0.8):
    # A mesh component drawing the procedural shape @key in a standard material of linear @color.
    return {"type": "mesh", "fields": {"mesh": key, "material": {"type": "standard", "fields": {
        "base_color": [round(c, 3) for c in color] + [1.0], "metalness": 0.0, "roughness": roughness}}}}


def scene(nodes):
    return {"format": "alphaengine.scene", "version": 3, "nodes": nodes}


def write(content, path, document):
    full = Path(content) / path
    os.makedirs(full.parent, exist_ok=True)
    with open(full, "w", newline="\n") as out:
        json.dump(document, out, indent=4)
        out.write("\n")


def cell_scene(gx, gy):
    # Cell (gx, gy): a ground tile and six blocks and trees, placed by a generator seeded with the cell's position.
    rng = random.Random(gx * 131 + gy * 7919)
    x0, y0 = gx * CELL, gy * CELL
    hue = (gx * 0.13 + gy * 0.07) % 1.0
    ground = (0.35 + 0.15 * math.sin(hue * 6.28), 0.45 + 0.1 * math.cos(hue * 6.28), 0.3)
    nodes = [node(1, "ground", (x0 + CELL / 2, y0 + CELL / 2, -0.25), [mesh(BOX, ground, 0.9)],
                  scale=(CELL, CELL, 0.5))]
    for index in range(6):
        px, py = x0 + rng.uniform(4, CELL - 4), y0 + rng.uniform(4, CELL - 4)
        if rng.random() < 0.5:
            size = rng.uniform(1.5, 4.0)
            height = rng.uniform(2.0, 9.0)
            color = (rng.uniform(0.4, 0.8), rng.uniform(0.35, 0.6), rng.uniform(0.3, 0.5))
            nodes.append(node(2 + index, "block", (px, py, height / 2), [mesh(BOX, color)],
                              scale=(size, size, height)))
        else:
            radius = rng.uniform(1.0, 2.5)
            color = (rng.uniform(0.15, 0.35), rng.uniform(0.45, 0.75), rng.uniform(0.2, 0.4))
            nodes.append(node(2 + index, "tree", (px, py, radius), [mesh(SPHERE, color)],
                              scale=(radius, radius, radius)))
    return scene(nodes)


def main():
    content = sys.argv[1] if len(sys.argv) > 1 else "content"
    cells = []
    for gy in range(GRID):
        for gx in range(GRID):
            name = "%d_%d" % (gx, gy)
            path = "scenes/streamed_world/cell_%s.scene.json" % name
            write(content, path, cell_scene(gx, gy))
            x0, y0 = gx * CELL, gy * CELL
            cells.append({"name": name, "scene": path,
                          "bounds": {"min": [x0, y0, -0.5], "max": [x0 + CELL, y0 + CELL, 10.0]}})

    # The persistent level: a tower at the world's centre, seen from every cell.
    middle = GRID * CELL / 2
    write(content, "scenes/streamed_world/level.scene.json", scene([
        node(1, "tower", (middle, middle, 20.0), [mesh(BOX, (0.8, 0.78, 0.72), 0.6)], scale=(4.0, 4.0, 40.0)),
    ]))

    write(content, "worlds/streamed_world.world.json", {
        "format": "alphaengine.world", "version": 1,
        "persistent_level": "scenes/streamed_world/level.scene.json",
        "cell_size": CELL,
        "streaming": {"unload_margin": 8.0, "max_loaded_cells": 16, "budget_ms": 2.0,
                      "hlod_distance": 160.0, "max_loaded_hlods": 36},
        "cells": cells,
    })

    # The startup scene: the lights, the walker that streams the world around it, and the camera following it.
    write(content, "scenes/streamed_world.scene.json", scene([
        node(1, "streamed_world_demo", (0, 0, 0), [
            {"type": "lua_behavior", "fields": {"script": "scripts/demo/streamed_world.lua"}},
            {"type": "lua_behavior", "fields": {"script": "scripts/demo/quit_on_escape.lua"}}]),
        node(2, "ambient", (0, 0, 0), [{"type": "light", "fields": {"kind": "ambient", "color": [1.0, 1.0, 1.0],
                                                                     "intensity": 0.3}}]),
        node(3, "sun", (0, 0, 0), [{"type": "light", "fields": {"kind": "directional", "color": [1.0, 0.97, 0.9],
                                                                 "intensity": 1.0, "cast_shadow": True}}],
             rotation=(0.9504174, 0.04754295, 0.2468707, -0.18303366)),
        node(4, "walker", (16.0, 16.0, 1.0), [mesh(SPHERE, (0.2, 0.5, 0.9), 0.7),
                                              {"type": "streaming_source", "fields": {"radius": 40.0}}],
             scale=(0.8, 0.8, 0.8)),
        node(5, "camera", (-30.0, 0.0, 22.0), [{"type": "camera", "fields": {
            "projection": "perspective", "field_of_view": 1.2217305, "near_clip": 0.1, "far_clip": 1000.0,
            "main": True}}], parent=4, rotation=(0.9455186, 0.0, 0.32556815, 0.0), scale=(1.25, 1.25, 1.25)),
    ]))


if __name__ == "__main__":
    main()
