-- The full-body IK sample's robot (projects/full_body_ik): it spawns the
-- robot model (models/robot/robot.gltf) under its node and plays a graph
-- (animation/robot_full_body.animgraph.json) whose full-body solve has an
-- effector on each hand (the far end of the forearm) and each foot, with
-- the pelvis free and the spine stiffer than the hips.
--
-- First the robot keeps its feet where they stand and reaches for each orb
-- around it in turn, bending and leaning where an arm alone falls short;
-- then it turns to the wall in front of it and climbs its holds, moving one
-- hand or foot at a time while the others hold on.
--
-- After each move the robot checks itself, logging an error when the hand
-- or foot that moved is not on its orb or hold, or a hand or foot that held
-- on (or a planted foot) has moved, so a smoke run fails on it.
local climber = {
    properties = {
        model = "models/robot/robot.gltf",
        graph = "animation/robot_full_body.animgraph.json",
        move_seconds = 1.5, -- seconds each move is given before it is checked
        reach_tolerance = 0.05, -- metres a hand or foot may end from its target
        hold_tolerance = 0.03, -- metres a hand or foot that holds on may drift
        hand_length = 0.3, -- metres from the forearm's joint to the hand
    },
}

-- Each move: the limb, and the node it goes to; nil goes back to the pose.
local moves = {
    { limb = "hand_l", to = "orb_left" },
    { limb = "hand_l", to = nil },
    { limb = "hand_r", to = "orb_right" },
    { limb = "hand_r", to = nil },
    { limb = "hand_l", to = "orb_low" },
    { limb = "hand_l", to = nil },
    { limb = "hand_l", to = "orb_behind" },
    { limb = "hand_l", to = nil },
    { limb = "hand_l", to = "hold_hand_l_1" },
    { limb = "hand_r", to = "hold_hand_r_1" },
    { limb = "foot_l", to = "hold_foot_l_1" },
    { limb = "foot_r", to = "hold_foot_r_1" },
    { limb = "hand_l", to = "hold_hand_l_2" },
    { limb = "hand_r", to = "hold_hand_r_2" },
    { limb = "foot_l", to = "hold_foot_l_2" },
}

local limbs = { "hand_l", "hand_r", "foot_l", "foot_r" }

function climber:on_start()
    self.clock = 0
    self.move = 0
    self.passed = 0
    self.node:add_model(assets.model(self.model), function(min)
        if min then
            self:attach()
        end
    end)
end

-- Once the model has spawned: the graph plays, the feet are planted where
-- they stand, and a node at the end of each forearm marks the hand.
function climber:attach()
    local hips = self.node:find("hips")
    local animator = hips ~= nil and hips:get_component("animator") or nil
    if animator == nil then
        log.error("full-body ik: the robot model has no animator")
        return
    end
    animator:set_graph(self.graph)
    local scene = self.node:scene()
    self.points = {}
    for _, side in ipairs({ "l", "r" }) do
        local forearm = self.node:find("lower_arm_" .. side)
        local foot = self.node:find("foot_" .. side)
        if forearm == nil or foot == nil then
            log.error("full-body ik: the robot model has no forearm or foot on its " .. side .. " side")
            return
        end
        local hand = scene:create_node("hand_" .. side, forearm)
        hand.position = vec3(0, -self.hand_length, 0)
        self.points["hand_" .. side] = hand
        self.points["foot_" .. side] = foot
    end
    self.animator = animator
    -- Where each limb is held: a node it follows, or a point it was planted at.
    self.held = {}
    self.planted = false
end

function climber:target_of(limb)
    local held = self.held[limb]
    if held == nil then
        return nil
    end
    return held.node ~= nil and held.node.world_position or held.point
end

function climber:on_update(dt)
    if self.animator == nil then
        return
    end
    if not self.planted then
        -- The feet's first pose: plant them where the idle stands them.
        self.planted = true
        for _, foot in ipairs({ "foot_l", "foot_r" }) do
            local at = self.points[foot].world_position
            self.held[foot] = { point = at }
            self.animator:set_ik_target(foot, at)
        end
        self:begin(1)
        return
    end
    self.clock = self.clock + dt
    if self.clock < self.move_seconds then
        return
    end
    self:check()
    self:begin(self.move % #moves + 1)
end

function climber:begin(index)
    if index == 1 and self.move > 0 then
        log.info(string.format("full-body ik: the robot made %d moves, %d of them on target", #moves, self.passed))
        -- Back down from the wall: every limb lets go, the feet planted again.
        for _, limb in ipairs(limbs) do
            self.held[limb] = nil
            self.animator:set_ik_target(limb, nil)
        end
        self.planted = false
        self.passed = 0
        self.move = 0
        self.clock = 0
        return
    end
    self.move = index
    self.clock = 0
    local move = moves[index]
    if move.to == nil then
        self.held[move.limb] = nil
        self.animator:set_ik_target(move.limb, nil)
        return
    end
    local target = self.node:scene():find(move.to)
    if target == nil then
        log.error("full-body ik: the scene has no '" .. move.to .. "'")
        return
    end
    self.held[move.limb] = { node = target }
    self.animator:set_ik_target(move.limb, target)
end

-- After a move: the limb that moved is on its target, and every limb that
-- holds on is where it was put.
function climber:check()
    local move = moves[self.move]
    if move == nil then
        return
    end
    local ok = true
    for _, limb in ipairs(limbs) do
        local target = self:target_of(limb)
        if target ~= nil then
            local off = vec3.distance(self.points[limb].world_position, target)
            local tolerance = limb == move.limb and self.reach_tolerance or self.hold_tolerance
            if off > tolerance then
                ok = false
                log.error(string.format("full-body ik: after move %d (%s to %s) the %s is %.3f m from its target",
                    self.move, move.limb, move.to or "its pose", limb, off))
            end
        end
    end
    if ok then
        self.passed = self.passed + 1
    end
end

return climber
