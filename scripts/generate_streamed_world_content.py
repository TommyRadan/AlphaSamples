#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Writes the streamed world demo's content as one world to edit: its
objects in one split scene, scenes/streamed_world/objects.scene.json, an
object file each in scenes/streamed_world/objects.objects/ (a ground tile
and six blocks and trees for each 32 m square of 6 x 6, placed by a
generator seeded with the square's position, and a tower at the centre,
always loaded), and worlds/streamed_world.world.json, a world of version 2
naming them, on two grids: the ground and the blocks on "buildings", cells
of 32 m loading 40 m out, the trees on "props", cells of 16 m loading 24 m
out, its cells' HLODs drawn within 64 m and two coarser levels of them, of
2 x 2 and 4 x 4 cells, beyond, within 128 m and 512 m; and three data
layers, which the demo switches as it walks: "night",
a lamp in each square, unloaded as the world starts, and a quest's bridge
across the walk, whole on "bridge_intact" (activated) and broken in two on
"bridge_broken" (unloaded). The world's cells are written by the engine's
partition, which the demo's script runs on loose content as it starts
(world.partition) and the cook runs again; this writes none. Also the
startup scene, scenes/streamed_world.scene.json (the lights, the walker
with its streaming source and the camera following it).

  generate_streamed_world_content.py [content root]   (default: content/)

