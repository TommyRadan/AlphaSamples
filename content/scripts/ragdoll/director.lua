-- The ragdoll sample's director (projects/ragdoll). It builds the ground and
-- two robots (scripts/ragdoll/robot.lua), each on a character controller
-- with the robot's ragdoll laid over its skeleton, and throws balls at them
-- (scripts/ragdoll/ball.lua):
--
-- - the first robot's ragdoll follows its animation, kinematic, until a
--   ball hits it: then it goes limp, takes the ball's momentum where the
--   ball hit and falls. Once it lies still it gets up where it lies, its
--   character standing up there and the pose blending from the one it lies
--   in back to its animation, and the next ball comes, from another side;
-- - the second robot's ragdoll is powered and pinned: its motors hold the
--   animated pose, its hips on their animated place, so a ball makes its
--   upper body give way and sway back to the pose without it falling;
-- - the third robot walks a circle (scripts/ragdoll/walker.lua), its
--   ragdoll playing the profile "upper_body": its hips and legs follow the
--   walk while its upper body holds it with motors. A ball makes the upper
--   body stagger, weakened where the ball struck, while the legs walk on;
--   then a strong blow takes all the strength out of its upper body, which
--   tips its centre of mass past its feet, so its balance is lost: it falls,
--   lies still, gets up where it lies and walks on.
--
-- The director checks the robots as it goes. Each step of a round must come
-- within its budget of game time: the ball hits, the first robot falls,
-- comes to rest, gets up and stands, the second staggers and steadies. A
-- step whose budget runs out, or a robot that stands too low or falls when
-- it should not, is an error, so a smoke run with --fail-on-error fails on
-- it; a run that ends before a budget is spent fails nothing. Every step the
-- first robot is limp, its joints must hold: each part stays as far from
-- the part its joint ties it to as the bone between them is long. While
-- the walking robot staggers, its legs must keep the walk and it must not
-- fall; after the blow it must fall, get up and stand within its budgets.
--
-- On an engine built without physics the robots only play their animation.
local director = {
    properties = {
        ball_speed = 14.0, -- metres per second
        ball_mass = 4.0, -- kilograms
        throw_distance = 2.5, -- metres from the chest the ball sets off
        blend_seconds = 1.0, -- seconds the first robot blends back to its animation over as it gets up
        pause = 1.5, -- seconds between one round and the next ball
    },
}

local falls_home = vec3(0, -1.5, 0)
local powered_home = vec3(0, 1.5, 0)
-- The walking robot walks a circle west of the others, setting off on it.
local walker_home = vec3(-7.5, -3.5, 0)
local walker_center = vec3(-7.5, 0, 0)
local ball_diameter = 0.25
-- The seconds of its walk the walker's velocity is measured over.
local velocity_window = 0.3
local gravity = 9.81

-- The sides, across the ground, the first robot is hit from in turn; away
-- from the second robot, so it never falls onto it.
local sides = { vec3(1, 0, 0), vec3(0.6, 0.8, 0) }

-- Each part of the robot's ragdoll and the part its joint ties it to.
local bones = {
    { "spine", "hips" },
    { "head", "spine" },
    { "upper_arm_l", "spine" },
    { "lower_arm_l", "upper_arm_l" },
    { "upper_arm_r", "spine" },
    { "lower_arm_r", "upper_arm_r" },
    { "upper_leg_l", "hips" },
    { "lower_leg_l", "upper_leg_l" },
    { "foot_l", "lower_leg_l" },
    { "upper_leg_r", "hips" },
    { "lower_leg_r", "upper_leg_r" },
    { "foot_r", "lower_leg_r" },
}

