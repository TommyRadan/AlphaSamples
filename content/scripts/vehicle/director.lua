-- The vehicle sample's director (projects/vehicle). It drives the scene's car
-- (the "car" node: a dynamic body with a vehicle component) round a course
-- of four straights joined by left turns, a row of bumps across the second
-- straight, steering after a point a little way along the course and
-- holding a speed for each stretch, and checks, lap after lap, that the car:
-- 1. accelerates from a standstill to cruising speed within a budget of
--    game time, holding its line;
-- 2. comes out of each turn heading along the next straight;
-- 3. crosses the bumps without losing its heading or its speed;
-- 4. brakes to a stop within a budget of time and distance, straight;
-- and that it stays upright all the while. A check that fails is an error,
-- so a smoke run with --fail-on-error fails on it; a run that ends before a
-- budget is spent fails nothing. After a stop the car waits a moment and
-- sets off on the next lap.
--
-- On an engine built without physics, whose scene loads the car's vehicle
-- as a placeholder, nothing moves.
local director = {
    properties = {
        cruise_speed = 15.0, -- metres per second on the straights
        corner_speed = 8.0, -- metres per second through the turns
        bump_speed = 9.0, -- metres per second over the bumps
        launch_speed = 12.0, -- metres per second the car must reach from a standstill
        launch_budget = 8.0, -- seconds of game time it has to reach it
        stop_budget = 5.0, -- seconds it has to stop once it brakes
        stop_distance = 30.0, -- metres it may roll once it brakes
        pause = 1.5, -- seconds it waits after a stop
    },
}

-- The course: a rectangle with rounded corners on the ground, driven
-- anticlockwise from the start, and the point the car steers after, how far
-- ahead along the course it is.
local half_length = 70.0
local half_width = 30.0
local corner_radius = 12.0
local start_x = -35.0
local spacing = 1.0
local lookahead_base = 5.0
local lookahead_per_speed = 0.45
-- How far ahead, in samples, a slower stretch already slows the car.
local slow_ahead = 25
-- How many samples into a straight the point the car steers after is when
-- the car's heading is checked: the car is then a few metres into it.
local heading_check_at = 20
-- Where on the last straight the car brakes: a few metres out of the last turn.
local brake_x = -(half_length - corner_radius) + 8.0
-- How far, in degrees, the car may head off a straight's direction there, and while braking.
local heading_slack = 10.0
local braking_heading_slack = 6.0
-- How far, in metres, it may stray from its line while it accelerates.
local line_slack = 1.5
-- The cosine of the largest tilt from upright the car may take: 35 degrees.
local min_upright = math.cos(math.rad(35.0))

local function wrap_angle(a)
    return (a + math.pi) % (2.0 * math.pi) - math.pi
end

local function heading_of(v)
    return math.atan(v.y, v.x)
end

