-- The terrain world demo (projects/terrain_world): a world whose ground is
-- one 192 m terrain with a foliage layer, edited as one and cut by the
-- world's partition into 3 x 3 tiles on its 64 m grid, each streaming with
-- its cell with its own heights, heightfield collider and plants; and a
-- navigation mesh built over the tiles as they load.
--
-- The walker crosses each of the twelve seams between two tiles: it walks a
-- lap around each of the four corners where four tiles meet, a fixed step a
-- frame, so a headless run covers the walk whatever its frame rate. It
-- steps only onto ground it finds, a ray cast down on the colliders' layer
-- 0 (the trees collide on layer 1), and checks that the ground is where the
-- terrain's heights put it (the heights are a function of the position,
-- which this holds as the content's generator does,
-- scripts/generate_terrain_world_content.py) and that the tiles on both
-- sides of a seam meet at the same height where it crosses. Ground ahead that
-- stays out for longer than wait_frames is a hole in the streaming.
--
-- The courier, a navigation agent with a streaming source of its own, walks
-- the dirt road from the west tile to the east one, crossing two seams. Sent
-- off while the east tile is out, its path ends at unloaded ground, and the
-- director sends it again as cells load; once the three tiles along the
-- road are in, the path from its start to its goal is checked to cross
-- them all, and its arrival to have stood on each. A run that ends before
-- the walk or the courier's journey does fails nothing; a check that fails
-- is an error, so a smoke run with --fail-on-error fails on it.
local terrain_world = {
    properties = {
        world = "worlds/terrain_world.world.json",
        step = 5.5, -- metres the walker walks a frame: the walk takes 85 frames
        radius = 16.0, -- the walker's laps around the corners where four tiles meet
        hover = 1.0, -- how high above the ground the walker floats
        cell_size = 64.0, -- the world grid's cells
        size = 192.0, -- the terrain's side, its south-west corner at the origin
        height_scale = 30.0,
        tolerance = 0.1, -- metres the ground found may lie from the terrain's heights
        seam_tolerance = 0.05, -- metres the two sides of a seam may differ by
        wait_frames = 60, -- the most frames the walker may wait for the ground ahead once it has set off
        goal_x = 152.0, -- the courier's goal on the road, in the east tile
        road_y = 100.0,
        courier_budget = 90.0, -- seconds of game time the courier has to arrive once sent
    },
}

local function cell_of(self, x, y)
    return math.floor(x / self.cell_size), math.floor(y / self.cell_size)
end

local function cell_name(cx, cy)
    return string.format("ground_%d_%d", cx, cy)
end

-- The terrain's height function, from 0 to 1 of its height scale, as the content's generator writes it.
local function height(x, y)
    return 0.45 + 0.18 * math.sin(x * 0.045 + 0.4) * math.cos(y * 0.038) + 0.08 * math.sin((x + y) * 0.06)
        + 0.04 * math.cos(x * 0.11 - y * 0.09)
end

local function sample(x, y)
    return math.floor(math.min(1.0, math.max(0.0, height(x, y))) * 65535 + 0.5)
end

-- Where the terrain's heights put the ground at (x, y): its samples, a metre apart, interpolated.
function terrain_world:expected(x, y)
    local x0 = math.max(0, math.min(self.size - 1, math.floor(x)))
    local y0 = math.max(0, math.min(self.size - 1, math.floor(y)))
    local fx, fy = x - x0, y - y0
    local h = (sample(x0, y0) * (1 - fx) + sample(x0 + 1, y0) * fx) * (1 - fy)
        + (sample(x0, y0 + 1) * (1 - fx) + sample(x0 + 1, y0 + 1) * fx) * fy
    return h / 65535 * self.height_scale
end

-- The ground under (x, y) on the colliders' layer 0, or nil where there is none.
local function ground(x, y)
    local hit = physics.raycast(vec3(x, y, 200.0), vec3(0, 0, -1), 400.0, 1)
    return hit and hit.point.z or nil
end

