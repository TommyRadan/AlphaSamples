-- The villager sample's director. A villager (the scene's "villager" node:
-- a behaviour tree component running content/ai/villager.utility.json)
-- chooses between eating, sleeping and working by utility: its hunger and
-- fatigue, on its blackboard, grow while the day goes on, eating and
-- sleeping bring them down, and working is worth less the more tired it is.
-- The director grows the needs and checks, choice by choice, the villager's
-- day: it works, eats, goes back to work, sleeps, goes back to work, and
-- does the same once more; each choice must come within its own budget of
-- game time after the one before. A choice whose budget runs out, or a
-- choice out of order, is an error, so a smoke run with --fail-on-error
-- fails on it; a run that ends before a budget is spent fails nothing. Once
-- the day has been checked, the needs are as they were at its start, the
-- villager still working, and the next day begins.
local director = {}

-- How fast the needs grow, a second.
local hunger_rate = 15
local fatigue_rate = 9

-- The choices of a day, and the seconds of game time each may take to come
-- after the one before.
local day = { "work", "eat", "work", "sleep", "work", "eat", "work", "sleep", "work" }
local budget = 6

-- The needs as a day starts.
local start_hunger = 10
local start_fatigue = 0

function director:on_start()
    self.time = 0
    self.since = 0
    self.step = 1
    self.expected = day[1]
    self.days = 0
    self.failed = false
    local scene = self.node:scene()
    self.villager = scene:find("villager")
    if self.villager == nil then
        log.error("villager: the scene needs a villager")
        self.failed = true
        return
    end
    self.tree = self.villager:get_component("behavior_tree")
    local board = self.tree:blackboard()
    for _, spot in ipairs({ "table", "bed", "field" }) do
        board:set(spot, scene:find(spot))
    end
end

-- The option the villager runs: the last node of its tree's active path, or nil.
function director:choice()
    local path = self.tree:active_path()
    if #path < 2 then
        return nil
    end
    return path[#path]
end

function director:describe_scores()
    local scores = self.tree:scores()
    return string.format("eat %.2f, sleep %.2f, work %.2f", scores.eat or 0, scores.sleep or 0, scores.work or 0)
end

function director:on_update(dt)
    if self.failed then
        return
    end
    self.time = self.time + dt
    local board = self.tree:blackboard()
    board:set("hunger", math.min(100, (board:get("hunger") or 0) + hunger_rate * dt))
    board:set("fatigue", math.min(100, (board:get("fatigue") or 0) + fatigue_rate * dt))

    local choice = self:choice()
    if choice ~= nil and choice ~= self.current then
        self.current = choice
        if choice ~= self.expected then
            log.error("villager: chose to " .. choice .. " where it should " .. self.expected .. " (" ..
                self:describe_scores() .. ")")
            self.failed = true
            return
        end
        log.info(string.format("villager: %.1f s: chose to %s (%s; hunger %.0f, fatigue %.0f)", self.time, choice,
            self:describe_scores(), board:get("hunger"), board:get("fatigue")))
        if self.step == #day then
            -- The day is checked: the next one starts from the same needs, the villager working.
            self.days = self.days + 1
            log.info("villager: day " .. self.days .. " passed; the next one begins")
            board:set("hunger", start_hunger)
            board:set("fatigue", start_fatigue)
            self.step = 1
        end
        self.step = self.step + 1
        self.expected = day[self.step]
        self.since = self.time
    elseif self.time - self.since > budget then
        log.error("villager: did not choose to " .. self.expected .. " within " .. budget .. " s (" ..
            self:describe_scores() .. ")")
        self.failed = true
    end
end

return director
