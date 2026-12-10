-- The interactive music demo (projects/interactive_music): music made of
-- stems that play in lock step and change with the game, on the mixer's
-- music bus (content/audio/music/interactive.music.json, Lua's music table).
-- It plays the explore state, a pad with a pulse the "intensity" parameter
-- brings in and out; after two bars it moves to combat, which lands on the
-- next bar through a one-bar riser whose pickup starts a beat early, then
-- plays bass and drums with a stinger on a beat; after three bars of combat
-- it moves back to explore at the end of the playing segment, fading in.
-- The cube jumps on every beat and more on every bar.
--
-- The script hears every beat and bar the music reaches (the "music_beat"
-- and "music_bar" events) and checks that the beats keep to one grid, a
-- beat's frames apart on the mix's clock, and that every change of state
-- landed on the first beat of a bar; it logs once when two changes have, and
-- a check that fails is an error, so a smoke run with --fail-on-error fails
-- on it.
local interactive_music_demo = {
    properties = {
        music = "audio/music/interactive.music.json",
        explore_bars = 2, -- bars of explore before combat
        combat_bars = 3, -- bars of combat before explore
    },
}

function interactive_music_demo:on_start()
    local scene = self.node:scene()
    self.cube = scene:find("beat")
    if not music.play(self.music, "explore") then
        log.error("interactive music demo: the music did not play")
        return
    end
    self.bars_in_state = 0
    self.changes = 0
    self.beats = 0
    self.stingers = 0
    self.reported = false
    self.time = 0
    self.jump = 0
    self.status = scene:create_node("status", self.node):add_label({
        font_size = 24,
        anchor = "top_left",
        pivot = "top_left",
        position = vec2(24, 24),
    })

    self.on_beat = events.on("music_beat", function(beat)
        self:heard_beat(beat)
    end)
    self.on_bar = events.on("music_bar", function(bar)
        self:heard_bar(bar)
    end)
end

-- Every beat follows the last by a beat's frames, and a beat of a new state is a downbeat.
function interactive_music_demo:heard_beat(beat)
    self.beats = self.beats + 1
    local last = self.last_beat
    if last ~= nil then
        local step = beat.frame - last.frame
        if math.abs(step - music.beat_frames()) > 1 then
            log.error(string.format("interactive music demo: a beat came %d frames after the last, not %.0f",
                                    step, music.beat_frames()))
        end
        if beat.state ~= last.state then
            if beat.beat ~= 1 then
                log.error(string.format("interactive music demo: %s began on beat %d of a bar, not its first",
                                        beat.state, beat.beat))
            else
                self.changes = self.changes + 1
            end
        end
    end
    self.last_beat = beat
    self.jump = beat.beat == 1 and 1.0 or 0.4
    if not self.reported and self.changes >= 2 then
        self.reported = true
        log.info(string.format("interactive music demo: %d changes of state landed on a bar, %d beats in step, "
                               .. "%d stingers", self.changes, self.beats, self.stingers))
    end
end

-- The game's side: explore for a while, then combat, then back, the stinger on combat's second bar.
function interactive_music_demo:heard_bar(bar)
    self.bars_in_state = self.bars_in_state + 1
    local state = music.state()
    if state ~= bar.state then
        return -- a change is on its way
    end
    if state == "explore" and self.bars_in_state >= self.explore_bars then
        self.bars_in_state = 0
        music.set_state("combat")
    elseif state == "combat" then
        if self.bars_in_state == 2 and music.stinger("hit") ~= nil then
            self.stingers = self.stingers + 1
        end
        if self.bars_in_state >= self.combat_bars then
            self.bars_in_state = 0
            music.set_state("explore")
        end
    end
end

function interactive_music_demo:on_update(dt)
    if not music.playing() then
        return
    end
    -- The pulse comes and goes over twelve seconds.
    self.time = self.time + dt
    music.set_parameter("intensity", 0.5 - 0.5 * math.cos(self.time / 12 * 2 * math.pi))
    self.jump = math.max(self.jump - dt * 4, 0)
    if self.cube ~= nil then
        local size = 1 + 0.3 * self.jump
        self.cube.scale = vec3(size, size, size)
    end
    local beat = self.last_beat
    self.status.text = string.format("%s    bar %d beat %d    intensity %.2f", music.state(),
                                     beat ~= nil and beat.bar or 0, beat ~= nil and beat.beat or 0,
                                     music.parameter("intensity"))
end

function interactive_music_demo:on_destroy()
    if self.on_beat ~= nil then
        events.off(self.on_beat)
        events.off(self.on_bar)
    end
    music.stop(0.5)
end

return interactive_music_demo
