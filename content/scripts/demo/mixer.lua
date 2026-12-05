-- The mixer demo (projects/mixer): music on the music bus and a line of
-- dialogue on the voice bus every few seconds. A ducking rule turns the
-- music down while the dialogue speaks and brings it back after; the music
-- bus runs a low-pass, whose cutoff this script sweeps, and a reverb, whose
-- room it grows and shrinks, and the voice bus a compressor. A label shows
-- the music's duck gain, the cutoff and the room as they move.
local mixer_demo = {
    properties = {
        font = "fonts/NotoSans-Regular-subset.ttf",
        interval = 5.0, -- seconds from one line of dialogue to the next
        first_line = 0.5, -- seconds before the first
        sweep = 8.0, -- seconds of one sweep of the low-pass, down and back up
        breath = 12.0, -- seconds of one swell of the reverb's room
    },
}

function mixer_demo:on_start()
    local music = audio.bus("music")
    self.music = music
    self.filter = music:add_effect({ type = "low_pass", frequency = 8000, q = 0.9 })
    self.reverb = music:add_effect({ type = "reverb", room_size = 0.35, damping = 0.5, mix = 0.25 })
    audio.bus("voice"):add_effect({ type = "compressor", threshold_db = -20, ratio = 3, attack = 0.005,
                                    release = 0.15, makeup_db = 4 })
    audio.duck({ target = "music", trigger = "voice", amount_db = -15, threshold_db = -45, attack = 0.08,
                 release = 0.8 })
    self.dialogue = self.node:find("dialogue"):audio_source()
    self.status = self.node:scene():create_node("status", self.node):add_label({
        font = self.font,
        font_size = 24,
        anchor = "top_left",
        pivot = "top_left",
        position = vec2(24, 24),
    })
    self.time = 0
    self.next_line = self.first_line
    self.reported = false
end

-- 0 at the start of a period of seconds, 1 halfway, 0 again at its end.
local function swell(time, period)
    return 0.5 - 0.5 * math.cos(2 * math.pi * time / period)
end

function mixer_demo:on_update(dt)
    self.time = self.time + dt
    -- The cutoff falls from 8 kHz to 500 Hz and climbs back, evenly in octaves; the room grows and shrinks.
    self.filter.frequency = 8000 / 16 ^ swell(self.time, self.sweep)
    self.reverb.room_size = 0.35 + 0.5 * swell(self.time, self.breath)
    if self.time >= self.next_line then
        self.dialogue:play()
        self.next_line = self.next_line + self.interval
    end

    local duck_db = 20 * math.log(math.max(self.music.duck_gain, 1e-4), 10)
    self.status.text = string.format("music ducked %.1f dB    low-pass %.0f Hz    reverb room %.2f", duck_db,
                                     self.filter.frequency, self.reverb.room_size)
    if not self.reported and duck_db < -6 then
        self.reported = true
        log.info(string.format("mixer demo: the music ducked to %.1f dB under the dialogue", duck_db))
    end
end

return mixer_demo
