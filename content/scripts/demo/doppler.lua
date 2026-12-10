-- The Doppler demo (projects/doppler): a drone playing an engine loop
-- circles past a listener's head, so its pitch rises as it comes in and falls
-- as it goes away, and a speaker playing a line of dialogue turns on the
-- spot beside the head, so it is loud and clear while it faces the head and
-- quiet and muffled while it turns its back (its directivity cones). The
-- drone is a source of some size (its spread) whose highs the air absorbs
-- with distance. D doubles the drone's Doppler factor, or sets it back.
-- The script checks that the drone's Doppler rate rises above its pitch and
-- then falls below it within the first lap; a check that fails is an error,
-- so a smoke run with --fail-on-error fails on it, and a run that ends
-- before the lap does fails nothing.
local doppler_demo = {
    properties = {
        radius = 6.0, -- metres of the drone's circle
        centre = vec3(0, 7, 2), -- the circle's centre: its nearest point passes a metre from the head
        angular_speed = 2.5, -- radians a second, 15 m/s along the circle
        turn_rate = 0.8, -- radians a second the speaker turns at
        rise = 1.02, -- the rate the drone must reach coming in...
        fall = 0.98, -- ...and fall below going away
    },
}

function doppler_demo:on_start()
    local scene = self.node:scene()
    self.drone = scene:find("drone")
    self.speaker = scene:find("speaker")
    if self.drone == nil or self.speaker == nil or self.drone:audio_source() == nil then
        log.error("doppler demo: the scene has no drone with an audio source, or no speaker")
        return
    end
    input.bind_action("toggle_doppler", { "key:d" })
    self.status = scene:create_node("status", self.node):add_label({
        font_size = 24,
        anchor = "top_left",
        pivot = "top_left",
        position = vec2(24, 24),
    })
    -- The drone starts 1.2 radians before its nearest point, on its way in.
    self.angle = -math.pi / 2 - 1.2
    self.lap_time = 2 * math.pi / self.angular_speed
    self.time = 0
    self.turn = 0
    self.highest = 1
    self.lowest = 1
    self.rose = false
    self.fell = false
    self.checked = false
    self:place()
end

-- Puts the drone at its angle on the circle.
function doppler_demo:place()
    self.drone.position = self.centre + vec3(math.cos(self.angle), math.sin(self.angle), 0) * self.radius
    -- Facing along the circle, the way it flies.
    self.drone.euler = vec3(0, 0, self.angle + math.pi / 2)
end

function doppler_demo:on_update(dt)
    if self.drone == nil or self.speaker == nil then
        return
    end
    self.time = self.time + dt
    self.angle = self.angle + self.angular_speed * dt
    self:place()
    self.turn = self.turn + self.turn_rate * dt
    self.speaker.euler = vec3(0, 0, math.pi / 2 + self.turn)

    local source = self.drone:audio_source()
    if input.was_action_pressed("toggle_doppler") then
        source.doppler = source.doppler == 1 and 2 or 1
    end
    local rate = source.doppler_rate
    self.highest = math.max(self.highest, rate)
    if rate > self.rise then
        self.rose = true
    end
    if self.rose then
        self.lowest = math.min(self.lowest, rate)
        if rate < self.fall and not self.fell then
            self.fell = true
            log.info(string.format("doppler demo: the drone's pitch rose to %.3f and fell to %.3f as it passed",
                                   self.highest, self.lowest))
        end
    end
    if not self.checked and self.time >= self.lap_time then
        self.checked = true
        if not (self.rose and self.fell) then
            log.error(string.format("doppler demo: the drone's Doppler rate did not rise above %.2f and fall below "
                                    .. "%.2f in a lap (highest %.3f, lowest %.3f)",
                                    self.rise, self.fall, self.highest, self.lowest))
        end
    end

    local facing = math.cos(self.turn) > 0
    self.status.text = string.format("drone pitch x%.3f (D: Doppler factor %g)    speaker %s", rate, source.doppler,
                                     facing and "facing you" or "turned away")
end

return doppler_demo
