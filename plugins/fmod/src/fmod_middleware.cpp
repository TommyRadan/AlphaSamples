// SPDX-License-Identifier: MIT
// Copyright (c) 2015-2026 Tomislav Radanovic

/**
 * @file fmod_middleware.cpp
 * @brief The FMOD plugin's code (see ../CMakeLists.txt): an audio middleware over the FMOD Studio API
 *        (@c alpha::audio_middleware, runtime/audio_middleware.hpp), offered to the application as @c "fmod", and its
 *        settings section, @c fmod. A project plays through it with @c "settings": {"audio_middleware": {"name":
 *        "fmod"}}; the engine's mixer then opens no device, and the scene's @c audio_event components play FMOD
 *        events (@c "event:/Ambience/Country") through it.
 *
 * The section:
 * - @c banks: the banks loaded as FMOD comes up, comma-separated (@c "Master.bank, Master.strings.bank"), in order;
 *   the strings bank is what lets an event be named by its path. Each is a VFS path (a game's content, cooked as an
 *   @c audio_bank asset), else a file in @c bank_directory.
 * - @c bank_directory: a directory on disk a bank is read from when the content has none of that path; by default
 *   the FMOD Studio API's example banks, where the build found the SDK (@c ALPHA_FMOD_EXAMPLE_MEDIA), so the
 *   examples' events play with no bank in the game's content. A cooked or packaged game ships its banks in its
 *   content instead.
 * - @c max_channels: FMOD's virtual voices.
 * - @c pause_with_game: whether every event pauses while the game's time scale is 0.
 */

#include <alpha/alpha.hpp>

#include <cstddef>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <functional>
#include <memory>
#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

#include <fmod_errors.h>
#include <fmod_studio.hpp>

#ifndef ALPHA_FMOD_EXAMPLE_MEDIA
#define ALPHA_FMOD_EXAMPLE_MEDIA ""
#endif

namespace
{
    /** @brief The plugin's settings section, @c fmod (see the file notes). */
    struct fmod_settings
    {
        std::string banks{"Master.bank, Master.strings.bank"};
        std::string bank_directory{ALPHA_FMOD_EXAMPLE_MEDIA};
        unsigned int max_channels{512};
        bool pause_with_game{true};
    };

    fmod_settings g_settings;

    /** @brief @p text's comma-separated entries, each without the spaces around it; empty ones dropped. */
    std::vector<std::string> split_list(std::string_view text)
    {
        std::vector<std::string> entries;
        while (!text.empty())
        {
            const std::size_t comma = text.find(',');
            std::string_view entry = text.substr(0, comma);
            text = comma == std::string_view::npos ? std::string_view{} : text.substr(comma + 1);
            while (!entry.empty() && (entry.front() == ' ' || entry.front() == '\t'))
            {
                entry.remove_prefix(1);
            }
            while (!entry.empty() && (entry.back() == ' ' || entry.back() == '\t'))
            {
                entry.remove_suffix(1);
            }
            if (!entry.empty())
            {
                entries.emplace_back(entry);
            }
        }
        return entries;
    }

    /** @brief Reads the whole file at @p file into @p bytes; false when it cannot, or it is empty. */
    bool read_disk_file(const std::filesystem::path& file, std::vector<std::byte>& bytes)
    {
        std::ifstream stream(file, std::ios::binary | std::ios::ate);
        if (!stream)
        {
            return false;
        }
        const std::streamoff size = stream.tellg();
        if (size <= 0)
        {
            return false;
        }
        bytes.resize(static_cast<std::size_t>(size));
        stream.seekg(0);
        return static_cast<bool>(stream.read(reinterpret_cast<char*>(bytes.data()), size));
    }

    /** @brief @p result as a line of the log. */
    const char* describe(FMOD_RESULT result)
    {
        return FMOD_ErrorString(result);
    }

    /**
     * @brief A vector of the engine's world frame (+X forward, +Y left, +Z up, right-handed) in FMOD's default one
     *        (+X right, +Y up, +Z forward, left-handed).
     */
    FMOD_VECTOR to_fmod(const alpha::math::vec3& v)
    {
        return FMOD_VECTOR{-v.y, v.z, v.x};
    }

    FMOD_3D_ATTRIBUTES to_fmod(const alpha::audio_3d_attributes& attributes)
    {
        FMOD_3D_ATTRIBUTES converted{};
        converted.position = to_fmod(attributes.position);
        converted.velocity = to_fmod(attributes.velocity);
        converted.forward = to_fmod(attributes.forward);
        converted.up = to_fmod(attributes.up);
        return converted;
    }

    /** @brief The engine's audio middleware over FMOD Studio. */
    class fmod_middleware final : public alpha::audio_middleware
    {
    public:
        ~fmod_middleware() override
        {
            quit();
        }

        std::string_view name() const override
        {
            return "fmod";
        }

