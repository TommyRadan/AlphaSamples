-- The streamed world demo (projects/streamed_world): a walker crosses a
-- world of 6 x 6 cells, 32 m each, diagonally, and the engine's world
-- streamer loads the cells within 40 m of it and unloads the ones it has
-- left behind; cooked, the cells out of reach but within 160 m draw their
-- simplified meshes (HLODs) instead of leaving holes. It walks a fixed step
-- a frame, so a headless run covers the walk whatever its frame rate, and
-- checks that the streamer's main-thread time stays under the stated
-- threshold, that no more cells are loaded than the world's limit,
-- that no cell within the walker's reach stays unloaded for long (a hole),
-- and, once the world draws HLODs, that a cell it walks out of, drawn by
-- itself or by its HLOD, stays drawn while it is within the HLOD distance;
-- a check that fails is an error, so a smoke run with --fail-on-error
-- fails on it.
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
        max_cells = 16, -- the world's max_loaded_cells
        hole_frames = 20, -- the most frames a cell within reach may stay unloaded
        radius = 40.0, -- the walker's streaming source radius
        hlod_distance = 160.0, -- the world's hlod_distance
    },
}

function streamed_world:on_start()
    self.walker = self.node:scene():find("walker")
    if self.walker == nil then
        log.error("streamed world: the scene has no walker")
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
    self.done = false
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
    if stats.loaded > self.max_cells then
        log.error(string.format("streamed world: %d cells loaded, above the limit of %d", stats.loaded,
                                self.max_cells))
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
        if self.hlods and self.drawn[cell.name] and not drawn and cell.gap + self.radius <= self.hlod_distance then
            self.holes = self.holes + 1
            log.error(string.format("streamed world: cell %s left a hole on the way out (cell %s, HLOD %s)", cell.name,
                                    cell.state, cell.hlod))
        end
        self.drawn[cell.name] = drawn
    end

    local position = self.walker.position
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
    if self.holes == 0 and stats.cells_loaded >= 12 and stats.cells_unloaded >= 1 and self.slow <= self.slow_frames then
        log.info(string.format("streamed world: the walk's checks passed (%d cells loaded, %d unloaded, at most "
                               .. "%d at once, %.2f ms at most a frame, at most %d HLODs drawn)", stats.cells_loaded,
                               stats.cells_unloaded, stats.peak_loaded, stats.peak_ms, stats.peak_hlods))
    end
end

return streamed_world
