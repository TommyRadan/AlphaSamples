-- The widgets demo (projects/widgets): every widget kind of a UI document,
-- laid out by ui/widgets.ui.json and styled by ui/widgets.uistyle. On start
-- the script drives each widget through the API, as a player's clicks and
-- drags would, and checks the events each one fires; then it fills the
-- progress bar over and over. A failed check is an error, which fails a
-- smoke run with --fail-on-error.
local widgets = {
    properties = {
        layout = "ui/widgets.ui.json",
        font = "engine:/fonts/DejaVuSans-ascii.ttf",
        period = 4.0, -- seconds for the progress bar to fill
    },
}

function widgets:on_start()
    local ui = self.node:load_ui(self.layout, { font = self.font })
    self.ui = ui
    local heard = {}
    local function listen(name, event)
        ui:widget(name):on(event, function(value)
            heard[#heard + 1] = name .. " " .. event .. " " .. tostring(value)
        end)
    end
    for _, name in ipairs({ "play", "sound", "vsync" }) do
        listen(name, "click")
    end
    for _, name in ipairs({ "sound", "vsync", "volume", "loading" }) do
        listen(name, "value_changed")
    end

    -- A button clicks; a toggle flips and clicks; a slider steps and holds to its range.
    ui:widget("play"):click()
    ui:widget("sound"):click()
    ui:widget("vsync"):click()
    ui:widget("volume").value = 3.4
    ui:widget("volume").value = 42
    ui:widget("loading").value = 0.5
    local expected = {
        "play click 0.0",
        "sound value_changed 0.0",
        "sound click 0.0",
        "vsync value_changed 1.0",
        "vsync click 1.0",
        "volume value_changed 3.0",
        "volume value_changed 10.0",
        "loading value_changed 0.5",
    }
    for index, line in ipairs(expected) do
        assert(heard[index] == line, "event " .. index .. ": expected '" .. line .. "', heard '" ..
            tostring(heard[index]) .. "'")
    end
    assert(#heard == #expected, "heard " .. #heard .. " events, expected " .. #expected)
    assert(ui:widget("sound").value == 0 and ui:widget("vsync").value == 1, "the toggles flipped")
    assert(ui:widget("vsync"):has_state("selected"), "a toggle that is on is selected")

    -- A disabled widget takes no click.
    local count = #heard
    ui:widget("play").disabled = true
    ui:widget("play"):click()
    assert(#heard == count, "a disabled button does not click")
    ui:widget("play").disabled = false

    -- The demo shows the volume back at 7 and the sound on.
    ui:widget("volume").value = 7
    ui:widget("sound"):click()
    log.info("widgets: every widget answered as expected (" .. #heard .. " events)")
    self.time = 0
end

function widgets:on_update(dt)
    self.time = self.time + dt
    local fill = (self.time % self.period) / self.period
    self.ui:widget("loading").value = fill
end

return widgets