        bool init(const alpha::audio_middleware_context& context, std::string& error) override
        {
            m_read_file = context.read_file;
            FMOD_RESULT result = FMOD::Studio::System::create(&m_system);
            if (result != FMOD_OK)
            {
                error = std::string{"FMOD::Studio::System::create: "} + describe(result);
                m_system = nullptr;
                return false;
            }
            result = m_system->initialize(
                static_cast<int>(g_settings.max_channels), FMOD_STUDIO_INIT_NORMAL, FMOD_INIT_NORMAL, nullptr);
            if (result != FMOD_OK)
            {
                error = std::string{"FMOD::Studio::System::initialize: "} + describe(result);
                m_system->release();
                m_system = nullptr;
                return false;
            }
            unsigned int version = 0;
            FMOD::System* core = nullptr;
            if (m_system->getCoreSystem(&core) == FMOD_OK && core != nullptr && core->getVersion(&version) == FMOD_OK)
            {
                LOG_INF("FMOD: Studio %x.%02x.%02x up, %u virtual voices",
                        version >> 16,
                        (version >> 8) & 0xff,
                        version & 0xff,
                        g_settings.max_channels);
            }
            for (const std::string& bank : split_list(g_settings.banks))
            {
                load_bank(bank);
            }
            return true;
        }

        void quit() override
        {
            if (m_system == nullptr)
            {
                return;
            }
            for (auto& [handle, instance] : m_instances)
            {
                instance->release();
            }
            m_instances.clear();
            m_banks.clear();
            // Releasing the system unloads its banks and releases what is left.
            m_system->release();
            m_system = nullptr;
            LOG_INF("FMOD: down");
        }

        bool load_bank(std::string_view path) override
        {
            const std::string key{path};
            if (m_banks.contains(key))
            {
                return true;
            }
            std::vector<std::byte> bytes;
            if (!read_bank(key, bytes))
            {
                return false;
            }
            FMOD::Studio::Bank* bank = nullptr;
            // FMOD copies the bytes (FMOD_STUDIO_LOAD_MEMORY), so they go when this returns.
            const FMOD_RESULT result = m_system->loadBankMemory(reinterpret_cast<const char*>(bytes.data()),
                                                                static_cast<int>(bytes.size()),
                                                                FMOD_STUDIO_LOAD_MEMORY,
                                                                FMOD_STUDIO_LOAD_BANK_NORMAL,
                                                                &bank);
            if (result != FMOD_OK)
            {
                LOG_ERR("FMOD: the bank %s did not load: %s", key.c_str(), describe(result));
                return false;
            }
            m_banks.emplace(key, bank);
            LOG_INF("FMOD: loaded the bank %s", key.c_str());
            return true;
        }

        void unload_bank(std::string_view path) override
        {
            const auto found = m_banks.find(std::string{path});
            if (found == m_banks.end())
            {
                return;
            }
            found->second->unload();
            m_banks.erase(found);
        }

        alpha::audio_event_handle create_event(std::string_view event) override
        {
            const std::string path{event};
            FMOD::Studio::EventDescription* description = nullptr;
            FMOD_RESULT result = m_system->getEvent(path.c_str(), &description);
            if (result != FMOD_OK)
            {
                LOG_WRN("FMOD: no loaded bank has the event %s: %s", path.c_str(), describe(result));
                return 0;
            }
            FMOD::Studio::EventInstance* instance = nullptr;
            result = description->createInstance(&instance);
            if (result != FMOD_OK)
            {
                LOG_WRN("FMOD: no instance of the event %s: %s", path.c_str(), describe(result));
                return 0;
            }
            const alpha::audio_event_handle handle = m_next_handle++;
            m_instances.emplace(handle, instance);
            return handle;
        }

        void start_event(alpha::audio_event_handle handle) override
        {
            if (FMOD::Studio::EventInstance* instance = find(handle))
            {
                instance->start();
            }
        }

        void stop_event(alpha::audio_event_handle handle, bool allow_fadeout) override
        {
            if (FMOD::Studio::EventInstance* instance = find(handle))
            {
                instance->stop(allow_fadeout ? FMOD_STUDIO_STOP_ALLOWFADEOUT : FMOD_STUDIO_STOP_IMMEDIATE);
            }
        }

        void release_event(alpha::audio_event_handle handle) override
        {
            const auto found = m_instances.find(handle);
            if (found == m_instances.end())
            {
                return;
            }
            // A released instance plays out its stop and is freed by FMOD.
            found->second->stop(FMOD_STUDIO_STOP_IMMEDIATE);
            found->second->release();
            m_instances.erase(found);
            m_paused.erase(handle);
        }

        bool is_event_playing(alpha::audio_event_handle handle) const override
        {
            const auto found = m_instances.find(handle);
            if (found == m_instances.end())
            {
                return false;
            }
            FMOD_STUDIO_PLAYBACK_STATE state = FMOD_STUDIO_PLAYBACK_STOPPED;
            if (found->second->getPlaybackState(&state) != FMOD_OK)
            {
                return false;
            }
            return state != FMOD_STUDIO_PLAYBACK_STOPPED;
        }

        void set_event_paused(alpha::audio_event_handle handle, bool paused) override
        {
            if (FMOD::Studio::EventInstance* instance = find(handle))
            {
                if (paused)
                {
                    m_paused.insert(handle);
                }
                else
                {
                    m_paused.erase(handle);
                }
                instance->setPaused(paused || m_game_paused);
            }
        }

