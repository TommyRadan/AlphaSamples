# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

# The banner plugin, the reference plugin of the engine's plugin format
# (alpha/cmake/plugins.cmake): a directory with a manifest
# (alpha_plugin.json) that a game names in alpha_add_game(... PLUGINS
# banner). Its code is a static library of one source, src/banner.cpp,
# with the plugin's registration function, which offers the game module
# `banner` and the settings section `banner`; its content (content/) is
# read under the plugin's name, banner:/<path>, mounted from here in a
# build and cooked into the game's content in its package. It uses none of
# the engine's optional features.
alpha_add_plugin(${ALPHA_PLUGIN_NAME}
    SOURCES src/banner.cpp
    REGISTER banner::register_plugin
    FEATURES)
