-- On a smart object of the park sample: tells the director, through the
-- "park_use" event, each time one of the object's slots is claimed, used
-- or released.
local watch = {}

function watch:on_smart_object_use(kind, user, slot, action)
    events.emit("park_use", { kind = kind, user = user, slot = slot, object = self.node, action = action })
end

return watch
