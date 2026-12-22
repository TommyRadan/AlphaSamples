-- The open world demo's director (projects/open_world): it takes a journey
-- through a world of 16 by 16 km that streams around it, and checks the
-- world as it goes. The world's origin is its south-west corner, so all of
-- the journey is more than 11 km from it.
--
-- 1. The car (the vehicle sample's) drives the main road to a village,
--    steering after a point a little way along it.
-- 2. It stops at the village's edge, and a character walks on into the
--    village.
-- 3. Night falls: the day's data layer goes and the night's comes in, the
--    lamps along the streets.
-- 4. Couriers, navigation agents with a streaming source each, run between
--    that village and the next, across the cells' borders, half of them
--    each way.
--
-- Its checks, each an error when it fails, so a smoke run with
-- --fail-on-error fails on it:
--  * a cell within reach of a source is loaded within hole_frames frames;
--  * no grid ever holds more cells than its limit, nor the world more than its
--    own;
--  * the ground beyond reach is drawn by its HLODs: each cell out to the
--    world's hlod_distance by its own, and further out at least as many of
--    the coarser levels' nodes as cover the land there;
--  * the car keeps to the road, on the ground and upright, and arrives;
--  * the walker stays on the ground and arrives;
--  * the data layers settle, and the lamps are in;
--  * the couriers arrive, having crossed borders of both grids.
-- Each stretch has a budget of game time, so a car that stops, a walker that
-- is stuck or a courier that never arrives fails as well. A run that ends
-- before the journey does says so by lacking the line "open world: the
-- journey's checks passed", which the runs under scripts/open_world.py need.
--
-- The generator (scripts/generate_open_world_content.py) puts the road, the
-- villages, the car, the walker and the couriers in the startup scene, and
-- gives this script the limits and distances of the world file it writes.
-- ALPHAENGINE_OPEN_WORLD_DRIVE, metres, keeps only that much of the end of
-- the drive, for a shorter run with the same checks; with
-- ALPHAENGINE_OPEN_WORLD_QUIT set, the end of the journey, or its failure,
-- quits the engine.
local director = {
    properties = {
        world = "worlds/open_world.world.json",
        cruise_speed = 28.0, -- metres per second on the road
        corner_pull = 3.0, -- metres per second squared across the road the car's speed allows in a bend
        stop_short = 120.0, -- metres before the drive's end the car stops and the walker sets off
        walk_speed = 5.0, -- metres per second
        courier_speed = 10.0, -- metres per second, the couriers' agents'
        road_half = 4.0, -- metres from its middle to its edge
        hole_frames = 40, -- the most frames a cell within reach may stay out, or a region beyond it undrawn
        settle_frames = 600, -- the most frames the world may take to load around the start, or a layer to settle
        drive_from = 20.0, -- metres along the road the car may set off at the earliest
        -- Of the world file, from the generator.
        world_limit = 0,
        ground_limit = 0,
        props_limit = 0,
        ground_range = 0.0,
        props_range = 0.0,
        ground_cell = 0.0,
        props_cell = 0.0,
        unload_margin = 0.0,
        hlod_distance = 0.0,
        hlod_level1 = 0.0,
        hlod_level2 = 0.0,
        hlod_level3 = 0.0,
        min_lamps = 0, -- how many cells within reach of the walk's end hold lamps
        min_origin = 11000.0, -- metres from the world's origin the whole journey is beyond
    },
}

-- The cosine of the largest tilt from upright the car may take: 35 degrees.
local min_upright = math.cos(math.rad(35.0))

local function wrap_angle(a)
    return (a + math.pi) % (2.0 * math.pi) - math.pi
end

local function flat_distance(a, b)
    return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

-- The ground under (x, y) on the colliders' layer 0, below @p from, or nil where there is none.
local function ground(x, y, from)
    local hit = physics.raycast(vec3(x, y, from), vec3(0, 0, -1), 60.0, 1)
    return hit and hit.point.z or nil
end

function director:fail(what)
    self.failures = self.failures + 1
    log.error("open world: " .. what)
end

-- The points a node of the startup scene holds as its children, in order, with the distance along to each.
local function line_of(root)
    local points, along = {}, 0.0
    for _, child in ipairs(root:children()) do
        local at = child.position
        if #points > 0 then
            along = along + flat_distance(at, points[#points])
        end
        points[#points + 1] = { x = at.x, y = at.y, z = at.z, along = along }
    end
    return points
end

-- The point @p distance metres along @p points.
local function point_at(points, distance)
    for index = 2, #points do
        local a, b = points[index - 1], points[index]
        if b.along >= distance then
            local t = math.max(0.0, (distance - a.along) / (b.along - a.along))
            return { x = a.x + (b.x - a.x) * t, y = a.y + (b.y - a.y) * t, z = a.z + (b.z - a.z) * t }
        end
    end
    return points[#points]
end

-- Where @p position lies beside @p points, searched from segment @p from on: the segment, the distance along, the
-- distance to the middle and the road's height there.
local function beside(points, position, from)
    local best
    for index = math.max(2, from - 2), math.min(#points, from + 8) do
        local a, b = points[index - 1], points[index]
        local dx, dy = b.x - a.x, b.y - a.y
        local t = ((position.x - a.x) * dx + (position.y - a.y) * dy) / (dx * dx + dy * dy)
        t = math.max(0.0, math.min(1.0, t))
        local off = math.sqrt((position.x - a.x - dx * t) ^ 2 + (position.y - a.y - dy * t) ^ 2)
        if best == nil or off < best.off then
            best = { segment = index, off = off, along = a.along + (b.along - a.along) * t,
                     height = a.z + (b.z - a.z) * t }
        end
    end
    return best
end

function director:on_start()
    self.failures = 0
    self.frames = 0
    self.clock = 0.0
    self.phase = "failed"
    local scene = self.node:scene()
    local root = scene:find("drive")
    self.car, self.walker = scene:find("car"), scene:find("walker")
    self.home, self.away = scene:find("home"), scene:find("away")
    self.sun, self.ambient = scene:find("sun"), scene:find("ambient")
    self.cameras = { car = scene:find("car_camera"), walker = scene:find("walker_camera"),
                     courier = scene:find("courier_camera") }
    self.shown = "car"
    if root == nil or self.car == nil or self.walker == nil or self.home == nil or self.away == nil then
        self:fail("the startup scene lacks the road, the car, the walker or the villages")
        return
    end
    self.road = line_of(root)
    self.length = self.road[#self.road].along
    -- Where the car sets off: at the road's start, or nearer its end for a shorter run.
    local start = self.drive_from
    local wanted = tonumber(engine.environment("ALPHAENGINE_OPEN_WORLD_DRIVE") or "")
    if wanted ~= nil then
        start = math.max(start, self.length - self.stop_short - wanted)
    end
    self.start = start
    self.stop_at = self.length - self.stop_short
    local at, ahead = point_at(self.road, start), point_at(self.road, start + 10.0)
    self.car.position = vec3(at.x, at.y, at.z + 0.9)
    self.car.rotation = quat.from_euler(vec3(0, 0, math.atan(ahead.y - at.y, ahead.x - at.x)))
    self.car.active = false -- it would fall until the ground under it is in
    self.segment = 2 -- the stretch of the road the journey is on, by the index of its far end
    while self.road[self.segment].along < start do
        self.segment = self.segment + 1
    end
    self.farthest = 0.0

    self.couriers = {}
    for index = 1, 64 do
        local courier = scene:find("courier_" .. index)
        if courier == nil then
            break
        end
        self.couriers[index] = { node = courier, out = index % 2 == 1 }
        courier.active = false
    end

    -- What the streamer is held to, by grid.
    self.grids = {
        ground = { limit = self.ground_limit, range = self.ground_range, cell = self.ground_cell, peak = 0 },
        props = { limit = self.props_limit, range = self.props_range, cell = self.props_cell, peak = 0 },
    }
    self.level_far = { self.hlod_distance, self.hlod_level1, self.hlod_level2, self.hlod_level3 }
    self.waiting = {} -- frames each cell within reach has been out, by name
    self.undrawn = {} -- frames each cell beyond reach has been drawn by nothing, by name
    self.has_hlod = {} -- whether each cell has shown an HLOD, by name
    self.nodes = nil
    self.short = 0 -- frames in a row with fewer coarse nodes drawn than cover the land
    self.most_waited = 0
    self.least_nodes = math.huge
    self.nearest_origin = math.huge
    self.settled = {} -- the state each data layer last settled in, by name
    events.on("data_layer_streamed", function(event)
        self.settled[event.name] = event.state
        log.info(string.format("open world: the data layer %s settled %s", event.name, event.state))
    end)

    self:look(1)
    if not world.load(self.world) then
        self:fail("the world could not be loaded")
        return
    end
    self.source = world.add_source(self.car.position, 0.0, { priority = 1 })
    self.sources = { { x = at.x, y = at.y } }
    self:enter("settle")
end

function director:on_destroy()
    if self.source ~= nil then
        world.remove_source(self.source)
    end
end

function director:enter(phase)
    self.phase = phase
    self.since = self.clock
    self.since_frame = self.frames
    log.info(string.format("open world: %s from frame %d (%.1f s)", phase, self.frames, self.clock))
    if (phase == "done" or phase == "failed") and engine.environment("ALPHAENGINE_OPEN_WORLD_QUIT") ~= nil then
        engine.quit()
    end
end

-- Cuts to one of the cameras. Its script starts the frame after its node wakes and only then puts it behind what it
-- follows, so the camera before it stays in front until then.
function director:show(name)
    local before = self.cameras[self.shown]
    self.cameras[name].active = true
    self.shown = name
    before:get_component("camera").priority = 1
    self.leaving = { camera = before, since = self.frames }
end

function director:finish_cut()
    if self.leaving ~= nil and self.frames > self.leaving.since + 1 then
        self.leaving.camera.active = false
        self.leaving = nil
    end
end

-- The sky, the sun and the haze of day (1) or night (2).
function director:look(which)
    local day = which == 1
    local sun = self.sun:get_component("light")
    local ambient = self.ambient:get_component("light")
    local haze = day and vec3(0.55, 0.66, 0.8) or vec3(0.012, 0.018, 0.034)
    sun.color = day and vec3(1.0, 0.95, 0.86) or vec3(0.55, 0.68, 1.0)
    sun.intensity = day and 3.0 or 0.3
    ambient.intensity = day and 0.3 or 0.1
    render.set_environment(render.create_sky({
        face_size = 128,
        sun_direction = self.sun.forward * -1.0,
        horizon = haze,
        zenith = day and vec3(0.12, 0.27, 0.58) or vec3(0.004, 0.006, 0.016),
        ground = day and vec3(0.3, 0.32, 0.3) or vec3(0.006, 0.008, 0.012),
        sun_intensity = day and 8.0 or 0.4,
    }))
    render.set_fog({ mode = "exponential", color = haze, density = 0.00009 })
end

-- --- The streaming -----------------------------------------------------------------------------------------------

-- The distance from the nearest source to the box from (x0, y0) to (x1, y1), across the ground.
function director:from_sources(x0, y0, x1, y1)
    local nearest = math.huge
    for _, at in ipairs(self.sources) do
        local dx = math.max(x0 - at.x, 0.0, at.x - x1)
        local dy = math.max(y0 - at.y, 0.0, at.y - y1)
        nearest = math.min(nearest, dx * dx + dy * dy)
    end
    return math.sqrt(nearest)
end

-- The nodes of the ground's coarser levels, from its cells: level k covers 2^k cells a side.
function director:build_nodes(cells)
    local nodes = {}
    for _, cell in ipairs(cells) do
        if cell.grid == "ground" then
            local x = math.floor((cell.min.x + cell.max.x) * 0.5 / self.ground_cell)
            local y = math.floor((cell.min.y + cell.max.y) * 0.5 / self.ground_cell)
            for level = 1, 3 do
                local nx, ny = x >> level, y >> level
                local key = level .. "_" .. nx .. "_" .. ny
                if nodes[key] == nil then
                    local side = self.ground_cell * (1 << level)
                    nodes[key] = { level = level, x0 = nx * side, y0 = ny * side, x1 = (nx + 1) * side,
                                   y1 = (ny + 1) * side,
                                   parent = level < 3 and (level + 1) .. "_" .. (nx >> 1) .. "_" .. (ny >> 1) or nil }
                end
            end
        end
    end
    return nodes
end

-- The fewest nodes of the ground's coarser levels that must be drawn now: those surely beyond the distance the level
-- below them reaches, under a node that is surely open. The margin the streamer switches within counts for neither.
function director:wanted_nodes()
    local wanted = 0
    local slack = 2.0 * self.unload_margin + 1.0
    for _, node in pairs(self.nodes) do
        node.distance = self:from_sources(node.x0, node.y0, node.x1, node.y1)
    end
    for _, node in pairs(self.nodes) do
        local parent = node.parent and self.nodes[node.parent]
        local open = parent == nil or parent.distance < self.level_far[node.level + 1] - slack
        if open and node.distance > self.level_far[node.level] + slack
            and node.distance < self.level_far[node.level + 1] - slack then
            wanted = wanted + 1
        end
    end
    return wanted
end

function director:check_streaming()
    local stats = world.stats()
    local total = 0
    for _, grid in ipairs(stats.grids) do
        local held = self.grids[grid.name]
        if held == nil then
            self:fail("the world has a grid this does not know, " .. grid.name)
            return
        end
        held.peak = math.max(held.peak, grid.loaded)
        if grid.loaded > held.limit then
            self:fail(string.format("%d cells of the grid %s are loaded, past its limit of %d", grid.loaded, grid.name,
                                    held.limit))
        end
        total = total + grid.loaded
    end
    if total > self.world_limit then
        self:fail(string.format("%d cells are loaded, past the world's limit of %d", total, self.world_limit))
    end
    local cells = world.cells()
    if self.nodes == nil then
        if #cells == 0 then
            return
        end
        self.nodes = self:build_nodes(cells)
    end
    for _, cell in ipairs(cells) do
        local held = self.grids[cell.grid]
        local out = cell.gap <= 0 and cell.state ~= "loaded"
        self:hold(self.waiting, cell, out, "within reach is still " .. cell.state)
        self.has_hlod[cell.name] = self.has_hlod[cell.name] or cell.hlod ~= "unloaded"
        -- A cell beyond reach, out to the HLOD distance: every cell of the ground has an HLOD, as it has ground; one
        -- of the props grid has none while only grass and lamps stand on it.
        local bare = cell.gap > 0 and cell.gap + held.range < self.hlod_distance - self.unload_margin
            and (cell.grid == "ground" or self.has_hlod[cell.name])
            and cell.state ~= "loaded" and cell.hlod ~= "loaded"
        self:hold(self.undrawn, cell, bare, "beyond reach is drawn by nothing (its HLOD " .. cell.hlod .. ")")
    end
    local wanted = self:wanted_nodes()
    if self.phase == "settle" then
        self.short = 0
    elseif stats.hlod_nodes < wanted then
        self.short = self.short + 1
        if self.short == self.hole_frames + 1 then
            self:fail(string.format("%d of the coarser HLODs are drawn, where the land beyond reach takes %d",
                                    stats.hlod_nodes, wanted))
        end
    else
        self.short = 0
        self.least_nodes = math.min(self.least_nodes, stats.hlod_nodes)
    end
end

-- Counts the frames in a row @p cell has been @p bad, in @p counts, and fails past hole_frames of them. While the world
-- comes in around the start it has settle_frames instead.
function director:hold(counts, cell, bad, what)
    if not bad then
        counts[cell.name] = nil
        return
    end
    if self.phase == "settle" then
        return
    end
    local waited = (counts[cell.name] or 0) + 1
    counts[cell.name] = waited
    self.most_waited = math.max(self.most_waited, waited)
    if waited == self.hole_frames + 1 then
        self:fail(string.format("the cell %s %s after %d frames", cell.name, what, self.hole_frames))
    end
end

-- Puts the journey's own source at @p position, and notes how near the world's origin it comes.
function director:move_source(position)
    world.move_source(self.source, position)
    self.sources[1] = { x = position.x, y = position.y }
    self.nearest_origin = math.min(self.nearest_origin, math.sqrt(position.x ^ 2 + position.y ^ 2))
end

-- --- The drive ----------------------------------------------------------------------------------------------------

-- The speed the car aims for: what the bends within braking distance ahead allow.
function director:target_speed()
    local speed = self.cruise_speed
    for index = self.segment, math.min(#self.road - 1, self.segment + 6) do
        local a, b, c = self.road[index - 1], self.road[index], self.road[index + 1]
        if a ~= nil then
            local turn = math.abs(wrap_angle(math.atan(c.y - b.y, c.x - b.x) - math.atan(b.y - a.y, b.x - a.x)))
            local curvature = turn / math.max(1.0, (c.along - a.along) * 0.5)
            speed = math.min(speed, math.sqrt(self.corner_pull / math.max(curvature, 0.0001)))
        end
    end
    return speed
end

function director:drive()
    local position = self.car.world_position
    local speed = self.vehicle:forward_speed()
    local at = beside(self.road, position, self.segment)
    self.segment = at.segment
    self.farthest = math.max(self.farthest, at.off)
    if at.off > self.road_half then
        self:fail(string.format("the car left the road at (%.1f, %.1f), %.1f m from its middle", position.x, position.y,
                                at.off))
        return self:enter("failed")
    end
    if math.abs(position.z - at.height - 0.6) > 1.2 then
        self:fail(string.format("the car is at %.2f m where the road is at %.2f m, at (%.1f, %.1f)", position.z,
                                at.height, position.x, position.y))
        return self:enter("failed")
    end
    local up = self.car.up
    if up.z < min_upright then
        self:fail(string.format("the car tipped %.0f degrees from upright", math.deg(math.acos(up.z))))
        return self:enter("failed")
    end
    local target = point_at(self.road, at.along + 6.0 + 0.5 * math.max(0.0, speed))
    local forward = self.car.forward
    local off = wrap_angle(math.atan(target.y - position.y, target.x - position.x) - math.atan(forward.y, forward.x))
    local steering = math.max(-1.0, math.min(1.0, -1.8 * off))
    -- It brakes at 4 m/s^2 to stop at stop_at.
    local wanted = math.min(self:target_speed(), math.sqrt(2.0 * 4.0 * math.max(0.0, self.stop_at - at.along)))
    if at.along >= self.stop_at - 1.0 then
        self.vehicle:set_input(0.0, steering, 1.0, 0.0)
        if math.abs(speed) < 0.3 then
            log.info(string.format("open world: the car arrived after %.2f km in %.1f s, at most %.2f m from the "
                                   .. "road's middle", (at.along - self.start) / 1000.0, self.clock - self.since,
                                   self.farthest))
            self:set_out_walking(at)
        end
    elseif speed < wanted then
        self.vehicle:set_input(math.min(1.0, 0.2 + 0.4 * (wanted - speed)), steering, 0.0, 0.0)
    else
        self.vehicle:set_input(0.0, steering, math.min(1.0, 0.25 * (speed - wanted)), 0.0)
    end
    if self.clock - self.since > self.drive_budget then
        self:fail(string.format("the car did not arrive within %.0f s: it is %.0f m along the road's %.0f m",
                                self.drive_budget, at.along, self.length))
        self:enter("failed")
    end
end

-- --- The walk -----------------------------------------------------------------------------------------------------

function director:set_out_walking(at)
    self.vehicle:set_input(0.0, 0.0, 1.0, 1.0)
    -- Beside the car, on the road's left half.
    local here, ahead = point_at(self.road, at.along), point_at(self.road, at.along + 4.0)
    local length = flat_distance(here, ahead)
    local x = here.x - (ahead.y - here.y) / length * 2.6
    local y = here.y + (ahead.x - here.x) / length * 2.6
    self.walker.position = vec3(x, y, (ground(x, y, at.height + 30.0) or at.height) + 0.1)
    self.walker.active = true
    self.walked = at.along
    self:show("walker")
    self:enter("walk")
end

function director:walk(dt)
    self.character = self.character or self.walker:character_controller()
    local position = self.walker.world_position
    local at = beside(self.road, position, self.segment)
    self.segment = at.segment
    local below = ground(position.x, position.y, position.z + 1.0)
    if below == nil or position.z - below > 1.5 then
        self.fallen = (self.fallen or 0) + 1
        if self.fallen > 30 then
            self:fail(string.format("the walker is not on the ground at (%.1f, %.1f, %.1f)", position.x, position.y,
                                    position.z))
            return self:enter("failed")
        end
    else
        self.fallen = 0
    end
    if self.length - at.along < 6.0 then
        self.character:move(vec3(0, 0, 0))
        log.info(string.format("open world: the walker is in the village, %.0f m on, after %.1f s",
                               at.along - self.walked, self.clock - self.since))
        self:fall_of_night()
        return
    end
    local target = point_at(self.road, at.along + 5.0)
    local dx, dy = target.x - position.x, target.y - position.y
    local length = math.max(0.001, math.sqrt(dx * dx + dy * dy))
    self.character:move(vec3(dx / length, dy / length, 0) * self.walk_speed)
    self.walker.rotation = quat.from_euler(vec3(0, 0, math.atan(dy, dx)))
    if self.clock - self.since > 3.0 * self.stop_short / self.walk_speed then
        self:fail(string.format("the walker did not reach the village: it is %.0f m short", self.length - at.along))
        self:enter("failed")
    end
end

-- --- The night ----------------------------------------------------------------------------------------------------

function director:fall_of_night()
    if not world.set_layer("day", "unloaded") or not world.set_layer("night", "activated") then
        self:fail("the world lacks a day or a night layer")
    end
    self.settled = {}
    self:look(2)
    self:enter("nightfall")
end

function director:nightfall()
    if self.settled.day == "unloaded" and self.settled.night == "activated" then
        local lamps, stalls = 0, 0
        for _, cell in ipairs(world.cells()) do
            lamps = lamps + (scenes.find("world:" .. cell.name .. ":night") and 1 or 0)
            stalls = stalls + (scenes.find("world:" .. cell.name .. ":day") and 1 or 0)
        end
        if lamps < self.min_lamps or stalls > 0 then
            self:fail(string.format("at night the lamps of %d cells are in, of at least %d, and the stalls of %d",
                                    lamps, self.min_lamps, stalls))
        end
        self.lamps = lamps
        self:send_couriers()
    elseif self.frames - self.since_frame > self.settle_frames then
        self:fail(string.format("the data layers did not settle within %d frames (day %s, night %s)",
                                self.settle_frames, self.settled.day or "not settled", self.settled.night or "not settled"))
        self:enter("failed")
    end
end

-- --- The couriers -------------------------------------------------------------------------------------------------

function director:send_couriers()
    local from, to = self.home.position, self.away.position
    local offset = {}
    for index, courier in ipairs(self.couriers) do
        local node = courier.node
        local start, goal = courier.out and from or to, courier.out and to or from
        offset.x, offset.y = node.position.x - start.x, node.position.y - start.y
        courier.goal = vec3(goal.x + offset.x, goal.y + offset.y, goal.z)
        courier.crossed = { ground = 0, props = 0 }
        courier.cell = {}
        node.active = true
        courier.agent = node:get_component("nav_agent")
        courier.source = world.add_source(node.position, 0.0, {})
        self.sources[#self.sources + 1] = { x = node.position.x, y = node.position.y }
        courier.place = #self.sources
    end
    self.cells_loaded = -1
    self:show("courier")
    self:enter("couriers")
end

function director:guide(courier, index, changed)
    local position = courier.node.position
    world.move_source(courier.source, position)
    self.sources[courier.place] = { x = position.x, y = position.y }
    if courier.arrived then
        return true
    end
    if courier.sent == nil then
        if navigation.ready() and navigation.nearest(position) ~= nil then
            courier.agent:set_destination(courier.goal)
            courier.sent = self.clock
        end
    elseif changed and not courier.agent:arrived() then
        -- Sent again as cells load, so it goes on as the ground ahead comes in.
        courier.agent:set_destination(courier.goal)
    end
    for name, grid in pairs(self.grids) do
        local cell = math.floor(position.x / grid.cell) .. "_" .. math.floor(position.y / grid.cell)
        if courier.cell[name] ~= nil and courier.cell[name] ~= cell then
            courier.crossed[name] = courier.crossed[name] + 1
        end
        courier.cell[name] = cell
    end
    if courier.sent ~= nil and courier.agent:arrived() and flat_distance(position, courier.goal) < 3.0 then
        courier.arrived = true
        if courier.crossed.ground < 1 or courier.crossed.props < 2 then
            self:fail(string.format("courier %d arrived across %d borders of the ground's cells and %d of the props'",
                                    index, courier.crossed.ground, courier.crossed.props))
        end
        log.info(string.format("open world: courier %d arrived after %.1f s, across %d borders of the ground's cells "
                               .. "and %d of the props'", index, self.clock - courier.sent, courier.crossed.ground,
                               courier.crossed.props))
    end
    return courier.arrived
end

function director:run_couriers()
    local loaded = world.stats().cells_loaded
    local changed = loaded ~= self.cells_loaded
    self.cells_loaded = loaded
    local arrived = 0
    for index, courier in ipairs(self.couriers) do
        arrived = arrived + (self:guide(courier, index, changed) and 1 or 0)
    end
    if arrived == #self.couriers then
        self:finish()
    elseif self.clock - self.since > self.courier_budget then
        for index, courier in ipairs(self.couriers) do
            if not courier.arrived then
                local position = courier.node.position
                self:fail(string.format("courier %d did not arrive within %.0f s: it is at (%.1f, %.1f), %.0f m short",
                                        index, self.courier_budget, position.x, position.y,
                                        flat_distance(position, courier.goal)))
            end
        end
        self:enter("failed")
    end
end

-- --- The journey --------------------------------------------------------------------------------------------------

function director:finish()
    local stats = world.stats()
    if self.nearest_origin < self.min_origin then
        self:fail(string.format("the journey came within %.0f m of the world's origin", self.nearest_origin))
    end
    if self.least_nodes < 1 then
        self:fail("the land beyond reach was drawn by none of the coarser HLODs")
    end
    if stats.cells_unloaded < 1 then
        self:fail("no cell was unloaded behind the journey")
    end
    self:enter("done")
    if self.failures == 0 then
        log.info(string.format("open world: the journey's checks passed on frame %d (%.1f s of game time): %d cells "
                               .. "loaded and %d unloaded, at most %d of the ground's and %d of the props' at once, "
                               .. "at most %d frames waited for one; at least %d coarser HLODs drawn; the lamps of %d "
                               .. "cells lit; %d couriers arrived; never less than %.1f km from the origin",
                               self.frames, self.clock, stats.cells_loaded, stats.cells_unloaded,
                               self.grids.ground.peak, self.grids.props.peak, self.most_waited, self.least_nodes,
                               self.lamps, #self.couriers, self.nearest_origin / 1000.0))
    end
end

function director:on_update(dt)
    if self.source == nil then
        return
    end
    self.frames = self.frames + 1
    self.clock = self.clock + dt
    self:finish_cut()
    self:check_streaming()
    if self.phase == "settle" then
        self:settle()
    elseif self.phase == "drive" then
        self:move_source(self.car.world_position)
    elseif self.phase == "walk" then
        self:move_source(self.walker.world_position)
    elseif self.phase == "nightfall" then
        self:nightfall()
    elseif self.phase == "couriers" then
        self:run_couriers()
    end
end

-- Waits for the ground under the car and every cell within reach, then lets it go.
function director:settle()
    local pending = world.stats().pending
    local ready = self.nodes ~= nil and pending == 0
        and ground(self.car.position.x, self.car.position.y, self.car.position.z + 5.0) ~= nil
    if ready then
        self.car.active = true
        self.vehicle = self.car:get_component("vehicle")
        self.drive_budget = 20.0 + 2.0 * (self.stop_at - self.start) / self.cruise_speed
        self.courier_budget = 30.0 + 3.0 * flat_distance(self.home.position, self.away.position) / self.courier_speed
        self:enter("drive")
    elseif self.frames - self.since_frame > self.settle_frames then
        self:fail(string.format("the world did not come in around the start within %d frames", self.settle_frames))
        self:enter("failed")
    end
end

function director:on_fixed_update(dt)
    if self.phase == "drive" and self.vehicle ~= nil then
        self:drive()
    elseif self.phase == "walk" then
        self:walk(dt)
    elseif self.phase == "failed" and self.vehicle ~= nil then
        self.vehicle:set_input(0.0, 0.0, 1.0, 0.0)
    end
end

return director
