-- Turns the camera about the world's up axis at a steady rate, swinging
-- it back and forth across the crates, so every frame moves the whole
-- picture sideways: the motion frame generation interpolates between two
-- rendered frames. The swing follows the game's clock alone, so a run at a
-- fixed --frame-time puts the camera where a run at half the step puts it
-- two frames later.
local pan = {
    properties = {
        rate = 0.5, -- radians per second
        swing = 0.6, -- radians either side of the starting heading
    },
}

function pan:on_start()
    self.heading = self.node.rotation
    self.elapsed = 0.0
end

function pan:on_update(dt)
    self.elapsed = self.elapsed + dt
    -- A triangle wave: out at the rate, back at the rate.
    local period = 4.0 * self.swing / self.rate
    local phase = (self.elapsed % period) / period
    local angle = self.swing * (phase < 0.5 and (4.0 * phase - 1.0) or (3.0 - 4.0 * phase))
    self.node.rotation = quat.from_euler(vec3(0, 0, angle)) * self.heading
end

return pan
