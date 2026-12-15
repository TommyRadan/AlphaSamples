#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Writes the terrain world demo's content: a world edited as one, whose
ground is one 192 m terrain (terrain_world/ground.r16, 193 x 193 samples a
metre apart, 30 m high, and terrain_world/ground.splatmap.png, a meadow,
woods and a dirt road across it) with a heightfield collider and a foliage
layer of its own (foliage/terrain_world.foliage.json: grass on the meadow,
bushes and trees, which collide, in the woods), placed on a grid of 64 m
cells, so the world's partition cuts it into 3 x 3 tiles, each streaming
with its cell with its own heights, collider and plants; and the navigation
mesh's object, always loaded, which builds the mesh over the tiles as they
load. Its objects are in one split scene,
scenes/terrain_world/objects.scene.json, an object file each in
scenes/terrain_world/objects.objects/, and the world is
worlds/terrain_world.world.json. The world's cells are written by the
engine's partition, which the demo's script runs on loose content as it
starts (world.partition) and the cook runs again; this writes none. Also
the startup scene, scenes/terrain_world.scene.json (the sky and lights, the
walker with its streaming source and the camera following it, and the
courier, a navigation agent with a streaming source of its own).

  generate_terrain_world_content.py [content root]   (default: content/)

The same every time, so the files it writes match those in the repository.
The heights are a function of the position (height, below), which the
demo's script evaluates too, to check the ground it finds. The meta files
are left to the asset database.
"""

import hashlib
import json
import math
import os
import shutil
import struct
import sys
import zlib
from pathlib import Path

SIZE = 192  # metres the terrain spans along x and y, its south-west corner at the origin
CELL = 64  # metres a cell of the world's grid spans: 3 x 3 cells
RESOLUTION = SIZE + 1  # heightmap samples along each side, a metre apart
SPLAT = SIZE  # splat map pixels along each side, a metre each
HEIGHT_SCALE = 30.0  # metres a sample of 65535 stands for
ROAD_Y = 100.0  # the dirt road runs along y = ROAD_Y, from ROAD_FROM to ROAD_TO
ROAD_FROM = 24.0
ROAD_TO = 168.0
SPHERE = "sphere:16x32:position_uv_normal_tangent"
BOX = "box:1x1x1:1x1x1:position_uv_normal_tangent"


def height(x, y):
    # The ground's height at (x, y), from 0 to 1 of HEIGHT_SCALE: rolling hills. The demo's script holds the same.
    return (0.45 + 0.18 * math.sin(x * 0.045 + 0.4) * math.cos(y * 0.038)
            + 0.08 * math.sin((x + y) * 0.06) + 0.04 * math.cos(x * 0.11 - y * 0.09))


def smoothstep(edge0, edge1, value):
    t = min(1.0, max(0.0, (value - edge0) / (edge1 - edge0)))
    return t * t * (3.0 - 2.0 * t)


def splat(x, y):
    # The layers' weights at (x, y), 0 to 255 each: meadow (0), woods (1) and the road (2).
    woods = smoothstep(0.5, 0.7, 0.5 + 0.5 * math.sin(x * 0.05 + 1.0) * math.sin(y * 0.043 + 0.3))
    road = 0.0
    if ROAD_FROM - 4.0 <= x <= ROAD_TO + 4.0:
        road = 1.0 - smoothstep(2.0, 3.5, abs(y - ROAD_Y))
    meadow = (1.0 - woods) * (1.0 - road)
    woods = woods * (1.0 - road)
    return tuple(int(round(255 * weight)) for weight in (meadow, woods, road, 0.0))


def png_rgba(width, height_px, pixel):
    # A PNG of width x height_px RGBA pixels, pixel(column, row) each, row 0 at the top.
    rows = b"".join(b"\x00" + b"".join(bytes(pixel(x, y)) for x in range(width)) for y in range(height_px))

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height_px, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b""))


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


def write_json(content, path, document):
    full = Path(content) / path
    os.makedirs(full.parent, exist_ok=True)
    with open(full, "w", newline="\n") as out:
        json.dump(document, out, indent=4)
        out.write("\n")


def write_bytes(content, path, data):
    full = Path(content) / path
    os.makedirs(full.parent, exist_ok=True)
    with open(full, "wb") as out:
        out.write(data)


def object_file(order, name, entry):
    # An object file of a split scene: one node, its own, named by a GUID made from its name.
    guid = hashlib.md5(("terrain_world/" + name).encode()).hexdigest()
    return guid, {"format": "alphaengine.scene.object", "version": 4, "guid": guid, "order": float(order),
                  "nodes": [entry]}


def foliage_layer():
    # The forest demo's plants: grass on the meadow, bushes and trees, which collide on layer 1, in the woods.
    return {
        "format": "alphaengine.foliage_layer", "version": 1, "cell_size": 32, "collision_layer": 1,
        "types": [
            {"name": "grass",
             "levels": [{"mesh": "gltf:models/forest/grass.gltf#mesh0/prim0"},
                        {"mesh": "gltf:models/forest/grass.gltf#mesh1/prim0", "distance": 25}],
             "cull_distance": 50, "albedo": "textures/forest/grass.png", "roughness": 0.85, "alpha_cutoff": 0.4,
             "height": 0.6, "flutter": 0.03, "casts_shadow": False, "tint_variation": 0.2,
             "scatter": {"density": 1.5, "scale": [0.7, 1.3], "max_slope": 35, "layer": 0, "seed": 11}},
            {"name": "bush",
             "levels": [{"mesh": "gltf:models/forest/bush.gltf#mesh0/prim0"}],
             "cull_distance": 90, "albedo": "textures/forest/bush.png", "roughness": 0.8, "alpha_cutoff": 0.45,
             "height": 1.2, "flutter": 0.04, "casts_shadow": False, "tint_variation": 0.15,
             "scatter": {"density": 0.12, "scale": [0.7, 1.4], "max_slope": 30, "layer": 1, "seed": 12}},
            {"name": "tree",
             "levels": [{"mesh": "gltf:models/forest/tree.gltf#mesh0/prim0"},
                        {"mesh": "gltf:models/forest/tree.gltf#mesh1/prim0", "distance": 40},
                        {"mesh": "gltf:models/forest/tree.gltf#mesh2/prim0", "distance": 120, "billboard": True}],
             "cull_distance": 400, "hysteresis": 0.05, "albedo": "textures/forest/tree.png", "roughness": 0.8,
             "alpha_cutoff": 0.5, "height": 7.5, "flutter": 0.05, "casts_shadow": True, "tint_variation": 0.1,
             "scatter": {"density": 0.02, "scale": [0.8, 1.3], "max_slope": 25, "layer": 1, "sink": 0.1, "seed": 13},
             "collision": {"radius": 0.35, "height": 7.0}},
        ],
    }


def main():
    content = sys.argv[1] if len(sys.argv) > 1 else "content"
    # What an earlier run left: the partition writes the cells itself.
    objects_dir = Path(content) / "scenes/terrain_world/objects.objects"
    if objects_dir.is_dir():
        shutil.rmtree(objects_dir)

    # The heights, row-major, the first row along the terrain's +y edge and the first column along its -x edge.
    samples = []
    for row in range(RESOLUTION):
        for column in range(RESOLUTION):
            value = height(float(column), float(SIZE - row))
            samples.append(int(round(min(1.0, max(0.0, value)) * 65535)))
    write_bytes(content, "terrain_world/ground.r16", struct.pack("<%dH" % len(samples), *samples))
    # The splat map, seen from above with north up, a pixel a metre.
    write_bytes(content, "terrain_world/ground.splatmap.png",
                png_rgba(SPLAT, SPLAT, lambda px, py: splat(px + 0.5, SIZE - (py + 0.5))))
    write_json(content, "foliage/terrain_world.foliage.json", foliage_layer())

    ground = node(1, "ground", (SIZE / 2, SIZE / 2, 0.0), [
        {"type": "world_object", "fields": {"grid": "ground"}},
        {"type": "terrain", "fields": {"heightmap": "terrain_world/ground.r16",
                                       "splat_map": "terrain_world/ground.splatmap.png",
                                       "size": float(SIZE), "height_scale": HEIGHT_SCALE,
                                       "layer0_color": [0.3, 0.45, 0.16, 1.0],
                                       "layer1_color": [0.22, 0.19, 0.12, 1.0],
                                       "layer2_color": [0.45, 0.36, 0.24, 1.0],
                                       "layer3_color": [0.4, 0.4, 0.4, 1.0]}},
        {"type": "collider", "fields": {"shape": "heightfield"}},
        {"type": "foliage", "fields": {"layer": "foliage/terrain_world.foliage.json",
                                       "wind_direction": [0.8, 0.6], "wind_strength": 0.15,
                                       "wind_frequency": 0.35}}])
    navigation = node(1, "navigation", (SIZE / 2, SIZE / 2, 0.0), [
        {"type": "world_object", "fields": {"always_loaded": True}},
        {"type": "navmesh", "fields": {"agent_radius": 0.4, "agent_height": 1.8}}])
    write_json(content, "scenes/terrain_world/objects.scene.json",
               {"format": "alphaengine.scene", "version": 4, "layout": "split"})
    for order, (name, entry) in enumerate([("ground", ground), ("navigation", navigation)]):
        guid, document = object_file(order, name, entry)
        write_json(content, "scenes/terrain_world/objects.objects/%s.object.json" % guid, document)

    write_json(content, "worlds/terrain_world.world.json", {
        "format": "alphaengine.world", "version": 2,
        "objects": "scenes/terrain_world/objects.scene.json",
        "streaming": {"unload_margin": 8.0, "max_loaded_cells": 9, "budget_ms": 2.0,
                      "hlod_distance": 400.0, "max_loaded_hlods": 9},
        "grids": [{"name": "ground", "cell_size": float(CELL), "loading_range": 40.0, "max_loaded_cells": 9}],
        "cells": [],
    })

    # The startup scene: the sky and lights, the walker with the camera following it, and the courier on the road.
    pitch = math.atan2(26.0, 34.0)
    write_json(content, "scenes/terrain_world.scene.json", {"format": "alphaengine.scene", "version": 3, "nodes": [
        node(1, "terrain_world_demo", (0, 0, 0), [
            {"type": "lua_behavior", "fields": {"script": "scripts/demo/terrain_world.lua"}},
            {"type": "lua_behavior", "fields": {"script": "scripts/demo/sky.lua"}},
            {"type": "lua_behavior", "fields": {"script": "scripts/demo/quit_on_escape.lua"}}]),
        node(2, "ambient", (0, 0, 0), [{"type": "light", "fields": {"kind": "ambient", "color": [0.85, 0.9, 1.0],
                                                                     "intensity": 0.3}}]),
        node(3, "sun", (0, 0, 0), [{"type": "light", "fields": {"kind": "directional", "color": [1.0, 0.96, 0.88],
                                                                 "intensity": 3.0, "cast_shadow": True}}],
             rotation=(0.9504174, 0.04754295, 0.2468707, -0.18303366)),
        node(4, "walker", (75.3, 52.7, 20.0), [mesh(SPHERE, (0.2, 0.5, 0.9), 0.7),
                                               {"type": "streaming_source", "fields": {"radius": 40.0}}],
             scale=(0.8, 0.8, 0.8)),
        node(5, "camera", (-34.0, 0.0, 26.0), [{"type": "camera", "fields": {
            "projection": "perspective", "field_of_view": 1.2217305, "near_clip": 0.1, "far_clip": 1000.0,
            "main": True}}], parent=4, rotation=(round(math.cos(pitch / 2), 7), 0.0, round(math.sin(pitch / 2), 7),
                                                 0.0), scale=(1.25, 1.25, 1.25)),
        node(6, "courier", (ROAD_FROM + 16.0, ROAD_Y, height(ROAD_FROM + 16.0, ROAD_Y) * HEIGHT_SCALE), [
            {"type": "nav_agent", "fields": {"radius": 0.4, "height": 1.8, "max_speed": 10.0,
                                             "max_acceleration": 20.0}},
            {"type": "streaming_source", "fields": {"radius": 40.0}}]),
        node(7, "courier_body", (0.0, 0.0, 0.9), [mesh(BOX, (0.9, 0.35, 0.15), 0.6)], parent=6,
             scale=(0.8, 0.8, 1.8)),
    ]})


if __name__ == "__main__":
    main()
