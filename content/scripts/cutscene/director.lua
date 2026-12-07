-- Plays the cutscene sample's sequence (projects/cutscene,
-- cutscenes/arrival.sequence.json) through its node's sequence player once
-- the robot has spawned, logs the events the sequence emits as it passes
-- them, and plays it again a while after it ends, so a headless run sees
-- it more than once. The sequence moves the robot along the path, cuts
-- from a camera that tracks it to a close shot of the stage, lights the
-- stage, raises the trophy and plays the speaker; between two showings
-- the game's own camera renders.
local director = {
    properties = {
        replay_seconds = 2.0, -- seconds between the end of a showing and the next
        showings = 0, -- how many times the sequence has started
    },
}

function director:on_start()
    self.player = self.node:get_component("sequence_player")
    self.wait = nil
    events.on("actor_ready", function()
        self:show()
    end)
    events.on("robot_arrived", function(event)
        log.info(string.format("cutscene: the robot has arrived (%.1f s)", event.time))
    end)
    events.on("trophy_shown", function(event)
        log.info(string.format("cutscene: the trophy is shown (%.1f s)", event.time))
    end)
    events.on("cutscene_done", function(event)
        log.info(string.format("cutscene: showing %d is over (%.1f s, from %s)", self.showings, event.time,
            event.sequence.name))
        self.wait = self.replay_seconds
    end)
end

function director:show()
    self.showings = self.showings + 1
    log.info(string.format("cutscene: showing %d of %.1f s starts", self.showings, self.player:length()))
    self.player:play()
end

function director:on_update(dt)
    if self.wait ~= nil and not self.player:is_playing() then
        self.wait = self.wait - dt
        if self.wait <= 0 then
            self.wait = nil
            self:show()
        end
    end
end

return director
