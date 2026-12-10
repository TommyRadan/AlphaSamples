-- The sound propagation demo (projects/sound_propagation): sound going
-- around walls through rooms and portals (the audio_room and audio_portal
-- components). A radio plays in the west room; the listener stands in the
-- east room, at the other end of a corridor whose east door opens and
-- shuts every few seconds. With the door open the radio is heard through
-- the west doorway, the corridor and the door, from the door's direction,
-- muffled a little by the bends; with the door shut only the sound through
-- the walls is left, quieter and duller. The corridor and the west room
-- are rooms with a reverb.
--
-- While the door has been open a while the script checks that the radio is
-- placed toward the doorway; while it has been shut a while, that the
-- radio no longer comes through it; and over a cycle, that the effects bus
-- was quieter with the door shut. It logs once when a cycle has passed. A
-- check that fails is an error, so a smoke run with --fail-on-error fails
-- on it.
local sound_propagation_demo = {
    properties = {
        open_for = 4.0, -- seconds the door stays open, then shut
        swing = 0.75, -- seconds it takes to open or shut
        settle = 1.5, -- seconds after a swing before the checks
    },
}

function sound_propagation_demo:on_start()
    local scene = self.node:scene()
    self.radio = scene:find("radio")
    self.door = scene:find("door")
    self.doorway = scene:find("east_doorway")
    if self.radio == nil or self.door == nil or self.doorway == nil then
        log.error("sound propagation demo: the scene has no radio, door or doorway")
        return
    end
    self.time = 0
    self.open_levels = { sum = 0, count = 0 }
    self.shut_levels = { sum = 0, count = 0 }
    self.reported = false
    self.status = scene:create_node("status", self.node):add_label({
        font_size = 24,
        anchor = "top_left",
        pivot = "top_left",
        position = vec2(24, 24),
    })
end

-- How open the door is at time t of its cycle, and the time since it last finished moving and whether it is open.
function sound_propagation_demo:door_at(t)
    local cycle = 2 * (self.open_for + self.swing)
    local at = t % cycle
    if at < self.open_for then
        return 1, at, true
    elseif at < self.open_for + self.swing then
        return 1 - (at - self.open_for) / self.swing, 0, nil
    elseif at < 2 * self.open_for + self.swing then
        return 0, at - self.open_for - self.swing, false
    end
    return (at - 2 * self.open_for - self.swing) / self.swing, 0, nil
end

function sound_propagation_demo:on_update(dt)
    if self.radio == nil then
        return
    end
    self.time = self.time + dt
    local amount, still, open = self:door_at(self.time)
    self.doorway:get_component("audio_portal").open = amount
    local position = self.door.position
    self.door.position = vec3(position.x, position.y, 1.5 + 3 * amount)

    local source = self.radio:audio_source()
    local level = audio.bus("effects").level
    if open ~= nil and still > self.settle then
        if open then
            local apparent = source.apparent_position
            if not source.propagated or math.abs(apparent.x - 4) > 0.1 or math.abs(apparent.y) > 0.76 then
                log.error(string.format("sound propagation demo: with the door open the radio is placed at "
                                        .. "(%.2f, %.2f), not toward the doorway", apparent.x, apparent.y))
            end
            self.open_levels.sum = self.open_levels.sum + level
            self.open_levels.count = self.open_levels.count + 1
        else
            if source.propagation_weight > 0.3 then
                log.error(string.format("sound propagation demo: with the door shut %.2f of the radio still comes "
                                        .. "through it", source.propagation_weight))
            end
            self.shut_levels.sum = self.shut_levels.sum + level
            self.shut_levels.count = self.shut_levels.count + 1
        end
    end
    if not self.reported and self.open_levels.count > 5 and self.shut_levels.count > 5 then
        self.reported = true
        local open_level = self.open_levels.sum / self.open_levels.count
        local shut_level = self.shut_levels.sum / self.shut_levels.count
        if shut_level >= open_level then
            log.error(string.format("sound propagation demo: the radio was no quieter with the door shut "
                                    .. "(%.4f against %.4f)", shut_level, open_level))
        else
            log.info(string.format("sound propagation demo: the radio came from the doorway while it was open "
                                   .. "and fell from %.4f to %.4f once it shut", open_level, shut_level))
        end
    end
    self.status.text = string.format("door %.0f%% open    radio through the door %.0f%%", amount * 100,
                                     source.propagation_weight * 100)
end

return sound_propagation_demo
