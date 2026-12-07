-- Runs a day from sunrise to sunset on the engine's physically based
-- atmosphere and volumetric clouds (render.set_atmosphere,
-- render.set_clouds): the sun, the scene's first directional light, crosses
-- the sky in day_length seconds, rising in the east (+Y), passing south (-X)
-- of the zenith at noon and setting in the west, then the day starts again.
-- The atmosphere colours the light by the air between the camera and the
-- sun, draws the sky through it and lights the ambient from it; the clouds
-- take the sun's colour at their height. The time-of-day demo
-- (projects/time_of_day) runs it on its root.
local time_of_day = {
    properties = {
        day_length = 60.0, -- seconds from sunrise to sunset
        tilt = 35.0, -- degrees the sun's path leans south of the zenith
        first_angle = -4.0, -- degrees along the path where a day starts, below the eastern horizon
        last_angle = 184.0, -- degrees along the path where it ends, below the western horizon
        start = 0.08, -- the share of the day already gone when the demo starts
    },
}

function time_of_day:on_start()
    -- The environment the ambient is lit by is built again each time the sun
    -- moves this far, about every two seconds of a one-minute day.
    render.set_atmosphere({ environment_update_angle = math.rad(6.0) })
    render.set_clouds({})
    self.sun = self.node:find("sun")
    self.clock = self.start * self.day_length
    self:place()
end

function time_of_day:on_disable()
    render.set_clouds(nil)
    render.set_atmosphere(nil)
end

-- Turns the sun to where the clock puts it on its path.
function time_of_day:place()
    local share = (self.clock % self.day_length) / self.day_length
    local angle = math.rad(self.first_angle + (self.last_angle - self.first_angle) * share)
    local tilt = math.rad(self.tilt)
    local toward = vec3(-math.sin(angle) * math.sin(tilt), math.cos(angle), math.sin(angle) * math.cos(tilt))
    -- A directional light shines along its node's forward axis, away from the sun.
    self.sun.rotation = quat.look_at(-toward, vec3.world_up())
end

function time_of_day:on_update(dt)
    self.clock = self.clock + dt
    self:place()
end

return time_of_day
