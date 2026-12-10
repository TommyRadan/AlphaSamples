// SPDX-License-Identifier: MIT
// Copyright (c) 2015-2026 Tomislav Radanovic

/**
 * @file native_sample_module.cpp
 * @brief The native sample's gameplay: what a game writes in C++ against the
 *        public API (<alpha/...>), beside the scene files and Lua scripts
 *        the other projects run on.
 *
 * Crates rain onto a pad and pile up; a spinning beacon hangs above them, and
 * a probe sweeps a circle over the pile, a marker showing what it sees first
 * straight below. It shows the four ways native gameplay plugs in:
 *
 * - a **behaviour**, @c crate_rain: game logic on a node with lifecycle
 *   hooks, which spawns a crate with a dynamic rigidbody every so often and
 *   keeps the newest few;
 * - a **component**, @c spin: plain data on a node, with no logic of its own;
 * - a **system**, @c native_sample_probe: a function of the frame on the
 *   scheduler's update stage, which turns every @c spin node by its rate and
 *   moves the probe, and which the behaviour @c probe_owner registers and
 *   keeps;
 * - a **physics query**: the probe's raycast down through the physics world,
 *   which places the marker on the first body it hits.
 *
 * The project's startup scene (content/scenes/native_sample.scene.json)
 * holds the fly camera and quitting on Escape, as Lua scripts; this module
 * builds the rest when the project installs it.
 *
 * Its types are registered by name with their state, and the engine makes
 * the lights and materials the scene keeps, so a tools build on the shared
 * engine reloads the module's library while the sample runs (src/CLAUDE.md).
 */

#include <alpha/assets.hpp>
#include <alpha/components.hpp>
#include <alpha/log.hpp>
#include <alpha/math.hpp>
#include <alpha/module.hpp>
#include <alpha/physics.hpp>
#include <alpha/rendering.hpp>
#include <alpha/scene.hpp>

#include <array>
#include <cmath>
#include <cstddef>
#include <memory>
#include <optional>
#include <utility>
#include <vector>

namespace
{
    namespace math = alpha::math;

#ifndef ALPHA_SAMPLES_NEXT_BUILD
#define ALPHA_SAMPLES_NEXT_BUILD 0
#endif

    // How many times faster the crates fall than the period says: twice in
    // the second build the reload check swaps in (src/CMakeLists.txt).
    constexpr int rain_speed = ALPHA_SAMPLES_NEXT_BUILD != 0 ? 2 : 1;

    // Where the pile stands: the centre of the pad, on the ground.
    constexpr math::vec3 pad_centre{6.0f, 0.0f, -1.5f};

    // The crates' box, by its asset-cache key's shape: the bootstrap and a
    // reloaded crate_rain fetch the same shared mesh.
    constexpr alpha::mesh_generators::box crate_box{.width = 0.5f, .height = 0.5f, .depth = 0.5f};

    // A standard material instance of the sample's own, shared by everything
    // that draws with it. The engine makes the shared pointer, so the
    // material outlives a reload of the module library that asked for it.
    std::shared_ptr<alpha::material> make_material(alpha::renderer& renderer, const alpha::color& base, float roughness)
    {
        std::shared_ptr<alpha::standard_material> material =
            renderer.materials().create_shared_material_as<alpha::standard_material>("standard");
        material->set_base_color(base);
        material->set_roughness(roughness);
        return material;
    }

    /** @brief Turns its node about the world up axis at @ref rate radians a second; the probe system does it. */
    struct spin
    {
        float rate{1.0f};
        float angle{0.0f};
    };

    /**
     * @brief Spawns a crate above the pad every @ref m_period seconds of game
     *        time, at a point of a spiral, and keeps the newest
     *        @ref m_max_crates, destroying the oldest.
     *
     * Its counters are registered fields, so a reload of the module library
     * carries them across; the mesh and the paint, which have no data form,
     * and the crates it keeps are found again as it is enabled.
     */
    struct crate_rain final : alpha::behavior
    {
        static void reflect(alpha::type_builder<crate_rain>& type)
        {
            type.field("period", &crate_rain::m_period)
                .field("max_crates", &crate_rain::m_max_crates)
                .field("spawned", &crate_rain::m_spawned)
                .field("until_next", &crate_rain::m_until_next);
        }

