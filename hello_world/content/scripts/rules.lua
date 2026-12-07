-- The game's rules: the game mode the startup scene's "game" node runs,
-- whose game_mode component names the character prefab each player
-- spawns as, at the scene's spawn point. The player controller hands the
-- character the move axes bound here, WASD or the left stick, and the
-- character walks by them relative to the camera. The level is shown
-- from the scene's camera first, and the view blends to the character's
-- own camera once it has spawned.
local rules = {}

local function bind_controls()
    input.bind_axis("move_right", { "key_pair:a,d", { "gamepad_axis:left_x", dead_zone = 0.2 } })
    input.bind_axis("move_forward", { "key_pair:s,w", { "gamepad_axis:left_y", dead_zone = 0.2, scale = -1 } })
end

function rules:on_game_start()
    bind_controls()
    gameplay.set_view_target(self.node:scene():find("camera"))
    gameplay.start_players()
end

function rules:on_player_spawned(player, pawn)
    self.follow = pawn:find("follow_camera")
end

function rules:on_update(dt)
    -- The cut to the scene's camera is made once the view is there.
    if self.follow ~= nil and gameplay.view() ~= nil and gameplay.view_target() ~= self.follow then
        gameplay.set_view_target(self.follow, 2.0, "in_out_cubic")
    end
end

return rules
