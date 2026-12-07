-- Builds the soft bodies demo (projects/soft_bodies) under its node and runs it:
--
-- - a flag on a pole, a plane of 32 x 20 quads pinned along the pole's
--   edge, flying in a gusting wind;
-- - a curtain hung from a rail, a plane pinned along its top edge, that a
--   ball is thrown into every few seconds;
-- - a ball of a soft body, a closed sphere held round by the pressure of
--   the gas inside it, dropped onto the ground every few seconds;
-- - the robot (models/robot/robot.gltf, walking on the animation graph of
--   the animation graph sample) walking round a circle in a cape: a plane
--   skinned to its spine, its top edge held on the robot's shoulders and its
--   hem free to swing half a metre, kept off the robot's back.
--
-- What the soft bodies promise is checked every quarter of a second, and a
-- broken promise is an error, so a smoke run fails: no particle further
-- from the pole than the flag is wide, the curtain's top edge on its rail
-- and nothing of it further below the rail than it is tall, the ball on the
-- ground and round, the cape behind the robot and within reach of its
-- spine. Every few seconds the script logs how far the flag reaches from
-- the pole, how tall the ball stands and how far the cape streams out.
--
-- On an engine built without physics, which binds no physics table, the
-- scene is built all the same and nothing moves.
local director = {
    properties = {
        period = 4.0, -- seconds of game time between throws and drops
        wind = 7.0, -- metres per second the wind blows at
    },
}

local pole_position = vec3(0.0, -3.0, 0.0)
local pole_height = 4.0
local flag_width = 2.0
local flag_height = 1.25
local rail_position = vec3(2.0, 2.0, 3.5)
local curtain_width = 2.0
local curtain_height = 2.5
local ball_drop = vec3(-2.0, 3.0, 4.0)
local ball_radius = 0.5
local walk_centre = vec3(-4.0, -1.5, 0.0)
local walk_radius = 1.5
local walk_speed = 1.5 -- metres per second: the robot graph's walk
local cape_width = 0.6
local cape_height = 1.0

-- How far past what it promises, in metres, a soft body may stretch before it counts as broken.
local slack = 0.1

local function painted(color, roughness)
    local paint = materials.create("standard")
    paint:set("base_color", color)
    paint:set("roughness", roughness)
    return paint
end

local function box_mesh(x, y, z)
    return assets.mesh(string.format("box:%gx%gx%g:1x1x1:position_uv_normal_tangent", x, y, z))
end

local function plane_mesh(width, height, columns, rows)
    return assets.mesh(string.format("plane:%gx%g:%dx%d:position_uv_normal_tangent", width, height, columns, rows))
end

