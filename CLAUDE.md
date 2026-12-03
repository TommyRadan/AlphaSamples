# CLAUDE.md

This file orients a contributor working in this repository: what AlphaSamples is, how to build, run and check it, how it is laid out and the conventions it follows. `src/CLAUDE.md` holds the native sample's own detail, which Claude Code reads when it works there; this file holds what every change needs. The engine's `alpha/CLAUDE.md` describes the engine, and `alpha/app/CLAUDE.md` its public API, projects and runner.

AlphaSamples holds sample games built on AlphaEngine: the engine's showcase projects, each a startup scene and Lua scripts or a native C++ game module, and the content they share. It is an ordinary consumer of the engine, built the way any game is: the engine is the git submodule `alpha/` (`https://github.com/TommyRadan/AlphaEngine`), pinned to an engine commit and added with `add_subdirectory()`, and every executable is a game defined with the engine's `alpha_add_game()` (`alpha/cmake/AlphaEngineGame.cmake`) and packaged with its `alpha_package_game()` (`alpha/cmake/packaging.cmake`). The samples reach the engine through its public API alone, the `<alpha/...>` headers, which the include check `alpha_add_game()` adds enforces. There is no `docs/` tree: reference material lives in doxygen comments next to the code and in these files.

## Build, run and check

- **Clone with the engine:** `git clone --recurse-submodules <url>`, or `git submodule update --init` in a clone. The engine's build dependencies are the samples': the Vulkan SDK (or, on Linux, the Vulkan loader headers), and on Linux the X11 development libraries SDL3 needs; everything else is fetched by the engine's CMake (see `alpha/CLAUDE.md`).
- **Linux (Ninja):**
  ```
  cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Debug -DCMAKE_C_COMPILER=gcc -DCMAKE_CXX_COMPILER=g++
  cmake --build build --target AlphaSamples -j2
  ```
  Clang builds the same way with `-DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_CXX_FLAGS=-stdlib=libc++`; CI builds both. `CMakePresets.json` names the same Linux configurations as the engine's (`debug` in `build/`, `debug-clang`, `tidy`, `asan`, `development`, `release` and `shared`, each in `build-<preset>/`).
- **Windows (MSVC):** from a developer prompt with the Vulkan SDK installed, `cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Debug -DCMAKE_C_COMPILER=cl -DCMAKE_CXX_COMPILER=cl` and `cmake --build build`, or the Visual Studio generator, which lists Debug, Development and Release among its configurations. Windows is built in CI.
- **Another engine checkout:** `-DALPHAENGINE_DIR=<engine checkout>` builds the samples against that engine instead of the submodule (`scripts/check.sh --engine <dir>` passes it); the engine's own CI and checks run the samples this way on the engine commit under test.
- **Targets and output:** `AlphaSamples`, the showcases' runner, goes to `Binaries/`, with the engine's cook tool, `alpha_cook` (`AlphaEngine::cook`), copied beside it after every link (`Binaries/<Configuration>/` with a multi-config generator), and `project.json` beside them: a copy of `projects/showcase/project.json` whose content root is this tree's `content/`, so `./Binaries/AlphaSamples` runs the showcase with no arguments. `HelloWorld`, `hello_world/`'s game, goes to `build/hello_world/` beside its own `project.json`. See the root, `src/` and `hello_world/` `CMakeLists.txt`.
- **Configurations:** the engine's: `Debug` (the default; unoptimised, with the tools: run-time shader compilation, the validation layer, hot reload), `Development` (optimised, with the tools) and `Release` (optimised, without them; linked with link-time optimisation), whose runner runs on the shader variants its build precompiled and never loads the shader compiler. See `alpha/CLAUDE.md`.
- **Running a project:** `./Binaries/AlphaSamples --project projects/<name>` runs the showcase `<name>` (see Projects below); it takes the engine's options (`--width`, `--height`, `--frames`, `--fail-on-error`, `--backend vulkan|d3d12|metal`, `--frame-time`, `--screenshot`, `--stats-out`, ...; see `alpha/CLAUDE.md`).
- **Cooking:** `./Binaries/alpha_cook projects/<name> <output dir>` cooks a project's content for a shipped build and writes a `project.json` beside it, so `AlphaSamples --project <output dir>` runs the cooked build with no source model or image present; `--archive` packs it into `<output dir>/content.apak`. The `streaming` and `lod` projects show what they are for only cooked.
- **Installing and packaging:** each game is an install component of its name: `cmake --install build --component AlphaSamples --prefix <dir>` stages a folder that runs wherever it is moved: `AlphaSamples`, the showcase's content cooked as `content/` (the engine content it uses among it), every project under `projects/` beside it (`--project projects/<name>` reaches the cooked `content/` through its `../../content` content root), and the run-time libraries (`--component HelloWorld`, `hello_world/`'s game and its cooked content); `cmake --build build --target package` zips each game into `build/packages/`. See `alpha/cmake/packaging.cmake`.
- **Headless smoke run:** a Debug build runs with no real display or GPU, on Mesa's lavapipe with the Khronos validation layer, for a bounded number of frames:
  ```
  export VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation \
    ALPHAENGINE_GRAPHICS_BACKEND=vulkan SDL_AUDIO_DRIVER=dummy
  xvfb-run -a ./Binaries/AlphaSamples --width 640 --height 360 --frames 300 --fail-on-error
  ```
  `--fail-on-error` makes the run exit non-zero on any `[ERR]`/`[FTL]` log line, so a validation message fails it. `VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT` adds synchronization validation, `ALPHAENGINE_ASYNC_COMPUTE=on` forces the async compute passes to run as async work on lavapipe's single queue, and `--project projects/<name>` runs another project.
