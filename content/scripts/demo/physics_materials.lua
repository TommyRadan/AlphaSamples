-- Builds the physics materials demo (projects/physics_materials) under its
-- node and runs it:
--
-- - two lanes, one of ice (content/physics/ice.physmat.json, friction
--   combined by its minimum) and one of rubber (rubber.physmat.json,
--   friction and restitution combined by their maximum), each with a crate
--   pushed along it and a ball dropped onto it every few seconds: the crate
--   slides the length of the ice and stops short on the rubber, and the
--   ball bounces off the rubber and not off the ice;
-- - a trigger over a pit that crates and debris cubes fall through: the
--   project's collision matrix keeps the trigger's layer from the debris
--   layer, so the trigger (scripts/demo/trigger_counter.lua) counts the
--   crates and never a debris cube;
-- - shape casts from this script: a sphere cast down onto each lane marks
--   what it meets, a box cast along each lane from its start measures how
--   far the crate has slid, and a capsule cast across the pit reports what
--   falls through it.
--
-- On an engine built without physics, which binds no physics table, the
-- scene is built all the same and nothing moves.
local physics_materials = {
    properties = {
        period = 6.0, -- seconds of game time between pushes and drops
        push_speed = 6.0, -- metres per second the crates are pushed at
        lane_length = 24.0, -- metres
    },
}

local lanes = {
    { name = "ice_lane", material = "physics/ice.physmat.json", color = vec3(0.65, 0.85, 1.0), y = -2.5 },
    { name = "rubber_lane", material = "physics/rubber.physmat.json", color = vec3(0.85, 0.25, 0.2), y = 2.5 },
}

-- The pit the trigger hangs over, beside the lanes.
local pit_center = vec3(0.0, 9.0, 0.0)

local function painted(color, roughness)
    local paint = materials.create("standard")
    paint:set("base_color", color)
    paint:set("roughness", roughness)
    return paint
end

local function box_mesh(x, y, z)
    return assets.mesh(string.format("box:%gx%gx%g:1x1x1:position_uv_normal_tangent", x, y, z))
end