-- The checks' limits.
local check = {
    -- Seconds from a throw for the ball to hit the robot.
    hit_within = 1.0,
    -- Seconds from the hit for the first robot's head to come down, and how
    -- low it comes, in metres: a standing robot's head is 1.6 m up.
    fall_within = 2.5,
    fallen_head = 0.7,
    -- Seconds from the hit for it to lie still: its fastest part slower
    -- than rest_speed (metres per second) for rest_seconds, or asleep.
    rest_within = 6.0,
    rest_speed = 0.25,
    rest_seconds = 0.5,
    -- Seconds past the blend for getting up to finish, and how high its
    -- head stands once it has, in metres.
    stand_slack = 0.5,
    standing_head = 1.45,
    -- Metres a joint may stretch while limp.
    bone_slack = 0.08,
    -- How far the second robot's head must sway from where the pose holds
    -- it, in metres, within stagger_seconds of the hit; how close it comes
    -- back within steady_within; and how low it never comes.
    stagger = 0.08,
    stagger_seconds = 1.0,
    steady_within = 2.5,
    steady = 0.06,
    upright_head = 1.3,
    -- The walking robot: how far its head must sway from the walk within
    -- stagger_seconds of the ball, how far its legs may stray from the walk
    -- meanwhile, in metres; and the seconds it has to fall after the blow,
    -- to start getting up once fallen, and to stand once getting up.
    walker_stagger = 0.02,
    walker_legs = 0.02,
    topple_within = 3.0,
    lie_within = 8.0,
    rise_within = 3.0,
}

-- The parts of the walking robot's legs, which follow the walk.
local legs = { "upper_leg_l", "lower_leg_l", "foot_l", "upper_leg_r", "lower_leg_r", "foot_r" }

local function painted(color, roughness)
    local paint = materials.create("standard")
    paint:set("base_color", color)
    paint:set("roughness", roughness)
    return paint
end

function director:on_start()
    self.time = 0
    self.failed = {}
    self.balls = {}
    self.has_physics = physics ~= nil
    local scene = self.node:scene()

    local ground = scene:create_node("ground", self.node)
    ground.position = vec3(0, 0, -0.5)
    ground:add_component("mesh", {
        mesh = assets.mesh("box:30x30x1:1x1x1:position_uv_normal_tangent"),
        material = painted(vec3(0.62, 0.63, 0.66), 0.9),
    })
    self.ball_paint = painted(vec3(1.0, 0.45, 0.1), 0.4)
    self.ball_mesh = assets.mesh("sphere:32x64:position_uv_normal_tangent")

    if not self.has_physics then
        log.info("ragdoll: the engine has no physics; the robots only play their animation")
        self:spawn("robot_falls", falls_home, {})
        self:spawn("robot_powered", powered_home, {})
        self:spawn("robot_walker", walker_home, {}, "scripts/ragdoll/walker.lua")
        return
    end
    ground:add_component("collider", {})

    self.falls = self:spawn("robot_falls", falls_home, { mode = "kinematic" })
    self.powered = self:spawn("robot_powered", powered_home, {
        mode = "powered",
        pinned = true,
        -- Torque enough to hold the pose against gravity, too little to stop a ball's blow at once.
        motor_max_torque = 80.0,
    })
    self.walker = self:spawn("robot_walker", walker_home,
        { center_x = walker_center.x, center_y = walker_center.y, radius = 3.5 }, "scripts/ragdoll/walker.lua")
    self.falls.step = director.step_falls
    self.powered.step = director.step_powered
    self.walker.step = director.step_walker
    self.robots = { self.falls, self.powered, self.walker }

    events.on("ragdoll_ball_hit", function(hit)
        self:on_ball_hit(hit)
    end)
end

-- A robot on a character controller at home, its script (by default
-- scripts/ragdoll/robot.lua) given properties.
function director:spawn(name, home, properties, script_path)
    local scene = self.node:scene()
    local node = scene:create_node(name, self.node)
    node.position = home
    if self.has_physics then
        node:add_component("character_controller", {
            radius = 0.3,
            height = 1.8,
            mass = 70.0,
            layer = physics.layer("character"),
        })
    end
    local script = node:add_script(script_path or "scripts/ragdoll/robot.lua", properties)
    return { node = node, script = script, home = home, phase = "spawning", since = 0, round = 0 }
end

-- Logs message as an error, once per kind of failure, so a smoke run fails
-- without the log flooding.
function director:fail(kind, message)
    if not self.failed[kind] then
        self.failed[kind] = true
        log.error("ragdoll: " .. message)
    end
end

function director:enter(robot, phase)
    robot.phase = phase
    robot.since = self.time
