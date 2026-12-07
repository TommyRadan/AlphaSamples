# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

# AlphaSamples, sample games built on AlphaEngine: the engine's showcase
# projects and its native C++ sample, built on the engine the way any game
# is. The engine is the git submodule alpha/ (or the checkout
# ALPHAENGINE_DIR names), added with add_subdirectory(), or, with
# ALPHASAMPLES_FIND_PACKAGE on, an installed engine package found with
# find_package(AlphaEngine) on CMAKE_PREFIX_PATH. Every executable here is
# a game defined with the engine's alpha_add_game() and packaged with its
# alpha_package_game() (alpha/cmake/AlphaEngineGame.cmake,
# alpha/cmake/packaging.cmake). CMake 3.25 is the oldest the engine
# builds with, and so the oldest this project builds with.
cmake_minimum_required(VERSION 3.25)

option(ALPHASAMPLES_FIND_PACKAGE "Build against an installed engine package (find_package) instead of alpha/" OFF)

# The engine's settings that take effect only before project() (the
# Development configuration of a multi-config generator, the oldest macOS
# the build runs on), from the engine the samples build against: the
# source tree ALPHAENGINE_DIR names (the submodule alpha/ by default;
# another checkout is how the engine's own CI runs the samples on the
# engine commit under test), or the installed package.
if(ALPHASAMPLES_FIND_PACKAGE)
    find_file(ALPHASAMPLES_ENGINE_PRE_PROJECT AlphaEnginePreProject.cmake
        HINTS ${CMAKE_PREFIX_PATH}
        PATH_SUFFIXES lib/cmake/AlphaEngine
        NO_DEFAULT_PATH REQUIRED)
    include("${ALPHASAMPLES_ENGINE_PRE_PROJECT}")
else()
    set(ALPHAENGINE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/alpha" CACHE PATH "The engine's source tree")
    if(NOT EXISTS "${ALPHAENGINE_DIR}/CMakeLists.txt")
        message(FATAL_ERROR "No engine at ALPHAENGINE_DIR (${ALPHAENGINE_DIR}): run git submodule update --init")
    endif()
    include("${ALPHAENGINE_DIR}/cmake/AlphaEnginePreProject.cmake")
endif()

project(AlphaSamples VERSION 0.1.0 LANGUAGES C CXX)

# Debug is the default build type, as in the engine's own top-level build.
get_property(alpha_samples_multi_config GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(NOT alpha_samples_multi_config AND NOT CMAKE_BUILD_TYPE)
    set(CMAKE_BUILD_TYPE Debug)
endif()
# Release builds link with link-time optimisation, as the engine's own
# top-level build does: every executable here is a game alpha_add_game()
# defines, which it links with LTO when the engine's libraries are
# compiled for it (an installed package records whether its are).
set(ALPHAENGINE_LTO ON CACHE BOOL "Link-time optimisation of the first-party targets in Release")

if(ALPHASAMPLES_FIND_PACKAGE)
    find_package(AlphaEngine 0.1 REQUIRED)
    message(STATUS "AlphaEngine ${AlphaEngine_VERSION}: ${AlphaEngine_DIR}")
else()
    add_subdirectory("${ALPHAENGINE_DIR}" alpha)
endif()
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
# the projects ask for. The engine's record_shader_variants.py
# (${ALPHAENGINE_SCRIPTS_DIR}) --game projects/showcase writes it from the
# variants smoke runs compiled.
# The plugins under plugins/ (the engine's plugin format,
# alpha/cmake/plugins.cmake), where alpha_add_game(... PLUGINS) finds the
# ones a game names, after the plugins/ beside the game's own
# CMakeLists.txt: banner/, the reference plugin, and fmod/ and wwise/, the
# audio middleware plugins, built only where their SDKs are found
# (FMOD_SDK_DIR, WWISESDK), which the runner names.
list(APPEND ALPHAENGINE_PLUGIN_PATH "${PROJECT_SOURCE_DIR}/plugins")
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
