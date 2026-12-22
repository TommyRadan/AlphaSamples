-- The streamed world demo (projects/streamed_world): a walker crosses a
-- world edited as one, its objects partitioned into two grids, the ground
-- and the blocks into cells of 32 m loaded within 40 m, the trees into
-- cells of 16 m loaded within 24 m, diagonally, and the engine's world
-- streamer loads the cells within reach of it and unloads the ones it has
-- left behind; cooked, the cells out of reach but within 64 m draw their
-- simplified meshes (HLODs) instead of leaving holes, and beyond them two
-- coarser levels draw one for each square of 2 x 2 cells, within 128 m, and
-- of 4 x 4. It walks a fixed step a frame, so a headless run covers the walk
-- whatever its frame rate, and checks that the streamer's main-thread time
-- stays under the stated threshold, that no more cells of a grid are loaded
-- than its limit, that no cell within the walker's reach stays unloaded for
-- long (a hole), and, once the world draws HLODs, that a cell it walks out
-- of, drawn by itself or by its HLOD, stays drawn while it is within the
-- HLOD distance; a check that fails is an error, so a smoke run with
-- --fail-on-error fails on it.
--
-- With the ALPHAENGINE_STREAMED_WORLD_VIEW environment variable at "far" the
-- demo stands still past the world's corner instead
-- (scripts/demo/streamed_world_far.lua), for the capture check of the HLODs.
--
-- The world's data layers switch on the walk: the night falls as it starts
-- (the "night" layer, a lamp in each square, activated), and past the
-- middle the quest breaks the bridge ahead ("bridge_intact" unloaded,
-- "bridge_broken" activated). The walk checks that each change settles
-- ("data_layer_streamed"), that the whole bridge is in on the way to it and
-- the broken one in its place after, and that lamps were lit along it.
--
-- The time check allows a few frames over the threshold, each logged as a
-- warning, and fails on more than that or on one frame over the ceiling:
-- a build under the sanitizers runs the streamer two to three times
-- slower, and now and then a frame there takes twice the threshold, while
-- cells loaded on the main thread would put a frame over it for each of
-- the dozen or more the walk loads.
--
-- The time check is skipped on Direct3D 12's software adapter, WARP, where
-- the streamer's time measures the adapter rather than the streamer: WARP
-- draws each frame on the CPU, most of a second of it at 640x360, on
-- threads beside the main thread, and the buffers a cell's materials make
-- as it loads take it from a few to tens of milliseconds while it draws,
-- with or without the debug layer. A cell that loads in under 5 ms on
-- lavapipe or Metal takes 6 to 20 ms there, and now and then a frame takes
-- more than the threshold. The cell count and hole checks hold there as
-- everywhere.
local streamed_world = {
    properties = {
        world = "worlds/streamed_world.world.json",
        step = 2.4, -- metres the walker walks a frame, along both x and y: the walk takes 67 frames
        from = 16.0, -- where the walk starts and ends, in x and y
        to = 176.0,
        threshold_ms = 25.0, -- the main-thread time a frame of streaming should stay under
        slow_frames = 3, -- the most frames of the walk that may go over threshold_ms
        ceiling_ms = 250.0, -- the most main-thread time any one frame of streaming may take
        hole_frames = 20, -- the most frames a cell within reach may stay unloaded
        -- Each grid's cell limit and loading range, as the world file gives them (a property cannot be a table).
        buildings_limit = 16,
        props_limit = 24,
        buildings_range = 40.0,
        props_range = 24.0,
        hlod_distance = 64.0, -- the world's hlod_distance
        -- The bridge's cell, loaded from x = 104 on (its box within the buildings' 40 m), where the quest breaks it.
        bridge_cell = "buildings_4_4",
        bridge_seen_from = 106.0, -- from here until the swap, the whole bridge must be in
        swap_at = 112.0,
        min_parts = 4, -- the fewest data layer parts, lamps and bridge, activated at once on the walk
    },
}

