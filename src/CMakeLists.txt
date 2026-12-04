# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

# The native sample: game modules written in C++ against the engine's
# public API (<alpha/...>), and the game's entry point (modules.cpp), which
# offers every one of them to the application by name
# (app::register_modules). AlphaSamples links them all, and the project it
# runs (projects/) names the modules to install, so choosing a sample needs
# no build change. Every other project is a scene file and Lua scripts
# alone (content/scenes/, content/scripts/) and installs none of them:
#
#   custom_material_demo  a material type the module defines itself, with
#                 shader assets from the content: spheres with rim light
#                 and a scrolling pattern, each with an instance of its own
#   native_sample a behaviour, a component, a system and a physics query:
#                 crates raining onto a pad under a spinning beacon, and a
#                 probe whose raycast marks what it sees
#   post_tint_demo  a lit sphere seen through a colour-tint post pass the
#                 module registers before tonemap, with bloom switched off
#                 through the renderer's pass API
set(alpha_samples_sources
    custom_material_demo_module.cpp
    modules.cpp
    post_tint_demo_module.cpp
)
# The runner also names the reference plugin, banner (../plugins/banner/,
# found through the plugin path the root CMakeLists.txt sets), whose game
# module the plugin project (projects/plugin/) installs.
# The native sample's gameplay is physics: it is built, and registered
# (modules.cpp), when the engine has physics (among ALPHAENGINE_FEATURES,
# which the engine's source tree and an installed package both set).
if("physics" IN_LIST ALPHAENGINE_FEATURES)
    list(APPEND alpha_samples_sources native_sample_module.cpp)
endif()
alpha_add_game(AlphaSamples
    PROJECT ${PROJECT_SOURCE_DIR}/projects/showcase/project.json
    CONTENT ${PROJECT_SOURCE_DIR}/content
    SOURCES ${alpha_samples_sources}
    PLUGINS banner
    MIN_VERSION 0.1)

# The engine's cook tool (AlphaEngine::cook), which alpha_add_game() builds
# with every game, copied beside the runner after every link, so the
# projects are cooked with the tool of the same build:
# `<runner directory>/alpha_cook projects/<name> <output>`.
add_custom_command(TARGET AlphaSamples POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E copy_if_different "$<TARGET_FILE:AlphaEngine::cook>" "$<TARGET_FILE_DIR:AlphaSamples>"
    VERBATIM)
