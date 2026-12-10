-- The surround demo (projects/surround): a sound orbits a listener's head
-- while an ambisonic bed plays all around it, a first-order sound field of
-- a forest scene (a stream ahead and to the left, wind overhead and behind,
-- a bird to the right), which scripts/generate_ambisonic_bed.py writes and
-- whose meta marks it ambisonic. The project plays to 5.1 speakers
-- (audio.speakers); --audio-speakers stereo, headphones, quad or 7.1 plays
-- to others, the orbiting sound placed over the speakers and the bed
-- decoded to them (or, on headphones, through the head model), and a device
-- of fewer channels hears the standard downmix. The script checks that the
-- mix runs at its speakers' channel count and that the bed and the orbiting
-- sound play; a check that fails is an error, so a smoke run with
-- --fail-on-error fails on it.
local surround_demo = {
    properties = {
        radius = 4.0, -- metres from the head
        angular_speed = 0.8, -- radians a second
        check_frames = 20, -- the frame the checks run on
    },
}

local layout_channels = { stereo = 2, headphones = 2, quad = 4, ["5.1"] = 6, ["7.1"] = 8 }

function surround_demo:on_start()
    local scene = self.node:scene()
    self.head = scene:find("head")
    self.orbiter = scene:find("orbiter")
    local bed = scene:find("forest_bed")
    self.bed = bed and bed:audio_source()
    if self.head == nil or self.orbiter == nil or self.bed == nil then
        log.error("surround demo: the scene has no head, orbiter or ambisonic bed")
        return
    end
    self.status = scene:create_node("status", self.node):add_label({
        font_size = 24,
        anchor = "top_left",
        pivot = "top_left",
        position = vec2(24, 24),
    })
    self.angle = 0
    self.frames = 0
    self.checked = false
end

function surround_demo:on_update(dt)
    if self.head == nil then
        return
    end
    self.frames = self.frames + 1
    self.angle = self.angle + self.angular_speed * dt
    self.orbiter.position = self.head.position + vec3(math.cos(self.angle), math.sin(self.angle), 0) * self.radius

    local speakers = audio.speakers()
    if not self.checked and self.frames >= self.check_frames then
        self.checked = true
        if audio.channels() ~= layout_channels[speakers] then
            log.error(string.format("surround demo: %s speakers but the mix runs at %d channels", speakers,
                                    audio.channels()))
        end
        if not self.bed.playing then
            log.error("surround demo: the ambisonic bed is not playing")
        end
        if not self.orbiter:audio_source().playing then
            log.error("surround demo: the orbiting sound is not playing")
        end
        log.info(string.format("surround demo: %s speakers, the mix at %d channels into a device of %d, the ambisonic bed "
                               .. "playing", speakers, audio.channels(), audio.output_channels()))
    end

    local degrees = math.floor(math.deg(self.angle) % 360)
    self.status.text = string.format("%s speakers (%d channels)    orbiting sound at %d degrees", speakers,
                                     audio.channels(), degrees)
end

return surround_demo