function streamed_world:on_start()
    self.walker = self.node:scene():find("walker")
    if self.walker == nil then
        log.error("streamed world: the scene has no walker")
        return
    end
    -- The world is edited as one: on loose content its objects are partitioned into its cells as the demo starts,
    -- writing the same files every time; a cooked build streams the cells the cook partitioned, and has no loose
    -- content to partition.
    local partitioned, why = pcall(world.partition, self.world)
    if not partitioned then
        log.info("streamed world: the world is not partitioned here: " .. tostring(why))
    end
    if engine.environment("ALPHAENGINE_STREAMED_WORLD_VIEW") == "far" then
        self.node:add_script("scripts/demo/streamed_world_far.lua", { world = self.world })
        self.done = true
        return
    end
    if not world.load(self.world) then
        log.error("streamed world: the world could not be loaded")
    end
    self.waiting = {} -- frames each cell within reach has waited to load, by name
    self.holes = 0
    self.slow = 0 -- frames of the walk whose streaming went over threshold_ms
    self.drawn = {} -- whether each cell was drawn, by itself or by its HLOD, the frame before, by name
    self.hlods = false -- whether the world has drawn an HLOD: a cooked world
    -- Whether each cell has shown an HLOD, by name: one whose HLOD is read ahead before it unloads. A cell of data
    -- layer parts alone, the night's lamps in a props cell without trees, has none, and nothing of its own to draw.
    self.has_hlod = {}
    self.done = false
    self.limits = { buildings = self.buildings_limit, props = self.props_limit }
    self.ranges = { buildings = self.buildings_range, props = self.props_range }
    self.peaks = {} -- the most cells of each grid loaded at once, by grid name
    self.peak_nodes = 0 -- the most HLODs of the coarser levels drawn at once
    self.settled = {} -- the state each data layer last settled in, by name
    events.on("data_layer_streamed", function(event)
        self.settled[event.name] = event.state
        log.info(string.format("streamed world: the data layer %s settled %s", event.name, event.state))
    end)
    self.night = false
    self.swapped = false
    self.peak_parts = 0
    self.bridge_missing = 0 -- frames on the way to the bridge it was not in
    local device = render.device()
    self.timed = not (device ~= nil and device.backend == "d3d12" and device.software)
    if not self.timed then
        log.info("streamed world: the time check is skipped on Direct3D 12's software adapter (WARP), whose "
                 .. "rasterizer and resource creation on the CPU the streamer's time would measure")
    end
end

function streamed_world:on_update(dt)
    if self.walker == nil or self.done then
        return
    end
    local stats = world.stats()
    if self.timed and stats.ms > self.ceiling_ms then
        log.error(string.format("streamed world: a frame of streaming took %.2f ms, above the ceiling of %.1f ms",
                                stats.ms, self.ceiling_ms))
    elseif self.timed and stats.ms > self.threshold_ms then
        self.slow = self.slow + 1
        log.warn(string.format("streamed world: a frame of streaming took %.2f ms, above %.1f ms", stats.ms,
                               self.threshold_ms))
    end
    self.peak_nodes = math.max(self.peak_nodes, stats.hlod_nodes)
    -- Each grid holds its own limit.
    for _, grid in ipairs(stats.grids) do
        local limit = self.limits[grid.name]
        if limit ~= nil and grid.loaded > limit then
            log.error(string.format("streamed world: %d cells of the grid %s loaded, past its limit of %d", grid.loaded,
                                    grid.name, limit))
        end
        self.peaks[grid.name] = math.max(self.peaks[grid.name] or 0, grid.loaded)
    end
    for _, cell in ipairs(world.cells()) do
        if cell.gap <= 0 and cell.state ~= "loaded" then
            local waited = (self.waiting[cell.name] or 0) + 1
            self.waiting[cell.name] = waited
            if waited == self.hole_frames + 1 then
                self.holes = self.holes + 1
                log.error(string.format("streamed world: cell %s within reach is still %s after %d frames",
                                        cell.name, cell.state, self.hole_frames))
            end
        else
            self.waiting[cell.name] = nil
        end
        local drawn = cell.state == "loaded" or cell.hlod == "loaded"
        self.hlods = self.hlods or cell.hlod == "loaded"
        self.has_hlod[cell.name] = self.has_hlod[cell.name] or cell.hlod ~= "unloaded"
        -- A cell's gap is past its grid's loading range: its distance from the walker is the gap plus that range.
        local range = self.ranges[cell.grid] or 0.0
        if self.hlods and self.has_hlod[cell.name] and self.drawn[cell.name] and not drawn
            and cell.gap + range <= self.hlod_distance then
            self.holes = self.holes + 1
            log.error(string.format("streamed world: cell %s left a hole on the way out (cell %s, HLOD %s)", cell.name,
                                    cell.state, cell.hlod))
        end
        self.drawn[cell.name] = drawn
    end

    local position = self.walker.position
    -- The night falls as the walk starts, once the world has (its cells listed); past swap_at the quest breaks the
    -- bridge.
    if not self.night and #world.cells() > 0 then
        if not world.set_layer("night", "activated") then
            log.error("streamed world: the world has no night layer")
        end
        self.night = true
    end
    if not self.swapped and position.x >= self.swap_at then
        world.set_layer("bridge_intact", "unloaded")
        world.set_layer("bridge_broken", "activated")
        self.swapped = true
    end
    if not self.swapped and position.x >= self.bridge_seen_from
        and scenes.find("world:" .. self.bridge_cell .. ":bridge_intact") == nil then
        self.bridge_missing = self.bridge_missing + 1
    end
    self.peak_parts = math.max(self.peak_parts, stats.parts_activated)

    local next = math.min(self.to, position.x + self.step)
    self.walker.position = vec3(next, next, position.z)
    if next >= self.to then
        self.done = true
        self:check(stats)
    end
