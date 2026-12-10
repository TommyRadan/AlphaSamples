-- The sound containers demo (projects/sound_containers): sounds made of
-- several clips by containers (.sound.json, Lua's audio.play_sound and an
-- audio source's sound). A walker crosses stone, grass and metal and back,
-- a fixed step a frame, its footsteps one container that switches on the
-- surface (audio.set_switch) and picks one of three clips at random, never
-- the one just played, at a varied pitch and gain; crates knock into the
-- ground around the listener at random, another container's clips; and a
-- car circles with an engine blended from an idle and a pulling loop by its
-- speed (the source's "speed" parameter), which rises and falls. The
-- script checks that every footstep and every knock played and that the
-- engine keeps playing, and logs once when it has heard footsteps on every
-- surface, a few knocks and the engine blended past idle; a check that
-- fails is an error, so a smoke run with --fail-on-error fails on it.
local sound_containers_demo = {
    properties = {
        walk_step = 0.25, -- metres the walker moves a frame
        walk_end = 11.0, -- it turns at this distance from the middle
        step_every = 4, -- frames between footsteps
        knock_every = 20, -- frames between knocks
        circle = 9.0, -- metres from the middle the car circles at
    },
}

-- The surface under the walker, by where it is across the three patches.
local function surface_at(x)
    if x < -4 then
        return "stone"
    elseif x < 4 then
        return "grass"
    end
    return "metal"
end

function sound_containers_demo:on_start()
    local scene = self.node:scene()
    self.walker = scene:find("walker")
    self.car = scene:find("car")
    if self.walker == nil or self.car == nil then
        log.error("sound containers demo: the scene has no walker or no car")
        return
    end
    audio.define_concurrency("footsteps", 4, "oldest")
    self.direction = 1
    self.frames = 0
    self.surfaces = {}
    self.knocks = 0
    self.top_speed = 0
    self.reported = false
    self.status = scene:create_node("status", self.node):add_label({
        font_size = 24,
        anchor = "top_left",
        pivot = "top_left",
        position = vec2(24, 24),
    })
end

function sound_containers_demo:on_update(_)
    if self.walker == nil or self.car == nil then
        return
    end
    self.frames = self.frames + 1

    -- The walker crosses the patches and back, stepping every few frames on the surface under it.
    local position = self.walker.position
    local x = position.x + self.walk_step * self.direction
    if math.abs(x) > self.walk_end then
        self.direction = -self.direction
        x = position.x
    end
    self.walker.position = vec3(x, position.y, position.z)
    local surface = surface_at(x)
    if surface ~= audio.switch("surface") then
        audio.set_switch("surface", surface)
    end
    local steps = self.walker:audio_source()
    if self.frames % self.step_every == 0 then
        steps:play()
        if not steps.playing then
            log.error("sound containers demo: a footstep on " .. surface .. " did not play")
        end
        self.surfaces[surface] = true
    end

    -- A crate knocks somewhere around the middle.
    if self.frames % self.knock_every == 0 then
        local spot = vec3(math.random() * 16 - 8, math.random() * 8 - 4, 0.2)
        local knock = audio.play_sound("audio/impacts.sound.json", { position = spot, max_distance = 40 })
        if knock == nil then
            log.error("sound containers demo: a knock did not play")
        else
            self.knocks = self.knocks + 1
        end
    end

    -- The car circles, its speed rising to 35 and falling to idle every eight seconds' worth of frames.
    local phase = self.frames / 480 * 2 * math.pi
    local speed = 17.5 - 17.5 * math.cos(phase)
    local angle = self.frames * 0.02
    self.car.position = vec3(math.cos(angle) * self.circle, math.sin(angle) * self.circle, 0.5)
    local engine = self.car:audio_source()
    engine:set_parameter("speed", speed)
    self.top_speed = math.max(self.top_speed, speed)
    if self.frames > 1 and not engine.playing then
        log.error("sound containers demo: the engine stopped playing")
    end

    if not self.reported and self.surfaces.stone and self.surfaces.grass and self.surfaces.metal and self.knocks >= 3
        and self.top_speed > 10 then
        self.reported = true
        log.info(string.format("sound containers demo: footsteps on stone, grass and metal, %d knocks, "
                               .. "the engine blended up to %.0f", self.knocks, self.top_speed))
    end
    self.status.text = string.format("walking on %s    engine at %.0f", surface, speed)
end

return sound_containers_demo
