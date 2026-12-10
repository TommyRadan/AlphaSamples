-- The navigation sample's director. Once the scene's navigation mesh is
-- built from its colliders, it checks that a path goes around a pillar and
-- through the gateway in the wall, and sends two groups of agents across
-- the level at each other: they find their paths around the pillars and
-- steer around each other in the gateway. Then it shuts the door: the
-- mesh's tiles under it are built again and the agents plan their paths
-- around it (none is left, so they stop at the wall); it checks that no
-- path goes through the wall, opens the door again and checks that one
-- does. It also checks the areas the project's settings name: a path past
-- the swamp in the south-east goes around it along the road, as swamp
-- costs six times the ground to cross, and straight through it when a
-- filter makes it cost what the ground does; and the dog, an agent type
-- with a mesh of its own that leaves out the gateway's area, finds no way
-- through the gateway where an agent of the default type does. And it
-- checks the drone, a flying agent in the navigation volume over the
-- north wall: its path from one side of the wall to the other goes over
-- it, and it flies there and back within a budget of game time. A check
-- that fails is an error, so a smoke run with --fail-on-error fails on it.
-- After the checks the door keeps opening and shutting, and each agent
-- walks back once it arrives.
local director = {}

-- Frames from the mesh being built to the door shutting, from the door
-- shutting to it opening, and the most frames a change may take to reach
-- the mesh.
local shut_after = 30
local open_after = 40
local change_frames = 20
-- Seconds the door stays as it is once the checks are done.
local door_period = 4.0

local west = vec3(-10, 0, 0)
local east = vec3(10, 0, 0)

local function flat_distance(a, b)
    return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

