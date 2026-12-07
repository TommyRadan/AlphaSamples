-- Builds the water demo (projects/water) under its node and runs it:
--
-- - an ocean to the horizon at z = 0, moved by three Gerstner waves, with
--   crates and a raft riding them;
-- - an island standing out of it with a lake in a basin on top, still
--   water 1.6 m deep over a stone floor, a beach sloping out of it along
--   one side, where foam shows on the shallows; in it, crates of different
--   weights float at the depth their weight calls for and an iron block
--   sinks to the floor. Every few seconds a crate is dropped into the lake
--   and one into the ocean, and both float back up.
--
-- A box floats level only when it is broad enough for its height, or light
-- or heavy enough: a cube rolls onto an edge between about a fifth and four
-- fifths of the water's density, as a real one does. The crates here are
-- half again as broad as they are tall, broad enough to float level at any
-- weight, so each one's depth is checked, and its tilt in the lake.
--
-- What floats does so at the right depth or it is an error, so a smoke run
-- fails: a crate in the lake resting deeper or shallower than its weight
-- calls for, the iron block not on the floor, a crate on the ocean sunk
-- under the waves or lifted off them. A check runs once the bodies have had
-- the time it needs; a run that ends before then fails nothing.
--
-- On an engine built without physics, which binds no physics table and has
-- no buoyancy component, the scene is built all the same and nothing floats.
local water_demo = {
    properties = {
        period = 10.0, -- seconds of game time between drops
        drop_height = 2.5, -- metres above the water a dropped crate falls from
        settle_time = 8.0, -- seconds a dropped crate has to come to rest before it is checked
    },
}

-- The lake's still surface and floor, and the island's rim around it.
local lake_center = vec3(-4.0, 0.0, 2.2)
local lake_size = vec2(8.0, 10.0)
local lake_floor = 0.6
local rim_top = 2.6

-- Kilograms per cubic metre of fresh water, which the lake and the ocean hold.
local water_density = 1000.0

-- The size of the crates.
local crate_size = vec3(1.2, 1.2, 0.8)

-- Where the crates dropped every few seconds fall from, over the water, and the one in the lake's size and mass.
local lake_drop_from = vec3(-6.5, -0.6, 0.0)
local ocean_drop_from = vec3(8.0, 6.0, 0.0)
local lake_drop_size = vec3(1.0, 1.0, 0.6)
local lake_drop_mass = 250.0

-- How far, in metres, a crate in the lake may rest from the depth its weight calls for, and how far, in
-- degrees, it may lean.
local lake_tolerance = 0.05
local lake_tilt = 5.0
-- How far, in metres, a crate on the ocean may be from the depth its weight calls for, at worst and on
-- average, as the waves move it.
local ocean_tolerance = 0.5
local ocean_mean_tolerance = 0.15
-- Seconds of game time the ocean's crates are watched for before their average is checked.
local ocean_window = 4.0

local function painted(color, roughness, metalness)
    local paint = materials.create("standard")
    paint:set("base_color", color)
    paint:set("roughness", roughness)
    paint:set("metalness", metalness or 0.0)
    return paint
end

local function box_mesh(x, y, z)
    return assets.mesh(string.format("box:%gx%gx%g:1x1x1:position_uv_normal_tangent", x, y, z))
end

-- How far under the surface the bottom of a level box of @p size and @p mass rests: the depth of the
-- water its weight fills over its footprint.
local function draft(size, mass)
    return mass / (water_density * size.x * size.y)
end

