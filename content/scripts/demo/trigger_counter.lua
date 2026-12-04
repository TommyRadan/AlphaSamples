-- Counts what enters the trigger collider on its node, by the name of the
-- node that entered. The physics materials demo
-- (projects/physics_materials) puts it on a trigger whose layer the
-- project's collision matrix keeps from the debris layer, so only the
-- crates are counted; a debris cube that gets in is an error.
local trigger_counter = {
    properties = {
        crates = 0, -- crates that entered
        debris = 0, -- debris cubes that entered: 0 while the layer matrix holds
    },
}

function trigger_counter:on_trigger_enter(other)
    if other.name == "debris" then
        self.debris = self.debris + 1
        log.error("trigger counter: a debris cube entered the trigger, which its layer should not meet")
    elseif other.name == "crate" then
        self.crates = self.crates + 1
        log.info("trigger counter: crate " .. self.crates .. " entered the trigger")
    end
end

return trigger_counter
