# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

# The native sample: game modules written in C++ against the engine's
# public API (<alpha/...>), built into the game module library
# AlphaSamplesGameplay, whose entry point (library.cpp) offers every one of
# them to the application by name. The project the runner runs (projects/)
# names the library and the modules to install, so choosing a sample needs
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
#   save_game_demo  installs the save the game's version 1 wrote (from the
#                 content) into a slot, which the save game project's
#                 director script loads after saving and loading its own
set(alpha_samples_gameplay_sources
    custom_material_demo_module.cpp
    library.cpp
    post_tint_demo_module.cpp
    save_game_demo_module.cpp
)
set(alpha_samples_gameplay_features "")
# The native sample's gameplay is physics: it is built, and registered
# (library.cpp), when the engine has physics (among ALPHAENGINE_FEATURES,
# which the engine's source tree and an installed package both set).
if("physics" IN_LIST ALPHAENGINE_FEATURES)
    list(APPEND alpha_samples_gameplay_sources native_sample_module.cpp)
    list(APPEND alpha_samples_gameplay_features physics)
endif()
# The modules are a game module library, AlphaSamplesGameplay: with the
# shared engine a shared library beside the runner, which the application
# loads for a project that names it in its module_libraries (the projects
# that install a native module) and a tools build reloads when it is
# rebuilt while it runs; with the static engine objects linked into the
# runner. The runner has no game code of its own.
alpha_add_game_module(AlphaSamplesGameplay
    SOURCES ${alpha_samples_gameplay_sources}
    FEATURES ${alpha_samples_gameplay_features})
# The runner also names the reference plugin, banner (../plugins/banner/,
# found through the plugin path the root CMakeLists.txt sets), whose game
# module the plugin project (projects/plugin/) installs, and the audio
# middleware plugins, fmod and wwise (../plugins/fmod/, ../plugins/wwise/),
# each built when its SDK is found and empty otherwise, which a project
# chooses in its settings (projects/audio_middleware/ chooses fmod).
alpha_add_game(AlphaSamples
    PROJECT ${PROJECT_SOURCE_DIR}/projects/showcase/project.json
    CONTENT ${PROJECT_SOURCE_DIR}/content
    MODULE_LIBRARIES AlphaSamplesGameplay
    PLUGINS banner fmod wwise
    MIN_VERSION 0.1)
# FMOD's shared libraries beside the runner on Windows, where it loads them.
alpha_fmod_copy_runtime_files(AlphaSamples)

# With the shared engine, the library goes beside the runner, and a second
# build of it is written to next/, where the runner does not look: its
# crate rain falls twice as fast, says so as it is enabled, and lays its
# image out unlike the first build's, so code left behind in the first is
# not found at the same addresses by chance. scripts/check_module_reload.sh
# copies it over the library while the runner of a tools build runs, which
# reloads it, as a rebuild would.
if(TARGET AlphaEngine::engine_shared)
    # Beside the runner, wherever it is written, where the application looks
    # for a library a project names by its name alone (a DLL is a runtime
    # output, a .so or .dylib a library one).
    set_target_properties(AlphaSamplesGameplay PROPERTIES
        LIBRARY_OUTPUT_DIRECTORY "$<TARGET_FILE_DIR:AlphaSamples>"
        RUNTIME_OUTPUT_DIRECTORY "$<TARGET_FILE_DIR:AlphaSamples>")
    alpha_add_game_module(AlphaSamplesGameplayNext
        SOURCES ${alpha_samples_gameplay_sources}
        FEATURES ${alpha_samples_gameplay_features})
    target_compile_definitions(AlphaSamplesGameplayNext PRIVATE ALPHA_SAMPLES_NEXT_BUILD=1)
    set_target_properties(AlphaSamplesGameplayNext PROPERTIES
        OUTPUT_NAME AlphaSamplesGameplay
        LIBRARY_OUTPUT_DIRECTORY "$<TARGET_FILE_DIR:AlphaSamples>/next"
        RUNTIME_OUTPUT_DIRECTORY "$<TARGET_FILE_DIR:AlphaSamples>/next")
    add_dependencies(AlphaSamples AlphaSamplesGameplayNext)
endif()

# The engine's cook tool (AlphaEngine::cook), which alpha_add_game() builds
# with every game, copied beside the runner after every link, so the
# projects are cooked with the tool of the same build:
# `<runner directory>/alpha_cook projects/<name> <output>`.
add_custom_command(TARGET AlphaSamples POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E copy_if_different "$<TARGET_FILE:AlphaEngine::cook>" "$<TARGET_FILE_DIR:AlphaSamples>"
    VERBATIM)
