-- Builds the joints demo (projects/joints) under its node and runs it:
--
-- - a door on a hinge to its post, limited to open one way by up to 100
--   degrees and closed again by a weak position motor, the way a door
--   closer does; every few seconds it is shoved open at its handle;
-- - a chain of links, each tied to the one above by a distance joint
--   between the bottom of one and the top of the next, hanging from a
--   hook; every few seconds its last link is kicked sideways and it swings;
-- - a platform on a slider, motorised: its velocity motor drives it to one
--   end of its six metres of travel, where the slider's limit stops it, and
--   back, turn about, gently enough that a crate rides on it.
--
-- The joints hold what they promise or it is an error, so a smoke run fails:
-- the door's angle out of its limits, a link pulled away from the one above
-- it, the platform out of its travel. Every few seconds the script logs how
-- far the door opened, how far the chain stretched and where the platform is.
--
-- On an engine built without physics, which binds no physics table, the
-- scene is built all the same and nothing moves.
local joints = {
    properties = {
        period = 4.0, -- seconds of game time between shoves, kicks and turns of the platform
        door_limit = 100.0, -- degrees the door opens at most
        travel = 6.0, -- metres the platform travels
        platform_speed = 2.0, -- metres per second the platform's motor drives it at
    },
}

local door_post_position = vec3(2.0, -6.0, 1.0)
local hook_position = vec3(2.0, 0.0, 5.0)
local platform_start = vec3(-1.0, 6.0, 1.0)

-- The chain: how many links, how far apart their centres hang, and the size of each.
local link_count = 8
local link_pitch = 0.45
local link_half_height = 0.18

-- How far past a limit, in degrees or metres, the solver may take a joint before it counts as broken.
local angle_slack = 5.0
local travel_slack = 0.2
-- How far apart, in metres, two links' anchors may be pulled before the chain counts as broken.
local link_slack = 0.25

local function painted(color, roughness)
    local paint = materials.create("standard")
    paint:set("base_color", color)
    paint:set("roughness", roughness)
    return paint
end

local function box_mesh(x, y, z)
    return assets.mesh(string.format("box:%gx%gx%g:1x1x1:position_uv_normal_tangent", x, y, z))
end

