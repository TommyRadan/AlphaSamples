-- A state tree condition of the sentry sample's: holds once the sentry no
-- longer sees a target (its perception erased the blackboard's "target").
local target_lost = {}

function target_lost:check(ctx)
    return not ctx.blackboard:has("target")
end

return target_lost