function water_demo:on_start()
    self.has_physics = physics ~= nil
    if not self.has_physics then
        log.info("water: the engine has no physics; the scene is built but nothing floats")
    end
    local scene = self.node:scene()

    self.ocean = scene:create_node("ocean", self.node)
    self.ocean:add_component("water", {
        body = "ocean",
        size = vec2(1500.0, 1500.0),
        cell_size = 0.5,
        wave0_direction = 20.0, wave0_wavelength = 18.0, wave0_amplitude = 0.35, wave0_steepness = 0.5,
        wave1_direction = -35.0, wave1_wavelength = 11.0, wave1_amplitude = 0.18, wave1_steepness = 0.4,
        wave2_direction = 70.0, wave2_wavelength = 6.0, wave2_amplitude = 0.07, wave2_steepness = 0.3,
        color = vec4(0.02, 0.09, 0.12, 0.85),
        roughness = 0.06,
        absorption = vec3(0.45, 0.09, 0.06),
        foam_width = 0.6,
        density = water_density,
    })

    self.lake = scene:create_node("lake", self.node)
    self.lake.position = lake_center
    self.lake:add_component("water", {
        body = "lake",
        size = lake_size,
        cell_size = 0.25,
        color = vec4(0.04, 0.12, 0.1, 0.6),
        roughness = 0.04,
        ripple_strength = 0.08,
        ripple_wavelength = 1.5,
        absorption = vec3(0.35, 0.12, 0.15),
        foam_width = 0.35,
        density = water_density,
    })

    -- The island: four blocks standing out of the ocean around the lake's basin, and the basin's floor.
    local stone = painted(vec3(0.42, 0.4, 0.37), 0.85)
    local sand = painted(vec3(0.76, 0.68, 0.5), 0.9)
    local half = vec2(lake_size.x * 0.5, lake_size.y * 0.5)
    local depth = 5.0 -- how far under the ocean the island reaches
    local rim = 4.0 -- how wide the rim is around the basin
    local blocks = {
        { center = vec3(lake_center.x - half.x - rim * 0.5, 0.0, (rim_top - depth) * 0.5),
          size = vec3(rim, lake_size.y + rim * 2.0, rim_top + depth) },
        { center = vec3(lake_center.x + half.x + rim * 0.5, 0.0, (rim_top - depth) * 0.5),
          size = vec3(rim, lake_size.y + rim * 2.0, rim_top + depth) },
        { center = vec3(lake_center.x, half.y + rim * 0.5, (rim_top - depth) * 0.5),
          size = vec3(lake_size.x, rim, rim_top + depth) },
        { center = vec3(lake_center.x, -half.y - rim * 0.5, (rim_top - depth) * 0.5),
          size = vec3(lake_size.x, rim, rim_top + depth) },
        { center = vec3(lake_center.x, 0.0, (lake_floor - depth) * 0.5),
          size = vec3(lake_size.x, lake_size.y, lake_floor + depth) },
    }
    for i, block in ipairs(blocks) do
        local node = scene:create_node("island_" .. i, self.node)
        node.position = block.center
        node:add_component("mesh", { mesh = box_mesh(block.size.x, block.size.y, block.size.z), material = stone })
        node:add_component("collider", {})
    end
    -- The beach: a slab rising from the basin's floor to its rim along its north side, out of the water.
    local beach = scene:create_node("beach", self.node)
    local run, rise = 4.0, rim_top - lake_floor
    local slope = math.atan(rise, run)
    beach.position = vec3(lake_center.x, half.y - run * 0.5, (lake_floor + rim_top) * 0.5 - 0.25 * math.cos(slope))
    beach.rotation = quat.from_euler(vec3(slope, 0.0, 0.0))
    beach:add_component("mesh", { mesh = box_mesh(lake_size.x, math.sqrt(run * run + rise * rise), 0.5),
                                  material = sand })
    beach:add_component("collider", {})

    -- What floats: crates whose resting depth is checked, in the lake and on the ocean.
    local wood = painted(vec3(0.62, 0.42, 0.25), 0.7)
    local pale = painted(vec3(0.8, 0.66, 0.45), 0.6)
    local iron = painted(vec3(0.3, 0.3, 0.32), 0.35, 1.0)
    self.lake_crates = {}
    self.ocean_crates = {}
    local surface = lake_center.z
    self:add_crate(self.lake_crates, "light_crate", vec3(-6.0, -3.0, 0.0), crate_size, 300.0, pale, surface)
    self:add_crate(self.lake_crates, "heavy_crate", vec3(-2.0, -3.0, 0.0), crate_size, 850.0, wood, surface)
    self:add_crate(self.lake_crates, "plank", vec3(-4.0, 0.8, 0.0), vec3(2.4, 0.6, 0.3), 180.0, pale, surface)
    -- Each rides high enough that the waves, whose heights add up to 0.6 m, do not wash over it.
    local ocean_masses = { 200.0, 350.0, 500.0 }
    for i, x in ipairs({ 10.0, 14.0, 18.0 }) do
        self:add_crate(self.ocean_crates, "ocean_crate_" .. i, vec3(x, -3.0 + i * 2.0, 0.0), crate_size,
                       ocean_masses[i], wood, nil)
    end
    self:add_crate(self.ocean_crates, "raft", vec3(12.0, -6.0, 0.0), vec3(3.0, 2.0, 0.4), 900.0, pale, nil)

    -- The iron block, dropped in the lake beside the crates; it sinks to the floor.
    self.iron = self:add_body("iron_block", vec3(-4.0, -3.0, surface + 0.5), vec3(0.6, 0.6, 0.6), 1700.0, iron)

    -- The crates dropped every few seconds.
    self.lake_drop = self:add_body("lake_drop", lake_drop_from + vec3(0.0, 0.0, surface + self.drop_height),
                                   lake_drop_size, lake_drop_mass, wood)
    self.ocean_drop = self:add_body("ocean_drop", ocean_drop_from + vec3(0.0, 0.0, self.drop_height),
                                    crate_size, 450.0, wood)
    self.lake_drop_at = 0.0

    self.time = 0.0
    self.next_drop = self.period
    self.ocean_samples = 0
    self.failed = {}