-- The walker's route: a lap around each corner where four tiles meet, each part an arc about a corner from one
-- angle to another (counter-clockwise, in degrees) or a line, between points on a corner's lap inside one tile.
function terrain_world:route()
    local c = self.cell_size
    local corners = { { c, c }, { 2 * c, c }, { 2 * c, 2 * c }, { c, 2 * c } }
    -- From each lap's first angle to its last: the first lap whole, the others round to the tile the next one
    -- shares with them, crossing between them all of the twelve seams.
    local arcs = { { 1, 315, 675 }, { 2, 225, 495 }, { 3, 225, 495 }, { 4, 45, 375 } }
    local points = {}
    for _, arc in ipairs(arcs) do
        local corner = corners[arc[1]]
        for angle = arc[2], arc[3], 5 do
            local radians = math.rad(angle)
            points[#points + 1] = { corner[1] + self.radius * math.cos(radians),
                                    corner[2] + self.radius * math.sin(radians) }
        end
    end
    return points
end

-- The route's length in metres.
function terrain_world:route_length()
    local length = 0.0
    for index = 2, #self.points do
        local a, b = self.points[index - 1], self.points[index]
        length = length + math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2)
    end
    return length
end

-- The point the route reaches after distance metres, its last point past its end.
function terrain_world:along(distance)
    local walked = 0.0
    for index = 2, #self.points do
        local a, b = self.points[index - 1], self.points[index]
        local length = math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2)
        if walked + length >= distance then
            local t = (distance - walked) / length
            return a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t
        end
        walked = walked + length
    end
    local last = self.points[#self.points]
    return last[1], last[2]
end

function terrain_world:on_start()
    local scene = self.node:scene()
    self.walker = scene:find("walker")
    self.courier = scene:find("courier")
    self.agent = self.courier and self.courier:get_component("nav_agent")
    if self.walker == nil or self.agent == nil then
        log.error("terrain world: the scene has no walker or courier")
        return
    end
    -- The world is edited as one: on loose content its objects, the terrain cut into tiles among them, are
    -- partitioned into its cells as the demo starts; a cooked build streams the cells the cook partitioned.
    local partitioned, why = pcall(world.partition, self.world)
    if not partitioned then
        log.info("terrain world: the world is not partitioned here: " .. tostring(why))
    end
    if not world.load(self.world) then
        log.error("terrain world: the world could not be loaded")
    end
    self.points = self:route()
    self.length = self:route_length()
    self.walked = 0.0
    self.started = false
    self.waited = 0 -- frames in a row the walker has waited for the ground ahead
    self.most_waited = 0
    self.walk_done = false
    self.seams = {} -- the seams crossed, by the names of the tiles on both sides
    self.seam_count = 0
    self.misplaced = 0
    self.seen = {} -- the cells loaded at some point, by name
    local position = self.courier.position
    self.courier_start = vec3(position.x, position.y, position.z)
    self.courier_goal = vec3(self.goal_x, self.road_y, self:expected(self.goal_x, self.road_y))
    self.sent = nil -- the game time the courier was sent at
    self.clock = 0.0
    self.frames = 0
    self.cells_loaded = -1
    self.path_checked = false
    self.stood = {} -- the tiles the courier stood on, by name
    self.courier_done = false
    self.reported = false
end

function terrain_world:loaded(name)
    for _, cell in ipairs(world.cells()) do
        if cell.name == name then
            return cell.state == "loaded"
        end
    end
    return false
end

function terrain_world:on_update(dt)
    if self.walker == nil or self.agent == nil then
        return
    end
    self.clock = self.clock + dt
    self.frames = self.frames + 1
    for _, cell in ipairs(world.cells()) do
        if cell.state == "loaded" then
            self.seen[cell.name] = true
        end
    end
    if not self.walk_done then
        self:walk()
    end
    if not self.courier_done then
        self:guide_courier()
    end
    if self.walk_done and not self.reported then
        self.reported = true
        self:report()
    end
end

function terrain_world:walk()
    if self.walked >= self.length then
        self.walk_done = true
        return
    end
    local distance = math.min(self.walked + self.step, self.length)
    local x, y = self:along(distance)
    local z = ground(x, y)
    if z == nil then
        self.waited = self.waited + 1
        if self.started and self.waited == self.wait_frames + 1 then
            local cx, cy = cell_of(self, x, y)
            log.error(string.format("terrain world: the ground ahead at (%.1f, %.1f), in the cell %s, stayed out "
                                    .. "for %d frames", x, y, cell_name(cx, cy), self.wait_frames))
        end
        return
    end
    self.most_waited = math.max(self.most_waited, self.waited)
    self.waited = 0
    local expected = self:expected(x, y)
    if math.abs(z - expected) > self.tolerance then
        self.misplaced = self.misplaced + 1
        log.error(string.format("terrain world: the ground at (%.1f, %.1f) is at %.2f m, not at the terrain's %.2f m",
                                x, y, z, expected))
    end
    local from = self.walker.position
    if self.started then
        self:cross(from.x, from.y, x, y)
    end
    self.started = true
    self.walked = distance
    self.walker.position = vec3(x, y, z + self.hover)
end

-- Notes a seam the walker's step from (x0, y0) to (x1, y1) crosses, and checks that the tiles on both sides of it
-- meet at the same height there.
function terrain_world:cross(x0, y0, x1, y1)
    local ax, ay = cell_of(self, x0, y0)
    local bx, by = cell_of(self, x1, y1)
    if ax == bx and ay == by then
        return
    end
    if ax ~= bx and ay ~= by then
        log.error(string.format("terrain world: a step from (%.1f, %.1f) to (%.1f, %.1f) crossed a corner", x0, y0,
                                x1, y1))
        return
    end
    local a, b = cell_name(ax, ay), cell_name(bx, by)
    local key = a < b and (a .. "|" .. b) or (b .. "|" .. a)
    -- Where the step meets the seam, and the ground a few centimetres either side of it.
    local sx, sy, ex, ey
    if ax ~= bx then
        sx = math.max(ax, bx) * self.cell_size
        sy = y0 + (y1 - y0) * (sx - x0) / (x1 - x0)
        ex, ey = 0.05, 0.0
    else
        sy = math.max(ay, by) * self.cell_size
        sx = x0 + (x1 - x0) * (sy - y0) / (y1 - y0)
        ex, ey = 0.0, 0.05
    end
    local before, after = ground(sx - ex, sy - ey), ground(sx + ex, sy + ey)
    if before == nil or after == nil then
        log.error(string.format("terrain world: the seam between %s and %s at (%.1f, %.1f) has no ground on a side",
                                a, b, sx, sy))
    elseif math.abs(before - after) > self.seam_tolerance then
        log.error(string.format("terrain world: the seam between %s and %s at (%.1f, %.1f) steps from %.3f m to "
                                .. "%.3f m", a, b, sx, sy, before, after))
    end
    if not self.seams[key] then
        self.seams[key] = true
        self.seam_count = self.seam_count + 1
        log.info(string.format("terrain world: the walker crossed from %s to %s at (%.1f, %.1f), the seam %d of 12",
                               a, b, sx, sy, self.seam_count))
    end
end

-- The tiles a path's points walk through, in order, each once.
function terrain_world:path_cells(points)
    local cells, seen = {}, {}
    local function note(x, y)
        local name = cell_name(cell_of(self, x, y))
        if not seen[name] then
            seen[name] = true
            cells[#cells + 1] = name
        end
    end
    for index = 2, #points do
        local a, b = points[index - 1], points[index]
        local length = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
        local steps = math.max(1, math.ceil(length))
        for i = 0, steps do
            note(a.x + (b.x - a.x) * i / steps, a.y + (b.y - a.y) * i / steps)
        end
    end
    return cells
end

function terrain_world:guide_courier()
    local position = self.courier.position
    if self.sent == nil then
        -- Sent once the ground under it is in and the mesh is built over it.
        if not navigation.ready() or ground(position.x, position.y) == nil
            or navigation.nearest(position) == nil then
            return
        end
        self.sent = self.clock
        self.agent:set_destination(self.courier_goal)
        local goal_cell = cell_name(cell_of(self, self.courier_goal.x, self.courier_goal.y))
        local plan = navigation.plan_path(self.courier_start, self.courier_goal)
        if plan == nil then
            log.error("terrain world: the courier has no path towards its goal")
        elseif not self:loaded(goal_cell) and not plan.ends_unloaded then
            log.error("terrain world: the courier's path to the unloaded cell " .. goal_cell
                      .. " does not say it ends at unloaded ground")
        else
            log.info(string.format("terrain world: the courier sets off for %s (%s), its path ending at %s ground",
                                   goal_cell, self:loaded(goal_cell) and "loaded" or "not loaded",
                                   plan.ends_unloaded and "unloaded" or "loaded"))
        end
        return
    end
    local stats = world.stats()
    local cx, cy = cell_of(self, position.x, position.y)
    if ground(position.x, position.y) ~= nil then
        self.stood[cell_name(cx, cy)] = true
    end
    -- Sent again as cells load, so it goes on as the ground ahead comes in.
    if stats.cells_loaded ~= self.cells_loaded then
        self.cells_loaded = stats.cells_loaded
        if not self.agent:arrived() then
            self.agent:set_destination(self.courier_goal)
        end
    end
    -- Once the road's three tiles are in and the mesh is built over them, which takes a few frames after their
    -- cells load, the path from the courier's start reaches its goal through all three.
    if not self.path_checked and self:loaded("ground_0_1") and self:loaded("ground_1_1")
        and self:loaded("ground_2_1") then
        local plan = navigation.plan_path(self.courier_start, self.courier_goal)
        if plan ~= nil and plan.complete then
            self.path_checked = true
            local cells = self:path_cells(plan.points)
            if #cells ~= 3 or cells[1] ~= "ground_0_1" or cells[3] ~= "ground_2_1" then
                log.error("terrain world: the courier's path crosses " .. table.concat(cells, ", ")
                          .. ", not the road's three tiles")
            else
                log.info(string.format("terrain world: the courier's path crosses two seams, through %s (%d points)",
                                       table.concat(cells, ", "), #plan.points))
            end
        end
    end
    local dx, dy = position.x - self.courier_goal.x, position.y - self.courier_goal.y
    if self.agent:arrived() and dx * dx + dy * dy < 4.0 then
        self.courier_done = true
        local stood = {}
        for _, name in ipairs({ "ground_0_1", "ground_1_1", "ground_2_1" }) do
            if self.stood[name] then
                stood[#stood + 1] = name
            else
                log.error("terrain world: the courier arrived without standing on " .. name)
            end
        end
        if not self.path_checked then
            log.error("terrain world: the courier arrived before a path through the road's three tiles was found")
        else
            log.info(string.format("terrain world: the courier's checks passed on frame %d (it arrived after %.1f s, "
                                   .. "on %s)", self.frames, self.clock - self.sent, table.concat(stood, ", ")))
        end
        return
    end
    if self.clock - self.sent > self.courier_budget then
        self.courier_done = true
        log.error(string.format("terrain world: the courier did not arrive within %.0f s (at %.1f, %.1f)",
                                self.courier_budget, position.x, position.y))
    end
end

function terrain_world:report()
    local stats = world.stats()
    local seen = 0
    for _ in pairs(self.seen) do
        seen = seen + 1
    end
    local ok = true
    if self.seam_count ~= 12 then
        ok = false
        log.error(string.format("terrain world: the walker crossed %d seams, not 12", self.seam_count))
    end
    if seen ~= 9 then
        ok = false
        log.error(string.format("terrain world: %d of the 9 tiles were loaded on the walk", seen))
    end
    if stats.cells_unloaded < 1 then
        ok = false
        log.error("terrain world: no tile was unloaded behind the walker")
    end
    if self.misplaced > 0 or self.most_waited > self.wait_frames then
        ok = false
    end
    if ok then
        log.info(string.format("terrain world: the walk's checks passed on frame %d (12 seams crossed on solid "
                               .. "ground, 9 tiles loaded, %d unloaded, at most %d at once, at most %d frames waited "
                               .. "for the ground ahead)", self.frames, stats.cells_unloaded, stats.peak_loaded,
                               self.most_waited))
    end
end

return terrain_world
