# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

# Hello world, the smallest complete game built on AlphaEngine, and the one
# to copy to start a new game: a project (project.json) whose startup
# scene (content/scenes/main.scene.json) runs a Lua script
# (content/scripts/hello.lua), and a game module in C++ (src/). The game
# is defined with the engine's alpha_add_game() and packaged with its
# alpha_package_game(), as any game is.
#
# The engine is the source tree ALPHAENGINE_DIR names: alpha/ beside this
# file, where a game of its own adds the engine as a git submodule, or
# else AlphaSamples' submodule, ../alpha. Built as part of AlphaSamples,
# which has added the engine already, it uses that engine.
cmake_minimum_required(VERSION 3.25)

# The oldest macOS the engine runs on, which a top-level project sets
# before its project() call.
if(CMAKE_HOST_SYSTEM_NAME STREQUAL "Darwin" AND NOT DEFINED CMAKE_OSX_DEPLOYMENT_TARGET)
    set(CMAKE_OSX_DEPLOYMENT_TARGET "13.3" CACHE STRING "The oldest macOS the build runs on")
endif()

project(HelloWorld VERSION 0.1.0 LANGUAGES CXX)

if(PROJECT_IS_TOP_LEVEL)
    get_property(hello_world_multi_config GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
    if(NOT hello_world_multi_config AND NOT CMAKE_BUILD_TYPE)
        set(CMAKE_BUILD_TYPE Debug)
    endif()
endif()

if(NOT TARGET AlphaEngine::Engine)
    if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/alpha/CMakeLists.txt")
        set(hello_world_engine "${CMAKE_CURRENT_SOURCE_DIR}/alpha")
    else()
        set(hello_world_engine "${CMAKE_CURRENT_SOURCE_DIR}/../alpha")
    endif()
    set(ALPHAENGINE_DIR "${hello_world_engine}" CACHE PATH "The engine's source tree")
    if(NOT EXISTS "${ALPHAENGINE_DIR}/CMakeLists.txt")
        message(FATAL_ERROR "No engine at ALPHAENGINE_DIR (${ALPHAENGINE_DIR}): add it with "
            "git submodule add https://github.com/TommyRadan/AlphaEngine alpha")
    endif()
    add_subdirectory("${ALPHAENGINE_DIR}" alpha)
endif()

# The game: its project, its content, its native sources (none for a game
# in Lua alone) and the engine features it uses (Lua scripting, for its
# script).
alpha_add_game(HelloWorld
    PROJECT project.json
    CONTENT content
    SOURCES src/hello_world.cpp
    FEATURES scripting
    MIN_VERSION 0.1)

# `cmake --install <build> --component HelloWorld --prefix <dir>` stages
# the game with its cooked content, and `cmake --build <build> --target
# package` zips it into <build>/packages/.
alpha_package_game(HelloWorld)
