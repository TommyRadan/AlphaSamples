-- The spring bones sample's robot (projects/spring_bones): it spawns the
-- robot with a tail and antennae (models/robot/robot_springy.gltf) under its
-- node, plays its graph idle and runs a rig (rigs/robot_springs.rig.json)
-- of three springs over the graph's pose: the tail, kept off the legs, and
-- each antenna, kept off the head. No clip moves them.
--
-- Every few seconds the script turns the robot a quarter turn on the spot,
-- left and right in turn, quickly enough that the tail swings wide, then
-- holds it still.
--
-- It measures where the tail's and the antennae's tips sit once they have
-- settled, each from its chain's root joint in the robot's own frame (so the
-- idle's bob and sway, which the hips and the head carry the roots by, do
-- not count), and checks each turn: the tail's tip must lag behind the turn
-- by at least min_lag, and every tip must be back within settle_tolerance of
-- where it sat within settle_seconds of the turn's end. A check that fails is
-- an error, so a smoke run fails on it.
local turner = {
    properties = {
        model = "models/robot/robot_springy.gltf",
        graph = "animation/robot.animgraph.json",
        rig = "rigs/robot_springs.rig.json",
        turn_degrees = 90.0,
        turn_seconds = 0.4, -- how long each turn takes
        hold_seconds = 3.6, -- how long the robot stands still after each turn
        settle_seconds = 1.6, -- the budget for the tips to settle after a turn
        settle_tolerance = 0.03, -- metres a tip may sit from its rest
        min_lag = 0.06, -- metres the tail's tip must swing out behind a turn
        rest_seconds = 2.0, -- the wait, once the model is in, before the rest is measured
    },
}

-- Each spring's tip and the root of its chain.
local tips = { "tail_4", "antenna_l_3", "antenna_r_3" }
local roots = { tail_4 = "tail_1", antenna_l_3 = "antenna_l_1", antenna_r_3 = "antenna_r_1" }

function turner:on_start()
    self.clock = 0
    self.yaw = self.node.euler.z
    self.turns = 0
    self.passed = 0
    self.node:add_model(assets.model(self.model), function(min)
        if min then
            self:attach()
        end
    end)
end

function turner:attach()
    local hips = self.node:find("hips")
    local animator = hips ~= nil and hips:get_component("animator") or nil
    if animator == nil then
        log.error("spring bones: the robot model has no animator")
        return
    end
    animator:set_graph(self.graph)
    animator:set_rig(self.rig)
    self.tips = {}
    self.roots = {}
    for _, name in ipairs(tips) do
        local tip = self.node:find(name)
        local root = self.node:find(roots[name])
        if tip == nil or root == nil then
            log.error("spring bones: the robot model has no joint '" .. name .. "' or '" .. roots[name] .. "'")
            return
        end
        self.tips[name] = tip
        self.roots[name] = root
    end
    -- The springs start from the pose here: the clock counts from now.
    self.clock = 0
    self.animator = animator
end

-- A tip's place from its chain's root in the robot's frame: x forward, y to its left, z up.
function turner:local_offset(name)
    local offset = self.tips[name].world_position - self.roots[name].world_position
    local c, s = math.cos(-self.yaw), math.sin(-self.yaw)
    return vec3(offset.x * c - offset.y * s, offset.x * s + offset.y * c, offset.z)
end

-- On the fixed steps, as the animator steps its rig's springs: a slow frame
-- runs only so many of them, so a clock of frame time would outrun the
-- springs and judge them before they had the time to settle.
function turner:on_fixed_update(dt)
    if self.animator == nil then
        return
    end
    self.clock = self.clock + dt
    if self.rest == nil then
        if self.clock >= self.rest_seconds then
            self.rest = {}
            for _, name in ipairs(tips) do
                self.rest[name] = self:local_offset(name)
            end
            self:begin_turn()
        end
        return
    end

    local turn = self.turn
    local t = self.clock - turn.start
    if t < self.turn_seconds then
        local f = t / self.turn_seconds
        local eased = f * f * (3 - 2 * f)
        self.yaw = turn.from + turn.direction * math.rad(self.turn_degrees) * eased
    else
        self.yaw = turn.from + turn.direction * math.rad(self.turn_degrees)
    end
    self.node.rotation = quat.from_euler(vec3(0, 0, self.yaw))

    -- The tail's swing sideways, the way the robot turned: behind a turn to
    -- the left the tail's tip stays to the right in the world, which the
    -- robot's frame sees to its left.
    local tail = self:local_offset("tail_4")
    turn.lag = math.max(turn.lag, (tail.y - self.rest.tail_4.y) * turn.direction)

    if t >= self.turn_seconds + self.settle_seconds and not turn.checked then
        turn.checked = true
        self:check(turn)
    end
    if t >= self.turn_seconds + self.hold_seconds then
        self:begin_turn()
    end
end

function turner:begin_turn()
    local direction = (self.turns % 2 == 0) and 1 or -1
    self.turn = { start = self.clock, from = self.yaw, direction = direction, lag = 0, checked = false }
end

function turner:check(turn)
    self.turns = self.turns + 1
    local ok = true
    if turn.lag < self.min_lag then
        ok = false
        log.error(string.format("spring bones: the tail swung out only %.3f m behind turn %d", turn.lag, self.turns))
    end
    for _, name in ipairs(tips) do
        local off = vec3.distance(self:local_offset(name), self.rest[name])
        if off > self.settle_tolerance then
            ok = false
            log.error(string.format("spring bones: %.1f s after turn %d the %s is %.3f m from its rest",
                self.settle_seconds, self.turns, name, off))
        end
    end
    if ok then
        self.passed = self.passed + 1
    end
    log.info(string.format("spring bones: turn %d, the tail swung out %.3f m; %d of %d turns settled in time",
        self.turns, turn.lag, self.passed, self.turns))
end

return turner
