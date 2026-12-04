-- Keeps loading levels beside the startup scene (projects/soundtrack): every
-- interval the next level in the list is loaded additively and, once it is
-- in, the one before it unloaded, so the music streaming from the startup
-- scene plays on across every load.
local level_cycle = {
    properties = {
        interval = 2.0, -- seconds between two loads
    },
}

local levels = {
    "scenes/crate.scene.json",
    "scenes/scene_graph.scene.json",
    "scenes/lod.scene.json",
}

function level_cycle:on_start()
    self.next = 1
    self.elapsed = 0
    events.on("scene_loaded", function(event)
        if self.current ~= nil then
            scenes.unload(self.current)
        end
        self.current = event.scene
    end)
    self:load_next()
end

function level_cycle:load_next()
    scenes.load(levels[self.next], { additive = true })
    self.next = self.next % #levels + 1
end

function level_cycle:on_update(dt)
    self.elapsed = self.elapsed + dt
    if self.elapsed >= self.interval then
        self.elapsed = self.elapsed - self.interval
        self:load_next()
    end
end

return level_cycle
