-- The environmental audio demo (projects/environmental_audio): a listener
-- walks from a hall into a cave and back, past a radio playing behind a
-- wall in the hall. The radio is muffled while the wall stands between
-- them (audio occlusion, from physics rays), and the reverb on the effects
-- bus moves from the hall's to the cave's as the listener crosses between
-- the two reverb zones. It walks a fixed step a frame, so a headless run
-- covers the walk whatever its frame rate, and checks on its first pass
-- that the radio was muffled behind the wall and clear in the cave, that
-- the reverb reached the cave's, and that no frame moved a reverb setting
-- by more than a sliver; a check that fails is an error, so a smoke run
-- with --fail-on-error fails on it.
local environmental_audio = {
    properties = {
        step = 0.2, -- metres the listener walks a frame
        west = -10.0, -- where the walk turns, in x: a pass of 100 steps
        east = 10.0,
        largest_change = 0.05, -- the most a reverb setting may move in a frame
    },
}

function environmental_audio:on_start()
    local scene = self.node:scene()
    self.walker = scene:find("walker")
    local radio = scene:find("radio")
    self.radio = radio and radio:audio_source()
    if self.walker == nil or self.radio == nil then
        log.error("environmental audio: the scene has no walker or no radio")
    end
    self.direction = 1
    self.first_pass = true
    self.muffled = false
    self.clear = false
    self.cave_reverb = false
    self.previous = nil
end

-- The reverb the zones gave the effects bus, or nil before they gave it one.
local function bus_reverb()
    for _, effect in ipairs(audio.bus("effects"):effects()) do
        if effect.type == "reverb" then
            return effect
        end
    end
    return nil
end

function environmental_audio:on_update(dt)
    if self.walker == nil or self.radio == nil then
        return
    end
    local position = self.walker.position
    local x = position.x + self.step * self.direction
    if x >= self.east or x <= self.west then
        self.direction = -self.direction
        if self.first_pass and x >= self.east then
            self.first_pass = false
            self:check()
        end
    end
    self.walker.position = vec3(math.max(self.west, math.min(self.east, x)), position.y, position.z)

    -- Behind the wall, in the hall, the radio is muffled; in the cave, the line to it is open.
    if x < -6 and self.radio.occlusion_amount > 0.5 and not self.muffled then
        self.muffled = true
        log.info(string.format("environmental audio: the radio behind the wall is muffled (occlusion %.2f)",
                               self.radio.occlusion_amount))
    end
    if x > 6 and self.radio.occlusion_amount < 0.05 and not self.clear then
        self.clear = true
        log.info("environmental audio: the radio is clear from the cave")
    end

    local reverb = bus_reverb()
    if reverb ~= nil then
        local now = { room_size = reverb.room_size, damping = reverb.damping, mix = reverb.mix }
        if self.previous ~= nil then
            for key, value in pairs(now) do
                if math.abs(value - self.previous[key]) > self.largest_change then
                    log.error(string.format("environmental audio: the reverb's %s jumped from %.3f to %.3f", key,
                                            self.previous[key], value))
                end
            end
        end
        self.previous = now
        if x > 6 and math.abs(reverb.room_size - 0.9) < 0.01 and not self.cave_reverb then
            self.cave_reverb = true
            log.info(string.format("environmental audio: the cave's reverb (room %.2f, mix %.2f)", reverb.room_size,
                                   reverb.mix))
        end
    end
end

function environmental_audio:check()
    if not self.muffled then
        log.error("environmental audio: the radio was never muffled behind the wall")
    end
    if not self.clear then
        log.error("environmental audio: the radio was never clear from the cave")
    end
    if not self.cave_reverb then
        log.error("environmental audio: the reverb never reached the cave's")
    end
    if self.muffled and self.clear and self.cave_reverb then
        log.info("environmental audio: the walk's checks passed")
    end
end

return environmental_audio
