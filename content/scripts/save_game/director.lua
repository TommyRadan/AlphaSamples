-- The save game sample's director: plays the level for a few frames, then
-- changes it the way a game does (a crate destroyed, a flag spawned),
-- saves it to a slot, loads that slot back as a quit and a restart would,
-- and checks that the crates' positions, their scripts' state, the
-- destroyed crate and the spawned flag came back; then loads a save the
-- game's version 1 wrote (installed into the slot "old_version" by the
-- save_game_demo module) and checks that too. A check that fails is an
-- error, so a smoke run with --fail-on-error fails on it.
local director = {}

local crates = { "crate_a", "crate_b", "crate_c" }
local tolerance = 1e-4

function director:on_start()
    -- The game's own data version: saves made now are version 2.
    saves.set_game_version(2)
    self.phase = self.phase or "play"
    self.frames = 0
    events.on("save_written", function(result)
        if not result.ok then
            log.error("save game: saving failed: " .. tostring(result.error))
        elseif result.slot == "demo" then
            log.info("save game: saved slot 'demo'; loading it back")
            saves.load("demo")
        end
    end)
    events.on("save_loaded", function(result)
        if not result.ok then
            log.error("save game: loading '" .. result.slot .. "' failed: " .. tostring(result.error))
        end
    end)
end

-- The crates' positions and counts now.
local function snapshot(scene)
    local list = {}
    for _, name in ipairs(crates) do
        local node = scene:find(name)
        if node ~= nil then
            list[#list + 1] = { name = name, position = node.position, count = node:script().count }
        end
    end
    return list
end

-- Checks the level against what the save expected; true when it matches.
local function check(scene, expected, what)
    local ok = true
    for _, crate in ipairs(expected.crates) do
        local node = scene:find(crate.name)
        if node == nil then
            log.error("save game: " .. what .. ": crate '" .. crate.name .. "' is missing")
            ok = false
        else
            if (node.position - crate.position):length() > tolerance then
                log.error("save game: " .. what .. ": crate '" .. crate.name .. "' is at " ..
                          tostring(node.position) .. ", not " .. tostring(crate.position))
                ok = false
            end
            if node:script().count ~= crate.count then
                log.error("save game: " .. what .. ": crate '" .. crate.name .. "' counts " ..
                          tostring(node:script().count) .. ", not " .. tostring(crate.count))
                ok = false
            end
        end
    end
    for _, name in ipairs(expected.gone or {}) do
        if scene:find(name) ~= nil then
            log.error("save game: " .. what .. ": '" .. name .. "' should be gone")
            ok = false
        end
    end
    if expected.flag ~= nil then
        local flag = scene:find("flag")
        if flag == nil or (flag.position - expected.flag):length() > tolerance then
            log.error("save game: " .. what .. ": the spawned flag did not come back where it was")
            ok = false
        end
    end
    return ok
end

function director:on_update(dt)
    self.frames = self.frames + 1
    local scene = self.node:scene()
    if self.phase == "play" then
        if self.frames == 15 then
            -- What a game does mid-level: a crate is destroyed, a flag is
            -- planted, and both are part of what a save keeps.
            scene:destroy_node(scene:find("crate_c"))
            local flag = scene:create_node("flag")
            flag.position = vec3(0, -1.5, 0.5)
            flag:add_component("save")
        elseif self.frames == 17 then
            self.expected = { crates = snapshot(scene), gone = { "crate_c" }, flag = vec3(0, -1.5, 0.5) }
            self.phase = "saving"
            saves.save("demo")
        end
    elseif self.phase == "resumed" and self.frames == 3 then
        if check(scene, self.expected, "after loading 'demo'") then
            log.info("save game: resumed from 'demo' with positions and script state restored")
        end
        self.phase = "loading_old"
        if saves.exists("old_version") then
            saves.load("old_version")
        else
            log.error("save game: the version 1 save was not installed in the slot 'old_version'")
        end
    elseif self.phase == "old_resumed" and self.frames == 3 then
        if self.loaded_version ~= 1 then
            log.error("save game: the old save loaded as version " .. tostring(self.loaded_version))
        elseif check(scene, self.expected, "after loading the version 1 save") then
            log.info("save game: loaded a save of game version 1, migrated")
        end
        self.phase = "done"
    end
end

-- What a save keeps of the director: the phase to resume in and what the
-- level must look like then.
function director:on_save()
    return { phase = "resumed", expected = self.expected }
end

function director:on_load(state, game_version)
    self.phase = state.phase
    self.expected = state.expected
    self.loaded_version = game_version
    self.frames = 0
end

return director
