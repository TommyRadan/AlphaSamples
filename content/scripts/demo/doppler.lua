-- The Doppler, directivity and spread demo (projects/doppler): the built-in
-- mixer's spatial shaping (an audio source's doppler, cone, spread and air
-- absorption fields). A drone circles past the listener, two metres from it
-- at its nearest, its engine pitched up as it comes and down as it goes,
-- widening around the listener as it passes close by its one-metre spread
-- and dulled by the air when far; a speaker turns on the spot, its voice
-- full while it faces the listener and quiet and muffled when it turns its
-- back.
--
-- Every frame the drone moves at speed the script checks the Doppler the
-- mixer gives it (its source's doppler_rate) against the drone's motion:
-- above 1 while it comes towards the listener, below 1 while it goes away.
-- It logs once when it has seen the rate rise and then fall as the drone
-- passes; a check that fails is an error, so a smoke run with
-- --fail-on-error fails on it.
local doppler_demo = {
    properties = {
        centre_x = 12.0, -- the drone's circle: its centre and radius, in metres
        centre_y = 0.0,
        radius = 10.0,
        angular_speed = 2.0, -- radians a second: 20 m/s along the circle
        turn_speed = 0.6, -- the speaker's turn, radians a second
        threshold = 4.0, -- metres a second towards or away from the listener the check needs
    },
}

function doppler_demo:on_start()
    local scene = self.node:scene()
    self.listener = scene:find("listener")
    self.drone = scene:find("drone")
    self.speaker = scene:find("speaker")
    if self.listener == nil or self.drone == nil or self.speaker == nil then
        log.error("doppler demo: the scene has no listener, drone or speaker")
        return
    end
    self.angle = -math.pi / 2
    self.turn = 0
    self.state = "start" -- then "rose" once the rate went above 1 approaching
    self.passes = 0
    self.status = scene:create_node("status", self.node):add_label({
        font_size = 24,
        anchor = "top_left",
        pivot = "top_left",
        position = vec2(24, 24),
    })
end

function doppler_demo:on_update(dt)
    if self.drone == nil then
        return
    end
    -- The check reads the pose the mixer last took, before this frame moves the drone on.
    local source = self.drone:audio_source()
    local rate = source.doppler_rate
    -- How fast the drone comes towards the listener, from its velocity along the line between them.
    local to_listener = self.listener.position - self.drone.position
    local distance = vec3.length(to_listener)
    local towards = distance > 0 and vec3.dot(source.velocity, to_listener) / distance or 0
    if source.playing and towards > self.threshold and rate <= 1 then
        log.error(string.format("doppler demo: the drone comes at %.1f m/s but its rate is %.3f", towards, rate))
    elseif source.playing and towards < -self.threshold and rate >= 1 then
        log.error(string.format("doppler demo: the drone goes away at %.1f m/s but its rate is %.3f", -towards, rate))
    end
    if towards > self.threshold and rate > 1 then
        self.state = "rose"
    elseif towards < -self.threshold and rate < 1 and self.state == "rose" then
        self.state = "start"
        self.passes = self.passes + 1
        if self.passes == 1 then
            log.info(string.format("doppler demo: the drone's rate rose above 1 as it came and fell to %.3f as it "
                                   .. "went", rate))
        end
    end
    -- Then the drone goes round its circle; its source measures its velocity from the move.
    self.angle = self.angle + self.angular_speed * dt
    local height = self.drone.position.z
    self.drone.position = vec3(self.centre_x + math.cos(self.angle) * self.radius,
                               self.centre_y + math.sin(self.angle) * self.radius, height)
    self.turn = self.turn + self.turn_speed * dt
    self.speaker.rotation = quat.from_euler(vec3(0, 0, self.turn))

    self.status.text = string.format("drone %.1f m away, %.1f m/s towards you, rate %.3f    passes %d", distance,
                                     towards, rate, self.passes)
end

return doppler_demo
