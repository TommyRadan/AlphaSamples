-- A task of the villager sample's utility asset (content/ai/villager.utility.json):
-- the villager walks to the node the blackboard names under args.spot and,
-- while the activity runs, lowers the need args.need names by args.rate a
-- second, succeeding once the need is below args.done (5 by default). An
-- activity without a need (work) runs until a rival takes its place.
local activity = {}

-- How fast the villager walks to its spot, in metres a second.
local walk_speed = 6

function activity:start(ctx)
    return "running"
end

function activity:update(dt, ctx)
    local spot = ctx.blackboard:get(ctx.args.spot)
    if spot ~= nil then
        local offset = spot.position - ctx.node.position
        offset = vec3(offset.x, offset.y, 0)
        local distance = vec3.length(offset)
        if distance > 0.05 then
            local step = math.min(distance, walk_speed * dt)
            ctx.node.position = ctx.node.position + offset * (step / distance)
        end
    end
    local need = ctx.args.need
    if need == nil then
        return "running"
    end
    local left = math.max(0, (ctx.blackboard:get(need) or 0) - (ctx.args.rate or 0) * dt)
    ctx.blackboard:set(need, left)
    if left < (ctx.args.done or 5) then
        return "success"
    end
    return "running"
end

return activity
