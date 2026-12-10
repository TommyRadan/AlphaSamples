-- The procedural audio demo (projects/procedural_audio): sounds made by
-- audio graphs (content/audio/graphs/*.audiograph.json) rather than recorded.
-- The wind is the wind node's audio source playing wind.audiograph.json:
-- two bands of noise whose pitch and level follow its strength parameter,
-- with a slow gust on top; the script raises and lowers the strength over
-- ten seconds. Every half second a UI click plays through audio.play_graph:
-- click.audiograph.json, a short triangle tone and a tick of noise from two
-- envelopes on its click trigger, each at a pitch drawn at random. The cube
-- jumps with each click.
--
-- The script checks that the wind keeps playing and that every click plays
-- and ends on its own after its quarter of a second; it logs once when the
-- wind has blown both ways and a few clicks have played. A check that fails
-- is an error, so a smoke run with --fail-on-error fails on it.
local procedural_audio_demo = {
    properties = {
        click_every = 0.5, -- seconds between clicks
        click_length = 0.25, -- seconds a click plays
        cycle = 10.0, -- seconds of one rise and fall of the wind
    },
}

function procedural_audio_demo:on_start()
    local scene = self.node:scene()
    self.wind = scene:find("wind")
    self.button = scene:find("button")
    if self.wind == nil or self.button == nil then
        log.error("procedural audio demo: the scene has no wind or no button")
        return
    end
    self.time = 0
    self.next_click = self.click_every
    self.clicks = {}
    self.played = 0
    self.lowest = 1
    self.highest = 0
    self.jump = 0
    self.reported = false
    self.status = scene:create_node("status", self.node):add_label({
        font_size = 24,
        anchor = "top_left",
        pivot = "top_left",
        position = vec2(24, 24),
    })
end

function procedural_audio_demo:on_update(dt)
    if self.wind == nil then
        return
    end
    self.time = self.time + dt

    -- The wind rises and falls.
    local strength = 0.5 - 0.45 * math.cos(self.time / self.cycle * 2 * math.pi)
    local source = self.wind:audio_source()
    source:set_parameter("strength", strength)
    self.lowest = math.min(self.lowest, strength)
    self.highest = math.max(self.highest, strength)
    if not source.playing then
        log.error("procedural audio demo: the wind stopped")
    end

    -- A click every so often, each at its own pitch, ending on its own.
    if self.time >= self.next_click then
        self.next_click = self.next_click + self.click_every
        local voice = audio.play_graph("audio/graphs/click.audiograph.json", {
            duration = self.click_length,
            bus = "ui",
            parameters = { pitch = 600 + math.random() * 1800 },
        })
        if voice == nil or not voice.playing then
            log.error("procedural audio demo: a click did not play")
        else
            voice:trigger("click")
            self.clicks[#self.clicks + 1] = { voice = voice, ends = self.time + self.click_length }
            self.played = self.played + 1
            self.jump = 1
        end
    end
    for index = #self.clicks, 1, -1 do
        local click = self.clicks[index]
        if self.time > click.ends + 0.5 then
            if click.voice.playing then
                log.error("procedural audio demo: a click played past its length")
            end
            table.remove(self.clicks, index)
        end
    end

    self.jump = math.max(self.jump - dt * 6, 0)
    local size = 1 + 0.25 * self.jump
    self.button.scale = vec3(size, size, size)
    if not self.reported and self.played >= 4 and self.highest - self.lowest > 0.1 then
        self.reported = true
        log.info(string.format("procedural audio demo: the wind blew from %.2f to %.2f and %d clicks played",
                               self.lowest, self.highest, self.played))
    end
    self.status.text = string.format("wind %.2f    clicks %d", strength, self.played)
end

return procedural_audio_demo
