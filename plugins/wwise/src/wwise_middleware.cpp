// SPDX-License-Identifier: MIT
// Copyright (c) 2015-2026 Tomislav Radanovic

/**
 * @file wwise_middleware.cpp
 * @brief The Wwise plugin's code (see ../CMakeLists.txt): an audio middleware over the Wwise sound engine
 *        (@c alpha::audio_middleware, runtime/audio_middleware.hpp), offered to the application as @c "wwise", and
 *        its settings section, @c wwise. A project plays through it with @c "settings": {"audio_middleware":
 *        {"name": "wwise"}}; the scene's @c audio_event components then post Wwise events (@c "Play_Footsteps")
 *        through it.
 *
 * Each event instance is a Wwise game object of its own, registered as the instance is made and unregistered as it
 * is released, which the event is posted on: so an instance is placed, given its volume (the game object's output
 * volume to the listener) and its parameters (RTPCs on the game object) as an FMOD instance is. The listener is one
 * more game object, the default listener. Banks are loaded from memory (@c LoadBankMemoryCopy), read through the
 * engine's VFS, so the media they carry plays from a cooked archive as from loose content; media streamed from
 * separate @c .wem files needs a low-level I/O device, which this plugin does not set up.
 *
 * The section:
 * - @c banks: the banks loaded as Wwise comes up, comma-separated, in order; @c Init.bnk first, as Wwise requires.
 *   Each is a VFS path (a game's content, cooked as an @c audio_bank asset).
 * - @c stop_fade_ms: how long a stop that allows a fade-out takes, in milliseconds.
 * - @c pause_with_game: whether every event pauses while the game's time scale is 0.
 */

#include <alpha/alpha.hpp>

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

#include <AK/MusicEngine/Common/AkMusicEngine.h>
#include <AK/SoundEngine/Common/AkMemoryMgr.h>
#include <AK/SoundEngine/Common/AkMemoryMgrModule.h>
#include <AK/SoundEngine/Common/AkSoundEngine.h>
#include <AK/SoundEngine/Common/AkStreamMgrModule.h>
#include <AK/SoundEngine/Common/IAkStreamMgr.h>
// The codecs a bank's media is most often encoded in, linked in statically.
#include <AK/Plugin/AkOpusDecoderFactory.h>
#include <AK/Plugin/AkVorbisDecoderFactory.h>

namespace
{
    /** @brief The plugin's settings section, @c wwise (see the file notes). */
    struct wwise_settings
    {
        std::string banks{"Init.bnk"};
        unsigned int stop_fade_ms{200};
        bool pause_with_game{true};
    };

    wwise_settings g_settings;

    /** @brief The game object every event is heard from. */
    constexpr AkGameObjectID k_listener = 1;

    /** @brief The first game object an event instance gets; one apart from the listener's. */
    constexpr AkGameObjectID k_first_emitter = 100;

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

    /**
     * @brief Places @p object at @p attributes, from the engine's world frame (+X forward, +Y left, +Z up,
     *        right-handed) in Wwise's (+X right, +Y up, +Z forward, left-handed).
     */
    void place(AkGameObjectID object, const alpha::audio_3d_attributes& attributes)
    {
        AkSoundPosition position;
        position.SetPosition(-attributes.position.y, attributes.position.z, attributes.position.x);
        position.SetOrientation(-attributes.forward.y,
                                attributes.forward.z,
                                attributes.forward.x,
                                -attributes.up.y,
                                attributes.up.z,
                                attributes.up.x);
        AK::SoundEngine::SetPosition(object, position);
    }

    /** @brief The engine's audio middleware over the Wwise sound engine. */
    class wwise_middleware final : public alpha::audio_middleware
    {
    public:
        ~wwise_middleware() override
        {
            quit();
        }

        std::string_view name() const override
        {
            return "wwise";
        }

        bool init(const alpha::audio_middleware_context& context, std::string& error) override
        {
            m_read_file = context.read_file;
            AkMemSettings memory;
            AK::MemoryMgr::GetDefaultSettings(memory);
            if (AK::MemoryMgr::Init(&memory) != AK_Success)
            {
                error = "AK::MemoryMgr::Init failed";
                return false;
            }
            AkStreamMgrSettings streaming;
            AK::StreamMgr::GetDefaultSettings(streaming);
            if (AK::StreamMgr::Create(streaming) == nullptr)
            {
                error = "AK::StreamMgr::Create failed";
                AK::MemoryMgr::Term();
                return false;
            }
            AkInitSettings settings;
            AkPlatformInitSettings platform;
            AK::SoundEngine::GetDefaultInitSettings(settings);
            AK::SoundEngine::GetDefaultPlatformInitSettings(platform);
            if (AK::SoundEngine::Init(&settings, &platform) != AK_Success)
            {
                error = "AK::SoundEngine::Init failed (no audio device?)";
                AK::IAkStreamMgr::Get()->Destroy();
                AK::MemoryMgr::Term();
                return false;
            }
            AkMusicSettings music;
            AK::MusicEngine::GetDefaultInitSettings(music);
            if (AK::MusicEngine::Init(&music) != AK_Success)
            {
                LOG_WRN("Wwise: the music engine did not come up; interactive music will not play");
            }
            m_up = true;
            AK::SoundEngine::RegisterGameObj(k_listener, "alpha_listener");
            AK::SoundEngine::SetDefaultListeners(&k_listener, 1);
            LOG_INF("Wwise: sound engine up");
            for (const std::string& bank : split_list(g_settings.banks))
            {
                load_bank(bank);
            }
            return true;
        }

