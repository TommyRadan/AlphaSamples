-- The third-person sample's camera (projects/third_person), for a node that
-- carries a perspective camera beside the character it follows: it stays
-- behind and above the character, easing after it, and looks at its head.
-- Holding the left mouse button and dragging (or the right stick) turns it
-- round the character and tilts it; left alone, it swings back behind the
-- way the character faces.
local follow_camera = {
    properties = {
        target = "player", -- the name of the node it follows, a sibling of its own
        distance = 6.0, -- metres from the character's head
        head = 1.6, -- metres above the character's feet it looks at
        pitch = 0.35, -- radians above the horizontal it looks down from
        sharpness = 6.0, -- how quickly it catches up; higher is stiffer
        recenter_seconds = 2.0, -- seconds after the last look before it swings back behind
    },
}

local up = vec3.world_up()
local gamepad_look_speed = 600.0
local min_pitch = -0.2
local max_pitch = 1.2

function follow_camera:on_start()
    input.bind_action("orbit_enable", { "mouse_button:left" })
    input.bind_axis("orbit_x", { { "gamepad_axis:right_x", dead_zone = 0.2 } })
    input.bind_axis("orbit_y", { { "gamepad_axis:right_y", dead_zone = 0.2 } })
    self.followed = self.node.parent:find(self.target)
    if self.followed == nil then
        log.warn("follow camera: no node named '" .. self.target .. "' to follow")
        return
    end
    self.yaw = self.followed.euler.z
    self.since_look = self.recenter_seconds
    self.node.position = self:desired_position()
    self.node:look_at(self:focus())
end

function follow_camera:focus()
    return self.followed.world_position + up * self.head
end

function follow_camera:desired_position()
    local horizontal = math.cos(self.pitch) * self.distance
    local behind = vec3(math.cos(self.yaw), math.sin(self.yaw), 0) * -horizontal
    return self:focus() + behind + up * (math.sin(self.pitch) * self.distance)
end

function follow_camera:look(dt)
    local dx, dy = 0, 0
    if input.is_action_down("orbit_enable") then
        local mouse = input.mouse_delta()
        dx, dy = mouse.x, mouse.y
    end
    local stick_x = input.get_axis("orbit_x")
    local stick_y = input.get_axis("orbit_y")
    dx = dx + stick_x * gamepad_look_speed * dt
    dy = dy + stick_y * gamepad_look_speed * dt
    if dx == 0 and dy == 0 then
        return false
    end
    local sensitivity = input.mouse_sensitivity()
    local pitch_direction = input.mouse_reversed() and -1 or 1
    self.yaw = self.yaw - dx * sensitivity
    self.pitch = math.max(min_pitch, math.min(max_pitch, self.pitch + dy * sensitivity * pitch_direction))
    return true
end

function follow_camera:on_update(dt)
    if self.followed == nil or not self.followed:valid() then
        return
    end
    if self:look(dt) then
        self.since_look = 0
    else
        self.since_look = self.since_look + dt
    end
    if self.since_look >= self.recenter_seconds then
        -- Swing back behind the way the character faces, the shortest way round.
        local facing = self.followed.euler.z
        local delta = (facing - self.yaw + math.pi) % (2 * math.pi) - math.pi
        self.yaw = self.yaw + delta * math.min(1, 1.5 * dt)
    end
    local blend = 1 - math.exp(-self.sharpness * dt)
    self.node.position = vec3.lerp(self.node.position, self:desired_position(), blend)
    self.node:look_at(self:focus())
end

return follow_camera
