// SPDX-License-Identifier: MIT
// Copyright (c) 2015-2026 Tomislav Radanovic

#include <alpha/log.hpp>
#include <alpha/module.hpp>
#include <alpha/save.hpp>
#include <alpha/scene.hpp>

#include <cstddef>
#include <string>
#include <utility>
#include <vector>

// The save game sample's native side. The sample itself is the level and
// its Lua scripts (content/scenes/save_game.scene.json,
// content/scripts/save_game/): a director saves the level mid-way to a
// slot, loads it back and checks it, then loads a save the game's version
// 1 wrote. That save ships with the content (saves/old_version.save.json),
// and slots live in the user's preference directory, so this module puts
// it in the slot "old_version" as the game starts, the way an older build
// of the game would have left it there. It reads and writes on the
// engine's I/O thread, as the save games do.

namespace
{
    // The bundled save of the game's version 1, under the content root.
    constexpr const char* old_save_path = "saves/old_version.save.json";
    // The slot it is installed in, which the director loads.
    constexpr const char* old_save_slot = "old_version";
} // namespace

GAME_MODULE(save_game_demo)
{
    if (services.saves == nullptr || services.io == nullptr)
    {
        LOG_ERR("save_game_demo: the engine has no save games or no I/O thread");
        return;
    }
    alpha::save_games& saves = *services.saves;
    // Saves of this game are its version 2; the director sets the same.
    saves.set_game_version(2);

    auto read = services.io->read({.path = old_save_path});
    read.wait();
    if (!read.error().empty())
    {
        LOG_ERR("save_game_demo: could not read %s: %s", old_save_path, read.error().c_str());
        return;
    }
    std::vector<std::byte> bytes = read.take_bytes();
    const std::string text(reinterpret_cast<const char*>(bytes.data()), bytes.size());
    std::string error;
    if (!alpha::save_document::parse(text, &error).has_value())
    {
        LOG_ERR("save_game_demo: %s is no save: %s", old_save_path, error.c_str());
        return;
    }
    auto write = services.io->write({.path = saves.slot_path(old_save_slot), .bytes = std::move(bytes)});
    write.wait();
    if (!write.error().empty())
    {
        LOG_ERR("save_game_demo: could not install the version 1 save: %s", write.error().c_str());
        return;
    }
    LOG_INF("save_game_demo: installed the game's version 1 save in the slot '%s'", old_save_slot);
}
