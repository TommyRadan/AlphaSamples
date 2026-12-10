-- The sparse volumes demo (projects/volumes): a cloud of NanoVDB density
-- (content/volumes/cloud.nvdb) floats over the ground, lit by the sun and
-- shadowing itself, and a smaller ball of density and temperature
-- (content/volumes/ember.nvdb) glows along a blackbody curve beside it, and
-- a column of fire and smoke rises from a grid fluid simulated on the GPU,
-- spreading under a plate hung above it; the volumetric fog pass marches
-- all three. scripts/nanovdb/ holds the programs
-- that wrote the files with NanoVDB's own writer. The script turns the cloud
-- slowly, pulses the ember's glow and checks, on its first frames, that
-- both volumes loaded their grids and that the fluid runs; a check that
-- fails is an error, so a smoke run with --fail-on-error fails on it.
local volumes_demo = {
    properties = {
        turn_speed = 0.15, -- radians a second the cloud turns
        pulse_speed = 2.0, -- radians a second of the ember's pulse
        check_frames = 5, -- the frame the checks run on
    },
}

function volumes_demo:on_start()
    local scene = self.node:scene()
    self.cloud = scene:find("cloud")
    self.ember = scene:find("ember")
    self.fire = scene:find("fire")
    if self.cloud == nil or self.ember == nil or self.fire == nil then
        log.error("volumes demo: the scene has no cloud, ember or fire")
        return
    end
    self.time = 0
    self.frames = 0
    self.checked = false
    self.base_glow = self.ember:volume().emission_strength
end

function volumes_demo:on_update(dt)
    if self.cloud == nil then
        return
    end
    self.time = self.time + dt
    self.frames = self.frames + 1
    self.cloud.rotation = quat.from_euler(vec3(0, 0, self.time * self.turn_speed))
    self.ember:volume().emission_strength = self.base_glow * (0.75 + 0.25 * math.sin(self.time * self.pulse_speed))

    if not self.checked and self.frames >= self.check_frames then
        self.checked = true
        for _, name in ipairs({ "cloud", "ember" }) do
            local volume = self[name]:volume()
            if volume == nil or volume.volume == "" or not volume.enabled then
                log.error("volumes demo: the " .. name .. " has no volume loaded")
            end
        end
        local fire = self.fire:fluid()
        if fire == nil or not fire.playing or fire.steps <= 0 then
            log.error("volumes demo: the fire's fluid is not running")
        end
        log.info("volumes demo: the cloud, the ember and the fire are marched by the volumetric fog pass")
    end
end

return volumes_demo
