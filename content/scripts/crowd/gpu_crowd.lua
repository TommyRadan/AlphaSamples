-- SPDX-License-Identifier: MIT
-- Copyright (c) 2015-2026 Tomislav Radanovic

-- The crowd sample's GPU-animated robots (projects/crowd): thousands of the
-- animation graph sample's robots (models/robot/robot.gltf) drawn as
-- GPU-animated instances (the engine's animated_instances component), each
-- posed in the vertex stage from an animation texture of the robot's clips
-- baked in place (animation/robot_crowd.animtex.json), around the director's
-- strolling robots.
--
-- A field of robots stands idling along both sides of the director's rows
-- and in a block beyond them, never written again while it idles; now and
-- then a few of them jump, the clip cross-fading in and back to the idle.
-- The four nearest the camera are drawn by full characters with an
-- animator (the component's hand-off), playing the same clip from the same
-- time, so nothing pops. Beyond the director's farthest rows, lanes of
-- walkers cross the view on a second component, strolling, walking and
-- jogging on the spot while the script moves them at their clips' pace.
--
-- After two seconds of game time it checks that the four nearest field
-- robots went to characters and that the walkers stand where it placed
-- them; a check that fails is an error, so a smoke run fails on it. --stats-out reports the instances the GPU culling tested and kept
-- (draws.gpu_animated_instances and gpu_animated_instances_culled).
local crowd = {
    properties = {
        model = "models/robot/robot.gltf",
        animation = "animation/robot_crowd.animtex.json",
    },
}

-- The jump's length, in seconds, before a robot idles again.
local jump_seconds = 1.2

-- The checks' limits.
local check = { after = 2.0, handed = 4, tolerance = 0.05 }

-- A number in [0, 1) from an integer: the same every run.
local function hash(n)
    local x = math.sin(n * 12.9898) * 43758.5453
    return x - math.floor(x)
end

function crowd:on_start()
    self.clock = 0
    self.jumps = {}
    self.next_jump = 0.5
    self.field = self.node:scene():create_node("gpu_field", self.node):add_component("animated_instances", {
        model = self.model, animation = self.animation,
        near_count = check.handed, near_distance = 21, release_distance = 25,
    })
    self.walkers = self.node:scene():create_node("gpu_walkers", self.node):add_component("animated_instances", {
        model = self.model, animation = self.animation,
    })

    -- Both sides of the director's rows, facing them, and a block beyond
    -- the walkers' lanes, facing the camera.
    local n = 0
    local function stand(x, y, yaw)
        n = n + 1
        self.field:add(vec3(x, y, 0), "idle", 0.8 + 0.4 * hash(n), 2.0 * hash(n + 0.5), true, yaw)
    end
    for column = 0, 45 do
        for row = 0, 19 do
            stand(-20 + 2 * column, 20 + 2 * row, -90)
            stand(-20 + 2 * column, -20 - 2 * row, 90)
        end
    end
    for column = 0, 25 do
        for row = 0, 58 do
            stand(150 + 2 * column, -58 + 2 * row, 180)
        end
    end

    -- Sixteen lanes across the view, each of one walking clip, its robots
    -- all going one way at the pace its clip walks: the travel the bake
    -- took off it, in metres a second.
    local clips = { "stroll", "walk", "jog" }
    local pace = {}
    for _, clip in ipairs(clips) do
        pace[clip] = self.walkers:velocity(clip):length()
        if pace[clip] <= 0 then
            log.error("crowd: the robot's " .. clip .. " was not baked in place, so its walkers would stand still")
        end
    end
    self.lanes = {}
    for lane = 0, 15 do
        local clip = clips[lane % 3 + 1]
        local direction = lane % 2 == 0 and 1 or -1
        for slot = 0, 24 do
            local y = -60 + slot * 4.8 + 2 * hash(lane * 25 + slot)
            local index = self.walkers:add(vec3(80 + 4 * lane, y, 0), clip, 1.0, hash(slot + lane), true,
                90 * direction)
            self.lanes[index] = { x = 80 + 4 * lane, y = y, start = y, speed = pace[clip] * direction,
                yaw = 90 * direction }
        end
    end
end

-- Every half second a few field robots jump; each idles again once its
-- jump is done.
function crowd:cheer(dt)
    self.next_jump = self.next_jump - dt
    if self.next_jump <= 0 then
        self.next_jump = 0.5
        local count = self.field:count()
        for k = 1, 12 do
            local index = 1 + math.floor(hash(self.clock * 31 + k) * count)
            if not self.jumps[index] and not self.field:is_handed(index) then
                self.field:play(index, "jump", 0.2, 0, false)
                self.jumps[index] = self.clock + jump_seconds
            end
        end
    end
    for index, done in pairs(self.jumps) do
        if self.clock >= done then
            self.field:play(index, "idle", 0.3, 0, true)
            self.jumps[index] = nil
        end
    end
end

function crowd:on_update(dt)
    self.clock = self.clock + dt
    self:cheer(dt)
    -- The walkers move at their clips' pace, wrapping round their lanes.
    for index, walker in pairs(self.lanes) do
        walker.y = walker.y + walker.speed * dt
        if walker.y > 60 then
            walker.y = walker.y - 120
        elseif walker.y < -60 then
            walker.y = walker.y + 120
        end
        self.walkers:set_placement(index, vec3(walker.x, walker.y, 0), walker.yaw)
    end
    if not self.checked and self.clock >= check.after then
        self.checked = true
        self:judge()
    end
end

function crowd:judge()
    local handed = 0
    for index = 1, self.field:count() do
        if self.field:is_handed(index) then
            handed = handed + 1
            if self.field:character(index) == nil then
                log.error("crowd: a handed robot has no character")
            end
        end
    end
    if handed ~= check.handed then
        log.error(string.format("crowd: %d field robots went to characters, where the %d nearest should have",
            handed, check.handed))
    end
    for index, walker in pairs(self.lanes) do
        local placed = self.walkers:position(index)
        if math.abs(placed.x - walker.x) > check.tolerance or math.abs(placed.y - walker.y) > check.tolerance then
            log.error(string.format("crowd: walker %d stands at (%.2f, %.2f), where the script placed it at (%.2f, %.2f)",
                index, placed.x, placed.y, walker.x, walker.y))
            break
        end
    end
    log.info(string.format("crowd: %d GPU-animated robots in the field (%d of them full characters) and %d walking",
        self.field:count(), handed, self.walkers:count()))
end

return crowd
