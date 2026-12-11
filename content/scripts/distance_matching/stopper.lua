-- The distance matching sample's robot (projects/distance_matching), for a
-- node that carries a character controller: it spawns the animation graph
-- project's robot (models/robot/robot.gltf) under its node and plays a
-- graph (animation/robot_stops.animgraph.json) of its idle, walk and
-- walk_stop clips. The walk_stop clip slows from the walk to a halt over
-- 0.45 m (scripts/generate_robot.py); its state is played by distance, the
-- graph's "remaining" parameter, which the script sets each fixed step to
-- how far the robot has left to go to its next mark. The robot walks on
-- until the mark is as near as the stop travels, then stops: the clip
-- starts where that distance puts it, plays on, and its root motion brings
-- the robot to a halt on the mark, wherever the walk's steps fell, starting
-- on the foot the walk is on: of eight stop clips a share of the stride
-- apart, the one that matches the walk's step (the int parameter
-- stop_phase picks it).
--
-- The course walks along a row of marks, the posts beside the lane, at
-- distances the walk's stride does not divide, stopping at each, and turns
-- round at the ends. The robot checks itself, logging an error when a stop
-- ends further from its mark than a stated distance, or its planted foot
-- slides more than a stated share of the distance it walks.
local stopper = {
    properties = {
        model = "models/robot/robot.gltf",
        graph = "animation/robot_stops.animgraph.json",
        turn_speed = math.pi / 2, -- radians per second
        wait = 1.0, -- seconds standing at a mark
    },
}

-- The marks the robot stops at, by their x along the lane, in order: out
-- and back.
local course = { -3.0, 2.37, 8.11, 2.37, -3.0, -9.0 }

-- How far the walk_stop clip travels from the walk to its halt, in metres.
local stop_distance = 0.447

-- The walk's stride: its clip's length in seconds and how far it travels
-- in one, and the stop clips, walk_stop and walk_stop_1 onwards, each
-- starting an even share of the stride's cycle after the one before
-- (scripts/generate_robot.py).
local walk_cycle_seconds = 0.8
local walk_cycle_metres = 1.2
local stop_phases = 8

-- The checks' limits.
local check = {
    -- How far from its mark a stop may end, in metres.
    on_mark = 0.02,
    -- How far a foot's sole may be from the ground to stand on it, in metres.
    on_ground = 0.03,
    -- How far the planted foot may slide, as a share of the distance the
    -- robot walks, and how far it walks before that is judged, in metres.
    slide_share = 0.1,
    slide_distance = 15.0,
}

-- The ankle (the foot's joint) above the sole of a level foot, in metres.
local ankle_height = 0.06

local function horizontal(v)
    return vec3(v.x, v.y, 0)
end

-- The shortest signed turn from heading a to heading b, in radians.
local function heading_change(a, b)
    return (b - a + math.pi) % (2 * math.pi) - math.pi
end

-- Where the ground is under a point, by a ray down through the physics
-- world's layer 0 (the robot's controller is on layer 1); nil off it.
local function ground_under(point)
    if physics == nil then
        return nil
    end
    return physics.raycast(point + vec3(0, 0, 0.5), vec3(0, 0, -1), 1.5, 1)
end

-- How far a foot's sole is above (or, below zero, in) the ground under its ankle.
local function sole_gap(foot)
    local hit = ground_under(foot)
    return hit ~= nil and foot.z - ankle_height - hit.point.z or nil
end

function stopper:on_start()
    if self.node.character_controller ~= nil then
        self.character = self.node:character_controller()
    end
    self.yaw = 0
    self.mark = 1
    self.phase = "standing"
    self.phase_time = 0
    self.slide = { slid = 0, walked = 0 }
    self.node:add_model(assets.model(self.model), function(min)
        if min then
            self:attach()
        end
    end)
end

function stopper:attach()
    local hips = self.node:find("hips")
    local animator = hips ~= nil and hips:get_component("animator") or nil
    if animator == nil then
        log.error("distance matching: the robot's model has no animator on its hips")
        return
    end
    animator:set_graph(self.graph)
    animator:set_root_motion(self.node, self.character ~= nil and "character_controller" or "transform")
    self.animator = animator
    self.feet = { self.node:find("foot_l"), self.node:find("foot_r") }
    log.info("distance matching: the robot plays " .. self.graph)
end

-- Where the robot is at this fixed step. The node shows the character
-- blended between the last two steps once a frame, so a frame of several
-- fixed steps would read it stale: standing still, the node is where the
-- character is, and from there on the character's own moves, its velocity
-- over each step, carry it.
function stopper:track(dt)
    if self.character == nil or self.phase == "standing" or self.at == nil then
        self.at = self.node.world_position
    else
        self.at = self.at + horizontal(self.character.velocity) * dt
    end
end

