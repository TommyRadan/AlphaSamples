-- The motion matching sample's robot (projects/motion_matching), for a node
-- that carries a character controller: it spawns the robot with its long
-- locomotion clip (models/robot/robot_locomotion.gltf, which
-- scripts/generate_robot.py writes: walks, runs, starts, stops and turns)
-- under its node and plays a graph (animation/locomotion.animgraph.json)
-- whose one state plays motion matching over the clip's database
-- (animation/robot.motiondb.json, mirrored), the graph's root motion
-- walking the character controller. Nothing picks a clip: each fixed step
-- the script asks the animator for the velocity the course wants
-- (animator:set_desired_velocity), the animator's spring predicts the
-- trajectory that velocity brings, and the graph jumps to the frame of the
-- database whose feet and trajectory match best.
--
-- The course goes round a rectangle: walking, stopping, running, turning at
-- the corners on the move and on the spot. The robot checks itself as it
-- goes, logging an error when it strays from the course by more than a
-- stated distance, takes too long to reach a corner, or its planted foot
-- slides more than a stated share of the distance it walks. A run that ends
-- before it has walked far enough for the slide to be judged fails nothing.
local robot = {
    properties = {
        model = "models/robot/robot_locomotion.gltf",
        graph = "animation/locomotion.animgraph.json",
    },
}

-- The course's corners, in world metres, and how each leg is walked: at a
-- pace (metres per second) to its corner, or waiting there. After a wait
-- the robot turns on the spot to face its next corner before it sets off;
-- a corner it walks on from it rounds.
local course = {
    { wait = 1.5 },
    { to = { 8, -5 }, speed = 1.5 },
    { wait = 1.0 },
    { to = { 8, 5 }, speed = 3.0 },
    { to = { -8, 5 }, speed = 1.5 },
    { wait = 1.0 },
    { to = { -8, -5 }, speed = 3.0 },
}

-- The checks' limits.
local check = {
    -- How far the robot may be from the line of the leg it walks, in
    -- metres, once the first second of the leg has passed: rounding a
    -- corner at a run it swings wide.
    stray = 1.5,
    -- How close to a corner it must come for the leg to be done, in metres,
    -- stopping there or rounding it, and how long a leg may take beyond its
    -- length at its pace, in seconds.
    reached = 0.6,
    rounded = 1.5,
    slack = 8.0,
    -- How far a foot's sole may be from the ground to stand on it, in metres.
    on_ground = 0.03,
    -- How far the planted foot may slide, as a share of the distance the
    -- robot walks, and how far it walks before that is judged, in metres:
    -- a lap of the course is about 52 m.
    slide_share = 0.12,
    slide_distance = 25.0,
}

-- The ankle (the foot's joint) above the sole of a level foot, in metres.
local ankle_height = 0.06

local function horizontal(v)
    return vec3(v.x, v.y, 0)
end

-- Where the ground is under a point, by a ray down through the physics
-- world's layer 0 (the robot's controller is on layer 1); nil off it.
local function ground_under(point)
    if physics == nil then
        return nil
    end
    return physics.raycast(point + vec3(0, 0, 0.5), vec3(0, 0, -1), 1.5, 1)
end

function robot:on_start()
    if self.node.character_controller ~= nil then
        self.character = self.node:character_controller()
    end
    self.leg = 1
    self.leg_time = 0
    self.from = self.node.world_position
    self.slide = { slid = 0, walked = 0 }
    self.node:add_model(assets.model(self.model), function(min)
        if min then
            self:attach()
        end
    end)
end

function robot:attach()
    local hips = self.node:find("hips")
    local animator = hips ~= nil and hips:get_component("animator") or nil
    if animator == nil then
        log.error("motion matching: the robot's model has no animator on its hips")
        return
    end
    animator:set_graph(self.graph)
    animator:set_root_motion(self.node, self.character ~= nil and "character_controller" or "transform")
    self.animator = animator
    self.feet = { self.node:find("foot_l"), self.node:find("foot_r") }
    log.info("motion matching: the robot plays " .. self.graph)
end

-- Moves the course on to its next leg.
function robot:next_leg()
    self.leg = self.leg % #course + 1
    self.leg_time = 0
    self.from = self.node.world_position
    self.strayed = 0
end

function robot:on_fixed_update(dt)
    self.frame_steps = (self.frame_steps or 0) + 1
    local animator = self.animator
    if animator == nil then
        return
    end
    local leg = course[self.leg]
    self.leg_time = self.leg_time + dt
    local at = self.node.world_position
    if leg.wait ~= nil then
        -- Waiting, then turning on the spot to face the next corner.
        local next_leg = course[self.leg % #course + 1]
        local ahead = horizontal(vec3(next_leg.to[1], next_leg.to[2], at.z) - at)
        local yaw = self.node.euler.z
        local facing = vec3(math.cos(yaw), math.sin(yaw), 0)
        local turned = vec3.length(ahead) < 0.01 or vec3.dot(facing, vec3.normalize(ahead)) > math.cos(math.rad(20))
        if self.leg_time < leg.wait or vec3.length(ahead) < 0.01 then
            animator:set_desired_velocity(vec3(0, 0, 0))
        else
            animator:set_desired_velocity(vec3(0, 0, 0), vec3.normalize(ahead))
        end
        if self.leg_time >= leg.wait and (turned or self.leg_time >= leg.wait + 4.0) then
            self:next_leg()
        end
        return
    end

    local target = vec3(leg.to[1], leg.to[2], at.z)
    local to_target = horizontal(target - at)
    local distance = vec3.length(to_target)
    local length = vec3.length(horizontal(target - self.from))
    local stops = course[self.leg % #course + 1].wait ~= nil
    if distance <= (stops and check.reached or check.rounded) then
        self:next_leg()
        return
    end
    if self.leg_time > length / leg.speed + check.slack then
        log.error(string.format("motion matching: the robot took over %.0f s to walk %.1f m to (%g, %g)",
            self.leg_time, length, leg.to[1], leg.to[2]))
        self:next_leg()
        return
    end
    -- Slowing to a stop where the next leg waits.
    local speed = leg.speed
    if stops then
        speed = math.min(speed, math.sqrt(2 * 2.0 * math.max(distance - 0.2, 0)))
    end
    animator:set_desired_velocity(to_target * (speed / distance))

    -- How far it is from the leg's line, after the leg's first second.
    if self.leg_time > 1.0 and length > 0.01 then
        local along = vec3.normalize(horizontal(target - self.from))
        local offset = horizontal(at - self.from)
        local stray = vec3.length(offset - along * vec3.dot(offset, along))
        if stray > check.stray and not self.reported_stray then
            self.reported_stray = true
            log.error(string.format("motion matching: the robot strayed %.2f m from its course to (%g, %g)", stray,
                leg.to[1], leg.to[2]))
        end
    end
end

-- How far a foot's sole is above (or, below zero, in) the ground under its ankle.
local function sole_gap(foot)
    local hit = ground_under(foot)
    return hit ~= nil and foot.z - ankle_height - hit.point.z or nil
end

-- The planted foot (of the feet on the ground, the one that moved least
-- since the last frame) slides no more than a share of how far the robot
-- walked over the frames it walked with a foot on the ground; judged once
-- the robot has walked far enough, and again on each lap after that.
function robot:check_feet(at, feet)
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
                log.error("motion matching: " .. text)
            else
                log.info("motion matching: " .. text)
            end
            slide.slid, slide.walked = 0, 0
        end
    end
    slide.at, slide.feet = at, feet
end

function robot:on_update()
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

return robot
