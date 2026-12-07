-- The crowd sample's director (projects/crowd): it spawns a crowd of the
-- animation graph sample's robots (models/robot/robot.gltf), each playing
-- the robot's graph (animation/robot.animgraph.json) at a stroll and
-- turning as it goes, so its root motion walks it round a small circle, in
-- rows from a few metres ahead of the camera out to 65 m and in two rows
-- behind it. The project turns the animation update level of detail on
-- (its animation.update_lod setting): an animator the camera sees within
-- 10 m (animation.lod_distance) advances every fixed step, one farther away
-- every second, fourth or eighth step as the distance doubles, and one the
-- camera does not see every eighth, so the far rows and the rows behind the
-- camera cost a fraction of the near ones.
--
-- The director measures the saving once every robot has spawned: it counts
-- how many times the crowd's animators advance over a window of fixed steps
-- with the update LOD turned off on each of them (set_update_lod(false)),
-- then over as many steps with it on again, and logs both counts. It checks
-- that each robot advanced as often as its row calls for (every step in the
-- near rows, every second, fourth or eighth farther out, every eighth
-- behind the camera) and that the crowd as a whole advanced at most half as
-- often with the update LOD on; a check that fails is an error, as is a
-- crowd that has not been measured within a budget of game time.
local director = {
    properties = {
        model = "models/robot/robot.gltf",
        graph = "animation/robot.animgraph.json",
        camera = "camera",
        speed = 0.75, -- metres per second: the graph's stroll
        radius = 1.2, -- metres: the circle each robot strolls round
    },
}

-- The rows, by how far ahead of the camera their circles' centres stand
-- (behind it below zero), how many robots each holds, how far to either
-- side they spread, and every how many fixed steps the update LOD advances
-- them: each row stands well inside one band of distance (under 10 m, 10 to
-- 20 m, 20 to 40 m, 40 m and on), circles and the camera's sides included.
local rows = {
    { ahead = 4, count = 3, spread = 1.5, interval = 1 },
    { ahead = 7, count = 4, spread = 2.5, interval = 1 },
    { ahead = 13, count = 5, spread = 5, interval = 2 },
    { ahead = 16, count = 5, spread = 5, interval = 2 },
    { ahead = 25, count = 6, spread = 9, interval = 4 },
    { ahead = 32, count = 6, spread = 9, interval = 4 },
    { ahead = 50, count = 8, spread = 15, interval = 8 },
    { ahead = 65, count = 8, spread = 15, interval = 8 },
    { ahead = -6, count = 6, spread = 6, interval = 8 },
    { ahead = -10, count = 6, spread = 8, interval = 8 },
}

-- The checks' limits.
local check = {
    -- The fixed steps each count runs over: a multiple of every interval, so
    -- an animator advances exactly window / interval times in it.
    window = 32,
    -- The most the crowd may advance with the update LOD on, as a share of
    -- how often it advances with it off.
    share = 0.5,
    -- How long, in seconds of game time, the crowd may take to spawn and be
    -- measured.
    measured_within = 30.0,
}

function director:on_start()
    self.robots = {}
    self.ready = 0
    self.step = 0
    self.clock = 0
    local camera = self.node:scene():find(self.camera)
    local eye = camera ~= nil and camera.world_position or vec3(0, 0, 0)
    local model = assets.model(self.model)
    for _, row in ipairs(rows) do
        for i = 1, row.count do
            local index = #self.robots + 1
            -- Every other robot turns the other way, and each starts facing
            -- its own way round its circle.
            local robot = {
                row = row,
                turn = index % 2 == 0 and 1 or -1,
                yaw = 0.7 * index,
            }
            local across = row.count > 1 and -row.spread + 2 * row.spread * (i - 1) / (row.count - 1) or 0
            -- Its circle's centre lies a radius to the side it turns towards.
            local side = vec3(-math.sin(robot.yaw), math.cos(robot.yaw), 0) * (robot.turn * self.radius)
            robot.node = self.node:scene():create_node("robot")
            robot.node.world_position = vec3(eye.x + row.ahead, eye.y + across, 0) - side
            robot.node.rotation = quat.from_euler(vec3(0, 0, robot.yaw))
            robot.node:add_model(model, function(min)
                if min then
                    self:attach(robot)
                end
            end)
            self.robots[index] = robot
        end
    end
end

-- Once a robot's model has spawned: its animator strolls on the graph, its
-- root motion walking the robot.
function director:attach(robot)
    local hips = robot.node:find("hips")
    local animator = hips ~= nil and hips:get_component("animator") or nil
    if animator == nil then
        log.error("crowd: the robot model has no animator")
        return
    end
    animator:set_graph(self.graph)
    animator:set_root_motion(robot.node, "transform")
    animator:set_float("speed", self.speed)
    robot.animator = animator
    self.ready = self.ready + 1
end

-- The counts: the first window with the update LOD off on every animator,
-- the second with it on again, then the checks.
function director:measure()
    self.step = self.step + 1
    if self.step == 1 then
        for _, robot in ipairs(self.robots) do
            robot.animator:set_update_lod(false)
            robot.from = robot.animator:update_count()
        end
    elseif self.step == check.window + 1 then
        for _, robot in ipairs(self.robots) do
            local now = robot.animator:update_count()
            robot.off = now - robot.from
            robot.from = now
            robot.animator:set_update_lod(nil)
        end
    elseif self.step == 2 * check.window + 1 then
        self:judge()
    end
end

function director:judge()
    self.judged = true
    local off, on, wrong = 0, 0, {}
    for _, robot in ipairs(self.robots) do
        local animator = robot.animator
        local count = animator:update_count() - robot.from
        off = off + robot.off
        on = on + count
        local expected = check.window // robot.row.interval
        if robot.off ~= check.window or count ~= expected or animator:update_interval() ~= robot.row.interval then
            wrong[#wrong + 1] = string.format("a robot %d m %s the camera advanced %d times in %d steps with the " ..
                "update LOD off and %d with it on, every %d steps, where its row calls for %d, %d and %d",
                math.abs(robot.row.ahead), robot.row.ahead > 0 and "ahead of" or "behind", robot.off,
                check.window, count, animator:update_interval(), check.window, expected, robot.row.interval)
        end
    end
    log.info(string.format("crowd: the %d robots' animators advanced %d times in %d fixed steps with the update " ..
        "LOD off and %d times with it on (%.0f%%)", #self.robots, off, check.window, on, 100 * on / off))
    for i = 1, math.min(#wrong, 3) do
        log.error("crowd: " .. wrong[i])
    end
    if #wrong > 3 then
        log.error(string.format("crowd: %d more robots advanced as their rows do not call for", #wrong - 3))
    end
    if on > off * check.share then
        log.error(string.format("crowd: with the update LOD on the crowd advanced %.0f%% as often, more than %.0f%%",
            100 * on / off, 100 * check.share))
    end
end

function director:on_fixed_update(dt)
    self.clock = self.clock + dt
    -- Each robot turns as it strolls, so its root motion walks it round its circle.
    local rate = self.speed / self.radius
    for _, robot in ipairs(self.robots) do
        if robot.animator ~= nil then
            robot.yaw = robot.yaw + robot.turn * rate * dt
            robot.node.rotation = quat.from_euler(vec3(0, 0, robot.yaw))
        end
    end
    if self.judged then
        return
    end
    if self.ready == #self.robots then
        self:measure()
    elseif self.clock > check.measured_within and not self.late then
        self.late = true
        log.error(string.format("crowd: %d of the %d robots spawned in %.0f s", self.ready, #self.robots,
            check.measured_within))
    end
end

return director