-- Whether the path from from to to over the mesh, with an optional filter, reaches it.
local function reaches(from, to, filter)
    local path = navigation.find_path(from, to, filter)
    return path ~= nil and flat_distance(path[#path], to) < 0.5, path
end

-- The ends of the way past the swamp (x 8 to 12, y -10 to -6).
local swamp_west = vec3(5, -8, 0)
local swamp_east = vec3(14, -8, 0)

-- The ends of the drone's flight, either side of the north wall (2 m high).
local air_west = vec3(-3, 7, 1)
local air_east = vec3(3, 7, 1)
-- Seconds of game time the drone has for a flight there and back.
local flight_budget = 15

-- The northernmost point of a path.
local function northmost(path)
    local y = -math.huge
    for _, point in ipairs(path) do
        y = math.max(y, point.y)
    end
    return y
end

function director:on_start()
    self.frame = 0
    self.time = 0
    self.flights = 0
    self.phase = "wait"
    self.agents = {}
    self.door = self.node:scene():find("door")
    if self.door == nil then
        log.error("navigation: the scene has no door")
    end
end

-- Sends every agent to the other side of the level, at its own row.
function director:send_agents()
    local scene = self.node:scene()
    for _, side in ipairs({ "west", "east" }) do
        for index = 1, 4 do
            local node = scene:find("agent_" .. side .. "_" .. index)
            local agent = node and node:get_component("nav_agent")
            if agent == nil then
                log.error("navigation: agent_" .. side .. "_" .. index .. " is missing")
            else
                local start = node.position
                local goal = vec3(-start.x, start.y, 0)
                agent:set_destination(goal)
                self.agents[#self.agents + 1] = { agent = agent, start = start, goal = goal }
            end
        end
    end
end

-- The checks of the mesh as the level is built: around a pillar, through
-- the open gateway.
function director:check_open_level()
    local ok, path = reaches(west, vec3(-2, 0, 0))
    if not ok then
        log.error("navigation: no path leads past the first pillar")
    else
        local around = false
        for _, point in ipairs(path) do
            around = around or math.abs(point.y) > 0.75
        end
        if not around then
            log.error("navigation: the path past the first pillar goes through it")
        end
    end
    if not reaches(west, east) then
        log.error("navigation: no path leads through the open gateway")
    end

    local around, around_path = reaches(swamp_west, swamp_east)
    if not around then
        log.error("navigation: no path leads past the swamp")
    elseif northmost(around_path) < -6.2 then
        log.error("navigation: the path past the swamp goes through it, though the swamp costs more")
    end
    local through, through_path = reaches(swamp_west, swamp_east, { costs = { swamp = 1 } })
    if not through then
        log.error("navigation: no path leads past the swamp at the ground's cost")
    elseif northmost(through_path) > -7 then
        log.error("navigation: the path through a swamp that costs what the ground does goes around it")
    end

    if not navigation.volume_ready() then
        log.error("navigation: the drone's navigation volume is not built")
    else
        local flight = navigation.find_flying_path(air_west, air_east)
        if flight == nil then
            log.error("navigation: no flying path leads over the north wall")
        else
            local highest = -math.huge
            for _, point in ipairs(flight) do
                highest = math.max(highest, point.z)
            end
            if highest < 2.2 then
                log.error("navigation: the flying path over the north wall does not clear it")
            end
        end
    end

    if not navigation.ready("dog") then
        log.error("navigation: the dog's mesh is not built")
    elseif reaches(west, east, { agent_type = "dog" }) then
        log.error("navigation: the dog finds a way through the gateway its type leaves out")
    elseif not reaches(west, vec3(-2, 0, 0), { agent_type = "dog" }) then
        log.error("navigation: the dog finds no way past the first pillar")
    end
end

function director:on_update(dt)
    self.frame = self.frame + 1
    self.time = self.time + dt
    if self.phase == "wait" then
        if navigation.ready() then
            navigation.set_debug_draw(true)
            self:check_open_level()
            self:send_agents()
            local drone = self.node:scene():find("drone")
            self.drone = drone and drone:get_component("nav_agent")
            if self.drone == nil then
                log.error("navigation: the drone is missing")
            else
                self.drone:set_destination(air_east)
                self.drone_goal = air_east
                self.drone_since = self.time
            end
            log.info("navigation: the mesh is built and its areas checked; " .. #self.agents ..
                " agents are on their way")
            self.phase = "open"
            self.since = self.frame
        elseif self.frame > change_frames then
            log.error("navigation: the mesh was not built within " .. change_frames .. " frames")
            self.phase = "done"
        end
    elseif self.phase == "open" and self.frame - self.since >= shut_after then
        self.door.active = true
        self.phase = "shutting"
        self.since = self.frame
    elseif self.phase == "shutting" then
        if not reaches(west, east) then
            log.info("navigation: the door is shut; no path goes through the wall")
            self.phase = "shut"
            self.since = self.frame
        elseif self.frame - self.since > change_frames then
            log.error("navigation: a path still goes through the shut door")
            self.phase = "done"
        end
    elseif self.phase == "shut" and self.frame - self.since >= open_after then
        self.door.active = false
        self.phase = "opening"
        self.since = self.frame
    elseif self.phase == "opening" then
        if reaches(west, east) then
            log.info("navigation: the door is open again; the agents walk through")
            self.phase = "done"
            self.timer = 0
        elseif self.frame - self.since > change_frames then
            log.error("navigation: no path goes through the door once it is open")
            self.phase = "done"
        end
    elseif self.phase == "done" and self.timer ~= nil then
        self.timer = self.timer + dt
        if self.timer >= door_period then
            self.timer = 0
            self.door.active = not self.door.active
        end
    end

    -- The drone flies back and forth over the wall; there and back again
    -- must take less than the budget.
    if self.drone ~= nil and self.drone_goal ~= nil then
        if self.drone:arrived() then
            self.flights = self.flights + 1
            if self.flights == 2 then
                log.info("navigation: the drone flew over the wall and back in " ..
                    string.format("%.1f", self.time - self.drone_since) .. " s")
            end
            self.drone_goal = self.drone_goal == air_east and air_west or air_east
            self.drone:set_destination(self.drone_goal)
        elseif self.flights < 2 and self.time - self.drone_since > flight_budget then
            log.error("navigation: the drone did not fly over the wall and back within " .. flight_budget .. " s")
            self.drone_goal = nil
        end
    end

    -- An agent that arrives walks back.
    for _, entry in ipairs(self.agents) do
        if entry.agent:arrived() then
            entry.start, entry.goal = entry.goal, entry.start
            entry.agent:set_destination(entry.goal)
        end
    end
end

return director
