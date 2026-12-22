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

On Windows, the engine's scripts set up the machine (the build tools, CMake and the Vulkan SDK) and build the samples with the Visual Studio generator, from the repository's root:

```
.\alpha\scripts\setup-windows.ps1
.\alpha\scripts\build.ps1 -Configuration Debug
.\Binaries\Debug\AlphaSamples.exe
```

To build against an installed engine package instead of the submodule (`cmake --install <engine build> --component sdk --prefix <package>`), configure with `-DALPHASAMPLES_FIND_PACKAGE=ON -DCMAKE_PREFIX_PATH=<package>`.

## Running

`./Binaries/AlphaSamples` runs the showcase; `./Binaries/AlphaSamples --project projects/<name>` runs any other project under `projects/`:

| Project | What it shows |
|---|---|
| `showcase` | shadows, ambient occlusion, physics and UI (the default) |
| `custom_material` | a material type a C++ game module defines, with shader assets from the content |
| `post_tint` | a post-processing pass a C++ game module adds |
| `native_sample` | gameplay in C++ through the public API: a behaviour, a component, a system and a physics query |
| `save_game` | save games: a level saved mid-way to a slot, loaded back with its objects' positions and its scripts' state, and a save of an older version of the game loaded and migrated |
| `plugin` | a plugin (`plugins/banner/`) that a game adds with one line, `PLUGINS banner` in its `alpha_add_game()`: its game module, its settings section and its content |
| `physics_materials` | physics materials (ice and rubber), a collision layer matrix that keeps a trigger from debris, and shape casts from Lua |
| `joints` | a door on a limited hinge with a closing motor, a chain of distance joints and a motorised platform on a slider |
| `ragdoll` | ragdolls on the skinned robot: one knocked down by a ball goes limp, falls and gets up again, blending back to its animation, beside a powered one that staggers and steadies |
| `destruction` | pre-fractured walls broken by balls: each breaks into the pieces the cook cut it into, which fly on, settle and are taken back by the debris pool once their time is up, the wall made whole for the next round |
| `vehicle` | a car on wheels, suspension, an engine and a gearbox, driven round a course by Lua: accelerating, turning, crossing bumps and braking to a stop |
| `soft_bodies` | soft bodies: a flag flying in a gusting wind, a curtain on a rail that balls are thrown into, a squashy ball held round by its pressure, and the walking robot in a cape skinned to its spine |
| `reflections` | a local reflection probe: a closed room whose mirror floor and metal spheres reflect its own walls instead of the sky |
| `transparency` | glass blended order-independently: crossed panes and bubbles through each other, with no surface popping in front of another as they turn, casting coloured shadows, and a frosted pane casting a dithered one |
| `depth_of_field` | a camera's depth of field: a long lens at a wide aperture whose focus pulls between a near and a far subject, blurring the other and showing its hexagonal aperture in the blur of distant lamps |
| `water` | an ocean of Gerstner waves and a lake on an island, seen through with refraction and foaming at their shores, with crates floating on both at the depth their weight calls for, checked from Lua |
| `material_graphs` | material graphs named by a scene file and made from Lua, with no native code: an alpha-tested one cut out by its opacity, in the image and in its shadows |
| `lua_sample` | a game written in Lua alone |
| `animation_graph` | a skinned robot walking, jogging, running, jumping, landing into a run and turning on the spot through an animation graph driven by input, its root motion moving it as fast as its feet push, its feet planted on stairs and a ramp, its head following a target and its footsteps, events of its clips, sounding as each foot lands |
| `crowd` | a crowd of those robots strolling near and far from the camera and behind it, the animation update level of detail advancing the far and unseen ones less often, with the saving measured |
| `motion_matching` | the robot steered round a course by a velocity alone, its graph picking frame after frame of one long clip of walks, runs, starts, stops and turns by motion matching, its feet kept planted |
| `warping` | the robot's one walk clip warped to walk slower, faster and crabbing sideways, its strides scaled and its hips turned with its upper body facing ahead, its feet planted |
| `distance_matching` | the robot walking along a row of marks and stopping on each, its stop clip played by the distance left to the mark |
| `rig_graphs` | the robot pointing at an orb that circles it and following it with its head, through a rig graph of procedural motion run over its idle |
| `spring_bones` | the robot with a tail and antennae of spring bones, swinging out behind each quarter turn it makes and settling back |
| `retargeting` | the robot's clips played on a taller character of other proportions and other joints through the humanoid rig both map, the two walking side by side, its feet planted however long its legs |
| `third_person` | a character controller walking a course of stairs, slopes and moving platforms behind a following camera |
| `crate` | a scene file with a textured glTF model, the project the cooked build is checked on |
| `streaming` | texture streaming under a 2 MiB budget, once cooked (`alpha_cook`) |
| `lod` | levels of detail the cook builds, once cooked |
| `soundtrack` | music streamed while levels load, cooked to Opus in an archive |
| `mixer` | mixer buses: music ducking under dialogue, and a low-pass and a reverb on the music bus animated from Lua |
| `environmental_audio` | reverb zones blended from a hall into a cave and on into a tunnel, a recorded room played by convolution reverb, and a radio muffled behind a wall |
| `hrtf` | binaural sound for headphones: a speaker placed in front of a listener, beside, behind and above it, each heard from where it is through the mixer's head model |
| `surround` | surround sound on 5.1 speakers (or stereo, headphones, quad or 7.1): a sound orbiting a listener, placed over the speakers, under an ambisonic forest bed decoded to them |
| `streamed_world` | a world edited as one, partitioned into 121 cells on two grids and streamed around a walker, with simplified meshes (HLODs) in the distance once cooked, for each cell and for squares of 2 x 2 and 4 x 4 of them |
| `terrain_world` | one terrain and its plants cut into 3 x 3 tiles that stream with their cells, a walker crossing every seam on solid ground and a courier walking a road across them over a navigation mesh built as they load |
| `open_world` | 16 by 16 km streamed around a car, a walker and agents: terrain with woods, a lake and a coast, roads and villages built from prefabs, a day and a night layer and simplified meshes to the horizon; its content is generated (see below) |
| `localization` | text from string tables in English, German, Japanese and Arabic, switched at run time, with fallback fonts and Arabic shaped right to left |
| `gameplay_framework` | a game mode, a player controller switching between two characters and the camera manager blending between two cameras, driven and checked from Lua |
| `particles` | GPU particles: a campfire of flames, smoke and sparks, about a hundred thousand particles, with bursts played from Lua |
| `lens_effects` | a camera's lens and film effects: a lens flare from a bright lamp swinging across the view, chromatic aberration, a vignette, film grain and sharpening, shown together, one at a time and not at all |
| `many_lights`, `phong`, `scene_graph`, `occlusion`, `fog`, `skybox`, `line`, `points`, `ui_clip`, `gltf`, `views`, `shadow_atlas`, `virtual_shadows`, `cornell_box`, `area_lights`, `subsurface`, `variable_rate_shading`, `eye`, `eye_side`, `decals`, `time_of_day`, `instanced`, `stress` | one rendering or scene feature each, as a scene and Lua scripts |
| `volumes` | sparse volumes: a NanoVDB cloud lit by the sun and shadowing itself, and a ball of smoke glowing along a blackbody curve by its temperature, and a column of fire and smoke simulated on the GPU, marched by the volumetric fog pass |
| `hair` | strand hair: a head of hair simulated on the GPU turning on its neck, lit through a hair shading model and shadowed through a deep opacity map, and a ball of fur drawn as cards past a distance |

