-- Sweeps the sun back and forth across the room's window. Its patch of
-- light crosses the floor and climbs the walls beside the window, and the
-- light those surfaces bounce reaches the far wall, the ceiling and the
-- sphere through dynamic global illumination's screen probes, following
-- the patch with no bake.
local period = 8.0
local swing = 0.5

local sun = {}

function sun:on_start()
    self.elapsed = 0.0
    self.window = self.node.rotation
end

function sun:on_update(dt)
    self.elapsed = self.elapsed + dt
    local yaw = swing * math.sin(2.0 * math.pi * self.elapsed / period)
    self.node.rotation = quat.from_euler(vec3(0, 0, yaw)) * self.window
end

return sun
