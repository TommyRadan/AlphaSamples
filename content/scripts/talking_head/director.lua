-- The talking head demo (projects/talking_head): the face rig sample's head
-- (models/face/face.gltf) says three lines of dialogue in turn
-- (audio/talking_head/talking_head.dialogue.json, the audio and text
-- scripts/generate_talking_head.py writes), each from the head's node, so
-- the engine's lip sync moves its mouth with the line: from the line's
-- viseme track where the cook made one, else from visemes it estimates from
-- the voice. Between lines it smiles. While each line plays the script
-- notes how wide the jaw opens, and half a second after each ends it checks
-- that the mouth has closed: a line that never opens the mouth, or a mouth
-- left open in the silence, is an error, so a smoke run fails on it.
local director = {
    properties = {
        gap = 1.2, -- seconds of silence between lines
    },
}

local lines = { "hello", "welcome", "goodbye" }

function director:on_start()
    local scene = self.node:scene()
    self.node:add_component("light", { kind = "ambient", color = vec3(1, 1, 1), intensity = 0.35 })
    local sun = scene:create_node("sun", self.node)
    sun:look_at(sun.world_position + vec3.normalize(vec3(-0.4, 0.8, -0.45)))
    sun:add_component("light", { kind = "directional", color = vec3(1, 0.97, 0.92), intensity = 2.5 })

    self.holder = scene:create_node("speaker", self.node)
    self.holder:add_model(assets.model("models/face/face.gltf"), function()
        local head = self.holder:find("head")
        self.face = head and head:get_component("animator")
        if self.face == nil then
            log.error("talking head demo: the head has no animator")
            return
        end
        self.face:set_face("faces/face.face.json")
        self.wait = 0.5
    end)

    self.index = 0
    self.done = 0
    self.on_started = events.on("dialogue_line_started", function(event)
        if not event.relocalized then
            self.speaking = event.line
            self.widest = 0
        end
    end)
    self.on_finished = events.on("dialogue_line_finished", function(event)
        if event.line ~= self.speaking then
            return
        end
        if self.widest < 0.15 then
            log.error(string.format("talking head demo: the mouth opened only to %.3f while '%s' played",
                self.widest, event.line))
        end
        self.speaking = nil
        self.check_closed = 0.5
        self.wait = self.gap
        self.face:set_expression("smile", 0.6, 0.3)
    end)
end

-- A director destroyed before it started (in an editor's edit mode, say) holds no handlers.
function director:on_destroy()
    if self.on_started ~= nil then
        events.off(self.on_started)
    end
    if self.on_finished ~= nil then
        events.off(self.on_finished)
    end
end

function director:on_update(dt)
    if self.face == nil then
        return
    end
    if self.speaking ~= nil then
        self.widest = math.max(self.widest, self.face:face_shape("jawOpen"))
        return
    end
    if self.check_closed ~= nil then
        self.check_closed = self.check_closed - dt
        if self.check_closed <= 0 then
            self.check_closed = nil
            local jaw = self.face:face_shape("jawOpen")
            if jaw > 0.05 then
                log.error(string.format("talking head demo: the mouth is still open (%.3f) in the silence after a line",
                    jaw))
            end
            self.done = self.done + 1
            if self.done == 2 then
                log.info("talking head demo: the mouth opened with each line and closed in the silence after it")
            end
        end
    end
    self.wait = self.wait - dt
    if self.wait <= 0 and self.check_closed == nil then
        self.wait = math.huge
        self.index = self.index % #lines + 1
        self.face:set_expression("smile", 0, 0.3)
        if dialogue.say(lines[self.index], { node = self.holder }) == nil then
            log.error("talking head demo: the line '" .. lines[self.index] .. "' was not said")
        end
    end
end

return director
