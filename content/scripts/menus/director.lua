-- The menus sample's director (projects/menus): walks the game's screens (content/scripts/menus/menus.lua) as a
-- player would, through input.simulate, by keyboard, pointer and a virtual Xbox gamepad, and checks the screen, the
-- focus and the values at each step: the main menu's opening animation and its keyboard navigation; the settings
-- by gamepad (a slider stepped, the prompts following the device), the pointer (the tabs, a rebind, the language,
-- the theme) and the keyboard (the next input rebinding an action, a slider), and back putting every change back;
-- the HUD's health, subtitle and a prompt that follows the device; the inventory's grid sorted by a dropdown, an
-- item selected and dropped after a confirm dialog; pause at time scale 0 and resume; the main menu's quit dialog.
-- Each step waits at most a budget of frames for what it checks. A failed check is an error, so a smoke run with
-- --fail-on-error fails on it; a run that ends before the walk is done fails nothing.
--
-- While the game is paused no script's on_update runs, so the director moves on from the input events its own
-- presses deliver (events.on("key_down"), ...), pressing an unbound key (scroll lock) on a frame that presses
-- nothing else.
local director = {
    properties = {
        budget = 60, -- frames a step waits for what it checks
    },
}

local CLOCK = "key:scroll_lock"

function director:on_start()
    self.game = self.node:script("scripts/menus/menus.lua")
    self.steps = self:walk()
    self.at = 1
    self.waited = 0
    self.last_tick = -1
    self.clock_down = false
    self.done = false
    self.failed = false
    self.listeners = {}
    for _, name in ipairs({ "key_down", "key_up", "mouse_down", "mouse_up" }) do
        self.listeners[#self.listeners + 1] = events.on(name, function()
            if time.scale == 0 then
                self:tick()
            end
        end)
    end
end

function director:on_update()
    self:tick()
end

function director:on_destroy()
    for _, id in ipairs(self.listeners or {}) do
        events.off(id)
    end
    if self.pad ~= nil then
        input.simulate.disconnect_gamepad(self.pad)
    end
end

-- Running the steps -------------------------------------------------------------------------------------------------

function director:fail(what)
    self.failed = true
    log.error("menus director: step " .. self.at .. ": " .. what)
end

