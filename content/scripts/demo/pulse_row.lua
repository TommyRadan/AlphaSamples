-- Stands a row of spheres along the parent's Y axis, as children of its
-- node, each drawn with an instance of a material graph's template of its
-- own, which the script makes from the graph's path
-- (materials.from_graph, registering the template unless the scene did):
-- each takes a colour of the row's and beats at a speed of its own. The
-- material graphs demo (projects/material_graphs) runs it on the "pulse"
-- graph beside the graph materials its scene file names.
local pulse_row = {
    properties = {
        graph = "shaders/graphs/pulse.matgraph.json", -- the graph's path, or its GUID
        count = 4, -- spheres in the row
        spacing = 1.4, -- metres between sphere centres
        radius = 0.45, -- metres
    },
}

local colors = {
    { base = vec3(0.10, 0.25, 0.55), glow = vec3(0.4, 1.2, 3.0) },
    { base = vec3(0.45, 0.10, 0.45), glow = vec3(2.4, 0.5, 2.6) },
    { base = vec3(0.10, 0.40, 0.20), glow = vec3(0.6, 2.8, 0.8) },
    { base = vec3(0.55, 0.40, 0.08), glow = vec3(3.0, 2.2, 0.4) },
}

function pulse_row:on_start()
    local scene = self.node:scene()
    local shape = assets.mesh("sphere:32x64:position_uv_normal_tangent")
    for index = 0, self.count - 1 do
        local material = materials.from_graph(self.graph)
        local color = colors[index % #colors + 1]
        material:set("base", color.base)
        material:set("glow", color.glow)
        material:set("speed", 1.5 + index * 0.75)
        local sphere = scene:create_node("", self.node)
        sphere.position = vec3(0, self.spacing * (index - (self.count - 1) * 0.5), self.radius)
        sphere.scale = vec3(self.radius, self.radius, self.radius)
        sphere:add_component("mesh", { mesh = shape, material = material })
    end
end

return pulse_row
