// SPDX-License-Identifier: MIT
// Copyright (c) 2015-2026 Tomislav Radanovic

#include <alpha/assets.hpp>
#include <alpha/components.hpp>
#include <alpha/log.hpp>
#include <alpha/math.hpp>
#include <alpha/module.hpp>
#include <alpha/rendering.hpp>
#include <alpha/scene.hpp>

#include <cmath>
#include <cstddef>
#include <iterator>
#include <memory>
#include <optional>
#include <string>
#include <utility>

// A material type the game defines without touching the engine: the
// "rim_scroll" template, a base colour times a scrolling pattern plus a
// rim light, registered from this module with a shader that is an asset
// of the game's content (content/shaders/demo/rim_scroll.hlsl, both
// stages), found through its GUID in the asset database. Five objects each draw
// with an instance of their own: different colours and rim settings, the
// pattern on some of them, scrolling on some of those, and one whose rim
// colour a behaviour animates by writing the parameter every frame.

namespace
{
    // The shader asset, both stages in one file, by the GUID in its meta
    // file: a rename or a move keeps it found.
    constexpr const char* shader_guid = "89903df6455cc1637d12f1e910360a18";

    // Where it is when the database cannot say (no database installed).
    constexpr const char* shader_fallback_path = "demo/rim_scroll.hlsl";

    // The shader-library path of the shader asset with @p guid_text: its
    // content path without the leading "shaders/", or @p fallback.
    std::string shader_path(const alpha::engine_services& services, const char* guid_text, const char* fallback)
    {
        const std::optional<alpha::guid> id = alpha::guid::parse(guid_text);
        if (services.asset_database != nullptr && id.has_value())
        {
            if (const std::optional<std::string> path = services.asset_database->path_of(*id))
            {
                const std::string_view prefix = alpha::gpu::shader_library::asset_directory;
                if (path->compare(0, prefix.size(), prefix) == 0)
                {
                    return path->substr(prefix.size());
                }
            }
        }
        return fallback;
    }

    alpha::material_template_descriptor rim_scroll_descriptor(const alpha::engine_services& services)
    {
        using alpha::material_parameter_type;
        alpha::material_template_descriptor descriptor{};
        descriptor.name = "rim_scroll";
        descriptor.vertex_shader.path = shader_path(services, shader_guid, shader_fallback_path);
        descriptor.fragment_shader.path = descriptor.vertex_shader.path;
        descriptor.required_vertex_format = alpha::vertex_format::position_uv_normal;
        descriptor.parameters = {
            {"base_color", material_parameter_type::float4, {0.8f, 0.8f, 0.8f, 1.0f}},
            {"rim_color", material_parameter_type::float4, {0.3f, 0.6f, 1.0f, 1.0f}},
            {"rim_power", material_parameter_type::float1, {3.0f, 0.0f, 0.0f, 0.0f}},
            {"scroll_speed", material_parameter_type::float2, {0.25f, 0.0f, 0.0f, 0.0f}},
        };
        descriptor.keywords = {"USE_PATTERN", "SCROLL"};
        descriptor.textures = {{"pattern", alpha::gpu::texture_dimension::d2, "USE_PATTERN"}};
        // The variants the objects below use, compiled as the template
        // registers rather than on their first draw.
        descriptor.prewarm = {{"USE_PATTERN"}, {"USE_PATTERN", "SCROLL"}};
        return descriptor;
    }

    // The ball whose rim the owner pulses.
    constexpr const char* pulsing_ball_name = "rim_scroll_pulse";

    // Pulses the rim colour of one of the demo's balls, its node's child of
    // that name, by writing the ball's material parameter every frame. The
    // balls' mesh components own their materials, which the engine shares,
    // so a reload of the module library takes this behaviour out and puts it
    // back with its time, and it finds the ball again as it is enabled.
    struct rim_scroll_owner final : alpha::behavior
    {
        static void reflect(alpha::type_builder<rim_scroll_owner>& type)
        {
            type.field("time", &rim_scroll_owner::m_time);
        }

        void on_enable() override
        {
            m_pulsing = nullptr;
            for (alpha::node* child : owner().children())
            {
                if (child != nullptr && child->name() == alpha::string_id{pulsing_ball_name})
                {
                    if (const auto* mesh = child->get_component<alpha::mesh_component>())
                    {
                        m_pulsing = mesh->owned_material().get();
                    }
                }
            }
        }

        void on_update(double delta_time) override
        {
            m_time += static_cast<float>(delta_time);
            if (m_pulsing != nullptr)
            {
                const float wave = 0.5f + 0.5f * std::sin(m_time * 2.0f);
                (void)m_pulsing->set_vector("rim_color", alpha::math::vec4{1.0f, 0.3f + 0.5f * wave, 0.1f, 1.0f});
            }
        }

    private:
        alpha::material* m_pulsing{nullptr};
        float m_time{0.0f};
    };
} // namespace

REFLECT_TYPES()
{
    registry.register_behavior<rim_scroll_owner>("custom_material_demo_rim_scroll");
}

GAME_MODULE(custom_material_demo)
{
    alpha::material_library& materials = services.renderer->materials();
    if (materials.register_template(rim_scroll_descriptor(services)) == nullptr)
    {
        // Logged by the library, with the reason.
        return;
    }

    alpha::node& demo = scene.create_node("custom_material_demo");
    std::shared_ptr<alpha::texture_asset> pattern = services.assets->load_texture("textures/crate.png");

    // One object per instance: position, base colour, rim colour and power,
    // and whether it shows the pattern and scrolls it.
    struct object
    {
        alpha::math::vec3 position;
        alpha::color base;
        alpha::color rim;
        float rim_power;
        bool pattern;
        bool scroll;
    };
    const object objects[] = {
        {{6.0f, -4.5f, 0.0f}, {200, 200, 210, 255}, {80, 160, 255, 255}, 2.0f, false, false},
        {{6.0f, -2.25f, 0.0f}, {255, 255, 255, 255}, {255, 255, 255, 255}, 4.0f, true, false},
        {{6.0f, 0.0f, 0.0f}, {255, 230, 200, 255}, {255, 120, 40, 255}, 1.5f, true, true},
        {{6.0f, 2.25f, 0.0f}, {120, 220, 140, 255}, {40, 255, 120, 255}, 3.0f, false, false},
        {{6.0f, 4.5f, 0.0f}, {90, 90, 110, 255}, {255, 200, 60, 255}, 2.5f, true, true},
    };
    auto sphere = services.assets->get_or_create_mesh(alpha::mesh_generators::sphere{});
    for (std::size_t i = 0; i < std::size(objects); ++i)
    {
        const object& spec = objects[i];
        std::shared_ptr<alpha::material> material = materials.create_shared_material("rim_scroll");
        (void)material->set_color("base_color", spec.base);
        (void)material->set_color("rim_color", spec.rim);
        (void)material->set_float("rim_power", spec.rim_power);
        if (spec.pattern && pattern != nullptr)
        {
            (void)material->set_texture("pattern", pattern);
        }
        (void)material->set_keyword("SCROLL", spec.scroll);
        // The last ball's rim pulses.
        const bool pulses = i + 1 == std::size(objects);
        alpha::node& ball = scene.create_node(pulses ? alpha::string_id{pulsing_ball_name} : alpha::string_id{}, &demo);
        ball.transform.set_position(spec.position);
        ball.add_component(alpha::mesh_component{std::move(material), sphere});
    }
    // Added once the balls are there, so it finds the one it pulses as it is enabled.
    alpha::add_behavior<rim_scroll_owner>(demo);
}