        void set_event_volume(alpha::audio_event_handle handle, float volume) override
        {
            if (FMOD::Studio::EventInstance* instance = find(handle))
            {
                instance->setVolume(volume);
            }
        }

        void set_event_3d_attributes(alpha::audio_event_handle handle,
                                     const alpha::audio_3d_attributes& attributes) override
        {
            if (FMOD::Studio::EventInstance* instance = find(handle))
            {
                const FMOD_3D_ATTRIBUTES converted = to_fmod(attributes);
                instance->set3DAttributes(&converted);
            }
        }

        void set_event_parameter(alpha::audio_event_handle handle, std::string_view parameter, float value) override
        {
            FMOD::Studio::EventInstance* instance = find(handle);
            if (instance == nullptr)
            {
                return;
            }
            const std::string name{parameter};
            const FMOD_RESULT result = instance->setParameterByName(name.c_str(), value);
            if (result != FMOD_OK && m_reported_parameters.insert(name).second)
            {
                LOG_WRN("FMOD: the parameter %s cannot be set: %s", name.c_str(), describe(result));
            }
        }

        void set_global_parameter(std::string_view parameter, float value) override
        {
            const std::string name{parameter};
            const FMOD_RESULT result = m_system->setParameterByName(name.c_str(), value);
            if (result != FMOD_OK && m_reported_parameters.insert(name).second)
            {
                LOG_WRN("FMOD: the global parameter %s cannot be set: %s", name.c_str(), describe(result));
            }
        }

        void set_listener(const alpha::audio_3d_attributes& attributes) override
        {
            const FMOD_3D_ATTRIBUTES converted = to_fmod(attributes);
            m_system->setListenerAttributes(0, &converted);
        }

        void update(double real_delta_seconds, double time_scale) override
        {
            (void)real_delta_seconds;
            const bool game_paused = g_settings.pause_with_game && time_scale == 0.0;
            if (game_paused != m_game_paused)
            {
                m_game_paused = game_paused;
                for (auto& [handle, instance] : m_instances)
                {
                    instance->setPaused(game_paused || m_paused.contains(handle));
                }
            }
            const FMOD_RESULT result = m_system->update();
            if (result != FMOD_OK && !m_reported_update)
            {
                m_reported_update = true;
                LOG_ERR("FMOD: the update failed: %s", describe(result));
            }
        }

    private:
        FMOD::Studio::EventInstance* find(alpha::audio_event_handle handle) const
        {
            const auto found = m_instances.find(handle);
            return found != m_instances.end() ? found->second : nullptr;
        }

        /** @brief A bank's bytes: from the content (the VFS), else from the bank directory on disk. */
        bool read_bank(const std::string& path, std::vector<std::byte>& bytes)
        {
            std::string error;
            if (m_read_file && m_read_file(path, bytes, error))
            {
                return true;
            }
            if (!g_settings.bank_directory.empty() &&
                read_disk_file(std::filesystem::path{g_settings.bank_directory} / path, bytes))
            {
                return true;
            }
            LOG_ERR("FMOD: the bank %s is neither in the content (%s) nor in the bank directory '%s'",
                    path.c_str(),
                    error.c_str(),
                    g_settings.bank_directory.c_str());
            return false;
        }

        FMOD::Studio::System* m_system{nullptr};
        std::function<bool(std::string_view, std::vector<std::byte>&, std::string&)> m_read_file;
        std::unordered_map<std::string, FMOD::Studio::Bank*> m_banks;
        std::unordered_map<alpha::audio_event_handle, FMOD::Studio::EventInstance*> m_instances;
        std::unordered_set<alpha::audio_event_handle> m_paused;
        std::unordered_set<std::string> m_reported_parameters;
        alpha::audio_event_handle m_next_handle{1};
        bool m_game_paused{false};
        bool m_reported_update{false};
    };
} // namespace

namespace alpha_fmod
{
    /**
     * @brief The plugin's registration function (alpha_add_plugin(... REGISTER)): the middleware, offered as
     *        @c "fmod", and the settings section @c fmod.
     */
    void register_plugin(alpha::application& application)
    {
        application.add_audio_middleware("fmod", [] { return std::make_unique<fmod_middleware>(); });
        alpha::settings_section& section = application.add_settings("fmod");
        section.add_text("banks", g_settings.banks)
            .with_env("ALPHAENGINE_FMOD_BANKS")
            .with_cli("--fmod-banks")
            .with_help("  --fmod-banks <list>      FMOD banks loaded as it comes up, comma-separated\n");
        section.add_text("bank_directory", g_settings.bank_directory)
            .with_env("ALPHAENGINE_FMOD_BANK_DIRECTORY")
            .with_cli("--fmod-bank-directory")
            .with_help("  --fmod-bank-directory <dir> directory a bank the content lacks is read from\n");
        section.add_count("max_channels", g_settings.max_channels, 1, 4095);
        section.add_flag("pause_with_game", g_settings.pause_with_game);
    }
} // namespace alpha_fmod
