-- Breathes the area lights among its node's children: the panel (a rect)
-- grows and shrinks in height, the lamp's disc in radius and the neon
-- tube in length, so their highlights on the spheres and the floor change
-- shape as they do. Each light's glowing child mesh, a unit shape scaled
-- to the light's surface, follows its size.
local area_lights = {
    properties = {
        rate = 0.8, -- radians per second of each light's cycle
        time = 0.0,
    },
}

function area_lights:on_start()
    self.panel = self.node:find("panel"):light()
    self.lamp = self.node:find("lamp"):light()
    self.neon = self.node:find("neon"):light()
    self.panel_glow = self.node:find("panel_glow")
    self.lamp_glow = self.node:find("lamp_glow")
    self.neon_glow = self.node:find("neon_glow")
end

function area_lights:on_update(dt)
    self.time = self.time + dt * self.rate
    self.panel.height = 0.6 + 0.3 * math.sin(self.time)
    self.lamp.radius = 0.35 + 0.15 * math.sin(self.time * 1.3 + 1.0)
    self.neon.length = 2.4 + 0.8 * math.sin(self.time * 0.7 + 2.0)
    self.panel_glow.scale = vec3(0.02, self.panel.width, self.panel.height)
    self.lamp_glow.scale = vec3(self.lamp.radius, self.lamp.radius, 1)
    self.neon_glow.scale = vec3(self.neon.radius, self.neon.length, self.neon.radius)
end

return area_lights
