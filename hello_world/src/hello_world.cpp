// SPDX-License-Identifier: MIT
// Copyright (c) 2015-2026 Tomislav Radanovic

/**
 * @file hello_world.cpp
 * @brief The game's native code: a game module, @c hello_world, which the project installs (project.json's
 *        @c modules) and which puts a lit sphere above the startup scene's cube, and the game's entry point, which
 *        offers the module to the application.
 *
 * A game written in Lua alone needs neither: leave this file out of the game's SOURCES and @c hello_world out of the
 * project's modules.
 */

#define LOG_CATEGORY "hello_world"

#include <alpha/application.hpp>
#include <alpha/assets.hpp>
#include <alpha/components.hpp>
#include <alpha/log.hpp>
#include <alpha/math.hpp>
#include <alpha/module.hpp>
#include <alpha/rendering.hpp>
#include <alpha/scene.hpp>

#include <memory>

GAME_MODULE(hello_world)
{
    LOG_INF("Hello, world");

    std::shared_ptr<alpha::phong_material> material =
        services.renderer->materials().create_material_as<alpha::phong_material>("phong");
    material->set_diffuse(alpha::color{230, 126, 34, 255});
    material->set_specular(alpha::color{255, 255, 255, 255});
    material->set_shininess(48.0f);

    alpha::node& sphere = scene.create_node("sphere");
    sphere.transform.set_position(alpha::math::vec3{0.0f, 0.0f, 1.5f});
    sphere.transform.set_scale(alpha::math::vec3{0.5f, 0.5f, 0.5f});
    sphere.add_component(
        alpha::mesh_component{material, services.assets->get_or_create_mesh(alpha::mesh_generators::sphere{})});
}

void app::register_modules(alpha::application& application)
{
    register_hello_world_module(application.modules());
}
