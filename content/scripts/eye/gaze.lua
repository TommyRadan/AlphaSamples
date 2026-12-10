-- Aims its node, an eye looking along its +X (the engine's forward axis),
-- at the node named by `target` every frame: the look-at that turns the
-- eye sample's eyeball (content/scenes/eye.scene.json) after the target
-- that wanders in front of it.
local gaze = {
    properties = {
        target = "gaze_target", -- the name of the node the eye looks at
    },
}

function gaze:on_update(dt)
    if not self.goal or not self.goal:valid() then
        self.goal = self.node:scene():find(self.target)
    end
    if self.goal then
        self.node:look_at(self.goal.world_position)
    end
end

return gaze
