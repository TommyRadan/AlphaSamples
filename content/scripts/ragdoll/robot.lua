-- A robot of the ragdoll sample (projects/ragdoll), for a node that carries
-- a character controller: it spawns the robot model (models/robot/robot.gltf)
-- under its node, whose animator plays the idle clip, and lays the robot's
-- ragdoll (physics/robot.ragdoll.json: a body on each bone and a joint to
-- its parent bone's body) over the skeleton, in the mode its properties
-- give. The director (scripts/ragdoll/director.lua) knocks it about.
local robot = {
    properties = {
        model = "models/robot/robot.gltf",
        physics_asset = "physics/robot.ragdoll.json",
        mode = "kinematic", -- "kinematic" follows the animation, "powered" holds it with motors
        pinned = false, -- powered, the hips stay on their animated pose
        motor_frequency = 20.0, -- Hz, how stiffly a powered ragdoll holds the pose
        motor_max_torque = 300.0, -- newton metres, the most a powered motor turns with
    },
}

function robot:on_start()
    self.node:add_model(assets.model(self.model), function(min)
        if min then
            self:attach()
        end
    end)
end

-- Once the model has spawned: the ragdoll goes on the node of the animator,
-- the robot's hips, its parts on the ragdoll layer, which the project's
-- collision matrix keeps from the character controllers' layer.
function robot:attach()
    local hips = self.node:find("hips")
    if hips == nil or hips:get_component("animator") == nil then
        log.error("ragdoll: the robot model has no animator on its hips")
        return
    end
    if physics == nil then
        log.info("ragdoll: the engine has no physics; the robot only plays its animation")
        return
    end
    local fields = { ragdoll = self.physics_asset, mode = self.mode, layer = physics.layer("ragdoll") }
    -- The motors' settings apply to a powered ragdoll alone.
    if self.mode == "powered" then
        fields.pinned = self.pinned
        fields.motor_frequency = self.motor_frequency
        fields.motor_max_torque = self.motor_max_torque
    end
    hips:add_component("ragdoll", fields)
    self.hips = hips
end

-- The robot's ragdoll once the model has spawned and the ragdoll is on it, else nil.
function robot:body()
    return self.hips ~= nil and self.hips:ragdoll() or nil
end

return robot