        void on_enable() override
        {
            LOG_INF("native sample crate rain: speed %d, spawned %d", rain_speed, m_spawned);
#if ALPHA_SAMPLES_NEXT_BUILD
            // The second build lays its image out unlike the first, so code
            // the reload leaves behind in the first is not found at the same
            // addresses in the second by chance.
            static const std::array<char, std::size_t{1} << 20> layout_shift{1};
            const char* volatile shifted = layout_shift.data();
            (void)shifted;
#endif
            if (m_mesh == nullptr)
            {
                m_mesh = services().assets->get_or_create_mesh(crate_box);
            }
            if (m_paint == nullptr)
            {
                m_paint = make_material(*services().renderer, alpha::color{230, 126, 34, 255}, 0.6f);
            }
            // The crates this behaviour spawned before a reload are its
            // node's children of that name, oldest first.
            if (m_crates.empty())
            {
                for (alpha::node* child : owner().children())
                {
                    if (child != nullptr && child->name() == alpha::string_id{"crate"})
                    {
                        m_crates.push_back(child->handle());
                    }
                }
            }
        }

        void on_fixed_update(double delta_time) override
        {
            m_until_next -= delta_time;
            if (m_until_next > 0.0)
            {
                return;
            }
            m_until_next = m_period / rain_speed;
            alpha::scene* scene = owner().scene();
            if (scene == nullptr)
            {
                return;
            }
            // Creating a node and its components from a hook is not deferred: the crate falls from the next step.
            const float angle = 2.4f * static_cast<float>(m_spawned);
            const float radius = 0.4f + 0.3f * static_cast<float>(m_spawned % 5);
            alpha::node& crate = scene->create_node(alpha::string_id{"crate"}, &owner());
            crate.transform.set_position(pad_centre +
                                         math::vec3{radius * std::cos(angle), radius * std::sin(angle), 5.0f});
            crate.transform.set_rotation(math::vec3{angle, 0.5f * angle, 0.0f});
            crate.add_component(alpha::mesh_component{m_paint, m_mesh});
            crate.add_component(alpha::rigidbody_component{alpha::physics::body_type::dynamic_body, 1.0f});
            m_crates.push_back(crate.handle());
            ++m_spawned;

            while (m_crates.size() > static_cast<std::size_t>(m_max_crates))
            {
                // Destroying a node from a hook goes through the scene's deferred commands.
                if (alpha::node* oldest = m_crates.front().get())
                {
                    scene->destroy_node(*oldest);
                }
                m_crates.erase(m_crates.begin());
            }
        }

    private:
        std::shared_ptr<alpha::mesh_asset> m_mesh;
        std::shared_ptr<alpha::material> m_paint;
        std::vector<alpha::node_handle> m_crates;
        int m_max_crates{16};
        int m_spawned{0};
        double m_period{0.5};
        double m_until_next{0.0};
    };

    /**
     * @brief Registers the sample's system while its node is enabled: each
     *        frame it turns every node with a @ref spin by its rate and
     *        sweeps the probe, whose raycast down places the marker, its
     *        node's child of that name, on what it sees first.
     *
     * The system goes in @c on_disable and comes back in @c on_enable, so a
     * reload of the module library runs the new build's system; the sweep
     * is a registered field, which the reload carries across.
     */
    struct probe_owner final : alpha::behavior
    {
        static void reflect(alpha::type_builder<probe_owner>& type)
        {
            type.field("sweep", &probe_owner::m_sweep);
        }

        void on_enable() override
        {
            m_probe = services().systems->add(
                alpha::stage::update, "native_sample_probe", [this](const alpha::frame_time& time) { step(time); });
        }

        void on_disable() override
        {
            m_probe = {};
        }

    private:
        alpha::node* marker()
        {
            for (alpha::node* child : owner().children())
            {
                if (child != nullptr && child->name() == alpha::string_id{"marker"})
                {
                    return child;
                }
            }
            return nullptr;
        }

