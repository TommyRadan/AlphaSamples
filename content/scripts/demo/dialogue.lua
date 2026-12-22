-- The dialogue demo (projects/dialogue): spoken lines with subtitles
-- (content/audio/dialogue/gate.dialogue.json, Lua's dialogue table). A
-- traveller and a guard trade four lines, each said from its speaker's node
-- and queued on the main channel, so each waits for the one before. While
-- the traveller asks the third, the guard shouts an alarm of a higher
-- priority, which cuts the question short as it starts; the guard's answer
-- follows. The alarm is shouted from the question's own start event, not on
-- a timer of the script's: a line ends with its voice, which the mixer plays
-- in real time, while the script's clock is the game's, and a fixed frame
-- time (--frame-time) or a slow frame sets the two apart, so a timer could
-- fire after the question had ended on its own. Each
-- line's audio is the locale's (English, or German with --locale de); the
-- alarm has English audio alone, which the German run falls back to. The
-- subtitle label shows the speaker's name and the line's text from the
-- events, in the locale shown.
--
-- The script checks that the events come in the order the priorities give
-- and that each subtitle's speaker and text are the string tables' for the
-- locale shown; it logs once when a whole exchange has passed its checks,
-- then starts it again. A check that fails is an error, so a smoke run with
-- --fail-on-error fails on it.
local dialogue_demo = {
    properties = {
        pause = 1.0, -- seconds between exchanges
    },
}

-- The lines of an exchange, in the order they are said, each with its speaker's node and key.
local conversation = {
    { line = "traveller_greet", speaker = "traveller" },
    { line = "guard_reply", speaker = "guard" },
    { line = "traveller_ask", speaker = "traveller" },
    { line = "guard_answer", speaker = "guard" },
}

-- The events an exchange gives, in order.
local expected = {
    "started traveller_greet",
    "finished traveller_greet",
    "started guard_reply",
    "finished guard_reply",
    "started traveller_ask",
    "interrupted traveller_ask by guard_alarm",
    "started guard_alarm",
    "finished guard_alarm",
    "started guard_answer",
    "finished guard_answer",
}

function dialogue_demo:on_start()
    local scene = self.node:scene()
    self.speakers = { traveller = scene:find("traveller"), guard = scene:find("guard") }
    if self.speakers.traveller == nil or self.speakers.guard == nil then
        log.error("dialogue demo: the scene has no traveller or no guard")
        return
    end
    self.exchanges = 0
    self.reported = false
    self.subtitle = scene:create_node("subtitle", self.node):add_label({
        font_size = 28,
        anchor = "bottom",
        pivot = "bottom",
        position = vec2(0, -40),
    })
    self.on_started = events.on("dialogue_line_started", function(event)
        self:heard("started " .. event.line)
        self:check_subtitle(event)
        if event.line == "traveller_ask" and not event.relocalized then
            dialogue.say("guard_alarm", { node = self.speakers.guard })
        end
    end)
    self.on_finished = events.on("dialogue_line_finished", function(event)
        self:heard("finished " .. event.line)
        if event.line == "guard_answer" then
            self:exchange_done()
        end
    end)
    self.on_interrupted = events.on("dialogue_line_interrupted", function(event)
        self:heard("interrupted " .. event.line .. " by " .. event.by)
    end)
    self:begin_exchange()
end

function dialogue_demo:begin_exchange()
    self.events = {}
    self.next_in = nil
    for _, entry in ipairs(conversation) do
        if dialogue.say(entry.line, { node = self.speakers[entry.speaker] }) == nil then
            log.error("dialogue demo: " .. entry.line .. " was dropped")
        end
    end
end

function dialogue_demo:heard(entry)
    self.events[#self.events + 1] = entry
    local index = #self.events
    if expected[index] ~= entry then
        log.error(string.format("dialogue demo: event %d was '%s', not '%s'", index, entry,
                                tostring(expected[index])))
    end
end

-- The subtitle shows the speaker's name and the text in the locale shown.
function dialogue_demo:check_subtitle(event)
    local text = localization.text("dialogue.line." .. event.line)
    local speaker = localization.text("dialogue.speaker." .. (event.line:match("^(%a+)_")))
    if event.text ~= text or event.speaker ~= speaker then
        log.error(string.format("dialogue demo: %s's subtitle is '%s: %s', not '%s: %s'", event.line,
                                event.speaker, event.text, speaker, text))
    end
    if event.duration <= 0 then
        log.error("dialogue demo: " .. event.line .. " lasts no time")
    end
    self.subtitle.text = event.speaker .. ": " .. event.text
end

function dialogue_demo:exchange_done()
    self.exchanges = self.exchanges + 1
    if #self.events ~= #expected then
        log.error(string.format("dialogue demo: an exchange gave %d events, not %d", #self.events, #expected))
    elseif not self.reported then
        self.reported = true
        log.info(string.format("dialogue demo: an exchange in '%s' gave its %d events in order, the alarm "
                               .. "cutting the question short", localization.locale(), #self.events))
    end
    self.next_in = self.pause
end

function dialogue_demo:on_update(dt)
    if self.speakers == nil then
        return
    end
    if self.next_in ~= nil then
        self.next_in = self.next_in - dt
        if self.next_in <= 0 then
            self.subtitle.text = ""
            self:begin_exchange()
        end
    end
end

function dialogue_demo:on_destroy()
    if self.on_started ~= nil then
        events.off(self.on_started)
        events.off(self.on_finished)
        events.off(self.on_interrupted)
    end
    dialogue.stop()
end

return dialogue_demo