- **Shader variants:** outside the tools configurations the runner compiles no shader at run time: it runs on the table `alpha_add_game()` compiles from the engine's manifest (`alpha/shaders/variants.json`) and the runner's, `projects/showcase/variants.json`, which lists the variants of the content's shaders (`content/shaders/`) that any project asks for (`alpha_add_game()` takes one manifest per game, and the runner is one game for every project). A run with `ALPHAENGINE_SHADER_VARIANTS_OUT=<file>` records the variants it compiles; `python3 alpha/scripts/record_shader_variants.py --check --game projects/showcase <file>` fails on one neither manifest lists, and without `--check` adds it to the runner's manifest.
- **One command for the CI checks on Linux:** `scripts/check.sh` runs the SPDX, clang-format and clang-tidy checks on the files that differ from `origin/main` (`--all` for every file), builds the `debug` preset (`AlphaSamples` and `HelloWorld`) with warnings as errors and smoke-runs the default project with validation (300 frames), synchronization validation (300) and the async compute passes forced to run as async work (120), and `HelloWorld` with validation and synchronization validation (120 each), and checks the shader variants the runs compiled against the manifests; `--demos` adds two runs (validation and synchronization validation, 120 frames) of every other project under `projects/` and the cooked `crate` (loose and archived), `streaming` and `lod` projects, `--release` builds the `release` preset and smoke-runs it (`HelloWorld` too, and with `--demos`, every project) without the validation layer, failing a run that loads the shader compiler, `--capture <dir>` writes a screenshot and the per-frame statistics of every project it runs (`alpha/scripts/compare_capture.py dir <a> <b>` compares two such directories), `--engine <dir>` builds against another engine checkout, `--fix` reformats instead of failing, and `--help` lists the rest. Logs go to `build-logs/`. Besides the build packages it needs `clang-format-18`, `clang-tidy-18`, `libc++-18-dev`, `libc++abi-18-dev`, `python3`, `xvfb`, `mesa-vulkan-drivers` and `vulkan-validationlayers`.
- **Compiler warnings and gates:** the runner gets the engine's compiler settings and warnings (`alpha_target_settings`), `-DALPHAENGINE_WARNINGS_AS_ERRORS=ON` makes them errors (every CI build job and `scripts/check.sh` set it), and `.clang-format` and `.clang-tidy` are the engine's: clang-format 18 and clang-tidy 18 (the naming check, `bugprone-*`, `performance-*`, `clang-analyzer-*`, every finding an error) run over `src/` and `hello_world/src/`. `HelloWorld` gets none of the engine's settings beyond what `alpha_add_game()` gives every game, as a copy of it would.