        void quit() override
        {
            if (!m_up)
            {
                return;
            }
            for (const auto& [handle, instance] : m_instances)
            {
                AK::SoundEngine::StopAll(instance.object);
                AK::SoundEngine::UnregisterGameObj(instance.object);
            }
            m_instances.clear();
            AK::SoundEngine::UnregisterGameObj(k_listener);
            for (const auto& [path, bank] : m_banks)
            {
                AK::SoundEngine::UnloadBank(bank, nullptr);
            }
            m_banks.clear();
            AK::MusicEngine::Term();
            AK::SoundEngine::Term();
            if (AK::IAkStreamMgr::Get() != nullptr)
            {
                AK::IAkStreamMgr::Get()->Destroy();
            }
            AK::MemoryMgr::Term();
            m_up = false;
            LOG_INF("Wwise: down");
        }

        bool load_bank(std::string_view path) override
        {
            const std::string key{path};
            if (m_banks.contains(key))
            {
                return true;
            }
            std::vector<std::byte> bytes;
            std::string error;
            if (!m_read_file || !m_read_file(key, bytes, error))
            {
                LOG_ERR("Wwise: the bank %s cannot be read: %s", key.c_str(), error.c_str());
                return false;
            }
            AkBankID bank = AK_INVALID_BANK_ID;
            // Wwise copies the bytes, so they go when this returns.
            const AKRESULT result =
                AK::SoundEngine::LoadBankMemoryCopy(bytes.data(), static_cast<AkUInt32>(bytes.size()), bank);
            if (result != AK_Success)
            {
                LOG_ERR("Wwise: the bank %s did not load (AKRESULT %d)", key.c_str(), static_cast<int>(result));
                return false;
            }
            m_banks.emplace(key, bank);
            LOG_INF("Wwise: loaded the bank %s", key.c_str());
            return true;
        }

        void unload_bank(std::string_view path) override
        {
            const auto found = m_banks.find(std::string{path});
            if (found == m_banks.end())
            {
                return;
            }
            AK::SoundEngine::UnloadBank(found->second, nullptr);
            m_banks.erase(found);
        }

        alpha::audio_event_handle create_event(std::string_view event) override
        {
            const std::string name{event};
            if (name.empty())
            {
                return 0;
            }
            const alpha::audio_event_handle handle = m_next_handle++;
            const AkGameObjectID object = k_first_emitter + handle;
            if (AK::SoundEngine::RegisterGameObj(object, name.c_str()) != AK_Success)
            {
                LOG_WRN("Wwise: no game object for the event %s", name.c_str());
                return 0;
            }
            AK::SoundEngine::SetGameObjectOutputBusVolume(object, k_listener, 1.0f);
            instance_state instance;
            instance.event = name;
            instance.object = object;
            m_instances.emplace(handle, std::move(instance));
            return handle;
        }

        void start_event(alpha::audio_event_handle handle) override
        {
            instance_state* instance = find(handle);
            if (instance == nullptr)
            {
                return;
            }
            if (instance->playing != AK_INVALID_PLAYING_ID)
            {
                AK::SoundEngine::StopPlayingID(instance->playing);
            }
            instance->playing = AK::SoundEngine::PostEvent(instance->event.c_str(), instance->object);
            instance->paused_now = false;
            if (instance->playing == AK_INVALID_PLAYING_ID)
            {
                LOG_WRN("Wwise: the event %s did not post (no loaded bank has it)", instance->event.c_str());
                return;
            }
            instance->posted_this_frame = true;
            apply_pause(*instance);
        }

        void stop_event(alpha::audio_event_handle handle, bool allow_fadeout) override
        {
            instance_state* instance = find(handle);
            if (instance == nullptr || instance->playing == AK_INVALID_PLAYING_ID)
            {
                return;
            }
            AK::SoundEngine::StopPlayingID(instance->playing,
                                           allow_fadeout ? static_cast<AkTimeMs>(g_settings.stop_fade_ms) : 0,
                                           AkCurveInterpolation_Linear);
            instance->playing = AK_INVALID_PLAYING_ID;
        }

        void release_event(alpha::audio_event_handle handle) override
        {
            const auto found = m_instances.find(handle);
            if (found == m_instances.end())
            {
                return;
            }
            AK::SoundEngine::StopAll(found->second.object);
            AK::SoundEngine::UnregisterGameObj(found->second.object);
            m_instances.erase(found);
        }