end

-- True once done holds; an error, and the robot's checks end, when it has
-- not within seconds of the step starting.
function director:within(robot, seconds, done, what)
    if done then
        return true
    end
    if self.time - robot.since > seconds then
        self:fail(robot.node.name .. robot.phase, robot.node.name .. " " .. what .. " within " .. seconds .. " s")
        robot.phase = "failed"
    end
    return false
end

-- Throws a ball at the robot's chest from side, aimed so that it flies
-- straight at it under gravity, ahead of it as far as lead (its velocity)
-- carries it over the flight.
function director:throw(robot, side, lead)
    local chest = robot.body:part_position("spine") + vec3(0, 0, 0.22)
    if lead ~= nil then
        chest = chest + lead * (self.throw_distance / self.ball_speed)
    end
    local flight = self.throw_distance / self.ball_speed
    local ball = self.node:scene():create_node("ball", self.node)
    ball.position = chest + side * self.throw_distance
    ball.scale = vec3(ball_diameter, ball_diameter, ball_diameter)
    ball:add_component("mesh", { mesh = self.ball_mesh, material = self.ball_paint })
    ball:add_component("collider", { shape = "sphere", layer = physics.layer("ball") })
    ball:add_component("rigidbody", {
        type = "dynamic",
        mass = self.ball_mass,
        linear_velocity = side * -self.ball_speed + vec3(0, 0, 0.5 * gravity * flight),
    })
    ball:add_script("scripts/ragdoll/ball.lua")
    self.balls[#self.balls + 1] = { node = ball, born = self.time }
end

-- The robot whose part (or the robot itself) node is, or nil.
function director:robot_of(node)
    local at = node
    while at ~= nil do
        for _, robot in ipairs(self.robots) do
            if at.name == robot.node.name then
                return robot
            end
        end
        at = at.parent
    end
    return nil
end

function director:on_ball_hit(hit)
    local robot = self:robot_of(hit.on)
    if robot == nil or robot.phase ~= "thrown" then
        return
    end
    if robot == self.walker then
        -- The ball has pushed the part it struck; the hit weakens it and its neighbours.
        robot.body:hit(hit.point, vec3(0, 0, 0), { drop = 0.8, spread = 1, recovery = 1.5 })
        robot.sway = 0
        robot.legs = 0
        self:enter(robot, "staggering")
    elseif robot == self.falls then
        -- Limp from the next step on, pushed by the ball where it hit.
        robot.body:set_mode("simulated")
        robot.body:add_impulse(hit.momentum, hit.point)
        robot.hit_at = self.time
        robot.still = 0
        self:enter(robot, "falling")
    else
        robot.sway = 0
        self:enter(robot, "staggering")
    end
end

-- How long each bone of the robot's ragdoll is, from where its parts stand.
function director:measure_bones(robot)
    robot.lengths = {}
    for i, bone in ipairs(bones) do
        local part = robot.body:part_position(bone[1])
        local parent = robot.body:part_position(bone[2])
        if part == nil or parent == nil then
            self:fail("parts", robot.node.name .. "'s ragdoll has no part on " .. bone[1] .. " or " .. bone[2])
            return false
        end
        robot.lengths[i] = vec3.length(part - parent)
    end
    return true
end

function director:check_bones(robot)
    for i, bone in ipairs(bones) do
        local stretch = vec3.length(robot.body:part_position(bone[1]) - robot.body:part_position(bone[2]))
            - robot.lengths[i]
        if math.abs(stretch) > check.bone_slack then
            self:fail("bones", string.format("%s's %s is %.2f m from where its joint to %s holds it",
                robot.node.name, bone[1], math.abs(stretch), bone[2]))
        end
    end
end

-- The first robot: thrown at, falls, lies still, gets up, round after round.
function director:step_falls(robot, dt)
    local body = robot.body
    if robot.phase == "waiting" then
        if self.time - robot.since >= self.pause then
            self:throw(robot, sides[robot.round % #sides + 1])
            self:enter(robot, "thrown")
        end
    elseif robot.phase == "thrown" then
        self:within(robot, check.hit_within, false, "was not hit by the ball thrown at it")
    elseif robot.phase == "falling" then
        self:check_bones(robot)
        if self:within(robot, check.fall_within, body:part_position("head").z < check.fallen_head,
                "did not fall over once hit") then
            robot.phase = "lying"
        end
    elseif robot.phase == "lying" then
        self:check_bones(robot)
        robot.still = body.speed < check.rest_speed and robot.still + dt or 0
        robot.since = robot.hit_at
        if self:within(robot, check.rest_within, body.sleeping or robot.still >= check.rest_seconds,
                "did not come to rest once hit") then
            if not body:recover(self.blend_seconds) then
                self:fail("recover", robot.node.name .. " could not get up where it lies")
                robot.phase = "failed"
                return
            end
            robot.rest_seconds = self.time - robot.hit_at
            self:enter(robot, "getting_up")
        end
    elseif robot.phase == "getting_up" then
        if self:within(robot, self.blend_seconds + check.stand_slack, body.blend == 0,
                "did not blend back to its animation as it got up") then
            local head = body:part_position("head")
            if head.z < check.standing_head then
                self:fail("standing", string.format("%s got up with its head %.2f m up, lower than a robot stands",
                    robot.node.name, head.z))
            end
            robot.round = robot.round + 1
            log.info(string.format("ragdoll: %s fell, lay still %.1f s after the hit and got up (round %d)",
                robot.node.name, robot.rest_seconds, robot.round))
            -- Back home once the falls have carried it off it, so it never
            -- drifts, round after round, into the way of another robot (the
            -- powered one, or a ball thrown at it from the side, would meet
            -- that robot first).
            if vec3.length(robot.node.world_position - robot.home) > 0.5 then
                robot.node.position = robot.home
                robot.node.rotation = quat(1, 0, 0, 0)
            end
            self:enter(robot, "waiting")
        end
    end
end

-- The second robot: thrown at, staggers on its powered ragdoll and steadies.
function director:step_powered(robot, dt)
    local body = robot.body
    local head = body:part_position("head")
    if head.z < check.upright_head then
        self:fail("upright", string.format("%s's head came down to %.2f m; its pinned, powered ragdoll fell",
            robot.node.name, head.z))
    end
    if robot.phase == "waiting" then
        robot.rest_head = head
        if self.time - robot.since >= self.pause + 1.0 then
            self:throw(robot, vec3(1, 0, 0))
            self:enter(robot, "thrown")
        end
    elseif robot.phase == "thrown" then
        self:within(robot, check.hit_within, false, "was not hit by the ball thrown at it")
    elseif robot.phase == "staggering" then
        robot.sway = math.max(robot.sway, vec3.length(head - robot.rest_head))
        if self.time - robot.since >= check.stagger_seconds then
            if robot.sway < check.stagger then
                self:fail("stagger", string.format("%s swayed %.2f m when the ball hit it; its powered ragdoll did "
                    .. "not give way", robot.node.name, robot.sway))
            end
            self:enter(robot, "steadying")
        end
    elseif robot.phase == "steadying" then
        if self:within(robot, check.steady_within, vec3.length(head - robot.rest_head) < check.steady,
                "did not steady back to its pose after the ball hit it") then
            robot.round = robot.round + 1
            log.info(string.format("ragdoll: %s swayed %.2f m and steadied (round %d)", robot.node.name, robot.sway,
                robot.round))
            self:enter(robot, "waiting")
        end
    end
end

-- The largest of how far the walking robot's leg parts are from the walk.
local function legs_off(body)
    local most = 0
    for _, part in ipairs(legs) do
        most = math.max(most, body:part_offset(part) or 0)
    end
    return most
end

-- The third robot: walks, staggers under a ball, falls under a blow, gets up.
function director:step_walker(robot, dt)
    local body = robot.body
    -- Its velocity over the last stretch of its walk, not one step: the
    -- parts are posed once a rendered frame, so from one fixed step to the
    -- next they may not have moved, or have moved two steps' worth, and
    -- the ball thrown ahead of it would miss.
    local hips = body:part_position("hips")
    robot.track = robot.track or {}
    robot.track[#robot.track + 1] = { time = self.time, at = hips }
    while #robot.track > 2 and self.time - robot.track[2].time >= velocity_window do
        table.remove(robot.track, 1)
    end
    local oldest = robot.track[1]
    local span = self.time - oldest.time
    robot.velocity = span > 0 and (hips - oldest.at) / span or vec3(0, 0, 0)
    if robot.phase == "waiting" then
        if self.time - robot.since >= self.pause + 2.0 then
            -- From its left, ahead of where it walks.
            local side = vec3.normalize(vec3.cross(vec3(0, 0, 1), robot.velocity + vec3(0.001, 0, 0)))
            self:throw(robot, side, robot.velocity)
            self:enter(robot, "thrown")
        end
    elseif robot.phase == "thrown" then
        self:within(robot, check.hit_within, false, "was not hit by the ball thrown at it")
    elseif robot.phase == "staggering" then
        robot.sway = math.max(robot.sway, body:part_offset("head") or 0)
        robot.legs = math.max(robot.legs, legs_off(body))
        if body.balance_state ~= "standing" then
            self:fail("walker_fell", robot.node.name .. " fell under a ball that should only make it stagger")
            robot.phase = "failed"
            return
        end
        if self.time - robot.since >= check.stagger_seconds then
            if robot.sway < check.walker_stagger then
                self:fail("walker_stagger", string.format("%s's upper body swayed %.2f m under the ball; it did not "
                    .. "react", robot.node.name, robot.sway))
            end
            if robot.legs > check.walker_legs then
                self:fail("walker_legs", string.format("%s's legs strayed %.3f m from its walk as its upper body "
                    .. "staggered", robot.node.name, robot.legs))
            end
            log.info(string.format("ragdoll: %s staggered %.2f m with its legs within %.3f m of the walk",
                robot.node.name, robot.sway, robot.legs))
            self:enter(robot, "steadying")
        end
    elseif robot.phase == "steadying" then
        if self.time - robot.since >= self.pause then
            -- A blow to the chest that takes the strength out of the whole upper
            -- body, from the side, where the ground between the feet is narrow.
            local chest = body:part_position("spine") + vec3(0, 0, 0.22)
            local side = vec3.normalize(vec3.cross(vec3(0, 0, 1), robot.velocity + vec3(0.001, 0, 0)))
            local push = side * -150.0
            body:hit(chest, push, { drop = 1.0, spread = 3, recovery = 4.0 })
            self:enter(robot, "toppling")
        end
    elseif robot.phase == "toppling" then
        if self:within(robot, check.topple_within, body.balance_state == "fallen",
                "did not lose its balance under a blow that took the strength out of its upper body") then
            self:enter(robot, "lying")
        end
    elseif robot.phase == "lying" then
        if self:within(robot, check.lie_within, body.balance_state == "getting_up", "did not get up once it fell") then
            self:enter(robot, "rising")
        end
    elseif robot.phase == "rising" then
        if self:within(robot, check.rise_within, body.balance_state == "standing", "did not stand up again") then
            local head = body:part_position("head")
            if head.z < check.standing_head then
                self:fail("walker_standing", string.format("%s got up with its head %.2f m up, lower than a robot "
                    .. "stands", robot.node.name, head.z))
            end
            robot.round = robot.round + 1
            log.info(string.format("ragdoll: %s fell under the blow, got up and walks on (round %d)",
                robot.node.name, robot.round))
            self:enter(robot, "waiting")
        end
    end
end

function director:on_fixed_update(dt)
    if not self.has_physics then
        return
    end
    self.time = self.time + dt
    for _, robot in ipairs(self.robots) do
        if robot.phase == "spawning" then
            robot.body = robot.script:body()
            if robot.body ~= nil and robot.body.simulated and self:measure_bones(robot) then
                self:enter(robot, "waiting")
            end
        elseif robot.phase ~= "failed" then
            robot.step(self, robot, dt)
        end
    end
    -- The balls go a few seconds after they are thrown.
    for i = #self.balls, 1, -1 do
        if self.time - self.balls[i].born > 4.0 then
            self.node:scene():destroy_node(self.balls[i].node)
            table.remove(self.balls, i)
        end
    end
end

return director
