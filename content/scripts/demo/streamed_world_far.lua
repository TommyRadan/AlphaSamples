-- The streamed world demo from afar (scripts/demo/streamed_world.lua adds
-- this in place of the walk when the ALPHAENGINE_STREAMED_WORLD_VIEW
-- environment variable is "far"): the camera, and the streaming source with
-- it, stand still past the world's corner, so cooked, no cell is in reach
-- and the two coarser levels of HLODs draw the whole world, the nearer
-- squares the first level's and the rest the second's. It logs once what
-- draws the world, when nothing has been on its way in for a while, so the
-- run's last frame is a picture of that; scripts/check_streamed_world_capture.sh
-- compares it with the same view of every cell loaded.
--
-- The data layers, which no HLOD draws, are left out: the bridge's, which
-- the world starts with, is unloaded.
local far_view = {
    properties = {
        world = "worlds/streamed_world.world.json",
        from = vec3(-80, -80, 60), -- past the corner at the origin: 116 m from the nearest square of 4 x 4 cells
        at = vec3(96, 96, 0), -- the middle of the world
        field_of_view = 0.66, -- the whole world across the picture
        settled_frames = 60, -- the frames nothing changes for before the view is logged
    },
}

function far_view:on_start()
    local scene = self.node:scene()
    local walker, camera = scene:find("walker"), scene:find("camera")
    if walker == nil or camera == nil then
        log.error("streamed world: the scene has no walker or no camera")
        return
    end
    walker:remove_component("mesh")
    walker.position = self.from
    walker.scale = vec3(1, 1, 1)
    camera.position = vec3(0, 0, 0)
    camera:look_at(self.at)
    camera:camera().field_of_view = self.field_of_view
    camera:camera():cut()
    if not world.load(self.world) then
        log.error("streamed world: the world could not be loaded")
        return
    end
    self.still = 0 -- frames nothing has changed for
    self.drawn = "" -- what drew the world the frame before
end

-- How many of a coarser level's HLODs are in, which are drawn or about to be.
local function level_count(level, most)
    local count = 0
    for index = 0, most - 1 do
        if scenes.find(string.format("world:hlod%d:%d", level, index)) ~= nil then
            count = count + 1
        end
    end
    return count
end

function far_view:on_update(dt)
    if self.still == nil or self.still > self.settled_frames then
        return
    end
    local cells = #world.cells()
    if cells == 0 then
        return
    end
    if self.unlayered == nil then
        self.unlayered = world.set_layer("bridge_intact", "unloaded")
    end
    local stats = world.stats()
    local loaded = 0
    for _, grid in ipairs(stats.grids) do
        loaded = loaded + grid.activated
    end
    local drawn = string.format("%d of %d cells, %d cell HLODs, %d of level 1 and %d of level 2", loaded, cells,
                                stats.hlods, level_count(1, cells), level_count(2, cells))
    if stats.pending > 0 or stats.parts > 0 or drawn ~= self.drawn or loaded + stats.hlods + stats.hlod_nodes == 0 then
        self.still = 0
        self.drawn = drawn
        return
    end
    self.still = self.still + 1
    if self.still > self.settled_frames then
        log.info("streamed world: the far view draws " .. drawn)
    end
end

return far_view
