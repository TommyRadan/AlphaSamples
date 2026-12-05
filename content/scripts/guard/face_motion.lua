-- Turns its node to face the way its navigation agent walks, so the
-- guard's perception, which looks along the node's forward axis, looks
-- where the guard is going.
local face_motion = {}

function face_motion:on_update(dt)
    local agent = self.node:get_component("nav_agent")
    if agent == nil then
        return
    end
    local velocity = agent:velocity()
    if velocity.x * velocity.x + velocity.y * velocity.y > 0.04 then
        local position = self.node.position
        self.node:look_at(vec3(position.x + velocity.x, position.y + velocity.y, position.z))
    end
end

return face_motion
