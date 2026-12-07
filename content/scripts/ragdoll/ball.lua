-- A ball the ragdoll sample's director throws (scripts/ragdoll/director.lua).
-- The first time it hits something it tells the director, through the
-- custom event "ragdoll_ball_hit", what it hit, where and with what
-- momentum: its mass times the velocity it flew at before the hit.
local ball = {
    properties = {
        hit = false, -- it has hit something
    },
}

function ball:on_start()
    self.momentum = vec3(0, 0, 0)
end

function ball:on_fixed_update(dt)
    local body = self.node:rigidbody()
    if body ~= nil and not self.hit then
        self.momentum = body.linear_velocity * body.mass
    end
end

function ball:on_collision_enter(other, point, normal)
    if not self.hit then
        self.hit = true
        events.emit("ragdoll_ball_hit", { ball = self.node, on = other, point = point, momentum = self.momentum })
    end
end

return ball
