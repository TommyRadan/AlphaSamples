-- The sun's shadow from a step away to the horizon: builds an avenue of
-- pillars that runs from the camera's feet out to some 400 metres, a
-- railing of thin bars beside the camera and a crate that turns between
-- the nearest pillars, under a low sun that casts. With the virtual shadow
-- map (projects/virtual_shadows turns it on: shadows.virtual_shadow_maps)
-- every receiver reads the clipmap level whose texels keep about the same
-- size on screen, so the railing's shadow stays sharp at the camera's feet
-- and the far pillars still cast, with no cascade seam between them; the
-- turning crate renders only the pages under it again, the rest keep their
-- depth from frame to frame. Two spot lamps and a point light over the
-- avenue cast through the same pool, each face at the mip its receivers'
-- distance from the camera reads.
local sunlit_avenue = {
    properties = {
        pillars = 48, -- pillar pairs along the avenue
        spacing = 8.0, -- metres between pillar pairs
    },
}

local ground_height = -1.5

local function paint(r, g, b, roughness)
    local material = materials.create("standard")
    material:set("base_color", vec3(r / 255, g / 255, b / 255))
    material:set("roughness", roughness)
    material:set("metalness", 0)
    return material
end

function sunlit_avenue:on_start()
    local scene = self.node:scene()
    local root = self.node
    local ground_paint = paint(170, 170, 165, 0.8)
    local stone_paint = paint(210, 200, 185, 0.6)
    local metal_paint = paint(90, 95, 105, 0.4)
    local crate_paint = paint(150, 110, 80, 0.7)

    local length = self.pillars * self.spacing + 40
    local ground = scene:create_node("ground", root)
    ground.position = vec3(length / 2 - 20, 0, ground_height)
    ground:add_component("mesh", {
        mesh = assets.mesh("plane:" .. string.format("%g", length) .. "x" .. string.format("%g", length)
            .. ":1x1:position_uv_normal_tangent"),
        material = ground_paint,
    })

    -- Two rows of pillars down the avenue, along +X.
    local pillar_mesh = assets.mesh("box:0.8x0.8x6:1x1x1:position_uv_normal_tangent")
    for i = 0, self.pillars - 1 do
        for _, side in ipairs({ -1, 1 }) do
            local pillar = scene:create_node("", root)
            pillar.position = vec3(4 + i * self.spacing, side * 5, ground_height + 3)
            pillar:add_component("mesh", { mesh = pillar_mesh, material = stone_paint })
        end
    end

    -- A railing of thin bars a step from the camera, whose shadow needs the finest texels.
    local bar_mesh = assets.mesh("box:0.03x0.03x1:1x1x1:position_uv_normal_tangent")
    local rail_mesh = assets.mesh("box:6x0.05x0.05:1x1x1:position_uv_normal_tangent")
    for i = 0, 24 do
        local bar = scene:create_node("", root)
        bar.position = vec3(0.5 + i * 0.25, 1.6, ground_height + 0.5)
        bar:add_component("mesh", { mesh = bar_mesh, material = metal_paint })
    end
    local rail = scene:create_node("", root)
    rail.position = vec3(3.5, 1.6, ground_height + 1.0)
    rail:add_component("mesh", { mesh = rail_mesh, material = metal_paint })

    -- The crate that turns: the one caster that changes.
    self.crate = scene:create_node("crate", root)
    self.crate.position = vec3(8, -1.5, ground_height + 1.2)
    self.crate:add_component("mesh", {
        mesh = assets.mesh("box:1.6x1.6x1.6:1x1x1:position_uv_normal_tangent"),
        material = crate_paint,
    })

    local sun = scene:create_node("sun", root)
    sun:add_component("light", { kind = "directional", color = vec3(1, 0.96, 0.88), intensity = 3, cast_shadow = true })
    sun:look_at(sun.position + vec3(-0.45, 0.55, -0.55))
    scene:create_node("ambient", root):add_component("light", { kind = "ambient", intensity = 0.12 })

    -- Street lamps over the first pillars: spot lights shining down and a
    -- point light in the middle of the avenue, each a local light whose
    -- shadow takes faces of the same pool as the sun's.
    for i, x in ipairs({ 6, 22 }) do
        local lamp = scene:create_node("", root)
        lamp.position = vec3(x, -2.5, ground_height + 5)
        lamp:add_component("light", {
            kind = "spot",
            color = i == 1 and vec3(1.0, 0.75, 0.45) or vec3(0.55, 0.75, 1.0),
            intensity = 120.0,
            range = 18.0,
            outer_angle = 0.7,
            inner_angle = 0.5,
            cast_shadow = true,
        })
        lamp:look_at(lamp.position + vec3(0.2, 0.3, -1.0))
    end
    local bulb = scene:create_node("bulb", root)
    bulb.position = vec3(14, 0, ground_height + 1.5)
    bulb:add_component("light", { kind = "point", color = vec3(1.0, 0.5, 0.3), intensity = 20.0, range = 10.0, cast_shadow = true })

    self.time = 0
end

function sunlit_avenue:on_update(dt)
    self.time = self.time + dt
    self.crate.euler = vec3(0, 0, self.time * 0.6)
end

return sunlit_avenue
