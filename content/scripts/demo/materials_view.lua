-- Shows one of the Khronos sample models of the standard material's shading
-- models, staged by the glTF viewer (scripts/demo/gltf_viewer.lua) under the
-- procedural sky (scripts/demo/sky.lua, on the same node) at a fixed camera.
-- The view is the "view" property, or else the ALPHAENGINE_MATERIALS_VIEW
-- environment variable, or else the first below. The materials project
-- (projects/materials) runs it on its root, and
-- scripts/check_materials_capture.sh captures every view. The project
-- sets the temporal AA's history weight to 0 (post.taa_feedback), so a
-- view's frames do not depend on the frame its model spawns on, which its
-- background load decides, and its capture repeats run to run.
local materials_view = {
    properties = {
        view = "",
    },
}

-- Each view's model, by name, in the order the check captures them, and
-- the camera's distance from it in the radii of its box (gltf_viewer.lua),
-- close enough that the model fills the frame.
local views = {
    { name = "specular", model = "models/khronos/SpecularTest/SpecularTest.gltf", distance = 1.4 },
    { name = "ior", model = "models/khronos/IORTestGrid/IORTestGrid.gltf", distance = 1.4 },
    { name = "clearcoat", model = "models/khronos/ClearCoatTest/ClearCoatTest.gltf", distance = 1.4 },
    { name = "clearcoat_car_paint", model = "models/khronos/ClearCoatCarPaint/ClearCoatCarPaint.gltf", distance = 1.6 },
    { name = "sheen_chair", model = "models/khronos/SheenChair/SheenChair.gltf", distance = 1.6 },
    {
        name = "anisotropy_barn_lamp",
        model = "models/khronos/AnisotropyBarnLamp/AnisotropyBarnLamp.gltf",
        distance = 1.6,
    },
    {
        name = "anisotropy_rotation",
        model = "models/khronos/AnisotropyRotationTest/AnisotropyRotationTest.gltf",
        distance = 1.0,
    },
}

function materials_view:on_start()
    local name = self.view ~= "" and self.view or engine.environment("ALPHAENGINE_MATERIALS_VIEW") or views[1].name
    for _, view in ipairs(views) do
        if view.name == name then
            log.info("materials: view '" .. view.name .. "', " .. view.model)
            self.node:add_script("scripts/demo/gltf_viewer.lua", { model = view.model, distance = view.distance })
            return
        end
    end
    local names = {}
    for _, view in ipairs(views) do
        names[#names + 1] = view.name
    end
    log.error("materials: no view '" .. name .. "'; the views are " .. table.concat(names, ", "))
end

return materials_view
