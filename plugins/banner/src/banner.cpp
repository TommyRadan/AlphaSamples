// SPDX-License-Identifier: MIT
// Copyright (c) 2015-2026 Tomislav Radanovic

/**
 * @file banner.cpp
 * @brief The banner plugin's code (see ../CMakeLists.txt): its settings section, @c banner, and its game module,
 *        @c banner, which builds the plugin's UI document (banner:/ui/banner.ui.json, the plugin's own content) at
 *        the top of the screen with the text of the section, both offered by the plugin's registration function,
 *        which every game that names the plugin calls (alpha_add_game(... PLUGINS banner)).
 *
 * The section's fields resolve as the engine's settings do, each layer overriding the one before: the defaults
 * below, a project's @c "settings": {"banner": {...}}, the user's settings.json, the environment
 * (@c ALPHAENGINE_BANNER_TEXT) and the command line (@c --banner-text).
 */

#include <alpha/alpha.hpp>

#include <cstdint>
#include <optional>
#include <string>

namespace
{
    /** @brief The banner plugin's settings section. */
    struct banner_settings
    {
        /** @brief The text the banner shows. */
        std::string text{"A plugin's banner"};

        /** @brief The opacity of the banner's text, from 0 (hidden) to 1. */
        float opacity{1.0f};
    };

    banner_settings g_settings;

    /** @brief The plugin's UI document, read under the plugin's name. */
    constexpr const char* k_document = "banner:/ui/banner.ui.json";
} // namespace

GAME_MODULE(banner)
{
    std::string error;
    const std::optional<alpha::ui::document> document = alpha::load_ui_document(k_document, error);
    if (!document.has_value())
    {
        LOG_ERR("Banner: %s could not be read: %s", k_document, error.c_str());
        return;
    }
    const alpha::ui_instance banner = alpha::instantiate_ui(scene, nullptr, *document);
    if (auto* label = banner.element_as<alpha::ui::label>("text"); label != nullptr)
    {
        label->set_text(g_settings.text);
        alpha::color color = label->get_color();
        color.a = static_cast<std::uint8_t>(static_cast<float>(color.a) * g_settings.opacity);
        label->set_color(color);
    }
    LOG_INF("Banner: \"%s\" from %s", g_settings.text.c_str(), k_document);
}

namespace banner
{
    /**
     * @brief The plugin's registration function (alpha_add_plugin(... REGISTER)): offers its game module and its
     *        settings section to @p application.
     */
    void register_plugin(alpha::application& application)
    {
        register_banner_module(application.modules());
        alpha::settings_section& section = application.add_settings("banner");
        section.add_text("text", g_settings.text)
            .with_env("ALPHAENGINE_BANNER_TEXT")
            .with_cli("--banner-text")
            .with_help("the text the banner plugin shows");
        section.add_number("opacity", g_settings.opacity, 0.0f, 1.0f);
    }
} // namespace banner