## Layout

- **`alpha/`** — the engine, a git submodule. Never patch it here: a change the samples need from the engine is an engine change, made in the engine's repository and picked up by moving the pin.
- **`projects/`** — one directory per showcase, each with its `project.json` (the startup scene, the game modules to install, the settings; content root `../../content`); `projects/showcase/` is the default and holds the runner's shader variant manifest, `variants.json`.
- **`content/`** — the content every project shares: scenes (`scenes/<project>.scene.json`), Lua scripts (`scripts/demo/`, `scripts/lua_sample/`), prefabs, UI layouts, textures, models and the content shaders (`shaders/demo/`), each asset with its `.meta` sidecar (its GUID). The engine's built-in content (the default UI font) stays in the engine, under `alpha/engine_content/`, read as `engine:/<path>`.
- **`src/`** — the native sample: the game modules (`custom_material_demo`, `native_sample`, `post_tint_demo`) and the entry point offering them (`modules.cpp`), from which `src/CMakeLists.txt` defines the runner. See `src/CLAUDE.md`.
- **`scripts/`** — `check.sh`, and the generators of the `streaming` and `lod` projects' content (`generate_streaming_content.py`, `generate_lod_content.py`). The engine's `alpha/scripts/record_shader_variants.py` and `alpha/scripts/compare_capture.py` serve this repository as they are.
- **`.github/workflows/ci.yml`** — the checks in CI, which the engine's CI also calls on the engine commit under test (see CI below).

