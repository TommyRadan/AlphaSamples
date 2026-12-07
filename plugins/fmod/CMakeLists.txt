# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

# The FMOD plugin (the engine's plugin format, alpha/cmake/plugins.cmake):
# an audio middleware over the FMOD Studio API (src/fmod_middleware.cpp),
# which a game names in alpha_add_game(... PLUGINS fmod) and a project
# chooses with "settings": {"audio_middleware": {"name": "fmod"}}; the
# engine's audio_event components then play FMOD events through it in place
# of the engine's mixer (alpha/runtime/audio_middleware.hpp).
#
# FMOD is proprietary: its SDK, the "FMOD Studio API" download from
# fmod.com, is not in this repository, and its licence is the game's to
# accept. The plugin builds when it finds the SDK, at the FMOD_SDK_DIR
# cache variable or environment variable (the directory that holds api/,
# as the SDK unpacks: on Windows "C:/Program Files (x86)/FMOD SoundSystem/
# FMOD Studio API Windows"); without it the plugin is added empty, with a
# message, so a game that names it builds and runs through the engine's
# mixer, and a project that chooses "fmod" says so with a warning.
#
# With the SDK, the plugin's library links FMOD's core and Studio shared
# libraries (fmod, fmodstudio; fmod_vc, fmodstudio_vc on Windows), and
# alpha_fmod_copy_runtime_files(<game>), which a game calls after
# alpha_add_game(), copies them beside the game's executable on Windows,
# which loads a DLL from there (elsewhere the executable finds them through
# its build RPATH). A package of the game carries them only when the game
# installs them itself. The SDK's example banks
# (api/studio/examples/media) are the plugin's default bank_directory, so
# the examples' events play with no bank in the game's content.
set(FMOD_SDK_DIR "$ENV{FMOD_SDK_DIR}" CACHE PATH "The FMOD Studio API: the directory that holds api/")

# Copies the FMOD shared libraries beside <game>'s executable after each
# build, where a Windows executable loads them from; nothing elsewhere, or
# without the SDK. Defined whether or not the SDK is found, so a game calls
# it either way.
function(alpha_fmod_copy_runtime_files game)
    get_property(files GLOBAL PROPERTY ALPHA_FMOD_RUNTIME_FILES)
    foreach(file IN LISTS files)
        add_custom_command(TARGET ${game} POST_BUILD
            COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${file}" "$<TARGET_FILE_DIR:${game}>"
            VERBATIM)
    endforeach()
endfunction()
set_property(GLOBAL PROPERTY ALPHA_FMOD_RUNTIME_FILES "")

# The SDK's library directory for this platform and architecture.
if(WIN32)
    if(CMAKE_SIZEOF_VOID_P EQUAL 8)
        set(alpha_fmod_architecture x64)
    else()
        set(alpha_fmod_architecture x86)
    endif()
elseif(APPLE)
    set(alpha_fmod_architecture "")
elseif(CMAKE_SYSTEM_PROCESSOR MATCHES "^(aarch64|arm64|ARM64)$")
    set(alpha_fmod_architecture arm64)
else()
    set(alpha_fmod_architecture x86_64)
endif()

find_path(FMOD_CORE_INCLUDE_DIR fmod.hpp
    HINTS "${FMOD_SDK_DIR}/api/core/inc" NO_DEFAULT_PATH)
find_path(FMOD_STUDIO_INCLUDE_DIR fmod_studio.hpp
    HINTS "${FMOD_SDK_DIR}/api/studio/inc" NO_DEFAULT_PATH)
find_library(FMOD_CORE_LIBRARY NAMES fmod_vc fmod
    HINTS "${FMOD_SDK_DIR}/api/core/lib/${alpha_fmod_architecture}" "${FMOD_SDK_DIR}/api/core/lib"
    NO_DEFAULT_PATH)
find_library(FMOD_STUDIO_LIBRARY NAMES fmodstudio_vc fmodstudio
    HINTS "${FMOD_SDK_DIR}/api/studio/lib/${alpha_fmod_architecture}" "${FMOD_SDK_DIR}/api/studio/lib"
    NO_DEFAULT_PATH)

if(NOT FMOD_SDK_DIR OR NOT FMOD_CORE_INCLUDE_DIR OR NOT FMOD_STUDIO_INCLUDE_DIR OR NOT FMOD_CORE_LIBRARY
        OR NOT FMOD_STUDIO_LIBRARY)
    message(STATUS "FMOD plugin: no FMOD Studio API found (set FMOD_SDK_DIR to the directory holding api/); "
        "the plugin is empty and the engine's mixer plays")
    alpha_add_plugin(${ALPHA_PLUGIN_NAME})
    return()
endif()
if(NOT "audio" IN_LIST ALPHAENGINE_FEATURES)
    message(STATUS "FMOD plugin: the engine is built without audio; the plugin is empty")
    alpha_add_plugin(${ALPHA_PLUGIN_NAME})
    return()
endif()
message(STATUS "FMOD plugin: FMOD Studio API at ${FMOD_SDK_DIR}")

# The shared libraries themselves, which a Windows executable loads from
# beside it: the import libraries' DLLs, in the same directory.
set(alpha_fmod_runtime_files "")
if(WIN32)
    foreach(library IN ITEMS FMOD_CORE_LIBRARY FMOD_STUDIO_LIBRARY)
        get_filename_component(directory "${${library}}" DIRECTORY)
        get_filename_component(stem "${${library}}" NAME_WE)
        string(REGEX REPLACE "_vc$" "" stem "${stem}")
        list(APPEND alpha_fmod_runtime_files "${directory}/${stem}.dll")
    endforeach()
endif()
set_property(GLOBAL PROPERTY ALPHA_FMOD_RUNTIME_FILES "${alpha_fmod_runtime_files}")

alpha_add_plugin(${ALPHA_PLUGIN_NAME}
    SOURCES src/fmod_middleware.cpp
    REGISTER alpha_fmod::register_plugin
    FEATURES audio)
target_include_directories(alpha_plugin_${ALPHA_PLUGIN_NAME} SYSTEM PRIVATE
    "${FMOD_CORE_INCLUDE_DIR}" "${FMOD_STUDIO_INCLUDE_DIR}")
target_link_libraries(alpha_plugin_${ALPHA_PLUGIN_NAME} PRIVATE "${FMOD_STUDIO_LIBRARY}" "${FMOD_CORE_LIBRARY}")
set(alpha_fmod_media "${FMOD_SDK_DIR}/api/studio/examples/media")
if(EXISTS "${alpha_fmod_media}")
    target_compile_definitions(alpha_plugin_${ALPHA_PLUGIN_NAME} PRIVATE
        "ALPHA_FMOD_EXAMPLE_MEDIA=\"${alpha_fmod_media}\"")
endif()
