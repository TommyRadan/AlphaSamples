-- The dlc project's director. The door at the end of the yard opens onto the
-- bonus level, whose content is a downloadable chunk (projects/dlc/project.json's
-- "chunks"): the door stays shut while the chunk is not installed, the
-- director mounts the chunk as soon as it is installed, even while the game
-- runs, and once it is mounted takes the door away and loads the bonus level
-- behind it. Each step is logged for scripts/check.sh, which runs the cooked
-- project without the chunk, with it and with it copied in while it runs.
local director = {}

-- How often, in seconds, the director looks for the chunk while it is not mounted.
local poll_seconds = 0.25
local bonus_scene = "dlc/bonus/scenes/bonus.scene.json"

function director:on_start()
    self.door = self.node:scene():find("door")
    self.waited = 0
    self.opened = false
    events.on("chunk_mounted", function(event)
        if event.name == "bonus" then
            self:open()
        end
    end)
    events.on("scene_loaded", function(event)
        if event.reference == bonus_scene then
            self:check_open(event.scene)
        end
    end)
    if content.is_mounted("bonus") then
        self:open()
    else
        log.info("dlc: the door is shut: the bonus chunk is not installed")
    end
end

function director:open()
    if self.opened then
        return
    end
    self.opened = true
    self.door.active = false
    scenes.load(bonus_scene, { additive = true })
    log.info("dlc: the bonus chunk is mounted: the door opens")
end

-- The door is open exactly when the bonus level is there to walk into.
function director:check_open(bonus)
    if self.door.active_in_hierarchy then
        log.error("dlc: the bonus level loaded behind a shut door")
    elseif bonus:find("bonus_trophy") == nil then
        log.error("dlc: the bonus level has no trophy")
    else
        log.info("dlc: the door is open onto the bonus level")
    end
end

function director:on_update(dt)
    if self.opened then
        return
    end
    if self.door.active_in_hierarchy == false then
        log.error("dlc: the door opened without the bonus chunk")
    end
    self.waited = self.waited + dt
    if self.waited < poll_seconds then
        return
    end
    self.waited = 0
    if content.is_installed("bonus") then
        local mounted, reason = content.mount("bonus")
        if not mounted then
            log.error("dlc: the bonus chunk is installed but does not mount: " .. tostring(reason))
        end
    end
end

return director
