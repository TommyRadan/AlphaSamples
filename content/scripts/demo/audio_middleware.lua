-- The audio middleware demo (projects/audio_middleware): FMOD events played
-- from the scene's audio_event components through the FMOD plugin
-- (plugins/fmod/), in place of the engine's mixer. A car drives a circle
-- around the listener, its engine an FMOD 3D event placed at it every
-- frame by the engine, its RPM parameter following the car's speed, which
-- rises and falls; the country ambience plays as a 2D event, and a global
-- parameter is set as the car passes the camera.
--
-- The project chooses the FMOD middleware ("audio_middleware": {"name":
-- "fmod"}) and the banks FMOD loads (the FMOD Studio API's example banks,
-- read from the SDK where the build found it). A runner built without the
-- FMOD SDK plays through the engine's mixer instead: the events play
-- nothing, the engine says so once, and the demo still drives the car, so
-- the project runs anywhere.
local audio_middleware = {
    properties = {
        radius = 8.0, -- metres from the centre the car drives at
        lap_seconds = 6.0, -- the shortest lap, at full speed
        cycle_seconds = 10.0, -- seconds from idle to full speed and back
        idle_rpm = 1000.0,
        full_rpm = 6000.0,
    },
}

function audio_middleware:on_start()
    local scene = self.node:scene()
    self.car = scene:find("car")
    self.engine = self.car and self.car:audio_event()
    if self.engine == nil then
        log.error("audio middleware: the scene has no car with an audio event")
        return
    end
    local middleware = audio.middleware()
    if middleware ~= nil then
        log.info("audio middleware: playing through " .. middleware)
    else
        log.info("audio middleware: no middleware is running; the events play nothing")
    end
    self.angle = 0.0
    self.time = 0.0
    self.near = false
end

function audio_middleware:on_update(dt)
    if self.engine == nil then
        return
    end
    self.time = self.time + dt
    -- Speed from 0 to 1 and back, smoothly, once per cycle.
    local speed = 0.5 - 0.5 * math.cos(2.0 * math.pi * self.time / self.cycle_seconds)
    self.angle = self.angle + dt * speed * 2.0 * math.pi / self.lap_seconds
    self.car.position = vec3(self.radius * math.cos(self.angle), self.radius * math.sin(self.angle), 0.5)
    self.engine:set_parameter("RPM", self.idle_rpm + (self.full_rpm - self.idle_rpm) * speed)

    -- A global parameter while the car is on the camera's side of the circle.
    local near = math.cos(self.angle) < 0.0
    if near ~= self.near then
        self.near = near
        audio.set_parameter("CarNear", near and 1.0 or 0.0)
    end
end

return audio_middleware
