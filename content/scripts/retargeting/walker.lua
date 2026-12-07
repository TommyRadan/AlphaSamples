-- The retargeting sample's walkers (projects/retargeting), for a node that
-- carries a character controller: each spawns its model under its node and
-- plays the animation graph sample's graph (animation/robot.animgraph.json)
-- on it, the graph's root motion walking the character controller. The
-- robot plays its own clips. The strider (models/strider/strider.gltf,
-- which scripts/generate_strider.py writes) has none: taller than the
-- robot, longer in the thigh than in the shin, its joints named otherwise
-- and turned along other axes, it plays the robot's clips retargeted onto
-- it through the humanoid rig both models' metas map (animator:retarget).
-- The graph names its joints by their humanoid bones (hips, left_foot,
-- head), so the one graph drives both.
--
-- Both walk the same course side by side on the same parameters: they
-- stroll, walk, run and jump, turn round and come back, round and round.
-- The strider's stride is longer by as much as its legs are, so it draws
-- ahead as they go.
--
-- Each walker checks itself as it goes, logging an error when its pose
-- breaks (a limb that stretches or shrinks, a bent knee that points
-- backwards, a body that leans over, a foot in the ground or above the
-- hips) or its planted foot slides as it strolls or walks. The pose is
-- checked on every frame. The planted foot, as the animation graph
-- sample's robot judges it (scripts/animation_graph/robot.lua), is judged
-- over steady frames alone, of at most one fixed step after another such
-- frame, and must be judged within a budget of game time on the course,
-- counted over those frames; a run that ends before the budget is spent,
-- or never runs steadily enough to spend it, fails nothing.
local walker = {
    properties = {
        model = "models/robot/robot.gltf",
        -- A model whose clips the walker plays, retargeted onto its own; empty plays the model's own clips.
        clips_from = "",
        graph = "animation/robot.animgraph.json",
        -- The model's joints the checks read: its hips (its root, which carries its animator), its
        -- head, and each leg's upper leg, lower leg and foot.
        hips = "hips",
        head = "head",
        left_leg = "upper_leg_l lower_leg_l foot_l",
        right_leg = "upper_leg_r lower_leg_r foot_r",
        acceleration = 3.0, -- metres per second per second, speeding up
        deceleration = 6.0, -- metres per second per second, slowing down
        jump_speed = 4.5, -- metres per second, up
        turn_speed = math.pi / 1.5, -- radians per second
    },
}

-- The paces the graph blends between, in metres per second: the robot's
-- clips' own, which the strider covers more ground at.
local paces = { stroll = 0.75, walk = 1.5, run = 4.5 }

-- The clips the graph plays, which a walker must have.
local graph_clips = { "idle", "stroll", "walk", "jog", "run", "jump", "land", "turn_left", "turn_right" }

