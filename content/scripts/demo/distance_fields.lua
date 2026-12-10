-- The global distance field (the distance_fields demo, projects/distance_fields,
-- runs it with graphics.distance_fields, distance_field_ao and
-- distance_field_shadows on in its settings). Builds under its node:
--
--  * an overhang on two pillars against a wall, the corners under it and a
--    crate beneath it darkened by the occlusion of cones traced through
--    the field;
--  * a row of towers down the valley, past the shadow cascades' reach,
--    shadowed by a march through the field toward the sun;
--  * snow (particles/field_snow.particles.json, whose collision takes the
--    field, collision.mode "distance_field") settling on the overhang's
--    top, and on a ledge behind the camera, which the depth the camera
--    keeps never holds, so only the field stops the snow there.
local distance_fields_demo = {}

local snow = "particles/field_snow.particles.json"

local function paint(r, g, b, roughness)
    local material = materials.create("standard")
    material:set("base_color", vec3(r, g, b))
    material:set("roughness", roughness)
    material:set("metalness", 0)
    return material
end

local function box(scene, root, name, position, size, material)
    local node = scene:create_node(name, root)
    node.position = position
    node:add_component("mesh", {
        mesh = assets.mesh(string.format("box:%gx%gx%g:1x1x1:position_uv_normal_tangent", size.x, size.y, size.z)),
        material = material,
    })
    return node
end

function distance_fields_demo:on_start()
    local scene = self.node:scene()
    local root = self.node
    local stone = paint(0.72, 0.69, 0.65, 0.8)

    box(scene, root, "ground", vec3(0, 0, -0.1), vec3(160, 160, 0.2), paint(0.62, 0.6, 0.56, 0.9))
    box(scene, root, "overhang", vec3(0, 2.0, 1.4), vec3(4.0, 2.4, 0.3), stone)
    box(scene, root, "pillar_left", vec3(-1.7, 2.9, 0.625), vec3(0.4, 0.4, 1.25), stone)
    box(scene, root, "pillar_right", vec3(1.7, 2.9, 0.625), vec3(0.4, 0.4, 1.25), stone)
    box(scene, root, "back_wall", vec3(0, 3.6, 1.6), vec3(6.0, 0.3, 3.2), paint(0.55, 0.6, 0.7, 0.8))
    box(scene, root, "crate", vec3(-0.6, 1.6, 0.35), vec3(0.7, 0.7, 0.7), paint(0.8, 0.55, 0.3, 0.7))
    box(scene, root, "hidden_ledge", vec3(0, -9.0, 1.2), vec3(3.0, 3.0, 0.3), stone)
    for k = 0, 5 do
        box(scene, root, "tower", vec3(-24 + k * 10, 48 + (k % 2) * 6, 4.0), vec3(2.5, 2.5, 8.0), stone)
    end

    local onto_overhang = scene:create_node("snow_on_overhang", root)
    onto_overhang.position = vec3(0, 2.0, 3.6)
    onto_overhang:add_component("particles", { effect = snow, seed = 1 })
    local onto_ledge = scene:create_node("snow_on_hidden_ledge", root)
    onto_ledge.position = vec3(0, -9.0, 3.6)
    onto_ledge:add_component("particles", { effect = snow, seed = 2 })

    local sun = scene:create_node("sun", root)
    sun.position = vec3(-12, -20, 30)
    sun:look_at(vec3(0, 0, 0))
    sun:add_component("light", { kind = "directional", color = vec3(1.0, 0.96, 0.88), intensity = 3.0, cast_shadow = true })
end

return distance_fields_demo
