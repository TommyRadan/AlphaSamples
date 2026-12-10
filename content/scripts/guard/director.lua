-- The guard sample's director. A guard (the scene's "guard" node: a
-- navigation agent with perception and a behaviour tree,
-- content/ai/guard.btree.json) patrols its round; the director plays the
-- intruder and checks, step by step, that the guard:
-- 1. sets out on its patrol once the navigation mesh is built;
-- 2. hears a noise the intruder makes and goes to see what it was, then
--    patrols again;
-- 3. sees the intruder step out in front of it and chases it along the
--    navigation mesh;
-- 4. searches where it last saw the intruder once the intruder slips
--    behind the wall, at the spot an environment query picks
--    (content/ai/guard_search.envquery.json: the point of the navigation
--    mesh near where it last saw the intruder that it reaches by the
--    shortest walk), then patrols again.
-- Each step must come within its own budget of game time. A step whose
-- budget runs out is an error, so a smoke run with --fail-on-error fails on
-- it; a run that ends before a step's budget is spent fails nothing. Once
-- every check has passed, the round starts again.
local director = {}

-- Where the intruder hides: behind the long wall, out of the guard's sight
-- from anywhere on its side.
local hidden = vec3(9, 3, 0)
-- Where the intruder makes its noise.
local noise_at = vec3(-6, -5, 0)
-- How far the noise is heard, in metres.
local noise_radius = 25
-- How close the guard comes to a place for it to count as there.
local near = 1.5
-- How far in front of the guard the intruder steps out.
local step_out = 4.5

local function flat_distance(a, b)
    return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

function director:on_start()
    self.time = 0
    self.since = 0
    self.phase = "wait"
    local scene = self.node:scene()
    self.guard = scene:find("guard")
    self.intruder = scene:find("intruder")
    if self.guard == nil or self.intruder == nil then
        log.error("guard: the scene needs a guard and an intruder")
        self.phase = "failed"
    end
end

-- What the guard's behaviour tree says it is doing: "patrol", "investigate",
-- "chase" or "search".
function director:mode()
    local tree = self.guard:get_component("behavior_tree")
    return tree and tree:blackboard():get("mode")
end

-- Where the guard's search query sent it, or nil before it picks a spot (its
-- tree forgets the last one as each search starts).
function director:search_spot()
    local tree = self.guard:get_component("behavior_tree")
    return tree and tree:blackboard():get("search_spot")
end

function director:enter(phase)
    self.phase = phase
    self.since = self.time
end

-- True once done() holds; an error, and the checks end, when it has not
-- within seconds of the step starting.
function director:within(seconds, done, what)
    if done() then
        return true
    end
    if self.time - self.since > seconds then
        log.error("guard: " .. what .. " within " .. seconds .. " s")
        self.phase = "failed"
    end
    return false
end

-- A place ahead of the guard, on the way it walks, that the intruder can
-- step out to and be seen at; nil while the guard stands, or walks towards
-- a wall or a pillar.
function director:spot_in_front()
    local position = self.guard.position
    local velocity = self.guard:get_component("nav_agent"):velocity()
    if self:mode() ~= "patrol" or velocity.x * velocity.x + velocity.y * velocity.y < 1 then
        return nil
    end
    local flat = vec3.normalize(vec3(velocity.x, velocity.y, 0))
    local spot = navigation.nearest(position + flat * step_out)
    if spot == nil or flat_distance(spot, position) < step_out - 1 then
        return nil
    end
    local eye = position + vec3(0, 0, 1.6)
    local aim = spot + vec3(0, 0, 1)
    local distance = vec3.distance(eye, aim)
    if physics.raycast(eye, vec3.normalize(aim - eye), distance) ~= nil then
        return nil
    end
    return spot
end

function director:on_update(dt)
    self.time = self.time + dt
    local phase = self.phase
    if phase == "wait" then
        if navigation.ready() then
            navigation.set_debug_draw(true)
            perception.set_debug_draw(true)
            ai.set_debug_draw(true)
            self.start = self.guard.position
            self:enter("patrol")
        elseif self.time > 10 then
            log.error("guard: the navigation mesh was not built within 10 s")
            self.phase = "failed"
        end
    elseif phase == "patrol" then
        if self:within(8, function()
                return self:mode() == "patrol" and flat_distance(self.guard.position, self.start) > 1
            end, "the guard did not set out on its patrol") then
            perception.noise(noise_at, noise_radius, self.intruder)
            self:enter("hear")
        end
    elseif phase == "hear" then
        if self:within(1.5, function() return self:mode() == "investigate" end, "the guard did not hear the noise") then
            log.info("guard: the guard heard the noise and goes to see")
            self:enter("investigate")
        end
    elseif phase == "investigate" then
        if self:within(15, function() return flat_distance(self.guard.position, noise_at) < near end,
                "the guard did not reach the noise") then
            self:enter("after_noise")
        end
    elseif phase == "after_noise" then
        if self:within(6, function() return self:mode() == "patrol" end,
                "the guard did not patrol again after the noise") then
            self:enter("step_out")
        end
    elseif phase == "step_out" then
        -- The intruder waits for a clear view of the guard's way.
        local spot = self:spot_in_front()
        if spot ~= nil then
            self.intruder.position = spot
            self:enter("spotted")
        elseif self.time - self.since > 20 then
            log.error("guard: the guard never faced open ground within 20 s")
            self.phase = "failed"
        end
    elseif phase == "spotted" then
        if self:within(1.5, function() return self:mode() == "chase" end,
                "the guard did not see the intruder in front of it") then
            log.info("guard: the guard saw the intruder and gives chase")
            self.chase_from = flat_distance(self.guard.position, self.intruder.position)
            self:enter("chase")
        end
    elseif phase == "chase" then
        if self:within(6, function()
                return flat_distance(self.guard.position, self.intruder.position) < self.chase_from - near
            end, "the guard did not close in on the intruder") then
            -- The intruder slips behind the wall.
            self.last_seen = self.intruder.position
            self.intruder.position = hidden
            self:enter("lost")
        end
    elseif phase == "lost" then
        if self:within(1.5, function() return self:mode() == "search" end,
                "the guard did not search once the intruder slipped away") then
            log.info("guard: the intruder slipped away; the guard searches where it last saw it")
            self:enter("search")
        end
    elseif phase == "search" then
        if self:within(15, function()
                return self:search_spot() ~= nil and flat_distance(self.guard.position, self.last_seen) < near
            end, "the guard did not search where it last saw the intruder, at a spot its query picked") then
            self:enter("after_search")
        end
    elseif phase == "after_search" then
        if self:within(8, function() return self:mode() == "patrol" end,
                "the guard did not patrol again after searching") then
            log.info("guard: every check passed; the round starts again")
            self:enter("rest")
        end
    elseif phase == "rest" and self.time - self.since > 3 then
        self.start = self.guard.position
        self:enter("patrol")
    end
end

return director
