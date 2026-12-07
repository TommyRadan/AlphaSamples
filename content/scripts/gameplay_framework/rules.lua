-- The gameplay framework project's game mode (projects/gameplay_framework):
-- the rules of the scene's "game" node, whose game_mode component asks for
-- one player. The game state's phase says the game is on, and its values
-- count the possessions and hold the pawn possessed last, which the
-- director checks against each switch it makes. The player controller
-- hands the possessed character the move axes bound here, WASD or the
-- left stick.
local rules = {}

local function bind_controls()
    input.bind_axis("move_right", { "key_pair:a,d", { "gamepad_axis:left_x", dead_zone = 0.2 } })
    input.bind_axis("move_forward", { "key_pair:s,w", { "gamepad_axis:left_y", dead_zone = 0.2, scale = -1 } })
end

function rules:on_game_start()
    bind_controls()
    local state = gameplay.state()
    state.phase = "playing"
    state.values:set("possessions", 0)
    -- The pawn whose auto_possess is the player's number is possessed here.
    gameplay.start_players()
end

function rules:on_possessed(player, pawn)
    local values = gameplay.state().values
    values:set("possessions", (values:get("possessions") or 0) + 1)
    values:set("possessed", pawn)
end

return rules