-- Runs the steps that take no frame and the first that does, once a frame.
function director:tick()
    if self.done or self.failed or time.total == self.last_tick then
        return
    end
    self.last_tick = time.total
    self.ticks = (self.ticks or 0) + 1
    self.pressed = false
    while self.at <= #self.steps do
        local step = self.steps[self.at]
        local kind = step[1]
        if kind == "do" then
            step[2]()
            self.at = self.at + 1
        elseif kind == "check" then
            local ok, problem = pcall(step[2])
            if not ok or not problem then
                self:fail(step[3] .. (ok and "" or (": " .. tostring(problem))))
                return
            end
            self.at = self.at + 1
        elseif kind == "until" then
            local ok, problem = pcall(step[2])
            if ok and problem then
                self.at = self.at + 1
                self.waited = 0
            else
                self.waited = self.waited + 1
                if self.waited > self.budget then
                    self:fail(step[3] .. " within " .. self.budget .. " frames"
                        .. (ok and "" or (": " .. tostring(problem))))
                    return
                end
                break
            end
        elseif kind == "frame" then
            self.at = self.at + 1
            break
        elseif kind == "input" then
            step[2]()
            self.pressed = true
            self.at = self.at + 1
            break
        end
    end
    if self.at > #self.steps then
        self.done = true
        log.info(string.format("menus director: every step passed (%d steps in %d frames)", #self.steps, self.ticks))
        return
    end
    -- A paused game hears only input events, so a frame that presses nothing presses the clock key.
    if time.scale == 0 and not self.pressed then
        if self.clock_down then
            input.simulate.release(CLOCK)
        else
            input.simulate.press(CLOCK)
        end
        self.clock_down = not self.clock_down
    end
end

-- What a step is made of --------------------------------------------------------------------------------------------

local function run(fn)
    return { "do", fn }
end

local function check(fn, what)
    return { "check", fn, what }
end

local function wait_for(fn, what)
    return { "until", fn, what }
end

-- A control pressed on one frame and let go on the next, as a reader that polls it needs.
local function tap(steps, control, gamepad)
    steps[#steps + 1] = { "input", function() input.simulate.press(control, gamepad) end }
    steps[#steps + 1] = { "input", function() input.simulate.release(control, gamepad) end }
end

-- A button of the director's virtual gamepad tapped.
function director:pad_tap(steps, button)
    steps[#steps + 1] = { "input", function() input.simulate.press("gamepad_button:" .. button, self.pad) end }
    steps[#steps + 1] = { "input", function() input.simulate.release("gamepad_button:" .. button, self.pad) end }
end

local function near(a, b)
    return math.abs(a - b) < 1e-3
end

-- The pointer moved to the middle of a document widget and clicked: its rect is its anchor's point of the drawable
-- plus its position, its size on from there, all in the drawable's pixels.
function director:click(steps, screen, name)
    steps[#steps + 1] = {
        "input",
        function()
            local widget = self.game:screen(screen):widget(name)
            local drawable = vec2(settings.get("window.width"), settings.get("window.height")) * self.density
            local size = widget.kind == "panel" and widget.size or vec2(widget.width, 0)
            local anchor = widget.anchor
            local centre = vec2(anchor.x * drawable.x, anchor.y * drawable.y) + widget.position + size * 0.5
            input.simulate.mouse_move(centre.x, centre.y)
            input.simulate.press("mouse_button:left")
        end,
    }
    steps[#steps + 1] = { "input", function() input.simulate.release("mouse_button:left") end }
end

function director:widget(screen, name)
    local document = self.game:screen(screen)
    return document and document:widget(name)
end

function director:focused(name)
    local focused = ui.focused()
    return focused ~= nil and focused == self:widget(self.game:top(), name)
end

-- The walk ----------------------------------------------------------------------------------------------------------

function director:walk()
    local steps = {}
    local function add(step)
        steps[#steps + 1] = step
    end
    local game = function()
        return self.game
    end

    -- The main menu opens with its animation; the arrows move the focus and Enter presses what has it.
    add(run(function()
        self.pad = input.simulate.connect_gamepad("xbox")
    end))
    add(wait_for(function() return game():top() == "main_menu" and game().opened end, "the main menu opened"))
    -- The drawable's pixels per point of the window: the UI's pixels per point, measured on the main menu's card,
    -- 360 points wide, over the UI's own scale.
    add(run(function()
        self.density = self:widget("main_menu", "main").size.x / 360 / settings.get("ui.scale")
    end))
    tap(steps, "key:down")
    add(wait_for(function() return self:focused("play") end, "down focuses play"))
    tap(steps, "key:down")
    add(wait_for(function() return self:focused("settings") end, "down moves to settings"))
    tap(steps, "key:up")
    add(wait_for(function() return self:focused("play") end, "up moves back to play"))
    tap(steps, "key:down")
    tap(steps, "key:enter")
    add(wait_for(function() return game():top() == "settings" end, "enter opens the settings"))

    -- Settings by gamepad: the d-pad steps the focused music slider, and the prompts name the pad's buttons.
    local music
    add(run(function()
        music = audio.bus("music").volume
        self:widget("settings", "music"):focus()
    end))
    self:pad_tap(steps, "dpad_right")
    add(wait_for(function()
        return near(audio.bus("music").volume, math.min(1, music + 0.1)) and near(game().model.audio.music,
            audio.bus("music").volume)
    end, "the d-pad steps the music volume, and the view model follows"))
    add(wait_for(function() return self:widget("settings", "jump_prompt").text == "xbox_south" end,
        "the jump prompt names the pad's button"))

    -- The pointer: the controls tab, then a rebind that takes the next key.
    self:click(steps, "settings", "tabs/tab_2")
    add(wait_for(function() return self:widget("settings", "tabs").value == 2 end, "a click opens the controls tab"))
    self:click(steps, "settings", "rebind_jump")
    add(wait_for(function() return input.player(0):listening() end, "a click on rebind listens"))
    tap(steps, "key:j")
    add(wait_for(function()
        return not input.player(0):listening() and input.prompt("menus_jump") == "key_j"
            and self:widget("settings", "jump_prompt").text == "key_j"
    end, "the next key rebinds jump"))

    -- The language, by pointer: Arabic lays the screens out right to left.
    self:click(steps, "settings", "tabs/tab_3")
    add(wait_for(function() return self:widget("settings", "tabs").value == 3 end, "a click opens the language tab"))
    self:click(steps, "settings", "language")
    add(wait_for(function() return self:widget("settings", "language").is_open end, "a click opens the dropdown"))
    self:click(steps, "settings", "language/option_3")
    add(wait_for(function()
        return localization.locale() == "ar" and self:widget("settings", "settings_card"):has_class("rtl")
            and self:widget("settings", "settings_title").text == localization.text("menus.settings")
    end, "Arabic shows its text, right to left"))

    -- The theme and the level of detail: a click on the toggle, the arrows on the slider.
    local detail
    self:click(steps, "settings", "tabs/tab_1")
    add(wait_for(function() return self:widget("settings", "tabs").value == 1 end, "a click opens the graphics tab"))
    self:click(steps, "settings", "light")
    add(wait_for(function() return game().model.graphics.light end, "the toggle turns the light theme on"))
    add(run(function()
        detail = settings.get("graphics.lod_error_pixels")
        self:widget("settings", "detail"):focus()
    end))
    tap(steps, "key:right")
    add(wait_for(function() return near(settings.get("graphics.lod_error_pixels"), math.min(4, detail + 0.5)) end,
        "the arrow raises the level of detail's setting"))

    -- Back (Escape) puts every change back.
    tap(steps, "key:escape")
    add(wait_for(function() return game():top() == "main_menu" end, "escape backs out of the settings"))
    add(check(function()
        return localization.locale() == "en" and not self:widget("main_menu", "main"):has_class("rtl")
    end, "back restores the language"))
    add(check(function() return near(audio.bus("music").volume, music) end, "back restores the music volume"))
    add(check(function() return near(settings.get("graphics.lod_error_pixels"), detail) end,
        "back restores the level of detail"))
    add(check(function() return not game().model.graphics.light end, "back restores the dark theme"))
    add(check(function() return input.prompt("menus_jump") == "key_space" end, "back drops the rebind"))
    add(check(function() return self:focused("settings") end, "the focus returns to settings"))

    -- Play, by pointer: the HUD's health, the subtitle of the spoken line and the prompt following the device.
    self:click(steps, "main_menu", "play")
    add(wait_for(function() return game():top() == "hud" and game().playing end, "a click on play starts the game"))
    add(wait_for(function() return near(self:widget("hud", "health").value, 0.8) end, "the health bar shows 0.8"))
    add(wait_for(function() return self:widget("hud", "subtitle").text ~= "" end, "the spoken line is subtitled"))
    add(wait_for(function() return self:widget("hud", "prompt").text:find("^key_e") ~= nil end,
        "the prompt names the key"))
    self:pad_tap(steps, "dpad_up")
    add(wait_for(function() return self:widget("hud", "prompt").text:find("^xbox_west") ~= nil end,
        "the prompt follows the gamepad"))

    -- The inventory, by gamepad: sorted by a dropdown, an item selected, then dropped after a confirm dialog.
    self:pad_tap(steps, "north")
    add(wait_for(function() return game():top() == "inventory" and self:widget("inventory", "grid/potion") ~= nil end,
        "the north button opens the inventory, a row per item"))
    self:click(steps, "inventory", "sort")
    add(wait_for(function() return self:widget("inventory", "sort").is_open end, "a click opens the sort dropdown"))
    self:click(steps, "inventory", "sort/option_1")
    add(wait_for(function()
        local items = game().model.inventory.items
        return items[1].id == "key" and items[#items].id == "shield"
    end, "sorting by weight puts the key first and the shield last"))
    self:click(steps, "inventory", "grid/potion")
    add(wait_for(function()
        return game().selected == "potion" and self:widget("inventory", "details").text
            == localization.text("menus.potion_tip")
    end, "a click selects the potion and shows its details"))
    self:click(steps, "inventory", "drop")
    add(wait_for(function() return self:widget("inventory", "drop_dialog").is_open end, "drop asks first"))
    self:click(steps, "inventory", "drop_yes")
    add(wait_for(function()
        return #game().model.inventory.items == 5 and self:widget("inventory", "grid/potion") == nil
            and not self:widget("inventory", "drop_dialog").is_open
    end, "yes drops the potion, and its row goes"))
    self:pad_tap(steps, "east")
    add(wait_for(function() return game():top() == "hud" end, "the east button backs out of the inventory"))

    -- Pause by keyboard: time stands still under the pause menu; Enter on resume runs it again.
    local chest
    tap(steps, "key:escape")
    add(wait_for(function() return game():top() == "pause" and time.scale == 0 end, "escape pauses the game"))
    add(run(function()
        chest = self.node:scene():find("chest").position
    end))
    add({ "frame" })
    add({ "until", function()
        local now = self.node:scene():find("chest").position
        return now.x == chest.x and now.y == chest.y and now.z == chest.z
    end, "the chest stands still while paused" })
    add(check(function() return self:focused("resume") end, "the pause menu focuses resume"))
    tap(steps, "key:enter")
    add(wait_for(function() return game():top() == "hud" and time.scale == 1 end, "enter on resume runs the game"))

    -- Pause again and go back to the main menu by pointer; its quit dialog answers no.
    tap(steps, "key:escape")
    add(wait_for(function() return game():top() == "pause" end, "escape pauses again"))
    self:click(steps, "pause", "main_menu")
    add(wait_for(function() return game():top() == "main_menu" and time.scale == 1 end,
        "main menu leaves the game, running again"))
    add(wait_for(function() return game().opened end, "the main menu opened again"))
    self:click(steps, "main_menu", "quit")
    add(wait_for(function()
        return self:widget("main_menu", "quit_dialog").is_open and self:focused("quit_no")
    end, "quit asks, focusing no"))
    tap(steps, "key:enter")
    add(wait_for(function()
        return not self:widget("main_menu", "quit_dialog").is_open and self:focused("quit")
    end, "no closes the dialog"))

    -- The profile name, by pointer and typed text.
    self:click(steps, "main_menu", "profile")
    add(wait_for(function() return self:widget("main_menu", "profile").focused end, "a click gives the field the keyboard"))
    add({ "input", function() input.simulate.text("Ada") end })
    add(wait_for(function() return self:widget("main_menu", "profile").text == "Ada" end, "the typed name shows"))
    return steps
end

return director
