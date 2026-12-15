-- The world UI demo (projects/world_ui): a door terminal in the level, a UI
-- document (ui/terminal.ui.json) drawn into a texture and shown on a quad by
-- the terminal's ui_panel. The script binds the panel's button like any
-- document's and, a second in, presses it as a player's pointer would: along
-- a ray from the camera to the button's middle on the quad, which the engine
-- turns into the point of the document under it. It then checks that the
-- terminal says the door opened, and that a gamepad's navigation reaches the
-- button once the panel is activated. A failed check is an error, which fails
-- a smoke run with --fail-on-error.
local world_ui = {
    properties = {
        terminal = "terminal",
        camera = "camera",
        press_after = 1.0, -- seconds before the script presses the button
        -- The button's middle, in the texture's pixels from its top: the screen panel (368 px tall, centred in the
        -- 400 px texture) ends 16 px above the bottom, and the 72 px button stands 40 px above that.
        button_y = 400 - 16 - 40 - 36,
        texture_height = 400,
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

-- The point of the world where the button's middle is: the quad stands centred on the terminal's node, its top
-- towards +Z.
function world_ui:button_point(terminal, panel)
    local centre = terminal.world_position
    local height = panel.world_size.y
    return vec3(centre.x, centre.y, centre.z + (0.5 - self.button_y / self.texture_height) * height)
end

function world_ui:on_update(dt)
    self.elapsed = self.elapsed + dt
    if self.elapsed >= self.press_after and self.pressed == 0 then
        local scene = self.node:scene()
        local terminal = scene:find(self.terminal)
        local panel = terminal:ui_panel()
        local eye = scene:find(self.camera).world_position
        local target = self:button_point(terminal, panel)
        local hit = ui.click_ray(eye, target - eye)
        assert(hit ~= nil, "the ray from the camera meets the terminal's panel")
        assert(self.pressed == 1, "the ray pressed the terminal's button once")
        assert(self.status.text == "The door is open", "the status says the door opened")

        -- A gamepad's player activates the panel: its button takes the focus, and a cancel backs out of it.
        panel:activate()
        assert(panel.active, "the panel takes the navigation")
        assert(ui.focused() == self.open and self.open.focused, "the panel's button has the focus")
        ui.cancel()
        ui.cancel()
        assert(not panel.active, "two cancels leave the panel")
        log.info("world_ui: a ray from the camera pressed the terminal's button, which opened the door")
    end
end

return world_ui