-- How far the robot has left to go to its mark, along the way it faces:
-- less the root motion of the latest step, which the character controller
-- walks in the coming physics step (forwards is the node's +X).
function stopper:remaining()
    local at = self.at
    local facing = vec3(math.cos(self.yaw), math.sin(self.yaw), 0)
    local pending = self.animator:root_motion()
    return vec3.dot(vec3(course[self.mark], at.y, at.z) - at, facing) - pending.x
end

function stopper:enter(phase)
    self.phase = phase
    self.phase_time = 0
end

function stopper:on_fixed_update(dt)
    self.frame_steps = (self.frame_steps or 0) + 1
    local animator = self.animator
    if animator == nil then
        return
    end
    self.phase_time = self.phase_time + dt
    self:track(dt)
    local remaining = self:remaining()
    animator:set_float("remaining", remaining)

    if self.phase == "standing" then
        -- Turn to face the mark, then set off.
        local at = self.node.world_position
        local heading = course[self.mark] < at.x and math.pi or 0
        local change = heading_change(self.yaw, heading)
        local turn = self.turn_speed * dt
        self.yaw = self.yaw + math.max(-turn, math.min(turn, change))
        self.node.rotation = quat.from_euler(vec3(0, 0, self.yaw))
        if math.abs(change) < 1e-3 and self.phase_time >= self.wait then
            animator:set_trigger("go")
            self:enter("walking")
        end
    elseif self.phase == "walking" then
        if remaining <= stop_distance then
            -- The stop starts on the foot the walk is on: of the stop clips,
            -- the one whose stride is where the walk's is once the clip has
            -- played to the distance left, the point distance matching
            -- starts it at. The walk's clip has played since the robot set
            -- off.
            local walk_phase = (self.phase_time / walk_cycle_seconds) % 1.0
            local start = (walk_phase - (stop_distance - remaining) / walk_cycle_metres) % 1.0
            animator:set_int("stop_phase", math.floor(start * stop_phases + 0.5) % stop_phases)
            animator:set_trigger("stop")
            self:enter("stopping")
        end
    elseif self.phase == "stopping" then
        if animator:state() == "idle" and self.phase_time >= 1.0 then
            -- Judged where the node stands: still for a second, it is where the character is.
            local facing = vec3(math.cos(self.yaw), math.sin(self.yaw), 0)
            local past = vec3.dot(self.node.world_position - vec3(course[self.mark], 0, 0), facing)
            local text = string.format("stopped %.3f m from the mark at x = %.2f", past, course[self.mark])
            if math.abs(past) > check.on_mark then
                log.error("distance matching: the robot " .. text)
            else
                log.info("distance matching: the robot " .. text)
            end
            self.mark = self.mark % #course + 1
            self:enter("standing")
        end
    end
end

-- The planted foot (of the feet on the ground, the one that moved least
-- since the last frame) slides no more than a share of how far the robot
-- walked over the frames it walked or stopped with a foot on the ground;
-- judged once it has walked far enough, and again each time after that.
function stopper:check_feet(at, feet)
    local slide = self.slide
    if slide.at ~= nil and self.steady and self.phase ~= "standing" then
        local slid = nil
        for i, foot in ipairs(feet) do
            local gap = sole_gap(foot)
            if gap ~= nil and math.abs(gap) <= check.on_ground then
                local moved = vec3.length(horizontal(foot - slide.feet[i]))
                slid = slid == nil and moved or math.min(slid, moved)
            end
        end
        if slid ~= nil then
            slide.slid = slide.slid + slid
            slide.walked = slide.walked + vec3.length(horizontal(at - slide.at))
        end
        if slide.walked >= check.slide_distance then
            local share = slide.slid / slide.walked
            local text = string.format("the planted foot slid %.1f%% of the %.1f m the robot walked", share * 100,
                slide.walked)
            if share > check.slide_share then
                log.error("distance matching: " .. text)
            else
                log.info("distance matching: " .. text)
            end
            slide.slid, slide.walked = 0, 0
        end
    end
    slide.at, slide.feet = at, feet
end

function stopper:on_update()
    -- A frame is steady when it took at most one fixed step: the feet are
    -- judged only over such frames, whose poses follow one step after
    -- another.
    self.steady = (self.frame_steps or 0) <= 1
    self.frame_steps = 0
    if self.animator == nil or self.feet == nil or self.character == nil then
        return
    end
    -- The physics has placed the robot for this frame, but the animators
    -- write this frame's pose only after the update, so the joints still
    -- hold the last frame's pose on this frame's node: they stood where they
    -- are now less how far the node has moved since.
    local at = self.node.world_position
    local moved = self.last_at ~= nil and at - self.last_at or vec3(0, 0, 0)
    self.last_at = at
    self:check_feet(at, { self.feet[1].world_position - moved, self.feet[2].world_position - moved })
end

return stopper
