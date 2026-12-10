-- A state tree task of the sentry sample's: while the sentry attacks, it
-- turns to face its target and fires every args.interval seconds, counting
-- its shots in the blackboard's "shots". It runs until its state is left.
local fire = { properties = { since = 0 } }

function fire:start(ctx)
    self.since = 0
    return "running"
end

function fire:update(dt, ctx)
    local target = ctx.blackboard:get("target")
    if target ~= nil then
        local offset = target.position - ctx.node.position
        if offset.x * offset.x + offset.y * offset.y > 0.01 then
            ctx.node.euler = vec3(0, 0, math.atan(offset.y, offset.x))
        end
    end
    self.since = self.since + dt
    if self.since >= (ctx.args.interval or 0.5) then
        self.since = 0
        ctx.blackboard:set("shots", (ctx.blackboard:get("shots") or 0) + 1)
    end
    return "running"
end

return fire
