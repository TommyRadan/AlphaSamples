-- The voices demo (projects/voices): two hundred spatial sources, each a
-- marker playing the mixer demo's line of dialogue on a loop, stand on a
-- grid, and a listener walks a fixed step a frame along it and back. The
-- mixer plays only the most important voices (audio.max_voices, 32 by
-- default), their priority times how loud they are at the listener; the
-- rest are virtual, silent and keeping their place, and come in as the
-- listener nears them. Every source in a column shares a priority, the
-- higher ones towards the middle. A marker stands tall while its voice is
-- real.
-- Every half second the script checks that all two hundred voices play,
-- that no more than the mixer's budget are real and that the sources
-- nearest the listener are among them; a check that fails is an error, so
-- a smoke run with --fail-on-error fails on it.
local voices_demo = {
    properties = {
        columns = 20,
        rows = 10,
        spacing = 3.0, -- metres between sources
        step = 0.05, -- metres the listener walks a frame
        check_every = 30, -- frames between checks
        nearest_checked = 4, -- the sources nearest the listener that must be real
    },
}

function voices_demo:on_start()
    local scene = self.node:scene()
    self.listener = scene:find("listener")
    if self.listener == nil then
        log.error("voices demo: the scene has no listener")
        return
    end
    local clip = assets.audio("audio/dialogue.ogg")
    local marker = assets.mesh("box:0.4x0.4x0.4:1x1x1:position_uv_normal_tangent")
    local paint = { type = "standard", base_color = vec4(0.9, 0.7, 0.3, 1), roughness = 0.7 }
    self.sources = {}
    local width = (self.columns - 1) * self.spacing
    local depth = (self.rows - 1) * self.spacing
    for column = 0, self.columns - 1 do
        -- Higher priorities towards the middle columns.
        local priority = 255 - math.floor(math.abs(column - (self.columns - 1) / 2) * 20)
        for row = 0, self.rows - 1 do
            local node = scene:create_node("source", self.node)
            node.position = vec3(column * self.spacing - width / 2, row * self.spacing - depth / 2, 0.2)
            node:add_component("mesh", { mesh = marker, material = paint })
            node:add_component("audio_source", {
                clip = clip,
                gain = 0.2,
                loop = true,
                play_on_attach = true,
                spatial = true,
                min_distance = 1.0,
                max_distance = 25.0,
                priority = priority,
                bus = "effects",
            })
            table.insert(self.sources, { node = node, real = nil })
        end
    end
    self.status = scene:create_node("status", self.node):add_label({
        font_size = 24,
        anchor = "top_left",
        pivot = "top_left",
        position = vec2(24, 24),
    })
    self.half_width = width / 2
    self.direction = 1
    self.frames = 0
    self.reported = false
end

-- Whether the source's voice is real (heard), from its audio source.
local function is_real(source)
    local audio_source = source.node:audio_source()
    return audio_source ~= nil and audio_source.playing and not audio_source.virtual
end

function voices_demo:check()
    local counts = audio.voice_counts()
    local total = counts.real + counts.virtual
    if total ~= #self.sources then
        log.error(string.format("voices demo: %d voices play, not %d", total, #self.sources))
    end
    if counts.real > audio.max_voices() then
        log.error(string.format("voices demo: %d voices are real, past the budget of %d", counts.real,
                                audio.max_voices()))
    end
    local here = self.listener.position
    local by_distance = {}
    for _, source in ipairs(self.sources) do
        table.insert(by_distance, { source = source, distance = vec3.length(source.node.position - here) })
    end
    table.sort(by_distance, function(a, b) return a.distance < b.distance end)
    for i = 1, math.min(self.nearest_checked, #by_distance) do
        if not is_real(by_distance[i].source) then
            log.error(string.format("voices demo: a source %.1f m from the listener is virtual",
                                    by_distance[i].distance))
        end
    end
    if not self.reported then
        self.reported = true
        log.info(string.format("voices demo: %d voices, %d real and %d virtual, the nearest real",
                               total, counts.real, counts.virtual))
    end
    return counts
end

function voices_demo:on_update(_)
    if self.listener == nil then
        return
    end
    self.frames = self.frames + 1

    -- Walk along the grid's middle row and back.
    local position = self.listener.position
    local x = position.x + self.step * self.direction
    if x > self.half_width or x < -self.half_width then
        self.direction = -self.direction
        x = position.x
    end
    self.listener.position = vec3(x, position.y, position.z)

    -- Stand up the markers whose voice is real.
    for _, source in ipairs(self.sources) do
        local real = is_real(source)
        if real ~= source.real then
            source.real = real
            source.node.scale = real and vec3(1, 1, 4) or vec3(1, 1, 1)
        end
    end

    -- The mixer weighs its voices in the audio stage, after the scripts: a check skips the first frames.
    if self.frames % self.check_every == 0 then
        local counts = self:check()
        self.status.text = string.format("%d voices: %d real, %d virtual", counts.real + counts.virtual,
                                         counts.real, counts.virtual)
    end
end

return voices_demo
