-- The HRTF demo (projects/hrtf): a speaker playing a line of dialogue on a
-- loop is placed in front of a listener's head, to its right, behind it, to
-- its left and above it in turn, a placement every few seconds. The
-- project's settings turn the mixer's head model on (audio.spatialization
-- "hrtf"), so on headphones each placement sounds from where it is, above
-- and behind as well as to the side; H switches between the head model and
-- plain stereo panning to compare them. The script checks that the mixer
-- places the speaker through the head model soon after the start and at
-- every placement it holds; a check that fails is an error, so a smoke run
-- with --fail-on-error fails on it, and a run that ends before a check is
-- due fails nothing.
local hrtf_demo = {
    properties = {
        hold = 2.0, -- seconds the speaker stays at each placement
        distance = 2.5, -- metres from the centre of the head
        first_check_frames = 30, -- the head model must have placed the speaker by this frame...
        first_check_time = 1.0, -- ...and this many seconds
    },
}

-- Where the speaker goes, in turn: a direction from the head in the
-- engine's frame (forward +x, left +y, up +z), which the head faces.
local placements = {
    { name = "in front", direction = vec3(1, 0, 0) },
    { name = "to the right", direction = vec3(0, -1, 0) },
    { name = "behind", direction = vec3(-1, 0, 0) },
    { name = "to the left", direction = vec3(0, 1, 0) },
    { name = "above", direction = vec3(0, 0, 1) },
}

function hrtf_demo:on_start()
    local scene = self.node:scene()
    self.head = scene:find("head")
    self.speaker = scene:find("speaker")
    if self.head == nil or self.speaker == nil then
        log.error("hrtf demo: the scene has no head or no speaker")
        return
    end
    if audio.spatialization() ~= "hrtf" then
        log.error("hrtf demo: the project's settings left the head model off (audio.spatialization is "
                  .. audio.spatialization() .. ")")
    end
    input.bind_action("toggle_hrtf", { "key:h" })
    self.status = scene:create_node("status", self.node):add_label({
        font_size = 24,
        anchor = "top_left",
        pivot = "top_left",
        position = vec2(24, 24),
    })
    self.frames = 0
    self.time = 0
    self.reported = false
    self.first_checked = false
    self.cycled = false
    self:place(1)
end

-- Moves the speaker to placement @index and starts holding it there.
function hrtf_demo:place(index)
    self.index = index
    self.held = 0
    -- Whether the head model placed the speaker here; switching it off by hand excuses the placement.
    self.placed_here = false
    local direction = placements[index].direction
    self.speaker.position = self.head.position + direction * self.distance
end

function hrtf_demo:on_update(dt)
    if self.head == nil or self.speaker == nil then
        return
    end
    self.frames = self.frames + 1
    self.time = self.time + dt
    if input.was_action_pressed("toggle_hrtf") then
        audio.set_spatialization(audio.spatialization() == "hrtf" and "panning" or "hrtf")
        self.placed_here = true
    end
    local hrtf = audio.spatialization() == "hrtf"
    local placement = placements[self.index]

    if hrtf and audio.binaural_voices() > 0 then
        self.placed_here = true
        if not self.reported then
            self.reported = true
            log.info("hrtf demo: the head model placed the speaker " .. placement.name)
        end
    end
    if not self.first_checked and self.frames >= self.first_check_frames and self.time >= self.first_check_time then
        self.first_checked = true
        if hrtf and not self.reported then
            log.error("hrtf demo: the mixer has not placed the speaker through the head model")
        end
    end

    self.held = self.held + dt
    if self.held >= self.hold then
        if hrtf and not self.placed_here then
            log.error("hrtf demo: the mixer did not place the speaker " .. placement.name
                      .. " through the head model")
        elseif hrtf and not self.cycled then
            log.info("hrtf demo: the speaker was placed " .. placement.name .. " through the head model")
        end
        self.cycled = self.cycled or self.index == #placements
        self:place(self.index % #placements + 1)
    end

    self.status.text = string.format("speaker %s    %s (H switches)", placements[self.index].name,
                                     hrtf and "binaural, through the head model" or "stereo panning")
end

return hrtf_demo