        void step(const alpha::frame_time& time)
        {
            alpha::scene* scene = owner().scene();
            if (scene == nullptr)
            {
                return;
            }
            const auto delta = static_cast<float>(time.delta);
            scene->each<spin>(
                [delta](alpha::node& turned, spin& rate)
                {
                    rate.angle += rate.rate * delta;
                    turned.transform.set_rotation(math::vec3{0.0f, 0.0f, rate.angle});
                });

            // The probe sweeps a circle above the pad; the physics world sees the bodies as of its last step.
            m_sweep += 0.8f * delta;
            const math::vec3 origin = pad_centre + math::vec3{2.0f * std::cos(m_sweep), 2.0f * std::sin(m_sweep), 8.0f};
            alpha::node* found = marker();
            const alpha::physics::world* physics = services().physics;
            if (found == nullptr || physics == nullptr)
            {
                return;
            }
            const std::optional<alpha::physics::raycast_hit> hit =
                physics->raycast(math::ray{origin, math::vec3{0.0f, 0.0f, -1.0f}}, 20.0f);
            found->transform.set_position(hit.has_value() ? math::dvec3{hit->point} : math::dvec3{origin});
        }

        alpha::system_registration m_probe;
        float m_sweep{0.0f};
    };
} // namespace

// The sample's types by name, with what a reload of its module library
// carries across.
REFLECT_TYPES()
{
    registry.register_component<spin>("native_sample_spin").field("rate", &spin::rate).field("angle", &spin::angle);
    registry.register_behavior<crate_rain>("native_sample_crate_rain");
    registry.register_behavior<probe_owner>("native_sample_probe_owner");
}

GAME_MODULE(native_sample)
{
    alpha::renderer& renderer = *services.renderer;
    alpha::asset_cache& cache = *services.assets;
    alpha::node& sample = scene.create_node("native_sample");

    // The ground and the pad, static bodies: a collider alone, fitted to the box each draws.
    alpha::node& ground = scene.create_node("ground", &sample);
    ground.transform.set_position(pad_centre - math::vec3{0.0f, 0.0f, 0.1f});
    ground.add_component(alpha::mesh_component{
        make_material(renderer, alpha::color{170, 172, 178, 255}, 0.9f),
        cache.get_or_create_mesh(alpha::mesh_generators::box{.width = 24.0f, .height = 24.0f, .depth = 0.2f})});
    ground.add_component(alpha::collider_component{});

    alpha::node& pad = scene.create_node("pad", &sample);
    pad.transform.set_position(pad_centre + math::vec3{0.0f, 0.0f, 0.15f});
    pad.add_component(alpha::mesh_component{
        make_material(renderer, alpha::color{90, 100, 120, 255}, 0.6f),
        cache.get_or_create_mesh(alpha::mesh_generators::box{.width = 4.0f, .height = 4.0f, .depth = 0.3f})});
    pad.add_component(alpha::collider_component{});

    // The beacon: a component of data, turned by the sample's system.
    alpha::node& beacon = scene.create_node("beacon", &sample);
    beacon.transform.set_position(pad_centre + math::vec3{0.0f, 0.0f, 4.5f});
    beacon.add_component(alpha::mesh_component{
        make_material(renderer, alpha::color{240, 200, 80, 255}, 0.3f),
        cache.get_or_create_mesh(alpha::mesh_generators::box{.width = 1.6f, .height = 0.2f, .depth = 0.2f})});
    beacon.add_component(spin{.rate = 1.5f});

    // The marker the probe's raycast places.
    alpha::node& marker = scene.create_node("marker", &sample);
    marker.transform.set_scale(math::vec3{0.15f, 0.15f, 0.15f});
    marker.add_component(alpha::mesh_component{make_material(renderer, alpha::color{230, 60, 50, 255}, 0.4f),
                                               cache.get_or_create_mesh(alpha::mesh_generators::sphere{})});

    // The engine's factories make the lights, so they outlive a reload of
    // the module library too.
    auto ambient = alpha::ambient_light::create();
    ambient->intensity = 0.2f;
    scene.create_node("ambient", &sample).add_component(alpha::light_component{std::move(ambient)});
    auto sun_light = alpha::directional_light::create();
    sun_light->color = math::vec3{1.0f, 0.97f, 0.9f};
    sun_light->cast_shadow = true;
    alpha::node& sun = scene.create_node("sun", &sample);
    sun.look_at(sun.world_position() + math::vec3{1.0f, -0.4f, -0.6f});
    sun.add_component(alpha::light_component{std::move(sun_light)});

    alpha::add_behavior<crate_rain>(sample);
    alpha::add_behavior<probe_owner>(sample);
}