- **`hello_world/`** — the smallest complete game, the one a new game starts from (the readme's "Starting a new game"): its own `CMakeLists.txt` (`HelloWorld`, with `alpha_add_game()` and `alpha_package_game()`), `project.json`, a startup scene and a Lua script (`content/`), and a game module with the game's entry point (`src/hello_world.cpp`). It builds here on the samples' engine, from the root `CMakeLists.txt`, and, copied out, as a game of its own against `alpha/` beside its `CMakeLists.txt` or the engine `ALPHAENGINE_DIR` names. Keep it as small as a complete game can be, and keep it to what any game may use: the public API and the engine's game contract (`alpha_add_game()`, `alpha_package_game()`), nothing of the samples'.

A sample that is a game of its own, with its own `CMakeLists.txt`, `project.json` and content, gets a directory of its own at the top level, added with `add_subdirectory()` from the root `CMakeLists.txt`, as `hello_world/` is.

## Projects

Every project runs on `AlphaSamples` (`--project projects/<name>`); the project names the game modules it installs, so choosing one needs no build change.

- `custom_material`, `post_tint` and `native_sample` run a module of the native sample (`src/`) beside a startup scene with the fly camera and quitting on Escape: a material type the module defines, with shader assets from the content; a colour-tint post pass registered before tonemap; gameplay in C++ through the public API (a behaviour, a component, a system and a physics query).
- `showcase` (the default: the shadow, physics and UI demos), `many_lights`, `phong`, `scene_graph`, `occlusion`, `fog`, `skybox`, `line`, `points`, `ui_clip`, `gltf` (set `ALPHAENGINE_GLTF` to a `.gltf` / `.glb`), `views` (a security camera rendering into a texture a monitor shows, and a split screen), `shadow_atlas` (shadow-casting point and spot lights in tiles of the shadow atlas), `instanced` and `stress` (65,536 lit, shadowed instances) are a startup scene each (`content/scenes/<name>.scene.json`) and the Lua scripts it runs (`content/scripts/demo/`), with no game module.
- `lua_sample` is a game written in Lua alone (`content/scripts/lua_sample/`).
- `crate` is a scene file alone, named by its GUID as the startup scene, with a textured glTF model: the project the cooked build is checked on, loose and packed into an archive.
- `streaming` is a corridor of sixteen 1024² textures under a 2 MiB texture budget (its project's `streaming` settings), with a Lua camera dolly; cooked, its textures' mips stream in and out as the camera passes (`scripts/generate_streaming_content.py` writes the textures and the dolly).
- `lod` is twelve torus knots of 25 000 triangles each along the same dolly's path; cooked, each draws at the level of detail its distance calls for (`scripts/generate_lod_content.py` writes the model).

## Conventions

The engine's conventions hold here (see `alpha/CLAUDE.md`):

- `snake_case` for every identifier, game modules included; only macros (`UPPER_CASE`) and template parameters (`CamelCase`) differ.
- Allman braces, 4-space indent, 120-column limit, pointer-left. See `.clang-format`.
- Explicit file lists in every `target_sources()`/`add_executable()`/`alpha_add_game()` call — no `file(GLOB ...)`.
- Native code includes the engine only through `<alpha/...>` and names its types through `alpha::`; logging goes through `<alpha/log.hpp>`'s `LOG_*` macros, per-frame output at trace level only.
- **Comments** are doxygen or an explanation of logic that is not obvious; they describe the code as it is, never its history, and carry no issue or PR references.
- Every source, CMake, script and workflow file starts with the SPDX header, followed by one blank line:
  ```
  // SPDX-License-Identifier: MIT
  // Copyright (c) 2015-2026 Tomislav Radanovic
  ```
  (`#` in place of `//` for CMake, YAML, Python and shell files).
- Commits use Conventional-Commits-style prefixes (`feat:`, `fix:`, `refactor:`, `chore:`, `perf:`, `style:`, `docs:`, `ci:`, `cmake:`, `shaders:`, `scripts:`, `content:`, `repo:`) with a lowercase imperative subject and, when the change needs explaining, a body wrapped at 72 columns that explains why. No attribution trailers. The repository is rebase-merged, so every commit must build on its own.
- Branches use `type/short-kebab-description`.

## Workflow

- Work is tracked in the engine repository's GitHub issues (the samples' roadmap is "AlphaEngine as a framework that games build against"); the engine's roadmap tracking issue holds the general rules every PR follows.
- One PR per issue, against `main`, with the engine's pull request template's headings. Keep to the issue's scope, and list anything else under the PR's "Out of scope".
- Before pushing, `scripts/check.sh` passes (`--demos` when a project, its content or a native module changed). Windows (MSVC) and macOS are built only in CI.
- **Moving the engine's pin:** `git -C alpha fetch origin master && git -C alpha checkout <commit>` (a commit on the engine's `master`), then commit the submodule with the sample changes the new engine needs, in one commit that builds, and run `scripts/check.sh --all --demos --release`.
- Claude Code: `.claude/settings.json` reformats a C++ file after every edit (`.claude/hooks/format-cpp.sh`) and pre-approves the build and check commands.

## How to

- **Add a project:** a directory under `projects/` holding a `project.json` whose `content_root` is `../../content`, naming its startup scene (`content/scenes/<name>.scene.json`, with its `.meta`) and, if it has any, the game modules to install; run it with `./Binaries/AlphaSamples --project projects/<name>`. CI smoke-runs every directory under `projects/` on every backend. Record the variants its content shaders compile in `projects/showcase/variants.json` (Shader variants above).
- **Add a game module:** see `src/CLAUDE.md`.

## CI

`.github/workflows/ci.yml` runs on every push and pull request to `main` against the engine commit `alpha/` pins. The engine's CI calls it as well (`workflow_call`, with `engine_ref` the engine commit under test and `samples_ref` this repository's `main`): every job but `format` and `tidy` then checks out the samples and puts that engine commit in `alpha/`'s place, so a change to the engine is smoke-run on every project and backend before it lands.

