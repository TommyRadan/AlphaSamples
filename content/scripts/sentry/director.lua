-- The sentry sample's director. A sentry (the scene's "sentry" node: a
-- perception component and a state tree, content/ai/sentry.statetree.json)
-- stands idle; the director plays the intruder and the alarm and checks,
-- step by step, that the sentry:
-- 1. starts idle;
-- 2. goes on alert when the alarm event is sent to its state tree, and
--    stands down to idle once it has been alert three seconds;
-- 3. attacks the intruder once it steps out in front of it, firing at it;
-- 4. goes on alert once the intruder slips out of its sight, then stands
--    down to idle again.
-- Each step must come within its own budget of game time. A step whose
-- budget runs out is an error, so a smoke run with --fail-on-error fails on
-- it; a run that ends before a step's budget is spent fails nothing. Once
-- every check has passed, the round starts again.
local director = {}

-- Where the intruder waits, far behind the sentry and out of its range.
local hidden = vec3(-40, 0, 0)
-- How far in front of the sentry the intruder steps out.
local step_out = 6

function director:on_start()
    self.time = 0
    self.since = 0
    self.phase = "idle"
    local scene = self.node:scene()
    self.sentry = scene:find("sentry")
    self.intruder = scene:find("intruder")
    if self.sentry == nil or self.intruder == nil then
        log.error("sentry: the scene needs a sentry and an intruder")
        self.phase = "failed"
        return
    end
    self.tree = self.sentry:get_component("state_tree")
    perception.set_debug_draw(true)
end

-- The state the sentry's state tree is in: "idle", "alert", "attack" or
-- "stand_down", or nil before it selects one.
function director:state()
    return self.tree:state()
end

function director:enter(phase)
    self.phase = phase
    self.since = self.time
end

-- True once done() holds; an error, and the checks end, when it has not
-- within seconds of the step starting.
function director:within(seconds, done, what)
    if done() then
        return true
    end
    if self.time - self.since > seconds then
        log.error("sentry: " .. what .. " within " .. seconds .. " s")
        self.phase = "failed"
    end
    return false
end

function director:on_update(dt)
    self.time = self.time + dt
    local phase = self.phase
    if phase == "idle" then
        if self:within(2, function() return self:state() == "idle" end, "the sentry did not stand idle") then
            self.tree:send_event("alarm")
            self:enter("alarm")
        end
    elseif phase == "alarm" then
        if self:within(1, function() return self:state() == "alert" end, "the sentry did not hear the alarm") then
            log.info("sentry: the alarm put the sentry on alert")
            self:enter("alert")
        end
    elseif phase == "alert" then
        if self:within(5, function() return self:state() == "idle" end,
                "the sentry did not stand down after the alarm") then
            if self.time - self.since < 2.5 then
                log.error("sentry: the sentry stood down after " .. (self.time - self.since) .. " s, not 3 s")
                self.phase = "failed"
                return
            end
            -- The intruder steps out in front of the sentry.
            local forward = self.sentry.forward
            self.intruder.position = self.sentry.position + vec3(forward.x, forward.y, 0) * step_out
            self.shots = self.tree:blackboard():get("shots") or 0
            self:enter("spotted")
        end
    elseif phase == "spotted" then
        if self:within(2, function() return self:state() == "attack" end,
                "the sentry did not attack the intruder in front of it") then
            log.info("sentry: the sentry saw the intruder and attacks")
            self:enter("attack")
        end
    elseif phase == "attack" then
        if self:within(3, function() return (self.tree:blackboard():get("shots") or 0) >= self.shots + 2 end,
                "the sentry did not fire at the intruder") then
            -- The intruder slips away.
            self.intruder.position = hidden
            self:enter("lost")
        end
    elseif phase == "lost" then
        if self:within(2, function() return self:state() == "alert" end,
                "the sentry did not go on alert once the intruder slipped away") then
            log.info("sentry: the intruder slipped away; the sentry is on alert")
            self:enter("search")
        end
    elseif phase == "search" then
        if self:within(5, function() return self:state() == "idle" end,
                "the sentry did not stand down after losing the intruder") then
            log.info("sentry: every check passed; the round starts again")
            self:enter("rest")
        end
    elseif phase == "rest" and self.time - self.since > 1 then
        self:enter("idle")
    end
end

return director
