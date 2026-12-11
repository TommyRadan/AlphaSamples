-- The world UI demo (projects/world_ui): a door terminal in the level, a UI
-- document (ui/terminal.ui.json) drawn into a texture and shown on a quad by
-- the terminal's ui_panel. The script binds the panel's button like any
-- document's, presses it from code a second in, as a player would, and
-- checks that the terminal says the door opened. A failed check is an
-- error, which fails a smoke run with --fail-on-error.
local world_ui = {
    properties = {
        terminal = "terminal",
        press_after = 1.0, -- seconds before the script presses the button
    },
}

function world_ui:on_start()
    local terminal = self.node:scene():find(self.terminal)
    assert(terminal ~= nil, "the scene has a node named " .. self.terminal)
    local panel = terminal:ui_panel()
    assert(panel ~= nil, "the terminal has a ui_panel")
    local size = panel.world_size
    assert(math.abs(size.x - panel.size) < 1e-4, "the quad is as wide as the panel's size")
    assert(math.abs(size.y - panel.size * panel.height / panel.width) < 1e-4, "and as tall as its aspect")

    local ui = panel:ui()
    assert(ui ~= nil, "the panel built its document")
    self.status = ui:widget("status")
    self.pressed = 0
    ui:widget("open"):on("click", function()
        self.pressed = self.pressed + 1
        self.status.text = "The door is open"
    end)
    self.open = ui:widget("open")
    self.elapsed = 0.0
end

function world_ui:on_update(dt)
    self.elapsed = self.elapsed + dt
    if self.elapsed >= self.press_after and self.pressed == 0 then
        self.open:click()
        assert(self.pressed == 1, "the terminal's button clicked once")
        assert(self.status.text == "The door is open", "the status says the door opened")
        log.info("world_ui: the terminal's button opened the door")
    end
end

return world_ui