- **`format`** (Ubuntu) — clang-format 18 `--dry-run -Werror` over `src/` and `hello_world/src/`, and the SPDX-header check over them, `hello_world/`, `scripts/`, `.claude/hooks/`, `CMakeLists.txt` and `.github/workflows/`.
- **`tidy`** (Ubuntu, Clang 18 + libc++) — configures for `compile_commands.json` and runs `run-clang-tidy` over `src/` and `hello_world/src/`.
- **`build-linux`** (matrix: GCC, Clang + libc++) — builds `AlphaSamples` (with `alpha_cook` beside it) and `HelloWorld` in Debug with warnings as errors.
- **`smoke`** (matrix: plain, ASan+UBSan) — builds Debug and runs `AlphaSamples` headlessly under `xvfb-run` on Mesa lavapipe with the Khronos validation layer: the default project with validation and with synchronization validation (300 frames each) and with the async compute passes forced to run as async work under synchronization validation (120), `HelloWorld` with validation and with synchronization validation (120 each), then every other project under `projects/` the same two ways (120 frames each); the plain entry then cooks the `crate` project, checks that the output holds no source model or image and runs it, cooks it into an archive and runs that, cooks and runs the `streaming` project with synchronization validation and the `lod` project (120 frames each), and installs the build, moves the folder and runs it on the default project and `fog` (60 frames each). It fails on any `[ERR]`/`[FTL]` line and on a shader variant the runs compiled that neither manifest lists.
- **`smoke-release`** — builds `AlphaSamples` in Release (GCC) and runs the default project for 300 frames and every other project for 120 without the validation layer, failing on a non-zero exit, any `[ERR]`/`[FTL]` line or a run that loads the shader compiler.
- **`smoke-shared`** — builds a Debug `AlphaSamples` on the engine as one shared library (`ALPHAENGINE_SHARED`), checks that it loads `libAlphaEngine.so`, and runs the default project (300 frames) and `native_sample` (120) with validation.
- **`build-windows`** (MSVC, matrix: Debug/Development/Release) — installs the Vulkan SDK, builds `AlphaSamples` (with `alpha_cook` beside it), checks that a Debug or Development build carries the Khronos validation layer and the shader compiler beside the runner, then installs and packages it and checks the folder's contents; the Release package is uploaded as a workflow artifact.
- **`smoke-windows-d3d12`** — installs Windows' Graphics Tools (the Direct3D 12 debug layer), builds a Debug `AlphaSamples` with MSVC and runs it with `--backend d3d12 --d3d12-adapter warp --d3d12-debug-layer on --fail-on-error` at 640x360 on WARP, the default project for 120 frames and every other project for 60, failing on a non-zero exit, any `[ERR]`/`[FTL]` line or a log that does not show the debug layer on and a software adapter.
- **`build-macos`** (arm64 macOS, Apple Clang, matrix: Debug/Development/Release) — installs the LunarG Vulkan SDK and builds `AlphaSamples` (with `alpha_cook` beside it) with ccache.
- **`smoke-macos-metal`** (arm64 macOS) — runs a Debug `AlphaSamples` on the Metal backend in a 640x360 window, the default project for 300 frames and every other project for 120, with Metal's API validation layer and shader validation, failing on any `[ERR]`/`[FTL]` line, a validation abort, a validation warning outside the allowlist, or a log that does not show the Metal device coming up.
- **`hello-world`** (Linux, Windows, macOS) — does what the readme's "Starting a new game" does: copies `hello_world/` into an empty directory outside the repository and builds it there as a game of its own, in Release, against the engine checkout (`ALPHAENGINE_DIR`); runs its startup scene for 120 frames (lavapipe on Linux, Direct3D 12 on WARP on Windows, Metal on macOS), then builds its package, unpacks it elsewhere and runs that, failing on any `[ERR]`/`[FTL]` line or, on Linux and macOS, a run that loads the shader compiler.
