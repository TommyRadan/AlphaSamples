-- Builds the lens and film effects demo (projects/lens_effects) under its
-- node and turns the camera's effects on one at a time.
--
-- The set runs away from the camera along +X: a checkered floor, a row of
-- crates and a colonnade either side, whose edges against the sky show
-- the colours parting toward the corners and the sharpening, and, far
-- down the floor, a bright lamp that swings across the view, trailing the
-- lens flare's ghosts and halo through the image's centre, under a row of
-- small lamps.
--
-- The camera (the node named "camera") carries the lens, whose effects the
-- scene file sets: a lens flare, chromatic aberration, a vignette, film
-- grain and sharpening. The script shows them all together, then each on
-- its own, then none, in turn, a few seconds each, and a label names what
-- is on. 1 to 5 turn the lens flare, the chromatic aberration, the
-- vignette, the film grain and the sharpening off and on, holding the
-- cycle; 0 starts it again.
local director = {
    properties = {
        font = "engine:/fonts/DejaVuSans-ascii.ttf",
        stage = 2.5, -- seconds each stage of the cycle lasts
        swing = 9.0, -- seconds of one swing of the bright lamp, across and back
        time = 0.0,
    },
}

-- The camera's effects, in the order of their keys.
local effects = {
    { field = "lens_flare", name = "lens flare" },
    { field = "chromatic_aberration", name = "chromatic aberration" },
    { field = "vignette", name = "vignette" },
    { field = "film_grain", name = "film grain" },
    { field = "sharpen", name = "sharpening" },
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

-- Which effects are on at time seconds into the cycle: all of them, then
-- each on its own, then none.
local function cycle_stage(self)
    local stages = #effects + 2
    local index = math.floor(self.time / self.stage) % stages
    local on = {}
    for effect = 1, #effects do
        on[effect] = index == 0 or index == effect
    end
    return index, on
end

function director:on_start()
    local scene = self.node:scene()

    -- The floor: 1 m tiles in two tones, 30 m long and 9 m wide, its top at z = 0.
    local light_tile = painted(vec3(0.62, 0.6, 0.56), 0.6)
    local dark_tile = painted(vec3(0.16, 0.17, 0.2), 0.6)
    local tile = box_mesh(1.0, 1.0, 0.1)
    for ix = 0, 29 do
        for iy = -4, 4 do
            local paint = (ix + iy) % 2 == 0 and light_tile or dark_tile
            add(scene, self.node, "tile", vec3(ix + 0.5, iy, -0.05), tile, paint)
        end
    end

    -- The crates: a row down the middle, alternating in colour.
    local crate = box_mesh(0.6, 0.6, 0.6)
    local crate_paints = { painted(vec3(0.8, 0.22, 0.12), 0.35), painted(vec3(0.15, 0.5, 0.3), 0.4) }
    for index = 0, 4 do
        local x = 3.0 + 3.5 * index
        local y = (index % 2 == 0) and -0.8 or 0.8
        add(scene, self.node, "crate", vec3(x, y, 0.3), crate, crate_paints[index % 2 + 1])
    end

    -- The colonnade: a pillar either side every 2.5 m, light against the sky.
    local pillar = box_mesh(0.35, 0.35, 3.2)
    local pillar_paint = painted(vec3(0.85, 0.82, 0.75), 0.5)
    for index = 0, 10 do
        local x = 2.0 + 2.5 * index
        add(scene, self.node, "pillar", vec3(x, -3.6, 1.6), pillar, pillar_paint)
        add(scene, self.node, "pillar", vec3(x, 3.6, 1.6), pillar, pillar_paint)
    end

    -- The small lamps: a row high across the far end.
    local lamp_paint = glowing(vec3(1.0, 0.8, 0.55), 30.0)
    for index = 0, 12 do
        add(scene, self.node, "lamp", vec3(29.0, -6.0 + 1.0 * index, 4.5), sphere_mesh, lamp_paint,
            vec3(0.08, 0.08, 0.08))
    end

    -- The bright lamp, which on_update swings across the view.
    self.beacon = add(scene, self.node, "beacon", vec3(24.0, 0.0, 3.0), sphere_mesh,
        glowing(vec3(1.0, 0.9, 0.75), 120.0), vec3(0.35, 0.35, 0.35))

    -- The scene file's values of the camera's effects, which "on" restores.
    self.camera = self.node:find("camera"):camera()
    self.strength = {}
    for index, effect in ipairs(effects) do
        self.strength[index] = self.camera[effect.field]
        input.bind_action("lens_effects_toggle_" .. index, { "key:num_" .. index })
    end
    input.bind_action("lens_effects_cycle", { "key:num_0" })
    self.held = nil
    self.reached = {}

    self.status = scene:create_node("status", self.node):add_label({
        font = assets.font(self.font),
        font_size = 20,
        anchor = "top_left",
        pivot = "top_left",
        position = vec2(20, 20),
        color = vec4(1, 1, 1, 1),
    })
    log.info("lens effects: cycling through the camera's effects; 1 to 5 turn each off and on, 0 cycles again")
end

function director:on_update(dt)
    self.time = self.time + dt

    -- A key takes the effects out of the cycle, starting from what is on.
    for index = 1, #effects do
        if input.was_action_pressed("lens_effects_toggle_" .. index) then
            if not self.held then
                local _, on = cycle_stage(self)
                self.held = on
            end
            self.held[index] = not self.held[index]
        end
    end
    if input.was_action_pressed("lens_effects_cycle") then
        self.held = nil
        self.time = 0.0
    end

    local stage, on = cycle_stage(self)
    if self.held then
        on = self.held
    elseif not self.reached[stage] then
        self.reached[stage] = true
        local names = {}
        for index, effect in ipairs(effects) do
            if on[index] then
                names[#names + 1] = effect.name
            end
        end
        log.info("lens effects: " .. (#names > 0 and table.concat(names, ", ") or "none"))
    end

    local shown = {}
    for index, effect in ipairs(effects) do
        self.camera[effect.field] = on[index] and self.strength[index] or 0.0
        shown[#shown + 1] = string.format("%d %s: %s", index, effect.name, on[index] and "on" or "off")
    end
    self.status.text = table.concat(shown, "    ") .. (self.held and "    (0 cycles again)" or "")

    -- The bright lamp swings across the far end, high to one side, low
    -- through the middle, high to the other side and back.
    local angle = 2.0 * math.pi * self.time / self.swing
    self.beacon.position = vec3(24.0, 7.0 * math.sin(angle), 3.6 - 1.4 * math.cos(2.0 * angle))
end

return director
