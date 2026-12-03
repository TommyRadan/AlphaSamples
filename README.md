# AlphaSamples

Sample games built on [AlphaEngine](https://github.com/TommyRadan/AlphaEngine): the engine's showcases, its native C++ sample, and a hello-world project to start a new game from. Each sample is an ordinary AlphaEngine game: it adds the engine as a git submodule and builds against it with its own CMake project, as any game does.

## Building

The engine is the git submodule `alpha/`. Clone with it, then build the showcases' runner with CMake (the engine's build dependencies apply: the Vulkan SDK, and on Linux the X11 development libraries):

```
git clone --recurse-submodules https://github.com/TommyRadan/AlphaSamples
cd AlphaSamples
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Debug
cmake --build build --target AlphaSamples
```

## Running

`./Binaries/AlphaSamples` runs the showcase; `./Binaries/AlphaSamples --project projects/<name>` runs any other project under `projects/`:

| Project | What it shows |
|---|---|
| `showcase` | shadows, physics and UI (the default) |
| `custom_material` | a material type a C++ game module defines, with shader assets from the content |
| `post_tint` | a post-processing pass a C++ game module adds |
| `native_sample` | gameplay in C++ through the public API: a behaviour, a component, a system and a physics query |
| `lua_sample` | a game written in Lua alone |
| `crate` | a scene file with a textured glTF model, the project the cooked build is checked on |
| `streaming` | texture streaming under a 2 MiB budget, once cooked (`alpha_cook`) |
| `lod` | levels of detail the cook builds, once cooked |
| `many_lights`, `phong`, `scene_graph`, `occlusion`, `fog`, `skybox`, `line`, `points`, `ui_clip`, `gltf`, `views`, `shadow_atlas`, `instanced`, `stress` | one rendering or scene feature each, as a scene and Lua scripts |

`cmake --install build --prefix <dir>` stages a folder with the runner, its cooked content and every project, which runs wherever it is moved; `cmake --build build --target package` zips it.

See `CLAUDE.md` for the layout, the checks (`scripts/check.sh`) and the conventions.
