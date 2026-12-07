-- The gameplay framework project's director (projects/gameplay_framework).
-- When no one walks the possessed character, it walks it round a circle of
-- its own, so the two never meet; every
-- `hold` seconds it hands player 0 the other character and blends the view
-- to the other camera over `blend` seconds, along an ease-in-out curve.
--
-- Each switch is checked: the player possesses the new character, the old
-- one has no controller and no input left, the game mode's rules saw the
-- possession (rules.lua counts them in the game state), only the possessed
-- character walked while it was held, and the view runs along the blend
-- from one camera to the other and ends at the new one. A check that fails
-- is an error, so a smoke run fails on it.
local director = {
    properties = {
        hold = 1.5, -- seconds each character is played before the switch
        blend = 0.75, -- seconds the view takes to blend between the cameras
        turn = 1.5, -- radians per second the walk's heading turns
    },
}

local function fail(what)
    log.error("gameplay_framework: " .. what)
end

local function check(condition, what)
    if not condition then
        fail(what)
    end
    return condition
end

-- The distance between two points along the ground: a character controller
-- settles onto the ground as it starts, which is no walk.
local function ground_distance(a, b)
    return vec3.length(vec3(a.x - b.x, a.y - b.y, 0))
end

local function near(a, b)
    return vec3.length(a - b) < 0.01
end

function director:on_start()
    local scene = self.node:scene()
    self.characters = { scene:find("red"), scene:find("blue") }
    self.cameras = { scene:find("overview"), scene:find("side") }
    self.player = gameplay.player(0)
    self.played = 1
    self.camera = 1
    self.held = 0
    self.headings = { 0, 0 }
    self.switches = 0
    self.reported = false

    check(gameplay.started(), "no game mode runs")
    check(gameplay.mode() == scene:find("game"), "the game mode is not the scene's")
    check(gameplay.state().phase == "playing", "the game mode did not start the game")
    check(gameplay.player_count() == 1, "the game mode asks for one player")
    if not check(self.player ~= nil, "there is no player 0") then
        return
    end
    check(self.player:pawn() == self.characters[1], "player 0 does not possess red, which auto-possesses")
    check(gameplay.controller_of(self.characters[2]) == nil, "blue has a controller")
    check(gameplay.state().values:get("possessions") == 1, "the rules did not see red possessed")

    self:mark()
    gameplay.set_view_target(self.cameras[self.camera])
end

-- Where each character stands as the one played changes hands.
function director:mark()
    self.stood = {}
    for index, character in ipairs(self.characters) do
        self.stood[index] = character.world_position
    end
end

function director:on_fixed_update(dt)
    local pawn = self.player ~= nil and self.player:pawn() or nil
    if pawn == nil then
        return
    end
    -- The player's controller wrote the step's input; with none, the
    -- director walks the character instead.
    local walker = pawn:pawn()
    if vec2.length(walker:move()) == 0 then
        local heading = self.headings[self.played] + self.turn * dt
        self.headings[self.played] = heading
        walker:set_move(math.sin(heading), math.cos(heading))
    end
end

-- The view part way through a blend lies on the way from one camera to the
-- other, as far along as the blend's curve says.
function director:check_blend()
    local view = gameplay.view()
    if not check(view ~= nil, "there is no view") then
        return
    end
    local from = self.cameras[3 - self.camera].world_position
    local to = self.cameras[self.camera].world_position
    if gameplay.blending() then
        local alpha = gameplay.blend_alpha()
        check(near(view.position, from + (to - from) * alpha), "the view is off the blend between the cameras")
        check(gameplay.blend_progress() >= self.progress, "the blend runs backwards")
        self.progress = gameplay.blend_progress()
    elseif self.progress ~= nil then
        check(near(view.position, to), "the blend did not end at the new camera")
        check(gameplay.camera() ~= nil, "there is no gameplay camera")
        self.progress = nil
        self.switches = self.switches + 1
        if self.switches == 2 and not self.reported then
            self.reported = true
            log.info("gameplay_framework: possession and camera switches checked")
        end
    end
end

function director:switch()
    local from = self.played
    local to = 3 - from
    local old = self.characters[from]
    local new = self.characters[to]

    -- Only the possessed character walked while it was held.
    check(ground_distance(old.world_position, self.stood[from]) > 0.2, old.name .. " did not walk while possessed")
    check(ground_distance(new.world_position, self.stood[to]) < 0.05, new.name .. " walked without a controller")

    local possessions = gameplay.state().values:get("possessions")
    if not check(self.player:possess(new), "the player could not possess " .. new.name) then
        return
    end
    check(self.player:pawn() == new, "the player's pawn is not " .. new.name)
    check(gameplay.controller_of(new) == self.player, new.name .. "'s controller is not the player")
    check(new:pawn():player() == self.player, new.name .. "'s pawn does not know its player")
    check(gameplay.controller_of(old) == nil, old.name .. " kept a controller")
    check(old:pawn():player() == nil, old.name .. "'s pawn kept its player")
    check(vec2.length(old:pawn():move()) == 0, old.name .. " kept its input")
    check(gameplay.state().values:get("possessions") == possessions + 1, "the rules did not see the possession")
    check(gameplay.state().values:get("possessed") == new, "the rules saw another pawn possessed")

    self.played = to
    self.camera = 3 - self.camera
    self.progress = 0
    gameplay.set_view_target(self.cameras[self.camera], self.blend, "in_out_cubic")
    self:mark()
end

function director:on_update(dt)
    if self.player == nil then
        return
    end
    if self.progress ~= nil then
        self:check_blend()
    end
    self.held = self.held + dt
    if self.held >= self.hold and self.progress == nil then
        self.held = 0
        self:switch()
    end
end

return director
