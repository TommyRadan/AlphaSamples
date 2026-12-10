-- Moves its node, a light, round a circle about `centre` in the plane
-- across the up axis, so the eye sample's wet highlight and the shading of
-- its iris and sclera move with it.
local orbit = {
    properties = {
        centre = vec3(0.0, 0.0, 0.0), -- the point it circles
        radius = 0.12, -- the circle's radius
        height = 0.05, -- how far above the centre it circles
        period = 8.0, -- seconds per turn
        phase = 0.0, -- radians round the circle it starts at, from +X toward +Y
    },
}

function orbit:on_start()
    self.time = 0
end

function orbit:on_update(dt)
    self.time = self.time + dt
    local angle = self.phase + self.time * 2 * math.pi / self.period
    self.node.position = self.centre + vec3(self.radius * math.cos(angle), self.radius * math.sin(angle), self.height)
end

return orbit
