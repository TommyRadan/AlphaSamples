-- A behaviour tree task of the guard sample's: sets the blackboard's
-- "waypoint" to the next point of the guard's patrol round and succeeds.
-- Each guard's leaf keeps its own place in the round (self.index).
local next_waypoint = { properties = { index = 0 } }

local round = { vec3(-11, -7, 0), vec3(-11, 7, 0), vec3(-1, 7, 0), vec3(-1, -7, 0) }

function next_waypoint:start(ctx)
    self.index = self.index % #round + 1
    ctx.blackboard:set("waypoint", round[self.index])
    return "success"
end

return next_waypoint