end

function streamed_world:check(stats)
    if stats.cells_loaded < 12 then
        log.error(string.format("streamed world: only %d cells were loaded on the walk", stats.cells_loaded))
    end
    if stats.cells_unloaded < 1 then
        log.error("streamed world: no cell was unloaded behind the walker")
    end
    if self.slow > self.slow_frames then
        log.error(string.format("streamed world: %d frames of streaming went over %.1f ms, more than %d", self.slow,
                                self.threshold_ms, self.slow_frames))
    end
    local layers_ok = true
    local function layer_error(message)
        layers_ok = false
        log.error("streamed world: " .. message)
    end
    if self.settled.night ~= "activated" or world.layer("night") ~= "activated" then
        layer_error("the night layer did not settle activated")
    end
    if self.settled.bridge_intact ~= "unloaded" or self.settled.bridge_broken ~= "activated" then
        layer_error("the bridge's layers did not swap")
    end
    if self.bridge_missing > self.hole_frames then
        layer_error(string.format("the whole bridge was missing for %d frames on the way to it", self.bridge_missing))
    end
    if scenes.find("world:" .. self.bridge_cell .. ":bridge_intact") ~= nil then
        layer_error("the whole bridge is still in after the swap")
    end
    if scenes.find("world:" .. self.bridge_cell) ~= nil
        and scenes.find("world:" .. self.bridge_cell .. ":bridge_broken") == nil then
        layer_error("the broken bridge is not in after the swap")
    end
    if self.peak_parts < self.min_parts then
        layer_error(string.format("at most %d data layer parts were activated at once, fewer than %d",
                                  self.peak_parts, self.min_parts))
    end
    if layers_ok then
        log.info(string.format("streamed world: the data layers' checks passed (night lit, bridge swapped, at most %d "
                               .. "parts activated at once)", self.peak_parts))
    end
    if self.holes == 0 and stats.cells_loaded >= 12 and stats.cells_unloaded >= 1 and self.slow <= self.slow_frames then
        log.info(string.format("streamed world: the walk's checks passed (%d cells loaded, %d unloaded, at most "
                               .. "%d at once, %.2f ms at most a frame, at most %d HLODs drawn and %d of the "
                               .. "coarser levels; at most %d buildings and %d props cells)", stats.cells_loaded,
                               stats.cells_unloaded, stats.peak_loaded, stats.peak_ms, stats.peak_hlods,
                               self.peak_nodes, self.peaks.buildings or 0, self.peaks.props or 0))
    end
end

return streamed_world
