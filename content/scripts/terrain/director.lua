-- Checks the terrain demo (projects/terrain): a 4 km x 4 km terrain drawn
-- from a heightmap and a splat map (scripts/generate_terrain_content.py
-- writes both), with a heightfield collider of the same heights, a flat
-- plateau at its centre and a square hole in the plateau.
--
-- Once the collider is up it casts rays straight down across the whole
-- terrain, the mountains included, and checks that each one hits the
-- terrain where the terrain component says the surface is, that the
-- plateau stands at its height, and that a ray through the hole hits
-- nothing. Then it drops a crate and a ball on the plateau and a crate
-- over the hole, and checks that the first two come to rest on the plateau
-- and the third falls through. A check that fails is an error, so a smoke
-- run fails on it; a run that ends before the bodies have had their time
-- to settle checks the rays alone.
--
-- On an engine built without physics, which binds no physics table, the
-- terrain is drawn all the same and nothing is checked.
local director = {
    properties = {
        probe_delay = 0.5, -- seconds of game time before the rays are cast, for the collider to come up
        settle_time = 5.0, -- seconds of game time the dropped bodies get to come to rest
    },
}

-- Keep in step with scripts/generate_terrain_content.py.
local terrain_size = 4096.0
local plateau_height = 60.0
local hole_centre = vec3(60.0, 0.0, 0.0)
local hole_side = 24.0

-- How far, in metres, a ray's hit may lie from the terrain component's surface: the collider stores its
-- heights compressed, a few centimetres apart at most on the steepest slopes.
local surface_tolerance = 0.25
-- How far, in metres, a body at rest may sit from where it should.
local rest_tolerance = 0.1
-- Rays start this high above the terrain's node and reach this far.
local ray_start = 1000.0
local ray_length = 2000.0

local crate_half = 1.0
local ball_radius = 0.75

local function painted(color, roughness)
    local paint = materials.create("standard")
    paint:set("base_color", color)
    paint:set("roughness", roughness)
    return paint
end

function director:on_start()
    self.has_physics = physics ~= nil
    self.terrain_node = self.node:scene():find("terrain")
    self.terrain = self.terrain_node and self.terrain_node:terrain()
    if self.terrain == nil then
        self:fail("the scene has no terrain node with a terrain component")
        return
    end
    if not self.has_physics then
        log.info("terrain: the engine has no physics; the terrain is drawn but nothing is checked")
    end
    self.elapsed = 0
    self.failed = false
    self.probed = false
    self.dropped = false
    self.settled = false
end

function director:fail(message)
    self.failed = true
    log.error("terrain: " .. message)
end

-- The point straight below (x, y) where a ray from high above hits, and what it hit.
local function cast_down(x, y)
    local hit = physics.raycast(vec3(x, y, ray_start), vec3(0, 0, -1), ray_length)
    if hit == nil then
        return nil, nil
    end
    return hit.point, hit.node
end

function director:probe_surface()
    -- A grid of rays across the whole terrain, inset from its edges, and the plateau's centre.
    local probes = 0
    local worst = 0.0
    local step = terrain_size / 8.0
    for i = 0, 7 do
        for j = 0, 7 do
            local x = -terrain_size / 2.0 + (i + 0.5) * step + 13.0
            local y = -terrain_size / 2.0 + (j + 0.5) * step - 7.0
            local expected = self.terrain:height_at(x, y)
            local point, hit_node = cast_down(x, y)
            if expected == nil then
                self:fail(string.format("the terrain has no surface at (%.0f, %.0f)", x, y))
            elseif point == nil or hit_node.name ~= "terrain" then
                self:fail(string.format("a ray down at (%.0f, %.0f) missed the terrain", x, y))
            else
                local error = math.abs(point.z - expected)
                worst = math.max(worst, error)
                if error > surface_tolerance then
                    self:fail(string.format("a ray down at (%.0f, %.0f) hit the terrain at %.2f m, %.2f m from its "
                        .. "surface at %.2f m", x, y, point.z, error, expected))
                end
            end
            probes = probes + 1
        end
    end

    local centre = cast_down(-40.0, 30.0)
    if centre == nil or math.abs(centre.z - plateau_height) > surface_tolerance then
        self:fail(string.format("the plateau is not at %.0f m", plateau_height))
    end
    if self.terrain:height_at(-40.0, 30.0) == nil
        or math.abs(self.terrain:height_at(-40.0, 30.0) - plateau_height) > surface_tolerance then
        self:fail(string.format("the terrain component does not put the plateau at %.0f m", plateau_height))
    end

    -- Through the hole there is nothing to hit, and the terrain has no surface there; just outside it, there is.
    local point = cast_down(hole_centre.x, hole_centre.y)
    if point ~= nil then
        self:fail(string.format("a ray through the hole hit something at %.2f m", point.z))
    end
    if self.terrain:height_at(hole_centre.x, hole_centre.y) ~= nil then
        self:fail("the terrain component has a surface in the hole")
    end
    local beside = cast_down(hole_centre.x + hole_side, hole_centre.y)
    if beside == nil then
        self:fail("a ray beside the hole missed the terrain")
    end
    log.info(string.format("terrain: %d rays hit the terrain at most %.3f m from its surface; the hole lets rays "
        .. "through", probes, worst))
