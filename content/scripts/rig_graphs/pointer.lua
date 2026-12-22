-- The rig graph sample's robot (projects/rig_graphs): it spawns the robot
-- model (models/robot/robot.gltf) under its node, plays its graph idle and
-- runs a rig (rigs/robot_pointer.rig.json) over the graph's pose, whose
-- point input is the orb this script moves around the robot.
--
-- The rig's maths turn the orb's distance from the right shoulder into how
-- far the arm points: fully within a metre short of its reach, not at all
-- past it. The arm aims at the orb by that weight, its forearm held straight
-- by a limit, and the head looks at the orb within 70 degrees of the way
-- the robot faces.
--
-- The orb moves a fixed step at a time, as the rig is solved, so the pose a
-- frame shows is off the orb by a step's travel at most, however long the
-- frame took.
--
-- Each frame the robot checks itself, logging an error when the arm points
-- fully and is off the orb, or the orb is well inside the head's reach and
-- the head looks elsewhere, so a smoke run fails on it.
local pointer = {
    properties = {
        model = "models/robot/robot.gltf",
        graph = "animation/robot.animgraph.json",
        rig = "rigs/robot_pointer.rig.json",
        orb = "orb",
        reach = 4.0, -- metres from the shoulder within which the arm starts to point
        tolerance = 5.0, -- degrees the arm or the head may be off the orb
        settle = 1.0, -- seconds before the first check
    },
}

function pointer:on_start()
    self.clock = 0
    self.checks = 0
    self.misses = 0
    self.next_report = 10
    self.shown = false
    self.node:add_model(assets.model(self.model), function(min)
        if min then
            self:attach()
        end
    end)
end

function pointer:attach()
    local hips = self.node:find("hips")
    local animator = hips ~= nil and hips:get_component("animator") or nil
    if animator == nil then
        log.error("rig graphs: the robot model has no animator")
        return
    end
    animator:set_graph(self.graph)
    animator:set_rig(self.rig)
    animator:set_rig_input("reach", self.reach)
    self.shoulder = self.node:find("upper_arm_r")
    self.elbow = self.node:find("lower_arm_r")
    self.head = self.node:find("head")
    self.orb = self.node:scene():find(self.orb)
    if self.shoulder == nil or self.elbow == nil or self.head == nil or self.orb == nil then
        log.error("rig graphs: the robot's arm or head, or the orb, is missing")
        return
    end
    -- A point ahead of the face, the way the head looks.
    self.nose = self.node:scene():create_node("nose", self.head)
    self.nose.position = vec3(0.3, 0, 0)
    self.animator = animator
end

local function angle_between(a, b)
    local cosine = vec3.dot(vec3.normalize(a), vec3.normalize(b))
    return math.deg(math.acos(math.max(-1, math.min(1, cosine))))
end

-- The orb sweeps from one side of the robot to the other and back, coming
-- close and going far, rising and falling.
function pointer:orb_position(t)
    local heading = math.rad(100) * math.sin(t * 0.3)
    local distance = 3.3 + 2.2 * math.sin(t * 0.21)
    local height = 1.5 + 0.7 * math.sin(t * 0.47)
    local at = self.node.world_position
    return vec3(at.x + distance * math.cos(heading), at.y + distance * math.sin(heading), height)
end

function pointer:on_update()
    self.shown = true
end

function pointer:on_fixed_update(dt)
    if self.animator == nil then
        return
    end
    -- The first step after a frame still sees the pose the frame showed and the orb where the frame left it.
    if self.shown and self.clock >= self.settle then
        self:check()
    end
    self.shown = false
    self.clock = self.clock + dt
    local target = self:orb_position(self.clock)
    self.orb.position = target
    self.animator:set_rig_input("target", target)
    if self.clock >= self.next_report then
        self.next_report = self.next_report + 10
        log.info(string.format("rig graphs: %d checks of the arm and head, %d off the orb", self.checks, self.misses))
    end
end

-- The pose shown against the orb where it was when that pose was solved, or a step before.
function pointer:check()
    local orb = self.orb.world_position
    local shoulder = self.shoulder.world_position
    if vec3.distance(orb, shoulder) < self.reach - 1.2 then
        self.checks = self.checks + 1
        local off = angle_between(self.elbow.world_position - shoulder, orb - shoulder)
        if off > self.tolerance then
            self.misses = self.misses + 1
            log.error(string.format("rig graphs: the arm points %.1f degrees off the orb", off))
        end
    end
    local head = self.head.world_position
    local facing = vec3(1, 0, 0)
    local to_orb = orb - head
    if angle_between(vec3(to_orb.x, to_orb.y, 0), facing) < 55 then
        self.checks = self.checks + 1
        local off = angle_between(self.nose.world_position - head, to_orb)
        if off > self.tolerance then
            self.misses = self.misses + 1
            log.error(string.format("rig graphs: the head looks %.1f degrees off the orb", off))
        end
    end
end

return pointer
