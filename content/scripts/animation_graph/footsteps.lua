-- The animation graph sample's footsteps (projects/animation_graph), for the
-- robot's hips, the node its animator sits on, where robot.lua adds it once
-- the model has spawned. The model's meta (models/robot/robot.gltf.meta)
-- puts a "footstep" event in the stroll, walk and run clips where each foot
-- lands, its data naming the foot, and the animator fires them as the
-- graph's playheads cross them: once per step, through the blend of the
-- gaits (the one leading it fires) and across their loops. Each footstep
-- plays the footstep sound (audio/footstep.ogg) from the foot it names, as
-- loud as the playback that crossed it counts in the pose.
--
-- It checks the footsteps as they come: one the leading playback crossed
-- (a weight of a half or more) names the foot that lands, the one ahead of
-- the other along the way the robot faces, and the feet take turns. Once
-- it has heard enough of them it logs how many did, and an error when too
-- few did; robot.lua holds it to the robot's budget on its course, so a
-- robot whose footsteps never come is an error as well.
local footsteps = {
    properties = {
        sound = "audio/footstep.ogg",
        gain = 0.8,
    },
}

-- The checks' limits.
local check = {
    -- How many footsteps the leading playback crossed are judged.
    footsteps = 16,
    -- How many of them may name the wrong foot or the foot before.
    misses = 1,
    -- The least weight a footstep's playback has to be judged.
    weight = 0.5,
    -- The longest pause between two footsteps, in seconds, for the second to
    -- be judged on taking turns: past it the robot stopped and starts again.
    pause = 1.0,
}

function footsteps:on_start()
    self.feet = { left = self.node:find("foot_l"), right = self.node:find("foot_r") }
    self.sources = {}
    local clip = assets.audio(self.sound)
    for side, foot in pairs(self.feet) do
        self.sources[side] = foot:add_component("audio_source", {
            clip = clip,
            gain = self.gain,
            spatial = true,
            min_distance = 2.0,
            max_distance = 30.0,
        })
    end
    self.clock = 0
    self.heard = 0
    self.misses = 0
    self.judged = false
end

function footsteps:on_fixed_update(dt)
    self.clock = self.clock + dt
end

function footsteps:on_animation_event(name, data, weight, clip)
    if name ~= "footstep" or self.feet == nil then
        return
    end
    local foot = self.feet[data]
    local other = self.feet[data == "left" and "right" or "left"]
    if foot == nil or other == nil then
        log.error("animation graph: a footstep of the '" .. tostring(clip) .. "' clip names no foot of the robot: " ..
            tostring(data))
        return
    end
    local source = self.sources[data]
    source.gain = self.gain * weight
    source:play()

    local previous, since = self.previous, self.clock - (self.previous_time or -math.huge)
    self.previous, self.previous_time = nil, self.clock
    if weight < check.weight or self.judged then
        return
    end
    self.previous = data
    -- The model faces its +X axis, so the hips' world matrix's first column is
    -- the way the robot faces. The feet stand where the frame before put them,
    -- a moment before the foot lands, when it is ahead already.
    local m = self.node.world_matrix
    local facing = vec3(mat4.get(m, 1, 1), mat4.get(m, 1, 2), 0)
    local ahead = vec3.dot(foot.world_position - other.world_position, facing) > 0
    local turns = previous == nil or since > check.pause or previous ~= data
    self.heard = self.heard + 1
    if not ahead or not turns then
        self.misses = self.misses + 1
    end
    if self.heard >= check.footsteps then
        self.judged = true
        local text = string.format("%d of %d footsteps named the landing foot in turn", self.heard - self.misses,
            self.heard)
        if self.misses > check.misses then
            log.error("animation graph: " .. text)
        else
            log.info("animation graph: " .. text)
        end
    end
end

return footsteps
