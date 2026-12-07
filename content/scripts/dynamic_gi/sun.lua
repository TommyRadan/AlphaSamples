-- Swings the sun between the room's window and the solid wall across from
-- it every few seconds. Through the window it lights a patch of the floor,
-- and the light the floor bounces reaches the far wall, the ceiling and the
-- sphere through the dynamic irradiance volume's probes, which the renderer
-- updates with ray queries; behind the wall it leaves the room dark, and the
-- bounced light fades with it.
local period = 4.0

local sun = {}

function sun:on_start()
    self.elapsed = 0.0
    self.window = self.node.rotation
    -- Half a turn about the world's up axis: the sun shines on the wall
    -- across from the window.
    self.wall = quat.from_euler(vec3(0, 0, math.pi)) * self.window
    self.through_window = true
end

function sun:on_update(dt)
    self.elapsed = self.elapsed + dt
    if self.elapsed < period then
        return
    end
    self.elapsed = self.elapsed - period
    self.through_window = not self.through_window
    self.node.rotation = self.through_window and self.window or self.wall
end

return sun
