-- The morph targets demo (projects/morph_targets): the Khronos glTF sample
-- models that test morph targets (blend shapes), each spawned under a node of
-- its own in a row across the camera's view. From left to right:
-- AnimatedMorphCube, which its own clip morphs between its "thin" and
-- "angle" targets; MorphPrimitivesTest at the default weight its file gives
-- (0.5, which raises the middle of both of its primitives); and a second
-- MorphPrimitivesTest whose weight this script swings between 0 and 1. The
-- models and their licences are under content/models/morph/.
local morph_targets = {
    properties = {
        rate = 1.5, -- radians per second of the scripted weight's swing
        time = 0.0, -- seconds the scripted weight has swung for
    },
}

local cube_model = "models/morph/AnimatedMorphCube.gltf"
local primitives_model = "models/morph/MorphPrimitivesTest.gltf"

-- A node named name under parent at position, scaled by scale, that spawns model.
local function spawn(parent, name, model, position, scale, on_spawned)
    local holder = parent:scene():create_node(name, parent)
    holder.position = position
    holder.scale = vec3(scale, scale, scale)
    holder:add_model(assets.model(model), on_spawned)
    return holder
end

function morph_targets:on_start()
    local scene = self.node:scene()
    self.node:add_component("light", { kind = "ambient", color = vec3(1, 1, 1), intensity = 0.3 })
    local sun = scene:create_node("sun", self.node)
    sun:look_at(sun.world_position + vec3.normalize(vec3(0.4, 0.5, -0.75)))
    sun:add_component("light", { kind = "directional", color = vec3(1, 0.97, 0.92), intensity = 2.5, cast_shadow = true })

    local ground_paint = materials.create("standard")
    ground_paint:set("base_color", vec3(110 / 255, 112 / 255, 118 / 255))
    ground_paint:set("metalness", 0)
    ground_paint:set("roughness", 0.95)
    local ground = scene:create_node("ground", self.node)
    ground:add_component("mesh", {
        mesh = assets.mesh("plane:12x12:1x1:position_uv_normal_tangent"),
        material = ground_paint,
    })

    -- The cube is two units across, centred on its node; the grids are one
    -- unit square, flat on their node, rising where their targets lift them.
    spawn(self.node, "animated_cube", cube_model, vec3(0, 1.8, 0.5), 0.5)
    spawn(self.node, "default_weights", primitives_model, vec3(0, 0, 0.01), 1.4)
    self.scripted = spawn(self.node, "scripted_weights", primitives_model, vec3(0, -1.8, 0.01), 1.4)
end

function morph_targets:on_update(dt)
    self.time = self.time + dt
    local weight = 0.5 + 0.5 * math.sin(self.time * self.rate)
    -- The grid's two primitives are the children of its "mesh" node, each
    -- with one target.
    for _, name in ipairs({ "mesh/primitive0", "mesh/primitive1" }) do
        local part = self.scripted:find(name)
        local mesh = part and part:get_component("mesh")
        if mesh and mesh:morph_target_count() > 0 then
            mesh:set_morph_weight(1, weight)
        end
    end
end

return morph_targets
