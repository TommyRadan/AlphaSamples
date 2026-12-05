-- The animation graph sample's character (projects/animation_graph), for a
-- node that carries a character controller: it spawns the robot model
-- (models/robot/robot.gltf) under its node and plays the animation graph
-- (animation/robot.animgraph.json) on the robot's animator, setting the
-- graph's parameters every step from how the character moves. The graph
-- blends idle, walk and run by speed, turns on the spot by the turn rate,
-- and jumps on a trigger, cross-fading between them.
--
-- W walks forward (with shift, runs), S walks back, A and D turn, space
-- jumps. Left alone, the robot follows its own program: it walks, runs,
-- jumps, turns round on the spot and comes back, round and round, so a
-- headless run plays every state. Each state the robot reaches for the
-- first time is logged.
local robot = {
    properties = {
        walk_speed = 1.5, -- metres per second
        run_speed = 4.5, -- metres per second
        jump_speed = 4.5, -- metres per second, up
        turn_speed = math.pi / 1.5, -- radians per second: half a turn in a second and a half
        idle_seconds = 3.0, -- seconds without input before the program takes over again
        model = "models/robot/robot.gltf",
        graph = "animation/robot.animgraph.json",
    },
}

-- The program: each step how long it lasts, how fast the robot goes
-- ("walk" or "run"), which way it turns (+1 left, -1 right) and whether it
-- jumps as it starts. It walks and runs out, jumps, turns round and does the
-- same back, so it ends where it began.
local program = {
    { seconds = 1.0 },
    { seconds = 1.5, pace = "walk" },
    { seconds = 1.5, pace = "run" },
    { seconds = 1.0, pace = "run", jump = true },
    { seconds = 1.0 },
    { seconds = 1.5, turn = 1 },
    { seconds = 1.5, pace = "walk" },
    { seconds = 1.5, pace = "run" },
    { seconds = 1.0, pace = "run", jump = true },
    { seconds = 1.0 },
    { seconds = 1.5, turn = -1 },
}

local function bind_controls()
    input.bind_action("robot_forward", { "key:w", "gamepad_axis:left_y-" })
    input.bind_action("robot_back", { "key:s", "gamepad_axis:left_y+" })
    input.bind_action("robot_left", { "key:a", "gamepad_axis:left_x-" })
    input.bind_action("robot_right", { "key:d", "gamepad_axis:left_x+" })
    input.bind_action("robot_run", { "key:left_shift", "gamepad_button:left_shoulder" })
    input.bind_action("robot_jump", { "key:space", "gamepad_button:south" })
end

function robot:on_start()
    bind_controls()
    -- A node's character_controller() is bound only when the engine has physics.
    if self.node.character_controller ~= nil then
        self.character = self.node:character_controller()
    else
        log.info("animation graph: the engine has no physics; the robot animates on the spot")
    end
    self.yaw = self.node.euler.z
    self.idle = self.idle_seconds
    self.step = 1
    self.step_time = 0
    self.reached = {}
    self.node:add_model(assets.model(self.model), function(min)
        if min then
            self:attach()
        end
    end)
end

-- Once the model has spawned: its animator plays the graph.
function robot:attach()
    local hips = self.node:find("hips")
    local animator = hips ~= nil and hips:get_component("animator") or nil
    if animator == nil then
        log.error("animation graph: the robot model has no animator")
        return
    end
    animator:set_graph(self.graph)
    self.animator = animator
end

-- What the controls ask for this step: speed (m/s along where the robot
-- faces), turn (-1..1) and jump; nil when nothing is held.
function robot:controlled()
    local forward = (input.is_action_down("robot_forward") and 1 or 0) - (input.is_action_down("robot_back") and 1 or 0)
    local turn = (input.is_action_down("robot_left") and 1 or 0) - (input.is_action_down("robot_right") and 1 or 0)
    local jump = input.was_action_pressed("robot_jump")
    if forward == 0 and turn == 0 and not jump then
        return nil
    end
    local pace = input.is_action_down("robot_run") and self.run_speed or self.walk_speed
    return { speed = forward * pace, turn = turn, jump = jump }
end

-- What the program asks for this step.
function robot:programmed(dt)
    local step = program[self.step]
    local starting = self.step_time == 0
    self.step_time = self.step_time + dt
    if self.step_time >= step.seconds then
        self.step = self.step % #program + 1
        self.step_time = 0
    end
    local speed = 0
    if step.pace == "walk" then
        speed = self.walk_speed
    elseif step.pace == "run" then
        speed = self.run_speed
    end
    return { speed = speed, turn = step.turn or 0, jump = starting and step.jump == true }
end

function robot:on_fixed_update(dt)
    local wanted = self:controlled()
    if wanted ~= nil then
        self.idle = 0
    else
        self.idle = self.idle + dt
        wanted = self.idle >= self.idle_seconds and self:programmed(dt) or { speed = 0, turn = 0, jump = false }
    end

    -- Turn the robot, and walk it the way it faces.
    self.yaw = self.yaw + wanted.turn * self.turn_speed * dt
    self.node.rotation = quat.from_euler(vec3(0, 0, self.yaw))
    local facing = vec3(math.cos(self.yaw), math.sin(self.yaw), 0)

    local grounded = true
    local speed = math.abs(wanted.speed)
    if self.character ~= nil then
        local character = self.character
        character:move(facing * wanted.speed)
        grounded = character.grounded
        if wanted.jump and grounded then
            character:jump(self.jump_speed)
        end
        -- The graph follows how fast the robot moves, so a crate or a wall that holds it up slows its legs.
        local moved = character.velocity
        speed = vec3.length(vec3(moved.x, moved.y, 0))
    end

    local animator = self.animator
    if animator == nil then
        return
    end
    animator:set_float("speed", speed)
    animator:set_float("turn", wanted.turn)
    animator:set_bool("grounded", grounded)
    if wanted.jump and grounded then
        animator:set_trigger("jump")
    end
end

function robot:on_update()
    local animator = self.animator
    if animator == nil then
        return
    end
    local state = animator:state()
    if not self.reached[state] then
        self.reached[state] = true
        log.info("animation graph: the robot reached its '" .. state .. "' state")
    end
end

return robot