The `open_world` project's content is too large to commit, so it is generated from a seed and cooked before it runs. The cook takes about four minutes with a Release build's `alpha_cook` and, by an estimate, half an hour with a Debug build's:

```sh
python3 scripts/open_world.py generate
python3 scripts/open_world.py cook --cook Binaries/alpha_cook
./Binaries/AlphaSamples --project build/open_world/cooked
```

`cmake --install build --component AlphaSamples --prefix <dir>` stages a folder with the runner, its cooked content and every project, which runs wherever it is moved; `cmake --build build --target package` zips it.

## Starting a new game

`hello_world/` is the smallest complete game: a project (`project.json`) whose startup scene (`content/scenes/main.scene.json`) runs a Lua script (`content/scripts/hello.lua`) and a game mode (`content/scripts/rules.lua`) that spawns the player's character (`content/prefabs/character.prefab.json`) at the scene's spawn point, and a game module in C++ (`src/hello_world.cpp`), built with its own `CMakeLists.txt`. Start a game from a copy of it, with the engine as its git submodule `alpha/`:

```
mkdir my_game && cd my_game
git init
cp -R <AlphaSamples>/hello_world/. .
git submodule add https://github.com/TommyRadan/AlphaEngine alpha
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Debug
cmake --build build
./build/HelloWorld
```

`HelloWorld` (`build\HelloWorld.exe` on Windows) runs the project's startup scene: a turning cube under a "Hello, world" label, a sphere the C++ module adds, and the player's character, which WASD or the left stick walks, the view blending from the scene's camera to the character's own as the game starts. The engine's build dependencies apply (the Vulkan SDK, and on Linux the X11 development libraries). `git -C alpha checkout <commit>` pins the engine to a commit of its `master`; `-DALPHAENGINE_DIR=<dir>` builds against an engine checkout elsewhere instead of `alpha/`.

To package it, configure a Release build and build its `package` target:

```
cmake -S . -B build-release -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build build-release --target package
```

`build-release/packages/HelloWorld-0.1.0-<system>.zip` holds the executable and its cooked content, which run wherever the archive is unpacked, with no shader compiler and no engine checkout.

Then make it your game: rename the game in `CMakeLists.txt` (`project()`, `alpha_add_game()`, `alpha_package_game()`) and `project.json`, add scenes and scripts under `content/` (the game mode's rules in `content/scripts/rules.lua`, the player's character in `content/prefabs/`), and game modules under `src/` (each listed among the `SOURCES` and registered in `app::register_modules`, and named in the project's `modules`). A game written in Lua alone drops `src/`, the `SOURCES` and the `modules`.

See `CLAUDE.md` for the layout, the checks (`scripts/check.sh`) and the conventions.