-- The course as points a metre apart, each with the direction the course
-- runs there and what stretch it is on: "straight", "corner", "bumps" or
-- "home" (the last straight, where the car brakes).
local function build_course()
    local points = {}
    local function add(position, heading, stretch)
        points[#points + 1] = { position = position, heading = heading, stretch = stretch }
    end
    local function straight(from, to, stretch)
        local length = vec3.distance(from, to)
        local direction = vec3.normalize(to - from)
        local heading = heading_of(direction)
        local count = math.max(1, math.floor(length / spacing))
        for i = 0, count - 1 do
            add(from + direction * (i * length / count), heading, stretch)
        end
    end
    local function corner(center, from_angle)
        local count = math.max(1, math.floor(corner_radius * math.pi * 0.5 / spacing))
        for i = 0, count - 1 do
            local angle = from_angle + (i / count) * math.pi * 0.5
            add(center + vec3(math.cos(angle), math.sin(angle), 0) * corner_radius, angle + math.pi * 0.5, "corner")
        end
    end
    local inner_x = half_length - corner_radius
    local inner_y = half_width - corner_radius
    straight(vec3(start_x, -half_width, 0), vec3(inner_x, -half_width, 0), "straight")
    corner(vec3(inner_x, -inner_y, 0), -math.pi * 0.5)
    straight(vec3(half_length, -inner_y, 0), vec3(half_length, inner_y, 0), "bumps")
    corner(vec3(inner_x, inner_y, 0), 0.0)
    straight(vec3(inner_x, half_width, 0), vec3(-inner_x, half_width, 0), "straight")
    corner(vec3(-inner_x, inner_y, 0), math.pi * 0.5)
    straight(vec3(-half_length, inner_y, 0), vec3(-half_length, -inner_y, 0), "straight")
    corner(vec3(-inner_x, -inner_y, 0), math.pi)
    straight(vec3(-inner_x, -half_width, 0), vec3(start_x, -half_width, 0), "home")
    return points
end

function director:on_start()
    self.course = build_course()
    self.time = 0
    self.lap = 0
    self.phase = "failed"
    local car = self.node:scene():find("car")
    local vehicle = car and car:get_component("vehicle")
    if vehicle == nil or physics == nil then
        log.info("vehicle: the engine has no physics; the scene is built but nothing moves")
        return
    end
    self.car = car
    self.vehicle = vehicle
    self.index = 1
    self.stretch = self.course[1].stretch
    self:start_lap()
end

function director:point(index)
    return self.course[(index - 1) % #self.course + 1]
end

function director:enter(phase)
    self.phase = phase
    self.since = self.time
end

function director:fail(what)
    log.error("vehicle: lap " .. self.lap .. ": " .. what)
    self.phase = "failed"
end

function director:start_lap()
    self.lap = self.lap + 1
    self.max_pitch = 0
    self.launch_time = nil
    self:enter("launch")
end

-- The car's heading off @p expected, in degrees.
function director:heading_error(expected)
    return math.deg(math.abs(wrap_angle(heading_of(self.car.forward) - expected)))
end

-- The speed the car aims for: the slowest of the stretches just ahead.
function director:target_speed()
    local speed = self.cruise_speed
    for offset = 0, slow_ahead do
        local stretch = self:point(self.index + offset).stretch
        if stretch == "corner" then
            speed = math.min(speed, self.corner_speed)
        elseif stretch == "bumps" then
            speed = math.min(speed, self.bump_speed)
        end
    end
    return speed
end

-- Moves the point the car steers after along the course as the car comes
-- near it, and notes each stretch the car enters.
function director:follow()
    local position = self.car.world_position
    local lookahead = lookahead_base + lookahead_per_speed * math.max(0, self.vehicle:forward_speed())
    local guard = 0
    while guard < #self.course do
        local point = self:point(self.index)
        local dx = point.position.x - position.x
        local dy = point.position.y - position.y
        if dx * dx + dy * dy > lookahead * lookahead then
            break
        end
        self.index = self.index + 1
        guard = guard + 1
        if point.stretch ~= self.stretch then
            self.stretch = point.stretch
            self.stretch_start = self.index
        end
        if point.stretch ~= "corner" and self.stretch_start ~= nil and self.index - self.stretch_start ==
                heading_check_at then
            self:check_heading(point)
        end
    end
end

-- Coming out of a turn: the car heads along the straight.
function director:check_heading(point)
    if self.phase ~= "lap" then
        return
    end
    local off = self:heading_error(point.heading)
    if off > heading_slack then
        self:fail(string.format("the car came out of the turn %.1f degrees off the straight", off))
    elseif point.stretch == "bumps" then
        self:enter("bumps")
    end
end

-- Steering after the point ahead: the wheel turned by how far off the car heads, right for a point on its right.
function director:steering()
    local target = self:point(self.index).position
    local position = self.car.world_position
    local wanted = math.atan(target.y - position.y, target.x - position.x)
    local off = wrap_angle(wanted - heading_of(self.car.forward))
    return math.max(-1.0, math.min(1.0, -1.8 * off))
end

function director:drive(target_speed)
    local speed = self.vehicle:forward_speed()
    local throttle = 0.0
    local brake = 0.0
    if speed < target_speed then
        throttle = math.min(1.0, 0.2 + 0.4 * (target_speed - speed))
    elseif speed > target_speed + 1.0 then
        brake = math.min(1.0, 0.25 * (speed - target_speed))
    end
    self.vehicle:set_input(throttle, self:steering(), brake, 0.0)
end

function director:on_fixed_update(dt)
    if self.car == nil then
        return
    end
    self.time = self.time + dt
    self:follow()

    local up = self.car.up
    if self.phase ~= "failed" and up.z < min_upright then
        self:fail(string.format("the car tipped %.0f degrees from upright", math.deg(math.acos(up.z))))
    end

    local phase = self.phase
    local speed = self.vehicle:forward_speed()
    if phase == "failed" then
        self.vehicle:set_input(0.0, 0.0, 1.0, 0.0)
    elseif phase == "launch" then
        self:drive(self:target_speed())
        if speed >= self.launch_speed then
            self.launch_time = self.time - self.since
            local off = self:heading_error(0.0)
            local stray = math.abs(self.car.world_position.y + half_width)
            if off > heading_slack or stray > line_slack then
                self:fail(string.format("the car left its line accelerating: %.1f degrees and %.2f m off", off, stray))
            else
                self:enter("lap")
            end
        elseif self.time - self.since > self.launch_budget then
            self:fail(string.format("the car reached %.1f m/s, not %.1f, within %.0f s", speed, self.launch_speed,
                self.launch_budget))
        end
    elseif phase == "lap" or phase == "bumps" then
        self:drive(self:target_speed())
        if phase == "bumps" then
            local forward = self.car.forward
            self.max_pitch = math.max(self.max_pitch, math.deg(math.abs(math.asin(forward.z))))
            if self.stretch ~= "bumps" then
                if speed < self.bump_speed * 0.5 then
                    self:fail(string.format("the car slowed to %.1f m/s over the bumps", speed))
                else
                    self:enter("lap")
                end
            end
        end
        if self.stretch == "home" and self.car.world_position.x > brake_x then
            self.brake_from = self.car.world_position
            self:enter("brake")
        end
    elseif phase == "brake" then
        self.vehicle:set_input(0.0, self:steering(), 1.0, 0.0)
        local rolled = vec3.distance(self.car.world_position, self.brake_from)
        if math.abs(speed) < 0.2 then
            local off = self:heading_error(0.0)
            if rolled > self.stop_distance then
                self:fail(string.format("the car rolled %.1f m braking, more than %.0f", rolled, self.stop_distance))
            elseif off > braking_heading_slack then
                self:fail(string.format("the car stopped %.1f degrees off the straight", off))
            else
                log.info(string.format("vehicle: lap %d: %.1f m/s in %.1f s, over the bumps pitching up to %.1f "
                    .. "degrees, stopped in %.1f m", self.lap, self.launch_speed, self.launch_time, self.max_pitch,
                    rolled))
                self:enter("stopped")
            end
        elseif self.time - self.since > self.stop_budget then
            self:fail(string.format("the car was still at %.1f m/s %.0f s after braking", speed, self.stop_budget))
        end
    elseif phase == "stopped" then
        self.vehicle:set_input(0.0, 0.0, 1.0, 0.0)
        if self.time - self.since > self.pause then
            self:start_lap()
        end
    end
end

return director
