-- The forest demo (projects/forest): a camera walks the dirt path that
-- winds across a square kilometre of hills, through more than a million
-- plants of the ground's foliage layer (grass on the meadows, bushes and
-- trees on the forest floor), drawn as instances that sway in a wind that
-- gusts and turns. It walks a fixed step a frame, at eye height over the
-- terrain, so a headless run covers the same stretch whatever its frame
-- rate, and checks that the layer holds a million plants and that no frame
-- draws more cells or plants than the demo's budget; a check that fails is
-- an error, so a smoke run with --fail-on-error fails on it. Every few
-- seconds it logs what the layer drew.
local director = {
    properties = {
        step = 0.5, -- metres the camera walks a frame
        west = -420.0, -- where the walk turns, in x
        east = 420.0,
        eye = 1.7, -- metres above the ground
        least_plants = 1000000, -- the plants the layer has to hold
        most_draws = 1200, -- the most instanced draws a frame may issue
        most_drawn = 120000, -- the most plants a frame's cells may hold
        report_every = 120, -- frames between the logs
    },
}

-- The dirt path's centre line (scripts/generate_forest_content.py).
local function path_y(x)
    return 120.0 * math.sin(x / 150.0)
end

function director:on_start()
    local ground = self.node:scene():find("ground")
    self.terrain = ground and ground:terrain()
    self.foliage = ground and ground:foliage()
    if self.terrain == nil or self.foliage == nil then
        log.error("forest: the scene has no ground with a terrain and a foliage layer")
    end
    self.x = self.west
    self.direction = 1
    self.frame = 0
    self.checked_count = false
    self.over_budget = false
end

-- Where the camera stands at x along the path, and the point it looks at.
function director:pose(x)
    local y = path_y(x)
    local height = self.terrain:height_at(x, y) or 0.0
    local ahead_x = x + 12.0 * self.direction
    local ahead_y = path_y(ahead_x)
    local ahead_height = self.terrain:height_at(ahead_x, ahead_y) or height
    return vec3(x, y, height + self.eye), vec3(ahead_x, ahead_y, ahead_height + self.eye - 0.6)
end

-- A wind that gusts every few seconds and slowly turns.
function director:blow()
    local t = self.frame / 60.0
    local gust = math.max(0.0, math.sin(t * 0.9)) ^ 2
    local heading = 0.6 + 0.4 * math.sin(t * 0.07)
    self.foliage.wind_direction = vec2(math.cos(heading), math.sin(heading))
    self.foliage.wind_strength = 0.1 + 0.25 * gust
end

function director:check(stats)
    if not self.checked_count then
        self.checked_count = true
        if stats.instances < self.least_plants then
            log.error(string.format("forest: the layer holds %d plants, fewer than %d", stats.instances,
                self.least_plants))
        else
            log.info(string.format("forest: the layer holds %d plants", stats.instances))
        end
    end
    if not self.over_budget and (stats.draws > self.most_draws or stats.instances_drawn > self.most_drawn) then
        self.over_budget = true
        log.error(string.format("forest: a frame drew %d draws of %d plants, over the budget of %d draws of %d",
            stats.draws, stats.instances_drawn, self.most_draws, self.most_drawn))
    end
    if self.frame % self.report_every == 0 then
        log.info(string.format("forest: at x %.0f, %d of %d cells drawn, %d plants in them, %d culled, %d draws",
            self.x, stats.cells_drawn, stats.cells_drawn + stats.cells_culled, stats.instances_drawn,
            stats.instances_culled, stats.draws))
    end
end

function director:on_update(_)
    if self.terrain == nil or self.foliage == nil then
        return
    end
    self.frame = self.frame + 1
    self.x = self.x + self.step * self.direction
    if self.x > self.east or self.x < self.west then
        self.direction = -self.direction
        self.x = math.max(self.west, math.min(self.east, self.x))
    end
    local eye, target = self:pose(self.x)
    self.node.position = eye
    self.node:look_at(target)
    self:blow()
    -- The statistics are the last extraction's: none before the first.
    local stats = self.foliage:stats()
    if stats.instances > 0 then
        self:check(stats)
    end
end

return director
