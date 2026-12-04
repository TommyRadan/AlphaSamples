-- A crate of the save game sample: it slides by `step` once a frame while
-- the director plays, `limit` times, counting its moves in its own state
-- (self.count), which it hands a save game from on_save and takes back in
-- on_load. Version 1 of the game saved the count as `points`; on_load
-- reads a save of that version too.
local crate = {
    properties = {
        step = vec3(0, 0.05, 0), -- moved once a frame while playing
        limit = 12, -- moves before it stops
    },
}

function crate:on_start()
    self.count = 0
end

-- Whether the director is still playing (it holds still while it saves and
-- loads, so the positions it checks do not move under it).
local function playing(node)
    local director = node:scene():find("director")
    local script = director and director:script() or nil
    return script ~= nil and script.phase == "play"
end

function crate:on_update(dt)
    if self.count < self.limit and playing(self.node) then
        self.node.position = self.node.position + self.step
        self.count = self.count + 1
    end
end

function crate:on_save()
    return { count = self.count }
end

function crate:on_load(state, game_version)
    if game_version < 2 then
        self.count = state.points
    else
        self.count = state.count
    end
end

return crate
