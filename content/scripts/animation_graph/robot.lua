-- The animation graph sample's character (projects/animation_graph), for a
-- node that carries a character controller: it spawns the robot model
-- (models/robot/robot.gltf) under its node and plays the animation graph
-- (animation/robot_inertialized.animgraph.json) on the robot's animator,
-- setting the graph's parameters every step. The graph blends idle, stroll,
-- walk, jog and run by speed, turns on the spot by the turn rate and jumps
-- on a trigger, landing into the run; it moves between walking and turning
-- and into the jump by inertialization (the new state plays at once and the
-- old pose's difference from it decays away), so only one state is
-- evaluated and no motion is mixed with another. Its root motion walks the character controller as fast as the
-- planted foot pushes, its foot placement keeps the feet on the stairs and
-- the ramp, and its look-at turns the head to follow the orb that floats
-- ahead of the robot. Its footsteps, events of the stroll, walk, jog and
-- run clips, play a sound from the foot that lands (footsteps.lua, which
-- the robot adds to the node its animator sits on).
--
-- W walks forward (with shift, runs), A and D turn, space jumps. Left
-- alone, the robot follows its own course: it strolls, walks up the stairs,
-- across the landing and down the ramp, jogs, runs, jumps and lands, turns
-- round and walks back, round and round, so a headless run plays every
-- state.
-- Each state the robot reaches for the first time is logged.
--
-- The robot checks itself as it goes, logging an error when its planted
-- foot slides at any pace (strolling and walking, jogging, or running and
-- landing from its jump), a foot sinks into the ground as it lands, its
-- feet leave the stairs or the ramp, its head does not follow the orb, or
-- its footsteps do not name the foot that lands (footsteps.lua). The feet
-- are checked at the frame rate the foot placement is tuned for: only a
-- steady frame, of at most one fixed step after another such frame, counts
-- towards the slide, the landing and the stairs and the ramp, so a slower
-- run judges them over its steady frames alone, or not at all. Every check
-- must judge the robot within a budget of game time on the course, counted
-- over the steady frames, so a robot that never walks it, or never reaches
-- the stairs and the ramp, is an error as well; a run that ends before the
-- budget is spent, or never runs steadily enough to spend it, fails
-- nothing.
local robot = {
    properties = {
        stroll_speed = 0.75, -- metres per second
        walk_speed = 1.5, -- metres per second: the walk clip's own pace
        jog_speed = 3.0, -- metres per second: the jog clip's own pace
        run_speed = 4.5, -- metres per second: the run clip's own pace
        acceleration = 3.0, -- metres per second per second, speeding up
        deceleration = 6.0, -- metres per second per second, slowing down
        jump_speed = 4.5, -- metres per second, up
        turn_speed = math.pi / 1.5, -- radians per second: half a turn in a second and a half
        idle_seconds = 3.0, -- seconds without input before the course takes over again
        model = "models/robot/robot.gltf",
        graph = "animation/robot_inertialized.animgraph.json",
        look_target = "look_target",
    },
}

-- The course, step by step: wait a while, walk at a pace ("stroll", "walk",
-- "jog" or "run") until the robot has passed a point along the x axis
-- (jumping as the step starts), or turn on the spot to face a heading. The
-- robot starts at x = -2 m, the stairs rise from x = 1.4 m to a landing,
-- and a ramp leads down from it to x = 8.2 m.
local course = {
    { wait = 0.5 },
    { pace = "stroll", to = 1.0 },
    { pace = "walk", to = 9.5 },
    { pace = "jog", to = 13.0 },
    { pace = "run", to = 17.0 },
    { pace = "run", to = 21.0, jump = true },
    { wait = 1.0 },
    { face = math.pi },
    { pace = "walk", to = -1.5 },
    { wait = 1.0 },
    { face = 0.0 },
}

-- The checks' limits.
local check = {
    -- How far the robot must cover at each pace over steady frames before
    -- its planted foot is judged there, in metres: its first lap of the
    -- course covers about 34 m strolling and walking, 4 m jogging and 7 m
    -- running and landing.
    slide_distance = { walking = 20.0, jogging = 3.0, running = 5.0 },
    -- How far a foot's sole may be from the ground to stand on it, in metres.
    on_ground = 0.03,
    -- How far the planted foot may slide, as a share of the distance covered.
    slide_share = 0.12,
    -- How deep a foot's sole may sink into the ground as the robot lands, in
    -- metres, judged over the landing and the moment after it.
    landing_sink = 0.01,
    landing_seconds = 0.5,
    -- How many steady frames on the stairs or the ramp the feet are judged
    -- over: at least (once the robot is back on the flat ground) and at most.
    uneven_frames = 20,
    uneven_most = 240,
    -- How far the planted foot's sole may be from the ground on average, in metres.
    ground_gap = 0.03,
    -- How many frames before the head is judged.
    look_frames = 60,
    -- The widest angle the orb may be off the robot's front to be judged, and
    -- off the head's front, in radians.
    look_within = math.rad(50),
    look_error = math.rad(15),
    -- The share of the judged frames the head may miss the orb in.
    look_misses = 0.2,
    -- The most fixed steps a frame may take for the feet to be judged over it.
    frame_steps = 1,
    -- How long the course may drive the robot over those frames before the
    -- slide, landing, ground and look checks have all judged it, in seconds
    -- of game time: a working robot is judged on all of them in about 23 s,
    -- and a run of 300 frames, of at most one fixed step of 1/60 s each,
    -- spends 5 s of it at most.
    judged_within = 45.0,
}

-- The ankle (the foot's joint) above the sole of a level foot, in metres.
local ankle_height = 0.06

local function bind_controls()
    input.bind_action("robot_forward", { "key:w", "gamepad_axis:left_y-" })
    input.bind_action("robot_left", { "key:a", "gamepad_axis:left_x-" })
    input.bind_action("robot_right", { "key:d", "gamepad_axis:left_x+" })
    input.bind_action("robot_run", { "key:left_shift", "gamepad_button:left_shoulder" })
    input.bind_action("robot_jump", { "key:space", "gamepad_button:south" })
end

local function horizontal(v)
    return vec3(v.x, v.y, 0)
end

local function angle_between(a, b)
    local la, lb = vec3.length(a), vec3.length(b)
    if la < 1e-6 or lb < 1e-6 then
        return 0
    end
    return math.acos(math.max(-1, math.min(1, vec3.dot(a, b) / (la * lb))))
end

-- The shortest signed turn from heading a to heading b, in radians.
local function heading_change(a, b)
    return (b - a + math.pi) % (2 * math.pi) - math.pi
end

function robot:on_start()
    bind_controls()
    -- A node's character_controller() is bound only when the engine has physics.
    if self.node.character_controller ~= nil then
        self.character = self.node:character_controller()
    else
        log.info("animation graph: the engine has no physics; the robot walks without its feet on the ground")
    end
    self.orb = self.node:scene():find(self.look_target)
    self.yaw = self.node.euler.z
    self.speed = 0
    self.turn = 0
    self.clock = 0
    self.idle = self.idle_seconds
    self.step = 1
    self.step_time = 0
    self.course_time = 0
    self.frame_steps = 0
    self.frame_course_time = 0
    self.frame_time = 0
    self.step_seconds = 0
    self.last_frame_steps = 0
    self.reached = {}
    self.feet_placed = true
    self.slide = {
        walking = { slid = 0, walked = 0 },
        jogging = { slid = 0, walked = 0 },
        running = { slid = 0, walked = 0 },
    }
    self.landing = { sink = 0, frames = 0 }
    self.uneven = { frames = 0, gap = 0, worst = 0 }
    self.look = { frames = 0, misses = 0 }
    self.node:add_model(assets.model(self.model), function(min)
        if min then
            self:attach()
        end
    end)
end

-- Once the model has spawned: its animator plays the graph, hands its root
-- motion to the character and turns the head to the orb.
function robot:attach()
    local hips = self.node:find("hips")
    local animator = hips ~= nil and hips:get_component("animator") or nil
    if animator == nil then
        log.error("animation graph: the robot model has no animator")
        return
    end
    animator:set_graph(self.graph)
    animator:set_root_motion(self.node, self.character ~= nil and "character_controller" or "transform")
    if self.orb ~= nil then
        animator:set_ik_target("look", self.orb)
    else
        log.error("animation graph: the scene has no '" .. self.look_target .. "' for the robot to look at")
    end
    self.feet = { self.node:find("foot_l"), self.node:find("foot_r") }
    self.head = self.node:find("head")
    if self.feet[1] == nil or self.feet[2] == nil or self.head == nil then
        log.error("animation graph: the robot model has no feet or no head")
        return
    end
    self.footsteps = hips:add_script("scripts/animation_graph/footsteps.lua")
    self.animator = animator
end

-- What the controls ask for this step: speed (m/s along where the robot
-- faces), turn (-1..1) and jump; nil when nothing is held.
function robot:controlled()
    local forward = input.is_action_down("robot_forward")
    local turn = (input.is_action_down("robot_left") and 1 or 0) - (input.is_action_down("robot_right") and 1 or 0)
    local jump = input.was_action_pressed("robot_jump")
    if not forward and turn == 0 and not jump then
        return nil
    end
    local speed = 0
    if forward then
        speed = input.is_action_down("robot_run") and self.run_speed or self.walk_speed
    end
    return { speed = speed, turn = turn, jump = jump }
end

-- What the course asks for this step.
function robot:programmed(dt)
    local step = course[self.step]
    local starting = self.step_time == 0
    self.step_time = self.step_time + dt
    self.frame_course_time = self.frame_course_time + dt
    local wanted = { speed = 0, turn = 0, jump = starting and step.jump == true }
    local done = false
    if step.wait ~= nil then
        done = self.step_time >= step.wait
    elseif step.face ~= nil then
        local change = heading_change(self.yaw, step.face)
        if math.abs(change) <= self.turn_speed * dt then
            self.yaw = step.face
            done = true
        else
            wanted.turn = change > 0 and 1 or -1
        end
    else
        wanted.speed = self[step.pace .. "_speed"]
        local facing = math.cos(self.yaw)
        done = (self.node.world_position.x - step.to) * facing >= 0
    end
    if done then
        self.step = self.step % #course + 1
        self.step_time = 0
    end
    return wanted
end

function robot:on_fixed_update(dt)
    self.frame_steps = self.frame_steps + 1
    self.frame_time = self.frame_time + dt
    self.step_seconds = dt
    self.clock = self.clock + dt
    local wanted = self:controlled()
    if wanted ~= nil then
        self.idle = 0
    else
        self.idle = self.idle + dt
        wanted = self.idle >= self.idle_seconds and self:programmed(dt) or { speed = 0, turn = 0, jump = false }
    end

    -- Ease the pace the graph plays towards the one wanted, and turn the
    -- robot; the graph's root motion walks it.
    local rate = wanted.speed > self.speed and self.acceleration or self.deceleration
    self.speed = self.speed + math.max(-rate * dt, math.min(rate * dt, wanted.speed - self.speed))
    self.turn = wanted.turn
    self.yaw = self.yaw + wanted.turn * self.turn_speed * dt
    self.node.rotation = quat.from_euler(vec3(0, 0, self.yaw))

    local grounded = true
    if self.character ~= nil then
        grounded = self.character.grounded
        if wanted.jump and grounded then
            self.character:jump(self.jump_speed)
        end
    end
    self.grounded = grounded

    -- The orb floats ahead of the robot, swaying from side to side and up and down.
    if self.orb ~= nil then
        local swing = self.yaw + 0.9 * math.sin(0.6 * self.clock)
        local at = self.node.world_position
        self.orb.world_position = vec3(at.x + 2.5 * math.cos(swing), at.y + 2.5 * math.sin(swing),
            at.z + 1.6 + 0.35 * math.sin(0.9 * self.clock))
    end

    local animator = self.animator
    if animator == nil then
        return
    end
    animator:set_float("speed", self.speed)
    animator:set_float("turn", wanted.turn)
    if wanted.jump and grounded then
        animator:set_trigger("jump")
    end
end

-- Where the ground is under a point, by a ray down through the physics
-- world's layer 0 (the robot's controller is on layer 1); nil off it.
local function ground_under(point)
    if physics == nil then
        return nil
    end
    return physics.raycast(point + vec3(0, 0, 0.5), vec3(0, 0, -1), 1.5, 1)
end

-- How many fixed steps before the robot touches down its graph starts the
-- landing: a pose the graph plays reaches the robot's feet, and its root
-- motion the controller, that many steps after the graph starts it, so a
-- landing started on touching down would carry the robot on over the
-- ground with its feet still in the jump's pose.
local landing_lead = 2
-- How close to the ground the controller's foot counts as touching it.
local touching = 0.02
-- The physics world's gravity, in metres per second per second.
local gravity = 9.81

-- Whether the robot, in the air, touches down within steps fixed steps of
-- step_seconds each: falling on from its velocity over the latest step
-- under gravity, onto the ground under it.
function robot:touches_down_within(steps, step_seconds)
    local at = self.node.world_position
    local hit = ground_under(at)
    if hit == nil or self.character == nil then
        return false
    end
    local height = at.z - hit.point.z
    local fall = self.character.velocity.z
    for _ = 1, steps do
        fall = fall - gravity * step_seconds
        height = height + fall * step_seconds
        if height <= touching then
            return true
        end
    end
    return false
end

-- How far a foot's sole is above (or, below zero, in) the ground under it:
-- the nearest of the ground under the ankle and just ahead of and behind it
-- along facing, so a foot landed on a step's edge stands on either tread.
local function sole_gap(foot, facing)
    local gap = nil
    for _, along in ipairs({ -0.04, 0.0, 0.04 }) do
        local hit = ground_under(foot + facing * along)
        if hit ~= nil then
            local above = foot.z - ankle_height - hit.point.z
            if gap == nil or math.abs(above) < math.abs(gap) then
                gap = above
            end
        end
    end
    return gap
end

-- The pace the robot is at, by the speed the graph plays: "walking" (a
-- stroll or a walk), "jogging" (up to the jog's pace) or "running".
function robot:pace()
    if self.speed <= self.walk_speed then
        return "walking"
    end
    return self.speed <= self.jog_speed and "jogging" or "running"
end

local pace_text = {
    walking = "strolling and walking",
    jogging = "jogging",
    running = "running and landing",
}

-- The planted foot (of the feet on the ground, the one that moved least
-- since the last frame) slides no more than a share of how far the robot
-- covered over the steady frames it moved with a foot on the ground, at
-- each pace on its own: strolling and walking, jogging (where the walk
-- blends into the jog), and running (where the jog blends into the run,
-- and the landing from the jump).
function robot:check_slide(at, feet)
    local slide = self.slide
    local state = self.animator:state()
    local pace = slide[self:pace()]
    if slide.at ~= nil and self.steady and not pace.judged and self.grounded and self.speed > 0.5 and
        (state == "move" or state == "land") then
        local facing = vec3(math.cos(self.yaw), math.sin(self.yaw), 0)
        local slid = nil
        for i, foot in ipairs(feet) do
            local gap = sole_gap(foot, facing)
            if gap ~= nil and math.abs(gap) <= check.on_ground then
                local moved = vec3.length(horizontal(foot - slide.feet[i]))
                slid = slid == nil and moved or math.min(slid, moved)
            end
        end
        if slid ~= nil then
            pace.slid = pace.slid + slid
            pace.walked = pace.walked + vec3.length(horizontal(at - slide.at))
        end
        local name = self:pace()
        if pace.walked >= check.slide_distance[name] then
            pace.judged = true
            local share = pace.slid / pace.walked
            local text = string.format("%s, the planted foot slid %.0f%% of the %.1f m the robot covered",
                pace_text[name], share * 100, pace.walked)
            if share > check.slide_share then
                log.error("animation graph: " .. text)
            else
                log.info("animation graph: " .. text)
            end
        end
    end
    slide.at, slide.feet = at, feet
end

-- As the robot lands from its jump, and for a moment after, no foot on the
-- ground sinks into it; judged once the first landing is over.
function robot:check_landing(feet)
    local landing = self.landing
    if landing.judged then
        return
    end
    local state = self.animator:state()
    if state == "land" then
        landing.after = check.landing_seconds
    end
    if landing.after == nil then
        return
    end
    if self.steady and self.grounded then
        local facing = vec3(math.cos(self.yaw), math.sin(self.yaw), 0)
        for _, foot in ipairs(feet) do
            local gap = sole_gap(foot, facing)
            if gap ~= nil and gap < 0 then
                landing.sink = math.max(landing.sink, -gap)
            end
        end
        landing.frames = landing.frames + 1
    end
    if state ~= "land" then
        landing.after = landing.after - self.frame_seconds
        if landing.after <= 0 then
            landing.judged = true
            local text = string.format("landing, the feet sank %.3f m into the ground at most over %d frames",
                landing.sink, landing.frames)
            if landing.sink > check.landing_sink then
                log.error("animation graph: " .. text)
            else
                log.info("animation graph: " .. text)
            end
        end
    end
end

-- On the stairs and the ramp, the planted foot (the one that moved least
-- since the last frame) stands on them; judged once the robot is back on
-- the flat ground, or after enough steady frames on them.
function robot:check_ground(at, feet, before)
    local uneven = self.uneven
    if uneven.judged or before == nil then
        return
    end
    local under = ground_under(at)
    local on_uneven = under ~= nil and (under.node.name == "step" or under.node.name == "ramp")
    if on_uneven and self.steady and self.grounded and self.animator:state() == "move" then
        local left = vec3.length(horizontal(feet[1] - before[1]))
        local right = vec3.length(horizontal(feet[2] - before[2]))
        local facing = vec3(math.cos(self.yaw), math.sin(self.yaw), 0)
        local gap = sole_gap(left < right and feet[1] or feet[2], facing)
        if gap ~= nil then
            uneven.frames = uneven.frames + 1
            uneven.gap = uneven.gap + math.abs(gap)
            uneven.worst = math.max(uneven.worst, math.abs(gap))
        end
    end
    local off = under ~= nil and under.node.name == "ground"
    if (off and uneven.frames >= check.uneven_frames) or uneven.frames >= check.uneven_most then
        uneven.judged = true
        local mean = uneven.gap / uneven.frames
        local text = string.format("on the stairs and the ramp the planted foot was %.3f m from the ground " ..
            "(at worst %.3f m) over %d frames", mean, uneven.worst, uneven.frames)
        if mean > check.ground_gap then
            log.error("animation graph: " .. text)
        else
            log.info("animation graph: " .. text)
        end
    end
end

-- The head faces the orb whenever the orb is ahead of the robot.
function robot:check_look()
    local look = self.look
    if look.judged or self.orb == nil or self.turn ~= 0 then
        return
    end
    local head = self.head
    local to = self.orb.world_position - head.world_position
    local facing = vec3(math.cos(self.yaw), math.sin(self.yaw), 0)
    if angle_between(facing, to) > check.look_within then
        return
    end
    -- The model faces its +X axis, so the head's front is its world matrix's first column.
    local m = head.world_matrix
    local front = vec3(mat4.get(m, 1, 1), mat4.get(m, 1, 2), mat4.get(m, 1, 3))
    look.frames = look.frames + 1
    if angle_between(front, to) > check.look_error then
        look.misses = look.misses + 1
    end
    if look.frames >= check.look_frames then
        look.judged = true
        local share = look.misses / look.frames
        local text = string.format("the head missed the orb in %d of %d frames", look.misses, look.frames)
        if share > check.look_misses then
            log.error("animation graph: " .. text)
        else
            log.info("animation graph: " .. text)
        end
    end
end

-- Every check has judged the robot by the time the course has driven it
-- for its budget: one that has not is an error, once, since a robot that
-- never walks the course, or never reaches the stairs and the ramp, would
-- otherwise pass the checks that never judged it.
function robot:check_judged()
    if self.budget_spent or self.course_time < check.judged_within then
        return
    end
    self.budget_spent = true
    local unjudged = {}
    if self.character ~= nil then
        for _, name in ipairs({ "walking", "jogging", "running" }) do
            if not self.slide[name].judged then
                unjudged[#unjudged + 1] = "how far its planted foot slides " .. pace_text[name]
            end
        end
        if not self.landing.judged then
            unjudged[#unjudged + 1] = "its feet as it lands"
        end
    end
    if self.character ~= nil and not self.uneven.judged then
        unjudged[#unjudged + 1] = "its feet on the stairs and the ramp"
    end
    if self.orb ~= nil and not self.look.judged then
        unjudged[#unjudged + 1] = "its head following the orb"
    end
    if self.footsteps ~= nil and not self.footsteps.judged then
        unjudged[#unjudged + 1] = "its footsteps"
    end
    if #unjudged > 0 then
        log.error(string.format("animation graph: in %.0f s on its course the robot was not judged on %s",
            check.judged_within, table.concat(unjudged, ", ")))
    end
end

function robot:on_update()
    -- A frame is steady when it, and the frame before it, took few enough
    -- fixed steps for the feet to be judged over them (the feet read below
    -- stand where the frame before left them); only then does its game time
    -- on the course count towards the checks' budget.
    self.steady = self.frame_steps <= check.frame_steps and self.last_frame_steps <= check.frame_steps
    self.last_frame_steps = self.frame_steps
    if self.steady then
        self.course_time = self.course_time + self.frame_course_time
    end
    self.frame_seconds = self.frame_time
    self.frame_steps, self.frame_course_time, self.frame_time = 0, 0, 0
    local animator = self.animator
    if animator == nil then
        return
    end
    -- Whether the robot stands on the ground as the physics has just left
    -- it; the graph lands from its jump the landing lead before it does,
    -- for its feet to meet the ground on the frame it touches down.
    if self.character ~= nil then
        self.grounded = self.character.grounded
    end
    animator:set_bool("landing", self.grounded or self:touches_down_within(landing_lead, self.step_seconds))
    -- In the air the feet hang as the jump poses them: their foot placement,
    -- which stands each on the ground under it, waits for the landing.
    if self.grounded ~= self.feet_placed then
        self.feet_placed = self.grounded
        for _, ik in ipairs({ "foot_l", "foot_r" }) do
            if self.grounded then
                animator:set_ik_target(ik, nil)
            else
                animator:set_ik_target(ik, vec3(0, 0, 0), 0)
            end
        end
    end
    local state = animator:state()
    if not self.reached[state] then
        self.reached[state] = true
        log.info("animation graph: the robot reached its '" .. state .. "' state")
    end
    -- The physics has placed the robot for this frame, but the animators
    -- write this frame's pose only after the update, so the feet still hold
    -- the last frame's pose on this frame's robot: they stood where they
    -- are now less how far the robot has moved since.
    local at = self.node.world_position
    local moved = self.last_at ~= nil and at - self.last_at or vec3(0, 0, 0)
    self.last_at = at
    local feet = { self.feet[1].world_position - moved, self.feet[2].world_position - moved }
    if self.character ~= nil then
        local before = self.slide.feet
        self:check_slide(at, feet)
        self:check_landing(feet)
        self:check_ground(at, feet, before)
    end
    self:check_look()
    self:check_judged()
end

return robot
