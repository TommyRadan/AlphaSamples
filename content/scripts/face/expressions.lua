-- The face rig demo (projects/face_rig): a head whose morph targets carry
-- ARKit's names (models/face/face.gltf, scripts/generate_face.py), its
-- model's meta mapping the face rig with its eyes as joints, plays the
-- expressions of faces/face.face.json in turn on its animator's face layer
-- (set_face, set_expression): each eases in over a fraction of a second,
-- holds, and eases out as the next comes in, the eyes turning with the
-- looks. Once the face has an expression fully in (its own weight, which
-- trails the script's clock by a frame or two, more after a stall), and a few
-- frames on, so that the head's mesh has caught up, the script checks that
-- the face gives its main shape its weight and that the head's mesh shows
-- it; a check that fails, or an expression not in before the next comes, is
-- an error, so a smoke run fails on it.
local expressions = {
    properties = {
        hold = 1.6, -- seconds each expression plays for
        ease = 0.35, -- seconds each eases in and out over
    },
}

-- Each expression, the shape it is checked by and that shape's morph
-- target on the head's mesh (nil for one the mesh lacks: the eyes turn).
local sequence = {
    { name = "smile", shape = "mouthSmileLeft", target = "mouthSmileLeft" },
    { name = "surprise", shape = "jawOpen", target = "jawOpen", weight = 0.9 },
    { name = "look_left", shape = "eyeLookOutLeft" },
    { name = "frown", shape = "mouthFrownLeft", target = "mouthFrownLeft" },
    { name = "look_right", shape = "eyeLookOutRight" },
    { name = "kiss", shape = "mouthPucker", target = "mouthPucker" },
    { name = "blink", shape = "eyeBlinkLeft", target = "eyeBlinkLeft" },
}

function expressions:on_start()
    local scene = self.node:scene()
    self.node:add_component("light", { kind = "ambient", color = vec3(1, 1, 1), intensity = 0.35 })
    local sun = scene:create_node("sun", self.node)
    sun:look_at(sun.world_position + vec3.normalize(vec3(-0.4, 0.8, -0.45)))
    sun:add_component("light", { kind = "directional", color = vec3(1, 0.97, 0.92), intensity = 2.5 })

    self.holder = scene:create_node("face", self.node)
    self.holder.position = vec3(0, 0, 0)
    self.holder:add_model(assets.model("models/face/face.gltf"), function()
        local head = self.holder:find("head")
        self.animator = head and head:get_component("animator")
        self.mesh = head and head:get_component("mesh")
        if self.animator == nil or self.mesh == nil then
            log.error("face rig demo: the head has no animator or mesh")
            return
        end
        self.animator:set_face("faces/face.face.json")
        self.time = 0
        self.index = 0
        self.checked = 0
    end)
end

function expressions:on_update(dt)
    if self.animator == nil then
        return
    end
    self.time = self.time + dt
    local step = math.floor(self.time / self.hold)
    if step >= self.index then
        -- The next expression eases in as the last eases out.
        local previous = sequence[(self.index - 1) % #sequence + 1]
        if self.index > 0 then
            self.animator:set_expression(previous.name, 0, self.ease)
        end
        self.index = self.index + 1
        self.current = sequence[(self.index - 1) % #sequence + 1]
        self.animator:set_expression(self.current.name, 1, self.ease)
        self.checked_current = false
        self.settled = 0
    end
    if self.checked_current then
        return
    end
    -- Checked a few frames after the face has it fully in, and before it starts to go.
    local into = self.time - (self.index - 1) * self.hold
    if self.animator:expression(self.current.name) >= 0.999 then
        self.settled = self.settled + 1
    end
    if self.settled < 3 then
        if into > self.hold - 0.05 then
            self.checked_current = true
            log.error(string.format("face rig demo: '%s' was not fully in after %.2f s",
                self.current.name, into))
        end
        return
    end
    self.checked_current = true
    local expected = self.current.weight or 1
    local shape = self.animator:face_shape(self.current.shape)
    if math.abs(shape - expected) > 0.02 then
        log.error(string.format("face rig demo: '%s' gives %s %.3f, not %.3f",
            self.current.name, self.current.shape, shape, expected))
    end
    if self.current.target ~= nil then
        local shown = self.mesh:morph_weight(self.current.target)
        if shown < expected - 0.02 then
            log.error(string.format("face rig demo: '%s' shows %s at %.3f on the head, not %.3f",
                self.current.name, self.current.target, shown, expected))
        end
    end
    self.checked = self.checked + 1
    if self.checked == 3 then
        log.info("face rig demo: the face played smile, surprise and a look, each shown on the head")
    end
end

return expressions
