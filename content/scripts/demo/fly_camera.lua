-- The player's free-flying camera, for a node that carries a perspective
-- camera: WASD to move, space / ctrl to rise / sink, shift to move faster,
-- hold the left mouse button and drag to look around. On a connected
-- gamepad the left stick moves, the right stick looks, the shoulder buttons
-- rise / sink and clicking the left stick sprints. The controls are input
-- actions this script binds, so settings.json's input.bindings can rebind
-- them; the mouse-look speed and direction come from the input settings.
--
-- The node's pose is the camera's, read fresh whenever the controls move or
-- turn it, so anything else that places the node simply hands over to the
-- controls; a frame with no control held leaves the node alone. The node
-- moves in its parent's frame, which is world space under the scene root.
local fly_camera = {
    properties = {
        speed = 3.0, -- metres per second
        sprint_speed = 30.0, -- metres per second while "sprint" is held
    },
}

-- The engine's up axis: the camera yaws about it and pitch is measured against it.
local up = vec3.world_up()

-- A forward whose |z| exceeds this is too close to the vertical for a stable
-- right axis, so looking refuses to pitch past it.
local pitch_limit = 0.99

-- Look rate of a fully deflected right stick, per second, in the units of a
-- mouse delta (points), so it shares the mouse-look sensitivity.
local gamepad_look_speed = 600.0

local function bind_controls()
    input.bind_action("move_forward", { "key:w", "gamepad_axis:left_y-" })
    input.bind_action("move_back", { "key:s", "gamepad_axis:left_y+" })
    input.bind_action("move_left", { "key:a", "gamepad_axis:left_x-" })
    input.bind_action("move_right", { "key:d", "gamepad_axis:left_x+" })
    input.bind_action("move_up", { "key:space", "gamepad_button:right_shoulder" })
    input.bind_action("move_down", { "key:left_ctrl", "key:right_ctrl", "gamepad_button:left_shoulder" })
    input.bind_action("sprint", { "key:left_shift", "key:right_shift", "gamepad_button:left_stick" })
    input.bind_action("look_enable", { "mouse_button:left" })
    input.bind_axis("look_x", { { "gamepad_axis:right_x", dead_zone = 0.2 } })
    input.bind_axis("look_y", { { "gamepad_axis:right_y", dead_zone = 0.2 } })
end

-- Unit vector along v, or the zero vector when v has no direction.
local function safe_normalize(v)
    local length = vec3.length(v)
    if length > 0 then
        return v / length
    end
    return vec3(0, 0, 0)
end

function fly_camera:on_start()
    bind_controls()
end

-- The move actions; while none of them is down the camera stays where it is,
-- and on_update reads and writes nothing of the node.
local move_actions = { "move_forward", "move_back", "move_left", "move_right", "move_up", "move_down" }

local function any_move_down()
    for _, action in ipairs(move_actions) do
        if input.is_action_down(action) then
            return true
        end
    end
    return false
end

function fly_camera:on_update(dt)
    if any_move_down() then
        self:move(dt)
    end
    self:look(dt)
end

function fly_camera:move(dt)
    local node = self.node
    local position = node.position
    local forward = node.forward
    -- The forward is unit length; the right is zero only while looking along
    -- the up axis, which the pitch limit prevents.
    local right = safe_normalize(vec3.cross(forward, up))
    local speed = input.is_action_down("sprint") and self.sprint_speed or self.speed
    local distance = speed * dt

    if input.is_action_down("move_forward") then
        position = position + forward * distance
    end
    if input.is_action_down("move_left") then
        position = position - right * distance
    end
    if input.is_action_down("move_back") then
        position = position - forward * distance
    end
    if input.is_action_down("move_right") then
        position = position + right * distance
    end
    if input.is_action_down("move_up") then
        position = position + up * distance
    end
    if input.is_action_down("move_down") then
        position = position - up * distance
    end
    node.position = position
end

function fly_camera:look(dt)
    -- The mouse looks only while "look_enable" is held; the right stick
    -- always does, as a gamepad camera usually works. The look is kept as
    -- two numbers, so a frame with none builds no vector.
    local dx, dy = 0, 0
    if input.is_action_down("look_enable") then
        local mouse = input.mouse_delta()
        dx, dy = mouse.x, mouse.y
    end
    local stick_x = input.get_axis("look_x")
    local stick_y = input.get_axis("look_y")
    if stick_x ~= 0 or stick_y ~= 0 then
        local rate = gamepad_look_speed * dt
        dx = dx + stick_x * rate
        dy = dy + stick_y * rate
    end
    if dx == 0 and dy == 0 then
        return
    end

    local node = self.node
    local forward = node.forward
    local right = safe_normalize(vec3.cross(forward, up))
    if vec3.length(right) <= 0 then
        return
    end

    -- Mouse right turns the view right, a negative rotation about +Z; mouse
    -- down pitches it down, a negative rotation about the right axis, unless
    -- the settings reverse the pitch.
    local sensitivity = input.mouse_sensitivity()
    local pitch_direction = input.mouse_reversed() and 1 or -1
    local yaw = mat4.rotate(-dx * sensitivity, up)
    local pitch = mat4.rotate(pitch_direction * dy * sensitivity, right)

    -- Yaw about the world up axis after pitching about the current right
    -- axis; past the pitch limit keep the yaw alone.
    local yawed = yaw * vec4(forward, 0)
    local pitched = yaw * pitch * vec4(forward, 0)
    local new_forward = vec3(pitched.x, pitched.y, pitched.z)
    if math.abs(new_forward.z) > pitch_limit then
        new_forward = vec3(yawed.x, yawed.y, yawed.z)
    end
    node:look_at(node.position + new_forward)
end

return fly_camera
