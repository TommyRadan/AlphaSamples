# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

# The Wwise plugin (the engine's plugin format, alpha/cmake/plugins.cmake):
# an audio middleware over the Wwise sound engine
# (src/wwise_middleware.cpp), which a game names in
# alpha_add_game(... PLUGINS wwise) and a project chooses with
# "settings": {"audio_middleware": {"name": "wwise"}}; the engine's
# audio_event components then post Wwise events through it in place of the
# engine's mixer (alpha/runtime/audio_middleware.hpp).
#
# Wwise is proprietary: its SDK, installed with the Audiokinetic Launcher,
# is not in this repository, and its licence is the game's to accept. The
# plugin builds when it finds the SDK at the WWISESDK cache variable or
# environment variable (the SDK directory the Launcher sets WWISESDK to,
# holding include/ and a directory of libraries per platform), linking the
# Release static libraries of the sound engine (AK_OPTIMIZED); without it
# the plugin is added empty, with a message, so a game that names it builds
# and runs through the engine's mixer, and a project that chooses "wwise"
# says so with a warning.
set(WWISESDK "$ENV{WWISESDK}" CACHE PATH "The Wwise SDK: the directory that holds include/")

# The SDK's directory of Release libraries for this platform, the newest
# Visual Studio toolset's on Windows.
set(alpha_wwise_library_dirs "")
if(WIN32)
    foreach(toolset IN ITEMS vc170 vc160)
        list(APPEND alpha_wwise_library_dirs "${WWISESDK}/x64_${toolset}/Release/lib")
    endforeach()
elseif(APPLE)
    list(APPEND alpha_wwise_library_dirs "${WWISESDK}/Mac/Release/lib")
elseif(CMAKE_SYSTEM_PROCESSOR MATCHES "^(aarch64|arm64|ARM64)$")
    list(APPEND alpha_wwise_library_dirs "${WWISESDK}/Linux_aarch64/Release/lib")
else()
    list(APPEND alpha_wwise_library_dirs "${WWISESDK}/Linux_x64/Release/lib")
endif()

find_path(WWISE_INCLUDE_DIR AK/SoundEngine/Common/AkSoundEngine.h
    HINTS "${WWISESDK}/include" NO_DEFAULT_PATH)
# The sound engine's static libraries, in the order they link: the codecs
# and the music engine before the sound engine they build on, the memory
# manager last.
set(alpha_wwise_libraries AkOpusDecoder AkVorbisDecoder AkMusicEngine AkSoundEngine AkStreamMgr AkMemoryMgr)
set(alpha_wwise_found TRUE)
set(alpha_wwise_library_files "")
if(NOT WWISESDK OR NOT WWISE_INCLUDE_DIR)
    set(alpha_wwise_found FALSE)
endif()
foreach(library IN LISTS alpha_wwise_libraries)
    find_library(WWISE_${library}_LIBRARY NAMES ${library} HINTS ${alpha_wwise_library_dirs} NO_DEFAULT_PATH)
    if(NOT WWISE_${library}_LIBRARY)
        set(alpha_wwise_found FALSE)
    endif()
    list(APPEND alpha_wwise_library_files "${WWISE_${library}_LIBRARY}")
endforeach()

if(NOT alpha_wwise_found)
    message(STATUS "Wwise plugin: no Wwise SDK found (set WWISESDK to the SDK directory holding include/); "
        "the plugin is empty and the engine's mixer plays")
    alpha_add_plugin(${ALPHA_PLUGIN_NAME})
    return()
endif()
if(NOT "audio" IN_LIST ALPHAENGINE_FEATURES)
    message(STATUS "Wwise plugin: the engine is built without audio; the plugin is empty")
    alpha_add_plugin(${ALPHA_PLUGIN_NAME})
    return()
endif()
message(STATUS "Wwise plugin: Wwise SDK at ${WWISESDK}")

alpha_add_plugin(${ALPHA_PLUGIN_NAME}
    SOURCES src/wwise_middleware.cpp
    REGISTER alpha_wwise::register_plugin
    FEATURES audio)
target_include_directories(alpha_plugin_${ALPHA_PLUGIN_NAME} SYSTEM PRIVATE "${WWISE_INCLUDE_DIR}")
# The Release libraries leave out the authoring tool's communication.
target_compile_definitions(alpha_plugin_${ALPHA_PLUGIN_NAME} PRIVATE AK_OPTIMIZED)
# The static libraries refer to one another, which a GNU-style linker
# resolves only when it scans them again, as a group.
if(CMAKE_SYSTEM_NAME STREQUAL "Linux")
    list(JOIN alpha_wwise_library_files "," alpha_wwise_group)
    target_link_libraries(alpha_plugin_${ALPHA_PLUGIN_NAME} PRIVATE "$<LINK_GROUP:RESCAN,${alpha_wwise_group}>")
else()
    target_link_libraries(alpha_plugin_${ALPHA_PLUGIN_NAME} PRIVATE ${alpha_wwise_library_files})
endif()
# The system libraries the sound engine's output and threads use.
if(WIN32)
    target_link_libraries(alpha_plugin_${ALPHA_PLUGIN_NAME} PRIVATE ws2_32 winmm dxguid)
elseif(APPLE)
    target_link_libraries(alpha_plugin_${ALPHA_PLUGIN_NAME} PRIVATE
        "-framework AudioToolbox" "-framework CoreAudio" "-framework AudioUnit" "-framework CoreFoundation")
else()
    find_package(Threads REQUIRED)
    target_link_libraries(alpha_plugin_${ALPHA_PLUGIN_NAME} PRIVATE Threads::Threads dl)
endif()
