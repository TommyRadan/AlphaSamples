-- GPU particles: builds a campfire at night under its node (the particles
-- demo, projects/particles, runs it). The fire is one particle effect,
-- particles/campfire.particles.json, of three emitters that keep about a
-- hundred thousand particles alive between them:
--
--  * flames: additive billboards playing a flipbook over their life,
--    rising on a curl-noise flow and fading softly where they meet the logs;
--  * smoke: alpha-blended puffs, sorted back to front and lit by the fire's
--    light, growing as they drift up;
--  * sparks: stretched along their motion, falling under gravity and
--    bouncing off the ground and the stones (the scene's depth).
--
-- The script drives the effect's "intensity" parameter, which scales the
-- flames' and sparks' rate and the flames' speed, and flickers the fire's
-- light with it. Every few seconds it plays a one-shot burst of blue sparks
-- (particles/spark_burst.particles.json) somewhere around the fire and
-- checks that the burst stops spawning after its cycle and that its last
-- particle is gone within its lifetime; a check that fails is an error, so
-- a smoke run fails on it.
local particles_demo = {
    properties = {
        burst_interval = 3.0, -- seconds between the bursts
    },
}

local campfire = "particles/campfire.particles.json"
local spark_burst = "particles/spark_burst.particles.json"

-- The burst's cycle and its particles' longest life, from its effect file,
-- with a margin for the frame a check lands on.
local burst_cycle = 0.2
local burst_longest_life = 1.6
local check_margin = 0.5

local function paint(r, g, b, roughness)
    local material = materials.create("standard")
    material:set("base_color", vec3(r / 255, g / 255, b / 255))
    material:set("roughness", roughness)
    material:set("metalness", 0)
    return material
end

function particles_demo:on_start()
    local scene = self.node:scene()
    local root = self.node

    local ground = scene:create_node("ground", root)
    ground:add_component("mesh", {
        mesh = assets.mesh("plane:30x30:1x1:position_uv_normal_tangent"),
        material = paint(70, 66, 60, 0.9),
    })

    -- A ring of stones and two crossed logs under the fire.
    local stone_material = paint(110, 108, 104, 0.8)
    for i = 0, 9 do
        local angle = i * math.pi * 2 / 10
        local stone = scene:create_node("stone", root)
        stone.position = vec3(math.cos(angle) * 1.1, math.sin(angle) * 1.1, 0.12)
        stone.scale = vec3(0.18 + (i % 3) * 0.03, 0.16, 0.13)
        stone:add_component("mesh", {
            mesh = assets.mesh("sphere:12x16:position_uv_normal_tangent"),
            material = stone_material,
        })
    end
    local log_material = paint(60, 40, 25, 0.85)
    for i = 0, 1 do
        local log = scene:create_node("log", root)
        log.position = vec3(0, 0, 0.12)
        log.euler = vec3(0, 0, i * math.pi / 2 + 0.4)
        log:add_component("mesh", {
            mesh = assets.mesh("box:1.4x0.22x0.22:1x1x1:position_uv_normal_tangent"),
            material = log_material,
        })
    end

    -- A dim night, lit by the fire.
    scene:create_node("ambient", root):add_component("light", { kind = "ambient", intensity = 0.05 })
    local moon = scene:create_node("moon", root)
    moon.position = vec3(-6, 8, 12)
    moon:look_at(vec3(0, 0, 0))
    moon:add_component("light", { kind = "directional", color = vec3(0.5, 0.6, 1.0), intensity = 0.15 })
    self.glow = scene:create_node("fire_light", root)
    self.glow.position = vec3(0, 0, 0.8)
    self.glow:add_component("light", { kind = "point", color = vec3(1.0, 0.55, 0.2), intensity = 30, range = 14 })

    self.fire = scene:create_node("campfire", root)
    self.fire.position = vec3(0, 0, 0.2)
    self.fire:add_component("particles", { effect = campfire })

    self.burst = scene:create_node("spark_burst", root)
    self.burst:add_component("particles", { effect = spark_burst, auto_play = false })

    self.time = 0
    self.next_burst = 1.0
    self.bursts = 0
end

-- Moves the burst somewhere around the fire; it plays on the next frame,
-- once the renderer has the node where it now is (new particles spawn
-- along the node's motion over the frame, so playing as it jumps would
-- string the burst out along the jump).
function particles_demo:place_burst()
    local angle = self.bursts * 2.39996
    self.burst.position = vec3(math.cos(angle) * 2.5, math.sin(angle) * 2.5, 1.5)
    self.burst_placed = true
end

function particles_demo:play_burst()
    self.burst:particles():play()
    self.bursts = self.bursts + 1
    self.burst_started = self.time
    self.burst_stopped_checked = false
    self.burst_gone_checked = false
end

-- Checks that the latest burst stopped spawning after its cycle and that
-- its particles died out within their lifetime.
function particles_demo:check_burst()
    if not self.burst_started then
        return
    end
    local since = self.time - self.burst_started
    local burst = self.burst:particles()
    if not self.burst_stopped_checked and since > burst_cycle + check_margin then
        self.burst_stopped_checked = true
        if burst:is_playing() then
            log.error("particles: the spark burst still spawns " .. since .. " s after it played")
        end
    end
    if not self.burst_gone_checked and since > burst_cycle + burst_longest_life + check_margin then
        self.burst_gone_checked = true
        if burst:is_alive() then
            log.error("particles: the spark burst's particles outlive their lifetime")
        elseif self.bursts == 1 then
            log.info("particles: the first spark burst played and died out")
        end
    end
end

function particles_demo:on_update(dt)
    self.time = self.time + dt

    -- The fire breathes: its intensity, and the light with it.
    local intensity = 1.0 + 0.2 * math.sin(self.time * 1.7) + 0.08 * math.sin(self.time * 5.3)
    local fire = self.fire:particles()
    fire:set_parameter("intensity", intensity)
    self.glow:light().intensity = 30 * intensity + 6 * math.sin(self.time * 23.0)
    if not fire:is_playing() and not self.reported_stop then
        self.reported_stop = true
        log.error("particles: the campfire stopped playing")
    end

    self:check_burst()
    if self.burst_placed then
        self.burst_placed = false
        self:play_burst()
    elseif self.time >= self.next_burst then
        self.next_burst = self.time + self.burst_interval
        self:place_burst()
    end
end

return particles_demo
