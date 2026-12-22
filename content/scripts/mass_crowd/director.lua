-- The mass crowd sample's director. It spawns ten thousand pedestrians of
-- the engine's crowd (Lua's crowd table) in a square of a hundred rows of a
-- hundred, 1.2 m apart, and sends each 2 m ahead, so the whole square walks
-- forward and stops. The crowd moves them on the job pool, the near ones
-- every update and avoiding one another, the farther ones every few updates
-- (their level of detail, by their distance from the camera), and the
-- scene's crowd_display draws them: near, the robot (models/robot/robot.gltf)
-- GPU-skinned from its animation texture, each idling, strolling, walking or
-- jogging by its speed; a box farther and a card farther still. It checks
-- that all ten thousand exist, that every one
-- reaches its goal within a budget of game time, and that none then
-- overlaps another (no two closer than their two radii, less a centimetre);
-- a check that fails is an error, so a smoke run with --fail-on-error fails
-- on it, and a run that ends before the budget is spent fails nothing.
-- Once they have arrived the square walks back, and forth again, the checks
-- done once.
local director = {}

local rows = 100
local spacing = 1.2
local radius = 0.3
local step = 2.0
-- Seconds of game time the crowd has to reach its goals.
local budget = 10.0

-- The agents' centres in buckets of a metre, for the overlap check.
local function overlaps(agents)
    local buckets = {}
    local function key(x, y)
        return math.floor(x) .. ":" .. math.floor(y)
    end
    local positions = {}
    for index, agent in ipairs(agents) do
        local at = crowd.position(agent)
        positions[index] = at
        local k = key(at.x, at.y)
        local bucket = buckets[k]
        if bucket == nil then
            bucket = {}
            buckets[k] = bucket
        end
        bucket[#bucket + 1] = index
    end
    local closest = 2 * radius - 0.01
    local found = 0
    for index, at in ipairs(positions) do
        for dx = -1, 1 do
            for dy = -1, 1 do
                local bucket = buckets[key(at.x + dx, at.y + dy)]
                if bucket ~= nil then
                    for _, other in ipairs(bucket) do
                        if other > index then
                            local there = positions[other]
                            if math.sqrt((at.x - there.x) ^ 2 + (at.y - there.y) ^ 2) < closest then
                                found = found + 1
                            end
                        end
                    end
                end
            end
        end
    end
    return found
end

function director:on_start()
    crowd.add_archetype{ name = "pedestrian", radius = radius, max_speed = 1.4, max_acceleration = 3,
                         arrival_radius = 0.2 }
    -- Far agents move every few updates rather than holding still off a lane.
    crowd.set_lod{ reduced_distance = 30, minimal_distance = 100000 }
    local positions = {}
    for row = 0, rows - 1 do
        for column = 0, rows - 1 do
            positions[#positions + 1] = vec3.new(10 + row * spacing, (column - (rows - 1) / 2) * spacing, 0)
        end
    end
    self.agents = crowd.spawn_many("pedestrian", positions)
    self.starts = positions
    if #self.agents ~= rows * rows or crowd.count("pedestrian") ~= rows * rows then
        log.error("mass_crowd: " .. crowd.count("pedestrian") .. " pedestrians spawned, not " .. rows * rows)
    end
    for index, agent in ipairs(self.agents) do
        if not crowd.alive(agent) then
            log.error("mass_crowd: pedestrian " .. index .. " is missing")
            break
        end
    end
    self.ahead = true
    self:send()
    self.checked = false
    log.info("mass_crowd: " .. crowd.count("pedestrian") .. " pedestrians walking")
end

-- The crowd is the engine's and outlives the scene, so the pedestrians go with their director. One destroyed before it
-- started (in an editor's edit mode, say) has none.
function director:on_destroy()
    for _, agent in ipairs(self.agents or {}) do
        crowd.despawn(agent)
    end
end

-- Sends every pedestrian 2 m ahead of where it started, or back there.
function director:send()
    for index, agent in ipairs(self.agents) do
        local start = self.starts[index]
        crowd.set_goal(agent, self.ahead and vec3.new(start.x + step, start.y, 0) or start)
    end
    self.since = 0
end

function director:on_update(dt)
    self.since = self.since + dt
    local arrived = 0
    for _, agent in ipairs(self.agents) do
        if crowd.arrived(agent) then
            arrived = arrived + 1
        end
    end
    if arrived == #self.agents then
        if not self.checked then
            self.checked = true
            if crowd.count("pedestrian") ~= rows * rows then
                log.error("mass_crowd: " .. crowd.count("pedestrian") .. " pedestrians remain, not " .. rows * rows)
            end
            local found = overlaps(self.agents)
            if found > 0 then
                log.error("mass_crowd: " .. found .. " pairs of pedestrians overlap at their goals")
            else
                log.info("mass_crowd: all " .. arrived .. " pedestrians reached their goals in " ..
                    string.format("%.1f", self.since) .. " s, none overlapping")
            end
        end
        self.ahead = not self.ahead
        self:send()
    elseif not self.checked and self.since > budget then
        self.checked = true
        log.error("mass_crowd: " .. (#self.agents - arrived) .. " pedestrians did not reach their goals within " ..
            budget .. " s")
    end
end

return director
