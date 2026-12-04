-- The third-person sample's character (projects/third_person), for a node
-- that carries a character controller: WASD (or the left stick) walks
-- relative to the camera, space (or the south button) jumps. The node faces
-- where it walks.
--
-- Left alone for a few seconds, the character walks the course on its own:
-- up the stairs onto the landing, a jump, down the walkable ramp, onto the
-- turntable for a ride, into the slope too steep to climb, onto the shuttle
-- for a ride, and home through the crates, round and round. A headless run,
-- which presses no key, so walks it all.
local player = {
    properties = {
        speed = 3.5, -- metres per second
        jump_speed = 5.0, -- metres per second, up
        turn_rate = 10.0, -- how fast the node turns to face where it walks
        idle_seconds = 3.0, -- seconds without input before the autopilot takes over
        autopilot = true,
    },
}

local up = vec3.world_up()

-- The course: walk to a point (or to a node, which may move), then maybe
-- jump on the spot, stand (riding what it stands on) for a while, or give
-- up after a time.
local route = {
    { at = vec3(6.9, 0, 0), jump = true, wait = 1.5 }, -- up the stairs onto the landing, and a jump there
    { at = vec3(13.0, 0, 0) }, -- down the walkable ramp
    { at = vec3(14.0, -4.0, 0), wait = 3.0 }, -- onto the turntable, riding it
    { at = vec3(6.2, -4.5, 0), give_up = 3.0 }, -- up the slope too steep to climb
    { follow = "shuttle", wait = 5.0 }, -- onto the shuttle, riding it
    { at = vec3(0, -3.5, 0) },
    { at = vec3(0, 0, 0) }, -- home, through the crates
}
-- A leg that takes longer than this is skipped, should the character be held up.
local leg_limit = 25.0
-- How near a point counts as there, in metres along the ground.
local arrived = 0.4

local function bind_controls()
    input.bind_action("walk_forward", { "key:w", "gamepad_axis:left_y-" })
    input.bind_action("walk_back", { "key:s", "gamepad_axis:left_y+" })
    input.bind_action("walk_left", { "key:a", "gamepad_axis:left_x-" })
    input.bind_action("walk_right", { "key:d", "gamepad_axis:left_x+" })
    input.bind_action("jump", { "key:space", "gamepad_button:south" })
end

local function flat(v)
    return vec3(v.x, v.y, 0)
end

local function safe_normalize(v)
    local length = vec3.length(v)
    if length > 0 then
        return v / length
    end
    return vec3(0, 0, 0)
end

function player:on_start()
    -- A node's character_controller() is bound only when the engine has physics.
    if self.node.character_controller == nil then
        log.info("third person: the engine has no physics; the character stands still")
        return
    end
    self.character = self.node:character_controller()
    bind_controls()
    self.camera = self.node.parent:find("camera")
    self.yaw = self.node.euler.z
    self.idle = self.idle_seconds
    self.leg = 1
    self.leg_time = 0
    self.waited = 0
end

-- The velocity the player asks for with the controls, relative to the camera, or nil when no control is held.
function player:controlled_velocity()
    local forward_amount = (input.is_action_down("walk_forward") and 1 or 0)
        - (input.is_action_down("walk_back") and 1 or 0)
    local right_amount = (input.is_action_down("walk_right") and 1 or 0)
        - (input.is_action_down("walk_left") and 1 or 0)
    if forward_amount == 0 and right_amount == 0 then
        return nil
    end
    local view = self.camera ~= nil and self.camera.forward or vec3.world_forward()
    local forward = safe_normalize(flat(view))
    local right = vec3.cross(forward, up)
    return safe_normalize(forward * forward_amount + right * right_amount) * self.speed
end

-- The velocity the autopilot walks at this step, along the course.
function player:autopilot_velocity(dt)
    local leg = route[self.leg]
    self.leg_time = self.leg_time + dt
    local target = leg.at
    if leg.follow ~= nil then
        local followed = self.node.parent:find(leg.follow)
        target = followed ~= nil and followed.world_position or self.node.world_position
    end
    local to_target = flat(target - self.node.world_position)
    local there = vec3.length(to_target) < arrived
    if there and leg.jump and not self.jumped and self.character.grounded then
        self.character:jump(self.jump_speed)
        self.jumped = true
    end
    local done = false
    if there then
        -- Standing still: whatever it stands on carries it.
        self.waited = self.waited + dt
        done = self.waited >= (leg.wait or 0)
    end
    if (leg.give_up ~= nil and self.leg_time >= leg.give_up) or self.leg_time >= leg_limit then
        done = true
    end
    if done then
        self.leg = self.leg % #route + 1
        self.leg_time = 0
        self.waited = 0
        self.jumped = false
    end
    if there then
        return vec3(0, 0, 0)
    end
    return safe_normalize(to_target) * self.speed
end

function player:on_fixed_update(dt)
    local character = self.character
    if character == nil then
        return
    end
    local velocity = self:controlled_velocity()
    if velocity ~= nil or input.is_action_down("jump") then
        self.idle = 0
    else
        self.idle = self.idle + dt
    end
    if input.was_action_pressed("jump") and character.grounded then
        character:jump(self.jump_speed)
    end
    if velocity == nil then
        velocity = vec3(0, 0, 0)
        if self.autopilot and self.idle >= self.idle_seconds then
            velocity = self:autopilot_velocity(dt)
        end
    end
    character:move(velocity)
end

function player:on_update(dt)
    local character = self.character
    if character == nil then
        return
    end
    -- Face where it walks, turning the shortest way round.
    local walk = character.move_velocity
    if vec3.length(walk) > 0.1 then
        local target = math.atan(walk.y, walk.x)
        local delta = (target - self.yaw + math.pi) % (2 * math.pi) - math.pi
        self.yaw = self.yaw + delta * math.min(1, self.turn_rate * dt)
        self.node.rotation = quat.from_euler(vec3(0, 0, self.yaw))
    end
end

return player