end

-- A box of @p size and @p mass at @p position, with a rigidbody, a collider and a buoyancy box of its size.
function water_demo:add_body(name, position, size, mass, material)
    local node = self.node:scene():create_node(name, self.node)
    node.position = position
    node:add_component("mesh", { mesh = box_mesh(size.x, size.y, size.z), material = material })
    node:add_component("collider", {})
    if self.has_physics then
        node:add_component("rigidbody", { type = "dynamic", mass = mass })
        node:add_component("buoyancy", { size = size })
    end
    return node
end

-- A crate floating level at the depth its weight calls for: in the lake, whose surface is at @p surface, or,
-- without one, on the ocean, over its surface where it starts. Its centre rests @c offset over the surface.
function water_demo:add_crate(list, name, position, size, mass, material, surface)
    local offset = size.z * 0.5 - draft(size, mass)
    local height = surface or self.ocean:water():height_at(position.x, position.y)
    local node = self:add_body(name, vec3(position.x, position.y, height + offset), size, mass, material)
    list[#list + 1] = { node = node, offset = offset, mass = mass, total = 0.0, worst = 0.0 }
end

-- Logs @p message as an error, once per kind of failure, so a body floating at the wrong depth fails a smoke
-- run without flooding the log.
function water_demo:fail(kind, message)
    if not self.failed[kind] then
        self.failed[kind] = true
        log.error("water: " .. message)
    end
end

function water_demo:on_fixed_update(dt)
    if not self.has_physics then
        return
    end
    self.time = self.time + dt

    -- The lake's crates start at rest at their depth and stay there.
    for _, crate in ipairs(self.lake_crates) do
        local expected = lake_center.z + crate.offset
        local z = crate.node.world_position.z
        if self.time > 0.5 and math.abs(z - expected) > lake_tolerance then
            self:fail(crate.node.name, string.format("%s rests with its centre at %.3f m, not at %.3f m, the depth "
                                                     .. "its %.0f kg calls for", crate.node.name, z, expected,
                                                     crate.mass))
        end
        if self.time > 0.5 and crate.node.up.z < math.cos(math.rad(lake_tilt)) then
            self:fail(crate.node.name .. "_tilt", crate.node.name .. " is not floating level on still water")
        end
    end

    -- The ocean's crates ride the waves at about their depth.
    if self.time > 1.0 and self.time <= 1.0 + ocean_window then
        self.ocean_samples = self.ocean_samples + 1
        for _, crate in ipairs(self.ocean_crates) do
            local position = crate.node.world_position
            local off = position.z - self.ocean:water():height_at(position.x, position.y) - crate.offset
            crate.total = crate.total + off
            crate.worst = math.max(crate.worst, math.abs(off))
            if math.abs(off) > ocean_tolerance then
                self:fail(crate.node.name, string.format("%s is %.2f m %s the depth its weight calls for on the waves",
                                                         crate.node.name, math.abs(off),
                                                         off > 0.0 and "above" or "under"))
            end
        end
        if self.time + dt > 1.0 + ocean_window then
            self:check_ocean()
        end
    end

    -- The iron block lies on the lake's floor once it has had the time to sink.
    if self.time > 6.0 and not self.iron_checked then
        self.iron_checked = true
        local expected = lake_floor + 0.3
        local z = self.iron.world_position.z
        if math.abs(z - expected) > lake_tolerance then
            self:fail("iron", string.format("the iron block is at %.2f m, not on the lake's floor at %.2f m", z,
                                            expected))
        else
            log.info(string.format("water: the iron block sank to the lake's floor, its centre at %.2f m", z))
        end
    end

    -- A crate dropped into the lake floats back up and comes to rest level at its depth.
    if self.lake_drop_at > 0.0 and self.time >= self.lake_drop_at + self.settle_time then
        self.lake_drop_at = 0.0
        local expected = lake_center.z + lake_drop_size.z * 0.5 - draft(lake_drop_size, lake_drop_mass)
        local z = self.lake_drop.world_position.z
        if math.abs(z - expected) > lake_tolerance then
            self:fail("lake_drop", string.format("the crate dropped in the lake came to rest at %.3f m, not at %.3f m",
                                                 z, expected))
        elseif self.lake_drop.up.z < math.cos(math.rad(lake_tilt)) then
            self:fail("lake_drop_tilt", "the crate dropped in the lake is not floating level")
        else
            log.info(string.format("water: the crate dropped in the lake came to rest at %.3f m", z))
        end
    end

    if self.time >= self.next_drop then
        self.next_drop = self.next_drop + self.period
        self:drop(self.lake_drop, lake_drop_from + vec3(0.0, 0.0, lake_center.z + self.drop_height))
        self:drop(self.ocean_drop, ocean_drop_from + vec3(0.0, 0.0, self.drop_height))
        self.lake_drop_at = self.time
    end
end

-- Logs how the ocean's crates rode the waves, and fails one whose average depth was off.
function water_demo:check_ocean()
    for _, crate in ipairs(self.ocean_crates) do
        local mean = crate.total / math.max(self.ocean_samples, 1)
        if math.abs(mean) > ocean_mean_tolerance then
            self:fail(crate.node.name .. "_mean", string.format("%s rode the waves %.2f m off its depth on average",
                                                               crate.node.name, mean))
        end
        log.info(string.format("water: %s rode the waves %.3f m off its depth on average, %.3f m at most",
                               crate.node.name, mean, crate.worst))
    end
end

-- Lifts @p node to @p position, still and level, to fall into the water again.
function water_demo:drop(node, position)
    node.position = position
    node.rotation = quat()
    local body = node:rigidbody()
    body.linear_velocity = vec3(0.0, 0.0, 0.0)
    body.angular_velocity = vec3(0.0, 0.0, 0.0)
end

return water_demo
