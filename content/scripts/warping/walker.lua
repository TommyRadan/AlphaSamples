-- The animation warping sample's robot (projects/warping), for a node that
-- carries a character controller: it spawns the animation graph project's
-- robot (models/robot/robot.gltf) under its node and plays a graph
-- (animation/robot_warped.animgraph.json) of its walk clip alone, whose
-- warping takes the speed the robot is asked to walk at and the angle it is
-- asked to walk at from where it faces. The clip walks straight ahead at
-- 1.5 m/s; stride warping lengthens or shortens its strides to the speed
-- asked for and orientation warping turns its hips and legs to the angle
-- asked for, its spine turned back so its upper body keeps facing ahead,
-- and the graph's root motion, scaled and turned with them, walks the
-- character controller.
--
-- The course walks slower and faster than the clip, then turns round and
-- walks back crabbing to either side. The robot checks itself as it goes,
-- logging an error when, over a leg, it moves at another speed or in
-- another direction than it is asked to by more than a stated tolerance, or
-- its planted foot slides more than a stated share of the distance it walks.
local walker = {
    properties = {
        model = "models/robot/robot.gltf",
        graph = "animation/robot_warped.animgraph.json",
        turn_speed = math.pi / 2, -- radians per second
    },
}

-- The legs of the course: the way the robot faces (radians from +X), the
-- speed it walks at (metres per second) and the angle it walks at from
-- where it faces (degrees, to the left), for a while.
local course = {
    { face = 0, speed = 1.5, direction = 0, seconds = 2.0 },
    { face = 0, speed = 1.0, direction = 0, seconds = 3.0 },
    { face = 0, speed = 2.4, direction = 0, seconds = 3.0 },
    { face = math.pi, speed = 1.5, direction = 0, seconds = 2.5 },
    { face = math.pi, speed = 1.5, direction = 40, seconds = 4.0 },
    { face = math.pi, speed = 1.5, direction = -40, seconds = 4.0 },
    { face = 0, speed = 1.5, direction = 0, seconds = 2.5 },
}

-- The checks' limits.
local check = {
    -- How long into a leg the robot is left to settle before it is measured, in seconds.
    settle = 1.0,
    -- How far its speed may be from the leg's, as a share of it, and its
    -- direction of motion from the leg's, in degrees.
    speed = 0.1,
    direction = 10.0,
    -- How far a foot's sole may be from the ground to stand on it, in metres.
    on_ground = 0.03,
    -- How far the planted foot may slide, as a share of the distance the
    -- robot walks, and how far it walks before that is judged, in metres:
    -- a lap of the course is about 34 m.
    slide_share = 0.1,
    slide_distance = 20.0,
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

function walker:on_start()
    if self.node.character_controller ~= nil then
        self.character = self.node:character_controller()
    end
    self.yaw = 0
    self.leg = 1
    self.leg_time = 0
    self.slide = { slid = 0, walked = 0 }
    self.node:add_model(assets.model(self.model), function(min)
        if min then
            self:attach()
        end
    end)
end

function walker:attach()
    local hips = self.node:find("hips")
    local animator = hips ~= nil and hips:get_component("animator") or nil
    if animator == nil then
        log.error("warping: the robot's model has no animator on its hips")
        return
    end
    animator:set_graph(self.graph)
    animator:set_root_motion(self.node, self.character ~= nil and "character_controller" or "transform")
    self.animator = animator
    self.feet = { self.node:find("foot_l"), self.node:find("foot_r") }
    log.info("warping: the robot plays " .. self.graph)
end

-- Over a leg, once it has settled: the robot moves at the leg's speed and
-- in its direction, within the tolerances.
function walker:check_leg(leg)
    if self.measured_from == nil or self.character == nil then
        return
    end
    local seconds = self.leg_time - check.settle
    if seconds < 0.5 then
        return
    end
    local moved = horizontal(self.node.world_position - self.measured_from)
    local speed = vec3.length(moved) / seconds
    local heading = math.atan(moved.y, moved.x)
    local asked = leg.face + math.rad(leg.direction)
    local off = math.deg(math.abs(heading_change(asked, heading)))
    local text = string.format("asked to walk at %.1f m/s at %.0f degrees, the robot walked at %.2f m/s, %.1f degrees "
        .. "off", leg.speed, leg.direction, speed, off)
    if math.abs(speed - leg.speed) > check.speed * leg.speed or off > check.direction then
        log.error("warping: " .. text)
    else
        log.info("warping: " .. text)
    end
end

function walker:on_fixed_update(dt)
    self.frame_steps = (self.frame_steps or 0) + 1
    local animator = self.animator
    if animator == nil then
        return
    end
    local leg = course[self.leg]
    self.leg_time = self.leg_time + dt
    if self.leg_time >= leg.seconds then
        -- A leg that turned the robot round is not measured: it walks an arc.
        if self.turned == false then
            self:check_leg(leg)
        end
        self.leg = self.leg % #course + 1
        self.leg_time = 0
        self.measured_from = nil
        leg = course[self.leg]
        self.turned = math.abs(heading_change(self.yaw, leg.face)) > 0.01
    end
    if self.leg_time >= check.settle and self.measured_from == nil then
        self.measured_from = self.node.world_position
    end

    -- Face the leg's way, turning at most so fast; walk at its speed and angle.
    local change = heading_change(self.yaw, leg.face)
    local turn = self.turn_speed * dt
    self.yaw = self.yaw + math.max(-turn, math.min(turn, change))
    self.node.rotation = quat.from_euler(vec3(0, 0, self.yaw))
    animator:set_float("speed", leg.speed)
    animator:set_float("direction", leg.direction)
end

-- The planted foot (of the feet on the ground, the one that moved least
-- since the last frame) slides no more than a share of how far the robot
-- walked over the frames it walked with a foot on the ground; judged once
-- the robot has walked far enough, and again each time after that.
function walker:check_feet(at, feet)
    local slide = self.slide
    if slide.at ~= nil and self.steady then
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
                log.error("warping: " .. text)
            else
                log.info("warping: " .. text)
            end
            slide.slid, slide.walked = 0, 0
        end
    end
    slide.at, slide.feet = at, feet
end

function walker:on_update()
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

return walker
