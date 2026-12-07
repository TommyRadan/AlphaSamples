-- Walks the camera of the virtual texture demo (projects/virtual_texture)
-- across the terrain at walking speed, its eyes a fixed height above the
-- ground, looking ahead and a little down, so the virtual albedo's pages
-- stream in ahead of it and out behind it.
--
-- The terrain's albedo is a virtual texture composited from its layers
-- (the terrain's virtual_texels_per_metre), far larger than the project's
-- page atlas, so only the pages the camera sees are resident.
local walker = {
    properties = {
        speed = 1.4, -- metres per second, a walk
        eye_height = 1.7, -- metres above the ground
        look_ahead = 12.0, -- metres ahead of the eyes the camera looks at, on the ground
        heading = 48.0, -- degrees from the terrain's +X towards its +Y: towards its centre
    },
}

function walker:on_start()
    local terrain_node = self.node:scene():find("terrain")
    self.terrain = terrain_node and terrain_node:terrain()
    if self.terrain == nil then
        log.error("virtual_texture: the scene has no terrain node with a terrain component")
        return
    end
    local radians = math.rad(self.heading)
    self.direction = vec3(math.cos(radians), math.sin(radians), 0.0)
    local start = self.node.world_position
    self.x = start.x
    self.y = start.y
    self:place()
end

-- The ground's height under (x, y), or the last one found where there is none (a hole, the edge).
function walker:ground(x, y)
    local height = self.terrain:height_at(x, y)
    if height ~= nil then
        self.last_ground = height
    end
    return self.last_ground or 0.0
end

function walker:place()
    local eye = vec3(self.x, self.y, self:ground(self.x, self.y) + self.eye_height)
    local ahead_x = self.x + self.direction.x * self.look_ahead
    local ahead_y = self.y + self.direction.y * self.look_ahead
    local target = vec3(ahead_x, ahead_y, self:ground(ahead_x, ahead_y))
    self.node.position = eye
    self.node:look_at(target, vec3.world_up())
end

function walker:on_update(dt)
    if self.terrain == nil then
        return
    end
    self.x = self.x + self.direction.x * self.speed * dt
    self.y = self.y + self.direction.y * self.speed * dt
    self:place()
end

return walker