        bool is_event_playing(alpha::audio_event_handle handle) const override
        {
            const auto found = m_instances.find(handle);
            if (found == m_instances.end() || found->second.playing == AK_INVALID_PLAYING_ID)
            {
                return false;
            }
            // An event posted this frame is not listed until the next RenderAudio has run.
            if (found->second.posted_this_frame)
            {
                return true;
            }
            AkUInt32 count = 0;
            AK::SoundEngine::GetPlayingIDsFromGameObject(found->second.object, count, nullptr);
            return count > 0;
        }

        void set_event_paused(alpha::audio_event_handle handle, bool paused) override
        {
            instance_state* instance = find(handle);
            if (instance == nullptr)
            {
                return;
            }
            instance->paused = paused;
            apply_pause(*instance);
        }

        void set_event_volume(alpha::audio_event_handle handle, float volume) override
        {
            if (instance_state* instance = find(handle))
            {
                AK::SoundEngine::SetGameObjectOutputBusVolume(instance->object, k_listener, volume);
            }
        }

        void set_event_3d_attributes(alpha::audio_event_handle handle,
                                     const alpha::audio_3d_attributes& attributes) override
        {
            if (instance_state* instance = find(handle))
            {
                place(instance->object, attributes);
            }
        }

        void set_event_parameter(alpha::audio_event_handle handle, std::string_view parameter, float value) override
        {
            instance_state* instance = find(handle);
            if (instance == nullptr)
            {
                return;
            }
            const std::string name{parameter};
            if (AK::SoundEngine::SetRTPCValue(name.c_str(), value, instance->object) != AK_Success &&
                m_reported_parameters.insert(name).second)
            {
                LOG_WRN("Wwise: the game parameter %s cannot be set", name.c_str());
            }
        }

        void set_global_parameter(std::string_view parameter, float value) override
        {
            const std::string name{parameter};
            if (AK::SoundEngine::SetRTPCValue(name.c_str(), value) != AK_Success &&
                m_reported_parameters.insert(name).second)
            {
                LOG_WRN("Wwise: the game parameter %s cannot be set", name.c_str());
            }
        }

        void set_listener(const alpha::audio_3d_attributes& attributes) override
        {
            place(k_listener, attributes);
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
                    apply_pause(instance);
                }
            }
            AK::SoundEngine::RenderAudio();
            for (auto& [handle, instance] : m_instances)
            {
                instance.posted_this_frame = false;
            }
        }

    private:
        struct instance_state
        {
            std::string event;
            AkGameObjectID object{AK_INVALID_GAME_OBJECT};
            AkPlayingID playing{AK_INVALID_PLAYING_ID};
            bool paused{false};
            bool posted_this_frame{false};
            bool paused_now{false};
        };

        instance_state* find(alpha::audio_event_handle handle)
        {
            const auto found = m_instances.find(handle);
            return found != m_instances.end() ? &found->second : nullptr;
        }

        /** @brief Pauses or resumes @p instance's playing event to match its own pause and the game's. */
        void apply_pause(instance_state& instance)
        {
            const bool pause = instance.paused || m_game_paused;
            if (pause == instance.paused_now || instance.playing == AK_INVALID_PLAYING_ID)
            {
                return;
            }
            instance.paused_now = pause;
            AK::SoundEngine::ExecuteActionOnEvent(instance.event.c_str(),
                                                  pause ? AK::SoundEngine::AkActionOnEventType_Pause
                                                        : AK::SoundEngine::AkActionOnEventType_Resume,
                                                  instance.object,
                                                  0,
                                                  AkCurveInterpolation_Linear,
                                                  instance.playing);
        }

        std::function<bool(std::string_view, std::vector<std::byte>&, std::string&)> m_read_file;
        std::unordered_map<std::string, AkBankID> m_banks;
        std::unordered_map<alpha::audio_event_handle, instance_state> m_instances;
        std::unordered_set<std::string> m_reported_parameters;
        alpha::audio_event_handle m_next_handle{1};
        bool m_up{false};
        bool m_game_paused{false};
    };
} // namespace

namespace alpha_wwise
{
    /**
     * @brief The plugin's registration function (alpha_add_plugin(... REGISTER)): the middleware, offered as
     *        @c "wwise", and the settings section @c wwise.
     */
    void register_plugin(alpha::application& application)
    {
        application.add_audio_middleware("wwise", [] { return std::make_unique<wwise_middleware>(); });
        alpha::settings_section& section = application.add_settings("wwise");
        section.add_text("banks", g_settings.banks)
            .with_env("ALPHAENGINE_WWISE_BANKS")
            .with_cli("--wwise-banks")
            .with_help("  --wwise-banks <list>     Wwise banks loaded as it comes up, comma-separated (Init.bnk "
                       "first)\n");
        section.add_count("stop_fade_ms", g_settings.stop_fade_ms, 0, 10000);
        section.add_flag("pause_with_game", g_settings.pause_with_game);
    }
} // namespace alpha_wwise
