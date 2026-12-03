-- Greets the player and turns its node about the world up axis at a
-- constant rate, in radians per second. The label names no font, so it
-- draws with the engine's built-in one.
local hello = {
    properties = {
        rate = 0.8,
        angle = 0.0,
    },
}

function hello:on_start()
    self.node:add_label({
        text = "Hello, world",
        font_size = 32,
        anchor = "top_left",
        pivot = "top_left",
        position = vec2(16, 16),
        color = vec4(1, 1, 1, 1),
    })
end

function hello:on_update(dt)
    self.angle = self.angle + self.rate * dt
    self.node.euler = vec3(0, 0, self.angle)
end

return hello
