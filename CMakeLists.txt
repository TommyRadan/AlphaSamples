# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

# AlphaSamples, sample games built on AlphaEngine: the engine's showcase
# projects and its native C++ sample, built on the engine the way any game
# is. The engine is the git submodule alpha/ (or the checkout
# ALPHAENGINE_DIR names), added with add_subdirectory(), and every
# executable here is a game defined with the engine's alpha_add_game()
# (alpha/cmake/AlphaEngineGame.cmake) and packaged with its
# alpha_package_game() (alpha/cmake/packaging.cmake). CMake 3.25 is the
# oldest the engine builds with, and so the oldest this project builds
# with.
cmake_minimum_required(VERSION 3.25)

# The oldest macOS the engine runs on, which a top-level project sets
# before its project() call (see the engine's root CMakeLists.txt).
if(CMAKE_HOST_SYSTEM_NAME STREQUAL "Darwin" AND NOT DEFINED CMAKE_OSX_DEPLOYMENT_TARGET)
    set(CMAKE_OSX_DEPLOYMENT_TARGET "13.3" CACHE STRING "The oldest macOS the build runs on")
endif()

project(AlphaSamples VERSION 0.1.0 LANGUAGES C CXX)

# The configurations the engine's own top-level build has: Debug, the
# default build type, and a multi-config generator listing Development
# (optimised, with the tools) among its configurations.
get_property(alpha_samples_multi_config GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(NOT alpha_samples_multi_config AND NOT CMAKE_BUILD_TYPE)
    set(CMAKE_BUILD_TYPE Debug)
endif()
set(ALPHAENGINE_DEVELOPMENT_CONFIGURATION ON CACHE BOOL
    "Add the Development configuration to a multi-config generator's configurations")
# Release builds link with link-time optimisation, as the engine's own
# top-level build does: every executable here is a game alpha_add_game()
# defines, which it links with LTO when the engine's libraries are
# compiled for it.
set(ALPHAENGINE_LTO ON CACHE BOOL "Link-time optimisation of the first-party targets in Release")

# The engine's source tree: the submodule alpha/ by default. Another
# checkout of the engine builds the samples against it instead
# (-DALPHAENGINE_DIR=<engine checkout>), which is how the engine's own CI
# runs the samples on the engine commit under test.
set(ALPHAENGINE_DIR "${PROJECT_SOURCE_DIR}/alpha" CACHE PATH "The engine's source tree")
if(NOT EXISTS "${ALPHAENGINE_DIR}/CMakeLists.txt")
    message(FATAL_ERROR "No engine at ALPHAENGINE_DIR (${ALPHAENGINE_DIR}): run git submodule update --init")
endif()
add_subdirectory("${ALPHAENGINE_DIR}" alpha)
alpha_require_engine_version(0.1)

# The engine's sanitizers (ALPHAENGINE_SANITIZE, the -fsanitize= value),
# which the engine applies to its own directory, apply to the samples'
# targets as well, so the whole executable is instrumented alike.
if(ALPHAENGINE_SANITIZE)
    add_compile_options(-fsanitize=${ALPHAENGINE_SANITIZE} -fno-omit-frame-pointer)
    add_link_options(-fsanitize=${ALPHAENGINE_SANITIZE})
endif()

# The showcases' runner, AlphaSamples: one game with every native sample
# module (src/), which runs any project under projects/ with --project
# projects/<name>, and the showcase (projects/showcase/) with none: the
# project.json it writes beside itself is the showcase's, with its content
# root spelled out as this tree's content/, so a freshly built binary runs
# it straight from the build output. Every project shares that content,
# and the project names the modules it installs, so choosing a sample
# needs no build change.
#
# Outside the tools configurations the runner compiles no shader at run
# time; it runs on the table of shader variants alpha_add_game() compiles
# for it from the engine's manifest and the runner's own, which takes one
# per game: projects/showcase/variants.json, beside the default project,
# lists the variants of the content shaders (content/shaders/) that any of
# the projects ask for. alpha/scripts/record_shader_variants.py --game
# projects/showcase writes it from the variants smoke runs compiled.
add_subdirectory(src)

# The install folder and the zip package of the runner: the executable,
# the showcase's content cooked by alpha_cook as the project it runs with
# no arguments, and every project under projects/ beside it, whose
# ../../content content roots reach the cooked content/ (see
# alpha/cmake/packaging.cmake). Each game's files are an install
# component of its name: `cmake --install build --component AlphaSamples
# --prefix <dir>` stages it, `cmake --build build --target package` zips
# each game into build/packages/.
alpha_package_game(AlphaSamples PROJECTS "${PROJECT_SOURCE_DIR}/projects")

# Hello world, the smallest complete game, the one to copy to start a new
# game: a game of its own (hello_world/CMakeLists.txt), built here on the
# samples' engine and, copied out with the engine as its submodule, on
# its own. Its executable goes to build/hello_world/, beside its own
# project.json.
add_subdirectory(hello_world)

# Binaries/ at the top level, as the engine's own top-level build writes
# its executables there.
if(PROJECT_IS_TOP_LEVEL)
    set_target_properties(AlphaSamples PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${PROJECT_SOURCE_DIR}/Binaries")
endif()