function joints:on_start()
    self.has_physics = physics ~= nil
    if not self.has_physics then
        log.info("joints: the engine has no physics; the scene is built but nothing moves")
    end
    local scene = self.node:scene()

    local ground = scene:create_node("ground", self.node)
    ground.position = vec3(0.0, 0.0, -0.5)
    ground:add_component("mesh", { mesh = box_mesh(40.0, 30.0, 1.0), material = painted(vec3(0.35, 0.36, 0.38), 0.9) })
    ground:add_component("collider", {})

    local metal = painted(vec3(0.55, 0.56, 0.6), 0.4)
    local wood = painted(vec3(0.62, 0.42, 0.25), 0.7)

    -- The door: a post standing on the ground and a slab beside it, hinged to the post about the vertical
    -- at the slab's edge. Its angle is 0 shut and goes negative as it opens; the hinge stops it at the
    -- limit, and a weak position motor towards 0 swings it shut again.
    local post = scene:create_node("door_post", self.node)
    post.position = door_post_position
    post:add_component("mesh", { mesh = box_mesh(0.1, 0.1, 2.0), material = metal })
    post:add_component("collider", {})
    self.door = scene:create_node("door", self.node)
    self.door.position = door_post_position + vec3(0.6, 0.0, 0.0)
    self.door:add_component("mesh", { mesh = box_mesh(1.0, 0.08, 1.8), material = wood })
    self.door:add_component("collider", {})
    self.door:add_component("rigidbody", { type = "dynamic", mass = 15 })
    self.door:add_component("joint", {
        type = "hinge",
        connected = "door_post",
        anchor = vec3(-0.55, 0.0, 0.0),
        axis = vec3(0.0, 0.0, 1.0),
        normal = vec3(1.0, 0.0, 0.0),
        limits_enabled = true,
        limit_min = -self.door_limit,
        limit_max = 0.0,
        motor = "position",
        motor_target = 0.0,
        motor_max_torque = 25.0,
        motor_frequency = 1.0,
        motor_damping = 1.0,
    })

    -- The chain: a hook and links hanging from it, each link tied by a distance joint from its top to the
    -- bottom of the one above (the hook's for the first), at most a few centimetres apart.
    local hook = scene:create_node("chain_hook", self.node)
    hook.position = hook_position
    hook:add_component("mesh", { mesh = box_mesh(0.3, 0.3, 0.2), material = metal })
    hook:add_component("collider", {})
    self.links = {}
    local above = "chain_hook"
    local above_anchor = vec3(0.0, 0.0, -0.1)
    for i = 1, link_count do
        local link = scene:create_node("chain_link_" .. i, self.node)
        link.position = hook_position - vec3(0.0, 0.0, 0.1 + link_half_height + (i - 1) * link_pitch)
        link:add_component("mesh", { mesh = box_mesh(0.12, 0.12, link_half_height * 2.0), material = metal })
        link:add_component("collider", {})
        link:add_component("rigidbody", { type = "dynamic", mass = 1, linear_damping = 0.1, angular_damping = 0.1 })
        link:add_component("joint", {
            type = "distance",
            connected = above,
            anchor = vec3(0.0, 0.0, link_half_height),
            auto_connected_anchor = false,
            connected_anchor = above_anchor,
            min_distance = 0.0,
            max_distance = link_pitch - 2.0 * link_half_height,
        })
        self.links[#self.links + 1] = link
        above = link.name
        above_anchor = vec3(0.0, 0.0, -link_half_height)
    end

    -- The platform: a slab on a slider along +X, tied to the world, that its velocity motor drives from one
    -- end of its travel to the other, where the slider's limit stops it. The motor's force limit keeps its
    -- acceleration below what friction holds a crate on it with, so the crate rides along.
    self.platform = scene:create_node("platform", self.node)
    self.platform.position = platform_start
    self.platform:add_component("mesh", { mesh = box_mesh(2.0, 2.0, 0.2), material = painted(vec3(0.3, 0.5, 0.8), 0.5) })
    self.platform:add_component("collider", {})
    self.platform:add_component("rigidbody", { type = "dynamic", mass = 50 })
    self.platform:add_component("joint", {
        type = "slider",
        axis = vec3(1.0, 0.0, 0.0),
        normal = vec3(0.0, 1.0, 0.0),
        limits_enabled = true,
        limit_min = 0.0,
        limit_max = self.travel,
        motor = "velocity",
        motor_target = self.platform_speed,
        motor_max_force = 150.0,
    })
    self.rider = scene:create_node("rider", self.node)
    self.rider.position = platform_start + vec3(0.0, 0.0, 0.5)
    self.rider:add_component("mesh", { mesh = box_mesh(0.6, 0.6, 0.6), material = wood })
    self.rider:add_component("collider", {})
    self.rider:add_component("rigidbody", { type = "dynamic", mass = 5 })

    self.elapsed = 0
    self.settled = 0
    self.round = 0
    self.failed = {}
    self:reset_round()
end

function joints:reset_round()
    self.door_widest = 0
    self.chain_longest = 0
end

-- Logs @p message as an error, once per kind of failure, so a broken joint fails a smoke run without
-- flooding the log.
function joints:fail(kind, message)
    if not self.failed[kind] then
        self.failed[kind] = true
        log.error("joints: " .. message)
    end
end

function joints:on_fixed_update(dt)
    if not self.has_physics then
        return
    end
    self.elapsed = self.elapsed + dt
    self.settled = self.settled + dt

    local hinge = self.door:joint()
    local slider = self.platform:joint()
    -- What the joints promise, once they are in the simulation and have had a moment to settle.
    if self.settled > 0.5 and hinge.simulated and slider.simulated then
        local angle = hinge.position
        self.door_widest = math.min(self.door_widest, angle)
        if angle < -self.door_limit - angle_slack or angle > angle_slack then
            self:fail("door", string.format("the door's hinge is at %.1f degrees, outside its limits of %.0f to 0",
                                            angle, -self.door_limit))
        end
        for i, link in ipairs(self.links) do
            local joint = link:joint()
            if joint.simulated then
                self.chain_longest = math.max(self.chain_longest, joint.position)
                if joint.position > link_slack then
                    self:fail("chain", string.format("link %d hangs %.2f m from the one above it", i, joint.position))
                end
            end
        end
        if slider.position < -travel_slack or slider.position > self.travel + travel_slack then
            self:fail("platform", string.format("the platform is %.2f m along its slider, outside its travel of 0 to %.0f",
                                                slider.position, self.travel))
        end
    end

    if self.elapsed >= self.period then
        self.elapsed = 0
        self.round = self.round + 1
        self:report()
        self:reset_round()
        -- Shove the door open at its handle, kick the chain's last link and send the platform the other way.
        -- The door hangs straight under the demo's node, so its rotation is its world rotation.
        local handle = self.door.world_position + self.door.rotation * vec3(0.45, 0.0, 0.0)
        self.door:rigidbody():add_impulse_at(self.door.rotation * vec3(0.0, -40.0, 0.0), handle)
        self.links[#self.links]:rigidbody():add_impulse(vec3(3.0, 1.5, 0.0))
        slider:set_motor("velocity", self.round % 2 == 1 and -self.platform_speed or self.platform_speed)
    end
end

-- Logs what this round showed: how far the door opened, how far the chain stretched, and where the platform
-- and the crate riding it are.
function joints:report()
    local slider = self.platform:joint()
    log.info(string.format("joints: the door opened to %.1f degrees; the chain's links hung at most %.3f m apart; "
                           .. "the platform is %.2f m along its slider heading %s, its rider %.2f m from its centre",
                           self.door_widest, self.chain_longest, slider.position,
                           slider.motor_target > 0 and "out" or "back",
                           vec3.distance(self.rider.world_position, self.platform.world_position)))
end

return joints