end

function director:drop_bodies()
    local scene = self.node:scene()
    local wood = painted(vec3(0.62, 0.42, 0.25), 0.7)
    local box = assets.mesh(string.format("box:%gx%gx%g:1x1x1:position_uv_normal_tangent", crate_half * 2.0,
        crate_half * 2.0, crate_half * 2.0))

    self.crate = scene:create_node("plateau_crate", self.node)
    self.crate.position = vec3(-40.0, 30.0, plateau_height + 8.0)
    self.crate:add_component("mesh", { mesh = box, material = wood })
    self.crate:add_component("collider", {})
    self.crate:add_component("rigidbody", { type = "dynamic", mass = 20.0 })

    self.ball = scene:create_node("plateau_ball", self.node)
    self.ball.position = vec3(-20.0, 50.0, plateau_height + 12.0)
    self.ball:add_component("mesh", {
        mesh = assets.mesh("sphere:16x32:position_uv_normal_tangent"),
        material = painted(vec3(0.8, 0.2, 0.15), 0.4),
    })
    -- The generated sphere has a radius of 1.
    self.ball.scale = vec3(ball_radius, ball_radius, ball_radius)
    self.ball:add_component("collider", { shape = "sphere" })
    self.ball:add_component("rigidbody", { type = "dynamic", mass = 5.0 })

    self.falling = scene:create_node("hole_crate", self.node)
    self.falling.position = vec3(hole_centre.x, hole_centre.y, plateau_height + 8.0)
    self.falling:add_component("mesh", { mesh = box, material = wood })
    self.falling:add_component("collider", {})
    self.falling:add_component("rigidbody", { type = "dynamic", mass = 20.0 })
end

function director:check_rest()
    local crate_z = self.crate.world_position.z
    if math.abs(crate_z - (plateau_height + crate_half)) > rest_tolerance then
        self:fail(string.format("the crate dropped on the plateau rests at %.2f m, not on the ground at %.0f m",
            crate_z, plateau_height))
    end
    -- The plateau is flat, so the ball may roll but stays on it.
    local ball_z = self.ball.world_position.z
    if math.abs(ball_z - (plateau_height + ball_radius)) > rest_tolerance then
        self:fail(string.format("the ball dropped on the plateau is at %.2f m, not on the ground at %.0f m", ball_z,
            plateau_height))
    end
    local falling_z = self.falling.world_position.z
    if falling_z > plateau_height - 10.0 then
        self:fail(string.format("the crate dropped over the hole is at %.2f m instead of falling through", falling_z))
    end
    log.info(string.format("terrain: the crate came to rest at %.2f m and the ball at %.2f m on the plateau; the crate "
        .. "over the hole fell to %.2f m", crate_z, ball_z, falling_z))
    -- Nothing below the hole would ever stop it.
    self.node:scene():destroy_node(self.falling)
    self.falling = nil
end

function director:on_fixed_update(dt)
    if not self.has_physics or self.terrain == nil or self.settled then
        return
    end
    self.elapsed = self.elapsed + dt
    if not self.probed and self.elapsed >= self.probe_delay then
        self.probed = true
        self:probe_surface()
        self:drop_bodies()
        self.dropped_at = self.elapsed
    elseif self.probed and self.elapsed - self.dropped_at >= self.settle_time then
        self.settled = true
        self:check_rest()
        if not self.failed then
            log.info("terrain: every check passed")
        end
    end
end

return director
