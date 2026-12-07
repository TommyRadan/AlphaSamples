-- Builds the depth of field demo (projects/depth_of_field) under its node
-- and pulls the camera's focus back and forth through it.
--
-- The set runs away from the camera along +X: a checkered floor, a crate
-- on a plinth close to the lens (the near subject), a colonnade of pillars
-- either side of it, a sphere on a pedestal far down the floor (the far
-- subject) and, beyond it, a string of small bright lamps whose blur shows
-- the shape of the camera's aperture, its bokeh.
--
-- The camera (the node named "camera") carries the lens: a long lens at
-- a wide aperture, so its depth of field is shallow. The script holds the
-- focus on the near subject, pulls it to the far subject, holds it there
-- and pulls it back, in turn. A pull eases through the reciprocal of the
-- distance, as a focus ring turns, so the plane of focus sweeps the near
-- ground slowly and the far ground quickly. While the focus is on the near
-- subject, the far subject and the lamps behind it are blurred; while it is
-- on the far subject, the near crate and the nearest pillars are blurred,
-- spilling past their edges over what lies behind them. F turns the depth
-- of field off and on, to compare.
local focus_pull = {
    properties = {
        near_focus = 1.9, -- metres: the crate on the plinth
        far_focus = 13.0, -- metres: the sphere on the pedestal
        hold = 2.5, -- seconds the focus rests on a subject
        pull = 1.5, -- seconds a pull takes
        time = 0.0,
    },
}

local function painted(color, roughness, metalness)
    local paint = materials.create("standard")
    paint:set("base_color", color)
    paint:set("roughness", roughness)
    paint:set("metalness", metalness or 0.0)
    return paint
end

local function glowing(color, intensity)
    local paint = painted(vec3(0.0, 0.0, 0.0), 0.5)
    paint:set("emissive", color)
    paint:set("emissive_intensity", intensity)
    return paint
end

local function box_mesh(x, y, z)
    return assets.mesh(string.format("box:%gx%gx%g:1x1x1:position_uv_normal_tangent", x, y, z))
end

local sphere_mesh = "sphere:18x36:position_uv_normal_tangent"

local function add(scene, parent, name, position, mesh, paint, scale)
    local node = scene:create_node(name, parent)
    node.position = position
    if scale then
        node.scale = scale
    end
    node:add_component("mesh", { mesh = type(mesh) == "string" and assets.mesh(mesh) or mesh, material = paint })
    return node
end

-- 0 to 1 and back to 0 over one cycle of hold, pull, hold, pull.
local function focus_blend(self)
    local cycle = 2.0 * (self.hold + self.pull)
    local t = self.time % cycle
    local function ease(x)
        return x * x * (3.0 - 2.0 * x)
    end
    if t < self.hold then
        return 0.0
    end
    t = t - self.hold
    if t < self.pull then
        return ease(t / self.pull)
    end
    t = t - self.pull
    if t < self.hold then
        return 1.0
    end
    return 1.0 - ease((t - self.hold) / self.pull)
end

function focus_pull:on_start()
    local scene = self.node:scene()

    -- The floor: 1 m tiles in two tones, 30 m long and 7 m wide, its top at z = 0.
    local light_tile = painted(vec3(0.62, 0.6, 0.56), 0.6)
    local dark_tile = painted(vec3(0.16, 0.17, 0.2), 0.6)
    local tile = box_mesh(1.0, 1.0, 0.1)
    for ix = 0, 29 do
        for iy = -3, 3 do
            local paint = (ix + iy) % 2 == 0 and light_tile or dark_tile
            add(scene, self.node, "tile", vec3(ix + 0.5, iy, -0.05), tile, paint)
        end
    end

    -- The near subject: a crate on a plinth, left of centre.
    add(scene, self.node, "plinth", vec3(0.95, -0.3, 0.3), box_mesh(0.4, 0.4, 0.6), painted(vec3(0.8, 0.8, 0.78), 0.4))
    add(scene, self.node, "crate", vec3(0.95, -0.3, 0.775), box_mesh(0.35, 0.35, 0.35),
        painted(vec3(0.8, 0.22, 0.12), 0.35))

    -- The colonnade: a pillar either side every 2 m, alternating in colour.
    local pillar = box_mesh(0.35, 0.35, 2.6)
    local pillar_paints = { painted(vec3(0.85, 0.82, 0.75), 0.5), painted(vec3(0.2, 0.45, 0.7), 0.4) }
    for index = 0, 12 do
        local x = 2.5 + 2.0 * index
        local paint = pillar_paints[index % 2 + 1]
        add(scene, self.node, "pillar", vec3(x, -2.4, 1.3), pillar, paint)
        add(scene, self.node, "pillar", vec3(x + 1.0, 2.4, 1.3), pillar, paint)
    end

    -- The far subject: a gold sphere on a pedestal, right of centre.
    add(scene, self.node, "pedestal", vec3(12.0, 0.6, 0.45), box_mesh(0.7, 0.7, 0.9), painted(vec3(0.8, 0.8, 0.78), 0.4))
    add(scene, self.node, "sphere", vec3(12.0, 0.6, 1.35), sphere_mesh, painted(vec3(1.0, 0.78, 0.35), 0.25, 1.0),
        vec3(0.45, 0.45, 0.45))

    -- The lamps: small, bright and far, so their blur is the aperture's shape.
    local lamp_paints = { glowing(vec3(1.0, 0.75, 0.4), 40.0), glowing(vec3(0.5, 0.8, 1.0), 40.0) }
    for index = 0, 15 do
        local y = -3.0 + 0.4 * index
        local z = 1.6 + 0.35 * math.sin(index * 0.9)
        add(scene, self.node, "lamp", vec3(26.0, y, z), sphere_mesh, lamp_paints[index % 2 + 1],
            vec3(0.07, 0.07, 0.07))
    end

    self.camera = self.node:find("camera"):camera()
    input.bind_action("toggle_depth_of_field", { "key:f" })
    log.info(string.format("depth of field: focus pulls between %.1f m and %.1f m; F turns it off and on",
        self.near_focus, self.far_focus))
end

function focus_pull:on_update(dt)
    if input.was_action_pressed("toggle_depth_of_field") then
        self.camera.depth_of_field = not self.camera.depth_of_field
    end
    self.time = self.time + dt
    -- Through the reciprocal of the distance, as a focus ring turns.
    local blend = focus_blend(self)
    local reciprocal = (1.0 - blend) / self.near_focus + blend / self.far_focus
    self.camera.focus_distance = 1.0 / reciprocal
end

return focus_pull
