// SPDX-License-Identifier: MIT
// Copyright (c) 2015-2026 Tomislav Radanovic

/**
 * @file library.cpp
 * @brief The entry point of AlphaSamplesGameplay, the game module library of
 *        the native sample's modules under src/: it offers every one of them
 *        to the application that loads it (with the shared engine) or links
 *        it in (with the static engine), by name.
 *
 * A project names the library in its module_libraries and the modules it
 * installs in its modules (projects/), so choosing a sample needs no build
 * change; a module that is not registered here cannot be installed.
 */

#include <alpha/config.hpp>
#include <alpha/module.hpp>

// Defined by each module's GAME_MODULE(name) (alpha/module.hpp).
void register_custom_material_demo_module(alpha::game_module_registry& registry);
#if ALPHA_WITH_PHYSICS
void register_native_sample_module(alpha::game_module_registry& registry);
#endif
void register_post_tint_demo_module(alpha::game_module_registry& registry);
void register_save_game_demo_module(alpha::game_module_registry& registry);

ALPHA_GAME_MODULE_LIBRARY(AlphaSamplesGameplay)
{
    register_custom_material_demo_module(registry);
#if ALPHA_WITH_PHYSICS
    register_native_sample_module(registry);
#endif
    register_post_tint_demo_module(registry);
    register_save_game_demo_module(registry);
}