The same every time, so the files it writes match those in the repository.
Replaces what is there, the cell scenes of the world it wrote cell by cell
included; the meta files are left to the asset database.
"""

import hashlib
import json
import math
import os
import random
import shutil
import sys
from pathlib import Path

GRID = 6  # cells along x and along y
CELL = 32.0  # metres a square of the generator, and a cell of the "buildings" grid, spans along x and y
PROP_CELL = 16.0  # metres a cell of the "props" grid spans along x and y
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


def world_object(grid=None, always_loaded=False, layers=None):
    # A world_object component placing its node on @grid of the world, or in the always-loaded level, and in the
    # data layers @layers (comma-separated) when given.
    fields = {"always_loaded": True} if always_loaded else {"grid": grid}
    if layers:
        fields["data_layers"] = layers
    return {"type": "world_object", "fields": fields}


def lamp(gx, gy):
    # The night layer's lamp of one 32 m square: a glowing bulb with a point light, at a spot seeded by the square.
    rng = random.Random(gx * 7 + gy * 1009 + 17)
    px, py = gx * CELL + rng.uniform(6, CELL - 6), gy * CELL + rng.uniform(6, CELL - 6)
    return ("lamp_%d_%d" % (gx, gy),
            node(1, "lamp", (px, py, 3.0), [mesh(SPHERE, (1.0, 0.85, 0.5), 0.3),
                                            {"type": "light", "fields": {"kind": "point", "color": [1.0, 0.8, 0.5],
                                                                         "intensity": 4.0, "range": 12.0}},
                                            world_object("props", layers="night")], scale=(0.4, 0.4, 0.4)))


def bridge():
    # The quest's bridge across the walk at (144, 144), all in the buildings cell 4_4: whole on "bridge_intact",
    # broken in two halves on "bridge_broken".
    yaw = (0.9238795, 0.0, 0.0, 0.3826834)  # 45 degrees about z, across the walk
    intact = ("bridge_intact", node(1, "bridge_intact", (144.0, 144.0, 2.0),
                                    [mesh(BOX, (0.55, 0.42, 0.3)), world_object("buildings", layers="bridge_intact")],
                                    rotation=yaw, scale=(3.0, 14.0, 0.4)))
    broken = [("bridge_broken_%d" % side,
               node(1, "bridge_broken", (144.0 + 3.5 * side, 144.0 - 3.5 * side, 1.4),
                    [mesh(BOX, (0.4, 0.3, 0.22)), world_object("buildings", layers="bridge_broken")],
                    rotation=yaw, scale=(3.0, 5.0, 0.4)))
              for side in (-1, 1)]
    return [intact] + broken


def object_file(order, name, entry):
    # An object file of a split scene: one node, its own, named by a GUID made from its name.
    guid = hashlib.md5(("streamed_world/" + name).encode()).hexdigest()
    return guid, {"format": "alphaengine.scene.object", "version": 4, "guid": guid, "order": float(order),
                  "nodes": [entry]}


def square_objects(gx, gy):
    # The objects of one 32 m square: its ground tile and six blocks and trees, as (name, node) pairs, placed by a
    # generator seeded with the square's position.
    rng = random.Random(gx * 131 + gy * 7919)
    x0, y0 = gx * CELL, gy * CELL
    hue = (gx * 0.13 + gy * 0.07) % 1.0
    ground = (0.35 + 0.15 * math.sin(hue * 6.28), 0.45 + 0.1 * math.cos(hue * 6.28), 0.3)
    square = "%d_%d" % (gx, gy)
    objects = [("ground_" + square, node(1, "ground", (x0 + CELL / 2, y0 + CELL / 2, -0.25),
                                         [mesh(BOX, ground, 0.9), world_object("buildings")],
                                         scale=(CELL, CELL, 0.5)))]
    for index in range(6):
        px, py = x0 + rng.uniform(4, CELL - 4), y0 + rng.uniform(4, CELL - 4)
        if rng.random() < 0.5:
            size = rng.uniform(1.5, 4.0)
            height = rng.uniform(2.0, 9.0)
            color = (rng.uniform(0.4, 0.8), rng.uniform(0.35, 0.6), rng.uniform(0.3, 0.5))
            objects.append(("block_%s_%d" % (square, index),
                            node(1, "block", (px, py, height / 2), [mesh(BOX, color), world_object("buildings")],
                                 scale=(size, size, height))))
        else:
            radius = rng.uniform(1.0, 2.5)
            color = (rng.uniform(0.15, 0.35), rng.uniform(0.45, 0.75), rng.uniform(0.2, 0.4))
            objects.append(("tree_%s_%d" % (square, index),
                            node(1, "tree", (px, py, radius), [mesh(SPHERE, color), world_object("props")],
                                 scale=(radius, radius, radius))))
    return objects


def main():
    content = sys.argv[1] if len(sys.argv) > 1 else "content"
    # What the world written cell by cell, and an earlier run, left: the partition writes the cells itself.
    for old in [Path(content) / "scenes/streamed_world" / name for name in ("level.scene.json", "objects.objects")]:
        if old.is_dir():
            shutil.rmtree(old)
        elif old.exists():
            old.unlink()
    for old in (Path(content) / "scenes/streamed_world").glob("cell_*.scene.json*"):
        old.unlink()
    for old in [Path(content) / "scenes/streamed_world/level.scene.json.meta"]:
        if old.exists():
            old.unlink()

    objects = []
    for gy in range(GRID):
        for gx in range(GRID):
            objects.extend(square_objects(gx, gy))
    # The tower at the world's centre, seen from every cell, in the always-loaded level.
    middle = GRID * CELL / 2
    objects.append(("tower", node(1, "tower", (middle, middle, 20.0),
                                  [mesh(BOX, (0.8, 0.78, 0.72), 0.6), world_object(always_loaded=True)],
                                  scale=(4.0, 4.0, 40.0))))
    # The data layers' objects, after the rest, so the others keep their order.
    for gy in range(GRID):
        for gx in range(GRID):
            objects.append(lamp(gx, gy))
    objects.extend(bridge())
    write(content, "scenes/streamed_world/objects.scene.json",
          {"format": "alphaengine.scene", "version": 4, "layout": "split"})
    for order, (name, entry) in enumerate(objects):
        guid, document = object_file(order, name, entry)
        write(content, "scenes/streamed_world/objects.objects/%s.object.json" % guid, document)

    write(content, "worlds/streamed_world.world.json", {
        "format": "alphaengine.world", "version": 2,
        "objects": "scenes/streamed_world/objects.scene.json",
        "streaming": {"unload_margin": 8.0, "max_loaded_cells": 16, "budget_ms": 2.0,
                      "hlod_distance": 64.0, "max_loaded_hlods": 128, "hlod_levels": [128.0, 512.0]},
        "grids": [
            {"name": "buildings", "cell_size": CELL, "loading_range": 40.0, "max_loaded_cells": 16},
            {"name": "props", "cell_size": PROP_CELL, "loading_range": 24.0, "max_loaded_cells": 24},
        ],
        "data_layers": [
            {"name": "night", "initial_state": "unloaded"},
            {"name": "bridge_intact", "initial_state": "activated"},
            {"name": "bridge_broken", "initial_state": "unloaded"},
        ],
        "cells": [],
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
