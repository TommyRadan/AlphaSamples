-- The park sample's director. Five visitors (navigation agents running
-- content/ai/park_visitor.btree.json) share three two-seat benches, a
-- vending machine and a door, smart objects whose slots they find, claim,
-- walk to, use and release with the use_smart_object task. Every claim,
-- use and release reaches the director as a "park_use" event from the
-- objects' scripts, and it checks that:
-- 1. no slot ever has two users: a slot is claimed only while free and
--    released only by its user;
-- 2. each visitor's claims run their hooks in order: claimed, used,
--    released, one claim at a time;
-- 3. the door is open while a visitor uses it;
-- 4. within its budget of game time, every visitor has sat on a bench,
--    the machine has served two of them and the door has opened.
-- A failed check is an error, so a smoke run with --fail-on-error fails on
-- it; a run that ends before the budget is spent fails nothing.
local director = {}

local budget = 45

function director:on_start()
    self.time = 0
    self.done = false
    self.failed = false
    -- The user of each claimed slot, and the claim each visitor holds, by name.
    self.occupant = {}
    self.holding = {}
    self.sat = {}
    self.bought = 0
    self.opened = 0
    events.on("park_use", function(use) self:heard(use) end)
end

function director:fail(message)
    if not self.failed then
        log.error("park: " .. message)
        self.failed = true
    end
end

function director:heard(use)
    local user = use.user and use.user.name or "?"
    local slot = use.slot and use.slot.name or "?"
    if use.kind == "claimed" then
        if self.occupant[slot] ~= nil then
            self:fail(slot .. " was claimed by " .. user .. " while " .. self.occupant[slot] .. " held it")
        end
        if self.holding[user] ~= nil then
            self:fail(user .. " claimed " .. slot .. " while holding " .. self.holding[user].slot)
        end
        self.occupant[slot] = user
        self.holding[user] = { slot = slot, used = false }
    elseif use.kind == "used" then
        local held = self.holding[user]
        if held == nil or held.slot ~= slot or held.used then
            self:fail(user .. " used " .. slot .. " out of order")
            return
        end
        held.used = true
        if use.action == "open" and not use.open then
            self:fail("the door did not open for " .. user)
        end
    elseif use.kind == "released" then
        local held = self.holding[user]
        if held == nil or held.slot ~= slot or self.occupant[slot] ~= user then
            self:fail(user .. " released " .. slot .. ", which it did not hold")
            return
        end
        if held.used then
            if use.action == "sit" then
                self.sat[user] = true
            elseif use.action == "buy" then
                self.bought = self.bought + 1
            elseif use.action == "open" then
                self.opened = self.opened + 1
            end
        end
        self.occupant[slot] = nil
        self.holding[user] = nil
    end
end

function director:on_update(dt)
    self.time = self.time + dt
    if self.done or self.failed then
        return
    end
    if self.time < 1 and navigation.ready() then
        navigation.set_debug_draw(true)
        smart_objects.set_debug_draw(true)
    end
    local seated = 0
    for _ in pairs(self.sat) do
        seated = seated + 1
    end
    if seated == 5 and self.bought >= 2 and self.opened >= 1 then
        log.info("park: every check passed: five visitors sat, " .. self.bought .. " bought and the door opened "
            .. self.opened .. " times in " .. string.format("%.1f", self.time) .. " s")
        self.done = true
    elseif self.time > budget then
        self:fail("within " .. budget .. " s only " .. seated .. " visitors sat, " .. self.bought
            .. " bought and the door opened " .. self.opened .. " times")
    end
end

return director
