-- The ragdoll sample's walking robot (projects/ragdoll), for a node that
-- carries a character controller: it spawns the robot model
-- (models/robot/robot.gltf), plays the animation graph sample's graph
-- (animation/robot.animgraph.json) at a walk, its root motion walking the
-- character controller, and steers round a circle about a centre, back
-- onto it should a fall have carried it off. The
-- robot's ragdoll (physics/robot.ragdoll.json) lies over its skeleton
-- playing the profile "upper_body": the hips and the legs follow the walk,
-- kinematic, while the spine, the head and the arms hold it with their
-- motors, so a hit makes the upper body stagger while the legs walk on. The
-- ragdoll keeps its balance: a hit that throws the centre of mass past the
-- feet makes it fall, and once it lies still it gets up where it lies; the
-- robot stops walking until it stands again. The director
-- (scripts/ragdoll/director.lua) hits it.
local walker = {
    properties = {
        model = "models/robot/robot.gltf",
        graph = "animation/robot.animgraph.json",
        physics_asset = "physics/robot.ragdoll.json",
        profile = "upper_body",
        speed = 1.2, -- metres per second: a walk
        center_x = -6.0, -- the circle's centre, metres
        center_y = 0.0,
        radius = 4.0, -- metres
        turn_rate = 0.8, -- radians per second: the fastest it turns
        motor_max_torque = 120.0, -- newton metres, the most the upper body's motors turn with
    },
}

function walker:on_start()
    self.yaw = self.node.euler.z
    self.node:add_model(assets.model(self.model), function(min)
        if min then
            self:attach()
        end
    end)
end

function walker:attach()
    local hips = self.node:find("hips")
    local animator = hips ~= nil and hips:get_component("animator") or nil
    if animator == nil then
        log.error("ragdoll: the walking robot's model has no animator on its hips")
        return
    end
    animator:set_graph(self.graph)
    animator:set_root_motion(self.node, physics ~= nil and "character_controller" or "transform")
    self.animator = animator
    if physics == nil then
        return
    end
    hips:add_component("ragdoll", {
        ragdoll = self.physics_asset,
        layer = physics.layer("ragdoll"),
    })
    local body = hips:ragdoll()
    if not body:set_profile(self.profile) then
        log.error("ragdoll: the robot's ragdoll has no profile named '" .. self.profile .. "'")
    end
    body.motor_max_torque = self.motor_max_torque
    self.hips = hips
end

-- The robot's ragdoll once the model has spawned and the ragdoll is on it, else nil.
function walker:body()
    return self.hips ~= nil and self.hips:ragdoll() or nil
end

function walker:on_fixed_update(dt)
    if self.animator == nil then
        return
    end
    local body = self:body()
    local standing = body == nil or body.balance_state == "standing"
    if not standing then
        -- Lying, or getting up: still, facing whichever way it gets up.
        self.animator:set_float("speed", 0)
        self.yaw = self.node.euler.z
        return
    end
    self.animator:set_float("speed", self.speed)
    -- Along the circle, anticlockwise, leaning in or out by how far it is off it.
    local at = self.node.world_position
    local out = vec3(at.x - self.center_x, at.y - self.center_y, 0)
    local distance = math.max(vec3.length(out), 0.001)
    out = out / distance
    local along = vec3(-out.y, out.x, 0)
    local wanted = along - out * math.max(-1, math.min(1, (distance - self.radius) * 0.5))
    local target = math.atan(wanted.y, wanted.x)
    local turn = (target - self.yaw + math.pi) % (2 * math.pi) - math.pi
    local most = self.turn_rate * dt
    self.yaw = self.yaw + math.max(-most, math.min(most, turn))
    self.node.euler = vec3(0, 0, self.yaw)
end

return walker
