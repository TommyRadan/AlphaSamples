-- Moves its node, a kinematic platform, back and forth along an axis and
-- turns it about the up axis, on the fixed step, so the physics world drives
-- the platform's body to the node's pose every step and a character standing
-- on it rides along. The third-person sample (projects/third_person) runs it
-- on its shuttle and its turntable.
local mover = {
    properties = {
        axis = vec3(0, 0, 0), -- the direction it glides along; zero stays in place
        distance = 0.0, -- metres either side of where it starts
        period = 10.0, -- seconds for a glide there and back
        spin = 0.0, -- radians per second about the up axis
    },
}

function mover:on_start()
    self.origin = self.node.position
    self.yaw = 0
    self.elapsed = 0
end

function mover:on_fixed_update(dt)
    self.elapsed = self.elapsed + dt
    local node = self.node
    if self.distance ~= 0 and self.period > 0 then
        local phase = math.sin(2 * math.pi * self.elapsed / self.period)
        node.position = self.origin + self.axis * (self.distance * phase)
    end
    if self.spin ~= 0 then
        self.yaw = (self.yaw + self.spin * dt) % (2 * math.pi)
        node.rotation = quat.from_euler(vec3(0, 0, self.yaw))
    end
end

return mover