function director:on_start()
    self.has_physics = physics ~= nil
    if not self.has_physics then
        log.info("soft_bodies: the engine has no physics; the scene is built but nothing moves")
    end
    local scene = self.node:scene()

    local camera = scene:find("camera")
    if camera ~= nil then
        camera.rotation = quat.look_at(vec3(0.5, 0.0, 2.0) - camera.position, vec3.world_up())
    end

    local ground = scene:create_node("ground", self.node)
    ground.position = vec3(0.0, 0.0, -0.5)
    ground:add_component("mesh", { mesh = box_mesh(30.0, 30.0, 1.0), material = painted(vec3(0.35, 0.38, 0.33), 0.9) })
    ground:add_component("collider", {})
    local metal = painted(vec3(0.6, 0.6, 0.62), 0.35)

    -- The flag: a plane stood up in the XZ plane (its +Y turned to the world's +Z), its -X edge on the pole.
    local pole = scene:create_node("flag_pole", self.node)
    pole.position = pole_position + vec3(0.0, 0.0, pole_height * 0.5)
    pole:add_component("mesh", { mesh = box_mesh(0.08, 0.08, pole_height), material = metal })
    pole:add_component("collider", {})
    self.flag_top = pole_position.z + pole_height
    self.flag = scene:create_node("flag", self.node)
    self.flag.position = pole_position + vec3(flag_width * 0.5 + 0.05, 0.0, pole_height - flag_height * 0.5)
    self.flag.rotation = quat.from_basis(vec3(1.0, 0.0, 0.0), vec3(0.0, 0.0, 1.0), vec3(0.0, -1.0, 0.0))
    self.flag:add_component("mesh", { mesh = plane_mesh(flag_width, flag_height, 32, 20),
                                      material = painted(vec3(0.75, 0.08, 0.1), 0.8) })
    self.flag:add_component("soft_body", {
        pin = "min_x",
        mass = 0.4,
        stretch_compliance = 1.0e-5,
        shear_compliance = 1.0e-5,
        wind = vec3(self.wind, self.wind * 0.35, 0.0),
        wind_turbulence = 0.6,
    })

    -- The curtain: a plane stood up in the YZ plane, facing the throws along +X, hung by its top edge from a rail.
    local rail = scene:create_node("curtain_rail", self.node)
    rail.position = rail_position + vec3(0.0, 0.0, 0.05)
    rail:add_component("mesh", { mesh = box_mesh(0.06, curtain_width + 0.4, 0.06), material = metal })
    self.curtain = scene:create_node("curtain", self.node)
    self.curtain.position = rail_position - vec3(0.0, 0.0, curtain_height * 0.5)
    self.curtain.rotation = quat.from_basis(vec3(0.0, 1.0, 0.0), vec3(0.0, 0.0, 1.0), vec3(1.0, 0.0, 0.0))
    self.curtain:add_component("mesh", { mesh = plane_mesh(curtain_width, curtain_height, 24, 30),
                                         material = painted(vec3(0.2, 0.3, 0.7), 0.9) })
    self.curtain:add_component("soft_body", {
        pin = "max_y",
        mass = 1.5,
        stretch_compliance = 1.0e-5,
        shear_compliance = 1.0e-5,
        linear_damping = 0.3,
        vertex_radius = 0.02,
    })

    -- The ball: a closed sphere, nothing pinned, held round by its pressure.
    self.ball = scene:create_node("soft_ball", self.node)
    self.ball.position = ball_drop
    self.ball.scale = vec3(ball_radius, ball_radius, ball_radius)
    self.ball:add_component("mesh", { mesh = assets.mesh("sphere:12x24:position_uv_normal_tangent"),
                                      material = painted(vec3(0.95, 0.7, 0.1), 0.4) })
    self.ball:add_component("soft_body", {
        pin = "none",
        mass = 1.0,
        pressure = 300.0,
        bend = "none",
        double_sided = false,
        restitution = 0.2,
        friction = 0.6,
    })

    -- The robot: its model spawned under its node, which this script walks round a circle while the animation
    -- graph walks in place; the cape goes on once the model is there.
    self.robot = scene:create_node("robot", self.node)
    self.walk_angle = 0
    self:place_robot()
    self.robot:add_model(assets.model("models/robot/robot.gltf"), function(min)
        if min then
            self:dress_robot()
        end
    end)

    self.throw_material = painted(vec3(0.15, 0.15, 0.15), 0.3)
    self.thrown = nil
    self.elapsed = 0
    self.since_check = 0
    self.since_round = 0
    self.round = 0
    self.flag_reach = 0
    self.ball_lowest = math.huge
    self.failed = {}
end

-- Puts the robot on its circle at the current angle, facing the way it walks.
function director:place_robot()
    local a = self.walk_angle
    self.robot.position = walk_centre + vec3(math.cos(a), math.sin(a), 0.0) * walk_radius
    self.robot.rotation = quat.from_euler(vec3(0.0, 0.0, a + math.pi * 0.5))
end

-- Once the robot has spawned: it walks on its animation graph, and a cape hangs from its shoulders behind it,
-- skinned to its spine.
function director:dress_robot()
    local hips = self.robot:find("hips")
    local animator = hips ~= nil and hips:get_component("animator") or nil
    if animator == nil then
        log.error("soft_bodies: the robot model has no animator on its hips")
        return
    end
    animator:set_graph("animation/robot.animgraph.json")
    animator:set_float("speed", walk_speed)
    local head = self.robot:find("head")
    local shoulders = head.world_position.z - self.robot.world_position.z - 0.15
    self.cape = self.node:scene():create_node("cape", self.robot)
    -- The plane stood up across the robot's back (its -X side), its front facing away from the robot.
    self.cape.position = vec3(-0.22, 0.0, shoulders - cape_height * 0.5)
    self.cape.rotation = quat.from_basis(vec3(0.0, -1.0, 0.0), vec3(0.0, 0.0, 1.0), vec3(-1.0, 0.0, 0.0))
    self.cape:add_component("mesh", { mesh = plane_mesh(cape_width, cape_height, 12, 20),
                                      material = painted(vec3(0.45, 0.1, 0.5), 0.85) })
    self.cape:add_component("soft_body", {
        pin = "max_y",
        mass = 0.5,
        stretch_compliance = 1.0e-5,
        shear_compliance = 1.0e-5,
        skin_joint = "spine",
        skin_max_distance = 0.5,
        back_stop_distance = 0.03,
        back_stop_radius = 1.0,
    })
end

-- Logs @p message as an error, once per kind of failure, so a broken soft body fails a smoke run without
-- flooding the log.
function director:fail(kind, message)
    if not self.failed[kind] then
        self.failed[kind] = true
        log.error("soft_bodies: " .. message)
    end
end

-- Each particle of @p node's soft body, as a list of world positions; nil while it is not simulated.
local function particles(node)
    local body = node:soft_body()
    if body == nil or not body.simulated then
        return nil
    end
    local out = {}
    for i = 1, body.particle_count do
        out[i] = body:particle_position(i)
    end
    return out
end

local function finite(v)
    return v.x == v.x and v.y == v.y and v.z == v.z and math.abs(v.x) < 1.0e6 and math.abs(v.y) < 1.0e6
        and math.abs(v.z) < 1.0e6
end

function director:check()
    -- The flag: every particle within a flag's width of the pole, the segment its pinned edge lies on.
    local flag = particles(self.flag)
    if flag ~= nil then
        local reach = 0
        for _, p in ipairs(flag) do
            if not finite(p) then
                self:fail("flag_finite", "a particle of the flag is not finite")
                break
            end
            local z = math.max(self.flag_top - flag_height, math.min(self.flag_top, p.z))
            local from_pole = vec3.distance(p, vec3(pole_position.x, pole_position.y, z))
            reach = reach + from_pole
            if from_pole > flag_width + slack then
                self:fail("flag", string.format("a particle of the flag is %.2f m from its pole, which it is %.1f m wide",
                                                from_pole, flag_width))
            end
        end
        self.flag_reach = reach / #flag
    end

    -- The curtain: its top edge on the rail, and nothing further below it than the curtain is tall.
    local curtain = particles(self.curtain)
    if curtain ~= nil then
        for _, p in ipairs(curtain) do
            if not finite(p) then
                self:fail("curtain_finite", "a particle of the curtain is not finite")
                break
            end
            if p.z > rail_position.z + slack or p.z < rail_position.z - curtain_height - slack then
                self:fail("curtain", string.format("a particle of the curtain is at %.2f m, outside %.2f to %.2f",
                                                   p.z, rail_position.z - curtain_height, rail_position.z))
            end
        end
    end

    -- The cape: behind the robot's back, and no further from its shoulders than it is long.
    local cape = self.cape ~= nil and particles(self.cape) or nil
    if cape ~= nil and self.cape:soft_body().skinned then
        local a = self.walk_angle
        local forward = vec3(-math.sin(a), math.cos(a), 0.0)
        local base = self.robot.world_position
        local out = 0
        for _, p in ipairs(cape) do
            if not finite(p) then
                self:fail("cape_finite", "a particle of the cape is not finite")
                break
            end
            local ahead = vec3.dot(p - base, forward)
            out = math.max(out, -ahead)
            if ahead > 0.1 then
                self:fail("cape_front", string.format("a particle of the cape is %.2f m in front of the robot", ahead))
            end
            if math.abs(vec3.dot(p - base, vec3(math.cos(a), math.sin(a), 0.0))) > cape_width + 0.3 then
                self:fail("cape_side", "a particle of the cape is further to the robot's side than the cape is wide")
            end
        end
        self.cape_out = out
    end

    -- The ball: never through the ground, and round when it rests on it.
    local ball = particles(self.ball)
    if ball ~= nil then
        local low, high = math.huge, -math.huge
        for _, p in ipairs(ball) do
            if not finite(p) then
                self:fail("ball_finite", "a particle of the ball is not finite")
                return
            end
            low = math.min(low, p.z)
            high = math.max(high, p.z)
        end
        self.ball_lowest = math.min(self.ball_lowest, low)
        self.ball_height = high - low
        if low < -slack then
            self:fail("ball_ground", string.format("the ball is %.2f m into the ground", -low))
        end
        if self.since_round > 2.5 and high - low < ball_radius * 2.0 * 0.6 then
            self:fail("ball_round", string.format("the ball stands %.2f m tall on the ground, %.2f m across",
                                                  high - low, ball_radius * 2.0))
        end
    end
end

-- Throws a ball at the curtain and drops the soft ball again.
function director:next_round()
    self.round = self.round + 1
    self.since_round = 0
    log.info(string.format("soft_bodies: round %d: the flag reaches %.2f m from its pole on average, the ball stood %.2f m tall, the cape streams %.2f m behind the robot",
                           self.round, self.flag_reach, self.ball_height or 0, self.cape_out or 0))
    local scene = self.node:scene()
    if self.thrown ~= nil then
        scene:destroy_node(self.thrown)
    end
    self.thrown = scene:create_node("thrown_ball", self.node)
    local from = rail_position + vec3(-4.0, (self.round % 2 == 0) and 0.5 or -0.5, -1.0)
    self.thrown.position = from
    self.thrown.scale = vec3(0.25, 0.25, 0.25)
    self.thrown:add_component("mesh", { mesh = assets.mesh("sphere:16x32:position_uv_normal_tangent"),
                                        material = self.throw_material })
    self.thrown:add_component("collider", { shape = "sphere", fit_to_mesh = false, radius = 0.25 })
    self.thrown:add_component("rigidbody", { type = "dynamic", mass = 2 })
    self.thrown:rigidbody().linear_velocity = vec3(9.0, 0.0, 3.0)

    self.ball.position = ball_drop
    self.ball:soft_body():rebuild()
end

function director:on_fixed_update(dt)
    if not self.has_physics then
        return
    end
    self.elapsed = self.elapsed + dt
    self.walk_angle = self.walk_angle + walk_speed / walk_radius * dt
    self:place_robot()
    self.since_check = self.since_check + dt
    self.since_round = self.since_round + dt
    if self.since_check >= 0.25 then
        self.since_check = 0
        self:check()
    end
    if self.since_round >= self.period then
        self:next_round()
    end
end

return director
