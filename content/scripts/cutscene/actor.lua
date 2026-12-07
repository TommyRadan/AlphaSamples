-- The cutscene sample's actor (projects/cutscene): spawns the robot
-- model (models/robot/robot.gltf) under its node and emits "actor_ready"
-- once it stands there, so the director starts the sequence, which walks
-- the node and plays the robot's clips on its animator (on the model's
-- "hips" node), only once there is a robot to move.
local actor = {
    properties = {
        model = "models/robot/robot.gltf",
    },
}

function actor:on_start()
    self.node:add_model(assets.model(self.model), function(min)
        if min then
            events.emit("actor_ready")
        end
    end)
end

return actor
