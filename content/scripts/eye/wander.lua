-- Holds its node at rest for `rest` seconds, then moves it round an
-- ellipse in the plane across the eye's view, so the eye sample's eyeball
-- follows it about. The captures of the eye sample are taken while it
-- rests, where scripts/check_eye_pupil.py predicts the pupil.
local wander = {
    properties = {
        rest = 2.0, -- seconds before it moves
        radius_y = 0.35, -- the ellipse's half-width, across
        radius_z = 0.2, -- its half-height, up
        period = 6.0, -- seconds per turn
    },
}

function wander:on_start()
    self.base = self.node.position
    self.time = 0
end

function wander:on_update(dt)
    self.time = self.time + dt
    local moving = math.max(self.time - self.rest, 0)
    local angle = moving * 2 * math.pi / self.period
    self.node.position = self.base + vec3(0, self.radius_y * math.sin(angle), self.radius_z * (1 - math.cos(angle)))
end

return wander
