-- The widgets demo (projects/widgets): every widget kind of a UI document,
-- laid out by ui/widgets.ui.json and styled by ui/widgets.uistyle. On start
-- the script drives each widget through the API, as a player's clicks and
-- drags would, and checks the events each one fires; then it fills the
-- progress bar and the progress ring over and over. A failed check is an
-- error, which fails a smoke run with --fail-on-error.
-- The UI's input from code; on_start's own ui is the document it loads.
local menu = ui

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
    -- A list view makes rows for what shows, and binds each to the item it shows as it scrolls.
    local bound = {}
    ui:widget("saves"):on("bind", function(index, row)
        bound[#bound + 1] = index
        ui:widget(row .. "/caption").text = string.format("Save slot %d", index + 1)
    end)
    ui:widget("saves").scroll = 64
    -- 32-point rows: at 64 points the third item is the first that shows.
    local first = math.huge
    for _, index in ipairs(bound) do
        first = math.min(first, index)
    end
    assert(#bound > 0 and first == 2, "the rows from the third item on are bound at 64 points")
    assert(ui:widget("saves").scroll == 64, "the list scrolled")
    ui:widget("saves").scroll = 0

    -- A tab view's tab buttons select its pages.
    local pages = {}
    ui:widget("views"):on("value_changed", function(page)
        pages[#pages + 1] = page
    end)
    ui:widget("views/tab_1"):click()
    ui:widget("views/tab_0"):click()
    assert(#pages == 2 and pages[1] == 1 and pages[2] == 0, "the tabs selected their pages")

    -- A dropdown opens on a click and its option selects itself and closes it.
    local chosen = {}
    ui:widget("difficulty"):on("value_changed", function(option)
        chosen[#chosen + 1] = option
    end)
    ui:widget("difficulty"):click()
    assert(ui:widget("difficulty").is_open, "the dropdown opened")
    ui:widget("difficulty/option_2"):click()
    assert(not ui:widget("difficulty").is_open and #chosen == 1 and chosen[1] == 2, "the option was chosen")
    ui:widget("difficulty").value = 1

    -- The quit button asks in a dialog, which answers close.
    ui:widget("quit"):on("click", function()
        ui:widget("confirm"):open()
    end)
    ui:widget("stay"):on("click", function()
        ui:widget("confirm"):close()
    end)
    ui:widget("quit"):click()
    assert(ui:widget("confirm").is_open, "the dialog opened")
    ui:widget("stay"):click()
    assert(not ui:widget("confirm").is_open, "the dialog closed")

    -- A text field takes the keyboard and its text, held to its length, and Enter submits it.
    local typed = {}
    local field = ui:widget("player_name")
    field:on("text_changed", function(text)
        typed[#typed + 1] = text
    end)
    field:on("submit", function(text)
        typed[#typed + 1] = "submit " .. text
    end)
    assert(field.text == "", "the name starts empty, showing its placeholder")
    assert(field:has_class("empty"), "an empty field is classed empty")
    field:focus()
    assert(field.focused and field:has_state("focus"), "the field took the keyboard")
    field.text = "Ada Lovelace, Countess"
    assert(field.text == "Ada Lovelace, Co", "the text is held to 16 characters")
    assert(not field:has_class("empty"), "a field with text is not empty")
    field.text = "Ada"
    assert(#typed == 2 and typed[1] == "Ada Lovelace, Co" and typed[2] == "Ada", "each change was heard")
    -- The field keeps the keyboard, its caret blinking, as the demo runs.

    -- A rich label reads its text as markup: icons, bold, italic and colour.
    local status = ui:widget("status")
    assert(status.rich, "the status line is rich text")
    assert(not ui:widget("hint").rich, "the hint is plain text, cut with an ellipsis where it does not fit")

    -- The menu walks by navigation alone, as a gamepad or the arrows drive it: down the column from the name field,
    -- pressing each control the focus reaches.
    field:blur()
    local walked = {}
    for _, name in ipairs({ "play", "sound" }) do
        ui:widget(name):on("click", function()
            walked[#walked + 1] = name
        end)
    end
    assert(menu.navigate("next") and ui:widget("player_name").focused, "the tab order starts at the name field")
    menu.navigate("down")
    assert(ui:widget("play").focused and ui:widget("play"):has_state("focus"), "down reaches the play button")
    menu.submit()
    menu.navigate("down")
    assert(ui:widget("sound").focused, "down reaches the sound toggle")
    menu.submit()
    menu.submit()
    assert(#walked == 3 and walked[1] == "play" and walked[3] == "sound", "submit pressed what had the focus")
    menu.navigate("down")
    menu.navigate("down")
    assert(ui:widget("volume").focused, "down reaches the volume slider")
    menu.navigate("left")
    assert(ui:widget("volume").value == 6, "left steps the slider")
    menu.navigate("right")
    menu.navigate("down")
    assert(ui:widget("difficulty").focused, "down reaches the dropdown")
    menu.submit()
    assert(ui:widget("difficulty").is_open, "submit opens the dropdown")
    menu.cancel()
    assert(not ui:widget("difficulty").is_open and ui:widget("difficulty").focused, "cancel closes it")
    menu.cancel()
    assert(menu.focused() == nil, "cancel lets the focus go")

    log.info("widgets: every widget answered as expected (" .. (#heard + #bound + #pages + #chosen + #typed) ..
        " events)")

    -- The settings are a view model the volume slider, its label and the v-sync toggle are bound to: the model
    -- moves them before the next frame is laid out, and the player's changes write back into it.
    self.settings = menu.view_model({ vsync = ui:widget("vsync").value == 1, audio = { volume = 4 } })
    ui:set_view_model(self.settings)
    self.time = 0
end

-- The frame after the one on_start ran in, whose layout applied the model, checks the bindings both ways, then puts
-- the volume back at 7.
function widgets:check_bindings()
    local ui = self.ui
    assert(ui:widget("volume").value == 4, "the model moved the slider")
    assert(ui:widget("volume_label").text == "Volume 4", "the model wrote the label, through its format")
    ui:widget("volume").value = 7
    assert(self.settings.audio.volume == 7, "the slider wrote the model back")
    ui:widget("vsync"):click()
    assert(self.settings.vsync == (ui:widget("vsync").value == 1), "the toggle wrote a flag back")
    ui:widget("vsync"):click()
    log.info("widgets: the settings view model and its widgets agree")
end

function widgets:on_update(dt)
    self.frames = (self.frames or 0) + 1
    if self.frames == 2 then
        self:check_bindings()
    end
    self.time = self.time + dt
    local fill = (self.time % self.period) / self.period
    self.ui:widget("loading").value = fill
    self.ui:widget("ring").value = fill
end

return widgets
