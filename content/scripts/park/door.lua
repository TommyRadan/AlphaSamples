-- The park sample's door, a smart object whose slot offers "open": it swings
-- its leaf open while a visitor uses it and shut once released, and tells
-- the director as watch.lua does.
local door = { properties = { open = false } }

function door:on_start()
    self.leaf = self.node:find("door_leaf")
end

function door:on_smart_object_use(kind, user, slot, action)
    if kind == "used" then
        self.open = true
    elseif kind == "released" then
        self.open = false
    end
    if self.leaf ~= nil then
        self.leaf.euler = vec3(0, 0, self.open and 1.4 or 0)
    end
    events.emit("park_use", { kind = kind, user = user, slot = slot, object = self.node, action = action,
                              open = self.open })
end

return door
