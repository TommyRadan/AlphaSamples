-- The destruction sample's director (projects/destruction). It builds the
-- ground and three walls, each a destructible whose fracture asset
-- (physics/wall.fracture.json) the cook cuts into its pieces, and throws a
-- ball at each wall in turn:
--
-- - a wall the ball meets hard enough breaks: it goes, and its pieces fly
--   on from where the ball hit, fall and settle on the ground;
-- - the engine's debris pool takes the pieces back once their lifetime is
--   up, and the director makes the wall whole again for the next round,
--   whose break puts the pool's pieces back in.
--
-- The director checks each round within a budget of game time: the wall
-- breaks once hit, its pieces lie on the ground in front of it, and none is
-- left there once their lifetime is up. A failed check is an error, so a
-- smoke run with --fail-on-error fails on it; a run that ends before a
-- budget is spent fails nothing. Its clock runs on the fixed steps, the
-- time the physics and the debris pool's lifetimes advance by, so frames
-- too slow for every step to run delay its checks with them.
--
-- On an engine built without physics the walls only stand.
local director = {
    properties = {
        ball_speed = 16.0, -- metres per second
        ball_mass = 6.0, -- kilograms
        break_impulse = 60.0, -- newton seconds that break a wall
        debris_lifetime = 5.0, -- seconds each piece lasts
        pause = 1.0, -- seconds between one round and the next ball
    },
}

local wall_mesh = "box:0.3x4x3:1x1x1:position_uv_normal_tangent"
local wall_x = -1.0
local wall_ys = { -7.0, 0.0, 7.0 }
local ball_radius = 0.25

-- The checks' limits.
local check = {
    -- Seconds from a throw for the wall to break.
    break_within = 1.5,
    -- Seconds from the break for the pieces to be looked for on the ground.
    settle_after = 3.0,
    -- Seconds past the pieces' lifetime for them to be gone.
    clean_slack = 0.5,
}

local function painted(color, roughness)
    local paint = materials.create("standard")
    paint:set("base_color", color)
    paint:set("roughness", roughness)
    return paint
end

function director:on_start()
    self.time = 0
    self.failed = {}
    self.walls = {}
    self.has_physics = physics ~= nil
    local scene = self.node:scene()

    local ground = scene:create_node("ground", self.node)
    ground.position = vec3(0, 0, -0.5)
    ground:add_component("mesh", {
        mesh = assets.mesh("box:40x40x1:1x1x1:position_uv_normal_tangent"),
        material = painted(vec3(0.6, 0.62, 0.64), 0.9),
    })
    self.ball_paint = painted(vec3(0.15, 0.35, 0.95), 0.35)
    self.ball_mesh = assets.mesh("sphere:32x64:position_uv_normal_tangent")
    local brick = painted(vec3(0.72, 0.36, 0.24), 0.8)

    for i, y in ipairs(wall_ys) do
        local wall = scene:create_node("wall_" .. i, self.node)
        wall.position = vec3(wall_x, y, 1.5)
        wall:add_component("mesh", { mesh = assets.mesh(wall_mesh), material = brick })
        self.walls[i] = { node = wall, phase = "waiting", since = 0, round = 0 }
    end
    if not self.has_physics then
        log.info("destruction: the engine has no physics; the walls only stand")
        return
    end
    ground:add_component("collider", {})
    for _, wall in ipairs(self.walls) do
        wall.node:add_component("collider", {})
        wall.node:add_component("destructible", {
            fracture = "physics/wall.fracture.json",
            break_impulse = self.break_impulse,
            debris_lifetime = self.debris_lifetime,
        })
        wall.body = wall.node:destructible()
        if wall.body == nil or wall.body.pieces == 0 then
            self:fail("fracture", wall.node.name .. " has no fracture to break into")
            wall.phase = "failed"
        end
    end
    self.current = 1
    self.walls[1].since = 0
end

-- Logs message as an error, once per kind of failure, so a smoke run fails
-- without the log flooding.
function director:fail(kind, message)
    if not self.failed[kind] then
        self.failed[kind] = true
        log.error("destruction: " .. message)
    end
end

function director:enter(wall, phase)
    wall.phase = phase
    wall.since = self.time
end

-- Throws a ball at the wall's face, level, from the camera's side.
function director:throw(wall)
    local ball = self.node:scene():create_node("ball", self.node)
    ball.position = vec3(wall_x + 4.0, wall.node.position.y + 0.4, 1.7)
    ball.scale = vec3(ball_radius * 2, ball_radius * 2, ball_radius * 2)
    ball:add_component("mesh", { mesh = self.ball_mesh, material = self.ball_paint })
    ball:add_component("collider", { shape = "sphere" })
    ball:add_component("rigidbody", {
        type = "dynamic",
        mass = self.ball_mass,
        gravity_scale = 0.0,
        linear_velocity = vec3(-self.ball_speed, 0, 0),
    })
    wall.ball = ball
end

-- The pieces of the wall's last break lying around where it stood: the
-- debris nodes the box over its place and in front of it overlaps.
function director:pieces_near(wall)
    local around = vec3(wall_x - 2.0, wall.node.position.y, 1.5)
    local count = 0
    for _, node in ipairs(physics.overlap_box(around, vec3(4.0, 3.4, 3.0), quat(1, 0, 0, 0))) do
        if node.name == "debris" then
            count = count + 1
        end
    end
    return count
end

function director:step(wall)
    local elapsed = self.time - wall.since
    if wall.phase == "waiting" then
        if elapsed >= self.pause then
            self:throw(wall)
            self:enter(wall, "thrown")
        end
    elseif wall.phase == "thrown" then
        if wall.body.broken and not wall.node.active then
            self:enter(wall, "broken")
        elseif elapsed > check.break_within then
            self:fail("break", wall.node.name .. " did not break within " .. check.break_within .. " s of the throw")
            wall.phase = "failed"
        end
    elseif wall.phase == "broken" then
        if elapsed >= check.settle_after then
            local count = self:pieces_near(wall)
            if count < wall.body.pieces / 2 then
                self:fail("settle", string.format("%s left %d pieces of %d on the ground once broken",
                    wall.node.name, count, wall.body.pieces))
            end
            wall.settled = count
            self:enter(wall, "settled")
        end
    elseif wall.phase == "settled" then
        if elapsed >= self.debris_lifetime - check.settle_after + check.clean_slack then
            local count = self:pieces_near(wall)
            if count > 0 then
                self:fail("clean", string.format("%s still has %d pieces on the ground past their lifetime",
                    wall.node.name, count))
            end
            wall.round = wall.round + 1
            log.info(string.format("destruction: %s broke into %d pieces, %d settled and were cleaned up (round %d)",
                wall.node.name, wall.body.pieces, wall.settled, wall.round))
            if wall.ball ~= nil then
                self.node:scene():destroy_node(wall.ball)
                wall.ball = nil
            end
            wall.body:restore()
            self.current = self.current % #self.walls + 1
            self:enter(self.walls[self.current], "waiting")
        end
    end
end

function director:on_fixed_update(dt)
    self.time = self.time + dt
    if not self.has_physics then
        return
    end
    local wall = self.walls[self.current]
    if wall ~= nil and wall.phase ~= "failed" then
        self:step(wall)
    end
end

return director