-- The course, step by step: wait a while, go at a pace for a while
-- (jumping once a jump's seconds into it), or turn on the spot to face a
-- heading. It comes back to where it starts.
local course = {
    { wait = 1.0 },
    { pace = "stroll", seconds = 2.5 },
    { pace = "walk", seconds = 4.0 },
    { pace = "run", seconds = 2.0, jump = 1.0 },
    { wait = 1.5 },
    { face = math.pi },
    { pace = "stroll", seconds = 2.5 },
    { pace = "walk", seconds = 4.0 },
    { pace = "run", seconds = 2.0, jump = 1.0 },
    { wait = 1.5 },
    { face = 0.0 },
}

-- The checks' limits.
local check = {
    -- How far a limb (hips to upper leg, upper to lower leg, lower leg to
    -- foot, hips to head) may grow or shrink from its length on the first
    -- frame, in metres.
    stretch = 0.01,
    -- A leg is bent when its hip and its ankle are closer than this share
    -- of its length; then its knee must not be further than knee_back
    -- behind the line from the hip to the ankle, in metres.
    bent = 0.97,
    knee_back = 0.02,
    -- The most the body may lean from upright, hips to head, in radians.
    lean = math.rad(40),
    -- How far a foot's sole may be in the ground, in metres: the robot's
    -- clips keep a foot within about a centimetre of it, and the strider
    -- follows the robot's feet.
    sunk = 0.03,
    -- How far the walker must stroll and walk over steady frames before
    -- its planted foot is judged, in metres: a lap of the course strolls
    -- and walks about 15 m at the robot's paces, there and back.
    slide_distance = 10.0,
    -- How far a foot's sole may be from the ground to stand on it, in metres.
    on_ground = 0.03,
    -- How far the planted foot may slide, as a share of the distance walked.
    slide_share = 0.12,
    -- The most fixed steps a frame may take for the feet to be judged over it.
    frame_steps = 1,
    -- How long the course may drive the walker over those frames before
    -- its planted foot has been judged, in seconds of game time: a lap
    -- takes about 27 s.
    judged_within = 40.0,
}

-- The ankle (the foot's joint) above the sole of a level foot, in metres:
-- the same for both models.
local ankle_height = 0.06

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

local function words(text)
    local list = {}
    for word in string.gmatch(text, "%S+") do
        list[#list + 1] = word
    end
    return list
end

function walker:on_start()
    -- A node's character_controller() is bound only when the engine has physics.
    if self.node.character_controller ~= nil then
        self.character = self.node:character_controller()
    else
        log.info("retargeting: the engine has no physics; the " .. self.node.name ..
            " walks without its feet on the ground")
    end
    self.yaw = self.node.euler.z
    self.speed = 0
    self.step = 1
    self.step_time = 0
    self.course_time = 0
    self.frame_steps = 0
    self.frame_course_time = 0
    self.last_frame_steps = 0
    self.reached = {}
    self.feet_placed = true
    self.step_seconds = 0
    self.broken = {}
    self.slide = { slid = 0, walked = 0 }
    if self.clips_from ~= "" then
        -- Held so the clips' model stays loaded until they are retargeted.
        self.source = assets.model(self.clips_from)
    end
    self.node:add_model(assets.model(self.model), function(min)
        if min then
            self:attach()
        end
    end)
end

-- Once the model has spawned: finds its animator and the joints the checks read.
function walker:attach()
    local hips = self.node:find(self.hips)
    local animator = hips ~= nil and hips:get_component("animator") or nil
    if animator == nil then
        log.error("retargeting: the " .. self.node.name .. "'s model has no animator on '" .. self.hips .. "'")
        return
    end
    local joints = { hips = hips, head = self.node:find(self.head), legs = {} }
    for _, names in ipairs({ words(self.left_leg), words(self.right_leg) }) do
        local leg = {}
        for _, name in ipairs(names) do
            leg[#leg + 1] = self.node:find(name)
        end
        if #leg ~= 3 or #names ~= 3 then
            log.error("retargeting: the " .. self.node.name .. "'s model has no leg of '" .. table.concat(names, " ") ..
                "'")
            return
        end
        joints.legs[#joints.legs + 1] = leg
    end
    if joints.head == nil then
        log.error("retargeting: the " .. self.node.name .. "'s model has no '" .. self.head .. "'")
        return
    end
    self.joints = joints
    self.pending = animator
end

-- Plays the graph once the animator has its clips: its own, or those of
-- the model it retargets from, once that model has loaded.
function walker:play()
    local animator = self.pending
    if self.source ~= nil then
        local ok, added = pcall(animator.retarget, animator, self.source)
        if not ok then
            log.error("retargeting: the " .. self.node.name .. " cannot play the clips of " .. self.clips_from ..
                ": " .. tostring(added))
            self.pending = nil
            return
        end
        if not added then
            return
        end
    end
    self.pending = nil
    local names = {}
    for _, name in ipairs(animator:clip_names()) do
        names[name] = true
    end
    for _, name in ipairs(graph_clips) do
        if not names[name] then
            log.error("retargeting: the " .. self.node.name .. " has no '" .. name .. "' clip for the graph to play")
            return
        end
    end
    animator:set_graph(self.graph)
    animator:set_root_motion(self.node, self.character ~= nil and "character_controller" or "transform")
    self.animator = animator
    log.info(string.format("retargeting: the %s plays %d clips%s", self.node.name, #animator:clip_names(),
        self.source ~= nil and (" retargeted from " .. self.clips_from) or ""))
end

-- What the course asks for this step.
function walker:programmed(dt)
    local step = course[self.step]
    self.step_time = self.step_time + dt
    self.frame_course_time = self.frame_course_time + dt
    local wanted = { speed = 0, turn = 0, jump = false }
    local done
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
        wanted.speed = paces[step.pace]
        wanted.jump = step.jump ~= nil and self.step_time >= step.jump and self.step_time - dt < step.jump
        done = self.step_time >= step.seconds
    end
    if done then
        self.step = self.step % #course + 1
        self.step_time = 0
    end
    return wanted
end

function walker:on_fixed_update(dt)
    self.frame_steps = self.frame_steps + 1
    self.step_seconds = dt
    if self.pending ~= nil then
        self:play()
    end
    local animator = self.animator
    if animator == nil then
        return
    end
    local wanted = self:programmed(dt)

    -- Ease the pace the graph plays towards the one wanted, and turn the
    -- walker; the graph's root motion walks it.
    local rate = wanted.speed > self.speed and self.acceleration or self.deceleration
    self.speed = self.speed + math.max(-rate * dt, math.min(rate * dt, wanted.speed - self.speed))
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

    animator:set_float("speed", self.speed)
    animator:set_float("turn", wanted.turn)
    if wanted.jump and grounded then
        animator:set_trigger("jump")
    end
end

-- Where the ground is under a point, by a ray down through the physics
-- world's layer 0 (the walkers' controllers are on layer 1); nil off it.
local function ground_under(point)
    if physics == nil then
        return nil
    end
    return physics.raycast(point + vec3(0, 0, 0.5), vec3(0, 0, -1), 1.5, 1)
end

-- How many fixed steps before a walker touches down its graph starts the
-- landing, as the animation graph sample's robot does: the pose and the
-- root motion reach the walker that many steps after the graph starts it.
local landing_lead = 2
-- How close to the ground the controller's foot counts as touching it.
local touching = 0.02
-- The physics world's gravity, in metres per second per second.
local gravity = 9.81

-- Whether the walker, in the air, touches down within steps fixed steps of
-- step_seconds each: falling on from its velocity over the latest step
-- under gravity, onto the ground under it.
function walker:touches_down_within(steps, step_seconds)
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

-- How far a foot's sole is above (or, below zero, in) the ground under its ankle.
local function sole_gap(foot)
    local hit = ground_under(foot)
    return hit ~= nil and foot.z - ankle_height - hit.point.z or nil
end

-- Logs, once for each way it can break, a pose that breaks.
function walker:broke(kind, text)
    if not self.broken[kind] then
        self.broken[kind] = true
        log.error("retargeting: the " .. self.node.name .. "'s pose broke: " .. text)
    end
end

-- The pose holds together: each limb keeps its length, each bent knee
-- points forwards, the body stands upright, and the feet are neither in the
-- ground nor above the hips. at is where the joints stood on the frame
-- before, by the same reckoning as the feet (on_update).
function walker:check_pose(moved)
    local joints = self.joints
    local function at(joint)
        return joint.world_position - moved
    end
    local hips, head = at(joints.hips), at(joints.head)
    local limbs = { { joints.hips, joints.head } }
    for _, leg in ipairs(joints.legs) do
        limbs[#limbs + 1] = { joints.hips, leg[1] }
        limbs[#limbs + 1] = { leg[1], leg[2] }
        limbs[#limbs + 1] = { leg[2], leg[3] }
    end
    if self.lengths == nil then
        self.lengths = {}
        for i, limb in ipairs(limbs) do
            self.lengths[i] = vec3.length(limb[2].world_position - limb[1].world_position)
        end
    end
    for i, limb in ipairs(limbs) do
        local length = vec3.length(limb[2].world_position - limb[1].world_position)
        if math.abs(length - self.lengths[i]) > check.stretch then
            self:broke("stretch", string.format("its %s to %s went from %.3f m to %.3f m", limb[1].name, limb[2].name,
                self.lengths[i], length))
        end
    end

    local facing = vec3(math.cos(self.yaw), math.sin(self.yaw), 0)
    for _, leg in ipairs(joints.legs) do
        local hip, knee, ankle = at(leg[1]), at(leg[2]), at(leg[3])
        local reach = vec3.length(ankle - hip)
        if reach < check.bent * (vec3.length(knee - hip) + vec3.length(ankle - knee)) then
            local along = vec3.normalize(ankle - hip)
            local out = (knee - hip) - along * vec3.dot(knee - hip, along)
            local forward = vec3.dot(out, facing)
            if forward < -check.knee_back then
                self:broke("knee", string.format("its %s bent %.3f m backwards", leg[2].name, -forward))
            end
        end
        if ankle.z >= hips.z then
            self:broke("foot", string.format("its %s rose above its hips", leg[3].name))
        end
        local gap = sole_gap(ankle)
        if gap ~= nil and gap < -check.sunk then
            self:broke("sunk", string.format("its %s's sole was %.3f m in the ground", leg[3].name, -gap))
        end
    end

    local lean = angle_between(head - hips, vec3(0, 0, 1))
    if lean > check.lean then
        self:broke("lean", string.format("it leaned %.0f degrees from upright", math.deg(lean)))
    end
end

-- The planted foot (of the feet on the ground, the one that moved least
-- since the last frame) slides no more than a share of how far the walker
-- walked over the steady frames it strolled or walked with a foot on the
-- ground.
function walker:check_slide(at, feet)
    local slide = self.slide
    if slide.at ~= nil and self.steady and not slide.judged and self.grounded and self.speed > 0.5 and
        self.speed <= paces.walk and self.animator:state() == "move" then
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
            slide.judged = true
            local share = slide.slid / slide.walked
            local text = string.format("strolling and walking, the %s's planted foot slid %.1f%% of the %.1f m it " ..
                "walked", self.node.name, share * 100, slide.walked)
            if share > check.slide_share then
                log.error("retargeting: " .. text)
            else
                log.info("retargeting: " .. text)
            end
        end
    end
    slide.at, slide.feet = at, feet
end

-- The planted foot has been judged by the time the course has driven the
-- walker for its budget; once, an error if it has not.
function walker:check_judged()
    if self.budget_spent or self.course_time < check.judged_within then
        return
    end
    self.budget_spent = true
    if self.character ~= nil and not self.slide.judged then
        log.error(string.format("retargeting: in %.0f s on its course the %s's planted foot was not judged",
            check.judged_within, self.node.name))
    end
end

function walker:on_update()
    -- A frame is steady when it, and the frame before it, took few enough
    -- fixed steps for the feet to be judged over them; only then does its
    -- game time on the course count towards the budget.
    self.steady = self.frame_steps <= check.frame_steps and self.last_frame_steps <= check.frame_steps
    self.last_frame_steps = self.frame_steps
    if self.steady then
        self.course_time = self.course_time + self.frame_course_time
    end
    self.frame_steps, self.frame_course_time = 0, 0
    local animator = self.animator
    if animator == nil then
        return
    end
    -- Whether the walker stands on the ground as the physics has just left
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
        log.info("retargeting: the " .. self.node.name .. " reached its '" .. state .. "' state")
    end
    -- The physics has placed the walker for this frame, but the animators
    -- write this frame's pose only after the update, so the joints still
    -- hold the last frame's pose on this frame's walker: they stood where
    -- they are now less how far the walker has moved since.
    local at = self.node.world_position
    local moved = self.last_at ~= nil and at - self.last_at or vec3(0, 0, 0)
    self.last_at = at
    self:check_pose(moved)
    if self.character ~= nil then
        local legs = self.joints.legs
        self:check_slide(at, { legs[1][3].world_position - moved, legs[2][3].world_position - moved })
    end
    self:check_judged()
end

return walker
