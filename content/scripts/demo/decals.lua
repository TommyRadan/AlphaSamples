-- Projected box decals: builds a yard under its node and decorates it with
-- decals (the decals demo, projects/decals, runs it). Each decal projects
-- along its node's forward (+X) onto whatever lies in its box, writing the
-- albedo, the normal and the roughness and metalness the surface is then
-- lit with:
--
--  * arrows on the ground and on a wall, which show the image's right and up;
--  * a dent, a normal map alone, pressed into the wall, lit from the side;
--  * a riveted metal plate (albedo and surface maps) riding one face of a
--    turning crate: a decal parented to a moving node moves with it;
--  * a box that slides back and forth through a decal standing still on the
--    ground, taking the decal on its top while it is inside the decal's box;
--  * a hundred paint splats stacked on one spot of the ground, each turned
--    and tinted differently, blending in their sort order: the budget case
--    the light clusters bin.
local decals_demo = {
    properties = {
        stacked = 100,
    },
}

local ground_height = 0.0
local splat = "textures/decals/splat.png"
local arrow = "textures/decals/arrow.png"
local dent = "textures/decals/dent_normal.png"
local plate = "textures/decals/plate_surface.png"

local down = vec3(0, 0, -1)

local function paint(r, g, b, roughness, metalness)
    local material = materials.create("standard")
    material:set("base_color", vec3(r / 255, g / 255, b / 255))
    material:set("roughness", roughness)
    material:set("metalness", metalness)
    return material
end

-- A decal node under parent at position, projecting along direction with the
-- image's up toward up, holding a decal of the given fields.
local function place(scene, parent, position, direction, up, fields)
    local holder = scene:create_node("", parent)
    holder.position = position
    holder.rotation = quat.look_at(direction, up)
    holder:add_component("decal", fields)
    return holder
end

function decals_demo:on_start()
    local scene = self.node:scene()
    local root = self.node

    local ground = scene:create_node("ground", root)
    ground.position = vec3(6, 0, ground_height)
    ground:add_component("mesh", {
        mesh = assets.mesh("plane:24x24:1x1:position_uv_normal_tangent"),
        material = paint(95, 98, 102, 0.7, 0),
    })

    local wall = scene:create_node("wall", root)
    wall.position = vec3(12, 0, 2)
    wall:add_component("mesh", {
        mesh = assets.mesh("box:0.5x12x4:1x1x1:position_uv_normal_tangent"),
        material = paint(190, 180, 165, 0.8, 0),
    })

    local sun = scene:create_node("sun", root)
    sun.position = vec3(0, -6, 10)
    sun:look_at(vec3(6, 2, 0))
    sun:add_component("light", { kind = "directional", intensity = 3.0, cast_shadow = true })
    scene:create_node("ambient", root):add_component("light", { kind = "ambient", intensity = 0.25 })
    -- A grazing point light beside the wall, so the dent's normals show.
    local lamp = scene:create_node("lamp", root)
    lamp.position = vec3(10.5, -4.5, 2)
    lamp:add_component("light", { kind = "point", color = vec3(1, 0.85, 0.6), intensity = 40, range = 12 })

    -- Arrows on the ground and on the wall: the image's up runs toward up.
    place(scene, root, vec3(3, -3, 0.25), down, vec3(1, 0, 0), {
        size = vec3(1, 1.5, 1.5), albedo_map = arrow, color = vec4(0.1, 0.35, 0.9, 1), roughness = 0.4,
    })
    place(scene, root, vec3(11.5, 3.5, 2.5), vec3(1, 0, 0), vec3(0, 0, 1), {
        size = vec3(0.6, 1.5, 1.5), albedo_map = arrow, color = vec4(0.9, 0.9, 0.2, 1),
    })
    -- A dent in the wall: a normal map alone, writing no albedo.
    place(scene, root, vec3(11.5, -2.5, 2), vec3(1, 0, 0), vec3(0, 0, 1), {
        size = vec3(0.6, 2, 2), normal_map = dent, albedo_strength = 0, surface_strength = 0,
    })

    -- A crate turning on the spot with a riveted plate on one face.
    local crate = scene:create_node("crate", root)
    crate.position = vec3(5, 3, 0.75)
    crate:add_component("mesh", {
        mesh = assets.mesh("box:1.5x1.5x1.5:1x1x1:position_uv_normal_tangent"),
        material = paint(120, 85, 55, 0.75, 0),
    })
    place(scene, crate, vec3(-0.75, 0, 0), vec3(1, 0, 0), vec3(0, 0, 1), {
        size = vec3(0.3, 1.2, 1.2), normal_map = dent, surface_map = plate, color = vec4(0.75, 0.75, 0.8, 1),
        roughness = 1, metalness = 1, normal_strength = 0.6,
    })
    self.crate = crate

    -- A slab sliding through a decal that stands still above the ground.
    local slab = scene:create_node("slab", root)
    slab:add_component("mesh", {
        mesh = assets.mesh("box:1.2x1.2x0.6:1x1x1:position_uv_normal_tangent"),
        material = paint(90, 140, 95, 0.6, 0),
    })
    self.slab = slab
    place(scene, root, vec3(8, -4, 0.5), down, vec3(0, 1, 0), {
        size = vec3(1.2, 1.6, 1.6), albedo_map = splat, color = vec4(0.85, 0.15, 0.1, 1), roughness = 0.3,
    })

    -- The stack: splats on one spot, each turned and tinted, the later ones
    -- over the earlier ones (sort order), with a short distance fade.
    local centre = vec3(4, 0, 0.25)
    for i = 0, self.stacked - 1 do
        local turn = i * 2.39996
        local reach = 0.15 + 0.6 * ((i * 37) % 100) / 100
        local hue = (i * 0.137) % 1.0
        local offset = vec3(math.cos(turn) * reach, math.sin(turn) * reach, 0)
        place(scene, root, centre + offset, down, vec3(math.cos(turn * 3), math.sin(turn * 3), 0), {
            size = vec3(1, 1.2 + (i % 5) * 0.2, 1.2 + (i % 5) * 0.2),
            albedo_map = splat,
            color = vec4(0.5 + 0.5 * math.sin(hue * 6.28), 0.5 + 0.5 * math.sin(hue * 6.28 + 2.1),
                0.5 + 0.5 * math.sin(hue * 6.28 + 4.2), 0.9),
            roughness = 0.35,
            sort_order = i,
            fade_distance_start = 40,
            fade_distance_end = 60,
        })
    end

    self.time = 0
    self:move()
end

function decals_demo:move()
    self.crate.euler = vec3(0, 0, self.time * 0.6)
    self.slab.position = vec3(8 + math.sin(self.time * 0.8) * 2.5, -4, 0.3)
end

function decals_demo:on_update(dt)
    self.time = self.time + dt
    self:move()
end

return decals_demo