function physics_materials:on_start()
    self.has_physics = physics ~= nil
    if not self.has_physics then
        log.info("physics materials: the engine has no physics; the scene is built but nothing moves")
    end
    local scene = self.node:scene()
    self.debris_layer = self.has_physics and physics.layer("debris") or 0
    self.trigger_layer = self.has_physics and physics.layer("triggers") or 0

    -- The ground, a slab whose top is at z = 0 with the pit cut out of it by leaving a gap.
    local ground_paint = painted(vec3(0.35, 0.36, 0.38), 0.9)
    local slabs = {
        { center = vec3(0.0, -4.0, -0.5), size = vec3(40.0, 22.0, 1.0) },
        { center = vec3(0.0, 13.5, -0.5), size = vec3(40.0, 5.0, 1.0) },
        { center = vec3(-12.0, 9.0, -0.5), size = vec3(16.0, 4.0, 1.0) },
        { center = vec3(12.0, 9.0, -0.5), size = vec3(16.0, 4.0, 1.0) },
    }
    for _, slab in ipairs(slabs) do
        local ground = scene:create_node("ground", self.node)
        ground.position = slab.center
        ground:add_component("mesh", { mesh = box_mesh(slab.size.x, slab.size.y, slab.size.z), material = ground_paint })
        ground:add_component("collider", {})
    end
    -- The floor of the pit, below the trigger, where what falls through comes to rest.
    local pit_floor = scene:create_node("pit_floor", self.node)
    pit_floor.position = pit_center + vec3(0.0, 0.0, -4.5)
    pit_floor:add_component("mesh", { mesh = box_mesh(8.0, 4.0, 1.0), material = ground_paint })
    pit_floor:add_component("collider", {})

    -- The lanes, plates on the ground whose colliders name their physics material.
    self.lanes = {}
    local crate_paint = painted(vec3(0.75, 0.55, 0.3), 0.6)
    local ball_paint = painted(vec3(0.95, 0.85, 0.2), 0.3)
    for _, spec in ipairs(lanes) do
        local plate = scene:create_node(spec.name, self.node)
        plate.position = vec3(0.0, spec.y, 0.05)
        plate:add_component("mesh", { mesh = box_mesh(self.lane_length, 2.0, 0.1), material = painted(spec.color, 0.2) })
        plate:add_component("collider", { material = spec.material })

        local crate = scene:create_node("crate", self.node)
        crate:add_component("mesh", { mesh = box_mesh(0.8, 0.8, 0.8), material = crate_paint })
        crate:add_component("collider", {})
        crate:add_component("rigidbody", { type = "dynamic", mass = 20 })

        local ball = scene:create_node("ball", self.node)
        ball.scale = vec3(0.4, 0.4, 0.4)
        ball:add_component("mesh", { mesh = assets.mesh("sphere:32x64:position_uv_normal_tangent"), material = ball_paint })
        ball:add_component("collider", { shape = "sphere" })
        ball:add_component("rigidbody", { type = "dynamic", mass = 1 })

        -- What the sphere cast down onto the lane meets, marked with a small cube.
        local marker = scene:create_node("marker", self.node)
        marker:add_component("mesh", { mesh = box_mesh(0.2, 0.2, 0.2), material = painted(vec3(0.2, 1.0, 0.4), 0.5) })

        self.lanes[#self.lanes + 1] = { spec = spec, plate = plate, crate = crate, ball = ball, marker = marker }
    end

    -- The trigger over the pit, on the triggers layer, which the project's collision matrix lets meet the
    -- default layer alone.
    local trigger = scene:create_node("trigger", self.node)
    trigger.position = pit_center + vec3(0.0, 0.0, -1.5)
    trigger:add_component("collider", { shape = "box", fit_to_mesh = false, half_extents = vec3(3.5, 1.5, 1.0),
                                        trigger = true, layer = self.trigger_layer })
    self.counter = trigger:add_script("scripts/demo/trigger_counter.lua")

    -- Crates and debris cubes, dropped into the pit together.
    self.falling = {}
    local debris_paint = painted(vec3(0.5, 0.5, 0.55), 0.8)
    for i = 1, 6 do
        local is_debris = i % 3 ~= 0
        local cube = scene:create_node(is_debris and "debris" or "crate", self.node)
        local edge = is_debris and 0.35 or 0.7
        cube:add_component("mesh", { mesh = box_mesh(edge, edge, edge), material = is_debris and debris_paint or crate_paint })
        cube:add_component("collider", { layer = is_debris and self.debris_layer or 0 })
        cube:add_component("rigidbody", { type = "dynamic", mass = is_debris and 2 or 15 })
        self.falling[#self.falling + 1] = cube
    end

    self.elapsed = 0
    self.reported = false
    self:reset()
end

-- Puts the crates at the start of their lanes and pushes them, and the balls and the falling cubes up high.
function physics_materials:reset()
    for _, lane in ipairs(self.lanes) do
        lane.crate.position = vec3(-self.lane_length * 0.5 + 1.0, lane.spec.y, 0.5)
        lane.crate.euler = vec3(0, 0, 0)
        lane.ball.position = vec3(self.lane_length * 0.5 - 2.0, lane.spec.y, 4.0)
        local crate_body = self.has_physics and lane.crate:rigidbody()
        if crate_body then
            crate_body.linear_velocity = vec3(self.push_speed, 0, 0)
            crate_body.angular_velocity = vec3(0, 0, 0)
        end
        local ball_body = self.has_physics and lane.ball:rigidbody()
        if ball_body then
            ball_body.linear_velocity = vec3(0, 0, 0)
            ball_body.angular_velocity = vec3(0, 0, 0)
        end
    end
    for i, cube in ipairs(self.falling) do
        cube.position = pit_center + vec3(-2.5 + i * 0.8, (i % 2) * 0.6 - 0.3, 3.0 + i * 0.4)
        cube.euler = vec3(0.3 * i, 0.2 * i, 0.1 * i)
        local body = self.has_physics and cube:rigidbody()
        if body then
            body.linear_velocity = vec3(0, 0, 0)
            body.angular_velocity = vec3(0, 0, 0)
        end
    end
    self.ball_peaks = {}
end

function physics_materials:on_fixed_update(dt)
    self.elapsed = self.elapsed + dt
    if self.elapsed >= self.period then
        self.elapsed = 0
        self:report()
        self:reset()
    end
end

function physics_materials:on_update(dt)
    if not self.has_physics then
        return
    end
    local everything_but_debris = physics.all_layers & ~physics.mask("debris")
    for i, lane in ipairs(self.lanes) do
        -- A sphere cast down onto the lane, a little ahead of the lane's middle: the crate as it passes, else
        -- the plate.
        local above = vec3(0.0, lane.spec.y, 6.0)
        local hit = physics.sphere_cast(above, 0.2, vec3(0, 0, -1), 10.0, everything_but_debris)
        if hit then
            lane.marker.position = hit.point + vec3(0, 0, 0.1)
            lane.marker.active = true
        else
            lane.marker.active = false
        end
        -- A box cast along the lane from its start: how far the crate has slid, while it is still on the lane.
        local start = vec3(-self.lane_length * 0.5, lane.spec.y, 0.5)
        local seen = physics.box_cast(start, vec3(0.1, 0.5, 0.3), nil, vec3(1, 0, 0), self.lane_length,
                                      physics.mask("default"))
        lane.crate_slid = seen and seen.node.name == "crate" and seen.distance or nil
        -- The ball's highest point since its drop, once it has landed.
        local height = lane.ball.position.z
        self.ball_peaks[i] = self.ball_peaks[i] or { landed = false, peak = 0 }
        local peak = self.ball_peaks[i]
        if height < 0.6 then
            peak.landed = true
        elseif peak.landed and height > peak.peak then
            peak.peak = height
        end
    end
    -- A capsule cast across the pit, below the trigger: what is falling through it, debris included.
    local across = physics.capsule_cast(pit_center + vec3(-4.0, 0.0, -2.8), 0.3, 1.2, quat.from_euler(vec3(math.pi / 2, 0, 0)),
                                        vec3(1, 0, 0), 8.0)
    self.pit_seen = across and across.node.name or self.pit_seen
end

-- Logs what this round showed: how far each crate got and how high each ball bounced.
function physics_materials:report()
    if not self.has_physics then
        return
    end
    for i, lane in ipairs(self.lanes) do
        local peak = self.ball_peaks[i] and self.ball_peaks[i].peak or 0
        log.info(string.format("physics materials: %s: crate at x = %.1f (%s); ball bounced to %.2f m",
                               lane.spec.name, lane.crate.position.x,
                               lane.crate_slid and string.format("the box cast sees it %.1f m along the lane",
                                                                 lane.crate_slid) or "slid off the lane's end",
                               peak))
    end
    log.info(string.format("physics materials: the trigger counted %d crates and %d debris cubes; the pit cast last saw %s",
                           self.counter.crates, self.counter.debris, self.pit_seen or "nothing"))
end

return physics_materials
